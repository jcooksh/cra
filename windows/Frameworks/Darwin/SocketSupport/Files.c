#define WIN32_LEAN_AND_MEAN
#include "Files.h"
#include <windows.h>
#include <tlhelp32.h>
#include <fcntl.h>
#include <errno.h>
#include <io.h>
#include <sys/stat.h>

#include <stdlib.h>
#include <stdio.h>
#include <string.h>

struct CraDIR {
    HANDLE find;
    WIN32_FIND_DATAW data;
    CraDirent entry;
    int first;
};

static wchar_t *wide(const char *path, int extra) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    if (count <= 0) return NULL;
    wchar_t *s = calloc((size_t)count + extra, sizeof(*s));
    if (s && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, s, count)) {
        free(s); return NULL;
    }
    return s;
}

CraDIR *craOpenDirectory(const char *path) {
    if (!path || !*path) return NULL;
    wchar_t *pattern = wide(path, 2);
    if (!pattern) return NULL;
    size_t n = wcslen(pattern);
    if (pattern[n-1] != L'/' && pattern[n-1] != L'\\') pattern[n++] = L'\\';
    pattern[n] = L'*';
    CraDIR *dir = calloc(1, sizeof(*dir));
    if (dir) {
        dir->find = FindFirstFileW(pattern, &dir->data);
        dir->first = 1;
        if (dir->find == INVALID_HANDLE_VALUE) { free(dir); dir = NULL; }
    }
    free(pattern);
    return dir;
}
CraDirent *craReadDirectory(CraDIR *dir) {
    if (!dir || (!dir->first && !FindNextFileW(dir->find, &dir->data))) return NULL;
    dir->first = 0;
    int count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, dir->data.cFileName, -1,
                                    dir->entry.d_name, sizeof(dir->entry.d_name), NULL, NULL);
    if (count < 1) return NULL;
    dir->entry.d_namlen = (uint16_t)(count - 1);
    DWORD attributes = dir->data.dwFileAttributes;
    dir->entry.d_type = (attributes & FILE_ATTRIBUTE_REPARSE_POINT) ? 10 :
                        (attributes & FILE_ATTRIBUTE_DIRECTORY) ? 4 : 8;
    return &dir->entry;
}
int craCloseDirectory(CraDIR *dir) {
    if (!dir) return -1;
    BOOL closed = FindClose(dir->find);
    free(dir);
    return closed ? 0 : -1;
}

static char *resolvedHandlePath(HANDLE handle) {
    DWORD needed = GetFinalPathNameByHandleW(handle, NULL, 0, FILE_NAME_NORMALIZED);
    if (!needed) return NULL;
    wchar_t *path = calloc((size_t)needed + 1, sizeof(*path));
    if (!path) return NULL;
    DWORD len = GetFinalPathNameByHandleW(handle, path, needed + 1, FILE_NAME_NORMALIZED);
    if (!len || len > needed) { free(path); return NULL; }
    const wchar_t *start = path;
    if (wcsncmp(path, L"\\\\?\\UNC\\", 8) == 0) { path[6] = L'\\'; start = path + 6; }
    else if (wcsncmp(path, L"\\\\?\\", 4) == 0 && path[5] == L':') start = path + 4;
    int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, start, -1, NULL, 0, NULL, NULL);
    char *out = bytes > 0 ? malloc((size_t)bytes) : NULL;
    if (out && !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, start, -1, out, bytes, NULL, NULL)) {
        free(out); out = NULL;
    }
    free(path);
    return out;
}
char *craRealPath(const char *path) {
    wchar_t *p = wide(path, 0);
    if (!p) return NULL;
    HANDLE h = CreateFileW(p, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                           OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    free(p);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    char *out = resolvedHandlePath(h);
    CloseHandle(h);
    return out;
}

static int winErrorToErrno(DWORD err) {
    switch (err) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_INVALID_DRIVE:
    case ERROR_MOD_NOT_FOUND: return ENOENT;
    case ERROR_ACCESS_DENIED:
    case ERROR_SHARING_VIOLATION: return EACCES;
    case ERROR_FILE_EXISTS:
    case ERROR_ALREADY_EXISTS: return EEXIST;
    case ERROR_DIRECTORY: return ENOTDIR;
    case ERROR_DIR_NOT_EMPTY: return ENOTEMPTY;
    case ERROR_LOCK_VIOLATION: return EWOULDBLOCK;
    case ERROR_INVALID_HANDLE: return EBADF;
    case ERROR_NOT_ENOUGH_MEMORY:
    case ERROR_OUTOFMEMORY: return ENOMEM;
    case ERROR_TOO_MANY_OPEN_FILES: return EMFILE;
    case ERROR_CANT_RESOLVE_FILENAME: return ELOOP;
    default: return EIO;
    }
}

