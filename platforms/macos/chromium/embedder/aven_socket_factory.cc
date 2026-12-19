#include "aven_embedder/aven_socket_factory.h"

#include "aven_embedder/aven_vpn_datagram_socket.h"
#include "aven_embedder/aven_vpn_stream_socket.h"
#include "base/check.h"
#include "base/containers/flat_set.h"
#include "net/socket/ssl_client_socket.h"
#include "net/socket/udp_server_socket.h"

namespace aven {
namespace {
class Stream final : public net::TransportClientSocket {
 public:
  Stream(scoped_refptr<NetworkState> state,
         int64_t lease,
         std::unique_ptr<net::TransportClientSocket> inner)
      : state_(std::move(state)), lease_(lease), inner_(std::move(inner)) {
    subscription_ = state_->Observe(
        lease_, base::BindRepeating(&Stream::Retire, weak_.GetWeakPtr()));
  }
  ~Stream() override = default;
  int Bind(const net::IPEndPoint& address) override {
    return Live() ? inner_->Bind(address) : net::ERR_NETWORK_CHANGED;
  }
  void SetBeforeConnectCallback(
      const BeforeConnectCallback& callback) override {
    inner_->SetBeforeConnectCallback(callback);
  }
  int Connect(net::CompletionOnceCallback callback) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!connecting_);
    connecting_ = std::move(callback);
    int result =
        inner_->Connect(base::BindOnce(&Stream::Connected, weak_.GetWeakPtr()));
    if (result != net::ERR_IO_PENDING)
      connecting_.Reset();
    return result;
  }
  void Disconnect() override {
    weak_.InvalidateWeakPtrs();
    inner_->Disconnect();
    connecting_.Reset();
    reading_.Reset();
    writing_.Reset();
  }
  bool IsConnected() const override { return Live() && inner_->IsConnected(); }
  bool IsConnectedAndIdle() const override {
    return Live() && inner_->IsConnectedAndIdle();
  }
  int GetPeerAddress(net::IPEndPoint* address) const override {
    return inner_->GetPeerAddress(address);
  }
  int GetLocalAddress(net::IPEndPoint* address) const override {
    return inner_->GetLocalAddress(address);
  }
  const net::NetLogWithSource& NetLog() const override {
    return inner_->NetLog();
  }
  bool WasEverUsed() const override { return inner_->WasEverUsed(); }
  net::NextProto GetNegotiatedProtocol() const override {
    return inner_->GetNegotiatedProtocol();
  }
  bool GetSSLInfo(net::SSLInfo* info) override {
    return inner_->GetSSLInfo(info);
  }
  int64_t GetTotalReceivedBytes() const override {
    return inner_->GetTotalReceivedBytes();
  }
  void ApplySocketTag(const net::SocketTag& tag) override {
    inner_->ApplySocketTag(tag);
  }
  bool SetNoDelay(bool value) override { return inner_->SetNoDelay(value); }
  bool SetKeepAlive(bool enabled, int delay) override {
    return inner_->SetKeepAlive(enabled, delay);
  }
  int SetReceiveBufferSize(int32_t value) override {
    return inner_->SetReceiveBufferSize(value);
  }
  int SetSendBufferSize(int32_t value) override {
    return inner_->SetSendBufferSize(value);
  }
  void SetDnsAliases(base::flat_set<std::string> aliases) override {
    inner_->SetDnsAliases(std::move(aliases));
  }
  const base::flat_set<std::string>& GetDnsAliases() const override {
    return inner_->GetDnsAliases();
  }
  int Read(net::IOBuffer* buffer,
           int length,
           net::CompletionOnceCallback callback) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!reading_);
    reading_ = std::move(callback);
    int result = inner_->Read(
        buffer, length, base::BindOnce(&Stream::ReadDone, weak_.GetWeakPtr()));
    if (result != net::ERR_IO_PENDING)
      reading_.Reset();
    return result;
  }
  int Write(net::IOBuffer* buffer,
            int length,
            net::CompletionOnceCallback callback,
            const net::NetworkTrafficAnnotationTag& tag) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!writing_);
    writing_ = std::move(callback);
    int result = inner_->Write(
        buffer, length, base::BindOnce(&Stream::WriteDone, weak_.GetWeakPtr()),
        tag);
    if (result != net::ERR_IO_PENDING)
      writing_.Reset();
    return result;
  }

 private:
  bool Live() const {
    return !retired_ && state_->Mode(lease_) != mojom::NetworkMode::kBlocked;
  }
  void Connected(int result) { std::move(connecting_).Run(result); }
  void ReadDone(int result) { std::move(reading_).Run(result); }
  void WriteDone(int result) { std::move(writing_).Run(result); }
  void Retire() {
    retired_ = true;
    auto connect = std::move(connecting_), read = std::move(reading_),
         write = std::move(writing_);
    Disconnect();
    auto alive = weak_.GetWeakPtr();
    if (connect)
      std::move(connect).Run(net::ERR_NETWORK_CHANGED);
    if (!alive)
      return;
    if (read)
      std::move(read).Run(net::ERR_NETWORK_CHANGED);
    if (!alive)
      return;
    if (write)
      std::move(write).Run(net::ERR_NETWORK_CHANGED);
  }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  const std::unique_ptr<net::TransportClientSocket> inner_;
  bool retired_ = false;
  net::CompletionOnceCallback connecting_, reading_, writing_;
  base::CallbackListSubscription subscription_;
  base::WeakPtrFactory<Stream> weak_{this};
};

