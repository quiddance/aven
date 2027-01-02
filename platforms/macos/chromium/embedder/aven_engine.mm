#include "aven_embedder/aven_engine.h"
#include "aven_embedder/navigation_privacy.h"
#include "aven_embedder/site_privacy.h"
#include "aven_embedder/automatic_downloads.h"
#include "aven_embedder/content_fullscreen.h"
#include "aven_embedder/debugging_consent.h"
#include "aven_embedder/command_history.h"
#include "aven_embedder/import_history.h"
#include "aven_embedder/local_form_policy.h"
#include "aven_embedder/picture_in_picture.h"
#include "aven_embedder/reader_article.h"
#include "aven_embedder/page_screenshot.h"
#include "aven_embedder/full_page_capture.inc"
#include "aven_embedder/sidebar_playback.h"
#include "aven_embedder/site_script.h"
#include "aven_embedder/web_file_input.h"
#include "aven_embedder/web_prompt_text.h"
#include "aven_embedder/aven_network_browser.h"
#include "aven_embedder/aven_content_blocking.h"
#import "aven_embedder/aven_extensions.h"
#import "aven_embedder/aven_pdf.h"
#import <QuartzCore/QuartzCore.h>
#import "aven_embedder/AvenBridge.h"
#include "aven_embedder/aven_transparency.mojom.h"
#include "mojo/public/cpp/bindings/associated_remote.h"
#include "third_party/blink/public/common/associated_interfaces/associated_interface_provider.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <libproc.h>
#include <sys/resource.h>
#import <SecurityInterface/SFCertificatePanel.h>
#import <SecurityInterface/SFCertificateView.h>
#include <cmath>
#include <limits>
#include <map>
#include <cstdio>
#include <memory>
#include <set>
#include <algorithm>
#include <string>
#include <string_view>

#include "base/apple/bundle_locations.h"
#include "base/apple/foundation_util.h"
#include "base/barrier_callback.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "chrome/browser/affiliations/affiliation_service_factory.h"
#include "chrome/browser/extensions/extension_install_prompt_show_params.h"
#include "extensions/browser/install_prompt_data.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/password_manager/factories/profile_password_store_factory.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_database.h"
#include "components/history/core/browser/history_db_task.h"
#include "components/history/core/common/pref_names.h"
#include "components/password_manager/core/browser/import/password_importer.h"
#include "components/password_manager/core/browser/ui/saved_passwords_presenter.h"
#include "content/public/browser/storage_partition.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/cpp/constants.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/mojom/network_context.mojom.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "net/base/load_flags.h"
#include "net/http/http_util.h"
#include "net/url_request/redirect_info.h"
#include "mojo/public/cpp/bindings/callback_helpers.h"
#import <CommonCrypto/CommonDigest.h>
#import <WebKit/WKHTTPCookieStore.h>
#import <WebKit/WKWebsiteDataStore.h>
#include "base/strings/string_number_conversions.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "net/cookies/cookie_change_dispatcher.h"
#include "net/cookies/canonical_cookie.h"
#include "net/cookies/cookie_access_result.h"
#include "net/cookies/cookie_options.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"
#include "base/auto_reset.h"
#include "base/feature_list.h"
#include "chrome/common/chrome_paths_internal.h"
#include "base/command_line.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/supports_user_data.h"
#include "base/containers/span.h"
#include "chrome/browser/download/download_prefs.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/logging.h"
#include "base/memory/raw_ptr_exclusion.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/bind_post_task.h"
#include "base/json/string_escape.h"
#include "base/strings/string_util.h"
#include "base/strings/stringprintf.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/devtools/devtools_contents_resizing_strategy.h"
#include "chrome/browser/devtools/features.h"
#include "chrome/browser/devtools/devtools_ui_bindings.h"
#include "chrome/browser/download/download_core_service.h"
#include "chrome/browser/download/download_core_service_factory.h"
#include "chrome/browser/password_manager/chrome_password_manager_client.h"
#include "chrome/browser/platform_util.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/ssl/chrome_security_state_util.h"
#include "chrome/browser/ui/autofill/chrome_autofill_client.h"
#include "chrome/browser/autofill/personal_data_manager_factory.h"
#include "base/threading/sequence_bound.h"
#include "chrome/browser/webdata_services/web_data_service_factory.h"
#include "components/autofill/core/browser/webdata/autofill_webdata_service.h"
#include "components/autofill/core/browser/webdata/autofill_webdata_service_observer.h"
#include "components/password_manager/core/browser/password_store/password_store_change.h"
#include "components/autofill/core/browser/data_manager/personal_data_manager.h"
#include "components/autofill/core/browser/data_model/payments/credit_card.h"
#include "chrome/browser/ui/profiles/profile_picker.h"
#include "chrome/browser/profiles/profile_window.h"
#include "content/public/browser/webui_config_map.h"
#include "components/autofill/core/common/autofill_prefs.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_profile.h"
#include "components/autofill/core/browser/ui/addresses/autofill_address_util.h"
#include "chrome/browser/global_features.h"
#include "components/application_locale_storage/application_locale_storage.h"
#include "components/autofill/content/browser/content_autofill_driver.h"
#include "components/autofill/core/browser/autofill_field.h"
#include "components/autofill/core/browser/form_structure.h"
#include "components/autofill/core/browser/foundations/autofill_manager.h"
#include "components/password_manager/content/browser/content_password_manager_driver.h"
#include "components/password_manager/core/browser/password_form_cache.h"
#include "components/password_manager/core/browser/password_form_digest.h"
#include "components/password_manager/core/browser/password_store/password_store_consumer.h"
#include "components/password_manager/core/browser/password_store/password_store_interface.h"
#include "components/password_manager/core/browser/password_store/stored_credential.h"
#include "components/password_manager/core/browser/password_manager_interface.h"
#include "components/password_manager/core/browser/password_form_manager_for_ui.h"
#include "components/password_manager/core/common/password_manager_pref_names.h"
#include "chrome/common/pref_names.h"
#include "chrome/browser/external_protocol/external_protocol_handler.h"
#include "chrome/browser/ui/login/login_handler.h"
#include "components/password_manager/core/browser/http_auth_observer.h"
#include "components/url_formatter/elide_url.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "components/search_engines/template_url_service.h"
#include "components/search_engines/template_url_data.h"
#include "chrome/browser/subresource_filter/chrome_content_subresource_filter_web_contents_helper_factory.h"
#include "components/blocked_content/safe_browsing_triggered_popup_blocker.h"
#include "components/search_engines/search_engines_pref_names.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/content_settings/page_specific_content_settings_delegate.h"
#include "components/permissions/permission_request_manager.h"
#include "components/permissions/permission_request.h"
#include "components/permissions/permission_uma_constants.h"
#include "components/permissions/permission_util.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/media/webrtc/media_stream_capture_indicator.h"
#include "content/public/browser/media_session.h"
#include "content/browser/media/media_web_contents_observer.h"
#include "media/base/media_content_type.h"
#include "content/browser/web_contents/web_contents_impl.h"
#include "content/browser/renderer_host/render_widget_host_view_mac.h"
#include "content/browser/renderer_host/browser_compositor_view_mac.h"
#include "content/browser/renderer_host/delegated_frame_host.h"
#include "ui/gfx/ca_layer_params.h"
#include "ui/base/ime/text_input_type.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/peer_connection_tracker_host_observer.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "ui/compositor/compositor.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "ui/base/page_transition_types.h"
#include "media/media_buildflags.h"
#include "third_party/widevine/cdm/buildflags.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "content/public/browser/download_item_utils.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/file_select_listener.h"
#include "third_party/blink/public/common/input/web_input_event.h"
#include "third_party/blink/public/common/input/web_mouse_event.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#import "chrome/browser/app_controller_mac.h"
#include "chrome/browser/chrome_browser_main_extra_parts.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/file_select_helper.h"
#include "chrome/browser/history/history_service_factory.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/content/browser/history_context_helper.h"
#include "components/favicon_base/favicon_types.h"
#include "net/http/http_response_headers.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_destroyer.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/prefs/incognito_mode_prefs.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/browser_features.h"
#include <sys/stat.h>
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/browser_collection_observer.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "components/version_info/version_info.h"
#include "components/sessions/content/session_tab_helper.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/favicon/core/favicon_driver_observer.h"
#include "components/favicon/core/favicon_service.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/zoom/page_zoom.h"
#include "components/zoom/zoom_controller.h"
#include "components/zoom/zoom_observer.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/javascript_dialog_manager.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_entry_restore_context.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/common/content_features.h"
#include "content/public/common/stop_find_action.h"
#include "content/public/common/url_utils.h"
#include "net/base/net_errors.h"
#include "net/cert/x509_util_apple.h"
#include "ui/base/base_window.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/geometry/rect_conversions.h"
#include "ui/gfx/geometry/size_conversions.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/common/page_state/page_state.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"
#include "url/url_constants.h"
#include "ui/gfx/text_elider.h"

@class AVEngineImpl;
@class AVPageNativeHost;
class PageDelegate;
class AvenDownloads;

@interface AVSitePermissionRequest : NSObject <AVPermissionRequest>
@property(nonatomic, copy) NSString* origin;
@property(nonatomic, copy, nullable) NSString* embeddingOrigin;
@property(nonatomic, copy) NSString* message;
@property(nonatomic, copy) NSString* allowTitle;
@property(nonatomic, copy) NSString* blockTitle;
@property(nonatomic) BOOL allowsOnce;
@property(nonatomic) BOOL quiet;
@property(nonatomic, copy, nullable) void (^shown)(void);
@property(nonatomic, copy, nullable) void (^response)(AVPermissionDecision);
@end

@implementation AVSitePermissionRequest
@synthesize origin = _origin;
@synthesize embeddingOrigin = _embeddingOrigin;
@synthesize message = _message;
@synthesize allowTitle = _allowTitle;
@synthesize blockTitle = _blockTitle;
@synthesize allowsOnce = _allowsOnce;
@synthesize quiet = _quiet;
@synthesize shown = _shown;
@synthesize response = _response;
- (void)markShown {
  if (self.shown)
    self.shown();
}
- (void)respond:(AVPermissionDecision)decision {
  auto response = self.response;
  if (response)
    response(decision);
}
@end

@interface AVPageImpl : NSObject <AVPage> {
 @public
  NSString* _identifier;
  NSString* _profileID;
  NSString* _profileDocument;
  lorica::NavigationPrivacy _navigationPrivacy;
  base::ScopedClosureRunner _siteVisit;
  base::ScopedClosureRunner _siteDrain;
  NSString* _sitePreviewToken;
  NSURL* _openingURL;
  NSUInteger _openingModifiers;
  NSValue* _openingScreenPoint;
  BOOL _openedFromContextMenu;
  BOOL _openedFromPictureInPicture;
  NSString* _failure;
  __weak AVEngineImpl* _engine;
  std::unique_ptr<ScopedProfileKeepAlive> _profileKeepAlive;
  std::unique_ptr<content::WebContents> _contents;
  AVPageNativeHost* _nativeHost;
  NSView* _fullscreenHost;
  id _fullscreenResigned;
  NSAutoresizingMaskOptions _fullscreenAutoresizing;
  raw_ptr<content::WebContents> _devTools;
  std::string _pendingDevToolsPanel;
  BOOL _layingOut;
  std::unique_ptr<PageDelegate> _delegate;
  void (^_closeCompletion)(BOOL);
  BOOL _closing;
  BOOL _visible;
  BOOL _releasedPresentation;
  NSTimeInterval _hiddenSince;
  BOOL _deferredTrim;
  BOOL _trimmedSpares;
  uint64_t _extensionFocusOrder;
  BOOL _accessLocked;
  BOOL _audioMutedBeforeLock;
  BOOL _linkPreview;
  BOOL _pipBackground;
  BOOL _pipAutomatic;
  BOOL _pipDismissed;
  base::OneShotTimer _meetingVisibilityTimer;
  AVExtensions* _extensions;
  std::unique_ptr<password_manager::PasswordFormManagerForUI> _pendingPassword;
  __weak NSWindow* _passwordPrompt;
  uint64_t _passwordPromptGeneration;
  NSPoint _lastClick;
  NSUInteger _lastClickModifiers;
  base::TimeTicks _lastClickTime;
  std::u16string _findText;
  int _findRequestID;
  NSInteger _findMatchCount;
  NSInteger _findActiveMatch;
}
- (instancetype)initWithContents:(std::unique_ptr<content::WebContents>)contents
                         profile:(NSString*)profileID
                      identifier:(NSString*)identifier
                          engine:(AVEngineImpl*)engine;
@property(nonatomic, strong, nullable)
    AVSitePermissionRequest* permissionRequest;
- (void)notifyChange;
- (void)stopDeviceCapture;
- (void)applyTransparency;
- (NSString*)applyTransparencyBackgroundToFrame:(content::RenderFrameHost*)frame
                                            URL:(const GURL&)url;
- (void)applyTransparencyToFrame:(content::RenderFrameHost*)frame
                             URL:(const GURL&)url
                 forNextDocument:(BOOL)forNextDocument;
- (void)invalidate;
- (void)cancelPasswordPrompt;
- (void)updatePictureInPicture;
- (void)enterPictureInPictureAutomatically:(BOOL)automatic;
- (void)exitPictureInPicture;
- (void)activatePageHost;
- (void)activateFromPictureInPicture;
- (void)layoutContent;
- (BOOL)beginContentFullscreen:(NSString*)origin;
- (void)endContentFullscreen;
- (void)exitContentFullscreen:(id)sender;
- (void)updatePresentationRetention;
- (void)trimHiddenPresentationKeepingFrame:(BOOL)keepFrame;
- (void)presentationHostDetached;
@end

@interface AVPageNativeHost : NSView
@property(nonatomic, weak) AVPageImpl* page;
@property(nonatomic, weak) NSWindow* webAuthnSheet;
@property(nonatomic, readonly) NSUInteger geometryGeneration;
@property(nonatomic, copy) void (^invalidatePlatformPasskey)(void);
@end

@implementation AVPageNativeHost
@synthesize page = _page;
@synthesize webAuthnSheet = _webAuthnSheet;
@synthesize geometryGeneration = _geometryGeneration;
@synthesize invalidatePlatformPasskey = _invalidatePlatformPasskey;
- (BOOL)isFlipped {
  return YES;
}
- (void)setFrameSize:(NSSize)size {
  if (!NSEqualSizes(self.frame.size, size))
    ++_geometryGeneration;
  [super setFrameSize:size];
  [self.page layoutContent];
}
- (void)viewWillMoveToWindow:(NSWindow*)newWindow {
  if (self.window != newWindow && self.invalidatePlatformPasskey)
    self.invalidatePlatformPasskey();
  NSWindow* sheet = self.webAuthnSheet;
  if (sheet && self.window != newWindow && sheet.sheetParent == self.window)
    [self.window endSheet:sheet returnCode:NSModalResponseCancel];
  [super viewWillMoveToWindow:newWindow];
}
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  ++_geometryGeneration;
  [self.page layoutContent];
  if (!self.window)
    [self.page presentationHostDetached];
}
@end

namespace {
bool PageCompositorHasFrame(content::BrowserCompositorMac* compositor) {
  const auto* params =
      compositor ? compositor->GetLastCALayerParams() : nullptr;
  return params && !params->IsEmpty();
}

bool PageHostContainsFirstResponder(NSView* host) {
  NSResponder* responder = host.window.firstResponder;
  return responder &&
         (responder == host || ([responder isKindOfClass:[NSView class]] &&
                                [(NSView*)responder isDescendantOf:host]));
}
std::string ProfileStorageKey(NSString* identifier) {
  NSUUID* uuid = [[NSUUID alloc] initWithUUIDString:identifier];
  return uuid ? base::SysNSStringToUTF8(uuid.UUIDString) : std::string();
}
const char kProfileStorageLifetimeKey = 0;
class ProfileStorageLifetime final : public base::SupportsUserData::Data {
 public:
  explicit ProfileStorageLifetime(std::shared_ptr<bool> destroyed)
      : destroyed_(std::move(destroyed)) {}
  ~ProfileStorageLifetime() override {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<bool> destroyed) { *destroyed = true; },
            destroyed_));
  }

 private:
  std::shared_ptr<bool> destroyed_;
};

bool ProfileStorageFilesClosed(const std::vector<base::FilePath>& paths) {
  std::vector<pid_t> processes(4096);
  errno = 0;
  const int size = proc_listchildpids(getpid(), processes.data(),
                                      processes.size() * sizeof(pid_t));
  if (size < 0 || (size == 0 && errno != 0) ||
      static_cast<size_t>(size) >= processes.size() * sizeof(pid_t))
    return false;
  processes.resize(size / sizeof(pid_t));
  processes.push_back(getpid());
  for (pid_t process : processes) {
    errno = 0;
    const int needed = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nullptr, 0);
    if (needed <= 0) {
      if (errno == 0 || errno == ESRCH)
        continue;
      return false;
    }
    if (needed > 1024 * 1024)
      return false;
    std::vector<proc_fdinfo> descriptors(needed / sizeof(proc_fdinfo) + 64);
    const int used =
        proc_pidinfo(process, PROC_PIDLISTFDS, 0, descriptors.data(),
                     descriptors.size() * sizeof(proc_fdinfo));
    if (used <= 0) {
      if (kill(process, 0) != 0 && errno == ESRCH)
        continue;
      return false;
    }
    if (static_cast<size_t>(used) >= descriptors.size() * sizeof(proc_fdinfo))
      return false;
    descriptors.resize(used / sizeof(proc_fdinfo));
    for (const auto& descriptor : descriptors) {
      if (descriptor.proc_fdtype != PROX_FDTYPE_VNODE)
        continue;
      vnode_fdinfowithpath file = {};
      errno = 0;
      if (proc_pidfdinfo(process, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO,
                         &file, sizeof(file)) != sizeof(file)) {
        if (errno == EBADF || errno == ESRCH || errno == EINVAL)
          continue;
        return false;
      }
      const auto name = base::span(file.pvip.vip_path);
      const auto end = std::ranges::find(name, '\0');
      if (end == name.end())
        return false;
      const std::string path(name.begin(), end);
      for (const auto& root : paths) {
        if (path == root.value() || path.starts_with(root.value() + "/"))
          return false;
      }
    }
  }
  return true;
}
}  // namespace

struct AvenNativeRequest {
  std::unique_ptr<network::SimpleURLLoader> loader;
  mojo::Remote<network::mojom::URLLoaderFactory> factory;
  __strong id operation;
  std::string profile_key;
  void (^completion)(NSData*, NSInteger, NSDictionary<NSString*, NSString*>*, NSURL*, NSString*);
  ~AvenNativeRequest() {
    if (completion) completion(nil, 0, @{}, nil, @"The network request was cancelled.");
  }
};

namespace {
class AvenRemovalMonitor;
}
@interface AVEngineImpl : NSObject <AVEngine> {
 @public
  NSMutableDictionary<NSString*, AVPageImpl*>* _pages;
  NSHashTable<AVPDFPreviewImpl*>* _pdfPreviews;
  AVSpaceNetworks* _networks;
  std::map<std::string, std::unique_ptr<AvenNativeRequest>> _networkRequests;
  NSDictionary<NSString*, NSString*>* _transparencyStyles;
  NSDictionary<NSString*, NSString*>* _transparencyOverrides;
  NSSet<NSString*>* _opaqueStyleHosts;
  std::map<std::string, std::unique_ptr<AvenDownloads>> _downloads;
  std::map<std::string, std::unique_ptr<ScopedProfileKeepAlive>> _profiles;
  std::map<std::string, std::unique_ptr<AvenRemovalMonitor>> _removalMonitors;
  std::map<std::string, uint64_t> _encryptedProfiles;
  std::map<std::string, uint64_t> _profileEpochs;
  std::map<std::string, size_t> _profileOperations;
  std::set<std::string> _extensionImports;
  std::map<std::string, std::shared_ptr<bool>> _profileDestructions;
  raw_ptr<Profile> _privateProfile;
  std::unique_ptr<ScopedProfileKeepAlive> _privateParentKeepAlive;
  NSString* _privateProfileID;
  AVEngineImpl* _privateSession;
  __weak AVEngineImpl* _regularEngine;
  base::CancelableTaskTracker _historyTasks;
  BOOL _shuttingDown;
  BOOL _reportedDebugging;
  BOOL _reportedDebuggingAllowed;
  NSString* _reportedDebuggingAddress;
  BOOL _visibilityUpdatePending;
  aven::DebuggingConsent _debuggingConsent;
  __weak NSWindow* _debuggingSheet;
  PrefChangeRegistrar _debuggingPreferences;
  NSTimer* _debuggingTimer;
  NSTimer* _presentationTimer;
  dispatch_source_t _memoryPressure;
}
@property(nonatomic, weak) id<AVEngineEvents> eventSink;
- (BOOL)debuggingListenerEnabled;
- (void)reportDebuggingState;
- (void)schedulePresentationTrim:(NSTimeInterval)delay;
- (void)trimPresentationsUnderPressure:(BOOL)pressure;
- (AVPageImpl*)adoptContents:(std::unique_ptr<content::WebContents>)contents
                     profile:(NSString*)profileID
                      opener:(NSString*)opener
                  foreground:(BOOL)foreground
                         URL:(const GURL&)url
                   modifiers:(NSUInteger)modifiers
                 contextMenu:(BOOL)contextMenu
                      source:(content::WebContents*)source;
- (void)watchProfile:(Profile*)profile identifier:(NSString*)identifier;
- (void)withBrowserProfile:(NSString*)profileID
                     ready:(void (^)(Profile*, NSString*))ready;
- (BOOL)canLoadProfile:(NSString*)identifier;
- (id)beginProfileOperation:(NSString*)identifier;
- (void)endProfileOperation:(NSString*)identifier;
- (void)finishSealingProfile:(NSString*)identifier
                    deadline:(base::TimeTicks)deadline
                  completion:(void (^)(NSString*))completion;
- (instancetype)initWithPrivateProfile:(Profile*)profile
                            identifier:(NSString*)identifier
                                parent:(AVEngineImpl*)parent;
- (void)createPage:(NSString*)identifier
       withProfile:(Profile*)profile
         profileID:(NSString*)profileID
        completion:(void (^)(id<AVPage>, NSString*))completion;
- (void)shutdown;
@end

@interface AVProfileOperation : NSObject
@property(nonatomic, weak) AVEngineImpl* owner;
@property(nonatomic, copy) NSString* identifier;
@end
@implementation AVProfileOperation
@synthesize owner = _owner;
@synthesize identifier = _identifier;
- (void)dealloc {
  __weak AVEngineImpl* owner = _owner;
  NSString* identifier = _identifier;
  dispatch_async(dispatch_get_main_queue(), ^{
    [owner endProfileOperation:identifier];
  });
}
@end

namespace {

bool IsBrowserNavigationURL(const GURL& url) {
  if (!url.is_valid())
    return false;
  if (url.SchemeIs("view-source")) {
    GURL source(url.GetContent());
    return source.is_valid() &&
           (source.SchemeIsHTTPOrHTTPS() || source.SchemeIsFile());
  }
  return url.SchemeIsHTTPOrHTTPS() || url.SchemeIsFile() ||
         url.SchemeIs("chrome") || url.SchemeIs("chrome-untrusted") ||
         url.SchemeIs("devtools") || url.spec() == "about:blank";
}

bool IsPrivateInternalURL(const GURL& url) {
  return url.SchemeIs("chrome") || url.SchemeIs("chrome-untrusted") ||
         url.SchemeIs("devtools");
}

bool IsChromiumProfileURL(const GURL& url) {
  if (!url.SchemeIs("chrome") && !url.SchemeIs("chrome-untrusted"))
    return false;
  if (url.host().starts_with("profile-"))
    return true;
  if (url.host() != "settings")
    return false;
  for (std::string_view path :
       {"/people", "/manageProfile", "/account", "/googleServices",
        "/syncSetup", "/signOut", "/importData"}) {
    if (url.path() == path || url.path().starts_with(std::string(path) + "/"))
      return true;
  }
  return false;
}

void ClearLinkPreviewZoom(content::RenderFrameHost* frame) {
  content::HostZoomMap::Get(frame->GetSiteInstance())
      ->ClearTemporaryZoomLevel(frame->GetGlobalId());
}

NSWindow* (*show_web_prompt_ui)(NSWindow*,
                                NSString*,
                                NSString*,
                                NSString*,
                                NSString*,
                                NSString*,
                                NSString*,
                                BOOL,
                                BOOL,
                                void (^)(NSString*)) = nullptr;
NSWindow* (*show_external_application_prompt_ui)(
    NSWindow*, NSString*, NSString*, BOOL, void (^)(BOOL, BOOL)) = nullptr;
NSWindow* (*show_authentication_prompt_ui)(
    NSWindow*, NSString*, NSString*, void (^)(NSString*, NSString*)) = nullptr;
void (*fill_authentication_prompt_ui)(NSWindow*, NSString*, NSString*) = nullptr;

// A blob or initial blank popup may share its opener's web storage. Count
// the actual nonopaque origin without granting those pages site controls.
GURL VisitOrigin(content::WebContents* contents) {
  auto* frame = contents->GetPrimaryMainFrame();
  if (!frame || frame->IsErrorDocument())
    return {};
  // A response sandbox can make the origin opaque, but the top-level
  // HTTP page still counts as a visit to the displayed site.
  const auto& url = frame->GetLastCommittedURL();
  if (url.SchemeIsHTTPOrHTTPS())
    return url;
  const auto& origin = frame->GetLastCommittedOrigin();
  return origin.opaque() ? GURL() : origin.GetURL();
}

NSString* DialogOrigin(content::RenderFrameHost* frame) {
  if (!frame || frame->GetLastCommittedOrigin().opaque())
    return @"This page";
  return base::SysUTF8ToNSString(frame->GetLastCommittedOrigin().Serialize());
}

class PageDialogs : public content::JavaScriptDialogManager {
 public:
  void RunJavaScriptDialog(content::WebContents* contents,
                           content::RenderFrameHost* frame,
                           content::JavaScriptDialogType type,
                           const std::u16string& message,
                           const std::u16string& default_prompt,
                           DialogClosedCallback callback,
                           bool* suppressed) override {
    *suppressed = false;
    const aven::WebPromptText text(message, default_prompt);
    Present(contents, @"Website message", base::SysUTF16ToNSString(text.body),
            DialogOrigin(frame),
            type == content::JAVASCRIPT_DIALOG_TYPE_PROMPT
                ? base::SysUTF16ToNSString(text.response)
                : nil,
            @"OK",
            type == content::JAVASCRIPT_DIALOG_TYPE_ALERT ? nil : @"Cancel", NO,
            std::move(callback));
  }

  void RunBeforeUnloadDialog(content::WebContents* contents,
                             content::RenderFrameHost* frame,
                             bool is_reload,
                             DialogClosedCallback callback) override {
    Present(contents, is_reload ? @"Reload this page?" : @"Leave this page?",
            @"Changes you made may not be saved.", DialogOrigin(frame), nil,
            is_reload ? @"Reload" : @"Leave", @"Stay", YES,
            std::move(callback));
  }

  void CancelDialogs(content::WebContents*, bool) override {
    NSWindow* sheet = state_->sheet;
    [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseCancel];
  }

 private:
  void Present(content::WebContents* contents,
               NSString* title,
               NSString* message,
               NSString* origin,
               NSString* default_input,
               NSString* accept,
               NSString* cancel,
               BOOL destructive,
               DialogClosedCallback callback) {
    NSWindow* window = contents->GetNativeView().GetNativeNSView().window;
    if (!window || state_->sheet || window.attachedSheet) {
      std::move(callback).Run(false, std::u16string());
      return;
    }
    auto state = state_;
    auto reply = std::make_shared<DialogClosedCallback>(std::move(callback));
    auto complete = ^(NSString* answer) {
      state->sheet = nil;
      std::move(*reply).Run(
          answer != nil,
          answer ? base::SysNSStringToUTF16(answer) : std::u16string());
    };
    if (show_web_prompt_ui) {
      state->sheet =
          show_web_prompt_ui(window, title, message, origin, default_input,
                             accept, cancel, destructive, NO, complete);
      return;
    }

    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText =
        [NSString stringWithFormat:@"%@\n\n%@", origin, message];
    [alert addButtonWithTitle:accept];
    if (cancel)
      [alert addButtonWithTitle:cancel];
    if (destructive && cancel) {
      alert.buttons[0].keyEquivalent = @"";
      alert.buttons[1].keyEquivalent = @"\r";
    }
    NSTextField* input = nil;
    if (default_input) {
      input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
      input.stringValue = default_input;
      alert.accessoryView = input;
    }
    state->sheet = alert.window;
    [alert beginSheetModalForWindow:window
                  completionHandler:^(NSModalResponse response) {
                    NSString* text = input ? input.stringValue : @"";
                    complete(response == NSAlertFirstButtonReturn ? text : nil);
                  }];
  }
  struct DialogState {
    __strong NSWindow* sheet = nil;
  };
  std::shared_ptr<DialogState> state_ = std::make_shared<DialogState>();
};

}  // namespace

