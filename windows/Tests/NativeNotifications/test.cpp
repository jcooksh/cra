#include "WinNotifications.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <notificationactivationcallback.h>
#include <roapi.h>
#include <windows.data.xml.dom.h>
#include <windows.ui.notifications.h>
#include <wrl.h>
#include <wrl/wrappers/corewrappers.h>

#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

namespace {
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HString;
using Microsoft::WRL::Wrappers::HStringReference;
using namespace ABI::Windows::UI::Notifications;
using namespace ABI::Windows::Data::Xml::Dom;
namespace fs = std::filesystem;

constexpr wchar_t kTag[] = L"page-watch";
constexpr wchar_t kGroup[] = L"changes";
constexpr wchar_t kTitle[] = L"Cra PageWatch <fixture> & friends";
constexpr wchar_t kBody[] = L"A synthetic page changed.";
constexpr wchar_t kPayload[] = L"fixture=&<\"\t\n";
constexpr wchar_t kCold[] = L"cold=&<\"";
HANDLE activated;
std::wstring activation;

const uint16_t* UTF16(const wchar_t* text) {
    return reinterpret_cast<const uint16_t*>(text);
}

void Receive(const uint16_t* argument) {
    activation = reinterpret_cast<const wchar_t*>(argument);
    SetEvent(activated);
}

struct Identity {
    std::wstring aumid;
    std::wstring clsid;
    fs::path exe;

    HRESULT Start() const {
        return CraNotificationsStart(UTF16(exe.c_str()), UTF16(aumid.c_str()), UTF16(clsid.c_str()),
                                     UTF16(L"Cra PageWatch Native Test"), Receive);
    }
    HRESULT Remove(const fs::path& path) const {
        return CraNotificationsUninstall(UTF16(path.c_str()), UTF16(aumid.c_str()), UTF16(clsid.c_str()));
    }
};

int RunServer(const Identity& identity, bool warm) {
    activated = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!activated) return 1;
    HRESULT hr = identity.Start();
    if (SUCCEEDED(hr) && warm) {
        const int32_t setting = CraNotificationsSetting();
        std::wofstream(identity.exe.parent_path() / "setting") << setting;
        hr = CraNotificationsShow(UTF16(kTag), UTF16(kGroup), UTF16(kTitle), UTF16(kBody),
                                 UTF16(kPayload), true);
    }
    const fs::path state = identity.exe.parent_path() / (warm ? "warm" : "cold");
    std::wofstream(state.wstring() + L".status") << std::hex << static_cast<uint32_t>(hr);
    if (SUCCEEDED(hr)) {
        // The production Chromium UI loop performs the same STA dispatch.
        const ULONGLONG deadline = GetTickCount64() + 12000;
        bool settingRecorded = false;
        MSG message{};
        while (GetTickCount64() < deadline) {
            if (warm && !settingRecorded && CraNotificationsSetting() == 0) {
                std::wofstream(identity.exe.parent_path() / "enabled") << 0;
                settingRecorded = true;
            }
            const DWORD result = MsgWaitForMultipleObjects(1, &activated, FALSE, 100, QS_ALLINPUT);
            if (result == WAIT_OBJECT_0) {
                std::wofstream(state) << GetCurrentProcessId() << L'\n'
                                      << (activation == (warm ? kPayload : kCold));
                break;
            }
            while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
        }
    }
    CraNotificationsStop();
    CloseHandle(activated);
    std::wofstream(state.wstring() + L".stopped") << GetCurrentProcessId();
    return FAILED(hr) ? 1 : 0;
}

bool WaitFor(const fs::path& path) {
    const ULONGLONG deadline = GetTickCount64() + 6000;
    while (GetTickCount64() < deadline) {
        if (fs::exists(path) && fs::file_size(path)) return true;
        Sleep(25);
    }
    return false;
}