class Datagram final : public net::DatagramClientSocket {
 public:
  Datagram(scoped_refptr<NetworkState> state,
           int64_t lease,
           std::unique_ptr<net::DatagramClientSocket> inner)
      : state_(std::move(state)), lease_(lease), inner_(std::move(inner)) {
    subscription_ = state_->Observe(
        lease_, base::BindRepeating(&Datagram::Retire, weak_.GetWeakPtr()));
  }
  ~Datagram() override = default;
  int Connect(const net::IPEndPoint& address) override {
    return Live() ? inner_->Connect(address) : net::ERR_NETWORK_CHANGED;
  }
  int ConnectUsingNetwork(net::handles::NetworkHandle network,
                          const net::IPEndPoint& address) override {
    return ValidNetwork(network) ? Connect(address) : net::ERR_NETWORK_CHANGED;
  }
  int ConnectUsingDefaultNetwork(const net::IPEndPoint& address) override {
    return Connect(address);
  }
  int ConnectAsync(const net::IPEndPoint& address,
                   net::CompletionOnceCallback callback) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!connecting_);
    connecting_ = std::move(callback);
    int result = inner_->ConnectAsync(
        address, base::BindOnce(&Datagram::Connected, weak_.GetWeakPtr()));
    if (result != net::ERR_IO_PENDING)
      connecting_.Reset();
    return result;
  }
  int ConnectUsingNetworkAsync(net::handles::NetworkHandle network,
                               const net::IPEndPoint& address,
                               net::CompletionOnceCallback callback) override {
    return ValidNetwork(network) ? ConnectAsync(address, std::move(callback))
                                 : net::ERR_NETWORK_CHANGED;
  }
  int ConnectUsingDefaultNetworkAsync(
      const net::IPEndPoint& address,
      net::CompletionOnceCallback callback) override {
    return ConnectAsync(address, std::move(callback));
  }
  net::handles::NetworkHandle GetBoundNetwork() const override {
    return lease_;
  }
  void Close() override {
    weak_.InvalidateWeakPtrs();
    inner_->Close();
    connecting_.Reset();
    reading_.Reset();
    writing_.Reset();
    multiple_.Reset();
  }
  int GetPeerAddress(net::IPEndPoint* address) const override {
    return inner_->GetPeerAddress(address);
  }
  int GetLocalAddress(net::IPEndPoint* address) const override {
    return inner_->GetLocalAddress(address);
  }
  void UseNonBlockingIO() override { inner_->UseNonBlockingIO(); }
  int SetDoNotFragment() override { return inner_->SetDoNotFragment(); }
  int SetRecvTos() override { return inner_->SetRecvTos(); }
  int SetTos(net::DiffServCodePoint dscp, net::EcnCodePoint ecn) override {
    return inner_->SetTos(dscp, ecn);
  }
  void SetMsgConfirm(bool value) override { inner_->SetMsgConfirm(value); }
  const net::NetLogWithSource& NetLog() const override {
    return inner_->NetLog();
  }
  net::DscpAndEcn GetLastTos() const override { return inner_->GetLastTos(); }
  void ApplySocketTag(const net::SocketTag& tag) override {
    inner_->ApplySocketTag(tag);
  }
  int SetReceiveBufferSize(int32_t value) override {
    return inner_->SetReceiveBufferSize(value);
  }
  int SetSendBufferSize(int32_t value) override {
    return inner_->SetSendBufferSize(value);
  }
  int SetMulticastInterface(uint32_t value) override {
    return inner_->SetMulticastInterface(value);
  }
  void EnableRecvOptimization() override { inner_->EnableRecvOptimization(); }
  void SetIOSNetworkServiceType(int value) override {
    inner_->SetIOSNetworkServiceType(value);
  }
  int Read(net::IOBuffer* buffer,
           int length,
           net::CompletionOnceCallback callback) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!reading_ && !multiple_);
    reading_ = std::move(callback);
    int result =
        inner_->Read(buffer, length,
                     base::BindOnce(&Datagram::ReadDone, weak_.GetWeakPtr()));
    if (result != net::ERR_IO_PENDING)
      reading_.Reset();
    return result;
  }
  int Write(net::IOBuffer* buffer,
            int length,
            net::CompletionOnceCallback callback,
            const net::NetworkTrafficAnnotationTag& tag) override {
    if (!Live())
      return net::ERR_NETWORK_CHANGED;
    CHECK(!writing_);
    writing_ = std::move(callback);
    int result = inner_->Write(
        buffer, length,
        base::BindOnce(&Datagram::WriteDone, weak_.GetWeakPtr()), tag);
    if (result != net::ERR_IO_PENDING)
      writing_.Reset();
    return result;
  }
  base::expected<net::DatagramsMetadata, net::Error> ReadMultiple(
      net::IOBuffer* buffer,
      size_t length,
      size_t maximum,
      base::OnceCallback<void(base::expected<net::DatagramsMetadata,
                                             net::Error>)> callback) override {
    if (!Live())
      return base::unexpected(net::ERR_NETWORK_CHANGED);
    CHECK(!reading_ && !multiple_);
    multiple_ = std::move(callback);
    auto result = inner_->ReadMultiple(
        buffer, length, maximum,
        base::BindOnce(&Datagram::MultipleDone, weak_.GetWeakPtr()));
    if (result.has_value() || result.error() != net::ERR_IO_PENDING)
      multiple_.Reset();
    return result;
  }

 private:
  bool Live() const {
    return !retired_ && state_->Mode(lease_) != mojom::NetworkMode::kBlocked;
  }
  bool ValidNetwork(net::handles::NetworkHandle network) const {
    return network == lease_ || network == net::handles::kInvalidNetworkHandle;
  }
  void Connected(int result) { std::move(connecting_).Run(result); }
  void ReadDone(int result) { std::move(reading_).Run(result); }
  void WriteDone(int result) { std::move(writing_).Run(result); }
  void MultipleDone(base::expected<net::DatagramsMetadata, net::Error> result) {
    std::move(multiple_).Run(std::move(result));
  }
  void Retire() {
    retired_ = true;
    auto connect = std::move(connecting_), read = std::move(reading_),
         write = std::move(writing_);
    auto multiple = std::move(multiple_);
    Close();
    auto alive = weak_.GetWeakPtr();
    if (connect)
      std::move(connect).Run(net::ERR_NETWORK_CHANGED);
    if (!alive)
      return;
    if (read)
      std::move(read).Run(net::ERR_NETWORK_CHANGED);
    if (!alive)
      return;
    if (multiple)
      std::move(multiple).Run(base::unexpected(net::ERR_NETWORK_CHANGED));
    if (!alive)
      return;
    if (write)
      std::move(write).Run(net::ERR_NETWORK_CHANGED);
  }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  const std::unique_ptr<net::DatagramClientSocket> inner_;
  bool retired_ = false;
  net::CompletionOnceCallback connecting_, reading_, writing_;
  base::OnceCallback<void(base::expected<net::DatagramsMetadata, net::Error>)>
      multiple_;
  base::CallbackListSubscription subscription_;
  base::WeakPtrFactory<Datagram> weak_{this};
};
}  // namespace

