#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <roapi.h>
#include <psapi.h>
#include <shellapi.h>
#include <wbemidl.h>
#include <winrt/Windows.System.Diagnostics.h>
#include <cwchar>
#include "ProcessMetrics.h"

#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "wbemuuid.lib")
#pragma comment(lib, "oleaut32.lib")

namespace {
struct Apartment {
    HRESULT status = RoInitialize(RO_INIT_MULTITHREADED);
    ~Apartment() { if (SUCCEEDED(status)) RoUninitialize(); }
    bool available() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

uint64_t ticks(FILETIME time) {
    return (static_cast<uint64_t>(time.dwHighDateTime) << 32) | time.dwLowDateTime;
}
}

int craReadProcessMetrics(uint32_t pid, CraProcessMetricsReading *reading) {
    *reading = {0, 0, -1, -1, -1};
    winrt::handle process{OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid)};
    FILETIME created{}, exited{}, kernel{}, user{};
    if (!process || !GetProcessTimes(process.get(), &created, &exited, &kernel, &user)) return 0;
    reading->created = ticks(created);
    reading->cpuNs = (ticks(kernel) + ticks(user)) * 100;
    // Private resident bytes avoid counting Chromium's shared image in every helper.
    PROCESS_MEMORY_COUNTERS_EX2 memory{};
    memory.cb = sizeof(memory);
    if (GetProcessMemoryInfo(process.get(), reinterpret_cast<PROCESS_MEMORY_COUNTERS *>(&memory), sizeof(memory))) {
        reading->footprint = static_cast<int64_t>(memory.PrivateWorkingSetSize);
    }
    Apartment apartment;
    if (apartment.available()) {
        try {
            using winrt::Windows::System::Diagnostics::ProcessDiagnosticInfo;
            if (auto info = ProcessDiagnosticInfo::TryGetForProcessId(pid)) {
                auto disk = info.DiskUsage().GetReport();
                reading->diskRead = static_cast<int64_t>(disk.BytesReadCount());
                reading->diskWrite = static_cast<int64_t>(disk.BytesWrittenCount());
            }
        } catch (const winrt::hresult_error&) {
            // Exiting and restricted helpers may stop exposing their disk counters.
        }
    }
    return 1;
}

CraHelperRole craChromiumProcessRole(uint32_t pid, uint64_t expectedCreationTime) {
    // Hold the process handle throughout the lookup so its PID cannot be reused.
    winrt::handle process{OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, pid)};
    FILETIME created{}, exited{}, kernel{}, user{};
    if (!process || !GetProcessTimes(process.get(), &created, &exited, &kernel, &user) ||
        ticks(created) != expectedCreationTime || WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT) return CraRoleUnknown;
    Apartment apartment;
    if (!apartment.available()) return CraRoleUnknown;
    winrt::com_ptr<IWbemLocator> locator;
    winrt::com_ptr<IWbemServices> service;
    winrt::com_ptr<IWbemClassObject> object;
    if (FAILED(CoCreateInstance(CLSID_WbemLocator, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(locator.put()))))
        return CraRoleUnknown;
    BSTR space = SysAllocString(L"ROOT\\CIMV2");
    HRESULT status = space ? locator->ConnectServer(space, nullptr, nullptr, nullptr, 0, nullptr, nullptr, service.put()) : E_OUTOFMEMORY;
    SysFreeString(space);
    if (FAILED(status)) return CraRoleUnknown;
    if (FAILED(CoSetProxyBlanket(service.get(), RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, nullptr,
                                 RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, EOAC_NONE)))
        return CraRoleUnknown;
    wchar_t path[64];
    swprintf_s(path, L"Win32_Process.Handle=\"%u\"", pid);
    BSTR key = SysAllocString(path);
    status = key ? service->GetObject(key, 0, nullptr, object.put(), nullptr) : E_OUTOFMEMORY;
    SysFreeString(key);
    if (FAILED(status) || !object) return CraRoleUnknown;
    VARIANT value;
    VariantInit(&value);
    int argc = 0;
    wchar_t **argv = nullptr;
    if (SUCCEEDED(object->Get(L"CommandLine", 0, &value, nullptr, nullptr)) && value.vt == VT_BSTR && value.bstrVal)
        argv = CommandLineToArgvW(value.bstrVal, &argc);
    VariantClear(&value);
    if (!argv) return CraRoleUnknown;
    CraHelperRole role = CraRoleBrowser;
    bool audio = false;
    for (int i = 1; i < argc; ++i) {
        if (wcscmp(argv[i], L"--type=renderer") == 0) role = CraRoleRenderer;
        else if (wcscmp(argv[i], L"--type=gpu-process") == 0) role = CraRoleGPU;
        else if (wcsncmp(argv[i], L"--type=", 7) == 0) role = CraRoleUtility;
        else if (wcscmp(argv[i], L"--utility-sub-type=audio.mojom.AudioService") == 0) audio = true;
    }
    LocalFree(argv);
    return audio && role == CraRoleUtility ? CraRoleAudio : role;
}
