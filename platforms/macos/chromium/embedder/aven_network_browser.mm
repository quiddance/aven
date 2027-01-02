#include "aven_embedder/aven_network_browser.h"

#include <sys/socket.h>
#include <fcntl.h>
#include <unistd.h>
#include <map>
#include <set>

#include "aven_embedder/aven_content_blocking.h"
#include "aven_embedder/aven_vpn.mojom.h"
#include "base/barrier_closure.h"
#include "base/files/file.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "mojo/public/cpp/bindings/callback_helpers.h"
#include "base/rand_util.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "base/supports_user_data.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/storage_partition.h"
#include "content/public/browser/web_contents.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "mojo/public/cpp/bindings/self_owned_receiver.h"
#include "net/base/ip_address.h"
#include "net/base/net_errors.h"
#include "services/network/public/mojom/network_context.mojom.h"

namespace {
struct ProfileTokens {
  base::WeakPtr<Profile> profile;
  int64_t background;
  std::map<std::string, int64_t> owners;
  struct Route {
    NSDictionary* specification;
    int64_t lease;
  };
  std::map<int64_t, Route> routes;
  struct Page {
    std::string space;
    base::WeakPtr<content::WebContents> contents;
  };
  std::map<int64_t, Page> pages;
  std::map<int64_t, NSDictionary*> active_leases;
  __weak AVSpaceNetworks* private_controller;
};
base::NoDestructor<std::map<Profile*, ProfileTokens>> profile_token_storage;
auto& profile_tokens = *profile_token_storage;
base::NoDestructor<std::set<int64_t>> allocated_token_storage;
auto& allocated_tokens = *allocated_token_storage;
__weak AVSpaceNetworks* regular_controller;

int64_t NewToken() {
  int64_t token;
  do {
    token = static_cast<int64_t>(base::RandUint64() & 0x7ffffffffffffffeULL);
  } while (token == 0 || !allocated_tokens.insert(token).second);
  return token;
}
ProfileTokens& Tokens(Profile* profile) {
  auto found = profile_tokens.find(profile);
  if (found != profile_tokens.end() && !found->second.profile)
    profile_tokens.erase(found);
  auto [slot, fresh] = profile_tokens.try_emplace(profile);
  if (fresh) {
    slot->second.profile = profile->GetWeakPtr();
    slot->second.background = NewToken();
  }
  return slot->second;
}
NSString* ProfileID(Profile* profile) {
  std::string name =
      profile->GetOriginalProfile()->GetPath().BaseName().AsUTF8Unsafe();
  if (!name.starts_with("Profile "))
    return nil;
  NSUUID* uuid = [[NSUUID alloc]
      initWithUUIDString:base::SysUTF8ToNSString(name.substr(8))];
  return uuid.UUIDString;
}
AVSpaceNetworks* Controller(Profile* profile) {
  return profile->IsOffTheRecord() ? Tokens(profile).private_controller
                                   : regular_controller;
}
const int kSpaceKey = 0;
struct SpaceOwner : base::SupportsUserData::Data {
  explicit SpaceOwner(int64_t value) : owner(value) {}
  int64_t owner;
};
class FlowAnchor final : public aven::mojom::NetworkFlow {
 public:
  FlowAnchor(int64_t lease,
             base::ScopedFD descriptor,
             mojo::PendingReceiver<aven::mojom::NetworkFlow> receiver,
             base::OnceClosure closed)
      : lease(lease),
        descriptor_(std::move(descriptor)),
        receiver_(this, std::move(receiver)) {
    receiver_.set_disconnect_handler(std::move(closed));
  }
  ~FlowAnchor() override {
    if (descriptor_.is_valid())
      shutdown(descriptor_.get(), SHUT_RDWR);
  }
  const int64_t lease;

 private:
  base::ScopedFD descriptor_;
  mojo::Receiver<aven::mojom::NetworkFlow> receiver_;
};
struct BrowserState {
  NSDictionary* snapshot = nil;
  uint64_t revision = 0;
  std::map<uint64_t, std::unique_ptr<FlowAnchor>> flows;
  uint64_t next_flow = 0;
  size_t pending = 0;
};
}  // namespace

@interface AVSpaceNetworks () {
 @public
  std::unique_ptr<BrowserState> _state;
}
- (NSArray<NSDictionary*>*)specifications:(Profile*)profile;
- (std::vector<aven::mojom::NetworkRoutePtr>)routes:(Profile*)profile;
- (void)push:(void (^)(BOOL, NSString*))completion;
- (NSDictionary*)routeForLease:(int64_t)lease profile:(Profile*)profile;
@end

