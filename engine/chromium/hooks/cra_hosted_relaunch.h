#ifndef CHROME_BROWSER_WIN_CRA_HOSTED_RELAUNCH_H_
#define CHROME_BROWSER_WIN_CRA_HOSTED_RELAUNCH_H_

namespace base {
class CommandLine;
}

namespace cra {

// The hosted browser sets these only after verifying its startup and profile.
// The formatter rewrites a temporary notification copy, not the process argv.
inline void (*g_format_hosted_relaunch)(base::CommandLine&) = nullptr;
inline void (*g_receive_hosted_relaunch)(const base::CommandLine&) = nullptr;

}  // namespace cra

#endif  // CHROME_BROWSER_WIN_CRA_HOSTED_RELAUNCH_H_
