#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <roapi.h>
#include <winrt/Windows.System.Profile.h>
#include <winrt/Windows.Storage.Streams.h>
#include <cstring>

#include "SyncIdentity.h"

namespace {
class Apartment {
    HRESULT status = RoInitialize(RO_INIT_MULTITHREADED);

public:
    ~Apartment() { if (SUCCEEDED(status)) RoUninitialize(); }
    explicit operator bool() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};
}

size_t craReadSyncSystemID(uint8_t *output, size_t capacity) {
    if (!output || !capacity) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    try {
        using winrt::Windows::System::Profile::SystemIdentification;
        const auto identity = SystemIdentification::GetSystemIdForPublisher().Id();
        const auto size = identity.Length();
        const auto bytes = identity.data();
        if (!size || size > capacity || !bytes) return 0;
        std::memcpy(output, bytes, size);
        return size;
    } catch (const winrt::hresult_error &) {
        return 0;
    }
}

size_t craReadSyncUserSID(uint8_t *output, size_t capacity) {
    if (!output || !capacity) return 0;
    struct TokenUserBuffer {
        TOKEN_USER user;
        uint8_t sidStorage[SECURITY_MAX_SID_SIZE];
    } token = {};
    DWORD size = 0;
    if (!GetTokenInformation(GetCurrentProcessToken(), TokenUser, &token, sizeof(token), &size)) return 0;
    const auto sid = token.user.User.Sid;
    if (!sid || !IsValidSid(sid)) return 0;
    const auto sidSize = GetLengthSid(sid);
    if (!sidSize || sidSize > capacity || !CopySid(sidSize, output, sid)) return 0;
    return sidSize;
}
