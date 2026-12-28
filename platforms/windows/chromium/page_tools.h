#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_TOOLS_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_TOOLS_H_

#include <algorithm>
#include <set>
#include "content/public/browser/page_navigator.h"
#include "aven_desktop/content_blocking.h"
#include "aven_desktop/extension_routes.h"
#include "aven_desktop/page_actions_bridge.h"
#include "aven_desktop/page_favicon.h"
#include "aven_desktop/picture_in_picture.h"
#include "aven_desktop/sidebar_playback.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "base/scoped_observation.h"
#include "chrome/browser/extensions/extension_action_dispatcher.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/extensions/tab_helper.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/picture_in_picture/scoped_disallow_picture_in_picture.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/subresource_filter/chrome_content_subresource_filter_web_contents_helper_factory.h"
#include "chrome/browser/ui/views/extensions/extension_view_views.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/browser/media/media_web_contents_observer.h"
#include "content/browser/picture_in_picture/video_picture_in_picture_window_controller_impl.h"
#include "content/browser/renderer_host/page_lifecycle_state_manager.h"
#include "content/browser/renderer_host/render_view_host_impl.h"
#include "content/browser/web_contents/web_contents_impl.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/peer_connection_tracker_host_observer.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_user_data.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/manifest_handlers/incognito_info.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/gfx/animation/animation.h"
#include "ui/views/bubble/bubble_dialog_delegate_view.h"

namespace aven::tools {
struct Choice {
  std::wstring key, title, detail;
  bool selected = false, enabled = true;
  std::vector<uint8_t> icon;
  PageToolChoice View() const {
    return {key.c_str(), title.c_str(), detail.c_str(), selected,
            enabled,     icon.data(),   icon.size()};
  }
};

struct Snapshot {
  PageToolState state{};
  std::wstring host, profile, css, status;
  std::vector<Choice> cleanup, extensions;
  std::vector<uint8_t> favicon;
  bool order_pins = false;
  size_t pinned = 0;
  void SelectPin(const std::wstring& id) {
    auto item = std::ranges::find(extensions, id, &Choice::key);
    if (item == extensions.end() || item->selected)
      return;
    item->selected = true;
    if (order_pins)
      std::rotate(extensions.begin() + pinned++, item, item + 1);
  }
  void Visit(void* sink, PageToolVisitor visit) {
    std::vector<PageToolChoice> options, items;
    for (auto& c : cleanup)
      options.push_back(c.View());
    for (auto& c : extensions)
      items.push_back(c.View());
    state.cleanup = options.data();
    state.cleanup_count = options.size();
    state.extensions = items.data();
    state.extension_count = items.size();
    state.host = host.c_str();
    state.profile = profile.c_str();
    state.css = css.c_str();
    state.status = status.c_str();
    state.favicon = favicon.data();
    state.favicon_size = favicon.size();
    visit(sink, &state);
  }
};

inline bool Eligible(const extensions::Extension& ext,
                     content::BrowserContext* profile) {
  return ext.is_extension() &&
         !extensions::Manifest::IsComponentLocation(ext.location()) &&
         (!profile->IsOffTheRecord() ||
          extensions::util::IsIncognitoEnabled(ext.id(), profile));
}

// tabs.create can return a background tab before any UI snapshot is read.
// Attach the renderer observer and session identity before TabHelper starts.
inline void InitializeExtensionTab(content::WebContents* page) {
  if (extensions::TabHelper::FromWebContents(page))
    return;
  extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(page);
  sessions::SessionTabHelper::CreateForWebContents(
      page,
      base::BindRepeating(
          [](content::WebContents*) -> sessions::SessionTabHelperDelegate* {
            return nullptr;
          }));
  extensions::TabHelper::CreateForWebContents(page);
}

inline std::string Actions(content::WebContents* page, Snapshot& result) {
  auto* context = page->GetBrowserContext();
  auto* registry = extensions::ExtensionRegistry::Get(context);
  if (!registry)
    return {};
  std::string available;
  for (const auto& ext : registry->enabled_extensions()) {
    if (!Eligible(*ext, context))
      continue;
    auto* action =
        extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
            *ext);
    if (!action)
      continue;
    const int tab = sessions::SessionTabHelper::IdForTab(page).id();
    auto image = action->GetExplicitlySetIcon(tab);
    if (image.IsEmpty())
      image = action->GetDefaultIconImage();
    if (!available.empty())
      available += ',';
    available += ext->id();
    const auto title = action->GetTitle(tab);
    result.extensions.push_back(
        {base::UTF8ToWide(ext->id()),
         base::UTF8ToWide(title.empty() ? ext->name() : title),
         base::UTF8ToWide(action->GetDisplayBadgeText(tab)), false,
         action->GetIsVisible(tab), PageFavicon::Encode(image)});
  }
  return available;
}

