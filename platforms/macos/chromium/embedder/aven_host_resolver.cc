#include "aven_embedder/aven_host_resolver.h"

#include "base/containers/flat_set.h"
#include "base/functional/bind.h"
#include "net/base/host_port_pair.h"
#include "net/base/network_anonymization_key.h"
#include "url/scheme_host_port.h"
#include "net/base/net_errors.h"
#include "net/dns/public/host_resolver_results.h"

namespace aven {
namespace {
using ResolveRequest = net::HostResolver::ResolveHostRequest;

class Request final : public ResolveRequest {
 public:
  Request(scoped_refptr<NetworkState> state,
          int64_t lease,
          net::HostPortPair host,
          net::DnsQueryType type,
          std::unique_ptr<ResolveRequest> direct)
      : state_(std::move(state)),
        lease_(lease),
        host_(std::move(host)),
        type_(type),
        direct_(std::move(direct)) {}
  ~Request() override = default;
  int Start(net::CompletionOnceCallback callback) override {
    auto mode = state_->Mode(lease_);
    if (mode == mojom::NetworkMode::kBlocked ||
        (mode == mojom::NetworkMode::kDirect && !direct_))
      return net::ERR_NETWORK_CHANGED;
    callback_ = std::move(callback);
    subscription_ = state_->Observe(
        lease_, base::BindRepeating(&Request::Retire, weak_.GetWeakPtr()));
    if (direct_) {
      int result = direct_->Start(
          base::BindOnce(&Request::Completed, weak_.GetWeakPtr()));
      if (result != net::ERR_IO_PENDING) {
        callback_.Reset();
        error_ = result;
      }
      return result;
    }
    if (type_ != net::DnsQueryType::UNSPECIFIED &&
        type_ != net::DnsQueryType::A && type_ != net::DnsQueryType::AAAA &&
        type_ != net::DnsQueryType::HTTPS) {
      callback_.Reset();
      return net::ERR_NAME_NOT_RESOLVED;
    }
    net::IPAddress literal;
    if (literal.AssignFromIPLiteral(host_.host())) {
      Fill({literal});
      callback_.Reset();
      return error_;
    }
    // shortcut: no tunnel DNS cache without upstream TTLs; add one only with
    // authoritative TTL support if repeated VPN lookups become a bottleneck.
    state_->Resolve(lease_, host_.host(),
                    base::BindOnce(&Request::Resolved, weak_.GetWeakPtr()));
    return net::ERR_IO_PENDING;
  }
  const net::AddressList& GetAddressResults() const override {
    return direct_ ? direct_->GetAddressResults() : addresses_;
  }
  base::span<const net::HostResolverEndpointResult> GetEndpointResults()
      const override {
    return direct_ ? direct_->GetEndpointResults() : endpoints_;
  }
  base::span<const std::string> GetTextResults() const override {
    return direct_ ? direct_->GetTextResults()
                   : base::span<const std::string>();
  }
  base::span<const net::HostPortPair> GetHostnameResults() const override {
    return direct_ ? direct_->GetHostnameResults()
                   : base::span<const net::HostPortPair>();
  }
  const base::flat_set<std::string>& GetDnsAliasResults() const override {
    return direct_ ? direct_->GetDnsAliasResults() : aliases_;
  }
  net::ResolveErrorInfo GetResolveErrorInfo() const override {
    return direct_ ? direct_->GetResolveErrorInfo()
                   : net::ResolveErrorInfo(error_);
  }
  const std::optional<net::HostCache::EntryStaleness>& GetStaleInfo()
      const override {
    return direct_ ? direct_->GetStaleInfo() : stale_;
  }
  void ChangeRequestPriority(net::RequestPriority priority) override {
    if (direct_)
      direct_->ChangeRequestPriority(priority);
  }
  std::optional<net::ResolutionDetails> GetResolutionDetails() const override {
    return direct_ ? direct_->GetResolutionDetails() : std::nullopt;
  }

