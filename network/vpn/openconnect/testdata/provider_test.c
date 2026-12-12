#include "../provider.h"

#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

int AvenVPNAuthForm(uintptr_t context, struct oc_auth_form* form) {
  return OC_FORM_RESULT_CANCELLED;
}

int AvenVPNCheckCertificate(uintptr_t context) {
  return -1;
}

int AvenVPNOpenBrowser(uintptr_t context, char* uri) {
  return -1;
}

void AvenVPNReconnected(uintptr_t context) {}

int main(void) {
  assert(openconnect_init_ssl() == 0);
  struct openconnect_info* vpn = aven_vpn_new(0);
  assert(vpn);
  assert(openconnect_set_protocol(vpn, "anyconnect") == 0);
  int packets[2];
  assert(socketpair(AF_UNIX, SOCK_DGRAM, 0, packets) == 0);
  assert(openconnect_setup_tun_fd(vpn, packets[0]) == 0);
  assert(fcntl(packets[0], F_GETFL) & O_NONBLOCK);
  // The no-script API leaves ownership with the caller, including at free.
  openconnect_vpninfo_free(vpn);
  assert(fcntl(packets[0], F_GETFD) >= 0);
  close(packets[0]);
  close(packets[1]);
  printf("OpenConnect %s: caller descriptor ownership passed\n",
         openconnect_get_version());
  return 0;
}
