#define WIN32_LEAN_AND_MEAN
#include "SocketSupport.h"
#include <winsock2.h>
#include <ws2tcpip.h>
#include <ip2string.h>
#include <windows.h>
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

enum {
    CraSoNoSigPipe = 0x1022,
    CraSolLocal = 0,
    CraLocalPeerPid = 2,
    CraMsgDontWait = 0x80,
    CraSioAfUnixGetPeerPid = 0x58000100
};

typedef struct {
    unsigned short sun_family;
    char sun_path[108];
} CraWinSockAddrUn;

typedef struct {
    int fd;
    SOCKET socket;
    int nonBlocking;
} CraSocketEntry;

static INIT_ONCE craWsaOnce = INIT_ONCE_STATIC_INIT;
static SRWLOCK craSocketLock = SRWLOCK_INIT;
static CraSocketEntry *craSockets = NULL;
static size_t craSocketCount = 0;
static size_t craSocketCap = 0;

static BOOL CALLBACK craInitWinsock(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once; (void)param; (void)ctx;
    WSADATA data;
    WSAStartup(MAKEWORD(2, 2), &data);
    return TRUE;
}

static void ensureWinsock(void) {
    InitOnceExecuteOnce(&craWsaOnce, craInitWinsock, NULL, NULL);
}

static int wsaErrorToErrno(int err) {
    switch (err) {
    case WSAEINTR: return EINTR;
    case WSAEBADF:
    case WSAENOTSOCK: return EBADF;
    case WSAEACCES: return EACCES;
    case WSAEFAULT: return EFAULT;
    case WSAEINVAL: return EINVAL;
    case WSAEMFILE: return EMFILE;
    case WSAEWOULDBLOCK: return EWOULDBLOCK;
    case WSAEINPROGRESS: return EINPROGRESS;
    case WSAEALREADY: return EALREADY;
    case WSAEMSGSIZE: return EMSGSIZE;
    case WSAEPROTONOSUPPORT: return EPROTONOSUPPORT;
    case WSAEOPNOTSUPP: return EOPNOTSUPP;
    case WSAEAFNOSUPPORT: return EAFNOSUPPORT;
    case WSAEADDRINUSE: return EADDRINUSE;
    case WSAEADDRNOTAVAIL: return EADDRNOTAVAIL;
    case WSAENETDOWN: return ENETDOWN;
    case WSAENETUNREACH: return ENETUNREACH;
    case WSAECONNABORTED: return ECONNABORTED;
    case WSAECONNRESET: return ECONNRESET;
    case WSAENOBUFS: return ENOBUFS;
    case WSAEISCONN: return EISCONN;
    case WSAENOTCONN: return ENOTCONN;
    case WSAETIMEDOUT: return ETIMEDOUT;
    case WSAECONNREFUSED: return ECONNREFUSED;
    default: return EIO;
    }
}

static int registerSocket(SOCKET s) {
    int fd = (int)s;
    AcquireSRWLockExclusive(&craSocketLock);
    for (size_t i = 0; i < craSocketCount; i++) {
        if (craSockets[i].fd == fd) {
            craSockets[i].socket = s;
            craSockets[i].nonBlocking = 0;
            ReleaseSRWLockExclusive(&craSocketLock);
            return fd;
        }
    }
    if (craSocketCount == craSocketCap) {
        size_t nextCap = craSocketCap ? craSocketCap * 2 : 32;
        CraSocketEntry *next = realloc(craSockets, nextCap * sizeof(*next));
        if (next) { craSockets = next; craSocketCap = nextCap; }
    }
    if (craSocketCount < craSocketCap) {
        craSockets[craSocketCount].fd = fd;
        craSockets[craSocketCount].socket = s;
        craSockets[craSocketCount].nonBlocking = 0;
        craSocketCount++;
    }
    ReleaseSRWLockExclusive(&craSocketLock);
    return fd;
}

