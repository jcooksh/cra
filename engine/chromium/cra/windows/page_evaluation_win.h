#ifndef CRA_WINDOWS_PAGE_EVALUATION_WIN_H_
#define CRA_WINDOWS_PAGE_EVALUATION_WIN_H_

#include <stddef.h>

struct CraWindowsPage;
struct CraHostedEvaluationRequest;

extern "C" {
// Dispatches app-supplied script to this live page or its open DevTools frontend.
__declspec(dllexport) int __cdecl CraExecuteHostedPageJavaScript(
    CraWindowsPage* page, const char* script, size_t script_size, int in_devtools);

// Callbacks run on Chromium's UI thread after Start returns. Reply strings
// are borrowed during the callback. Release cancels delivery.
using CraHostedEvaluationCurrent = int(__cdecl*)(void*);
using CraHostedEvaluationReply =
    void(__cdecl*)(void*, const char*, const char*);
__declspec(dllexport) CraHostedEvaluationRequest* __cdecl
CraEvaluateHostedPage(CraWindowsPage* page,
                      const char* params,
                      size_t params_size,
                      void* context,
                      CraHostedEvaluationCurrent current,
                      CraHostedEvaluationReply reply);
__declspec(dllexport) void __cdecl
CraReleaseHostedEvaluation(CraHostedEvaluationRequest* request);
}

#endif  // CRA_WINDOWS_PAGE_EVALUATION_WIN_H_
