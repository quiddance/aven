#include "aven_embedder/aven_network_state.h"

#include <limits>

#include "base/files/file.h"
#include "base/task/sequenced_task_runner.h"
#include "mojo/public/cpp/bindings/callback_helpers.h"
#include "net/base/net_errors.h"

namespace aven {
namespace {
constexpr int64_t kBlocked = std::numeric_limits<int64_t>::max();
}

NetworkState::NetworkState(mojo::PendingRemote<mojom::NetworkBroker> broker,
                           int64_t background_owner)
    : background_owner_(background_owner), broker_(std::move(broker)) {
  if (broker_.is_bound())
    broker_.set_disconnect_handler(
        base::BindOnce(&NetworkState::Close, weak_.GetWeakPtr()));
}
NetworkState::~NetworkState() = default;

bool NetworkState::Update(uint64_t revision,
                          std::vector<mojom::NetworkRoutePtr> routes) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  scoped_refptr<NetworkState> alive(this);
  if (closed_ || (initialized_ && revision < revision_))
    return false;
  const bool same_revision = initialized_ && revision == revision_;
  std::map<int64_t, mojom::NetworkRoutePtr> next;
  std::set<int64_t> leases;
  for (auto& route : routes) {
    if (!route || route->owner <= 0 || route->lease <= 0 ||
        route->lease == kBlocked || retired_.contains(route->lease) ||
        !leases.insert(route->lease).second || next.contains(route->owner) ||
        route->addresses.size() > 16 ||
        (route->mode == mojom::NetworkMode::kTunnel &&
         route->addresses.empty())) {
      if (!same_revision)
        Close();
      return false;
    }
    for (const auto& ip : route->addresses) {
      if (ip.empty() || ip.IsZero() || ip.IsMulticast() ||
          ip.IsIPv4MappedIPv6()) {
        if (!same_revision)
          Close();
        return false;
      }
    }
    next.emplace(route->owner, std::move(route));
  }
  if (same_revision) {
    bool identical = next.size() == owners_.size();
    for (const auto& [owner, route] : next) {
      auto current = owners_.find(owner);
      if (current == owners_.end() || current->second->lease != route->lease ||
          current->second->mode != route->mode ||
          current->second->addresses != route->addresses) {
        identical = false;
        break;
      }
    }
    return identical;
  }
  std::vector<int64_t> retiring;
  for (const auto& [owner, route] : owners_) {
    auto replacement = next.find(owner);
    if (replacement != next.end() &&
        replacement->second->lease == route->lease) {
      if (replacement->second->mode != route->mode ||
          replacement->second->addresses != route->addresses) {
        Close();
        return false;
      }
    } else {
      if (leases.contains(route->lease)) {
        Close();
        return false;
      }
      retiring.push_back(route->lease);
    }
  }
  // Revoke changed owners before callbacks, without disrupting unchanged ones.
  std::erase_if(owners_, [&](const auto& entry) {
    auto replacement = next.find(entry.first);
    return replacement == next.end() ||
           replacement->second->lease != entry.second->lease;
  });
  revision_ = revision;
  initialized_ = true;
  retired_.insert(retiring.begin(), retiring.end());
  for (int64_t lease : retiring)
    Retire(lease);
  if (closed_ || revision_ != revision)
    return false;
  owners_ = std::move(next);
  return true;
}