// Registry changes and per-tab visibility/badge updates need a new toolbar
// snapshot even when the selected document has not navigated.
class ActionUpdates final
    : public extensions::ExtensionRegistryObserver,
      public extensions::ExtensionActionDispatcher::Observer {
 public:
  ActionUpdates(content::WebContents* page, base::RepeatingClosure refresh);
  ~ActionUpdates() override;
  void OnExtensionActionUpdated(extensions::ExtensionAction*,
                                content::WebContents* page,
                                content::BrowserContext* context) override;
  void OnExtensionLoaded(content::BrowserContext*,
                         const extensions::Extension*) override;
  void OnExtensionUnloaded(content::BrowserContext*,
                           const extensions::Extension*,
                           extensions::UnloadedExtensionReason) override;
  void OnShutdown(extensions::ExtensionRegistry*) override;
  void OnShuttingDown() override;

 private:
  base::WeakPtr<content::WebContents> page_;
  base::RepeatingClosure refresh_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};
  base::ScopedObservation<extensions::ExtensionActionDispatcher,
                          extensions::ExtensionActionDispatcher::Observer>
      actions_{this};
};

inline ActionUpdates::ActionUpdates(content::WebContents* page,
                                    base::RepeatingClosure refresh)
    : page_(page->GetWeakPtr()), refresh_(std::move(refresh)) {
  auto* context = page->GetBrowserContext();
  if (auto* registry = extensions::ExtensionRegistry::Get(context))
    registry_.Observe(registry);
  if (auto* actions = extensions::ExtensionActionDispatcher::Get(context))
    actions_.Observe(actions);
}
inline ActionUpdates::~ActionUpdates() = default;
inline void ActionUpdates::OnExtensionActionUpdated(
    extensions::ExtensionAction*,
    content::WebContents* page,
    content::BrowserContext* context) {
  if (page_ && (!page || page == page_.get()) &&
      context == page_->GetBrowserContext())
    refresh_.Run();
}
inline void ActionUpdates::OnExtensionLoaded(content::BrowserContext*,
                                             const extensions::Extension*) {
  refresh_.Run();
}
inline void ActionUpdates::OnExtensionUnloaded(
    content::BrowserContext*,
    const extensions::Extension*,
    extensions::UnloadedExtensionReason) {
  refresh_.Run();
}
inline void ActionUpdates::OnShutdown(extensions::ExtensionRegistry*) {
  registry_.Reset();
}
inline void ActionUpdates::OnShuttingDown() {
  actions_.Reset();
}

class PopupDelegate final : public extensions::ExtensionViewHost::Delegate {
 public:
  ~PopupDelegate() override;
  explicit PopupDelegate(
      base::RepeatingCallback<content::WebContents*()> source);
  content::WebContents* OpenURL(
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent&) override;
  std::unique_ptr<content::EyeDropper> OpenEyeDropper(
      content::RenderFrameHost*,
      content::EyeDropperListener*) override;
  extensions::WindowController* GetExtensionWindowController() override;

 private:
  base::RepeatingCallback<content::WebContents*()> source_;
};

inline PopupDelegate::~PopupDelegate() = default;
inline PopupDelegate::PopupDelegate(
    base::RepeatingCallback<content::WebContents*()> source)
    : source_(std::move(source)) {}
