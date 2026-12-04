#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>
#include <string.h>

#include "CarbonKeyboard.h"

#define MAC_COMMAND (1u << 8)
#define MAC_SHIFT (1u << 9)
#define MAC_OPTION (1u << 11)
#define MAC_CONTROL (1u << 12)

static const wchar_t targetClass[] = L"Cra.CarbonKeyboard.Target";
static INIT_ONCE registeredClass = INIT_ONCE_STATIC_INIT;

struct CraCarbonHandler {
    CraCarbonEventCallback callback;
    void *context;
    HWND target;
    struct CraCarbonHandler *next;
};

struct CraCarbonHotkey {
    HWND target;
    int windowsID;
    UINT modifiers, virtualKey;
    EventHotKeyID event;
    EventHandlerRef handler;
    struct CraCarbonHotkey *next;
};

static __declspec(thread) HWND threadWindow;
static __declspec(thread) EventHandlerRef handlers;
static __declspec(thread) EventHotKeyRef hotkeys;
static __declspec(thread) unsigned nextID;
static __declspec(thread) uintptr_t selectedLayout;
static __declspec(thread) void (*layoutChanged)(void);

uintptr_t craCarbonCurrentLayout(void) {
    const HWND front = GetForegroundWindow();
    const DWORD thread = front ? GetWindowThreadProcessId(front, NULL) : 0;
    HKL layout = GetKeyboardLayout(thread);
    return (uintptr_t)(layout ? layout : GetKeyboardLayout(0));
}

/* Apple virtual key positions to Windows set-1 physical scan codes. */
static const UINT scans[128] = {
    [0]=0x1e,[1]=0x1f,[2]=0x20,[3]=0x21,[4]=0x23,[5]=0x22,[6]=0x2c,[7]=0x2d,
    [8]=0x2e,[9]=0x2f,[10]=0x56,[11]=0x30,[12]=0x10,[13]=0x11,[14]=0x12,[15]=0x13,
    [16]=0x15,[17]=0x14,[18]=0x02,[19]=0x03,[20]=0x04,[21]=0x05,[22]=0x07,[23]=0x06,
    [24]=0x0d,[25]=0x0a,[26]=0x08,[27]=0x0c,[28]=0x09,[29]=0x0b,[30]=0x1b,[31]=0x18,
    [32]=0x16,[33]=0x1a,[34]=0x17,[35]=0x19,[36]=0x1c,[37]=0x26,[38]=0x24,[39]=0x28,
    [40]=0x25,[41]=0x27,[42]=0x2b,[43]=0x33,[44]=0x35,[45]=0x31,[46]=0x32,[47]=0x34,
    [48]=0x0f,[49]=0x39,[50]=0x29,[51]=0x0e,[53]=0x01,[65]=0x53,[67]=0x37,[69]=0x4e,
    [75]=0xe035,[76]=0xe01c,[78]=0x4a,[81]=0x59,[82]=0x52,[83]=0x4f,[84]=0x50,[85]=0x51,
    [86]=0x4b,[87]=0x4c,[88]=0x4d,[89]=0x47,[91]=0x48,[92]=0x49,[93]=0x7d,[94]=0x73,[95]=0x7e
};

static UINT virtualKey(uint32_t code, HKL layout) {
    switch (code) {
        case kVK_Tab: return VK_TAB;
        case kVK_Delete: return VK_BACK;
        case kVK_LeftArrow: return VK_LEFT;
        case kVK_RightArrow: return VK_RIGHT;
        case kVK_DownArrow: return VK_DOWN;
        case kVK_UpArrow: return VK_UP;
        case kVK_F1: return VK_F1;
        case kVK_F2: return VK_F2;
        case kVK_F3: return VK_F3;
        case kVK_F4: return VK_F4;
        case kVK_F5: return VK_F5;
        case kVK_F6: return VK_F6;
        case kVK_F7: return VK_F7;
        case kVK_F8: return VK_F8;
        case kVK_F9: return VK_F9;
        case kVK_F10: return VK_F10;
        case kVK_F11: return VK_F11;
        case kVK_F12: return VK_F12;
        default:
            return code < sizeof(scans) / sizeof(scans[0]) && scans[code]
                ? MapVirtualKeyExW(scans[code], MAPVK_VSC_TO_VK_EX, layout) : 0;
    }
}

