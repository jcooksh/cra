#ifndef CRA_WINDOWS_HOSTED_PAGE_PRINT_WIN_H_
#define CRA_WINDOWS_HOSTED_PAGE_PRINT_WIN_H_

struct CraWindowsPage;

// Opens Chromium's system dialog on this selected, visible page's UI thread.
// Printing remains subject to the user's choice in the dialog.
extern "C" __declspec(dllexport) int __cdecl CraPrintHostedPage(
    CraWindowsPage* page);

#endif  // CRA_WINDOWS_HOSTED_PAGE_PRINT_WIN_H_
