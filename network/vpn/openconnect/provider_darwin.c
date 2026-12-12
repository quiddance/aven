#include "provider.h"

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int AvenVPNAuthForm(uintptr_t context, struct oc_auth_form* form);
extern int AvenVPNCheckCertificate(uintptr_t context);
extern int AvenVPNOpenBrowser(uintptr_t context, char* uri);
extern void AvenVPNReconnected(uintptr_t context);

static int certificate(void* context, const char* reason) {
  return AvenVPNCheckCertificate((uintptr_t)context);
}

static int auth_form(void* context, struct oc_auth_form* form) {
  return AvenVPNAuthForm((uintptr_t)context, form);
}

static void progress(void* context, int level, const char* format, ...) {
  // OpenConnect diagnostics can include cookies and authentication responses.
}

static int browser(struct openconnect_info* vpn,
                   const char* uri,
                   void* context) {
  return AvenVPNOpenBrowser((uintptr_t)context, (char*)uri);
}

static void reconnected(void* context) {
  AvenVPNReconnected((uintptr_t)context);
}

struct openconnect_info* aven_vpn_new(uintptr_t context) {
  struct openconnect_info* vpn = openconnect_vpninfo_new(
      "Aven", certificate, NULL, auth_form, progress, (void*)context);
  if (vpn) {
    openconnect_set_system_trust(vpn, 0);
    openconnect_set_external_browser_callback(vpn, browser);
    openconnect_set_reconnected_handler(vpn, reconnected);
  }
  return vpn;
}

int aven_vpn_verify(struct openconnect_info* vpn) {
  struct oc_cert* chain = NULL;
  int count = openconnect_get_peer_cert_chain(vpn, &chain);
  const char* dnsname = openconnect_get_dnsname(vpn);
  int result = -1;
  CFMutableArrayRef certificates = NULL;
  CFStringRef host = NULL;
  SecPolicyRef policy = NULL;
  SecTrustRef trust = NULL;
  if (!chain || count < 1 || count > 32 || !dnsname ||
      strnlen(dnsname, 1025) > 1024)
    goto done;
  certificates = CFArrayCreateMutable(NULL, count, &kCFTypeArrayCallBacks);
  if (!certificates)
    goto done;
  for (int i = 0; i < count; ++i) {
    if (!chain[i].der_data || chain[i].der_len <= 0 ||
        chain[i].der_len > 1024 * 1024)
      goto done;
    CFDataRef bytes = CFDataCreate(NULL, chain[i].der_data, chain[i].der_len);
    if (!bytes)
      goto done;
    SecCertificateRef cert = SecCertificateCreateWithData(NULL, bytes);
    CFRelease(bytes);
    if (!cert)
      goto done;
    CFArrayAppendValue(certificates, cert);
    CFRelease(cert);
  }
  // OpenConnect may return a bracketed IPv6 gateway name.
  size_t length = strlen(dnsname);
  if (length > 2 && dnsname[0] == '[' && dnsname[length - 1] == ']')
    host = CFStringCreateWithBytes(NULL, (const UInt8*)dnsname + 1, length - 2,
                                   kCFStringEncodingUTF8, false);
  else
    host = CFStringCreateWithCString(NULL, dnsname, kCFStringEncodingUTF8);
  if (!host)
    goto done;
  policy = SecPolicyCreateSSL(true, host);
  if (!policy || SecTrustCreateWithCertificates(certificates, policy, &trust) !=
                     errSecSuccess)
    goto done;
  if (SecTrustEvaluateWithError(trust, NULL))
    result = 0;
done:
  if (trust)
    CFRelease(trust);
  if (policy)
    CFRelease(policy);
  if (host)
    CFRelease(host);
  if (certificates)
    CFRelease(certificates);
  if (chain)
    openconnect_free_peer_cert_chain(vpn, chain);
  return result;
}

void aven_vpn_cancel(int fd) {
  const unsigned char cancel = OC_CMD_CANCEL;
  ssize_t ignored = write(fd, &cancel, 1);
  (void)ignored;
}

void aven_vpn_free_secret(char* value) {
  if (value) {
    size_t length = strlen(value);
    volatile unsigned char* bytes = (volatile unsigned char*)value;
    while (length--)
      *bytes++ = 0;
    free(value);
  }
}

int aven_vpn_set_option_value(struct oc_form_opt* option, const char* value) {
  if (option->type == OC_FORM_OPT_TEXT ||
      option->type == OC_FORM_OPT_PASSWORD) {
    aven_vpn_free_secret(option->_value);
    option->_value = NULL;
  }
  return openconnect_set_option_value(option, value);
}
