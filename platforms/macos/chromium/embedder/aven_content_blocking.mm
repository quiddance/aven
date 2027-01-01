#include "aven_embedder/aven_content_blocking.h"
#include "aven_embedder/aven_engine.h"
#include "aven_embedder/aven_transparency.mojom.h"
#include "aven_embedder/cosmetic_page.h"
#include "aven_embedder/aven_youtube_player.h"

#include <array>
#include <map>
#include "base/command_line.h"
#include <limits>
#include <string>
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/page.h"
#include "content/public/browser/page_user_data.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "mojo/public/cpp/bindings/self_owned_receiver.h"
#include "services/network/public/cpp/self_deleting_url_loader_factory.h"
#include "services/network/public/cpp/url_loader_factory_builder.h"
#include "services/network/public/cpp/url_loader_completion_status.h"
#include "services/network/public/mojom/early_hints.mojom.h"
#include "services/network/public/mojom/url_response_head.mojom.h"
#include "net/base/net_errors.h"
#include "net/url_request/redirect_info.h"
#include "url/origin.h"
#include "services/network/public/cpp/resource_request.h"

#include "third_party/blink/public/mojom/loader/resource_load_info.mojom.h"

extern "C" void aven_adblock_stylesheet(const char*,
                                        const char*,
                                        bool,
                                        bool,
                                        bool,
                                        void*,
                                        void (*)(void*,
                                                 const uint8_t*,
                                                 size_t));
struct AvenListStatus {
  uint64_t ready, automatic, checking, failed, last_success, next_attempt;
  uint64_t extra_lists;
};
extern "C" AvenListStatus aven_adblock_list_status();
extern "C" bool aven_adblock_check_now();
extern "C" bool aven_adblock_packs_supported();
extern "C" uint8_t aven_adblock_suggest_pack(const char*);
extern "C" uint64_t aven_adblock_pack_revision(uint8_t);
extern "C" void aven_adblock_select_packs(uint8_t, bool, void (*)());
extern "C" uint64_t aven_adblock_revision();
extern "C" void aven_adblock_initialize();
extern "C" void aven_adblock_automatic_updates(bool enabled);
extern "C" uint8_t aven_adblock_matches(const char* url,
                                        const char* source,
                                        const char* kind,
                                        const char* method,
                                        bool ads,
                                        bool trackers);

extern "C" bool aven_hide_debug_renderer_info(bool requested);
extern "C" uint8_t aven_adblock_aliases(const char* url,
                                        const char* top,
                                        const char* source,
                                        const char* kind,
                                        const char* method,
                                        bool ads,
                                        bool trackers,
                                        const char* const* names,
                                        size_t count);

namespace {
bool LaunchOption(const char* name) {
  return base::CommandLine::ForCurrentProcess()->HasSwitch(name);
}
}  // namespace

bool AvenDNSAliasesEnabled() {
  return LaunchOption("aven-dns-aliases") ||
         [NSUserDefaults.standardUserDefaults boolForKey:@"AvenDNSAliases"];
}

bool AvenHideWebGLDebugInfo() {
  // Freeze before exposing settings or launching a renderer. A new renderer
  // must never reveal a different surface from another in this session.
  static const bool hidden = aven_hide_debug_renderer_info(
      LaunchOption("aven-reduce-webgl") ||
      [NSUserDefaults.standardUserDefaults boolForKey:@"AvenReduceWebGL"]);
  return hidden;
}

namespace {
class BlockingCounts : public content::PageUserData<BlockingCounts> {
 public:
  AvenBlockedCounts counts;

  std::map<std::string, AvenBlockedCounts> destinations;