int craOpenFileEx(const char *path, int flags, uint16_t mode) {
    if (!path || !*path) { errno = EINVAL; return -1; }
    int isNull = strcmp(path, "/dev/null") == 0;
    wchar_t *p = wide(isNull ? "NUL" : path, 0);
    if (!p) { errno = EINVAL; return -1; }
    if (!isNull && (flags & (CraOpenDirectory | CraOpenEvtonly))) {
        DWORD openFlags = FILE_FLAG_BACKUP_SEMANTICS;
        if (flags & CraOpenNoFollow) openFlags |= FILE_FLAG_OPEN_REPARSE_POINT;
        DWORD access = FILE_LIST_DIRECTORY | SYNCHRONIZE;
        HANDLE h = CreateFileW(p, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               NULL, OPEN_EXISTING, openFlags, NULL);
        if (h == INVALID_HANDLE_VALUE && (flags & CraOpenEvtonly) && GetLastError() == ERROR_ACCESS_DENIED) {
            h = CreateFileW(p, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                            NULL, OPEN_EXISTING, openFlags, NULL);
        }
        DWORD err = GetLastError();
        free(p);
        if (h == INVALID_HANDLE_VALUE) { errno = winErrorToErrno(err); return -1; }
        BY_HANDLE_FILE_INFORMATION info;
        if (!GetFileInformationByHandle(h, &info)) {
            err = GetLastError();
            CloseHandle(h);
            errno = winErrorToErrno(err);
            return -1;
        }
        if ((flags & CraOpenNoFollow) && (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
            CloseHandle(h);
            errno = ELOOP;
            return -1;
        }
        if ((flags & CraOpenDirectory) && !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
            CloseHandle(h);
            errno = ENOTDIR;
            return -1;
        }
        if (flags & _O_NOINHERIT) SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
        int fd = _open_osfhandle((intptr_t)h, _O_RDONLY | (flags & _O_NOINHERIT));
        if (fd < 0) CloseHandle(h);
        return fd;
    }
    if (!isNull && (flags & CraOpenNoFollow)) {
        DWORD attrs = GetFileAttributesW(p);
        if (attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_REPARSE_POINT)) {
            free(p);
            errno = ELOOP;
            return -1;
        }
    }
    int crtFlags = flags & ~(CraOpenNonBlock | CraOpenNoFollow | CraOpenDirectory | CraOpenEvtonly);
    if (!isNull && !(crtFlags & (_O_TEXT | _O_WTEXT | _O_U16TEXT | _O_U8TEXT))) crtFlags |= _O_BINARY;
    int pmode = (!(crtFlags & _O_CREAT) || (mode & 0200)) ? (_S_IREAD | _S_IWRITE) : _S_IREAD;
    int fd = _wopen(p, crtFlags, pmode);
    free(p);
    return fd;
}

int craOpenFile(const char *path, int flags) {
    return craOpenFileEx(path, flags, 0666);
}

static void __cdecl returnError(const wchar_t *a, const wchar_t *b, const wchar_t *c,
                                unsigned int line, uintptr_t reserved) {
    (void)a; (void)b; (void)c; (void)line; (void)reserved;
}
static HANDLE descriptorHandle(int fd) {
    // The UCRT invalid-parameter handler would abort on a free descriptor.
    // BSD fcntl instead reports EBADF; only change this one thread during lookup.
    _invalid_parameter_handler old = _set_thread_local_invalid_parameter_handler(returnError);
    intptr_t handle = _get_osfhandle(fd);
    _set_thread_local_invalid_parameter_handler(old);
    return (HANDLE)handle;
}

