#import "aven_embedder/aven_extensions.h"
#include "aven_embedder/aven_engine.h"
#include "aven_embedder/extension_panel_url.h"
#include "aven_embedder/aven_network_browser.h"

#include <algorithm>
#include <map>
#include <memory>
#include "base/functional/bind.h"
#include "base/files/file_util.h"
#include "base/json/json_reader.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "base/task/thread_pool.h"
#include "base/scoped_observation.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/extensions/api/side_panel/side_panel_service.h"
#include "chrome/browser/extensions/api/web_navigation/web_navigation_tab_observer.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "chrome/browser/extensions/extension_action_dispatcher.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_view.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/extensions/tab_helper.h"
#include "chrome/browser/extensions/webstore_install_with_prompt.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_icon_factory.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/api/storage/storage_frontend.h"
#include "extensions/browser/api/storage/storage_area_namespace.h"
#include "extensions/browser/extension_util.h"
#include "extensions/browser/view_type_utils.h"
#include "extensions/common/constants.h"
#include "extensions/common/extension.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/common/mojom/manifest.mojom.h"
#include "components/crx_file/id_util.h"
#include "third_party/leveldatabase/src/include/leveldb/db.h"
#include "extensions/common/manifest.h"
#include "extensions/common/mojom/api_permission_id.mojom.h"
#include "extensions/common/permissions/permissions_data.h"
#include "extensions/common/manifest_handlers/incognito_info.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/image/image.h"

@class AVExtensionPopupImpl;

namespace {

class PopupView;

const char kPopupSourceKey = 0;

class PopupSource : public base::SupportsUserData::Data {
 public:
  explicit PopupSource(content::WebContents* contents)
      : contents(contents->GetWeakPtr()) {}
  base::WeakPtr<content::WebContents> contents;
};

bool CanRunAction(const extensions::Extension& extension,
                  content::BrowserContext* context) {
  return extension.is_extension() &&
         !extensions::Manifest::IsComponentLocation(extension.location()) &&
         (!context->IsOffTheRecord() ||
          extensions::util::IsIncognitoEnabled(extension.id(), context));
}

class PopupDelegate : public extensions::ExtensionViewHost::Delegate {
 public:
  PopupDelegate(content::WebContents* source, Profile* host_profile) {
    // A spanning private extension may use its original profile. Never pass
    // that renderer's navigation parameters into another browser context.
    if (source->GetBrowserContext() == host_profile) {
      source_ = source->GetWeakPtr();
    }
  }
  content::WebContents* OpenURL(
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override {
    if (!source_ || !source_->GetDelegate() ||
        !params.url.SchemeIsHTTPOrHTTPS())
      return nullptr;
    return source_->GetDelegate()->OpenURLFromTab(source_.get(), params,
                                                  std::move(callback));
  }
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent&) override {
    return content::KeyboardEventProcessingResult::NOT_HANDLED;
  }
  std::unique_ptr<content::EyeDropper> OpenEyeDropper(
      content::RenderFrameHost*,
      content::EyeDropperListener*) override {
    return nullptr;
  }
  extensions::WindowController* GetExtensionWindowController() override {
    return nullptr;
  }

 private:
  base::WeakPtr<content::WebContents> source_;
};

}  // namespace

bool AvenGetExtensionPopupSource(content::WebContents* popup,
                                 content::WebContents** source) {
  auto* data =
      popup ? static_cast<PopupSource*>(popup->GetUserData(&kPopupSourceKey))
            : nullptr;
  *source = data ? data->contents.get() : nullptr;
  return data != nullptr;
}

@interface AVExtensionPopupImpl : NSObject <AVExtensionPopup> {
 @public
  std::unique_ptr<extensions::ExtensionViewHost> _host;
  std::unique_ptr<PopupView> _view;
  NSView* _container;
  NSSize _preferredSize;
  BOOL _closed;
  BOOL _started;
  BOOL _sidePanel;
  void (^_panelEvent)(BOOL);
  BOOL _closingPanel;
}
- (instancetype)initWithExtension:(const extensions::Extension*)extension
                           source:(content::WebContents*)source
                              URL:(const GURL&)url
                        sidePanel:(BOOL)sidePanel;
