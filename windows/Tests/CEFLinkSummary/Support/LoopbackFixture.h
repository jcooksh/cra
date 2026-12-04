#ifndef CRA_CEF_LOOPBACK_FIXTURE_H
#define CRA_CEF_LOOPBACK_FIXTURE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraCefFixture CraCefFixture;
CraCefFixture *craCefFixtureStart(uint16_t *port);
void craCefFixtureStop(CraCefFixture *fixture);
int32_t craCefFixtureCount(CraCefFixture *fixture, int32_t route);

typedef struct CraCefTestWindow CraCefTestWindow;
CraCefTestWindow *craCefTestWindowStart(void);
void craCefTestWindowStop(CraCefTestWindow *window);
int32_t craCefTestWindowIsForeground(CraCefTestWindow *window);
void craCefTestWindowShowResult(CraCefTestWindow *window, int32_t passed);

#ifdef __cplusplus
}
#endif

#endif
