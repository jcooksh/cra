#pragma once

#include <stdbool.h>
#include <stdint.h>
#include <wchar.h>

enum { CRA_SIGNER_SHA256_BYTES = 32 };

bool CraGetAuthenticodeSigner(const wchar_t *path, uint8_t hash[CRA_SIGNER_SHA256_BYTES]);
