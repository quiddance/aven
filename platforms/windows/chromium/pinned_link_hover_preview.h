#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_LINK_HOVER_PREVIEW_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_LINK_HOVER_PREVIEW_H_

#include <windows.h>
#include <commctrl.h>

#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>

#include "aven_desktop/desktop.h"
#include "aven_desktop/link_hover_bridge.h"
#include "aven_desktop/link_hover_policy.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "base/timer/timer.h"
#include "base/task/single_thread_task_runner.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/geometry/cubic_bezier.h"
#include "ui/gfx/geometry/point_f.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "third_party/blink/public/common/input/web_mouse_event.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/layout/fill_layout.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"
#include "url/origin.h"

namespace aven {

class PinnedLinkHoverPreview final : private content::WebContentsDelegate,
                                     private content::WebContentsObserver {
 public:
  bool CanEnterFullscreenModeForTab(content::RenderFrameHost*) override;

  struct Callbacks {
    base::RepeatingCallback<std::optional<int32_t>()> modifier;
    base::RepeatingCallback<bool()> shift_click;
    base::RepeatingCallback<bool(content::WebContents*, bool)> admit;
    base::RepeatingCallback<std::string(const GURL&, const std::string&, bool)>
        resolve;
    base::RepeatingCallback<void(std::string,
                                 base::OnceCallback<void(std::u16string)>)>
        prepare;
    base::RepeatingCallback<Profile*(const std::string&)> profile;
    base::RepeatingCallback<bool(const GURL&,
                                 std::string,
                                 POINT,
                                 std::unique_ptr<content::WebContents>)>
        promote;
  };

  PinnedLinkHoverPreview(HWND owner,
                         void* context,
                         PrivateWindowKey private_key,
                         const PinnedLinkHoverApi& ui,
                         Callbacks callbacks);
  ~PinnedLinkHoverPreview() override;

  void LinkChanged(content::WebContents* source, const GURL& url) {
    if (url.is_empty() && source_.get() != source)
      return;
    if (source_.get() == source && target_url_ == url)
      return;
    Reset(/*animate=*/true);
    if (!source || !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
        url.has_password() || !callbacks_.admit.Run(source, true) ||
        !source->GetPrimaryMainFrame())
      return;
    source_ = source->GetWeakPtr();
    document_ = source->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    url_ = target_url_ = url;
    observed_modifier_ = callbacks_.modifier.Run();
    observed_shift_click_ = callbacks_.shift_click.Run();
    timer_.Start(FROM_HERE, base::Milliseconds(25), this,
                 &PinnedLinkHoverPreview::Tick);
    Tick();
  }

  bool Mouse(content::WebContents* source, const blink::WebMouseEvent& event) {
    using Type = blink::WebInputEvent::Type;
    const bool left =
        event.button == blink::WebPointerProperties::Button::kLeft;
    if (event.GetType() == Type::kMouseUp && swallowed_press_) {
      if (!left) {
        if (press_)
          Reset(/*animate=*/true);
        return false;
      }
      swallowed_press_ = false;
      const auto press = std::exchange(press_, std::nullopt);
      if (!press)
        return true;
      // Each owner's admission check only permits capture by its renderer.
      // ReleaseCapture sends WM_CAPTURECHANGED synchronously. Keep the page
      // passive until we know the same owner and gesture are still valid.
      const unsigned flags = Modifiers(event.GetModifiers());
      const HWND capture = GetCapture();
      if (!WithinPress(event) || !CanPromote(source, *press, flags) ||
          GetCapture() != capture) {
        Reset();
        return true;
      }
      const auto weak = weak_.GetWeakPtr();
      const auto generation = generation_;
      if (capture) {
        const bool released = ReleaseCapture();
        if (!weak || generation_ != generation)
          return true;
        if (!released || GetCapture() || !CanPromote(source, *press, flags)) {
          Reset();
          return true;
        }
      }
      const auto url = url_;
      const auto profile = profile_id_;
      const auto anchor = anchor_;
      auto page = ReleasePage();
      Reset();
      // Ownership moves once. A failed admission destroys the unadopted page.
      if (weak)
        callbacks_.promote.Run(url, profile, anchor, std::move(page));
      return true;
    }
    if (event.GetType() == Type::kMouseDown) {
      POINT point{};
      if (left)
        swallowed_press_ = false;
      if (left && page_ && !redirect_pending_ && source_.get() == source &&
          Current() && GetCursorPos(&point) &&
          HoverPressWithin(point.x - pointer_.x, point.y - pointer_.y,
                           Scale()) &&
          CanExpand(Modifiers(event.GetModifiers()))) {
        press_ = point;
        press_dip_ = event.PositionInScreen();
        swallowed_press_ = true;
        return true;
      }
      Reset();
    } else if (press_ && event.GetType() == Type::kMouseMove) {
      // Blink reports both jitter and drags as moves. Check the queued
      // position too, in case the physical cursor has already returned.
      if (source_.get() != source || !WithinPress(event))
        Reset(/*animate=*/true);
      return true;
    }
    return false;
  }

  void ObserveInput(const MSG& message) {
    if ((message.hwnd == owner_ || IsChild(owner_, message.hwnd)) &&
        (message.message == WM_KEYDOWN || message.message == WM_SYSKEYDOWN)) {
      // A new key starts another gesture; F10 and Alt+Space retain their normal
      // system-menu behavior even while an earlier preview remains visible.
      alt_menu_pending_ = false;
      // Passive dismissal leaves key routing and focus with the owner.
      if (message.wParam == VK_ESCAPE && (dwell_ || key_.window))
        Reset(/*animate=*/true);
    }
  }

  void Validate() {
    if (source_)
      Tick();
    if (retiring_)
      RetireFrame();
  }

  void Reset(bool animate = false) {
    // Cancel expansion immediately, but pair a consumed down with its left
    // release even if a timer, Escape or a link change dismissed the card.
    press_.reset();
    if (animate && key_.window && Current(false) &&
        callbacks_.resolve.Run(url_, profile_id_, false) == profile_id_) {
      CloseRetiring();
      retiring_.emplace();
      auto& tail = *retiring_;
      tail.key = std::exchange(key_, {});
      tail.source = source_;
      tail.document = document_;
      tail.url = url_;
      tail.profile = profile_id_;
      tail.page = std::move(page_);
      if (tail.page)
        tail.page->SetDelegate(nullptr);
      tail.widget = std::move(widget_);
      tail.web = web_;
      tail.input = std::move(input_);
      tail.ax = std::move(ax_);
      tail.started = base::TimeTicks::Now();
      tail.alpha = opacity_;
      tail.offset = offset_;
      retire_timer_.Start(FROM_HERE, base::Milliseconds(16), this,
                          &PinnedLinkHoverPreview::RetireFrame);
      web_ = nullptr;
    }
    ++generation_;
    timer_.Stop();
    dwell_.reset();
    observed_modifier_.reset();
    preparing_ = false;
    Observe(nullptr);
    if (web_)
      web_->SetWebContents(nullptr);
    web_ = nullptr;
    ax_.reset();
    input_.reset();
    widget_.reset();
    if (page_) {
      page_->SetDelegate(nullptr);
      page_.reset();
    }
    if (key_.window)
      ui_->close(std::exchange(key_, {}));
    source_.reset();
    document_ = {};
    url_ = target_url_ = GURL();
    redirects_.clear();
    redirect_pending_ = false;
    profile_id_.clear();
    error_.clear();
  }

 private:
  static LRESULT CALLBACK OwnerProcedure(HWND owner,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR data) {
    auto* self = reinterpret_cast<PinnedLinkHoverPreview*>(data);
    if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_KEYMENU) {
      const bool consumed = std::exchange(self->alt_menu_pending_, false);
      // DefWindowProc enters a modal system-menu loop on bare Alt release.
      // That gesture already opened our preview; keep delivering page input
      // and timers, without swallowing the renderer's key-up event.
      if (!lparam && consumed && GetForegroundWindow() == owner)
        return 0;
      self->Reset();
      self->CloseRetiring();
    } else if (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
      self->alt_menu_pending_ = false;
    } else if (message == WM_NCDESTROY) {
      self->owner_hooked_ = false;
      self->alt_menu_pending_ = false;
      RemoveWindowSubclass(owner, OwnerProcedure, id);
    }
    return DefSubclassProc(owner, message, wparam, lparam);
  }

