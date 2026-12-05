#include "WinNotifications.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <notificationactivationcallback.h>
#include <roapi.h>
#include <windows.data.xml.dom.h>
#include <windows.ui.notifications.h>
#include <wrl.h>
#include <wrl/wrappers/corewrappers.h>

#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

namespace {
using namespace ABI::Windows::Data::Xml::Dom;
using namespace ABI::Windows::UI::Notifications;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Make;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;
using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr auto kAumidRoot = L"Software\\Classes\\AppUserModelId\\";
constexpr auto kClsidRoot = L"Software\\Classes\\CLSID\\";
constexpr auto kMissing = HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
constexpr auto kCollision = HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS);
constexpr auto kBusy = HRESULT_FROM_WIN32(ERROR_BUSY);

const wchar_t* Wide(const uint16_t* text) {
    static_assert(sizeof(wchar_t) == sizeof(uint16_t));
    return reinterpret_cast<const wchar_t*>(text);
}

struct Registration {
    std::wstring aumid, command, appKey, classKey;
    CLSID clsid{};

    HRESULT Parse(const uint16_t* exe, const uint16_t* id, const uint16_t* clsidText) {
        if (!exe || !id || !clsidText) return E_INVALIDARG;
        std::wstring_view path(Wide(exe));
        std::wstring_view app(Wide(id));
        if (path.size() < 7 || path[1] != L':' || path[2] != L'\\' ||
            path.find_first_of(L"\"\r\n") != path.npos ||
            app.empty() || app.size() > 128 ||
            app.find_first_not_of(L"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_") != app.npos) {
            return E_INVALIDARG;
        }
        const std::wstring requested(path);
        const DWORD size = GetFullPathNameW(requested.c_str(), 0, nullptr, nullptr);
        if (!size) return HRESULT_FROM_WIN32(GetLastError());
        std::wstring absolute(size, L'\0');
        const DWORD count = GetFullPathNameW(requested.c_str(), size, absolute.data(), nullptr);
        if (!count || count >= size) return E_INVALIDARG;
        absolute.resize(count);
        if (absolute.size() < 4 || _wcsicmp(absolute.c_str() + absolute.size() - 4, L".exe")) {
            return E_INVALIDARG;
        }
        if (wcslen(Wide(clsidText)) != 38 || FAILED(CLSIDFromString(Wide(clsidText), &clsid))) {
            return E_INVALIDARG;
        }
        wchar_t guid[39];
        if (!StringFromGUID2(clsid, guid, ARRAYSIZE(guid))) return E_INVALIDARG;
        aumid = app;
        appKey = kAumidRoot + aumid;
        classKey = std::wstring(kClsidRoot) + guid;
        command = L"\"" + absolute + L"\"";
        return S_OK;
    }
};

class RegistrationLock {
public:
    ~RegistrationLock() {
        if (!mutex_) return;
        if (held_) ReleaseMutex(mutex_);
        CloseHandle(mutex_);
    }

    HRESULT Acquire(const CLSID& clsid) {
        HANDLE token;
        if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
            return HRESULT_FROM_WIN32(GetLastError());
        }
        DWORD size = 0;
        GetTokenInformation(token, TokenUser, nullptr, 0, &size);
        if (!size) {
            const DWORD error = GetLastError();
            CloseHandle(token);
            return HRESULT_FROM_WIN32(error);
        }
        std::vector<std::byte> data(size);
        const BOOL read = GetTokenInformation(token, TokenUser, data.data(), size, &size);
        const DWORD error = GetLastError();
        CloseHandle(token);
        if (!read) return HRESULT_FROM_WIN32(error);

        PWSTR sid;
        if (!ConvertSidToStringSidW(reinterpret_cast<const TOKEN_USER*>(data.data())->User.Sid, &sid)) {
            return HRESULT_FROM_WIN32(GetLastError());
        }
        std::wstring name = std::wstring(L"Global\\Cra.Toast.") + sid;
        LocalFree(sid);
        wchar_t guid[39];
        StringFromGUID2(clsid, guid, ARRAYSIZE(guid));
        name += guid;
        mutex_ = CreateMutexW(nullptr, FALSE, name.c_str());
        if (!mutex_) return HRESULT_FROM_WIN32(GetLastError());
        const DWORD wait = WaitForSingleObject(mutex_, 0);
        held_ = wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED;
        return held_ ? S_OK : (wait == WAIT_TIMEOUT ? kBusy : HRESULT_FROM_WIN32(GetLastError()));
    }

