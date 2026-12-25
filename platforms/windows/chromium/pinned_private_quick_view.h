#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_QUICK_VIEW_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_QUICK_VIEW_H_

#include "aven_desktop/page_loading_badge.h"
#include "aven_desktop/pinned_private_page.h"
#include "aven_desktop/link_hover_bridge.h"
#include "aven_desktop/settings_shortcut_icon_bridge.h"
#include "base/uuid.h"
#include "base/strings/string_util.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "components/javascript_dialogs/app_modal_dialog_manager.h"
#include "ui/compositor/layer.h"

namespace aven {

// Both regular and private Quick View host the renderer independently of
// promotion. Keep an accessible fallback only when it cannot show the failure.
inline std::u16string PinnedQuickViewStatus(content::WebContents* page,
                                            const std::u16string& status,
                                            bool attached) {
  if (!status.empty() || !page)
    return status;
  auto* frame = page->GetPrimaryMainFrame();
  if (page->IsCrashed() || (frame && frame->IsErrorDocument() &&
                            (!attached || !frame->IsRenderFrameLive() ||
                             !page->GetRenderWidgetHostView())))
    return u"This preview could not load the page.";
  return {};
}

// The motion type is the regular client's existing 240 ms timeline. Keeping it
// dependent here avoids moving or copying that shared implementation.
template <typename Motion>
class PinnedPrivateQuickView final : private content::WebContentsDelegate,
                                     private content::WebContentsObserver {
 public:
  bool CanEnterFullscreenModeForTab(content::RenderFrameHost*) override;

  using CoreAction = base::RepeatingCallback<std::string(int32_t,
                                                         const std::string&,
                                                         const std::string&,
                                                         const std::string&,
                                                         const GURL&,
                                                         std::u16string_view)>;
  struct Callbacks {
    base::RepeatingCallback<PinnedPrivatePage*()> owner;
    base::RepeatingCallback<bool(const GURL&)> permits;
    CoreAction action;
    base::RepeatingClosure retired;
    base::RepeatingCallback<std::optional<std::string>(const std::string&,
                                                       const std::string&)>
        application_quit_stamp;
  };
  PinnedPrivateQuickView(PrivateWindowKey owner,
                         void* context,
                         const PinnedLinkHoverApi& ui,
                         Callbacks callbacks)
      : owner_(owner),
        context_(context),
        ui_(&ui),
        callbacks_(std::move(callbacks)) {}
  ~PinnedPrivateQuickView() override { Retire(); }

  bool open() const { return key_.window != nullptr; }
  bool Owns(PinnedQuickViewKey key) const {
    return open() && key.owner == key_.owner && key.window == key_.window &&
           key.generation == key_.generation;
  }
  bool Open(std::unique_ptr<content::WebContents> page,
            const GURL& url,
            PinnedQuickViewCallbacks requests,
            POINT anchor) {
    auto* owner = callbacks_.owner.Run();
    if (open() || !owner || !page || !ui_->open_private_quick_view ||
        !ui_->private_quick_view || !ui_->private_quick_view_motion)
      return false;
    source_ = owner->RecentTabsPage();
    source_widget_ = owner->RecentTabsWidget();
    const auto source_id = owner->HoverSourceID();
    if (!source_ || !source_widget_ || !source_id ||
        !owner->CanHover(source_.get()) ||
        page->GetBrowserContext() != source_->GetBrowserContext())
      return false;
    if (GetAsyncKeyState(VK_LBUTTON) & 0x8000)
      return false;
    const HWND viewport = views::HWNDForWidget(source_widget_.get());
    const HWND capture = GetCapture();
    if (capture && capture != viewport && !IsChild(viewport, capture))
      return false;
    if (capture && (!ReleaseCapture() || GetCapture()))
      return false;
    document_ = source_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    source_id_ = base::ToUpperASCII(source_id->AsLowercaseString());
    instance_ =
        base::ToUpperASCII(base::Uuid::GenerateRandomV4().AsLowercaseString());
    id_ = callbacks_.action.Run(0, source_id_, instance_, {}, GURL(), {});
    if (id_.empty())
      return false;
    page_ = std::move(page);
    page_->SetDelegate(this);
    Observe(page_.get());
    if (!ProtectPinnedPrivatePage(
            *page_, base::BindRepeating(
                        [](base::WeakPtr<PinnedPrivateQuickView> self,
                           const GURL& url) {
                          return self && self->Current() &&
                                 self->callbacks_.permits.Run(url);
                        },
                        weak_.GetWeakPtr())))
      return Failed();
    source_viewport_ = views::HWNDForWidget(source_widget_.get());
    if (!SourceBounds(&source_bounds_))
      return Failed();
    key_ = ui_->open_private_quick_view(owner_, context_, requests,
                                        &source_bounds_, &anchor);
    if (!key_.window)
      return Failed();
    owner->SetRecentTabsPresented(true);
    source_input_ = owner->HoldLibraryInput();
    source_ax_ = owner->HoldRecentTabsAccessibility();
    if (source_input_.empty() || source_ax_.empty())
      return Failed();
    source_enabled_ = IsWindowEnabled(source_viewport_) != FALSE;
    EnableWindow(source_viewport_, FALSE);
    source_layer_ = source_widget_->GetNativeWindow()->layer();
    if (!source_layer_)
      return Failed();
    source_transform_ = source_layer_->transform();
    source_opacity_ = source_layer_->opacity();
    source_layer_saved_ = true;
    widget_ = std::make_unique<views::Widget>();
    views::Widget::InitParams init(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET,
        views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
    init.bounds = gfx::Rect(1, 1);
    init.opacity = views::Widget::InitParams::WindowOpacity::kTranslucent;
    const auto init_lifetime = weak_.GetWeakPtr();
    widget_->Init(std::move(init));
    if (!init_lifetime)
      return false;
    if (!widget_ || widget_->IsClosed())
      return Failed();
    widget_->SetVisibilityAnimationTransition(views::Widget::ANIMATE_NONE);
    if (!init_lifetime)
      return false;
    if (!widget_ || widget_->IsClosed())
      return Failed();
    const HWND native = views::HWNDForWidget(widget_.get());
    if (!native || !AreDpiAwarenessContextsEqual(
                       GetWindowDpiAwarenessContext(native),
                       GetWindowDpiAwarenessContext(key_.window)))
      return Failed();
    SetWindowLongPtrW(
        native, GWL_STYLE,
        (GetWindowLongPtrW(native, GWL_STYLE) & ~WS_POPUP) | WS_CHILD);
    SetLastError(ERROR_SUCCESS);
    if ((!SetParent(native, key_.window) && GetLastError() != ERROR_SUCCESS) ||
        GetParent(native) != key_.window)
      return Failed();
    auto* root = widget_->SetContentsView(std::make_unique<views::View>());
    root->SetLayoutManager(std::make_unique<views::FillLayout>());
    web_ = root->AddChildView(std::make_unique<views::WebView>(
        Profile::FromBrowserContext(page_->GetBrowserContext())));
    PageLoadingBadge::Install(*web_);
    web_->SetWebContents(page_.get());
    preview_opacity_ = widget_->GetNativeWindow()->layer()->opacity();
    preview_input_.emplace(page_->IgnoreInputEvents(std::nullopt));
    preview_ax_ = web_->DisconnectWebContentsAccessibility();
    EnableWindow(native, FALSE);
    if (!Layout())
      return Failed();
    const auto weak = weak_.GetWeakPtr();
    motion_ = std::make_shared<Motion>(base::BindRepeating(
        [](base::WeakPtr<PinnedPrivateQuickView> self, double progress,
           bool spatial) { return self && self->Frame(progress, spatial); },
        weak));
    Refresh();
    if (!weak || !open())
      return false;
    motion_->To(true, base::BindOnce(&PinnedPrivateQuickView::Entered, weak));
    return true;
  }

  ShortcutRouteKey ApplicationQuitSource() const {
    return {key_.window, key_.owner, context_, key_.generation, 6};
  }
  bool ApplicationQuitStateChanged(PreparedCloseKey key, bool pending) {
    if (!key || (application_hold_key_ && application_hold_key_ != key))
      return false;
    const auto weak = weak_.GetWeakPtr();
    if (pending) {
      if (application_hold_key_)
        return true;
      if (!open() || !Current() || !revealed_ || checking_ || closing_ ||
          staging_ || retiring_ || !web_ || !widget_)
        return false;
      application_hold_key_ = key;
      application_input_.emplace(page_->IgnoreInputEvents(std::nullopt));
      application_ax_ = web_->DisconnectWebContentsAccessibility();
      if (!application_ax_ ||
          !ui_->private_quick_view->prompt(context_, key_, true) || !weak)
        return false;
      return true;
    }
    if (!application_hold_key_)
      return true;
    if (open())
      ui_->private_quick_view->prompt(context_, key_, false);
    if (!weak)
      return false;
    application_hold_key_ = {};
    application_ax_.reset();
    application_input_.reset();
    return true;
  }
  bool PrepareClose(PreparedCloseKey key,
                    base::OnceCallback<void(bool)> ready) {
    if (!key || !ready || application_close_ || application_hold_key_ != key ||
        !Current() || checking_ || closing_ || staging_ || retiring_ ||
        !callbacks_.application_quit_stamp)
      return false;
    const auto weak = weak_.GetWeakPtr();
    const auto stamp = callbacks_.application_quit_stamp.Run(id_, instance_);
    if (!weak || !stamp || !page_ || !page_->GetPrimaryMainFrame() ||
        page_->GetController().GetPendingEntry())
      return false;
    ApplicationClose prepared;
    prepared.key = key;
    prepared.stamp = *stamp;
    prepared.document = page_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    prepared.url = page_->GetLastCommittedURL();
    prepared.profile = page_->GetBrowserContext();
    prepared.ready = std::move(ready);
    application_close_ = std::move(prepared);
    checking_ = true;
    if (page_->NeedToFireBeforeUnload() ||
        DevToolsWindow::NeedsToInterceptBeforeUnload(page_.get())) {
      if (!DevToolsWindow::InterceptPageBeforeUnload(page_.get()))
        page_->DispatchBeforeUnload(false);
    } else
      ApplicationCloseReady(true);
    return true;
  }
  bool ValidatePreparedClose(PreparedCloseKey key) const {
    if (!key || !application_close_ || application_close_->key != key ||
        !application_close_->prepared || application_close_->committing ||
        application_hold_key_ != key || !checking_ || closing_ || !Current() ||
        !page_ || page_->GetBrowserContext() != application_close_->profile ||
        page_->GetPrimaryMainFrame() !=
            application_close_->document.AsRenderFrameHostIfValid() ||
        page_->GetLastCommittedURL() != application_close_->url ||
        page_->GetController().GetPendingEntry())
      return false;
    const auto weak =
        const_cast<PinnedPrivateQuickView*>(this)->weak_.GetWeakPtr();
    const auto stamp = callbacks_.application_quit_stamp.Run(id_, instance_);
    return weak && application_close_ && application_close_->key == key &&
           stamp && *stamp == application_close_->stamp;
  }
  bool CancelPreparedClose(PreparedCloseKey key) {
    if (!application_close_ || application_close_->key != key ||
        application_close_->committing || closing_)
      return false;
    auto ready = std::move(application_close_->ready);
    application_close_.reset();
    checking_ = false;
    // The keyed global hold restores the shell only after every owner is back.
    if (ready)
      std::move(ready).Run(false);
    return true;
  }
  bool CommitPreparedClose(PreparedCloseKey key,
                           base::OnceCallback<void(bool)> retired) {
    if (!retired || !ValidatePreparedClose(key))
      return false;
    const auto weak = weak_.GetWeakPtr();
    close_token_ = callbacks_.action.Run(1, id_, instance_, {}, GURL(), {});
    if (!weak)
      return false;
    if (close_token_.empty()) {
      error_ = u"Could not close this preview. Try again.";
      Refresh();
      return false;
    }
    application_close_->committing = true;
    application_close_->retired = std::move(retired);
    close_document_ = application_close_->document;
    Exit();
    return true;
  }

  void Close(base::OnceClosure after = {}) {
    if (application_failed_ && closing_ && page_) {
      after_close_ = std::move(after);
      CloseContents(page_.get());
      return;
    }
    if (application_hold_key_)
      return;
    if (!open() || closing_ || checking_ || !OwnsPreview())
      return;
    after_close_ = std::move(after);
    close_token_ = callbacks_.action.Run(1, id_, instance_, {}, GURL(), {});
    if (close_token_.empty()) {
      error_ = u"Could not close this preview. Try again.";
      Refresh();
      return;
    }
    close_document_ = page_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    checking_ = true;
    if (page_->NeedToFireBeforeUnload() ||
        DevToolsWindow::NeedsToInterceptBeforeUnload(page_.get())) {
      const auto weak = weak_.GetWeakPtr();
      const bool shown = ui_->private_quick_view->prompt(context_, key_, true);
      if (!weak)
        return;
      if (!shown) {
        CancelClose();
        return;
      }
      if (!DevToolsWindow::InterceptPageBeforeUnload(page_.get()))
        page_->DispatchBeforeUnload(false);
    } else {
      Exit();
    }
  }

  void Promote() {
    if (application_hold_key_ || application_close_)
      return;
    if (core_retired_ && adopting_page_) {
      FinishPromotion();
      return;
    }
    if (!open() || checking_ || closing_ || !Current() || !page_ ||
        !ReadyForPromotion(page_.get()) ||
        !callbacks_.permits.Run(page_->GetLastCommittedURL()) || !widget_ ||
        !web_)
      return;
    auto* owner = callbacks_.owner.Run();
    if (!owner || !owner->OwnsHoverSource(source_.get(), document_))
      return;
    const auto weak = weak_.GetWeakPtr();
    const auto live = page_->GetWeakPtr();
    const auto live_document =
        page_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    const auto address = page_->GetLastCommittedURL();
    const auto title = page_->GetTitle();
    const auto id = base::Uuid::ParseCaseInsensitive(id_);
    preview_input_.emplace(page_->IgnoreInputEvents(std::nullopt));
    preview_ax_ = web_->DisconnectWebContentsAccessibility();
    EnableWindow(views::HWNDForWidget(widget_.get()), FALSE);
    web_->SetWebContents(nullptr);
    if (!weak)
      return;
    const auto rollback = [&] {
      auto* owner = callbacks_.owner.Run();
      if (!weak || !owner)
        return;
      if (!page_) {
        owner->RollbackHoverPage(
            id, this,
            base::BindRepeating(
                [](base::WeakPtr<PinnedPrivateQuickView> self,
                   const GURL& url) {
                  return self && self->Current() &&
                         self->callbacks_.permits.Run(url);
                },
                weak),
            page_);
      }
      if (!weak || !page_ || page_.get() != live.get() || !widget_ || !web_ ||
          live_document.AsRenderFrameHostIfValid() !=
              page_->GetPrimaryMainFrame())
        return;
      web_->SetWebContents(page_.get());
      if (!weak)
        return;
      widget_->LayoutRootViewIfNecessary();
      if (!weak)
        return;
      preview_input_.reset();
      preview_ax_.reset();
      EnableWindow(views::HWNDForWidget(widget_.get()), TRUE);
      Refresh();
      if (weak)
        Focus();
    };
    staging_ = true;
    const bool staged = owner->StageHoverPage(id, page_, this);
    if (!weak)
      return;
    if (!staged) {
      staging_ = false;
      error_ = u"The private preview could not be attached. Try again.";
      rollback();
      return;
    }
    const auto adopted =
        callbacks_.action.Run(5, id_, instance_, {}, address, title);
    if (!weak)
      return;
    if (adopted != id_) {
      staging_ = false;
      error_ = u"Could not open this preview as a private tab.";
      rollback();
      return;
    }
    core_retired_ = true;
    staging_ = false;
    adopting_page_ = live;
    Observe(nullptr);
    FinishPromotion();
  }

  void Validate() {
    if (!open() || core_retired_ || staging_)
      return;
    if (!Current()) {
      if (!OwnsPreview()) {
        Retire();
      } else if (!source_retirement_requested_) {
        source_retirement_requested_ = true;
        error_ = u"The source page changed. Close this preview when ready.";
        Close();
      }
    }
  }

 private:
  void FinishPromotion() {
    auto* owner = callbacks_.owner.Run();
    if (!owner || !adopting_page_)
      return;
    const auto weak = weak_.GetWeakPtr();
    const bool committed = owner->CommitHoverPage(
        base::Uuid::ParseCaseInsensitive(id_), adopting_page_.get());
    if (!weak)
      return;
    if (!committed) {
      // Core has committed and Native owns every page. Release the modal and
      // use the owner's existing projection failure/normal-window-close path.
      const auto owner_getter = callbacks_.owner;
      const auto retired = callbacks_.retired;
      Retire(false);
      if (auto* current = owner_getter.Run())
        current->ShowHoverPublicationFailure();
      retired.Run();
      return;
    }
    const auto selected = adopting_page_;
    const auto document = selected->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    const auto owner_getter = callbacks_.owner;
    const auto retired = callbacks_.retired;
    Retire(false);
    if (auto* current = owner_getter.Run()) {
      if (auto widget = current->RecentTabsWidget())
        widget->LayoutRootViewIfNecessary();
      if (auto* live_owner = owner_getter.Run())
        live_owner->FocusAfterRecentTabs(selected, document);
    }
    retired.Run();
  }
  bool OwnsPreview() const {
    auto* owner = callbacks_.owner.Run();
    return owner && owner->HoverOwner() == owner_ && page_ && source_ &&
           page_->GetBrowserContext() == source_->GetBrowserContext() &&
           IsPinnedPrivateBrowserContext(page_->GetBrowserContext()) &&
           !page_->IsBeingDestroyed();
  }
  bool Current() const {
    auto* owner = callbacks_.owner.Run();
    if (application_hold_key_ && owner && owner->HoverOwner() == owner_ &&
        source_ && source_widget_ && !source_widget_->IsClosed() && page_ &&
        !page_->IsBeingDestroyed() &&
        page_->GetBrowserContext() == source_->GetBrowserContext() &&
        IsPinnedPrivateBrowserContext(page_->GetBrowserContext()))
      return owner->OwnsHoverSource(source_.get(), document_) ||
             owner->OwnsPreparedHoverSource(source_.get(), document_,
                                            application_hold_key_);
    return owner && owner->HoverOwner() == owner_ && source_ &&
           source_widget_ && !source_widget_->IsClosed() &&
           owner->OwnsHoverSource(source_.get(), document_) && page_ &&
           page_->GetBrowserContext() == source_->GetBrowserContext() &&
           IsPinnedPrivateBrowserContext(page_->GetBrowserContext()) &&
           !page_->IsBeingDestroyed();
  }
  bool SourceBounds(RECT* bounds) const {
    auto* owner = callbacks_.owner.Run();
    if (!owner || owner->HoverOwner() != owner_ || !source_widget_ ||
        source_widget_->IsClosed() ||
        owner->RecentTabsWidget().get() != source_widget_.get() || !bounds)
      return false;
    const auto pane = application_hold_key_ && owner->OwnsPreparedHoverSource(
                                                   source_.get(), document_,
                                                   application_hold_key_)
                          ? owner->HoverSourceBounds(source_.get(), document_,
                                                     &application_hold_key_)
                          : owner->HoverSourceBounds(source_.get(), document_);
    if (!pane)
      return false;
    *bounds = *pane;
    return true;
  }
  bool Layout() {
    RECT source{}, viewport{};
    if (!Current() || !SourceBounds(&source) ||
        !ui_->private_quick_view->layout(context_, key_, &source, &viewport))
      return false;
    source_bounds_ = source;
    const HWND native = views::HWNDForWidget(widget_.get());
    return native && GetParent(native) == key_.window &&
           SetWindowPos(native, HWND_TOP, viewport.left, viewport.top,
                        viewport.right - viewport.left,
                        viewport.bottom - viewport.top,
                        SWP_NOACTIVATE) != FALSE;
  }
  static gfx::Transform Scaled(const gfx::Transform& original,
                               const gfx::Size& size,
                               double scale) {
    gfx::Transform result;
    result.Translate(size.width() / 2.0, size.height() / 2.0);
    result.Scale(scale, scale);
    result.Translate(-size.width() / 2.0, -size.height() / 2.0);
    result.PreConcat(original);
    return result;
  }
  bool Frame(double progress, bool spatial) {
    if (!open() || !(closing_ ? OwnsPreview() : Current()) || !widget_ ||
        !source_layer_saved_)
      return false;
    const auto weak = weak_.GetWeakPtr();
    if (source_widget_->GetNativeWindow()->layer() != source_layer_)
      return false;
    source_layer_->SetTransform(Scaled(
        source_transform_, source_widget_->GetNativeWindow()->bounds().size(),
        spatial ? 1 - .04 * progress : 1));
    if (!weak || !Current())
      return false;
    source_layer_->SetOpacity(source_opacity_ * (1 - .4 * progress));
    if (!weak || !Current())
      return false;
    auto* layer = widget_->GetNativeWindow()->layer();
    if (revealed_ && layer) {
      layer->SetTransform(Scaled(gfx::Transform(),
                                 widget_->GetNativeWindow()->bounds().size(),
                                 spatial ? .08 + .92 * progress : 1));
      if (!weak || !Current())
        return false;
      layer->SetOpacity(preview_opacity_ * progress);
      if (!weak || !Current())
        return false;
    }
    return ui_->private_quick_view_motion->frame(
        context_, key_,
        {progress, spatial, revealed_, revealed_ && !checking_ && !closing_});
  }
  void Entered() {
    if (!Current() || closing_ || checking_ || !Layout())
      return;
    revealed_ = true;
    Frame(1, false);
    preview_input_.reset();
    preview_ax_.reset();
    EnableWindow(views::HWNDForWidget(widget_.get()), TRUE);
    widget_->Show();
    page_->WasShown();
    Focus();
  }
  void Focus() {
    if (!OwnsPreview() || !revealed_ || checking_ || closing_ || !widget_ ||
        !IsWindowVisible(key_.window) || !IsWindowEnabled(key_.window) ||
        GetForegroundWindow() != key_.window)
      return;
    const HWND native = views::HWNDForWidget(widget_.get());
    if (GetParent(native) != key_.window)
      return;
    web_->RequestFocus();
    if (OwnsPreview() && GetForegroundWindow() == key_.window)
      page_->Focus();
  }
  void CancelClose() {
    if (application_close_ && !application_close_->committing) {
      CancelPreparedClose(application_close_->key);
      return;
    }
    if (!checking_)
      return;
    callbacks_.action.Run(2, id_, instance_, close_token_, GURL(), {});
    close_token_.clear();
    checking_ = false;
    after_close_.Reset();
    if (open())
      ui_->private_quick_view->prompt(context_, key_, false);
    if (Current())
      Entered();
    else if (revealed_)
      Focus();
    Refresh();
    if (application_close_ && application_close_->committing) {
      auto failed = std::move(application_close_->retired);
      application_close_.reset();
      if (failed)
        std::move(failed).Run(false);
    }
  }
  void Exit() {
    if (!checking_ || !OwnsPreview() ||
        close_document_.AsRenderFrameHostIfValid() !=
            page_->GetPrimaryMainFrame() ||
        page_->GetController().GetPendingEntry()) {
      CancelClose();
      return;
    }
    checking_ = false;
    closing_ = true;
    ui_->private_quick_view->prompt(context_, key_, false);
    preview_input_.emplace(page_->IgnoreInputEvents(std::nullopt));
    preview_ax_ = web_->DisconnectWebContentsAccessibility();
    EnableWindow(views::HWNDForWidget(widget_.get()), FALSE);
    motion_->To(false, base::BindOnce(
                           [](base::WeakPtr<PinnedPrivateQuickView> self) {
                             if (self && self->OwnsPreview() && self->closing_)
                               self->page_->ClosePage();
                           },
                           weak_.GetWeakPtr()));
  }
  bool Failed() {
    Retire();
    return false;
  }
  void Retire(bool notify = true) {
    if (application_close_) {
      auto ready = std::move(application_close_->ready);
      auto retired = std::move(application_close_->retired);
      application_close_.reset();
      if (ready)
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, base::BindOnce(std::move(ready), false));
      if (retired)
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, base::BindOnce(std::move(retired), false));
    }
    if (retiring_)
      return;
    retiring_ = true;
    const bool had_session = !id_.empty();
    weak_.InvalidateWeakPtrs();
    const auto lifetime = weak_.GetWeakPtr();
    const auto retired = callbacks_.retired;
    if (motion_)
      motion_->Cancel();
    motion_.reset();
    Observe(nullptr);
    if (web_)
      web_->SetWebContents(nullptr);
    web_ = nullptr;
    preview_ax_.reset();
    preview_input_.reset();
    widget_.reset();
    if (page_) {
      page_->SetDelegate(nullptr);
      page_.reset();
    }
    if (!core_retired_ && !id_.empty()) {
      if (!close_token_.empty())
        callbacks_.action.Run(2, id_, instance_, close_token_, GURL(), {});
      callbacks_.action.Run(4, id_, instance_, {}, GURL(), {});
    }
    id_.clear();
    if (source_layer_saved_ && source_widget_ && !source_widget_->IsClosed() &&
        source_widget_->GetNativeWindow()->layer() == source_layer_) {
      source_layer_->SetTransform(source_transform_);
      if (!lifetime)
        return;
      if (source_widget_ && !source_widget_->IsClosed() &&
          source_widget_->GetNativeWindow()->layer() == source_layer_)
        source_layer_->SetOpacity(source_opacity_);
      if (!lifetime)
        return;
    }
    source_layer_saved_ = false;
    if (source_widget_ && !source_widget_->IsClosed() &&
        views::HWNDForWidget(source_widget_.get()) == source_viewport_)
      EnableWindow(source_viewport_, source_enabled_);
    source_input_.clear();
    source_ax_.clear();
    if (key_.window)
      ui_->private_quick_view->close(context_, std::exchange(key_, {}));
    if (!lifetime)
      return;
    if (auto* owner = callbacks_.owner.Run())
      owner->SetRecentTabsPresented(false);
    if (!lifetime)
      return;
    retiring_ = false;
    if (notify && had_session)
      retired.Run();
  }
  static bool ReadyForPromotion(content::WebContents* page) {
    auto* frame = page->GetPrimaryMainFrame();
    return frame && frame->IsRenderFrameLive() && !frame->IsErrorDocument() &&
           !page->IsCrashed() && !page->IsLoading() &&
           !page->GetController().GetPendingEntry() &&
           page->IsDocumentOnLoadCompletedInPrimaryMainFrame();
  }
  void Refresh() {
    auto* page = page_ ? page_.get() : adopting_page_.get();
    if (!open() || !page)
      return;
    const auto status =
        PinnedQuickViewStatus(page, error_,
                              widget_ && !widget_->IsClosed() && web_ &&
                                  web_->web_contents() == page);
    ui_->private_quick_view->update(
        context_, key_,
        {base::as_wcstr(base::UTF8ToUTF16(page->GetVisibleURL().host())),
         base::as_wcstr(status),
         !checking_ && !closing_ && ReadyForPromotion(page)});
  }
  using content::WebContentsObserver::BeforeUnloadFired;
  void BeforeUnloadFired(content::WebContents* page,
                         bool proceed,
                         bool* fire) override {
    *fire = false;
    if (application_close_ && !application_close_->committing &&
        page == page_.get()) {
      DevToolsWindow::OnPageCloseCanceled(page);
      ApplicationCloseReady(proceed);
      return;
    }
    if (page != page_.get() || !checking_)
      return;
    if (proceed)
      Exit();
    else
      CancelClose();
  }
  void CloseContents(content::WebContents* page) override {
    if (page != page_.get())
      return;
    if (!closing_) {
      Close();
      return;
    }
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<PinnedPrivateQuickView> self) {
              if (!self || !self->closing_)
                return;
              if (self->callbacks_.action
                      .Run(3, self->id_, self->instance_, self->close_token_,
                           GURL(), {})
                      .empty()) {
                self->error_ = u"The private preview could not finish closing.";
                self->Refresh();
                if (self->application_close_ &&
                    self->application_close_->committing) {
                  self->application_failed_ = true;
                  auto failed = std::move(self->application_close_->retired);
                  self->application_close_.reset();
                  if (failed)
                    std::move(failed).Run(false);
                }
                return;
              }
              self->core_retired_ = true;
              const auto source = self->source_;
              const auto document = self->document_;
              auto after = std::move(self->after_close_);
              // Retire invalidates self. Resolve the live owner
              // independently.
              const auto owner_getter = self->callbacks_.owner;
              const auto retired = self->callbacks_.retired;
              auto application_retired =
                  self->application_close_
                      ? std::move(self->application_close_->retired)
                      : base::OnceCallback<void(bool)>();
              self->application_close_.reset();
              self->Retire(false);
              if (application_retired) {
                retired.Run();
                std::move(application_retired).Run(true);
                return;
              }
              if (auto* owner = owner_getter.Run())
                owner->FocusAfterRecentTabs(source, document);
              retired.Run();
              if (after)
                std::move(after).Run();
            },
            weak_.GetWeakPtr()));
  }
  bool HandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent& event) override {
    using Key = blink::WebInputEvent;
    if (event.GetType() != Key::Type::kRawKeyDown ||
        (event.GetModifiers() & Key::kIsComposing))
      return false;
    const int modifiers = event.GetModifiers() & Key::kKeyModifiers;
    if ((event.windows_key_code == ui::VKEY_ESCAPE && !modifiers) ||
        (event.windows_key_code == ui::VKEY_W &&
         modifiers == Key::kControlKey)) {
      if (!(event.GetModifiers() & Key::kIsAutoRepeat))
        Close();
      return true;
    }
    return false;
  }
  bool ShouldResumeRequestsForCreatedWindow() override { return false; }
  bool IsContentsActive(content::WebContents* page) override {
    return open() && page == page_.get();
  }
  void ActivateContents(content::WebContents*) override { Focus(); }
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents*) override {
    return javascript_dialogs::AppModalDialogManager::GetInstance();
  }
  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override {
    if (!Current() || source != page_.get() || checking_ || closing_ ||
        params.disposition != WindowOpenDisposition::kCurrentTab ||
        !callbacks_.permits.Run(params.url))
      return nullptr;
    auto navigation = page_->GetController().LoadURLWithParams(
        content::NavigationController::LoadURLParams(params));
    if (callback && navigation)
      std::move(callback).Run(*navigation);
    return page_.get();
  }
  content::WebContents* AddNewContents(content::WebContents*,
                                       std::unique_ptr<content::WebContents>,
                                       const GURL&,
                                       WindowOpenDisposition,
                                       const blink::mojom::WindowFeatures&,
                                       bool,
                                       bool* blocked) override {
    if (blocked)
      *blocked = true;
    return nullptr;
  }
  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes) override {
    Refresh();
  }
  void LoadingStateChanged(content::WebContents*, bool) override { Refresh(); }

  struct ApplicationClose {
    PreparedCloseKey key;
    std::string stamp;
    content::WeakDocumentPtr document;
    GURL url;
    raw_ptr<content::BrowserContext> profile = nullptr;
    base::OnceCallback<void(bool)> ready, retired;
    bool prepared = false, committing = false;
  };
  void ApplicationCloseReady(bool approved) {
    if (!application_close_ || application_close_->committing)
      return;
    const auto key = application_close_->key;
    approved = approved && Current() && page_ &&
               page_->GetPrimaryMainFrame() ==
                   application_close_->document.AsRenderFrameHostIfValid() &&
               !page_->GetController().GetPendingEntry();
    if (!approved) {
      CancelPreparedClose(key);
      return;
    }
    const auto weak = weak_.GetWeakPtr();
    const auto stamp = callbacks_.application_quit_stamp.Run(id_, instance_);
    if (!weak || !application_close_ || application_close_->key != key)
      return;
    if (!stamp || *stamp != application_close_->stamp) {
      CancelPreparedClose(key);
      return;
    }
    application_close_->prepared = true;
    auto ready = std::move(application_close_->ready);
    if (ready)
      std::move(ready).Run(true);
  }
  PreparedCloseKey application_hold_key_;
  std::optional<ApplicationClose> application_close_;
  std::optional<content::WebContents::ScopedIgnoreInputEvents>
      application_input_;
  std::unique_ptr<views::WebView::ScopedAxDisconnectLock> application_ax_;
  bool application_failed_ = false;
  const PrivateWindowKey owner_;
  const raw_ptr<void> context_;
  const raw_ptr<const PinnedLinkHoverApi> ui_;
  const Callbacks callbacks_;
  PinnedQuickViewKey key_{};
  std::string source_id_, id_, instance_, close_token_;
  base::WeakPtr<content::WebContents> source_;
  content::WeakDocumentPtr document_, close_document_;
  base::WeakPtr<views::Widget> source_widget_;
  HWND source_viewport_ = nullptr;
  RECT source_bounds_{};
  bool source_enabled_ = true, source_layer_saved_ = false;
  raw_ptr<ui::Layer> source_layer_ = nullptr;
  gfx::Transform source_transform_;
  float source_opacity_ = 1, preview_opacity_ = 1;
  std::unique_ptr<content::WebContents> page_;
  base::WeakPtr<content::WebContents> adopting_page_;
  std::unique_ptr<views::Widget> widget_;
  raw_ptr<views::WebView> web_ = nullptr;
  std::vector<content::WebContents::ScopedIgnoreInputEvents> source_input_;
  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>
      source_ax_;
  std::optional<content::WebContents::ScopedIgnoreInputEvents> preview_input_;
  std::unique_ptr<views::WebView::ScopedAxDisconnectLock> preview_ax_;
  std::shared_ptr<Motion> motion_;
  bool checking_ = false, closing_ = false, revealed_ = false,
       core_retired_ = false;
  bool retiring_ = false, staging_ = false,
       source_retirement_requested_ = false;
  std::u16string error_;
  base::OnceClosure after_close_;
  base::WeakPtrFactory<PinnedPrivateQuickView> weak_{this};
};

template <typename Motion>
inline bool PinnedPrivateQuickView<Motion>::CanEnterFullscreenModeForTab(
    content::RenderFrameHost*) {
  return false;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_QUICK_VIEW_H_