class PageDelegate : public content::WebContentsObserver,
                     public content::WebContentsDelegate,
                     public favicon::FaviconDriverObserver,
                     public zoom::ZoomObserver,
                     public content::PeerConnectionTrackerHostObserver,
                     public media_session::mojom::MediaSessionObserver {
 public:
  using content::WebContentsObserver::BeforeUnloadFired;
  explicit PageDelegate(AVPageImpl* page)
      : content::WebContentsObserver(page->_contents.get()), page_(page) {
    AvenObserveProtection(web_contents());
    favicon::ContentFaviconDriver::FromWebContents(web_contents())
        ->AddObserver(this);
    zoom::ZoomController::FromWebContents(web_contents())->AddObserver(this);
    content::MediaSession::Get(web_contents())
        ->AddObserver(media_receiver_.BindNewPipeAndPassRemote());
  }
  ~PageDelegate() override {
    if (history_url_.is_valid()) {
      if (auto* service = HistoryService())
        service->ClearCachedDataForContextID(
            history::ContextIDForWebContents(web_contents()));
    }
    favicon::ContentFaviconDriver::FromWebContents(web_contents())
        ->RemoveObserver(this);
    if (auto* zoom = zoom::ZoomController::FromWebContents(web_contents()))
      zoom->RemoveObserver(this);
    dialogs_.CancelDialogs(web_contents(), true);
  }

  bool HasAction(media_session::mojom::MediaSessionAction action) const {
    return aven::HasMediaAction(web_contents(), action);
  }
  void CancelDialogsForLock() { dialogs_.CancelDialogs(web_contents(), true); }
  bool HasActiveMedia() const {
    return aven::HasActiveMedia(web_contents(), playback_.playing());
  }
  bool IsMeeting() const {
    return aven::IsMediaMeeting(web_contents(), playback_.playing(),
                                connections_);
  }
  void OnPeerConnectionUpdated(content::GlobalRenderFrameHostId frame,
                               int lid,
                               const std::string& type,
                               const std::string& value) override {
    auto* host = content::RenderFrameHost::FromID(frame);
    if (!host ||
        content::WebContents::FromRenderFrameHost(host) != web_contents())
      return;
    const bool was_meeting = IsMeeting();
    aven::UpdateMeetingPeer(connections_, frame, lid, type, value);
    if (was_meeting != IsMeeting())
      [page_ notifyChange];
  }
  void OnPeerConnectionRemoved(content::GlobalRenderFrameHostId frame,
                               int lid) override {
    const bool was_meeting = IsMeeting();
    connections_.erase({frame, lid});
    if (was_meeting != IsMeeting())
      [page_ notifyChange];
  }
  void RenderFrameDeleted(content::RenderFrameHost* host) override {
    std::erase_if(connections_, [host](const auto& item) {
      return item.first == host->GetGlobalId();
    });
    playback_.FrameDeleted(host->GetGlobalId());
    [page_ notifyChange];
  }
  void MediaStartedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id) override {
    playback_.Start(info, id);
    [page_ notifyChange];
  }
  void MediaStoppedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id,
                           MediaStoppedReason reason) override {
    playback_.Stop(id, reason);
    [page_ notifyChange];
  }
  void MediaMetadataChanged(const MediaPlayerInfo& info,
                            const content::MediaPlayerId& id) override {
    playback_.Metadata(info, id);
    [page_ notifyChange];
  }
  void MediaMutedStatusChanged(const content::MediaPlayerId& id,
                               bool muted) override {
    playback_.Mute(id, muted);
    [page_ notifyChange];
  }
  void MediaEffectivelyFullscreenChanged(bool) override {
    [page_ notifyChange];
  }
  bool CanEnterFullscreenModeForTab(content::RenderFrameHost* frame) override {
    AVPageImpl* page = page_;
    if (!page || page->_closing || page->_accessLocked || page->_linkPreview ||
        !page->_visible)
      return false;
    NSView* host = page->_fullscreenHost ?: page->_nativeHost;
    NSWindow* window = host.window;
    return fullscreen_.CanEnter(frame, this,
                                window.isKeyWindow && !window.attachedSheet &&
                                    window.screen &&
                                    !host.isHiddenOrHasHiddenAncestor);
  }
  void EnterFullscreenModeForTab(
      content::RenderFrameHost* frame,
      const blink::mojom::FullscreenOptions&) override {
    AVPageImpl* page = page_;
    const auto request = frame->GetWeakDocumentPtr();
    const auto session = fullscreen_.session();
    const bool eligible = CanEnterFullscreenModeForTab(frame);
    if (!session || request.AsRenderFrameHostIfValid() != frame)
      return;
    if (!eligible) {
      fullscreen_.RejectGranted(request, this);
      return;
    }
    if (fullscreen_.active())
      return;
    __weak AVPageImpl* weak_page = page;
    const bool started = fullscreen_.Begin(
        frame, this, true, base::BindRepeating(^(const std::string& origin) {
          AVPageImpl* owner = weak_page;
          if (!owner)
            return;
          NSButton* exit = base::apple::ObjCCast<NSButton>(
              owner->_fullscreenHost.subviews.lastObject);
          exit.title =
              [NSString stringWithFormat:@"%@ — Exit Full Screen (Esc)",
                                         base::SysUTF8ToNSString(origin)];
          exit.toolTip = exit.title;
        }),
        base::BindOnce(^{
          [weak_page endContentFullscreen];
        }));
    if (!started || !session)
      return;
    fullscreen_.MoveToFullscreen([&] {
      return [page
          beginContentFullscreen:base::SysUTF8ToNSString(fullscreen_.origin())];
    });
  }
  void ExitFullscreenModeForTab(content::WebContents* source) override {
    fullscreen_.End(source);
  }
  bool IsFullscreenForTabOrPending(
      const content::WebContents* source) override {
    return fullscreen_.Owns(source);
  }
  void ExitContentFullscreen() { fullscreen_.Exit(); }
  void MediaDestroyed(const content::MediaPlayerId& id) override {
    playback_.Destroy(id);
    [page_ notifyChange];
  }
  AVMediaKind MediaKind() const {
    using Kind = aven::SidebarPlayers::Kind;
    switch (playback_.MediaKind(web_contents(), IsMeeting())) {
      case Kind::kNone:
        return AVMediaKindNone;
      case Kind::kAudio:
        return AVMediaKindAudio;
      case Kind::kVideo:
        return AVMediaKindVideo;
    }
  }
  std::optional<bool> SidebarMediaPlaying() const {
    return playback_.Playing(web_contents());
  }
  void OnAudioStateChanged(bool) override { [page_ notifyChange]; }
  void DidUpdateAudioMutingState(bool) override { [page_ notifyChange]; }
  void MediaSessionInfoChanged(
      media_session::mojom::MediaSessionInfoPtr) override {
    [page_ notifyChange];
  }
  void MediaSessionActionsChanged(
      const std::vector<media_session::mojom::MediaSessionAction>&) override {
    [page_ notifyChange];
  }
  void MediaSessionMetadataChanged(
      const std::optional<media_session::MediaMetadata>&) override {}
  void MediaSessionImagesChanged(
      const base::flat_map<media_session::mojom::MediaSessionImageType,
                           std::vector<media_session::MediaImage>>&) override {}
  void MediaSessionPositionChanged(
      const std::optional<media_session::MediaPosition>&) override {}
  bool EnterPlayingVideoPictureInPicture() {
    const auto candidate = playback_.Video(web_contents());
    return candidate && aven::EnterPlayingVideo(web_contents(), *candidate);
  }
  bool CanTogglePlayback(bool playing) const {
    return playback_.CanToggle(web_contents(), playing);
  }
  void TogglePlayback(bool playing) {
    playback_.Toggle(web_contents(), playing);
  }
  bool IsPictureInPictureEnabled() const override {
    return !page_->_linkPreview && !page_->_accessLocked;
  }
  content::PictureInPictureResult EnterPictureInPicture(
      content::WebContents* contents) override {
    if (page_->_linkPreview || page_->_accessLocked)
      return content::PictureInPictureResult::kNotSupported;
    return aven::EnterVideoPicture(contents);
  }
  void ExitPictureInPicture() override {
    aven::DeferPictureExit(web_contents());
  }
  void MediaPictureInPictureChanged(bool active) override {
    // Automatic entry can finish after the user has already returned.
    // Wait until Chromium has finished updating its PiP controller.
    if (active && page_->_pipAutomatic) {
      __weak AVPageImpl* weakPage = page_;
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakPage updatePictureInPicture];
      });
    }
    if (!active && page_->_pipBackground)
      page_->_pipDismissed = YES;
    [page_ notifyChange];
  }
  void ActivateContents(content::WebContents*) override {
    AVPageImpl* page = page_;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (page && page->_contents)
        [page activatePageHost];
    });
  }

  void OnFaviconUpdated(favicon::FaviconDriver*,
                        NotificationIconType,
                        const GURL&,
                        bool,
                        const gfx::Image&) override {
    [page_ notifyChange];
  }

  void OnZoomChanged(
      const zoom::ZoomController::ZoomChangedEventData&) override {
    [page_ notifyChange];
  }
  void OnZoomControllerDestroyed(zoom::ZoomController* controller) override {
    controller->RemoveObserver(this);
  }
  void DidReceiveFindReply(int request_id,
                           int number_of_matches,
                           const gfx::Rect&,
                           int active_match_ordinal,
                           bool) override {
    AVPageImpl* page = page_;
    if (!page || request_id != page->_findRequestID)
      return;
    if (number_of_matches >= 0)
      page->_findMatchCount = number_of_matches;
    if (number_of_matches == 0)
      page->_findActiveMatch = 0;
    if (active_match_ordinal >= 0)
      page->_findActiveMatch = active_match_ordinal;
    [page notifyChange];
  }

  bool PreHandleMouseEvent(content::WebContents*,
                           const blink::WebMouseEvent& event) override {
    if (event.GetType() == blink::WebInputEvent::Type::kMouseDown ||
        event.GetType() == blink::WebInputEvent::Type::kMouseUp) {
      const int flags = event.GetModifiers();
      activation_modifiers_ = 0;
      if (flags & blink::WebInputEvent::kShiftKey)
        activation_modifiers_ |= NSEventModifierFlagShift;
      if (flags & blink::WebInputEvent::kControlKey)
        activation_modifiers_ |= NSEventModifierFlagControl;
      if (flags & blink::WebInputEvent::kAltKey)
        activation_modifiers_ |= NSEventModifierFlagOption;
      if (flags & blink::WebInputEvent::kMetaKey)
        activation_modifiers_ |= NSEventModifierFlagCommand;
    }
    if (event.GetType() == blink::WebInputEvent::Type::kMouseDown) {
      page_->_lastClick = NSEvent.mouseLocation;
      page_->_lastClickModifiers = activation_modifiers_;
      page_->_lastClickTime = base::TimeTicks::Now();
    }
    return false;
  }
  void DidStartLoading() override {
    page_->_failure = nil;
    [page_ notifyChange];
  }
  void OnWebContentsFocused(content::RenderWidgetHost*) override {
    __weak AVPageImpl* weak_page = page_;
    // AppKit can be updating the responder while Chromium reports focus.
    dispatch_async(dispatch_get_main_queue(), ^{
      AVPageImpl* page = weak_page;
      NSView* host = page.nativeView;
      if (host.window.isKeyWindow && PageHostContainsFirstResponder(host)) {
        [page->_engine.eventSink pageDidFocus:page.identifier];
      }
    });
  }
  void DocumentOnLoadCompletedInPrimaryMainFrame() override {
    AVPageImpl* page = page_;
    if (!page)
      return;
    id<AVEngineEvents> sink = page->_engine.eventSink;
    if (![sink
            respondsToSelector:@selector(approvedSiteScript:origin:profile:)])
      return;
    NSString* origin = page.siteScriptOrigin;
    if (!origin)
      return;
    auto document = web_contents()->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    NSString* code = [sink approvedSiteScript:page
                                       origin:origin
                                      profile:page->_profileID];
    if (code.length && [page.siteScriptOrigin isEqual:origin]) {
      aven::site_script::Run(*web_contents(), document,
                             base::SysNSStringToUTF8(origin),
                             base::SysNSStringToUTF16(code));
    }
  }

  void DidStopLoading() override {
    TitleWasSet(web_contents()->GetController().GetLastCommittedEntry());
  }
  void DidStartNavigation(content::NavigationHandle* handle) override {
    page_->_navigationPrivacy.Start(*handle);
    if (handle->IsInPrimaryMainFrame() && !handle->IsSameDocument()) {
      page_->_meetingVisibilityTimer.Stop();
      UpdateTargetURL(web_contents(), GURL());
      [page_ cancelPasswordPrompt];
      if (page_->_sitePreviewToken) {
        [page_ applyTransparencyToFrame:web_contents()->GetPrimaryMainFrame()
                                    URL:web_contents()->GetLastCommittedURL()
                        forNextDocument:NO];
      }
      [page_ applyTransparencyBackgroundToFrame:web_contents()
                                                    ->GetPrimaryMainFrame()
                                            URL:handle->GetURL()];
    }
  }
  void DidRedirectNavigation(content::NavigationHandle* handle) override {
    if (handle->IsInPrimaryMainFrame()) {
      [page_ applyTransparencyBackgroundToFrame:web_contents()
                                                    ->GetPrimaryMainFrame()
                                            URL:handle->GetURL()];
    }
  }
  void ReadyToCommitNavigation(content::NavigationHandle* handle) override {
    if (handle->IsInPrimaryMainFrame()) {
      [page_ applyTransparencyToFrame:handle->GetRenderFrameHost()
                                  URL:handle->GetURL()
                      forNextDocument:!handle->IsPageActivation()];
      auto* frame = handle->GetRenderFrameHost();
      if (!handle->IsPageActivation() && frame->IsRenderFrameLive()) {
        mojo::AssociatedRemote<aven::mojom::Transparency> receiver;
        frame->GetRemoteAssociatedInterfaces()->GetInterface(&receiver);
        receiver->SetPlayerAdFilteringForNextDocument(
            AvenShouldFilterYouTubePlayerAds(handle));
      }
    }
  }
  void RenderFrameHostChanged(content::RenderFrameHost* old_frame,
                              content::RenderFrameHost* new_frame) override {
    if (AVPageImpl* page = page_;
        page && page->_linkPreview && old_frame && !old_frame->GetParent()) {
      ClearLinkPreviewZoom(old_frame);
    }
  }
  void RenderViewReady() override {
    [page_ applyTransparency];
    [page_ updatePresentationRetention];
  }
  void LoadProgressChanged(double) override { [page_ notifyChange]; }
  void DidChangeVisibleSecurityState() override { [page_ notifyChange]; }
  history::HistoryService* HistoryService() const {
    auto* profile =
        Profile::FromBrowserContext(web_contents()->GetBrowserContext());
    return profile->IsOffTheRecord()
               ? nullptr
               : HistoryServiceFactory::GetForProfile(
                     profile, ServiceAccessType::IMPLICIT_ACCESS);
  }
  bool RecordVisit(const GURL& url, const std::u16string& title) {
    id<AVEngineEvents> sink = page_->_engine.eventSink;
    if (![sink respondsToSelector:
                   @selector(recordProfileVisit:title:visited:page:profile:)] ||
        !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
        url.has_password() || url.spec().size() > 16384 ||
        page_->_accessLocked ||
        Profile::FromBrowserContext(web_contents()->GetBrowserContext())
            ->GetPrefs()
            ->GetBoolean(prefs::kSavingBrowserHistoryDisabled))
      return false;
    NSURL* address = [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())];
    return address &&
           [sink recordProfileVisit:address
                              title:base::SysUTF16ToNSString(
                                        title.substr(0, 2048))
                            visited:visit_time_.InSecondsFSinceUnixEpoch()
                               page:page_
                            profile:page_->_profileID];
  }
  void TitleWasSet(content::NavigationEntry* entry) override {
    if (entry && history_url_ == entry->GetVirtualURL()) {
      if (profile_visit_)
        RecordVisit(history_url_, entry->GetTitleForDisplay());
      else if (auto* service = HistoryService())
        service->SetPageTitle(history_url_, entry->GetTitleForDisplay());
    }
    [page_ notifyChange];
  }
  void DidFinishNavigation(content::NavigationHandle* handle) override {
    auto history_chain = page_->_navigationPrivacy.Finish(*handle);
    if (handle->IsInPrimaryMainFrame() && handle->HasCommitted()) {
      if (!handle->IsSameDocument())
        AvenClearPDFController(web_contents());
      if (page_->_linkPreview && !handle->IsSameDocument()) {
        auto* frame = handle->GetRenderFrameHost();
        content::HostZoomMap::Get(frame->GetSiteInstance())
            ->SetTemporaryZoomLevel(frame->GetGlobalId(),
                                    blink::ZoomFactorToZoomLevel(0.4));
      }
      if (!handle->IsSameDocument()) {
        auto* profile =
            Profile::FromBrowserContext(web_contents()->GetBrowserContext());
        page_->_siteVisit =
            lorica::privacy::Enter(profile, VisitOrigin(web_contents()));
      }
      page_->_profileDocument = NSUUID.UUID.UUIDString;
      history_url_ = GURL();
      const GURL& url = handle->GetURL();
      if (!page_->_linkPreview && !handle->IsErrorPage() &&
          handle->ShouldUpdateHistory() &&
          (url.SchemeIsHTTPOrHTTPS() || url.SchemeIsFile())) {
        if (auto* service = HistoryService()) {
          auto* entry = web_contents()->GetController().GetLastCommittedEntry();
          const int response_code =
              handle->GetResponseHeaders()
                  ? handle->GetResponseHeaders()->response_code()
                  : 0;
          const auto transition = handle->GetPageTransition();
          const bool hidden = !ui::PageTransitionIsMainFrame(transition) ||
                              (response_code >= 400 && response_code < 600);
          history_url_ = url;
          visit_time_ = entry->GetTimestamp();
          profile_visit_ =
              !hidden && RecordVisit(url, entry->GetTitleForDisplay());
          if (!profile_visit_) {
            service->AddPage(history::HistoryAddPageArgs(
                url, entry->GetTimestamp(),
                history::ContextIDForWebContents(web_contents()),
                entry->GetUniqueID(), /*local_navigation_id=*/std::nullopt,
                handle->GetReferrer().url, history_chain, transition, hidden,
                history::SOURCE_BROWSED,
                response_code == 404
                    ? history::VisitResponseCodeCategory::k404
                    : history::VisitResponseCodeCategory::kNot404,
                handle->DidReplaceEntry(),
                /*consider_for_ntp_most_visited=*/true));
            if (handle->IsSameDocument() ||
                handle->GetReloadType() != content::ReloadType::NONE)
              service->SetPageTitle(url, web_contents()->GetTitle());
          }
        }
      }
      [page_ applyTransparencyToFrame:handle->GetRenderFrameHost()
                                  URL:handle->GetURL()
                      forNextDocument:NO];
    }
    if (handle->IsInPrimaryMainFrame() && handle->HasCommitted() &&
        !handle->IsSameDocument()) {
      connections_.clear();
      ClearMediaPlayers();
      [page_ exitPictureInPicture];
      [page_ stopFinding];
    }
    if (handle->IsInPrimaryMainFrame() && handle->IsErrorPage())
      page_->_failure = base::SysUTF8ToNSString(
          net::ErrorToString(handle->GetNetErrorCode()));
    [page_ notifyChange];
  }
  void PrimaryMainFrameRenderProcessGone(
      base::TerminationStatus status) override {
    fullscreen_.End(web_contents());
    const auto now = base::TimeTicks::Now().since_origin().InMilliseconds();
    std::fprintf(
        stderr,
        "AVEN_PERF {\"name\":\"renderer.exit.status.%d.code.%d.visible.%d."
        "closing.%d.locked.%d\",\"start\":%lld,\"end\":%lld,\"ms\":0,\"pid\":%"
        "d}\n",
        static_cast<int>(status), web_contents()->GetCrashedErrorCode(),
        static_cast<int>(page_->_visible), static_cast<int>(page_->_closing),
        static_cast<int>(page_->_accessLocked), static_cast<long long>(now),
        static_cast<long long>(now), getpid());
    [page_ cancelPasswordPrompt];
    connections_.clear();
    ClearMediaPlayers();
    [page_ exitPictureInPicture];
    page_->_failure = @"The page's renderer stopped. Reload to try again.";
    [page_ notifyChange];
  }
  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes flags) override {
    // The capture indicator invalidates the tab on device start and stop.
    // A previously approved request can finish starting after lock or close.
    AVPageImpl* page = page_;
    if (!page)
      return;
    if (page->_accessLocked || page->_closing) {
      if ((flags & content::INVALIDATE_TYPE_TAB) &&
          MediaCaptureDevicesDispatcher::GetInstance()
              ->GetMediaStreamCaptureIndicator()
              ->IsCapturingUserMedia(web_contents())) {
        [page stopDeviceCapture];
      }
      return;
    }
    [page notifyChange];
  }
  void UpdateTargetURL(content::WebContents*, const GURL& url) override {
    if (page_->_linkPreview || !page_->_visible)
      return;
    NSURL* link =
        url.SchemeIsHTTPOrHTTPS() && !url.has_username() && !url.has_password()
            ? [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())]
            : nil;
    [page_->_engine.eventSink pageHoveredLink:page_.identifier URL:link];
  }
  void RunFileChooser(content::RenderFrameHost* frame,
                      scoped_refptr<content::FileSelectListener> listener,
                      const blink::mojom::FileChooserParams& params) override {
    AVPageImpl* page = page_;
    NSView* view = web_contents()->GetNativeView().GetNativeNSView();
    NSWindow* window = view.window;
    if (!aven::CanChooseWebFiles(web_contents(), frame, params.mode) || !page ||
        page->_closing || page->_accessLocked || page->_linkPreview ||
        !page->_visible || !window.isVisible || window.attachedSheet ||
        view.isHiddenOrHasHiddenAncestor) {
      listener->FileSelectionCanceled();
      return;
    }
    FileSelectHelper::RunFileChooser(frame, std::move(listener), params);
  }
  void CanDownload(const GURL& url,
                   const std::string& request_method,
                   base::OnceCallback<void(bool)> callback) override {
    if (page_->_linkPreview) {
      std::move(callback).Run(false);
      return;
    }
    content::WebContentsDelegate::CanDownload(url, request_method,
                                              std::move(callback));
  }
  void RequestMediaAccessPermission(
      content::WebContents* contents,
      const content::MediaStreamRequest& request,
      content::MediaResponseCallback callback) override {
    if (page_->_linkPreview || page_->_accessLocked || page_->_closing) {
      std::move(callback).Run(
          {}, blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
          nullptr);
      return;
    }
    MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
        contents, request, std::move(callback), nullptr);
  }
  bool CheckMediaAccessPermission(content::RenderFrameHost* frame,
                                  const url::Origin& origin,
                                  blink::mojom::MediaStreamType type) override {
    if (page_->_linkPreview || page_->_accessLocked || page_->_closing)
      return false;
    return MediaCaptureDevicesDispatcher::GetInstance()
        ->CheckMediaAccessPermission(frame, origin, type);
  }
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents*) override {
    return page_->_linkPreview ? nullptr : &dialogs_;
  }
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent& event) override {
    NSEvent* native = event.os_event.Get();
    if (native.type == NSEventTypeKeyDown)
      activation_modifiers_ = native.modifierFlags;
    if (native.keyCode != 53 ||
        (native.modifierFlags &
         (NSEventModifierFlagShift | NSEventModifierFlagControl |
          NSEventModifierFlagOption | NSEventModifierFlagCommand)))
      return content::KeyboardEventProcessingResult::NOT_HANDLED;
    if (native.type == NSEventTypeKeyUp && escape_handled_) {
      escape_handled_ = false;
      return content::KeyboardEventProcessingResult::HANDLED;
    }
    if (native.type == NSEventTypeKeyDown) {
      if (native.isARepeat)
        return escape_handled_
                   ? content::KeyboardEventProcessingResult::HANDLED
                   : content::KeyboardEventProcessingResult::NOT_HANDLED;
      if (fullscreen_.active()) {
        escape_handled_ = true;
        fullscreen_.Exit();
        return content::KeyboardEventProcessingResult::HANDLED;
      }
      if ([page_->_engine.eventSink pageEscapePressed:page_.identifier]) {
        escape_handled_ = true;
        return content::KeyboardEventProcessingResult::HANDLED;
      }
    }
    return content::KeyboardEventProcessingResult::NOT_HANDLED;
  }
  bool HandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent& event) override {
    if (event.skip_if_unhandled)
      return false;
    NSEvent* native = event.os_event.Get();
    if (native.type == NSEventTypeKeyDown && native.keyCode == 53 &&
        !(native.modifierFlags &
          (NSEventModifierFlagShift | NSEventModifierFlagControl |
           NSEventModifierFlagOption | NSEventModifierFlagCommand)) &&
        [page_->_engine.eventSink pageEscapeUnhandled:page_.identifier])
      return true;
    return native.type == NSEventTypeKeyDown &&
           [NSApp.mainMenu performKeyEquivalent:native];
  }
  void BeforeUnloadFired(content::WebContents*,
                         bool proceed,
                         bool* fire_unload) override {
    *fire_unload = false;
    // This is a preflight; another page can still cancel the overall close.
    DevToolsWindow::OnPageCloseCanceled(web_contents());
    auto completion = page_->_closeCompletion;
    page_->_closeCompletion = nil;
    if (completion)
      completion(proceed);
  }
  void CloseContents(content::WebContents*) override {
    AVPageImpl* page = page_;
    if (!page)
      return;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (page->_closing)
        [page->_engine closePage:page.identifier];
      else
        [page->_engine.eventSink pageRequestedClose:page.identifier];
    });
  }
  void WebContentsCreated(content::WebContents* source,
                          const content::GlobalRenderFrameHostId& opener,
                          const std::string& frame_name,
                          const GURL& url,
                          content::WebContents* child) override {
    if (source && source == web_contents() && child && !child->HasOpener() &&
        url.SchemeIsHTTPOrHTTPS() &&
        source->GetPrimaryMainFrame()->GetGlobalId() == opener &&
        (frame_name.empty() ||
         base::EqualsCaseInsensitiveASCII(frame_name, "_blank"))) {
      link_child_ = child->GetWeakPtr();
      link_document_ = source->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    }
  }

  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override {
    if (page_->_accessLocked || page_->_linkPreview ||
        (web_contents()->GetBrowserContext()->IsOffTheRecord() &&
         IsPrivateInternalURL(params.url))) {
      return nullptr;
    }
    if (params.disposition == WindowOpenDisposition::kCurrentTab &&
        params.user_gesture && !params.post_data &&
        !params.started_from_context_menu &&
        ui::PageTransitionCoreTypeIs(params.transition,
                                     ui::PAGE_TRANSITION_LINK) &&
        params.url.SchemeIsHTTPOrHTTPS() &&
        base::TimeTicks::Now() - page_->_lastClickTime < base::Seconds(1) &&
        [page_->_engine.eventSink
               openLink:[NSURL URLWithString:base::SysUTF8ToNSString(
                                                 params.url.spec())]
                 opener:page_.identifier
              modifiers:page_->_lastClickModifiers
            screenPoint:page_->_lastClick])
      return nullptr;
    content::WebContents* target = web_contents();
    switch (params.disposition) {
      case WindowOpenDisposition::kCurrentTab:
        break;
      case WindowOpenDisposition::kNewPopup:
      case WindowOpenDisposition::kNewWindow:
      case WindowOpenDisposition::kNewBackgroundTab:
      case WindowOpenDisposition::kNewForegroundTab: {
        content::WebContents::CreateParams create(target->GetBrowserContext(),
                                                  params.source_site_instance);
        create.initially_hidden = true;
        auto contents = content::WebContents::Create(create);
        target = contents.get();
        [page_->_engine
            adoptContents:std::move(contents)
                  profile:page_->_profileID
                   opener:page_->_identifier
               foreground:params.disposition !=
                          WindowOpenDisposition::kNewBackgroundTab
                      URL:params.url
                modifiers:base::TimeTicks::Now() - page_->_lastClickTime <
                                  base::Seconds(1)
                              ? page_->_lastClickModifiers
                              : 0
              contextMenu:params.started_from_context_menu
                   source:source];
        break;
      }
      default:
        return nullptr;
    }
    auto navigation = target->GetController().LoadURLWithParams(
        content::NavigationController::LoadURLParams(params));
    if (callback && navigation)
      std::move(callback).Run(*navigation);
    return target;
  }
  content::WebContents* AddNewContents(
      content::WebContents* source,
      std::unique_ptr<content::WebContents> contents,
      const GURL& target_url,
      WindowOpenDisposition disposition,
      const blink::mojom::WindowFeatures&,
      bool user_gesture,
      bool* blocked) override {
    if (page_->_accessLocked || page_->_linkPreview) {
      if (blocked)
        *blocked = true;
      return nullptr;
    }
    if (disposition == WindowOpenDisposition::kNewPictureInPicture) {
      auto* manager = PictureInPictureWindowManager::GetInstance();
      if (!contents->GetPictureInPictureOptions() ||
          !manager->IsSupportedForDocumentPictureInPicture(
              web_contents()->GetLastCommittedURL())) {
        if (blocked)
          *blocked = true;
        return nullptr;
      }
      AvenInheritNetworkSpace(contents.get(), web_contents());
      auto* result = contents.get();
      auto options = *contents->GetPictureInPictureOptions();
      manager->EnterStandaloneDocumentPictureInPicture(
          web_contents(), std::move(contents), std::move(options),
          user_gesture);
      return result;
    }
    if (!user_gesture) {
      if (blocked)
        *blocked = true;
      return nullptr;
    }
    // With a suppressed opener Chromium has not started the request. Returning
    // the preview after releasing the unused child lets Chromium load the
    // original request (including referrer, initiator and body) exactly once.
    if (blocked && contents && contents.get() == link_child_.get() &&
        link_document_.AsRenderFrameHostIfValid() ==
            web_contents()->GetPrimaryMainFrame() &&
        !contents->HasOpener() &&
        base::FeatureList::IsEnabled(features::kPwaNavigationCapturing) &&
        ShouldReuseQuickView(source, target_url, disposition)) {
      return web_contents();
    }
    content::WebContents* result = contents.get();
    [page_->_engine
        adoptContents:std::move(contents)
              profile:page_->_profileID
               opener:page_->_identifier
           foreground:disposition != WindowOpenDisposition::kNewBackgroundTab
                  URL:target_url
            modifiers:base::TimeTicks::Now() - page_->_lastClickTime <
                              base::Seconds(1)
                          ? page_->_lastClickModifiers
                          : 0
          contextMenu:NO
               source:source];
    return result;
  }

 private:
  bool ShouldReuseQuickView(content::WebContents* source,
                            const GURL& url,
                            WindowOpenDisposition disposition) const {
    AVPageImpl* page = page_;
    if (!page || page->_closing || !page->_visible ||
        source != web_contents() ||
        disposition != WindowOpenDisposition::kNewForegroundTab ||
        !url.SchemeIsHTTPOrHTTPS())
      return false;
    id<AVEngineEvents> sink = page->_engine.eventSink;
    if (![sink
            respondsToSelector:@selector(
                                   shouldReuseQuickView:forNewLink:modifiers:)])
      return false;
    NSURL* target = [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())];
    return target && [sink shouldReuseQuickView:page
                                     forNewLink:target
                                      modifiers:activation_modifiers_];
  }

  void ClearMediaPlayers() { playback_ = {}; }

  __weak AVPageImpl* page_;
  // Mouse release and keyboard activation may differ from the last mouse down.
  NSUInteger activation_modifiers_ = 0;
  base::WeakPtr<content::WebContents> link_child_;
  content::WeakDocumentPtr link_document_;
  aven::ContentFullscreen fullscreen_;
  GURL history_url_;
  base::Time visit_time_;
  bool profile_visit_ = false;
  PageDialogs dialogs_;
  bool escape_handled_ = false;
  aven::MeetingPeers connections_;
  aven::SidebarPlayers playback_;
  mojo::Receiver<media_session::mojom::MediaSessionObserver> media_receiver_{
      this};
};

