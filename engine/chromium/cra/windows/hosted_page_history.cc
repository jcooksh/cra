#include "cra/windows/hosted_page_history.h"

#include <string>

#include "base/json/json_writer.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/web_contents.h"
#include "cra/page_history.h"
#include "url/gurl.h"

namespace {

content::WebContents* RegularPage(CraWindowsPage* page) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() ||
      contents->GetBrowserContext()->IsOffTheRecord()) {
    return nullptr;
  }
  return contents;
}

}  // namespace

int __cdecl CraReadHostedPageHistory(CraWindowsPage* page,
                                    void* context,
                                    CraPageHistoryReply reply) {
  auto* contents = RegularPage(page);
  if (!contents || !reply) {
    return 0;
  }
  std::string json;
  if (!base::JSONWriter::Write(base::Value(cra::GetPageHistory(contents)), &json)) {
    return 0;
  }
  reply(context, json.c_str());
  return 1;
}

int __cdecl CraRestoreHostedPageHistory(CraWindowsPage* page,
                                        const char* history_base64,
                                        int index,
                                        const char* expected_url) {
  auto* contents = RegularPage(page);
  if (!contents || !history_base64 || !expected_url) {
    return 0;
  }
  const GURL url(expected_url);
  if (!url.is_valid() || url.SchemeIs("chrome") ||
      url.SchemeIs("chrome-untrusted") || url.SchemeIs("devtools")) {
    return 0;
  }
  std::string error;
  return cra::RestorePageHistory(contents, history_base64, index, &error, &url);
}
