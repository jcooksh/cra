#include "SandboxInstallAccess.h"

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>

// Match Chromium chrome/installer/setup/configure_app_container_sandbox.cc.
static const wchar_t kChromeInstallFiles[] =
    L"S-1-15-3-1024-3424233489-972189580-2057154623-747635277-1604371224-"
    L"316187997-3786583170-1043257646";
static const wchar_t kLpacChromeInstallFiles[] =
    L"S-1-15-3-1024-2302894289-466761758-1166120688-1039016420-2430351297-"
    L"4240214049-4028510897-3317428798";
static const DWORD kReadExecute = FILE_GENERIC_READ | FILE_GENERIC_EXECUTE;
static const DWORD kInheritToChildren = CONTAINER_INHERIT_ACE | OBJECT_INHERIT_ACE;

static BOOL HasAccessToTree(PACL dacl, PSID capability) {
    for (DWORD i = 0; i < dacl->AceCount; ++i) {
        void *entry;
        if (!GetAce(dacl, i, &entry)) return FALSE;
        const ACE_HEADER *header = entry;
        if (header->AceType != ACCESS_ALLOWED_ACE_TYPE ||
            (header->AceFlags & (kInheritToChildren | INHERIT_ONLY_ACE | NO_PROPAGATE_INHERIT_ACE)) != kInheritToChildren) continue;
        ACCESS_ALLOWED_ACE *ace = entry;
        if ((ace->Mask & kReadExecute) == kReadExecute && EqualSid(&ace->SidStart, capability)) return TRUE;
    }
    return FALSE;
}

static DWORD EnsureCapabilities(HANDLE directory, PACL dacl, BOOL writable) {
    PSID sids[2] = {NULL, NULL};
    PACL updated = NULL;
    DWORD error;
    if (!ConvertStringSidToSidW(kChromeInstallFiles, &sids[0]) ||
        !ConvertStringSidToSidW(kLpacChromeInstallFiles, &sids[1])) {
        error = GetLastError();
    } else if (HasAccessToTree(dacl, sids[0]) && HasAccessToTree(dacl, sids[1])) {
        error = ERROR_SUCCESS;
    } else if (!writable) {
        error = ERROR_ACCESS_DENIED;
    } else {
        EXPLICIT_ACCESS_W access[2] = {0};
        for (DWORD i = 0; i < ARRAYSIZE(access); ++i) {
            access[i].grfAccessPermissions = kReadExecute;
            access[i].grfAccessMode = GRANT_ACCESS;
            access[i].grfInheritance = kInheritToChildren;
            BuildTrusteeWithSidW(&access[i].Trustee, sids[i]);
        }
        error = SetEntriesInAclW(ARRAYSIZE(access), access, dacl, &updated);
        if (error == ERROR_SUCCESS) {
            error = SetSecurityInfo(directory, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                                    NULL, NULL, updated, NULL);
        }
    }
    if (updated) LocalFree(updated);
    if (sids[0]) LocalFree(sids[0]);
    if (sids[1]) LocalFree(sids[1]);
    return error;
}

uint32_t CraEnsureSandboxInstallAccess(const uint16_t *directory) {
    if (!directory || !*directory) return ERROR_INVALID_PARAMETER;
    const DWORD share = FILE_SHARE_READ | FILE_SHARE_WRITE;
    const DWORD flags = FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT;
    HANDLE handle = CreateFileW((const wchar_t *)directory, READ_CONTROL | WRITE_DAC,
                                share, NULL, OPEN_EXISTING, flags, NULL);
    const BOOL writable = handle != INVALID_HANDLE_VALUE;
    if (!writable && GetLastError() == ERROR_ACCESS_DENIED) {
        handle = CreateFileW((const wchar_t *)directory, READ_CONTROL, share, NULL, OPEN_EXISTING, flags, NULL);
    }
    if (handle == INVALID_HANDLE_VALUE) return GetLastError();
    FILE_ATTRIBUTE_TAG_INFO attributes;
    DWORD error;
    if (!GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &attributes, sizeof(attributes))) {
        error = GetLastError();
    } else if ((attributes.FileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) != FILE_ATTRIBUTE_DIRECTORY) {
        error = ERROR_DIRECTORY;
    } else {
        PSECURITY_DESCRIPTOR security = NULL;
        PACL dacl = NULL;
        error = GetSecurityInfo(handle, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, NULL, NULL, &dacl, NULL, &security);
        if (error == ERROR_SUCCESS) error = dacl ? EnsureCapabilities(handle, dacl, writable) : ERROR_INVALID_ACL;
        if (security) LocalFree(security);
    }
    CloseHandle(handle);
    return error;
}