@implementation AVPageImpl
@synthesize permissionRequest = _permissionRequest;
@synthesize ignoresSiteStyles = _ignoresSiteStyles;
- (void)setIgnoresSiteStyles:(BOOL)ignoresSiteStyles {
  if (_ignoresSiteStyles == ignoresSiteStyles)
    return;
  _ignoresSiteStyles = ignoresSiteStyles;
  [self applyTransparency];
}
- (void)applyTransparency {
  if (!_contents || !_engine)
    return;
  if (auto* pending = _contents->GetController().GetPendingEntry()) {
    [self applyTransparencyBackgroundToFrame:_contents->GetPrimaryMainFrame()
                                         URL:pending->GetURL()];
    return;
  }
  [self applyTransparencyToFrame:_contents->GetPrimaryMainFrame()
                             URL:_contents->GetLastCommittedURL()
                 forNextDocument:NO];
}
- (NSString*)applyTransparencyBackgroundToFrame:(content::RenderFrameHost*)frame
                                            URL:(const GURL&)url {
  if (!_contents || !_engine)
    return nil;
  NSString* css = nil;
  bool transparent = false;
  if (!_ignoresSiteStyles && url.SchemeIsHTTPOrHTTPS()) {
    NSString* host = base::SysUTF8ToNSString(url.host());
    if ([host hasPrefix:@"www."])
      host = [host substringFromIndex:4];
    for (NSDictionary* rules in @[
           _engine->_transparencyOverrides ?: @{},
           _engine->_transparencyStyles ?: @{}
         ]) {
      NSString* candidate = host;
      while (candidate.length) {
        css = rules[candidate];
        if (css != nil) {
          transparent = css.length > 0 &&
                        ![_engine->_opaqueStyleHosts containsObject:candidate];
          break;
        }
        NSRange dot = [candidate rangeOfString:@"."];
        if (dot.location == NSNotFound)
          break;
        candidate = [candidate substringFromIndex:dot.location + 1];
      }
      if (css != nil)
        break;
    }
  }
  _contents->SetPageBaseBackgroundColor(
      transparent ? std::make_optional(SK_ColorTRANSPARENT) : std::nullopt);
  if (frame) {
    if (auto* view = frame->GetView()) {
      view->SetBackgroundColor(transparent ? SK_ColorTRANSPARENT
                                           : SK_ColorWHITE);
    }
  }
  return css;
}
- (void)applyTransparencyToFrame:(content::RenderFrameHost*)frame
                             URL:(const GURL&)url
                 forNextDocument:(BOOL)forNextDocument {
  if (!_contents || !_engine)
    return;
  if (!forNextDocument)
    _sitePreviewToken = nil;
  NSString* css = [self applyTransparencyBackgroundToFrame:frame URL:url];
  if (!frame || !frame->IsRenderFrameLive())
    return;
  // Associated messages arrive before the frame's navigation commit message.
  mojo::AssociatedRemote<aven::mojom::Transparency> receiver;
  frame->GetRemoteAssociatedInterfaces()->GetInterface(&receiver);
  receiver->SetStyle(base::SysNSStringToUTF8(css ?: @""), forNextDocument);
}
- (instancetype)initWithContents:(std::unique_ptr<content::WebContents>)contents
                         profile:(NSString*)profileID
                      identifier:(NSString*)identifier
                          engine:(AVEngineImpl*)engine {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _profileID = [profileID copy];
    _engine = engine;
    _findRequestID = -1;
    _contents = std::move(contents);
    _nativeHost = [[AVPageNativeHost alloc] initWithFrame:NSZeroRect];
    _nativeHost.page = self;
    [_nativeHost addSubview:_contents->GetNativeView().GetNativeNSView()];
    content_settings::PageSpecificContentSettings::CreateForWebContents(
        _contents.get(),
        std::make_unique<PageSpecificContentSettingsDelegate>(_contents.get()));
    CreateSubresourceFilterWebContentsHelper(_contents.get());
    blocked_content::SafeBrowsingTriggeredPopupBlocker::MaybeCreate(
        _contents.get());
    permissions::PermissionRequestManager::CreateForWebContents(
        _contents.get());
    printing::InitializePrintingForWebContents(_contents.get());
    zoom::ZoomController::CreateForWebContents(_contents.get())
        ->SetShowsNotificationBubble(false);
    auto* profile = Profile::FromBrowserContext(_contents->GetBrowserContext());
    if (!profile->IsOffTheRecord()) {
      autofill::ChromeAutofillClient::CreateForWebContents(_contents.get());
      ChromePasswordManagerClient::CreateForWebContents(_contents.get());
    }
    favicon::ContentFaviconDriver::CreateForWebContents(
        _contents.get(),
        profile->IsOffTheRecord()
            ? nullptr
            : FaviconServiceFactory::GetForProfile(
                  profile, ServiceAccessType::EXPLICIT_ACCESS));
    _profileKeepAlive = ScopedProfileKeepAlive::TryAcquire(
        profile->GetOriginalProfile(), ProfileKeepAliveOrigin::kBrowserWindow);
    CHECK(_profileKeepAlive);
    _siteVisit = lorica::privacy::Enter(profile, VisitOrigin(_contents.get()));
    _delegate = std::make_unique<PageDelegate>(self);
    _contents->SetDelegate(_delegate.get());
    __weak AVPageImpl* weak_page = self;
    _extensions = [[AVExtensions alloc] initWithContents:_contents.get()
                                                 changed:^{
                                                   [weak_page notifyChange];
                                                 }];
  }
  return self;
}
- (void)dealloc {
  [self invalidate];
}
- (void)invalidate {
  if (!_contents)
    return;
  _hiddenSince = 0;
  _closing = YES;
  [self endContentFullscreen];
  [self cancelPasswordPrompt];
  [self exitPictureInPicture];
  _accessLocked = YES;
  _closing = YES;
  _visible = NO;
  _nativeHost.hidden = YES;
  for (NSView* view in [_nativeHost.subviews copy])
    [view removeFromSuperview];
  _nativeHost.page = nil;
  _devTools = nullptr;
  _extensions = nil;
  _contents->SetDelegate(nullptr);
  _delegate.reset();
  _contents.reset();
  _siteVisit.RunAndReset();
  _siteDrain.RunAndReset();
  _profileKeepAlive.reset();
}
- (void)cancelPasswordPrompt {
  if (!_pendingPassword)
    return;
  ++_passwordPromptGeneration;
  _pendingPassword.reset();
  NSWindow* sheet = _passwordPrompt;
  _passwordPrompt = nil;
  [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseCancel];
}
- (BOOL)canUseSiteControls {
  return _contents && !_closing && !_accessLocked && !_linkPreview && _engine &&
         !_engine->_privateProfile && !_failure &&
         _contents->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() &&
         !_contents->GetPrimaryMainFrame()->IsErrorDocument();
}
static NSDictionary<NSString*, id>* PermissionSnapshot(Profile* profile,
                                                       const GURL& url) {
  const auto state = lorica::privacy::Read(profile, url);
  NSMutableDictionary* result = [NSMutableDictionary dictionary];
  if (state.scripts)
    result[@"scripts"] = @(*state.scripts);
  if (state.upgrade)
    result[@"upgrade"] = @(*state.upgrade);
  if (state.third_party_cookies)
    result[@"thirdPartyCookies"] = @(*state.third_party_cookies);
  if (state.site_cookies)
    result[@"siteCookies"] = @(*state.site_cookies);
  if (state.forget) {
    result[@"forget"] = @(*state.forget);
    result[@"domain"] = base::SysUTF8ToNSString(state.domain);
    result[@"failed"] = @(state.failed);
  }
  if (!result.count)
    return nil;
  result[@"custom"] = @(state.custom);
  return result;
}
- (NSDictionary<NSString*, id>*)sitePermissions:(NSString*)document {
  if (![self canUseSiteControls] || ![_profileDocument isEqual:document])
    return nil;
  return PermissionSnapshot(
      Profile::FromBrowserContext(_contents->GetBrowserContext()),
      _contents->GetLastCommittedURL());
}
- (BOOL)setSitePermission:(NSString*)action
                    value:(BOOL)value
                 document:(NSString*)document {
  if (![self canUseSiteControls] || ![_profileDocument isEqual:document])
    return NO;
  return lorica::privacy::Change(
      Profile::FromBrowserContext(_contents->GetBrowserContext()),
      _contents->GetLastCommittedURL(), base::SysNSStringToUTF8(action), value);
}
- (NSDictionary<NSString*, NSArray<NSNumber*>*>*)blockedDestinations {
  return [self canUseSiteControls] ? AvenBlockedDestinations(_contents.get())
                                   : @{};
}
- (NSDictionary<NSString*, NSNumber*>*)siteRepairState {
  return [self canUseSiteControls] ? AvenSiteRepairState(_contents.get()) : @{};
}
- (BOOL)revealAutomaticElements:(BOOL)show document:(NSString*)document {
  return [self canUseSiteControls] && [_profileDocument isEqual:document] &&
         AvenReveal(_contents.get(), show);
}
- (NSString*)originalLinkHost {
  if (![self canUseSiteControls] || !_navigationPrivacy.Available(*_contents))
    return nil;
  return base::SysUTF8ToNSString(_navigationPrivacy.Host());
}
- (BOOL)openOriginalLink:(NSString*)document {
  return [self canUseSiteControls] && [_profileDocument isEqual:document] &&
         _navigationPrivacy.OpenOriginal(*_contents);
}
- (BOOL)clickNavigationFixture {
  // Deliver the gesture through Blink only for this isolated local smoke.
  auto* command = base::CommandLine::ForCurrentProcess();
  if (!_contents || !command->HasSwitch("aven-smoke-result") ||
      !command->HasSwitch("aven-smoke-cosmetic-only") ||
      _contents->GetLastCommittedURL().host() != "cosmetic.aven.test" ||
      !_contents->GetLastCommittedURL().path().starts_with("/navigation-"))
    return NO;
  auto* widget = _contents->GetPrimaryMainFrame()->GetRenderWidgetHost();
  using Event = blink::WebInputEvent;
  for (auto type : {Event::Type::kMouseDown, Event::Type::kMouseUp}) {
    widget->ForwardMouseEvent(blink::WebMouseEvent(
        type, gfx::PointF(12, 12), gfx::PointF(12, 12),
        blink::WebMouseEvent::Button::kLeft, 1,
        type == Event::Type::kMouseDown ? Event::kLeftButtonDown
                                        : Event::kNoModifiers,
        base::TimeTicks::Now()));
  }
  return YES;
}
- (BOOL)reloadAllowingAdsOnce:(NSString*)document {
  return [self canUseSiteControls] && [_profileDocument isEqual:document] &&
         AvenReloadOnce(_contents.get());
}
- (void)countHiddenElements:(NSString*)document
                 completion:(void (^)(NSInteger))completion {
  if (![self canUseSiteControls] || ![_profileDocument isEqual:document]) {
    completion(-1);
    return;
  }
  AvenCountHidden(_contents.get(), completion);
}
- (NSUInteger)blockedRequests {
  return _contents ? AvenGetBlockedCounts(_contents.get()).requests : 0;
}
- (NSUInteger)blockedAds {
  return _contents ? AvenGetBlockedCounts(_contents.get()).ads : 0;
}
- (NSUInteger)blockedTrackers {
  return _contents ? AvenGetBlockedCounts(_contents.get()).trackers : 0;
}
- (NSArray<NSDictionary<NSString*, id>*>*)extensionActions {
  return _extensions.actions ?: @[];
}
- (void)performExtensionAction:(NSString*)identifier
                    completion:
                        (void (^)(id<AVExtensionPopup>, NSString*))completion {
  if (!_extensions) {
    completion(nil, @"The page is closed.");
    return;
  }
  [_extensions performAction:identifier completion:completion];
}
- (NSString*)identifier {
  return _identifier;
}
- (NSURL*)openingURL {
  return _openingURL;
}
- (NSUInteger)openingModifiers {
  return _openingModifiers;
}
- (NSValue*)openingScreenPoint {
  return _openingScreenPoint;
}
- (BOOL)openedFromContextMenu {
  return _openedFromContextMenu;
}
- (BOOL)openedFromPictureInPicture {
  return _openedFromPictureInPicture;
}
- (NSView*)nativeView {
  return _nativeHost;
}
- (NSRect)screenshotViewport {
  if (!_contents || !_visible)
    return NSZeroRect;
  NSView* web = _contents->GetNativeView().GetNativeNSView();
  return web.hidden || web.superview != _nativeHost
             ? NSZeroRect
             : [web convertRect:web.bounds toView:_nativeHost];
}
- (void)captureScreenshotInRegion:(NSRect)region
                       completion:(void (^)(NSImage*))completion {
  [self copyRegion:region preview:NO completion:completion];
}
- (void)captureFullPageWithProgress:(NSProgress*)progress
                         completion:(void (^)(NSData*, NSString*))completion {
  if (!_contents || _closing || _accessLocked || _linkPreview ||
      NSIsEmptyRect(self.screenshotViewport)) {
    completion(nil, @"Full page capture unavailable");
    return;
  }
  __weak AVPageImpl* weakPage = self;
  const NSUInteger generation = _nativeHost.geometryGeneration;
  aven::screenshot::FullPage::Capture(
      *_contents, base::BindRepeating(^bool {
        AVPageImpl* page = weakPage;
        return page && !page->_closing && !page->_accessLocked &&
               page->_nativeHost.geometryGeneration == generation &&
               !page->_linkPreview && !progress.cancelled &&
               !NSIsEmptyRect(page.screenshotViewport);
      }),
      base::BindOnce(^(std::string png, std::string error) {
        AVPageImpl* page = weakPage;
        if (page && page->_contents && !page->_closing &&
            !aven::screenshot::FullPage::InFlight(*page->_contents))
          [page layoutContent];
        if (progress.cancelled)
          return;
        if (!error.empty()) {
          completion(nil, base::SysUTF8ToNSString(error));
          return;
        }
        completion([NSData dataWithBytes:png.data() length:png.size()], nil);
      }));
}
- (void)captureTabPreview:(void (^)(NSImage*))completion {
  [self copyRegion:NSMakeRect(0, 0, 1, 1) preview:YES completion:completion];
}
- (void)copyRegion:(NSRect)region
           preview:(BOOL)preview
        completion:(void (^)(NSImage*))completion {
  if (NSIsEmptyRect(self.screenshotViewport) ||
      aven::screenshot::FullPage::InFlight(*_contents) ||
      !std::isfinite(NSMinX(region)) || !std::isfinite(NSMinY(region)) ||
      !std::isfinite(NSMaxX(region)) || !std::isfinite(NSMaxY(region)) ||
      NSIsEmptyRect(region) ||
      !NSContainsRect(NSMakeRect(0, 0, 1, 1), region)) {
    completion(nil);
    return;
  }
  aven::screenshot::CopySurface(
      *_contents,
      {region.origin.x, region.origin.y, region.size.width, region.size.height},
      preview, base::BindOnce(^(SkBitmap bitmap) {
        completion(bitmap.drawsNothing()
                       ? nil
                       : gfx::Image::CreateFrom1xBitmap(bitmap).AsNSImage());
      }));
}
- (BOOL)canPreviewSiteStyle:(NSString*)document token:(NSString*)token {
  return (!token || [_sitePreviewToken isEqual:token]) && _contents &&
         _engine && !_closing && _visible && !_accessLocked &&
         !_ignoresSiteStyles && !_linkPreview && !_failure &&
         !_contents->GetBrowserContext()->IsOffTheRecord() &&
         _contents->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() &&
         _contents->GetContentsMimeType() == "text/html" &&
         !_contents->GetController().GetPendingEntry() &&
         [_profileDocument isEqual:document] &&
         _contents->GetPrimaryMainFrame()->IsRenderFrameLive();
}
- (BOOL)previewSiteStyle:(NSString*)css
             transparent:(BOOL)transparent
                document:(NSString*)document
                   token:(NSString*)token {
  if (!css) {
    if ([_sitePreviewToken isEqual:token])
      [self applyTransparency];
    return YES;
  }
  if (![self canPreviewSiteStyle:document token:nil] ||
      (_sitePreviewToken && ![_sitePreviewToken isEqual:token]))
    return NO;
  _sitePreviewToken = [token copy];
  auto* frame = _contents->GetPrimaryMainFrame();
  _contents->SetPageBaseBackgroundColor(
      transparent ? std::make_optional(SK_ColorTRANSPARENT) : std::nullopt);
  if (auto* view = frame->GetView())
    view->SetBackgroundColor(transparent ? SK_ColorTRANSPARENT : SK_ColorWHITE);
  mojo::AssociatedRemote<aven::mojom::Transparency> receiver;
  frame->GetRemoteAssociatedInterfaces()->GetInterface(&receiver);
  receiver->SetStyle(base::SysNSStringToUTF8(css), false);
  return YES;
}
- (void)siteElementAtPoint:(NSPoint)point
                  document:(NSString*)document
                completion:(void (^)(NSString*))completion {
  if (![self canPreviewSiteStyle:document token:nil] ||
      NSIsEmptyRect(self.screenshotViewport)) {
    completion(nil);
    return;
  }
  __weak AVPageImpl* weakPage = self;
  aven::screenshot::ProbeSiteElement(
      *_contents, point.x, point.y, base::BindOnce(^(std::string path) {
        completion(!path.empty() && [weakPage canPreviewSiteStyle:document
                                                            token:nil]
                       ? base::SysUTF8ToNSString(path)
                       : nil);
      }));
}
- (void)screenshotElementAtPoint:(NSPoint)point
                      completion:(void (^)(NSValue*))completion {
  if (NSIsEmptyRect(self.screenshotViewport)) {
    completion(nil);
    return;
  }
  aven::screenshot::ProbeElement(
      *_contents, point.x, point.y,
      base::BindOnce(^(aven::screenshot::Element rect) {
        completion(rect[2] > 0 && rect[3] > 0
                       ? [NSValue valueWithRect:NSMakeRect(rect[0], rect[1],
                                                           rect[2], rect[3])]
                       : nil);
      }));
}
- (void)showPendingDevToolsPanel:(content::WebContents*)tools {
  if (!tools || _pendingDevToolsPanel.empty())
    return;
  auto* bindings = DevToolsUIBindings::ForWebContents(tools);
  if (bindings && bindings->IsTrustedLocalFrontend()) {
    bindings->CallClientMethod("InspectorFrontendAPI", "showPanel",
                               base::Value(_pendingDevToolsPanel));
    _pendingDevToolsPanel.clear();
  }
}
- (void)openDevToolsPanel:(const char*)panel {
  auto* existing =
      DevToolsWindow::GetInstanceForInspectedWebContents(_contents.get());
  _pendingDevToolsPanel = existing ? panel : "";
  const content::DevToolsManagerDelegate::DevToolsOptions options{
      std::string(panel)};
  DevToolsWindow::OpenDevToolsWindow(
      _contents.get(), nullptr, DevToolsOpenedByAction::kMainMenuOrMainShortcut,
      options);
  if (existing && !existing->IsDocked())
    [self showPendingDevToolsPanel:existing->GetDevToolsWebContents()];
}
- (void)presentationHostDetached {
  if (_hiddenSince && !_releasedPresentation && !_closing)
    [_engine schedulePresentationTrim:1];
}
- (void)trimHiddenPresentationKeepingFrame:(BOOL)keepFrame {
  // Only touch a hidden presentation. Leave the document and its JS alive.
  if (!_contents || _visible || _accessLocked || _closing || _linkPreview ||
      _contents->GetVisibility() != content::Visibility::HIDDEN ||
      !_nativeHost.hidden)
    return;
  if (_contents->IsBeingCaptured() || _delegate->HasActiveMedia() ||
      self.audible || self.pictureInPicture || _fullscreenHost) {
    _deferredTrim = YES;
    return;
  }
  auto* view = static_cast<content::RenderWidgetHostViewMac*>(
      _contents->GetRenderWidgetHostView());
  auto* compositor = view ? view->BrowserCompositor() : nullptr;
  if (!compositor || compositor->DelegatedFrameHostIsVisible())
    return;
  _deferredTrim = NO;
  if (keepFrame) {
    if (!_trimmedSpares && compositor->HasSuspendedDisplay()) {
      compositor->GetCompositor()->TrimSuspendedDisplay();
      _trimmedSpares = YES;
    }
    return;
  }
  _releasedPresentation = YES;
  [self updatePresentationRetention];
  auto* host = compositor->GetDelegatedFrameHost();
  if (!host || !host->HasSavedFrame())
    return;
  // Evict through Viz, including any embedded and pre-navigation surfaces.
  // Simply detaching the Mac compositor leaves the saved frame allocated.
  viz::FrameEvictorClient* client = host;
  auto ids = view->CollectSurfaceIdsForEviction();
  auto current = client->GetCurrentSurfaceId();
  if (ids.empty() && current.is_valid())
    ids.push_back(current);
  auto previous = client->GetPreNavigationSurfaceId();
  if (previous.is_valid())
    ids.push_back(previous);
  std::ranges::sort(ids);
  client->EvictDelegatedFrame(ids);
}
- (void)updatePresentationRetention {
  if (!_contents)
    return;
  auto* view = static_cast<content::RenderWidgetHostViewMac*>(
      _contents->GetRenderWidgetHostView());
  if (view && view->BrowserCompositor())
    view->BrowserCompositor()->SetPreserveCompositorOnHide(
        !_releasedPresentation && !_linkPreview && _nativeHost.window &&
        _contents->GetNativeView().GetNativeNSView().window ==
            _nativeHost.window &&
        !_accessLocked && !_closing);
}
- (BOOL)beginContentFullscreen:(NSString*)origin {
  if (_fullscreenHost)
    return YES;
  NSWindow* owner = _nativeHost.window;
  if (!_contents || _closing || _accessLocked || _linkPreview || !_visible ||
      !owner.isKeyWindow || owner.attachedSheet || !owner.screen)
    return NO;
  _pipAutomatic = NO;
  NSView* web = _contents->GetNativeView().GetNativeNSView();
  if (web.superview != _nativeHost)
    return NO;
  _fullscreenAutoresizing = web.autoresizingMask;
  NSView* host = [[NSView alloc] initWithFrame:_nativeHost.bounds];
  _fullscreenHost = host;
  [_nativeHost addSubview:host];
  [host addSubview:web];
  if (host != _fullscreenHost || web.superview != host)
    return NO;
  web.frame = host.bounds;
  web.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if (![host enterFullScreenMode:owner.screen
                     withOptions:@{NSFullScreenModeAllScreens : @NO}])
    return NO;
  // AppKit can run callbacks during entry. Never leave a detached fullscreen
  // window covering the browser if the session ended during the move.
  if (host != _fullscreenHost) {
    if (host.isInFullScreenMode)
      [host exitFullScreenModeWithOptions:nil];
    return NO;
  }
  if (!_contents || _closing || _accessLocked || !_visible ||
      web.superview != host || !host.window.isKeyWindow ||
      web.isHiddenOrHasHiddenAncestor)
    return NO;
  // Keep the requesting origin and a browser-owned exit available above
  // content.
  NSButton* exit = [NSButton
      buttonWithTitle:[NSString stringWithFormat:@"%@ — Exit Full Screen (Esc)",
                                                 origin]
               target:self
               action:@selector(exitContentFullscreen:)];
  exit.frame = NSMakeRect(
      16, _fullscreenHost.bounds.size.height - 48,
      std::min<CGFloat>(600, _fullscreenHost.bounds.size.width - 32), 32);
  exit.autoresizingMask = NSViewMinYMargin | NSViewMaxXMargin;
  exit.toolTip = exit.title;
  [_fullscreenHost addSubview:exit];
  __weak AVPageImpl* weak_page = self;
  _fullscreenResigned = [NSNotificationCenter.defaultCenter
      addObserverForName:NSWindowDidResignKeyNotification
                  object:_fullscreenHost.window
                   queue:nil
              usingBlock:^(NSNotification*) {
                [weak_page exitContentFullscreen:nil];
              }];
  [host.window makeFirstResponder:web];
  if (!_contents || host != _fullscreenHost)
    return NO;
  _contents->Focus();
  if (!_contents || host != _fullscreenHost)
    return NO;
  if (auto* view = _contents->GetRenderWidgetHostView()) {
    view->SetSize(gfx::Size(std::ceil(web.bounds.size.width),
                            std::ceil(web.bounds.size.height)));
    view->GetRenderWidgetHost()->SynchronizeVisualProperties();
  }
  return YES;
}
- (void)exitContentFullscreen:(id)sender {
  if (_delegate && (!sender || sender == _fullscreenHost.subviews.lastObject))
    _delegate->ExitContentFullscreen();
}
- (void)endContentFullscreen {
  NSView* fullscreen = _fullscreenHost;
  if (!fullscreen)
    return;
  _fullscreenHost = nil;
  if (_fullscreenResigned) {
    [NSNotificationCenter.defaultCenter removeObserver:_fullscreenResigned];
    _fullscreenResigned = nil;
  }
  if (fullscreen.isInFullScreenMode)
    [fullscreen exitFullScreenModeWithOptions:nil];
  NSView* web = _contents->GetNativeView().GetNativeNSView();
  [_nativeHost addSubview:web];
  web.autoresizingMask = _fullscreenAutoresizing;
  [fullscreen removeFromSuperview];
  [self layoutContent];
  if (_visible && !_closing && !_accessLocked && _nativeHost.window.isKeyWindow)
    _contents->Focus();
}
- (void)layoutContent {
  [self updatePresentationRetention];
  if (!_contents || _layingOut || _fullscreenHost ||
      aven::screenshot::FullPage::InFlight(*_contents))
    return;
  base::AutoReset<BOOL> layout(&_layingOut, YES);
  DevToolsContentsResizingStrategy strategy;
  content::WebContents* tools =
      DevToolsWindow::GetInTabWebContents(_contents.get(), &strategy);
  if (tools != _devTools) {
    for (NSView* view in [_nativeHost.subviews copy])
      if (view != _contents->GetNativeView().GetNativeNSView())
        [view removeFromSuperview];
    _devTools = tools;
    if (tools)
      [_nativeHost addSubview:tools->GetNativeView().GetNativeNSView()
                   positioned:NSWindowBelow
                   relativeTo:_contents->GetNativeView().GetNativeNSView()];
  }
  NSSize size = _nativeHost.bounds.size;
  if (!std::isfinite(size.width) || !std::isfinite(size.height) ||
      size.width < 1 || size.height < 1 ||
      size.width > std::numeric_limits<int>::max() ||
      size.height > std::numeric_limits<int>::max())
    return;
  gfx::Rect bounds(0, 0, static_cast<int>(std::ceil(size.width)),
                   static_cast<int>(std::ceil(size.height)));
  gfx::Rect page_bounds = bounds;
  gfx::Rect tools_bounds = bounds;
  if (tools)
    ApplyDevToolsContentsResizingStrategy(strategy, bounds, &tools_bounds,
                                          &page_bounds);
  auto place = [](content::WebContents* contents, const gfx::Rect& rect) {
    NSView* native = contents->GetNativeView().GetNativeNSView();
    NSRect frame = NSMakeRect(rect.x(), rect.y(), rect.width(), rect.height());
    bool resized = !NSEqualSizes(native.frame.size, frame.size);
    if (!NSEqualRects(native.frame, frame))
      native.frame = frame;
    if (auto* view = contents->GetRenderWidgetHostView();
        view && (resized || view->GetViewBounds().size() != rect.size())) {
      view->SetSize(rect.size());
      if (auto* host = view->GetRenderWidgetHost())
        host->SynchronizeVisualProperties();
    }
  };
  place(_contents.get(), page_bounds);
  BOOL visible = _visible;
  _contents->GetNativeView().GetNativeNSView().hidden =
      !visible || (tools && strategy.hide_inspected_contents());
  if (tools) {
    place(tools, tools_bounds);
    tools->GetNativeView().GetNativeNSView().hidden = !visible;
    if (visible)
      tools->WasShown();
    else
      tools->WasHidden();
    [self showPendingDevToolsPanel:tools];
  }
}
- (id<AVPDFController>)pdfController {
  return AvenPDFControllerFor(_contents.get());
}

- (NSString*)title {
  return _contents ? base::SysUTF16ToNSString(_contents->GetTitle()) : @"";
}
- (NSImage*)favicon {
  if (!_contents)
    return nil;
  auto image = favicon::ContentFaviconDriver::FromWebContents(_contents.get())
                   ->GetFavicon();
  return image.IsEmpty() ? nil : image.AsNSImage();
}
- (NSURL*)URL {
  if (!_contents)
    return [NSURL URLWithString:@"about:blank"];
  return [NSURL
      URLWithString:base::SysUTF8ToNSString(_contents->GetVisibleURL().spec())];
}
- (NSURL*)committedURL {
  if (!_contents)
    return nil;
  return [NSURL URLWithString:base::SysUTF8ToNSString(
                                  _contents->GetLastCommittedURL().spec())];
}
- (BOOL)loading {
  return _contents && _contents->IsLoading();
}
- (BOOL)requiresCloseConfirmation {
  return _contents && _contents->NeedToFireBeforeUnload();
}
- (double)loadingProgress {
  return _contents ? _contents->GetLoadProgress() : 0;
}
- (AVConnectionSecurity)connectionSecurity {
  if (!_contents)
    return AVConnectionSecurityUnknown;
  switch (chrome_security_state::GetSecurityLevel(_contents.get())) {
    case security_state::SECURE:
      return AVConnectionSecuritySecure;
    case security_state::WARNING:
      return AVConnectionSecurityWarning;
    case security_state::DANGEROUS:
      return AVConnectionSecurityDangerous;
    default:
      return AVConnectionSecurityUnknown;
  }
}
- (BOOL)hasCertificate {
  auto* entry =
      _contents ? _contents->GetController().GetVisibleEntry() : nullptr;
  return entry && entry->GetURL().SchemeIs("https") &&
         entry->GetSSL().initialized && entry->GetSSL().certificate;
}
- (BOOL)audioMuted {
  return !_contents || _contents->IsAudioMuted();
}
- (BOOL)audible {
  return _contents && _contents->IsCurrentlyAudible();
}
- (AVMediaKind)mediaKind {
  return _contents ? _delegate->MediaKind() : AVMediaKindNone;
}
- (BOOL)mediaPlaying {
  if (!_contents)
    return NO;
  if (auto playing = _delegate->SidebarMediaPlaying())
    return *playing;
  auto* session = content::MediaSession::GetIfExists(_contents.get());
  return _contents->IsCurrentlyAudible() ||
         (session && self.mediaKind == AVMediaKindAudio &&
          session->GetMediaSessionInfoSync()->playback_state ==
              media_session::mojom::MediaPlaybackState::kPlaying);
}
- (BOOL)canTogglePlayback {
  return _contents && _delegate->CanTogglePlayback(self.mediaPlaying);
}
- (BOOL)canGoToPreviousTrack {
  return _contents &&
         _delegate->HasAction(
             media_session::mojom::MediaSessionAction::kPreviousTrack);
}
- (BOOL)canGoToNextTrack {
  return _contents && _delegate->HasAction(
                          media_session::mojom::MediaSessionAction::kNextTrack);
}
- (BOOL)pictureInPicture {
  return _contents && (_contents->HasPictureInPictureVideo() ||
                       _contents->HasPictureInPictureDocument());
}
- (BOOL)capturingCamera {
  return _contents && !_closing && !_accessLocked &&
         MediaCaptureDevicesDispatcher::GetInstance()
             ->GetMediaStreamCaptureIndicator()
             ->IsCapturingVideo(_contents.get());
}
- (BOOL)capturingMicrophone {
  return _contents && !_closing && !_accessLocked &&
         MediaCaptureDevicesDispatcher::GetInstance()
             ->GetMediaStreamCaptureIndicator()
             ->IsCapturingAudio(_contents.get());
}
- (void)stopDeviceCapture {
  if (_contents) {
    MediaCaptureDevicesDispatcher::GetInstance()
        ->GetMediaStreamCaptureIndicator()
        ->StopMediaCapturing(_contents.get(),
                             MediaStreamCaptureIndicator::kUserMedia);
  }
}
- (BOOL)meeting {
  return _contents && _delegate->IsMeeting();
}
- (BOOL)canFloatMeeting {
  if (!_contents || _closing || _accessLocked || _linkPreview)
    return NO;
  return self.meeting && aven::MeetingPictureHandler(_contents.get(), false);
}
- (void)setAudioMuted:(BOOL)muted {
  if (!_contents)
    return;
  _contents->SetAudioMuted(muted);
  [self notifyChange];
}
- (BOOL)canGoBack {
  return _contents && _contents->GetController().CanGoBack();
}
- (BOOL)canGoForward {
  return _contents && _contents->GetController().CanGoForward();
}
- (NSDictionary<NSString*, id>*)navigationHistory {
  if (!_contents || _contents->GetBrowserContext()->IsOffTheRecord())
    return nil;
  auto& controller = _contents->GetController();
  const int selected = controller.GetLastCommittedEntryIndex();
  if (selected < 0)
    return nil;
  NSMutableArray<NSString*>* urls = [NSMutableArray array];
  NSInteger restored_index = -1;
  for (int index = std::max(0, selected - 24);
       index < std::min(controller.GetEntryCount(), selected + 25); ++index) {
    const auto* entry = controller.GetEntryAtIndex(index);
    const auto& url = entry->GetURL();
    if (entry->IsInitialEntry() || entry->GetHasPostData() ||
        entry->GetPageType() != content::PAGE_TYPE_NORMAL ||
        url != entry->GetVirtualURL() || !url.SchemeIsHTTPOrHTTPS() ||
        url.has_username() || url.has_password() || url.spec().size() > 8192) {
      continue;
    }
    if (index == selected)
      restored_index = urls.count;
    [urls addObject:base::SysUTF8ToNSString(url.spec())];
  }
  if (restored_index < 0 || urls.count < 2)
    return nil;
  return @{@"urls" : urls, @"selectedIndex" : @(restored_index)};
}
- (BOOL)restoreNavigationURLs:(NSArray<NSString*>*)URLs
                selectedIndex:(NSInteger)selectedIndex {
  if (!_contents || _contents->GetBrowserContext()->IsOffTheRecord() ||
      URLs.count < 2 || URLs.count > 49 || selectedIndex < 0 ||
      static_cast<NSUInteger>(selectedIndex) >= URLs.count) {
    return NO;
  }
  auto& controller = _contents->GetController();
  if (!controller.GetLastCommittedEntry() ||
      !controller.GetLastCommittedEntry()->IsInitialEntry() ||
      controller.GetPendingEntry()) {
    return NO;
  }
  auto context = content::NavigationEntryRestoreContext::Create();
  std::vector<std::unique_ptr<content::NavigationEntry>> entries;
  for (NSString* value in URLs) {
    if (![value isKindOfClass:NSString.class] || value.length > 8192)
      return NO;
    const GURL url(base::SysNSStringToUTF8(value));
    if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
        url.has_password() || url.spec().size() > 8192) {
      return NO;
    }
    auto entry = content::NavigationEntry::Create();
    entry->SetURL(url);
    entry->SetPageState(blink::PageState::CreateFromURL(url), context.get());
    entries.push_back(std::move(entry));
  }
  controller.Restore(static_cast<int>(selectedIndex),
                     content::RestoreType::kRestored, &entries);
  controller.LoadIfNecessary();
  return YES;
}
- (void)extractReaderArticle:
    (void (^)(NSDictionary<NSString*, id>*))completion {
  if (_accessLocked) {
    completion(nil);
    return;
  }
  aven::ExtractReaderArticle(
      _contents.get(),
      base::BindOnce(^(std::optional<aven::ReaderSnapshot> article) {
        if (!article) {
          completion(nil);
          return;
        }
        NSMutableArray* rows = [NSMutableArray array];
        for (const auto& block : article->blocks) {
          [rows addObject:@{
            @"text" : base::SysUTF8ToNSString(block.text),
            @"heading" : @(block.heading),
          }];
        }
        completion(@{
          @"title" : base::SysUTF8ToNSString(article->title),
          @"blocks" : rows
        });
      }));
}
- (void)openEssentialItem:(NSURL*)item
                onPageURL:(NSURL*)pageURL
               completion:(void (^)(BOOL))completion {
  const GURL target(base::SysNSStringToUTF8(item.absoluteString));
  const GURL expected(base::SysNSStringToUTF8(pageURL.absoluteString));
  if (!_contents || _accessLocked || _closing || _linkPreview ||
      _contents->IsLoading() || _contents->GetLastCommittedURL() != expected ||
      !target.is_valid() || !target.SchemeIs("https") ||
      target.has_username() || target.has_password() ||
      !url::Origin::Create(expected).IsSameOriginWith(target) ||
      !_contents->GetController().GetLastCommittedEntry() ||
      _contents->GetController().GetLastCommittedEntry()->GetPageType() !=
          content::PAGE_TYPE_NORMAL) {
    completion(NO);
    return;
  }
  auto* frame = _contents->GetPrimaryMainFrame();
  const auto document = frame->GetWeakDocumentPtr();
  const std::string open =
#include "aven_embedder/aven_essential_open_script.inc"
      ;
  const auto script = open + "(" + base::GetQuotedJSONString(expected.spec()) +
                      "," + base::GetQuotedJSONString(target.spec()) + ")";
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script), base::BindOnce(^(base::Value result) {
        // Only an explicit miss on the original document permits a fallback.
        completion(!document.AsRenderFrameHostIfValid() || !result.is_bool() ||
                   result.GetBool());
      }),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}
- (NSString*)siteScriptOrigin {
  if (!_engine || !_contents || _closing || !_visible || _accessLocked ||
      _linkPreview || _ignoresSiteStyles || _failure || !_profileDocument)
    return nil;
  const auto origin = aven::site_script::Origin(*_contents);
  return origin.empty() ? nil : base::SysUTF8ToNSString(origin);
}
- (NSString*)profileDocument {
  return _profileDocument ?: @"";
}

- (void)fillProfileFields:(NSDictionary<NSString*, NSString*>*)fields
                      url:(NSURL*)url
                 document:(NSString*)document
          automaticSignIn:(BOOL)automaticSignIn
               completion:(void (^)(BOOL))completion {
  const GURL expected(base::SysNSStringToUTF8(url.absoluteString));
  const auto origin = url::Origin::Create(expected);
  if (!_contents || _accessLocked || _closing || _linkPreview || !_visible ||
      !_nativeHost.window.isKeyWindow || ![_profileDocument isEqual:document] ||
      _contents->IsLoading() || _contents->GetLastCommittedURL() != expected ||
      _contents->GetController().GetPendingEntry() ||
      !AvenAllowsCredentialUse(_contents.get(), origin)) {
    completion(NO);
    return;
  }
  auto* frame = _contents->GetPrimaryMainFrame();
  auto* prefs =
      Profile::FromBrowserContext(_contents->GetBrowserContext())->GetPrefs();
  if (NSString* password = fields[@"password"]) {
    auto* driver =
        password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(
            frame);
    auto* client =
        ChromePasswordManagerClient::FromWebContents(_contents.get());
    if (!driver || !client || !client->IsFillingEnabled(origin, expected) ||
        !prefs->GetBoolean(kAvenPasswordSuggestionsEnabled) ||
        _contents->GetFocusedFrame() != frame) {
      completion(NO);
      return;
    }
    // Use Chromium's parsed login form, even when its password store is empty.
    auto* forms = autofill::ContentAutofillDriver::GetForRenderFrameHost(frame);
    auto* manager = driver->GetPasswordManager();
    auto* cache = manager ? manager->GetPasswordFormCache() : nullptr;
    if (!forms || !forms->IsActive() || !cache) {
      completion(NO);
      return;
    }
    const password_manager::PasswordForm* login = nullptr;
    int matches = 0;
    forms->GetAutofillManager().ForEachCachedForm(
        [&](const autofill::FormStructure& form) {
          if (form.main_frame_origin() != origin ||
              !origin.IsSameOriginWith(form.source_url()) ||
              (!form.target_url().is_empty() &&
               !origin.IsSameOriginWith(form.target_url())))
            return;
          for (const auto& field : form.fields()) {
            if (field->host_frame() != forms->GetFrameToken() ||
                field->origin() != origin || !field->is_visible() ||
                !field->is_enabled() || field->is_readonly() ||
                !field->is_focusable() || !field->value().empty() ||
                field->form_control_type() !=
                    autofill::FormControlType::kInputPassword)
              continue;
            const auto* parsed =
                cache->GetPasswordForm(driver, field->renderer_id());
            if (parsed &&
                parsed->password_element_renderer_id == field->renderer_id() &&
                !parsed->new_password_element_renderer_id &&
                origin.IsSameOriginWith(parsed->url) &&
                (parsed->action.is_empty() ||
                 origin.IsSameOriginWith(parsed->action))) {
              login = parsed;
              ++matches;
            }
          }
        });
    if (matches != 1) {
      completion(NO);
      return;
    }
    const bool submit =
        automaticSignIn &&
        !prefs->IsManagedPreference(
            password_manager::prefs::kCredentialsEnableAutosignin);
    if (submit) {
      // Bind this attempt to the original empty controls. Native fill is
      // asynchronous and may be declined. Never submit a prefilled form.
      frame->ExecuteJavaScriptInIsolatedWorld(
          uR"JS((() => {
            delete globalThis.__avenSubmitLogin;
            const input = document.activeElement;
            if (self !== top || !isSecureContext || !(input instanceof HTMLInputElement)) return;
            const form = input.form;
            if (!(form instanceof HTMLFormElement)) return;
            const action = form.action;
            if (typeof action !== 'string' || new URL(action).origin !== location.origin) return;
            const controls = () => Array.from(form.elements).filter(i => !['hidden','submit','button'].includes(i.type));
            const user = controls().find(i => i !== input);
            if (!(user instanceof HTMLInputElement)) return;
            const submitters = () => Array.from(form.elements).filter(i => i.type === 'submit');
            const button = submitters()[0];
            const intent = [button?.name, button?.value];
            const canSubmit = () => (button instanceof HTMLButtonElement || button instanceof HTMLInputElement) &&
                button.form === form && button.type === 'submit' && !button.matches(':disabled') &&
                button.name === intent[0] && button.value === intent[1] && submitters().length === 1 &&
                !['formaction','formmethod','formtarget','formenctype','formnovalidate'].some(a => button.hasAttribute(a)) &&
                !form.ownerDocument.querySelector('base[target]') && !form.noValidate &&
                !Array.from(form.ownerDocument.querySelectorAll('input[type=image]')).some(i => i.form === form) &&
                button.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) && button.getClientRects().length;
            const eligible = () => canSubmit() && document.hasFocus() && !document.hidden && document.activeElement === input &&
                form.isConnected && form.autocomplete !== 'off' && form.action === action &&
                form.method === 'post' && (!form.target || form.target === '_self') &&
                input.type === 'password' && input.autocomplete === 'current-password' &&
                ['email','text'].includes(user.type) && ['username','email'].includes(user.autocomplete) &&
                controls().length === 2 && [user,input].every(i => i.form === form && !i.disabled && !i.readOnly &&
                    i.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) && i.getClientRects().length);
            if (!eligible() || user.value || input.value) return;
            globalThis.__avenSubmitLogin = () => {
              if (eligible() && [user,input].every(i => i.value && i.matches(':autofill')))
                HTMLFormElement.prototype.requestSubmit.call(form, button);
            };
          })())JS",
          base::NullCallback(), ISOLATED_WORLD_ID_CHROME_INTERNAL);
    }
    driver->FillSuggestionById(
        login->username_element_renderer_id,
        login->password_element_renderer_id,
        base::SysNSStringToUTF16(fields[@"username"]),
        base::SysNSStringToUTF16(password),
        autofill::AutofillSuggestionTriggerSource::kManualFallbackPasswords);
    if (submit) {
      frame->ExecuteJavaScriptInIsolatedWorld(
          uR"JS((() => {
            const finish = globalThis.__avenSubmitLogin;
            delete globalThis.__avenSubmitLogin;
            finish?.();
          })())JS",
          base::NullCallback(), ISOLATED_WORLD_ID_CHROME_INTERNAL);
    }
    completion(YES);
    return;
  }
  autofill::AutofillDriver* driver =
      autofill::ContentAutofillDriver::GetForRenderFrameHost(frame);
  const bool payment = fields[@"cc-number"] != nil;
  if (!driver || !driver->IsActive() ||
      !(payment ? autofill::prefs::IsAutofillPaymentMethodsEnabled(prefs)
                : autofill::prefs::IsAutofillProfileEnabled(prefs))) {
    completion(NO);
    return;
  }
  // Limit contact or card fill to one same-origin form with explicit
  // autocomplete hints.
  using Field = std::pair<autofill::FieldGlobalId, std::u16string>;
  std::vector<Field> targets;
  int matches = 0;
  driver->GetAutofillManager().ForEachCachedForm(
      [&](const autofill::FormStructure& form) {
        if (form.main_frame_origin() != origin ||
            !origin.IsSameOriginWith(form.source_url()) ||
            (!form.target_url().is_empty() &&
             !origin.IsSameOriginWith(form.target_url())))
          return;
        std::vector<Field> candidates;
        int card_numbers = 0;
        for (const auto& field : form.fields()) {
          if (field->host_frame() != driver->GetFrameToken() ||
              field->origin() != origin || !field->is_focusable() ||
              !field->is_visible() || !field->is_enabled() ||
              field->is_readonly() || !field->value().empty() ||
              !field->IsTextInputElement() ||
              field->form_control_type() ==
                  autofill::FormControlType::kInputPassword)
            continue;
          NSString* key =
              base::SysUTF8ToNSString(field->autocomplete_attribute());
          NSString* value = fields[key];
          if (!value.length || [key hasPrefix:@"cc-"] != payment)
            continue;
          if ([key isEqualToString:@"cc-number"])
            ++card_numbers;
          candidates.emplace_back(field->global_id(),
                                  base::SysNSStringToUTF16(value));
        }
        if (!candidates.empty() && (!payment || card_numbers == 1)) {
          ++matches;
          targets = std::move(candidates);
        }
      });
  if (matches != 1) {
    completion(NO);
    return;
  }
  for (const auto& [target, value] : targets)
    driver->ApplyFieldAction(autofill::mojom::FieldActionType::kReplaceAll,
                             autofill::mojom::ActionPersistence::kFill, target,
                             value);
  completion(YES);
}

