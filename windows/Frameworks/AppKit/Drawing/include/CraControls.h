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

typedef struct {
    double ascent, descent, lineGap, capHeight, xHeight;
} CraFontMetrics;

CraFontMetrics craControlFontMetrics(int32_t weight, int32_t family);

enum CraControlColor {
    CraWindowBackground,
    CraLabelInk,
    CraSeparator,
    CraSecondaryInk,
    CraLinkInk,
    CraSelectionFill,
    CraInactiveSelectionFill,
    CraSelectionInk
};

uint32_t craControlColor(enum CraControlColor role);
CraLabelSize craMeasureLabel(const uint16_t *text, int32_t fontPixels, int32_t wrapWidth, int32_t weight);
typedef struct {
    double fontSize, width, spacing;
    int32_t weight, monospaced, lineLimit;
} CraParagraphStyle;

typedef struct {
    double width, height;
    uint32_t lines;
} CraParagraphSize;

CraParagraphSize craMeasureParagraph(const uint16_t *text, CraParagraphStyle style);
void craPaintParagraph(void *dc, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                       CraParagraphStyle style, double scale, uint32_t foregroundRGB, int32_t alignment);

enum CraControlButton {
    CraNotAButton,
    CraPushButton,
    CraCheckbox,
    CraCheckedCheckbox,
    CraDefaultPushButton
};
typedef struct {
    int32_t offset, length;
    int32_t fontPixels, weight, family, underline, strikethrough;
    uint32_t foregroundARGB;
    float kern;
} CraAttributedRun;
CraLabelSize craMeasureLayerText(const uint16_t *text, uint32_t textLength, const CraAttributedRun *runs, uint32_t runCount);
int32_t craRasterizeLayerText(uint8_t *bgra, uint32_t width, uint32_t height, const uint16_t *text,
                              uint32_t textLength, const CraAttributedRun *runs, uint32_t runCount,
                              int32_t alignment, int32_t truncateTail, int32_t wrapped);
CraLabelSize craMeasureAttributedLabel(const uint16_t *text, const CraAttributedRun *runs, uint32_t count);
void craPaintAttributedLabel(void *dc, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                             const CraAttributedRun *runs, uint32_t count, int32_t truncateTail, int32_t alignment);
void craPaintControl(void *dc, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                     int32_t fontPixels, uint32_t foregroundRGB, int32_t truncate,
                     int32_t alignment, enum CraControlButton button, int32_t pressed, int32_t closeIcon,
                     int32_t wraps, int32_t weight, int32_t enabled);

#ifdef __cplusplus
}
#endif

#endif