static int lookupSocket(int fd, SOCKET *outSocket, int *outNonBlock) {
    int found = 0;
    AcquireSRWLockShared(&craSocketLock);
    for (size_t i = 0; i < craSocketCount; i++) {
        if (craSockets[i].fd == fd) {
            if (outSocket) *outSocket = craSockets[i].socket;
            if (outNonBlock) *outNonBlock = craSockets[i].nonBlocking;
            found = 1;
            break;
        }
    }
    ReleaseSRWLockShared(&craSocketLock);
    return found;
}

static int removeSocket(int fd, SOCKET *outSocket) {
    int found = 0;
    AcquireSRWLockExclusive(&craSocketLock);
    for (size_t i = 0; i < craSocketCount; i++) {
        if (craSockets[i].fd == fd) {
            if (outSocket) *outSocket = craSockets[i].socket;
            craSockets[i] = craSockets[--craSocketCount];
            found = 1;
            break;
        }
    }
    ReleaseSRWLockExclusive(&craSocketLock);
    return found;
}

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

int craSocketIsKnown(int fd) {
    return lookupSocket(fd, NULL, NULL);
}

int craSocketCreate(int domain, int type, int proto) {
    ensureWinsock();
    SOCKET s = socket(domain, type, proto);
    if (s == INVALID_SOCKET) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return registerSocket(s);
}

static int translateUnixAddr(const CraSockAddr *address, uint32_t length, CraWinSockAddrUn *out, int *outLen) {
    if (!address || length < 2 || address->sa_family != AF_UNIX) return 0;
    const CraSockAddrUn *un = (const CraSockAddrUn *)address;
    memset(out, 0, sizeof(*out));
    out->sun_family = AF_UNIX;
    size_t maxSrc = length > 2 ? (size_t)(length - 2) : 0;
    if (maxSrc > sizeof(un->sun_path)) maxSrc = sizeof(un->sun_path);
    size_t pathLen = 0;
    while (pathLen < maxSrc && un->sun_path[pathLen] != '\0') pathLen++;
    if (pathLen >= sizeof(out->sun_path)) return 0;
    memcpy(out->sun_path, un->sun_path, pathLen);
    out->sun_path[pathLen] = '\0';
    *outLen = (int)(offsetof(CraWinSockAddrUn, sun_path) + pathLen + 1);
    return 1;
}