 private:
  void Fill(const std::vector<net::IPAddress>& ips) {
    std::vector<net::IPEndPoint> endpoints;
    for (const auto& ip : ips) {
      if ((type_ == net::DnsQueryType::A && !ip.IsIPv4()) ||
          (type_ == net::DnsQueryType::AAAA && !ip.IsIPv6()))
        continue;
      endpoints.emplace_back(ip, host_.port());
    }
    addresses_ = net::AddressList(std::move(endpoints));
    error_ = addresses_.empty() ? net::ERR_NAME_NOT_RESOLVED : net::OK;
    if (error_ == net::OK) {
      net::HostResolverEndpointResult endpoint;
      endpoint.ip_endpoints.assign(addresses_.begin(), addresses_.end());
      endpoints_.push_back(std::move(endpoint));
    }
  }
  void Resolved(int result,
                const std::vector<net::IPAddress>& ips,
                const std::vector<std::string>& aliases) {
    if (result == net::OK) {
      Fill(ips);
      if (error_ == net::OK && aliases.size() <= 8 && !aliases.empty() &&
          aliases.front() == host_.host()) {
        aliases_.insert(aliases.begin(), aliases.end());
      }
    } else {
      error_ = result;
    }
    Completed(error_);
  }
  void Completed(int result) {
    error_ = result;
    if (callback_)
      std::move(callback_).Run(result);
  }
  void Retire() {
    weak_.InvalidateWeakPtrs();
    direct_.reset();
    addresses_ = net::AddressList();
    endpoints_.clear();
    aliases_.clear();
    Completed(net::ERR_NETWORK_CHANGED);
  }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  const net::HostPortPair host_;
  const net::DnsQueryType type_;
  std::unique_ptr<ResolveRequest> direct_;
  net::AddressList addresses_;
  std::vector<net::HostResolverEndpointResult> endpoints_;
  base::flat_set<std::string> aliases_;
  std::optional<net::HostCache::EntryStaleness> stale_;
  int error_ = net::ERR_NAME_NOT_RESOLVED;
  net::CompletionOnceCallback callback_;
  base::CallbackListSubscription subscription_;
  base::WeakPtrFactory<Request> weak_{this};
};

class ServiceRequest final
    : public net::HostResolver::ServiceEndpointRequest,
      public net::HostResolver::ServiceEndpointRequest::Delegate {
 public:
  ServiceRequest(
      scoped_refptr<NetworkState> state,
      int64_t lease,
      std::unique_ptr<net::HostResolver::ServiceEndpointRequest> direct,
      std::unique_ptr<ResolveRequest> tunnel)
      : state_(std::move(state)),
        lease_(lease),
        direct_(std::move(direct)),
        tunnel_(std::move(tunnel)) {}
  ~ServiceRequest() override = default;
  int Start(Delegate* delegate) override {
    if (state_->Mode(lease_) == mojom::NetworkMode::kBlocked)
      return net::ERR_NETWORK_CHANGED;
    delegate_ = delegate;
    subscription_ = state_->Observe(
        lease_,
        base::BindRepeating(&ServiceRequest::Retire, weak_.GetWeakPtr()));
    int result = direct_ ? direct_->Start(this)
                         : tunnel_->Start(base::BindOnce(
                               &ServiceRequest::Resolved, weak_.GetWeakPtr()));
    if (result != net::ERR_IO_PENDING) {
      delegate_ = nullptr;
      if (!direct_)
        Fill(result);
    }
    return result;
  }
  base::span<const net::ServiceEndpoint> GetEndpointResults() override {
    return direct_ ? direct_->GetEndpointResults() : endpoints_;
  }
  const base::flat_set<std::string>& GetDnsAliasResults() override {
    return direct_ ? direct_->GetDnsAliasResults() : aliases_;
  }
  bool EndpointsCryptoReady() override {
    return direct_ ? direct_->EndpointsCryptoReady() : finished_;
  }
  net::ResolveErrorInfo GetResolveErrorInfo() override {
    return direct_ ? direct_->GetResolveErrorInfo()
                   : net::ResolveErrorInfo(error_);
  }
  const net::HostCache::EntryStaleness* GetStaleInfo() const override {
    return direct_ ? direct_->GetStaleInfo() : nullptr;
  }
  bool IsStaleWhileRefreshing() const override {
    return direct_ && direct_->IsStaleWhileRefreshing();
  }
  void ChangeRequestPriority(net::RequestPriority priority) override {
    if (direct_)
      direct_->ChangeRequestPriority(priority);
    else if (tunnel_)
      tunnel_->ChangeRequestPriority(priority);
  }
  std::optional<net::ResolutionDetails> GetResolutionDetails() const override {
    return direct_ ? direct_->GetResolutionDetails() : std::nullopt;
  }
  void OnServiceEndpointsUpdated() override {
    if (delegate_)
      delegate_->OnServiceEndpointsUpdated();
  }
  void OnServiceEndpointRequestFinished(int result) override {
    finished_ = true;
    auto* delegate = delegate_.get();
    delegate_ = nullptr;
    if (delegate)
      delegate->OnServiceEndpointRequestFinished(result);
  }

 private:
  void Fill(int result) {
    finished_ = true;
    error_ = result;
    if (result != net::OK)
      return;
    net::ServiceEndpoint endpoint;
    for (const auto& ip : tunnel_->GetAddressResults()) {
      (ip.address().IsIPv4() ? endpoint.ipv4_endpoints
                             : endpoint.ipv6_endpoints)
          .push_back(ip);
    }
    endpoints_.push_back(std::move(endpoint));
    aliases_ = tunnel_->GetDnsAliasResults();
  }
  void Resolved(int result) {
    Fill(result);
    OnServiceEndpointRequestFinished(result);
  }
  void Retire() {
    weak_.InvalidateWeakPtrs();
    direct_.reset();
    tunnel_.reset();
    endpoints_.clear();
    aliases_.clear();
    error_ = net::ERR_NETWORK_CHANGED;
    OnServiceEndpointRequestFinished(error_);
  }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  std::unique_ptr<net::HostResolver::ServiceEndpointRequest> direct_;
  std::unique_ptr<ResolveRequest> tunnel_;
  std::vector<net::ServiceEndpoint> endpoints_;
  base::flat_set<std::string> aliases_;
  int error_ = net::ERR_NAME_NOT_RESOLVED;
  bool finished_ = false;
  raw_ptr<Delegate> delegate_ = nullptr;
  base::CallbackListSubscription subscription_;
  base::WeakPtrFactory<ServiceRequest> weak_{this};
};

class Probe final : public net::HostResolver::ProbeRequest {
 public:
  Probe(scoped_refptr<NetworkState> state,
        int64_t lease,
        std::unique_ptr<net::HostResolver::ProbeRequest> direct)
      : state_(std::move(state)), lease_(lease), direct_(std::move(direct)) {}
  ~Probe() override = default;
  int Start() override {
    if (!direct_ || state_->Mode(lease_) != mojom::NetworkMode::kDirect)
      return net::ERR_NETWORK_CHANGED;
    subscription_ = state_->Observe(
        lease_, base::BindRepeating(&Probe::Retire, base::Unretained(this)));
    return direct_->Start();
  }

