#ifndef CRA_SANDBOX_INSTALL_ACCESS_H_
#define CRA_SANDBOX_INSTALL_ACCESS_H_

#include <stdint.h>

// Ensures Chromium's install-file capabilities can read and execute this
// installed version. Returns a Win32 error code or ERROR_SUCCESS.
uint32_t CraEnsureSandboxInstallAccess(const uint16_t *directory);

#endif
