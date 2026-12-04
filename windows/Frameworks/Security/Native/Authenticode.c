#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincrypt.h>
#include <softpub.h>
#include <wintrust.h>

#include "Authenticode.h"

bool CraGetAuthenticodeSigner(const wchar_t *path, uint8_t hash[CRA_SIGNER_SHA256_BYTES]) {
    HANDLE handle = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING,
                                FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (handle == INVALID_HANDLE_VALUE) return false;

    bool verified = false;
    BY_HANDLE_FILE_INFORMATION metadata;
    if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &metadata) ||
        (metadata.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) {
        CloseHandle(handle);
        return false;
    }

    WINTRUST_FILE_INFO file = {
        .cbStruct = sizeof(file),
        .pcwszFilePath = path,
        .hFile = handle,
    };
    WINTRUST_SIGNATURE_SETTINGS signatures = {
        .cbStruct = sizeof(signatures),
        .dwIndex = 0,
        .dwFlags = WSS_VERIFY_SPECIFIC | WSS_GET_SECONDARY_SIG_COUNT,
    };
    WINTRUST_DATA trust = {
        .cbStruct = sizeof(trust),
        .dwUIChoice = WTD_UI_NONE,
        .fdwRevocationChecks = WTD_REVOKE_WHOLECHAIN,
        .dwUnionChoice = WTD_CHOICE_FILE,
        .pFile = &file,
        .dwStateAction = WTD_STATEACTION_VERIFY,
        .dwProvFlags = WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT | WTD_DISABLE_MD2_MD4,
        .pSignatureSettings = &signatures,
    };
    GUID policy = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    const LONG status = WinVerifyTrust(INVALID_HANDLE_VALUE, &policy, &trust);
    if (status == ERROR_SUCCESS && signatures.dwVerifiedSigIndex == 0 && !signatures.cSecondarySigs &&
        trust.hWVTStateData) {
        // The provider state ties the certificate to the successful trust
        // decision. A separate PKCS#7 query could pick a different signer.
        typedef CRYPT_PROVIDER_DATA *(WINAPI *ProviderDataForState)(HANDLE);
        const HMODULE wintrust = GetModuleHandleW(L"wintrust.dll");
        const ProviderDataForState getProvider = wintrust
            ? (ProviderDataForState)GetProcAddress(wintrust, "WTHelperProvDataFromStateData") : NULL;
        const CRYPT_PROVIDER_DATA *provider = getProvider ? getProvider(trust.hWVTStateData) : NULL;
        const CRYPT_PROVIDER_SGNR *signer = provider && provider->csSigners == 1 ? provider->pasSigners : NULL;
        if (signer && signer->dwError == ERROR_SUCCESS && signer->csCertChain && signer->pasCertChain) {
            const PCCERT_CONTEXT leaf = signer->pasCertChain[0].pCert;
            DWORD hashSize = CRA_SIGNER_SHA256_BYTES;
            verified = leaf && CryptHashCertificate2(L"SHA256", 0, NULL, leaf->pbCertEncoded,
                                                     leaf->cbCertEncoded, hash, &hashSize) &&
                       hashSize == CRA_SIGNER_SHA256_BYTES;
        }
    }
    trust.dwStateAction = WTD_STATEACTION_CLOSE;
    WinVerifyTrust(INVALID_HANDLE_VALUE, &policy, &trust);
    CloseHandle(handle);
    return verified;
}
