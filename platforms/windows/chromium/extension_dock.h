#ifndef AVEN_WINDOWS_CHROMIUM_EXTENSION_DOCK_H_
#define AVEN_WINDOWS_CHROMIUM_EXTENSION_DOCK_H_

#include <cmath>
#include "aven_desktop/extension_panel_url.h"
#include "aven_desktop/page_tools.h"
#include "base/strings/string_number_conversions.h"
#include "base/auto_reset.h"
#include "content/browser/renderer_host/render_widget_host_view_base.h"
#include "chrome/browser/extensions/api/side_panel/side_panel_service.h"
#include "extensions/common/permissions/permissions_data.h"
#include "ui/accessibility/ax_action_data.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/background.h"
#include "ui/views/controls/button/label_button.h"
#include "ui/views/controls/focus_ring.h"
#include "ui/views/controls/label.h"
#include "ui/views/view_tracker.h"
#include "ui/views/win/hwnd_util.h"

namespace aven::tools {

class ActionPanelHost final : public extensions::ExtensionViewHost {
 public:
  using Source = base::RepeatingCallback<content::WebContents*()>;
  ActionPanelHost(const extensions::Extension& ext,
                  Profile* profile,
                  const GURL& url,
                  Source source);
  ~ActionPanelHost() override;

  bool ShouldResumeRequestsForCreatedWindow() override;
  void WebContentsCreated(content::WebContents* sender,
                          const content::GlobalRenderFrameHostId& opener,
                          const std::string&,
                          const GURL& url,
                          content::WebContents* child) override;
  content::WebContents* OpenURLFromTab(
      content::WebContents* sender,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;
  content::WebContents* AddNewContents(
      content::WebContents* sender,
      std::unique_ptr<content::WebContents> child,
      const GURL& url,
      WindowOpenDisposition disposition,
      const blink::mojom::WindowFeatures& features,
      bool gesture,
      bool* blocked) override;

 private:
  content::WebContents* OpenLink(
      content::WebContents* sender,
      const GURL& url,
      WindowOpenDisposition disposition,
      base::OnceCallback<void(content::NavigationHandle&)> callback);
  Source source_;
  base::WeakPtr<content::WebContents> pending_child_;
  content::WeakDocumentPtr opener_;
  GURL target_;
};

inline ActionPanelHost::ActionPanelHost(const extensions::Extension& ext,
                                        Profile* profile,
                                        const GURL& url,
                                        Source source)
    : ExtensionViewHost(&ext,
                        profile,
                        url,
                        extensions::mojom::ViewType::kExtensionSidePanel,
                        std::make_unique<PopupDelegate>(source)),
      source_(std::move(source)) {}

inline ActionPanelHost::~ActionPanelHost() = default;

// Do not resume a provisional window before validating its destination.
inline bool ActionPanelHost::ShouldResumeRequestsForCreatedWindow() {
  return false;
}

// A panel is not a workspace page. Capture the actual initiating frame
// and child, never substitute the page as a renderer-created tab's opener.
inline void ActionPanelHost::WebContentsCreated(
    content::WebContents* sender,
    const content::GlobalRenderFrameHostId& opener,
    const std::string&,
    const GURL& url,
    content::WebContents* child) {
  pending_child_.reset();
  if (!sender || sender != host_contents() || !child ||
      sender->GetPrimaryMainFrame()->GetGlobalId() != opener ||
      sender->GetBrowserContext() != child->GetBrowserContext() ||
      !source_.Run())
    return;
  pending_child_ = child->GetWeakPtr();
  opener_ = sender->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  target_ = url;
}

inline content::WebContents* ActionPanelHost::AddNewContents(
    content::WebContents* sender,
    std::unique_ptr<content::WebContents> child,
    const GURL& url,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures&,
    bool gesture,
    bool* blocked) {
  // Suppress Chromium's separate window and its pending navigation. Aven
  // supports a fresh tab for the explicit link, with no scriptable opener.
  if (blocked)
    *blocked = true;
  if (!gesture || !sender || sender != host_contents() || !child ||
      pending_child_.get() != child.get() || url != target_ ||
      opener_.AsRenderFrameHostIfValid() != sender->GetPrimaryMainFrame())
    return nullptr;
  pending_child_.reset();
  OpenLink(sender, url, disposition, {});
  return nullptr;
}

inline content::WebContents* ActionPanelHost::OpenURLFromTab(
    content::WebContents* sender,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (!sender || sender != host_contents() || !params.user_gesture ||
      params.post_data || !params.initiator_frame_token ||
      content::RenderFrameHost::FromFrameToken(
          {params.initiator_process_id, *params.initiator_frame_token}) !=
          sender->GetPrimaryMainFrame())
    return nullptr;
  return OpenLink(sender, params.url, params.disposition, std::move(callback));
}

inline content::WebContents* ActionPanelHost::OpenLink(
    content::WebContents* sender,
    const GURL& url,
    WindowOpenDisposition disposition,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  auto* page = source_.Run();
  if (!page || !page->GetDelegate() || !extension() ||
      sender->GetBrowserContext() != page->GetBrowserContext() ||
      page->GetBrowserContext()->IsOffTheRecord() ||
      sender->GetPrimaryMainFrame()->GetLastCommittedOrigin() !=
          extension()->origin() ||
      !url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
      url.has_password() ||
      (disposition != WindowOpenDisposition::kNewForegroundTab &&
       disposition != WindowOpenDisposition::kNewBackgroundTab &&
       disposition != WindowOpenDisposition::kNewPopup &&
       disposition != WindowOpenDisposition::kNewWindow))
    return nullptr;
  content::OpenURLParams link(
      url, content::Referrer(),
      disposition == WindowOpenDisposition::kNewBackgroundTab
          ? disposition
          : WindowOpenDisposition::kNewForegroundTab,
      ui::PAGE_TRANSITION_LINK, false);
  link.user_gesture = true;
  link.initiator_origin = extension()->origin();
  base::AutoReset<const content::OpenURLParams*> scope(&extension_open, &link);
  return page->GetDelegate()->OpenURLFromTab(page, link, std::move(callback));
}

// A Views focus change alone can leave keyboard input in the WinUI
// island. Only enter the viewport of the current foreground window.
inline bool FocusDockViewport(views::View& control) {
  auto* widget = control.GetWidget();
  if (!widget || widget->IsClosed() || !widget->IsVisible())
    return false;
  const auto live = widget->GetWeakPtr();
  HWND viewport = views::HWNDForWidget(widget);
  HWND owner = viewport ? GetParent(viewport) : nullptr;
  if (!owner || GetForegroundWindow() != owner || !IsWindowEnabled(owner) ||
      !IsWindowVisible(viewport) || !IsWindowEnabled(viewport) ||
      GetWindowThreadProcessId(viewport, nullptr) != GetCurrentThreadId())
    return false;
  if (::GetFocus() != viewport)
    ::SetFocus(viewport);
  return live && !live->IsClosed() && GetForegroundWindow() == owner &&
         views::HWNDForWidget(live.get()) == viewport &&
         ::GetFocus() == viewport;
}

class DockDivider final : public views::View {
  METADATA_HEADER(DockDivider, views::View)
 public:
  ~DockDivider() override;
  explicit DockDivider(base::RepeatingCallback<void(int)> resize);
  void Update(bool stacked, int length, int limit) {
    if (stacked != stacked_)
      drag_.reset();
    stacked_ = stacked;
    const bool changed = length_ != length;
    length_ = length;
    limit_ = limit;
    auto& ax = GetViewAccessibility();
    ax.SetMinValueForRange(std::min(220, limit));
    ax.SetMaxValueForRange(limit);
    ax.SetValueForRange(length);
    if (changed)
      ax.NotifyEvent(ax::mojom::Event::kValueChanged, true);
  }
  ui::Cursor GetCursor(const ui::MouseEvent&) override;
  void RequestFocus() override;
  bool OnMousePressed(const ui::MouseEvent& event) override;
  bool OnMouseDragged(const ui::MouseEvent& event) override;
  void OnMouseReleased(const ui::MouseEvent&) override;
  void OnMouseCaptureLost() override;
  bool Step(ui::KeyboardCode key);
  bool OnKeyPressed(const ui::KeyEvent& event) override;
  bool HandleAccessibleAction(const ui::AXActionData& action) override;

