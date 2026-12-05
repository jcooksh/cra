#include "WinWorkspace.h"

#define WIN32_LEAN_AND_MEAN
#define STRICT_TYPED_ITEMIDS
#include <windows.h>
#include <ole2.h>
#include <shlobj.h>
#include <shlguid.h>
#include <exdisp.h>
#include <wrl.h>

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

namespace {
using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;
const wchar_t kClasses[] = L"Software\\Classes\\";

const uint16_t* UTF16(const std::wstring& text) {
    return reinterpret_cast<const uint16_t*>(text.data());
}

bool Open(const std::wstring& text, bool file = false) {
    return craWorkspaceOpen(UTF16(text), text.size(), file) != 0;
}

std::wstring Application(const std::wstring& text, bool file = false) {
    std::vector<uint16_t> output(32768);
    if (!craWorkspaceApplication(UTF16(text), text.size(), file, output.data(),
                                 static_cast<uint32_t>(output.size()))) return {};
    return reinterpret_cast<const wchar_t*>(output.data());
}

class TestRegistration {
public:
    ~TestRegistration() {
        if (!Remove()) std::wcerr << L"Could not clean the native workspace fixture registrations\n";
    }

    bool Add(const std::wstring& id) {
        HKEY key;
        DWORD disposition;
        const std::wstring path = kClasses + id;
        if (RegCreateKeyExW(HKEY_CURRENT_USER, path.c_str(), 0, nullptr, 0,
                            KEY_SET_VALUE, nullptr, &key, &disposition) != ERROR_SUCCESS) return false;
        RegCloseKey(key);
        if (disposition != REG_CREATED_NEW_KEY) return false;
        owned_.push_back(path);
        return true;
    }

    bool Set(const std::wstring& id, const wchar_t* name, const std::wstring& value) {
        return RegSetKeyValueW(HKEY_CURRENT_USER, (kClasses + id).c_str(), name, REG_SZ, value.c_str(),
                              static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
    }

    bool Handler(const std::wstring& id, const fs::path& executable, bool protocol) {
        return Add(id) && Set(id, nullptr, L"Cra disposable workspace fixture") &&
               (!protocol || Set(id, L"URL Protocol", L"")) &&
               Set(id + L"\\shell\\open\\command", nullptr, L"\"" + executable.wstring() + L"\" --capture \"%1\"");
    }

    bool Remove() {
        bool ok = true;
        for (const auto& path : owned_) {
            const auto status = RegDeleteTreeW(HKEY_CURRENT_USER, path.c_str());
            ok &= status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
        }
        if (ok) owned_.clear();
        SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
        return ok;
    }

private:
    std::vector<std::wstring> owned_;
};

struct Selection {
    HWND window;
    fs::path folder;
    std::set<fs::path> items;
};

std::vector<Selection> ExplorerSelections(const std::set<HWND>* existing = nullptr) {
    ComPtr<IShellWindows> shell;
    if (FAILED(CoCreateInstance(CLSID_ShellWindows, nullptr, CLSCTX_LOCAL_SERVER,
                                IID_PPV_ARGS(&shell)))) return {};
    long count = 0;
    if (FAILED(shell->get_Count(&count))) return {};
    std::vector<Selection> selections;
    for (long i = 0; i < count; ++i) {
        VARIANT index{};
        index.vt = VT_I4;
        index.lVal = i;
        ComPtr<IDispatch> dispatch;
        ComPtr<IWebBrowserApp> browser;
        ComPtr<IServiceProvider> provider;
        ComPtr<IShellBrowser> native;
        ComPtr<IShellView> view;
        ComPtr<IFolderView2> folder;
        SHANDLE_PTR window = 0;
        if (FAILED(shell->Item(index, &dispatch)) || !dispatch || FAILED(dispatch.As(&browser)) ||
            FAILED(browser->get_HWND(&window)) || !window) continue;
        const auto handle = reinterpret_cast<HWND>(window);
        if (!existing) {
            selections.push_back({handle, {}, {}});
            continue;
        }
        if (existing->count(handle) || FAILED(browser.As(&provider)) ||
            FAILED(provider->QueryService(SID_STopLevelBrowser, IID_PPV_ARGS(&native))) ||
            FAILED(native->QueryActiveShellView(&view)) || FAILED(view.As(&folder))) continue;

        ComPtr<IPersistFolder2> persist;
        PIDLIST_ABSOLUTE pidl = nullptr;
        if (FAILED(folder->GetFolder(IID_PPV_ARGS(&persist))) || FAILED(persist->GetCurFolder(&pidl))) continue;
        wchar_t path[32768];
        const bool hasPath = SHGetPathFromIDListEx(pidl, path, ARRAYSIZE(path), GPFIDL_DEFAULT) != FALSE;
        CoTaskMemFree(pidl);
        if (!hasPath) continue;

        Selection row{handle, path, {}};
        ComPtr<IShellItemArray> items;
        DWORD selected = 0;
        if (SUCCEEDED(folder->GetSelection(FALSE, &items)) && items && SUCCEEDED(items->GetCount(&selected))) {
            for (DWORD j = 0; j < selected; ++j) {
                ComPtr<IShellItem> item;
                PWSTR selectedPath = nullptr;
                if (SUCCEEDED(items->GetItemAt(j, &item)) &&
                    SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &selectedPath))) {
                    row.items.emplace(selectedPath);
                    CoTaskMemFree(selectedPath);
                }
            }
        }
        selections.push_back(std::move(row));
    }
    return selections;
}

