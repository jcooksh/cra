#ifndef CRA_PREFERENCE_JSON_H_
#define CRA_PREFERENCE_JSON_H_

#include <optional>
#include <string>
#include <string_view>

#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/values.h"
#include "components/prefs/pref_service.h"

namespace cra {

inline std::optional<std::string> ReadPreferenceJSON(PrefService& prefs,
                                                     const std::string& key) {
  const auto* pref = prefs.FindPreference(key);
  if (!pref) {
    return std::nullopt;
  }
  std::string json;
  if (!base::JSONWriter::Write(*pref->GetValue(), &json)) {
    return std::nullopt;
  }
  return json;
}

// A reset restores Chromium's default. Managed preferences and values of the
// wrong JSON type have the same behavior in both native browser hosts.
inline bool UpdatePreferenceJSON(PrefService& prefs,
                                 const std::string& key,
                                 std::optional<std::string_view> json) {
  const auto* pref = prefs.FindPreference(key);
  if (!pref || !pref->IsUserModifiable()) {
    return false;
  }
  if (!json) {
    prefs.ClearPref(key);
    return true;
  }
  auto value = base::JSONReader::Read(*json, base::JSON_PARSE_RFC);
  if (!value || value->type() != pref->GetType()) {
    return false;
  }
  prefs.Set(key, *value);
  return true;
}

}  // namespace cra

#endif  // CRA_PREFERENCE_JSON_H_