namespace {
class Broker final : public aven::mojom::NetworkBroker {
 public:
  explicit Broker(Profile* profile) : profile_(profile->GetWeakPtr()) {}
  void OpenFlow(int64_t lease,
                aven::mojom::FlowOperation operation,
                const std::string& endpoint,
                OpenFlowCallback callback) override {
    Profile* profile = profile_.get();
    AVSpaceNetworks* controller = profile ? Controller(profile) : nil;
    NSDictionary* route = [controller routeForLease:lease profile:profile];
    id<AVEngineEvents> events = controller.events ? controller.events() : nil;
    if (!route || ![route[@"mode"] isEqual:@"vpn"] ||
        ![events
            respondsToSelector:@selector(openNetworkFlowForSpace:generation:
                                         operation:endpoint:completion:)] ||
        controller->_state->flows.size() + controller->_state->pending >=
            1024) {
      std::move(callback).Run(base::File(), {});
      return;
    }
    ++controller->_state->pending;
    auto reply = std::make_shared<OpenFlowCallback>(std::move(callback));
    auto weak = weak_.GetWeakPtr();
    __weak AVSpaceNetworks* owner = controller;
    [events
        openNetworkFlowForSpace:route[@"carrier"]
                     generation:[route[@"generation"] unsignedLongLongValue]
                      operation:operation == aven::mojom::FlowOperation::kTCP
                                    ? @"tcp"
                                    : @"udp"
                       endpoint:base::SysUTF8ToNSString(endpoint)
                     completion:^(NSFileHandle* file) {
                       AVSpaceNetworks* current = owner;
                       if (current)
                         --current->_state->pending;
                       Profile* latestProfile =
                           weak ? weak->profile_.get() : nullptr;
                       NSDictionary* latest =
                           latestProfile ? [current routeForLease:lease
                                                          profile:latestProfile]
                                         : nil;
                       if (!latest || ![latest isEqual:route] || !file) {
                         if (*reply)
                           std::move(*reply).Run(base::File(), {});
                         return;
                       }
                       int descriptor =
                           fcntl(file.fileDescriptor, F_DUPFD_CLOEXEC, 0);
                       base::ScopedFD anchor(descriptor);
                       sockaddr_storage address{};
                       socklen_t length = sizeof(address);
                       int type = 0;
                       socklen_t type_length = sizeof(type);
                       if (!anchor.is_valid() ||
                           getpeername(descriptor,
                                       reinterpret_cast<sockaddr*>(&address),
                                       &length) != 0 ||
                           address.ss_family != AF_UNIX ||
                           getsockopt(descriptor, SOL_SOCKET, SO_TYPE, &type,
                                      &type_length) != 0 ||
                           type != SOCK_STREAM) {
                         std::move(*reply).Run(base::File(), {});
                         return;
                       }
                       base::File transport(
                           fcntl(descriptor, F_DUPFD_CLOEXEC, 0));
                       if (!transport.IsValid()) {
                         std::move(*reply).Run(base::File(), {});
                         return;
                       }
                       mojo::PendingRemote<aven::mojom::NetworkFlow> lifetime;
                       auto receiver =
                           lifetime.InitWithNewPipeAndPassReceiver();
                       uint64_t id = ++current->_state->next_flow;
                       current->_state->flows.emplace(
                           id, std::make_unique<FlowAnchor>(
                                   lease, std::move(anchor),
                                   std::move(receiver), base::BindOnce(^{
                                     AVSpaceNetworks* value = owner;
                                     if (value)
                                       value->_state->flows.erase(id);
                                   })));
                       std::move(*reply).Run(std::move(transport),
                                             std::move(lifetime));
                     }];
  }
  void Resolve(int64_t lease,
               const std::string& host,
               ResolveCallback callback) override {
    Profile* profile = profile_.get();
    AVSpaceNetworks* controller = profile ? Controller(profile) : nil;
    NSDictionary* route = [controller routeForLease:lease profile:profile];
    id<AVEngineEvents> events = controller.events ? controller.events() : nil;
    if (!route || ![route[@"mode"] isEqual:@"vpn"] ||
        ![events
            respondsToSelector:@selector(resolveNetworkHostForSpace:generation:
                                         host:includingAliases:completion:)]) {
      std::move(callback).Run(net::ERR_NETWORK_CHANGED, {}, {});
      return;
    }
    auto reply = std::make_shared<ResolveCallback>(std::move(callback));
    auto weak = weak_.GetWeakPtr();
    __weak AVSpaceNetworks* owner = controller;
    [events
        resolveNetworkHostForSpace:route[@"carrier"]
                        generation:[route[@"generation"] unsignedLongLongValue]
                              host:base::SysUTF8ToNSString(host)
                  includingAliases:AvenDNSAliasesEnabled()
                        completion:^(NSArray<NSString*>* values,
                                     NSArray<NSString*>* names) {
                          Profile* latestProfile =
                              weak ? weak->profile_.get() : nullptr;
                          NSDictionary* latest =
                              latestProfile
                                  ? [owner routeForLease:lease
                                                 profile:latestProfile]
                                  : nil;
                          std::vector<net::IPAddress> addresses;
                          if (latest && [latest isEqual:route] &&
                              values.count <= 256) {
                            for (NSString* value in values) {
                              net::IPAddress address;
                              if (!address.AssignFromIPLiteral(
                                      base::SysNSStringToUTF8(value))) {
                                addresses.clear();
                                break;
                              }
                              addresses.push_back(address);
                            }
                          }
                          std::vector<std::string> aliases;
                          if (!addresses.empty() && names.count <= 8 &&
                              AvenDNSAliasesEnabled()) {
                            for (NSString* name in names) {
                              std::string value = base::SysNSStringToUTF8(name);
                              if (value.empty() || value.size() > 253 ||
                                  value.find_first_not_of(
                                      "abcdefghijklmnopqrstuvwxyz0123456789."
                                      "-") != std::string::npos) {
                                aliases.clear();
                                break;
                              }
                              aliases.push_back(std::move(value));
                            }
                          }
                          std::move(*reply).Run(addresses.empty()
                                                    ? net::ERR_NAME_NOT_RESOLVED
                                                    : net::OK,
                                                addresses, aliases);
                        }];
  }