int craDescriptorFlags(int fd, int op, int arg) {
    HANDLE handle = descriptorHandle(fd);
    if (handle == INVALID_HANDLE_VALUE || handle == (HANDLE)(intptr_t)-2) { errno = EBADF; return -1; }
    DWORD flags;
    if (op == CraGetFD) return GetHandleInformation(handle, &flags) ? !(flags & HANDLE_FLAG_INHERIT) : -1;
    if (op == CraSetFD) return SetHandleInformation(handle, HANDLE_FLAG_INHERIT, arg & 1 ? 0 : HANDLE_FLAG_INHERIT) ? 0 : -1;
    if (op == CraGetFL || op == CraSetFL) return 0;
    if (op != CraDupCloseExec || arg < 0 || arg >= _getmaxstdio()) { errno = EINVAL; return -1; }

    int *held = calloc((size_t)arg + 1, sizeof(*held));
    if (!held) return -1;
    int count = 0, result = -1;
    for (;;) {
        HANDLE dup;
        if (!DuplicateHandle(GetCurrentProcess(), handle, GetCurrentProcess(), &dup, 0, FALSE, DUPLICATE_SAME_ACCESS)) break;
        int next = _open_osfhandle((intptr_t)dup, _O_BINARY | _O_NOINHERIT);
        if (next < 0) { CloseHandle(dup); break; }
        if (next >= arg) { result = next; break; }
        held[count++] = next;
    }
    while (count) _close(held[--count]);
    free(held);
    return result;
}
int craDescriptorPath(int fd, char *buffer) {
    char *path = resolvedHandlePath(descriptorHandle(fd));
    if (!path) return -1;
    size_t len = strlen(path);
    int ok = len < CraMaxPath;
    if (ok) memcpy(buffer, path, len + 1);
    free(path);
    return ok ? 0 : -1;
}
int craFsync(int fd) {
    HANDLE handle = descriptorHandle(fd);
    if (handle == INVALID_HANDLE_VALUE || handle == (HANDLE)(intptr_t)-2) { errno = EBADF; return -1; }
    return _commit(fd);
}
int craFchmod(int fd, uint16_t mode) {
    (void)mode;
    HANDLE handle = descriptorHandle(fd);
    if (handle == INVALID_HANDLE_VALUE || handle == (HANDLE)(intptr_t)-2) { errno = EBADF; return -1; }
    return 0;
}
int craFlock(int fd, int operation) {
    HANDLE handle = descriptorHandle(fd);
    if (handle == INVALID_HANDLE_VALUE || handle == (HANDLE)(intptr_t)-2) { errno = EBADF; return -1; }
    OVERLAPPED ov;
    memset(&ov, 0, sizeof(ov));
    if (operation & 8) {
        if (!UnlockFileEx(handle, 0, MAXDWORD, MAXDWORD, &ov)) {
            DWORD err = GetLastError();
            if (err != ERROR_NOT_LOCKED) { errno = winErrorToErrno(err); return -1; }
        }
        return 0;
    }
    DWORD flags = 0;
    if (operation & 2) flags |= LOCKFILE_EXCLUSIVE_LOCK;
    if (operation & 4) flags |= LOCKFILE_FAIL_IMMEDIATELY;
    if (!LockFileEx(handle, flags, 0, MAXDWORD, MAXDWORD, &ov)) {
        errno = winErrorToErrno(GetLastError());
        return -1;
    }
    return 0;
}
int craMkdir(const char *path) {
    wchar_t *w = wide(path, 0);
    if (!w) { errno = EINVAL; return -1; }
    BOOL ok = CreateDirectoryW(w, NULL);
    DWORD err = GetLastError();
    free(w);
    if (!ok) { errno = winErrorToErrno(err); return -1; }
    return 0;
}
int craUnlinkPath(const char *path, int isDirectory) {
    wchar_t *w = wide(path, 0);
    if (!w) { errno = EINVAL; return -1; }
    BOOL ok = isDirectory ? RemoveDirectoryW(w) : DeleteFileW(w);
    DWORD err = GetLastError();
    free(w);
    if (!ok) { errno = winErrorToErrno(err); return -1; }
    return 0;
}
int craRenamePath(const char *oldPath, const char *newPath) {
    wchar_t *wOld = wide(oldPath, 0);
    wchar_t *wNew = wide(newPath, 0);
    if (!wOld || !wNew) { free(wOld); free(wNew); errno = EINVAL; return -1; }
    BOOL ok = MoveFileExW(wOld, wNew, MOVEFILE_REPLACE_EXISTING);
    DWORD err = GetLastError();
    free(wOld);
    free(wNew);
    if (!ok) { errno = winErrorToErrno(err); return -1; }
    return 0;
}
int craInspectReparsePoint(const char *path, uint32_t *reparseTag) {
    if (reparseTag) *reparseTag = 0;
    if (!path || !*path) { errno = ENOENT; return -1; }
    wchar_t *w = wide(path, 0);
    if (!w) { errno = EINVAL; return -1; }
    size_t len = wcslen(w);
    while (len > 1 && (w[len - 1] == L'/' || w[len - 1] == L'\\')) {
        if (len == 3 && w[1] == L':') break;
        w[--len] = L'\0';
    }
    WIN32_FIND_DATAW data;
    HANDLE find = FindFirstFileW(w, &data);
    if (find != INVALID_HANDLE_VALUE) {
        FindClose(find);
        free(w);
        if (data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
            if (reparseTag) *reparseTag = data.dwReserved0;
            return 1;
        }
        return 0;
    }
    DWORD attrs = GetFileAttributesW(w);
    DWORD err = GetLastError();
    free(w);
    if (attrs == INVALID_FILE_ATTRIBUTES) { errno = winErrorToErrno(err); return -1; }
    return (attrs & FILE_ATTRIBUTE_REPARSE_POINT) ? 1 : 0;
}
int craStatPath(const char *path, void *statBuffer, size_t statSize) {
    if (!path || !*path || !statBuffer || statSize != sizeof(struct _stat64i32)) { errno = EINVAL; return -1; }
    wchar_t *w = wide(path, 0);
    if (!w) { errno = EINVAL; return -1; }
    struct _stat64i32 st;
    int rc = _wstat64i32(w, &st);
    free(w);
    if (rc == 0) memcpy(statBuffer, &st, sizeof(st));
    return rc;
}
void *craMemMem(const void *text, size_t textSize, const void *needle, size_t needleSize) {
    if (!needleSize) return (void *)text;
    if (needleSize > textSize || !text || !needle) return NULL;
    const unsigned char *p = text;
    const unsigned char first = *(const unsigned char *)needle;
    for (size_t n = textSize - needleSize + 1; n; ) {
        const unsigned char *next = memchr(p, first, n);
        if (!next) return NULL;
        if (memcmp(next, needle, needleSize) == 0) return (void *)next;
        n -= (size_t)(next - p) + 1;
        p = next + 1;
    }
    return NULL;
}

