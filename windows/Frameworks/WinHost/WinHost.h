#ifndef CRA_WIN_HOST_H
#define CRA_WIN_HOST_H

#include <stdint.h>
#include "WinNotifications.h"
#include "WinWorkspace.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraWindow CraWindow;
typedef struct { double x, y, width, height; } CraRect;
enum CraEvent {
    CraGeometry, CraActive, CraPaint, CraPointerMove, CraPointerDown,
    CraPointerUp, CraPointerDouble, CraPointerLeave, CraPointerCancel,
    CraWheel, CraTimer, CraClosed, CraQueryCursor, CraCloseRequested, CraWillClose,
    CraAppearanceChanged, CraApplicationActivation, CraMenuPopup, CraMenuCommand, CraKeyDown, CraKeyUp, CraFlagsChanged,
    CraDisplayChanged, CraPanelKeyRequest, CraCaptionHit
};

typedef struct {
    enum CraEvent kind;
    double x, y;                /* Window points, origin at bottom left. */
    double width, height;
    double screenX, screenY;    /* Global bottom-left in primary-monitor coordinates. */
    double scale, wheelX, wheelY;
    double eventAge;            /* Seconds since the queued Windows input message. */
    int shift, active, visible;
    void *dc;                   /* Borrowed, valid only for CraPaint. */
    void *menu;                 /* Borrowed HMENU for CraMenuPopup and CraMenuCommand. */
    unsigned menuIndex;
    uint16_t menuKey;           /* Eligible main menu shortcut, unshifted. */
    uint16_t keyCode;
    uint32_t keyModifiers;
    int keyRepeat;
    uint16_t pointerButton;     /* AppKit numbering: left 0, right 1, middle 2, X1 3, X2 4. */
    const uint16_t *keyCharacters, *keyUnmodified; /* Borrowed NUL-terminated strings. */
    CraRect paintRect;          /* Client pixels, origin at top left, valid only for CraPaint. */
} CraHostEvent;

enum CraCursor {
    CraCursorApplied = -1, CraArrow, CraHorizontalResize, CraVerticalResize,
    CraIBeam, CraPointingHand, CraCrosshair, CraDiagonalDown, CraDiagonalUp
};
typedef int (*CraWindowCallback)(CraWindow *, const CraHostEvent *, void *);
/* -1 when the system appearance could not be read. */
int32_t craReadSystemDarkAppearance(void);
typedef enum { CraHapticGeneric, CraHapticAlignment, CraHapticLevelChange } CraHapticPattern;
/* -1 without the Windows API, 0 without a capable device, 1 when supported. */
uint32_t craCurrentInputModifiers(void);
uint32_t craPressedMouseButtons(void);
int craInputHapticsStatus(void);
int craPerformInputHaptic(CraHapticPattern pattern);
void craEnsurePerMonitorDpiAwareness(void);
void craWindowSetShadow(CraWindow *window, int enabled);
void craWindowSetDarkMode(CraWindow *window, int dark);
void craWindowSetTransitionsDisabled(CraWindow *window, int disabled);

/* A snapshot of the window's Swift accessibility tree. Strings are copied while visiting. */
typedef enum {
    CraAXGroup, CraAXButton, CraAXCheckBox, CraAXPopUpButton, CraAXStaticText,
    CraAXTextField, CraAXImage, CraAXLink, CraAXRow, CraAXScrollArea, CraAXToolbar, CraAXProgressIndicator,
    CraAXMenu, CraAXMenuItem
} CraAXRole;
enum {
    CraAXDisabled = 1, CraAXChecked = 2, CraAXFocusable = 4, CraAXFocused = 8,
    CraAXOffscreen = 16, CraAXReadOnly = 32, CraAXPressable = 64, CraAXSelected = 128
};
typedef struct {
    int32_t id, parent;
    CraAXRole role;
    uint32_t flags;
    int32_t left, top, width, height; /* Client pixels, top-left origin. */
    const uint16_t *label, *value, *help;
} CraAXElement;
typedef void (*CraAXVisit)(void *writer, const CraAXElement *element);
typedef void (*CraAXSnapshot)(void *context, void *writer, CraAXVisit visit);
typedef int (*CraAXAction)(void *context, int32_t element, int focus);
int craInstallAccessibility(void *hwnd, void *context, CraAXSnapshot snapshot, CraAXAction action);
void craInvalidateAccessibility(void *hwnd);

