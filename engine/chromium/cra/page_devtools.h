#ifndef CRA_PAGE_DEVTOOLS_H_
#define CRA_PAGE_DEVTOOLS_H_

#include <string_view>

#include "chrome/browser/devtools/devtools_toggle_action.h"

namespace cra {

inline DevToolsToggleAction PageDevToolsAction(std::string_view action) {
  if (action == "console")
    return DevToolsToggleAction::ShowConsolePanel();
  if (action == "elements")
    return DevToolsToggleAction::ShowElementsPanel();
  if (action == "inspect")
    return DevToolsToggleAction::Inspect();
  return DevToolsToggleAction::Show();
}

}  // namespace cra

#endif  // CRA_PAGE_DEVTOOLS_H_