private:
    HANDLE mutex_ = nullptr;
    bool held_ = false;
};

HRESULT ReadString(HKEY key, const wchar_t* name, std::wstring& value) {
    DWORD size = 0;
    LSTATUS status = RegGetValueW(key, nullptr, name, RRF_RT_REG_SZ, nullptr, nullptr, &size);
    if (status != ERROR_SUCCESS) return HRESULT_FROM_WIN32(status);
    if (size < sizeof(wchar_t) || size > 65538 || size % sizeof(wchar_t)) return E_INVALIDARG;
    value.resize(size / sizeof(wchar_t));
    status = RegGetValueW(key, nullptr, name, RRF_RT_REG_SZ, nullptr, value.data(), &size);
    if (status != ERROR_SUCCESS) return HRESULT_FROM_WIN32(status);
    value.resize(wcslen(value.c_str()));
    return S_OK;
}

HRESULT VerifyKey(const std::wstring& path, const wchar_t* name, const std::wstring& expected,
                  bool ignoreCase = false) {
    HKEY key;
    const LSTATUS status = RegOpenKeyExW(HKEY_CURRENT_USER, path.c_str(), 0, KEY_QUERY_VALUE, &key);
    if (status != ERROR_SUCCESS) return HRESULT_FROM_WIN32(status);
    std::wstring actual;
    const HRESULT read = ReadString(key, name, actual);
    RegCloseKey(key);
    if (FAILED(read)) return read == kMissing ? kCollision : read;
    const bool match = ignoreCase ? _wcsicmp(actual.c_str(), expected.c_str()) == 0 : actual == expected;
    return match ? S_OK : kCollision;
}

HRESULT WriteNewKey(const std::wstring& path,
                    std::initializer_list<std::pair<const wchar_t*, std::wstring>> values) {
    HKEY key;
    DWORD disposition;
    LSTATUS status = RegCreateKeyExW(HKEY_CURRENT_USER, path.c_str(), 0, nullptr, 0,
                                     KEY_SET_VALUE, nullptr, &key, &disposition);
    if (status != ERROR_SUCCESS) return HRESULT_FROM_WIN32(status);
    if (disposition == REG_OPENED_EXISTING_KEY) {
        RegCloseKey(key);
        return kCollision;
    }
    for (const auto& [name, value] : values) {
        status = RegSetValueExW(key, name, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()),
                               static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
        if (status != ERROR_SUCCESS) break;
    }
    RegCloseKey(key);
    if (status != ERROR_SUCCESS) RegDeleteKeyW(HKEY_CURRENT_USER, path.c_str());
    return HRESULT_FROM_WIN32(status);
}

struct RegistrationStatus {
    bool appExists, classExists;
};

HRESULT VerifyRegistration(const Registration& r, RegistrationStatus& status) {
    wchar_t guid[39];
    StringFromGUID2(r.clsid, guid, ARRAYSIZE(guid));
    HRESULT hr = VerifyKey(r.appKey, L"CustomActivator", guid, true);
    status.appExists = hr != kMissing;
    if (status.appExists) {
        if (FAILED(hr)) return hr;
        hr = VerifyKey(r.appKey, L"CraToastServer", r.command, true);
        if (FAILED(hr)) return hr;
    }
    hr = VerifyKey(r.classKey, L"CraToastAumid", r.aumid);
    status.classExists = hr != kMissing;
    if (!status.classExists) return S_OK;
    if (FAILED(hr)) return hr;
    hr = VerifyKey(r.classKey + L"\\LocalServer32", nullptr, r.command, true);
    return hr == kMissing ? kCollision : hr;
}

