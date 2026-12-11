#ifndef AVEN_EMBEDDER_AVEN_VPN_DATAGRAM_SOCKET_H_
#define AVEN_EMBEDDER_AVEN_VPN_DATAGRAM_SOCKET_H_

#include "aven_embedder/aven_vpn_stream_socket.h"
#include <optional>
#include "net/socket/datagram_client_socket.h"
#include "net/socket/datagram_server_socket.h"

namespace aven {

class VPNDatagramSocket final : public net::DatagramClientSocket,
                                public net::DatagramServerSocket {
 public:
  VPNDatagramSocket(VPNOpenFlow open,
                    net::handles::NetworkHandle network,
                    net::NetLog* net_log);
  ~VPNDatagramSocket() override;
  void Retire();
  int ListenAsync(const net::IPEndPoint& address,
                  net::CompletionOnceCallback callback) override;

  int Connect(const net::IPEndPoint& address) override;
  int ConnectUsingNetwork(net::handles::NetworkHandle network,
                          const net::IPEndPoint& address) override;
  int ConnectUsingDefaultNetwork(const net::IPEndPoint& address) override;
  int ConnectAsync(const net::IPEndPoint& address,
                   net::CompletionOnceCallback callback) override;
  int ConnectUsingNetworkAsync(net::handles::NetworkHandle network,
                               const net::IPEndPoint& address,
                               net::CompletionOnceCallback callback) override;
  int ConnectUsingDefaultNetworkAsync(
      const net::IPEndPoint& address,
      net::CompletionOnceCallback callback) override;
  net::handles::NetworkHandle GetBoundNetwork() const override;
  int Listen(const net::IPEndPoint& address) override;
  void Close() override;
  int GetPeerAddress(net::IPEndPoint* address) const override;
  int GetLocalAddress(net::IPEndPoint* address) const override;
  void UseNonBlockingIO() override;
  int SetDoNotFragment() override;
  int SetRecvTos() override;
  int SetTos(net::DiffServCodePoint dscp, net::EcnCodePoint ecn) override;
  void SetMsgConfirm(bool confirm) override;
  const net::NetLogWithSource& NetLog() const override;
  net::DscpAndEcn GetLastTos() const override;
  void ApplySocketTag(const net::SocketTag& tag) override;
  int Read(net::IOBuffer* buffer,
           int length,
           net::CompletionOnceCallback callback) override;
  int Write(net::IOBuffer* buffer,
            int length,
            net::CompletionOnceCallback callback,
            const net::NetworkTrafficAnnotationTag& annotation) override;
  int RecvFrom(net::IOBuffer* buffer,
               int length,
               net::IPEndPoint* address,
               net::CompletionOnceCallback callback) override;
  int SendTo(net::IOBuffer* buffer,
             int length,
             const net::IPEndPoint& address,
             net::CompletionOnceCallback callback) override;
  base::expected<net::DatagramsMetadata, net::Error> ReadMultiple(
      net::IOBuffer* buffer,
      size_t length,
      size_t maximum,
      base::OnceCallback<void(base::expected<net::DatagramsMetadata,
                                             net::Error>)> callback) override;
  int SetReceiveBufferSize(int32_t size) override;
  int SetSendBufferSize(int32_t size) override;
  void AllowAddressReuse() override;
  void AllowBroadcast() override;
  void AllowAddressSharingForMulticast() override;
  int JoinGroup(const net::IPAddress& address) const override;
  int LeaveGroup(const net::IPAddress& address) const override;
  int SetMulticastInterface(uint32_t index) override;
  int SetMulticastTimeToLive(int value) override;
  int SetMulticastLoopbackMode(bool value) override;
  int SetDiffServCodePoint(net::DiffServCodePoint dscp) override;
  void DetachFromThread() override;

 private:
  int Bind(const net::IPEndPoint& address,
           net::CompletionOnceCallback callback);
  void Bound(int result);
  void StartRead();
  void ReadPart();
  void ReadDone(int result);
  void FinishRead(int result);
  int Send(net::IOBuffer* buffer,
           int length,
           const net::IPEndPoint& address,
           net::CompletionOnceCallback callback,
           const net::NetworkTrafficAnnotationTag& annotation);
  void WritePart();
  void WriteDone(int result);
  void FinishWrite(int result);

  const VPNOpenFlow open_;
  const net::handles::NetworkHandle network_;
  const net::NetLogWithSource log_;
  std::unique_ptr<VPNStreamSocket> stream_;
  net::IPEndPoint remote_;
  net::IPEndPoint read_remote_;
  raw_ptr<net::IPEndPoint> read_address_ = nullptr;
  scoped_refptr<net::IOBuffer> read_buffer_;
  int read_length_ = 0;
  bool read_body_ = false;
  bool bound_ = false;
  bool retired_ = false;
  bool unsupported_bind_ = false;
  uint8_t outgoing_tos_ = 0;
  uint8_t incoming_tos_ = 0;
  scoped_refptr<net::IOBufferWithSize> packet_;
  scoped_refptr<net::DrainableIOBuffer> read_remaining_;
  scoped_refptr<net::DrainableIOBuffer> write_remaining_;
  std::optional<net::NetworkTrafficAnnotationTag> write_annotation_;
  int write_length_ = 0;
  net::CompletionOnceCallback bind_callback_;
  net::CompletionOnceCallback read_callback_;
  net::CompletionOnceCallback write_callback_;
  SEQUENCE_CHECKER(sequence_);
  base::WeakPtrFactory<VPNDatagramSocket> weak_{this};
};

}  // namespace aven
#endif
