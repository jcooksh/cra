#ifndef CRA_WIN_NOTIFICATIONS_H
#define CRA_WIN_NOTIFICATIONS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* COM may deliver on a different thread. Copy the borrowed UTF-16 argument
   before returning and dispatch without waiting for the application thread. */
typedef void (*CraToastActivation)(const uint16_t *argument);

/* Call start, setting, show and stop on one application thread. Path must be
   the absolute, stable executable used for COM activation. Returns HRESULT. */
int32_t CraNotificationsStart(const uint16_t *exe, const uint16_t *aumid,
                              const uint16_t *activatorClsid, const uint16_t *displayName,
                              CraToastActivation callback);
void CraNotificationsStop(void);
/* Windows NotificationSetting: 0 enabled, 1–4 disabled, negative HRESULT on failure.
   ERROR_NOT_FOUND can mean Windows has yet to receive the app's first toast. */
int32_t CraNotificationsSetting(void);
/* Tag and group each hold up to 64 UTF-16 code units. Suppression retains a
   silent Action Center entry. Returns HRESULT. */
int32_t CraNotificationsShow(const uint16_t *tag, const uint16_t *group,
                             const uint16_t *title, const uint16_t *body,
                             const uint16_t *activation, bool suppressPopup);
/* Removes our registration and history only if the identities and executable match. */
int32_t CraNotificationsUninstall(const uint16_t *exe, const uint16_t *aumid,
                                  const uint16_t *activatorClsid);

#ifdef __cplusplus
}
#endif

#endif
