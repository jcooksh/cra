#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <roapi.h>
#include <winrt/Windows.Devices.Haptics.h>
#include <winrt/Windows.Foundation.Metadata.h>

#include "WinHost.h"

namespace {
class Apartment {
    const HRESULT status = RoInitialize(RO_INIT_SINGLETHREADED);
public:
    ~Apartment() { if (SUCCEEDED(status)) RoUninitialize(); }
    explicit operator bool() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

using winrt::Windows::Devices::Haptics::InputHapticsManager;
using winrt::Windows::Devices::Haptics::KnownSimpleHapticsControllerWaveforms;

bool present() {
    using winrt::Windows::Foundation::Metadata::ApiInformation;
    static const bool available = ApiInformation::IsTypePresent(L"Windows.Devices.Haptics.InputHapticsManager");
    return available;
}

uint16_t waveform(CraHapticPattern pattern) {
    try {
        if (pattern == CraHapticAlignment) return KnownSimpleHapticsControllerWaveforms::Align();
        if (pattern == CraHapticLevelChange) return KnownSimpleHapticsControllerWaveforms::Step();
    } catch (const winrt::hresult_error &) {
        // The OS can expose the manager while lacking the newer waveforms.
    }
    return KnownSimpleHapticsControllerWaveforms::Click();
}
}

int craInputHapticsStatus(void) {
    Apartment apartment;
    if (!apartment) return -1;
    try {
        return !present() ? -1 : (InputHapticsManager::IsSupported() ? 1 : 0);
    } catch (const winrt::hresult_error &) {
        return -1;
    }
}

int craPerformInputHaptic(CraHapticPattern pattern) {
    // Windows routes feedback to the device that owns focus on this UI thread.
    HWND foreground = GetForegroundWindow();
    if (!foreground || GetWindowThreadProcessId(foreground, nullptr) != GetCurrentThreadId()) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    try {
        if (!present() || !InputHapticsManager::IsSupported()) return 0;
        auto manager = InputHapticsManager::GetForCurrentThread();
        return manager && manager.TrySendHapticWaveform(waveform(pattern), 0);
    } catch (const winrt::hresult_error &) {
        return 0;
    }
}
