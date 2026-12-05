#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <map>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "uuid.lib")

using Microsoft::WRL::ComPtr;

namespace {

using Bytes = std::vector<uint8_t>;
using Formats = std::map<CLIPFORMAT, Bytes>;

void Append(Bytes &bytes, const void *source, size_t length) {
    const auto *data = static_cast<const uint8_t *>(source);
    bytes.insert(bytes.end(), data, data + length);
}

Bytes WideText(const std::wstring &text) {
    Bytes bytes;
    Append(bytes, text.c_str(), (text.size() + 1) * sizeof(wchar_t));
    return bytes;
}

Bytes CraBytes(const std::string &text) {
    Bytes bytes;
    const uint64_t size = text.size();
    Append(bytes, &size, sizeof(size));
    Append(bytes, text.data(), text.size());
    return bytes;
}

Bytes DroppedFile(std::wstring path) {
    const DROPFILES files{sizeof(DROPFILES), {}, FALSE, TRUE};
    Bytes bytes;
    Append(bytes, &files, sizeof(files));
    std::replace(path.begin(), path.end(), L'/', L'\\');
    const auto name = WideText(path);
    bytes.insert(bytes.end(), name.begin(), name.end());
    const wchar_t end = 0;
    Append(bytes, &end, sizeof(end));
    return bytes;
}

CLIPFORMAT Registered(const wchar_t *name) {
    return static_cast<CLIPFORMAT>(RegisterClipboardFormatW(name));
}

template<class Interface>
class OleObject : public Interface {
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (iid != IID_IUnknown && iid != __uuidof(Interface)) return E_NOINTERFACE;
        *out = static_cast<Interface *>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
    ULONG STDMETHODCALLTYPE Release() override {
        const auto references = --references_;
        if (!references) delete this;
        return references;
    }

protected:
    virtual ~OleObject() = default;

private:
    std::atomic<ULONG> references_{1};
};

class DataObject final : public OleObject<IDataObject> {
public:
    explicit DataObject(Formats formats) : formats_(std::move(formats)) {}

    HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC *format) override {
        if (!format) return E_POINTER;
        if (!(format->tymed & TYMED_HGLOBAL)) return DV_E_TYMED;
        if (format->lindex != -1) return DV_E_LINDEX;
        if (format->dwAspect != DVASPECT_CONTENT) return DV_E_DVASPECT;
        return formats_.count(format->cfFormat) ? S_OK : DV_E_FORMATETC;
    }
    HRESULT STDMETHODCALLTYPE GetData(FORMATETC *format, STGMEDIUM *out) override {
        if (!out) return E_POINTER;
        *out = {};
        const auto required = QueryGetData(format);
        if (FAILED(required)) return required;
        const auto &bytes = formats_.at(format->cfFormat);
        auto memory = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
        if (!memory) return E_OUTOFMEMORY;
        void *destination = GlobalLock(memory);
        if (!destination) {
            GlobalFree(memory);
            return E_OUTOFMEMORY;
        }
        memcpy(destination, bytes.data(), bytes.size());
        GlobalUnlock(memory);
        out->tymed = TYMED_HGLOBAL;
        out->hGlobal = memory;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD direction, IEnumFORMATETC **out) override {
        if (direction != DATADIR_GET) return E_NOTIMPL;
        std::vector<FORMATETC> list;
        for (const auto &entry : formats_) {
            list.push_back({entry.first, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL});
        }
        return SHCreateStdEnumFmtEtc(static_cast<UINT>(list.size()), list.data(), out);
    }
    HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC *, STGMEDIUM *) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC *, FORMATETC *out) override {
        if (!out) return E_POINTER;
        out->ptd = nullptr;
        return DATA_S_SAMEFORMATETC;
    }
    HRESULT STDMETHODCALLTYPE SetData(FORMATETC *, STGMEDIUM *, BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC *, DWORD, IAdviseSink *, DWORD *) override { return OLE_E_ADVISENOTSUPPORTED; }
    HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override { return OLE_E_ADVISENOTSUPPORTED; }
    HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA **) override { return OLE_E_ADVISENOTSUPPORTED; }

private:
    const Formats formats_;
};

