#include "Compression.h"

#include <limits.h>
#include <lz4.h>

size_t compression_decode_buffer(uint8_t *destination, size_t destinationSize,
                                 const uint8_t *source, size_t sourceSize,
                                 void *scratch, compression_algorithm algorithm) {
    (void)scratch; // Raw block LZ4 needs no scratch space.
    if (algorithm != COMPRESSION_LZ4_RAW || !source || !destination ||
        !sourceSize || !destinationSize || sourceSize > INT_MAX || destinationSize > INT_MAX) return 0;

    // Compression's buffer decoder returns the prefix when the destination fills.
    int decoded = LZ4_decompress_safe_partial((const char *)source, (char *)destination,
                                              (int)sourceSize, (int)destinationSize, (int)destinationSize);
    return decoded > 0 ? (size_t)decoded : 0;
}
