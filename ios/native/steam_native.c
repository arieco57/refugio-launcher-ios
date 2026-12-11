#include "steam_native.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include <zstd.h>
#include "lzma_dec.h"

#ifdef __APPLE__
#include <CommonCrypto/CommonCryptor.h>

static int aes(const uint8_t* key, const uint8_t* iv, int cbc, const uint8_t* in, size_t n, uint8_t* out, size_t* got)
{
    return CCCrypt(kCCDecrypt, kCCAlgorithmAES, cbc ? kCCOptionPKCS7Padding : kCCOptionECBMode, key, 32, iv, in, n, out, n, got) == kCCSuccess;
}
#else
#include <openssl/evp.h>

static int aes(const uint8_t* key, const uint8_t* iv, int cbc, const uint8_t* in, size_t n, uint8_t* out, size_t* got)
{
    EVP_CIPHER_CTX* c = EVP_CIPHER_CTX_new();
    int a = 0, b = 0;
    int ok = EVP_DecryptInit_ex(c, cbc ? EVP_aes_256_cbc() : EVP_aes_256_ecb(), NULL, key, cbc ? iv : NULL);
    EVP_CIPHER_CTX_set_padding(c, cbc);
    ok = ok && EVP_DecryptUpdate(c, out, &a, in, (int)n) && EVP_DecryptFinal_ex(c, out + a, &b);
    EVP_CIPHER_CTX_free(c);
    *got = (size_t)(a + b);
    return ok;
}
#endif

long sn_decrypt(const uint8_t key[32], const uint8_t* in, size_t n, uint8_t* out)
{
    uint8_t iv[32];
    size_t got = 0;
    if (n < 32 || (n - 16) % 16) return -1;
    if (!aes(key, NULL, 0, in, 16, iv, &got)) return -1;
    if (!aes(key, iv, 1, in + 16, n - 16, out, &got)) return -1;
    return (long)got;
}

static long inflate_into(const uint8_t* in, size_t n, uint8_t* out, size_t cap, int window)
{
    z_stream s;
    memset(&s, 0, sizeof s);
    if (inflateInit2(&s, window) != Z_OK) return -1;
    s.next_in = (Bytef*)in; s.avail_in = (uInt)n;
    s.next_out = out; s.avail_out = (uInt)cap;
    int r = inflate(&s, Z_FINISH);
    long got = (long)s.total_out;
    inflateEnd(&s);
    return r == Z_STREAM_END ? got : -1;
}

long sn_gunzip(const uint8_t* in, size_t n, uint8_t* out, size_t cap) { return inflate_into(in, n, out, cap, 31); }

static uint32_t le32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint32_t le16(const uint8_t* p) { return p[0] | p[1] << 8; }

// the local header of the first file; sizes from the central directory when the header leaves them to the end
static int zip_first(const uint8_t* in, size_t n, const uint8_t** data, size_t* packed, size_t* size, int* method)
{
    if (n < 30 || le32(in) != 0x04034b50) return 0;
    size_t start = 30 + le16(in + 26) + le16(in + 28);
    *method = (int)le16(in + 8);
    *packed = le32(in + 18);
    *size = le32(in + 22);
    if (le16(in + 6) & 8)
        for (size_t i = start; i + 46 <= n; i++)
            if (le32(in + i) == 0x02014b50) { *packed = le32(in + i + 20); *size = le32(in + i + 24); break; }
    if (start + *packed > n) return 0;
    *data = in + start;
    return 1;
}

long sn_unzip_first(const uint8_t* in, size_t n, uint8_t** out)
{
    const uint8_t* data;
    size_t packed, size;
    int method;
    if (!zip_first(in, n, &data, &packed, &size, &method) || size > (256u << 20)) return -1;
    *out = malloc(size ? size : 1);
    long got = -1;
    if (method == 0 && packed == size) { memcpy(*out, data, size); got = (long)size; }
    else if (method == 8) got = inflate_into(data, packed, *out, size, -15);
    if (got != (long)size) { free(*out); *out = NULL; return -1; }
    return got;
}