class Source final : public OleObject<IDropSource> {
    HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escape, DWORD keys) override {
        if (escape || GetAsyncKeyState(VK_ESCAPE) < 0) return DRAGDROP_S_CANCEL;
        if (!(keys & MK_LBUTTON) && GetAsyncKeyState(VK_LBUTTON) >= 0) return DRAGDROP_S_DROP;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override { return DRAGDROP_S_USEDEFAULTCURSORS; }
};

struct Fixture {
    HWND target;
    HWND source;
    POINT start, left, right;
};

bool OwnsForeground(const Fixture &fixture) {
    const HWND front = GetForegroundWindow();
    return front == fixture.target || front == fixture.source;
}

bool Mouse(DWORD flags) {
    INPUT input{};
    input.type = INPUT_MOUSE;
    input.mi.dwFlags = flags;
    return SendInput(1, &input, sizeof(input)) == 1;
}

void Key(WORD key, bool release) {
    INPUT input{};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = key;
    input.ki.dwFlags = release ? KEYEVENTF_KEYUP : 0;
    SendInput(1, &input, sizeof(input));
}

bool MoveWithin(const Fixture &fixture, POINT point, HWND owner) {
    if (!OwnsForeground(fixture) || WindowFromPoint(point) != owner) return false;
    const int width = GetSystemMetrics(SM_CXVIRTUALSCREEN);
    const int height = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (width < 2 || height < 2) return false;
    INPUT input{};
    input.type = INPUT_MOUSE;
    input.mi.dx = MulDiv(point.x - GetSystemMetrics(SM_XVIRTUALSCREEN), 65535, width - 1);
    input.mi.dy = MulDiv(point.y - GetSystemMetrics(SM_YVIRTUALSCREEN), 65535, height - 1);
    input.mi.dwFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
    return SendInput(1, &input, sizeof(input)) == 1;
}

bool Drag(const Fixture &fixture, Formats formats, bool cross, bool cancel, bool control, DWORD expected) {
    if (!MoveWithin(fixture, fixture.start, fixture.source) || !Mouse(MOUSEEVENTF_LEFTDOWN)) {
        printf("FAIL isolated native source is not under the pointer (owner=%p foreground=%p expected=%p)\n",
               WindowFromPoint(fixture.start), GetForegroundWindow(), fixture.source);
        return false;
    }
    // Enter the OLE loop from the same input queue that dequeued the press.
    // Calling it before the queue sees the press makes the source report an
    // immediate drop when OLE queries its first button state.
    MSG press{};
    for (int attempt = 0; attempt < 50; ++attempt) {
        if (PeekMessageW(&press, fixture.source, WM_LBUTTONDOWN, WM_LBUTTONDOWN, PM_REMOVE)) break;
        Sleep(10);
    }
    if (press.message != WM_LBUTTONDOWN) {
        Mouse(MOUSEEVENTF_LEFTUP);
        printf("FAIL isolated source did not receive its native mouse down\n");
        return false;
    }
    ComPtr<IDataObject> data;
    data.Attach(new DataObject(std::move(formats)));
    ComPtr<IDropSource> source;
    source.Attach(new Source());
    std::atomic<bool> moved{false};
    std::thread input([&] {
        Sleep(150);
        if (control && OwnsForeground(fixture)) Key(VK_CONTROL, false);
        moved = MoveWithin(fixture, fixture.left, fixture.target);
        Sleep(160);
        if (cross) moved = moved && MoveWithin(fixture, fixture.right, fixture.target);
        Sleep(130);
        if (cancel && OwnsForeground(fixture)) {
            Key(VK_ESCAPE, false);
            Sleep(70);
            Key(VK_ESCAPE, true);
            Sleep(100);
        }
        Mouse(MOUSEEVENTF_LEFTUP);
    });
    DWORD effect = DROPEFFECT_NONE;
    const auto started = GetTickCount64();
    const auto result = DoDragDrop(data.Get(), source.Get(), DROPEFFECT_COPY | DROPEFFECT_MOVE, &effect);
    const auto duration = GetTickCount64() - started;
    input.join();
    if (control) Key(VK_CONTROL, true);
    const bool success = moved && effect == expected && result == (cancel ? DRAGDROP_S_CANCEL : DRAGDROP_S_DROP);
    printf("%s Windows OLE completion HRESULT=0x%08lx effect=%lu pointerMoved=%d ms=%llu\n", success ? "PASS" : "FAIL",
           static_cast<unsigned long>(result), static_cast<unsigned long>(effect), moved.load(), duration);
    fflush(stdout);
    return success;
}