- (void)resize:(NSSize)size;
@end

namespace {

struct ExtensionSettingsSnapshot {
  base::DictValue local;
  base::DictValue sync;
  bool valid = true;
};

class MigrationInstaller : public extensions::WebstoreInstallWithPrompt {
 public:
  MigrationInstaller(const std::string& id, Profile* profile, Callback callback)
      : WebstoreInstallWithPrompt(id,
                                  profile,
                                  gfx::NativeWindow([NSApp keyWindow]),
                                  std::move(callback)) {
    set_show_post_install_ui(false);
  }

 private:
  ~MigrationInstaller() override = default;
};

bool ReadExtensionSettings(const base::FilePath& path,
                           base::DictValue& values) {
  if (path.empty())
    return true;
  base::FilePath canonical;
  if (!base::NormalizeFilePath(path, &canonical) || canonical != path ||
      !path.DirName().BaseName().value().starts_with(
          "aven-extension-import.") ||
      (path.BaseName().value() != "local" && path.BaseName().value() != "sync"))
    return false;
  leveldb::Options options;
  options.create_if_missing = false;
  options.paranoid_checks = true;
  leveldb::DB* raw = nullptr;
  // This is an isolated, disposable snapshot; never open or repair a source DB.
  if (!leveldb::DB::Open(options, path.value(), &raw).ok())
    return false;
  std::unique_ptr<leveldb::DB> database(raw);
  leveldb::ReadOptions read;
  read.verify_checksums = true;
  std::unique_ptr<leveldb::Iterator> iterator(database->NewIterator(read));
  size_t bytes = 0;
  for (iterator->SeekToFirst(); iterator->Valid(); iterator->Next()) {
    bytes += iterator->key().size() + iterator->value().size();
    if (values.size() >= 10000 || bytes > 64 * 1024 * 1024 ||
        iterator->key().size() > 8192)
      return false;
    auto value = base::JSONReader::Read(iterator->value().ToString(),
                                        base::JSON_PARSE_CHROMIUM_EXTENSIONS);
    if (!value)
      return false;
    values.Set(iterator->key().ToString(), std::move(*value));
  }
  return iterator->status().ok();
}

class ExtensionMigration
    : public std::enable_shared_from_this<ExtensionMigration> {
 public:
  ExtensionMigration(Profile* profile,
                     std::string id,
                     bool disabled,
                     void (^completion)(NSInteger, NSString*))
      : profile_(profile),
        keep_alive_(ScopedProfileKeepAlive::TryAcquire(
            profile,
            ProfileKeepAliveOrigin::kExtensionUpdater)),
        id_(std::move(id)),
        disabled_(disabled),
        completion_([completion copy]) {}

  void Prepare(ExtensionSettingsSnapshot snapshot) {
    if (!keep_alive_) {
      completion_(0, @"The destination profile is closing.");
      return;
    }
    if (!snapshot.valid) {
      completion_(0, @"Extension settings couldn’t be read. Quit the source "
                     @"browser and retry, or import without settings.");
      return;
    }
    if (extensions::ExtensionRegistry::Get(profile_)->GetInstalledExtension(
            id_)) {
      completion_(
          0,
          @"This extension is already installed. Its existing data was kept.");
      return;
    }
    auto manifest =
        base::DictValue()
            .Set("name", "Aven settings migration")
            .Set("version", "1")
            .Set("manifest_version", 3)
            .Set("permissions", base::ListValue().Append("storage").Append(
                                    "unlimitedStorage"));
    std::u16string error;
    // Metadata only: this object is never registered, installed or executed.
    identity_ = extensions::Extension::Create(
        base::FilePath(), extensions::mojom::ManifestLocation::kInternal,
        manifest, 0, id_, &error);
    if (!identity_) {
      completion_(0, @"Could not prepare extension settings.");
      return;
    }
    count_ = snapshot.local.size() + snapshot.sync.size();
    snapshot_ = std::move(snapshot);
    Write(false);
  }

 private:
  void Write(bool sync) {
    auto& values = sync ? snapshot_.sync : snapshot_.local;
    if (values.empty()) {
      sync ? Install() : Write(true);
      return;
    }
    seeded_ = true;
    extensions::StorageFrontend::Get(profile_)->Set(
        identity_,
        sync ? extensions::StorageAreaNamespace::kSync
             : extensions::StorageAreaNamespace::kLocal,
        std::move(values),
        base::BindOnce(
            [](std::shared_ptr<ExtensionMigration> self, bool sync,
               extensions::StorageFrontend::ResultStatus status) {
              if (!status.success) {
                self->Fail(@"Extension settings couldn’t be restored. Retry "
                           @"without settings.");
              } else if (sync) {
                self->Install();
              } else {
                self->Write(true);
              }
            },
            shared_from_this(), sync));
  }

  void Install() {
    // Seed before first execution so onInstalled cannot race the settings
    // import.
    auto installer = base::MakeRefCounted<MigrationInstaller>(
        id_, profile_,
        base::BindOnce(
            [](std::shared_ptr<ExtensionMigration> self, bool success,
               const std::string&, extensions::webstore_install::Result) {
              if (!success) {
                self->Fail(
                    @"The Chrome Web Store installation was cancelled or "
                    @"couldn’t finish. Check your connection and the "
                    @"extension’s availability, then retry.");
                return;
              }
              if (self->disabled_) {
                extensions::ExtensionRegistrar::Get(self->profile_)
                    ->DisableExtension(
                        self->id_,
                        {extensions::disable_reason::DISABLE_USER_ACTION});
              }
              self->completion_(self->count_, nil);
            },
            shared_from_this()));
    installer->BeginInstall();
  }

  void Fail(NSString* error) {
    if (seeded_ &&
        !extensions::ExtensionRegistry::Get(profile_)->GetInstalledExtension(
            id_)) {
      extensions::StorageFrontend::Get(profile_)->DeleteStorageSoon(
          id_,
          base::BindOnce([](std::shared_ptr<ExtensionMigration> self,
                            NSString* error) { self->completion_(0, error); },
                         shared_from_this(), error));
    } else {
      completion_(0, error);
    }
  }

  raw_ptr<Profile> profile_;
  std::unique_ptr<ScopedProfileKeepAlive> keep_alive_;
  const std::string id_;
  const bool disabled_;
  void (^completion_)(NSInteger, NSString*);
  scoped_refptr<extensions::Extension> identity_;
  ExtensionSettingsSnapshot snapshot_;
  NSInteger count_ = 0;
  bool seeded_ = false;
};

}  // namespace

