#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincrypt.h>
#include <cryptuiapi.h>

#include "CertificateViewer.h"

bool CraShowCertificateChain(void *owner, const wchar_t *title, const uint8_t *der,
                             size_t total, const uint32_t *lengths, size_t count) {
    if (!owner || !IsWindow((HWND)owner) || !der || !lengths || !count || count > total) return false;
    HCERTSTORE chain = CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, CERT_STORE_CREATE_NEW_FLAG, NULL);
    if (!chain) return false;

    PCCERT_CONTEXT leaf = NULL;
    bool shown = false;
    size_t offset = 0;
    for (size_t i = 0; i < count; ++i) {
        DWORD length = lengths[i];
        if (!length || length > total - offset ||
            !CertAddEncodedCertificateToStore(chain, X509_ASN_ENCODING, der + offset,
                                             length, CERT_STORE_ADD_ALWAYS, i == 0 ? &leaf : NULL)) {
            goto done;
        }
        offset += length;
    }
    if (!leaf || offset != total) goto done;

    CRYPTUI_VIEWCERTIFICATE_STRUCTW viewer = {
        .dwSize = sizeof(viewer),
        .hwndParent = (HWND)owner,
        .dwFlags = CRYPTUI_DISABLE_EDITPROPERTIES | CRYPTUI_DISABLE_ADDTOSTORE |
                   CRYPTUI_DISABLE_ISSUERSTATEMENT | CRYPTUI_CACHE_ONLY_URL_RETRIEVAL,
        .szTitle = title,
        .pCertContext = leaf,
        .cStores = 1,
        .rghStores = &chain,
    };
    shown = CryptUIDlgViewCertificateW(&viewer, NULL) != FALSE;

done:
    if (leaf) CertFreeCertificateContext(leaf);
    CertCloseStore(chain, 0);
    return shown;
}