typedef enum { CraDropEnter, CraDropOver, CraDropLeave, CraDropPerform } CraDropPhase;
/* Effects use Win32 DROPEFFECT bits; the data object is borrowed during the callback. */
typedef uint32_t (*CraDropDestination)(void *context, CraDropPhase phase, void *data,
                                       int32_t x, int32_t y, uint32_t allowedEffects);
typedef void (*CraDropFormatVisit)(void *context, uint32_t format);
typedef void (*CraDropDataVisit)(void *context, const uint8_t *data, uint32_t length);
int craRegisterDropDestination(void *hwnd, void *context, CraDropDestination destination);
void craVisitDropFormats(void *data, void *context, CraDropFormatVisit visit);
int craReadDropData(void *data, uint32_t format, uint32_t maximum, void *context, CraDropDataVisit visit);
typedef void (*CraDragSourceWrite)(void *writer, uint32_t format, const uint8_t *bytes, uint32_t length);
typedef void (*CraDragSourcePayload)(void *context, void *writer, CraDragSourceWrite write);
typedef void (*CraDragSourceMove)(void *context, int32_t screenX, int32_t screenY);
/* Returns the accepted OLE effect. Cancel is distinct from an outside release. */
uint32_t craRunDragSource(void *hwnd, uint32_t local, uint32_t outside, void *context,
                         CraDragSourcePayload payload, CraDragSourceMove move, int *cancelled);
int craIsLocalDragSource(void *data);

CraWindow *craWindowCreate(const uint16_t *title, CraWindowCallback callback, void *context);
void craWindowShow(CraWindow *window, int maximized);
void craWindowSetFloatingLevel(CraWindow *window, int floating);
void craWindowOrderFront(CraWindow *window, int activate);
void craWindowOrderBack(CraWindow *window);
void craWindowSetLayeredInput(CraWindow *window, uint8_t alpha, int ignoresMouse);
void craWindowHide(CraWindow *window);
void craWindowSetApplicationHidden(CraWindow *window, int hidden);
int craWindowSetAccessory(CraWindow *window, int accessory);
void craWindowFocus(CraWindow *window);
/* Both handles must belong to WinHost on this thread. Order is 1 above, -1
   below, or 0 to detach (parent must then be NULL). */