  static unsigned Modifiers(int flags) {
    using Key = blink::WebInputEvent;
    return ((flags & Key::kShiftKey) ? 1u : 0u) |
           ((flags & Key::kAltKey) ? 2u : 0u) |
           ((flags & Key::kControlKey) ? 4u : 0u) |
           ((flags & Key::kMetaKey) ? 8u : 0u);
  }
  static unsigned ActualModifiers() {
    return ((GetKeyState(VK_SHIFT) & 0x8000) ? 1u : 0u) |
           ((GetKeyState(VK_MENU) & 0x8000) ? 2u : 0u) |
           ((GetKeyState(VK_CONTROL) & 0x8000) ? 4u : 0u) |
           (((GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) & 0x8000) ? 8u : 0u);
  }
  double Scale() const { return GetDpiForWindow(owner_) / 96.0; }
  bool Current(bool pointer = true) const {
    auto* source = source_.get();
    return owner_hooked_ && source && !source->IsBeingDestroyed() &&
           !source->IsCrashed() && document_.AsRenderFrameHostIfValid() &&
           document_.AsRenderFrameHostIfValid() ==
               source->GetPrimaryMainFrame() &&
           callbacks_.admit.Run(source, pointer) && observed_modifier_ &&
           *observed_modifier_ != 4 &&
           callbacks_.modifier.Run() == observed_modifier_ &&
           callbacks_.shift_click.Run() == observed_shift_click_;
  }
  bool CanExpand(unsigned flags) const {
    return observed_modifier_ &&
           HoverCanExpand(*observed_modifier_, flags, observed_shift_click_);
  }
  bool WithinPress(const blink::WebMouseEvent& event) const {
    const auto point = event.PositionInScreen();
    return HoverPressWithin(point.x() - press_dip_.x(),
                            point.y() - press_dip_.y(), 1);
  }
  bool CanPromote(content::WebContents* source,
                  POINT press,
                  unsigned flags) const {
    POINT point{};
    return source_.get() == source && page_ && !page_->IsCrashed() &&
           !redirect_pending_ && !(GetAsyncKeyState(VK_LBUTTON) & 0x8000) &&
           GetCursorPos(&point) &&
           HoverPressWithin(point.x - press.x, point.y - press.y, Scale()) &&
           CanExpand(flags) && Current() &&
           callbacks_.resolve.Run(url_, profile_id_, false) == profile_id_;
  }
  void Tick() {
    if (!Current() || !GetCursorPos(&pointer_) ||
        (press_ && !HoverPressWithin(pointer_.x - press_->x,
                                     pointer_.y - press_->y, Scale()))) {
      Reset(/*animate=*/true);
      return;
    }
    if (!profile_id_.empty() &&
        callbacks_.resolve.Run(url_, profile_id_, false) != profile_id_) {
      Reset();
      return;
    }
    if (key_.window) {
      EnterFrame();
      return;
    }
    if (preparing_)
      return;
    const auto modifier = *observed_modifier_;
    if (!HoverModifierMatches(modifier, ActualModifiers())) {
      dwell_.reset();
      return;
    }
    if ((GetAsyncKeyState(VK_LBUTTON) | GetAsyncKeyState(VK_RBUTTON) |
         GetAsyncKeyState(VK_MBUTTON)) &
        0x8000) {
      dwell_.reset();
      return;
    }
    if (!dwell_) {
      dwell_ = base::TimeTicks::Now();
      return;
    }
    if (base::TimeTicks::Now() - *dwell_ < base::Milliseconds(400))
      return;
    profile_id_ = callbacks_.resolve.Run(url_, {}, true);
    redirects_.emplace(url_.spec(), profile_id_);
    if (profile_id_.empty()) {
      Reset();
      return;
    }
    anchor_ = pointer_;
    if (!OpenCard()) {
      Reset();
      return;
    }
    if (modifier == 1)
      alt_menu_pending_ = true;
    preparing_ = true;
    const auto generation = generation_;
    callbacks_.prepare.Run(profile_id_,
                           base::BindOnce(&PinnedLinkHoverPreview::Prepared,
                                          weak_.GetWeakPtr(), generation));
  }
  bool OpenCard() {
    RECT area{};
    POINT origin{};
    if (!GetClientRect(owner_, &area) || !ClientToScreen(owner_, &origin)) {
      return false;
    }
    const auto bounds =
        LinkHoverPlacement(origin.x, origin.y, area.right, area.bottom,
                           anchor_.x, anchor_.y, Scale());
    if (bounds.width <= 0 || bounds.height <= 0) {
      return false;
    }
    const RECT rect{bounds.x, bounds.y, bounds.x + bounds.width,
                    bounds.y + bounds.height};
    key_ = ui_->open(owner_, context_, private_key_, &rect);
    if (!key_.window)
      return false;
    entered_at_ = base::TimeTicks::Now();
    opacity_ = .4;
    offset_ = gfx::Animation::ShouldRenderRichAnimation()
                  ? static_cast<int>(5 * Scale())
                  : 0;
    return ui_->frame(key_, opacity_, offset_) && Refresh();
  }