int64_t NetworkState::Target(int64_t owner) const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  auto route = owners_.find(owner == 0 ? background_owner_ : owner);
  return closed_ || route == owners_.end() ? kBlocked : route->second->lease;
}
uint64_t NetworkState::RetirementCount() const {
  return retirement_count_;
}
int64_t NetworkState::DefaultTarget() const {
  return Target(0);
}
mojom::NetworkMode NetworkState::Mode(int64_t lease) const {
  if (closed_)
    return mojom::NetworkMode::kBlocked;
  if (lease == net::handles::kInvalidNetworkHandle)
    lease = DefaultTarget();
  for (const auto& [owner, route] : owners_) {
    if (route->lease == lease)
      return route->mode;
  }
  return mojom::NetworkMode::kBlocked;
}
std::vector<net::IPAddress> NetworkState::Addresses(int64_t lease) const {
  for (const auto& [owner, route] : owners_) {
    if (route->lease == lease)
      return route->addresses;
  }
  return {};
}
base::CallbackListSubscription NetworkState::Observe(
    int64_t lease,
    base::RepeatingClosure retire) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (Mode(lease) == mojom::NetworkMode::kBlocked) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
                                                             std::move(retire));
    return {};
  }
  auto& list = observers_[lease];
  if (!list)
    list = std::make_unique<base::RepeatingClosureList>();
  return list->Add(std::move(retire));
}
void NetworkState::Retire(int64_t lease) {
  ++retirement_count_;
  retired_.insert(lease);
  auto found = observers_.find(lease);
  if (found == observers_.end())
    return;
  auto list = std::move(found->second);
  observers_.erase(found);
  list->Notify();
}
void NetworkState::Close() {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (closed_)
    return;
  scoped_refptr<NetworkState> alive(this);
  closed_ = true;
  owners_.clear();
  while (!observers_.empty())
    Retire(observers_.begin()->first);
  broker_.reset();
}
void NetworkState::Open(int64_t lease,
                        mojom::FlowOperation operation,
                        const net::IPEndPoint& endpoint,
                        base::OnceCallback<void(VPNFlowHandle)> callback) {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_);
  if (Mode(lease) != mojom::NetworkMode::kTunnel || !broker_.is_bound()) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(callback), VPNFlowHandle()));
    return;
  }
  broker_->OpenFlow(
      lease, operation, endpoint.ToString(),
      mojo::WrapCallbackWithDefaultInvokeIfNotRun(
          base::BindOnce(
              [](base::WeakPtr<NetworkState> state, int64_t lease,
                 base::OnceCallback<void(VPNFlowHandle)> callback,
                 base::File file,
                 mojo::PendingRemote<mojom::NetworkFlow> lifetime) {
                VPNFlowHandle handle;
                if (state &&
                    state->Mode(lease) == mojom::NetworkMode::kTunnel &&
                    file.IsValid())
                  handle.descriptor.reset(file.TakePlatformFile());
                if (handle.descriptor.is_valid())
                  handle.lifetime = std::move(lifetime);
                std::move(callback).Run(std::move(handle));
              },
              weak_.GetWeakPtr(), lease, std::move(callback)),
          base::File(), mojo::PendingRemote<mojom::NetworkFlow>()));
}
void NetworkState::Resolve(int64_t lease,
                           const std::string& host,
                           mojom::NetworkBroker::ResolveCallback callback) {
  if (Mode(lease) != mojom::NetworkMode::kTunnel || !broker_.is_bound()) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(callback), net::ERR_NETWORK_CHANGED,
                                  std::vector<net::IPAddress>(),
                                  std::vector<std::string>()));
    return;
  }
  broker_->Resolve(
      lease, host,
      mojo::WrapCallbackWithDefaultInvokeIfNotRun(
          base::BindOnce(
              [](base::WeakPtr<NetworkState> state, int64_t lease,
                 mojom::NetworkBroker::ResolveCallback callback, int32_t result,
                 const std::vector<net::IPAddress>& addresses,
                 const std::vector<std::string>& aliases) {
                if (!state ||
                    state->Mode(lease) != mojom::NetworkMode::kTunnel) {
                  std::move(callback).Run(net::ERR_NETWORK_CHANGED, {}, {});
                  return;
                }
                if (addresses.size() > 256) {
                  std::move(callback).Run(net::ERR_NAME_NOT_RESOLVED, {}, {});
                  return;
                }
                for (const auto& ip : addresses) {
                  if (ip.empty() || ip.IsZero() || ip.IsMulticast() ||
                      ip.IsIPv4MappedIPv6()) {
                    std::move(callback).Run(net::ERR_NAME_NOT_RESOLVED, {}, {});
                    return;
                  }
                }
                std::move(callback).Run(result, addresses, aliases);
              },
              weak_.GetWeakPtr(), lease, std::move(callback)),
          net::ERR_NETWORK_CHANGED, std::vector<net::IPAddress>(),
          std::vector<std::string>()));
}
base::WeakPtr<NetworkState> NetworkState::GetWeakPtr() {
  return weak_.GetWeakPtr();
}

}  // namespace aven