int craWindowSetAttachment(void *window, void *parent, int order);
int craWindowOrderRelative(void *window, void *relative, int order);
void craWindowSetTitle(CraWindow *window, const uint16_t *title);
enum CraPanelOptions {
    CraPanelTitled = 1 << 0, CraPanelClosable = 1 << 1,
    CraPanelMinimizable = 1 << 2, CraPanelResizable = 1 << 3,
    CraPanelNonactivating = 1 << 4, CraPanelCanBecomeKey = 1 << 5,
    CraPanelOnlyKeyIfNeeded = 1 << 6
};
void craWindowConfigurePanel(CraWindow *window, unsigned options);
enum CraWindowCollectionBehavior {
    CraCollectionMoveToActiveDesktop = 1 << 1,
    CraCollectionTransient = 1 << 3,
    CraCollectionIgnoresCycle = 1 << 6,
    CraCollectionFullscreenPrimary = 1 << 7,
    CraCollectionFullscreenAuxiliary = 1 << 8
};
void craWindowSetCollectionBehavior(CraWindow *window, unsigned behavior);
enum CraCaptionControl { CraCaptionClose = 0, CraCaptionMinimize = 1, CraCaptionZoom = 2 };
typedef struct {
    CraRect frame;               /* Client-relative points, lower-left origin. */
    int visible, enabled;
} CraCaptionControlInfo;
void craWindowConfigureCaption(CraWindow *window, unsigned style, unsigned hidden, unsigned disabled);
enum CraCaptionAppearance {
    CraCaptionHideTitle = 1 << 0, CraCaptionTransparent = 1 << 1
};
void craWindowSetCaptionAppearance(CraWindow *window, unsigned appearance);
void craWindowSetBackgroundDraggable(CraWindow *window, int enabled);
void craWindowPaintClientCaption(CraWindow *window, void *dc, int dark);
int craWindowCaptionHeight(void *window, unsigned dpi);
int craWindowAdjustContentInsets(void *window, unsigned dpi, CraRect *insets);
int craWindowCaptionControl(void *window, unsigned control, CraCaptionControlInfo *information);
void craWindowPerformCaptionAction(void *window, unsigned control);
void craWindowSetActivationSuppressed(CraWindow *window, int suppressed);
typedef struct { uint32_t width, height; } CraIconSize;
CraIconSize craApplicationIconSize(int smallIcon);
/* Top-down, premultiplied RGBA. Returns an owned HICON. */
void *craCreateWindowIcon(const uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride);
void craDestroyWindowIcon(void *icon);
/* On the HWND owner thread, takes ownership of both icons and updates current/future windows. */
void craSetApplicationIcons(void *largeIcon, void *smallIcon);
/* Only the HWND owner thread may update or remove a status item. */
typedef void (*CraStatusItemEvent)(void *context, void *window, int appearanceChanged, int32_t x, int32_t y);
void *craStatusItemCreate(void *context, CraStatusItemEvent event);
/* Takes ownership of the HICON and copies the tooltip. */
void craStatusItemSetIcon(void *handle, void *icon, const uint16_t *label, size_t length);
void craStatusItemDestroy(void *handle);
void craStatusItemRestoreFocus(void *handle);
uint32_t craStatusItemForeground(void);
int craWindowCanFullscreen(void *window);
int craWindowHasHostedFullscreen(void *window);
int craWindowSetFullscreen(void *window, int fullscreen);
void craWindowRefreshFullscreenTaskbar(void *window);
void craWindowSetContentFrame(CraWindow *window, CraRect frame);
/* -1 if unavailable. Coordinates are points relative to the bottom left of the client. */
int craWindowResizeHit(void *window, double x, double y);
int craSystemShowsArrowCursor(void);
typedef struct { uint32_t width, height, hotX, hotY; uint8_t *pixels; } CraCursorImage;
void *craBuiltinCursor(enum CraCursor shape);
void *craCurrentSystemCursor(int32_t *x, int32_t *y);
void craApplyCursor(void *cursor);
int craReadCursorImage(void *cursor, CraCursorImage *image);
void craFreeCursorImage(CraCursorImage *image);
void *craCreateImageCursor(const uint8_t *bgra, uint32_t width, uint32_t height, uint32_t hotX, uint32_t hotY);
typedef void (*CraLastWindowClosedCallback)(void);
/* On the current UI thread, NULL restores the close-last-window quit used by raw hosts. */
void craSetLastWindowClosedCallback(CraLastWindowClosedCallback callback);
void craQuitEventLoop(void);
typedef uint32_t (*CraRunLoopDeadline)(void);
typedef void (*CraRunLoopWaitObserver)(int waking);
int craRunEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait);
typedef int (*CraRunLoopContinue)(void);
int craRunModalEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait,
                         CraRunLoopContinue shouldContinue);
void craWindowClose(CraWindow *window);
void craWindowCloseSynchronously(CraWindow *window);
void craWindowInvalidate(CraWindow *window);
void craWindowInvalidateRect(CraWindow *window, CraRect pixels);
// -1 means the current session's lock state could not be queried.
int craSessionLockState(void);
void craStopObservingSessionLock(void);
void craWindowSetMinimumContentSize(CraWindow *window, int width, int height);