int craCarbonTranslate(uintptr_t layoutHandle, uint16_t code, uint32_t modifiers,
                       uint16_t *buffer, int capacity) {
    if (!layoutHandle || !buffer || capacity <= 0) return 0;
    HKL layout = (HKL)layoutHandle;
    const UINT vk = virtualKey(code, layout);
    if (!vk) return 0;
    const UINT scan = code < sizeof(scans) / sizeof(scans[0]) && scans[code]
        ? scans[code] : MapVirtualKeyExW(vk, MAPVK_VK_TO_VSC_EX, layout);
    BYTE keys[256] = {0};
    if (modifiers & (MAC_SHIFT >> 8)) keys[VK_SHIFT] = keys[VK_LSHIFT] = 0x80;
    if (code >= 65 && code <= 92) keys[VK_NUMLOCK] = 1;
    /* Bit 2 leaves the thread's live keyboard/dead-key state untouched. */
    const int count = ToUnicodeEx(vk, scan, keys, (WCHAR *)buffer, capacity, 4, layout);
    return count > 0 && count <= capacity ? count : 0;
}

static LRESULT CALLBACK targetProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    if (message == WM_HOTKEY) {
        for (EventHotKeyRef link = hotkeys; link; link = link->next) {
            const UINT mask = MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_WIN;
            if (link->windowsID == (int)wParam && link->handler &&
                HIWORD(lParam) == link->virtualKey && (LOWORD(lParam) & mask) == (link->modifiers & mask)) {
                const EventHotKeyID event = link->event;
                link->handler->callback(NULL, &event, link->handler->context);
                break;
            }
        }
        return 0;
    }
    if (message == WM_TIMER && wParam == 1 && layoutChanged) {
        const uintptr_t current = craCarbonCurrentLayout();
        if (current != selectedLayout) {
            selectedLayout = current;
            layoutChanged();
        }
        return 0;
    }
    return DefWindowProcW(window, message, wParam, lParam);
}

static BOOL CALLBACK registerClass(PINIT_ONCE once, PVOID param, PVOID *context) {
    WNDCLASSW klass = {0};
    klass.hInstance = GetModuleHandleW(NULL);
    klass.lpfnWndProc = targetProc;
    klass.lpszClassName = targetClass;
    return RegisterClassW(&klass) != 0;
}

EventTargetRef GetApplicationEventTarget(void) {
    if (!threadWindow && InitOnceExecuteOnce(&registeredClass, registerClass, NULL, NULL)) {
        threadWindow = CreateWindowExW(0, targetClass, NULL, 0, 0, 0, 0, 0,
                                       HWND_MESSAGE, NULL, GetModuleHandleW(NULL), NULL);
    }
    return threadWindow;
}

void craCarbonWatchLayout(void (*callback)(void)) {
    HWND window = GetApplicationEventTarget();
    if (!window || !callback) return;
    layoutChanged = callback;
    selectedLayout = craCarbonCurrentLayout();
    SetTimer(window, 1, 250, NULL);
}

OSStatus InstallEventHandler(EventTargetRef target, CraCarbonEventCallback callback, size_t count,
                             const EventTypeSpec *types, void *context, EventHandlerRef *result) {
    if (!target || target != threadWindow || !callback || count != 1 || !types || !result ||
        types->eventClass != kEventClassKeyboard || types->eventKind != kEventHotKeyPressed) return ERROR_INVALID_PARAMETER;
    EventHandlerRef handler = calloc(1, sizeof(*handler));
    if (!handler) return ERROR_OUTOFMEMORY;
    handler->callback = callback;
    handler->context = context;
    handler->target = (HWND)target;
    handler->next = handlers;
    handlers = handler;
    *result = handler;
    return craCarbonNoErr;
}

