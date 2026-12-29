#include "aven_desktop/content_blocking.h"

#include <limits>
#include "aven_desktop/aven_youtube_player.h"
#include "aven_desktop/site_style.mojom.h"
#include "aven_desktop/cosmetic_page.h"
#include "base/base_paths.h"
#include "base/path_service.h"
#include "base/scoped_native_library.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/page_user_data.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "mojo/public/cpp/bindings/associated_remote.h"
#include "third_party/blink/public/common/associated_interfaces/associated_interface_provider.h"

#include <map>
#include <string>
#include "base/no_destructor.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/page.h"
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
#include "services/network/public/cpp/resource_request.h"

#include "third_party/blink/public/mojom/loader/resource_load_info.mojom.h"

namespace aven {
namespace {
struct Engine {
  base::ScopedNativeLibrary library;
  using Initialize = void (*)();
  using Match = uint8_t (*)(const char*,
                            const char*,
                            const char*,
                            const char*,
                            bool,
                            bool);
  using AutomaticUpdates = void (*)(bool);
  AutomaticUpdates automatic_updates = nullptr;
  Initialize initialize = nullptr;
  Match match = nullptr;
  cosmetic::Stylesheet stylesheet = nullptr;
  Engine() {
    base::FilePath directory;
    if (!base::PathService::Get(base::DIR_EXE, &directory))
      return;
    library.reset(base::LoadNativeLibrary(
        directory.Append(FILE_PATH_LITERAL("aven_adblock.dll")), nullptr));
    initialize = reinterpret_cast<Initialize>(
        library.GetFunctionPointer("aven_adblock_initialize"));
    match = reinterpret_cast<Match>(
        library.GetFunctionPointer("aven_adblock_matches"));
    stylesheet = reinterpret_cast<cosmetic::Stylesheet>(
        library.GetFunctionPointer("aven_adblock_stylesheet"));
    automatic_updates = reinterpret_cast<AutomaticUpdates>(
        library.GetFunctionPointer("aven_adblock_automatic_updates"));
    if (initialize && match)
      initialize();
  }
};
Engine& Rules() {
  static base::NoDestructor<Engine> rules;
  return *rules;
}

struct BlockingSettings {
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

using CosmeticPage = aven::cosmetic::Page<windows::mojom::SiteStyle>;

aven::cosmetic::Policy CosmeticPolicy(const GURL& top) {
  const int allowed = AllowedCategories(top);
  return {ContentBlockingAvailable() ? Rules().stylesheet : nullptr,
          Settings().ads && !(allowed & 1),
          Settings().trackers && !(allowed & 2)};
}

// Keep only totals on the page that initiated the request. A late redirect
// must not increment the next page's counters after a navigation.
class PageCounts : public content::PageUserData<PageCounts> {
 public:
  explicit PageCounts(content::Page& page) : PageUserData(page) {}
  PageBlockCounts counts;
  PAGE_USER_DATA_KEY_DECL();
};
PAGE_USER_DATA_KEY_IMPL(PageCounts);

struct RequestPolicy {
  content::WeakDocumentPtr document;
  bool ads = false;
  bool trackers = false;
  std::string source;
  const char* kind = "other";

  RequestPolicy(const network::ResourceRequest& request,
                content::WebContents* contents,
                content::Page* source_page) {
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
    if (source_page)
      document = source_page->GetMainDocument().GetWeakDocumentPtr();
    const auto& settings = Settings();
    const int allowed = AllowedCategories(top);
    ads = settings.ads && !(allowed & 1);
    trackers = settings.trackers && !(allowed & 2);
    source = request.request_initiator && !request.request_initiator->opaque()
                 ? request.request_initiator->GetURL().spec()
                 : top.spec();
    const auto type =
        static_cast<blink::mojom::ResourceType>(request.resource_type);
    kind = type == blink::mojom::ResourceType::kPing ? "ping"
           : type == blink::mojom::ResourceType::kCspReport
               ? "csp_report"
               : RequestType(request.destination);
  }

