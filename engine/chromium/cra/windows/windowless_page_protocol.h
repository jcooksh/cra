#ifndef CRA_WINDOWS_WINDOWLESS_PAGE_PROTOCOL_H_
#define CRA_WINDOWS_WINDOWLESS_PAGE_PROTOCOL_H_

#include <stddef.h>
#ifdef __cplusplus
#include <memory>
#endif

typedef void(__cdecl* CraWindowlessPageMessage)(void* context, const char* json);

#ifdef __cplusplus
namespace content {
class WebContents;
}

namespace cra {

class WindowlessPageProtocol {
 public:
  virtual ~WindowlessPageProtocol() = default;
  static std::unique_ptr<WindowlessPageProtocol> Attach(
      content::WebContents& contents, void* context,
      CraWindowlessPageMessage callback);
  virtual bool Send(int id, const char* method, const char* params, size_t size) = 0;
};

}  // namespace cra

#endif

#endif  // CRA_WINDOWS_WINDOWLESS_PAGE_PROTOCOL_H_