void AVImportExtension(Profile* profile,
                       NSString* identifier,
                       NSURL* local,
                       NSURL* sync,
                       bool disabled,
                       void (^completion)(NSInteger, NSString*)) {
  const std::string id = base::SysNSStringToUTF8(identifier);
  if (!profile || profile->IsOffTheRecord() ||
      !crx_file::id_util::IdIsValid(id) || (local && !local.isFileURL) ||
      (sync && !sync.isFileURL)) {
    completion(0, @"Invalid extension migration request.");
    return;
  }
  const base::FilePath local_path(local ? base::SysNSStringToUTF8(local.path)
                                        : "");
  const base::FilePath sync_path(sync ? base::SysNSStringToUTF8(sync.path)
                                      : "");
  auto migration =
      std::make_shared<ExtensionMigration>(profile, id, disabled, completion);
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(
          [](base::FilePath local, base::FilePath sync) {
            ExtensionSettingsSnapshot result;
            result.valid = ReadExtensionSettings(local, result.local) &&
                           ReadExtensionSettings(sync, result.sync);
            return result;
          },
          local_path, sync_path),
      base::BindOnce(&ExtensionMigration::Prepare, migration));
}

namespace {

// Chromium's default ExtensionHost routes new windows via Chrome's browser
// list. Only the owning Aven page may adopt a child of a docked panel.
class PanelHost final : public extensions::ExtensionViewHost {
 public:
  using ExtensionViewHost::ExtensionViewHost;

