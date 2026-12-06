#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <strsafe.h>
#include <stdlib.h>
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

#define CRA_BROWSER_CLIENTS L"Software\\Clients\\StartMenuInternet"
#define CRA_REGISTERED_APPS L"Software\\RegisteredApplications"
#define CRA_APP_PATHS L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths"
#define CRA_EXECUTABLE_CAPACITY 32768

static const REGSAM browserViews[] = {KEY_WOW64_64KEY, KEY_WOW64_32KEY};

static LSTATUS readRegistration(HKEY root, PCWSTR subkey, PCWSTR name, REGSAM view,
                                PWSTR value, DWORD capacity) {
    HKEY key;
    LSTATUS status = RegOpenKeyExW(root, subkey, 0, KEY_QUERY_VALUE | view, &key);
    if (status != ERROR_SUCCESS) return status;
    DWORD bytes = capacity * sizeof(WCHAR);
    status = RegGetValueW(key, NULL, name, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, NULL, value, &bytes);
    RegCloseKey(key);
    return status;
}

// Installed browsers register a local executable and optional arguments.
// Resolve that file without running the Shell command or probing a network path.
static BOOL registeredExecutable(PWSTR command) {
    PWSTR path = command + wcsspn(command, L" \t");
    PWSTR end = NULL;
    if (*path == L'"') {
        ++path;
        end = wcschr(path, L'"');
    } else {
        for (PWSTR character = path; *character; ++character) {
            if (_wcsnicmp(character, L".exe", 4) == 0 &&
                (character[4] == 0 || character[4] == L' ' || character[4] == L'\t')) {
                end = character + 4;
                break;
            }
        }
    }
    if (!end || end - path < 7 || _wcsnicmp(end - 4, L".exe", 4) != 0) return FALSE;
    *end = 0;
    if (!((path[0] >= L'A' && path[0] <= L'Z') || (path[0] >= L'a' && path[0] <= L'z')) ||
        path[1] != L':' || (path[2] != L'\\' && path[2] != L'/')) return FALSE;
    DWORD attributes = GetFileAttributesW(path);
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return FALSE;
    memmove(command, path, ((size_t)(end - path) + 1) * sizeof(WCHAR));
    return TRUE;
}

static BOOL readExecutable(HKEY hive, PCWSTR key, REGSAM view, PWSTR command, DWORD capacity) {
    return readRegistration(hive, key, NULL, view, command, capacity) == ERROR_SUCCESS &&
        registeredExecutable(command);
}

static void visitInternetClients(HKEY hive, REGSAM view, PWSTR command,
                                 CraRegisteredBrowserVisitor visit, void *context) {
    HKEY clients;
    if (RegOpenKeyExW(hive, CRA_BROWSER_CLIENTS, 0, KEY_ENUMERATE_SUB_KEYS | view, &clients) != ERROR_SUCCESS)
        return;
    WCHAR name[256], key[512];
    for (DWORD index = 0;; ++index) {
        DWORD length = ARRAYSIZE(name);
        LSTATUS status = RegEnumKeyExW(clients, index, name, &length, NULL, NULL, NULL, NULL);
        if (status == ERROR_MORE_DATA) continue;
        if (status != ERROR_SUCCESS) break;
        if (SUCCEEDED(StringCchPrintfW(key, ARRAYSIZE(key), CRA_BROWSER_CLIENTS L"\\%ls" CRA_OPEN, name)) &&
            readExecutable(hive, key, view, command, CRA_EXECUTABLE_CAPACITY)) {
            visit(context, (const uint16_t *)name, (const uint16_t *)command);
        }
    }
    RegCloseKey(clients);
}