inline content::WebContents* PopupDelegate::OpenURL(
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  auto* page = source_.Run();
  if (!page || !page->GetDelegate() || !params.url.SchemeIsHTTPOrHTTPS() ||
      params.url.has_username() || params.url.has_password())
    return nullptr;
  return page->GetDelegate()->OpenURLFromTab(page, params, std::move(callback));
}
inline content::KeyboardEventProcessingResult
PopupDelegate::PreHandleKeyboardEvent(content::WebContents*,
                                      const input::NativeWebKeyboardEvent&) {
  return content::KeyboardEventProcessingResult::NOT_HANDLED;
}
inline std::unique_ptr<content::EyeDropper> PopupDelegate::OpenEyeDropper(
    content::RenderFrameHost*,
    content::EyeDropperListener*) {
  return nullptr;
}
inline extensions::WindowController*
PopupDelegate::GetExtensionWindowController() {
  return nullptr;
}
// Chromium normally holds the preferred size until load stops. An extension
// can already be interactive while a subresource is still pending. Let the
// WebView follow the primary renderer, but keep the widget offscreen until
// the first real layout. Later sizes use the bubble's ordinary autosizing.
class PopupView final : public ExtensionViewViews {
  METADATA_HEADER(PopupView, ExtensionViewViews)

 public:
  PopupView(Profile* profile,
            extensions::ExtensionViewHost* host,
            base::OnceClosure ready)
      : ExtensionViewViews(profile, host), ready_(std::move(ready)) {}
  void ResizeDueToAutoResize(content::WebContents* source,
                             const gfx::Size& size) override {
    if (source != web_contents() || size.IsEmpty())
      return;
    if (ready_)
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::exchange(ready_, {}));
    views::WebView::ResizeDueToAutoResize(source, size);
  }

 private:
  base::OnceClosure ready_;
};

BEGIN_METADATA(PopupView)
END_METADATA

class PopupBubble final : public views::BubbleDialogDelegate {
 public:
  explicit PopupBubble(content::WebContents* page)
      : BubbleDialogDelegate(nullptr,
                             views::BubbleBorder::TOP_RIGHT,
                             views::BubbleBorder::DIALOG_SHADOW,
                             /*autosize=*/true),
        page_(page->GetWeakPtr()) {}
  gfx::Rect GetBubbleBounds() override {
    auto bounds = BubbleDialogDelegate::GetBubbleBounds();
    if (page_) {
      const auto available = page_->GetContainerBounds();
      if (!available.IsEmpty())
        bounds.AdjustToFit(available);
    }
    return bounds;
  }

 private:
  base::WeakPtr<content::WebContents> page_;
};

