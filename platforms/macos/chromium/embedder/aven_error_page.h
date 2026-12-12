#ifndef AVEN_EMBEDDER_AVEN_ERROR_PAGE_H_
#define AVEN_EMBEDDER_AVEN_ERROR_PAGE_H_

#include <string>

#include "base/strings/escape.h"
#include "base/strings/strcat.h"
#include "base/values.h"
#include "components/error_page/common/error.h"
#include "net/base/net_errors.h"

// Only ordinary connection failures use this surface; security and browser
// policy errors keep Chromium's dedicated explanations and decisions.
inline bool AvenNetworkErrorPage(const error_page::Error& error,
                                 const base::DictValue& strings,
                                 std::string* html) {
  if (!error.url().SchemeIsHTTPOrHTTPS())
    return false;
  std::string heading = "This page couldn’t load";
  std::string explanation = "Check your connection and try again.";
  if (error.domain() == error_page::Error::kDnsProbeErrorDomain ||
      (error.domain() == error_page::Error::kNetErrorDomain &&
       error.reason() == net::ERR_NAME_NOT_RESOLVED)) {
    heading = "We couldn’t find this site";
    explanation = "Check the address, or try again in a moment.";
  } else if (error.domain() != error_page::Error::kNetErrorDomain) {
    return false;
  } else {
    switch (error.reason()) {
      case net::ERR_INTERNET_DISCONNECTED:
        heading = "You’re offline";
        explanation = "Connect to the internet, then try again.";
        break;
      case net::ERR_TIMED_OUT:
      case net::ERR_CONNECTION_TIMED_OUT:
        heading = "This site took too long to respond";
        explanation = "The site may be busy. Try again in a moment.";
        break;
      case net::ERR_CONNECTION_REFUSED:
      case net::ERR_CONNECTION_RESET:
      case net::ERR_CONNECTION_CLOSED:
      case net::ERR_CONNECTION_ABORTED:
      case net::ERR_CONNECTION_FAILED:
      case net::ERR_ADDRESS_UNREACHABLE:
      case net::ERR_NETWORK_CHANGED:
      case net::ERR_EMPTY_RESPONSE:
        break;
      default:
        return false;
    }
  }
  const std::string* code = strings.FindString("errorCode");
  *html = base::StrCat({
      R"HTML(<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>Page unavailable — Aven</title>
<style>
:root { color-scheme: light dark; font: 16px/1.5 -apple-system, BlinkMacSystemFont, system-ui, sans-serif; }
* { box-sizing: border-box; }
body { margin: 0; min-height: 100vh; display: grid; align-items: center; background: Canvas; color: CanvasText; }
main { width: min(100% - 48px, 480px); margin: 48px auto; }
.host { margin: 0 0 12px; font-size: 14px; overflow-wrap: anywhere; opacity: .7; }
h1 { margin: 0 0 12px; font-size: 28px; line-height: 1.2; font-weight: 600; text-wrap: balance; }
#explanation { margin: 0 0 28px; opacity: .75; }
button { min-height: 40px; padding: 8px 20px; border: 1px solid ButtonText; border-radius: 8px; background: ButtonText; color: ButtonFace; font: inherit; font-weight: 500; cursor: pointer; }
button:hover { opacity: .85; }
:focus-visible { outline: 2px solid Highlight; outline-offset: 4px; }
details { margin-top: 28px; font-size: 13px; }
summary { width: fit-content; cursor: pointer; }
code { display: block; margin-top: 12px; overflow-wrap: anywhere; }
[hidden] { display: none; }
@media (forced-colors: active) { button { background: ButtonFace; color: ButtonText; } }
</style><main aria-labelledby="heading"><p class="host">)HTML",
      base::EscapeForHTML(error.url().host()), "</p><h1 id=\"heading\">",
      base::EscapeForHTML(heading), "</h1><p id=\"explanation\">",
      base::EscapeForHTML(explanation),
      "</p><button id=\"reload\" type=\"button\"",
      strings.FindDict("reloadButton") ? "" : " hidden",
      ">Reload</button><details><summary>Technical details</summary><code "
      "id=\"code\">",
      base::EscapeForHTML(code ? *code : std::string()),
      R"HTML(</code></details></main><script>
document.getElementById('reload').addEventListener('click', () => {
  window.errorPageController?.reloadButtonClick();
});
window.updateForDnsProbe = state => {
  const code = typeof state.errorCode === 'string' ? state.errorCode : '';
  document.getElementById('code').textContent = code;
  document.getElementById('reload').hidden = !state.reloadButton;
  if (code === 'DNS_PROBE_FINISHED_NO_INTERNET' || code === 'ERR_INTERNET_DISCONNECTED') {
    document.getElementById('heading').textContent = 'You’re offline';
    document.getElementById('explanation').textContent = 'Connect to the internet, then try again.';
  }
};
</script></html>)HTML"});
  return true;
}

#endif  // AVEN_EMBEDDER_AVEN_ERROR_PAGE_H_
