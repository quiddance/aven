#ifndef AVEN_VPN_PROVIDER_H_
#define AVEN_VPN_PROVIDER_H_

#include <openconnect.h>
#include <stdint.h>

struct openconnect_info* aven_vpn_new(uintptr_t context);
int aven_vpn_verify(struct openconnect_info* vpn);
void aven_vpn_cancel(int fd);
void aven_vpn_free_secret(char* value);
int aven_vpn_set_option_value(struct oc_form_opt* option, const char* value);

#endif