 private:
  void Retire() { direct_.reset(); }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  std::unique_ptr<net::HostResolver::ProbeRequest> direct_;
  base::CallbackListSubscription subscription_;
};
class Listener final : public net::HostResolver::MdnsListener {
 public:
  Listener(scoped_refptr<NetworkState> state,
           int64_t lease,
           std::unique_ptr<net::HostResolver::MdnsListener> direct)
      : state_(std::move(state)), lease_(lease), direct_(std::move(direct)) {}
  ~Listener() override = default;
  int Start(Delegate* delegate) override {
    if (!direct_ || state_->Mode(lease_) != mojom::NetworkMode::kDirect)
      return net::ERR_NOT_IMPLEMENTED;
    subscription_ = state_->Observe(
        lease_, base::BindRepeating(&Listener::Retire, base::Unretained(this)));
    return direct_->Start(delegate);
  }

 private:
  void Retire() { direct_.reset(); }
  const scoped_refptr<NetworkState> state_;
  const int64_t lease_;
  std::unique_ptr<net::HostResolver::MdnsListener> direct_;
  base::CallbackListSubscription subscription_;
};
}  // namespace

HostResolver::HostResolver(scoped_refptr<NetworkState> state,
                           std::unique_ptr<net::HostResolver> direct)
    : state_(std::move(state)), direct_(std::move(direct)) {}
HostResolver::~HostResolver() {
  OnShutdown();
}
void HostResolver::OnShutdown() {
  if (shutting_down_)
    return;
  shutting_down_ = true;
  state_->Close();
  direct_->OnShutdown();
}
std::unique_ptr<net::HostResolver::ResolveHostRequest>
HostResolver::CreateRequest(url::SchemeHostPort host,
                            net::NetworkAnonymizationKey key,
                            net::handles::NetworkHandle network,
                            net::NetLogWithSource log,
                            std::optional<ResolveHostParameters> parameters) {
  auto lease = network == net::handles::kInvalidNetworkHandle
                   ? state_->DefaultTarget()
                   : network;
  auto direct =
      state_->Mode(lease) == mojom::NetworkMode::kDirect
          ? direct_->CreateRequest(
                host, key, net::handles::kInvalidNetworkHandle, log, parameters)
          : nullptr;
  return std::make_unique<Request>(
      state_, lease, net::HostPortPair(host.host(), host.port()),
      parameters.value_or(ResolveHostParameters()).dns_query_type,
      std::move(direct));
}
std::unique_ptr<net::HostResolver::ResolveHostRequest>
HostResolver::CreateRequest(
    const net::HostPortPair& host,
    const net::NetworkAnonymizationKey& key,
    net::handles::NetworkHandle network,
    const net::NetLogWithSource& log,
    const std::optional<ResolveHostParameters>& parameters) {
  auto lease = network == net::handles::kInvalidNetworkHandle
                   ? state_->DefaultTarget()
                   : network;
  auto direct =
      state_->Mode(lease) == mojom::NetworkMode::kDirect
          ? direct_->CreateRequest(
                host, key, net::handles::kInvalidNetworkHandle, log, parameters)
          : nullptr;
  return std::make_unique<Request>(
      state_, lease, host,
      parameters.value_or(ResolveHostParameters()).dns_query_type,
      std::move(direct));
}
std::unique_ptr<net::HostResolver::ServiceEndpointRequest>
HostResolver::CreateServiceEndpointRequest(Host host,
                                           net::NetworkAnonymizationKey key,
                                           net::handles::NetworkHandle network,
                                           net::NetLogWithSource log,
                                           ResolveHostParameters parameters) {
  auto lease = network == net::handles::kInvalidNetworkHandle
                   ? state_->DefaultTarget()
                   : network;
  auto direct =
      state_->Mode(lease) == mojom::NetworkMode::kDirect
          ? direct_->CreateServiceEndpointRequest(
                host, key, net::handles::kInvalidNetworkHandle, log, parameters)
          : nullptr;
  std::unique_ptr<ResolveHostRequest> tunnel;
  if (!direct)
    tunnel = CreateRequest(
        net::HostPortPair(std::string(host.GetHostnameWithoutBrackets()),
                          host.GetPort()),
        key, lease, log, parameters);
  return std::make_unique<ServiceRequest>(state_, lease, std::move(direct),
                                          std::move(tunnel));
}
std::unique_ptr<net::HostResolver::ProbeRequest>
HostResolver::CreateDohProbeRequest() {
  auto lease = state_->DefaultTarget();
  return std::make_unique<Probe>(
      state_, lease,
      state_->Mode(lease) == mojom::NetworkMode::kDirect
          ? direct_->CreateDohProbeRequest()
          : nullptr);
}
std::unique_ptr<net::HostResolver::MdnsListener>
HostResolver::CreateMdnsListener(const net::HostPortPair& host,
                                 net::DnsQueryType type) {
  auto lease = state_->DefaultTarget();
  return std::make_unique<Listener>(
      state_, lease,
      state_->Mode(lease) == mojom::NetworkMode::kDirect
          ? direct_->CreateMdnsListener(host, type)
          : nullptr);
}
net::HostCache* HostResolver::GetHostCache() {
  return direct_->GetHostCache();
}
base::DictValue HostResolver::GetDnsConfigAsValue() const {
  return direct_->GetDnsConfigAsValue();
}
void HostResolver::SetRequestContext(net::URLRequestContext* context) {
  direct_->SetRequestContext(context);
}
bool HostResolver::IsHappyEyeballsV3Enabled() const {
  return direct_->IsHappyEyeballsV3Enabled();
}

ResolverFactory::ResolverFactory(scoped_refptr<NetworkState> state,
                                 net::HostResolver::Factory* direct)
    : state_(std::move(state)), direct_(direct ? direct : &fallback_) {}
ResolverFactory::~ResolverFactory() = default;
std::unique_ptr<net::HostResolver> ResolverFactory::CreateResolver(
    net::HostResolverManager* manager,
    std::string_view rules,
    bool cache,
    bool stale) {
  return std::make_unique<HostResolver>(
      state_, direct_->CreateResolver(manager, rules, cache, stale));
}
std::unique_ptr<net::HostResolver> ResolverFactory::CreateStandaloneResolver(
    net::NetLog* log,
    const net::HostResolver::ManagerOptions& options,
    std::string_view rules,
    bool cache,
    bool stale) {
  return std::make_unique<HostResolver>(
      state_,
      direct_->CreateStandaloneResolver(log, options, rules, cache, stale));
}
}  // namespace aven