int craSystemHighContrast(void);
int craSetTransparentWindowBackground(CraWindow *window, int enabled);
int craSetDesktopBackdrop(CraWindow *window, int enabled);
void craClearDesktopBackdrop(void *dc, CraRect rect);
void *craWindowHandle(CraWindow *window);
void craBeginWindowDrag(void *window);
/* Returns -1 when Windows cannot identify the desktop for this window. */
int craWindowIsOnActiveDesktop(void *window);
/* Owned WinHost windows only, in the desktop's front-to-back order. */
typedef void (*CraApplicationWindowVisitor)(void *context, void *hwnd, int visible);
typedef void (*CraWindowOcclusionInvalidation)(void);
void craSetWindowOcclusionInvalidation(CraWindowOcclusionInvalidation invalidate);
int craVisitWindowOcclusion(CraApplicationWindowVisitor visit, void *context);
void *craWindowAtPoint(int32_t x, int32_t y, void *below);
void craVisitApplicationWindows(CraApplicationWindowVisitor visit, void *context);
typedef struct {
    void *handle;
    uint32_t pid;
    int32_t left, top, right, bottom;
    int layer, onScreen, shared;
    double alpha;
} CraDesktopWindowInfo;
typedef void (*CraDesktopWindowVisitor)(void *, const CraDesktopWindowInfo *);
int craVisitDesktopWindows(CraDesktopWindowVisitor visit, void *context);
int craVisitVisibleWindowNumbers(unsigned options, CraApplicationWindowVisitor visit, void *context);
void *craForegroundApplicationWindow(void);
int craActivateApplicationWindow(void *hwnd);
/* Modal blocks are counted and release only the Win32 input restriction
   introduced by the first block. Both calls are on the HWND owner thread. */
int craBlockWindowInput(void *hwnd);
void craUnblockWindowInput(void *hwnd);
int craSetApplicationWindowMenu(void *hwnd, void *menu);
int32_t craTrackPopupMenu(void *menu, void *owner, int32_t x, int32_t y);
enum CraFileDialogMode { CraSaveFile, CraOpenFiles, CraOpenFolders, CraOpenFilesOrFolders };
typedef struct {
    void *owner;
    const uint16_t *folder, *name, *title, *message, *prompt, *patterns, *extension;
    enum CraFileDialogMode mode;
    int multiple;
} CraFileDialog;
/* Each path is borrowed for the callback. Discard the collected paths on failure. */
typedef void (*CraFileDialogPath)(void *context, const uint16_t *path, int directory);
int craRunFileDialog(const CraFileDialog *config, CraFileDialogPath report, void *context);
void *craSaveDialogOwner(void *requested);
/* Registers Cra as a candidate. The system user alone changes defaults. */
int32_t craRegisterDefaultBrowserCandidate(const uint16_t *executable);
int craReadWebAssociation(int https, int friendlyName, uint16_t *buffer, uint32_t capacity);
typedef void (*CraRegisteredBrowserVisitor)(void *context, const uint16_t *registration, const uint16_t *path);
void craVisitRegisteredBrowsers(CraRegisteredBrowserVisitor visit, void *context);
void craVisitRegisteredAppPath(const uint16_t *executable, CraRegisteredBrowserVisitor visit, void *context);
int craBrowserAppDataDirectory(int roaming, uint16_t *buffer, uint32_t capacity);
int craOpenDefaultBrowserSettings(void);
void craWindowSetTimer(CraWindow *window, unsigned milliseconds);
void craWindowStopTimer(CraWindow *window);
typedef struct {
    void *monitor;
    /* Native global desktop pixels, origin at the top left of the primary. */
    CraRect frame, workArea;
    unsigned dpi, refreshHz;
    int primary, builtIn;
    /* Borrowed UTF-16 strings, valid only for the visitor. */
    const uint16_t *name, *identity, *device;
} CraScreenInfo;
typedef void (*CraScreenVisitor)(void *context, const CraScreenInfo *screen);
void craVisitScreens(CraScreenVisitor visit, void *context);
typedef struct CraDisplayLink CraDisplayLink;
typedef void (*CraDisplayCallback)(void *context, double now, double next);
typedef void (*CraDisplayRelease)(void *context);
double craDisplayMonotonicTime(void);
int craDisplayReduceMotion(void);
CraDisplayLink *craDisplayLinkStart(void *window, CraDisplayCallback callback,
                                    CraDisplayRelease release, void *context);
