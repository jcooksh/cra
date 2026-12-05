#ifndef CRA_SECURE_DNS_H_
#define CRA_SECURE_DNS_H_

#include <optional>
#include <string>

#include "components/prefs/pref_service.h"

namespace cra {

inline constexpr char kDnsMode[] = "dns_over_https.mode";
inline constexpr char kDnsTemplates[] = "dns_over_https.templates";

inline std::optional<std::string> ReadSecureDNS(const PrefService& local, const char* name) {
  const auto* pref = local.FindPreference(name);
  if (!pref || !pref->GetValue()->is_string()) return std::nullopt;
  return pref->GetValue()->GetString();
}

inline bool SecureDNSManaged(const PrefService& local) {
  for (const char* name : {kDnsMode, kDnsTemplates}) {
    const auto* pref = local.FindPreference(name);
    if (pref && !pref->IsUserModifiable()) return true;
  }
  return false;
}

inline bool WriteSecureDNS(PrefService& local, const std::string& mode, const std::string& templates) {
  if (SecureDNSManaged(local) || !local.FindPreference(kDnsMode) || !local.FindPreference(kDnsTemplates)) {
    return false;
  }
  // Never leave secure mode without its provider between the two notifications.
  if (mode == "secure") {
    local.SetString(kDnsTemplates, templates);
    local.SetString(kDnsMode, mode);
  } else {
    local.SetString(kDnsMode, mode);
    local.SetString(kDnsTemplates, templates);
  }
  return true;
}

}  // namespace cra

#endif  // CRA_SECURE_DNS_H_