// Own the extension renderer independently of the WinUI panel. Never load an
// extension's popup URL as an ordinary browser tab.
class ExtensionPanel final : public content::WebContentsObserver,
                             public extensions::ExtensionRegistryObserver,
                             public ExtensionViewViews::Container {
 public:
  ExtensionPanel();
  ~ExtensionPanel() override;
  gfx::Size GetMinBounds() override;
  gfx::Size GetMaxBounds() override;
  void PrimaryPageChanged(content::Page&) override;
  void WebContentsDestroyed() override;
  void OnVisibilityChanged(content::Visibility visibility) override;
  void OnExtensionUnloaded(content::BrowserContext*,
                           const extensions::Extension*,
                           extensions::UnloadedExtensionReason) override;
  void OnShutdown(extensions::ExtensionRegistry*) override;
  void Reset() {
    weak_.InvalidateWeakPtrs();
    layout_timeout_.Stop();
    closing_ = false;
    registry_.Reset();
    Observe(nullptr);
    widget_.reset();
    delegate_.reset();
    host_.reset();
  }
  bool ActiveFor(content::WebContents* page) const {
    return !closing_ && page && page == web_contents() && host_ && widget_ &&
           !widget_->IsClosed() && widget_->IsActive() &&
           !page->GetController().GetPendingEntry() &&
           document_.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  }
  base::OnceCallback<void(bool)> HideForConsent() {
    delegate_->set_close_on_deactivate(false);
    auto weak = weak_.GetWeakPtr();
    widget_->Hide();
    return base::BindOnce(
        [](base::WeakPtr<ExtensionPanel> current, bool resume) {
          if (!current || current->closing_ || !current->widget_ ||
              current->widget_->IsClosed())
            return;
          if (!resume) {
            current->widget_->Close();
            return;
          }
          current->delegate_->set_close_on_deactivate(true);
          current->widget_->Show();
        },
        weak);
  }
  content::WebContents* ConsentParent(
      const extensions::Extension* requester) const {
    return requester && host_ && host_->extension() == requester &&
                   Source(requester->id())
               ? host_->host_contents()
               : nullptr;
  }
  bool Owns(content::WebContents* sender) const {
    return sender && host_ && host_->host_contents() == sender;
  }
  content::WebContents* Source(const std::string& id) const {
    return !closing_ && host_ && widget_ && !widget_->IsClosed() &&
                   host_->extension_id() == id && web_contents() &&
                   document_.AsRenderFrameHostIfValid() ==
                       web_contents()->GetPrimaryMainFrame()
               ? web_contents()
               : nullptr;
  }
  bool TakeFocusReturn(const std::string& id) {
    if (id.empty() || return_focus_ != id)
      return false;
    return_focus_.clear();
    return true;
  }
  bool Anchor(content::WebContents* page,
              const std::string& id,
              HWND viewport,
              const POINT* center) {
    if (Source(id) != page)
      return false;
    POINT origin{};
    const auto dpi = GetDpiForWindow(viewport);
    auto* widget = views::Widget::GetWidgetForNativeView(page->GetNativeView());
    if (!center || !widget || !dpi || !ClientToScreen(viewport, &origin) ||
        !ScreenToClient(GetParent(viewport), &origin)) {
      Reset();
      return false;
    }
    const auto bounds = widget->GetClientAreaBoundsInScreen();
    const gfx::Rect target(bounds.x() + center->x - MulDiv(origin.x, 96, dpi),
                           bounds.y() + center->y - MulDiv(origin.y, 96, dpi),
                           1, 1);
    if (delegate_->GetAnchorRect() != target)
      delegate_->SetAnchorRect(target);
    return true;
  }
  bool Run(content::WebContents* page,
           const std::string& id,
           base::OnceCallback<bool()> can_show,
           base::OnceCallback<bool(const extensions::Extension&)> toggle) {
    auto* context = page->GetBrowserContext();
    auto* registry = extensions::ExtensionRegistry::Get(context);
    const auto* ext =
        registry ? registry->enabled_extensions().GetByID(id) : nullptr;
    if (!ext || !Eligible(*ext, context))
      return false;
    auto* action =
        extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
            *ext);
    int tab = sessions::SessionTabHelper::IdForTab(page).id();
    auto* runner = extensions::ExtensionActionRunner::GetForWebContents(page);
    if (!action || !action->GetIsVisible(tab) || !runner)
      return false;
    Reset();
    return_focus_.clear();
    auto weak = weak_.GetWeakPtr();
    auto source = page->GetWeakPtr();
    auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    auto result = runner->RunAction(ext, true);
    using Action = extensions::ExtensionAction::ShowAction;
    if (result != Action::kShowPopup && result != Action::kToggleSidePanel)
      return true;
    if (!weak || !source ||
        document.AsRenderFrameHostIfValid() != source->GetPrimaryMainFrame() ||
        registry->enabled_extensions().GetByID(id) != ext)
      return false;
    if (result == Action::kToggleSidePanel)
      return std::move(toggle).Run(*ext);
    const auto url = action->GetPopupUrl(tab);
    if (!url.is_valid() || url.host() != id ||
        !url.SchemeIs("chrome-extension"))
      return false;
    document_ = document;
    Observe(page);
    registry_.Observe(registry);
    auto* profile = Profile::FromBrowserContext(context);
    if (profile->IsOffTheRecord() &&
        !extensions::IncognitoInfo::IsSplitMode(ext))
      profile = profile->GetOriginalProfile();
    host_ = std::make_unique<extensions::ExtensionViewHost>(
        ext, profile, url, extensions::mojom::ViewType::kExtensionPopup,
        std::make_unique<PopupDelegate>(base::BindRepeating(
            [](base::WeakPtr<ExtensionPanel> self,
               bool same_profile) -> content::WebContents* {
              auto* page = self ? self->web_contents() : nullptr;
              return same_profile && page && self->ActiveFor(page) ? page
                                                                   : nullptr;
            },
            weak, context == profile)));
    auto panel = std::make_unique<PopupView>(
        profile, host_.get(),
        base::BindOnce(&ExtensionPanel::Show, weak, std::move(can_show)));
    panel->SetContainer(this);
    panel->Init();
    delegate_ = std::make_unique<PopupBubble>(page);
    delegate_->SetButtons(0);
    delegate_->set_margins(gfx::Insets());
    delegate_->SetAccessibleTitle(base::UTF8ToUTF16(ext->name()));
    delegate_->SetInitiallyFocusedView(panel.get());
    delegate_->set_parent_window(page->GetNativeView());
    auto bounds = page->GetContainerBounds();
    delegate_->SetAnchorRect(gfx::Rect(bounds.right() - 36, bounds.y(), 1, 1));
    delegate_->SetContentsView(std::move(panel));
    host_->SetCloseHandler(base::BindOnce(
        [](base::WeakPtr<ExtensionPanel> self, extensions::ExtensionHost*) {
          if (self && self->widget_ && !self->closing_)
            self->widget_->Close();
        },
        weak));
    widget_ = views::BubbleDialogDelegate::CreateBubble(
        delegate_.get(),
        base::BindOnce(
            [](base::WeakPtr<ExtensionPanel> self,
               views::Widget::ClosedReason reason) {
              if (!self)
                return;
              // CreateBubble intercepts Close before Widget::IsClosed
              // changes. Refuse requests immediately, then release the
              // renderer after the originating callback unwinds.
              self->closing_ = true;
              if (self->host_ && self->widget_ && self->widget_->IsActive() &&
                  (reason == views::Widget::ClosedReason::kEscKeyPressed ||
                   reason == views::Widget::ClosedReason::kUnspecified))
                self->return_focus_ = self->host_->extension_id();
              base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                  FROM_HERE, base::BindOnce(&ExtensionPanel::Reset, self));
            },
            weak));
    widget_->SetVisibilityChangedAnimationsEnabled(
        gfx::Animation::ShouldRenderRichAnimation());
    widget_->SetVisibilityAnimationDuration(base::Milliseconds(120));
    // A hung or failed renderer must not leave an invisible extension alive.
    layout_timeout_.Start(FROM_HERE, base::Seconds(10),
                          base::BindOnce(&ExtensionPanel::Reset, weak));
    // Only the child participates in layout. Keep the bubble hidden while
    // WinUI supplies the actual button position and the renderer starts.
    delegate_->GetContentsView()->SetVisible(true);
    return true;
  }

 private:
  void Show(base::OnceCallback<bool()> can_show) {
    layout_timeout_.Stop();
    if (closing_ || !widget_ || widget_->IsClosed())
      return;
    auto weak = weak_.GetWeakPtr();
    if (!std::move(can_show).Run() || !weak || !host_ ||
        !Source(host_->extension_id())) {
      if (weak)
        Reset();
      return;
    }
    delegate_->SizeToContents();
    if (weak && !closing_)
      widget_->Show();
    if (weak && !closing_ && widget_->IsActive())
      host_->host_contents()->Focus();
  }
  base::OneShotTimer layout_timeout_;
  bool closing_ = false;
  std::string return_focus_;
  content::WeakDocumentPtr document_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};
  std::unique_ptr<extensions::ExtensionViewHost> host_;
  std::unique_ptr<views::BubbleDialogDelegate> delegate_;
  std::unique_ptr<views::Widget> widget_;
  base::WeakPtrFactory<ExtensionPanel> weak_{this};
};
inline ExtensionPanel::~ExtensionPanel() {
  Reset();
}
inline void ExtensionPanel::OnExtensionUnloaded(
    content::BrowserContext*,
    const extensions::Extension* extension,
    extensions::UnloadedExtensionReason) {
  // ExtensionHost may already have cleared its extension pointer. Its id
  // remains available throughout unload, before a replacement can load.
  if (host_ && host_->extension_id() == extension->id())
    Reset();
}
inline void ExtensionPanel::OnShutdown(extensions::ExtensionRegistry*) {
  Reset();
}
inline ExtensionPanel::ExtensionPanel() = default;
inline gfx::Size ExtensionPanel::GetMinBounds() {
  return {120, 80};
}
inline gfx::Size ExtensionPanel::GetMaxBounds() {
  return {800, 600};
}
inline void ExtensionPanel::PrimaryPageChanged(content::Page&) {
  Reset();
}
inline void ExtensionPanel::WebContentsDestroyed() {
  Reset();
}
inline void ExtensionPanel::OnVisibilityChanged(
    content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN && widget_ && !closing_)
    widget_->Close();
}
// This state belongs to the opener document, never the window or child.
// Keep a dispatch timestamp even after cancellation to reject a late reply.
struct MeetingVisit {
  std::optional<base::TimeTicks> waiting_until;
  std::optional<base::TimeTicks> sent;
  bool pending = false;
  bool background = false;
  bool blurred = false;