int32_t craParentPid(int32_t pid) {
    if (pid <= 0) return -1;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return -1;
    PROCESSENTRY32W entry;
    entry.dwSize = sizeof(entry);
    int32_t parent = -1;
    if (Process32FirstW(snap, &entry)) {
        do {
            if ((int32_t)entry.th32ProcessID == pid) {
                parent = (int32_t)entry.th32ParentProcessID;
                break;
            }
        } while (Process32NextW(snap, &entry));
    }
    CloseHandle(snap);
    return parent;
}

int32_t craProcessPath(int32_t pid, char *buffer, uint32_t capacity) {
    if (pid <= 0 || !buffer || capacity == 0) return 0;
    HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
    if (!proc) return 0;
    DWORD wlen = 32768;
    wchar_t *wbuf = calloc((size_t)wlen, sizeof(*wbuf));
    if (!wbuf) { CloseHandle(proc); return 0; }
    int32_t written = 0;
    if (QueryFullProcessImageNameW(proc, 0, wbuf, &wlen) && wlen > 0) {
        int bytes = WideCharToMultiByte(CP_UTF8, 0, wbuf, (int)wlen, buffer, (int)capacity - 1, NULL, NULL);
        if (bytes > 0) {
            buffer[bytes] = '\0';
            written = (int32_t)bytes;
        }
    }
    free(wbuf);
    CloseHandle(proc);
    return written;
}

int32_t craListChildPids(int32_t ppid, int32_t *buffer, int32_t capacity) {
    if (ppid <= 0 || !buffer || capacity <= 0) return 0;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 0;
    PROCESSENTRY32W entry;
    entry.dwSize = sizeof(entry);
    int32_t count = 0;
    if (Process32FirstW(snap, &entry)) {
        do {
            if ((int32_t)entry.th32ParentProcessID == ppid && entry.th32ProcessID != 0) {
                if (count < capacity) buffer[count++] = (int32_t)entry.th32ProcessID;
            }
        } while (Process32NextW(snap, &entry));
    }
    CloseHandle(snap);
    return count;
}