 private:
  int Coordinate(const ui::MouseEvent& event) const {
    const auto point = event.root_location();
    return stacked_ ? point.y() : point.x();
  }
  bool stacked_ = false;
  int length_ = 0;
  int limit_ = 0;
  std::optional<int> drag_;
  base::RepeatingCallback<void(int)> resize_;
};

inline DockDivider::~DockDivider() = default;

inline DockDivider::DockDivider(base::RepeatingCallback<void(int)> resize)
    : resize_(std::move(resize)) {
  SetFocusBehavior(FocusBehavior::ALWAYS);
  views::FocusRing::Install(this);
  SetBackground(views::CreateSolidBackground(ui::kColorSeparator));
  auto& ax = GetViewAccessibility();
  ax.SetRole(ax::mojom::Role::kSlider);
  ax.SetName(u"Resize extension panel");
  ax.AddAction(ax::mojom::Action::kSetValue);
  ax.AddAction(ax::mojom::Action::kIncrement);
  ax.AddAction(ax::mojom::Action::kDecrement);
}

inline ui::Cursor DockDivider::GetCursor(const ui::MouseEvent&) {
  return ui::Cursor(stacked_ ? ui::mojom::CursorType::kNorthSouthResize
                             : ui::mojom::CursorType::kEastWestResize);
}

inline void DockDivider::RequestFocus() {
  views::ViewTracker tracker(this);
  if (FocusDockViewport(*this) && tracker.view())
    views::View::RequestFocus();
}

inline bool DockDivider::OnMousePressed(const ui::MouseEvent& event) {
  if (!event.IsOnlyLeftMouseButton())
    return false;
  drag_ = length_ + Coordinate(event);
  RequestFocus();
  return true;
}

inline bool DockDivider::OnMouseDragged(const ui::MouseEvent& event) {
  if (drag_)
    resize_.Run(*drag_ - Coordinate(event));
  return true;
}

inline void DockDivider::OnMouseReleased(const ui::MouseEvent&) {
  drag_.reset();
}

inline void DockDivider::OnMouseCaptureLost() {
  drag_.reset();
}

inline bool DockDivider::OnKeyPressed(const ui::KeyEvent& event) {
  return Step(event.key_code());
}

inline bool DockDivider::Step(ui::KeyboardCode key) {
  if (key == (stacked_ ? ui::VKEY_UP : ui::VKEY_LEFT))
    resize_.Run(length_ + 20);
  else if (key == (stacked_ ? ui::VKEY_DOWN : ui::VKEY_RIGHT))
    resize_.Run(length_ - 20);
  else
    return false;
  return true;
}

inline bool DockDivider::HandleAccessibleAction(
    const ui::AXActionData& action) {
  if (action.action == ax::mojom::Action::kSetValue) {
    double value = 0;
    if (!base::StringToDouble(action.value, &value) || !std::isfinite(value) ||
        value < std::min(220, limit_) || value > limit_)
      return false;
    resize_.Run(static_cast<int>(std::lround(value)));
    return true;
  }
  if (action.action == ax::mojom::Action::kIncrement)
    resize_.Run(length_ + 20);
  else if (action.action == ax::mojom::Action::kDecrement)
    resize_.Run(length_ - 20);
  else
    return views::View::HandleAccessibleAction(action);
  return true;
}

BEGIN_METADATA(DockDivider)
END_METADATA

// The dock is the root of a single native viewport. Its first child is the
// existing page board (including any split panes), in the same DIP coordinates.
class ExtensionDock final : public views::View,
                            public content::WebContentsObserver,
                            public extensions::ExtensionRegistryObserver,
                            public extensions::SidePanelService::Observer {
  METADATA_HEADER(ExtensionDock, views::View)
 public:
  using Current = base::RepeatingCallback<bool()>;
  using Endpoint = HWND (*)(content::WebContents&, HWND);
  ExtensionDock();
  ~ExtensionDock() override;
  base::WeakPtr<ExtensionDock> GetDock() { return life_.GetWeakPtr(); }

  content::WebContents* Source(content::WebContents* sender,
                               const std::string& id) {
    return host_ && host_->host_contents() == sender && id == id_ ? SourcePage()
                                                                  : nullptr;
  }

  void Reconcile() {
    if (host_ && !closing_ && !CurrentResource())
      Close(false);
  }

  bool Toggle(content::WebContents* page,
              const extensions::Extension& ext,
              Current current,
              Endpoint endpoint) {
    auto* context = page->GetBrowserContext();
    auto* service = extensions::SidePanelService::Get(context);
    auto* registry = extensions::ExtensionRegistry::Get(context);
    const auto url = ActionPanelURL(
        service, ext, sessions::SessionTabHelper::IdForTab(page).id());
    if (!registry || !url.is_valid() || !Eligible(ext, context))
      return false;
    using ToggleFn = int32_t (*)(const char*, int32_t, int32_t, const char*);
    auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    auto toggle = module ? reinterpret_cast<ToggleFn>(GetProcAddress(
                               module, "aven_core_extension_panel_toggle"))
                         : nullptr;
    if (!toggle)
      return false;
    const auto decision = toggle(
        ext.id().c_str(), current.Run(),
        web_contents() == page && !closing_ && CurrentResource(), id_.c_str());
    if (decision == 2) {
      Close(true);
      return true;
    }
    if (decision != 1)
      return false;
    auto alive = GetDock();
    scoped_refptr<const extensions::Extension> keep(&ext);
    Clear();
    if (!alive || !current.Run() || host_ ||
        registry->enabled_extensions().GetByID(ext.id()) != &ext ||
        !Eligible(ext, context) ||
        ActionPanelURL(service, ext,
                       sessions::SessionTabHelper::IdForTab(page).id()) != url)
      return false;
    endpoint_ = endpoint;
    current_ = std::move(current);
    id_ = ext.id();
    url_ = url;
    Observe(page);
    registry_.Observe(registry);
    panels_.Observe(service);
    auto* profile = Profile::FromBrowserContext(context);
    if (profile->IsOffTheRecord() &&
        !extensions::IncognitoInfo::IsSplitMode(&ext))
      profile = profile->GetOriginalProfile();
    auto weak = session_.GetWeakPtr();
    host_ = std::make_unique<ActionPanelHost>(
        ext, profile, url,
        base::BindRepeating(
            [](base::WeakPtr<ExtensionDock> dock) {
              return dock ? dock->SourcePage() : nullptr;
            },
            weak));
    host_->SetCloseHandler(base::BindOnce(
        [](base::WeakPtr<ExtensionDock> dock, extensions::ExtensionHost*) {
          if (dock)
            dock->Close(true);
        },
        weak));
    divider_ = AddChildView(std::make_unique<DockDivider>(
        base::BindRepeating(&ExtensionDock::Resize, weak)));
    title_ = AddChildView(
        std::make_unique<views::Label>(base::UTF8ToUTF16(ext.name())));
    title_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    close_ = AddChildView(std::make_unique<views::LabelButton>(
        base::BindRepeating(&ExtensionDock::Close, weak, true), u"Close"));
    close_->GetViewAccessibility().SetName(u"Close extension panel");
    close_->SetFocusBehavior(FocusBehavior::ALWAYS);
    auto view = std::make_unique<ExtensionViewViews>(profile, host_.get());
    view->Init();
    view->SetPaintToLayer();
    view->layer()->SetMasksToBounds(true);
    renderer_ = AddChildView(std::move(view));
    InvalidateLayout();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&ExtensionDock::FocusHeader, weak, ::GetFocus()));
    return true;
  }

