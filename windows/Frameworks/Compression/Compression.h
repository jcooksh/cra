#ifndef CRA_WINDOWS_COMPRESSION_H
#define CRA_WINDOWS_COMPRESSION_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    COMPRESSION_LZ4_RAW = 0x101,
} compression_algorithm;

size_t compression_decode_buffer(uint8_t *destination, size_t destinationSize,
                                 const uint8_t *source, size_t sourceSize,
                                 void *scratch, compression_algorithm algorithm);

#ifdef __cplusplus
}
#endif

#endif