  content::WebContents* AddNewContents(
      content::WebContents* sender,
      std::unique_ptr<content::WebContents> child,
      const GURL& url,
      WindowOpenDisposition disposition,
      const blink::mojom::WindowFeatures& features,
      bool user_gesture,
      bool* blocked) override {
    content::WebContents* source = nullptr;
    if (!user_gesture || !child || sender != host_contents() ||
        !url.SchemeIsHTTPOrHTTPS() ||
        !AvenGetExtensionPopupSource(sender, &source) || !source ||
        !source->GetDelegate() ||
        source->GetBrowserContext() != sender->GetBrowserContext() ||
        source->GetBrowserContext() != child->GetBrowserContext() ||
        (disposition != WindowOpenDisposition::kNewForegroundTab &&
         disposition != WindowOpenDisposition::kNewBackgroundTab &&
         disposition != WindowOpenDisposition::kNewWindow &&
         disposition != WindowOpenDisposition::kNewPopup)) {
      if (blocked) {
        *blocked = true;
      }
      return nullptr;
    }
    return source->GetDelegate()->AddNewContents(source, std::move(child), url,
                                                 disposition, features,
                                                 user_gesture, blocked);
  }
};

class PopupView : public extensions::ExtensionView,
                  public content::WebContentsObserver {
 public:
  PopupView(AVExtensionPopupImpl* owner, content::WebContents* contents)
      : content::WebContentsObserver(contents), owner_(owner) {}
  gfx::NativeView GetNativeView() override {
    AVExtensionPopupImpl* owner = owner_;
    return owner ? gfx::NativeView(owner->_container) : gfx::NativeView();
  }
  void ResizeDueToAutoResize(content::WebContents*,
                             const gfx::Size& size) override {
    if (!owner_.sidePanel) {
      [owner_ resize:NSMakeSize(size.width(), size.height())];
    }
  }
  void RenderFrameCreated(content::RenderFrameHost* frame) override {
    AVExtensionPopupImpl* owner = owner_;
    if (owner && !owner.sidePanel && owner->_host &&
        frame->IsRenderFrameLive() &&
        frame == web_contents()->GetPrimaryMainFrame()) {
      if (auto* view = frame->GetView())
        view->EnableAutoResize(gfx::Size(80, 40), gfx::Size(800, 600));
    }
  }
  void RenderFrameHostChanged(content::RenderFrameHost* old_frame,
                              content::RenderFrameHost* new_frame) override {
    // The first navigation can replace the initial frame before loading ends.
    if (old_frame)
      RenderFrameCreated(new_frame);
  }
  bool HandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent& event) override {
    NSEvent* native = event.os_event.Get();
    return native.type == NSEventTypeKeyDown &&
           [NSApp.mainMenu performKeyEquivalent:native];
  }
  void OnLoaded() override {
    AVExtensionPopupImpl* owner = owner_;
    if (owner && !owner.sidePanel && owner->_host) {
      if (auto* view = owner->_host->host_contents()->GetRenderWidgetHostView())
        view->EnableAutoResize(gfx::Size(80, 40), gfx::Size(800, 600));
    }
  }

 private:
  __weak AVExtensionPopupImpl* owner_;
};

