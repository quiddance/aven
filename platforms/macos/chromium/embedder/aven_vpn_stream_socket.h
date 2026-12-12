#ifndef AVEN_EMBEDDER_AVEN_VPN_STREAM_SOCKET_H_
#define AVEN_EMBEDDER_AVEN_VPN_STREAM_SOCKET_H_

#include <memory>

#include "base/files/scoped_file.h"
#include "base/functional/callback.h"
#include "base/memory/weak_ptr.h"
#include "base/sequence_checker.h"
#include "base/timer/timer.h"
#include "aven_embedder/aven_vpn.mojom.h"
#include "mojo/public/cpp/bindings/remote.h"
#include "net/base/address_list.h"
#include "net/base/io_buffer.h"
#include "net/log/net_log_with_source.h"
#include "net/socket/transport_client_socket.h"

namespace net {
class SocketPosix;
}

namespace aven {

// The trusted broker must complete asynchronously on the calling I/O sequence.
// Only a per-flow Unix data descriptor crosses into the network service.
struct VPNFlowHandle {
  VPNFlowHandle();
  explicit VPNFlowHandle(base::ScopedFD descriptor);
  VPNFlowHandle(VPNFlowHandle&&);
  VPNFlowHandle& operator=(VPNFlowHandle&&);
  ~VPNFlowHandle();
  base::ScopedFD descriptor;
  mojo::PendingRemote<mojom::NetworkFlow> lifetime;
};
using VPNOpenFlow =
    base::RepeatingCallback<void(const net::IPEndPoint&,
                                 base::OnceCallback<void(VPNFlowHandle)>)>;

class VPNStreamSocket final : public net::TransportClientSocket {
 public:
  VPNStreamSocket(net::AddressList addresses,
                  VPNOpenFlow open,
                  net::NetLog* net_log);
  ~VPNStreamSocket() override;

  // Revocation completes pending I/O; ordinary Disconnect cancels it silently.
  void Retire();

  int Bind(const net::IPEndPoint& local) override;
  void SetBeforeConnectCallback(const BeforeConnectCallback& callback) override;
  int Connect(net::CompletionOnceCallback callback) override;
  void Disconnect() override;
  bool IsConnected() const override;
  bool IsConnectedAndIdle() const override;
  int GetPeerAddress(net::IPEndPoint* address) const override;
  int GetLocalAddress(net::IPEndPoint* address) const override;
  const net::NetLogWithSource& NetLog() const override;
  bool WasEverUsed() const override;
  net::NextProto GetNegotiatedProtocol() const override;
  bool GetSSLInfo(net::SSLInfo* info) override;
  int64_t GetTotalReceivedBytes() const override;
  void ApplySocketTag(const net::SocketTag& tag) override;
  int Read(net::IOBuffer* buffer,
           int length,
           net::CompletionOnceCallback callback) override;
  int Write(net::IOBuffer* buffer,
            int length,
            net::CompletionOnceCallback callback,
            const net::NetworkTrafficAnnotationTag& annotation) override;
  int SetReceiveBufferSize(int32_t size) override;
  int SetSendBufferSize(int32_t size) override;

 private:
  void Attempt();
  void Opened(VPNFlowHandle handle);
  void ReadReply();
  void ReplyRead(int result);
  void FinishConnect(int result);
  void ReadComplete(int result);
  void WriteComplete(int result);

  const net::AddressList addresses_;
  const VPNOpenFlow open_;
  const net::NetLogWithSource log_;
  std::unique_ptr<net::SocketPosix> socket_;
  mojo::Remote<mojom::NetworkFlow> lifetime_;
  net::IPEndPoint peer_;
  net::IPEndPoint local_;
  size_t address_index_ = 0;
  bool connected_ = false;
  bool retired_ = false;
  bool used_ = false;
  bool reply_body_ = false;
  int64_t received_ = 0;
  scoped_refptr<net::IOBufferWithSize> reply_;
  scoped_refptr<net::DrainableIOBuffer> remaining_;
  BeforeConnectCallback before_connect_;
  net::CompletionOnceCallback connect_callback_;
  net::CompletionOnceCallback read_callback_;
  net::CompletionOnceCallback write_callback_;
  base::OneShotTimer connect_timeout_;
  SEQUENCE_CHECKER(sequence_);
  base::WeakPtrFactory<VPNStreamSocket> weak_{this};
};

}  // namespace aven
#endif