int craSocketBind(int fd, const CraSockAddr *address, uint32_t length) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    int rc;
    if (address && address->sa_family == AF_UNIX) {
        CraWinSockAddrUn winAddr;
        int winLen = 0;
        if (!translateUnixAddr(address, length, &winAddr, &winLen)) { errno = EINVAL; return -1; }
        rc = bind(s, (const struct sockaddr *)&winAddr, winLen);
    } else {
        rc = bind(s, (const struct sockaddr *)address, (int)length);
    }
    if (rc == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketConnect(int fd, const CraSockAddr *address, uint32_t length) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    int rc;
    if (address && address->sa_family == AF_UNIX) {
        CraWinSockAddrUn winAddr;
        int winLen = 0;
        if (!translateUnixAddr(address, length, &winAddr, &winLen)) { errno = EINVAL; return -1; }
        rc = connect(s, (const struct sockaddr *)&winAddr, winLen);
    } else {
        rc = connect(s, (const struct sockaddr *)address, (int)length);
    }
    if (rc == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketListen(int fd, int backlog) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    if (listen(s, backlog) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketAccept(int fd, CraSockAddr *address, uint32_t *length) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    struct sockaddr_storage storage;
    int storageLen = sizeof(storage);
    SOCKET client = accept(s, address ? (struct sockaddr *)&storage : NULL, address ? &storageLen : NULL);
    if (client == INVALID_SOCKET) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    if (address && length && *length > 0) {
        size_t copy = (size_t)storageLen < (size_t)*length ? (size_t)storageLen : (size_t)*length;
        memcpy(address, &storage, copy);
        *length = (uint32_t)copy;
    }
    return registerSocket(client);
}

intptr_t craSocketRecv(int fd, void *buffer, size_t length, int flags) {
    SOCKET s;
    int nonBlocking = 0;
    if (!lookupSocket(fd, &s, &nonBlocking)) { errno = EBADF; return -1; }
    int dontWait = (flags & CraMsgDontWait) != 0;
    int winFlags = flags & ~CraMsgDontWait;
    if (dontWait && !nonBlocking) {
        fd_set readSet;
        FD_ZERO(&readSet);
        FD_SET(s, &readSet);
        struct timeval zero = {0, 0};
        int ready = select(0, &readSet, NULL, NULL, &zero);
        if (ready == 0) { errno = EWOULDBLOCK; return -1; }
        if (ready == SOCKET_ERROR) { errno = wsaErrorToErrno(WSAGetLastError()); return -1; }
    }
    int toRead = length > (size_t)INT_MAX ? INT_MAX : (int)length;
    int n = recv(s, (char *)buffer, toRead, winFlags);
    if (n == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return (intptr_t)n;
}

intptr_t craSocketSend(int fd, const void *buffer, size_t length, int flags) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    int winFlags = flags & ~CraMsgDontWait;
    int toWrite = length > (size_t)INT_MAX ? INT_MAX : (int)length;
    int n = send(s, (const char *)buffer, toWrite, winFlags);
    if (n == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return (intptr_t)n;
}

int craSocketShutdown(int fd, int how) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    if (shutdown(s, how) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketClose(int fd) {
    SOCKET s;
    if (!removeSocket(fd, &s)) { errno = EBADF; return -1; }
    if (closesocket(s) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketSetOpt(int fd, int level, int option, const void *value, uint32_t length) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    if (level == SOL_SOCKET && option == CraSoNoSigPipe) return 0;
    if (level == SOL_SOCKET && (option == SO_RCVTIMEO || option == SO_SNDTIMEO)) {
        if (!value || length < sizeof(CraTimeVal)) { errno = EINVAL; return -1; }
        const CraTimeVal *tv = (const CraTimeVal *)value;
        DWORD ms = (DWORD)(tv->tv_sec * 1000 + tv->tv_usec / 1000);
        if (setsockopt(s, level, option, (const char *)&ms, (int)sizeof(ms)) == SOCKET_ERROR) {
            errno = wsaErrorToErrno(WSAGetLastError());
            return -1;
        }
        return 0;
    }
    if (setsockopt(s, level, option, (const char *)value, (int)length) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    return 0;
}

int craSocketGetOpt(int fd, int level, int option, void *value, uint32_t *length) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    if (level == CraSolLocal && option == CraLocalPeerPid) {
        if (!value || !length || *length < sizeof(int32_t)) { errno = EINVAL; return -1; }
        ULONG peerPid = 0;
        DWORD bytes = 0;
        if (WSAIoctl(s, (DWORD)CraSioAfUnixGetPeerPid, NULL, 0, &peerPid, sizeof(peerPid), &bytes, NULL, NULL) == SOCKET_ERROR) {
            errno = wsaErrorToErrno(WSAGetLastError());
            return -1;
        }
        int32_t pid = (int32_t)peerPid;
        memcpy(value, &pid, sizeof(pid));
        *length = (uint32_t)sizeof(pid);
        return 0;
    }
    int optlen = length ? (int)*length : 0;
    if (getsockopt(s, level, option, (char *)value, length ? &optlen : NULL) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    if (length) *length = (uint32_t)optlen;
    return 0;
}

int craSocketGetPeerEID(int fd, int16_t *euid, int16_t *egid) {
    if (!lookupSocket(fd, NULL, NULL)) { errno = EBADF; return -1; }
    if (euid) *euid = 0;
    if (egid) *egid = 0;
    return 0;
}

int craSocketGetFD(int fd) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    DWORD flags = 0;
    return GetHandleInformation((HANDLE)s, &flags) ? !(flags & HANDLE_FLAG_INHERIT) : 0;
}

int craSocketSetFD(int fd, int cloexec) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    SetHandleInformation((HANDLE)s, HANDLE_FLAG_INHERIT, cloexec ? 0 : HANDLE_FLAG_INHERIT);
    return 0;
}

int craSocketGetNonBlock(int fd) {
    int nonBlock = 0;
    if (!lookupSocket(fd, NULL, &nonBlock)) return -1;
    return nonBlock;
}

int craSocketSetNonBlock(int fd, int nonBlock) {
    SOCKET s;
    if (!lookupSocket(fd, &s, NULL)) { errno = EBADF; return -1; }
    u_long mode = nonBlock ? 1 : 0;
    if (ioctlsocket(s, FIONBIO, &mode) == SOCKET_ERROR) {
        errno = wsaErrorToErrno(WSAGetLastError());
        return -1;
    }
    AcquireSRWLockExclusive(&craSocketLock);
    for (size_t i = 0; i < craSocketCount; i++) {
        if (craSockets[i].fd == fd) { craSockets[i].nonBlocking = nonBlock ? 1 : 0; break; }
    }
    ReleaseSRWLockExclusive(&craSocketLock);
    return 0;
}

int craGetAddrInfo(const char *node, const char *service, const CraAddrInfo *hints, CraAddrInfo **result) {
    if (!result) return EAI_FAIL;
    *result = NULL;
    ensureWinsock();
    struct addrinfo winHints;
    struct addrinfo *winHintsPtr = NULL;
    if (hints) {
        memset(&winHints, 0, sizeof(winHints));
        winHints.ai_flags = hints->ai_flags;
        winHints.ai_family = hints->ai_family;
        winHints.ai_socktype = hints->ai_socktype;
        winHints.ai_protocol = hints->ai_protocol;
        winHintsPtr = &winHints;
    }
    struct addrinfo *winList = NULL;
    int rc = getaddrinfo(node, service, winHintsPtr, &winList);
    if (rc != 0) return rc;
    CraAddrInfo *head = NULL;
    CraAddrInfo **tail = &head;
    for (struct addrinfo *cur = winList; cur; cur = cur->ai_next) {
        CraAddrInfo *nodeCopy = calloc(1, sizeof(*nodeCopy));
        if (!nodeCopy) {
            freeaddrinfo(winList);
            craFreeAddrInfo(head);
            return EAI_MEMORY;
        }
        nodeCopy->ai_flags = cur->ai_flags;
        nodeCopy->ai_family = cur->ai_family;
        nodeCopy->ai_socktype = cur->ai_socktype;
        nodeCopy->ai_protocol = cur->ai_protocol;
        nodeCopy->ai_addrlen = (uint32_t)cur->ai_addrlen;
        if (cur->ai_canonname) {
            size_t len = strlen(cur->ai_canonname) + 1;
            nodeCopy->ai_canonname = malloc(len);
            if (nodeCopy->ai_canonname) memcpy(nodeCopy->ai_canonname, cur->ai_canonname, len);
        }
        if (cur->ai_addr && cur->ai_addrlen > 0) {
            size_t allocSize = cur->ai_addrlen > sizeof(CraSockAddr) ? cur->ai_addrlen : sizeof(CraSockAddr);
            nodeCopy->ai_addr = calloc(1, allocSize);
            if (nodeCopy->ai_addr) memcpy(nodeCopy->ai_addr, cur->ai_addr, cur->ai_addrlen);
        }
        *tail = nodeCopy;
        tail = &nodeCopy->ai_next;
    }
    freeaddrinfo(winList);
    *result = head;
    return 0;
}

void craFreeAddrInfo(CraAddrInfo *list) {
    while (list) {
        CraAddrInfo *next = list->ai_next;
        free(list->ai_addr);
        free(list->ai_canonname);
        free(list);
        list = next;
    }
}

int craGetNameInfo(const CraSockAddr *sa, uint32_t salen, char *host, uint32_t hostlen, char *serv, uint32_t servlen, int flags) {
    ensureWinsock();
    return getnameinfo((const struct sockaddr *)sa, (socklen_t)salen, host, (DWORD)hostlen, serv, (DWORD)servlen, flags);
}
