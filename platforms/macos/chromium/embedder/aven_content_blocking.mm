#include "aven_embedder/aven_content_blocking.h"
#include "aven_embedder/aven_engine.h"
#include "aven_embedder/aven_transparency.mojom.h"
#include "aven_embedder/cosmetic_page.h"
#include "aven_embedder/lorica_youtube_player.h"

#include <cstdio>
#include <string>
#include "aven_embedder/aven_network_browser.h"
#include "aven_embedder/lorica_canvas_broker.h"
#include "aven_embedder/lorica_fingerprint.inc"
#include "aven_embedder/lorica_loader.inc"
#include "base/command_line.h"
#include "base/strings/sys_string_conversions.h"

extern "C" void aven_adblock_initialize();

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
  // This Chromium build gates both document and worker WebGL at startup.
  return lorica_webgl_startup(
      LaunchOption("aven-reduce-webgl") ||
          [NSUserDefaults.standardUserDefaults boolForKey:@"AvenReduceWebGL"],
      true, true);
}

namespace {
using lorica::loader::BlockingCounts;
using lorica::loader::BlockingSettings;
using lorica::loader::Settings;

LoricaSitePolicy SitePolicy(const GURL& url, bool paused = false) {
  const auto& settings = Settings();
  return lorica_site_policy(settings.ads, settings.trackers,
                            lorica::AllowedCategories(url, settings.exceptions),
                            paused);
}

using CosmeticPage = lorica::cosmetic::Page<aven::mojom::Transparency>;

lorica::cosmetic::Policy CosmeticPolicy(const GURL& top) {
  const auto policy = SitePolicy(top);
  return {Settings().hiding ? lorica_stylesheet : nullptr, policy.ads,
          policy.trackers, policy.player_ads};
}

bool Paused(content::WebContents* contents, content::Page*) {
  auto* state = CosmeticPage::FromWebContents(contents);
  return state && state->ads_paused();
}
}  // namespace

bool AvenProtectNavigation(const GURL& url) {
  return url.SchemeIsHTTPOrHTTPS() && SitePolicy(url).trackers;
}

void AvenBeginPrivateProtection(content::BrowserContext* context) {
  if (AvenHideWebGLDebugInfo())
    lorica::fingerprint::Owner::BeginPrivate(context);
}

void AvenEndPrivateProtection(content::BrowserContext* context) {
  if (AvenHideWebGLDebugInfo())
    lorica::fingerprint::Owner::Close(context);
}

void AvenProtectionSpaceChanged(content::WebContents* contents) {
  lorica::fingerprint::Tab::PartitionChanged(contents);
}

namespace {
std::string ProtectionSpace(content::RenderFrameHost* frame) {
  const auto space = AvenSpaceNetworkOwner(frame);
  return space && space != INT64_MAX ? std::to_string(space) : std::string();
}

// Only synthetic headless fixtures receive boolean coverage evidence.
void BindingObserved(bool off_the_record, bool worker, bool child) {
  std::fprintf(stderr, "lorica-bound %d %d %d\n", off_the_record, worker,
               child);
}
}  // namespace

void AvenObserveProtection(content::WebContents* contents) {
  if (AvenHideWebGLDebugInfo()) {
    lorica::fingerprint::InstallCanvasResolver(
        &lorica::fingerprint::Tab::CanvasChoices);
    bool probe = LaunchOption("aven-smoke-headless") &&
                 LaunchOption("aven-smoke-cosmetic-only");
    lorica::fingerprint::Tab::CreateForWebContents(
        contents, ProtectionSpace, probe ? BindingObserved : nullptr);
  }
  CosmeticPage::CreateForWebContents(contents, &CosmeticPolicy);
}

bool AvenShouldFilterYouTubePlayerAds(content::NavigationHandle* handle) {
  const auto& url = handle->GetURL();
  auto* state = CosmeticPage::FromWebContents(handle->GetWebContents());
  if (state && state->AppliesTo(handle))
    return false;
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  return LoricaIsYouTubePlayerPage(url) && SitePolicy(url).player_ads;
}

AvenBlockedCounts AvenGetBlockedCounts(content::WebContents* contents) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  auto* data = contents ? BlockingCounts::GetForPage(contents->GetPrimaryPage())
                        : nullptr;
  if (!data)
    return {};
  return {data->counts.ads, data->counts.trackers, data->counts.requests};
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
  lorica::loader::Attach(frame, builder,
                         {lorica_matches, lorica_site_policy, Paused,
                          lorica_accept_aliases, lorica_aliases, true});
}

NSDictionary<NSString*, NSNumber*>* AvenFilterListStatus() {
  const auto status = lorica_list_status();
  return @{
    @"dnsAliases" : @(AvenDNSAliasesEnabled()),
    @"dnsForced" : @(LaunchOption("aven-dns-aliases")),
    @"webGLActive" : @(AvenHideWebGLDebugInfo()),
    @"webGLForced" : @(LaunchOption("aven-reduce-webgl")),
    @"revision" : @(lorica_revision()),
    @"supportsPacks" : @(lorica_packs_supported()),
    @"germany" : @(lorica_pack_revision(1)),
    @"italy" : @(lorica_pack_revision(8)),
    @"china" : @(lorica_pack_revision(16)),
    @"dutch" : @(lorica_pack_revision(32)),
    @"portuguese" : @(lorica_pack_revision(64)),
    @"spanish" : @(lorica_pack_revision(128)),
    @"cookie" : @(lorica_pack_revision(2)),
    @"suggested" : @(lorica_suggest_pack(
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
  return lorica_check_now();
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
      lorica_automatic_updates(![preference isKindOfClass:NSNumber.class] ||
                               [preference boolValue]);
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
  // The Rust worker never touches a WebContents. Re-resolve the open
  // documents with the current selection when a verified sheet arrives.
  lorica_select_packs(packs, ads, [] {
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
    if (url.is_valid() && lorica::Host(url) == host && value >= 1 &&
        value <= 3 && [exceptions[key] doubleValue] == value)
      next.exceptions[host] = value;
  }
  Settings() = std::move(next);
  CosmeticPage::PolicyChanged();
}
