// The byte work of the Steam client (Sources/Steam/): AES, RSA and the three ways Steam compresses things.
#include <stddef.h>
#include <stdint.h>
#include "diag.h"

// Steam's encryption of depot chunks and file names: 16 bytes of IV (AES-256-ECB), then AES-256-CBC with PKCS#7.
// out needs n bytes; returns the plain length, -1 on failure.
long sn_decrypt(const uint8_t key[32], const uint8_t* in, size_t n, uint8_t* out);
// a decrypted depot chunk ("VZ" LZMA, "VSZa" zstd or a zip) -> out_size bytes; returns the length, -1 on failure
long sn_unpack_chunk(const uint8_t* in, size_t n, uint8_t* out, size_t out_size);
// gzip (a batch of messages) into out; returns the length, -1 on failure
long sn_gunzip(const uint8_t* in, size_t n, uint8_t* out, size_t cap);
// the first file of a zip (a depot manifest): *out is malloc'ed; returns the length, -1 on failure
long sn_unzip_first(const uint8_t* in, size_t n, uint8_t** out);
// m^e mod n, all big-endian; out and m have mod_len bytes
void sn_modpow(const uint8_t* m, const uint8_t* mod, size_t mod_len, const uint8_t* exp, size_t exp_len, uint8_t* out);
