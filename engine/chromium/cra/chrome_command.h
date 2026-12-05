#ifndef CRA_CHROME_COMMAND_H_
#define CRA_CHROME_COMMAND_H_

#include <string_view>

#include "base/functional/function_ref.h"

class BrowserWindowInterface;

namespace cra {

bool RunChromeCommand(BrowserWindowInterface& browser,
                      std::string_view name,
                      base::FunctionRef<void()> activate_page);

}  // namespace cra

#endif  // CRA_CHROME_COMMAND_H_
