#include "aven_embedder/aven_vpn_stream_socket.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <fcntl.h>

#include "base/check.h"
#include "base/json/json_reader.h"
#include "base/numerics/byte_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "net/base/host_port_pair.h"
#include "net/base/net_errors.h"
#include "net/base/sockaddr_storage.h"
#include "net/log/net_log_source_type.h"
#include "net/socket/socket_posix.h"

namespace aven {
VPNFlowHandle::VPNFlowHandle() = default;
VPNFlowHandle::VPNFlowHandle(base::ScopedFD value)
    : descriptor(std::move(value)) {}
VPNFlowHandle::VPNFlowHandle(VPNFlowHandle&&) = default;
VPNFlowHandle& VPNFlowHandle::operator=(VPNFlowHandle&&) = default;
VPNFlowHandle::~VPNFlowHandle() = default;

VPNStreamSocket::VPNStreamSocket(net::AddressList addresses,
                                 VPNOpenFlow open,
                                 net::NetLog* net_log)
    : addresses_(std::move(addresses)),
      open_(std::move(open)),
      log_(
          net::NetLogWithSource::Make(net_log, net::NetLogSourceType::SOCKET)) {
  CHECK(open_);
  SetDnsAliases(std::set<std::string>(addresses_.dns_aliases().begin(),
                                      addresses_.dns_aliases().end()));
}

VPNStreamSocket::~VPNStreamSocket() {
  Disconnect();
}

int VPNStreamSocket::Bind(const net::IPEndPoint& local) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  // The broker chooses the tunnel's source address. No host bind is permitted.
  return local.address().IsZero() && local.port() == 0
             ? net::OK
             : net::ERR_NOT_IMPLEMENTED;
}

void VPNStreamSocket::SetBeforeConnectCallback(
    const BeforeConnectCallback& callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  before_connect_ = callback;
}

int VPNStreamSocket::Connect(net::CompletionOnceCallback callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (retired_)
    return net::ERR_NETWORK_CHANGED;
  if (IsConnected())
    return net::OK;
  CHECK(!connect_callback_);
  if (addresses_.empty())
    return net::ERR_ADDRESS_INVALID;
  connect_callback_ = std::move(callback);
  address_index_ = 0;
  connect_timeout_.Start(
      FROM_HERE, base::Seconds(40),
      base::BindOnce(&VPNStreamSocket::FinishConnect, weak_.GetWeakPtr(),
                     net::ERR_TIMED_OUT));
  Attempt();
  return net::ERR_IO_PENDING;
}

void VPNStreamSocket::Attempt() {
  socket_.reset();
  lifetime_.reset();
  reply_.reset();
  remaining_.reset();
  reply_body_ = false;
  peer_ = addresses_[address_index_++];
  if (before_connect_) {
    int result = before_connect_.Run();
    CHECK_NE(result, net::ERR_IO_PENDING);
    if (result != net::OK) {
      // Connect must not complete its callback before it returns
      // ERR_IO_PENDING.
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&VPNStreamSocket::FinishConnect,
                                    weak_.GetWeakPtr(), result));
      return;
    }
  }
  open_.Run(peer_,
            base::BindOnce(&VPNStreamSocket::Opened, weak_.GetWeakPtr()));
}

