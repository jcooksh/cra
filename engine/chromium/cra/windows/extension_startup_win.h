#ifndef CRA_WINDOWS_EXTENSION_STARTUP_WIN_H_
#define CRA_WINDOWS_EXTENSION_STARTUP_WIN_H_

#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace cra {

using HostedExtensionScope = std::vector<std::wstring>;

// ExtensionProfiles encodes one scope per ordered installation path. A blank
// scope explicitly excludes every profile. Only '*' opts into every profile.
inline std::optional<HostedExtensionScope> ParseHostedExtensionScope(
    std::wstring_view text) {
  if (text == L"*") {
    return HostedExtensionScope{L"*"};
  }
  HostedExtensionScope scope;
  if (text.empty()) {
    return scope;
  }
  for (;;) {
    const size_t separator = text.find(L'|');
    const auto name = text.substr(0, separator);
    constexpr std::wstring_view kPrefix = L"Profile ";
    if ((name != L"Default" &&
         (!name.starts_with(kPrefix) || name.size() == kPrefix.size())) ||
        name.find_first_of(L"/\\:*?\"<>|,") != std::wstring_view::npos ||
        name.ends_with(L'.') || name.ends_with(L' ')) {
      return std::nullopt;
    }
    scope.emplace_back(name);
    if (separator == std::wstring_view::npos) {
      return scope;
    }
    text.remove_prefix(separator + 1);
  }
}

inline bool HostedExtensionAllowsProfile(const HostedExtensionScope& scope,
                                         std::wstring_view name) {
  for (const auto& allowed : scope) {
    if (allowed == L"*" || allowed == name) {
      return true;
    }
  }
  return false;
}

}  // namespace cra

#endif  // CRA_WINDOWS_EXTENSION_STARTUP_WIN_H_
