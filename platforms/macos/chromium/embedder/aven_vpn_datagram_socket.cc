#include "aven_embedder/aven_vpn_datagram_socket.h"

#include <algorithm>
#include <limits>
#include <string_view>

#include "base/check.h"
#include "base/numerics/byte_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "net/base/host_port_pair.h"
#include "net/base/net_errors.h"
#include "net/log/net_log_source_type.h"

namespace aven {
namespace {
constexpr int kMaxPayload = 65535;
constexpr int kMaxRecord = kMaxPayload + 67;
constexpr int kQueueCapacity = 2 * 1024 * 1024;
constexpr auto kDatagramAnnotation =
    net::DefineNetworkTrafficAnnotation("aven_vpn_datagram", R"(
      semantics {
        sender: "Aven Space VPN"
        description: "Forwards browser UDP through an inherited VPN data socket."
        trigger: "A page or extension uses a UDP service in a VPN-enabled Space."
        data: "UDP payloads and destination endpoints."
        destination: OTHER
        destination_other: "The endpoint selected by the page or extension."
      }
      policy {
        cookies_allowed: NO
        setting: "The user configures VPN routing for each Space."
        policy_exception_justification: "Aven Space setting; no enterprise policy."
      })");

bool ValidDestination(const net::IPEndPoint& endpoint) {
  return endpoint.port() > 0 && !endpoint.address().empty() &&
         !endpoint.address().IsZero() &&
         !endpoint.address().IsIPv4MappedIPv6() &&
         !endpoint.address().IsMulticast();
}
}  // namespace

VPNDatagramSocket::VPNDatagramSocket(VPNOpenFlow open,
                                     net::handles::NetworkHandle network,
                                     net::NetLog* net_log)
    : open_(std::move(open)),
      network_(network),
      log_(net::NetLogWithSource::Make(net_log,
                                       net::NetLogSourceType::SOCKET)) {}
VPNDatagramSocket::~VPNDatagramSocket() {
  Close();
}

int VPNDatagramSocket::Bind(const net::IPEndPoint& address,
                            net::CompletionOnceCallback callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (retired_)
    return net::ERR_NETWORK_CHANGED;
  if (stream_ || unsupported_bind_)
    return net::ERR_NOT_IMPLEMENTED;
  stream_ = std::make_unique<VPNStreamSocket>(net::AddressList(address), open_,
                                              log_.net_log());
  bind_callback_ = std::move(callback);
  int result = stream_->Connect(
      base::BindOnce(&VPNDatagramSocket::Bound, weak_.GetWeakPtr()));
  if (result != net::ERR_IO_PENDING) {
    bind_callback_.Reset();
    bound_ = result == net::OK;
  }
  return result;
}
void VPNDatagramSocket::Bound(int result) {
  bound_ = result == net::OK;
  std::move(bind_callback_).Run(result);
}
int VPNDatagramSocket::ListenAsync(const net::IPEndPoint& address,
                                   net::CompletionOnceCallback callback) {
  return Bind(address, std::move(callback));
}
int VPNDatagramSocket::ConnectAsync(const net::IPEndPoint& address,
                                    net::CompletionOnceCallback callback) {
  if (!ValidDestination(address))
    return net::ERR_ADDRESS_INVALID;
  remote_ = address;
  auto any = address.address().IsIPv4() ? net::IPAddress::IPv4AllZeros()
                                        : net::IPAddress::IPv6AllZeros();
  return Bind(net::IPEndPoint(any, 0), std::move(callback));
}
int VPNDatagramSocket::ConnectUsingNetworkAsync(
    net::handles::NetworkHandle network,
    const net::IPEndPoint& address,
    net::CompletionOnceCallback callback) {
  if (network != net::handles::kInvalidNetworkHandle && network != network_)
    return net::ERR_NETWORK_CHANGED;
  return ConnectAsync(address, std::move(callback));
}
int VPNDatagramSocket::ConnectUsingDefaultNetworkAsync(
    const net::IPEndPoint& address,
    net::CompletionOnceCallback callback) {
  return ConnectAsync(address, std::move(callback));
}
int VPNDatagramSocket::Connect(const net::IPEndPoint&) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::ConnectUsingNetwork(net::handles::NetworkHandle,
                                           const net::IPEndPoint&) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::ConnectUsingDefaultNetwork(const net::IPEndPoint&) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::Listen(const net::IPEndPoint&) {
  return net::ERR_NOT_IMPLEMENTED;
}
net::handles::NetworkHandle VPNDatagramSocket::GetBoundNetwork() const {
  return network_;
}

void VPNDatagramSocket::Close() {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  weak_.InvalidateWeakPtrs();
  stream_.reset();
  bound_ = false;
  bind_callback_.Reset();
  read_callback_.Reset();
  write_callback_.Reset();
  read_buffer_.reset();
  packet_.reset();
  read_remaining_.reset();
  write_remaining_.reset();
  read_address_ = nullptr;
}
void VPNDatagramSocket::Retire() {
  auto bind = std::move(bind_callback_);
  auto read = std::move(read_callback_);
  auto write = std::move(write_callback_);
  retired_ = true;
  Close();
  auto alive = weak_.GetWeakPtr();
  if (bind)
    std::move(bind).Run(net::ERR_NETWORK_CHANGED);
  if (!alive)
    return;
  if (read)
    std::move(read).Run(net::ERR_NETWORK_CHANGED);
  if (!alive)
    return;
  if (write)
    std::move(write).Run(net::ERR_NETWORK_CHANGED);
}

int VPNDatagramSocket::GetPeerAddress(net::IPEndPoint* address) const {
  if (!bound_ || remote_.address().empty())
    return net::ERR_SOCKET_NOT_CONNECTED;
  *address = remote_;
  return net::OK;
}
int VPNDatagramSocket::GetLocalAddress(net::IPEndPoint* address) const {
  return bound_ ? stream_->GetLocalAddress(address)
                : net::ERR_SOCKET_NOT_CONNECTED;
}
void VPNDatagramSocket::UseNonBlockingIO() {}
int VPNDatagramSocket::SetDoNotFragment() {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::SetRecvTos() {
  return net::OK;
}
int VPNDatagramSocket::SetTos(net::DiffServCodePoint dscp,
                              net::EcnCodePoint ecn) {
  int ds = static_cast<int>(dscp), ec = static_cast<int>(ecn);
  if (ds < -1 || ds > 63 || ec < -1 || ec > 3)
    return net::ERR_INVALID_ARGUMENT;
  if (dscp != net::DSCP_NO_CHANGE)
    outgoing_tos_ = (outgoing_tos_ & 3) | (ds << 2);
  if (ecn != net::ECN_NO_CHANGE)
    outgoing_tos_ = (outgoing_tos_ & 0xfc) | ec;
  return net::OK;
}
void VPNDatagramSocket::SetMsgConfirm(bool) {}
const net::NetLogWithSource& VPNDatagramSocket::NetLog() const {
  return log_;
}
net::DscpAndEcn VPNDatagramSocket::GetLastTos() const {
  return {static_cast<net::DiffServCodePoint>(incoming_tos_ >> 2),
          static_cast<net::EcnCodePoint>(incoming_tos_ & 3)};
}
void VPNDatagramSocket::ApplySocketTag(const net::SocketTag&) {}

int VPNDatagramSocket::Read(net::IOBuffer* buffer,
                            int length,
                            net::CompletionOnceCallback callback) {
  if (remote_.address().empty())
    return net::ERR_SOCKET_NOT_CONNECTED;
  return RecvFrom(buffer, length, &read_remote_, std::move(callback));
}
int VPNDatagramSocket::RecvFrom(net::IOBuffer* buffer,
                                int length,
                                net::IPEndPoint* address,
                                net::CompletionOnceCallback callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (!bound_)
    return retired_ ? net::ERR_NETWORK_CHANGED : net::ERR_SOCKET_NOT_CONNECTED;
  if (length <= 0 || !buffer || length > buffer->size() || !address)
    return net::ERR_INVALID_ARGUMENT;
  CHECK(!read_callback_);
  read_buffer_ = buffer;
  read_length_ = length;
  read_address_ = address;
  read_callback_ = std::move(callback);
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&VPNDatagramSocket::StartRead, weak_.GetWeakPtr()));
  return net::ERR_IO_PENDING;
}
void VPNDatagramSocket::StartRead() {
  read_body_ = false;
  packet_ = base::MakeRefCounted<net::IOBufferWithSize>(4);
  read_remaining_ = base::MakeRefCounted<net::DrainableIOBuffer>(packet_, 4);
  ReadPart();
}
void VPNDatagramSocket::ReadPart() {
  int result = stream_->Read(
      read_remaining_.get(), read_remaining_->BytesRemaining(),
      base::BindOnce(&VPNDatagramSocket::ReadDone, weak_.GetWeakPtr()));
  if (result != net::ERR_IO_PENDING)
    ReadDone(result);
}
void VPNDatagramSocket::ReadDone(int result) {
  if (result <= 0) {
    FinishRead(result == 0 ? net::ERR_CONNECTION_CLOSED : result);
    return;
  }
  read_remaining_->DidConsume(result);
  if (read_remaining_->BytesRemaining() == 0) {
    if (!read_body_) {
      auto size = base::U32FromBigEndian(packet_->span().first<4>());
      if (size < 4 || size > kMaxRecord) {
        FinishRead(net::ERR_INVALID_RESPONSE);
        return;
      }
      packet_ = base::MakeRefCounted<net::IOBufferWithSize>(size);
      read_remaining_ =
          base::MakeRefCounted<net::DrainableIOBuffer>(packet_, size);
      read_body_ = true;
    } else {
      auto address_size = base::U16FromBigEndian(packet_->span().first<2>());
      if (address_size == 0 || address_size > 64 ||
          3 + address_size > packet_->size()) {
        FinishRead(net::ERR_INVALID_RESPONSE);
        return;
      }
      auto pair = net::HostPortPair::FromString(base::as_string_view(
          packet_->span().subspan(3u, static_cast<size_t>(address_size))));
      net::IPAddress ip;
      if (!ip.AssignFromIPLiteral(pair.host()) ||
          !ValidDestination(net::IPEndPoint(ip, pair.port()))) {
        FinishRead(net::ERR_INVALID_RESPONSE);
        return;
      }
      net::IPEndPoint source(ip, pair.port());
      if (!remote_.address().empty() && source != remote_) {
        base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE,
            base::BindOnce(&VPNDatagramSocket::StartRead, weak_.GetWeakPtr()));
        return;
      }
      int payload = packet_->size() - 3 - address_size;
      if (payload > kMaxPayload || payload > read_length_) {
        FinishRead(net::ERR_MSG_TOO_BIG);
        return;
      }
      *read_address_ = source;
      incoming_tos_ = packet_->span()[2];
      read_buffer_->span()
          .first(static_cast<size_t>(payload))
          .copy_from(
              packet_->span().subspan(static_cast<size_t>(3 + address_size)));
      FinishRead(payload);
      return;
    }
  }
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&VPNDatagramSocket::ReadPart, weak_.GetWeakPtr()));
}
void VPNDatagramSocket::FinishRead(int result) {
  read_buffer_.reset();
  packet_.reset();
  read_remaining_.reset();
  read_address_ = nullptr;
  std::move(read_callback_).Run(result);
}

