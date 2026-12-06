#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <commctrl.h>
#include <oleacc.h>
#include <oleidl.h>
#include <oleauto.h>

#include <algorithm>
#include <atomic>
#include <memory>
#include <new>
#include <string>
#include <utility>
#include <vector>

#include "WinHost.h"

#pragma comment(lib, "oleacc.lib")
#pragma comment(lib, "oleaut32.lib")

namespace {

std::wstring CopyText(const uint16_t *text) {
    return text ? std::wstring(reinterpret_cast<const wchar_t *>(text)) : std::wstring();
}

struct Element {
    long id;
    long parent;
    CraAXRole role;
    uint32_t flags;
    RECT bounds;
    std::wstring label, value, help;
};

constexpr wchar_t kProperty[] = L"CraAccessibilityProvider";

UINT RefreshMessage() {
    static const UINT message = RegisterWindowMessageW(L"CraRefreshAccessibility");
    return message;
}

void AppendElement(void *writer, const CraAXElement *row) {
    auto &elements = *static_cast<std::vector<Element> *>(writer);
    elements.push_back({row->id, row->parent, row->role, row->flags,
                        {row->left, row->top, row->left + row->width, row->top + row->height},
                        CopyText(row->label), CopyText(row->value), CopyText(row->help)});
}

struct Host {
    HWND window;
    void *context;
    CraAXSnapshot snapshot;
    CraAXAction action;
    bool uninitialize;
    bool dirty = true;
    bool refreshing = false;
    bool refreshPosted = false;
    bool observed = false;
    std::vector<Element> elements;

    bool IsConnected() const {
        return window && GetWindowThreadProcessId(window, nullptr) == GetCurrentThreadId();
    }

    const Element *Find(long id) const {
        auto it = std::find_if(elements.begin(), elements.end(), [id](const Element &row) { return row.id == id; });
        return it != elements.end() ? &*it : nullptr;
    }

    std::vector<long> Children(long parent) const {
        std::vector<long> children;
        for (const auto &row : elements) {
            if (row.parent == parent) children.push_back(row.id);
        }
        return children;
    }