  void Add(uint8_t categories, const GURL& url) {
    const auto host = url.host();
    if (page().IsPrimary() &&
        !page().GetMainDocument().GetBrowserContext()->IsOffTheRecord() &&
        !host.empty() && host.size() <= 255 &&
        host.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstu"
                               "vwxyz0123456789.-_[]:") ==
            std::string_view::npos &&
        (destinations.size() < 12 ||
         destinations.contains(std::string(host)))) {
      auto& row = destinations[std::string(host)];
      ++row.requests;
      if (categories & 1)
        ++row.ads;
      if (categories & 2)
        ++row.trackers;
    }
    if (counts.requests < std::numeric_limits<uint64_t>::max())
      ++counts.requests;
    if ((categories & 1) && counts.ads < std::numeric_limits<uint64_t>::max())
      ++counts.ads;
    if ((categories & 2) &&
        counts.trackers < std::numeric_limits<uint64_t>::max())
      ++counts.trackers;
    if (page().IsPrimary()) {
      content::WebContents::FromRenderFrameHost(&page().GetMainDocument())
          ->NotifyNavigationStateChanged(content::INVALIDATE_TYPE_TAB);
    }
  }

 private:
  explicit BlockingCounts(content::Page& page) : PageUserData(page) {}
  friend PageUserData;
  PAGE_USER_DATA_KEY_DECL();
};

PAGE_USER_DATA_KEY_IMPL(BlockingCounts);

struct BlockingSettings {
  uint64_t generation = 0;
  bool aliases = false;
  bool hiding = true;
  bool banners = false;
  bool ads = true;
  bool trackers = true;
  std::map<std::string, int> exceptions;
};

BlockingSettings& Settings() {
  static base::NoDestructor<BlockingSettings> settings;
  return *settings;
}

std::string Host(const GURL& url) {
  std::string host(url.host());
  if (host.ends_with('.'))
    host.pop_back();
  return host;
}

int AllowedCategories(const GURL& url) {
  const auto& exceptions = Settings().exceptions;
  const auto exception = exceptions.find(Host(url));
  return exception == exceptions.end() ? 0 : exception->second;
}

using CosmeticPage = aven::cosmetic::Page<aven::mojom::Transparency>;

aven::cosmetic::Policy CosmeticPolicy(const GURL& top) {
  const int allowed = AllowedCategories(top);
  return {Settings().hiding ? aven_adblock_stylesheet : nullptr,
          (Settings().ads || Settings().banners) && !(allowed & 1),
          Settings().trackers && !(allowed & 2), Settings().ads};
}

const char* RequestType(network::mojom::RequestDestination destination) {
  using Destination = network::mojom::RequestDestination;
  switch (destination) {
    case Destination::kScript:
    case Destination::kWorker:
    case Destination::kSharedWorker:
    case Destination::kServiceWorker:
      return "script";
    case Destination::kStyle:
      return "stylesheet";
    case Destination::kImage:
      return "image";
    case Destination::kFont:
      return "font";
    case Destination::kAudio:
    case Destination::kVideo:
      return "media";
    case Destination::kFrame:
    case Destination::kIframe:
      return "subdocument";
    case Destination::kObject:
    case Destination::kEmbed:
      return "object";
    case Destination::kEmpty:
      return "xmlhttprequest";
    default:
      return "other";
  }
}

struct RequestPolicy {
  bool ads = false;
  bool trackers = false;
  std::string source;
  std::string alias_top;
  uint64_t alias_generation = 0;
  const char* kind = "other";
  base::WeakPtr<content::Page> page;

  RequestPolicy(const network::ResourceRequest& request,
                content::WebContents* contents,
                content::Page* source_page)
      : page(source_page ? source_page->GetWeakPtr()
                         : base::WeakPtr<content::Page>()) {
    // Exceptions belong to the visited page, including for cross-site frames.
    const GURL top = source_page
                         ? source_page->GetMainDocument().GetLastCommittedURL()
                         : contents->GetLastCommittedURL();
    // The outermost-frame flag also marks that frame's subresources.
    const bool main_navigation =
        request.is_outermost_main_frame &&
        request.mode == network::mojom::RequestMode::kNavigate;
    if (main_navigation || !top.SchemeIsHTTPOrHTTPS())
      return;
    const auto& settings = Settings();
    const int allowed = AllowedCategories(top);
    auto* state = CosmeticPage::FromWebContents(contents);
    const bool paused =
        state && state->ads_paused() && source_page && source_page->IsPrimary();
    ads = (settings.ads || settings.banners) && !(allowed & 1) && !paused;
    trackers = settings.trackers && !(allowed & 2);
    source = request.request_initiator && !request.request_initiator->opaque()
                 ? request.request_initiator->GetURL().spec()
                 : top.spec();
    if (source_page && request.request_initiator &&
        !request.request_initiator->opaque() && settings.aliases) {
      alias_generation = settings.generation;
      alias_top = url::Origin::Create(top).GetURL().spec();
    }
    const auto type =
        static_cast<blink::mojom::ResourceType>(request.resource_type);
    kind = type == blink::mojom::ResourceType::kPing ? "ping"
           : type == blink::mojom::ResourceType::kCspReport
               ? "csp_report"
               : RequestType(request.destination);
  }