bool Received(const fs::path& receipt, const std::wstring& expected, std::wofstream& log) {
    const auto deadline = GetTickCount64() + 3500;
    const auto* bytes = reinterpret_cast<const char*>(expected.data());
    const std::string expectedBytes(bytes, expected.size() * sizeof(wchar_t));
    std::string observed;
    while (GetTickCount64() < deadline) {
        std::ifstream input(receipt, std::ios::binary);
        observed.assign(std::istreambuf_iterator<char>(input), {});
        if (observed == expectedBytes) {
            input.close();
            fs::remove(receipt);
            return true;
        }
        Sleep(30);
    }
    if (!observed.empty() && observed.size() % sizeof(wchar_t) == 0) {
        std::wstring actual(observed.size() / sizeof(wchar_t), L'\0');
        memcpy(actual.data(), observed.data(), observed.size());
        log << L"Fixture argument received: " << actual << std::endl;
    }
    return false;
}

int Check(const fs::path& executable, const fs::path& receipt) {
    std::wofstream log(receipt);
    bool ok = true;
    auto check = [&](bool pass, const wchar_t* description) {
        log << (pass ? L"PASS " : L"FAIL ") << description << std::endl;
        std::wcout << (pass ? L"PASS " : L"FAIL ") << description << std::endl;
        ok &= pass;
    };

    GUID guid;
    if (FAILED(CoCreateGuid(&guid))) return 1;
    wchar_t rawID[39];
    StringFromGUID2(guid, rawID, ARRAYSIZE(rawID));
    std::wstring token = std::wstring(rawID).substr(1, 36);
    std::transform(token.begin(), token.end(), token.begin(), [](wchar_t c) {
        return static_cast<wchar_t>(towlower(c));
    });
    const fs::path scratch = receipt.parent_path() / (L"Workspace fixture " + token);
    const fs::path first = scratch / L"First folder";
    const fs::path second = scratch / L"Second folder";
    fs::create_directories(first);
    fs::create_directories(second);
    const fs::path receiver = scratch / L"Fixture Receiver.exe";
    fs::copy_file(executable, receiver);
    const std::wstring protocol = L"cra-workspace-" + token;
    const std::wstring self = L"cra-workspace-self-" + token;
    const std::wstring extension = L".cra-" + token;
    const std::wstring document = L"CraWorkspaceFixture." + token;
    const fs::path one = first / (L"Alpha, \u00e9 & one" + extension);
    const fs::path two = first / L"Second file.txt";
    const fs::path three = second / L"Third file.txt";
    for (const auto& path : {one, two, three}) std::ofstream(path) << "Cra workspace fixture\n";

    const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (FAILED(hr)) return 1;
    TestRegistration registrations;
    check(registrations.Handler(protocol, receiver, true) &&
          registrations.Handler(self, executable, true) &&
          registrations.Handler(document, receiver, false) &&
          registrations.Add(extension) && registrations.Set(extension, nullptr, document),
          L"Created only unique disposable protocol and file associations");
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST | SHCNF_FLUSH, nullptr, nullptr);

    if (ok) {
        const auto uri = protocol + L"://fixture/selected?value=a%26b";
        const auto response = scratch / L"workspace-opened.txt";
        check(Application(uri) == receiver.wstring(), L"Resolved the native protocol default executable");
        const bool launched = Open(uri);
        if (!launched) log << L"Shell rejected the fixture protocol launch" << std::endl;
        check(launched && Received(response, uri, log), L"Shell handed the original escaped URI to the registered executable");
        const auto selfURI = self + L"://fixture/recursion";
        check(Application(selfURI) == executable.wstring() && !Open(selfURI),
              L"Rejected protocol recursion into the running executable");
        const auto embeddedNull = uri + std::wstring(1, L'\0') + L"unused";
        check(!Open(embeddedNull) && !Open(protocol + L":%00") && !Open(protocol + L":%22") &&
              !Open(protocol + L":%0d") && !Open(L"relative/file"),
              L"Refused malformed targets and escaped controls or quotes");
        check(Application(one.wstring(), true) == receiver.wstring() &&
              Open(one.wstring(), true) && Received(response, one.wstring(), log),
              L"Resolved and opened an associated file with spaces, Unicode and punctuation");

        std::set<HWND> oldWindows;
        for (const auto& row : ExplorerSelections()) oldWindows.insert(row.window);
        const std::wstring a = one.wstring(), b = two.wstring(), c = three.wstring();
        const uint16_t* paths[] = {UTF16(a), UTF16(c), UTF16(b), nullptr};
        craWorkspaceReveal(paths, ARRAYSIZE(paths));
        std::vector<Selection> opened;
        bool selected = false;
        const auto deadline = GetTickCount64() + 5000;
        while (GetTickCount64() < deadline && !selected) {
            opened.clear();
            for (const auto& row : ExplorerSelections(&oldWindows)) {
                if (row.folder == first || row.folder == second) {
                    opened.push_back(row);
                }
            }
            bool firstGroup = false, secondGroup = false;
            for (const auto& row : opened) {
                firstGroup |= row.folder == first && row.items == std::set<fs::path>{one, two};
                secondGroup |= row.folder == second && row.items == std::set<fs::path>{three};
            }
            selected = firstGroup && secondGroup;
            if (!selected) Sleep(60);
        }
        check(selected, L"Explorer selected every requested item in its actual parent folder");
        for (const auto& row : opened) PostMessageW(row.window, WM_CLOSE, 0, 0);
    }
    check(registrations.Remove(), L"Removed the disposable registrations without changing Windows defaults");
    std::error_code cleanup;
    fs::remove_all(scratch, cleanup);
    CoUninitialize();
    if (ok) check(true, L"framework integration finished");
    return ok ? 0 : 1;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
    wchar_t path[32768];
    const DWORD count = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
    if (!count || count == ARRAYSIZE(path)) return 1;
    const fs::path executable(path);
    if (argc == 3 && wcscmp(argv[1], L"--capture") == 0) {
        std::ofstream(executable.parent_path() / "workspace-opened.txt", std::ios::binary)
            .write(reinterpret_cast<const char*>(argv[2]),
                   static_cast<std::streamsize>(wcslen(argv[2]) * sizeof(wchar_t)));
        return 0;
    }
    if (argc == 4 && wcscmp(argv[1], L"--self-test") == 0 && wcscmp(argv[2], L"--result") == 0) {
        return Check(executable, argv[3]);
    }
    return 2;
}
