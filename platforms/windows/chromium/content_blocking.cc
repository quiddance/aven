#include "aven_desktop/content_blocking.h"

#include "aven_desktop/lorica_loader.inc"
#include "aven_desktop/lorica_youtube_player.h"
#include "aven_desktop/site_style.mojom.h"
#include "aven_desktop/cosmetic_page.h"
#include "aven_desktop/lorica_sdk.h"
#include "aven_desktop/lorica_request.h"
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
  using Match = decltype(&lorica_matches);
  using AutomaticUpdates = void (*)(bool);
  AutomaticUpdates automatic_updates = nullptr;
  decltype(&lorica_site_policy) policy = nullptr;
  Initialize initialize = nullptr;
  Match match = nullptr;
  lorica::cosmetic::Stylesheet stylesheet = nullptr;
  Engine() {
    base::FilePath directory;
    if (!base::PathService::Get(base::DIR_EXE, &directory))
      return;
    library.reset(base::LoadNativeLibrary(
        directory.Append(FILE_PATH_LITERAL("aven_adblock.dll")), nullptr));
    initialize = reinterpret_cast<Initialize>(
        library.GetFunctionPointer("aven_adblock_initialize"));
    match = reinterpret_cast<Match>(
        library.GetFunctionPointer("lorica_matches"));
    stylesheet = reinterpret_cast<lorica::cosmetic::Stylesheet>(
        library.GetFunctionPointer("lorica_stylesheet"));
    automatic_updates = reinterpret_cast<AutomaticUpdates>(
        library.GetFunctionPointer("lorica_automatic_updates"));
    policy = reinterpret_cast<decltype(policy)>(
        library.GetFunctionPointer("lorica_site_policy"));
    if (initialize && match && policy)
      initialize();
  }
};
Engine& Rules() {
  static base::NoDestructor<Engine> rules;
  return *rules;
}

using lorica::loader::BlockingCounts;
using lorica::loader::Settings;

LoricaSitePolicy SitePolicy(const GURL& url) {
  if (!Rules().policy)
    return {};
  const auto& settings = Settings();
  return Rules().policy(settings.ads, settings.trackers,
                        lorica::AllowedCategories(url, settings.exceptions),
                        false);
}

using CosmeticPage = lorica::cosmetic::Page<windows::mojom::SiteStyle>;

lorica::cosmetic::Policy CosmeticPolicy(const GURL& top) {
  const auto policy = SitePolicy(top);
  return {ContentBlockingAvailable() ? Rules().stylesheet : nullptr,
          policy.ads, policy.trackers};
}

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
        LoricaIsYouTubePlayerPage(url) && SitePolicy(url).player_ads);
  }
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};
WEB_CONTENTS_USER_DATA_KEY_IMPL(BlockingPage);
}  // namespace

PageBlockCounts BlockCounts(content::WebContents* page) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  const auto* data = BlockingCounts::GetForPage(page->GetPrimaryPage());
  if (!data)
    return {};
  return {data->counts.ads, data->counts.trackers, data->counts.requests};
}

bool ContentBlockingAvailable() {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  return Rules().initialize && Rules().match && Rules().policy;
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
  lorica::loader::Attach(frame, builder, {Rules().match, Rules().policy});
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
  Settings().ads = ads;
  Settings().trackers = trackers;
  Settings().exceptions = std::move(exceptions);
  CosmeticPage::PolicyChanged();
}
}  // namespace aven