- (void)extractEssentialPreview:(void (^)(NSString*))completion {
  if (_accessLocked || !_contents || _closing || _contents->IsLoading() ||
      !_contents->GetLastCommittedURL().SchemeIs("https") ||
      !_contents->GetController().GetLastCommittedEntry() ||
      _contents->GetController().GetLastCommittedEntry()->GetPageType() !=
          content::PAGE_TYPE_NORMAL) {
    completion(nil);
    return;
  }
  auto* frame = _contents->GetPrimaryMainFrame();
  const auto document = frame->GetWeakDocumentPtr();
  const std::string script =
#include "aven_embedder/aven_essential_preview_script.inc"
      ;
  __weak AVPageImpl* weak = self;
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script), base::BindOnce(^(base::Value result) {
        AVPageImpl* page = weak;
        const auto* snapshot = result.GetIfString();
        if (!page || page->_accessLocked ||
            !document.AsRenderFrameHostIfValid() || !snapshot ||
            snapshot->size() > 131072) {
          completion(nil);
          return;
        }
        completion(base::SysUTF8ToNSString(*snapshot));
      }),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}
- (double)zoomFactor {
  return blink::ZoomLevelToZoomFactor(
      zoom::ZoomController::GetZoomLevelForWebContents(_contents.get()));
}
- (NSInteger)findMatchCount {
  return _findMatchCount;
}
- (NSInteger)findActiveMatch {
  return _findActiveMatch;
}
- (NSString*)failure {
  return _failure;
}
- (void)notifyChange {
  if (_deferredTrim && !_visible && !_closing && !_accessLocked) {
    // Revisit a skipped page on media/capture changes, outside its callback.
    _deferredTrim = NO;
    [_engine schedulePresentationTrim:1];
  }
  [_engine.eventSink pageDidChange:_identifier];
}
- (void)loadLinkPreview:(NSURL*)URL {
  _linkPreview = YES;
  [self updatePresentationRetention];
  self.ignoresSiteStyles = YES;
  self.audioMuted = YES;
  [self loadWebLink:URL];
}
- (void)promoteLinkPreview {
  if (!_linkPreview || !_contents)
    return;
  _linkPreview = NO;
  ClearLinkPreviewZoom(_contents->GetPrimaryMainFrame());
  self.audioMuted = NO;
}
- (BOOL)insertMediaText:(NSString*)text {
  if (_accessLocked || !_visible || !_contents || _closing ||
      text.length == 0 || text.length > 262144 || _contents->IsLoading())
    return NO;
  auto* view = static_cast<content::RenderWidgetHostViewMac*>(
      _contents->GetRenderWidgetHostView());
  if (!view || view->GetTextInputType() == ui::TEXT_INPUT_TYPE_NONE)
    return NO;
  static_cast<content::WebContentsImpl*>(_contents.get())
      ->ExecuteEditCommand("InsertText", base::SysNSStringToUTF16(text));
  return YES;
}
- (void)loadURL:(NSURL*)URL {
  [self loadURL:URL webLink:NO];
}
- (void)loadWebLink:(NSURL*)URL {
  [self loadURL:URL webLink:YES];
}
- (void)loadURL:(NSURL*)URL webLink:(BOOL)webLink {
  if (!_contents || _accessLocked || _closing)
    return;
  GURL url(base::SysNSStringToUTF8(URL.absoluteString));
  if (!IsBrowserNavigationURL(url) ||
      (_linkPreview && !url.SchemeIsHTTPOrHTTPS()) ||
      (_contents->GetBrowserContext()->IsOffTheRecord() &&
       IsPrivateInternalURL(url))) {
    _failure = @"This address cannot be opened.";
    [self notifyChange];
    return;
  }
  // SettingsUI reads its Autofill client even when opening only site
  // permissions.
  if (url.SchemeIs("chrome") && url.host() == "settings")
    autofill::ChromeAutofillClient::CreateForWebContents(_contents.get());
  content::NavigationController::LoadURLParams params(url);
  // Like Chromium's web-originated toolbar drops, this URL came from a page
  // and must not get browser-initiated cookie or Fetch Metadata semantics.
  if (webLink)
    params.initiator_origin = url::Origin();
  _contents->GetController().LoadURLWithParams(params);
}
- (void)goBack {
  if ([self canGoBack])
    _contents->GetController().GoBack();
}
- (void)goForward {
  if ([self canGoForward])
    _contents->GetController().GoForward();
}
- (void)reload {
  if (!_contents || _accessLocked || _closing)
    return;
  _contents->GetController().Reload(content::ReloadType::NORMAL, true);
}
- (void)stop {
  if (!_contents)
    return;
  _contents->Stop();
}
- (void)performAction:(AVPageAction)action {
  if (_accessLocked || !_contents || _closing)
    return;
  switch (action) {
    case AVPageActionReloadBypassingCache:
      _contents->GetController().Reload(content::ReloadType::BYPASSING_CACHE,
                                        true);
      break;
    case AVPageActionZoomIn:
      zoom::PageZoom::Zoom(_contents.get(), content::PAGE_ZOOM_IN);
      break;
    case AVPageActionZoomOut:
      zoom::PageZoom::Zoom(_contents.get(), content::PAGE_ZOOM_OUT);
      break;
    case AVPageActionResetZoom:
      zoom::PageZoom::Zoom(_contents.get(), content::PAGE_ZOOM_RESET);
      break;
    case AVPageActionPrint:
      if (Profile::FromBrowserContext(_contents->GetBrowserContext())
              ->GetPrefs()
              ->GetBoolean(prefs::kPrintingEnabled) &&
          !_contents->IsCrashed() && !self.nativeView.window.attachedSheet)
        printing::StartBasicPrint(_contents.get());
      break;
    case AVPageActionSavePage:
      if (content::IsSavableURL(_contents->GetLastCommittedURL()) &&
          DownloadPrefs::FromBrowserContext(_contents->GetBrowserContext())
                  ->download_restriction() !=
              policy::DownloadRestriction::ALL_FILES &&
          (!g_browser_process->local_state() ||
           g_browser_process->local_state()->GetBoolean(
               prefs::kAllowFileSelectionDialogs)))
        _contents->OnSavePage();
      break;
    case AVPageActionDeveloperTools:
      _pendingDevToolsPanel.clear();
      DevToolsWindow::OpenDevToolsWindow(
          _contents.get(), DevToolsToggleAction::Toggle(),
          DevToolsOpenedByAction::kMainMenuOrMainShortcut);
      break;
    case AVPageActionJavaScriptConsole:
      [self openDevToolsPanel:"console"];
      break;
    case AVPageActionNetworkInspector:
      [self openDevToolsPanel:"network"];
      break;
    case AVPageActionPerformancePanel:
      [self openDevToolsPanel:"timeline"];
      break;
    case AVPageActionSourcesPanel:
      [self openDevToolsPanel:"sources"];
      break;
    case AVPageActionPictureInPicture:
      _meetingVisibilityTimer.Stop();
      [self enterPictureInPictureAutomatically:NO];
      break;
    case AVPageActionExitPictureInPicture:
      _pipDismissed = _pipBackground;
      [self exitPictureInPicture];
      break;
    case AVPageActionStopDeviceCapture:
      [self stopDeviceCapture];
      break;
    case AVPageActionTogglePlayback:
      if (self.canTogglePlayback)
        _delegate->TogglePlayback(self.mediaPlaying);
      break;
    case AVPageActionPreviousTrack:
      if (self.canGoToPreviousTrack)
        content::MediaSession::GetIfExists(_contents.get())->PreviousTrack();
      break;
    case AVPageActionNextTrack:
      if (self.canGoToNextTrack)
        content::MediaSession::GetIfExists(_contents.get())->NextTrack();
      break;
    case AVPageActionInspectElements:
      _pendingDevToolsPanel.clear();
      DevToolsWindow::OpenDevToolsWindow(
          _contents.get(), DevToolsToggleAction::Inspect(),
          DevToolsOpenedByAction::kInspectorModeShortcut);
      break;
    case AVPageActionShowCertificate: {
      NSWindow* window = self.nativeView.window;
      if (!self.hasCertificate || !window || window.attachedSheet)
        break;
      auto* entry = _contents->GetController().GetVisibleEntry();
      auto chain = net::x509_util::CreateSecCertificateArrayForX509Certificate(
          entry->GetSSL().certificate.get());
      if (!chain)
        break;
      auto policy = base::apple::ScopedCFTypeRef<SecPolicyRef>(
          SecPolicyCreateSSL(true, (__bridge CFStringRef)self.URL.host));
      if (!policy)
        break;
      SFCertificatePanel* panel = [[SFCertificatePanel alloc] init];
      [panel setPolicies:(__bridge id)policy.get()];
      [panel beginSheetForWindow:window
                   modalDelegate:nil
                  didEndSelector:nil
                     contextInfo:nil
                    certificates:(__bridge NSArray*)chain.get()
                       showGroup:YES];
      [panel.certificateView setEditableTrust:NO];
      break;
    }
    case AVPageActionViewSource:
      if (DevToolsWindow::AllowDevToolsFor(
              Profile::FromBrowserContext(_contents->GetBrowserContext()),
              _contents.get()) &&
          _contents->GetController().CanViewSource())
        _contents->GetPrimaryMainFrame()->ViewSource();
      break;
  }
}
- (void)findText:(NSString*)text forward:(BOOL)forward next:(BOOL)next {
  if (!_contents || _accessLocked || _closing)
    return;
  if (text.length == 0) {
    [self stopFinding];
    return;
  }
  auto query = base::SysNSStringToUTF16(text);
  auto options = blink::mojom::FindOptions::New();
  options->forward = forward;
  options->new_session = !next || _findRequestID < 0 || query != _findText;
  if (options->new_session) {
    _findMatchCount = 0;
    _findActiveMatch = 0;
  }
  _findText = query;
  _contents->Find(query, std::move(options), false,
                  [self](int request_id) { _findRequestID = request_id; });
  [self notifyChange];
}
- (void)stopFinding {
  if (!_contents)
    return;
  _findRequestID = -1;
  _findText.clear();
  _findMatchCount = 0;
  _findActiveMatch = 0;
  _contents->StopFinding(content::STOP_FIND_ACTION_CLEAR_SELECTION);
  [self notifyChange];
}
- (void)setVisible:(BOOL)visible {
  if (!_contents) {
    _nativeHost.hidden = YES;
    return;
  }
  visible = visible && !_accessLocked;
  if (!visible && _sitePreviewToken)
    [self applyTransparency];
  // Each selection reconciles every page. A hidden tab that has already
  // completed this transition needs neither a second WasHidden nor a layout.
  // Keep window attachment and automatic PiP eligibility up to date.
  if (!visible && !_visible && _hiddenSince && !_accessLocked && !_closing &&
      !_fullscreenHost && !_devTools && _nativeHost.hidden &&
      _contents->GetNativeView().GetNativeNSView().hidden &&
      _contents->GetVisibility() == content::Visibility::HIDDEN) {
    [self updatePresentationRetention];
    [self updatePictureInPicture];
    return;
  }
  if (visible || _accessLocked || _closing) {
    _hiddenSince = 0;
    _trimmedSpares = NO;
    _deferredTrim = NO;
    _releasedPresentation = NO;
  } else if (_visible && !_linkPreview) {
    _hiddenSince = NSProcessInfo.processInfo.systemUptime;
    [_engine schedulePresentationTrim:15];
  }
  _visible = visible;
  if (!visible)
    [self exitContentFullscreen:nil];
  [self updatePresentationRetention];
  if (!visible)
    [self cancelPasswordPrompt];
  _nativeHost.hidden = !visible;
  _contents->GetNativeView().GetNativeNSView().hidden = !visible;
  if (visible)
    _contents->WasShown();
  else
    _contents->WasHidden();
  [self updatePictureInPicture];
  [self layoutContent];
}
- (BOOL)hasDisplayFrame {
  if (!_contents || _closing || _accessLocked || !_visible)
    return NO;
  auto* view = static_cast<content::RenderWidgetHostViewMac*>(
      _contents->GetRenderWidgetHostView());
  return view && PageCompositorHasFrame(view->BrowserCompositor());
}
- (NSString*)cachedDisplayFrameID {
  if (!_contents || _closing || _accessLocked || _linkPreview ||
      !_nativeHost.window ||
      _contents->GetNativeView().GetNativeNSView().window != _nativeHost.window)
    return nil;
  auto* view = static_cast<content::RenderWidgetHostViewMac*>(
      _contents->GetRenderWidgetHostView());
  auto* compositor = view ? view->BrowserCompositor() : nullptr;
  if (!PageCompositorHasFrame(compositor) ||
      !compositor->GetDelegatedFrameHost()->HasSavedFrame())
    return nil;
  const auto* frame = compositor->GetLastCALayerParams();
  const NSSize size = _contents->GetNativeView().GetNativeNSView().frame.size;
  if (frame->scale_factor != _nativeHost.window.backingScaleFactor ||
      frame->pixel_size.width() !=
          std::ceil(size.width) * frame->scale_factor ||
      frame->pixel_size.height() !=
          std::ceil(size.height) * frame->scale_factor)
    return nil;
  return base::SysUTF8ToNSString(compositor->GetRootFrameSinkId().ToString());
}
- (BOOL)accessLocked {
  return _accessLocked;
}
- (void)setAccessLocked:(BOOL)locked {
  if (_accessLocked == locked || !_contents || _closing)
    return;
  _accessLocked = locked;
  if (locked) {
    [self stopDeviceCapture];
    _audioMutedBeforeLock = _contents->IsAudioMuted();
    _contents->SetAudioMuted(true);
    [self cancelPasswordPrompt];
    [_permissionRequest respond:AVPermissionDecisionDismiss];
    _delegate->CancelDialogsForLock();
    [self exitPictureInPicture];
    NSWindow* window = self.nativeView.window;
    NSResponder* responder = window.firstResponder;
    if ([responder isKindOfClass:NSView.class] &&
        [(NSView*)responder isDescendantOf:self.nativeView]) {
      [window makeFirstResponder:nil];
    }
    if (DevToolsWindow::GetInstanceForInspectedWebContents(_contents.get())) {
      DevToolsWindow::OpenDevToolsWindow(
          _contents.get(), DevToolsToggleAction::Toggle(),
          DevToolsOpenedByAction::kMainMenuOrMainShortcut);
    }
    [self setVisible:NO];
    _contents->SetPageFrozen(true);
  } else {
    _contents->SetPageFrozen(false);
    _contents->SetAudioMuted(_audioMutedBeforeLock);
  }
  [_nativeHost setAccessibilityHidden:locked];
  [_contents->GetNativeView().GetNativeNSView() setAccessibilityHidden:locked];
  [self notifyChange];
}
- (void)resizeTo:(NSSize)size {
  if (!_contents || _closing || !std::isfinite(size.width) ||
      !std::isfinite(size.height) || size.width < 1 || size.height < 1 ||
      size.width > std::numeric_limits<int>::max() ||
      size.height > std::numeric_limits<int>::max())
    return;
  if (!NSEqualSizes(_nativeHost.frame.size, size)) {
    if (!_visible) {
      auto* view = static_cast<content::RenderWidgetHostViewMac*>(
          _contents->GetRenderWidgetHostView());
      if (view && view->BrowserCompositor())
        view->BrowserCompositor()->SetPreserveCompositorOnHide(false);
    }
    [_nativeHost setFrameSize:size];
  } else {
    [self layoutContent];
  }
}
- (void)requestHiddenMeeting:(content::WeakDocumentPtr)document
                       until:(base::TimeTicks)deadline {
  if (!_contents || _closing || _accessLocked || _visible || !_pipBackground ||
      _pipDismissed || _linkPreview || base::TimeTicks::Now() >= deadline ||
      document.AsRenderFrameHostIfValid() != _contents->GetPrimaryMainFrame() ||
      _contents->GetController().GetPendingEntry() || !self.meeting ||
      PictureInPictureWindowManager::GetInstance()->GetWebContents() ||
      !aven::MeetingPictureHandler(_contents.get(), true))
    return;

  if (aven::AwaitingMeetingVisibility(_contents.get())) {
    __weak AVPageImpl* weakPage = self;
    _meetingVisibilityTimer.Start(
        FROM_HERE, aven::kMeetingVisibilityPoll, base::BindOnce(^{
          [weakPage requestHiddenMeeting:document until:deadline];
        }));
    return;
  }
  [self enterPictureInPictureAutomatically:YES];
}
- (void)updatePictureInPicture {
  if (!_contents || _closing || _accessLocked)
    return;
  NSWindow* source = self.nativeView.window;
  BOOL background = !_visible || !NSApp.active || source.miniaturized ||
                    (self.pictureInPicture && !source.keyWindow);
  const auto change =
      aven::PictureChange(_pipBackground, background, self.pictureInPicture,
                          _pipAutomatic, _pipDismissed);
  _pipBackground = background;
  if (_visible)
    _meetingVisibilityTimer.Stop();
  if (!background)
    _pipDismissed = NO;
  if (change == aven::PictureTransition::kExit)
    [self exitPictureInPicture];
  if (change == aven::PictureTransition::kEnter) {
    if (!_visible && self.meeting) {
      [self requestHiddenMeeting:_contents->GetPrimaryMainFrame()
                                     ->GetWeakDocumentPtr()
                           until:base::TimeTicks::Now() +
                                 aven::kMeetingVisibilityTimeout];
    } else {
      [self enterPictureInPictureAutomatically:YES];
    }
  }
}
- (void)enterPictureInPictureAutomatically:(BOOL)automatic {
  if (!_contents || _closing || _accessLocked || _linkPreview ||
      self.pictureInPicture || (automatic && _pipDismissed))
    return;
  if (self.meeting) {
    auto* session = aven::MeetingPictureHandler(_contents.get(), automatic);
    if (!session)
      return;
    _pipAutomatic = automatic;
    aven::DispatchMeetingPicture(session, automatic);
  } else {
    if (automatic && !aven::AutomaticVideoAllowed(_contents.get()))
      return;
    _pipAutomatic = automatic;
    if (!_delegate->EnterPlayingVideoPictureInPicture())
      _pipAutomatic = NO;
  }
}
- (void)exitPictureInPicture {
  _meetingVisibilityTimer.Stop();
  auto* manager = PictureInPictureWindowManager::GetInstance();
  if (_contents && manager->GetWebContents() == _contents.get())
    manager->ExitPictureInPicture();
  _pipAutomatic = NO;
  [self notifyChange];
}
- (void)activateFromPictureInPicture {
  [self exitPictureInPicture];
  [_engine.eventSink pageRequestedActivation:_identifier];
}
- (void)activatePageHost {
  if (_accessLocked || _closing || !_contents)
    return;
  if (_fullscreenHost) {
    [_fullscreenHost.window makeKeyAndOrderFront:nil];
    _contents->Focus();
    return;
  }
  [self activateFromPictureInPicture];
}
- (void)focus {
  if (_accessLocked || !_contents || _closing)
    return;
  if (_visible && _nativeHost.window) {
    static uint64_t focus_order = 0;
    _extensionFocusOrder = ++focus_order;
  }
  _contents->Focus();
  NSWindow* window = _nativeHost.window;
  if (!window.isKeyWindow || _nativeHost.alphaValue == 0 ||
      PageHostContainsFirstResponder(_nativeHost)) {
    return;
  }
  // Adopted contents can report focus before their renderer joins this window.
  auto* view = _contents->GetRenderWidgetHostView();
  NSView* renderer = view ? view->GetNativeView().GetNativeNSView() : nil;
  if (renderer.window == window && !renderer.isHiddenOrHasHiddenAncestor) {
    [window makeFirstResponder:renderer];
  }
}
- (void)requestClose:(void (^)(BOOL))completion {
  if (_closeCompletion) {
    completion(NO);
    return;
  }
  if (!_contents->NeedToFireBeforeUnload() &&
      !DevToolsWindow::NeedsToInterceptBeforeUnload(_contents.get())) {
    completion(YES);
    return;
  }
  _closeCompletion = [completion copy];
  if (!DevToolsWindow::InterceptPageBeforeUnload(_contents.get()))
    _contents->DispatchBeforeUnload(false);
}
@end

class AvenDownloads : public download::AllDownloadItemNotifier::Observer {
 public:
  AvenDownloads(AVEngineImpl* engine, Profile* profile, NSString* identifier)
      : engine_(engine),
        profile_id_(identifier),
        notifier_(profile->GetDownloadManager(), this) {
    aven::ApplyAutomaticDownloadDefault(profile, manager());
    PublishAll();
    if (!profile->IsOffTheRecord()) {
      DownloadCoreServiceFactory::GetForBrowserContext(profile)
          ->InitializeHistory(
              DownloadCoreService::DownloadHistoryLoadTrigger::kDownloadsPage);
    }
  }
  content::DownloadManager* manager() { return notifier_.GetManager(); }
  void Refresh() { PublishAll(); }
  void OnManagerInitialized(content::DownloadManager*) override {
    PublishAll();
  }
  void OnDownloadCreated(content::DownloadManager*,
                         download::DownloadItem* item) override {
    Publish(item);
    if (!Included(item) || item->GetDownloadCreationType() ==
                               download::DownloadItem::TYPE_HISTORY_IMPORT)
      return;
    AVEngineImpl* engine = engine_;
    auto* contents = content::DownloadItemUtils::GetOriginalWebContents(item);
    for (AVPageImpl* page in engine->_pages.allValues) {
      if (page->_contents.get() != contents)
        continue;
      NSPoint origin = page->_lastClick;
      if (!item->HasUserGesture() || page->_lastClickTime.is_null() ||
          base::TimeTicks::Now() - page->_lastClickTime > base::Seconds(5)) {
        NSView* view = page.nativeView;
        origin = [view.window
            convertPointToScreen:[view convertPoint:NSMakePoint(
                                                        NSMidX(view.bounds),
                                                        NSMidY(view.bounds))
                                             toView:nil]];
      }
      [engine.eventSink downloadDidStart:Identifier(item)
                                    page:page.identifier
                             screenPoint:origin];
      break;
    }
  }
  void OnDownloadUpdated(content::DownloadManager*,
                         download::DownloadItem* item) override {
    Publish(item);
  }
  void OnDownloadRemoved(content::DownloadManager*,
                         download::DownloadItem* item) override {
    [engine_.eventSink downloadWasRemoved:Identifier(item)];
  }

 private:
  bool Included(download::DownloadItem* item) {
    return !item->IsTransient() && !item->IsSavePackageDownload();
  }
  NSString* Identifier(download::DownloadItem* item) {
    return [profile_id_ stringByAppendingFormat:@":%@", base::SysUTF8ToNSString(
                                                            item->GetGuid())];
  }
  void PublishAll() {
    if (!manager())
      return;
    download::SimpleDownloadManager::DownloadVector items;
    manager()->GetAllDownloads(&items);
    for (auto& item : items)
      Publish(item.get());
  }
  void Publish(download::DownloadItem* item) {
    if (!Included(item))
      return;
    NSString* path = base::SysUTF8ToNSString(item->GetTargetFilePath().value());
    [engine_.eventSink downloadDidChange:@{
      @"id" : Identifier(item),
      @"profile" : profile_id_,
      @"name" :
          base::SysUTF8ToNSString(item->GetFileNameToReportUser().value()),
      @"path" : path,
      @"source" : base::SysUTF8ToNSString(item->GetURL().spec()),
      @"mime" : base::SysUTF8ToNSString(item->GetMimeType()),
      @"state" : @(item->GetState()),
      @"started" : @(item->GetStartTime().InSecondsFSinceUnixEpoch()),
      @"received" : @(item->GetReceivedBytes()),
      @"total" : @(item->GetTotalBytes()),
      @"speed" : @(item->CurrentSpeed()),
      @"paused" : @(item->IsPaused()),
      @"canResume" : @(item->CanResume()),
      @"blocked" : @(item->IsDangerous() || item->IsInsecure())
    }];
  }
  __weak AVEngineImpl* engine_;
  __strong NSString* profile_id_;
  download::AllDownloadItemNotifier notifier_;
};

#include "aven_embedder/profile_cookie_link.inc"
#include "aven_embedder/profile_login_provider.inc"
#include "aven_embedder/profile_removals.inc"

@implementation AVEngineImpl
@synthesize eventSink = _eventSink;
- (instancetype)init {
  if ((self = [super init])) {
    _pages = [[NSMutableDictionary alloc] init];
    _networks = [[AVSpaceNetworks alloc] init];
    [_networks registerRegularContext];
    __weak AVEngineImpl* weakOwner = self;
    _memoryPressure = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
        dispatch_get_main_queue());
    dispatch_source_set_event_handler(_memoryPressure, ^{
      AVEngineImpl* owner = weakOwner;
      if (!owner || owner->_shuttingDown)
        return;
      [owner trimPresentationsUnderPressure:YES];
      [owner->_privateSession trimPresentationsUnderPressure:YES];
    });
    dispatch_resume(_memoryPressure);
    __weak AVEngineImpl* networkOwner = self;
    _networks.events = ^{ return networkOwner.eventSink; };
    _networks.allowsProfile = ^BOOL(NSString* identifier) { return [networkOwner canLoadProfile:identifier]; };
    auto* prefs = g_browser_process->local_state();
    if (prefs &&
        !prefs->IsManagedPreference(prefs::kDevToolsRemoteDebuggingEnabled))
      prefs->SetBoolean(prefs::kDevToolsRemoteDebuggingEnabled, false);
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[
           NSApplicationDidBecomeActiveNotification,
           NSApplicationDidResignActiveNotification,
           NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
           NSWindowDidMiniaturizeNotification,
           NSWindowDidDeminiaturizeNotification
         ]) {
      [center addObserver:self
                 selector:@selector(presentationDidChange:)
                     name:name
                   object:nil];
    }
    if (prefs) {
      _debuggingPreferences.Init(prefs);
      __weak AVEngineImpl* weakEngine = self;
      auto changed = base::BindRepeating(^{
        [weakEngine reportDebuggingState];
      });
      _debuggingPreferences.Add(prefs::kDevToolsRemoteDebuggingAllowed,
                                changed);
      _debuggingPreferences.Add(prefs::kDevToolsRemoteDebuggingEnabled,
                                changed);
      [self reportDebuggingState];
    }
  }
  return self;
}
- (void)schedulePresentationTrim:(NSTimeInterval)delay {
  if (_shuttingDown ||
      (_presentationTimer &&
       _presentationTimer.fireDate.timeIntervalSinceNow <= delay))
    return;
  [_presentationTimer invalidate];
  __weak AVEngineImpl* weakOwner = self;
  _presentationTimer = [NSTimer
      scheduledTimerWithTimeInterval:delay
                             repeats:NO
                               block:^(NSTimer* timer) {
                                 AVEngineImpl* owner = weakOwner;
                                 if (!owner ||
                                     owner->_presentationTimer != timer)
                                   return;
                                 owner->_presentationTimer = nil;
                                 [owner trimPresentationsUnderPressure:NO];
                               }];
  _presentationTimer.tolerance = std::min(2.0, delay / 4);
}
- (void)trimPresentationsUnderPressure:(BOOL)pressure {
  if (_shuttingDown)
    return;
  // One pass off the selection path. Newest hidden tabs in each window
  // retain their own suspended compositor, even across Space changes.
  NSArray<AVPageImpl*>* pages =
      [_pages.allValues sortedArrayUsingComparator:^NSComparisonResult(
                            AVPageImpl* a, AVPageImpl* b) {
        if (a->_hiddenSince == b->_hiddenSince)
          return NSOrderedSame;
        return a->_hiddenSince > b->_hiddenSince ? NSOrderedAscending
                                                 : NSOrderedDescending;
      }];
  struct WindowBudget {
    int frames = 0;
    int64_t bytes = 0;
  };
  std::map<NSWindow*, WindowBudget> budgets;
  NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
  NSTimeInterval next = 0;
  for (AVPageImpl* page in pages) {
    if (!page->_contents || page->_accessLocked || page->_closing ||
        page->_linkPreview)
      continue;
    const bool candidate =
        page->_hiddenSince && !page->_releasedPresentation && !page->_visible;
    // Opt-in diagnostics only. A renderer can serve several tabs. Record
    // the same PID on each owner, never sum their footprints as tab costs.
    const bool diagnose =
        VLOG_IS_ON(1) && !_privateProfile &&
        !_encryptedProfiles.contains(ProfileStorageKey(page->_profileID));
    if (!candidate && !diagnose)
      continue;
    NSWindow* window = page->_nativeHost.window;
    auto* view = static_cast<content::RenderWidgetHostViewMac*>(
        page->_contents->GetRenderWidgetHostView());
    auto* compositor = view ? view->BrowserCompositor() : nullptr;
    if (diagnose) {
      auto* frame = page->_contents->GetPrimaryMainFrame();
      if (frame && frame->IsRenderFrameLive()) {
        const auto& process = frame->GetProcess()->GetProcess();
        if (process.IsValid()) {
          struct rusage_info_v4 usage = {};
          const bool sampled =
              proc_pid_rusage(process.Pid(), RUSAGE_INFO_V4,
                              reinterpret_cast<rusage_info_t*>(&usage)) == 0;
          VLOG(1) << "AvenTab tab=" << base::SysNSStringToUTF8(page.identifier)
                  << " window=" << window.windowNumber
                  << " visible=" << !!page->_visible << " pid=" << process.Pid()
                  << " footprint=" << (sampled ? usage.ri_phys_footprint : 0)
                  << " sink="
                  << (compositor ? compositor->GetRootFrameSinkId().ToString()
                                 : "none");
        }
      }
    }
    if (!candidate)
      continue;
    auto& budget = budgets[window];
    bool keep = false;
    if (window && PageCompositorHasFrame(compositor) &&
        compositor->GetDelegatedFrameHost()->HasSavedFrame()) {
      const auto pixels = compositor->GetLastCALayerParams()->pixel_size;
      budget.bytes += 4LL * pixels.width() * pixels.height();
      // Keep recent returns ready regardless of idle time. Under pressure,
      // only protect the two most recent usable frames in each window.
      ++budget.frames;
      keep = budget.frames <= 2 || (!pressure && budget.frames <= 5 &&
                                    budget.bytes <= 96 * 1024 * 1024);
      if (keep && page->_trimmedSpares)
        continue;
    }
    // A short burst of switches may temporarily exceed the window budget.
    NSTimeInterval remaining = 15 - (now - page->_hiddenSince);
    if (pressure || remaining <= 0) {
      [page trimHiddenPresentationKeepingFrame:keep];
    } else if (!next || remaining < next) {
      next = remaining;
    }
  }
  if (next)
    [self schedulePresentationTrim:std::max(1.0, next)];
}
- (void)presentationDidChange:(NSNotification*)notification {
  // Becoming key and becoming active can arrive in either order.
  if (_visibilityUpdatePending || _shuttingDown)
    return;
  _visibilityUpdatePending = YES;
  __weak AVEngineImpl* weakEngine = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    AVEngineImpl* engine = weakEngine;
    if (!engine || engine->_shuttingDown)
      return;
    engine->_visibilityUpdatePending = NO;
    for (AVPageImpl* page in engine->_pages.allValues)
      [page updatePictureInPicture];
    AVEngineImpl* privateEngine = engine->_privateSession;
    if (privateEngine) {
      for (AVPageImpl* page in privateEngine->_pages.allValues)
        [page updatePictureInPicture];
    }
  });
}
- (instancetype)initWithPrivateProfile:(Profile*)profile
                            identifier:(NSString*)identifier
                                parent:(AVEngineImpl*)parent {
  if ((self = [super init])) {
    _pages = [[NSMutableDictionary alloc] init];
    _privateProfile = profile;
    _privateProfileID = [identifier copy];
    _regularEngine = parent;
    _networks = [[AVSpaceNetworks alloc] init];
    [_networks registerPrivateContext:profile];
    __weak AVEngineImpl* networkOwner = self;
    _networks.events = ^{ return networkOwner.eventSink; };
    _networks.allowsProfile = ^BOOL(NSString* value) { return [networkOwner canLoadProfile:value]; };
  }
  return self;
}
- (void)createPrivateSessionForProfile:(NSString*)profileID
                            completion:
                                (void (^)(id<AVEngine>, NSString*))completion {
  auto* command = base::CommandLine::ForCurrentProcess();
  if (_shuttingDown || _privateProfile || _privateSession ||
      self.debuggingListenerEnabled ||
      command->HasSwitch("remote-debugging-port") ||
      command->HasSwitch("remote-debugging-pipe")) {
    completion(nil, @"Close the active private session or turn off remote "
                    @"debugging first.");
    return;
  }
  if (![[NSUUID alloc] initWithUUIDString:profileID] ||
      _encryptedProfiles.contains(ProfileStorageKey(profileID))) {
    completion(nil, @"Invalid profile identifier.");
    return;
  }
  auto* manager = g_browser_process->profile_manager();
  auto path = manager->user_data_dir().AppendASCII(
      "Profile " + ProfileStorageKey(profileID));
  __weak AVEngineImpl* weak_self = self;
  manager->CreateProfileAsync(
      path, base::BindOnce(^(Profile* profile) {
        AVEngineImpl* owner = weak_self;
        if (!owner || owner->_shuttingDown || owner->_privateSession ||
            !profile ||
            owner->_encryptedProfiles.contains(ProfileStorageKey(profileID)) ||
            owner.debuggingListenerEnabled ||
            !IncognitoModePrefs::IsIncognitoTypeAllowed(
                profile, IncognitoModePrefs::IncognitoModeType::kStandard)) {
          completion(nil, @"Private browsing is unavailable for this profile.");
          return;
        }
        if (profile->HasPrimaryOTRProfile()) {
          completion(nil, @"A private session for this profile is still "
                          @"closing. Try again shortly.");
          return;
        }
        auto keep_alive = ScopedProfileKeepAlive::TryAcquire(
            profile, ProfileKeepAliveOrigin::kBrowserWindow);
        if (!keep_alive) {
          completion(nil, @"The browser profile is closing.");
          return;
        }
        Profile* otr = profile->GetPrimaryOTRProfile(/*create_if_needed=*/true);
        CHECK(otr && otr->IsOffTheRecord());
        AvenBeginPrivateProtection(otr);
        AVEngineImpl* session =
            [[AVEngineImpl alloc] initWithPrivateProfile:otr
                                              identifier:profileID
                                                  parent:owner];
        session->_privateParentKeepAlive = std::move(keep_alive);
        owner->_privateSession = session;
        [owner reportDebuggingState];
        completion(session, nil);
      }));
}
- (void)endPrivateSession {
  if (!_privateProfile || _shuttingDown)
    return;
  [self shutdown];
  Profile* profile = _privateProfile;
  _privateProfile = nullptr;
  AvenEndPrivateProtection(profile);
  ProfileDestroyer::DestroyOTRProfileWhenAppropriate(profile);
  _privateParentKeepAlive.reset();
  AVEngineImpl* parent = _regularEngine;
  if (parent && parent->_privateSession == self) {
    parent->_privateSession = nil;
    [parent reportDebuggingState];
  }
}
- (void)removeLinkedItem:(NSString*)itemKey
                revision:(NSString*)revision
                 profile:(NSString*)identifier
                    site:(NSString*)site
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(BOOL, BOOL))reply {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(identifier);
  if (key.empty() || _privateProfile || !valid()) {
    reply(NO, NO);
    return;
  }
  __weak AVEngineImpl* weak = self;
  const auto epoch = _profileEpochs[key];
  Profile* (^current)(void) = ^Profile* {
    AVEngineImpl* owner = weak;
    if (!owner || owner->_shuttingDown || ![owner canLoadProfile:identifier] ||
        owner->_encryptedProfiles.contains(key) ||
        owner->_profileEpochs[key] != epoch || !valid())
      return nullptr;
    auto found = owner->_profiles.find(key);
    if (found == owner->_profiles.end())
      return nullptr;
    auto* profile = found->second->profile();
    return profile && !profile->IsOffTheRecord() ? profile : nullptr;
  };
  Profile* profile = current();
  if (!profile) {
    reply(NO, NO);
    return;
  }
  if (!site) {
    auto* payments = RemovalPayments(profile);
    if (!payments || ![itemKey hasPrefix:@"card:"] || itemKey.length <= 5) {
      reply(NO, NO);
      return;
    }
    const auto guid = base::SysNSStringToUTF8([itemKey substringFromIndex:5]);
    const auto* card = payments->GetCreditCardByGUID(guid);
    if (!card) {
      reply(YES, NO);
      return;
    }
    if (card->record_type() != AvenCard::RecordType::kLocalCard ||
        ![CardRevision(*card) isEqual:revision]) {
      reply(NO, YES);
      return;
    }
    payments->RemoveByGUID(guid);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          auto* fresh = RemovalPayments(current());
          reply(fresh && !fresh->GetCreditCardByGUID(guid), NO);
        }),
        base::Seconds(1));
    return;
  }
  GURL realm("https://" + base::SysNSStringToUTF8(site) + "/");
  if (![itemKey hasPrefix:@"login:"] || !realm.is_valid() ||
      realm.host() != base::SysNSStringToUTF8(site) ||
      url::Origin::Create(realm).GetURL() != realm) {
    reply(NO, NO);
    return;
  }
  AvenLoginQuery::Start(profile, realm, ^(AvenLogins* rows) {
    Profile* owner = current();
    if (!owner || !rows) {
      reply(NO, NO);
      return;
    }
    for (const auto& row : *rows) {
      if (!row.primary_key || ![LoginKey(row) isEqual:itemKey])
        continue;
      auto store = ProfilePasswordStoreFactory::GetForProfile(
          owner, ServiceAccessType::EXPLICIT_ACCESS);
      if (!store || !MatchesAvenRealm(row, realm) ||
          ![LoginRevision(row) isEqual:revision]) {
        reply(NO, store && ![LoginRevision(row) isEqual:revision]);
        return;
      }
      store->RemoveLogin(FROM_HERE, row);
      AvenLoginQuery::Start(owner, realm, ^(AvenLogins* fresh) {
        reply(current() && fresh &&
                  std::ranges::none_of(*fresh,
                                       [&](const auto& item) {
                                         return item.primary_key &&
                                                [LoginKey(item)
                                                    isEqual:itemKey];
                                       }),
              NO);
      });
      return;
    }
    reply(YES, NO);
  });
}

