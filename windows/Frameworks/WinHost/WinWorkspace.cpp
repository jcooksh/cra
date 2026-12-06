#include "WinWorkspace.h"

#define WIN32_LEAN_AND_MEAN
#define STRICT_TYPED_ITEMIDS
#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <commoncontrols.h>
#include <wrl/client.h>
#include <wrl/implements.h>
#include <shlobj.h>
#include <shlwapi.h>

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "ole32.lib")

namespace {

const wchar_t* Wide(const uint16_t* value) {
    static_assert(sizeof(wchar_t) == sizeof(uint16_t));
    return reinterpret_cast<const wchar_t*>(value);
}

bool ContainsControl(std::wstring_view value) {
    return std::any_of(value.begin(), value.end(), [](wchar_t c) { return c < 0x20 || c == 0x7f; });
}

bool ASCIILetter(wchar_t c) {
    return (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z');
}

int HexDigit(wchar_t c) {
    if (c >= L'0' && c <= L'9') return c - L'0';
    if (c >= L'a' && c <= L'f') return c - L'a' + 10;
    if (c >= L'A' && c <= L'F') return c - L'A' + 10;
    return -1;
}

bool HasSafeURIEscapes(std::wstring_view url) {
    size_t offset = url.find(L'%');
    while (offset != url.npos) {
        if (offset + 2 >= url.size()) return false;
        const int high = HexDigit(url[offset + 1]);
        const int low = HexDigit(url[offset + 2]);
        if (high < 0 || low < 0) return false;
        const int value = high * 16 + low;
        if (value < 0x20 || value == 0x7f || value == '"') return false;
        offset = url.find(L'%', offset + 3);
    }
    return true;
}

bool AbsoluteFile(std::wstring_view path) {
    if (ContainsControl(path) || path.find_first_of(L"\"<>|?*") != path.npos) return false;
    if (path.substr(0, 2) == L"\\\\") {
        const std::wstring_view network = path.substr(2);
        const size_t member = network.find(L'\\');
        return member > 0 && member != path.npos && member + 1 < network.size() &&
               network.front() != L'.' && network[member + 1] != L'\\' &&
               network.find(L':') == path.npos;
    }
    return path.size() >= 3 && ASCIILetter(path[0]) && path[1] == L':' &&
           path[2] == L'\\' && path.find(L':', 2) == path.npos;
}

std::wstring Scheme(std::wstring_view url) {
    if (url.size() < 4 || ContainsControl(url) || url.find_first_of(L"\"\\ ") != url.npos ||
        !HasSafeURIEscapes(url)) return {};
    const size_t colon = url.find(L':');
    if (colon < 2 || colon == url.npos || colon + 1 == url.size() || !ASCIILetter(url[0])) return {};
    std::wstring scheme(url.substr(0, colon));
    for (wchar_t& c : scheme) {
        if (!ASCIILetter(c) && (c < L'0' || c > L'9') && c != L'+' && c != L'-' && c != L'.') return {};
        if (c >= L'A' && c <= L'Z') c += L'a' - L'A';
    }
    // Files use the filesystem path branch. Never send renderer/shell namespace
    // schemes directly to ShellExecute, even if they have a local registration.
    if (scheme == L"file" || scheme == L"javascript" || scheme == L"data" ||
        scheme == L"shell" || scheme == L"vbscript" || scheme == L"cra") return {};
    return scheme;
}

struct COMApartment {
    HRESULT result = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    ~COMApartment() { if (SUCCEEDED(result)) CoUninitialize(); }
    bool ready() const { return SUCCEEDED(result) || result == RPC_E_CHANGED_MODE; }
};

std::wstring QueryAssociation(const wchar_t* association, ASSOCF flags, ASSOCSTR field) {
    DWORD size = 0;
    if (AssocQueryStringW(flags, field, association, nullptr, nullptr, &size) != S_FALSE ||
        size == 0 || size > 32768) return {};
    std::wstring result(size, L'\0');
    if (AssocQueryStringW(flags | ASSOCF_NOTRUNCATE, field, association, nullptr,
                          result.data(), &size) != S_OK) return {};
    result.resize(wcslen(result.c_str()));
    return result;
}

std::wstring FileAssociation(const std::wstring& path) {
    const DWORD attributes = GetFileAttributesW(path.c_str());
    if (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)) return L"Directory";
    const wchar_t* extension = PathFindExtensionW(path.c_str());
    return extension && *extension && extension[1] ? extension : L"";
}

std::optional<FILE_ID_INFO> FileIdentity(const std::wstring& path) {
    const HANDLE handle = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
                                    FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                    nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (handle == INVALID_HANDLE_VALUE) return std::nullopt;
    FILE_ID_INFO identity{};
    const BOOL ok = GetFileInformationByHandleEx(handle, FileIdInfo, &identity, sizeof(identity));
    CloseHandle(handle);
    return ok ? std::optional(identity) : std::nullopt;
}

bool SameFile(const std::wstring& a, const std::wstring& b) {
    if (CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_EQUAL) return true;
    const auto first = FileIdentity(a);
    const auto second = FileIdentity(b);
    return first && second && first->VolumeSerialNumber == second->VolumeSerialNumber &&
           memcmp(&first->FileId, &second->FileId, sizeof(first->FileId)) == 0;
}

bool IsCurrentApplication(const std::wstring& path) {
    wchar_t module[32768];
    const DWORD length = GetModuleFileNameW(nullptr, module, ARRAYSIZE(module));
    if (!length || length >= ARRAYSIZE(module)) return false;
    const std::wstring self(module, length);
    if (SameFile(path, self)) return true;
    const std::wstring_view filename(PathFindFileNameW(self.c_str()));
    const wchar_t* peer = nullptr;
    if (_wcsicmp(filename.data(), L"CraHost.exe") == 0) peer = L"Cra.exe";
    if (_wcsicmp(filename.data(), L"Cra.exe") == 0) peer = L"CraHost.exe";
    if (!peer) return false;
    const std::wstring peerPath = self.substr(0, self.size() - filename.size()) + peer;
    return SameFile(path, peerPath);
}

struct FreePIDL {
    void operator()(ITEMIDLIST_ABSOLUTE* pidl) const { CoTaskMemFree(pidl); }
};
using PIDL = std::unique_ptr<ITEMIDLIST_ABSOLUTE, FreePIDL>;

struct FolderSelection {
    PIDL folder;
    std::vector<PIDL> items;
};

std::wstring LoadText(const uint16_t* input, size_t length) {
    return input && length > 0 && length < 32768 ? std::wstring(Wide(input), length) : L"";
}

// IFileOperation can return success when a queued item was skipped. Report
// completion only if the shell confirms it created a Recycle Bin item.
class RecycleReceipt final : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IFileOperationProgressSink> {
public:
    HRESULT result = E_FAIL;
    Microsoft::WRL::ComPtr<IShellItem> recycled;

