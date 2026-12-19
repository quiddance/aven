#include "aven_embedder/aven_vpn_stream_socket.h"

#include <sys/socket.h>
#include <unistd.h>

#include <string>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/task/sequenced_task_runner.h"
#include "base/test/task_environment.h"
#include "base/test/test_future.h"
#include "net/base/net_errors.h"
#include "net/log/net_log.h"
#include "net/traffic_annotation/network_traffic_annotation_test_helper.h"
#include "testing/gtest/include/gtest/gtest.h"

namespace aven {
namespace {

class VPNStreamSocketTest : public testing::Test {
 protected:
  std::unique_ptr<VPNStreamSocket> MakeSocket(
      std::vector<std::string> aliases = {}) {
    net::IPAddress address;
    CHECK(address.AssignFromIPLiteral("192.0.2.1"));
    net::AddressList addresses(net::IPEndPoint(address, 443));
    addresses.SetDnsAliases(std::move(aliases));
    return std::make_unique<VPNStreamSocket>(
        std::move(addresses),
        base::BindRepeating(&VPNStreamSocketTest::Open, base::Unretained(this)),
        net::NetLog::Get());
  }

  void Open(const net::IPEndPoint& endpoint,
            base::OnceCallback<void(VPNFlowHandle)> callback) {
    EXPECT_EQ(endpoint.ToString(), "192.0.2.1:443");
    ++opens_;
    int descriptors[2];
    CHECK_EQ(socketpair(AF_UNIX, SOCK_STREAM, 0, descriptors), 0);
    peer_.reset(descriptors[1]);
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(std::move(callback),
                       VPNFlowHandle(base::ScopedFD(descriptors[0]))));
  }

  void Send(std::string_view data) {
    ASSERT_EQ(send(peer_.get(), data.data(), data.size(), 0),
              static_cast<ssize_t>(data.size()));
  }

  void Reply() {
    std::string reply = R"({"local":"10.11.12.13:12345"})";
    std::string header(4, '\0');
    header[3] = static_cast<char>(reply.size());
    Send(header);
    Send(reply);
  }

  void Connect(VPNStreamSocket* socket) {
    base::test::TestFuture<int> result;
    ASSERT_EQ(socket->Connect(result.GetCallback()), net::ERR_IO_PENDING);
    Reply();
    ASSERT_EQ(result.Get(), net::OK);
  }

