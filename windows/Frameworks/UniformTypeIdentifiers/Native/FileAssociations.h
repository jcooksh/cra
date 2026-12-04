#ifndef CRA_FILE_ASSOCIATIONS_H
#define CRA_FILE_ASSOCIATIONS_H

#include <stdbool.h>
#include <stdint.h>

bool craReadFileAssociation(const uint16_t *key, const uint16_t *name,
                            uint16_t *value, uint32_t capacity);

#endif