  bool Active() const {
    return waiting_until || pending || background || blurred;
  }
  bool Live() const {
    return pending && sent && *sent + base::Seconds(3) > base::TimeTicks::Now();
  }

  void SetBackground(content::WebContents* page, bool away);
  void Cancel(content::WebContents* page) {
    waiting_until.reset();
    pending = false;
    SetBackground(page, false);
  }
};

// The Aura view may remain visible when the user switches applications.
// Signal occlusion to the renderer without hiding its live surface or
// overriding Chromium's visible-capture requirement.
inline void MeetingVisit::SetBackground(content::WebContents* page, bool away) {
  if (!away && !background)
    return;
  auto* frame = page->GetPrimaryMainFrame();
  if (!frame || !frame->IsActive())
    return;
  auto* contents = static_cast<content::WebContentsImpl*>(page);
  auto* view =
      static_cast<content::RenderViewHostImpl*>(frame->GetRenderViewHost());
  const auto actual = contents->GetPageVisibilityState();
  using Visibility = blink::mojom::PageVisibilityState;
  if (away && !contents->IsBeingVisiblyCaptured()) {
    background = true;
    if (actual == Visibility::kVisible)
      view->SetFrameTreeVisibility(Visibility::kHiddenButPainting);
  } else if (std::exchange(background, false)) {
    view->SetFrameTreeVisibility(actual);
  }
}

