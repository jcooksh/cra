#ifndef CRA_SOCKET_SUPPORT_H
#define CRA_SOCKET_SUPPORT_H
#include <stdint.h>
#include <stddef.h>

typedef struct { uint32_t s_addr; } CraIPv4Address;
typedef struct { uint8_t bytes[16]; } CraIPv6Address;
typedef struct { uint8_t sa_len; uint8_t sa_family; char sa_data[14]; } CraSockAddr;
typedef struct { uint8_t sun_len; uint8_t sun_family; char sun_path[104]; } CraSockAddrUn;
typedef struct { intptr_t tv_sec; int32_t tv_usec; } CraTimeVal;
typedef struct CraAddrInfo {
    int32_t ai_flags;
    int32_t ai_family;
    int32_t ai_socktype;
    int32_t ai_protocol;
    uint32_t ai_addrlen;
    char *ai_canonname;
    CraSockAddr *ai_addr;
    struct CraAddrInfo *ai_next;
} CraAddrInfo;

int32_t craParseIPv4(const char *text, CraIPv4Address *result, int strict);
int32_t craParseIPv6(const char *text, CraIPv6Address *result);

int craSocketIsKnown(int fd);
int craSocketCreate(int domain, int type, int proto);
int craSocketBind(int fd, const CraSockAddr *address, uint32_t length);
int craSocketConnect(int fd, const CraSockAddr *address, uint32_t length);
int craSocketListen(int fd, int backlog);
int craSocketAccept(int fd, CraSockAddr *address, uint32_t *length);
intptr_t craSocketRecv(int fd, void *buffer, size_t length, int flags);
intptr_t craSocketSend(int fd, const void *buffer, size_t length, int flags);
int craSocketShutdown(int fd, int how);
int craSocketClose(int fd);
int craSocketSetOpt(int fd, int level, int option, const void *value, uint32_t length);
int craSocketGetOpt(int fd, int level, int option, void *value, uint32_t *length);
int craSocketGetPeerEID(int fd, int16_t *euid, int16_t *egid);
int craSocketGetFD(int fd);
int craSocketSetFD(int fd, int cloexec);
int craSocketGetNonBlock(int fd);
int craSocketSetNonBlock(int fd, int nonBlock);

int craGetAddrInfo(const char *node, const char *service, const CraAddrInfo *hints, CraAddrInfo **result);
void craFreeAddrInfo(CraAddrInfo *list);
int craGetNameInfo(const CraSockAddr *sa, uint32_t salen, char *host, uint32_t hostlen, char *serv, uint32_t servlen, int flags);
#endif
