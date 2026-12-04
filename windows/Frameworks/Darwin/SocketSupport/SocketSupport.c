#include "SocketSupport.h"
#include <winsock2.h>
#include <ws2tcpip.h>
#include <ip2string.h>
#include <string.h>

int32_t craParseIPv4(const char *text, CraIPv4Address *result, int strict) {
    IN_ADDR address;
    if (strict) {
        if (InetPtonA(AF_INET, text, &address) != 1) return 0;
    } else {
        const char *end;
        if (RtlIpv4StringToAddressA(text, FALSE, &end, &address) != 0 || *end != '\0') return 0;
    }
    memcpy(result, &address, sizeof(*result));
    return 1;
}

int32_t craParseIPv6(const char *text, CraIPv6Address *result) {
    IN6_ADDR address;
    if (InetPtonA(AF_INET6, text, &address) != 1) return 0;
    memcpy(result->bytes, &address, sizeof(result->bytes));
    return 1;
}