// Track players from page creation, including silent video and streams that
// don't publish a Media Session. A meeting must opt in to its own action.
struct VideoRequest {
  content::MediaPlayerId player;
  base::TimeTicks sent;
  bool automatic;
  // Keep a revoked request with its document. A late reply must not fall
  // through to the ordinary foreground renderer path after a handoff.
  std::optional<base::TimeTicks> cancelled = std::nullopt;
  void Cancel() { cancelled = base::TimeTicks::Now(); }
  bool Live() const {
    return !cancelled && sent + base::Seconds(3) > base::TimeTicks::Now();
  }
};

class Players final : public content::WebContentsObserver,
                      public media_session::mojom::MediaSessionObserver,
                      public content::PeerConnectionTrackerHostObserver,
                      public content::WebContentsUserData<Players> {
 public:
  ~Players() override;
  base::RepeatingClosure changed;
  SidebarPlayers playback;
  uint64_t token = 0;
  int32_t dismissal = 0;
  bool away = true;
  bool dismissed_picture = false;
  bool returning = false;
  bool video_picture = false;
  std::optional<VideoRequest> request;
  std::optional<PictureSession> automatic;
  std::optional<PictureSession> exit;
  std::optional<content::MediaPlayerId> video;
  MeetingVisit visit;
  base::OneShotTimer meeting_timer;
  bool HasSource() const {
    return !playback.empty() || video_picture || !peers_.empty() ||
           visit.Active() || automatic ||
           web_contents()->HasPictureInPictureDocument() ||
           HasCallControls(web_contents());
  }
  void WakeMeeting(base::TimeDelta delay) {
    meeting_timer.Start(FROM_HERE, delay, this, &Players::Notify);
  }
  void OnVisibilityChanged(content::Visibility) override;

  void DidStartNavigation(content::NavigationHandle* navigation) override;
  void MediaMutedStatusChanged(const content::MediaPlayerId&, bool) override;
  void MediaPictureInPictureChanged(bool floating) override;
  void MediaEffectivelyFullscreenChanged(bool) override;
  void DidUpdateAudioMutingState(bool) override;
  void MediaSessionActionsChanged(
      const std::vector<media_session::mojom::MediaSessionAction>&) override;
  void MediaSessionInfoChanged(
      media_session::mojom::MediaSessionInfoPtr) override;
  void MediaSessionMetadataChanged(
      const std::optional<media_session::MediaMetadata>&) override {}
  void MediaSessionImagesChanged(
      const base::flat_map<media_session::mojom::MediaSessionImageType,
                           std::vector<media_session::MediaImage>>&) override {}
  void MediaSessionPositionChanged(
      const std::optional<media_session::MediaPosition>&) override {}
  void WebContentsDestroyed() override;
  void TitleWasSet(content::NavigationEntry*) override;
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override;
  void MediaStartedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id) override;
  void MediaMetadataChanged(const MediaPlayerInfo& info,
                            const content::MediaPlayerId& id) override;
  void MediaStoppedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& id,
                           MediaStoppedReason) override;
  void MediaDestroyed(const content::MediaPlayerId& id) override;
  void OnPeerConnectionUpdated(content::GlobalRenderFrameHostId frame,
                               int id,
                               const std::string& type,
                               const std::string& value) override;
  void OnPeerConnectionRemoved(content::GlobalRenderFrameHostId frame,
                               int id) override;
  void RenderFrameDeleted(content::RenderFrameHost* frame) override;
  void PrimaryPageChanged(content::Page&) override;
  bool meeting() const {
    return IsMediaMeeting(web_contents(), playback.playing(), peers_,
                          MeetingDetection::kIncludeQuietCalls);
  }
  bool Eligible() const {
    return playback.MediaKind(web_contents(), meeting()) !=
           SidebarPlayers::Kind::kNone;
  }
  void ObserveSession() {
    if (!receiver_.is_bound())
      content::MediaSession::Get(web_contents())
          ->AddObserver(receiver_.BindNewPipeAndPassRemote());
  }
  std::optional<content::MediaPlayerId> Video() {
    return playback.Video(web_contents(),
                          SidebarPlayers::VideoScope::kExplicitPageAction);
  }

 private:
  friend class content::WebContentsUserData<Players>;
  explicit Players(content::WebContents* page);
  void Notify() {
    if (changed)
      changed.Run();
  }
  void Reset();
  mojo::Receiver<media_session::mojom::MediaSessionObserver> receiver_{this};
  MeetingPeers peers_;
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};
inline Players::~Players() = default;
inline Players::Players(content::WebContents* page)
    : content::WebContentsObserver(page),
      content::WebContentsUserData<Players>(*page) {}
