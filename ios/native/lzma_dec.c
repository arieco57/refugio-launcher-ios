// LZMA1 decoder, following the LZMA specification (public domain, Igor Pavlov): the whole output is in memory, so it
// is its own dictionary.
#include "lzma_dec.h"
#include <stdlib.h>

typedef uint16_t prob;
typedef struct { const uint8_t* p; const uint8_t* end; uint32_t range, code; } rc;

static uint8_t next(rc* c) { return c->p < c->end ? *c->p++ : 0; }
static void normalize(rc* c) { if (c->range < (1u << 24)) { c->range <<= 8; c->code = (c->code << 8) | next(c); } }

static int bit(rc* c, prob* p)
{
    normalize(c);
    uint32_t bound = (c->range >> 11) * *p;
    if (c->code < bound) { c->range = bound; *p += (2048 - *p) >> 5; return 0; }
    c->range -= bound; c->code -= bound; *p -= *p >> 5; return 1;
}

static uint32_t direct(rc* c, int count)
{
    uint32_t r = 0;
    while (count--) {
        normalize(c);
        c->range >>= 1;
        uint32_t one = c->code >= c->range;
        if (one) c->code -= c->range;
        r = (r << 1) | one;
    }
    return r;
}

static int tree(rc* c, prob* p, int bits)
{
    int m = 1;
    for (int i = 0; i < bits; i++) m = (m << 1) | bit(c, &p[m]);
    return m - (1 << bits);
}

static int reverse(rc* c, prob* p, int bits)
{
    int m = 1, r = 0;
    for (int i = 0; i < bits; i++) { int b = bit(c, &p[m]); m = (m << 1) | b; r |= b << i; }
    return r;
}

typedef struct { prob choice, choice2, low[16][8], mid[16][8], high[256]; } lengths;

static int length(rc* c, lengths* l, int pos)
{
    if (!bit(c, &l->choice)) return tree(c, l->low[pos], 3);
    if (!bit(c, &l->choice2)) return 8 + tree(c, l->mid[pos], 3);
    return 16 + tree(c, l->high, 8);
}

typedef struct {
    prob is_match[12 << 4], is_rep[12], rep0[12], rep1[12], rep2[12], rep0_long[12 << 4];
    prob slot[4][64], special[115], align[16];
    lengths len, rep_len;
    prob literal[];
} model;

int lzma_decode(const uint8_t* props, const uint8_t* in, size_t n, uint8_t* out, size_t out_size)
{
    int d = props[0];
    if (d >= 9 * 5 * 5 || n < 5) return 0;
    int lc = d % 9, lp = (d / 9) % 5, pb = d / 45;
    if (lc + lp > 12) return 0;
    size_t literals = (size_t)0x300 << (lc + lp);
    size_t size = sizeof(model) + literals * sizeof(prob);
    model* m = malloc(size);
    if (!m) return 0;
    for (prob* p = (prob*)m; p < (prob*)((char*)m + size); p++) *p = 1024;

    rc c = { in + 1, in + n, 0xFFFFFFFFu, 0 };
    for (int i = 0; i < 4; i++) c.code = (c.code << 8) | next(&c);
    uint32_t rep0 = 0, rep1 = 0, rep2 = 0, rep3 = 0;
    int state = 0, ok = 1;
    size_t pos = 0;
    while (pos < out_size) {
        int ps = (int)(pos & ((1u << pb) - 1));
        if (!bit(&c, &m->is_match[(state << 4) + ps])) {
            int prev = pos ? out[pos - 1] : 0;
            prob* p = m->literal + 0x300 * (((pos & ((1u << lp) - 1)) << lc) + (prev >> (8 - lc)));
            int s = 1;
            if (state >= 7) {
                if (rep0 >= pos) { ok = 0; break; }
                int match = out[pos - rep0 - 1];
                while (s < 0x100) {
                    int mb = (match >> 7) & 1;
                    match <<= 1;
                    int b = bit(&c, &p[((1 + mb) << 8) + s]);
                    s = (s << 1) | b;
                    if (mb != b) break;
                }
            }
            while (s < 0x100) s = (s << 1) | bit(&c, &p[s]);
            out[pos++] = (uint8_t)s;
            state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6;
            continue;
        }
        int len;
        if (bit(&c, &m->is_rep[state])) {
            if (!pos) { ok = 0; break; }
            if (!bit(&c, &m->rep0[state])) {
                if (!bit(&c, &m->rep0_long[(state << 4) + ps])) {
                    if (rep0 >= pos) { ok = 0; break; }
                    out[pos] = out[pos - rep0 - 1];
                    pos++;
                    state = state < 7 ? 9 : 11;
                    continue;
                }
            } else {
                uint32_t dist;
                if (!bit(&c, &m->rep1[state])) dist = rep1;
                else {
                    if (!bit(&c, &m->rep2[state])) dist = rep2;
                    else { dist = rep3; rep3 = rep2; }
                    rep2 = rep1;
                }
                rep1 = rep0;
                rep0 = dist;
            }
            len = length(&c, &m->rep_len, ps);
            state = state < 7 ? 8 : 11;
        } else {
            rep3 = rep2; rep2 = rep1; rep1 = rep0;
            len = length(&c, &m->len, ps);
            state = state < 7 ? 7 : 10;
            int slot = tree(&c, m->slot[len < 4 ? len : 3], 6);
            if (slot < 4) rep0 = (uint32_t)slot;
            else {
                int bits = (slot >> 1) - 1;
                rep0 = (uint32_t)(2 | (slot & 1)) << bits;
                if (slot < 14) rep0 += (uint32_t)reverse(&c, m->special + rep0 - slot, bits);
                else {
                    rep0 += direct(&c, bits - 4) << 4;
                    rep0 += (uint32_t)reverse(&c, m->align, 4);
                }
            }
            if (rep0 == 0xFFFFFFFFu) break;      // end marker
        }
        len += 2;
        if (rep0 >= pos || (size_t)len > out_size - pos) { ok = 0; break; }
        for (; len; len--, pos++) out[pos] = out[pos - rep0 - 1];
    }
    free(m);
    return ok && pos == out_size;
}