OSStatus RegisterEventHotKey(uint32_t code, uint32_t modifiers, EventHotKeyID event, EventTargetRef target,
                              OptionBits options, EventHotKeyRef *result) {
    if (!target || target != threadWindow || !handlers || !result || options != 0 ||
        !(modifiers & (MAC_COMMAND | MAC_CONTROL | MAC_OPTION)) ||
        modifiers & ~(MAC_COMMAND | MAC_CONTROL | MAC_OPTION | MAC_SHIFT)) return ERROR_INVALID_PARAMETER;
    const UINT vk = virtualKey(code, (HKL)craCarbonCurrentLayout());
    if (!vk) return ERROR_INVALID_PARAMETER;
    UINT keys = MOD_NOREPEAT;
    if (modifiers & MAC_COMMAND) keys |= MOD_CONTROL;
    if (modifiers & MAC_CONTROL) keys |= MOD_WIN;
    if (modifiers & MAC_OPTION) keys |= MOD_ALT;
    if (modifiers & MAC_SHIFT) keys |= MOD_SHIFT;
    EventHotKeyRef hotkey = calloc(1, sizeof(*hotkey));
    if (!hotkey) return ERROR_OUTOFMEMORY;
    unsigned attempt = 0;
    for (; attempt < 0xbfff; ++attempt) {
        nextID = nextID % 0xbfff + 1;
        EventHotKeyRef previous = hotkeys;
        while (previous && previous->windowsID != (int)nextID) previous = previous->next;
        if (!previous) break;
    }
    if (attempt == 0xbfff) {
        free(hotkey);
        return ERROR_NO_MORE_ITEMS;
    }
    if (!RegisterHotKey((HWND)target, (int)nextID, keys, vk)) {
        const DWORD error = GetLastError();
        free(hotkey);
        return error ? (OSStatus)error : ERROR_GEN_FAILURE;
    }
    hotkey->target = (HWND)target;
    hotkey->windowsID = (int)nextID;
    hotkey->modifiers = keys;
    hotkey->virtualKey = vk;
    hotkey->event = event;
    hotkey->handler = handlers;
    hotkey->next = hotkeys;
    hotkeys = hotkey;
    *result = hotkey;
    return craCarbonNoErr;
}

OSStatus UnregisterEventHotKey(EventHotKeyRef hotkey) {
    EventHotKeyRef *link = &hotkeys;
    while (*link && *link != hotkey) link = &(*link)->next;
    if (!*link) return ERROR_INVALID_HANDLE;
    if (!UnregisterHotKey(hotkey->target, hotkey->windowsID)) {
        const DWORD error = GetLastError();
        return error ? (OSStatus)error : ERROR_GEN_FAILURE;
    }
    *link = hotkey->next;
    free(hotkey);
    return craCarbonNoErr;
}

OSStatus RemoveEventHandler(EventHandlerRef handler) {
    EventHandlerRef *link = &handlers;
    while (*link && *link != handler) link = &(*link)->next;
    if (!*link) return ERROR_INVALID_HANDLE;
    for (EventHotKeyRef key = hotkeys; key;) {
        EventHotKeyRef next = key->next;
        if (key->handler == handler) {
            const OSStatus result = UnregisterEventHotKey(key);
            if (result != craCarbonNoErr) return result;
        }
        key = next;
    }
    *link = handler->next;
    free(handler);
    return craCarbonNoErr;
}

OSStatus GetEventParameter(EventRef event, EventParamName name, EventParamType type, EventParamType *actualType,
                           size_t bufferSize, size_t *actualSize, void *data) {
    if (!event || name != kEventParamDirectObject || type != typeEventHotKeyID || !data ||
        bufferSize < sizeof(EventHotKeyID)) return ERROR_INVALID_PARAMETER;
    if (actualType) *actualType = typeEventHotKeyID;
    if (actualSize) *actualSize = sizeof(EventHotKeyID);
    memcpy(data, event, sizeof(EventHotKeyID));
    return craCarbonNoErr;
}