  void EnterFrame() {
    if (!key_.window)
      return;
    const auto elapsed =
        (base::TimeTicks::Now() - entered_at_).InMillisecondsF() / 160;
    const double value =
        gfx::CubicBezier(.22, 1, .36, 1).Solve(std::clamp(elapsed, 0.0, 1.0));
    opacity_ = .4 + .6 * value;
    offset_ = gfx::Animation::ShouldRenderRichAnimation()
                  ? static_cast<int>(std::lround(5 * Scale() * (1 - value)))
                  : 0;
    if (!ui_->frame(key_, opacity_, offset_))
      Reset();
  }
  void RetireFrame() {
    if (!retiring_)
      return;
    auto& tail = *retiring_;
    if (!tail.source || !tail.document.AsRenderFrameHostIfValid() ||
        tail.document.AsRenderFrameHostIfValid() !=
            tail.source->GetPrimaryMainFrame() ||
        !callbacks_.admit.Run(tail.source.get(), false) ||
        callbacks_.resolve.Run(tail.url, tail.profile, false) != tail.profile) {
      CloseRetiring();
      return;
    }
    const double elapsed =
        (base::TimeTicks::Now() - tail.started).InMillisecondsF() / 120;
    if (elapsed >= 1) {
      CloseRetiring();
      return;
    }
    const double progress =
        gfx::CubicBezier(0, 0, .58, 1).Solve(std::max(0.0, elapsed));
    const int offset =
        gfx::Animation::ShouldRenderRichAnimation()
            ? static_cast<int>(std::lround(
                  tail.offset + (5 * Scale() - tail.offset) * progress))
            : 0;
    if (!ui_->frame(tail.key, tail.alpha * (1 - progress), offset))
      CloseRetiring();
  }
  void CloseRetiring() {
    retire_timer_.Stop();
    if (!retiring_)
      return;
    auto tail = std::move(*retiring_);
    retiring_.reset();
    if (tail.web)
      tail.web->SetWebContents(nullptr);
    tail.ax.reset();
    tail.input.reset();
    tail.widget.reset();
    tail.page.reset();
    ui_->close(tail.key);
  }