  bool Blocks(const GURL& url, const std::string& method) const {
    if ((!ads && !trackers) || !url.SchemeIsHTTPOrHTTPS())
      return false;
    const uint8_t categories =
        aven_adblock_matches(url.spec().c_str(), source.c_str(), kind,
                             method.c_str(), ads, trackers);
    return Record(categories, url);
  }

  // Chromium owns resolution and route isolation. These names arrive after
  // contact. Suppress delivery only, never attach them to a subsequent hop.
  bool BlocksResponse(const GURL& url,
                      const std::string& method,
                      const network::mojom::URLResponseHead& head) const {
    const auto& aliases = head.dns_aliases;
    std::array<const char*, 8> names;
    // Never newly apply a category, remove an exception or reinterpret
    // banner-only eligibility because settings changed while awaiting a hop.
    if (alias_top.empty() || alias_generation != Settings().generation ||
        !page || !url.SchemeIsHTTPOrHTTPS() || !head.network_accessed ||
        head.was_fetched_via_cache || head.was_fetched_via_service_worker ||
        head.was_in_prefetch_cache || aliases.size() < 2 ||
        aliases.size() > names.size()) {
      return false;
    }
    for (size_t i = 0; i < aliases.size(); ++i) {
      if (aliases[i].size() > 254 || aliases[i].find('\0') != std::string::npos)
        return false;
      names[i] = aliases[i].c_str();
    }
    return Record(
        aven_adblock_aliases(url.spec().c_str(), alias_top.c_str(),
                             source.c_str(), kind, method.c_str(), ads,
                             trackers, names.data(), aliases.size()),
        url);
  }

  bool Record(uint8_t categories, const GURL& url) const {
    if (!categories)
      return false;
    // Keep late redirects attached to their original document, not a new page.
    if (page) {
      if (auto* data = BlockingCounts::GetOrCreateForPage(*page))
        data->Add(categories, url);
    }
    return true;
  }
};