int craKillProcess(int32_t pid, int sig) {
    if (pid <= 0) { errno = EINVAL; return -1; }
    DWORD access = sig == 0 ? PROCESS_QUERY_LIMITED_INFORMATION : (PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION);
    HANDLE proc = OpenProcess(access, FALSE, (DWORD)pid);
    if (!proc) { errno = ESRCH; return -1; }
    int result = 0;
    if (sig != 0) {
        if (!TerminateProcess(proc, (UINT)(128 + sig))) {
            errno = winErrorToErrno(GetLastError());
            result = -1;
        }
    }
    CloseHandle(proc);
    return result;
}

typedef struct {
    int32_t pid;
    HANDLE handle;
} CraSpawnedChild;

static SRWLOCK craSpawnLock = SRWLOCK_INIT;
static CraSpawnedChild *craSpawned = NULL;
static size_t craSpawnedCount = 0;
static size_t craSpawnedCap = 0;

static void recordSpawnedChild(int32_t pid, HANDLE handle) {
    AcquireSRWLockExclusive(&craSpawnLock);
    if (craSpawnedCount == craSpawnedCap) {
        size_t nextCap = craSpawnedCap ? craSpawnedCap * 2 : 16;
        CraSpawnedChild *next = realloc(craSpawned, nextCap * sizeof(*next));
        if (next) { craSpawned = next; craSpawnedCap = nextCap; }
    }
    if (craSpawnedCount < craSpawnedCap) {
        craSpawned[craSpawnedCount].pid = pid;
        craSpawned[craSpawnedCount].handle = handle;
        craSpawnedCount++;
    } else {
        CloseHandle(handle);
    }
    ReleaseSRWLockExclusive(&craSpawnLock);
}

static HANDLE findSpawnedChild(int32_t pid, int remove) {
    HANDLE found = NULL;
    AcquireSRWLockExclusive(&craSpawnLock);
    for (size_t i = 0; i < craSpawnedCount; i++) {
        if (craSpawned[i].pid == pid) {
            found = craSpawned[i].handle;
            if (remove) craSpawned[i] = craSpawned[--craSpawnedCount];
            break;
        }
    }
    ReleaseSRWLockExclusive(&craSpawnLock);
    return found;
}

static int appendWideQuoted(wchar_t **buf, size_t *len, size_t *cap, const wchar_t *arg, int addSpace) {
    size_t argLen = wcslen(arg);
    size_t needed = *len + (addSpace ? 1 : 0) + argLen * 2 + 4;
    if (needed > *cap) {
        size_t nextCap = *cap ? *cap * 2 : 256;
        while (nextCap < needed) nextCap *= 2;
        wchar_t *next = realloc(*buf, nextCap * sizeof(wchar_t));
        if (!next) return 0;
        *buf = next;
        *cap = nextCap;
    }
    if (addSpace) (*buf)[(*len)++] = L' ';
    (*buf)[(*len)++] = L'"';
    size_t backslashes = 0;
    for (size_t i = 0; i < argLen; i++) {
        if (arg[i] == L'\\') {
            backslashes++;
        } else if (arg[i] == L'"') {
            for (size_t b = 0; b < backslashes * 2 + 1; b++) (*buf)[(*len)++] = L'\\';
            (*buf)[(*len)++] = L'"';
            backslashes = 0;
        } else {
            for (size_t b = 0; b < backslashes; b++) (*buf)[(*len)++] = L'\\';
            backslashes = 0;
            (*buf)[(*len)++] = arg[i];
        }
    }
    for (size_t b = 0; b < backslashes * 2; b++) (*buf)[(*len)++] = L'\\';
    (*buf)[(*len)++] = L'"';
    (*buf)[*len] = L'\0';
    return 1;
}