HRESULT Install(const Registration& r, const wchar_t* displayName) {
    RegistrationStatus status{};
    HRESULT hr = VerifyRegistration(r, status);
    if (FAILED(hr)) return hr;
    if (!status.classExists) {
        hr = WriteNewKey(r.classKey, {{L"CraToastAumid", r.aumid}});
        if (FAILED(hr)) return hr;
        hr = WriteNewKey(r.classKey + L"\\LocalServer32", {{nullptr, r.command}});
        if (FAILED(hr)) {
            RegDeleteKeyW(HKEY_CURRENT_USER, r.classKey.c_str());
            return hr;
        }
    }
    if (!status.appExists) {
        wchar_t guid[39];
        StringFromGUID2(r.clsid, guid, ARRAYSIZE(guid));
        hr = WriteNewKey(r.appKey, {{L"DisplayName", displayName}, {L"CustomActivator", guid},
                                   {L"CraToastServer", r.command}});
        if (FAILED(hr) && !status.classExists) {
            RegDeleteTreeW(HKEY_CURRENT_USER, r.classKey.c_str());
        }
    }
    return hr;
}

HRESULT GetManager(ComPtr<IToastNotificationManagerStatics>& manager) {
    return RoGetActivationFactory(HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotificationManager).Get(),
                                  IID_PPV_ARGS(&manager));
}

class RuntimeApartment {
public:
    ~RuntimeApartment() { if (initialized_) RoUninitialize(); }

    HRESULT Initialize() {
        HRESULT hr = RoInitialize(RO_INIT_SINGLETHREADED);
        if (hr == RPC_E_CHANGED_MODE) hr = RoInitialize(RO_INIT_MULTITHREADED);
        initialized_ = SUCCEEDED(hr);
        return hr;
    }
private:
    bool initialized_ = false;
};

struct Activation {
    std::mutex lock;
    CraToastActivation callback = nullptr;
    std::wstring aumid;
};

class NotificationActivator final :
    public RuntimeClass<RuntimeClassFlags<ClassicCom>, INotificationActivationCallback, FtmBase> {
public:
    explicit NotificationActivator(std::shared_ptr<Activation> activation)
        : activation_(std::move(activation)) {}

    IFACEMETHODIMP Activate(LPCWSTR app, LPCWSTR argument,
                            const NOTIFICATION_USER_INPUT_DATA*, ULONG) override {
        if (!app || !argument || !*argument || activation_->aumid != app) return E_INVALIDARG;
        const std::scoped_lock guard(activation_->lock);
        if (!activation_->callback) return RO_E_CLOSED;
        activation_->callback(reinterpret_cast<const uint16_t*>(argument));
        return S_OK;
    }
private:
    std::shared_ptr<Activation> activation_;
};

class NotificationFactory final :
    public RuntimeClass<RuntimeClassFlags<ClassicCom>, IClassFactory, FtmBase> {
public:
    explicit NotificationFactory(std::shared_ptr<Activation> activation)
        : activation_(std::move(activation)) {}

    IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID iid, void** result) override {
        if (outer) return CLASS_E_NOAGGREGATION;
        auto activator = Make<NotificationActivator>(activation_);
        return activator ? activator.CopyTo(iid, result) : E_OUTOFMEMORY;
    }
    IFACEMETHODIMP LockServer(BOOL) override { return S_OK; }
private:
    std::shared_ptr<Activation> activation_;
};

struct Notifications {
    explicit Notifications(const Registration& registration, CraToastActivation callback)
        : thread(GetCurrentThreadId()), activation(std::make_shared<Activation>()) {
        activation->aumid = registration.aumid;
        activation->callback = callback;
    }

    ~Notifications() {
        {
            const std::scoped_lock guard(activation->lock);
            activation->callback = nullptr;
        }
        if (cookie) CoRevokeClassObject(cookie);
    }

    const DWORD thread;
    RegistrationLock lock;
    RuntimeApartment apartment;
    std::shared_ptr<Activation> activation;
    ComPtr<IToastNotifier> notifier;
    DWORD cookie = 0;
};

std::unique_ptr<Notifications> notifications;

HRESULT GetSetting(IToastNotifier* notifier, NotificationSetting& setting) {
    if (!notifier) return RO_E_CLOSED;
    return notifier->get_Setting(&setting);
}

