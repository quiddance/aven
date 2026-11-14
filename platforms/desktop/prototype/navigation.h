#ifndef AVEN_DESKTOP_PROTOTYPE_NAVIGATION_H_
#define AVEN_DESKTOP_PROTOTYPE_NAVIGATION_H_

#include <string>
#include <string_view>
#include <utility>

#if defined(AVEN_CORE_BRIDGE)
#include <memory>

#include "aven_core_bridge.h"
#endif
#include "include/cef_parser.h"

namespace aven {

struct Destination {
  std::string url;
  bool search = false;
};

inline std::string ValidateHttpURL(const std::string& url) {
  CefURLParts parts;
  if (!CefParseURL(url, parts) || !parts.host.length || parts.username.length ||
      parts.password.length) {
    return {};
  }
  const auto scheme = CefString(&parts.scheme).ToString();
  return scheme == "https" || scheme == "http"
             ? CefString(&parts.spec).ToString()
             : std::string();
}

inline Destination Resolve(std::string_view input) {
#if defined(AVEN_CORE_BRIDGE)
  if (input.find('\0') != input.npos)
    return {};
  int32_t kind = AVEN_CORE_INVALID_NAVIGATION;
  const std::string text(input);
  const std::unique_ptr<char, decltype(&aven_core_dispose_string)> result(
      aven_core_resolve_navigation(text.c_str(), &kind),
      aven_core_dispose_string);
  if (!result)
    return {};
  auto url = ValidateHttpURL(result.get());
  if (url.empty())
    return {};
  return {std::move(url), kind == AVEN_CORE_SEARCH};
#else
  const auto first = input.find_first_not_of(" \t\r\n");
  if (first == input.npos)
    return {};
  input = input.substr(first, input.find_last_not_of(" \t\r\n") - first + 1);
  const auto colon = input.find(':');
  const bool explicit_http =
      input.starts_with("https://") || input.starts_with("http://");
  const auto host = input.substr(0, input.find_first_of("/:#?"));
  const bool looks_like_host =
      host == "localhost" || host.find('.') != host.npos;
  if (explicit_http || (looks_like_host && input.find(' ') == input.npos)) {
    std::string url(input);
    if (!explicit_http)
      url.insert(0, host == "localhost" || host == "127.0.0.1" ? "http://"
                                                               : "https://");
    return {ValidateHttpURL(url)};
  }
  if (input.find("://") != input.npos ||
      (colon != input.npos && input.find(' ') > colon)) {
    return {};
  }
  return {"https://duckduckgo.com/?q=" +
              CefURIEncode(std::string(input), true).ToString(),
          true};
#endif
}

}  // namespace aven
#endif
