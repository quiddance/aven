#import "aven_embedder/aven_extensions.h"

#include <algorithm>
#include <map>
#include <memory>
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "chrome/browser/extensions/extension_action_dispatcher.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_view.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/extensions/tab_helper.h"
#include "chrome/browser/profiles/profile.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_icon_factory.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/manifest.h"
#include "extensions/common/manifest_handlers/incognito_info.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "ui/gfx/image/image.h"

@class AVExtensionPopupImpl;

namespace {

class PopupView;

bool CanRunAction(const extensions::Extension& extension,
                  content::BrowserContext* context) {
  return extension.is_extension() &&
         !extensions::Manifest::IsComponentLocation(extension.location()) &&
         (!context->IsOffTheRecord() ||
          extensions::util::IsIncognitoEnabled(extension.id(), context));
}

class PopupDelegate : public extensions::ExtensionViewHost::Delegate {
 public:
  explicit PopupDelegate(content::WebContents* source)
      : source_(source->GetWeakPtr()) {}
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

@interface AVExtensionPopupImpl : NSObject <AVExtensionPopup> {
 @public
  std::unique_ptr<extensions::ExtensionViewHost> _host;
  std::unique_ptr<PopupView> _view;
  NSView* _container;
  NSSize _preferredSize;
  BOOL _closed;
  BOOL _started;
}
- (instancetype)initWithExtension:(const extensions::Extension*)extension
                           source:(content::WebContents*)source
                              URL:(const GURL&)url;
- (void)resize:(NSSize)size;
@end

namespace {

class PopupView : public extensions::ExtensionView {
 public:
  explicit PopupView(AVExtensionPopupImpl* owner) : owner_(owner) {}
  gfx::NativeView GetNativeView() override {
    AVExtensionPopupImpl* owner = owner_;
    return owner ? gfx::NativeView(owner->_container) : gfx::NativeView();
  }
  void ResizeDueToAutoResize(content::WebContents*,
                             const gfx::Size& size) override {
    [owner_ resize:NSMakeSize(size.width(), size.height())];
  }
  void RenderFrameCreated(content::RenderFrameHost* frame) override {
    AVExtensionPopupImpl* owner = owner_;
    if (owner &&
        frame == owner->_host->host_contents()->GetPrimaryMainFrame()) {
      if (auto* view = frame->GetView())
        view->EnableAutoResize(gfx::Size(80, 40), gfx::Size(800, 600));
    }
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
    if (owner && owner->_host) {
      if (auto* view = owner->_host->host_contents()->GetRenderWidgetHostView())
        view->EnableAutoResize(gfx::Size(80, 40), gfx::Size(800, 600));
    }
  }

 private:
  __weak AVExtensionPopupImpl* owner_;
};

class ExtensionObserver
    : public extensions::ExtensionRegistryObserver,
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
    icons_.erase(extension->id());
    changed_();
  }
  void OnShutdown(extensions::ExtensionRegistry*) override {
    icons_.clear();
    registry_.Reset();
    changed_();
  }
  void OnShuttingDown() override { dispatcher_.Reset(); }

 private:
  base::WeakPtr<content::WebContents> contents_;
  void (^changed_)(void);
  std::map<std::string, std::unique_ptr<extensions::ExtensionActionIconFactory>>
      icons_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};
  base::ScopedObservation<extensions::ExtensionActionDispatcher,
                          extensions::ExtensionActionDispatcher::Observer>
      dispatcher_{this};
};

}  // namespace

@implementation AVExtensionPopupImpl
@synthesize stateChanged = _stateChanged;
- (instancetype)initWithExtension:(const extensions::Extension*)extension
                           source:(content::WebContents*)source
                              URL:(const GURL&)url {
  if ((self = [super init])) {
    _preferredSize = NSMakeSize(360, 400);
    _container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 400)];
    _view = std::make_unique<PopupView>(self);
    Profile* profile = Profile::FromBrowserContext(source->GetBrowserContext());
    if (profile->IsOffTheRecord() &&
        !extensions::IncognitoInfo::IsSplitMode(extension)) {
      profile = profile->GetOriginalProfile();
    }
    _host = std::make_unique<extensions::ExtensionViewHost>(
        extension, profile, url,
        extensions::mojom::ViewType::kExtensionPopup,
        std::make_unique<PopupDelegate>(source));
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
  _container.frame =
      NSMakeRect(0, 0, _preferredSize.width, _preferredSize.height);
  if (_stateChanged)
    _stateChanged();
}
- (void)setVisible:(BOOL)visible {
  if (_closed || !_host)
    return;
  if (visible) {
    _host->host_contents()->WasShown();
    if (!_started) {
      _started = YES;
      _host->CreateRendererSoon();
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
    extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(
        contents);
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
    completion(nil, @"Extension side panels are not supported yet.");
    return;
  }
  if (result != extensions::ExtensionAction::ShowAction::kShowPopup) {
    completion(nil, nil);
    return;
  }
  AVExtensionPopupImpl* popup =
      [[AVExtensionPopupImpl alloc] initWithExtension:extension
                                               source:_contents.get()
                                                  URL:action->GetPopupUrl(tab)];
  _popup = popup;
  completion(popup, nil);
}
@end
