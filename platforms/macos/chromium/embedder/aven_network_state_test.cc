#include "aven_embedder/aven_network_state.h"
#include "aven_embedder/aven_host_resolver.h"
#include "aven_embedder/aven_socket_factory.h"

#include <sys/socket.h>
#include <unistd.h>

#include "base/files/file.h"
#include "base/test/bind.h"
#include "base/test/task_environment.h"
#include "base/test/test_future.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "net/base/host_port_pair.h"
#include "net/base/network_anonymization_key.h"
#include "net/log/net_log.h"
#include "net/log/net_log_with_source.h"
#include "url/scheme_host_port.h"
#include "testing/gtest/include/gtest/gtest.h"

namespace aven {
namespace {
class DirectResolver final : public net::HostResolver {
 public:
  void OnShutdown() override {}
  std::unique_ptr<ResolveHostRequest> CreateRequest(
      url::SchemeHostPort,
      net::NetworkAnonymizationKey,
      net::handles::NetworkHandle,
      net::NetLogWithSource,
      std::optional<ResolveHostParameters>) override {
    ++created;
    return CreateFailingRequest(net::ERR_NAME_NOT_RESOLVED);
  }
  std::unique_ptr<ResolveHostRequest> CreateRequest(
      const net::HostPortPair&,
      const net::NetworkAnonymizationKey&,
      net::handles::NetworkHandle,
      const net::NetLogWithSource&,
      const std::optional<ResolveHostParameters>&) override {
    ++created;
    return CreateFailingRequest(net::ERR_NAME_NOT_RESOLVED);
  }
  std::unique_ptr<ServiceEndpointRequest> CreateServiceEndpointRequest(
      Host,
      net::NetworkAnonymizationKey,
      net::handles::NetworkHandle,
      net::NetLogWithSource,
      ResolveHostParameters) override {
    ++created;
    return CreateFailingServiceEndpointRequest(net::ERR_NAME_NOT_RESOLVED);
  }
  void SetRequestContext(net::URLRequestContext*) override {}
  bool IsHappyEyeballsV3Enabled() const override { return true; }
  int created = 0;
};

class VPNNetworkStateTest : public testing::Test, public mojom::NetworkBroker {
 protected:
  VPNNetworkStateTest() : receiver_(this) {
    state_ = base::MakeRefCounted<NetworkState>(
        receiver_.BindNewPipeAndPassRemote(), 30);
    CHECK(Update(1, 101));
  }
  ~VPNNetworkStateTest() override { state_->Close(); }
  void OpenFlow(int64_t lease,
                mojom::FlowOperation operation,
                const std::string& endpoint,
                OpenFlowCallback callback) override {
    EXPECT_EQ(lease, 101);
    EXPECT_EQ(operation, mojom::FlowOperation::kTCP);
    EXPECT_EQ(endpoint, "192.0.2.1:443");
    open_callback_ = std::move(callback);
  }
  void Resolve(int64_t lease,
               const std::string& host,
               ResolveCallback callback) override {
    EXPECT_EQ(lease, 101);
    EXPECT_EQ(host, "inside.invalid");
    dns_callback_ = std::move(callback);
  }
  net::IPAddress IP(std::string_view host = "10.11.12.13") {
    net::IPAddress ip;
    CHECK(ip.AssignFromIPLiteral(host));
    return ip;
  }
  std::vector<mojom::NetworkRoutePtr> Routes(int64_t tunnel) {
    std::vector<mojom::NetworkRoutePtr> routes;
    routes.push_back(
        mojom::NetworkRoute::New(10, tunnel, mojom::NetworkMode::kTunnel,
                                 std::vector<net::IPAddress>{IP()}));
    routes.push_back(mojom::NetworkRoute::New(
        20, 201, mojom::NetworkMode::kDirect, std::vector<net::IPAddress>()));
    routes.push_back(mojom::NetworkRoute::New(
        30, 301, mojom::NetworkMode::kBlocked, std::vector<net::IPAddress>()));
    return routes;
  }
  bool Update(uint64_t revision, int64_t tunnel) {
    return state_->Update(revision, Routes(tunnel));
  }
  base::test::TaskEnvironment environment_{
      base::test::TaskEnvironment::MainThreadType::IO};
  mojo::Receiver<mojom::NetworkBroker> receiver_;
  scoped_refptr<NetworkState> state_;
  OpenFlowCallback open_callback_;
  ResolveCallback dns_callback_;
};

TEST_F(VPNNetworkStateTest,
       RawClientUsesItsPageOwnerInsteadOfTheBlockedProfileDefault) {
  SocketFactory factory(state_, 10);
  auto socket = factory.CreateTransportClientSocket(
      net::AddressList(net::IPEndPoint(IP("192.0.2.1"), 443)),
      net::handles::kInvalidNetworkHandle, nullptr, nullptr, nullptr,
      net::NetLogSource());
  base::test::TestFuture<int> result;
  EXPECT_EQ(net::ERR_IO_PENDING, socket->Connect(result.GetCallback()));
  environment_.RunUntilIdle();
  ASSERT_TRUE(open_callback_);
  EXPECT_TRUE(Update(2, 102));
  EXPECT_EQ(net::ERR_NETWORK_CHANGED, result.Get());
  std::move(open_callback_).Run(base::File(), {});
  environment_.RunUntilIdle();
}

TEST_F(VPNNetworkStateTest, AddingAnotherPageDoesNotRetireExistingConnections) {
  bool retired = false;
  auto subscription = state_->Observe(
      101, base::BindRepeating([](bool* value) { *value = true; }, &retired));
  auto routes = Routes(101);
  routes.push_back(mojom::NetworkRoute::New(
      40, 401, mojom::NetworkMode::kDirect, std::vector<net::IPAddress>()));
  EXPECT_TRUE(state_->Update(2, std::move(routes)));
  EXPECT_FALSE(retired);
  EXPECT_EQ(0U, state_->RetirementCount());
  EXPECT_TRUE(Update(3, 102));
  EXPECT_TRUE(retired);
  EXPECT_GT(state_->RetirementCount(), 0U);
}

TEST_F(VPNNetworkStateTest, InitialRouteAcknowledgmentIsIdempotent) {
  EXPECT_TRUE(Update(1, 101));
  EXPECT_EQ(state_->Target(10), 101);
  EXPECT_EQ(state_->RetirementCount(), 0U);
}

TEST_F(VPNNetworkStateTest, InitialZeroRevisionCanBeInstalledAndAcknowledged) {
  auto state = base::MakeRefCounted<NetworkState>(
      mojo::PendingRemote<mojom::NetworkBroker>(), 30);
  EXPECT_TRUE(state->Update(0, Routes(101)));
  EXPECT_TRUE(state->Update(0, Routes(101)));
  EXPECT_EQ(state->Target(10), 101);
  EXPECT_EQ(state->RetirementCount(), 0U);
}

TEST_F(VPNNetworkStateTest, ConflictingSameRevisionCannotReplaceCurrentRoutes) {
  EXPECT_FALSE(Update(1, 102));
  EXPECT_FALSE(Update(1, 0));
  auto malformed = Routes(101);
  malformed.front()->addresses = {net::IPAddress()};
  EXPECT_FALSE(state_->Update(1, std::move(malformed)));
  EXPECT_EQ(state_->Target(10), 101);
  EXPECT_EQ(state_->Mode(101), mojom::NetworkMode::kTunnel);
  EXPECT_EQ(state_->Mode(102), mojom::NetworkMode::kBlocked);
  EXPECT_EQ(state_->RetirementCount(), 0U);
}

TEST_F(VPNNetworkStateTest,
       RetiringOneRouteKeepsUnchangedRoutesUsableInCallbacks) {
  bool called = false;
  auto watch = state_->Observe(
      101, base::BindRepeating(
               [](NetworkState* state, bool* called) {
                 *called = true;
                 EXPECT_EQ(state->Mode(101), mojom::NetworkMode::kBlocked);
                 EXPECT_EQ(state->Mode(102), mojom::NetworkMode::kBlocked);
                 EXPECT_EQ(state->Target(20), 201);
                 EXPECT_EQ(state->Mode(201), mojom::NetworkMode::kDirect);
               },
               base::Unretained(state_.get()), &called));
  EXPECT_TRUE(Update(2, 102));
  EXPECT_TRUE(called);
  EXPECT_EQ(state_->Mode(201), mojom::NetworkMode::kDirect);
}

TEST_F(VPNNetworkStateTest, ANewerReentrantUpdateCannotBeOverwritten) {
  auto watch = state_->Observe(
      101, base::BindLambdaForTesting([&] { EXPECT_TRUE(Update(3, 103)); }));
  EXPECT_FALSE(Update(2, 102));
  EXPECT_EQ(state_->Target(10), 103);
  EXPECT_EQ(state_->Mode(102), mojom::NetworkMode::kBlocked);
}

TEST_F(VPNNetworkStateTest, ReentrantUpdateCannotReuseAnyLeaseBeingRetired) {
  auto watch = state_->Observe(101, base::BindLambdaForTesting([&] {
                                 EXPECT_FALSE(state_->Update(3, Routes(103)));
                               }));
  auto routes = Routes(102);
  routes[1]->lease = 202;
  EXPECT_FALSE(state_->Update(2, std::move(routes)));
  EXPECT_EQ(state_->Mode(201), mojom::NetworkMode::kBlocked);
  EXPECT_EQ(state_->Mode(103), mojom::NetworkMode::kBlocked);
}

TEST_F(VPNNetworkStateTest,
       RouteChangesRetireOldLeaseBeforePublishingReplacement) {
  EXPECT_EQ(state_->Target(10), 101);
  EXPECT_EQ(state_->Target(0), 301);
  EXPECT_EQ(state_->Mode(state_->Target(999)), mojom::NetworkMode::kBlocked);
  bool retired = false;
  auto watch = state_->Observe(
      101, base::BindRepeating(
               [](NetworkState* state, bool* retired) {
                 *retired = true;
                 EXPECT_EQ(state->Mode(101), mojom::NetworkMode::kBlocked);
                 EXPECT_EQ(state->Mode(102), mojom::NetworkMode::kBlocked);
               },
               base::Unretained(state_.get()), &retired));
  ASSERT_TRUE(Update(2, 102));
  EXPECT_TRUE(retired);
  EXPECT_EQ(state_->Target(10), 102);
  EXPECT_EQ(state_->Mode(201), mojom::NetworkMode::kDirect);
  EXPECT_FALSE(Update(1, 103));
  EXPECT_EQ(state_->Target(10), 102);
  EXPECT_FALSE(Update(3, 101));
  EXPECT_EQ(state_->Mode(102), mojom::NetworkMode::kBlocked);
}

TEST_F(VPNNetworkStateTest,
       TunnelDnsNeverDelegatesToTheHostAndRejectsLateResults) {
  auto direct = std::make_unique<DirectResolver>();
  auto* spy = direct.get();
  HostResolver resolver(state_, std::move(direct));
  auto request = resolver.CreateRequest(
      net::HostPortPair("inside.invalid", 443), net::NetworkAnonymizationKey(),
      101, net::NetLogWithSource(), std::nullopt);
  base::test::TestFuture<int> result;
  ASSERT_EQ(request->Start(result.GetCallback()), net::ERR_IO_PENDING);
  environment_.RunUntilIdle();
  ASSERT_TRUE(dns_callback_);
  EXPECT_EQ(spy->created, 0);
  ASSERT_TRUE(Update(2, 102));
  EXPECT_EQ(result.Get(), net::ERR_NETWORK_CHANGED);
  std::move(dns_callback_).Run(net::OK, {IP()}, {});
  environment_.RunUntilIdle();
  EXPECT_TRUE(request->GetAddressResults().empty());
  EXPECT_EQ(spy->created, 0);
}

TEST_F(VPNNetworkStateTest,
       TunnelDnsSuppliesEndpointsAndSupportsAddressFamilyFiltering) {
  auto direct = std::make_unique<DirectResolver>();
  auto* spy = direct.get();
  HostResolver resolver(state_, std::move(direct));
  net::HostResolver::ResolveHostParameters parameters;
  parameters.dns_query_type = net::DnsQueryType::AAAA;
  auto request = resolver.CreateRequest(
      net::HostPortPair("inside.invalid", 8443), net::NetworkAnonymizationKey(),
      101, net::NetLogWithSource(), parameters);
  base::test::TestFuture<int> result;
  ASSERT_EQ(request->Start(result.GetCallback()), net::ERR_IO_PENDING);
  environment_.RunUntilIdle();
  ASSERT_TRUE(dns_callback_);
  std::move(dns_callback_)
      .Run(net::OK, {IP(), IP("fd00::1")}, {"inside.invalid", "alias.test"});
  ASSERT_EQ(result.Get(), net::OK);
  ASSERT_EQ(request->GetAddressResults().size(), 1u);
  EXPECT_TRUE(request->GetDnsAliasResults().contains("alias.test"));
  EXPECT_EQ(request->GetAddressResults()[0].ToString(), "[fd00::1]:8443");
  ASSERT_EQ(request->GetEndpointResults().size(), 1u);
  EXPECT_EQ(spy->created, 0);
}

TEST_F(VPNNetworkStateTest, CompletedServiceRequestDropsRetiredTunnelNames) {
  class Delegate final
      : public net::HostResolver::ServiceEndpointRequest::Delegate {
   public:
    void OnServiceEndpointsUpdated() override {}
    void OnServiceEndpointRequestFinished(int result) override {
      completion.SetValue(result);
    }
    base::test::TestFuture<int> completion;
  } delegate;
  HostResolver resolver(state_, std::make_unique<DirectResolver>());
  auto request = resolver.CreateServiceEndpointRequest(
      net::HostResolver::Host(net::HostPortPair("inside.invalid", 443)),
      net::NetworkAnonymizationKey(), 101, net::NetLogWithSource(), {});
  ASSERT_EQ(request->Start(&delegate), net::ERR_IO_PENDING);
  environment_.RunUntilIdle();
  ASSERT_TRUE(dns_callback_);
  std::move(dns_callback_)
      .Run(net::OK, {IP()}, {"inside.invalid", "alias.test"});
  ASSERT_EQ(delegate.completion.Get(), net::OK);
  ASSERT_FALSE(request->GetEndpointResults().empty());
  ASSERT_TRUE(request->GetDnsAliasResults().contains("alias.test"));
  ASSERT_TRUE(Update(2, 102));
  EXPECT_EQ(request->GetResolveErrorInfo().error, net::ERR_NETWORK_CHANGED);
  EXPECT_TRUE(request->GetEndpointResults().empty());
  EXPECT_TRUE(request->GetDnsAliasResults().empty());
}

TEST_F(VPNNetworkStateTest,
       BrokerCapabilitiesCannotInstallAfterTheirLeaseRetires) {
  SocketFactory factory(state_);
  auto socket = factory.CreateTransportClientSocket(
      net::AddressList(net::IPEndPoint(IP("192.0.2.1"), 443)), 101, nullptr,
      nullptr, net::NetLog::Get(), net::NetLogSource());
  base::test::TestFuture<int> result;
  ASSERT_EQ(socket->Connect(result.GetCallback()), net::ERR_IO_PENDING);
  environment_.RunUntilIdle();
  ASSERT_TRUE(open_callback_);
  ASSERT_TRUE(Update(2, 102));
  EXPECT_EQ(result.Get(), net::ERR_NETWORK_CHANGED);
  int pair[2];
  ASSERT_EQ(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  base::ScopedFD peer(pair[1]);
  std::move(open_callback_)
      .Run(base::File(pair[0]), mojo::PendingRemote<mojom::NetworkFlow>());
  environment_.RunUntilIdle();
  char byte;
  EXPECT_EQ(recv(peer.get(), &byte, 1, 0), 0);
  EXPECT_FALSE(socket->IsConnected());
}
}  // namespace
}  // namespace aven