HWND VerifyTarget(DWORD process, HWND requested) {
    DWORD owner = 0;
    GetWindowThreadProcessId(requested, &owner);
    if (owner != process || owner == GetCurrentProcessId() || GetForegroundWindow() != requested) return nullptr;
    wchar_t title[80]{};
    GetWindowTextW(requested, title, ARRAYSIZE(title));
    return wcscmp(title, L"Cra OLE drag destination fixture") == 0 ? requested : nullptr;
}

int Drive(DWORD process, HWND requested, const std::wstring &file) {
    const auto target = VerifyTarget(process, requested);
    if (!target) {
        printf("FAIL target window verification (window=%p foreground=%p)\n", requested, GetForegroundWindow());
        return 2;
    }
    RECT bounds{};
    if (!GetClientRect(target, &bounds) || bounds.right < 300 || bounds.bottom < 120) return 2;
    POINT start{bounds.right / 8, bounds.bottom / 2};
    POINT left{bounds.right * 4 / 10, bounds.bottom / 2};
    POINT right{bounds.right * 8 / 10, bounds.bottom / 2};
    if (!ClientToScreen(target, &start) || !ClientToScreen(target, &left) || !ClientToScreen(target, &right)) return 2;
    WNDCLASSW sourceClass{};
    sourceClass.lpfnWndProc = DefWindowProcW;
    sourceClass.hInstance = GetModuleHandleW(nullptr);
    sourceClass.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    sourceClass.lpszClassName = L"CraNativeDropFixtureSource";
    if (!RegisterClassW(&sourceClass)) return 2;
    auto source = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                                  sourceClass.lpszClassName, L"Fixture drag source",
                                  WS_POPUP, start.x - 16, start.y - 16, 32, 32,
                                  nullptr, nullptr, sourceClass.hInstance, nullptr);
    if (!source) return 2;
    ShowWindow(source, SW_SHOW);
    SetForegroundWindow(source);
    for (int attempt = 0; attempt < 25 && GetForegroundWindow() != source; ++attempt) Sleep(20);
    if (GetForegroundWindow() != source) {
        printf("FAIL Windows did not activate the isolated drag source\n");
        DestroyWindow(source);
        return 2;
    }
    POINT pointer{};
    GetCursorPos(&pointer);
    const Fixture fixture{target, source, start, left, right};
    bool success = Drag(fixture, {{Registered(L"UniformResourceLocatorW"), WideText(L"https://example.invalid/sidebar")},
                                  {Registered(L"Cra.public.url-name"), CraBytes("Original Cra link")}},
                        true, false, false, DROPEFFECT_COPY);
    success &= Drag(fixture, {{CF_UNICODETEXT, WideText(L"Cra\r\n sidebar words")}},
                    false, false, false, DROPEFFECT_COPY);
    success &= Drag(fixture, {{CF_HDROP, DroppedFile(file)}}, false, false, false, DROPEFFECT_COPY);
    success &= Drag(fixture, {{Registered(L"Cra.dk.kildahl.cra.sidebar-item"),
                              CraBytes("{\"id\":\"52EF4B08-5C28-435F-8CE2-94833072AF89\"}")}},
                    false, false, true, DROPEFFECT_COPY);
    success &= Drag(fixture, {{CF_UNICODETEXT, WideText(L"https://example.invalid/cancelled")}},
                    false, true, false, DROPEFFECT_NONE);
    if (GetForegroundWindow() == source) SetForegroundWindow(target);
    DestroyWindow(source);
    if (GetForegroundWindow() == target) SetCursorPos(pointer.x, pointer.y);
    return success ? 0 : 1;
}

} // namespace

int wmain(int argc, wchar_t **argv) {
    if (argc != 4) {
        printf("FAIL expected pid, HWND and disposable file (argc=%d)\n", argc);
        return 2;
    }
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    const auto apartment = OleInitialize(nullptr);
    if (FAILED(apartment)) {
        printf("FAIL OLE source initialization HRESULT=0x%08lx\n", static_cast<unsigned long>(apartment));
        return 2;
    }
    const int result = Drive(wcstoul(argv[1], nullptr, 10),
                             reinterpret_cast<HWND>(wcstoull(argv[2], nullptr, 10)), argv[3]);
    OleUninitialize();
    return result;
}
