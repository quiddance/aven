#ifndef AVEN_EMBEDDER_AVEN_HOST_RESOLVER_H_
#define AVEN_EMBEDDER_AVEN_HOST_RESOLVER_H_

#include "aven_embedder/aven_network_state.h"
#include "net/dns/host_resolver.h"

namespace aven {
class HostResolver final : public net::HostResolver {
 public:
  HostResolver(scoped_refptr<NetworkState> state,
               std::unique_ptr<net::HostResolver> direct);
  ~HostResolver() override;
  void OnShutdown() override;
  std::unique_ptr<ResolveHostRequest> CreateRequest(
      url::SchemeHostPort host,
      net::NetworkAnonymizationKey key,
      net::handles::NetworkHandle network,
      net::NetLogWithSource log,
      std::optional<ResolveHostParameters> parameters) override;
  std::unique_ptr<ResolveHostRequest> CreateRequest(
      const net::HostPortPair& host,
      const net::NetworkAnonymizationKey& key,
      net::handles::NetworkHandle network,
      const net::NetLogWithSource& log,
      const std::optional<ResolveHostParameters>& parameters) override;
  std::unique_ptr<ServiceEndpointRequest> CreateServiceEndpointRequest(
      Host host,
      net::NetworkAnonymizationKey key,
      net::handles::NetworkHandle network,
      net::NetLogWithSource log,
      ResolveHostParameters parameters) override;
  std::unique_ptr<ProbeRequest> CreateDohProbeRequest() override;
  std::unique_ptr<MdnsListener> CreateMdnsListener(
      const net::HostPortPair& host,
      net::DnsQueryType type) override;
  net::HostCache* GetHostCache() override;
  base::DictValue GetDnsConfigAsValue() const override;
  void SetRequestContext(net::URLRequestContext* context) override;
  bool IsHappyEyeballsV3Enabled() const override;

 private:
  const scoped_refptr<NetworkState> state_;
  std::unique_ptr<net::HostResolver> direct_;
  bool shutting_down_ = false;
};

class ResolverFactory final : public net::HostResolver::Factory {
 public:
  ResolverFactory(scoped_refptr<NetworkState> state,
                  net::HostResolver::Factory* direct);
  ~ResolverFactory() override;
  std::unique_ptr<net::HostResolver> CreateResolver(
      net::HostResolverManager* manager,
      std::string_view rules,
      bool cache,
      bool stale) override;
  std::unique_ptr<net::HostResolver> CreateStandaloneResolver(
      net::NetLog* log,
      const net::HostResolver::ManagerOptions& options,
      std::string_view rules,
      bool cache,
      bool stale) override;

 private:
  const scoped_refptr<NetworkState> state_;
  net::HostResolver::Factory fallback_;
  const raw_ptr<net::HostResolver::Factory> direct_;
};
}  // namespace aven
#endif