  void Prepared(uint64_t generation, std::u16string error) {
    if (generation_ != generation)
      return;
    preparing_ = false;
    if (!Current() ||
        callbacks_.resolve.Run(url_, profile_id_, false) != profile_id_) {
      Reset();
      return;
    }
    if (!error.empty()) {
      error_ = std::move(error);
      Refresh();
      return;
    }
    auto* profile = callbacks_.profile.Run(profile_id_);
    if (!profile)
      return Reset();
    content::WebContents::CreateParams params(profile);
    params.initially_hidden = true;
    page_ = content::WebContents::Create(params);
    if (!page_ || !ProtectLinkHoverPage(
                      *page_, base::BindRepeating(
                                  [](base::WeakPtr<PinnedLinkHoverPreview> self,
                                     base::WeakPtr<content::WebContents> page,
                                     const GURL& url, bool can_reopen) {
                                    return self && page &&
                                           self->page_.get() == page.get() &&
                                           self->Permits(url, can_reopen);
                                  },
                                  weak_.GetWeakPtr(), page_->GetWeakPtr())))
      return Reset();
    page_->SetDelegate(this);
    page_->SetAudioMuted(true);
    Observe(page_.get());
    input_.emplace(page_->IgnoreInputEvents(std::nullopt));
    widget_ = std::make_unique<views::Widget>();
    views::Widget::InitParams init(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET,
        views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
    init.activatable = views::Widget::InitParams::Activatable::kNo;
    init.bounds = gfx::Rect(1, 1);
    widget_->Init(std::move(init));
    const HWND native = views::HWNDForWidget(widget_.get());
    if (!native ||
        GetWindowThreadProcessId(native, nullptr) != GetCurrentThreadId() ||
        !AreDpiAwarenessContextsEqual(
            GetWindowDpiAwarenessContext(native),
            GetWindowDpiAwarenessContext(key_.window)))
      return Reset();
    SetWindowLongPtrW(native, GWL_STYLE,
                      (GetWindowLongPtrW(native, GWL_STYLE) & ~WS_POPUP) |
                          WS_CHILD | WS_DISABLED);
    SetWindowLongPtrW(native, GWL_EXSTYLE,
                      GetWindowLongPtrW(native, GWL_EXSTYLE) |
                          WS_EX_NOACTIVATE | WS_EX_TRANSPARENT);
    SetLastError(ERROR_SUCCESS);
    if ((!SetParent(native, key_.window) && GetLastError() != ERROR_SUCCESS) ||
        GetParent(native) != key_.window)
      return Reset();
    auto* root = widget_->SetContentsView(std::make_unique<views::View>());
    root->SetLayoutManager(std::make_unique<views::FillLayout>());
    web_ = root->AddChildView(std::make_unique<views::WebView>(profile));
    web_->SetFocusBehavior(views::View::FocusBehavior::NEVER);
    web_->SetWebContents(page_.get());
    ax_ = web_->DisconnectWebContentsAccessibility();
    if (!ax_ || !Refresh())
      return Reset();
    widget_->ShowInactive();
    page_->WasShown();
    content::NavigationController::LoadURLParams load(url_);
    load.transition_type = ui::PAGE_TRANSITION_LINK;
    load.initiator_origin = url::Origin();
    page_->GetController().LoadURLWithParams(load);
  }
  bool Permits(const GURL& url, bool can_reopen) {
    const auto profile =
        Current() && url.SchemeIsHTTPOrHTTPS() && !url.has_username() &&
                !url.has_password()
            ? callbacks_.resolve.Run(url, profile_id_, can_reopen)
            : std::string();
    if (profile == profile_id_ && !profile.empty())
      return true;
    if (!profile.empty() && can_reopen && !redirect_pending_ &&
        redirects_.size() < 20 && !redirects_.contains({url.spec(), profile})) {
      redirect_pending_ = true;
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&PinnedLinkHoverPreview::Reopen, weak_.GetWeakPtr(),
                         generation_, url, profile));
    } else {
      error_ = u"Open this site in its assigned profile before submitting.";
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(
                         [](base::WeakPtr<PinnedLinkHoverPreview> self) {
                           if (self)
                             self->Refresh();
                         },
                         weak_.GetWeakPtr()));
    }
    return false;
  }
  void Reopen(uint64_t generation, GURL url, std::string profile) {
    if (generation != generation_)
      return;
    if (!Current() || callbacks_.resolve.Run(url, profile_id_, true) != profile)
      return Reset();
    // A press on the former page must never adopt its replacement.
    press_.reset();
    redirect_pending_ = false;
    redirects_.emplace(url.spec(), profile);
    ++generation_;
    Observe(nullptr);
    if (web_)
      web_->SetWebContents(nullptr);
    web_ = nullptr;
    ax_.reset();
    input_.reset();
    widget_.reset();
    if (page_)
      page_->SetDelegate(nullptr);
    page_.reset();
    url_ = std::move(url);
    profile_id_ = std::move(profile);
    error_.clear();
    entered_at_ = base::TimeTicks::Now();
    preparing_ = true;
    Refresh();
    callbacks_.prepare.Run(profile_id_,
                           base::BindOnce(&PinnedLinkHoverPreview::Prepared,
                                          weak_.GetWeakPtr(), generation_));
  }
  bool Refresh() {
    if (!key_.window)
      return false;
    const auto title = page_ && !page_->GetTitle().empty()
                           ? page_->GetTitle()
                           : base::UTF8ToUTF16(url_.host());
    RECT viewport{};
    if (!ui_->update(key_, base::as_wcstr(title), base::as_wcstr(error_),
                     !page_ || page_->IsLoading(), &viewport))
      return false;
    if (widget_) {
      const HWND native = views::HWNDForWidget(widget_.get());
      if (!native || !SetWindowPos(native, HWND_TOP, viewport.left,
                                   viewport.top, viewport.right - viewport.left,
                                   viewport.bottom - viewport.top,
                                   SWP_NOACTIVATE | SWP_SHOWWINDOW))
        return false;
      widget_->LayoutRootViewIfNecessary();
      if (!error_.empty())
        ShowWindow(native, SW_HIDE);
    }
    return true;
  }
  std::unique_ptr<content::WebContents> ReleasePage() {
    Observe(nullptr);
    ClearZoom(page_.get());
    if (web_)
      web_->SetWebContents(nullptr);
    web_ = nullptr;
    ax_.reset();
    input_.reset();
    widget_.reset();
    ReleaseLinkHoverPage(*page_);
    page_->SetDelegate(nullptr);
    page_->SetAudioMuted(false);
    return std::move(page_);
  }
  static void ClearZoom(content::WebContents* page) {
    if (auto* frame = page ? page->GetPrimaryMainFrame() : nullptr)
      content::HostZoomMap::Get(frame->GetSiteInstance())
          ->ClearTemporaryZoomLevel(frame->GetGlobalId());
  }
  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes) override;
  void LoadingStateChanged(content::WebContents*, bool) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void RenderFrameDeleted(content::RenderFrameHost* frame) override;
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override;
  bool ShouldResumeRequestsForCreatedWindow() override;
  bool IsContentsActive(content::WebContents*) override;
  void ActivateContents(content::WebContents*) override {}
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents*) override;
  void CanDownload(const GURL&,
                   const std::string&,
                   base::OnceCallback<void(bool)> callback) override;
  content::WebContents* OpenURLFromTab(
      content::WebContents*,
      const content::OpenURLParams&,
      base::OnceCallback<void(content::NavigationHandle&)>) override;
  content::WebContents* AddNewContents(content::WebContents*,
                                       std::unique_ptr<content::WebContents>,
                                       const GURL&,
                                       WindowOpenDisposition,
                                       const blink::mojom::WindowFeatures&,
                                       bool,
                                       bool* blocked) override;
  void RequestMediaAccessPermission(
      content::WebContents*,
      const content::MediaStreamRequest&,
      content::MediaResponseCallback callback) override;
  bool CheckMediaAccessPermission(content::RenderFrameHost*,
                                  const url::Origin&,
                                  blink::mojom::MediaStreamType) override;
  bool IsPictureInPictureEnabled() const override;

  const HWND owner_;
  const raw_ptr<void> context_;
  const PrivateWindowKey private_key_;
  const raw_ptr<const PinnedLinkHoverApi> ui_;
  const Callbacks callbacks_;
  base::WeakPtr<content::WebContents> source_;
  content::WeakDocumentPtr document_;
  GURL url_, target_url_;
  std::set<std::pair<std::string, std::string>> redirects_;
  bool redirect_pending_ = false;
  std::string profile_id_;
  POINT pointer_{}, anchor_{};
  std::optional<POINT> press_;
  gfx::PointF press_dip_;
  bool swallowed_press_ = false, preparing_ = false;
  uint64_t generation_ = 0;
  std::optional<int32_t> observed_modifier_;
  bool observed_shift_click_ = false;
  std::optional<base::TimeTicks> dwell_;
  base::RepeatingTimer timer_, retire_timer_;
  base::TimeTicks entered_at_;
  double opacity_ = 1;
  int offset_ = 0;
  struct Retiring {
    LinkHoverKey key;
    base::WeakPtr<content::WebContents> source;
    content::WeakDocumentPtr document;
    GURL url;
    std::string profile;
    base::TimeTicks started;
    double alpha = 1;
    int offset = 0;
    std::unique_ptr<content::WebContents> page;
    std::unique_ptr<views::Widget> widget;
    raw_ptr<views::WebView> web = nullptr;
    std::optional<content::WebContents::ScopedIgnoreInputEvents> input;
    std::unique_ptr<views::WebView::ScopedAxDisconnectLock> ax;
  };
  std::optional<Retiring> retiring_;
  bool owner_hooked_ = false;
  bool alt_menu_pending_ = false;
  LinkHoverKey key_;
  std::u16string error_;
  std::unique_ptr<content::WebContents> page_;
  std::unique_ptr<views::Widget> widget_;
  raw_ptr<views::WebView> web_ = nullptr;
  std::optional<content::WebContents::ScopedIgnoreInputEvents> input_;
  std::unique_ptr<views::WebView::ScopedAxDisconnectLock> ax_;
  base::WeakPtrFactory<PinnedLinkHoverPreview> weak_{this};
};