class ExtensionObserver
    : public extensions::ExtensionRegistryObserver,
      public extensions::SidePanelService::Observer,
      public extensions::ExtensionActionDispatcher::Observer,
      public extensions::ExtensionActionIconFactory::Observer {
 public:
  ExtensionObserver(content::WebContents* contents, void (^changed)(void))
      : contents_(contents->GetWeakPtr()), changed_([changed copy]) {
    registry_.Observe(
        extensions::ExtensionRegistry::Get(contents->GetBrowserContext()));
    dispatcher_.Observe(extensions::ExtensionActionDispatcher::Get(
        contents->GetBrowserContext()));
  }
  ~ExtensionObserver() override { ClosePanel(); }

  AVExtensionPopupImpl* CurrentPanel(int window) {
    AVExtensionPopupImpl* panel = panel_;
    return panel && !panel.closed && !panel->_closingPanel && window == window_
               ? panel
               : nil;
  }

  const extensions::ExtensionId& panel_id() const { return panel_id_; }
  const aven::PanelResource& resource() const { return resource_; }

  void SetWindowOnly(bool window_only) { window_only_ = window_only; }

  void WatchPanel(AVExtensionPopupImpl* panel,
                  extensions::SidePanelService* service,
                  const extensions::ExtensionId& id,
                  const aven::PanelResource& resource,
                  int window,
                  bool window_only) {
    ClosePanel();
    panel_ = panel;
    panel_id_ = id;
    resource_ = resource;
    window_ = window;
    window_only_ = window_only;
    panels_.Observe(service);
    if (window > 0 && contents_ &&
        !contents_->GetBrowserContext()->IsOffTheRecord()) {
      auto weak = weak_factory_.GetWeakPtr();
      panel->_panelEvent = ^(BOOL open) {
        if (weak)
          weak->Dispatch(open);
      };
    }
  }

  void Dispatch(bool open) {
    if (!panels_.IsObserving())
      return;
    auto* service = panels_.GetSource();
    if (open)
      service->DispatchOnOpenedEvent(panel_id_, window_, resource_.tab,
                                     resource_.path);
    else
      service->DispatchOnClosedEvent(panel_id_, window_, resource_.tab,
                                     resource_.path);
  }

  void ClosePanel() {
    AVExtensionPopupImpl* panel = panel_;
    panel_ = nil;
    [panel close];
    weak_factory_.InvalidateWeakPtrs();
    panels_.Reset();
    panel_id_.clear();
    resource_ = {};
  }

  void OnPanelOptionsChanged(
      const extensions::ExtensionId& id,
      const extensions::api::side_panel::PanelOptions&) override {
    if (id != panel_id_) {
      return;
    }
    auto* context = contents_ ? contents_->GetBrowserContext() : nullptr;
    const auto* extension =
        context ? registry_.GetSource()->enabled_extensions().GetByID(id)
                : nullptr;
    if (!panel_ || !extension || !CanRunAction(*extension, context) ||
        aven::ResolvePanel(
            panels_.GetSource(), *extension,
            sessions::SessionTabHelper::IdForTab(contents_.get()).id(),
            window_only_) != resource_) {
      ClosePanel();
    }
  }

  void OnSidePanelServiceShutdown() override {
    panels_.Reset();
    ClosePanel();
  }

  NSArray<NSDictionary<NSString*, id>*>* Snapshot() {
    if (!contents_ || !registry_.IsObserving())
      return @[];
    auto* context = contents_->GetBrowserContext();
    const int tab = sessions::SessionTabHelper::IdForTab(contents_.get()).id();
    NSMutableArray* result = [NSMutableArray array];
    for (const auto& extension :
         extensions::ExtensionRegistry::Get(context)->enabled_extensions()) {
      if (!CanRunAction(*extension, context))
        continue;
      auto* action =
          extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
              *extension);
      if (!action)
        continue;
      auto& icon = icons_[extension->id()];
      if (!icon)
        icon = std::make_unique<extensions::ExtensionActionIconFactory>(
            extension.get(), action, this);
      const auto image = icon->GetIcon(tab);
      NSString* title = base::SysUTF8ToNSString(action->GetTitle(tab));
      NSMutableDictionary* item = [@{
        @"id" : base::SysUTF8ToNSString(extension->id()),
        @"name" : base::SysUTF8ToNSString(extension->name()),
        @"title" : title.length ? title
                                : base::SysUTF8ToNSString(extension->name()),
        @"badge" : base::SysUTF8ToNSString(action->GetDisplayBadgeText(tab)),
        @"enabled" : @(action->GetIsVisible(tab))
      } mutableCopy];
      if (!image.IsEmpty()) {
        // Regenerate AppKit pixels after the lazy Skia icon finishes loading.
        item[@"icon"] = gfx::Image(image.AsImageSkia()).AsNSImage();
      }
      [result addObject:item];
    }
    [result sortUsingComparator:^NSComparisonResult(NSDictionary* a,
                                                    NSDictionary* b) {
      return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return result;
  }
  void OnIconUpdated() override { changed_(); }
  void OnExtensionActionUpdated(extensions::ExtensionAction*,
                                content::WebContents* contents,
                                content::BrowserContext* context) override {
    if (contents_ && context == contents_->GetBrowserContext() &&
        (!contents || contents == contents_.get()))
      changed_();
  }
  void OnExtensionLoaded(content::BrowserContext*,
                         const extensions::Extension*) override {
    changed_();
  }
  void OnExtensionUnloaded(content::BrowserContext*,
                           const extensions::Extension* extension,
                           extensions::UnloadedExtensionReason) override {
    if (extension->id() == panel_id_) {
      ClosePanel();
    }
    icons_.erase(extension->id());
    changed_();
  }
  void OnShutdown(extensions::ExtensionRegistry*) override {
    ClosePanel();
    icons_.clear();
    registry_.Reset();
    changed_();
  }
  void OnShuttingDown() override { dispatcher_.Reset(); }

 private:
  base::WeakPtr<content::WebContents> contents_;
  void (^changed_)(void);
  __weak AVExtensionPopupImpl* panel_;
  extensions::ExtensionId panel_id_;
  aven::PanelResource resource_;
  int window_ = -1;
  bool window_only_ = false;
  base::ScopedObservation<extensions::SidePanelService,
                          extensions::SidePanelService::Observer>
      panels_{this};
  std::map<std::string, std::unique_ptr<extensions::ExtensionActionIconFactory>>
      icons_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};
  base::ScopedObservation<extensions::ExtensionActionDispatcher,
                          extensions::ExtensionActionDispatcher::Observer>
      dispatcher_{this};
  base::WeakPtrFactory<ExtensionObserver> weak_factory_{this};
};

}  // namespace

