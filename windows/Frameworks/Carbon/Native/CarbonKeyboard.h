#ifndef CRA_CARBON_KEYBOARD_H
#define CRA_CARBON_KEYBOARD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t OSStatus;
typedef uint32_t OSType;
typedef uint32_t OptionBits;
typedef uint32_t EventParamName;
typedef uint32_t EventParamType;
typedef uint16_t UniChar;
typedef void *EventTargetRef;
typedef struct CraCarbonHandler *EventHandlerRef;
typedef struct CraCarbonHotkey *EventHotKeyRef;
typedef const void *EventRef;
typedef OSStatus (*CraCarbonEventCallback)(void *, EventRef, void *);

typedef struct { OSType eventClass; uint32_t eventKind; } EventTypeSpec;
typedef struct { OSType signature; uint32_t id; } EventHotKeyID;

enum {
    craCarbonNoErr = 0, eventNotHandledErr = -9874, kEventClassKeyboard = 0x6b657962,
    kEventHotKeyPressed = 6, kEventParamDirectObject = 0x2d2d2d2d, typeEventHotKeyID = 0x686b6964,
    kUCKeyActionDown = 0, kUCKeyTranslateNoDeadKeysBit = 0, shiftKey = 1 << 9,
    kVK_Return = 0x24, kVK_Tab = 0x30, kVK_Space = 0x31, kVK_Delete = 0x33, kVK_Escape = 0x35,
    kVK_RightCommand = 0x36, kVK_Command = 0x37, kVK_Shift = 0x38, kVK_CapsLock = 0x39,
    kVK_Option = 0x3A, kVK_Control = 0x3B, kVK_RightShift = 0x3C, kVK_RightOption = 0x3D,
    kVK_RightControl = 0x3E, kVK_Function = 0x3F,
    kVK_Home = 0x73, kVK_PageUp = 0x74, kVK_ForwardDelete = 0x75, kVK_End = 0x77, kVK_PageDown = 0x79,
    kVK_LeftArrow = 0x7B, kVK_RightArrow = 0x7C, kVK_DownArrow = 0x7D, kVK_UpArrow = 0x7E,
    kVK_F1 = 122, kVK_F2 = 120, kVK_F3 = 99, kVK_F4 = 118, kVK_F5 = 96, kVK_F6 = 97,
    kVK_F7 = 98, kVK_F8 = 100, kVK_F9 = 101, kVK_F10 = 109, kVK_F11 = 103, kVK_F12 = 111
};

EventTargetRef GetApplicationEventTarget(void);
OSStatus InstallEventHandler(EventTargetRef target, CraCarbonEventCallback callback, size_t count,
                             const EventTypeSpec *types, void *context, EventHandlerRef *result);
OSStatus RemoveEventHandler(EventHandlerRef handler);
OSStatus RegisterEventHotKey(uint32_t code, uint32_t modifiers, EventHotKeyID event, EventTargetRef target,
                              OptionBits options, EventHotKeyRef *result);
OSStatus UnregisterEventHotKey(EventHotKeyRef hotkey);
OSStatus GetEventParameter(EventRef event, EventParamName name, EventParamType type, EventParamType *actualType,
                           size_t bufferSize, size_t *actualSize, void *data);

uintptr_t craCarbonCurrentLayout(void);
int craCarbonTranslate(uintptr_t layout, uint16_t code, uint32_t modifiers, uint16_t *buffer, int capacity);
void craCarbonWatchLayout(void (*callback)(void));

#ifdef __cplusplus
}
#endif
#endif