- (void)profileItems:(NSString*)identifier
           passwords:(BOOL)passwords
               cards:(BOOL)cards
                page:(id<AVPage>)page
            document:(NSString*)document
               reply:(void (^)(NSArray<id<AVProfileLogin>>*, BOOL))reply {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(identifier);
  NSURL* address = page.committedURL;
  if (key.empty() || !address || !document.length || _privateProfile ||
      _encryptedProfiles.contains(key)) {
    reply(nil, YES);
    return;
  }
  const GURL url(base::SysNSStringToUTF8(address.absoluteString));
  const GURL realm = url::Origin::Create(url).GetURL();
  if (!url.is_valid() || !url.SchemeIs("https") || url.has_username() ||
      url.has_password() || url.has_port() || url.HostIsIPAddress()) {
    reply(nil, YES);
    return;
  }
  const auto epoch = _profileEpochs[key];
  __weak AVEngineImpl* weak = self;
  __weak id<AVPage> destination = page;
  Profile* (^current)(void) = ^Profile* {
    AVEngineImpl* engine = weak;
    id<AVPage> active = destination;
    id<AVEngineEvents> events = engine.eventSink;
    if (!engine || engine->_shuttingDown ||
        ![engine canLoadProfile:identifier] ||
        engine->_profileEpochs[key] != epoch ||
        engine->_encryptedProfiles.contains(key) || !active || active.loading ||
        active.accessLocked ||
        active.connectionSecurity != AVConnectionSecuritySecure ||
        ![active.committedURL isEqual:address] ||
        ![active.URL isEqual:address] ||
        ![active respondsToSelector:@selector(profileDocument)] ||
        ![active.profileDocument isEqual:document] ||
        ![active respondsToSelector:@selector(fillProfileFields:url:document:
                                              automaticSignIn:completion:)] ||
        ![events
            respondsToSelector:@selector(canSaveProfileEntry:page:profile:)] ||
        ![events canSaveProfileEntry:address page:active profile:identifier])
      return nullptr;
    auto found = engine->_profiles.find(key);
    if (found == engine->_profiles.end())
      return nullptr;
    Profile* profile = found->second->profile();
    return profile && !profile->IsOffTheRecord() ? profile : nullptr;
  };
  Profile* profile = current();
  if (!profile) {
    reply(nil, YES);
    return;
  }
  NSMutableArray* choices = [NSMutableArray array];
  // Listing offers opaque handles and masked metadata. No server cards, tokens
  // or security codes. Only an authenticated selection reaches the vault.
  BOOL partial = NO;
  if (cards) {
    auto* payments = ProfilePayments(profile);
    partial = !payments;
    if (payments) {
      for (const AvenCard* card : payments->GetLocalCreditCards()) {
        if (!card || card->record_type() != AvenCard::RecordType::kLocalCard ||
            card->guid().empty() || card->IsExpired(base::Time::Now()))
          continue;
        NSString* cardKey = [@"card:"
            stringByAppendingString:base::SysUTF8ToNSString(card->guid())];
        NSString* revision = CardRevision(*card);
        AVLocalLogin* choice = [[AVLocalLogin alloc] init];
        choice.payment = YES;
        choice.sourceKey = cardKey;
        choice.sourceRevision = revision;
        choice.username = [NSString
            stringWithFormat:@"•••• %@ · %02d/%02d",
                             base::SysUTF16ToNSString(card->LastFourDigits()),
                             card->expiration_month(),
                             card->expiration_year() % 100];
        choice.apply = ^(BOOL, BOOL (^valid)(void), void (^done)(BOOL)) {
          Profile* owner = current();
          id<AVPage> target = destination;
          id<AVEngineEvents> events = weak.eventSink;
          if (!owner || !target || !target.nativeView.window.isKeyWindow ||
              !valid() ||
              ![events
                  respondsToSelector:@selector(acceptProfileItem:key:profile:
                                               page:completion:)]) {
            done(NO);
            return;
          }
          const auto* selected = CurrentCard(owner, cardKey);
          if (!selected || ![CardRevision(*selected) isEqual:revision] ||
              !selected->IsValid()) {
            done(NO);
            return;
          }
          [events acceptProfileItem:@{
            @"cc-name" : base::SysUTF16ToNSString(
                selected->GetRawInfo(autofill::CREDIT_CARD_NAME_FULL)),
            @"cc-number" : base::SysUTF16ToNSString(selected->number()),
            @"cc-exp-month" : @(selected->expiration_month()).stringValue,
            @"cc-exp-year" : @(selected->expiration_year()).stringValue
          }
                                key:cardKey
                            profile:identifier
                               page:target
                         completion:done];
        };
        [choices addObject:choice];
      }
    }
  }
  if (!passwords ||
      !profile->GetPrefs()->GetBoolean(kAvenPasswordSuggestionsEnabled)) {
    reply(choices, partial);
    return;
  }
  AvenLoginQuery::Start(profile, realm, ^(AvenLogins* rows) {
    Profile* listing = current();
    if (!rows || !listing ||
        !listing->GetPrefs()->GetBoolean(kAvenPasswordSuggestionsEnabled)) {
      reply(listing && choices.count ? choices : nil, YES);
      return;
    }
    for (const auto& row : *rows) {
      if (!MatchesAvenRealm(row, realm))
        continue;
      const auto id_key = row.primary_key;
      const auto modified = row.date_password_modified;
      const auto created = row.date_created;
      const auto name = row.username_value;
      AVLocalLogin* choice = [[AVLocalLogin alloc] init];
      choice.username = base::SysUTF16ToNSString(name);
      NSString* loginKey = LoginKey(row);
      choice.sourceKey = loginKey;
      choice.sourceRevision = LoginRevision(row);
      const bool mediated = row.skip_zero_click;
      choice.allowsAutomaticSignIn = !row.skip_zero_click;
      choice.apply = ^(BOOL automatic, BOOL (^valid)(void),
                       void (^done)(BOOL)) {
        Profile* source = current();
        if (!source || !valid() ||
            !source->GetPrefs()->GetBoolean(kAvenPasswordSuggestionsEnabled)) {
          done(NO);
          return;
        }
        AvenLoginQuery::Start(source, realm, ^(AvenLogins* refreshed) {
          Profile* owner = current();
          id<AVPage> target = destination;
          if (!owner || !target || !refreshed || !valid() ||
              !owner->GetPrefs()->GetBoolean(kAvenPasswordSuggestionsEnabled) ||
              !target.nativeView.window.isKeyWindow) {
            done(NO);
            return;
          }
          for (const auto& login : *refreshed) {
            if (!MatchesAvenRealm(login, realm) ||
                login.primary_key != id_key || login.username_value != name ||
                login.date_created != created ||
                login.date_password_modified != modified ||
                login.skip_zero_click != mediated)
              continue;
            BOOL sign_in =
                automatic && !login.skip_zero_click &&
                !owner->GetPrefs()->IsManagedPreference(
                    password_manager::prefs::kCredentialsEnableAutosignin);
            NSDictionary* fields = @{
              @"username" : base::SysUTF16ToNSString(name),
              @"password" :
                  base::SysUTF16ToNSString(login.password_value.value())
            };
            id<AVEngineEvents> events = weak.eventSink;
            if (owner->GetPrefs()->GetBoolean(
                    password_manager::prefs::kCredentialsEnableService) &&
                [events
                    respondsToSelector:@selector(acceptProfileItem:key:profile:
                                                 page:completion:)]) {
              [events acceptProfileItem:fields
                                    key:loginKey
                                profile:identifier
                                   page:target
                             completion:done];
              return;
            }
            [target fillProfileFields:fields
                                  url:address
                             document:document
                      automaticSignIn:sign_in
                           completion:done];
            return;
          }
          done(NO);
        });
      };
      [choices addObject:choice];
    }
    reply(choices, partial);
  });
}

// Only the fields just entered and approved in Settings may reach this path.
// Acknowledge the new local identity only after the native store confirms it.
- (void)createLinkedItem:(NSString*)identifier
                    site:(NSString*)site
                  fields:(NSDictionary<NSString*, NSString*>*)fields
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(NSString*, NSString*))reply {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(identifier);
  if (key.empty() || _privateProfile || !valid()) {
    reply(nil, nil);
    return;
  }
  __weak AVEngineImpl* weak = self;
  const auto epoch = _profileEpochs[key];
  Profile* (^current)(void) = ^Profile* {
    AVEngineImpl* owner = weak;
    if (!owner || owner->_shuttingDown || ![owner canLoadProfile:identifier] ||
        owner->_encryptedProfiles.contains(key) ||
        owner->_profileEpochs[key] != epoch || !valid())
      return nullptr;
    auto found = owner->_profiles.find(key);
    if (found == owner->_profiles.end())
      return nullptr;
    auto* profile = found->second->profile();
    return profile && !profile->IsOffTheRecord() ? profile : nullptr;
  };
  Profile* profile = current();
  if (!profile) {
    reply(nil, nil);
    return;
  }
  if (!site) {
    auto* payments = ProfilePayments(profile);
    NSString* number = fields[@"cc-number"];
    NSString* name = fields[@"cc-name"];
    if (!payments || payments != RemovalPayments(profile) ||
        fields.count != 4 || !number.length || !name ||
        payments->GetCreditCardByNumber(base::SysNSStringToUTF8(number))) {
      reply(nil, nil);
      return;
    }
    AvenCard card;
    card.SetRawInfo(autofill::CREDIT_CARD_NUMBER,
                    base::SysNSStringToUTF16(number));
    card.SetRawInfo(autofill::CREDIT_CARD_NAME_FULL,
                    base::SysNSStringToUTF16(name));
    const int month = fields[@"cc-exp-month"].intValue;
    const int year = fields[@"cc-exp-year"].intValue;
    card.SetExpirationMonth(month);
    card.SetExpirationYear(year);
    if (!card.IsValid() || card.guid().empty() ||
        card.record_type() != AvenCard::RecordType::kLocalCard) {
      reply(nil, nil);
      return;
    }
    NSString* item =
        [@"card:" stringByAppendingString:base::SysUTF8ToNSString(card.guid())];
    payments->AddCreditCard(card);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          const auto* saved = CurrentCard(current(), item);
          if (!saved || saved->number() != base::SysNSStringToUTF16(number) ||
              saved->expiration_month() != month ||
              saved->expiration_year() != year ||
              saved->GetRawInfo(autofill::CREDIT_CARD_NAME_FULL) !=
                  base::SysNSStringToUTF16(name)) {
            reply(nil, nil);
            return;
          }
          reply(item, CardRevision(*saved));
        }),
        base::Seconds(1));
    return;
  }
  GURL realm("https://" + base::SysNSStringToUTF8(site) + "/");
  if (!realm.is_valid() || realm.host() != base::SysNSStringToUTF8(site) ||
      url::Origin::Create(realm).GetURL() != realm || fields.count != 2 ||
      !fields[@"password"].length || !fields[@"username"] ||
      !profile->GetPrefs()->GetBoolean(
          password_manager::prefs::kCredentialsEnableService)) {
    reply(nil, nil);
    return;
  }
  AvenLoginQuery::Start(profile, realm, ^(AvenLogins* rows) {
    Profile* owner = current();
    if (!rows || !owner ||
        !owner->GetPrefs()->GetBoolean(
            password_manager::prefs::kCredentialsEnableService)) {
      reply(nil, nil);
      return;
    }
    auto store = ProfilePasswordStoreFactory::GetForProfile(
        owner, ServiceAccessType::EXPLICIT_ACCESS);
    const auto username = base::SysNSStringToUTF16(fields[@"username"]);
    for (const auto& row : *rows) {
      if (row.signon_realm == realm.spec() &&
          (row.blocked_by_user || row.username_value == username)) {
        reply(nil, nil);
        return;
      }
    }
    if (!store) {
      reply(nil, nil);
      return;
    }
    password_manager::StoredCredential login;
    login.url = realm;
    login.signon_realm = realm.spec();
    login.username_value = username;
    login.password_value = password_manager::PasswordString(
        base::SysNSStringToUTF16(fields[@"password"]));
    login.type = password_manager::PasswordForm::Type::kManuallyAdded;
    login.in_store = password_manager::PasswordForm::Store::kProfileStore;
    login.skip_zero_click = true;
    const auto created = base::Time::Now();
    login.date_created = created;
    login.date_password_modified = created;
    __block void (^finish)(NSString*, NSString*) = reply;
    auto complete = ^(NSString* identity, NSString* revision) {
      auto callback = finish;
      finish = nil;
      if (callback)
        callback(identity, revision);
    };
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          complete(nil, nil);
        }),
        base::Seconds(10));
    store->AddLogin(
        std::move(login), base::BindOnce(^{
          Profile* active = current();
          if (!active || !finish) {
            complete(nil, nil);
            return;
          }
          AvenLoginQuery::Start(active, realm, ^(AvenLogins* fresh) {
            if (fresh && current()) {
              for (const auto& row : *fresh) {
                if (MatchesAvenRealm(row, realm) &&
                    row.date_created == created &&
                    row.username_value == username &&
                    row.password_value.value() ==
                        base::SysNSStringToUTF16(fields[@"password"])) {
                  complete(LoginKey(row), LoginRevision(row));
                  return;
                }
              }
            }
            complete(nil, nil);
          });
        }));
  });
}

// Publish a user-entered edit only to its existing local record. Never create a
// native item, replace an unrelated credential or assign a different card
// number.
- (void)updateLinkedItem:(NSString*)itemKey
                revision:(NSString*)revision
                 profile:(NSString*)identifier
                    site:(NSString*)site
                  fields:(NSDictionary<NSString*, NSString*>*)fields
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(NSString*))reply {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(identifier);
  if (key.empty() || _privateProfile || !valid()) {
    reply(nil);
    return;
  }
  __weak AVEngineImpl* weak = self;
  const auto epoch = _profileEpochs[key];
  Profile* (^current)(void) = ^Profile* {
    AVEngineImpl* owner = weak;
    if (!owner || owner->_shuttingDown || ![owner canLoadProfile:identifier] ||
        owner->_encryptedProfiles.contains(key) ||
        owner->_profileEpochs[key] != epoch || !valid())
      return nullptr;
    auto found = owner->_profiles.find(key);
    if (found == owner->_profiles.end())
      return nullptr;
    auto* profile = found->second->profile();
    return profile && !profile->IsOffTheRecord() ? profile : nullptr;
  };
  Profile* profile = current();
  if (!profile) {
    reply(nil);
    return;
  }
  if (!site) {
    const auto* card = CurrentCard(profile, itemKey);
    NSString* name = fields[@"cc-name"];
    NSString* number = fields[@"cc-number"];
    const int month = fields[@"cc-exp-month"].intValue;
    const int year = fields[@"cc-exp-year"].intValue;
    if (!card || ![CardRevision(*card) isEqual:revision] || !name ||
        !number.length ||
        ![base::SysUTF16ToNSString(card->number()) isEqual:number]) {
      reply(nil);
      return;
    }
    AvenCard edited(*card);
    edited.SetRawInfo(autofill::CREDIT_CARD_NAME_FULL,
                      base::SysNSStringToUTF16(name));
    edited.SetExpirationMonth(month);
    edited.SetExpirationYear(year);
    if (!edited.IsValid()) {
      reply(nil);
      return;
    }
    ProfilePayments(profile)->UpdateCreditCard(edited);
    // PaymentsDataManager reloads asynchronously. A slow or failed write
    // must leave the Aven copy marked as unsynchronized.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          const auto* observed = CurrentCard(current(), itemKey);
          if (!observed ||
              ![base::SysUTF16ToNSString(observed->number()) isEqual:number] ||
              observed->expiration_month() != month ||
              observed->expiration_year() != year ||
              observed->GetRawInfo(autofill::CREDIT_CARD_NAME_FULL) !=
                  base::SysNSStringToUTF16(name)) {
            reply(nil);
            return;
          }
          reply(CardRevision(*observed));
        }),
        base::Seconds(1));
    return;
  }
  GURL realm("https://" + base::SysNSStringToUTF8(site) + "/");
  if (!realm.is_valid() || realm.host() != base::SysNSStringToUTF8(site) ||
      url::Origin::Create(realm).GetURL() != realm ||
      !fields[@"password"].length || !fields[@"username"] ||
      !profile->GetPrefs()->GetBoolean(
          password_manager::prefs::kCredentialsEnableService)) {
    reply(nil);
    return;
  }
  AvenLoginQuery::Start(profile, realm, ^(AvenLogins* rows) {
    Profile* owner = current();
    if (!owner || !rows ||
        !owner->GetPrefs()->GetBoolean(
            password_manager::prefs::kCredentialsEnableService)) {
      reply(nil);
      return;
    }
    auto store = ProfilePasswordStoreFactory::GetForProfile(
        owner, ServiceAccessType::EXPLICIT_ACCESS);
    for (auto& login : *rows) {
      if (!store || !MatchesAvenRealm(login, realm) ||
          ![LoginKey(login) isEqual:itemKey] ||
          ![LoginRevision(login) isEqual:revision] ||
          login.username_value != base::SysNSStringToUTF16(fields[@"username"]))
        continue;
      login.password_value = password_manager::PasswordString(
          base::SysNSStringToUTF16(fields[@"password"]));
      login.date_password_modified = base::Time::Now();
      NSString* expected = LoginRevision(login);
      __block void (^finish)(NSString*) = reply;
      auto complete = ^(NSString* value) {
        auto callback = finish;
        finish = nil;
        if (callback)
          callback(value);
      };
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
          FROM_HERE, base::BindOnce(^{
            complete(nil);
          }),
          base::Seconds(10));
      store->UpdateLogin(
          std::move(login), base::BindOnce(^{
            Profile* active = current();
            if (!active) {
              complete(nil);
              return;
            }
            AvenLoginQuery::Start(active, realm, ^(AvenLogins* fresh) {
              if (fresh && current()) {
                for (const auto& row : *fresh) {
                  if (MatchesAvenRealm(row, realm) &&
                      [LoginKey(row) isEqual:itemKey] &&
                      [LoginRevision(row) isEqual:expected]) {
                    complete(expected);
                    return;
                  }
                }
              }
              complete(nil);
            });
          }));
      return;
    }
    reply(nil);
  });
}

- (BOOL)supportsAvenProfileData {
  return YES;
}
- (NSInteger)bridgeVersion {
  return AVBridgeVersion;
}
- (BOOL)supportsEncryptedProfileStorage {
  return !_privateProfile && !_shuttingDown &&
         base::FeatureList::IsEnabled(features::kDestroyProfileOnBrowserClose);
}
- (NSURL*)profileStorageRoot {
  if (![self supportsEncryptedProfileStorage])
    return nil;
  return [NSURL fileURLWithPath:base::SysUTF8ToNSString(
                                    g_browser_process->profile_manager()
                                        ->user_data_dir()
                                        .value())];
}
- (NSURL*)profileCacheStorageRoot {
  const auto root = g_browser_process->profile_manager()->user_data_dir();
  base::FilePath cache;
  chrome::GetUserCacheDirectory(root, &cache);
  return cache == root
             ? nil
             : [NSURL fileURLWithPath:base::SysUTF8ToNSString(cache.value())];
}
- (void)registerEncryptedProfiles:(NSArray<NSString*>*)identifiers {
  const auto root = g_browser_process->profile_manager()->user_data_dir();
  for (NSString* identifier in identifiers) {
    const auto key = ProfileStorageKey(identifier);
    if (key.empty())
      continue;
    if (!_encryptedProfiles.contains(key)) {
      _encryptedProfiles[key] = 0;
      ++_profileEpochs[key];
    }
    const auto profile = root.AppendASCII("Profile " + key);
    chrome::SetAvenProfileCacheInside(profile, true);
    if (base::CommandLine::ForCurrentProcess()->HasSwitch(
            "aven-smoke-result")) {
      base::FilePath cache;
      chrome::GetUserCacheDirectory(profile, &cache);
      CHECK(cache == profile);
      const auto partition = profile.AppendASCII("Storage/ext/fixture");
      chrome::GetUserCacheDirectory(partition, &cache);
      CHECK(cache == partition);
    }
  }
}
- (BOOL)canLoadProfile:(NSString*)identifier {
  const auto key = ProfileStorageKey(identifier);
  if (key.empty() || _shuttingDown)
    return NO;
  auto found = _encryptedProfiles.find(key);
  if (found == _encryptedProfiles.end())
    return YES;
  if (!found->second)
    return NO;
  const auto root = g_browser_process->profile_manager()->user_data_dir();
  struct stat mounted = {}, parent = {};
  return lstat(root.AppendASCII("Profile " + key).value().c_str(), &mounted) ==
             0 &&
         stat(root.value().c_str(), &parent) == 0 && S_ISDIR(mounted.st_mode) &&
         mounted.st_dev != parent.st_dev &&
         static_cast<uint64_t>(mounted.st_dev) == found->second;
}
- (BOOL)openEncryptedProfile:(NSString*)identifier
                  filesystem:(uint64_t)filesystem {
  const auto key = ProfileStorageKey(identifier);
  if (![self supportsEncryptedProfileStorage] || !filesystem ||
      !_encryptedProfiles.contains(key))
    return NO;
  _encryptedProfiles[key] = filesystem;
  if (![self canLoadProfile:identifier]) {
    _encryptedProfiles[key] = 0;
    return NO;
  }
  ++_profileEpochs[key];
  return YES;
}
- (BOOL)forgetEncryptedProfile:(NSString*)identifier {
  const auto key = ProfileStorageKey(identifier);
  if (key.empty())
    return NO;
  const auto root = g_browser_process->profile_manager()->user_data_dir();
  const auto path = root.AppendASCII("Profile " + key);
  if (!_encryptedProfiles.contains(key)) {
    chrome::SetAvenProfileCacheInside(path, false);
    return YES;
  }
  if (_profiles.contains(key) || _profileOperations.contains(key) ||
      g_browser_process->profile_manager()->GetProfileByPath(path))
    return NO;
  chrome::SetAvenProfileCacheInside(path, false);
  _encryptedProfiles.erase(key);
  ++_profileEpochs[key];
  return YES;
}
- (id)beginProfileOperation:(NSString*)identifier {
  const auto key = ProfileStorageKey(identifier);
  if (key.empty())
    return nil;
  ++_profileOperations[key];
  AVProfileOperation* operation = [[AVProfileOperation alloc] init];
  operation.owner = self;
  operation.identifier = base::SysUTF8ToNSString(key);
  return operation;
}
- (void)endProfileOperation:(NSString*)identifier {
  auto found = _profileOperations.find(ProfileStorageKey(identifier));
  if (found != _profileOperations.end() && --found->second == 0)
    _profileOperations.erase(found);
}
- (void)sealEncryptedProfile:(NSString*)identifier
                  completion:(void (^)(NSString*))completion {
  const auto key = ProfileStorageKey(identifier);
  if (![self supportsEncryptedProfileStorage] ||
      !_encryptedProfiles.contains(key)) {
    completion(@"Encrypted profile storage is unavailable.");
    return;
  }
  _encryptedProfiles[key] = 0;
  ++_profileEpochs[key];
  for (AVPDFPreviewImpl* preview in _pdfPreviews.allObjects) {
    if (ProfileStorageKey(preview.profileID) == key)
      [preview close];
  }
  for (auto it = _networkRequests.begin(); it != _networkRequests.end();) {
    if (it->second->profile_key == key) {
      it = _networkRequests.erase(it);
    } else {
      ++it;
    }
  }
  for (AVPageImpl* page in [_pages.allValues copy]) {
    if (ProfileStorageKey(page->_profileID) == key) {
      [page invalidate];
      [_pages removeObjectForKey:page.identifier];
    }
  }
  auto path = g_browser_process->profile_manager()->user_data_dir().AppendASCII(
      "Profile " + key);
  if (auto* profile =
          g_browser_process->profile_manager()->GetProfileByPath(path)) {
    content::DownloadManager::DownloadVector downloads;
    profile->GetDownloadManager()->GetAllDownloads(&downloads);
    for (const auto& item : downloads) {
      if (item->GetState() == download::DownloadItem::IN_PROGRESS)
        item->Cancel(false);
    }
    id preferences = [self beginProfileOperation:identifier];
    profile->GetPrefs()->CommitPendingWrite(base::BindOnce(^{
      (void)preferences;
    }));
  }
  [self finishSealingProfile:identifier
                    deadline:base::TimeTicks::Now() + base::Seconds(20)
                  completion:completion];
}
- (void)finishSealingProfile:(NSString*)identifier
                    deadline:(base::TimeTicks)deadline
                  completion:(void (^)(NSString*))completion {
  const auto key = ProfileStorageKey(identifier);
  const auto epoch = _profileEpochs[key];
  if (base::TimeTicks::Now() >= deadline) {
    completion(@"The private profile is still closing. Quit Aven if it cannot "
               @"finish sealing.");
    return;
  }
  __weak AVEngineImpl* weak_self = self;
  auto retry = ^{
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          AVEngineImpl* owner = weak_self;
          if (!owner || owner->_shuttingDown ||
              owner->_profileEpochs[key] != epoch) {
            completion(@"The browser profile changed while closing.");
            return;
          }
          [owner finishSealingProfile:identifier
                             deadline:deadline
                           completion:completion];
        }),
        base::Milliseconds(50));
  };
  auto* manager = g_browser_process->profile_manager();
  const auto path = manager->user_data_dir().AppendASCII("Profile " + key);
  if (!_profileOperations.contains(key)) {
    _removalMonitors.erase(key);
    _downloads.erase(key);
    if (auto* profile = manager->GetProfileByPath(path)) {
      if (!_profileDestructions.contains(key)) {
        auto destroyed = std::make_shared<bool>(false);
        _profileDestructions[key] = destroyed;
        profile->SetUserData(
            &kProfileStorageLifetimeKey,
            std::make_unique<ProfileStorageLifetime>(destroyed));
      }
      manager->ClearFirstBrowserWindowKeepAlive(profile);
    }
    _profiles.erase(key);
    if (!manager->GetProfileByPath(path) &&
        (!_profileDestructions.contains(key) || *_profileDestructions[key])) {
      base::FilePath cache;
      chrome::GetUserCacheDirectory(manager->user_data_dir(), &cache);
      std::vector<base::FilePath> files{path};
      if (cache != manager->user_data_dir())
        files.push_back(cache.AppendASCII("Profile " + key));
      base::ThreadPool::PostTaskAndReplyWithResult(
          FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
          base::BindOnce(&ProfileStorageFilesClosed, std::move(files)),
          base::BindOnce(^(bool closed) {
            AVEngineImpl* owner = weak_self;
            if (!owner || owner->_shuttingDown ||
                owner->_profileEpochs[key] != epoch) {
              completion(@"The browser profile changed while closing.");
              return;
            }
            if (!closed) {
              retry();
              return;
            }
            auto& attributes = g_browser_process->profile_manager()
                                   ->GetProfileAttributesStorage();
            if (attributes.GetProfileAttributesWithPath(path))
              attributes.RemoveProfile(path);
            owner->_profileDestructions.erase(key);
            completion(nil);
          }));
      return;
    }
  }
  retry();
}
- (BOOL)remoteDebuggingAllowed {
  bool private_open = false;
  return !_shuttingDown && !_privateProfile && !_privateSession &&
         g_browser_process && !g_browser_process->IsShuttingDown() &&
         aven::DebuggingConsent::Allowed(g_browser_process->local_state()) &&
         aven::DebuggingConsent::ProfilesAllowed(private_open);
}
// A managed listener still precludes opening a private session.
- (BOOL)debuggingListenerEnabled {
  auto* prefs = g_browser_process->local_state();
  return prefs && prefs->GetBoolean(prefs::kDevToolsRemoteDebuggingAllowed) &&
         prefs->GetBoolean(prefs::kDevToolsRemoteDebuggingEnabled);
}
- (BOOL)remoteDebuggingEnabled {
  return self.remoteDebuggingAllowed &&
         _debuggingConsent.enabled(g_browser_process->local_state());
}
- (void)setRemoteDebuggingEnabled:(BOOL)enabled {
  if (enabled && self.remoteDebuggingAllowed)
    _debuggingConsent.Enable(g_browser_process->local_state());
  else if (!enabled)
    _debuggingConsent.Stop(g_browser_process->local_state());
  [self reportDebuggingState];
}
- (NSString*)remoteDebuggingAddress {
  if (!self.remoteDebuggingEnabled)
    return @"";
  return base::SysUTF8ToNSString(
      content::DevToolsAgentHost::GetRemoteDebuggingServerAddress());
}
- (void)reportDebuggingState {
  BOOL enabled = self.remoteDebuggingEnabled;
  if (!enabled || _debuggingConsent.expired()) {
    NSWindow* sheet = _debuggingSheet;
    _debuggingSheet = nil;
    if (!enabled)
      _debuggingConsent.Stop(
          g_browser_process ? g_browser_process->local_state() : nullptr);
    else
      _debuggingConsent.Answer(_debuggingConsent.pending(), false);
    [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseCancel];
  }
  // The server address is assigned asynchronously, without a pref change.
  if (enabled && !_debuggingTimer && !_shuttingDown) {
    __weak AVEngineImpl* weakEngine = self;
    _debuggingTimer =
        [NSTimer scheduledTimerWithTimeInterval:0.5
                                        repeats:YES
                                          block:^(NSTimer*) {
                                            [weakEngine reportDebuggingState];
                                          }];
  } else if (!enabled) {
    [_debuggingTimer invalidate];
    _debuggingTimer = nil;
  }
  BOOL allowed = self.remoteDebuggingAllowed;
  NSString* address = self.remoteDebuggingAddress;
  if (enabled == _reportedDebugging && allowed == _reportedDebuggingAllowed &&
      [address isEqualToString:_reportedDebuggingAddress])
    return;
  _reportedDebugging = enabled;
  _reportedDebuggingAllowed = allowed;
  _reportedDebuggingAddress = address;
  [_eventSink debuggingDidChange];
}
- (NSDictionary<NSString*, NSNumber*>*)filterListStatus {
  return AvenFilterListStatus();
}
- (BOOL)checkFilterLists {
  return !_privateProfile && !_shuttingDown && AvenCheckFilterLists();
}
- (void)applyProtection:(BOOL)ads
               trackers:(BOOL)trackers
             exceptions:(NSDictionary<NSString*, NSNumber*>*)exceptions
                  packs:(uint8_t)packs {
  if (!_privateProfile && !_shuttingDown)
    AvenSetContentBlocking(ads, trackers, exceptions, packs);
}
- (void)setAutomaticHiding:(BOOL)enabled {
  if (!_privateProfile && !_shuttingDown)
    AvenSetAutomaticHiding(enabled);
}
- (void)setContentBlockingAds:(BOOL)ads
                     trackers:(BOOL)trackers
                   exceptions:(NSDictionary<NSString*, NSNumber*>*)exceptions {
  if (_privateProfile || _shuttingDown)
    return;
  AvenSetContentBlocking(ads, trackers, exceptions);
}
- (void)setTransparencyStyles:(NSDictionary<NSString*, NSString*>*)styles
                    overrides:(NSDictionary<NSString*, NSString*>*)overrides
                  opaqueHosts:(NSArray<NSString*>*)opaqueHosts {
  _transparencyStyles = [styles copy];
  _transparencyOverrides = [overrides copy];
  _opaqueStyleHosts = [NSSet setWithArray:opaqueHosts];
  for (AVPageImpl* page in _pages.allValues)
    [page applyTransparency];
}
- (NSString*)chromiumVersion {
  return base::SysUTF8ToNSString(version_info::GetVersionNumber());
}
- (NSArray<NSMenuItem*>*)applicationMenuItems {
  NSMutableArray<NSMenuItem*>* items = [[NSMutableArray alloc] init];
  for (int tag : {IDC_BOOKMARKS_MENU, IDC_HISTORY_MENU}) {
    NSMenuItem* item = [NSApp.mainMenu itemWithTag:tag];
    if (item)
      [items addObject:item];
  }
  return items;
}
- (void)watchProfile:(Profile*)profile identifier:(NSString*)identifier {
  if (![self canLoadProfile:identifier])
    return;
  identifier = [[[NSUUID alloc] initWithUUIDString:identifier] UUIDString];
  const std::string key = ProfileStorageKey(identifier);
  if (_encryptedProfiles.contains(key)) {
    SessionStartupPref::SetStartupPref(
        profile, SessionStartupPref(SessionStartupPref::LAST));
  }
  if (_privateProfile) {
    if (profile == _privateProfile && !_downloads.contains(key)) {
      _downloads.emplace(
          key, std::make_unique<AvenDownloads>(self, profile, identifier));
    }
    return;
  }
  if (!_profiles.contains(key)) {
    auto keep_alive = ScopedProfileKeepAlive::TryAcquire(
        profile, ProfileKeepAliveOrigin::kBrowserWindow);
    if (!keep_alive)
      return;
    _profiles.emplace(key, std::move(keep_alive));
  }
  if (!_encryptedProfiles.contains(key) && !_removalMonitors.contains(key)) {
    const auto epoch = _profileEpochs[key];
    __weak AVEngineImpl* weak = self;
    _removalMonitors.emplace(
        key,
        std::make_unique<AvenRemovalMonitor>(profile, ^(NSString* item,
                                                        NSString* revision) {
          AVEngineImpl* owner = weak;
          if (!owner || owner->_shuttingDown ||
              owner->_profileEpochs[key] != epoch ||
              owner->_encryptedProfiles.contains(key) ||
              !owner->_removalMonitors.contains(key) ||
              !owner->_profiles.contains(key) ||
              ![owner canLoadProfile:identifier])
            return;
          id<AVEngineEvents> sink = owner.eventSink;
          if ([sink
                  respondsToSelector:@selector(
                                         profileItemRemoved:revision:profile:)])
            [sink profileItemRemoved:item revision:revision profile:identifier];
        }));
  }
  profile->GetPrefs()->SetDefaultPrefValue(
      password_manager::prefs::kCredentialsEnableAutosignin,
      base::Value(false));
  profile->GetPrefs()->SetDefaultPrefValue(
      password_manager::prefs::kPasswordLeakDetectionEnabled,
      base::Value(false));
  profile->GetPrefs()->SetDefaultPrefValue(prefs::kSearchSuggestEnabled,
                                           base::Value(true));
  auto result = base::CommandLine::ForCurrentProcess()->GetSwitchValuePath(
      "aven-smoke-result");
  if (!result.empty() && !_encryptedProfiles.contains(key) &&
      !_downloads.contains(key)) {
    CHECK(!BUILDFLAG(ENABLE_WIDEVINE));
    CHECK(BUILDFLAG(USE_PROPRIETARY_CODECS));
    CHECK(profile->GetPrefs()->GetBoolean(prefs::kEnableEncryptedMedia));
    CHECK(profile->GetPrefs()
              ->FindPreference(prefs::kEnableEncryptedMedia)
              ->IsDefaultValue());
    auto directory = result.DirName().AppendASCII("Downloads");
    DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(directory);
  }
  if (!_downloads.contains(key))
    _downloads.emplace(
        key, std::make_unique<AvenDownloads>(self, profile, identifier));
  else
    _downloads.at(key)->Refresh();
}
- (id<AVPDFPreview>)previewPDF:(NSData*)data
                          name:(NSString*)name
                       profile:(NSString*)identifier
                        reveal:(void (^)(void))reveal
                        failed:(void (^)(void))failed {
  if (![self canLoadProfile:identifier] || !data.length || !name.length)
    return nil;
  Profile* profile = _privateProfile;
  if (profile) {
    if (![identifier isEqualToString:_privateProfileID])
      return nil;
  } else {
    auto found = _profiles.find(ProfileStorageKey(identifier));
    if (found == _profiles.end())
      return nil;
    profile = found->second->profile();
  }
  auto* preview = [[AVPDFPreviewImpl alloc] initWithProfile:profile
                                                 identifier:identifier
                                                       data:data
                                                       name:name
                                                     reveal:reveal
                                                     failed:failed];
  if (preview) {
    if (!_pdfPreviews)
      _pdfPreviews = [NSHashTable weakObjectsHashTable];
    [_pdfPreviews addObject:preview];
  }
  return preview;
}
- (void)observeDownloadsForProfiles:(NSArray<NSString*>*)identifiers {
  if (_privateProfile || _shuttingDown)
    return;
  ProfileManager* manager = g_browser_process->profile_manager();
  for (NSString* identifier in identifiers) {
    if (![self canLoadProfile:identifier])
      continue;
    const auto epoch = _profileEpochs[ProfileStorageKey(identifier)];
    id operation = [self beginProfileOperation:identifier];
    auto path = manager->user_data_dir().AppendASCII(
        "Profile " + ProfileStorageKey(identifier));
    __weak AVEngineImpl* weak_self = self;
    manager->CreateProfileAsync(
        path, base::BindOnce(^(Profile* profile) {
          (void)operation;
          AVEngineImpl* owner = weak_self;
          if (owner && profile && [owner canLoadProfile:identifier] &&
              owner->_profileEpochs[ProfileStorageKey(identifier)] == epoch)
            [owner watchProfile:profile identifier:identifier];
        }));
  }
}
- (void)performDownloadAction:(NSString*)action
                   identifier:(NSString*)identifier
                 resolvedPath:(NSString*)path {
  NSArray<NSString*>* parts = [identifier componentsSeparatedByString:@":"];
  if (parts.count != 2 || ![self canLoadProfile:parts[0]])
    return;
  auto found = _downloads.find(base::SysNSStringToUTF8(parts[0]));
  if (found == _downloads.end() || !found->second->manager())
    return;
  auto* manager = found->second->manager();
  auto* item = manager->GetDownloadByGuid(base::SysNSStringToUTF8(parts[1]));
  if (!item)
    return;
  if ([action isEqualToString:@"pause"] &&
      item->GetState() == download::DownloadItem::IN_PROGRESS)
    item->Pause();
  else if ([action isEqualToString:@"resume"] && item->CanResume())
    item->Resume(true);
  else if ([action isEqualToString:@"cancel"])
    item->Cancel(true);
  else if ([action isEqualToString:@"remove"])
    item->Remove();
  else if (item->GetState() == download::DownloadItem::COMPLETE &&
           !item->IsDangerous() && !item->IsInsecure() &&
           !item->IsTemporary()) {
    base::FilePath resolved(base::SysNSStringToUTF8(path));
    if (!resolved.IsAbsolute() || resolved.ReferencesParent())
      return;
    Profile* profile =
        Profile::FromBrowserContext(manager->GetBrowserContext());
    if ([action isEqualToString:@"reveal"])
      platform_util::ShowItemInFolder(profile, resolved);
    else if ([action isEqualToString:@"open"]) {
      if (resolved == item->GetTargetFilePath())
        item->OpenDownload();
      // The index resolves an identity-preserving file bookmark after external
      // moves/renames.
      else
        platform_util::OpenItem(profile, resolved, platform_util::OPEN_FILE,
                                {});
    }
  }
}
- (NSURL*)searchURLForQuery:(NSString*)query profile:(NSString*)identifier {
  if (![self canLoadProfile:identifier])
    return nil;
  auto found = _profiles.find(ProfileStorageKey(identifier));
  if (found == _profiles.end())
    return nil;
  auto* service =
      TemplateURLServiceFactory::GetForProfile(found->second->profile());
  if (!service)
    return nil;
  GURL url = service->GenerateSearchURLForDefaultSearchProvider(
      base::SysNSStringToUTF16(query));
  return url.SchemeIsHTTPOrHTTPS()
             ? [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())]
             : nil;
}
- (NSURL*)suggestionURLForQuery:(NSString*)query profile:(NSString*)identifier {
  if (![self canLoadProfile:identifier])
    return nil;
  auto found = _profiles.find(ProfileStorageKey(identifier));
  if (found == _profiles.end() ||
      !found->second->profile()->GetPrefs()->GetBoolean(
          prefs::kSearchSuggestEnabled))
    return nil;
  auto* service =
      TemplateURLServiceFactory::GetForProfile(found->second->profile());
  const auto* provider =
      service ? service->GetDefaultSearchProvider() : nullptr;
  if (!provider)
    return nil;
  TemplateURLRef::SearchTermsArgs args(base::SysNSStringToUTF16(query));
  GURL url(provider->suggestions_url_ref().ReplaceSearchTerms(
      args, service->search_terms_data()));
  return url.SchemeIs("https")
             ? [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())]
             : nil;
}
namespace {

class CommandHistoryTask final : public history::HistoryDBTask {
 public:
  using Completion = void (^)(NSArray<NSDictionary<NSString*, id>*>*,
                              NSString*);