int craSpawnProcess(const char *path, char *const argv[], int stdoutNull, int stderrNull, int32_t *outPid) {
    if (!path || !*path) return EINVAL;
    wchar_t *wPath = wide(path, 0);
    if (!wPath) return EINVAL;
    wchar_t *cmd = NULL;
    size_t cmdLen = 0, cmdCap = 0;
    int built = 1;
    if (argv && argv[0]) {
        for (size_t i = 0; argv[i] != NULL; i++) {
            wchar_t *wArg = wide(argv[i], 0);
            if (!wArg || !appendWideQuoted(&cmd, &cmdLen, &cmdCap, wArg, i > 0)) {
                free(wArg);
                built = 0;
                break;
            }
            free(wArg);
        }
    } else {
        built = appendWideQuoted(&cmd, &cmdLen, &cmdCap, wPath, 0);
    }
    if (!built) {
        free(wPath);
        free(cmd);
        return ENOMEM;
    }
    STARTUPINFOW si;
    memset(&si, 0, sizeof(si));
    si.cb = sizeof(si);
    HANDLE nulHandle = INVALID_HANDLE_VALUE;
    BOOL inherit = FALSE;
    if (stdoutNull || stderrNull) {
        SECURITY_ATTRIBUTES sa;
        memset(&sa, 0, sizeof(sa));
        sa.nLength = sizeof(sa);
        sa.bInheritHandle = TRUE;
        nulHandle = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, NULL);
        if (nulHandle != INVALID_HANDLE_VALUE) {
            si.dwFlags |= STARTF_USESTDHANDLES;
            si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
            si.hStdOutput = stdoutNull ? nulHandle : GetStdHandle(STD_OUTPUT_HANDLE);
            si.hStdError = stderrNull ? nulHandle : GetStdHandle(STD_ERROR_HANDLE);
            inherit = TRUE;
        }
    }
    PROCESS_INFORMATION pi;
    memset(&pi, 0, sizeof(pi));
    BOOL ok = CreateProcessW(wPath, cmd, NULL, NULL, inherit, CREATE_NO_WINDOW, NULL, NULL, &si, &pi);
    DWORD err = GetLastError();
    if (nulHandle != INVALID_HANDLE_VALUE) CloseHandle(nulHandle);
    free(wPath);
    free(cmd);
    if (!ok) return winErrorToErrno(err);
    CloseHandle(pi.hThread);
    int32_t childPid = (int32_t)pi.dwProcessId;
    recordSpawnedChild(childPid, pi.hProcess);
    if (outPid) *outPid = childPid;
    return 0;
}

int32_t craWaitPid(int32_t pid, int32_t *status, int noHang) {
    if (pid <= 0) { errno = ECHILD; return -1; }
    int owned = 1;
    HANDLE handle = findSpawnedChild(pid, 0);
    if (!handle) {
        owned = 0;
        handle = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
        if (!handle) { errno = ECHILD; return -1; }
    }
    DWORD wait = WaitForSingleObject(handle, noHang ? 0 : INFINITE);
    if (wait == WAIT_TIMEOUT) {
        if (!owned) CloseHandle(handle);
        return 0;
    }
    if (wait == WAIT_OBJECT_0) {
        DWORD code = 0;
        GetExitCodeProcess(handle, &code);
        if (status) *status = (int32_t)((code & 0xFF) << 8);
        if (owned) {
            HANDLE removed = findSpawnedChild(pid, 1);
            if (removed) CloseHandle(removed);
        } else {
            CloseHandle(handle);
        }
        return pid;
    }
    if (!owned) CloseHandle(handle);
    errno = ECHILD;
    return -1;
}

void *craDLOpen(const char *path) {
    if (!path) return (void *)GetModuleHandleW(NULL);
    wchar_t *w = wide(path, 0);
    if (!w) return NULL;
    HMODULE mod = LoadLibraryW(w);
    free(w);
    return (void *)mod;
}

void *craDLSym(void *handle, const char *symbol) {
    if (!symbol) return NULL;
    HMODULE mod = (!handle || handle == (void *)(intptr_t)-2 || handle == (void *)(intptr_t)-3)
        ? GetModuleHandleW(NULL) : (HMODULE)handle;
    if (!mod) return NULL;
    return (void *)(uintptr_t)GetProcAddress(mod, symbol);
}

int craDLClose(void *handle) {
    if (!handle || handle == (void *)(intptr_t)-2 || handle == (void *)(intptr_t)-3) return 0;
    return FreeLibrary((HMODULE)handle) ? 0 : -1;
}
