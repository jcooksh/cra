// Websites allowed or blocked from handling a protocol in one loaded profile.
#ifndef CRA_PROTOCOL_HANDLER_SITES_H_
#define CRA_PROTOCOL_HANDLER_SITES_H_

#include <algorithm>
#include <string>
#include <vector>

#include "chrome/browser/custom_handlers/protocol_handler_registry_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/custom_handlers/protocol_handler.h"
#include "components/custom_handlers/protocol_handler_registry.h"

namespace cra {

template <typename Visitor>
void VisitProtocolHandlerSites(Profile* profile, Visitor visit) {
  auto* registry = profile ? ProtocolHandlerRegistryFactory::GetForBrowserContext(profile) : nullptr;
  if (!registry) {
    return;
  }
  std::vector<std::string> schemes;
  registry->GetRegisteredProtocols(&schemes);
  std::sort(schemes.begin(), schemes.end());
  for (const auto& scheme : schemes) {
    for (const auto& handler : registry->GetHandlersFor(scheme)) {
      visit(handler, registry->IsDefault(handler), false);
    }
  }
  for (const auto& handler : registry->GetIgnoredHandlers()) {
    visit(handler, false, true);
  }
}

inline bool RemoveProtocolHandlerSite(Profile* profile, const std::string& scheme,
                                      const std::string& url, bool blocked) {
  auto* registry = profile ? ProtocolHandlerRegistryFactory::GetForBrowserContext(profile) : nullptr;
  if (!registry || scheme.empty() || url.empty()) {
    return false;
  }
  auto handler = custom_handlers::ProtocolHandler::CreateProtocolHandler(scheme, GURL(url));
  if (blocked) {
    if (!registry->IsIgnored(handler)) {
      return false;
    }
    registry->RemoveIgnoredHandler(handler);
  } else {
    if (!registry->IsRegistered(handler)) {
      return false;
    }
    registry->RemoveHandler(handler);
  }
  return true;
}

}  // namespace cra
#endif  // CRA_PROTOCOL_HANDLER_SITES_H_