  CommandHistoryTask(std::u16string query, Completion completion)
      : query_(std::move(query)), completion_(completion) {}

  bool RunOnDBThread(history::HistoryBackend* backend,
                     history::HistoryDatabase* db) override {
    failed_ = !aven::QueryCommandHistory(backend, db, query_, true, rows_);
    return true;
  }

  void DoneRunOnMainThread() override {
    if (failed_) {
      completion_(nil, @"History is unavailable for this profile.");
      return;
    }
    NSMutableArray* rows = [NSMutableArray array];
    for (const auto& result : rows_) {
      if ((!result.url().SchemeIsHTTPOrHTTPS() &&
           !result.url().SchemeIsFile()) ||
          result.url().spec().size() > 16384 || result.url().has_username() ||
          result.url().has_password())
        continue;
      [rows addObject:@{
        @"url" : base::SysUTF8ToNSString(result.url().spec()),
        @"title" : base::SysUTF16ToNSString(result.title().substr(0, 2048)),
        @"visits" : @(result.visit_count()),
        @"visited" : @(result.visit_time().InSecondsFSinceUnixEpoch())
      }];
    }
    completion_(rows, nil);
  }

 private:
  std::u16string query_;
  std::vector<history::URLResult> rows_;
  bool failed_ = false;
  Completion completion_;
};

}  // namespace

- (void)historyForQuery:(NSString*)query
                profile:(NSString*)identifier
             completion:(void (^)(NSArray<NSDictionary<NSString*, id>*>*,
                                  NSString*))completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSArray<NSDictionary<NSString*, id>*>* rows, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(nil, @"The private profile is locked.");
      return;
    }
    originalCompletion(rows, error);
  };
  if (![self canLoadProfile:identifier]) {
    completion(nil, @"The private profile is locked.");
    return;
  }
  auto found = _profiles.find(ProfileStorageKey(identifier));
  if (_shuttingDown || found == _profiles.end() || query.length > 2048) {
    completion(nil, @"History is unavailable for this profile.");
    return;
  }
  auto* profile = found->second->profile();
  auto* service = profile->IsOffTheRecord()
                      ? nullptr
                      : HistoryServiceFactory::GetForProfile(
                            profile, ServiceAccessType::EXPLICIT_ACCESS);
  if (!service) {
    completion(nil, @"History is unavailable for this profile.");
    return;
  }
  service->ScheduleDBTask(FROM_HERE,
                          std::make_unique<CommandHistoryTask>(
                              base::SysNSStringToUTF16(query), completion),
                          &_historyTasks);
}
namespace {

using MigrationCount = void (^)(NSInteger, NSString*);
using PasswordMigrationCount = void (^)(NSInteger, NSInteger, NSString*);

class ImportHistoryTask final : public history::HistoryDBTask {
 public:
  ImportHistoryTask(history::URLRows rows, MigrationCount completion)
      : rows_(std::move(rows)), completion_(completion) {}

  bool RunOnDBThread(history::HistoryBackend* backend,
                     history::HistoryDatabase* db) override {
    result_ = aven::ImportHistory(backend, db, rows_, /*save=*/true,
                                  aven::HistoryImportOrder::kSource);
    return true;
  }

  void DoneRunOnMainThread() override {
    completion_(result_.saved,
                result_.error ? @"Could not verify the history import." : nil);
  }

 private:
  history::URLRows rows_;
  MigrationCount completion_;
  aven::HistoryImportResult result_;
};

class ImportPasswordsJob final {
 public:
  explicit ImportPasswordsJob(
      affiliations::AffiliationService* affiliations,
      scoped_refptr<password_manager::PasswordStoreInterface> passwords)
      : presenter(affiliations, std::move(passwords), nullptr),
        importer(presenter) {}

  password_manager::SavedPasswordsPresenter presenter;
  password_manager::PasswordImporter importer;
};

void FinishPasswordImport(std::shared_ptr<ImportPasswordsJob> job,
                          PasswordMigrationCount completion,
                          size_t conflicts,
                          const password_manager::ImportResults& result) {
  using Result = password_manager::ImportResults;
  if (result.status == Result::CONFLICTS) {
    auto next = base::BindOnce(&FinishPasswordImport, job, completion,
                               result.displayed_entries.size());
    job->importer.ContinueImport({}, std::move(next));
    return;
  }
  NSString* error = nil;
  switch (result.status) {
    case Result::SUCCESS:
      break;
    case Result::BAD_FORMAT:
      error =
          @"Choose a password CSV with URL, username, and password columns.";
      break;
    case Result::MAX_FILE_SIZE:
    case Result::NUM_PASSWORDS_EXCEEDED:
      error = @"This export exceeds Chromium’s password import limit.";
      break;
    default:
      error = @"Could not import passwords from this file.";
      break;
  }

  // Release the importer after returning from its completion callback.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](std::shared_ptr<ImportPasswordsJob>,
                        PasswordMigrationCount completion, NSInteger imported,
                        NSInteger skipped, NSString* error) {
                       completion(imported, skipped, error);
                     },
                     std::move(job), completion, result.number_imported,
                     conflicts + result.displayed_entries.size(), error));
}

struct MigrationCookie {
  GURL source;
  net::CanonicalCookie cookie;
};

std::optional<MigrationCookie> ParseMigrationCookie(
    NSDictionary<NSString*, id>* row,
    HostContentSettingsMap* settings) {
  const std::string host = base::SysNSStringToUTF8(row[@"host"]);
  if (host.empty())
    return std::nullopt;
  const bool secure = [row[@"secure"] boolValue];
  const bool source_https = secure || [row[@"sourceHTTPS"] boolValue];
  const GURL source((source_https ? "https://" : "http://") + host + "/");
  if (!source.is_valid() || source.host() != host ||
      settings->GetContentSetting(source, source,
                                  ContentSettingsType::COOKIES) ==
          CONTENT_SETTING_BLOCK) {
    return std::nullopt;
  }
  const base::Time now = base::Time::Now();
  const double expires = [row[@"expires"] doubleValue];
  if (!std::isfinite(expires) || expires < 0)
    return std::nullopt;
  const base::Time expiry =
      expires == 0 ? base::Time()
                   : base::Time::FromSecondsSinceUnixEpoch(expires);
  if (!expiry.is_null() && expiry <= now)
    return std::nullopt;

  const std::string domain = [row[@"hostOnly"] boolValue] ? "" : "." + host;
  auto cookie = net::CanonicalCookie::CreateSanitizedCookie(
      source, base::SysNSStringToUTF8(row[@"name"]),
      base::SysNSStringToUTF8(row[@"value"]), domain,
      base::SysNSStringToUTF8(row[@"path"]), now, expiry, now, secure,
      [row[@"httpOnly"] boolValue],
      static_cast<net::CookieSameSite>([row[@"sameSite"] integerValue]),
      net::COOKIE_PRIORITY_DEFAULT, std::nullopt, nullptr);
  if (!cookie)
    return std::nullopt;
  return MigrationCookie{source, std::move(*cookie)};
}

}  // namespace

- (void)withMigrationProfile:(NSString*)identifier
                       ready:(void (^)(Profile*))ready {
  if (_privateProfile || ![self canLoadProfile:identifier] ||
      ![[NSUUID alloc] initWithUUIDString:identifier]) {
    ready(nullptr);
    return;
  }
  ProfileManager* manager = g_browser_process->profile_manager();
  auto profile_path = manager->user_data_dir().AppendASCII(
      "Profile " + ProfileStorageKey(identifier));
  __weak AVEngineImpl* weak_self = self;
  const auto epoch = _profileEpochs[ProfileStorageKey(identifier)];
  manager->CreateProfileAsync(
      profile_path, base::BindOnce(^(Profile* profile) {
        AVEngineImpl* owner = weak_self;
        if (!owner || ![owner canLoadProfile:identifier] ||
            owner->_profileEpochs[ProfileStorageKey(identifier)] != epoch ||
            !profile || profile->IsOffTheRecord()) {
          ready(nullptr);
          return;
        }
        [owner watchProfile:profile identifier:identifier];
        ready(profile);
      }));
}

- (void)
    connectProfileReplicas:(NSString*)identifier
                      host:(NSString*)host
                     store:(WKWebsiteDataStore*)store
                   changed:(void (^)(NSString*, NSString*))changed
                     reply:(void (^)(NSDictionary<NSString*,
                                                  id<AVProfileCookieReplica>>*))
                               reply {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(identifier);
  const GURL url("https://" + base::SysNSStringToUTF8(host) + "/");
  if (@available(macOS 14, *)) {
    if (!store.identifier) {
      reply(@{});
      return;
    }
  } else {
    reply(@{});
    return;
  }
  if (!url.is_valid() || url.HostIsIPAddress() ||
      url.host() != base::SysNSStringToUTF8(host) || _privateProfile ||
      ![self canLoadProfile:identifier] || _encryptedProfiles.contains(key)) {
    reply(@{});
    return;
  }
  const auto epoch = _profileEpochs[key];
  __weak AVEngineImpl* weak = self;
  BOOL (^policy)(void) = ^BOOL {
    AVEngineImpl* engine = weak;
    if (!engine || ![engine canLoadProfile:identifier] ||
        engine->_profileEpochs[key] != epoch ||
        engine->_encryptedProfiles.contains(key))
      return NO;
    auto it = engine->_profiles.find(key);
    if (it == engine->_profiles.end())
      return NO;
    Profile* profile = it->second->profile();
    return profile && !profile->IsOffTheRecord() &&
           HostContentSettingsMapFactory::GetForProfile(profile)
                   ->GetContentSetting(url, url,
                                       ContentSettingsType::COOKIES) ==
               CONTENT_SETTING_ALLOW;
  };
  [self withMigrationProfile:identifier
                       ready:^(Profile* profile) {
                         if (!profile || !policy()) {
                           reply(@{});
                           return;
                         }
                         auto* manager =
                             profile->GetDefaultStoragePartition()
                                 ->GetCookieManagerForBrowserProcess();
                         NSUUID* scope = NSUUID.UUID;
                         AVChromiumProfileAdapter* chrome =
                             [[AVChromiumProfileAdapter alloc]
                                 initWithHost:host
                                        scope:scope
                                       policy:policy
                                      changed:^(NSString* deletedKey) {
                                        changed(@"chromium", deletedKey);
                                      }];
                         [chrome attach:manager];
                         AVWebKitProfileAdapter* web =
                             [[AVWebKitProfileAdapter alloc]
                                 initWithHost:host
                                        scope:scope
                                       policy:policy
                                      changed:^(NSString* deletedKey) {
                                        changed(@"webKit", deletedKey);
                                      }];
                         [web attach:store];
                         reply(@{@"chromium" : chrome, @"webKit" : web});
                       }];
}

- (void)importExtension:(NSString*)identifier
                  local:(NSURL*)local
                   sync:(NSURL*)sync
               disabled:(BOOL)disabled
                profile:(NSString*)profileID
             completion:(MigrationCount)completion {
  CHECK([NSThread isMainThread]);
  const auto key = ProfileStorageKey(profileID);
  if (_extensionImports.contains(key) || _privateProfile ||
      ![self canLoadProfile:profileID]) {
    completion(0, @"Extension import is unavailable for this profile.");
    return;
  }
  _extensionImports.insert(key);
  id operation = [self beginProfileOperation:profileID];
  __weak AVEngineImpl* weak_self = self;
  [self withMigrationProfile:profileID
                       ready:^(Profile* profile) {
                         if (!profile) {
                           AVEngineImpl* owner = weak_self;
                           if (owner)
                             owner->_extensionImports.erase(key);
                           completion(
                               0, @"The destination profile is unavailable.");
                           return;
                         }
                         AVImportExtension(
                             profile, identifier, local, sync, disabled,
                             ^(NSInteger count, NSString* error) {
                               (void)operation;
                               AVEngineImpl* owner = weak_self;
                               if (owner)
                                 owner->_extensionImports.erase(key);
                               completion(count, error);
                             });
                       }];
}

- (void)importHistory:(NSArray<NSDictionary<NSString*, id>*>*)records
              profile:(NSString*)identifier
           completion:(MigrationCount)completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSInteger count, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(0, @"The private profile is locked.");
      return;
    }
    originalCompletion(count, error);
  };
  [self withMigrationProfile:identifier
                       ready:^(Profile* profile) {
                         auto* service =
                             profile &&
                                     !profile->GetPrefs()->GetBoolean(
                                         prefs::kSavingBrowserHistoryDisabled)
                                 ? HistoryServiceFactory::GetForProfile(
                                       profile,
                                       ServiceAccessType::EXPLICIT_ACCESS)
                                 : nullptr;
                         if (!service) {
                           completion(
                               0, @"History is unavailable for this profile.");
                           return;
                         }
                         history::URLRows rows;
                         std::set<std::pair<GURL, base::Time>> seen;
                         const auto now = base::Time::Now();
                         for (NSDictionary<NSString*, id>* record in records) {
                           GURL url(base::SysNSStringToUTF8(record[@"url"]));
                           const double seconds = [record[@"time"] doubleValue];
                           if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() ||
                               url.has_username() || url.has_password() ||
                               !std::isfinite(seconds) || seconds <= 0)
                             continue;
                           const auto time =
                               base::Time::FromSecondsSinceUnixEpoch(seconds);
                           if (time > now || !seen.emplace(url, time).second)
                             continue;
                           history::URLRow row(std::move(url));
                           row.set_title(
                               base::SysNSStringToUTF16(record[@"title"]));
                           row.set_visit_count(1);
                           row.set_last_visit(time);
                           rows.push_back(std::move(row));
                         }
                         service->ScheduleDBTask(
                             FROM_HERE,
                             std::make_unique<ImportHistoryTask>(
                                 std::move(rows), completion),
                             &self->_historyTasks);
                       }];
}

- (void)importPasswords:(NSURL*)file
                profile:(NSString*)identifier
             completion:(PasswordMigrationCount)completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSInteger count, NSInteger skipped, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(0, 0, @"The private profile is locked.");
      return;
    }
    originalCompletion(count, skipped, error);
  };
  [self
      withMigrationProfile:identifier
                     ready:^(Profile* profile) {
                       auto passwords =
                           profile && profile->GetPrefs()->GetBoolean(
                                          password_manager::prefs::
                                              kCredentialsEnableService)
                               ? ProfilePasswordStoreFactory::GetForProfile(
                                     profile,
                                     ServiceAccessType::EXPLICIT_ACCESS)
                               : nullptr;
                       auto* affiliations =
                           passwords ? AffiliationServiceFactory::GetForProfile(
                                           profile)
                                     : nullptr;
                       if (!affiliations || !file.isFileURL) {
                         completion(0, 0,
                                    @"Password import is unavailable for this "
                                    @"profile.");
                         return;
                       }
                       auto job = std::make_shared<ImportPasswordsJob>(
                           affiliations, std::move(passwords));
                       job->presenter.Init(base::BindOnce(
                           [](std::shared_ptr<ImportPasswordsJob> job,
                              const base::FilePath& path,
                              PasswordMigrationCount completion) {
                             auto abandoned =
                                 base::ScopedClosureRunner(base::BindOnce(
                                     [](PasswordMigrationCount completion) {
                                       base::SequencedTaskRunner::
                                           GetCurrentDefault()
                                               ->PostTask(
                                                   FROM_HERE, base::BindOnce(^{
                                                     completion(
                                                         0, 0,
                                                         @"The password import "
                                                         @"stopped before "
                                                         @"finishing.");
                                                   }));
                                     },
                                     completion));
                             auto finished = base::BindOnce(
                                 [](std::shared_ptr<ImportPasswordsJob> job,
                                    PasswordMigrationCount completion,
                                    base::ScopedClosureRunner abandoned,
                                    const password_manager::ImportResults&
                                        result) {
                                   std::ignore = abandoned.Release();
                                   FinishPasswordImport(std::move(job),
                                                        completion, 0, result);
                                 },
                                 job, completion, std::move(abandoned));
                             job->importer.Import(
                                 path,
                                 password_manager::PasswordForm::Store::
                                     kProfileStore,
                                 std::move(finished));
                           },
                           job, base::apple::NSURLToFilePath(file),
                           completion));
                     }];
}

- (void)importCookies:(NSArray<NSDictionary<NSString*, id>*>*)rows
              profile:(NSString*)identifier
           completion:(MigrationCount)completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSInteger count, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(0, @"The private profile is locked.");
      return;
    }
    originalCompletion(count, error);
  };
  [self
      withMigrationProfile:identifier
                     ready:^(Profile* profile) {
                       if (!profile) {
                         completion(
                             0, @"Cookies are unavailable for this profile.");
                         return;
                       }
                       auto* manager =
                           profile->GetDefaultStoragePartition()
                               ->GetCookieManagerForBrowserProcess();
                       auto* settings =
                           HostContentSettingsMapFactory::GetForProfile(
                               profile);
                       std::vector<MigrationCookie> candidates;
                       for (NSDictionary<NSString*, id>* row in rows) {
                         if (auto cookie = ParseMigrationCookie(row, settings))
                           candidates.push_back(std::move(*cookie));
                       }
                       manager->GetAllCookies(mojo::WrapCallbackWithDropHandler(
                           base::BindOnce(
                               [](network::mojom::CookieManager* manager,
                                  std::vector<MigrationCookie> candidates,
                                  MigrationCount completion,
                                  const net::CookieList& existing) {
                                 std::set<net::UniqueCookieKey> keys;
                                 for (const auto& cookie : existing)
                                   keys.insert(cookie.LegacyUniqueKey());
                                 std::vector<MigrationCookie> additions;
                                 for (auto& candidate : candidates) {
                                   if (keys.insert(candidate.cookie
                                                       .LegacyUniqueKey())
                                           .second)
                                     additions.push_back(std::move(candidate));
                                 }
                                 if (additions.empty()) {
                                   completion(0, nil);
                                   return;
                                 }
                                 auto finished = base::BarrierCallback<bool>(
                                     additions.size(),
                                     base::BindOnce(
                                         [](MigrationCount completion,
                                            std::vector<bool> results) {
                                           completion(std::ranges::count(
                                                          results, true),
                                                      nil);
                                         },
                                         completion));
                                 for (const auto& entry : additions) {
                                   manager->SetCanonicalCookie(
                                       entry.cookie, entry.source,
                                       net::CookieOptions::MakeAllInclusive(),
                                       mojo::WrapCallbackWithDropHandler(
                                           base::BindOnce(
                                               [](base::RepeatingCallback<void(
                                                      bool)> finished,
                                                  net::CookieAccessResult
                                                      result) {
                                                 finished.Run(
                                                     result.status.IsInclude());
                                               },
                                               finished),
                                           base::BindOnce(finished, false)));
                                 }
                               },
                               manager, std::move(candidates), completion),
                           base::BindOnce(^{
                             completion(0, @"The cookie store is unavailable.");
                           })));
                     }];
}