void VPNStreamSocket::Opened(VPNFlowHandle handle) {
  auto descriptor = std::move(handle.descriptor);
  if (handle.lifetime.is_valid()) {
    lifetime_.Bind(std::move(handle.lifetime));
    lifetime_.set_disconnect_handler(
        base::BindOnce(&VPNStreamSocket::Retire, weak_.GetWeakPtr()));
  }
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (!descriptor.is_valid()) {
    FinishConnect(net::ERR_NETWORK_CHANGED);
    return;
  }
  // Verify provenance before adoption; an IP descriptor must never enter here.
  sockaddr_storage actual{};
  socklen_t actual_size = sizeof(actual);
  int type = 0;
  socklen_t type_size = sizeof(type);
  if (getpeername(descriptor.get(), reinterpret_cast<sockaddr*>(&actual),
                  &actual_size) != 0 ||
      actual.ss_family != AF_UNIX ||
      getsockopt(descriptor.get(), SOL_SOCKET, SO_TYPE, &type, &type_size) !=
          0 ||
      type != SOCK_STREAM) {
    FinishConnect(net::ERR_INVALID_RESPONSE);
    return;
  }
  int no_signal = 1;
  if (fcntl(descriptor.get(), F_SETFD, FD_CLOEXEC) != 0 ||
      setsockopt(descriptor.get(), SOL_SOCKET, SO_NOSIGPIPE, &no_signal,
                 sizeof(no_signal)) != 0) {
    FinishConnect(net::ERR_FAILED);
    return;
  }
  net::SockaddrStorage peer;
  auto* unix_address = reinterpret_cast<sockaddr_un*>(peer.addr());
  *unix_address = {};
  unix_address->sun_family = AF_UNIX;
  peer.addr_len = sizeof(sockaddr_un);
  socket_ = std::make_unique<net::SocketPosix>();
  int result = socket_->AdoptConnectedSocket(descriptor.release(), peer);
  if (result != net::OK) {
    FinishConnect(result);
    return;
  }
  reply_ = base::MakeRefCounted<net::IOBufferWithSize>(4);
  remaining_ = base::MakeRefCounted<net::DrainableIOBuffer>(reply_, 4);
  ReadReply();
}

void VPNStreamSocket::ReadReply() {
  int result = socket_->Read(
      remaining_.get(), remaining_->BytesRemaining(),
      base::BindOnce(&VPNStreamSocket::ReplyRead, weak_.GetWeakPtr()));
  if (result != net::ERR_IO_PENDING)
    ReplyRead(result);
}

void VPNStreamSocket::ReplyRead(int result) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (result <= 0) {
    FinishConnect(result == 0 ? net::ERR_CONNECTION_CLOSED : result);
    return;
  }
  remaining_->DidConsume(result);
  if (remaining_->BytesRemaining() > 0) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&VPNStreamSocket::ReadReply, weak_.GetWeakPtr()));
    return;
  }
  if (!reply_body_) {
    uint32_t size = base::U32FromBigEndian(reply_->span().first<4>());
    if (size == 0 || size > 4096) {
      FinishConnect(net::ERR_INVALID_RESPONSE);
      return;
    }
    reply_body_ = true;
    reply_ = base::MakeRefCounted<net::IOBufferWithSize>(size);
    remaining_ = base::MakeRefCounted<net::DrainableIOBuffer>(reply_, size);
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&VPNStreamSocket::ReadReply, weak_.GetWeakPtr()));
    return;
  }
  auto value = base::JSONReader::ReadDict(
      std::string_view(reply_->data(), reply_->size()), base::JSON_PARSE_RFC);
  if (!value) {
    FinishConnect(net::ERR_INVALID_RESPONSE);
    return;
  }
  if (const auto* error = value->FindString("error");
      error && !error->empty()) {
    if (address_index_ < addresses_.size()) {
      Attempt();
    } else {
      FinishConnect(net::ERR_CONNECTION_FAILED);
    }
    return;
  }
  const auto* local = value->FindString("local");
  if (!local || value->size() != 1) {
    FinishConnect(net::ERR_INVALID_RESPONSE);
    return;
  }
  auto endpoint = net::HostPortPair::FromString(*local);
  net::IPAddress address;
  if (!address.AssignFromIPLiteral(endpoint.host()) || endpoint.port() == 0 ||
      address.IsZero() || address.IsIPv4() != peer_.address().IsIPv4()) {
    FinishConnect(net::ERR_INVALID_RESPONSE);
    return;
  }
  local_ = net::IPEndPoint(address, endpoint.port());
  FinishConnect(net::OK);
}

void VPNStreamSocket::FinishConnect(int result) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  connect_timeout_.Stop();
  weak_.InvalidateWeakPtrs();
  remaining_.reset();
  reply_.reset();
  connected_ = result == net::OK;
  if (!connected_) {
    socket_.reset();
    lifetime_.reset();
  } else if (lifetime_.is_bound()) {
    lifetime_.set_disconnect_handler(
        base::BindOnce(&VPNStreamSocket::Retire, weak_.GetWeakPtr()));
  }
  if (connect_callback_)
    std::move(connect_callback_).Run(result);
}

