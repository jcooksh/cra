#include "cra/page_history.h"

#include <algorithm>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

#include "base/base64.h"
#include "base/pickle.h"
#include "components/sessions/content/content_serialized_navigation_builder.h"
#include "components/sessions/core/serialized_navigation_entry.h"
#include "components/sessions/core/session_constants.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/restore_type.h"
#include "content/public/browser/web_contents.h"
#include "url/gurl.h"

namespace cra {

// A tab's back and forward list across a relaunch, as Chrome's session service keeps it (GitHub #273):
// Cra.getHistory gives the last committed entry and up to gMaxPersistNavigationCount on each side, each with
// its page state, pickled as a session command holds them; Cra.restoreHistory puts such a list into a page
// that hasn't navigated yet and loads entry `index`.
constexpr size_t kMaxHistoryEntrySize = std::numeric_limits<uint16_t>::max() - 1024;

base::DictValue GetPageHistory(content::WebContents* contents) {
  content::NavigationController& controller = contents->GetController();
  const int current = controller.GetLastCommittedEntryIndex();
  content::NavigationEntry* current_entry = controller.GetLastCommittedEntry();
  std::vector<sessions::SerializedNavigationEntry> navigations;
  int index = 0;
  if (current >= 0 && current_entry && !current_entry->IsInitialEntry()) {
    const int first = std::max(current - sessions::gMaxPersistNavigationCount, 0);
    const int last = std::min(current + sessions::gMaxPersistNavigationCount, controller.GetEntryCount() - 1);
    for (int i = first; i <= last; ++i) {
      content::NavigationEntry* entry = controller.GetEntryAtIndex(i);
      if (!entry || entry->IsInitialEntry()) {
        continue;
      }
      if (i == current) {
        index = static_cast<int>(navigations.size());
      }
      navigations.push_back(sessions::ContentSerializedNavigationBuilder::FromNavigationEntry(i, entry));
    }
  }
  std::string history;
  if (!navigations.empty()) {
    base::Pickle pickle;
    pickle.WriteInt(static_cast<int>(navigations.size()));
    for (const auto& navigation : navigations) {
      navigation.WriteToPickle(kMaxHistoryEntrySize, &pickle);
    }
    history = base::Base64Encode(pickle.AsBytes());
  }
  base::DictValue result;
  result.Set("history", history);
  result.Set("index", index);
  result.Set("url", navigations.empty()
                        ? std::string()
                        : navigations[index].virtual_url().spec());
  return result;
}

int RestorePageHistory(content::WebContents* contents,
                       const std::string& history,
                       int index,
                       std::string* error,
                       const GURL* expected_url) {
  std::string bytes;
  if (!base::Base64Decode(history, &bytes)) {
    *error = "needs history (base64) and index";
    return 0;
  }
  base::Pickle pickle = base::Pickle::WithUnownedBuffer(base::as_byte_span(bytes));
  base::PickleIterator iterator(pickle);
  int count = 0;
  if (!iterator.ReadInt(&count) || count <= 0 || count > 2 * sessions::gMaxPersistNavigationCount + 1 ||
      index < 0 || index >= count) {
    *error = "unreadable history";
    return 0;
  }
  std::vector<sessions::SerializedNavigationEntry> navigations(count);
  for (int i = 0; i < count; ++i) {
    if (!navigations[i].ReadFromPickle(&iterator)) {
      *error = "unreadable history";
      return 0;
    }
    navigations[i].set_index(i);
  }
  if (expected_url && navigations[index].virtual_url() != *expected_url) {
    *error = "saved history is for a different address";
    return 0;
  }
  content::NavigationController& controller = contents->GetController();
  content::NavigationEntry* committed = controller.GetLastCommittedEntry();
  if (controller.GetEntryCount() > 1 || controller.GetPendingEntry() || (committed && !committed->IsInitialEntry())) {
    *error = "the page has navigated already";
    return 0;
  }
  std::vector<std::unique_ptr<content::NavigationEntry>> entries =
      sessions::ContentSerializedNavigationBuilder::ToNavigationEntries(navigations, contents->GetBrowserContext());
  if (expected_url &&
      (entries[index]->GetURL() != *expected_url ||
       entries[index]->GetVirtualURL() != *expected_url)) {
    *error = "saved history is for a different address";
    return 0;
  }
  controller.Restore(index, content::RestoreType::kRestored, &entries);
  controller.LoadIfNecessary();
  return count;
}

}  // namespace cra
