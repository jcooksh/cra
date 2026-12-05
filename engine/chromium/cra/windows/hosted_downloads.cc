#include "cra/windows/hosted_downloads.h"

#include <map>
#include <string>

#include "base/no_destructor.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_multi_source_observation.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "components/download/public/common/download_item.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/download_item_utils.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/web_contents.h"
#include "url/gurl.h"

namespace {

// WebKit assigns its supplemental downloads IDs starting at 0x70000000.
constexpr uint32_t kLastChromiumDownloadId = 0x6fffffff;

class HostedDownloads : public content::DownloadManager::Observer,
                        public download::DownloadItem::Observer {
 public:
  HostedDownloads();
  ~HostedDownloads() override;

  bool Watch(content::WebContents* contents, uintptr_t token,
             CraHostedDownloadObserver observer);
  void Unwatch(uintptr_t token);
  void Stop();
  bool Control(uint32_t id, int action);
  void SetDestinationHandler(CraHostedDownloadDestinationRequest handler);
  bool RequestDestination(download::DownloadItem* item,
                          const base::FilePath& suggestion,
                          cra::HostedDownloadDestinationReply reply);
  void ReplyDestination(uint32_t id, int result, const wchar_t* path);

 private:
  struct Page {
    base::WeakPtr<content::WebContents> contents;
    CraHostedDownloadObserver observer;
  };
  struct Download {
    uint32_t id;
    uintptr_t source;
    CraHostedDownloadObserver observer;
    bool complete = false;
  };

  void OnDownloadCreated(content::DownloadManager* manager,
                         download::DownloadItem* item) override;
  void ManagerGoingDown(content::DownloadManager* manager) override;
  void OnDownloadUpdated(download::DownloadItem* item) override;
  void OnDownloadDestroyed(download::DownloadItem* item) override;

  std::map<uintptr_t, Page> pages_;
  std::map<download::DownloadItem*, Download> downloads_;
  base::ScopedMultiSourceObservation<content::DownloadManager,
                                    content::DownloadManager::Observer>
      managers_{this};
  base::ScopedMultiSourceObservation<download::DownloadItem,
                                    download::DownloadItem::Observer>
      items_{this};
  uint32_t last_id_ = 0;
  CraHostedDownloadDestinationRequest destination_handler_ = nullptr;
  std::map<uint32_t, cra::HostedDownloadDestinationReply> destinations_;
};

HostedDownloads::HostedDownloads() = default;
HostedDownloads::~HostedDownloads() = default;

bool HostedDownloads::Watch(content::WebContents* contents,
                            uintptr_t token,
                            CraHostedDownloadObserver observer) {
  if (!token || !observer || contents->IsBeingDestroyed() ||
      pages_.contains(token)) {
    return false;
  }
  auto* manager = contents->GetBrowserContext()->GetDownloadManager();
  if (!manager) {
    return false;
  }
  if (!managers_.IsObservingSource(manager)) {
    managers_.AddObservation(manager);
  }
  pages_.emplace(token, Page{contents->GetWeakPtr(), observer});
  return true;
}

void HostedDownloads::Unwatch(uintptr_t token) {
  pages_.erase(token);
}

void HostedDownloads::Stop() {
  SetDestinationHandler(nullptr);
  pages_.clear();
  items_.RemoveAllObservations();
  downloads_.clear();
  managers_.RemoveAllObservations();
}

bool HostedDownloads::Control(uint32_t id, int action) {
  for (const auto& [item, download] : downloads_) {
    if (download.id != id ||
        item->GetState() != download::DownloadItem::IN_PROGRESS) {
      continue;
    }
    switch (action) {
      case 0:
        item->Pause();
        return true;
      case 1:
        item->Resume(/*user_resume=*/true);
        return true;
      case 2:
        item->Cancel(/*user_cancel=*/true);
        return true;
      default:
        return false;
    }
  }
  return false;
}

void HostedDownloads::SetDestinationHandler(
    CraHostedDownloadDestinationRequest handler) {
  destination_handler_ = handler;
  if (!handler) {
    auto pending = std::move(destinations_);
    destinations_.clear();
    for (auto& [id, reply] : pending) {
      std::move(reply).Run(cra::HostedDownloadDestination::kCancel, {});
    }
  }
}

bool HostedDownloads::RequestDestination(
    download::DownloadItem* item,
    const base::FilePath& suggestion,
    cra::HostedDownloadDestinationReply reply) {
  const auto download = downloads_.find(item);
  if (!destination_handler_ || download == downloads_.end()) {
    return false;
  }
  auto* context = content::DownloadItemUtils::GetBrowserContext(item);
  auto* contents = content::DownloadItemUtils::GetWebContents(item);
  const auto page = pages_.find(download->second.source);
  if (!context || context->IsOffTheRecord() || !contents ||
      contents->IsBeingDestroyed() || page == pages_.end() ||
      page->second.contents.get() != contents ||
      contents->GetBrowserContext() != context) {
    return false;
  }

  const uint32_t id = download->second.id;
  if (!destinations_.try_emplace(id, std::move(reply)).second) {
    return false;
  }
  const base::FilePath profile = context->GetPath().BaseName();
  const base::FilePath name = suggestion.BaseName();
  destination_handler_(id, profile.value().c_str(), name.value().c_str());
  return true;
}

void HostedDownloads::ReplyDestination(uint32_t id,
                                       int result,
                                       const wchar_t* path) {
  auto entry = destinations_.extract(id);
  if (entry.empty()) {
    return;
  }

  auto reply = std::move(entry.mapped());
  if (result == 2) {
    std::move(reply).Run(cra::HostedDownloadDestination::kChromiumPicker, {});
    return;
  }
  if (result == 1 && path) {
    base::FilePath selected(path);
    selected = selected.NormalizePathSeparators();
    // Foundation's Windows URL.path may carry the file-URL '/' before a
    // drive letter. Convert only that drive-prefixed form.
    const auto& value = selected.value();
    if (value.size() >= 4 && value[0] == L'\\' && value[2] == L':' &&
        value[3] == L'\\') {
      selected = base::FilePath(value.substr(1));
    }
    if (selected.IsAbsolute() && !selected.ReferencesParent() &&
        selected != selected.DirName()) {
      std::move(reply).Run(cra::HostedDownloadDestination::kPath,
                           std::move(selected));
      return;
    }
  }
  std::move(reply).Run(cra::HostedDownloadDestination::kCancel, {});
}

void HostedDownloads::OnDownloadCreated(content::DownloadManager* manager,
                                        download::DownloadItem* item) {
  // As on macOS, exclude restored history and internal component fetches.
  // Require an explicitly registered page as the source of new items.
  if (item->IsTransient() ||
      item->GetDownloadSource() ==
          download::DownloadSource::EXTENSION_INSTALLER ||
      item->GetState() != download::DownloadItem::IN_PROGRESS ||
      last_id_ == kLastChromiumDownloadId) {
    return;
  }
  auto* contents = content::DownloadItemUtils::GetWebContents(item);
  auto* context = content::DownloadItemUtils::GetBrowserContext(item);
  if (!contents || !context) {
    return;
  }
  for (const auto& [token, page] : pages_) {
    if (page.contents.get() == contents && !contents->IsBeingDestroyed() &&
        contents->GetBrowserContext() == context) {
      downloads_.emplace(item, Download{++last_id_, token, page.observer});
      items_.AddObservation(item);
      OnDownloadUpdated(item);
      return;
    }
  }
}

void HostedDownloads::ManagerGoingDown(content::DownloadManager* manager) {
  managers_.RemoveObservation(manager);
}

void HostedDownloads::OnDownloadUpdated(download::DownloadItem* item) {
  const auto entry = downloads_.find(item);
  auto* context = content::DownloadItemUtils::GetBrowserContext(item);
  if (entry == downloads_.end() || entry->second.complete || !context) {
    return;
  }
  const bool private_download = context->IsOffTheRecord();
  const auto target = pages_.find(entry->second.source);
  const uintptr_t token =
      target != pages_.end() && target->second.contents &&
              !target->second.contents->IsBeingDestroyed() &&
              target->second.contents->GetBrowserContext() == context
          ? target->first
          : 0;

  int state;
  switch (item->GetState()) {
    case download::DownloadItem::IN_PROGRESS:
      state = 0;
      break;
    case download::DownloadItem::COMPLETE:
      entry->second.complete = true;
      state = 1;
      break;
    case download::DownloadItem::CANCELLED:
      state = 2;
      break;
    case download::DownloadItem::INTERRUPTED:
      state = 3;
      break;
    default:
      return;
  }
  const std::string path = item->GetTargetFilePath().AsUTF8Unsafe();
  const std::string name = item->GetFileNameToReportUser().AsUTF8Unsafe();
  const std::string profile =
      private_download ? "" : context->GetPath().BaseName().AsUTF8Unsafe();
  entry->second.observer(
      token, entry->second.id, state, item->IsPaused(), private_download,
      private_download ? nullptr : profile.c_str(), item->GetURL().spec().c_str(),
      path.c_str(), name.c_str(), item->GetReceivedBytes(), item->GetTotalBytes(),
      item->PercentComplete());
}

void HostedDownloads::OnDownloadDestroyed(download::DownloadItem* item) {
  items_.RemoveObservation(item);
  if (const auto download = downloads_.find(item); download != downloads_.end()) {
    destinations_.erase(download->second.id);
    downloads_.erase(download);
  }
}

HostedDownloads& Downloads() {
  static base::NoDestructor<HostedDownloads> downloads;
  return *downloads;
}

bool RequestDestination(download::DownloadItem* item,
                        const base::FilePath& suggestion,
                        cra::HostedDownloadDestinationReply reply) {
  return Downloads().RequestDestination(item, suggestion, std::move(reply));
}

}  // namespace

int __cdecl CraWatchHostedDownloads(CraWindowsPage* page,
                                    uintptr_t page_token,
                                    CraHostedDownloadObserver observer) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  return contents && Downloads().Watch(contents, page_token, observer);
}

void __cdecl CraUnwatchHostedDownloads(uintptr_t page_token) {
  if (content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    Downloads().Unwatch(page_token);
  }
}

int __cdecl CraControlHostedDownload(uint32_t download_id, int action) {
  return content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) &&
         Downloads().Control(download_id, action);
}

void __cdecl CraSetHostedDownloadDestination(
    CraHostedDownloadDestinationRequest handler) {
  if (content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    cra::g_hosted_download_destination = handler ? &RequestDestination : nullptr;
    Downloads().SetDestinationHandler(handler);
  }
}

void __cdecl CraReplyHostedDownloadDestination(uint32_t id,
                                               int result,
                                               const wchar_t* path) {
  if (content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    Downloads().ReplyDestination(id, result, path);
  }
}

void __cdecl CraStopHostedDownloads() {
  if (content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    cra::g_hosted_download_destination = nullptr;
    Downloads().Stop();
  }
}
