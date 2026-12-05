#include "cra/history.h"

#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "cra/history_search.h"
#include "url/gurl.h"

namespace cra {

namespace {

void DeliverHistoryRows(HistorySearchDone done, history::URLRows rows) {
  NSMutableArray<NSDictionary<NSString*, id>*>* out = [NSMutableArray arrayWithCapacity:rows.size()];
  for (const history::URLRow& row : rows) {
    [out addObject:@{
      @"url" : base::SysUTF8ToNSString(row.url().spec()),
      @"title" : base::SysUTF16ToNSString(row.title()),
      @"visitCount" : @(row.visit_count()),
      @"typedCount" : @(row.typed_count()),
      @"lastVisit" : @(row.last_visit().InSecondsFSinceUnixEpoch()),
    }];
  }
  done(out);
}

}  // namespace

void SearchHistory(Profile* profile, NSString* text, NSInteger max_count, HistorySearchDone done) {
  HistorySearchDone answer = [done copy];
  SearchHistoryRows(profile, base::SysNSStringToUTF16(text ?: @""), max_count > 0 ? max_count : 0,
                    base::BindOnce(&DeliverHistoryRows, answer));
}

bool DeleteHistoryURL(Profile* profile, NSString* url) {
  return DeleteHistoryPage(profile, GURL(base::SysNSStringToUTF8(url ?: @"")));
}

}  // namespace cra
