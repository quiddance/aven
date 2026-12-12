#ifndef AVEN_EMBEDDER_AVEN_NETWORK_STATE_H_
#define AVEN_EMBEDDER_AVEN_NETWORK_STATE_H_

#include <map>
#include <memory>
#include <set>

#include "aven_embedder/aven_vpn.mojom.h"
#include "aven_embedder/aven_vpn_stream_socket.h"
#include "base/callback_list.h"
#include "base/memory/ref_counted.h"
#include "base/memory/weak_ptr.h"
#include "mojo/public/cpp/bindings/remote.h"
#include "net/base/network_handle.h"

namespace aven {

// A NetworkContext owns one state. IDs are trusted browser capabilities, never
// selected-tab state; a retired lease is never usable by a replacement route.
class NetworkState : public base::RefCounted<NetworkState> {
 public:
  explicit NetworkState(mojo::PendingRemote<mojom::NetworkBroker> broker,
                        int64_t background_owner);
  bool Update(uint64_t revision, std::vector<mojom::NetworkRoutePtr> routes);
  int64_t Target(int64_t owner) const;
  mojom::NetworkMode Mode(int64_t lease) const;
  std::vector<net::IPAddress> Addresses(int64_t lease) const;
  int64_t DefaultTarget() const;
  uint64_t RetirementCount() const;
  base::CallbackListSubscription Observe(int64_t lease,
                                         base::RepeatingClosure retire);
  void Open(int64_t lease,
            mojom::FlowOperation operation,
            const net::IPEndPoint& endpoint,
            base::OnceCallback<void(VPNFlowHandle)> callback);
  void Resolve(int64_t lease,
               const std::string& host,
               mojom::NetworkBroker::ResolveCallback callback);
  void Close();
  base::WeakPtr<NetworkState> GetWeakPtr();

 private:
  friend class base::RefCounted<NetworkState>;
  ~NetworkState();
  void Retire(int64_t lease);
  const int64_t background_owner_;
  uint64_t revision_ = 0;
  bool initialized_ = false;
  uint64_t retirement_count_ = 0;
  bool closed_ = false;
  std::map<int64_t, mojom::NetworkRoutePtr> owners_;
  std::set<int64_t> retired_;
  std::map<int64_t, std::unique_ptr<base::RepeatingClosureList>> observers_;
  mojo::Remote<mojom::NetworkBroker> broker_;
  SEQUENCE_CHECKER(sequence_);
  base::WeakPtrFactory<NetworkState> weak_{this};
};

}  // namespace aven
#endif
