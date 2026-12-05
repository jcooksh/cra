#include "cra/windows/hosted_translate_win.h"

#include <optional>
#include <string>
#include <utility>

#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/values.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_user_data.h"
#include "cra/page_translate.h"
#include "cra/windows/hosted_web_contents.h"

namespace {

class TranslationObserver final
    : public content::WebContentsUserData<TranslationObserver> {
 public:
  ~TranslationObserver() override = default;

  void Set(void* context, CraHostedTranslateEvent callback) {
    context_ = callback ? context : nullptr;
    callback_ = callback;
  }

  bool Notify(const char* url, const char* json) {
    if (!callback_) {
      return false;
    }
    callback_(context_, url, json);
    return true;
  }

 private:
  friend class content::WebContentsUserData<TranslationObserver>;
  explicit TranslationObserver(content::WebContents* contents)
      : content::WebContentsUserData<TranslationObserver>(*contents) {}

  raw_ptr<void> context_ = nullptr;
  CraHostedTranslateEvent callback_ = nullptr;
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(TranslationObserver);

bool NotifyTranslation(content::WebContents* contents, const char* json) {
  if (!contents || contents->IsBeingDestroyed()) {
    return false;
  }
  auto* observer = TranslationObserver::FromWebContents(contents);
  return observer && observer->Notify(contents->GetLastCommittedURL().spec().c_str(), json);
}

bool PublishTranslationState(content::WebContents* contents,
                             const std::string& json) {
  return NotifyTranslation(contents, json.c_str());
}

void ReplyError(void* context,
                CraHostedTranslateReply reply,
                int code,
                std::string message) {
  base::DictValue error;
  error.Set("code", code);
  error.Set("message", std::move(message));
  std::string json = base::WriteJson(error).value_or("{}");
  reply(context, nullptr, json.c_str());
}

}  // namespace

namespace cra {

bool RequestHostedPageTranslation(content::WebContents* contents) {
  return NotifyTranslation(contents, nullptr);
}

}  // namespace cra

int __cdecl CraRunHostedTranslation(CraWindowsPage* page,
                                     const char* method,
                                     const char* params_json,
                                     void* context,
                                     CraHostedTranslateReply reply) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || !method ||
      !cra::IsPageTranslationMethod(method) || !reply) {
    return 0;
  }

  std::optional<base::DictValue> params = base::JSONReader::ReadDict(
      params_json && *params_json ? params_json : "{}", base::JSON_PARSE_RFC);
  if (!params) {
    ReplyError(context, reply, -32602, "translation parameters must be a JSON object");
    return 1;
  }

  base::DictValue result;
  std::string error;
  cra::HandlePageTranslationMethod(contents, method, &*params, &result, &error);
  if (!error.empty()) {
    ReplyError(context, reply, -32000, std::move(error));
  } else if (auto json = base::WriteJson(result)) {
    reply(context, json->c_str(), nullptr);
  } else {
    ReplyError(context, reply, -32000, "could not serialize page translation");
  }
  return 1;
}

int __cdecl CraObserveHostedTranslation(CraWindowsPage* page,
                                         void* context,
                                         CraHostedTranslateEvent callback) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed()) {
    return 0;
  }
  if (callback) {
    TranslationObserver::CreateForWebContents(contents);
    cra::g_translate_state = &PublishTranslationState;
  }
  if (auto* observer = TranslationObserver::FromWebContents(contents)) {
    observer->Set(context, callback);
  }
  return 1;
}