  content::WebContents* ConsentParent(const extensions::Extension* requester) {
    if (!requester || !host_ || host_->extension() != requester)
      return nullptr;
    return SourcePage() ? host_->host_contents() : nullptr;
  }
  bool MatchesRequester(const extensions::Extension* requester) const {
    return requester && host_ && requester->id() == id_;
  }

  HWND PanelEndpoint(content::WebContents* page, HWND viewport) {
    if (!page || page != web_contents() || !CurrentResource() || !renderer_ ||
        !renderer_->IsDrawn() || !endpoint_)
      return nullptr;
    return endpoint_(*host_->host_contents(), viewport);
  }

  bool CanFocusControls() const {
    return (host_ && !closing_) || focusing_capture_;
  }

  void FocusCaptureButton(views::View& button) {
    if (focusing_capture_ || !Contains(&button))
      return;
    // The WinUI owner remains active. Allow this synchronous focus request
    // without enabling inactive focus for general page controls.
    auto alive = GetDock();
    focusing_capture_ = true;
    button.RequestFocus();
    if (alive)
      focusing_capture_ = false;
  }

  bool HandleResizeKey(const MSG& message) {
    if (!divider_ || closing_ || !divider_->HasFocus() ||
        message.message != WM_KEYDOWN || !GetWidget() ||
        message.hwnd != views::HWNDForWidget(GetWidget()) ||
        ::GetFocus() != message.hwnd ||
        GetForegroundWindow() != GetParent(message.hwnd) ||
        (GetKeyState(VK_CONTROL) & 0x8000) || (GetKeyState(VK_MENU) & 0x8000) ||
        !CurrentResource())
      return false;
    return divider_->Step(static_cast<ui::KeyboardCode>(message.wParam));
  }
  void Layout(PassKey) override;

