#ifndef CRA_CEF_BOOTSTRAP_H
#define CRA_CEF_BOOTSTRAP_H

#include <windows.h>
#include <shellapi.h>
#include <cwchar>

// Reject Chromium's Windows spellings before its subprocess entry point reads them.
inline bool craHasNoSandboxSwitch() {
    int count = 0;
    const auto arguments = CommandLineToArgvW(GetCommandLineW(), &count);
    if (!arguments) return true;
    bool rejected = false;
    for (int index = 1; index < count; ++index) {
        const auto argument = arguments[index];
        if (wcscmp(argument, L"--") == 0) break;
        if (argument[0] != L'-' && argument[0] != L'/') continue;
        const auto name = argument + (argument[0] == L'-' && argument[1] == L'-' ? 2 : 1);
        const auto separator = wcschr(name, L'=');
        const auto size = separator ? static_cast<size_t>(separator - name) : wcslen(name);
        if (size == 10 && _wcsnicmp(name, L"no-sandbox", size) == 0) {
            rejected = true;
            break;
        }
    }
    LocalFree(arguments);
    return rejected;
}

#endif
