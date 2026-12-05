#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <commctrl.h>
#include <ole2.h>
#include <shlguid.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <atomic>
#include <cstring>
#include <utility>
#include <new>

#include "WinHost.h"

using Microsoft::WRL::ComPtr;

namespace {

constexpr DWORD kDropEffects = DROPEFFECT_COPY | DROPEFFECT_MOVE | DROPEFFECT_LINK;

FORMATETC GlobalFormat(uint32_t format) {
    return FORMATETC{static_cast<CLIPFORMAT>(format), nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

DWORD ModifierEffect(DWORD keys) {
    constexpr DWORD alt = 0x20; // MK_ALT in OLE key state.
    if ((keys & alt) || (keys & (MK_CONTROL | MK_SHIFT)) == (MK_CONTROL | MK_SHIFT)) return DROPEFFECT_LINK;
    if (keys & MK_CONTROL) return DROPEFFECT_COPY;
    if (keys & MK_SHIFT) return DROPEFFECT_MOVE;
    return DROPEFFECT_NONE;
}

DWORD ChooseEffect(DWORD effects, DWORD preferred) {
    if (preferred && (effects & preferred)) return preferred;
    for (DWORD bit : {DROPEFFECT_COPY, DROPEFFECT_MOVE, DROPEFFECT_LINK}) {
        if (effects & bit) return bit;
    }
    return DROPEFFECT_NONE;
}

class DropTarget final : public IDropTarget {
public:
    DropTarget(HWND window, void *context, CraDropDestination destination)
        : window_(window), context_(context), destination_(destination) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **result) override {
        if (!result) return E_POINTER;
        *result = nullptr;
        if (iid != IID_IUnknown && iid != IID_IDropTarget) return E_NOINTERFACE;
        *result = static_cast<IDropTarget *>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
    ULONG STDMETHODCALLTYPE Release() override {
        const auto remaining = --references_;
        if (!remaining) delete this;
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE DragEnter(IDataObject *data, DWORD keys, POINTL location, DWORD *effect) override {
        if (!effect) return E_POINTER;
        const auto allowed = *effect;
        *effect = DROPEFFECT_NONE;
        if (!window_ || !data) return S_OK;
        const ComPtr<DropTarget> keepAlive(this);
        Leave();
        if (!window_) return S_OK;
        data_ = data;
        preferred_ = PreferredEffect(data);
        *effect = Deliver(CraDropEnter, keys, location, allowed);
        if (window_ && data_) {
            if (!helper_) CoCreateInstance(CLSID_DragDropHelper, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&helper_));
            POINT screen{location.x, location.y};
            helperEntered_ = helper_ && SUCCEEDED(helper_->DragEnter(window_, data, &screen, *effect));
        }
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL location, DWORD *effect) override {
        if (!effect) return E_POINTER;
        const ComPtr<DropTarget> keepAlive(this);
        *effect = data_ ? Deliver(CraDropOver, keys, location, *effect) : DROPEFFECT_NONE;
        if (helperEntered_) {
            POINT screen{location.x, location.y};
            helper_->DragOver(&screen, *effect);
        }
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DragLeave() override {
        const ComPtr<DropTarget> keepAlive(this);
        Leave();
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Drop(IDataObject *data, DWORD keys, POINTL location, DWORD *effect) override {
        if (!effect) return E_POINTER;
        const ComPtr<DropTarget> keepAlive(this);
        // OLE normally called DragEnter first. Support a replacement data
        // object by giving it a clean destination lifecycle.
        if (window_ && data && data_.Get() != data) {
            DWORD entering = *effect;
            DragEnter(data, keys, location, &entering);
        }
        *effect = data_ && data ? Deliver(CraDropPerform, keys, location, *effect) : DROPEFFECT_NONE;
        if (helperEntered_) {
            helperEntered_ = false;
            POINT screen{location.x, location.y};
            helper_->Drop(data, &screen, *effect);
        }
        data_.Reset();
        return S_OK;
    }

    void Detach() {
        window_ = nullptr;
        Leave();
        destination_ = nullptr;
        context_ = nullptr;
        helper_.Reset();
    }

private:
    static DWORD PreferredEffect(IDataObject *data) {
        const UINT format = RegisterClipboardFormatW(L"Preferred DropEffect");
        DWORD result = DROPEFFECT_NONE;
        if (format) {
            craReadDropData(data, format, 128, &result, [](void *context, const uint8_t *bytes, uint32_t count) {
                if (count >= sizeof(DWORD)) memcpy(context, bytes, sizeof(DWORD));
            });
        }
        return ChooseEffect(result & kDropEffects, DROPEFFECT_NONE);
    }

    DWORD Deliver(CraDropPhase phase, DWORD keys, POINTL location, DWORD effects) {
        POINT client{location.x, location.y};
        if (!window_ || !IsWindowEnabled(window_) || !ScreenToClient(window_, &client)) {
            Leave();
            return DROPEFFECT_NONE;
        }
        const DWORD requested = ModifierEffect(keys);
        const DWORD allowed = effects & (requested ? requested : kDropEffects);
        const auto accepted = destination_(context_, phase, data_.Get(), client.x, client.y, allowed);
        if (!window_) return DROPEFFECT_NONE;
        return ChooseEffect(allowed & accepted, requested ? requested : preferred_);
    }

    void Leave() {
        if (helperEntered_) {
            helperEntered_ = false;
            helper_->DragLeave();
        }
        if (data_) {
            const auto old = std::move(data_);
            if (destination_) destination_(context_, CraDropLeave, nullptr, 0, 0, 0);
        }
        preferred_ = DROPEFFECT_NONE;
    }

    std::atomic<ULONG> references_{1};
    HWND window_;
    void *context_;
    CraDropDestination destination_;
    ComPtr<IDataObject> data_;
    ComPtr<IDropTargetHelper> helper_;
    DWORD preferred_ = DROPEFFECT_NONE;
    bool helperEntered_ = false;
};

LRESULT CALLBACK DropWindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                                UINT_PTR id, DWORD_PTR data) {
    if (message != WM_NCDESTROY) return DefSubclassProc(window, message, wparam, lparam);
    auto *target = reinterpret_cast<DropTarget *>(data);
    RemoveWindowSubclass(window, DropWindowProc, id);
    RevokeDragDrop(window);
    target->Detach();
    target->Release();
    const auto result = DefSubclassProc(window, message, wparam, lparam);
    OleUninitialize();
    return result;
}

} // namespace

int craRegisterDropDestination(void *hwnd, void *context, CraDropDestination destination) {
    auto window = static_cast<HWND>(hwnd);
    if (!window || !context || !destination || FAILED(OleInitialize(nullptr))) return 0;
    auto *target = new (std::nothrow) DropTarget(window, context, destination);
    if (!target) {
        OleUninitialize();
        return 0;
    }
    if (!SetWindowSubclass(window, DropWindowProc, 1, reinterpret_cast<DWORD_PTR>(target))) {
        target->Release();
        OleUninitialize();
        return 0;
    }
    if (FAILED(RegisterDragDrop(window, target))) {
        RemoveWindowSubclass(window, DropWindowProc, 1);
        target->Release();
        OleUninitialize();
        return 0;
    }
    return 1;
}

void craVisitDropFormats(void *data, void *context, CraDropFormatVisit visit) {
    auto *object = static_cast<IDataObject *>(data);
    if (!object || !visit) return;
    ComPtr<IEnumFORMATETC> formats;
    if (FAILED(object->EnumFormatEtc(DATADIR_GET, &formats)) || !formats) return;
    FORMATETC format;
    // Avoid unbounded enumeration supplied by another process.
    for (unsigned i = 0; i < 512 && formats->Next(1, &format, nullptr) == S_OK; ++i) {
        if ((format.tymed & TYMED_HGLOBAL) && format.dwAspect == DVASPECT_CONTENT && format.lindex == -1 &&
            !format.ptd && format.cfFormat) {
            visit(context, format.cfFormat);
        }
        CoTaskMemFree(format.ptd);
    }
}

int craReadDropData(void *data, uint32_t id, uint32_t maximum, void *context, CraDropDataVisit visit) {
    auto *object = static_cast<IDataObject *>(data);
    if (!object || !id || id > UINT16_MAX || !visit) return 0;
    auto format = GlobalFormat(id);
    STGMEDIUM medium{};
    if (FAILED(object->GetData(&format, &medium))) return 0;
    bool delivered = false;
    if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal) {
        const auto size = GlobalSize(medium.hGlobal);
        if (size && size <= maximum) {
            const auto *memory = static_cast<const uint8_t *>(GlobalLock(medium.hGlobal));
            if (memory) {
                visit(context, memory, static_cast<uint32_t>(size));
                GlobalUnlock(medium.hGlobal);
                delivered = true;
            }
        }
    }
    ReleaseStgMedium(&medium);
    return delivered ? 1 : 0;
}