// Escaping is required for both text and the opaque launch attribute. Character
// references preserve whitespace in the activation argument through XML parsing.
void AppendXml(std::wstring& xml, const wchar_t* text) {
    for (; *text; ++text) {
        switch (*text) {
        case L'&': xml += L"&amp;"; break;
        case L'<': xml += L"&lt;"; break;
        case L'>': xml += L"&gt;"; break;
        case L'"': xml += L"&quot;"; break;
        case L'\t': xml += L"&#9;"; break;
        case L'\n': xml += L"&#10;"; break;
        case L'\r': xml += L"&#13;"; break;
        default:
            xml += *text < L' ' ? L'\ufffd' : *text;
        }
    }
}

HRESULT BuildToast(const wchar_t* title, const wchar_t* body, const wchar_t* argument,
                   bool suppressPopup, ComPtr<IToastNotification>& toast) {
    std::wstring xml = L"<toast launch=\"";
    AppendXml(xml, argument);
    xml += L"\"><visual><binding template=\"ToastGeneric\"><text>";
    AppendXml(xml, title);
    xml += L"</text><text>";
    AppendXml(xml, body);
    xml += L"</text></binding></visual>";
    if (suppressPopup) xml += L"<audio silent=\"true\"/>";
    xml += L"</toast>";

    ComPtr<IInspectable> instance;
    HRESULT hr = RoActivateInstance(HStringReference(RuntimeClass_Windows_Data_Xml_Dom_XmlDocument).Get(),
                                    &instance);
    if (FAILED(hr)) return hr;
    ComPtr<IXmlDocument> document;
    hr = instance.As(&document);
    if (FAILED(hr)) return hr;
    ComPtr<IXmlDocumentIO> io;
    hr = document.As(&io);
    if (FAILED(hr)) return hr;
    hr = io->LoadXml(HStringReference(xml.c_str()).Get());
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationFactory> factory;
    hr = RoGetActivationFactory(HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotification).Get(),
                                IID_PPV_ARGS(&factory));
    if (FAILED(hr)) return hr;
    return factory->CreateToastNotification(document.Get(), &toast);
}

HRESULT ClearHistory(const std::wstring& aumid) {
    RuntimeApartment apartment;
    HRESULT hr = apartment.Initialize();
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationManagerStatics> manager;
    hr = GetManager(manager);
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationManagerStatics2> manager2;
    hr = manager.As(&manager2);
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotificationHistory> history;
    hr = manager2->get_History(&history);
    if (FAILED(hr)) return hr;
    return history->ClearWithId(HStringReference(aumid.c_str()).Get());
}
}  // namespace

