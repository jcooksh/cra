#include "NativeUpdate.h"

#include <winhttp.h>

#include <array>
#include <string_view>

namespace {
struct InternetHandle {
    HINTERNET value;
    ~InternetHandle() { if (value) WinHttpCloseHandle(value); }
};

std::wstring Wide(const std::string &utf8) {
    if (utf8.empty() || utf8.size() > 32768) return {};
    int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                                   static_cast<int>(utf8.size()), nullptr, 0);
    if (!size) return {};
    std::wstring wide(size, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                        static_cast<int>(utf8.size()), wide.data(), size);
    return wide;
}

bool IsLoopback(const std::wstring &host) {
    return _wcsicmp(host.c_str(), L"localhost") == 0 || host == L"127.0.0.1" ||
           host == L"[::1]" || host == L"::1";
}
}

bool CraUpdate::Receive(const std::string &url, uint64_t maximumSize,
                        const ReceiveBytes &receive, std::string &error) {
    auto failure = [&](const char *operation) {
        error = std::string(operation) + " (WinHTTP " + std::to_string(GetLastError()) + ").";
        return false;
    };
    const auto wide = Wide(url);
    URL_COMPONENTS parsed{};
    parsed.dwStructSize = sizeof(parsed);
    parsed.dwHostNameLength = parsed.dwUrlPathLength = parsed.dwExtraInfoLength =
        parsed.dwUserNameLength = parsed.dwPasswordLength = DWORD(-1);
    if (wide.empty() || !WinHttpCrackUrl(wide.c_str(), 0, 0, &parsed)) return failure("Invalid update URL");
    const std::wstring host(parsed.lpszHostName, parsed.dwHostNameLength);
    const bool https = parsed.nScheme == INTERNET_SCHEME_HTTPS;
    if ((!https && (parsed.nScheme != INTERNET_SCHEME_HTTP || !IsLoopback(host))) ||
        parsed.dwUserNameLength || parsed.dwPasswordLength) {
        error = "Cra updates require HTTPS or a loopback test server.";
        return false;
    }

    std::wstring path(parsed.lpszUrlPath, parsed.dwUrlPathLength);
    if (parsed.dwExtraInfoLength) path.append(parsed.lpszExtraInfo, parsed.dwExtraInfoLength);
    if (path.empty()) path = L"/";
    DWORD proxy = https ? WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY : WINHTTP_ACCESS_TYPE_NO_PROXY;
    InternetHandle session{WinHttpOpen(L"Cra Windows Updater", proxy, WINHTTP_NO_PROXY_NAME,
                                      WINHTTP_NO_PROXY_BYPASS, 0)};
    if (!session.value || !WinHttpSetTimeouts(session.value, 30000, 30000, 30000, 30000))
        return failure("Could not start update request");
    InternetHandle connection{WinHttpConnect(session.value, host.c_str(), parsed.nPort, 0)};
    if (!connection.value) return failure("Could not connect to the update server");
    InternetHandle request{WinHttpOpenRequest(connection.value, L"GET", path.c_str(), nullptr,
                                             WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                                             https ? WINHTTP_FLAG_SECURE : 0)};
    if (!request.value) return failure("Could not open update request");

    DWORD redirects = https ? WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP :
                              WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
    if (!WinHttpSetOption(request.value, WINHTTP_OPTION_REDIRECT_POLICY, &redirects, sizeof(redirects)) ||
        !WinHttpSendRequest(request.value, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                            WINHTTP_NO_REQUEST_DATA, 0, 0, 0) ||
        !WinHttpReceiveResponse(request.value, nullptr)) return failure("Update request failed");

    DWORD status = 0;
    DWORD statusSize = sizeof(status);
    if (!WinHttpQueryHeaders(request.value, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &statusSize,
                             WINHTTP_NO_HEADER_INDEX)) return failure("Could not read update status");
    if (status != HTTP_STATUS_OK) {
        error = "The update server returned HTTP " + std::to_string(status) + ".";
        return false;
    }

    std::array<uint8_t, 64 * 1024> bytes{};
    uint64_t size = 0;
    for (;;) {
        DWORD read = 0;
        if (!WinHttpReadData(request.value, bytes.data(), static_cast<DWORD>(bytes.size()), &read))
            return failure("Could not read update data");
        if (read == 0) return true;
        if (read > maximumSize - size) {
            error = "The update server returned more data than expected.";
            return false;
        }
        size += read;
        if (!receive(bytes.data(), read)) {
            error = "Could not save update data.";
            return false;
        }
    }
}