class BlockingRequest : public network::mojom::URLLoader,
                        public network::mojom::URLLoaderClient {
 public:
  BlockingRequest(mojo::PendingRemote<network::mojom::URLLoaderClient> client,
                  RequestPolicy policy,
                  std::string method)
      : client_(std::move(client)),
        policy_(std::move(policy)),
        method_(std::move(method)) {
    client_.set_disconnect_handler(
        base::BindOnce(&BlockingRequest::Close, base::Unretained(this)));
  }

  void Start(network::mojom::URLLoaderFactory* factory,
             mojo::PendingReceiver<network::mojom::URLLoader> loader,
             int32_t request_id,
             uint32_t options,
             const network::ResourceRequest& request,
             const net::MutableNetworkTrafficAnnotationTag& annotation,
             std::unique_ptr<BlockingRequest> self) {
    if (!policy_.alias_top.empty())
      current_url_ = request.url;
    owner_ = mojo::MakeSelfOwnedReceiver(std::move(self), std::move(loader));
    auto client = receiver_.BindNewPipeAndPassRemote();
    receiver_.set_disconnect_handler(
        base::BindOnce(&BlockingRequest::OnComplete, base::Unretained(this),
                       network::URLLoaderCompletionStatus(net::ERR_ABORTED)));
    factory->CreateLoaderAndStart(loader_.BindNewPipeAndPassReceiver(),
                                  request_id, options, request,
                                  std::move(client), annotation);
  }

  void FollowRedirect(network::HttpRequestHeadersUpdateParams headers,
                      const std::optional<GURL>& new_url) override {
    if (new_url && policy_.Blocks(*new_url, method_)) {
      OnComplete(
          network::URLLoaderCompletionStatus(net::ERR_BLOCKED_BY_CLIENT));
      return;
    }
    if (new_url && !policy_.alias_top.empty())
      current_url_ = *new_url;
    loader_->FollowRedirect(std::move(headers), new_url);
  }
  void SetPriority(net::RequestPriority priority,
                   int32_t intra_priority) override {
    loader_->SetPriority(priority, intra_priority);
  }
  void OnReceiveEarlyHints(network::mojom::EarlyHintsPtr hints) override {
    client_->OnReceiveEarlyHints(std::move(hints));
  }
  void OnReceiveResponse(
      network::mojom::URLResponseHeadPtr head,
      mojo::ScopedDataPipeConsumerHandle body,
      std::optional<mojo_base::BigBuffer> metadata) override {
    if (policy_.BlocksResponse(current_url_, method_, *head)) {
      OnComplete(
          network::URLLoaderCompletionStatus(net::ERR_BLOCKED_BY_CLIENT));
      return;
    }
    client_->OnReceiveResponse(std::move(head), std::move(body),
                               std::move(metadata));
  }
  void OnReceiveRedirect(const net::RedirectInfo& redirect,
                         network::mojom::URLResponseHeadPtr head) override {
    if (policy_.BlocksResponse(current_url_, method_, *head)) {
      OnComplete(
          network::URLLoaderCompletionStatus(net::ERR_BLOCKED_BY_CLIENT));
      return;
    }
    if (!policy_.alias_top.empty())
      current_url_ = redirect.new_url;
    method_ = redirect.new_method;
    if (policy_.Blocks(redirect.new_url, method_)) {
      OnComplete(
          network::URLLoaderCompletionStatus(net::ERR_BLOCKED_BY_CLIENT));
      return;
    }
    client_->OnReceiveRedirect(redirect, std::move(head));
  }
  void OnUploadProgress(int64_t current,
                        int64_t total,
                        OnUploadProgressCallback callback) override {
    client_->OnUploadProgress(current, total, std::move(callback));
  }
  void OnTransferSizeUpdated(int32_t difference) override {
    client_->OnTransferSizeUpdated(difference);
  }
  void OnComplete(const network::URLLoaderCompletionStatus& status) override {
    client_->OnComplete(status);
    Close();
  }

 private:
  void Close() {
    if (owner_)
      owner_->Close();
  }
  mojo::Remote<network::mojom::URLLoaderClient> client_;
  mojo::Remote<network::mojom::URLLoader> loader_;
  mojo::Receiver<network::mojom::URLLoaderClient> receiver_{this};
  mojo::SelfOwnedReceiverRef<network::mojom::URLLoader> owner_;
  RequestPolicy policy_;
  GURL current_url_;
  std::string method_;
};

class BlockingFactory : public network::SelfDeletingURLLoaderFactory {
 public:
  BlockingFactory(
      mojo::PendingReceiver<network::mojom::URLLoaderFactory> receiver,
      mojo::PendingRemote<network::mojom::URLLoaderFactory> target,
      base::WeakPtr<content::WebContents> contents,
      content::GlobalRenderFrameHostId frame,
      base::SelfDeletingPassKey key)
      : network::SelfDeletingURLLoaderFactory(std::move(receiver), key),
        target_(std::move(target)),
        contents_(std::move(contents)),
        frame_(frame) {
    target_.set_disconnect_handler(
        base::BindOnce(&BlockingFactory::DisconnectReceiversAndDestroy,
                       base::Unretained(this)));
  }