inline PinnedLinkHoverPreview::PinnedLinkHoverPreview(
    HWND owner,
    void* context,
    PrivateWindowKey private_key,
    const PinnedLinkHoverApi& ui,
    Callbacks callbacks)
    : owner_(owner),
      context_(context),
      private_key_(private_key),
      ui_(&ui),
      callbacks_(std::move(callbacks)) {
  owner_hooked_ = SetWindowSubclass(owner_, OwnerProcedure,
                                    reinterpret_cast<UINT_PTR>(this),
                                    reinterpret_cast<DWORD_PTR>(this));
}

inline PinnedLinkHoverPreview::~PinnedLinkHoverPreview() {
  if (owner_hooked_)
    RemoveWindowSubclass(owner_, OwnerProcedure,
                         reinterpret_cast<UINT_PTR>(this));
  Reset();
  CloseRetiring();
}

inline void PinnedLinkHoverPreview::NavigationStateChanged(
    content::WebContents*,
    content::InvalidateTypes) {
  Refresh();
}

inline void PinnedLinkHoverPreview::LoadingStateChanged(content::WebContents*,
                                                        bool) {
  Refresh();
}

inline void PinnedLinkHoverPreview::DidFinishNavigation(
    content::NavigationHandle* navigation) {
  if (navigation->IsInPrimaryMainFrame() && navigation->HasCommitted()) {
    if (navigation->IsErrorPage()) {
      error_ = u"This page could not be loaded.";
    } else if (!navigation->IsSameDocument()) {
      auto* frame = navigation->GetRenderFrameHost();
      content::HostZoomMap::Get(frame->GetSiteInstance())
          ->SetTemporaryZoomLevel(frame->GetGlobalId(),
                                  blink::ZoomFactorToZoomLevel(0.4));
    }
    Refresh();
  }
}