HRESULT History(const Identity& identity, bool& found, bool& audio, bool& text, bool& payload) {
    ComPtr<IToastNotificationManagerStatics2> manager;
    HRESULT hr = RoGetActivationFactory(
        HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotificationManager).Get(),
        IID_PPV_ARGS(&manager));
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationHistory> history;
    hr = manager->get_History(&history);
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationHistory2> history2;
    hr = history.As(&history2);
    if (FAILED(hr)) return hr;
    ComPtr<__FIVectorView_1_Windows__CUI__CNotifications__CToastNotification> entries;
    hr = history2->GetHistoryWithId(HStringReference(identity.aumid.c_str()).Get(), &entries);
    if (FAILED(hr)) return hr;
    unsigned count;
    hr = entries->get_Size(&count);
    if (FAILED(hr)) return hr;
    for (unsigned i = 0; i < count; ++i) {
        ComPtr<IToastNotification> toast;
        if (FAILED(hr = entries->GetAt(i, &toast))) return hr;
        ComPtr<IToastNotification2> metadata;
        if (FAILED(hr = toast.As(&metadata))) return hr;
        HString tag, group;
        if (FAILED(hr = metadata->get_Tag(tag.GetAddressOf())) ||
            FAILED(hr = metadata->get_Group(group.GetAddressOf()))) return hr;
        if (std::wstring_view(tag.GetRawBuffer(nullptr)) != kTag ||
            std::wstring_view(group.GetRawBuffer(nullptr)) != kGroup) continue;
        found = true;
        ComPtr<IXmlDocument> document;
        if (FAILED(hr = toast->get_Content(&document))) return hr;
        ComPtr<IXmlElement> element;
        if (FAILED(hr = document->get_DocumentElement(&element))) return hr;
        HString argument;
        if (FAILED(hr = element->GetAttribute(HStringReference(L"launch").Get(),
                                              argument.GetAddressOf()))) return hr;
        payload = std::wstring_view(argument.GetRawBuffer(nullptr)) == kPayload;
        ComPtr<IXmlNodeSelector> selector;
        if (FAILED(hr = document.As(&selector))) return hr;
        ComPtr<IXmlNode> root;
        if (FAILED(hr = selector->SelectSingleNode(
                       HStringReference(L"/toast/audio[@silent='true']").Get(), &root))) return hr;
        audio = root != nullptr;
        if (FAILED(hr = selector->SelectSingleNode(
                       HStringReference(L"/toast/visual/binding/text[1]").Get(),
                       root.ReleaseAndGetAddressOf()))) return hr;
        HString title;
        if (!root) return E_FAIL;
        ComPtr<IXmlNodeSerializer> serializer;
        if (FAILED(hr = root.As(&serializer))) return hr;
        if (FAILED(hr = serializer->get_InnerText(title.GetAddressOf()))) return hr;
        text = std::wstring_view(title.GetRawBuffer(nullptr)) == kTitle;
    }
    return S_OK;
}

HRESULT Activate(const Identity& identity, const wchar_t* app, const wchar_t* argument) {
    CLSID clsid;
    HRESULT hr = CLSIDFromString(identity.clsid.c_str(), &clsid);
    if (FAILED(hr)) return hr;
    ComPtr<INotificationActivationCallback> activator;
    hr = CoCreateInstance(clsid, nullptr, CLSCTX_LOCAL_SERVER, IID_PPV_ARGS(&activator));
    if (FAILED(hr)) return hr;
    return activator->Activate(app, argument, nullptr, 0);
}

bool RegistryAbsent(const std::wstring& path) {
    HKEY key;
    const auto result = RegOpenKeyExW(HKEY_CURRENT_USER, path.c_str(), 0, KEY_READ, &key);
    if (result == ERROR_SUCCESS) RegCloseKey(key);
    return result == ERROR_FILE_NOT_FOUND;
}