 private:
  void FocusHeader(HWND origin) {
    auto weak = session_.GetWeakPtr();
    if (::GetFocus() == origin && CurrentResource() &&
        FocusDockViewport(*this) && weak && CurrentResource())
      close_->RequestFocus();
  }
  bool Stacked() const { return width() < 560; }
  int Limit() const {
    return std::clamp(Stacked() ? height() - 200 : width() - 300, 0, 600);
  }
  void Resize(int requested) {
    (Stacked() ? bottom_ : side_) = std::max(220, std::min(requested, Limit()));
    InvalidateLayout();
  }
  bool CurrentResource() {
    auto* page = web_contents();
    if (!page || closing_ || !current_ || !current_.Run() || !host_ ||
        !registry_.IsObserving() || !panels_.IsObserving())
      return false;
    const auto* ext = registry_.GetSource()->enabled_extensions().GetByID(id_);
    return ext && ext == host_->extension() &&
           Eligible(*ext, page->GetBrowserContext()) &&
           ActionPanelURL(panels_.GetSource(), *ext,
                          sessions::SessionTabHelper::IdForTab(page).id()) ==
               url_;
  }
  content::WebContents* SourcePage() {
    return CurrentResource() && host_->host_contents()->GetBrowserContext() ==
                                    web_contents()->GetBrowserContext()
               ? web_contents()
               : nullptr;
  }

