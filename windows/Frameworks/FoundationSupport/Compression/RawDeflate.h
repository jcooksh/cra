#ifndef CRA_RAW_DEFLATE_H
#define CRA_RAW_DEFLATE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

int craRawDeflate(const uint8_t *input, size_t inputLength, bool decompress,
                  uint8_t **output, size_t *outputLength);
void craFreeDeflateBuffer(void *buffer);

#endif
