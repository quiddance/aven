#include "aven_embedder/aven_vpn_datagram_socket.h"

#include <sys/socket.h>
#include <unistd.h>

#include "base/functional/bind.h"
#include "base/numerics/byte_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/test/task_environment.h"
#include "base/test/test_future.h"
#include "net/log/net_log.h"
#include "net/traffic_annotation/network_traffic_annotation_test_helper.h"
#include "testing/gtest/include/gtest/gtest.h"

namespace aven {
namespace {
class VPNDatagramSocketTest : public testing::Test {
 protected:
  std::unique_ptr<VPNDatagramSocket> MakeSocket() {
    return std::make_unique<VPNDatagramSocket>(
        base::BindRepeating(&VPNDatagramSocketTest::Open,
                            base::Unretained(this)),
        99, net::NetLog::Get());
  }
  void Open(const net::IPEndPoint& address,
            base::OnceCallback<void(VPNFlowHandle)> callback) {
    EXPECT_TRUE(address.address().IsZero());
    EXPECT_EQ(address.port(), 0);
    int pair[2];
    CHECK_EQ(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
    peer_.reset(pair[1]);
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(callback),
                                  VPNFlowHandle(base::ScopedFD(pair[0]))));
  }
  net::IPEndPoint Address(std::string_view host = "192.0.2.1", int port = 443) {
    net::IPAddress ip;
    CHECK(ip.AssignFromIPLiteral(host));
    return net::IPEndPoint(ip, port);
  }
  void Send(std::string_view bytes) {
    ASSERT_EQ(send(peer_.get(), bytes.data(), bytes.size(), 0),
              static_cast<ssize_t>(bytes.size()));
  }
  void Ready(VPNDatagramSocket* socket, bool connected = true) {
    base::test::TestFuture<int> result;
    int status = connected
                     ? socket->ConnectAsync(Address(), result.GetCallback())
                     : socket->ListenAsync(
                           net::IPEndPoint(net::IPAddress::IPv4AllZeros(), 0),
                           result.GetCallback());
    ASSERT_EQ(status, net::ERR_IO_PENDING);
    std::string reply = R"({"local":"10.11.12.13:12345"})";
    std::string prefix(4, '\0');
    prefix[3] = static_cast<char>(reply.size());
    Send(prefix + reply);
    ASSERT_EQ(result.Get(), net::OK);
  }
  std::string Record(std::string_view source,
                     std::string_view payload,
                     uint8_t tos) {
    std::string data(7 + source.size() + payload.size(), '\0');
    auto size = base::U32ToBigEndian(data.size() - 4);
    std::copy(size.begin(), size.end(), data.begin());
    data[4] = static_cast<char>(source.size() >> 8);
    data[5] = static_cast<char>(source.size());
    data[6] = tos;
    data.replace(7, source.size(), source);
    data.replace(7 + source.size(), payload.size(), payload);
    return data;
  }
  base::test::TaskEnvironment environment_{
      base::test::TaskEnvironment::MainThreadType::IO};
  base::ScopedFD peer_;
};

TEST_F(VPNDatagramSocketTest,
       ConnectedSocketPreservesPayloadAndEcnAndFiltersOtherPeers) {
  auto socket = MakeSocket();
  Ready(socket.get());
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(32);
  base::test::TestFuture<int> read;
  ASSERT_EQ(socket->Read(buffer.get(), 32, read.GetCallback()),
            net::ERR_IO_PENDING);
  Send(Record("192.0.2.2:443", "ignore", 0));
  std::string data = Record("192.0.2.1:443", "UDP", 0xab);
  Send(data.substr(0, 2));
  environment_.RunUntilIdle();
  EXPECT_FALSE(read.IsReady());
  Send(data.substr(2));
  ASSERT_EQ(read.Get(), 3);
  EXPECT_EQ(std::string_view(buffer->data(), 3), "UDP");
  EXPECT_EQ(socket->GetLastTos().ecn, net::ECN_CE);
  EXPECT_EQ(static_cast<int>(socket->GetLastTos().dscp), 0x2a);
  ASSERT_EQ(
      socket->SetTos(static_cast<net::DiffServCodePoint>(0x2a), net::ECN_CE),
      net::OK);
  base::test::TestFuture<int> write;
  ASSERT_EQ(socket->Write(buffer.get(), 3, write.GetCallback(),
                          TRAFFIC_ANNOTATION_FOR_TESTS),
            net::ERR_IO_PENDING);
  ASSERT_EQ(write.Get(), 3);
  std::string expected = Record("192.0.2.1:443", "UDP", 0xab),
              actual(expected.size(), '\0');
  ASSERT_EQ(recv(peer_.get(), actual.data(), actual.size(), MSG_WAITALL),
            static_cast<ssize_t>(actual.size()));
  EXPECT_EQ(actual, expected);
  EXPECT_EQ(socket->GetBoundNetwork(), 99);
}

TEST_F(VPNDatagramSocketTest,
       UnconnectedSocketReceivesDifferentPeersAndZeroLengthDatagrams) {
  auto socket = MakeSocket();
  Ready(socket.get(), false);
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(32);
  for (const std::string& source : {"192.0.2.1:3478", "192.0.2.2:49152"}) {
    net::IPEndPoint peer;
    base::test::TestFuture<int> read;
    ASSERT_EQ(socket->RecvFrom(buffer.get(), 32, &peer, read.GetCallback()),
              net::ERR_IO_PENDING);
    Send(Record(source, "", 2));
    EXPECT_EQ(read.Get(), 0);
    EXPECT_EQ(peer.ToString(), source);
  }
}

TEST_F(VPNDatagramSocketTest, RetireCompletesAReadEvenBeforeItsPostedIoBegins) {
  auto socket = MakeSocket();
  Ready(socket.get());
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(32);
  base::test::TestFuture<int> read;
  ASSERT_EQ(socket->Read(buffer.get(), 32, read.GetCallback()),
            net::ERR_IO_PENDING);
  socket->Retire();
  EXPECT_EQ(read.Get(), net::ERR_NETWORK_CHANGED);
  environment_.RunUntilIdle();
  base::test::TestFuture<int> reconnect;
  EXPECT_EQ(socket->ConnectAsync(Address(), reconnect.GetCallback()),
            net::ERR_NETWORK_CHANGED);
}

TEST_F(VPNDatagramSocketTest, ReadMultipleReportsOneDatagramAndItsMetadata) {
  auto socket = MakeSocket();
  Ready(socket.get());
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(65536);
  base::test::TestFuture<base::expected<net::DatagramsMetadata, net::Error>>
      read;
  auto result =
      socket->ReadMultiple(buffer.get(), 65536, 1400, read.GetCallback());
  ASSERT_FALSE(result.has_value());
  EXPECT_EQ(result.error(), net::ERR_IO_PENDING);
  Send(Record("192.0.2.1:443", "QUIC", 3));
  const auto& packets = read.Get();
  ASSERT_TRUE(packets.has_value());
  ASSERT_EQ(packets->size(), 1u);
  EXPECT_EQ(packets->front().length, 4u);
  EXPECT_EQ(packets->front().tos, 3);
}

}  // namespace
}  // namespace aven