  // A foreground navigation can synchronously hide its source. Withdraw
  // routing now, but let Chromium return from the extension callback before
  // releasing the host. Replacement invalidates this particular close task.
  void Close(bool focus) {
    if (closing_ || !host_)
      return;
    closing_ = true;
    auto weak = session_.GetWeakPtr();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&ExtensionDock::FinishClose, weak, focus));
    if (renderer_)
      renderer_->SetVisible(false);
    if (weak)
      InvalidateLayout();
  }
  void FinishClose(bool focus) {
    auto current = current_;
    auto source = web_contents() ? web_contents()->GetWeakPtr() : nullptr;
    auto alive = GetDock();
    Clear();
    if (!alive || !focus || !source || !current || !current.Run() || host_ ||
        !GetWidget() || GetWidget()->IsClosed())
      return;
    HWND viewport = views::HWNDForWidget(GetWidget());
    HWND owner = viewport ? GetParent(viewport) : nullptr;
    if (!owner || GetForegroundWindow() != owner || !IsWindowEnabled(owner))
      return;
    HWND endpoint = endpoint_(*source, viewport);
    if (!endpoint)
      return;
    ::SetFocus(endpoint);
    if (alive && source && !host_ && current.Run() &&
        GetForegroundWindow() == owner && ::GetFocus() == endpoint &&
        endpoint_(*source, viewport) == endpoint)
      source->Focus();
  }
  void Clear() {
    session_.InvalidateWeakPtrs();
    panels_.Reset();
    registry_.Reset();
    Observe(nullptr);
    current_.Reset();
    id_.clear();
    url_ = GURL();
    closing_ = false;
    if (!host_)
      return;
    auto host = std::move(host_);
    auto* renderer = renderer_.get();
    renderer_ = nullptr;
    RemoveChildViewT(std::exchange(divider_, nullptr));
    RemoveChildViewT(std::exchange(title_, nullptr));
    RemoveChildViewT(std::exchange(close_, nullptr));
    RemoveChildViewT(renderer);
    InvalidateLayout();
  }
  void OnPanelOptionsChanged(
      const extensions::ExtensionId& id,
      const extensions::api::side_panel::PanelOptions&) override;
  void OnSidePanelServiceShutdown() override;
  void OnExtensionUnloaded(content::BrowserContext*,
                           const extensions::Extension* ext,
                           extensions::UnloadedExtensionReason) override;
  void OnShutdown(extensions::ExtensionRegistry*) override;
  void DidToggleFullscreenModeForTab(bool entered, bool) override;
  void WebContentsDestroyed() override;
  void PrimaryPageChanged(content::Page&) override;
  void OnVisibilityChanged(content::Visibility visibility) override;

  int side_ = 340;
  int bottom_ = 280;
  bool focusing_capture_ = false;
  bool closing_ = false;
  Endpoint endpoint_ = nullptr;
  Current current_;
  std::string id_;
  GURL url_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};
  base::ScopedObservation<extensions::SidePanelService,
                          extensions::SidePanelService::Observer>
      panels_{this};
  std::unique_ptr<ActionPanelHost> host_;
  raw_ptr<DockDivider> divider_ = nullptr;
  raw_ptr<views::Label> title_ = nullptr;
  raw_ptr<views::LabelButton> close_ = nullptr;
  raw_ptr<ExtensionViewViews> renderer_ = nullptr;
  base::WeakPtrFactory<ExtensionDock> life_{this};
  base::WeakPtrFactory<ExtensionDock> session_{this};
};