  bool Blocks(const GURL& url, const std::string& method) const {
    if ((!ads && !trackers) || !url.SchemeIsHTTPOrHTTPS() || !Rules().match)
      return false;
    const uint8_t categories =
        Rules().match(url.spec().c_str(), source.c_str(), kind, method.c_str(),
                      ads, trackers);
    if (!categories)
      return false;
    if (auto* frame = document.AsRenderFrameHostIfValid()) {
      auto& counts = PageCounts::GetOrCreateForPage(frame->GetPage())->counts;
      if (counts.requests < std::numeric_limits<uint64_t>::max())
        ++counts.requests;
      if (categories & 1)
        ++counts.ads;
      if (categories & 2)
        ++counts.trackers;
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
    client_->OnReceiveResponse(std::move(head), std::move(body),
                               std::move(metadata));
  }
  void OnReceiveRedirect(const net::RedirectInfo& redirect,
                         network::mojom::URLResponseHeadPtr head) override {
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
class BlockingPage final : public content::WebContentsObserver,
                           public content::WebContentsUserData<BlockingPage> {
 public:
  ~BlockingPage() override = default;

 private:
  friend class content::WebContentsUserData<BlockingPage>;
  explicit BlockingPage(content::WebContents* page)
      : WebContentsObserver(page), WebContentsUserData(*page) {}
  void ReadyToCommitNavigation(content::NavigationHandle* navigation) override {
    if (!navigation->IsInPrimaryMainFrame() || navigation->IsSameDocument())
      return;
    auto* frame = navigation->GetRenderFrameHost();
    if (!frame || !frame->IsRenderFrameLive())
      return;
    const auto& url = navigation->GetURL();
    mojo::AssociatedRemote<windows::mojom::SiteStyle> remote;
    frame->GetRemoteAssociatedInterfaces()->GetInterface(&remote);
    remote->SetPlayerAdFilteringForNextDocument(
        !navigation->IsErrorPage() && ContentBlockingAvailable() &&
        AvenIsYouTubePlayerPage(url) && Settings().ads &&
        !(AllowedCategories(url) & 1));
  }
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};
WEB_CONTENTS_USER_DATA_KEY_IMPL(BlockingPage);
}  // namespace

PageBlockCounts BlockCounts(content::WebContents* page) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  const auto* data = PageCounts::GetForPage(page->GetPrimaryPage());
  return data ? data->counts : PageBlockCounts{};
}

bool ContentBlockingAvailable() {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  return Rules().initialize && Rules().match;
}

void ConfigureContentBlockingPage(content::WebContents* page) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  if (page) {
    BlockingPage::CreateForWebContents(page);
    CosmeticPage::CreateForWebContents(page, &CosmeticPolicy);
  }
}

void ProxyContentBlockingFactory(content::RenderFrameHost* frame,
                                 network::URLLoaderFactoryBuilder& builder) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  auto* contents =
      frame ? content::WebContents::FromRenderFrameHost(frame) : nullptr;
  if (!contents || !BlockingPage::FromWebContents(contents) ||
      !ContentBlockingAvailable())
    return;
  auto [receiver, target] = builder.Append();
  base::MakeSelfDeleting<BlockingFactory>(
      std::move(receiver), std::move(target), contents->GetWeakPtr(),
      frame->GetGlobalId());
}

bool AutomaticListUpdatesAvailable() {
  return ContentBlockingAvailable() && Rules().automatic_updates;
}

void SetAutomaticListUpdates(bool enabled) {
  if (AutomaticListUpdatesAvailable())
    Rules().automatic_updates(enabled);
}

void SetContentBlocking(bool ads,
                        bool trackers,
                        std::map<std::string, int> exceptions) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  Settings() = {ads, trackers, std::move(exceptions)};
  CosmeticPage::PolicyChanged();
}
}  // namespace aven