void VPNStreamSocket::Disconnect() {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  connect_timeout_.Stop();
  weak_.InvalidateWeakPtrs();
  socket_.reset();
  lifetime_.reset();
  connected_ = false;
  used_ = false;
  received_ = 0;
  connect_callback_.Reset();
  read_callback_.Reset();
  write_callback_.Reset();
  remaining_.reset();
  reply_.reset();
}

void VPNStreamSocket::Retire() {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  retired_ = true;
  auto connect = std::move(connect_callback_);
  auto read = std::move(read_callback_);
  auto write = std::move(write_callback_);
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

bool VPNStreamSocket::IsConnected() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  return connected_ && socket_ && socket_->IsConnected();
}
bool VPNStreamSocket::IsConnectedAndIdle() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  return connected_ && socket_ && socket_->IsConnectedAndIdle();
}
int VPNStreamSocket::GetPeerAddress(net::IPEndPoint* address) const {
  if (!connected_)
    return net::ERR_SOCKET_NOT_CONNECTED;
  *address = peer_;
  return net::OK;
}
int VPNStreamSocket::GetLocalAddress(net::IPEndPoint* address) const {
  if (!connected_)
    return net::ERR_SOCKET_NOT_CONNECTED;
  *address = local_;
  return net::OK;
}
const net::NetLogWithSource& VPNStreamSocket::NetLog() const {
  return log_;
}
bool VPNStreamSocket::WasEverUsed() const {
  return used_;
}
net::NextProto VPNStreamSocket::GetNegotiatedProtocol() const {
  return net::NextProto::kProtoUnknown;
}
bool VPNStreamSocket::GetSSLInfo(net::SSLInfo* info) {
  return false;
}
int64_t VPNStreamSocket::GetTotalReceivedBytes() const {
  return received_;
}
void VPNStreamSocket::ApplySocketTag(const net::SocketTag& tag) {}

int VPNStreamSocket::Read(net::IOBuffer* buffer,
                          int length,
                          net::CompletionOnceCallback callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (!connected_)
    return retired_ ? net::ERR_NETWORK_CHANGED : net::ERR_SOCKET_NOT_CONNECTED;
  CHECK(!read_callback_);
  read_callback_ = std::move(callback);
  int result = socket_->Read(
      buffer, length,
      base::BindOnce(&VPNStreamSocket::ReadComplete, weak_.GetWeakPtr()));
  if (result != net::ERR_IO_PENDING) {
    read_callback_.Reset();
    if (result > 0) {
      used_ = true;
      received_ += result;
    }
  }
  return result;
}
void VPNStreamSocket::ReadComplete(int result) {
  if (result > 0) {
    used_ = true;
    received_ += result;
  }
  std::move(read_callback_).Run(result);
}
int VPNStreamSocket::Write(net::IOBuffer* buffer,
                           int length,
                           net::CompletionOnceCallback callback,
                           const net::NetworkTrafficAnnotationTag& annotation) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (!connected_)
    return retired_ ? net::ERR_NETWORK_CHANGED : net::ERR_SOCKET_NOT_CONNECTED;
  CHECK(!write_callback_);
  write_callback_ = std::move(callback);
  int result = socket_->Write(
      buffer, length,
      base::BindOnce(&VPNStreamSocket::WriteComplete, weak_.GetWeakPtr()),
      annotation);
  if (result != net::ERR_IO_PENDING) {
    write_callback_.Reset();
    used_ |= result > 0;
  }
  return result;
}
void VPNStreamSocket::WriteComplete(int result) {
  used_ |= result > 0;
  std::move(write_callback_).Run(result);
}
int VPNStreamSocket::SetReceiveBufferSize(int32_t size) {
  return net::ERR_NOT_IMPLEMENTED;
}
int VPNStreamSocket::SetSendBufferSize(int32_t size) {
  return net::ERR_NOT_IMPLEMENTED;
}

}  // namespace aven
