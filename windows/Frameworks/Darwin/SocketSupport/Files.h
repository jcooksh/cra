#ifndef CRA_DARWIN_FILES_H
#define CRA_DARWIN_FILES_H
#include <stdint.h>
#include <stddef.h>

enum {
    CraMaxPath = 131072,
    CraGetFD = 1,
    CraSetFD = 2,
    CraDupCloseExec = 3,
    CraGetPath = 4,
    CraGetFL = 5,
    CraSetFL = 6,
    CraOpenNonBlock = 0x00100000,
    CraOpenNoFollow = 0x00200000,
    CraOpenDirectory = 0x00400000,
    CraOpenEvtonly = 0x00800000
};
typedef struct { uint16_t d_namlen; uint8_t d_type; char d_name[1024]; } CraDirent;
typedef struct CraDIR CraDIR;
typedef struct { char vip_path[1024]; } CraVnodeInfoPath;
typedef struct { CraVnodeInfoPath pvi_cdir; CraVnodeInfoPath pvi_rdir; } CraProcVnodePathInfo;

CraDIR *craOpenDirectory(const char *path);
CraDirent *craReadDirectory(CraDIR *dir);
int craCloseDirectory(CraDIR *dir);
char *craRealPath(const char *path);
int craOpenFile(const char *path, int flags);
int craOpenFileEx(const char *path, int flags, uint16_t mode);
int craDescriptorFlags(int fd, int op, int arg);
int craDescriptorPath(int fd, char *buffer);
int craFsync(int fd);
int craFchmod(int fd, uint16_t mode);
int craFlock(int fd, int operation);
int craMkdir(const char *path);
int craUnlinkPath(const char *path, int isDirectory);
int craRenamePath(const char *oldPath, const char *newPath);
int craInspectReparsePoint(const char *path, uint32_t *reparseTag);
int craStatPath(const char *path, void *statBuffer, size_t statSize);
void *craMemMem(const void *text, size_t textSize, const void *needle, size_t needleSize);

int32_t craParentPid(int32_t pid);
int32_t craProcessPath(int32_t pid, char *buffer, uint32_t capacity);
int32_t craListChildPids(int32_t ppid, int32_t *buffer, int32_t capacity);
int craKillProcess(int32_t pid, int sig);
int craSpawnProcess(const char *path, char *const argv[], int stdoutNull, int stderrNull, int32_t *outPid);
int32_t craWaitPid(int32_t pid, int32_t *status, int noHang);

void *craDLOpen(const char *path);
void *craDLSym(void *handle, const char *symbol);
int craDLClose(void *handle);
#endif