- (void)faviconForURL:(NSURL*)URL
              profile:(NSString*)identifier
           completion:(void (^)(NSImage*))completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSImage* image) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(nil);
      return;
    }
    originalCompletion(image);
  };
  if (![self canLoadProfile:identifier]) {
    completion(nil);
    return;
  }
  auto found = _profiles.find(ProfileStorageKey(identifier));
  GURL url(base::SysNSStringToUTF8(URL.absoluteString));
  if (_shuttingDown || found == _profiles.end() || !url.SchemeIsHTTPOrHTTPS()) {
    completion(nil);
    return;
  }
  auto* service = FaviconServiceFactory::GetForProfile(
      found->second->profile(), ServiceAccessType::EXPLICIT_ACCESS);
  if (!service) {
    completion(nil);
    return;
  }
  service->GetFaviconImageForPageURL(
      url,
      base::BindOnce(
          [](decltype(completion) completion,
             const favicon_base::FaviconImageResult& result) {
            completion(result.image.IsEmpty() ? nil : result.image.AsNSImage());
          },
          completion),
      &_historyTasks);
}
- (Profile*)permissionsProfile:(NSString*)identifier {
  if (_privateProfile || _shuttingDown || ![self canLoadProfile:identifier])
    return nullptr;
  auto found = _profiles.find(ProfileStorageKey(identifier));
  return found == _profiles.end() ? nullptr : found->second->profile();
}
- (NSDictionary<NSString*, id>*)profilePermissions:(NSString*)identifier {
  auto* profile = [self permissionsProfile:identifier];
  return profile ? PermissionSnapshot(profile, GURL()) : nil;
}
- (BOOL)setProfilePermission:(NSString*)action
                       value:(BOOL)value
                     profile:(NSString*)identifier {
  auto* profile = [self permissionsProfile:identifier];
  return profile &&
         lorica::privacy::Change(profile, GURL(),
                                 base::SysNSStringToUTF8(action), value);
}
- (void)profileSettings:(NSString*)identifier
                changes:(NSDictionary<NSString*, id>*)changes
             completion:
                 (void (^)(NSDictionary<NSString*, id>*, NSString*))completion {
  id operation = [self beginProfileOperation:identifier];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(identifier)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(NSDictionary<NSString*, id>* values, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:identifier] ||
        owner->_profileEpochs[ProfileStorageKey(identifier)] !=
            operationEpoch) {
      originalCompletion(nil, @"The private profile is locked.");
      return;
    }
    originalCompletion(values, error);
  };
  if (_privateProfile || ![self canLoadProfile:identifier] ||
      ![[NSUUID alloc] initWithUUIDString:identifier]) {
    completion(nil, @"Invalid profile.");
    return;
  }
  static constexpr std::pair<const char*, const char*> autofill_prefs[] = {
      {"passwordSuggestions", kAvenPasswordSuggestionsEnabled},
      {"offerToSavePasswords",
       password_manager::prefs::kCredentialsEnableService},
      {"automaticSignIn",
       password_manager::prefs::kCredentialsEnableAutosignin},
      {"fillAddresses", autofill::prefs::kAutofillProfileEnabled},
      {"fillPaymentMethods", autofill::prefs::kAutofillCreditCardEnabled},
  };
  for (NSString* key in changes) {
    const bool autofill =
        std::ranges::any_of(autofill_prefs, [key](const auto& setting) {
          return [base::SysUTF8ToNSString(setting.first) isEqualToString:key];
        });
    if (!autofill && ![@[
          @"searchKeyword", @"searchSuggestions", @"downloadPath",
          @"askDownloadLocation"
        ] containsObject:key]) {
      completion(nil, @"Unsupported profile preference.");
      return;
    }
    id value = changes[key];
    BOOL text = [key isEqualToString:@"searchKeyword"] ||
                [key isEqualToString:@"downloadPath"];
    if ((text && ![value isKindOfClass:NSString.class]) ||
        (!text &&
         (![value isKindOfClass:NSNumber.class] ||
          CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()))) {
      completion(nil, @"Invalid preference value.");
      return;
    }
  }
  NSString* path = changes[@"downloadPath"];
  BOOL is_directory = NO;
  if (path &&
      (![path isAbsolutePath] ||
       ![[NSFileManager defaultManager] fileExistsAtPath:path
                                             isDirectory:&is_directory] ||
       !is_directory ||
       ![[NSFileManager defaultManager] isWritableFileAtPath:path])) {
    completion(nil, @"Choose a writable download folder.");
    return;
  }
  ProfileManager* manager = g_browser_process->profile_manager();
  auto profile_path = manager->user_data_dir().AppendASCII(
      "Profile " + ProfileStorageKey(identifier));
  __weak AVEngineImpl* weak_self = self;
  const auto epoch = _profileEpochs[ProfileStorageKey(identifier)];
  manager->CreateProfileAsync(
      profile_path, base::BindOnce(^(Profile* profile) {
        AVEngineImpl* owner = weak_self;
        if (!owner || !profile || ![owner canLoadProfile:identifier] ||
            owner->_profileEpochs[ProfileStorageKey(identifier)] != epoch) {
          completion(nil, @"The profile is unavailable.");
          return;
        }
        [owner watchProfile:profile identifier:identifier];
        auto* service = TemplateURLServiceFactory::GetForProfile(profile);
        if (!service) {
          completion(nil, @"The search service is unavailable.");
          return;
        }
        auto apply = base::BindOnce(^{
          AVEngineImpl* current = weak_self;
          if (!current || current->_shuttingDown) {
            completion(nil, @"The browser is closing.");
            return;
          }
          auto* prefs = profile->GetPrefs();
          for (const auto& [key, pref] : autofill_prefs) {
            if (changes[base::SysUTF8ToNSString(key)] &&
                !prefs->FindPreference(pref)->IsUserModifiable()) {
              completion(nil, @"This Autofill setting is managed.");
              return;
            }
          }
          if (NSString* keyword = changes[@"searchKeyword"]) {
            auto* provider = service->GetTemplateURLForKeyword(
                base::SysNSStringToUTF16(keyword));
            if (!provider ||
                !service->CanDefaultSearchProviderBeModifiedByUser()) {
              completion(nil, @"This search engine is unavailable or managed. "
                              @"Use Search Settings to add it.");
              return;
            }
            service->SetUserSelectedDefaultSearchProvider(provider);
          }
          if (NSNumber* value = changes[@"searchSuggestions"])
            prefs->SetBoolean(prefs::kSearchSuggestEnabled, value.boolValue);
          if (NSNumber* value = changes[@"askDownloadLocation"])
            prefs->SetBoolean(prefs::kPromptForDownload, value.boolValue);
          if (NSString* directory = changes[@"downloadPath"])
            DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(
                base::FilePath(base::SysNSStringToUTF8(directory)));
          NSMutableArray* engines = [NSMutableArray array];
          for (const auto& item : service->GetTemplateURLs()) {
            if (item->type() == TemplateURL::NORMAL)
              [engines addObject:@{
                @"name" : base::SysUTF16ToNSString(item->short_name()),
                @"keyword" : base::SysUTF16ToNSString(item->keyword())
              }];
          }
          const auto* provider = service->GetDefaultSearchProvider();
          NSMutableArray<NSString*>* managed = [NSMutableArray array];
          NSMutableDictionary<NSString*, id>* autofillSettings =
              [NSMutableDictionary dictionary];
          for (const auto& [name, pref] : autofill_prefs) {
            NSString* key = base::SysUTF8ToNSString(name);
            if (NSNumber* value = changes[key]) {
              if (pref == autofill::prefs::kAutofillProfileEnabled)
                autofill::prefs::SetAutofillProfileEnabled(prefs,
                                                           value.boolValue);
              else if (pref == autofill::prefs::kAutofillCreditCardEnabled)
                autofill::prefs::SetAutofillPaymentMethodsEnabled(
                    prefs, value.boolValue);
              else
                prefs->SetBoolean(pref, value.boolValue);
            }
            if (pref == autofill::prefs::kAutofillProfileEnabled)
              autofillSettings[key] =
                  @(autofill::prefs::IsAutofillProfileEnabled(prefs));
            else if (pref == autofill::prefs::kAutofillCreditCardEnabled)
              autofillSettings[key] =
                  @(autofill::prefs::IsAutofillPaymentMethodsEnabled(prefs));
            else
              autofillSettings[key] = @(prefs->GetBoolean(pref));
            if (!prefs->FindPreference(pref)->IsUserModifiable())
              [managed addObject:key];
          }
          if (NSNumber* enabled = changes[@"passwordSuggestions"];
              enabled && !enabled.boolValue) {
            for (AVPageImpl* page in current->_pages.allValues)
              aven::DismissPasswordSuggestions(page->_contents.get(), profile);
          }
          autofillSettings[@"managedAutofillSettings"] = managed;
          autofillSettings[@"saveHistory"] =
              @(!prefs->GetBoolean(prefs::kSavingBrowserHistoryDisabled));
          [autofillSettings addEntriesFromDictionary:@{
            @"searchKeyword" : provider
                ? base::SysUTF16ToNSString(provider->keyword())
                : @"",
            @"searchName" : provider
                ? base::SysUTF16ToNSString(provider->short_name())
                : @"Search",
            @"searchEngines" : engines,
            @"searchSuggestions" :
                @(prefs->GetBoolean(prefs::kSearchSuggestEnabled)),
            @"downloadPath" : base::SysUTF8ToNSString(
                DownloadPrefs::FromBrowserContext(profile)
                    ->DownloadPath()
                    .value()),
            @"askDownloadLocation" :
                @(prefs->GetBoolean(prefs::kPromptForDownload))
          }];
          completion(autofillSettings, nil);
        });
        service->Load();
        if (service->loaded())
          std::move(apply).Run();
        else {
          auto subscription =
              std::make_shared<base::CallbackListSubscription>();
          *subscription = service->RegisterOnLoadedCallback(base::BindOnce(
              [](std::shared_ptr<base::CallbackListSubscription> subscription,
                 base::OnceClosure callback) { std::move(callback).Run(); },
              subscription, std::move(apply)));
        }
      }));
}
- (NSUInteger)pageCountForTesting {
  return _pages.count;
}
- (void)cancelNetworkRequest:(NSString*)identifier { _networkRequests.erase(base::SysNSStringToUTF8(identifier)); }
- (void)fetchNetworkRequest:(NSString*)identifier request:(NSURLRequest*)request profile:(NSString*)profileID
                     space:(NSString*)spaceID
                completion:(void (^)(NSData*, NSInteger, NSDictionary<NSString*, NSString*>*, NSURL*, NSString*))completion {
  [self fetchNetworkRequest:identifier
                    request:request
                    profile:profileID
                      space:spaceID
             allowRedirects:YES
                 completion:completion];
}
- (void)fetchNetworkRequest:(NSString*)identifier
                    request:(NSURLRequest*)request
                    profile:(NSString*)profileID
                      space:(NSString*)spaceID
             allowRedirects:(BOOL)allowRedirects
                 completion:(void (^)(NSData*,
                                      NSInteger,
                                      NSDictionary<NSString*, NSString*>*,
                                      NSURL*,
                                      NSString*))completion {
  if (![[NSUUID alloc] initWithUUIDString:identifier] || ![self canLoadProfile:profileID] ||
      (spaceID && ![[NSUUID alloc] initWithUUIDString:spaceID]) || _networkRequests.size() >= 128 ||
      !request.URL || ![@[@"GET", @"HEAD", @"POST"] containsObject:request.HTTPMethod ?: @"GET"] ||
      request.HTTPBody.length > 1048576 || request.allHTTPHeaderFields.count > 64) {
    completion(nil, 0, @{}, nil, @"Invalid network request."); return;
  }
  GURL url(base::SysNSStringToUTF8(request.URL.absoluteString));
  if (!url.SchemeIsHTTPOrHTTPS() || url.has_username() || url.has_password()) {
    completion(nil, 0, @{}, nil, @"Invalid network address."); return;
  }
  const auto key = base::SysNSStringToUTF8(identifier);
  if (_networkRequests.contains(key)) { completion(nil, 0, @{}, nil, @"Duplicate network request."); return; }
  auto operation = std::make_unique<AvenNativeRequest>();
  id ticket = [self beginProfileOperation:profileID];
  operation->operation = ticket;
  operation->profile_key = ProfileStorageKey(profileID);
  operation->completion = [completion copy];
  _networkRequests.emplace(key, std::move(operation));
  __weak AVEngineImpl* weakSelf = self;
  [self withBrowserProfile:profileID ready:^(Profile* profile, NSString*) {
    AVEngineImpl* owner = weakSelf;
    if (!owner) return;
    auto found = owner->_networkRequests.find(key);
    // A cancelled request's profile lookup can finish after its ID is reused.
    if (found == owner->_networkRequests.end() ||
        found->second->operation != ticket) {
      return;
    }
    if (!profile || ![owner canLoadProfile:profileID]) {
      owner->_networkRequests.erase(found);
      return;
    }
    auto params = network::mojom::URLLoaderFactoryParams::New();
    params->process_id = network::OriginatingProcessId::browser();
    params->is_trusted = true;
    params->is_orb_enabled = false;
    // Network-only requests share the configured Space route. Only unscoped
    // requests use the profile background route (owner zero).
    params->aven_owner = spaceID ? AvenSpaceNetworkOwner(
                                      profile, base::SysNSStringToUTF8(spaceID))
                                : 0;
    params->automatically_assign_isolation_info = true;
    params->network_restrictions_id = network::GetNoOpNetworkRestrictionsId();
    auto* partition = profile->GetDefaultStoragePartition();
    auto& state = *found->second;
    partition->GetNetworkContext()->CreateURLLoaderFactory(state.factory.BindNewPipeAndPassReceiver(), std::move(params));
    auto resource = std::make_unique<network::ResourceRequest>();
    resource->url = url;
    resource->method = base::SysNSStringToUTF8(request.HTTPMethod ?: @"GET");
    resource->credentials_mode = network::mojom::CredentialsMode::kOmit;
    resource->redirect_mode = network::mojom::RedirectMode::kFollow;
    resource->load_flags = net::LOAD_DISABLE_CACHE;
    for (NSString* name in request.allHTTPHeaderFields) {
      NSString* value = request.allHTTPHeaderFields[name];
      if (name.length > 1024 || value.length > 16384 ||
          !net::HttpUtil::IsValidHeaderName(base::SysNSStringToUTF8(name)) ||
          !net::HttpUtil::IsValidHeaderValue(base::SysNSStringToUTF8(value))) {
        owner->_networkRequests.erase(key);
        return;
      }
      resource->headers.SetHeader(base::SysNSStringToUTF8(name), base::SysNSStringToUTF8(value));
    }
    static constexpr auto annotation = net::DefineNetworkTrafficAnnotation("aven_scoped_native_request", R"(
      semantics { sender: "Aven scoped browsing features" description: "Requests search suggestions and explicitly configured live integrations through the originating Space or profile route."
        trigger: "User searches or an enabled integration refreshes." data: "Query or integration request; explicit integration credentials when configured." destination: OTHER }
      policy { cookies_allowed: NO setting: "Search suggestions and Live Folders can be disabled." policy_exception_justification: "Aven user-controlled browser feature." })");
    state.loader = network::SimpleURLLoader::Create(std::move(resource), annotation);
    if (request.HTTPBody.length) {
      state.loader->AttachStringForUpload(std::string(static_cast<const char*>(request.HTTPBody.bytes), request.HTTPBody.length),
          base::SysNSStringToUTF8([request valueForHTTPHeaderField:@"Content-Type"] ?: @"application/octet-stream"));
    }
    const bool authenticated = [request valueForHTTPHeaderField:@"Authorization"] || [request valueForHTTPHeaderField:@"PRIVATE-TOKEN"];
    const bool noRedirect = !allowRedirects || authenticated ||
                            [request.HTTPMethod isEqual:@"HEAD"];
    state.loader->SetOnRedirectCallback(base::BindRepeating(^(const GURL& before, const net::RedirectInfo& redirect, const network::mojom::URLResponseHead&, std::vector<std::string>*) {
      if (noRedirect || !redirect.new_url.SchemeIsHTTPOrHTTPS() || redirect.new_url.has_username() || redirect.new_url.has_password() ||
          (before.SchemeIs("https") && !redirect.new_url.SchemeIs("https"))) {
        AVEngineImpl* current = weakSelf;
        if (current) current->_networkRequests.erase(key);
      }
    }));
    state.loader->SetAllowHttpErrorResults(true);
    state.loader->SetTimeoutDuration(base::Seconds(15));
    state.loader->DownloadToString(state.factory.get(), base::BindOnce(^(std::optional<std::string> body) {
      AVEngineImpl* current = weakSelf;
      if (!current) return;
      auto entry = current->_networkRequests.find(key);
      if (entry == current->_networkRequests.end()) return;
      auto value = std::move(entry->second);
      current->_networkRequests.erase(entry);
      auto reply = value->completion; value->completion = nil;
      const auto* response = value->loader->ResponseInfo();
      NSMutableDictionary<NSString*, NSString*>* headers = [NSMutableDictionary dictionary];
      int status = 0;
      if (response && response->headers) {
        status = response->headers->response_code();
        size_t iterator = 0; std::string name, content;
        while (response->headers->EnumerateHeaderLines(&iterator, &name, &content))
          headers[base::SysUTF8ToNSString(name)] = base::SysUTF8ToNSString(content);
      }
      NSURL* finalURL = [NSURL URLWithString:base::SysUTF8ToNSString(value->loader->GetFinalURL().spec())];
      NSData* data = body ? [NSData dataWithBytes:body->data() length:body->size()] : nil;
      BOOL valid = [current canLoadProfile:profileID] && value->loader->NetError() == net::OK && body.has_value();
      reply(valid ? data : nil, status, headers, finalURL, valid ? nil : @"The scoped network request failed.");
    }), 2097152);
  }];
}
- (NSUInteger)spaceNetworkCapabilities { return _shuttingDown ? 0 : 511; }
- (void)configureNetworks:(NSDictionary<NSString*, id>*)snapshot
               completion:(void (^)(BOOL, NSString*))completion {
  [_networks configure:snapshot completion:completion];
}
- (void)setNetworkSpace:(NSString*)space forPage:(NSString*)identifier {
  AVPageImpl* page = _pages[identifier];
  if (page && [[NSUUID alloc] initWithUUIDString:space])
    AvenSetNetworkSpace(page->_contents.get(), base::SysNSStringToUTF8(space));
}
- (void)createPage:(NSString*)identifier
           profile:(NSString*)profileID
             space:(NSString*)space
        completion:(void (^)(id<AVPage>, NSString*))completion {
  if (![[NSUUID alloc] initWithUUIDString:space]) {
    completion(nil, @"Invalid Space identifier."); return;
  }
  [self createPage:identifier profile:profileID completion:^(id<AVPage> page, NSString* error) {
    if (page) [self setNetworkSpace:space forPage:identifier];
    completion(page, error);
  }];
}
- (void)createPage:(NSString*)identifier
           profile:(NSString*)profileID
        completion:(void (^)(id<AVPage>, NSString*))completion {
  id operation = [self beginProfileOperation:profileID];
  const uint64_t operationEpoch = _profileEpochs[ProfileStorageKey(profileID)];
  __weak AVEngineImpl* weakOperationOwner = self;
  auto originalCompletion = completion;
  completion = ^(id<AVPage> page, NSString* error) {
    (void)operation;
    AVEngineImpl* owner = weakOperationOwner;
    if (!owner || ![owner canLoadProfile:profileID] ||
        owner->_profileEpochs[ProfileStorageKey(profileID)] != operationEpoch) {
      originalCompletion(nil, @"The private profile is locked.");
      return;
    }
    originalCompletion(page, error);
  };
  CHECK([NSThread isMainThread]);
  if (![self canLoadProfile:profileID] ||
      ![[NSUUID alloc] initWithUUIDString:identifier] ||
      ![[NSUUID alloc] initWithUUIDString:profileID]) {
    completion(nil, @"Invalid page or profile identifier.");
    return;
  }
  if (_pages[identifier]) {
    completion(_pages[identifier], nil);
    return;
  }
  [self withBrowserProfile:profileID
                     ready:^(Profile* profile, NSString* error) {
                       AVEngineImpl* owner = weakOperationOwner;
                       if (!profile || !owner) {
                         completion(nil, error);
                         return;
                       }
                       [owner createPage:identifier
                             withProfile:profile
                               profileID:profileID
                              completion:completion];
                     }];
}
- (void)withBrowserProfile:(NSString*)profileID
                     ready:(void (^)(Profile*, NSString*))ready {
  CHECK([NSThread isMainThread]);
  if (_privateProfile) {
    if (![profileID isEqualToString:_privateProfileID]) {
      ready(nullptr, @"This profile does not belong to the private window.");
      return;
    }
    ready(_privateProfile, nil);
    return;
  }
  ProfileManager* manager = g_browser_process->profile_manager();
  auto path = manager->user_data_dir().AppendASCII(
      "Profile " + ProfileStorageKey(profileID));
  __weak AVEngineImpl* weak_self = self;
  const auto epoch = _profileEpochs[ProfileStorageKey(profileID)];
  manager->CreateProfileAsync(
      path, base::BindOnce(^(Profile* profile) {
        AVEngineImpl* owner = weak_self;
        if (!owner || !profile || ![owner canLoadProfile:profileID] ||
            owner->_profileEpochs[ProfileStorageKey(profileID)] != epoch) {
          ready(nullptr, @"Could not initialize the browser profile.");
          return;
        }
        const std::string key = ProfileStorageKey(profileID);
        if (!owner->_profiles.contains(key)) {
          // A space may temporarily have no pages without ending its profile's
          // session.
          auto keep_alive = ScopedProfileKeepAlive::TryAcquire(
              profile, ProfileKeepAliveOrigin::kBrowserWindow);
          if (!keep_alive) {
            ready(nullptr, @"The browser profile is closing.");
            return;
          }
          owner->_profiles.emplace(key, std::move(keep_alive));
          lorica::privacy::Recover(profile);
        }
        ready(profile, nil);
      }));
}
- (void)createPage:(NSString*)identifier
       withProfile:(Profile*)profile
         profileID:(NSString*)profileID
        completion:(void (^)(id<AVPage>, NSString*))completion {
  if (![self canLoadProfile:profileID]) {
    completion(nil, @"The private profile is locked.");
    return;
  }
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  AVPageImpl* page =
      [[AVPageImpl alloc] initWithContents:content::WebContents::Create(params)
                                   profile:profileID
                                identifier:identifier
                                    engine:self];
  _pages[identifier] = page;
  [self watchProfile:profile identifier:profileID];
  completion(page, nil);
}
- (AVPageImpl*)adoptContents:(std::unique_ptr<content::WebContents>)contents
                     profile:(NSString*)profileID
                      opener:(NSString*)opener
                  foreground:(BOOL)foreground
                         URL:(const GURL&)url
                   modifiers:(NSUInteger)modifiers
                 contextMenu:(BOOL)contextMenu
                      source:(content::WebContents*)source {
  if (![self canLoadProfile:profileID])
    return nil;
  AVPageImpl* openerPage = _pages[opener];
  if (openerPage) AvenInheritNetworkSpace(contents.get(), openerPage->_contents.get());
  NSString* identifier = NSUUID.UUID.UUIDString;
  AVPageImpl* page = [[AVPageImpl alloc] initWithContents:std::move(contents)
                                                  profile:profileID
                                               identifier:identifier
                                                   engine:self];
  page->_openingURL =
      url.is_valid() ? [NSURL URLWithString:base::SysUTF8ToNSString(url.spec())]
                     : nil;
  // The call owns the profile and route, but the floating document owns the
  // click. Never reuse the meeting tab's last modifiers or anchor for it.
  page->_openedFromPictureInPicture =
      source && PictureInPictureWindowManager::IsChildWebContents(source);
  if (!page->_openedFromPictureInPicture) {
    page->_openingModifiers = modifiers;
    if (openerPage &&
        base::TimeTicks::Now() - openerPage->_lastClickTime < base::Seconds(1))
      page->_openingScreenPoint =
          [NSValue valueWithPoint:openerPage->_lastClick];
  }
  page->_openedFromContextMenu = contextMenu;
  _pages[identifier] = page;
  [_eventSink didCreatePage:page
                    profile:profileID
                     opener:opener
                 foreground:foreground];
  page->_contents->GetController().LoadIfNecessary();
  return page;
}
- (void)closePage:(NSString*)identifier {
  CHECK([NSThread isMainThread]);
  AVPageImpl* page = _pages[identifier];
  if (!page)
    return;
  if (!page->_closing) {
    page->_closing = YES;
    page->_siteDrain = lorica::privacy::Draining(
        Profile::FromBrowserContext(page->_contents->GetBrowserContext()),
        VisitOrigin(page->_contents.get()));
    page->_siteVisit.RunAndReset();
    [page stopDeviceCapture];
    page->_contents->ClosePage();
  } else {
    [page invalidate];
    [_pages removeObjectForKey:identifier];
  }
}
- (void)shutdown {
  if (!_privateProfile) {
    [_privateSession endPrivateSession];
    self.remoteDebuggingEnabled = NO;
  }
  _shuttingDown = YES;
  if (_memoryPressure) {
    dispatch_source_cancel(_memoryPressure);
    _memoryPressure = nil;
  }
  [_presentationTimer invalidate];
  _presentationTimer = nil;
  [_networks shutdown];
  _networkRequests.clear();
  _historyTasks.TryCancelAll();
  [NSNotificationCenter.defaultCenter removeObserver:self];
  _debuggingPreferences.Reset();
  [_debuggingTimer invalidate];
  _debuggingTimer = nil;
  _eventSink = nil;
  for (AVPDFPreviewImpl* preview in _pdfPreviews.allObjects)
    [preview close];
  for (AVPageImpl* page in _pages.allValues)
    [page invalidate];
  [_pages removeAllObjects];
  _removalMonitors.clear();
  _downloads.clear();
  _profiles.clear();
}
@end

namespace {
bool native_ui_enabled = false;
void (*request_quit_ui)(void (^)(BOOL)) = nullptr;
void (*reopen_ui)() = nullptr;
void (*shutdown_ui)() = nullptr;
void (*open_url_ui)(NSURL*, NSUInteger) = nullptr;
NSMutableArray<NSDictionary*>* pending_urls;
__weak AVEngineImpl* active_engine;

class AvenNativeExtraParts : public ChromeBrowserMainExtraParts,
                             public BrowserCollectionObserver {
 public:
  void PostBrowserStart() override {
    const auto path = base::apple::OuterBundlePath().AppendASCII(
        "Contents/Frameworks/AvenUI.dylib");
    ui_handle_ = dlopen(path.value().c_str(), RTLD_NOW | RTLD_LOCAL);
    CHECK(ui_handle_) << "Cannot load native browser UI: " << dlerror();
    auto start =
        reinterpret_cast<void (*)(void*)>(dlsym(ui_handle_, "AvenUIStart"));
    CHECK(start) << "Native browser UI entry point is missing";
    request_quit_ui = reinterpret_cast<decltype(request_quit_ui)>(
        dlsym(ui_handle_, "AvenUIRequestQuit"));
    reopen_ui = reinterpret_cast<decltype(reopen_ui)>(
        dlsym(ui_handle_, "AvenUIReopen"));
    open_url_ui = reinterpret_cast<decltype(open_url_ui)>(
        dlsym(ui_handle_, "AvenUIOpenURL"));
    shutdown_ui = reinterpret_cast<decltype(shutdown_ui)>(
        dlsym(ui_handle_, "AvenUIShutdown"));
    show_web_prompt_ui = reinterpret_cast<decltype(show_web_prompt_ui)>(
        dlsym(ui_handle_, "AvenUIShowWebPrompt"));
    show_external_application_prompt_ui =
        reinterpret_cast<decltype(show_external_application_prompt_ui)>(
            dlsym(ui_handle_, "AvenUIShowExternalApplicationPrompt"));
    show_authentication_prompt_ui =
        reinterpret_cast<decltype(show_authentication_prompt_ui)>(
            dlsym(ui_handle_, "AvenUIShowAuthenticationPrompt"));
    fill_authentication_prompt_ui =
        reinterpret_cast<decltype(fill_authentication_prompt_ui)>(
            dlsym(ui_handle_, "AvenUIFillAuthenticationPrompt"));
    CHECK(request_quit_ui && reopen_ui && shutdown_ui && open_url_ui);
    engine_ = [[AVEngineImpl alloc] init];
    active_engine = engine_;
    // Keep any legacy windows outside Aven's native UI until BrowserWindow
    // integration is complete.
    GlobalBrowserCollection::GetInstance()->ForEach(
        [this](BrowserWindowInterface* browser) {
          if (!IsAvenDevToolsWindow(browser))
            browser->GetWindow()->Hide();
          return true;
        });
    browser_observation_.Observe(GlobalBrowserCollection::GetInstance());
    start((__bridge void*)engine_);
    if (base::CommandLine::ForCurrentProcess()->HasSwitch(
            "aven-smoke-result")) {
      // These requests bypass the macOS reopen and command-line hooks.
      for (auto entry :
           {ProfilePicker::EntryPoint::kNewSessionOnExistingProcess,
            ProfilePicker::EntryPoint::kProfileLocked}) {
        ProfilePicker::Show(ProfilePicker::Params::FromEntryPoint(entry));
        CHECK(!ProfilePicker::IsOpen());
      }
      Profile* profile = ProfileManager::GetLastUsedProfile();
      CHECK(profile);
      for (const char* address :
           {"chrome://profile-picker/", "chrome://profile-internals/"}) {
        CHECK(!content::WebUIConfigMap::GetInstance().GetConfig(profile,
                                                                GURL(address)));
      }
      CHECK(content::WebUIConfigMap::GetInstance().GetConfig(
          profile, GURL("chrome://settings/privacy")));
      bool refused = false;
      profiles::SwitchToProfile(
          profile->GetPath(), true,
          base::BindOnce(
              [](bool* refused, BrowserWindowInterface* browser) {
                CHECK(!browser);
                *refused = true;
              },
              &refused),
          false);
      CHECK(refused);
      for (const char* address :
           {"chrome://profile-picker/", "CHROME://PROFILE-INTERNALS/",
            "chrome://settings/manageProfile", "chrome://settings/people/",
            "chrome-untrusted://profile-picker/"}) {
        CHECK(IsChromiumProfileURL(GURL(address)));
      }
      for (const char* address :
           {"https://example.test/profile-picker/", "chrome://settings/privacy",
            "chrome://settings/payments", "chrome://settings/searchEngines"}) {
        CHECK(!IsChromiumProfileURL(GURL(address)));
      }
    }
    for (NSDictionary* item in pending_urls)
      if (open_url_ui)
        open_url_ui(item[@"url"], [item[@"flags"] unsignedIntegerValue]);
    pending_urls = nil;
  }
  void OnBrowserActivated(BrowserWindowInterface* browser) override {
    if (IsAvenDevToolsWindow(browser))
      return;
    NSWindow* legacy =
        browser->GetWindow()->GetNativeWindow().GetNativeNSWindow();
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!reopen_ui)
        return;
      [legacy orderOut:nil];
      reopen_ui();
    });
  }
  void PostMainMessageLoopRun() override {
    browser_observation_.Reset();
    request_quit_ui = nullptr;
    reopen_ui = nullptr;
    open_url_ui = nullptr;
    show_web_prompt_ui = nullptr;
    show_external_application_prompt_ui = nullptr;
    show_authentication_prompt_ui = nullptr;
    fill_authentication_prompt_ui = nullptr;
    if (shutdown_ui)
      shutdown_ui();
    shutdown_ui = nullptr;
    [engine_ shutdown];
    active_engine = nil;
    engine_ = nil;
    // SwiftUI/AppKit may retain metadata until process exit; keep the UI image
    // loaded.
  }

 private:
  bool IsAvenDevToolsWindow(BrowserWindowInterface* browser) {
    if (browser->GetType() != BrowserWindowInterface::Type::TYPE_DEVTOOLS)
      return false;
    auto* devtools = DevToolsWindow::AsDevToolsWindow(browser);
    if (!devtools || devtools->IsDocked())
      return false;
    for (AVPageImpl* page in engine_->_pages.allValues) {
      if (page->_contents.get() == devtools->GetInspectedWebContents())
        return true;
    }
    return false;
  }
  base::ScopedObservation<GlobalBrowserCollection, BrowserCollectionObserver>
      browser_observation_{this};
  // dlopen returns an opaque loader handle, not an owned memory pointer.
  RAW_PTR_EXCLUSION void* ui_handle_ = nullptr;
  __strong AVEngineImpl* engine_;
};
}  // namespace

std::unique_ptr<ChromeBrowserMainExtraParts> CreateAvenNativeExtraParts() {
  native_ui_enabled = true;
  return std::make_unique<AvenNativeExtraParts>();
}

bool AvenUsesNativeUI() {
  return native_ui_enabled;
}

std::vector<content::WebContents*> AvenExtensionTabs(
    content::BrowserContext* context) {
  CHECK([NSThread isMainThread]);
  std::vector<content::WebContents*> result;
  AVEngineImpl* engine = active_engine;
  if (!engine || engine->_shuttingDown || !context)
    return result;
  AVEngineImpl* session = engine->_privateSession;
  AVEngineImpl* owner =
      session && context == session->_privateProfile ? session : engine;
  for (AVPageImpl* page in owner->_pages.allValues) {
    auto* contents = page->_contents.get();
    if (contents && contents->GetBrowserContext() == context &&
        !page->_closing && !page->_accessLocked && !page->_linkPreview)
      result.push_back(contents);
  }
  std::ranges::sort(result, {}, [](content::WebContents* contents) {
    return sessions::SessionTabHelper::IdForTab(contents).id();
  });
  return result;
}

content::WebContents* AvenFindExtensionTab(content::BrowserContext* context,
                                           int tab_id) {
  if (tab_id <= 0)
    return nullptr;
  for (auto* contents : AvenExtensionTabs(context)) {
    if (sessions::SessionTabHelper::IdForTab(contents).id() == tab_id)
      return contents;
  }
  return nullptr;
}

static AVPageImpl* AvenPageForContents(content::WebContents* contents) {
  AVEngineImpl* engine = active_engine;
  if (!engine || !contents)
    return nil;
  AVEngineImpl* session = engine->_privateSession;
  AVEngineImpl* owner =
      session && contents->GetBrowserContext() == session->_privateProfile
          ? session
          : engine;
  for (AVPageImpl* page in owner->_pages.allValues) {
    if (page->_contents.get() == contents)
      return page;
  }
  return nil;
}

bool AvenExtensionTabState(content::WebContents* contents,
                           int* window_id,
                           bool* active) {
  AVPageImpl* page = AvenPageForContents(contents);
  if (!page || page->_closing || page->_accessLocked || page->_linkPreview)
    return false;
  NSWindow* window = page->_nativeHost.window;
  *window_id = window ? window.windowNumber : -1;
  *active = false;
  if (!window || !page->_visible)
    return true;
  AVPageImpl* selected = page;
  for (auto* candidate : AvenExtensionTabs(contents->GetBrowserContext())) {
    AVPageImpl* other = AvenPageForContents(candidate);
    if (other->_visible && other->_nativeHost.window == window &&
        other->_extensionFocusOrder > selected->_extensionFocusOrder)
      selected = other;
  }
  *active = selected == page;
  return true;
}

bool AvenRouteExtensionPanel(content::BrowserContext* context,
                             const std::string& extension_id,
                             std::optional<int> tab_id,
                             std::optional<int> window_id,
                             bool open) {
  CHECK([NSThread isMainThread]);
  // SidePanelService redirects private events to the original profile.
  if (!context || context->IsOffTheRecord() || (!tab_id && !window_id))
    return false;
  for (auto* contents : AvenExtensionTabs(context)) {
    if (tab_id &&
        sessions::SessionTabHelper::IdForTab(contents).id() != *tab_id)
      continue;
    int window = -1;
    bool active = false;
    if (!AvenExtensionTabState(contents, &window, &active) || !active ||
        window <= 0 || (window_id && *window_id != window))
      continue;
    AVPageImpl* page = AvenPageForContents(contents);
    if (!page || !page->_nativeHost.window.isVisible)
      return false;
    id<AVEngineEvents> sink = page->_engine.eventSink;
    if (![sink respondsToSelector:
                   @selector(routeExtensionPanel:identifier:name:page:open:)])
      return false;
    return [page->_extensions routePanel:base::SysUTF8ToNSString(extension_id)
                                    page:page
                                  events:sink
                                  window:window
                              windowOnly:!tab_id
                                    open:open];
  }
  return false;
}

int AvenExtensionWindowId(content::BrowserContext* context,
                          content::WebContents* sender) {
  NSWindow* window =
      AvenExtensionPermissionWindow(context, sender).GetNativeNSWindow();
  return window ? window.windowNumber : -1;
}

gfx::NativeWindow AvenExtensionPermissionWindow(
    content::BrowserContext* context,
    content::WebContents* sender) {
  CHECK([NSThread isMainThread]);
  AVEngineImpl* engine = active_engine;
  if (!engine || engine->_shuttingDown || !context)
    return gfx::NativeWindow();
  content::WebContents* source = nullptr;
  if (AvenGetExtensionPopupSource(sender, &source)) {
    if (!source)
      return gfx::NativeWindow();
    sender = source;
  }
  if (sender) {
    AVPageImpl* page = AvenPageForContents(sender);
    if (sender->GetBrowserContext() != context || !page || page->_closing ||
        page->_accessLocked || page->_linkPreview || !page->_visible)
      return gfx::NativeWindow();
    NSWindow* window = page->_nativeHost.window;
    return gfx::NativeWindow(window.isVisible ? window : nil);
  }
  // Worker requests have no sender; only a visible page in the same profile
  // can own their consent, including the separate private session.
  AVEngineImpl* session = engine->_privateSession;
  AVEngineImpl* owner =
      session && context == session->_privateProfile ? session : engine;
  for (NSWindow* window in NSApp.orderedWindows) {
    for (AVPageImpl* page in owner->_pages.allValues) {
      if (window.isVisible && page->_nativeHost.window == window &&
          page->_contents && page->_contents->GetBrowserContext() == context &&
          page->_visible && !page->_closing && !page->_accessLocked &&
          !page->_linkPreview)
        return gfx::NativeWindow(window);
    }
  }
  return gfx::NativeWindow();
}

namespace {
class ExtensionPermissionLifetime
    : public extensions::ExtensionRegistryObserver {
 public:
  ExtensionPermissionLifetime(Profile* profile, const std::string& identifier)
      : identifier_(identifier) {
    observation_.Observe(extensions::ExtensionRegistry::Get(profile));
  }
  bool active() const { return observation_.IsObserving(); }
  void Finish() {
    observation_.Reset();
    sheet = nil;
  }
  void OnExtensionUninstalled(content::BrowserContext*,
                              const extensions::Extension* extension,
                              extensions::UninstallReason) override {
    if (extension->id() == identifier_)
      Cancel();
  }
  void OnShutdown(extensions::ExtensionRegistry*) override { Cancel(); }
  __weak NSWindow* sheet = nil;

 private:
  void Cancel() {
    observation_.Reset();
    [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseCancel];
  }
  const std::string identifier_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      observation_{this};
};
}  // namespace

void AvenShowExtensionPermissionPrompt(
    std::unique_ptr<ExtensionInstallPromptShowParams> params,
    extensions::ExtensionInstallPromptClient::DoneCallback callback,
    std::unique_ptr<extensions::InstallPromptData> prompt) {
  using Client = extensions::ExtensionInstallPromptClient;
  NSWindow* window = params->GetParentWindow().GetNativeNSWindow();
  if (!show_web_prompt_ui || !window.isVisible || window.attachedSheet ||
      params->WasParentDestroyed()) {
    prompt->OnDialogCanceled();
    std::move(callback).Run(
        Client::DoneCallbackPayload(Client::Result::ABORTED));
    return;
  }
  NSMutableArray<NSString*>* messages = [NSMutableArray array];
  [messages
      addObject:base::SysUTF16ToNSString(prompt->GetPermissionsHeading())];
  const auto permissions = prompt->GetPermissions();
  for (size_t i = 0; i < permissions.permissions.size(); ++i) {
    [messages addObject:base::SysUTF16ToNSString(permissions.permissions[i])];
    if (!permissions.details[i].empty())
      [messages addObject:base::SysUTF16ToNSString(permissions.details[i])];
  }
  auto pending = std::make_shared<Client::DoneCallback>(std::move(callback));
  std::shared_ptr<ExtensionInstallPromptShowParams> owner = std::move(params);
  std::shared_ptr<extensions::InstallPromptData> data = std::move(prompt);
  auto lifetime = std::make_shared<ExtensionPermissionLifetime>(
      owner->profile(), data->extension()->id());
  __weak NSWindow* weak_window = window;
  lifetime->sheet = show_web_prompt_ui(
      window, base::SysUTF16ToNSString(data->GetDialogTitle()),
      [messages componentsJoinedByString:@"\n\n"],
      base::SysUTF8ToNSString(data->extension()->url().spec()), nil,
      base::SysUTF16ToNSString(data->GetAcceptButtonLabel()),
      base::SysUTF16ToNSString(data->GetAbortButtonLabel()), NO, YES,
      ^(NSString* answer) {
        if (pending->is_null())
          return;
        auto result = !lifetime->active() || owner->WasParentDestroyed() ||
                              !weak_window.isVisible
                          ? Client::Result::ABORTED
                      : answer ? Client::Result::ACCEPTED
                               : Client::Result::USER_CANCELED;
        lifetime->Finish();
        if (result == Client::Result::ACCEPTED)
          data->OnDialogAccepted();
        else
          data->OnDialogCanceled();
        std::move(*pending).Run(Client::DoneCallbackPayload(result));
      });
}

bool AvenOwnsWebContents(content::WebContents* contents) {
  return AvenPageForContents(contents) != nil;
}

bool AvenIsLinkPreview(content::WebContents* contents) {
  AVPageImpl* page = AvenPageForContents(contents);
  return page && page->_linkPreview;
}

namespace {
class DocumentPromptLifetime : public content::WebContentsObserver {
 public:
  DocumentPromptLifetime(content::WebContents* contents,
                         const content::WeakDocumentPtr& initiator)
      : content::WebContentsObserver(contents), initiator_(initiator) {}
  bool active() const {
    auto* frame = initiator_.AsRenderFrameHostIfValid();
    return web_contents() && frame && frame->IsActive();
  }
  void Finish() {
    Observe(nullptr);
    sheet = nil;
  }
  void WebContentsDestroyed() override { Cancel(); }
  void PrimaryPageChanged(content::Page&) override { Cancel(); }
  void RenderFrameDeleted(content::RenderFrameHost* frame) override {
    if (frame == initiator_.AsRenderFrameHostIfValid())
      Cancel();
  }
  void DidFinishNavigation(content::NavigationHandle*) override {
    if (!active())
      Cancel();
  }
  void OnVisibilityChanged(content::Visibility visibility) override {
    if (visibility != content::Visibility::VISIBLE)
      Cancel();
  }
  __weak NSWindow* sheet = nil;

 private:
  virtual void Cancel() {
    NSWindow* prompt = sheet;
    Finish();
    [prompt.sheetParent endSheet:prompt returnCode:NSModalResponseCancel];
  }
  const content::WeakDocumentPtr initiator_;
};
}  // namespace

bool AvenShowExternalProtocolDialog(const GURL& url,
                                    content::WebContents* contents,
                                    const std::optional<url::Origin>& origin,
                                    const content::WeakDocumentPtr& initiator,
                                    const std::u16string& application) {
  CHECK([NSThread isMainThread]);
  if (!AvenOwnsWebContents(contents))
    return false;
  auto* frame = initiator.AsRenderFrameHostIfValid();
  if (!frame || !frame->IsActive())
    return true;
  auto* source = content::WebContents::FromRenderFrameHost(frame)
                     ->GetOutermostWebContents();
  AVPageImpl* page = AvenPageForContents(source);
  if (!page || source->GetBrowserContext() != contents->GetBrowserContext())
    return true;
  NSWindow* window = page->_nativeHost.window;
  if (!show_external_application_prompt_ui || application.empty() ||
      page->_closing || page->_accessLocked || page->_linkPreview ||
      !page->_visible || !window.isVisible || window.attachedSheet)
    return true;
  Profile* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  const bool can_remember =
      !profile->IsOffTheRecord() && origin &&
      profile->GetPrefs()->GetBoolean(
          prefs::kExternalProtocolDialogShowAlwaysOpenCheckbox) &&
      ExternalProtocolHandler::MayRememberAllowDecisionsForThisOrigin(&*origin);
  std::u16string name;
  gfx::ElideString(application, 32, &name);
  auto lifetime = std::make_shared<DocumentPromptLifetime>(source, initiator);
  auto target = contents->GetWeakPtr();
  // Objective-C blocks retain C++ references as references, not value captures.
  const GURL target_url = url;
  const auto initiating_origin = origin;
  const auto initiating_document = initiator;
  __weak AVPageImpl* weak_page = page;
  __weak NSWindow* weak_window = window;
  lifetime->sheet = show_external_application_prompt_ui(
      window, base::SysUTF16ToNSString(name),
      origin ? base::SysUTF16ToNSString(
                   url_formatter::FormatOriginForSecurityDisplay(*origin))
             : nil,
      can_remember, ^(BOOL accepted, BOOL remember) {
        AVPageImpl* owner = weak_page;
        auto* current = lifetime->web_contents();
        const bool allowed =
            accepted && target && lifetime->active() && owner &&
            !owner->_closing && !owner->_accessLocked && !owner->_linkPreview &&
            owner->_visible && owner->_contents.get() == current &&
            owner->_nativeHost.window == weak_window && weak_window.isVisible;
        lifetime->Finish();
        ExternalProtocolHandler::RecordHandleStateMetrics(
            allowed && can_remember && remember,
            allowed ? ExternalProtocolHandler::DONT_BLOCK
                    : ExternalProtocolHandler::BLOCK);
        if (!allowed)
          return;
        if (can_remember && remember) {
          ExternalProtocolHandler::SetBlockState(
              target_url.GetScheme(), *initiating_origin,
              ExternalProtocolHandler::DONT_BLOCK,
              Profile::FromBrowserContext(current->GetBrowserContext()));
        }
        ExternalProtocolHandler::LaunchUrlWithoutSecurityCheck(
            target_url, target.get(), initiating_document);
      });
  return true;
}