 private:
  base::WeakPtr<Profile> profile_;
  base::WeakPtrFactory<Broker> weak_{this};
};
}  // namespace

@implementation AVSpaceNetworks
@synthesize allowsProfile = _allowsProfile;
@synthesize events = _events;
- (instancetype)init {
  if ((self = [super init]))
    _state = std::make_unique<BrowserState>();
  return self;
}
- (void)registerRegularContext {
  regular_controller = self;
}
- (void)registerPrivateContext:(content::BrowserContext*)context {
  Tokens(Profile::FromBrowserContext(context)).private_controller = self;
}
- (NSArray<NSDictionary*>*)specifications:(Profile*)profile {
  NSString* identifier = ProfileID(profile);
  if (!identifier || (self.allowsProfile && !self.allowsProfile(identifier)))
    return @[];
  return _state->snapshot[@"profiles"][identifier] ?: @[];
}
- (std::vector<aven::mojom::NetworkRoutePtr>)routes:(Profile*)profile {
  auto& tokens = Tokens(profile);
  std::map<int64_t, NSDictionary*> specifications;
  std::map<std::string, NSDictionary*> spaces;
  for (NSDictionary* row in [self specifications:profile]) {
    NSString* space = row[@"space"];
    int64_t owner = tokens.background;
    if ([space isKindOfClass:NSString.class]) {
      std::string key = base::SysNSStringToUTF8(space);
      owner = AvenSpaceNetworkOwner(profile, key);
      spaces[key] = row;
    }
    specifications[owner] = row;
  }
  for (auto it = tokens.pages.begin(); it != tokens.pages.end();) {
    if (!it->second.contents) {
      it = tokens.pages.erase(it);
      continue;
    }
    auto found = spaces.find(it->second.space);
    specifications[it->first] =
        found == spaces.end() ? @{@"mode" : @"blocked"} : found->second;
    ++it;
  }
  tokens.active_leases.clear();
  std::vector<aven::mojom::NetworkRoutePtr> result;
  for (const auto& [owner, row] : specifications) {
    auto found = tokens.routes.find(owner);
    if (found == tokens.routes.end() ||
        ![found->second.specification isEqual:row])
      tokens.routes[owner] = {[row copy], NewToken()};
    const auto& route = tokens.routes[owner];
    tokens.active_leases[route.lease] = row;
    auto mode =
        [row[@"mode"] isEqual:@"direct"] ? aven::mojom::NetworkMode::kDirect
        : [row[@"mode"] isEqual:@"vpn"]  ? aven::mojom::NetworkMode::kTunnel
                                         : aven::mojom::NetworkMode::kBlocked;
    std::vector<net::IPAddress> addresses;
    for (NSString* value in row[@"addresses"]) {
      net::IPAddress ip;
      CHECK(ip.AssignFromIPLiteral(base::SysNSStringToUTF8(value)));
      addresses.push_back(ip);
    }
    result.push_back(aven::mojom::NetworkRoute::New(owner, route.lease, mode,
                                                    std::move(addresses)));
  }
  return result;
}
- (NSDictionary*)routeForLease:(int64_t)lease profile:(Profile*)profile {
  if (!profile || Controller(profile) != self ||
      ![self specifications:profile].count)
    return nil;
  auto& active = Tokens(profile).active_leases;
  auto found = active.find(lease);
  return found == active.end() ? nil : found->second;
}
- (void)configure:(NSDictionary<NSString*, id>*)snapshot
       completion:(void (^)(BOOL, NSString*))completion {
  if (![snapshot[@"profiles"] isKindOfClass:NSDictionary.class]) {
    completion(NO, @"Invalid network settings.");
    return;
  }
  for (NSString* key in snapshot[@"profiles"]) {
    if (![key isKindOfClass:NSString.class] ||
        ![[NSUUID alloc] initWithUUIDString:key]) {
      completion(NO, @"Invalid network profile.");
      return;
    }
    id rows = snapshot[@"profiles"][key];
    if (![rows isKindOfClass:NSArray.class]) {
      completion(NO, @"Invalid network routes.");
      return;
    }
    std::set<std::string> owners;
    for (id row in rows) {
      if (![row isKindOfClass:NSDictionary.class]) {
        completion(NO, @"Invalid network owner.");
        return;
      }
      id space = row[@"space"];
      std::string owner = [space isKindOfClass:NSString.class]
                              ? base::SysNSStringToUTF8(space)
                              : "background";
      if ((space && ![space isKindOfClass:NSString.class]) ||
          !owners.insert(owner).second ||
          ([space isKindOfClass:NSString.class] &&
           ![[NSUUID alloc] initWithUUIDString:space]) ||
          ![@[ @"direct", @"vpn", @"blocked" ] containsObject:row[@"mode"]]) {
        completion(NO, @"Invalid network owner.");
        return;
      }
      if ([row[@"mode"] isEqual:@"vpn"] &&
          (![row[@"carrier"] isKindOfClass:NSString.class] ||
           ![[NSUUID alloc] initWithUUIDString:row[@"carrier"]] ||
           ![row[@"generation"] isKindOfClass:NSNumber.class] ||
           [row[@"generation"] unsignedLongLongValue] == 0 ||
           ![row[@"addresses"] isKindOfClass:NSArray.class] ||
           [row[@"addresses"] count] == 0 || [row[@"addresses"] count] > 16)) {
        completion(NO, @"Invalid VPN transport.");
        return;
      }
      id addresses = row[@"addresses"];
      if (addresses && ![addresses isKindOfClass:NSArray.class]) {
        completion(NO, @"Invalid VPN address.");
        return;
      }
      for (id value in addresses) {
        net::IPAddress address;
        if (![value isKindOfClass:NSString.class] ||
            !address.AssignFromIPLiteral(base::SysNSStringToUTF8(value)) ||
            address.IsZero() || address.IsMulticast() ||
            address.IsIPv4MappedIPv6()) {
          completion(NO, @"Invalid VPN address.");
          return;
        }
      }
    }
    if (!owners.contains("background")) {
      completion(NO, @"Missing background route.");
      return;
    }
  }
  _state->snapshot = [snapshot copy];
  [self push:completion];
}
- (void)push:(void (^)(BOOL, NSString*))completion {
  const uint64_t revision = ++_state->revision;
  std::set<int64_t> leases;
  std::vector<std::pair<base::WeakPtr<Profile>,
                        std::vector<aven::mojom::NetworkRoutePtr>>>
      updates;
  for (auto& [profile, tokens] : profile_tokens) {
    if (!tokens.profile || Controller(profile) != self)
      continue;
    auto routes = [self routes:profile];
    for (const auto& route : routes)
      leases.insert(route->lease);
    updates.emplace_back(tokens.profile, std::move(routes));
  }
  for (auto it = _state->flows.begin(); it != _state->flows.end();) {
    if (!leases.contains(it->second->lease))
      it = _state->flows.erase(it);
    else
      ++it;
  }
  size_t partitions = 0;
  for (const auto& [profile, routes] : updates)
    if (profile)
      partitions += profile->GetLoadedStoragePartitionCount();
  auto success = std::make_shared<bool>(true);
  __weak AVSpaceNetworks* weakSelf = self;
  NSDictionary* snapshot = _state->snapshot;
  auto done = base::BarrierClosure(
      partitions, base::BindOnce(^{
        AVSpaceNetworks* owner = weakSelf;
        BOOL applied =
            owner && [owner->_state->snapshot isEqual:snapshot] && *success;
        completion(
            applied,
            applied ? nil : @"Network routes changed or could not be applied.");
      }));
  for (const auto& [profile, routes] : updates) {
    if (!profile)
      continue;
    profile->ForEachLoadedStoragePartition(
        [&](content::StoragePartition* partition) {
          std::vector<aven::mojom::NetworkRoutePtr> copied;
          for (const auto& route : routes)
            copied.push_back(route.Clone());
          partition->GetNetworkContext()->SetAvenNetworkRoutes(
              revision, std::move(copied),
              mojo::WrapCallbackWithDefaultInvokeIfNotRun(
                  base::BindOnce(
                      [](std::shared_ptr<bool> success,
                         base::RepeatingClosure done, bool applied) {
                        if (!applied)
                          *success = false;
                        done.Run();
                      },
                      success, done),
                  false));
        });
  }
}
- (void)shutdown {
  _state->snapshot = @{@"profiles" : @{}};
  [self push:^(BOOL, NSString*){
  }];
  _state->flows.clear();
}
@end

