#ifndef CRA_CONTROLS_H
#define CRA_CONTROLS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t x, y, width, height;
} CraControlRect;

typedef struct {
    int32_t width, height;
} CraLabelSize;

enum CraControlColor {
    CraWindowBackground,
    CraLabelInk,
    CraSeparator,
    CraSecondaryInk,
    CraLinkInk
};

uint32_t craControlColor(enum CraControlColor role);
CraLabelSize craMeasureLabel(const uint16_t *text, int32_t fontPixels, int32_t wrapWidth, int32_t bold);
enum CraControlButton {
    CraNotAButton,
    CraPushButton,
    CraCheckbox,
    CraCheckedCheckbox
};
void craPaintControl(void *dc, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                     int32_t fontPixels, uint32_t foregroundRGB, int32_t truncate,
                     int32_t centered, enum CraControlButton button, int32_t pressed, int32_t closeIcon,
                     int32_t wraps, int32_t bold, int32_t enabled);

#ifdef __cplusplus
}
#endif

#endif