  void CreateLoaderAndStart(
      mojo::PendingReceiver<network::mojom::URLLoader> loader,
      int32_t request_id,
      uint32_t options,
      const network::ResourceRequest& request,
      mojo::PendingRemote<network::mojom::URLLoaderClient> client,
      const net::MutableNetworkTrafficAnnotationTag& annotation) override {
    DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
    if (!contents_) {
      mojo::Remote<network::mojom::URLLoaderClient>(std::move(client))
          ->OnComplete(network::URLLoaderCompletionStatus(net::ERR_ABORTED));
      return;
    }
    auto* frame = content::RenderFrameHost::FromID(frame_);
    auto* source_page = frame && content::WebContents::FromRenderFrameHost(
                                     frame) == contents_.get()
                            ? &frame->GetOutermostMainFrame()->GetPage()
                            : nullptr;
    // Attribution may expire while a browser-owned factory remains usable.
    RequestPolicy policy(request, contents_.get(), source_page);
    if (policy.Blocks(request.url, request.method)) {
      mojo::Remote<network::mojom::URLLoaderClient>(std::move(client))
          ->OnComplete(
              network::URLLoaderCompletionStatus(net::ERR_BLOCKED_BY_CLIENT));
      return;
    }
    if (!policy.ads && !policy.trackers) {
      target_->CreateLoaderAndStart(std::move(loader), request_id, options,
                                    request, std::move(client), annotation);
      return;
    }
    auto proxy = std::make_unique<BlockingRequest>(
        std::move(client), std::move(policy), request.method);
    auto* request_proxy = proxy.get();
    request_proxy->Start(target_.get(), std::move(loader), request_id, options,
                         request, annotation, std::move(proxy));
  }

 private:
  ~BlockingFactory() override = default;
  mojo::Remote<network::mojom::URLLoaderFactory> target_;
  base::WeakPtr<content::WebContents> contents_;
  content::GlobalRenderFrameHostId frame_;
};
}  // namespace

bool AvenProtectNavigation(const GURL& url) {
  return url.SchemeIsHTTPOrHTTPS() && Settings().trackers &&
         !(AllowedCategories(url) & 2);
}

void AvenObserveCosmeticFiltering(content::WebContents* contents) {
  CosmeticPage::CreateForWebContents(contents, &CosmeticPolicy);
}

bool AvenShouldFilterYouTubePlayerAds(content::NavigationHandle* handle) {
  const auto& url = handle->GetURL();
  auto* state = CosmeticPage::FromWebContents(handle->GetWebContents());
  if (state && state->AppliesTo(handle))
    return false;
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  return AvenIsYouTubePlayerPage(url) && Settings().ads &&
         !(AllowedCategories(url) & 1);
}

AvenBlockedCounts AvenGetBlockedCounts(content::WebContents* contents) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  auto* data = contents ? BlockingCounts::GetForPage(contents->GetPrimaryPage())
                        : nullptr;
  return data ? data->counts : AvenBlockedCounts();
}

NSDictionary<NSString*, NSArray<NSNumber*>*>* AvenBlockedDestinations(
    content::WebContents* contents) {
  auto* data = BlockingCounts::GetForPage(contents->GetPrimaryPage());
  NSMutableDictionary* rows = [NSMutableDictionary dictionary];
  if (data) {
    for (const auto& [host, counts] : data->destinations) {
      rows[base::SysUTF8ToNSString(host)] =
          @[ @(counts.ads), @(counts.trackers), @(counts.requests) ];
    }
  }
  return rows;
}

NSDictionary<NSString*, NSNumber*>* AvenSiteRepairState(
    content::WebContents* contents) {
  auto* state = CosmeticPage::FromWebContents(contents);
  if (!state)
    return @{};
  return @{
    @"canReveal" : @(state->CanReveal()),
    @"canReload" : @(state->CanReloadOnce()),
    @"revealed" : @(state->revealed()),
    @"adsPaused" : @(state->ads_paused())
  };
}

bool AvenReveal(content::WebContents* contents, bool show) {
  auto* state = CosmeticPage::FromWebContents(contents);
  return state && state->Reveal(show);
}

bool AvenReloadOnce(content::WebContents* contents) {
  auto* state = CosmeticPage::FromWebContents(contents);
  return state && state->ReloadOnce();
}

void AvenCountHidden(content::WebContents* contents, void (^reply)(NSInteger)) {
  auto* state = CosmeticPage::FromWebContents(contents);
  if (!state) {
    reply(-1);
    return;
  }
  state->Count(base::BindOnce(^(int result) {
    reply(result);
  }));
}

void AvenProxyContentBlockingFactory(
    content::RenderFrameHost* frame,
    network::URLLoaderFactoryBuilder& builder) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  auto* contents = content::WebContents::FromRenderFrameHost(frame);
  if (!contents || !AvenOwnsWebContents(contents))
    return;
  auto [receiver, target] = builder.Append();
  base::MakeSelfDeleting<BlockingFactory>(
      std::move(receiver), std::move(target), contents->GetWeakPtr(),
      frame->GetGlobalId());
}

