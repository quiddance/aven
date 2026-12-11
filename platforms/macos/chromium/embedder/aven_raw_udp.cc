#include "aven_embedder/aven_raw_udp.h"
#include "aven_embedder/aven_vpn_datagram_socket.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "net/base/net_errors.h"
namespace aven {
namespace {
class RawUDP final : public network::UDPSocket::SocketWrapper {
 public:
  RawUDP(scoped_refptr<NetworkState> state, int64_t lease, net::NetLog* log)
      : socket_(base::BindRepeating(&NetworkState::Open,
                                    std::move(state),
                                    lease,
                                    mojom::FlowOperation::kUDP),
                lease,
                log) {}
  ~RawUDP() override = default;
  int Connect(const net::IPEndPoint&,
              network::mojom::UDPSocketOptionsPtr,
              net::IPEndPoint*) override {
    return net::ERR_NOT_IMPLEMENTED;
  }
  int Bind(const net::IPEndPoint&,
           network::mojom::UDPSocketOptionsPtr,
           net::IPEndPoint*) override {
    return net::ERR_NOT_IMPLEMENTED;
  }
  int ConnectAsync(const net::IPEndPoint& address,
                   network::mojom::UDPSocketOptionsPtr options,
                   net::IPEndPoint* local,
                   net::CompletionOnceCallback callback) override {
    return Open(true, address, std::move(options), local, std::move(callback));
  }
  int BindAsync(const net::IPEndPoint& address,
                network::mojom::UDPSocketOptionsPtr options,
                net::IPEndPoint* local,
                net::CompletionOnceCallback callback) override {
    return Open(false, address, std::move(options), local, std::move(callback));
  }
  int SendTo(net::IOBuffer* data,
             int size,
             const net::IPEndPoint& peer,
             net::CompletionOnceCallback done,
             const net::NetworkTrafficAnnotationTag& tag) override {
    return socket_.SendTo(data, size, peer, std::move(done));
  }
  int Write(net::IOBuffer* data,
            int size,
            net::CompletionOnceCallback done,
            const net::NetworkTrafficAnnotationTag& tag) override {
    return socket_.Write(data, size, std::move(done), tag);
  }
  int SetBroadcast(bool enabled) override {
    return enabled ? net::ERR_NOT_IMPLEMENTED : net::OK;
  }
  int SetSendBufferSize(int size) override {
    return socket_.SetSendBufferSize(size);
  }
  int SetReceiveBufferSize(int size) override {
    return socket_.SetReceiveBufferSize(size);
  }
  int JoinGroup(const net::IPAddress&,
                const std::optional<net::IPAddress>&) override {
    return net::ERR_NOT_IMPLEMENTED;
  }
  int LeaveGroup(const net::IPAddress&,
                 const std::optional<net::IPAddress>&) override {
    return net::ERR_NOT_IMPLEMENTED;
  }
  int RecvFrom(net::IOBuffer* data,
               int size,
               net::IPEndPoint* peer,
               net::CompletionOnceCallback done) override {
    return socket_.RecvFrom(data, size, peer, std::move(done));
  }

 private:
  int Open(bool connect,
           const net::IPEndPoint& address,
           network::mojom::UDPSocketOptionsPtr options,
           net::IPEndPoint* local,
           net::CompletionOnceCallback callback) {
    if (options &&
        (options->allow_address_reuse || options->allow_broadcast ||
         options->allow_address_sharing_for_multicast ||
         options->multicast_interface || options->multicast_time_to_live != 1 ||
         options->ipv6_only == false))
      return net::ERR_NOT_IMPLEMENTED;
    if (options && options->send_buffer_size &&
        socket_.SetSendBufferSize(options->send_buffer_size) != net::OK)
      return net::ERR_INVALID_ARGUMENT;
    if (options && options->receive_buffer_size &&
        socket_.SetReceiveBufferSize(options->receive_buffer_size) != net::OK)
      return net::ERR_INVALID_ARGUMENT;
    auto split = base::SplitOnceCallback(std::move(callback));
    auto finish = base::BindOnce(&RawUDP::Opened, base::Unretained(this), local,
                                 std::move(split.first));
    int result = connect ? socket_.ConnectAsync(address, std::move(finish))
                         : socket_.ListenAsync(address, std::move(finish));
    return result == net::OK ? socket_.GetLocalAddress(local) : result;
  }
  void Opened(net::IPEndPoint* local,
              net::CompletionOnceCallback done,
              int result) {
    if (result == net::OK)
      result = socket_.GetLocalAddress(local);
    std::move(done).Run(result);
  }
  VPNDatagramSocket socket_;
};
}  // namespace
std::unique_ptr<network::UDPSocket::SocketWrapper> CreateRawUDP(
    scoped_refptr<NetworkState> state,
    int64_t lease,
    net::NetLog* log) {
  return std::make_unique<RawUDP>(std::move(state), lease, log);
}
}  // namespace aven