static void visitDefaultApps(HKEY hive, REGSAM view, PWSTR command,
                             CraRegisteredBrowserVisitor visit, void *context) {
    HKEY apps;
    if (RegOpenKeyExW(hive, CRA_REGISTERED_APPS, 0, KEY_QUERY_VALUE | view, &apps) != ERROR_SUCCESS) return;
    WCHAR name[512], capabilities[1024], key[1200], progID[256];
    for (DWORD index = 0;; ++index) {
        DWORD length = ARRAYSIZE(name);
        LSTATUS status = RegEnumValueW(apps, index, name, &length, NULL, NULL, NULL, NULL);
        if (status == ERROR_MORE_DATA) continue;
        if (status != ERROR_SUCCESS) break;
        if (readRegistration(hive, CRA_REGISTERED_APPS, name, view, capabilities, ARRAYSIZE(capabilities)) != ERROR_SUCCESS ||
            FAILED(StringCchPrintfW(key, ARRAYSIZE(key), L"%ls\\URLAssociations", capabilities))) continue;
        status = readRegistration(hive, key, L"https", view, progID, ARRAYSIZE(progID));
        if (status != ERROR_SUCCESS) status = readRegistration(hive, key, L"http", view, progID, ARRAYSIZE(progID));
        if (status != ERROR_SUCCESS || !progID[0] || wcschr(progID, L'\\') ||
            FAILED(StringCchPrintfW(key, ARRAYSIZE(key), L"Software\\Classes\\%ls" CRA_OPEN, progID))) continue;

        if (readExecutable(hive, key, view, command, CRA_EXECUTABLE_CAPACITY) ||
            (hive == HKEY_CURRENT_USER && readExecutable(HKEY_LOCAL_MACHINE, key, view, command, CRA_EXECUTABLE_CAPACITY))) {
            visit(context, (const uint16_t *)name, (const uint16_t *)command);
        }
    }
    RegCloseKey(apps);
}

void craVisitRegisteredBrowsers(CraRegisteredBrowserVisitor visit, void *context) {
    if (!visit) return;
    WCHAR *command = calloc(CRA_EXECUTABLE_CAPACITY, sizeof(WCHAR));
    if (!command) return;
    const HKEY hives[] = {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
    for (size_t hive = 0; hive < ARRAYSIZE(hives); ++hive) {
        for (size_t view = 0; view < ARRAYSIZE(browserViews); ++view) {
            visitInternetClients(hives[hive], browserViews[view], command, visit, context);
            visitDefaultApps(hives[hive], browserViews[view], command, visit, context);
        }
    }
    free(command);
}

void craVisitRegisteredAppPath(const uint16_t *executable, CraRegisteredBrowserVisitor visit, void *context) {
    PCWSTR name = (PCWSTR)executable;
    if (!name || !*name || !visit || wcschr(name, L'\\') || wcschr(name, L'/')) return;
    WCHAR key[512];
    if (FAILED(StringCchPrintfW(key, ARRAYSIZE(key), CRA_APP_PATHS L"\\%ls", name))) return;
    WCHAR *command = calloc(CRA_EXECUTABLE_CAPACITY, sizeof(WCHAR));
    if (!command) return;
    const HKEY hives[] = {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
    for (size_t hive = 0; hive < ARRAYSIZE(hives); ++hive) {
        for (size_t view = 0; view < ARRAYSIZE(browserViews); ++view) {
            if (readExecutable(hives[hive], key, browserViews[view], command, CRA_EXECUTABLE_CAPACITY))
                visit(context, executable, (const uint16_t *)command);
        }
    }
    free(command);
}

int craBrowserAppDataDirectory(int roaming, uint16_t *buffer, uint32_t capacity) {
    PWSTR path = NULL;
    if (!buffer || !capacity || FAILED(SHGetKnownFolderPath(roaming ? &FOLDERID_RoamingAppData : &FOLDERID_LocalAppData,
                                                          KF_FLAG_DONT_VERIFY, NULL, &path))) return 0;
    HRESULT copied = StringCchCopyW((PWSTR)buffer, capacity, path);
    CoTaskMemFree(path);
    return SUCCEEDED(copied);
}
