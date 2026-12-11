#ifndef AVEN_EMBEDDER_AVEN_SOCKET_FACTORY_H_
#define AVEN_EMBEDDER_AVEN_SOCKET_FACTORY_H_

#include "aven_embedder/aven_network_state.h"
#include "net/socket/client_socket_factory.h"

namespace net {
class DatagramServerSocket;
}
namespace aven {
class SocketFactory final : public net::ClientSocketFactory {
 public:
  explicit SocketFactory(scoped_refptr<NetworkState> state, int64_t owner = 0);
  ~SocketFactory() override;
  std::unique_ptr<net::DatagramClientSocket> CreateDatagramClientSocket(
      net::DatagramSocket::BindType bind,
      net::handles::NetworkHandle network,
      net::NetLog* log,
      const net::NetLogSource& source) override;
  std::unique_ptr<net::TransportClientSocket> CreateTransportClientSocket(
      const net::AddressList& addresses,
      net::handles::NetworkHandle network,
      std::unique_ptr<net::SocketPerformanceWatcher> watcher,
      net::NetworkQualityEstimator* estimator,
      net::NetLog* log,
      const net::NetLogSource& source) override;
  std::unique_ptr<net::SSLClientSocket> CreateSSLClientSocket(
      net::SSLClientContext* context,
      std::unique_ptr<net::StreamSocket> stream,
      const net::HostPortPair& host,
      const net::SSLConfig& config) override;
  // Raw/P2P server lifetimes are retired by NetworkContext before route
  // updates.
  std::unique_ptr<net::DatagramServerSocket> CreateDatagramServerSocket(
      int64_t lease,
      net::NetLog* log);

 private:
  const scoped_refptr<NetworkState> state_;
  const int64_t owner_;
};
}  // namespace aven
#endif
