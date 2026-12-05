// Chromium's localized strings and menu commands used by Cra on both platforms.
#ifndef CRA_PAGE_MENU_LABELS_H_
#define CRA_PAGE_MENU_LABELS_H_

#include <optional>
#include <string>

#include "base/strings/string_util.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/grit/generated_resources.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/menus/simple_menu_model.h"

namespace cra {

enum class PageMenuString { kOpenLinkInNewTab, kSearchLensForImage, kSearchWebForImage };

inline std::optional<std::u16string> LocalizedPageMenuString(PageMenuString string) {
  switch (string) {
    case PageMenuString::kOpenLinkInNewTab:
      return l10n_util::GetStringUTF16(IDS_CONTENT_CONTEXT_OPENLINKNEWTAB);
    case PageMenuString::kSearchLensForImage:
      return l10n_util::GetStringUTF16(IDS_CONTENT_CONTEXT_SEARCHLENSFORIMAGE);
    case PageMenuString::kSearchWebForImage:
      // Chromium 159 dropped this translation. Keep Chrome's own label outside English.
      if (base::StartsWith(g_browser_process->GetApplicationLocale(), "en")) {
        return u"&Search $1 for Image";
      }
      return std::nullopt;
  }
  return std::nullopt;
}

inline constexpr int kOpenLinkNewTabCommand = kCraMenuFirst;

inline void SetNewTabMenuItem(ui::SimpleMenuModel* model, const std::u16string& title) {
  if (auto row = model->GetIndexOfCommandId(IDC_CONTENT_CONTEXT_OPENLINKNEWTAB)) {
    model->RemoveItemAt(*row);
    model->InsertItemAt(*row, kOpenLinkNewTabCommand, title);
  }
}

template <typename Lookup>
void SetImageSearchMenuItem(ui::SimpleMenuModel* model, Lookup lookup) {
  if (auto row = model->GetIndexOfCommandId(IDC_CONTENT_CONTEXT_SEARCHLENSFORIMAGE)) {
    if (auto title = lookup(model->GetLabelAt(*row))) {
      model->RemoveItemAt(*row);
      model->InsertItemAt(*row, IDC_CONTENT_CONTEXT_SEARCHWEBFORIMAGE, *title);
    }
  }
}

}  // namespace cra
#endif  // CRA_PAGE_MENU_LABELS_H_