@implementation AVExtensionPopupImpl
@synthesize stateChanged = _stateChanged;
@synthesize sidePanel = _sidePanel;
- (instancetype)initWithExtension:(const extensions::Extension*)extension
                           source:(content::WebContents*)source
                              URL:(const GURL&)url
                        sidePanel:(BOOL)sidePanel {
  if ((self = [super init])) {
    _sidePanel = sidePanel;
    _preferredSize = NSMakeSize(360, 400);
    _container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 400)];
    Profile* profile = Profile::FromBrowserContext(source->GetBrowserContext());
    if (profile->IsOffTheRecord() &&
        !extensions::IncognitoInfo::IsSplitMode(extension)) {
      profile = profile->GetOriginalProfile();
    }
    auto delegate = std::make_unique<PopupDelegate>(source, profile);
    if (sidePanel) {
      _host = std::make_unique<PanelHost>(
          extension, profile, url,
          extensions::mojom::ViewType::kExtensionSidePanel,
          std::move(delegate));
    } else {
      _host = std::make_unique<extensions::ExtensionViewHost>(
          extension, profile, url, extensions::mojom::ViewType::kExtensionPopup,
          std::move(delegate));
    }
    _view = std::make_unique<PopupView>(self, _host->host_contents());
    _host->host_contents()->SetUserData(&kPopupSourceKey,
                                        std::make_unique<PopupSource>(source));
    AvenInheritNetworkSpace(_host->host_contents(), source);
    _host->set_view(_view.get());
    __weak AVExtensionPopupImpl* weak_self = self;
    _host->SetCloseHandler(base::BindOnce(^(extensions::ExtensionHost*) {
      [weak_self close];
    }));
    NSView* native = _host->host_contents()->GetNativeView().GetNativeNSView();
    native.frame = _container.bounds;
    native.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_container addSubview:native];
  }
  return self;
}
- (void)dealloc {
  [self close];
}
- (NSView*)nativeView {
  return _container;
}
- (NSSize)preferredSize {
  return _preferredSize;
}
- (NSString*)title {
  return _host ? base::SysUTF16ToNSString(_host->host_contents()->GetTitle())
               : @"";
}
- (BOOL)closed {
  return _closed;
}
- (void)resize:(NSSize)size {
  if (_closed)
    return;
  _preferredSize = NSMakeSize(std::clamp(size.width, 80.0, 800.0),
                              std::clamp(size.height, 40.0, 600.0));
  if (_stateChanged)
    _stateChanged();
}
- (void)setVisible:(BOOL)visible {
  if (_closed || !_host || (visible && _closingPanel))
    return;
  if (visible) {
    _host->host_contents()->WasShown();
    if (!_started) {
      _started = YES;
      _host->CreateRendererSoon();
      if (_panelEvent)
        _panelEvent(YES);
    }
    _host->host_contents()->Focus();
  } else {
    _host->host_contents()->WasHidden();
  }
}
- (void)close {
  if (_closed)
    return;
  _closed = YES;
  if (_panelEvent && _started)
    _panelEvent(NO);
  _panelEvent = nil;
  if (_host) {
    _host->host_contents()->WasHidden();
    [_host->host_contents()->GetNativeView().GetNativeNSView()
        removeFromSuperview];
    _host.reset();
  }
  _view.reset();
  if (_stateChanged)
    _stateChanged();
}
@end

