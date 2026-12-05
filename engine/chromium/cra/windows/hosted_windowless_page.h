#ifndef CRA_WINDOWS_HOSTED_WINDOWLESS_PAGE_H_
#define CRA_WINDOWS_HOSTED_WINDOWLESS_PAGE_H_

#include <memory>

#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "content/public/browser/web_contents_delegate.h"
#include "cra/windows/windowless_page_protocol.h"

class Profile;
class ScopedProfileKeepAlive;

namespace cra {

class HostedWindowlessPage final : public content::WebContentsDelegate {
 public:
  explicit HostedWindowlessPage(Profile& profile);
  ~HostedWindowlessPage() override;

  content::WebContents* contents() const { return contents_.get(); }
  bool closed_by_page() const { return closed_by_page_; }
  void RequestClose();
  bool ObserveProtocol(void* context, CraWindowlessPageMessage callback);
  bool SendProtocol(int id, const char* method, const char* params, size_t size);

 private:
  void CloseContents(content::WebContents* source) override;
  void CanDownload(const GURL& url, const std::string& request_method,
                   base::OnceCallback<void(bool)> callback) override;
  bool IsWebContentsCreationOverridden(
      content::RenderFrameHost* opener,
      content::SiteInstance* source_site_instance,
      content::mojom::WindowContainerType window_container_type,
      const GURL& opener_url, const std::string& frame_name,
      const GURL& target_url) override;
  bool ShouldSuppressDialogs(content::WebContents* source) override;
  void FinishClose();

  std::unique_ptr<ScopedProfileKeepAlive> profile_;
  std::unique_ptr<WindowlessPageProtocol> protocol_;
  std::unique_ptr<content::WebContents> contents_;
  base::ScopedClosureRunner capture_;
  bool closing_ = false;
  bool closed_by_page_ = false;
  base::WeakPtrFactory<HostedWindowlessPage> weak_{this};
};

}  // namespace cra

#endif  // CRA_WINDOWS_HOSTED_WINDOWLESS_PAGE_H_
