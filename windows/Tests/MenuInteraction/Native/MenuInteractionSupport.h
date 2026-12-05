#include <stdint.h>

typedef struct {
    int count;
    uint32_t disabledRows;
    uint32_t checkedRows;
    uint32_t separators;
    int unicodeTitle;
    int visible;
    int anchorMatches;
    int sentInput;
    int destroyed;
    int submenuCount;
    int submenuOpened;
    int submenuDestroyed;
    int chineseLabels;
} TestMenuReceipt;

int testMenuBegin(void *owner, int rowToClick, int submenuRowToClick, int x, int y);
TestMenuReceipt testMenuEnd(void *owner);