inline void PinnedLinkHoverPreview::RenderFrameDeleted(
    content::RenderFrameHost* frame) {
  if (!frame->GetParent())
    content::HostZoomMap::Get(frame->GetSiteInstance())
        ->ClearTemporaryZoomLevel(frame->GetGlobalId());
}

inline void PinnedLinkHoverPreview::PrimaryMainFrameRenderProcessGone(
    base::TerminationStatus) {
  error_ = u"This preview stopped working.";
  Refresh();
}

inline bool PinnedLinkHoverPreview::ShouldResumeRequestsForCreatedWindow() {
  return false;
}

inline bool PinnedLinkHoverPreview::IsContentsActive(content::WebContents*) {
  return false;
}

inline content::JavaScriptDialogManager*
PinnedLinkHoverPreview::GetJavaScriptDialogManager(content::WebContents*) {
  return nullptr;
}

inline void PinnedLinkHoverPreview::CanDownload(
    const GURL&,
    const std::string&,
    base::OnceCallback<void(bool)> callback) {
  std::move(callback).Run(false);
}

inline content::WebContents* PinnedLinkHoverPreview::OpenURLFromTab(
    content::WebContents*,
    const content::OpenURLParams&,
    base::OnceCallback<void(content::NavigationHandle&)>) {
  return nullptr;
}

inline content::WebContents* PinnedLinkHoverPreview::AddNewContents(
    content::WebContents*,
    std::unique_ptr<content::WebContents>,
    const GURL&,
    WindowOpenDisposition,
    const blink::mojom::WindowFeatures&,
    bool,
    bool* blocked) {
  if (blocked)
    *blocked = true;
  return nullptr;
}

inline void PinnedLinkHoverPreview::RequestMediaAccessPermission(
    content::WebContents*,
    const content::MediaStreamRequest&,
    content::MediaResponseCallback callback) {
  std::move(callback).Run(
      {}, blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
}

inline bool PinnedLinkHoverPreview::CheckMediaAccessPermission(
    content::RenderFrameHost*,
    const url::Origin&,
    blink::mojom::MediaStreamType) {
  return false;
}

inline bool PinnedLinkHoverPreview::IsPictureInPictureEnabled() const {
  return false;
}

inline bool PinnedLinkHoverPreview::CanEnterFullscreenModeForTab(
    content::RenderFrameHost*) {
  return false;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_LINK_HOVER_PREVIEW_H_