  base::test::TaskEnvironment environment_{
      base::test::TaskEnvironment::MainThreadType::IO};
  base::ScopedFD peer_;
  int opens_ = 0;
};

TEST_F(VPNStreamSocketTest, KeepsDistinctDnsAliasesBeforeConnecting) {
  auto socket = MakeSocket({"vpn.test", "alias.test", "vpn.test"});
  const auto& aliases = socket->GetDnsAliases();
  EXPECT_EQ(aliases.size(), 2u);
  EXPECT_TRUE(aliases.contains("vpn.test"));
  EXPECT_TRUE(aliases.contains("alias.test"));
  EXPECT_EQ(opens_, 0);
}

TEST_F(VPNStreamSocketTest,
       ReadsFragmentedReplyBeforeExposingApplicationBytes) {
  auto socket = MakeSocket();
  base::test::TestFuture<int> connected;
  ASSERT_EQ(socket->Connect(connected.GetCallback()), net::ERR_IO_PENDING);
  Send(std::string(1, '\0'));
  environment_.RunUntilIdle();
  EXPECT_FALSE(connected.IsReady());
  std::string reply = R"({"local":"10.11.12.13:12345"})";
  std::string header(3, '\0');
  header[2] = static_cast<char>(reply.size());
  Send(header);
  Send(reply + "payload");
  ASSERT_EQ(connected.Get(), net::OK);
  EXPECT_TRUE(socket->IsConnected());
  EXPECT_FALSE(socket->WasEverUsed());
  net::IPEndPoint local;
  EXPECT_EQ(socket->GetLocalAddress(&local), net::OK);
  EXPECT_EQ(local.ToString(), "10.11.12.13:12345");
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(7);
  base::test::TestFuture<int> read;
  int result = socket->Read(buffer.get(), 7, read.GetCallback());
  if (result == net::ERR_IO_PENDING)
    result = read.Get();
  ASSERT_EQ(result, 7);
  EXPECT_EQ(std::string_view(buffer->data(), 7), "payload");
  EXPECT_EQ(socket->GetTotalReceivedBytes(), 7);
  EXPECT_TRUE(socket->WasEverUsed());
  base::test::TestFuture<int> written;
  int write = socket->Write(buffer.get(), 7, written.GetCallback(),
                            TRAFFIC_ANNOTATION_FOR_TESTS);
  if (write == net::ERR_IO_PENDING)
    write = written.Get();
  ASSERT_EQ(write, 7);
  char actual[7];
  ASSERT_EQ(recv(peer_.get(), actual, sizeof(actual), 0), 7);
  EXPECT_EQ(std::string_view(actual, 7), "payload");
}

TEST_F(VPNStreamSocketTest,
       RejectsMalformedOrOversizeRepliesWithoutHostFallback) {
  for (const std::string& reply :
       {std::string("\0\0\x10\x01", 4), std::string("\0\0\0\x01\xff", 5),
        std::string("\0\0\0\x02{}", 6)}) {
    auto socket = MakeSocket();
    base::test::TestFuture<int> connected;
    ASSERT_EQ(socket->Connect(connected.GetCallback()), net::ERR_IO_PENDING);
    Send(reply);
    EXPECT_EQ(connected.Get(), net::ERR_INVALID_RESPONSE);
    EXPECT_FALSE(socket->IsConnected());
  }
  EXPECT_EQ(opens_, 3);
}

TEST_F(VPNStreamSocketTest,
       RetireCompletesPendingReadAndPermanentlyRevokesLease) {
  auto socket = MakeSocket();
  Connect(socket.get());
  auto buffer = base::MakeRefCounted<net::IOBufferWithSize>(1);
  base::test::TestFuture<int> read;
  ASSERT_EQ(socket->Read(buffer.get(), 1, read.GetCallback()),
            net::ERR_IO_PENDING);
  socket->Retire();
  EXPECT_EQ(read.Get(), net::ERR_NETWORK_CHANGED);
  EXPECT_FALSE(socket->IsConnected());
  base::test::TestFuture<int> connected;
  EXPECT_EQ(socket->Connect(connected.GetCallback()), net::ERR_NETWORK_CHANGED);
  EXPECT_EQ(opens_, 1);
}

TEST_F(VPNStreamSocketTest,
       DisconnectCancelsPendingConnectAndIgnoresLateBrokerReply) {
  auto socket = MakeSocket();
  base::test::TestFuture<int> connected;
  ASSERT_EQ(socket->Connect(connected.GetCallback()), net::ERR_IO_PENDING);
  socket->Disconnect();
  environment_.RunUntilIdle();
  EXPECT_FALSE(connected.IsReady());
  EXPECT_FALSE(socket->IsConnected());
  Connect(socket.get());
  EXPECT_EQ(opens_, 2);
}

TEST_F(VPNStreamSocketTest, RevocationMayDestroyTheSocketFromItsReadCallback) {
  auto socket = MakeSocket();
  Connect(socket.get());
  auto outgoing = base::MakeRefCounted<net::IOBufferWithSize>(1024 * 1024);
  bool write_completed = false;
  int result;
  do {
    result = socket->Write(
        outgoing.get(), outgoing->size(),
        base::BindOnce([](bool* completed, int) { *completed = true; },
                       &write_completed),
        TRAFFIC_ANNOTATION_FOR_TESTS);
  } while (result > 0);
  ASSERT_EQ(result, net::ERR_IO_PENDING);
  auto incoming = base::MakeRefCounted<net::IOBufferWithSize>(1);
  bool read_completed = false;
  ASSERT_EQ(socket->Read(incoming.get(), 1,
                         base::BindOnce(
                             [](std::unique_ptr<VPNStreamSocket>* socket,
                                bool* completed, int result) {
                               EXPECT_EQ(result, net::ERR_NETWORK_CHANGED);
                               *completed = true;
                               socket->reset();
                             },
                             &socket, &read_completed)),
            net::ERR_IO_PENDING);
  socket->Retire();
  EXPECT_TRUE(read_completed);
  EXPECT_FALSE(socket);
  EXPECT_FALSE(write_completed);
  environment_.RunUntilIdle();
  EXPECT_FALSE(write_completed);
}

TEST_F(VPNStreamSocketTest, RetireRejectsAStillPendingBrokerCapability) {
  auto socket = MakeSocket();
  base::test::TestFuture<int> connected;
  ASSERT_EQ(socket->Connect(connected.GetCallback()), net::ERR_IO_PENDING);
  socket->Retire();
  EXPECT_EQ(connected.Get(), net::ERR_NETWORK_CHANGED);
  environment_.RunUntilIdle();
  EXPECT_FALSE(socket->IsConnected());
  char byte;
  EXPECT_EQ(recv(peer_.get(), &byte, 1, 0), 0);
}

}  // namespace
}  // namespace aven
