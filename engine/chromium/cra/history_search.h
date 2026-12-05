// Shared history database query behind Cra's command bar.
#ifndef CRA_HISTORY_SEARCH_H_
#define CRA_HISTORY_SEARCH_H_

#include <string>

#include "base/functional/callback.h"
#include "components/history/core/browser/url_row.h"

class GURL;
class Profile;

namespace cra {
using HistoryRowsDone = base::OnceCallback<void(history::URLRows)>;
void SearchHistoryRows(Profile* profile, std::u16string query, size_t max_count, HistoryRowsDone done);
bool DeleteHistoryPage(Profile* profile, const GURL& page);
}  // namespace cra

#endif  // CRA_HISTORY_SEARCH_H_
