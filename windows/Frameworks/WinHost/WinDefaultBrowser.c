#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <strsafe.h>
#include "WinHost.h"

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")

#define CRA_CLIENT L"Software\\Clients\\StartMenuInternet\\Cra"
#define CRA_CAPABILITIES CRA_CLIENT L"\\Capabilities"
#define CRA_PROGID L"Cra.URL"
#define CRA_CLASS L"Software\\Classes\\" CRA_PROGID
#define CRA_OPEN L"\\shell\\open\\command"

static LSTATUS writeString(HKEY root, PCWSTR key, PCWSTR name, PCWSTR value) {
    HKEY opened;
    LSTATUS status = RegCreateKeyExW(root, key, 0, NULL, 0, KEY_SET_VALUE, NULL, &opened, NULL);
    if (status != ERROR_SUCCESS) return status;
    DWORD bytes = (DWORD)((wcslen(value) + 1) * sizeof(WCHAR));
    status = RegSetValueExW(opened, name, 0, REG_SZ, (const BYTE *)value, bytes);
    RegCloseKey(opened);
    return status;
}

static LSTATUS checkExisting(HKEY root, PCWSTR key, PCWSTR name, PCWSTR expected) {
    WCHAR value[32768];
    DWORD bytes = sizeof(value);
    LSTATUS status = RegGetValueW(root, key, name, RRF_RT_REG_SZ, NULL, value, &bytes);
    if (status == ERROR_FILE_NOT_FOUND || status == ERROR_PATH_NOT_FOUND) return ERROR_SUCCESS;
    if (status != ERROR_SUCCESS) return status;
    return CompareStringOrdinal(value, -1, expected, -1, TRUE) == CSTR_EQUAL
               ? ERROR_SUCCESS : ERROR_ALREADY_EXISTS;
}

static LSTATUS registerBrowser(HKEY root, PCWSTR executable) {
    if (!executable || !*executable || PathIsRelativeW(executable) ||
        wcschr(executable, L'"') || wcschr(executable, L'%')) return ERROR_INVALID_PARAMETER;
    WCHAR launch[32768], open[32768];
    if (FAILED(StringCchPrintfW(launch, ARRAYSIZE(launch), L"\"%ls\"", executable)) ||
        FAILED(StringCchPrintfW(open, ARRAYSIZE(open), L"\"%ls\" \"%%1\"", executable))) {
        return ERROR_BUFFER_OVERFLOW;
    }

    LSTATUS status = checkExisting(root, L"Software\\RegisteredApplications", L"Cra", CRA_CAPABILITIES);
    if (status == ERROR_SUCCESS) status = checkExisting(root, CRA_CLIENT CRA_OPEN, NULL, launch);
    if (status == ERROR_SUCCESS) status = checkExisting(root, CRA_CLASS CRA_OPEN, NULL, open);
    if (status != ERROR_SUCCESS) return status;

    const struct { PCWSTR key, name, value; } entries[] = {
        {CRA_CLASS, NULL, L"Cra Web Link"},
        {CRA_CLASS, L"URL Protocol", L""},
        {CRA_CLASS CRA_OPEN, NULL, open},
        {CRA_CLIENT, NULL, L"Cra"},
        {CRA_CLIENT CRA_OPEN, NULL, launch},
        {CRA_CAPABILITIES, L"ApplicationName", L"Cra"},
        {CRA_CAPABILITIES, L"ApplicationDescription", L"Cra web browser"},
        {CRA_CAPABILITIES L"\\URLAssociations", L"http", CRA_PROGID},
        {CRA_CAPABILITIES L"\\URLAssociations", L"https", CRA_PROGID},
        // Publish only after the handlers and capabilities exist.
        {L"Software\\RegisteredApplications", L"Cra", CRA_CAPABILITIES},
    };
    for (size_t i = 0; i < ARRAYSIZE(entries); ++i) {
        status = writeString(root, entries[i].key, entries[i].name, entries[i].value);
        if (status != ERROR_SUCCESS) return status;
    }
    return ERROR_SUCCESS;
}

int32_t craRegisterDefaultBrowserCandidate(const uint16_t *executable) {
    LSTATUS status = registerBrowser(HKEY_CURRENT_USER, (PCWSTR)executable);
    if (status == ERROR_SUCCESS) SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, NULL, NULL);
    return status;
}

int craReadWebAssociation(int https, int friendlyName, uint16_t *buffer, uint32_t capacity) {
    if (!buffer || capacity == 0) return 0;
    DWORD length = capacity;
    return AssocQueryStringW(ASSOCF_IS_PROTOCOL | ASSOCF_NOTRUNCATE,
                            friendlyName ? ASSOCSTR_FRIENDLYAPPNAME : ASSOCSTR_EXECUTABLE,
                            https ? L"https" : L"http", NULL, (PWSTR)buffer, &length) == S_OK;
}

static BOOL openSettings(PCWSTR uri) {
    return (INT_PTR)ShellExecuteW(NULL, L"open", uri, NULL, NULL, SW_SHOWNORMAL) > 32;
}

int craOpenDefaultBrowserSettings(void) {
    return openSettings(L"ms-settings:defaultapps?registeredAppUser=Cra") ||
           openSettings(L"ms-settings:defaultapps");
}