NSDictionary<NSString*, NSNumber*>* AvenFilterListStatus() {
  const auto status = aven_adblock_list_status();
  return @{
    @"dnsAliases" : @(AvenDNSAliasesEnabled()),
    @"dnsForced" : @(LaunchOption("aven-dns-aliases")),
    @"webGLActive" : @(AvenHideWebGLDebugInfo()),
    @"webGLForced" : @(LaunchOption("aven-reduce-webgl")),
    @"revision" : @(aven_adblock_revision()),
    @"supportsPacks" : @(aven_adblock_packs_supported()),
    @"germany" : @(aven_adblock_pack_revision(1)),
    @"italy" : @(aven_adblock_pack_revision(8)),
    @"china" : @(aven_adblock_pack_revision(16)),
    @"dutch" : @(aven_adblock_pack_revision(32)),
    @"portuguese" : @(aven_adblock_pack_revision(64)),
    @"spanish" : @(aven_adblock_pack_revision(128)),
    @"cookie" : @(aven_adblock_pack_revision(2)),
    @"suggested" : @(aven_adblock_suggest_pack(
        NSLocale.preferredLanguages.firstObject.UTF8String)),
    @"extraLists" : @(status.extra_lists),
    @"ready" : @(status.ready),
    @"automatic" : @(status.automatic),
    @"checking" : @(status.checking),
    @"failed" : @(status.failed),
    @"lastSuccess" : @(status.last_success),
    @"nextAttempt" : @(status.next_attempt)
  };
}

bool AvenCheckFilterLists() {
  return aven_adblock_check_now();
}

void AvenSetAutomaticHiding(bool enabled) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  if (Settings().hiding == enabled)
    return;
  Settings().hiding = enabled;
  CosmeticPage::PolicyChanged();
}

void AvenSetContentBlocking(BOOL ads,
                            BOOL trackers,
                            NSDictionary<NSString*, NSNumber*>* exceptions,
                            uint8_t packs) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  aven_adblock_initialize();
  // Match BrowserUpdatePolling.preferenceKey and its first-run default.
  static dispatch_once_t observe_updates;
  dispatch_once(&observe_updates, ^{
    void (^apply)(NSNotification*) = ^(NSNotification*) {
      if (Settings().aliases != AvenDNSAliasesEnabled()) {
        Settings().aliases = AvenDNSAliasesEnabled();
        ++Settings().generation;
      }
      id preference = [NSUserDefaults.standardUserDefaults
          objectForKey:@"AvenAutomaticallyUpdates"];
      aven_adblock_automatic_updates(
          ![preference isKindOfClass:NSNumber.class] || [preference boolValue]);
    };
    [NSNotificationCenter.defaultCenter
        addObserverForName:NSUserDefaultsDidChangeNotification
                    object:NSUserDefaults.standardUserDefaults
                     queue:NSOperationQueue.mainQueue
                usingBlock:apply];
    apply(nil);
  });
  BlockingSettings next;
  next.generation = Settings().generation + 1;
  next.aliases = AvenDNSAliasesEnabled();
  next.hiding = Settings().hiding;
  next.ads = ads;
  next.banners = aven_adblock_packs_supported() && (packs & 2);
  // The Rust worker never touches a WebContents. Re-resolve the open
  // documents with the current selection when a verified sheet arrives.
  aven_adblock_select_packs(packs, ads, [] {
    dispatch_async(dispatch_get_main_queue(), ^{
      CosmeticPage::PolicyChanged();
    });
  });
  next.trackers = trackers;
  for (NSString* key in exceptions) {
    if (![key isKindOfClass:NSString.class] ||
        ![exceptions[key] isKindOfClass:NSNumber.class])
      continue;
    const std::string host = base::SysNSStringToUTF8(key);
    const GURL url("https://" + host + "/");
    const int value = [exceptions[key] intValue];
    if (url.is_valid() && Host(url) == host && value >= 1 && value <= 3 &&
        [exceptions[key] doubleValue] == value)
      next.exceptions[host] = value;
  }
  Settings() = std::move(next);
  CosmeticPage::PolicyChanged();
}
