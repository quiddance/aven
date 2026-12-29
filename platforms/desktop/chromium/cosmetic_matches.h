#ifndef AVEN_DESKTOP_COSMETIC_MATCHES_H_
#define AVEN_DESKTOP_COSMETIC_MATCHES_H_

#include <map>
#include <set>
#include <string>
#include <string_view>

#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "base/time/time.h"
#include "third_party/blink/public/web/web_document.h"
#include "third_party/blink/public/web/web_element.h"

namespace aven::cosmetic {

inline int CountMatches(blink::WebDocument document, std::string_view css) {
  // Lorica emits plain site selectors followed by groups of simple ASCII
  // IDs/classes. Avoid running a selector query for every generic rule.
  auto end = base::TimeTicks::Now() + base::Milliseconds(40);
  using Selectors = std::multimap<std::string, std::string_view>;
  Selectors classes, ids;
  std::set<std::string_view> queries;
  std::set<blink::WebNode> matches;
  constexpr std::string_view declaration = "{display:none!important}\n";

  // The versioned local scroll repair follows all hiding declarations.
  // Root and body adjustments never count as hidden elements.
  css = css.substr(0, css.find("/*cookie-scroll-v1*/"));
  while (!css.empty()) {
    if (base::TimeTicks::Now() > end)
      return -1;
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
        (name.front() == '.' ? classes : ids)
            .emplace(base::ToLowerASCII(name.substr(1)), name);
    } else {
      queries.insert(selector);
      if (queries.size() > 128)
        return -1;
    }
  }

  // Blink decides case-only matches (quirks vs standards mode). Query each
  // ambiguous selector once, even if many elements share the same class.
  auto matches_name = [&](const Selectors& selectors, std::string_view value) {
    if (value.empty())
      return false;
    const auto [begin, end_it] =
        selectors.equal_range(base::ToLowerASCII(value));
    for (auto it = begin; it != end_it; ++it) {
      if (it->second.substr(1) == value)
        return true;
      queries.insert(it->second);
    }
    return false;
  };

  int visited = 0;
  const auto id = blink::WebString::FromAscii("id");
  const auto klass = blink::WebString::FromAscii("class");
  auto node = document.FirstChild();
  while (!node.IsNull()) {
    if (++visited > 50000 || queries.size() > 128 ||
        (visited % 128 == 0 && base::TimeTicks::Now() > end))
      return -1;
    if (node.IsElementNode()) {
      auto element = node.To<blink::WebElement>();
      if (matches_name(ids, element.GetAttribute(id).Utf8())) {
        matches.insert(element);
      } else {
        const auto value = element.GetAttribute(klass).Utf8();
        for (auto name :
             base::SplitStringPiece(value, " \t\r\n\f", base::KEEP_WHITESPACE,
                                    base::SPLIT_WANT_NONEMPTY)) {
          if (matches_name(classes, name)) {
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
  if (queries.size() > 128)
    return -1;
  for (const auto selector : queries) {
    if (base::TimeTicks::Now() > end)
      return -1;
    for (const auto& element :
         document.QuerySelectorAll(blink::WebString::FromUtf8(selector))) {
      matches.insert(element);
      if (matches.size() > 50000)
        return -1;
    }
  }
  return static_cast<int>(matches.size());
}

}  // namespace aven::cosmetic
#endif
