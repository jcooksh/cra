#ifndef CRA_WINDOWS_PAGE_EVALUATION_WIN_H_
#define CRA_WINDOWS_PAGE_EVALUATION_WIN_H_

#include <stddef.h>

struct CraWindowsPage;
struct CraHostedEvaluationRequest;

// Both callbacks are made on Chromium's UI thread, after Start returns.
// Reply strings are borrowed during the callback. Release cancels delivery.
extern "C" {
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
