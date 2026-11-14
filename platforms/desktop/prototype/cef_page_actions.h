#ifndef AVEN_DESKTOP_PROTOTYPE_CEF_PAGE_ACTIONS_H_
#define AVEN_DESKTOP_PROTOTYPE_CEF_PAGE_ACTIONS_H_

#include <cmath>
#include <optional>
#include <string>

#include "aven_core_bridge.h"
#include "include/cef_browser.h"
#include "include/cef_task.h"
#include "navigation.h"

namespace aven::desktop {

inline AvenCorePageSecurity CefPageSecurity(cef_cert_status_t certificate,
                                            cef_ssl_content_status_t content) {
  constexpr unsigned kCertificateErrors =
      CERT_STATUS_COMMON_NAME_INVALID | CERT_STATUS_DATE_INVALID |
      CERT_STATUS_AUTHORITY_INVALID | CERT_STATUS_NO_REVOCATION_MECHANISM |
      CERT_STATUS_UNABLE_TO_CHECK_REVOCATION | CERT_STATUS_REVOKED |
      CERT_STATUS_INVALID | CERT_STATUS_WEAK_SIGNATURE_ALGORITHM |
      CERT_STATUS_NON_UNIQUE_NAME | CERT_STATUS_WEAK_KEY |
      CERT_STATUS_PINNED_KEY_MISSING | CERT_STATUS_NAME_CONSTRAINT_VIOLATION |
      CERT_STATUS_VALIDITY_TOO_LONG;
  constexpr unsigned kMixedContent =
      SSL_CONTENT_DISPLAYED_INSECURE_CONTENT | SSL_CONTENT_RAN_INSECURE_CONTENT;
  return (certificate & kCertificateErrors) || (content & kMixedContent)
             ? AVEN_PAGE_SECURITY_WARNING
             : AVEN_PAGE_SECURITY_UNKNOWN;
}

inline std::optional<double> CefPageZoomFactor(double level) {
  // Chromium's page zoom level increases the factor by 20% per level.
  const double factor = std::pow(1.2, level);
  if (!std::isfinite(factor) || factor < 0.2 || factor > 6.0)
    return std::nullopt;
  return factor;
}

struct CefPageActionFacts {
  AvenCorePageSecurity security;
  double zoom_factor;
  bool can_zoom_out;
  bool can_reset_zoom;
  bool can_zoom_in;
};

// Browser-process UI thread only. The host must first validate its current
// successful primary-document generation. URL equality alone cannot identify
// the document, especially after a same-URL reload. Read again after zoom.
inline std::optional<CefPageActionFacts> ReadCefPageActionFacts(
    CefRefPtr<CefBrowser> browser,
    const std::string& committed_url) {
  if (!CefCurrentlyOn(TID_UI) || !browser || !browser->IsValid() ||
      browser->IsLoading() || committed_url.empty() ||
      ValidateHttpURL(committed_url) != committed_url) {
    return std::nullopt;
  }

  const auto frame = browser->GetMainFrame();
  const auto host = browser->GetHost();
  if (!frame || !frame->IsValid() ||
      frame->GetURL().ToString() != committed_url || !host) {
    return std::nullopt;
  }
  const auto entry = host->GetVisibleNavigationEntry();
  if (!entry || !entry->IsValid() ||
      entry->GetURL().ToString() != committed_url)
    return std::nullopt;

  const auto factor = CefPageZoomFactor(host->GetZoomLevel());
  if (!factor)
    return std::nullopt;

  const auto ssl = entry->GetSSLStatus();
  return CefPageActionFacts{
      ssl ? CefPageSecurity(ssl->GetCertStatus(), ssl->GetContentStatus())
          : AVEN_PAGE_SECURITY_UNKNOWN,
      *factor,
      host->CanZoom(CEF_ZOOM_COMMAND_OUT),
      host->CanZoom(CEF_ZOOM_COMMAND_RESET),
      host->CanZoom(CEF_ZOOM_COMMAND_IN),
  };
}

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_CEF_PAGE_ACTIONS_H_