void AvenConfigureNetworkContext(content::BrowserContext* context,
                                 network::mojom::NetworkContextParams* params) {
  auto* profile = Profile::FromBrowserContext(context);
  if (!ProfileID(profile))
    return;
  AVSpaceNetworks* controller = Controller(profile);
  auto& tokens = Tokens(profile);
  mojo::MakeSelfOwnedReceiver(
      std::make_unique<Broker>(profile),
      params->aven_network_broker.InitWithNewPipeAndPassReceiver());
  params->aven_background_owner = tokens.background;
  params->aven_network_routes =
      controller ? [controller routes:profile]
                 : std::vector<aven::mojom::NetworkRoutePtr>();
  params->aven_network_revision = controller ? controller->_state->revision : 0;
}
int64_t AvenNetworkOwner(content::WebContents* contents) {
  if (!contents)
    return 0;
  auto* data = static_cast<SpaceOwner*>(contents->GetUserData(&kSpaceKey));
  return data ? data->owner : 0;
}
int64_t AvenNetworkOwner(content::RenderFrameHost* frame) {
  return frame ? AvenNetworkOwner(
                     content::WebContents::FromRenderFrameHost(frame))
               : 0;
}
int64_t AvenSpaceNetworkOwner(content::RenderFrameHost* frame) {
  auto* contents =
      frame ? content::WebContents::FromRenderFrameHost(frame) : nullptr;
  if (!contents)
    return 0;
  auto* data = static_cast<SpaceOwner*>(contents->GetUserData(&kSpaceKey));
  if (!data)
    return 0;
  auto& tokens =
      Tokens(Profile::FromBrowserContext(contents->GetBrowserContext()));
  auto page = tokens.pages.find(data->owner);
  if (page == tokens.pages.end())
    return INT64_MAX;
  return AvenSpaceNetworkOwner(contents->GetBrowserContext(),
                               page->second.space);
}
int64_t AvenSpaceNetworkOwner(content::BrowserContext* context,
                              const std::string& space) {
  auto& tokens = Tokens(Profile::FromBrowserContext(context));
  auto [slot, added] = tokens.owners.try_emplace(space, 0);
  if (added)
    slot->second = NewToken();
  return slot->second;
}
void AvenSetNetworkSpace(content::WebContents* contents,
                         const std::string& space) {
  if (!contents)
    return;
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  auto& tokens = Tokens(profile);
  auto* data = static_cast<SpaceOwner*>(contents->GetUserData(&kSpaceKey));
  if (!data) {
    auto value = std::make_unique<SpaceOwner>(NewToken());
    data = value.get();
    contents->SetUserData(&kSpaceKey, std::move(value));
  }
  auto found = tokens.pages.find(data->owner);
  if (found != tokens.pages.end() && found->second.space == space)
    return;
  tokens.pages[data->owner] = {space, contents->GetWeakPtr()};
  AvenProtectionSpaceChanged(contents);
  [Controller(profile) push:^(BOOL, NSString*){
  }];
}
void AvenInheritNetworkSpace(content::WebContents* target,
                             content::WebContents* source) {
  if (!source)
    return;
  auto* data = static_cast<SpaceOwner*>(source->GetUserData(&kSpaceKey));
  if (!data)
    return;
  auto& pages =
      Tokens(Profile::FromBrowserContext(source->GetBrowserContext())).pages;
  auto found = pages.find(data->owner);
  if (found != pages.end())
    AvenSetNetworkSpace(target, found->second.space);
}