inline void Players::DidStartNavigation(content::NavigationHandle* navigation) {
  if (!navigation->IsInPrimaryMainFrame())
    return;
  if (request)
    request->Cancel();
  visit.Cancel(web_contents());
  meeting_timer.Stop();
}
inline void Players::MediaStartedPlaying(const MediaPlayerInfo& info,
                                         const content::MediaPlayerId& id) {
  playback.Start(info, id);
  Notify();
}
inline void Players::MediaMetadataChanged(const MediaPlayerInfo& info,
                                          const content::MediaPlayerId& id) {
  playback.Metadata(info, id);
  Notify();
}
inline void Players::MediaStoppedPlaying(const MediaPlayerInfo&,
                                         const content::MediaPlayerId& id,
                                         MediaStoppedReason reason) {
  playback.Stop(id, reason);
  Notify();
}
inline void Players::MediaDestroyed(const content::MediaPlayerId& id) {
  playback.Destroy(id);
  Notify();
}
inline void Players::MediaMutedStatusChanged(const content::MediaPlayerId& id,
                                             bool muted) {
  playback.Mute(id, muted);
  Notify();
}
inline void Players::OnVisibilityChanged(content::Visibility) {
  if (visit.Active())
    Notify();
}
inline void Players::MediaPictureInPictureChanged(bool floating) {
  if (!floating) {
    automatic.reset();
    dismissed_picture = away;
  }
  if (!floating && video_picture) {
    // Chromium closes before synchronously activating the video source for
    // Return to Tab. Never extend that permission to a later task or a call.
    returning = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<content::WebContents> tab) {
              if (tab && !tab->IsBeingDestroyed()) {
                if (auto* players = Players::FromWebContents(tab.get()))
                  players->returning = false;
              }
            },
            web_contents()->GetWeakPtr()));
  }
  video_picture = floating && web_contents()->HasPictureInPictureVideo();
  Notify();
}
inline void Players::MediaEffectivelyFullscreenChanged(bool) {
  Notify();
}
inline void Players::DidUpdateAudioMutingState(bool) {
  Notify();
}
inline void Players::MediaSessionActionsChanged(
    const std::vector<media_session::mojom::MediaSessionAction>&) {
  Notify();
}
inline void Players::MediaSessionInfoChanged(
    media_session::mojom::MediaSessionInfoPtr) {
  Notify();
}
inline void Players::TitleWasSet(content::NavigationEntry*) {
  Notify();
}
inline void Players::WebContentsDestroyed() {
  Notify();
}
inline void Players::PrimaryMainFrameRenderProcessGone(
    base::TerminationStatus) {
  Reset();
}
inline void Players::OnPeerConnectionUpdated(
    content::GlobalRenderFrameHostId frame,
    int id,
    const std::string& type,
    const std::string& value) {
  auto* source = content::RenderFrameHost::FromID(frame);
  if (!source || !source->IsActive() ||
      content::WebContents::FromRenderFrameHost(source) != web_contents())
    return;
  UpdateMeetingPeer(peers_, frame, id, type, value);
  Notify();
}
inline void Players::OnPeerConnectionRemoved(
    content::GlobalRenderFrameHostId frame,
    int id) {
  peers_.erase({frame, id});
  Notify();
}
inline void Players::RenderFrameDeleted(content::RenderFrameHost* frame) {
  std::erase_if(peers_,
                [&](auto& p) { return p.first == frame->GetGlobalId(); });
  playback.FrameDeleted(frame->GetGlobalId());
  Notify();
}
inline void Players::PrimaryPageChanged(content::Page&) {
  Reset();
}
inline void Players::Reset() {
  meeting_timer.Stop();
  visit = {};
  peers_.clear();
  playback = {};
  away = true;
  returning = false;
  video_picture = false;
  dismissed_picture = false;
  request.reset();
  automatic.reset();
  exit.reset();
  video.reset();
  dismissal = 0;
  token = 0;
  Notify();
}
inline void PreparePage(content::WebContents* page) {
  InitializeExtensionTab(page);
  // Supply Chromium's ad-frame classification before playback starts.
  CreateSubresourceFilterWebContentsHelper(page);
  Players::CreateForWebContents(page);
}
// A click must still mean the same action on the same player or session
// after the last visible update, including across synchronous panel dismissal.
struct PictureTarget {
  uint64_t token = 0;
  std::optional<PictureSession> exit;
  std::optional<content::MediaPlayerId> video;
  std::optional<content::WeakDocumentPtr> handler;

