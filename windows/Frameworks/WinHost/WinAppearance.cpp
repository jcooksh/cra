#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <roapi.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "WinHost.h"

namespace {
class Apartment {
    HRESULT status = RoInitialize(RO_INIT_SINGLETHREADED);

public:
    ~Apartment() { if (SUCCEEDED(status)) RoUninitialize(); }
    explicit operator bool() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};
}

int32_t craReadSystemDarkAppearance(void) {
    // Keep the UI apartment alive between reads. WinRT retains activation state
    // for the thread, even though each settings object below is short-lived.
    thread_local Apartment apartment;
    if (!apartment) return -1;
    try {
        using namespace winrt::Windows::UI::ViewManagement;
        const auto foreground = UISettings().GetColorValue(UIColorType::Foreground);
        return 2 * foreground.R + 5 * foreground.G + foreground.B > 8 * 128;
    } catch (const winrt::hresult_error &) {
        return -1;
    }
}