    STDMETHODIMP StartOperations() override { return S_OK; }
    STDMETHODIMP FinishOperations(HRESULT) override { return S_OK; }
    STDMETHODIMP PreRenameItem(DWORD, IShellItem*, LPCWSTR) override { return S_OK; }
    STDMETHODIMP PostRenameItem(DWORD, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
    STDMETHODIMP PreMoveItem(DWORD, IShellItem*, IShellItem*, LPCWSTR) override { return S_OK; }
    STDMETHODIMP PostMoveItem(DWORD, IShellItem*, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
    STDMETHODIMP PreCopyItem(DWORD, IShellItem*, IShellItem*, LPCWSTR) override { return S_OK; }
    STDMETHODIMP PostCopyItem(DWORD, IShellItem*, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
    STDMETHODIMP PreDeleteItem(DWORD, IShellItem*) override { return S_OK; }
    STDMETHODIMP PostDeleteItem(DWORD, IShellItem*, HRESULT status, IShellItem* item) override {
        result = FAILED(status) || item ? status : E_FAIL;
        if (SUCCEEDED(result)) recycled = item;
        return S_OK;
    }
    STDMETHODIMP PreNewItem(DWORD, IShellItem*, LPCWSTR) override { return S_OK; }
    STDMETHODIMP PostNewItem(DWORD, IShellItem*, LPCWSTR, LPCWSTR, DWORD, HRESULT, IShellItem*) override { return S_OK; }
    STDMETHODIMP UpdateProgress(UINT, UINT) override { return S_OK; }
    STDMETHODIMP ResetTimer() override { return S_OK; }
    STDMETHODIMP PauseTimer() override { return S_OK; }
    STDMETHODIMP ResumeTimer() override { return S_OK; }
};

}  // namespace

void *craWorkspaceCopyIcon(const uint16_t *name, size_t length, int typeOnly, int directory) {
    const COMApartment com;
    if (!com.ready()) return nullptr;
    const std::wstring text = LoadText(name, length);
    const DWORD attributes = directory ? FILE_ATTRIBUTE_DIRECTORY : FILE_ATTRIBUTE_NORMAL;
    SHFILEINFOW info{};
    if (!text.empty() && !ContainsControl(text)) {
        auto flags = SHGFI_SYSICONINDEX | (typeOnly ? SHGFI_USEFILEATTRIBUTES : 0);
        // Missing downloads retain the icon for their extension.
        bool found = SHGetFileInfoW(text.c_str(), attributes, &info, sizeof(info), flags) != 0;
        if (!found && !typeOnly)
            found = SHGetFileInfoW(text.c_str(), attributes, &info, sizeof(info), flags | SHGFI_USEFILEATTRIBUTES) != 0;
        if (found) {
            Microsoft::WRL::ComPtr<IImageList> images;
            HICON icon = nullptr;
            if (SUCCEEDED(SHGetImageList(SHIL_EXTRALARGE, IID_PPV_ARGS(images.GetAddressOf()))) &&
                SUCCEEDED(images->GetIcon(info.iIcon, ILD_TRANSPARENT, &icon)) && icon) return icon;
        }
    }
    SHSTOCKICONINFO stock{};
    stock.cbSize = sizeof(stock);
    if (SUCCEEDED(SHGetStockIconInfo(directory ? SIID_FOLDER : SIID_DOCNOASSOC,
                                     SHGSI_ICON | SHGSI_LARGEICON, &stock))) return stock.hIcon;
    return nullptr;
}

void craWorkspaceReveal(const uint16_t* const* paths, size_t count) {
    if (!paths || count == 0) return;
    const COMApartment com;
    if (!com.ready()) return;
    std::vector<FolderSelection> folders;
    for (size_t i = 0; i < count; ++i) {
        const wchar_t* path = Wide(paths[i]);
        if (!path || !AbsoluteFile(path) || GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) continue;
        PIDLIST_ABSOLUTE parsed = nullptr;
        if (FAILED(SHParseDisplayName(path, nullptr, &parsed, 0, nullptr)) || !parsed) continue;
        PIDL item(parsed);
        PIDL parent(ILCloneFull(parsed));
        if (!parent || !ILRemoveLastID(parent.get())) continue;
        auto group = std::find_if(folders.begin(), folders.end(), [&](const FolderSelection& entry) {
            return ILIsEqual(entry.folder.get(), parent.get());
        });
        if (group == folders.end()) {
            folders.push_back({std::move(parent), {}});
            group = std::prev(folders.end());
        }
        group->items.push_back(std::move(item));
    }
    for (const auto& group : folders) {
        std::vector<PCUITEMID_CHILD> children;
        children.reserve(group.items.size());
        for (const auto& item : group.items) children.push_back(ILFindLastID(item.get()));
        SHOpenFolderAndSelectItems(group.folder.get(), static_cast<UINT>(children.size()), children.data(), 0);
    }
}

int32_t craWorkspaceRecycle(const uint16_t* path, size_t length,
                            void* context, CraWorkspaceRecycled report) {
    const std::wstring text = LoadText(path, length);
    if (!AbsoluteFile(text) || text.size() <= 3 || text[1] != L':') return E_INVALIDARG;
    wchar_t volume[MAX_PATH];
    if (!GetVolumePathNameW(text.c_str(), volume, ARRAYSIZE(volume)) ||
        GetDriveTypeW(volume) != DRIVE_FIXED) return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);

    const COMApartment com;
    if (!com.ready()) return com.result;
    Microsoft::WRL::ComPtr<IShellItem> source;
    HRESULT status = SHCreateItemFromParsingName(text.c_str(), nullptr, IID_PPV_ARGS(source.GetAddressOf()));
    if (FAILED(status)) return status;
    Microsoft::WRL::ComPtr<IFileOperation> operation;
    status = CoCreateInstance(CLSID_FileOperation, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(operation.GetAddressOf()));
    if (FAILED(status)) return status;
    status = operation->SetOperationFlags(FOF_SILENT | FOF_NOERRORUI | FOF_ALLOWUNDO |
                                          FOFX_ADDUNDORECORD | FOFX_RECYCLEONDELETE);
    if (FAILED(status)) return status;
    auto receipt = Microsoft::WRL::Make<RecycleReceipt>();
    if (!receipt) return E_OUTOFMEMORY;
    status = operation->DeleteItem(source.Get(), receipt.Get());
    if (FAILED(status)) return status;
    status = operation->PerformOperations();
    if (FAILED(status)) return status;
    BOOL cancelled = FALSE;
    status = operation->GetAnyOperationsAborted(&cancelled);
    if (FAILED(status)) return status;
    if (cancelled) return HRESULT_FROM_WIN32(ERROR_CANCELLED);
    if (!receipt->recycled) return receipt->result;
    if (report) {
        PWSTR name = nullptr;
        if (SUCCEEDED(receipt->recycled->GetDisplayName(SIGDN_FILESYSPATH, &name)) && name) {
            report(context, reinterpret_cast<const uint16_t*>(name));
        }
        CoTaskMemFree(name);
    }
    return S_OK;
}

int craWorkspaceOpen(const uint16_t* target, size_t length, int file) {
    const std::wstring text = LoadText(target, length);
    if (file) {
        if (!AbsoluteFile(text) || GetFileAttributesW(text.c_str()) == INVALID_FILE_ATTRIBUTES) return 0;
    } else {
        const std::wstring scheme = Scheme(text);
        if (scheme.empty()) return 0;
        if (scheme != L"http" && scheme != L"https") {
            const auto progid = QueryAssociation(scheme.c_str(), ASSOCF_IS_PROTOCOL, ASSOCSTR_PROGID);
            const auto exe = QueryAssociation(scheme.c_str(), ASSOCF_IS_PROTOCOL, ASSOCSTR_EXECUTABLE);
            if (_wcsicmp(progid.c_str(), L"Cra.URL") == 0 || (AbsoluteFile(exe) && IsCurrentApplication(exe))) {
                return 0;
            }
        }
    }
    const COMApartment com;
    if (!com.ready()) return 0;
    SHELLEXECUTEINFOW request{};
    request.cbSize = sizeof(request);
    request.fMask = SEE_MASK_NOASYNC;
    request.hwnd = GetActiveWindow();
    request.lpFile = text.c_str();
    request.nShow = SW_SHOWNORMAL;
    return ShellExecuteExW(&request) != FALSE;
}

int craWorkspaceApplication(const uint16_t* target, size_t length, int file,
                            uint16_t* application, uint32_t capacity) {
    if (!application || !capacity) return 0;
    const std::wstring text = LoadText(target, length);
    if (file && !AbsoluteFile(text)) return 0;
    const std::wstring key = file ? FileAssociation(text) : Scheme(text);
    if (key.empty()) return 0;
    const ASSOCF flags = file ? ASSOCF_INIT_IGNOREUNKNOWN : ASSOCF_IS_PROTOCOL;
    const std::wstring exe = QueryAssociation(key.c_str(), flags, ASSOCSTR_EXECUTABLE);
    if (!AbsoluteFile(exe) || exe.size() >= capacity) return 0;
    const DWORD attributes = GetFileAttributesW(exe.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return 0;
    std::copy(exe.begin(), exe.end(), application);
    application[exe.size()] = 0;
    return 1;
}

int craWorkspaceIsCurrentApplication(const uint16_t* path, size_t length) {
    const std::wstring text = LoadText(path, length);
    return AbsoluteFile(text) && IsCurrentApplication(text);
}
