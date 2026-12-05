#ifndef CHROME_BROWSER_CRA_FILTER_HOST_WIN_H_
#define CHROME_BROWSER_CRA_FILTER_HOST_WIN_H_

#include "base/files/file_path.h"

namespace cra {

inline constexpr char kFilterHostName[] = "dk.kildahl.cra.filters";
inline constexpr char kFilterExtensionId[] = "nddccjlgchhhajchaphmkffkclfmcemb";
inline constexpr char kFilterExtensionOrigin[] =
    "chrome-extension://nddccjlgchhhajchaphmkffkclfmcemb/";

inline base::FilePath BundledFilterExtensionPath(
    const base::FilePath& executable_dir) {
  return executable_dir.AppendASCII("Resources")
      .AppendASCII("blocklist")
      .AppendASCII("chromium");
}

inline base::FilePath BundledFilterHostPath(
    const base::FilePath& executable_dir) {
  return executable_dir.AppendASCII("CraFilterHost.exe");
}

inline base::FilePath FilterRulesDirectory(const base::FilePath& profile) {
  return profile.AppendASCII("NetworkFilters");
}

}  // namespace cra

#endif  // CHROME_BROWSER_CRA_FILTER_HOST_WIN_H_
