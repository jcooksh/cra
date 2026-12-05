#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t created, cpuNs;
    int64_t footprint, diskRead, diskWrite;
} CraProcessMetricsReading;

int craReadProcessMetrics(uint32_t pid, CraProcessMetricsReading *reading);
enum CraHelperRole { CraRoleUnknown, CraRoleBrowser, CraRoleRenderer, CraRoleGPU, CraRoleUtility, CraRoleAudio };
enum CraHelperRole craChromiumProcessRole(uint32_t pid, uint64_t expectedCreationTime);

#ifdef __cplusplus
}
#endif
