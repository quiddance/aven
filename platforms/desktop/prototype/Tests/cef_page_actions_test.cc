#include "../cef_page_actions.h"

#include <cassert>
#include <limits>

int main() {
  using aven::desktop::CefPageSecurity;
  using aven::desktop::CefPageZoomFactor;

  assert(CefPageSecurity(CERT_STATUS_NONE, SSL_CONTENT_NORMAL_CONTENT) ==
         AVEN_PAGE_SECURITY_UNKNOWN);
  assert(CefPageSecurity(CERT_STATUS_IS_EV, SSL_CONTENT_NORMAL_CONTENT) ==
         AVEN_PAGE_SECURITY_UNKNOWN);
  assert(CefPageSecurity(CERT_STATUS_AUTHORITY_INVALID,
                         SSL_CONTENT_NORMAL_CONTENT) ==
         AVEN_PAGE_SECURITY_WARNING);
  assert(CefPageSecurity(CERT_STATUS_NONE,
                         SSL_CONTENT_DISPLAYED_INSECURE_CONTENT) ==
         AVEN_PAGE_SECURITY_WARNING);
  assert(CefPageSecurity(CERT_STATUS_NONE, SSL_CONTENT_RAN_INSECURE_CONTENT) ==
         AVEN_PAGE_SECURITY_WARNING);

  assert(CefPageZoomFactor(0) == 1.0);
  assert(std::abs(CefPageZoomFactor(1).value() - 1.2) < 1e-12);
  assert(std::abs(CefPageZoomFactor(-1).value() - 1.0 / 1.2) < 1e-12);
  assert(std::abs(CefPageZoomFactor(std::log(5.0) / std::log(1.2)).value() -
                  5.0) < 1e-12);
  assert(!CefPageZoomFactor(-10));
  assert(!CefPageZoomFactor(10));
  assert(!CefPageZoomFactor(std::numeric_limits<double>::infinity()));
  assert(!CefPageZoomFactor(std::numeric_limits<double>::quiet_NaN()));
}