@implementation AVExtensions {
  base::WeakPtr<content::WebContents> _contents;
  std::unique_ptr<ExtensionObserver> _observer;
  __weak AVExtensionPopupImpl* _popup;
}
- (instancetype)initWithContents:(content::WebContents*)contents
                         changed:(void (^)(void))changed {
  if ((self = [super init])) {
    _contents = contents->GetWeakPtr();
    if (extensions::GetViewType(contents) ==
        extensions::mojom::ViewType::kInvalid)
      extensions::SetViewType(contents,
                              extensions::mojom::ViewType::kTabContents);
    extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(
        contents);
    extensions::WebNavigationTabObserver::CreateForWebContents(contents);
    extensions::TabHelper::CreateForWebContents(contents);
    _observer = std::make_unique<ExtensionObserver>(contents, changed);
  }
  return self;
}
- (void)dealloc {
  [_popup close];
  _observer.reset();
}
- (NSArray<NSDictionary<NSString*, id>*>*)actions {
  return _observer->Snapshot();
}
- (BOOL)routePanel:(NSString*)identifier
              page:(id<AVPage>)page
            events:(id<AVEngineEvents>)events
            window:(int)window
        windowOnly:(BOOL)windowOnly
              open:(BOOL)open {
  if (!_contents)
    return NO;
  auto* context = _contents->GetBrowserContext();
  const auto id = base::SysNSStringToUTF8(identifier);
  const auto* extension =
      extensions::ExtensionRegistry::Get(context)->enabled_extensions().GetByID(
          id);
  if (!extension || !CanRunAction(*extension, context))
    return NO;
  NSString* name = base::SysUTF8ToNSString(extension->name());
  AVExtensionPopupImpl* panel = _observer->CurrentPanel(window);
  if (panel && !_observer->resource().AllowsRequest(open, windowOnly))
    return NO;
  if (!open) {
    if (!panel || _observer->panel_id() != id)
      return NO;
    panel->_closingPanel = YES;
    if (![events routeExtensionPanel:panel
                          identifier:identifier
                                name:name
                                page:page
                                open:NO]) {
      panel->_closingPanel = NO;
      return NO;
    }
    return YES;
  }

  auto* service = extensions::SidePanelService::Get(context);
  const int tab = sessions::SessionTabHelper::IdForTab(_contents.get()).id();
  auto resource = aven::ResolvePanel(service, *extension, tab, windowOnly);
  if (!resource.url.is_valid())
    return NO;
  if (panel && _observer->panel_id() == id &&
      _observer->resource() == resource) {
    if (![events routeExtensionPanel:panel
                          identifier:identifier
                                name:name
                                page:page
                                open:YES])
      return NO;
    // A tab fallback and a window request can use the same renderer.
    // Revalidate future option changes against the latest request.
    _observer->SetWindowOnly(windowOnly);
    return YES;
  }

  panel = [[AVExtensionPopupImpl alloc] initWithExtension:extension
                                                   source:_contents.get()
                                                      URL:resource.url
                                                sidePanel:YES];
  if (![events routeExtensionPanel:panel
                        identifier:identifier
                              name:name
                              page:page
                              open:YES]) {
    [panel close];
    return NO;
  }
  _observer->WatchPanel(panel, service, id, resource, window, windowOnly);
  return YES;
}
- (void)performAction:(NSString*)identifier
           completion:(void (^)(id<AVExtensionPopup>, NSString*))completion {
  if (!_contents) {
    completion(nil, @"The page is closed.");
    return;
  }
  auto* context = _contents->GetBrowserContext();
  const auto* extension =
      extensions::ExtensionRegistry::Get(context)->enabled_extensions().GetByID(
          base::SysNSStringToUTF8(identifier));
  if (!extension || !CanRunAction(*extension, context)) {
    completion(nil, @"This extension is unavailable on this page.");
    return;
  }
  auto* action =
      extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
          *extension);
  const int tab = sessions::SessionTabHelper::IdForTab(_contents.get()).id();
  if (!action || !action->GetIsVisible(tab)) {
    completion(nil, @"This extension is unavailable on this page.");
    return;
  }
  [_popup close];
  auto result =
      extensions::ExtensionActionRunner::GetForWebContents(_contents.get())
          ->RunAction(extension, true);
  if (result == extensions::ExtensionAction::ShowAction::kToggleSidePanel) {
    auto* service = extensions::SidePanelService::Get(context);
    auto resource = aven::ResolvePanel(service, *extension, tab, false);
    if (!resource.url.is_valid()) {
      completion(nil, @"This extension panel is unavailable on this tab.");
      return;
    }
    AVExtensionPopupImpl* panel =
        [[AVExtensionPopupImpl alloc] initWithExtension:extension
                                                 source:_contents.get()
                                                    URL:resource.url
                                              sidePanel:YES];
    int window = -1;
    bool active = false;
    AvenExtensionTabState(_contents.get(), &window, &active);
    _observer->WatchPanel(panel, service, extension->id(), resource, window,
                          false);
    completion(panel, nil);
    return;
  }
  if (result != extensions::ExtensionAction::ShowAction::kShowPopup) {
    completion(nil, nil);
    return;
  }
  AVExtensionPopupImpl* popup =
      [[AVExtensionPopupImpl alloc] initWithExtension:extension
                                               source:_contents.get()
                                                  URL:action->GetPopupUrl(tab)
                                            sidePanel:NO];
  _popup = popup;
  completion(popup, nil);
}
@end
