// Included by WinHost.c after the native EDIT background and lifetime helpers.
// Keep glyph shaping, bidirectional selection and line wrapping in the Windows
// control. Its print pass supplies the exact selected glyphs at the current DPI.
static uint32_t editDibColor(COLORREF color) {
    return (GetRValue(color) << 16) | (GetGValue(color) << 8) | GetBValue(color);
}

static uint32_t mixEditColors(uint32_t from, uint32_t to, unsigned amount) {
    uint32_t result = 0;
    for (unsigned shift = 0; shift <= 16; shift += 8) {
        unsigned a = (from >> shift) & 255, b = (to >> shift) & 255;
        result |= ((a * (255 - amount) + b * amount + 127) / 255) << shift;
    }
    return result;
}

static void paintSelection(CraTextEdit *edit, HDC target) {
    DWORD start = 0, end = 0;
    if (!target || !edit->customSelection || edit->composing || GetFocus() != edit->hwnd ||
        craSystemHighContrast()) return;
    SendMessageW(edit->hwnd, EM_GETSEL, (WPARAM)&start, (LPARAM)&end);
    RECT client;
    if (start == end || !GetClientRect(edit->hwnd, &client)) return;
    const int width = client.right, height = client.bottom;
    if (width <= 0 || height <= 0 || height > INT_MAX / 3) return;
    const size_t area = (size_t)width * height;
    if (area > SIZE_MAX / (3 * sizeof(uint32_t))) return;
    HDC buffer = CreateCompatibleDC(target);
    if (!buffer) return;
    BITMAPINFO info = {0};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -3 * height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    uint32_t *pixels = NULL;
    HBITMAP bitmap = CreateDIBSection(target, &info, DIB_RGB_COLORS, (void **)&pixels, NULL, 0);
    HGDIOBJ previous = bitmap ? SelectObject(buffer, bitmap) : NULL;
    if (previous && previous != HGDI_ERROR) {
        uint32_t nativeFill = editDibColor(GetSysColor(COLOR_HIGHLIGHT));
        uint32_t nativeInk = editDibColor(GetSysColor(COLOR_HIGHLIGHTTEXT));
        // An RGB key outside the native selection's foreground/background ramp.
        unsigned axis = 0;
        int distance = 0;
        for (unsigned shift = 0; shift <= 16; shift += 8) {
            int delta = (int)((nativeInk >> shift) & 255) - (int)((nativeFill >> shift) & 255);
            if (abs(delta) > abs(distance)) { axis = shift; distance = delta; }
        }
        uint32_t key = nativeFill ^ (255u << ((axis + 8) % 24));
        edit->selectionMaskKey = textEditColor(key);
        edit->selectionMaskDC = buffer;
        SetDCBrushColor(buffer, edit->selectionMaskKey);
        FillRect(buffer, &client, GetStockObject(DC_BRUSH));
        DefSubclassProc(edit->hwnd, WM_PRINTCLIENT, (WPARAM)buffer, PRF_CLIENT);
        edit->selectionMaskDC = NULL;

        RECT background = {0, height, width, 2 * height};
        HBRUSH brush = textEditBackground(edit, buffer);
        SetBrushOrgEx(buffer, 0, height, NULL);
        FillRect(buffer, &background, brush);
        if (BitBlt(buffer, 0, 2 * height, width, height, target, 0, 0, SRCCOPY)) {
            GdiFlush();
            int origin = (nativeFill >> axis) & 255;
            for (size_t n = 0; n < area; ++n) {
                uint32_t sample = pixels[n] & 0xFFFFFF;
                if (sample == key) continue;
                int coverage = distance ? (((int)((sample >> axis) & 255) - origin) * 255 / distance) : 0;
                uint32_t fill = mixEditColors(pixels[area + n], edit->selectionFill, edit->fillAlpha);
                uint32_t ink = mixEditColors(fill, edit->selectionInk, edit->inkAlpha);
                pixels[2 * area + n] = mixEditColors(fill, ink, (unsigned)max(0, min(255, coverage)));
            }
            BitBlt(target, 0, 0, width, height, buffer, 0, 2 * height, SRCCOPY);
        }
        SelectObject(buffer, previous);
    }
    if (bitmap) DeleteObject(bitmap);
    DeleteDC(buffer);
}

static void updateEditCaret(CraTextEdit *edit) {
    GUITHREADINFO gui = {sizeof(gui)};
    if (!GetGUIThreadInfo(GetCurrentThreadId(), &gui) || gui.hwndCaret != edit->hwnd) return;
    int width = max(1, gui.rcCaret.right - gui.rcCaret.left);
    int height = max(1, gui.rcCaret.bottom - gui.rcCaret.top);
    HBITMAP bitmap = NULL;
    if (edit->caretRGB >= 0 && !craSystemHighContrast()) {
        HDC dc = GetDC(edit->hwnd);
        if (!dc) return;
        HDC buffer = CreateCompatibleDC(dc);
        bitmap = buffer ? CreateCompatibleBitmap(dc, width, height) : NULL;
        HGDIOBJ old = bitmap ? SelectObject(buffer, bitmap) : NULL;
        if (old && old != HGDI_ERROR) {
            // USER draws a bitmap caret by XORing it onto the editor.
            RECT rect = {0, 0, width, height};
            HBRUSH brush = textEditBackground(edit, buffer);
            SetBrushOrgEx(buffer, -gui.rcCaret.left, -gui.rcCaret.top, NULL);
            FillRect(buffer, &rect, brush);
            SelectObject(buffer, GetStockObject(DC_BRUSH));
            SetDCBrushColor(buffer, textEditColor(edit->caretRGB));
            PatBlt(buffer, 0, 0, width, height, PATINVERT);
            SelectObject(buffer, old);
        } else if (bitmap) {
            DeleteObject(bitmap);
            bitmap = NULL;
        }
        if (buffer) DeleteDC(buffer);
        ReleaseDC(edit->hwnd, dc);
    }
    if (CreateCaret(edit->hwnd, bitmap, width, height)) {
        if (edit->caretBitmap) DeleteObject(edit->caretBitmap);
        edit->caretBitmap = bitmap;
        SetCaretPos(gui.rcCaret.left, gui.rcCaret.top);
        ShowCaret(edit->hwnd);
    } else if (bitmap) DeleteObject(bitmap);
}

void craTextEditSetSelectionColors(CraTextEdit *edit, int custom, uint32_t fill, uint8_t fillAlpha,
                                   uint32_t ink, uint8_t inkAlpha, int caretRGB) {
    if (!edit || !edit->hwnd) return;
    edit->customSelection = custom != 0;
    edit->selectionFill = fill;
    edit->fillAlpha = fillAlpha;
    edit->selectionInk = ink;
    edit->inkAlpha = inkAlpha;
    if (edit->caretRGB != caretRGB) {
        edit->caretRGB = caretRGB;
        updateEditCaret(edit);
    }
    InvalidateRect(edit->hwnd, NULL, TRUE);
}
