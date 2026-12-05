#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <wchar.h>

bool CraShowCertificateChain(void *owner, const wchar_t *title, const uint8_t *der,
                             size_t total, const uint32_t *lengths, size_t count);