void craDisplayLinkStop(CraDisplayLink *link);
int craDisplayLinkDispatch(void *window, uintptr_t timer);
void craDisplayLinkStopWindow(void *window);
/* Media Foundation video hosted by a child of a Cra window, on its UI thread. */
typedef struct CraMediaPlayer CraMediaPlayer;
typedef struct {
    uint32_t width, height;
    double position, duration;
    int playing, failed;
} CraMediaPlayerState;
CraMediaPlayer *craMediaPlayerOpen(void *parent, const uint16_t *fileURL);
void craMediaPlayerClose(CraMediaPlayer *player);
void craMediaPlayerPlace(CraMediaPlayer *player, int x, int y, int width, int height);
void craMediaPlayerHide(CraMediaPlayer *player);
int craMediaPlayerRead(CraMediaPlayer *player, CraMediaPlayerState *state);
int craMediaPlayerToggle(CraMediaPlayer *player);

typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t rotation;
} CraVideoMetadata;
int craReadVideoMetadata(const uint16_t *path, CraVideoMetadata *metadata);
typedef struct CraTextEdit CraTextEdit;
enum CraTextEditEvent { CraTextChanged, CraTextFocused, CraTextKey, CraTextBlurred };
/* A native Unicode EDIT on the owning Cra window's UI thread. */
typedef int (*CraTextEditCallback)(void *context, enum CraTextEditEvent event, unsigned key,
                                   unsigned modifiers, const uint16_t *text);
CraTextEdit *craTextEditOpen(void *parent, int multiline, int scrollable, CraTextEditCallback callback, void *context);
void craTextEditClose(CraTextEdit *edit);
void craTextEditPlace(CraTextEdit *edit, int x, int y, int width, int height, CraRect clip);
int craTextEditFocus(CraTextEdit *edit);
int craTextEditHasFocus(CraTextEdit *edit);
int craTextEditHasMarkedText(CraTextEdit *edit);
void craTextEditResign(CraTextEdit *edit);
void craTextEditSetText(CraTextEdit *edit, const uint16_t *text);
typedef struct {
    const uint16_t *placeholder;
    int fontPixels, fontWeight, monospaced, bordered, readOnly, textRGB;
    int drawsBackground, backgroundRGB, focusRing;
    int cuePixels, cueWeight, cueMonospaced, cueRGB;
} CraTextEditOptions;
void craTextEditSetOptions(CraTextEdit *edit, const CraTextEditOptions *options);
void craTextEditSetSelectionColors(CraTextEdit *edit, int custom, uint32_t fill, uint8_t fillAlpha,
                                   uint32_t ink, uint8_t inkAlpha, int caretRGB);
void craTextEditSelection(CraTextEdit *edit, uint32_t *start, uint32_t *end);
void craTextEditSetSelection(CraTextEdit *edit, uint32_t start, uint32_t end);
void craTextEditSelectAllAtStart(CraTextEdit *edit);
enum CraEditCommand { CraEditCopy, CraEditCut, CraEditPaste, CraEditDelete, CraEditSelectAll };
int craTextEditCommand(CraTextEdit *edit, enum CraEditCommand command);
/* A separate nonactivating per-pixel-alpha shadow, immediately below its host. */
void *craWindowShadowCreate(void *host);
int craWindowShadowPresent(void *shadow, void *host, const uint8_t *pixels,
                           uint32_t sourceWidth, uint32_t sourceHeight, int32_t margin);
int craWindowShadowMove(void *shadow, void *host, int32_t margin);
void craWindowShadowClose(void *shadow);
int craWindowShadowIsBehind(void *shadow, void *host);
void *craShowHelp(void *owner, const uint16_t *text);
void craHideHelp(void *tip);
void craPaintLayer(void *dc, CraRect rect, CraRect clip, double radius,
                   uint32_t fillARGB, uint32_t borderARGB, double borderWidth);
#ifdef __cplusplus
}
#endif
#endif
