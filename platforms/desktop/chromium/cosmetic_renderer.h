#ifndef AVEN_DESKTOP_COSMETIC_RENDERER_H_
#define AVEN_DESKTOP_COSMETIC_RENDERER_H_

#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <set>
#include "base/strings/string_split.h"
#include "base/time/time.h"
#include "third_party/blink/public/web/web_element.h"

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

    // Lorica emits plain site selectors followed by groups of simple ASCII
    // IDs/classes. Avoid running a selector query for every generic rule.
    auto end = base::TimeTicks::Now() + base::Milliseconds(40);
    std::set<std::string_view> classes, ids;
    std::set<blink::WebNode> matches;
    std::string_view css(applied_);
    constexpr std::string_view declaration = "{display:none!important}\n";
    int complex = 0;
    while (!css.empty()) {
      auto pos = css.find(declaration);
      if (pos == std::string_view::npos)
        return -1;
      auto selector = css.substr(0, pos);
      css.remove_prefix(pos + declaration.size());
      const auto names = base::SplitStringPiece(
          selector, ",", base::KEEP_WHITESPACE, base::SPLIT_WANT_ALL);
      bool simple = true;
      for (const auto name : names) {
        if (name.size() < 2 || (name.front() != '.' && name.front() != '#') ||
            name.substr(1).find_first_not_of(
                "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
                "_-") != std::string_view::npos) {
          simple = false;
          break;
        }
      }
      if (simple) {
        for (const auto name : names)
          (name.front() == '.' ? classes : ids).insert(name.substr(1));
      } else {
        if (++complex > 128 || base::TimeTicks::Now() > end)
          return -1;
        for (const auto& element :
             document.QuerySelectorAll(blink::WebString::FromUtf8(selector))) {
          matches.insert(element);
          if (matches.size() > 50000)
            return -1;
        }
      }
    }

    int visited = 0;
    const auto id = blink::WebString::FromAscii("id");
    const auto klass = blink::WebString::FromAscii("class");
    auto node = document.FirstChild();
    while (!node.IsNull()) {
      if (++visited > 50000 ||
          (visited % 128 == 0 && base::TimeTicks::Now() > end))
        return -1;
      if (node.IsElementNode()) {
        auto element = node.To<blink::WebElement>();
        if (ids.contains(element.GetAttribute(id).Utf8())) {
          matches.insert(element);
        } else {
          const auto value = element.GetAttribute(klass).Utf8();
          for (auto name :
               base::SplitStringPiece(value, " \t\r\n\f", base::KEEP_WHITESPACE,
                                      base::SPLIT_WANT_NONEMPTY)) {
            if (classes.contains(name)) {
              matches.insert(element);
              break;
            }
          }
        }
      }
      if (auto child = node.FirstChild()) {
        node = child;
      } else {
        while (node && !node.NextSibling())
          node = node.ParentNode();
        if (node)
          node = node.NextSibling();
      }
    }
    return static_cast<int>(matches.size());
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
    applied_ = css;
    key_ = document.InsertStyleSheet(blink::WebString::FromUtf8(css), nullptr,
                                     blink::WebCssOrigin::kUser);
  }

  blink::WebStyleSheetKey key_;
  std::string owner_;
  std::string applied_;
  std::optional<Pending> pending_;
};

inline Renderer::Renderer() = default;
inline Renderer::~Renderer() = default;

}  // namespace aven::cosmetic
#endif
