#ifndef CRA_WINDOWS_HOSTED_WEB_APPS_H_
#define CRA_WINDOWS_HOSTED_WEB_APPS_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraWindowsPage CraWindowsPage;

typedef void(__cdecl* CraWebAppRows)(void* context, const char* rows, size_t length);
typedef void(__cdecl* CraWebAppRemoved)(void* context, int removed);
typedef void(__cdecl* CraWebAppInstalled)(void* context, const char* id);
typedef int(__cdecl* CraWebAppLink)(const char* url, const char* scope, const char* folder);

__declspec(dllexport) void __cdecl CraReadHostedWebAppInstall(CraWindowsPage* page, void* context, CraWebAppRows reply);
__declspec(dllexport) void __cdecl CraCompleteHostedWebAppInstall(CraWindowsPage* page, const wchar_t* name,
                                                                 void* context, CraWebAppInstalled reply);
__declspec(dllexport) void __cdecl CraVisitHostedWebApps(const wchar_t* folder, void* context, CraWebAppRows reply);
__declspec(dllexport) int __cdecl CraOpenHostedWebApp(const wchar_t* folder, const char* id);
__declspec(dllexport) void __cdecl CraRemoveHostedWebApp(const wchar_t* folder, const char* id,
                                                       void* context, CraWebAppRemoved reply);
__declspec(dllexport) int __cdecl CraSetHostedWebAppLinkHandler(CraWebAppLink handler);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CRA_WINDOWS_HOSTED_WEB_APPS_H_