namespace {
class AvenLoginHandler : public LoginHandler,
                         public content::WebContentsObserver,
                         public password_manager::HttpAuthObserver {
 public:
  AvenLoginHandler(const net::AuthChallengeInfo& auth_info,
                   content::WebContents* contents,
                   content::LoginDelegate::LoginAuthRequiredCallback callback)
      : LoginHandler(auth_info, contents, std::move(callback)),
        content::WebContentsObserver(contents) {}
  ~AvenLoginHandler() override {
    PrepareForDestruction();
    CloseDialog();
  }

  void WebContentsDestroyed() override { CancelAuth(false); }
  void PrimaryPageChanged(content::Page&) override { CancelAuth(false); }
  void OnVisibilityChanged(content::Visibility visibility) override {
    if (visibility == content::Visibility::HIDDEN)
      CancelAuth(false);
  }
  void OnAutofillDataAvailable(std::u16string_view username,
                               std::u16string_view password) override {
    if (sheet_ && fill_authentication_prompt_ui) {
      fill_authentication_prompt_ui(sheet_, base::SysUTF16ToNSString(username),
                                    base::SysUTF16ToNSString(password));
    }
  }
  void OnLoginModelDestroying() override { model_ = nullptr; }

 protected:
  bool BuildViewImpl(const std::u16string& authority,
                     const std::u16string& explanation,
                     LoginModelData* data) override {
    auto* contents = LoginHandler::web_contents();
    AVPageImpl* page = AvenPageForContents(contents);
    NSWindow* window = page ? page->_nativeHost.window : nil;
    if (!page || page->_closing || page->_accessLocked || page->_linkPreview ||
        !page->_visible || !window.isVisible || window.attachedSheet ||
        !show_authentication_prompt_ui)
      return false;
    auto weak = weak_factory_.GetWeakPtr();
    __weak NSWindow* parent = window;
    sheet_ = show_authentication_prompt_ui(
        window, base::SysUTF16ToNSString(authority),
        base::SysUTF16ToNSString(explanation),
        ^(NSString* username, NSString* password) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (!weak)
              return;
            AVPageImpl* owner =
                AvenPageForContents(weak->LoginHandler::web_contents());
            if (!username || !password || !owner || owner->_closing ||
                owner->_accessLocked || owner->_linkPreview ||
                !owner->_visible || owner->_nativeHost.window != parent ||
                !parent.isVisible) {
              weak->CancelAuth(false);
              return;
            }
            weak->SetAuth(base::SysNSStringToUTF16(username),
                          base::SysNSStringToUTF16(password));
          });
        });
    if (!sheet_)
      return false;
    if (data) {
      model_ = data->model;
      model_->SetObserverAndDeliverCredentials(this, *data->form);
    }
    return true;
  }
  void CloseDialog() override {
    weak_factory_.InvalidateWeakPtrs();
    Observe(nullptr);
    if (model_) {
      model_->DetachObserver(this);
      model_ = nullptr;
    }
    NSWindow* sheet = sheet_;
    sheet_ = nil;
    [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseCancel];
  }

 private:
  __weak NSWindow* sheet_ = nil;
  raw_ptr<password_manager::HttpAuthManager> model_ = nullptr;
  base::WeakPtrFactory<AvenLoginHandler> weak_factory_{this};
};
}  // namespace

std::unique_ptr<LoginHandler> AvenCreateLoginHandler(
    const net::AuthChallengeInfo& auth_info,
    content::WebContents* contents,
    content::LoginDelegate::LoginAuthRequiredCallback callback) {
  return std::make_unique<AvenLoginHandler>(auth_info, contents,
                                            std::move(callback));
}

bool AvenAllowsCredentialUse(content::WebContents* contents,
                             const url::Origin& origin) {
  return !AvenIsLinkPreview(contents) &&
         !contents->GetBrowserContext()->IsOffTheRecord() &&
         origin.scheme() == url::kHttpsScheme &&
         origin == contents->GetPrimaryMainFrame()->GetLastCommittedOrigin() &&
         chrome_security_state::GetSecurityLevel(contents) ==
             security_state::SECURE;
}

bool AvenOfferPasswordSave(
    content::WebContents* contents,
    std::unique_ptr<password_manager::PasswordFormManagerForUI> form,
    bool update) {
  AVPageImpl* page = AvenPageForContents(contents);
  NSWindow* window = page ? page->_nativeHost.window : nil;
  if (!page || page->_linkPreview || page->_closing || !page->_visible ||
      !window.isKeyWindow || window.attachedSheet || !show_web_prompt_ui ||
      page->_pendingPassword || form->IsBlocklisted()) {
    return false;
  }
  const url::Origin origin = url::Origin::Create(form->GetURL());
  const auto& pending = form->GetPendingCredentials();
  if (!AvenAllowsCredentialUse(contents, origin) ||
      pending.signon_realm != origin.GetURL().spec() ||
      form->GetPasswordStoreForSaving(pending) !=
          password_manager::PasswordForm::Store::kProfileStore) {
    return false;
  }

  page->_pendingPassword = std::move(form);
  const uint64_t generation = ++page->_passwordPromptGeneration;
  __weak AVPageImpl* weak_page = page;
  __weak NSWindow* weak_window = window;
  page->_passwordPrompt = show_web_prompt_ui(
      window, update ? @"Update password?" : @"Save password?",
      @"Save this login for future visits on this Mac.",
      base::SysUTF8ToNSString(origin.Serialize()), nil,
      update ? @"Update Password" : @"Save Password", @"Cancel", NO, NO,
      ^(NSString* response) {
        AVPageImpl* current = weak_page;
        if (!current || generation != current->_passwordPromptGeneration)
          return;
        auto pending_form = std::move(current->_pendingPassword);
        current->_passwordPrompt = nil;
        if (!response || !pending_form || !current->_visible ||
            current->_closing || current->_nativeHost.window != weak_window ||
            !AvenAllowsCredentialUse(current->_contents.get(), origin)) {
          return;
        }
        auto* client = ChromePasswordManagerClient::FromWebContents(
            current->_contents.get());
        if (client && client->IsSavingAndFillingEnabled(origin) &&
            pending_form->GetPasswordStoreForSaving(
                pending_form->GetPendingCredentials()) ==
                password_manager::PasswordForm::Store::kProfileStore) {
          id<AVEngineEvents> sink = current->_engine.eventSink;
          NSURL* address =
              [NSURL URLWithString:base::SysUTF8ToNSString(origin.Serialize())];
          if (!update && address &&
              [sink
                  respondsToSelector:@selector(
                                         canSaveProfileEntry:page:profile:)] &&
              [sink respondsToSelector:
                        @selector(saveProfileFields:url:page:profile:)] &&
              [sink canSaveProfileEntry:address
                                   page:current
                                profile:current->_profileID]) {
            const auto& login = pending_form->GetPendingCredentials();
            [sink saveProfileFields:@{
              @"username" : base::SysUTF16ToNSString(login.username_value),
              @"password" :
                  base::SysUTF16ToNSString(login.password_value.value())
            }
                                url:address
                               page:current
                            profile:current->_profileID];
          } else {
            pending_form->Save();
          }
        }
      });
  if (!page->_passwordPrompt)
    page->_pendingPassword.reset();
  return page->_passwordPrompt != nil;
}

void AvenOfferAddressSave(
    content::WebContents* contents,
    const autofill::AutofillProfile& profile,
    const autofill::AutofillProfile* original_profile,
    autofill::AutofillClient::SaveAddressBubbleType bubble_type,
    autofill::AutofillClient::AddressProfileSavePromptCallback callback) {
  CHECK([NSThread isMainThread]);
  using Client = autofill::AutofillClient;
  using Decision = Client::AddressPromptUserDecision;
  AVPageImpl* page = AvenPageForContents(contents);
  NSWindow* window = page ? page->_nativeHost.window : nil;
  const url::Origin origin =
      contents->GetPrimaryMainFrame()->GetLastCommittedOrigin();
  auto* prefs =
      Profile::FromBrowserContext(contents->GetBrowserContext())->GetPrefs();
  if (!page || page->_closing || page->_accessLocked || !page->_visible ||
      !window.isKeyWindow || window.attachedSheet || !show_web_prompt_ui ||
      !AvenAllowsCredentialUse(contents, origin) ||
      !autofill::prefs::IsAutofillProfileEnabled(prefs) ||
      !aven::IsLocalAddressOffer(profile, original_profile, bubble_type)) {
    std::move(callback).Run(Decision::kAutoDeclined, std::nullopt);
    return;
  }
  const std::string locale(g_browser_process->GetFeatures()
                               ->application_locale_storage()
                               ->GetTag()
                               .tag_string());
  const auto summary = [&locale](const autofill::AutofillProfile& value) {
    return base::SysUTF16ToNSString(aven::DescribeLocalAddress(value, locale));
  };
  NSString* message =
      original_profile
          ? [NSString
                stringWithFormat:@"Update this address on this Mac?\n\nSaved "
                                 @"address:\n%@\n\nNew address:\n%@",
                                 summary(*original_profile), summary(profile)]
          : [NSString stringWithFormat:@"Save this address on this Mac?\n%@",
                                       summary(profile)];
  NSMutableDictionary* contact = [NSMutableDictionary dictionary];
  if (!original_profile) {
    for (const auto& [key, type] :
         std::initializer_list<std::pair<NSString*, autofill::FieldType>>{
             {@"name", autofill::NAME_FULL},
             {@"email", autofill::EMAIL_ADDRESS},
             {@"tel", autofill::PHONE_HOME_WHOLE_NUMBER},
             {@"address-line1", autofill::ADDRESS_HOME_LINE1},
             {@"address-line2", autofill::ADDRESS_HOME_LINE2},
             {@"address-level2", autofill::ADDRESS_HOME_CITY},
             {@"address-level1", autofill::ADDRESS_HOME_STATE},
             {@"postal-code", autofill::ADDRESS_HOME_ZIP}}) {
      contact[key] = base::SysUTF16ToNSString(profile.GetInfo(type, locale));
    }
    contact[@"country"] = base::SysUTF16ToNSString(
        profile.GetRawInfo(autofill::ADDRESS_HOME_COUNTRY));
  }
  auto pending = std::make_shared<Client::AddressProfileSavePromptCallback>(
      std::move(callback));
  auto lifetime = std::make_shared<DocumentPromptLifetime>(
      contents, contents->GetPrimaryMainFrame()->GetWeakDocumentPtr());
  __weak AVPageImpl* weak_page = page;
  __weak NSWindow* weak_window = window;
  lifetime->sheet = show_web_prompt_ui(
      window, original_profile ? @"Update address?" : @"Save address?", message,
      base::SysUTF8ToNSString(origin.Serialize()), nil,
      original_profile ? @"Update Address" : @"Save Address", @"Cancel", NO,
      YES, ^(NSString* response) {
        if (pending->is_null())
          return;
        AVPageImpl* owner = weak_page;
        auto* current = lifetime->web_contents();
        const bool eligible =
            lifetime->active() && owner && !owner->_closing &&
            !owner->_accessLocked && owner->_visible &&
            owner->_contents.get() == current &&
            owner->_nativeHost.window == weak_window && weak_window.isVisible &&
            AvenAllowsCredentialUse(current, origin) &&
            autofill::prefs::IsAutofillProfileEnabled(
                Profile::FromBrowserContext(current->GetBrowserContext())
                    ->GetPrefs());
        lifetime->Finish();
        if (eligible && response && contact.count) {
          id<AVEngineEvents> sink = owner->_engine.eventSink;
          NSURL* address =
              [NSURL URLWithString:base::SysUTF8ToNSString(origin.Serialize())];
          if (address &&
              [sink
                  respondsToSelector:@selector(
                                         canSaveProfileEntry:page:profile:)] &&
              [sink respondsToSelector:
                        @selector(saveProfileFields:url:page:profile:)] &&
              [sink canSaveProfileEntry:address
                                   page:owner
                                profile:owner->_profileID]) {
            [sink saveProfileFields:contact
                                url:address
                               page:owner
                            profile:owner->_profileID];
            std::move(*pending).Run(Decision::kIgnored, std::nullopt);
            return;
          }
        }
        std::move(*pending).Run(
            aven::LocalAddressDecision(eligible, response != nil),
            std::nullopt);
      });
  if (!lifetime->sheet && !pending->is_null()) {
    lifetime->Finish();
    std::move(*pending).Run(Decision::kIgnored, std::nullopt);
  }
}

bool AvenUpdateDevTools(content::WebContents* contents) {
  AVPageImpl* page = AvenPageForContents(contents);
  if (!page)
    return false;
  [page layoutContent];
  return true;
}

aven::DebuggingConsent::DebuggingConsent() = default;
aven::DebuggingConsent::~DebuggingConsent() = default;

bool AvenRequestDebuggingConnection(
    content::DevToolsManagerDelegate::AcceptCallback& callback) {
  AVEngineImpl* engine = active_engine;
  if (!engine) {
    using Result = content::DevToolsManagerDelegate::AcceptConnectionResult;
    std::move(callback).Run(Result::kDeny);
    return true;
  }
  NSWindow* window = NSApp.keyWindow ?: NSApp.mainWindow;
  const bool eligible = engine.remoteDebuggingEnabled && window.isVisible &&
                        !window.isMiniaturized && !window.attachedSheet &&
                        !window.sheetParent && show_web_prompt_ui;
  const auto token = engine->_debuggingConsent.Begin(
      std::move(callback), eligible, base::Milliseconds(500));
  if (!token)
    return true;
  __weak AVEngineImpl* weak_engine = engine;
  __weak NSWindow* weak_window = window;
  [NSApp activateIgnoringOtherApps:YES];
  [window makeKeyAndOrderFront:nil];
  NSWindow* sheet = show_web_prompt_ui(
      window, @"Allow a debugging connection to Aven?",
      @"The connected tool can read and control tabs, including signed-in "
      @"pages. Stop access by turning off remote debugging in Settings → "
      @"Advanced.",
      nil, nil, @"Allow", @"Deny", NO, YES, ^(NSString* answer) {
        AVEngineImpl* current = weak_engine;
        if (!current || current->_debuggingConsent.pending() != token)
          return;
        current->_debuggingSheet = nil;
        NSWindow* owner = weak_window;
        current->_debuggingConsent.Answer(
            token, answer && current.remoteDebuggingEnabled &&
                       owner.isVisible && !owner.isMiniaturized);
      });
  if (engine->_debuggingConsent.pending() == token) {
    engine->_debuggingSheet = sheet;
    if (!sheet)
      engine->_debuggingConsent.Answer(token, false);
  } else if (sheet.sheetParent == window) {
    [window endSheet:sheet returnCode:NSModalResponseCancel];
  }
  return true;
}

namespace {
NSWindow* EligibleWebAuthnWindow(AVPageImpl* page, bool presenting = true) {
  NSWindow* window = page ? page->_nativeHost.window : nil;
  if (!window.isVisible ||
      (presenting && (!window.isKeyWindow || window.attachedSheet)) ||
      page->_closing || page->_accessLocked || page->_linkPreview ||
      !page->_visible || page->_nativeHost.isHiddenOrHasHiddenAncestor ||
      page->_contents->GetVisibility() != content::Visibility::VISIBLE ||
      page->_contents->GetNativeView().GetNativeNSView().window != window)
    return nil;
  return window;
}

// AuthenticationServices owns its UI. Cancel through Chromium, never by
// closing an arbitrary system sheet. The scope belongs to one dispatch.
class PlatformPasskey final : public DocumentPromptLifetime {
 public:
  PlatformPasskey(content::RenderFrameHost* initiator,
                  gfx::NativeWindow owner,
                  base::OnceClosure cancel)
      : DocumentPromptLifetime(
            content::WebContents::FromRenderFrameHost(initiator),
            initiator->GetWeakDocumentPtr()),
        owner_(owner),
        cancel_(std::move(cancel)) {}

  ~PlatformPasskey() override { host_.invalidatePlatformPasskey = nil; }

  // Called at the actual system handoff and again after any asynchronous
  // permission request. Idle conditional discovery doesn't own a prompt.
  bool Check(device::fido::icloud_keychain::RequestPhase phase) {
    using device::fido::icloud_keychain::RequestPhase;
    if (phase == RequestPhase::kCancel) {
      Release();
      return true;
    }
    // The Apple sheet can still be key while delivering its result.
    const bool presenting = phase == RequestPhase::kPresent;
    AVPageImpl* page = active() ? AvenPageForContents(web_contents()) : nil;
    if (!owner_ ||
        EligibleWebAuthnWindow(page, presenting) !=
            owner_.GetNativeNSWindow() ||
        (host_ && host_ != page->_nativeHost) ||
        (!host_ && page->_nativeHost.invalidatePlatformPasskey)) {
      Invalidate();
      return false;
    }
    if (!presenting) {
      Release();
      return true;
    }
    if (!host_) {
      host_ = page->_nativeHost;
      auto weak = weak_.GetWeakPtr();
      host_.invalidatePlatformPasskey = ^{
        if (weak)
          weak->Invalidate();
      };
    }
    return true;
  }

 private:
  void Release() {
    weak_.InvalidateWeakPtrs();
    host_.invalidatePlatformPasskey = nil;
    host_ = nil;
    Finish();
  }

  void Cancel() override {
    if (host_)
      Invalidate();
  }

  void Invalidate() {
    if (!web_contents())
      return;
    Finish();
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&PlatformPasskey::CancelRequest, weak_.GetWeakPtr()));
  }

  void CancelRequest() {
    if (cancel_)
      std::move(cancel_).Run();
  }

  const gfx::NativeWindow owner_;
  __weak AVPageNativeHost* host_ = nil;
  base::OnceClosure cancel_;
  base::WeakPtrFactory<PlatformPasskey> weak_{this};
};
}  // namespace

gfx::NativeWindow AvenWebAuthnWindow(content::WebContents* contents) {
  // Conditional discovery may restart while Apple's previous sheet still
  // has focus. Require a key window with no sheet only for actual UI.
  return gfx::NativeWindow(EligibleWebAuthnWindow(AvenPageForContents(contents),
                                                  /*presenting=*/false));
}

device::fido::icloud_keychain::RequestGuard AvenWatchPlatformPasskey(
    content::RenderFrameHost* initiator,
    gfx::NativeWindow owner,
    base::OnceClosure cancel) {
  return base::BindRepeating(
      &PlatformPasskey::Check,
      std::make_unique<PlatformPasskey>(initiator, owner, std::move(cancel)));
}

namespace {
// Chromium owns the request, its steps and the Views widget. AppKit only
// supplies the sheet parent that a native Aven window cannot supply via Views.
class WebAuthnSheet {
 public:
  WebAuthnSheet(content::WebContents* contents,
                NSWindow* dialog,
                base::OnceClosure cancel)
      : lifetime_(contents,
                  contents->GetPrimaryMainFrame()->GetWeakDocumentPtr()),
        dialog_(dialog),
        cancel_(std::move(cancel)) {
    owner_ = EligibleWebAuthnWindow(AvenPageForContents(contents));
    // AppKit presentation can spin a nested loop. Let the model finish
    // installing its controller and sizing the first step before presenting.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WebAuthnSheet::Present, weak_.GetWeakPtr()));
  }

  void Dismiss() {
    weak_.InvalidateWeakPtrs();
    NSWindow* dialog = lifetime_.sheet;
    lifetime_.Finish();
    if (dialog.sheetParent)
      [dialog.sheetParent endSheet:dialog returnCode:NSModalResponseCancel];
  }

 private:
  void Present() {
    AVPageImpl* page = lifetime_.active()
                           ? AvenPageForContents(lifetime_.web_contents())
                           : nil;
    NSWindow* window = owner_;
    NSWindow* dialog = dialog_;
    if (!window || !dialog || EligibleWebAuthnWindow(page) != window) {
      Cancel();
      return;
    }
    page->_nativeHost.webAuthnSheet = dialog;
    lifetime_.sheet = dialog;
    auto weak = weak_.GetWeakPtr();
    [window beginSheet:dialog
        completionHandler:^(NSModalResponse) {
          // An external dismissal follows Chromium's normal cancel path.
          // Never re-enter model observers during navigation or widget
          // teardown.
          if (weak) {
            base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
                FROM_HERE, base::BindOnce(&WebAuthnSheet::Cancel, weak));
          }
        }];
  }

  void Cancel() {
    if (cancel_)
      std::move(cancel_).Run();  // May destroy this object.
  }

  DocumentPromptLifetime lifetime_;
  __weak NSWindow* owner_;
  __weak NSWindow* dialog_;
  base::OnceClosure cancel_;
  base::WeakPtrFactory<WebAuthnSheet> weak_{this};
};
}  // namespace

base::ScopedClosureRunner AvenPresentWebAuthnSheet(
    content::WebContents* contents,
    gfx::NativeWindow dialog,
    base::OnceClosure cancel) {
  return base::ScopedClosureRunner(base::BindOnce(
      &WebAuthnSheet::Dismiss,
      std::make_unique<WebAuthnSheet>(contents, dialog.GetNativeNSWindow(),
                                      std::move(cancel))));
}

namespace {
class AvenSitePermissionPrompt : public permissions::PermissionPrompt {
 public:
  AvenSitePermissionPrompt(AVPageImpl* page, Delegate* delegate) : page_(page) {
    request_ = [[AVSitePermissionRequest alloc] init];
    const GURL origin = delegate->GetRequestingOrigin();
    const GURL embedding = delegate->GetEmbeddingOrigin();
    request_.origin = base::SysUTF8ToNSString(origin.GetWithEmptyPath().spec());
    if (origin != embedding) {
      request_.embeddingOrigin =
          base::SysUTF8ToNSString(embedding.GetWithEmptyPath().spec());
    }
    NSMutableArray<NSString*>* messages = [[NSMutableArray alloc] init];
    request_.allowsOnce = YES;
    for (const auto& request : delegate->Requests()) {
      [messages addObject:base::SysUTF16ToNSString(
                              request->GetMessageTextFragment())];
      auto type = permissions::RequestTypeToContentSettingsType(
          request->request_type());
      if (!type ||
          !permissions::PermissionUtil::DoesSupportTemporaryGrants(*type))
        request_.allowsOnce = NO;
    }
    const auto& first = delegate->Requests().front();
    request_.message = [messages componentsJoinedByString:@" and "];
    request_.allowTitle = base::SysUTF16ToNSString(
        first->GetAllowAlwaysText().value_or(u"Allow"));
    request_.blockTitle = base::SysUTF16ToNSString(
        first->GetBlockText().value_or(u"Don't Allow"));
    request_.quiet = delegate->ShouldCurrentRequestUseQuietUI() ||
                     !first->ShouldBubbleStartOpen();
    auto weak_delegate = delegate->GetWeakPtr();
    request_.shown = ^{
      if (weak_delegate) {
        weak_delegate->SetPromptShown();
        weak_delegate->SetDismissOnTabClose();
      }
    };
    const bool allows_once = request_.allowsOnce;
    request_.response = ^(AVPermissionDecision decision) {
      if (!weak_delegate)
        return;
      PromptOptions options = std::monostate{};
      if (weak_delegate->Requests().front()->GetContentSettingsType() ==
          ContentSettingsType::GEOLOCATION_WITH_OPTIONS) {
        options = GeolocationPromptOptions{
            weak_delegate->GetInitialGeolocationAccuracySelection()};
      }
      weak_delegate->SetDecisionTime();
      switch (decision) {
        case AVPermissionDecisionAllow:
          weak_delegate->Accept(options);
          break;
        case AVPermissionDecisionAllowOnce:
          if (allows_once)
            weak_delegate->AcceptThisTime(options);
          break;
        case AVPermissionDecisionBlock:
          weak_delegate->Deny(options);
          break;
        case AVPermissionDecisionDismiss:
          weak_delegate->Dismiss(options);
          break;
      }
    };
    page.permissionRequest = request_;
    NotifyPage();
  }

  ~AvenSitePermissionPrompt() override {
    request_.response = nil;
    request_.shown = nil;
    AVPageImpl* page = page_;
    if (page.permissionRequest == request_) {
      page.permissionRequest = nil;
      NotifyPage();
    }
  }

  bool UpdateAnchor() override { return true; }
  TabSwitchingBehavior GetTabSwitchingBehavior() override {
    return kDestroyPromptButKeepRequestPending;
  }
  permissions::PermissionPromptDisposition GetPromptDisposition()
      const override {
    return request_.quiet
               ? permissions::PermissionPromptDisposition::
                     LOCATION_BAR_LEFT_QUIET_CHIP
               : permissions::PermissionPromptDisposition::ANCHORED_BUBBLE;
  }
  bool IsAskPrompt() const override { return true; }
  std::optional<gfx::Rect> GetViewBoundsInScreen() const override {
    return std::nullopt;
  }
  std::vector<permissions::ElementAnchoredBubbleVariant> GetPromptVariants()
      const override {
    return {};
  }
  std::optional<permissions::feature_params::PermissionElementPromptPosition>
  GetPromptPosition() const override {
    return std::nullopt;
  }

 private:
  void NotifyPage() {
    __weak AVPageImpl* page = page_;
    dispatch_async(dispatch_get_main_queue(), ^{
      [page notifyChange];
    });
  }

  __weak AVPageImpl* page_;
  __strong AVSitePermissionRequest* request_;
};
}  // namespace

std::unique_ptr<permissions::PermissionPrompt> AvenCreatePermissionPrompt(
    content::WebContents* contents,
    permissions::PermissionPrompt::Delegate* delegate) {
  AVPageImpl* page = AvenPageForContents(contents);
  if (!page || page->_linkPreview || delegate->Requests().empty())
    return nullptr;
  return std::make_unique<AvenSitePermissionPrompt>(page, delegate);
}

bool AvenAllowsContextMenuCommand(content::WebContents* contents, int command) {
  if (!AvenOwnsWebContents(contents))
    return true;
  if (command >= IDC_CONTENT_CONTEXT_SEND_TAB_TO_SELF_DEVICE1 &&
      command <= IDC_CONTENT_CONTEXT_SEND_TAB_TO_SELF_SIGN_IN)
    return false;
  switch (command) {
    case IDC_SEND_TAB_TO_SELF:
    case IDC_CONTENT_CONTEXT_GLIC:
    case IDC_CONTENT_CONTEXT_GLIC_SMART_SUGGESTION:
    case IDC_CONTENT_CONTEXT_GLICSHAREIMAGE:
    case IDC_CONTENT_CONTEXT_RELOAD_GLIC:
    case IDC_CONTENT_CONTEXT_ARCHIVE_GLIC:
    case IDC_CONTENT_CONTEXT_SAVE_TO_MEMORY_BANKS:
    case IDC_CONTENT_CONTEXT_AUTOFILL_FALLBACK_AT_MEMORY:
    case IDC_CONTEXT_COMPOSE:
    case IDC_CONTENT_CONTEXT_SEARCHLENSFORIMAGE:
    case IDC_CONTENT_CONTEXT_SEARCHLENSFORVIDEOFRAME:
    case IDC_CONTENT_CONTEXT_LENS_REGION_SEARCH:
    case IDC_CONTENT_CONTEXT_LENS_OVERLAY:
    case IDC_CONTENT_CONTEXT_ACCESSIBILITY_LABELS:
    case IDC_CONTENT_CONTEXT_ACCESSIBILITY_LABELS_TOGGLE:
    case IDC_CONTENT_CONTEXT_ACCESSIBILITY_LABELS_TOGGLE_ONCE:
    case IDC_CONTENT_CONTEXT_LISTEN_TO_THIS_PAGE:
    case IDC_CONTENT_CONTEXT_TRANSLATE:
    case IDC_CONTENT_CONTEXT_PARTIAL_TRANSLATE:
    // These require an upstream BrowserWindow or a feature Aven does not own.
    case IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW:
    case IDC_CONTENT_CONTEXT_OPENLINKOFFTHERECORD:
    case IDC_CONTENT_CONTEXT_OPENLINK_ISOLATED:
    case IDC_CONTENT_CONTEXT_OPENLINKINPROFILE:
    case IDC_CONTENT_CONTEXT_OPENLINKBOOKMARKAPP:
    case IDC_CONTENT_CONTEXT_OPENLINKSPLITVIEW:
    case IDC_CONTENT_CONTEXT_ADD_LINK_TO_READING_LIST:
    case IDC_CONTENT_CONTEXT_OPEN_IN_READING_MODE:
    case IDC_CONTENT_CONTEXT_GENERATE_QR_CODE:
      return false;
    default:
      return true;
  }
}

bool AvenRequestApplicationTermination() {
  if (!request_quit_ui)
    return false;
  // The quit sheet belongs to a browser window. Restore it before Swift
  // chooses a parent, including when the key page is private or a Glance.
  AVEngineImpl* engine = active_engine;
  if (engine) {
    for (AVPageImpl* page in engine->_pages.allValues)
      [page exitContentFullscreen:nil];
    AVEngineImpl* privateEngine = engine->_privateSession;
    if (privateEngine) {
      for (AVPageImpl* page in privateEngine->_pages.allValues)
        [page exitContentFullscreen:nil];
    }
  }
  request_quit_ui(^(BOOL allowed) {
    if (!allowed)
      return;
    [AppController.sharedController tryToTerminateApplication];
    if (browser_shutdown::IsTryingToQuit()) {
      if (shutdown_ui)
        shutdown_ui();
      [active_engine shutdown];
    }
  });
  return true;
}

bool AvenHandleApplicationReopen() {
  // Native startup presents the workspace without Chromium's profile chooser.
  if (!reopen_ui)
    return native_ui_enabled;
  reopen_ui();
  return true;
}

bool AvenHandleOpenURLs(NSArray<NSURL*>* urls) {
  for (NSURL* url in urls) {
    if (![@[ @"http", @"https", @"file" ]
            containsObject:url.scheme.lowercaseString])
      continue;
    if (open_url_ui)
      open_url_ui(url, NSEvent.modifierFlags);
    else {
      if (!pending_urls)
        pending_urls = [NSMutableArray array];
      if (pending_urls.count < 100)
        [pending_urls addObject:@{
          @"url" : url,
          @"flags" : @(NSEvent.modifierFlags)
        }];
    }
  }
  return true;
}

std::unique_ptr<blink::URLLoaderThrottle>
AvenLinkRequest(content::WebContents* contents, int64_t id, const GURL& url) {
  AVPageImpl* page = AvenPageForContents(contents);
  if (!page || page->_accessLocked || page->_linkPreview || page->_closing)
    return nullptr;
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  return page->_navigationPrivacy.CreateThrottle(
      id, url, lorica::privacy::Upgrade(profile, url));
}

namespace {
class AvenLinkThrottle : public content::NavigationThrottle {
 public:
  explicit AvenLinkThrottle(content::NavigationThrottleRegistry& registry)
      : content::NavigationThrottle(registry) {}
  const char* GetNameForLogging() override { return "AvenLinkThrottle"; }
  ThrottleCheckResult WillRedirectRequest() override {
    if (BlockRestrictedURL())
      return CANCEL;
    AVPageImpl* page = PageForHTTPNavigation();
    if (page && RouteWebsiteProfile(page))
      return CANCEL_AND_IGNORE;
    return ReserveSite(page);
  }
  ThrottleCheckResult WillStartRequest() override {
    if (BlockRestrictedURL())
      return CANCEL;
    AVPageImpl* page = PageForHTTPNavigation();
    if (!page)
      return PROCEED;
    auto* handle = navigation_handle();
    if (!page->_linkPreview && handle->IsRendererInitiated() &&
        handle->HasUserGesture() && !handle->WasStartedFromContextMenu() &&
        handle->GetRequestMethod() == "GET" &&
        ui::PageTransitionCoreTypeIs(handle->GetPageTransition(),
                                     ui::PAGE_TRANSITION_LINK)) {
      NSUInteger flags =
          base::TimeTicks::Now() - page->_lastClickTime < base::Seconds(1)
              ? page->_lastClickModifiers
              : 0;
      if ([active_engine.eventSink
                 openLink:[NSURL URLWithString:base::SysUTF8ToNSString(
                                                   handle->GetURL().spec())]
                   opener:page.identifier
                modifiers:flags
              screenPoint:page->_lastClick])
        return CANCEL_AND_IGNORE;
    }
    if (RouteWebsiteProfile(page))
      return CANCEL_AND_IGNORE;
    id<AVEngineEvents> sink = page->_engine.eventSink;
    if (!page->_linkPreview && !page->_accessLocked && !page->_closing &&
        !handle->GetWebContents()->GetBrowserContext()->IsOffTheRecord() &&
        [sink respondsToSelector:@selector(canRepairNavigation:)] &&
        [sink canRepairNavigation:page]) {
      page->_navigationPrivacy.Prepare(*handle, AvenProtectNavigation);
    }
    return ReserveSite(page);
  }
  ThrottleCheckResult WillCommitWithoutUrlLoader() override {
    return BlockRestrictedURL() ? CANCEL : PROCEED;
  }

 private:
  // A rapid reopen must not see the old session or race a pending deletion.
  ThrottleCheckResult ReserveSite(AVPageImpl* page) {
    if (!page)
      return PROCEED;
    auto* profile = Profile::FromBrowserContext(
        navigation_handle()->GetWebContents()->GetBrowserContext());
    const auto& url = navigation_handle()->GetURL();
    if (lorica::privacy::Wait(
            profile, url,
            base::BindOnce(&AvenLinkThrottle::Continue, weak_.GetWeakPtr()))) {
      reservation_.RunAndReset();
      return DEFER;
    }
    reservation_ = lorica::privacy::Enter(profile, url);
    return PROCEED;
  }

  void Continue() {
    if (ReserveSite(PageForHTTPNavigation()).action() == PROCEED)
      Resume();
  }

  base::ScopedClosureRunner reservation_;
  base::WeakPtrFactory<AvenLinkThrottle> weak_{this};

  AVPageImpl* PageForHTTPNavigation() {
    auto* handle = navigation_handle();
    if (!handle->IsInPrimaryMainFrame() ||
        !handle->GetURL().SchemeIsHTTPOrHTTPS())
      return nil;
    return AvenPageForContents(handle->GetWebContents());
  }

  bool RouteWebsiteProfile(AVPageImpl* page) {
    auto* handle = navigation_handle();
    // Swift reopens the URL with an opaque web initiator in the new context.
    return [page->_engine.eventSink
        routeWebsiteNavigation:[NSURL
                                   URLWithString:base::SysUTF8ToNSString(
                                                     handle->GetURL().spec())]
                          page:page.identifier
                       profile:page->_profileID
                     canReopen:handle->GetRequestMethod() == "GET"];
  }

  bool BlockRestrictedURL() {
    auto* handle = navigation_handle();
    if (handle->IsInPrimaryMainFrame() &&
        !AvenPDFDownloadName(handle->GetWebContents()).empty()) {
      return handle->IsRendererInitiated() || !handle->GetURL().SchemeIsBlob();
    }
    if (IsChromiumProfileURL(handle->GetURL()))
      return true;
    if (!handle->IsInPrimaryMainFrame())
      return false;
    auto* contents = handle->GetWebContents();
    return (IsPrivateInternalURL(handle->GetURL()) &&
            contents->GetBrowserContext()->IsOffTheRecord() &&
            AvenOwnsWebContents(contents)) ||
           (!handle->GetURL().SchemeIsHTTPOrHTTPS() &&
            AvenIsLinkPreview(contents));
  }
};
}  // namespace
void AvenAddNavigationThrottle(content::NavigationThrottleRegistry& registry) {
  if (active_engine)
    registry.AddThrottle(std::make_unique<AvenLinkThrottle>(registry));
}
