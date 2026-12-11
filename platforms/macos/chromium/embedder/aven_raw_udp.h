#ifndef AVEN_EMBEDDER_AVEN_RAW_UDP_H_
#define AVEN_EMBEDDER_AVEN_RAW_UDP_H_
#include "aven_embedder/aven_network_state.h"
#include "base/component_export.h"
#include "services/network/udp_socket.h"
namespace aven {
COMPONENT_EXPORT(NETWORK_SERVICE)
std::unique_ptr<network::UDPSocket::SocketWrapper> CreateRawUDP(
    scoped_refptr<NetworkState> state,
    int64_t lease,
    net::NetLog* log);
}  // namespace aven
#endif
