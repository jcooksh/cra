#include <stdint.h>

typedef struct {
    int count;
    uint32_t disabledRows;
    uint32_t separators;
    int unicodeTitle;
    int visible;
    int anchorMatches;
    int sentInput;
    int destroyed;
} TestMenuReceipt;

int testMenuBegin(void *owner, int rowToClick, int x, int y);
TestMenuReceipt testMenuEnd(void *owner);