    void Update(bool announce = false) {
        if (!dirty || refreshing || !IsConnected()) return;
        refreshing = true;
        std::vector<Element> next;
        snapshot(context, &next, AppendElement);
        auto before = std::move(elements);
        elements = std::move(next);
        dirty = false;
        refreshing = false;
        if (!announce) return;

        bool reordered = before.size() != elements.size() ||
            !std::equal(before.begin(), before.end(), elements.begin(), [](const Element &a, const Element &b) {
                return a.id == b.id && a.parent == b.parent && a.role == b.role;
            });
        // Install the new tree before notifying an in-context client.
        std::vector<std::pair<DWORD, long>> changes;
        if (reordered) changes.emplace_back(EVENT_OBJECT_REORDER, OBJID_CLIENT);
        for (const auto &row : elements) {
            if ((row.flags & CraAXFocused) && std::none_of(before.begin(), before.end(), [&row](const Element &old) {
                return old.id == row.id && (old.flags & CraAXFocused);
            })) {
                changes.emplace_back(EVENT_OBJECT_FOCUS, row.id);
            }
            if (reordered) continue;
            const auto &old = before[&row - elements.data()];
            if (old.flags != row.flags) changes.emplace_back(EVENT_OBJECT_STATECHANGE, row.id);
            if (old.label != row.label) changes.emplace_back(EVENT_OBJECT_NAMECHANGE, row.id);
            if (old.value != row.value) changes.emplace_back(EVENT_OBJECT_VALUECHANGE, row.id);
        }
        for (const auto &[event, id] : changes) {
            if (!IsConnected()) break;
            NotifyWinEvent(event, window, id, CHILDID_SELF);
        }
    }
};

long Role(CraAXRole role) {
    switch (role) {
    case CraAXButton: return ROLE_SYSTEM_PUSHBUTTON;
    case CraAXMenu: return ROLE_SYSTEM_MENUPOPUP;
    case CraAXMenuItem: return ROLE_SYSTEM_MENUITEM;
    case CraAXCheckBox: return ROLE_SYSTEM_CHECKBUTTON;
    case CraAXPopUpButton: return ROLE_SYSTEM_BUTTONDROPDOWN;
    case CraAXStaticText: return ROLE_SYSTEM_STATICTEXT;
    case CraAXTextField: return ROLE_SYSTEM_TEXT;
    case CraAXImage: return ROLE_SYSTEM_GRAPHIC;
    case CraAXLink: return ROLE_SYSTEM_LINK;
    case CraAXRow: return ROLE_SYSTEM_ROW;
    case CraAXScrollArea: return ROLE_SYSTEM_PANE;
    case CraAXGroup: return ROLE_SYSTEM_GROUPING;
    case CraAXToolbar: return ROLE_SYSTEM_TOOLBAR;
    case CraAXProgressIndicator: return ROLE_SYSTEM_PROGRESSBAR;
    }
    return ROLE_SYSTEM_CLIENT;
}

long State(uint32_t flags) {
    long result = 0;
    if (flags & CraAXDisabled) result |= STATE_SYSTEM_UNAVAILABLE;
    if (flags & CraAXChecked) result |= STATE_SYSTEM_CHECKED;
    if (flags & CraAXFocusable) result |= STATE_SYSTEM_FOCUSABLE;
    if (flags & CraAXFocused) result |= STATE_SYSTEM_FOCUSED;
    if (flags & CraAXOffscreen) result |= STATE_SYSTEM_OFFSCREEN;
    if (flags & CraAXReadOnly) result |= STATE_SYSTEM_READONLY;
    if (flags & CraAXSelected) result |= STATE_SYSTEM_SELECTED;
    return result;
}

HRESULT ReturnText(const std::wstring &text, BSTR *out) {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (text.empty()) return S_FALSE;
    *out = SysAllocStringLen(text.data(), static_cast<UINT>(text.size()));
    return *out ? S_OK : E_OUTOFMEMORY;
}

HRESULT AccessibleTypeInfo(ITypeInfo **info) {
    ITypeLib *library = nullptr;
    HRESULT status = LoadRegTypeLib(LIBID_Accessibility, 1, 1, LOCALE_SYSTEM_DEFAULT, &library);
    if (FAILED(status)) return status;
    status = library->GetTypeInfoOfGuid(IID_IAccessible, info);
    library->Release();
    return status;
}

class Accessible final : public IAccessible, public IOleWindow {
public:
    Accessible(std::shared_ptr<Host> host, long id) : host_(std::move(host)), id_(id) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid == IID_IUnknown || iid == IID_IDispatch || iid == IID_IAccessible) {
            *out = static_cast<IAccessible *>(this);
        } else if (iid == IID_IOleWindow) {
            *out = static_cast<IOleWindow *>(this);
        } else {
            return E_NOINTERFACE;
        }
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
    ULONG STDMETHODCALLTYPE Release() override {
        const auto remaining = --refs_;
        if (!remaining) delete this;
        return remaining;
    }
    HRESULT STDMETHODCALLTYPE GetWindow(HWND *out) override {
        if (!out) return E_POINTER;
        *out = host_->window;
        return Ready() ? S_OK : CO_E_OBJNOTCONNECTED;
    }
    HRESULT STDMETHODCALLTYPE ContextSensitiveHelp(BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetTypeInfoCount(UINT *out) override {
        if (!out) return E_POINTER;
        *out = 1;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetTypeInfo(UINT index, LCID, ITypeInfo **out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        return index == 0 ? AccessibleTypeInfo(out) : DISP_E_BADINDEX;
    }
    HRESULT STDMETHODCALLTYPE GetIDsOfNames(REFIID iid, LPOLESTR *names, UINT count, LCID, DISPID *ids) override {
        if (iid != IID_NULL) return DISP_E_UNKNOWNINTERFACE;
        ITypeInfo *info = nullptr;
        HRESULT status = AccessibleTypeInfo(&info);
        if (FAILED(status)) return status;
        status = DispGetIDsOfNames(info, names, count, ids);
        info->Release();
        return status;
    }
    HRESULT STDMETHODCALLTYPE Invoke(DISPID id, REFIID iid, LCID, WORD flags, DISPPARAMS *params, VARIANT *result,
                                     EXCEPINFO *exception, UINT *badArgument) override {
        if (iid != IID_NULL) return DISP_E_UNKNOWNINTERFACE;
        ITypeInfo *info = nullptr;
        HRESULT status = AccessibleTypeInfo(&info);
        if (FAILED(status)) return status;
        status = DispInvoke(static_cast<IAccessible *>(this), info, id, flags, params, result, exception, badArgument);
        info->Release();
        return status;
    }

    HRESULT STDMETHODCALLTYPE get_accParent(IDispatch **out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (!Ready()) return CO_E_OBJNOTCONNECTED;
        if (id_) return Object(host_->Find(id_)->parent, out);
        return AccessibleObjectFromWindow(host_->window, OBJID_WINDOW, IID_IDispatch,
                                          reinterpret_cast<void **>(out));
    }
    HRESULT STDMETHODCALLTYPE get_accChildCount(long *out) override {
        if (!out) return E_POINTER;
        *out = 0;
        if (!Ready()) return CO_E_OBJNOTCONNECTED;
        *out = static_cast<long>(host_->Children(id_).size());
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE get_accChild(VARIANT child, IDispatch **out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        long id;
        auto status = Resolve(child, id);
        return FAILED(status) ? status : Object(id, out);
    }
    HRESULT STDMETHODCALLTYPE get_accName(VARIANT child, BSTR *out) override {
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        if (id) return ReturnText(host_->Find(id)->label, out);
        const int size = GetWindowTextLengthW(host_->window);
        std::wstring title(size + 1, L'\0');
        title.resize(GetWindowTextW(host_->window, title.data(), size + 1));
        return ReturnText(title, out);
    }
    HRESULT STDMETHODCALLTYPE get_accValue(VARIANT child, BSTR *out) override {
        long id;
        auto status = Resolve(child, id);
        return FAILED(status) ? status : ReturnText(id ? host_->Find(id)->value : std::wstring(), out);
    }
    HRESULT STDMETHODCALLTYPE get_accHelp(VARIANT child, BSTR *out) override {
        long id;
        auto status = Resolve(child, id);
        return FAILED(status) ? status : ReturnText(id ? host_->Find(id)->help : std::wstring(), out);
    }
    HRESULT STDMETHODCALLTYPE get_accDescription(VARIANT child, BSTR *out) override { return get_accHelp(child, out); }
    HRESULT STDMETHODCALLTYPE get_accRole(VARIANT child, VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        out->vt = VT_I4;
        out->lVal = id ? Role(host_->Find(id)->role) : ROLE_SYSTEM_CLIENT;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE get_accState(VARIANT child, VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        out->vt = VT_I4;
        out->lVal = id ? State(host_->Find(id)->flags) : 0;
        if (!IsWindowEnabled(host_->window)) out->lVal |= STATE_SYSTEM_UNAVAILABLE;
        if (!IsWindowVisible(host_->window)) out->lVal |= STATE_SYSTEM_INVISIBLE;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE get_accHelpTopic(BSTR *file, VARIANT, long *topic) override {
        if (!file || !topic) return E_POINTER;
        *file = nullptr;
        *topic = -1;
        return S_FALSE;
    }
    HRESULT STDMETHODCALLTYPE get_accKeyboardShortcut(VARIANT, BSTR *out) override { return ReturnText({}, out); }
    HRESULT STDMETHODCALLTYPE get_accFocus(VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        if (!Ready()) return CO_E_OBJNOTCONNECTED;
        for (const auto &row : host_->elements) {
            if (!(row.flags & CraAXFocused)) continue;
            for (long ancestor = row.id; ancestor; ancestor = host_->Find(ancestor)->parent) {
                if (ancestor == id_) return ToVariant(row.id, out);
            }
            if (!id_) return ToVariant(row.id, out);
        }
        return S_FALSE;
    }
    HRESULT STDMETHODCALLTYPE get_accSelection(VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        return S_FALSE;
    }
    HRESULT STDMETHODCALLTYPE get_accDefaultAction(VARIANT child, BSTR *out) override {
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        const auto *row = host_->Find(id);
        return ReturnText(row && (row->flags & CraAXPressable)
                          ? (row->role == CraAXCheckBox ? ((row->flags & CraAXChecked) ? L"Uncheck" : L"Check") : L"Press")
                          : L"", out);
    }
    HRESULT STDMETHODCALLTYPE accSelect(long flags, VARIANT child) override {
        if (flags != SELFLAG_TAKEFOCUS) return E_NOTIMPL;
        return Action(child, true);
    }
    HRESULT STDMETHODCALLTYPE accLocation(long *x, long *y, long *width, long *height, VARIANT child) override {
        if (!x || !y || !width || !height) return E_POINTER;
        *x = *y = *width = *height = 0;
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        RECT bounds;
        if (id) bounds = host_->Find(id)->bounds;
        else if (!GetClientRect(host_->window, &bounds)) return E_FAIL;
        POINT origin{bounds.left, bounds.top};
        if (!ClientToScreen(host_->window, &origin)) return E_FAIL;
        *x = origin.x;
        *y = origin.y;
        *width = bounds.right - bounds.left;
        *height = bounds.bottom - bounds.top;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE accNavigate(long direction, VARIANT start, VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        long id;
        auto status = Resolve(start, id);
        if (FAILED(status)) return status;
        if (direction == NAVDIR_FIRSTCHILD || direction == NAVDIR_LASTCHILD) {
            auto children = host_->Children(id);
            if (children.empty()) return S_FALSE;
            return ToVariant(direction == NAVDIR_FIRSTCHILD ? children.front() : children.back(), out);
        }
        if ((direction == NAVDIR_NEXT || direction == NAVDIR_PREVIOUS) && id) {
            auto siblings = host_->Children(host_->Find(id)->parent);
            auto it = std::find(siblings.begin(), siblings.end(), id);
            if (direction == NAVDIR_NEXT && it + 1 != siblings.end()) return ToVariant(*(it + 1), out);
            if (direction == NAVDIR_PREVIOUS && it != siblings.begin()) return ToVariant(*(it - 1), out);
            return S_FALSE;
        }
        return E_NOTIMPL;
    }
    HRESULT STDMETHODCALLTYPE accHitTest(long x, long y, VARIANT *out) override {
        if (!out) return E_POINTER;
        VariantInit(out);
        if (!Ready()) return CO_E_OBJNOTCONNECTED;
        POINT point{x, y};
        if (!ScreenToClient(host_->window, &point)) return E_FAIL;
        RECT bounds;
        if (id_) bounds = host_->Find(id_)->bounds;
        else if (!GetClientRect(host_->window, &bounds)) return E_FAIL;
        if (!PtInRect(&bounds, point)) return S_FALSE;
        return ToVariant(Hit(id_, point), out);
    }
    HRESULT STDMETHODCALLTYPE accDoDefaultAction(VARIANT child) override { return Action(child, false); }
    HRESULT STDMETHODCALLTYPE put_accName(VARIANT, BSTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE put_accValue(VARIANT, BSTR) override { return E_NOTIMPL; }

private:
    bool Ready() {
        if (!host_->IsConnected()) return false;
        host_->Update();
        return !id_ || host_->Find(id_);
    }

    HRESULT Resolve(VARIANT child, long &id) {
        if (!Ready()) return CO_E_OBJNOTCONNECTED;
        if (child.vt != VT_I4 || child.lVal < 0) return E_INVALIDARG;
        if (child.lVal == CHILDID_SELF) {
            id = id_;
            return S_OK;
        }
        auto children = host_->Children(id_);
        if (static_cast<size_t>(child.lVal) > children.size()) return E_INVALIDARG;
        id = children[child.lVal - 1];
        return S_OK;
    }

    HRESULT Object(long id, IDispatch **out) {
        auto *object = new (std::nothrow) Accessible(host_, id);
        if (!object) return E_OUTOFMEMORY;
        *out = object;
        return S_OK;
    }

    HRESULT ToVariant(long id, VARIANT *out) {
        if (id == id_) {
            out->vt = VT_I4;
            out->lVal = CHILDID_SELF;
            return S_OK;
        }
        auto status = Object(id, &out->pdispVal);
        if (SUCCEEDED(status)) out->vt = VT_DISPATCH;
        return status;
    }

    long Hit(long parent, POINT point) {
        auto children = host_->Children(parent);
        for (auto i = children.rbegin(); i != children.rend(); ++i) {
            const auto *row = host_->Find(*i);
            if (!(row->flags & CraAXOffscreen) && PtInRect(&row->bounds, point)) return Hit(*i, point);
        }
        return parent;
    }

    HRESULT Action(VARIANT child, bool focus) {
        long id;
        auto status = Resolve(child, id);
        if (FAILED(status)) return status;
        const auto *row = host_->Find(id);
        if (!row || !(row->flags & (focus ? CraAXFocusable : CraAXPressable))) return E_NOTIMPL;
        if ((row->flags & CraAXDisabled) || !IsWindowEnabled(host_->window) || !IsWindowVisible(host_->window)) {
            return E_ACCESSDENIED;
        }
        return host_->action(host_->context, id, focus ? 1 : 0) ? S_OK : E_FAIL;
    }

    std::atomic<ULONG> refs_{1};
    const std::shared_ptr<Host> host_;
    const long id_;
};

LRESULT CALLBACK AccessibilityProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                                   UINT_PTR subclass, DWORD_PTR data) {
    auto &owner = *reinterpret_cast<std::shared_ptr<Host> *>(data);
    const auto host = owner;
    if (message == WM_GETOBJECT && (static_cast<LONG>(lparam) == OBJID_CLIENT || static_cast<LONG>(lparam) > 0)) {
        host->Update();
        const long id = static_cast<LONG>(lparam) == OBJID_CLIENT ? 0 : static_cast<LONG>(lparam);
        if (!id || host->Find(id)) {
            host->observed = true;
            auto *accessible = new (std::nothrow) Accessible(host, id);
            if (!accessible) return 0;
            auto result = LresultFromObject(IID_IAccessible, wparam, static_cast<IAccessible *>(accessible));
            accessible->Release();
            return result;
        }
    } else if (message == RefreshMessage()) {
        host->refreshPosted = false;
        host->Update(true);
        return 0;
    } else if (message == WM_NCDESTROY) {
        RemovePropW(window, kProperty);
        RemoveWindowSubclass(window, AccessibilityProc, subclass);
        host->window = nullptr;
        delete &owner;
        auto result = DefSubclassProc(window, message, wparam, lparam);
        if (host->uninitialize) CoUninitialize();
        return result;
    }
    return DefSubclassProc(window, message, wparam, lparam);
}

} // namespace

int craInstallAccessibility(void *hwnd, void *context, CraAXSnapshot snapshot, CraAXAction action) {
    HWND window = static_cast<HWND>(hwnd);
    if (!window || !context || !snapshot || !action || GetPropW(window, kProperty)) return 0;
    const HRESULT apartment = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(apartment)) return 0;
    auto state = std::make_unique<std::shared_ptr<Host>>(std::make_shared<Host>(Host{window, context, snapshot, action, true}));
    if (!SetPropW(window, kProperty, state.get()) ||
        !SetWindowSubclass(window, AccessibilityProc, 1, reinterpret_cast<DWORD_PTR>(state.get()))) {
        RemovePropW(window, kProperty);
        CoUninitialize();
        return 0;
    }
    state.release();
    return 1;
}

void craInvalidateAccessibility(void *hwnd) {
    HWND window = static_cast<HWND>(hwnd);
    auto *data = static_cast<std::shared_ptr<Host> *>(GetPropW(window, kProperty));
    if (!data) return;
    auto &host = **data;
    host.dirty = true;
    if (host.observed && !host.refreshing && !host.refreshPosted) {
        host.refreshPosted = PostMessageW(window, RefreshMessage(), 0, 0) != 0;
    }
}
