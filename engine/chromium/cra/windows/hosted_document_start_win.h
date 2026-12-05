#ifndef CRA_WINDOWS_HOSTED_DOCUMENT_START_WIN_H_
#define CRA_WINDOWS_HOSTED_DOCUMENT_START_WIN_H_

#include <stddef.h>

namespace content {
class WebContents;
}

namespace cra {

// Install only when creating a marked WebContents, before its first navigation.
void InstallHostedDocumentStart(content::WebContents& contents);

}  // namespace cra

// Registers the original app's immutable isolated-world script for this
// ChromeMain lifetime. The app calls this on Chromium's UI thread at startup.
extern "C" __declspec(dllexport) int __cdecl
CraConfigureHostedDocumentStart(const char* source, size_t size);

#endif  // CRA_WINDOWS_HOSTED_DOCUMENT_START_WIN_H_
