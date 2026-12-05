#ifndef CONTENT_PUBLIC_BROWSER_CRA_VIEWPORT_INPUT_WIN_H_
#define CONTENT_PUBLIC_BROWSER_CRA_VIEWPORT_INPUT_WIN_H_

#include <windows.h>

#include "content/common/content_export.h"

namespace content {

struct CraViewportInput {
  int(__cdecl* first_mouse)();
  // NSEvent left down/up/drag/move types, in the Swift window's logical
  // bottom-left coordinates. Return zero to consume before Views dispatch.
  int(__cdecl* pointer)(void*, int*, double*, double*, unsigned*, double, int) = nullptr;
};

// The browser UI thread owns the callback slots. They must outlive the widget.
CONTENT_EXPORT bool InstallCraViewportInput(HWND viewport, const CraViewportInput* input);

}  // namespace content

#endif  // CONTENT_PUBLIC_BROWSER_CRA_VIEWPORT_INPUT_WIN_H_