  bool Current(content::WebContents* page) const {
    const bool active =
        page->HasPictureInPictureVideo() || page->HasPictureInPictureDocument();
    if (exit)
      return active && exit->Current(page);
    auto* players = Players::FromWebContents(page);
    const bool meeting = !video && handler.has_value();
    if (active || !players || (!video && !meeting) ||
        players->meeting() != meeting)
      return false;
    if (video && players->Video() != video)
      return false;
    auto* session = PictureHandler(page);
    auto* routed = session ? session->GetRoutedFrame() : nullptr;
    if (handler)
      return routed && routed->IsActive() &&
             routed == handler->AsRenderFrameHostIfValid();
    return video &&
           routed != content::RenderFrameHost::FromID(video->frame_routing_id);
  }

  bool Apply(content::WebContents* page) const {
    if (!Current(page))
      return false;
    if (exit)
      return exit->Exit();
    // Both Page Actions routes are trusted foreground commands, including
    // ordinary video after a call ended on this same document.
    if (auto* players = Players::FromWebContents(page)) {
      players->visit.Cancel(page);
      players->visit.sent.reset();
    }
    if (video)
      return EnterPlayingVideo(page, *video);
    auto* session = MeetingPictureHandler(page, false);
    if (!session)
      return false;
    DispatchMeetingPicture(session, false);
    return true;
  }
};

inline PictureTarget Media(content::WebContents* page,
                           PageToolState& state,
                           uint64_t token,
                           bool allow_document_picture) {
  PictureTarget target;
  target.token = token;
  state.picture =
      page->HasPictureInPictureVideo() || page->HasPictureInPictureDocument();
  if (state.picture) {
    target.exit.emplace(page);
    state.can_picture = target.exit->Current(page);
    return target;
  }
  auto* players = Players::FromWebContents(page);
  if (!players)
    return target;
  state.meeting = players->meeting();
  // Pinned private contexts forbid renderer-created windows. Video PiP
  // has a separate controller and remains available.
  if (state.meeting && !allow_document_picture)
    return target;
  if (!state.meeting)
    target.video = players->Video();
  auto* session = PictureHandler(page);
  auto* routed = session ? session->GetRoutedFrame() : nullptr;
  if (routed && routed->IsActive() &&
      (state.meeting ||
       (target.video && routed == content::RenderFrameHost::FromID(
                                      target.video->frame_routing_id))))
    target.handler = routed->GetWeakDocumentPtr();
  state.can_picture = target.video.has_value() || target.handler.has_value();
  return target;
}
}  // namespace aven::tools
#endif