int Check(const fs::path& executable, const fs::path& receipt) {
    std::wofstream log(receipt);
    auto check = [&](bool ok, const wchar_t* description, HRESULT hr = S_OK) {
        log << (ok ? L"PASS " : L"FAIL ") << description;
        if (FAILED(hr)) log << L" (0x" << std::hex << static_cast<uint32_t>(hr) << L")";
        log << std::endl;
        std::wcout << (ok ? L"PASS " : L"FAIL ") << description << std::endl;
        return ok;
    };
    GUID guid;
    HRESULT hr = CoCreateGuid(&guid);
    if (FAILED(hr)) return 1;
    wchar_t guidText[39];
    StringFromGUID2(guid, guidText, ARRAYSIZE(guidText));
    const std::wstring guidString(guidText);
    const fs::path scratch = receipt.parent_path() / (L"toast " + guidString);
    fs::create_directory(scratch);
    Identity identity{L"Cra.Tests.PageWatch." + guidString.substr(1, 36), guidString,
                      scratch / L"Cra Notification Probe.exe"};
    fs::copy_file(executable, identity.exe);
    std::wofstream(scratch / "identity") << identity.aumid << L'\n' << identity.clsid << L'\n';

    hr = RoInitialize(RO_INIT_MULTITHREADED);
    if (!check(SUCCEEDED(hr), L"Initialize a separate COM client", hr)) return 1;
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process{};
    std::wstring start = L"\"" + identity.exe.wstring() + L"\" --test-warm";
    bool ok = check(CreateProcessW(identity.exe.c_str(), start.data(), nullptr, nullptr, FALSE,
                                   CREATE_NO_WINDOW, nullptr, scratch.c_str(), &startup, &process),
                    L"Start a separate warm toast server");
    if (ok) {
        CloseHandle(process.hThread);
        int setting = -1;
        if (WaitFor(scratch / "setting")) std::wifstream(scratch / "setting") >> setting;
        ok &= check(setting == 0 || setting == HRESULT_FROM_WIN32(ERROR_NOT_FOUND),
                    L"Read the enabled setting or the unregistered first-toast state",
                    setting == HRESULT_FROM_WIN32(ERROR_NOT_FOUND) ? S_OK : setting);
        unsigned status = static_cast<unsigned>(E_FAIL);
        if (WaitFor(scratch / "warm.status")) std::wifstream(scratch / "warm.status") >> std::hex >> status;
        ok &= check(SUCCEEDED(static_cast<HRESULT>(status)), L"Deliver a suppressed native toast",
                    static_cast<HRESULT>(status));
        bool found = false, audio = false, title = false, launch = false;
        if (ok) {
            for (int i = 0; i < 80 && !found; ++i) {
                hr = History(identity, found, audio, title, launch);
                if (!found) Sleep(25);
            }
            ok &= check(SUCCEEDED(hr) && found && audio && title && launch,
                        L"Action Center retained the tag, exact title, activation argument and silent audio", hr);
            ok &= check(WaitFor(scratch / "enabled"), L"Windows reports enabled after the first real toast");
        }

        if (SUCCEEDED(static_cast<HRESULT>(status))) {
            const auto collision = identity.Remove(scratch / L"Someone Else.exe");
            ok &= check(collision == HRESULT_FROM_WIN32(ERROR_BUSY),
                        L"An active server protects its registration from concurrent cleanup", collision);
            hr = Activate(identity, L"Cra.Tests.Other", kPayload);
            ok &= check(hr == E_INVALIDARG, L"Reject a different AUMID on the COM callback", hr);
            hr = Activate(identity, identity.aumid.c_str(), kPayload);
            ok &= check(SUCCEEDED(hr), L"COM activates the existing server", hr);
        }
        if (WaitForSingleObject(process.hProcess, 14000) == WAIT_TIMEOUT) {
            TerminateProcess(process.hProcess, 1);
            WaitForSingleObject(process.hProcess, 5000);
            ok = false;
        }
        CloseHandle(process.hProcess);
        DWORD warmPid = 0;
        bool payload = false;
        std::wifstream(scratch / "warm") >> warmPid >> payload;
        ok &= check(warmPid == process.dwProcessId && payload,
                    L"Warm client delivered the exact opaque argument to its original PID");

        hr = identity.Remove(scratch / L"Someone Else.exe");
        ok &= check(hr == HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS),
                    L"A different installed path cannot remove the real registration", hr);
        if (ok) {
            hr = Activate(identity, identity.aumid.c_str(), kCold);
            ok &= check(SUCCEEDED(hr), L"Windows COM starts the quoted executable from cold", hr);
            DWORD coldPid = 0;
            payload = false;
            if (WaitFor(scratch / "cold.stopped")) std::wifstream(scratch / "cold") >> coldPid >> payload;
            ok &= check(coldPid && coldPid != warmPid && payload,
                        L"Cold -Embedding server receives the exact argument and exits cleanly");
        }
    }
    hr = identity.Remove(identity.exe);
    ok &= check(SUCCEEDED(hr) &&
                RegistryAbsent(L"Software\\Classes\\AppUserModelId\\" + identity.aumid) &&
                RegistryAbsent(L"Software\\Classes\\CLSID\\" + identity.clsid),
                L"Remove only the temporary app and COM registration plus its notification history", hr);
    if (SUCCEEDED(hr)) {
        // Windows also caches a settings entry after first delivery. The fixture
        // owns this random AUMID and may remove its entry without affecting apps.
        const auto settings = L"Software\\Microsoft\\Windows\\CurrentVersion\\Notifications\\Settings\\" +
                              identity.aumid;
        const LSTATUS cleanup = RegDeleteTreeW(HKEY_CURRENT_USER, settings.c_str());
        ok &= check((cleanup == ERROR_SUCCESS || cleanup == ERROR_FILE_NOT_FOUND) &&
                    RegistryAbsent(settings), L"Remove the fixture's OS-cached settings");
    }
    if (ok) fs::remove(scratch / L"Cra Notification Probe.exe");
    RoUninitialize();
    if (ok) check(true, L"framework integration finished");
    return ok ? 0 : 1;
}
}

int wmain(int argc, wchar_t** argv) {
    wchar_t path[32768];
    const DWORD count = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
    if (!count || count == ARRAYSIZE(path)) return 1;
    fs::path executable(path);
    if (argc == 2 && (!_wcsicmp(argv[1], L"--test-warm") || !_wcsicmp(argv[1], L"-Embedding"))) {
        Identity identity{L"", L"", executable};
        std::wifstream(executable.parent_path() / "identity") >> identity.aumid >> identity.clsid;
        return identity.aumid.empty() ? 1 : RunServer(identity, !_wcsicmp(argv[1], L"--test-warm"));
    }
    if (argc == 4 && !_wcsicmp(argv[1], L"--self-test") && !_wcsicmp(argv[2], L"--result")) {
        return Check(executable, argv[3]);
    }
    return 2;
}
