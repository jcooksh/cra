#define WIN32_LEAN_AND_MEAN
#include "Files.h"
#include <windows.h>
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

int craOpenFile(const char *path, int flags) {
    wchar_t *p = wide(strcmp(path, "/dev/null") == 0 ? "NUL" : path, 0);
    if (!p) return -1;
    int fd = _wopen(p, flags, _S_IREAD | _S_IWRITE);
    free(p);
    return fd;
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
    if (handle == INVALID_HANDLE_VALUE || handle == (HANDLE)(intptr_t)-2) return -1;
    DWORD flags;
    if (op == CraGetFD) return GetHandleInformation(handle, &flags) ? !(flags & HANDLE_FLAG_INHERIT) : -1;
    if (op == CraSetFD) return SetHandleInformation(handle, HANDLE_FLAG_INHERIT, arg & 1 ? 0 : HANDLE_FLAG_INHERIT) ? 0 : -1;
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
