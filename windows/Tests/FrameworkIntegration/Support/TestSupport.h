#include <stdint.h>

int testWindowIsVisibleOnPrimary(void *window);
int testIsForeground(void *window);
int testHoldInputState(void *window);
void testReleaseInputState(void);
void *testWindowUnderPointer(void);
int testShowPointer(void *window, int x, int y);
enum TestInput { TestMove, TestDown, TestDrag, TestUp, TestDoubleClick, TestHorizontalWheel };
void testSendInput(void *window, enum TestInput type, int x, int y);
uint32_t testReadPixel(void *dc, int x, int y);
void testDrawText(void *dc, const uint16_t *text, int x, int y, int fontHeight);
uintptr_t testWindowIcon(void *window, int small);
uint64_t testIconPixels(uintptr_t icon);

int testFontGeometry(int weight, int monospaced, double *ascent, double *descent, double *cap, double *xHeight);
