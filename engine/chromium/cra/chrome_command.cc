#include "cra/chrome_command.h"

#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/ui/browser_commands.h"

namespace cra {

bool RunChromeCommand(BrowserWindowInterface& browser,
                      std::string_view name,
                      base::FunctionRef<void()> activate_page) {
  int command;
  if (name == "IDC_TASK_MANAGER") {
    command = IDC_TASK_MANAGER;
  } else if (name == "IDC_ROUTE_MEDIA") {
    command = IDC_ROUTE_MEDIA;
  } else {
    return false;
  }

  if (!chrome::IsCommandEnabled(&browser, command)) {
    return false;
  }

  activate_page();
  return chrome::ExecuteCommand(&browser, command);
}

}  // namespace cra
