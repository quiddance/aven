#ifndef AVEN_DESKTOP_COSMETIC_RENDERER_H_
#define AVEN_DESKTOP_COSMETIC_RENDERER_H_

#include <optional>
#include <string>
#include <string_view>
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
  using Counter = int (*)(blink::WebDocument, std::string_view);
  explicit Renderer(Counter counter = nullptr);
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
    applied_.clear();
    if (pending)
      Apply(document, pending->url, pending->css);
  }

  // Only called for visible details. Count distinct live automatic matches,
  // never user styles, rules, descendant boxes or historical DOM mutations.
  int Count(blink::WebDocument document, const std::string& token) const {
    if (document.IsNull() || !document.IsActive() ||
        document.Token().ToString() != token || owner_ != token)
      return -1;
    if (key_.IsNull())
      return 0;

    return counter_ ? counter_(document, applied_) : -1;
  }

 private:
  struct Pending {
    std::string url;
    std::string css;
  };

  // Blink consumes the fragment directive when it sets the document URL.
  // Preserve the ordinary fragment so a late same-document update is ignored.
  static std::string_view DocumentUrl(std::string_view url) {
    const auto hash = url.find('#');
    if (hash == std::string_view::npos)
      return url;
    const auto directive = url.find(":~:", hash + 1);
    return url.substr(0, directive == hash + 1 ? hash : directive);
  }

  void Apply(blink::WebDocument document,
             const std::string& expected,
             const std::string& css) {
    const GURL url(document.Url());
    if (url.spec() != DocumentUrl(expected))
      return;
    const auto token = document.Token().ToString();
    if (owner_ == token && !key_.IsNull())
      document.RemoveInsertedStyleSheet(key_, blink::WebCssOrigin::kUser);
    key_ = {};
    owner_ = token;
    applied_.clear();
    if (css.empty() || !url.SchemeIsHTTPOrHTTPS() || !document.IsActive())
      return;
    const auto origin = document.GetSecurityOrigin();
    if (origin.IsOpaque() ||
        !origin.IsSameOriginWith(document.TopFrameOrigin()))
      return;
    if (counter_)
      applied_ = css;
    key_ = document.InsertStyleSheet(blink::WebString::FromUtf8(css), nullptr,
                                     blink::WebCssOrigin::kUser);
  }

  blink::WebStyleSheetKey key_;
  std::string owner_;
  const Counter counter_;
  std::string applied_;
  std::optional<Pending> pending_;
};

inline Renderer::Renderer(Counter counter) : counter_(counter) {}
inline Renderer::~Renderer() = default;

}  // namespace aven::cosmetic
#endif
