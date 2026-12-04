#ifndef CRA_SOCKET_SUPPORT_H
#define CRA_SOCKET_SUPPORT_H
#include <stdint.h>

typedef struct { uint32_t s_addr; } CraIPv4Address;
typedef struct { uint8_t bytes[16]; } CraIPv6Address;

int32_t craParseIPv4(const char *text, CraIPv4Address *result, int strict);
int32_t craParseIPv6(const char *text, CraIPv6Address *result);
#endif
