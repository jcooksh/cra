#ifndef CRA_CARBON_PROBE_H
#define CRA_CARBON_PROBE_H
#include <stdint.h>
int craCarbonProbeOpen(void);
void craCarbonProbeTitle(const uint16_t *title);
int craCarbonProbeReady(void);
int craCarbonProbePump(unsigned milliseconds);
int craCarbonProbeSendKeys(void);
void craCarbonProbeClose(void);
#endif