int VPNDatagramSocket::Write(
    net::IOBuffer* buffer,
    int length,
    net::CompletionOnceCallback callback,
    const net::NetworkTrafficAnnotationTag& annotation) {
  if (remote_.address().empty())
    return net::ERR_SOCKET_NOT_CONNECTED;
  return Send(buffer, length, remote_, std::move(callback), annotation);
}
int VPNDatagramSocket::SendTo(net::IOBuffer* buffer,
                              int length,
                              const net::IPEndPoint& address,
                              net::CompletionOnceCallback callback) {
  return Send(buffer, length, address, std::move(callback),
              kDatagramAnnotation);
}
int VPNDatagramSocket::Send(
    net::IOBuffer* buffer,
    int length,
    const net::IPEndPoint& address,
    net::CompletionOnceCallback callback,
    const net::NetworkTrafficAnnotationTag& annotation) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (!bound_)
    return retired_ ? net::ERR_NETWORK_CHANGED : net::ERR_SOCKET_NOT_CONNECTED;
  if (!ValidDestination(address) || length < 0 || length > kMaxPayload ||
      !buffer || length > buffer->size())
    return net::ERR_INVALID_ARGUMENT;
  CHECK(!write_callback_);
  std::string host = address.ToString();
  auto encoded =
      base::MakeRefCounted<net::IOBufferWithSize>(7 + host.size() + length);
  auto size = base::U32ToBigEndian(encoded->size() - 4);
  encoded->span().first<4>().copy_from(size);
  auto host_size = base::U16ToBigEndian(host.size());
  encoded->span().subspan(4u, 2u).copy_from(host_size);
  encoded->span()[6] = outgoing_tos_;
  encoded->span().subspan(7u, host.size()).copy_from(base::as_byte_span(host));
  encoded->span()
      .subspan(7 + host.size())
      .copy_from(buffer->span().first(static_cast<size_t>(length)));
  write_remaining_ =
      base::MakeRefCounted<net::DrainableIOBuffer>(encoded, encoded->size());
  write_length_ = length;
  write_annotation_.emplace(annotation);
  write_callback_ = std::move(callback);
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&VPNDatagramSocket::WritePart, weak_.GetWeakPtr()));
  return net::ERR_IO_PENDING;
}
void VPNDatagramSocket::WritePart() {
  int result = stream_->Write(
      write_remaining_.get(), write_remaining_->BytesRemaining(),
      base::BindOnce(&VPNDatagramSocket::WriteDone, weak_.GetWeakPtr()),
      *write_annotation_);
  if (result != net::ERR_IO_PENDING)
    WriteDone(result);
}
void VPNDatagramSocket::WriteDone(int result) {
  if (result <= 0) {
    FinishWrite(result == 0 ? net::ERR_CONNECTION_CLOSED : result);
    return;
  }
  write_remaining_->DidConsume(result);
  if (write_remaining_->BytesRemaining() == 0) {
    FinishWrite(write_length_);
    return;
  }
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&VPNDatagramSocket::WritePart, weak_.GetWeakPtr()));
}
void VPNDatagramSocket::FinishWrite(int result) {
  write_remaining_.reset();
  std::move(write_callback_).Run(result);
}
base::expected<net::DatagramsMetadata, net::Error>
VPNDatagramSocket::ReadMultiple(
    net::IOBuffer* buffer,
    size_t length,
    size_t maximum,
    base::OnceCallback<void(base::expected<net::DatagramsMetadata, net::Error>)>
        callback) {
  if (length < net::kMinimumReadMultipleBufferSize ||
      length > static_cast<size_t>(std::numeric_limits<int>::max()) ||
      maximum == 0)
    return base::unexpected(net::ERR_INVALID_ARGUMENT);
  int result = Read(
      buffer, std::min({length, maximum, static_cast<size_t>(kMaxPayload)}),
      base::BindOnce(
          [](base::WeakPtr<VPNDatagramSocket> self,
             base::OnceCallback<void(
                 base::expected<net::DatagramsMetadata, net::Error>)> callback,
             int result) {
            if (!self)
              return;
            if (result < 0)
              std::move(callback).Run(
                  base::unexpected(static_cast<net::Error>(result)));
            else
              std::move(callback).Run(net::DatagramsMetadata{
                  {0, static_cast<size_t>(result), self->incoming_tos_}});
          },
          weak_.GetWeakPtr(), std::move(callback)));
  return base::unexpected(static_cast<net::Error>(result));
}
int VPNDatagramSocket::SetReceiveBufferSize(int32_t size) {
  return size > 0 && size <= kQueueCapacity ? net::OK
                                            : net::ERR_INSUFFICIENT_RESOURCES;
}
int VPNDatagramSocket::SetSendBufferSize(int32_t size) {
  return SetReceiveBufferSize(size);
}
void VPNDatagramSocket::AllowAddressReuse() {
  unsupported_bind_ = true;
}
void VPNDatagramSocket::AllowBroadcast() {
  unsupported_bind_ = true;
}
void VPNDatagramSocket::AllowAddressSharingForMulticast() {
  unsupported_bind_ = true;
}
int VPNDatagramSocket::JoinGroup(const net::IPAddress&) const {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::LeaveGroup(const net::IPAddress&) const {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::SetMulticastInterface(uint32_t) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::SetMulticastTimeToLive(int) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::SetMulticastLoopbackMode(bool) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNDatagramSocket::SetDiffServCodePoint(net::DiffServCodePoint dscp) {
  return SetTos(dscp, net::ECN_NO_CHANGE);
}
void VPNDatagramSocket::DetachFromThread() {
  CHECK(!stream_);
  DETACH_FROM_SEQUENCE(sequence_);
}

}  // namespace aven