inline ExtensionDock::ExtensionDock() = default;

inline ExtensionDock::~ExtensionDock() {
  life_.InvalidateWeakPtrs();
  Clear();
}

inline void ExtensionDock::Layout(PassKey) {
  gfx::Rect page = GetLocalBounds();
  if (host_ && !closing_) {
    const bool stacked = Stacked();
    const int limit = Limit();
    const int length = std::min(limit, stacked ? bottom_ : side_);
    const int grip = length ? 6 : 0;
    gfx::Rect panel = page;
    if (stacked) {
      panel.set_y(height() - length);
      panel.set_height(length);
      page.set_height(panel.y() - grip);
      divider_->SetBounds(0, page.bottom(), width(), grip);
    } else {
      panel.set_x(width() - length);
      panel.set_width(length);
      page.set_width(panel.x() - grip);
      divider_->SetBounds(page.right(), 0, grip, height());
    }
    divider_->Update(stacked, length, limit);
    const int header = std::min(40, panel.height());
    const int button = std::min(72, panel.width());
    title_->SetBounds(panel.x() + 12, panel.y(),
                      std::max(0, panel.width() - button - 16), header);
    close_->SetBounds(panel.right() - button, panel.y(), button, header);
    panel.Inset(gfx::Insets::TLBR(header, 0, 0, 0));
    renderer_->SetBoundsRect(panel);
  }
  if (!children().empty())
    children().front()->SetBoundsRect(page);
  LayoutSuperclass<views::View>(this);
}

inline void ExtensionDock::OnPanelOptionsChanged(
    const extensions::ExtensionId& id,
    const extensions::api::side_panel::PanelOptions&) {
  if (id == id_)
    Reconcile();
}

inline void ExtensionDock::OnSidePanelServiceShutdown() {
  Clear();
}

inline void ExtensionDock::OnExtensionUnloaded(
    content::BrowserContext*,
    const extensions::Extension* ext,
    extensions::UnloadedExtensionReason) {
  // A queued renderer start requires a live extension. Remove the host
  // from Chromium's start queue now, including during a pending close.
  if (id_ == ext->id())
    Clear();
}

inline void ExtensionDock::OnShutdown(extensions::ExtensionRegistry*) {
  Clear();
}

inline void ExtensionDock::DidToggleFullscreenModeForTab(bool entered, bool) {
  if (entered)
    Close(false);
}

inline void ExtensionDock::WebContentsDestroyed() {
  Observe(nullptr);
  Close(false);
}

inline void ExtensionDock::PrimaryPageChanged(content::Page&) {
  Reconcile();
}

inline void ExtensionDock::OnVisibilityChanged(content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN)
    Close(false);
}

BEGIN_METADATA(ExtensionDock)
END_METADATA

// The WinUI owner stays active when it gives its embedded Chromium child
// the keyboard. Only a focused viewport with a live panel or a pending
// capture button request can accept Views focus without activation.
class PageViewportWidget final : public views::Widget {
 public:
  PageViewportWidget();
  ~PageViewportWidget() override;
  ExtensionDock* InstallDock() {
    auto* dock = SetContentsView(std::make_unique<ExtensionDock>());
    dock_ = dock->GetDock();
    return dock;
  }
  bool CanFocusViewsWithoutActivation() const override;

 private:
  base::WeakPtr<ExtensionDock> dock_;
};

inline PageViewportWidget::PageViewportWidget() = default;
inline PageViewportWidget::~PageViewportWidget() = default;

inline bool PageViewportWidget::CanFocusViewsWithoutActivation() const {
  if (!dock_ || !dock_->CanFocusControls() || IsClosed())
    return false;
  HWND viewport = views::HWNDForWidget(this);
  HWND owner = viewport ? GetParent(viewport) : nullptr;
  return owner && ::GetFocus() == viewport && GetForegroundWindow() == owner &&
         IsWindowVisible(viewport) && IsWindowEnabled(owner);
}

}  // namespace aven::tools
#endif