SocketFactory::SocketFactory(scoped_refptr<NetworkState> state, int64_t owner)
    : state_(std::move(state)), owner_(owner) {}
SocketFactory::~SocketFactory() = default;
std::unique_ptr<net::TransportClientSocket>
SocketFactory::CreateTransportClientSocket(
    const net::AddressList& addresses,
    net::handles::NetworkHandle network,
    std::unique_ptr<net::SocketPerformanceWatcher> watcher,
    net::NetworkQualityEstimator* estimator,
    net::NetLog* log,
    const net::NetLogSource& source) {
  int64_t lease = network == net::handles::kInvalidNetworkHandle
                      ? state_->Target(owner_)
                      : network;
  std::unique_ptr<net::TransportClientSocket> socket;
  if (state_->Mode(lease) == mojom::NetworkMode::kDirect) {
    socket = net::ClientSocketFactory::GetDefaultFactory()
                 ->CreateTransportClientSocket(
                     addresses, net::handles::kInvalidNetworkHandle,
                     std::move(watcher), estimator, log, source);
  } else {
    socket = std::make_unique<VPNStreamSocket>(
        addresses,
        base::BindRepeating(&NetworkState::Open, state_, lease,
                            mojom::FlowOperation::kTCP),
        log);
  }
  return std::make_unique<Stream>(state_, lease, std::move(socket));
}
std::unique_ptr<net::DatagramClientSocket>
SocketFactory::CreateDatagramClientSocket(net::DatagramSocket::BindType bind,
                                          net::handles::NetworkHandle network,
                                          net::NetLog* log,
                                          const net::NetLogSource& source) {
  int64_t lease = network == net::handles::kInvalidNetworkHandle
                      ? state_->Target(owner_)
                      : network;
  std::unique_ptr<net::DatagramClientSocket> socket;
  if (state_->Mode(lease) == mojom::NetworkMode::kDirect) {
    socket = net::ClientSocketFactory::GetDefaultFactory()
                 ->CreateDatagramClientSocket(
                     bind, net::handles::kInvalidNetworkHandle, log, source);
  } else {
    socket = std::make_unique<VPNDatagramSocket>(
        base::BindRepeating(&NetworkState::Open, state_, lease,
                            mojom::FlowOperation::kUDP),
        lease, log);
  }
  return std::make_unique<Datagram>(state_, lease, std::move(socket));
}
std::unique_ptr<net::SSLClientSocket> SocketFactory::CreateSSLClientSocket(
    net::SSLClientContext* context,
    std::unique_ptr<net::StreamSocket> stream,
    const net::HostPortPair& host,
    const net::SSLConfig& config) {
  return net::ClientSocketFactory::GetDefaultFactory()->CreateSSLClientSocket(
      context, std::move(stream), host, config);
}
std::unique_ptr<net::DatagramServerSocket>
SocketFactory::CreateDatagramServerSocket(int64_t lease, net::NetLog* log) {
  if (lease == net::handles::kInvalidNetworkHandle)
    lease = state_->Target(owner_);
  if (state_->Mode(lease) == mojom::NetworkMode::kDirect)
    return std::make_unique<net::UDPServerSocket>(log, net::NetLogSource());
  return std::make_unique<VPNDatagramSocket>(
      base::BindRepeating(&NetworkState::Open, state_, lease,
                          mojom::FlowOperation::kUDP),
      lease, log);
}
}  // namespace aven
