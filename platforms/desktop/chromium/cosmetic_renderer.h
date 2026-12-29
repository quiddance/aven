#ifndef AVEN_DESKTOP_COSMETIC_RENDERER_H_
#define AVEN_DESKTOP_COSMETIC_RENDERER_H_

#include <optional>
#include <string>
#include <utility>

#include "third_party/blink/public/platform/web_security_origin.h"
#include "third_party/blink/public/platform/web_url.h"
#include "third_party/blink/public/web/web_document.h"
#include "url/gurl.h"

namespace aven::cosmetic {

// Each frame owns its automatic user sheet. Never inspect or replace the
// author's adopted sheets, the site editor's CSS or manual element choices.
class Renderer {
 public:
  Renderer();
  ~Renderer();

  void Set(blink::WebDocument document,
           const std::string& token,
           const std::string& url,
           const std::string& css) {
    if (token.empty()) {
      pending_ = Pending{url, css};
      return;
    }
    if (document.IsNull() || document.Token().ToString() != token)
      return;
    Apply(document, url, css);
  }

  void Start(blink::WebDocument document) {
    auto pending = std::exchange(pending_, std::nullopt);
    if (document.IsNull())
      return;
    // A committed policy update can arrive before streamed HTML has a root.
    if (owner_ == document.Token().ToString())
      return;
    key_ = {};
    owner_.clear();
    if (pending)
      Apply(document, pending->url, pending->css);
  }

 private:
  struct Pending {
    std::string url;
    std::string css;
  };

  void Apply(blink::WebDocument document,
             const std::string& expected,
             const std::string& css) {
    const GURL url(document.Url());
    if (url.spec() != expected)
      return;
    const auto token = document.Token().ToString();
    if (owner_ == token && !key_.IsNull())
      document.RemoveInsertedStyleSheet(key_, blink::WebCssOrigin::kUser);
    key_ = {};
    owner_ = token;
    if (css.empty() || !url.SchemeIsHTTPOrHTTPS() || !document.IsActive())
      return;
    const auto origin = document.GetSecurityOrigin();
    if (origin.IsOpaque() ||
        !origin.IsSameOriginWith(document.TopFrameOrigin()))
      return;
    key_ = document.InsertStyleSheet(blink::WebString::FromUtf8(css), nullptr,
                                     blink::WebCssOrigin::kUser);
  }

  blink::WebStyleSheetKey key_;
  std::string owner_;
  std::optional<Pending> pending_;
};

inline Renderer::Renderer() = default;
inline Renderer::~Renderer() = default;

}  // namespace aven::cosmetic
#endif
