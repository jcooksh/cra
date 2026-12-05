#include "cra/windows/history_swipe_win.h"

#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/cra_history_swipe.h"
#include "content/public/browser/web_contents.h"
#include "ui/views/controls/webview/cra_hosted_page.h"

extern "C" __declspec(dllexport) int __cdecl CraSetHistorySwipeHandler(
    void* web_contents,
    void* context,
    CraHistorySwipeCallback callback) {
  if (!web_contents ||
      !content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return 0;
  }

  auto& page = *static_cast<content::WebContents*>(web_contents);
  if (!callback) {
    content::SetCraHistorySwipeHandler(page, {});
    return 1;
  }
  if (!page.GetUserData(views::CraHostedPageKey())) {
    return 0;
  }

  content::SetCraHistorySwipeHandler(
      page,
      base::BindRepeating(
          [](base::WeakPtr<content::WebContents> current_page, void* context,
             CraHistorySwipeCallback handler, bool perform) {
            return current_page &&
                   current_page->GetUserData(views::CraHostedPageKey()) &&
                   handler(context, perform ? 1 : 0) != 0;
          },
          page.GetWeakPtr(), context, callback));
  return 1;
}
