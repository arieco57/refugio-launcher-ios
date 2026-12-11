#include <stddef.h>
#include <stdint.h>
// raw LZMA1 (props = the 5 property bytes) into exactly out_size bytes; 0 on bad data
int lzma_decode(const uint8_t* props, const uint8_t* in, size_t n, uint8_t* out, size_t out_size);
