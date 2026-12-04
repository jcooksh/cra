#include "include/CraUpdateHost.h"
#include "NativeUpdate.h"

#include <softpub.h>
#include <wintrust.h>

#include <cstdio>
#include <vector>

namespace {
struct Handle {
    HANDLE value;
    ~Handle() { if (value && value != INVALID_HANDLE_VALUE) CloseHandle(value); }
};

LONG VerifyPublisher(const wchar_t *path, HANDLE file) {
    WINTRUST_FILE_INFO info{};
    info.cbStruct = sizeof(info);
    info.pcwszFilePath = path;
    info.hFile = file;
    WINTRUST_DATA data{};
    data.cbStruct = sizeof(data);
    data.dwUIChoice = WTD_UI_NONE;
    data.fdwRevocationChecks = WTD_REVOKE_WHOLECHAIN;
    data.dwUnionChoice = WTD_CHOICE_FILE;
    data.pFile = &info;
    data.dwStateAction = WTD_STATEACTION_VERIFY;
    data.dwProvFlags = WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT;
    GUID policy = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    const auto noWindow = reinterpret_cast<HWND>(INVALID_HANDLE_VALUE);
    const LONG result = WinVerifyTrust(noWindow, &policy, &data);
    data.dwStateAction = WTD_STATEACTION_CLOSE;
    WinVerifyTrust(noWindow, &policy, &data);
    return result;
}
}

bool CraInstallWindowsAppRuntime(const char *url, const uint16_t *path, uint64_t size,
                                const char *sha256, char *error, size_t errorCapacity) {
    const auto fail = [=](const std::string &message) {
        if (errorCapacity) std::snprintf(error, errorCapacity, "%s", message.c_str());
        return false;
    };
    try {
        const auto *installer = reinterpret_cast<const wchar_t *>(path);
        {
            Handle output{CreateFileW(installer, GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                                      FILE_ATTRIBUTE_NORMAL, nullptr)};
            if (output.value == INVALID_HANDLE_VALUE) return fail("Could not save the Microsoft installer.");
            std::string downloadError;
            const ULONGLONG deadline = GetTickCount64() + 180000;
            const auto write = [&](const uint8_t *bytes, DWORD count) {
                DWORD written{};
                return GetTickCount64() < deadline &&
                    WriteFile(output.value, bytes, count, &written, nullptr) && written == count;
            };
            if (!CraUpdate::Receive(url, size, write, downloadError)) return fail(downloadError);
        }

        // Keep a read-only handle open across verification and launch to prevent replacement.
        Handle executable{CreateFileW(installer, GENERIC_READ, FILE_SHARE_READ, nullptr,
                                      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr)};
        if (executable.value == INVALID_HANDLE_VALUE || !CraUpdate::VerifyFile(executable.value, size, sha256))
            return fail("The Microsoft installer did not match the pinned SHA-256 checksum.");
        if (!SetFilePointerEx(executable.value, LARGE_INTEGER{}, nullptr, FILE_BEGIN))
            return fail("Could not read the Microsoft installer signature.");
        const LONG trust = VerifyPublisher(installer, executable.value);
        if (trust != ERROR_SUCCESS)
            return fail("Windows could not validate the Microsoft installer signature (" + std::to_string(trust) + ").");

        const std::wstring command = L"\"" + std::wstring(installer) + L"\" --quiet";
        std::vector<wchar_t> arguments(command.begin(), command.end());
        arguments.push_back(0);
        STARTUPINFOW startup{};
        startup.cb = sizeof(startup);
        PROCESS_INFORMATION process{};
        if (!CreateProcessW(installer, arguments.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW,
                            nullptr, nullptr, &startup, &process))
            return fail("Windows could not start the Microsoft installer (" + std::to_string(GetLastError()) + ").");
        Handle child{process.hProcess};
        CloseHandle(process.hThread);
        if (WaitForSingleObject(child.value, 180000) != WAIT_OBJECT_0)
            return fail("Windows App Runtime setup is taking longer than expected. Reopen Cra after it finishes.");
        DWORD exitCode{};
        if (!GetExitCodeProcess(child.value, &exitCode) || exitCode != 0)
            return fail("Windows App Runtime setup failed (" + std::to_string(exitCode) + ").");
        return true;
    } catch (...) {
        return fail("Could not acquire the Microsoft Windows App Runtime.");
    }
}