int32_t CraNotificationsStart(const uint16_t* exe, const uint16_t* aumid,
                              const uint16_t* activatorClsid, const uint16_t* displayName,
                              CraToastActivation callback) {
    if (!callback || !displayName || !*displayName) return E_INVALIDARG;
    if (notifications) return kBusy;
    Registration registration;
    HRESULT hr = registration.Parse(exe, aumid, activatorClsid);
    if (FAILED(hr)) return hr;
    const std::wstring executable = registration.command.substr(1, registration.command.size() - 2);
    const DWORD attributes = GetFileAttributesW(executable.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return HRESULT_FROM_WIN32(GetLastError());
    if (attributes & FILE_ATTRIBUTE_DIRECTORY) return E_INVALIDARG;

    auto candidate = std::make_unique<Notifications>(registration, callback);
    hr = candidate->lock.Acquire(registration.clsid);
    if (FAILED(hr)) return hr;
    hr = Install(registration, Wide(displayName));
    if (FAILED(hr)) return hr;
    hr = candidate->apartment.Initialize();
    if (FAILED(hr)) return hr;

    auto factory = Make<NotificationFactory>(candidate->activation);
    if (!factory) return E_OUTOFMEMORY;
    hr = CoRegisterClassObject(registration.clsid, static_cast<IClassFactory*>(factory.Get()), CLSCTX_LOCAL_SERVER,
                               REGCLS_MULTIPLEUSE, &candidate->cookie);
    if (FAILED(hr)) return hr;

    ComPtr<IToastNotificationManagerStatics> manager;
    hr = GetManager(manager);
    if (FAILED(hr)) return hr;
    hr = manager->CreateToastNotifierWithId(HStringReference(registration.aumid.c_str()).Get(),
                                           &candidate->notifier);
    if (FAILED(hr)) return hr;
    notifications = std::move(candidate);
    return S_OK;
}

void CraNotificationsStop() {
    if (notifications && notifications->thread == GetCurrentThreadId()) notifications.reset();
}

int32_t CraNotificationsSetting() {
    if (!notifications) return RO_E_CLOSED;
    if (notifications->thread != GetCurrentThreadId()) return RPC_E_WRONG_THREAD;
    NotificationSetting setting;
    const HRESULT hr = GetSetting(notifications->notifier.Get(), setting);
    return FAILED(hr) ? hr : static_cast<int32_t>(setting);
}

int32_t CraNotificationsShow(const uint16_t* tag, const uint16_t* group, const uint16_t* title,
                             const uint16_t* body, const uint16_t* activation, bool suppressPopup) {
    if (!notifications) return RO_E_CLOSED;
    if (notifications->thread != GetCurrentThreadId()) return RPC_E_WRONG_THREAD;
    if (!tag || !*tag || !group || !*group || !title || !*title || !body || !activation ||
        !*activation || wcslen(Wide(tag)) > 64 || wcslen(Wide(group)) > 64) {
        return E_INVALIDARG;
    }
    NotificationSetting setting;
    HRESULT hr = GetSetting(notifications->notifier.Get(), setting);
    // An unpackaged AUMID can have no settings entry until its first real
    // toast. Let Windows apply its delivery policy to that notification.
    if (FAILED(hr) && hr != HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) return hr;
    if (SUCCEEDED(hr) && setting != NotificationSetting_Enabled) {
        return HRESULT_FROM_WIN32(ERROR_ACCESS_DISABLED_BY_POLICY);
    }
    ComPtr<IToastNotification> toast;
    hr = BuildToast(Wide(title), Wide(body), Wide(activation), suppressPopup, toast);
    if (FAILED(hr)) return hr;
    ComPtr<IToastNotification2> toastIdentity;
    hr = toast.As(&toastIdentity);
    if (FAILED(hr)) return hr;
    hr = toastIdentity->put_Tag(HStringReference(Wide(tag)).Get());
    if (FAILED(hr)) return hr;
    hr = toastIdentity->put_Group(HStringReference(Wide(group)).Get());
    if (FAILED(hr)) return hr;
    hr = toastIdentity->put_SuppressPopup(suppressPopup);
    if (FAILED(hr)) return hr;
    return notifications->notifier->Show(toast.Get());
}

int32_t CraNotificationsUninstall(const uint16_t* exe, const uint16_t* aumid,
                                  const uint16_t* activatorClsid) {
    if (notifications) return kBusy;
    Registration registration;
    HRESULT hr = registration.Parse(exe, aumid, activatorClsid);
    if (FAILED(hr)) return hr;
    RegistrationLock lock;
    hr = lock.Acquire(registration.clsid);
    if (FAILED(hr)) return hr;
    RegistrationStatus status{};
    hr = VerifyRegistration(registration, status);
    if (FAILED(hr)) return hr;

    HRESULT history = S_OK;
    if (status.appExists) {
        history = ClearHistory(registration.aumid);
        hr = HRESULT_FROM_WIN32(RegDeleteKeyW(HKEY_CURRENT_USER, registration.appKey.c_str()));
        if (FAILED(hr)) return hr;
    }
    if (status.classExists) {
        hr = HRESULT_FROM_WIN32(RegDeleteKeyW(HKEY_CURRENT_USER,
                                             (registration.classKey + L"\\LocalServer32").c_str()));
        if (FAILED(hr)) return hr;
        hr = HRESULT_FROM_WIN32(RegDeleteKeyW(HKEY_CURRENT_USER, registration.classKey.c_str()));
        if (FAILED(hr)) return hr;
    }
    return history;
}
