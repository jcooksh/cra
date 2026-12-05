#ifndef CRA_PROFILE_PRIVACY_H_
#define CRA_PROFILE_PRIVACY_H_

#include "components/prefs/pref_service.h"

namespace cra {

// Settings ▸ Privacy ▸ "Always use secure connections" is Chrome's HTTPS-First in Balanced Mode
// ("Warn you for insecure public sites"), not its strict mode (GitHub #625): an address on the
// user's own network (192.168…, 10…, Tailscale's 100.64.0.0/10, a .local or single-label name)
// can't get a public certificate, so it loads over HTTP without the full-page warning, as in Arc
// and in Chrome's default. Public sites still upgrade and warn. Both prefs are written, so Chrome's
// own heuristics never turn a mode on by themselves.
inline void ApplyHttpsFirst(PrefService* prefs, bool enabled) {
  prefs->SetBoolean("https_only_mode_enabled", false);
  prefs->SetBoolean("https_first_balanced_mode_enabled", enabled);
}

// Cra's own pref (patches/cra-prefs.patch), read by fingerprinting-protection.patch: pages get a seed for the
// profile and launch, and Blink noises canvas, WebGL and offline audio readback with it.
inline constexpr char kFingerprintingProtection[] = "cra.fingerprinting_protection";

inline void ApplyFingerprintingProtection(PrefService* prefs, bool enabled) {
  if (prefs->FindPreference(kFingerprintingProtection)) {
    prefs->SetBoolean(kFingerprintingProtection, enabled);
  }
}

}  // namespace cra

#endif  // CRA_PROFILE_PRIVACY_H_
