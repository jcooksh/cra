#ifndef CRA_WINDOWS_HOSTED_BROWSER_DIAGNOSTICS_H_
#define CRA_WINDOWS_HOSTED_BROWSER_DIAGNOSTICS_H_

typedef struct CraBrowserDiagnosticRequest CraBrowserDiagnosticRequest;
typedef void(__cdecl* CraBrowserDiagnosticReply)(void* context,
                                                  const char* result,
                                                  const char* error);

enum CraBrowserDiagnostic {
  CraBrowserVersion = 1,
  CraBrowserSystemInfo = 2,
};

// Request and release on the hosted Chromium UI thread. The callback runs on
// that thread after the request returns. Release cancels any pending callback.
extern "C" __declspec(dllexport) CraBrowserDiagnosticRequest* __cdecl
CraRequestHostedBrowserDiagnostic(int diagnostic,
                                  void* context,
                                  CraBrowserDiagnosticReply callback);
extern "C" __declspec(dllexport) void __cdecl
CraReleaseHostedBrowserDiagnostic(CraBrowserDiagnosticRequest* request);

#endif  // CRA_WINDOWS_HOSTED_BROWSER_DIAGNOSTICS_H_