long sn_unpack_chunk(const uint8_t* in, size_t n, uint8_t* out, size_t out_size)
{
    if (n > 22 && !memcmp(in, "VZa", 3)) {
        // "VZ" 'a', crc32, 5 bytes of LZMA properties, the stream, crc32, size, "zv"
        size_t size = le32(in + n - 6);
        if (size > out_size) return -1;
        return lzma_decode(in + 7, in + 12, n - 22, out, size) ? (long)size : -1;
    }
    if (n > 23 && !memcmp(in, "VSZa", 4)) {
        // "VSZa", crc32, a zstd frame, 15 bytes of footer
        size_t got = ZSTD_decompress(out, out_size, in + 8, n - 23);
        return ZSTD_isError(got) ? -1 : (long)got;
    }
    const uint8_t* data;
    size_t packed, size;
    int method;
    if (!zip_first(in, n, &data, &packed, &size, &method) || size > out_size) return -1;
    if (method == 0) { memcpy(out, data, size); return (long)size; }
    return method == 8 ? inflate_into(data, packed, out, size, -15) : -1;
}

// ---- RSA's m^e mod n for the password (public key, e is small): 32-bit limbs, reduction by shift and subtract
#define LIMBS 130

static int geq(const uint32_t* a, const uint32_t* b, int k)
{
    for (int i = k - 1; i >= 0; i--)
        if (a[i] != b[i]) return a[i] > b[i];
    return 1;
}

static void mulmod(const uint32_t* a, const uint32_t* b, const uint32_t* n, int k, uint32_t* out)
{
    uint32_t r[LIMBS];
    memset(r, 0, sizeof r);
    for (int bit = (k - 1) * 32 - 1; bit >= 0; bit--) {
        // r = 2r (+ a when this bit of b is set), kept below n
        for (int add = 0; add < 2; add++) {
            if (add && !((b[bit / 32] >> (bit % 32)) & 1)) break;
            uint64_t carry = 0;
            for (int i = 0; i < k; i++) {
                carry += (uint64_t)r[i] + (add ? a[i] : r[i]);
                r[i] = (uint32_t)carry;
                carry >>= 32;
            }
            if (geq(r, n, k)) {
                int64_t borrow = 0;
                for (int i = 0; i < k; i++) {
                    borrow += (int64_t)r[i] - n[i];
                    r[i] = (uint32_t)borrow;
                    borrow >>= 32;
                }
            }
        }
    }
    memcpy(out, r, k * 4);
}

static void load(const uint8_t* p, size_t len, uint32_t* out)
{
    memset(out, 0, LIMBS * 4);
    for (size_t i = 0; i < len; i++) out[i / 4] |= (uint32_t)p[len - 1 - i] << (8 * (i % 4));
}

void sn_modpow(const uint8_t* m, const uint8_t* mod, size_t mod_len, const uint8_t* exp, size_t exp_len, uint8_t* out)
{
    uint32_t n[LIMBS], base[LIMBS], r[LIMBS];
    memset(out, 0, mod_len);
    if (mod_len > 512) return;
    int k = (int)(mod_len + 3) / 4 + 1;      // one limb of headroom for the doubling
    load(mod, mod_len, n);
    load(m, mod_len, base);
    memset(r, 0, sizeof r);
    r[0] = 1;
    for (size_t i = 0; i < exp_len; i++)
        for (int bit = 7; bit >= 0; bit--) {
            mulmod(r, r, n, k, r);
            if ((exp[i] >> bit) & 1) mulmod(r, base, n, k, r);
        }
    for (size_t i = 0; i < mod_len; i++) out[mod_len - 1 - i] = (uint8_t)(r[i / 4] >> (8 * (i % 4)));
}
