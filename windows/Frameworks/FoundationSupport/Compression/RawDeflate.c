#include "RawDeflate.h"

#include <limits.h>
#include <stdlib.h>
#include <zlib.h>

int craRawDeflate(const uint8_t *input, size_t inputLength, bool decompress,
                  uint8_t **output, size_t *outputLength) {
    *output = NULL;
    *outputLength = 0;
    z_stream stream = {0};
    int status = decompress ? inflateInit2(&stream, -MAX_WBITS)
                            : deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED,
                                           -MAX_WBITS, 8, Z_DEFAULT_STRATEGY);
    if (status != Z_OK) return status;

    size_t capacity = 0;
    size_t written = 0;
    uint8_t *buffer = NULL;
    for (;;) {
        if (stream.avail_in == 0 && inputLength != 0) {
            const uInt count = inputLength > UINT_MAX ? UINT_MAX : (uInt)inputLength;
            stream.next_in = (Bytef *)input;
            stream.avail_in = count;
            input += count;
            inputLength -= count;
        }
        if (written == capacity) {
            if (capacity > SIZE_MAX / 2) {
                status = Z_MEM_ERROR;
                break;
            }
            const size_t nextCapacity = capacity ? capacity * 2 : 4096;
            uint8_t *next = realloc(buffer, nextCapacity);
            if (!next) {
                status = Z_MEM_ERROR;
                break;
            }
            buffer = next;
            capacity = nextCapacity;
        }

        const size_t freeSpace = capacity - written;
        const uInt room = freeSpace > UINT_MAX ? UINT_MAX : (uInt)freeSpace;
        stream.next_out = buffer + written;
        stream.avail_out = room;
        status = decompress ? inflate(&stream, Z_NO_FLUSH)
                            : deflate(&stream, inputLength ? Z_NO_FLUSH : Z_FINISH);
        written += room - stream.avail_out;
        if (status != Z_OK) break;
    }

    if (decompress) inflateEnd(&stream);
    else deflateEnd(&stream);
    if (status != Z_STREAM_END) {
        free(buffer);
        return status;
    }
    *output = buffer;
    *outputLength = written;
    return Z_OK;
}

void craFreeDeflateBuffer(void *buffer) { free(buffer); }
