#ifndef CRA_CEF_TRANSPORT_H
#define CRA_CEF_TRANSPORT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { CraCefFrameMaxWidth = 1600, CraCefFrameMaxHeight = 1000 };
typedef struct CraCefFrame CraCefFrame;
typedef struct {
    uint64_t sequence;
    int32_t width;
    int32_t height;
    void *pixels; /* The caller owns these bytes and frees them with the C allocator. */
} CraCefFrameSnapshot;

CraCefFrame *craCefFrameCreate(const uint16_t *sessionKey);
CraCefFrame *craCefFrameOpenWriter(const uint16_t *sessionKey);
void craCefFrameRelease(CraCefFrame *frame);
int craCefFrameWrite(CraCefFrame *frame, const void *pixels, int32_t width, int32_t height);
int craCefFrameRead(CraCefFrame *frame, uint64_t after, CraCefFrameSnapshot *snapshot);

typedef struct CraCefProcess CraCefProcess;
CraCefProcess *craCefProcessStart(const uint16_t *helper, const uint16_t *directory,
                                 const uint16_t *sessionKey, uint16_t fixturePort);
void craCefProcessSetTimeout(CraCefProcess *process, uint32_t milliseconds);
int craCefProcessIsRunning(CraCefProcess *process);
void craCefProcessRelease(CraCefProcess *process);

#ifdef __cplusplus
}
#endif

#endif
