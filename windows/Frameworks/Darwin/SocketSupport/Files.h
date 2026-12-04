#ifndef CRA_DARWIN_FILES_H
#define CRA_DARWIN_FILES_H
#include <stdint.h>
#include <stddef.h>

enum { CraMaxPath = 131072, CraGetFD = 1, CraSetFD = 2, CraDupCloseExec = 3, CraGetPath = 4 };
typedef struct { uint16_t d_namlen; uint8_t d_type; char d_name[1024]; } CraDirent;
typedef struct CraDIR CraDIR;

CraDIR *craOpenDirectory(const char *path);
CraDirent *craReadDirectory(CraDIR *dir);
int craCloseDirectory(CraDIR *dir);
char *craRealPath(const char *path);
int craOpenFile(const char *path, int flags);
int craDescriptorFlags(int fd, int op, int arg);
int craDescriptorPath(int fd, char *buffer);
void *craMemMem(const void *text, size_t textSize, const void *needle, size_t needleSize);
#endif
