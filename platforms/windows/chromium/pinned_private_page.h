#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_PAGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_PAGE_H_

#include <windows.h>

#include <commctrl.h>

#include "aven_desktop/extension_dock.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/desktop.h"
#include "aven_desktop/link_hover_policy.h"
#include "aven_desktop/native_command_presentation.h"
#include "aven_desktop/native_size_move.h"
#include "aven_desktop/pinned_file_input.h"
#include "aven_desktop/pinned_private_download_origin.h"
#include "aven_desktop/pinned_library_page_fade.h"
#include "aven_desktop/pinned_private_tab_pages.h"
#include "aven_desktop/private_window_bridge.h"
#include "aven_desktop/private_split_board.h"
#include "aven_desktop/split_drop.h"
#include "aven_desktop/split_resize_bridge.h"
#include "aven_desktop/split_resize_native.h"
#include "aven_desktop/pinned_sidebar_bridge.h"
#include "aven_desktop/sidebar_favicon_bridge.h"
#include "aven_desktop/website_fullscreen.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "base/strings/string_number_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/win/windowsx_shim.h"
#include "chrome/browser/profiles/profile.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/browser/renderer_host/render_widget_host_view_base.h"
#include "content/public/browser/javascript_dialog_manager.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "aven_desktop/page_tools.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/aura/client/focus_client.h"
#include "ui/aura/window.h"
#include "ui/aura/window_observer.h"
#include "ui/aura/window_tree_host.h"
#include "ui/base/clipboard/scoped_clipboard_writer.h"
#include "ui/base/ime/input_method.h"
#include "ui/base/ime/text_input_client.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/color/color_provider_key.h"
#include "ui/compositor/layer.h"
#include "ui/events/event.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/native_theme/native_theme.h"
#include "ui/views/background.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/layout/fill_layout.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"
#include "ui/views/widget/widget_observer.h"
#include "ui/views/win/hwnd_util.h"
#include "url/url_constants.h"

namespace aven {

// Owns the only renderer allowed to navigate in this enrolled OTR profile.
// The native child outlives this viewport and the shared Swift
// workspace owns only tab metadata, never the Chromium storage partition.
class PinnedPrivatePage final : private content::WebContentsDelegate,
                                private content::WebContentsObserver,
                                private content::JavaScriptDialogManager,
                                private views::WidgetObserver,
                                private aura::WindowObserver {
 public:
  PinnedPrivatePage(
      HWND owner,
      PrivateWindowKey key,
      Profile& profile,
      const PrivateWindowApi& ui,
      base::RepeatingCallback<bool(const GURL&)> permits,
      base::RepeatingCallback<void(const GURL&, std::u16string_view)> commit,
      base::RepeatingCallback<void(Action)> action,
      base::RepeatingCallback<bool(content::WebContents*)> is_insecure,
      base::RepeatingCallback<std::wstring(const GURL&)> address_label);

  ~PinnedPrivatePage() override;

  void BindWebsiteRoute(void* context) {
    website_route_ = {key_.window, owner_, context, key_.generation, 1};
  }

  void SetFindApi(const PrivateFindApi* api) { find_api_ = api; }
  bool RunFind(bool focus, bool forward);
  void FindText(std::u16string_view text, bool forward, bool next);
  bool DismissFind(bool focus);
  bool FindOpen() const { return !!find_; }

  void SetFaviconsApi(const SidebarFaviconsApi* api) { favicons_api_ = api; }
  void SetHoverHandlers(
      base::RepeatingCallback<void(content::WebContents*, const GURL&)> link,
      base::RepeatingCallback<bool(content::WebContents*,
                                   const blink::WebMouseEvent&)> mouse,
      base::RepeatingClosure changed) {
    hover_link_ = std::move(link);
    hover_mouse_ = std::move(mouse);
    hover_changed_ = std::move(changed);
  }
  bool CanHover(content::WebContents* page, bool pointer = true) const {
    if (!page || page != CurrentPage() || !CanAcceptTabInput() ||
        command_open_ || !page_visible_ || page_library_ ||
        !library_page_fade_.ready() || page->IsCrashed() ||
        page->IsBeingDestroyed() || page->GetDelegate() != this ||
        page->GetBrowserContext() != &*profile_ || !widget_ ||
        widget_->IsClosed() || !widget_->IsVisible() || !web_ ||
        web_->web_contents() != page)
      return false;
    const HWND viewport = views::HWNDForWidget(widget_.get());
    const HWND capture = GetCapture();
    if (capture && capture != viewport && !IsChild(viewport, capture))
      return false;
    if (!pointer)
      return true;
    auto* view = page->GetRenderWidgetHostView();
    POINT point{};
    RECT bounds{};
    // Like regular previews, follow the pointer without taking keyboard focus
    // away from the foreground window's browser controls.
    if (!view || !GetCursorPos(&point) || !GetWindowRect(viewport, &bounds) ||
        !PtInRect(&bounds, point))
      return false;
    auto* frame = page->GetPrimaryMainFrame();
    const auto pane = frame
                          ? HoverSourceBounds(page, frame->GetWeakDocumentPtr())
                          : std::nullopt;
    POINT client = point;
    if (!pane || !ScreenToClient(key_.window, &client) ||
        !PtInRect(&*pane, client))
      return false;
    const HWND hit = WindowFromPoint(point);
    return hit && (hit == viewport || IsChild(viewport, hit));
  }
  std::optional<RECT> HoverSourceBounds(
      content::WebContents* page,
      content::WeakDocumentPtr document,
      const PreparedCloseKey* prepared = nullptr) const {
    if (!(prepared ? OwnsPreparedHoverSource(page, document, *prepared)
                   : OwnsHoverSource(page, document)) ||
        !split_board_ || split_board_->selected_view() != web_.get())
      return std::nullopt;
    const auto bounds = split_board_->WebFrame(page);
    const HWND viewport = views::HWNDForWidget(widget_.get());
    const UINT dpi = GetDpiForWindow(key_.window);
    if (bounds.IsEmpty() || !dpi || GetDpiForWindow(viewport) != dpi ||
        GetParent(viewport) != key_.window)
      return std::nullopt;
    POINT a{MulDiv(bounds.x(), dpi, 96), MulDiv(bounds.y(), dpi, 96)};
    POINT b{MulDiv(bounds.right(), dpi, 96), MulDiv(bounds.bottom(), dpi, 96)};
    if (!ClientToScreen(viewport, &a) || !ClientToScreen(viewport, &b) ||
        !ScreenToClient(key_.window, &a) || !ScreenToClient(key_.window, &b))
      return std::nullopt;
    const RECT pane{a.x, a.y, b.x, b.y};
    RECT client{}, visible{}, clipped{};
    if (!GetClientRect(key_.window, &client) ||
        !IntersectRect(&visible, &page_layout_, &client) ||
        !IntersectRect(&clipped, &pane, &visible) ||
        !HoverEdgeMatches(pane.left, clipped.left, dpi) ||
        !HoverEdgeMatches(pane.top, clipped.top, dpi) ||
        !HoverEdgeMatches(pane.right, clipped.right, dpi) ||
        !HoverEdgeMatches(pane.bottom, clipped.bottom, dpi))
      return std::nullopt;
    return clipped;
  }
  std::optional<base::Uuid> HoverSourceID() const {
    return tabs_ ? tabs_->selected_id() : std::nullopt;
  }
  PrivateWindowKey HoverOwner() const { return key_; }
  bool OwnsPreparedHoverSource(content::WebContents* page,
                               content::WeakDocumentPtr document,
                               PreparedCloseKey key) const {
    return key && page && page == CurrentPage() && tabs_ &&
           tabs_->HasPreparedClose(key) && !tabs_presentation_failed_ &&
           !tabs_close_dispatched_ && IsOwnedWindow() && !close_requested_ &&
           !close_pending_ && !command_open_ && !page_library_ &&
           page_visible_ && widget_ && !widget_->IsClosed() && web_ &&
           web_->web_contents() == page && split_board_ &&
           split_board_->selected_view() == web_.get() &&
           page->GetDelegate() == this &&
           page->GetBrowserContext() == &*profile_ &&
           !page->IsBeingDestroyed() && document.AsRenderFrameHostIfValid() &&
           document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  }
  bool OwnsHoverSource(content::WebContents* page,
                       content::WeakDocumentPtr document) const {
    return page && page == CurrentPage() && tabs_ && !tabs_->busy() &&
           !tabs_presentation_failed_ && !tabs_close_dispatched_ &&
           IsOwnedWindow() && !close_requested_ && !close_pending_ &&
           !command_open_ && !page_library_ && page_visible_ && widget_ &&
           !widget_->IsClosed() && web_ && web_->web_contents() == page &&
           page->GetDelegate() == this &&
           page->GetBrowserContext() == &*profile_ &&
           !page->IsBeingDestroyed() && document.AsRenderFrameHostIfValid() &&
           document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  }
  bool StageHoverPage(const base::Uuid& id,
                      std::unique_ptr<content::WebContents>& page,
                      content::WebContentsDelegate* expected) {
    return tabs_ && tabs_->StageAuxiliary(id, page, expected);
  }
  bool RollbackHoverPage(const base::Uuid& id,
                         content::WebContentsDelegate* destination,
                         base::RepeatingCallback<bool(const GURL&)> permits,
                         std::unique_ptr<content::WebContents>& page) {
    return tabs_ &&
           tabs_->RollbackAuxiliary(id, destination, std::move(permits), page);
  }
  bool CommitHoverPage(const base::Uuid& id, content::WebContents* page) {
    return tabs_ && tabs_->CommitAuxiliary(id, page);
  }
  void ShowHoverPublicationFailure() {
    tabs_presentation_failed_ = true;
    Refresh(L"Could not update private tabs.");
  }
  void SetHoverCloseHandler(base::RepeatingCallback<bool(Action)> close) {
    hover_close_ = std::move(close);
  }

  bool BindSplit(const PinnedSplitDropApi*, void* owner_context);
  bool BindSplitResize(const SplitResizeApi*, void* owner_context);
  bool ObserveSplit(const MSG&);
  bool RunSplitShortcut(int32_t);
  bool OpenNewDocument(
      base::RepeatingCallback<GURL(std::optional<base::Uuid>)> resolve);

  bool PrepareClose(PreparedCloseKey key,
                    base::OnceCallback<void(bool)> ready) {
    if (!key || !ready || application_quit_key_ || !tabs_ || !IsOwnedWindow())
      return false;
    const auto weak = weak_.GetWeakPtr();
    auto input = HoldLibraryInput();
    if (!weak)
      return false;
    auto ax = HoldRecentTabsAccessibility();
    if (!weak || (CurrentPage() && (input.empty() || ax.empty())) ||
        input.size() != ax.size())
      return false;
    application_quit_key_ = key;
    application_quit_input_ = std::move(input);
    application_quit_ax_ = std::move(ax);
    CaptureCloseVetoFocus(true);
    if (tabs_->PrepareClose(key, std::move(ready)))
      return true;
    if (weak) {
      application_quit_key_ = {};
      application_quit_ax_.clear();
      application_quit_input_.clear();
      CancelCloseVetoFocus();
    }
    return false;
  }
  bool ValidatePreparedClose(PreparedCloseKey key) const {
    const auto weak = const_cast<PinnedPrivatePage*>(this)->weak_.GetWeakPtr();
    if (!key || key != application_quit_key_ || !tabs_ || !IsOwnedWindow() ||
        !weak)
      return false;
    return tabs_->ValidatePreparedClose(key);
  }
  bool CancelPreparedClose(PreparedCloseKey key) {
    if (!key || key != application_quit_key_ || !tabs_)
      return false;
    const auto weak = weak_.GetWeakPtr();
    application_quit_key_ = {};
    if (dialog_ && tab_dialog_page_)
      CancelDialogs(tab_dialog_page_.get(), false);
    if (!weak)
      return false;
    tabs_->CancelPreparedClose(key);
    if (!weak)
      return false;
    application_quit_ax_.clear();
    application_quit_input_.clear();
    return true;
  }
  bool CommitPreparedClose(PreparedCloseKey key,
                           base::OnceCallback<void(bool)> retired) {
    if (!retired || !ValidatePreparedClose(key) || application_quit_retired_)
      return false;
    application_quit_retired_ = std::move(retired);
    const auto weak = weak_.GetWeakPtr();
    const bool started = tabs_->CommitPreparedClose(key);
    if (!weak)
      return started;
    if (started)
      return true;
    auto refused = std::move(application_quit_retired_);
    std::move(refused).Run(false);
    return false;
  }
  base::OnceCallback<void(bool)> TakePreparedRetirement() {
    return std::move(application_quit_retired_);
  }

  bool BindTabs(PinnedPrivateTabPages::Callbacks callbacks,
                SyncPrivateWindowTabs sync,
                PrivateTabAction action);
  void SetRecentTabsHandlers(
      base::RepeatingCallback<bool(content::WebContents*,
                                   const input::NativeWebKeyboardEvent&)> key,
      base::RepeatingClosure changed,
      base::RepeatingClosure refused) {
    recent_key_ = std::move(key);
    recent_changed_ = std::move(changed);
    recent_refused_ = std::move(refused);
  }
  bool SetClipboardActivationHandler(base::RepeatingClosure activated) {
    if (!activated || !IsOwnedWindow() ||
        !SetWindowSubclass(key_.window, WatchPageFocus,
                           reinterpret_cast<UINT_PTR>(this),
                           reinterpret_cast<DWORD_PTR>(this)))
      return false;
    clipboard_activated_ = std::move(activated);
    clipboard_activation_bound_ = true;
    if (GetForegroundWindow() == key_.window)
      clipboard_activated_.Run();
    return true;
  }
  void SetBrowserShortcutRouting(bool enabled) {
    browser_shortcut_routing_ = enabled;
  }
  bool ShortcutCommandOpen() const { return command_open_; }
  void SetPageActionsCallbacks(
      base::RepeatingClosure changed,
      base::RepeatingCallback<bool(content::WebContents*)> reader_covers,
      base::RepeatingClosure reader_layout) {
    reader_layout_ = std::move(reader_layout);
    page_actions_changed_ = std::move(changed);
    reader_covers_ = std::move(reader_covers);
    QueuePageActionsUpdate();
  }
  content::PictureInPictureResult EnterPictureInPicture(
      content::WebContents* source) override;
  void ExitPictureInPicture() override;
  content::WebContents* AddNewContents(
      content::WebContents* source,
      std::unique_ptr<content::WebContents> page,
      const GURL&,
      WindowOpenDisposition disposition,
      const blink::mojom::WindowFeatures&,
      bool user_gesture,
      bool* was_blocked) override;

  base::WeakPtr<tools::ExtensionDock> dock_;
  bool OwnsPanelPage(content::WebContents* page) const {
    return IsOwnedWindow() && tabs_ && !tabs_presentation_failed_ &&
           !tabs_close_dispatched_ && !close_requested_ && !close_pending_ &&
           page && CurrentPage() == page && page->GetDelegate() == this &&
           page->GetBrowserContext() == &*profile_ &&
           profile_->IsOffTheRecord() && !ReaderCoversPage(page) &&
           !website_fullscreen_.active();
  }

  bool PageActionsOwnerAvailable() const {
    return IsOwnedWindow() && tabs_ && !tabs_->busy() &&
           !tabs_presentation_failed_ && !tabs_close_dispatched_ &&
           !close_requested_ && !close_pending_ && !dialog_ && !command_open_ &&
           !recent_presented_ && profile_->IsOffTheRecord() &&
           IsWindowVisible(key_.window) && IsWindowEnabled(key_.window);
  }

  bool EmptyExtensionWindow() const {
    // A missing renderer is not proof of an empty private window.
    return PageActionsOwnerAvailable() && tabs_->rows().empty() &&
           !tabs_->selected_id() && !CurrentPage();
  }

  base::WeakPtr<content::WebContents> PageActionsPage() const {
    auto* page = CurrentPage();
    if (!PageActionsOwnerAvailable() || !page || page->GetDelegate() != this ||
        page->GetBrowserContext() != &*profile_ || page->IsBeingDestroyed() ||
        page->IsCrashed() || page->IsLoading() ||
        page->GetVisibility() == content::Visibility::HIDDEN)
      return nullptr;
    return page->GetWeakPtr();
  }
  bool CopyURL() {
    const auto page = BrowserShortcutPage();
    if (command_open_ || !page || !profile_->IsOffTheRecord())
      return false;
    const auto url = page->GetVisibleURL();
    if (!url.is_valid() || page->GetController().GetPendingEntry() ||
        url != page->GetLastCommittedURL())
      return false;
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteText(base::UTF8ToUTF16(url.spec()));
    return true;
  }
  base::WeakPtr<content::WebContents> BrowserShortcutPage() const {
    auto* page = CurrentPage();
    return CanAcceptTabInput() && page && page->GetDelegate() == this &&
                   page->GetBrowserContext() == &*profile_ &&
                   !page->IsBeingDestroyed() && !page->IsCrashed() &&
                   page->GetVisibility() == content::Visibility::VISIBLE
               ? page->GetWeakPtr()
               : base::WeakPtr<content::WebContents>();
  }
  base::WeakPtr<content::WebContents> RecentTabsPage() const {
    auto* page = CurrentPage();
    return page ? page->GetWeakPtr() : nullptr;
  }
  base::WeakPtr<views::Widget> RecentTabsWidget() const {
    return widget_ ? widget_->GetWeakPtr() : nullptr;
  }
  bool CanOpenRecentTabs() const {
    return !recent_presented_ && RecentTabsOwnerReady();
  }
  bool CanRestoreRecentFind() const {
    return recent_presented_ && find_ &&
           find_->web_contents() == CurrentPage() && page_visible_ &&
           !page_library_ && !command_open_ && RecentTabsOwnerReady();
  }
  bool RecentTabsOwnerReady() const {
    auto* page = CurrentPage();
    if (page && (page->IsBeingDestroyed() || page->IsCrashed() ||
                 page->GetDelegate() != this ||
                 page->GetBrowserContext() != &*profile_))
      return false;
    return tabs_ && !tabs_->busy() && !tabs_->closing() &&
           !tabs_presentation_failed_ && !tabs_close_dispatched_ &&
           IsOwnedWindow() && !close_requested_ && !close_pending_ &&
           !dialog_ && GetForegroundWindow() == key_.window &&
           !IsIconic(key_.window) && IsWindowVisible(key_.window) &&
           IsWindowEnabled(key_.window);
  }
  bool RecentTabsComposition() const {
    auto* root =
        widget_ && !widget_->IsClosed() ? widget_->GetNativeWindow() : nullptr;
    auto* host = root ? root->GetHost() : nullptr;
    auto* input =
        host && host->has_input_method() ? host->GetInputMethod() : nullptr;
    auto* client = input ? input->GetTextInputClient() : nullptr;
    return input && (input->IsCandidatePopupOpen() ||
                     (client && client->HasCompositionText()));
  }
  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>
  HoldRecentTabsAccessibility() {
    return split_board_ && IsOwnedWindow()
               ? split_board_->HoldAccessibility()
               : std::vector<
                     std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>{};
  }
  std::vector<content::WebContents::ScopedIgnoreInputEvents>
  HoldLibraryInput() {
    return split_board_ && IsOwnedWindow()
               ? split_board_->HoldInput()
               : std::vector<content::WebContents::ScopedIgnoreInputEvents>{};
  }
  void SetRecentTabsPresented(bool presented) {
    recent_presented_ = presented;
    if (presented) {
      CancelPageFocus();
      CancelCloseVetoFocus();
      tab_focus_after_command_ = false;
    }
  }
  std::optional<uint64_t> LibraryActivationEpoch() const {
    if (!clipboard_activation_bound_)
      return std::nullopt;
    return library_activation_epoch_;
  }
  void AfterLibraryPagePresentation(base::OnceClosure restore) {
    if (!IsOwnedWindow() || !page_visible_ || page_library_ ||
        recent_presented_ || !widget_ || widget_->IsClosed() ||
        !widget_->IsVisible())
      return;
    // The viewport can be enabled before WinUI exposes the compositor frame.
    // Keep the exact document and input checks until publication succeeds.
    if (library_page_fade_.ready()) {
      std::move(restore).Run();
    } else if (page_presentation_bound_) {
      library_focus_after_presentation_ = std::move(restore);
    }
  }
  void FocusAfterRecentTabs(base::WeakPtr<content::WebContents> expected,
                            content::WeakDocumentPtr document) {
    auto* frame = document.AsRenderFrameHostIfValid();
    if (frame && expected && expected.get() == CurrentPage() &&
        frame == expected->GetPrimaryMainFrame() && CanAcceptTabInput() &&
        !command_open_ && !GetCapture()) {
      const auto weak = weak_.GetWeakPtr();
      Focus();
      if (weak)
        QueuePrivateRowFocus(GetFocus());
    }
  }

  bool RunRecentTabAction(Action action, const std::string& id) {
    const auto tab = base::Uuid::ParseCaseInsensitive(id);
    if ((action != Action::kClose && action != Action::kSelect) ||
        command_open_ || tab_command_ || !CanAcceptTabInput() ||
        !tab.is_valid())
      return false;
    const auto weak = weak_.GetWeakPtr();
    HandleTabAction(key_, action, tab.AsLowercaseString().c_str());
    if (!weak)
      return false;
    if (action == Action::kClose) {
      // The accepted close owns its prompt; ordinary page focus stays blocked.
      SetRecentTabsPresented(true);
      return tabs_ && tabs_->busy();
    }
    return true;
  }

  bool RecentTabsCloseBusy() const { return !tabs_ || tabs_->busy(); }

  bool CanActivate() const {
    return !tabs_ || (!tabs_close_dispatched_ && !tabs_->closing());
  }
  void SetDownloadsEnabled(bool enabled) { downloads_enabled_ = enabled; }
  void SetPageUpdate(UpdatePinnedPrivateWindowPage update,
                     SetPageReloadEligibility eligibility) {
    update_page_ = update;
    set_reload_eligibility_ = eligibility;
  }
  void SetPagePresentation(PresentPinnedPrivateWindowPage present,
                           void* context) {
    present_page_ = present;
    page_presentation_context_ = context;
  }
  views::WebView* ReaderPageView() const {
    return page_visible_ && !page_library_ && split_board_ &&
                   split_board_->selected_view() == web_.get()
               ? web_.get()
               : nullptr;
  }
  views::WebView* MediaPreviewView() const { return web_; }
  bool CanUsePrivateDownloads(bool live_media = false) const {
    return downloads_enabled_ && IsOwnedWindow() &&
           IsWindowVisible(key_.window) && !close_requested_ &&
           !close_pending_ && !dialog_ && (!command_open_ || live_media) &&
           (!tabs_ || (!tabs_->busy() && !tabs_presentation_failed_ &&
                       !tabs_close_dispatched_));
  }
  bool PasteAsNewTab(std::u16string_view text);
  GURL ResolveTabbedAddress(std::u16string_view text) const;
  void SetCatalogLibraryAvailable(bool available) {
    catalog_library_available_ = available;
  }
  void SetCatalogAction(base::RepeatingCallback<void(const std::string&)> run) {
    catalog_action_ = std::move(run);
  }
  void SetCommandFactory(
      base::RepeatingCallback<std::unique_ptr<PinnedPrivateCommand>(bool, bool)>
          factory) {
    open_command_ = std::move(factory);
  }
  void QueryCommand(const wchar_t* query,
                    int move,
                    bool clear_provider,
                    void* sink,
                    CommandPresentationResults results);
  bool HoverCommand(uint64_t ticket, size_t index);
  CommandResult SubmitCommand(uint64_t ticket,
                              size_t index,
                              bool use_index,
                              bool provider_only,
                              bool split);
  CommandSplitState CommandSplitStatus() const {
    if (split_command_)
      return CommandSplitState::kAdding;
    if (!split_ui_ || !tabs_)
      return CommandSplitState::kUnavailable;
    const auto selected = tabs_->selected_id();
    if (!selected)
      return CommandSplitState::kNoPage;
    const auto groups = tabs_->splits();
    if (!groups)
      return CommandSplitState::kUnavailable;
    for (const auto& group : *groups) {
      if (group.panes.size() >= 4 &&
          std::ranges::find(group.panes, *selected) != group.panes.end())
        return CommandSplitState::kFull;
    }
    return CommandSplitState::kReady;
  }
  void HandleTabAction(PrivateWindowKey key, Action action, const char* id);

  bool CanAcceptInput() const {
    return !recent_presented_ && IsOwnedWindow() &&
           GetForegroundWindow() == key_.window &&
           IsWindowVisible(key_.window) && IsWindowEnabled(key_.window) &&
           !close_requested_ && !close_pending_ && !dialog_;
  }

  bool CanResolveCommandInput() const {
    return command_open_ && CanAcceptCommandInput();
  }

  void Navigate(const GURL& url) {
    CancelPageFocus();
    if (tabs_) {
      SubmitTabbedAddress(url);
      return;
    }
    if (command_open_ || !CanAcceptCommandInput() || !permits_.Run(url))
      return;
    const HWND input_site = GetFocus();
    const auto weak = weak_.GetWeakPtr();
    if (!page_ && !Mount()) {
      Refresh(L"Could not open this private page.");
      return;
    }
    content::NavigationController::LoadURLParams load(url);
    load.transition_type = ui::PAGE_TRANSITION_TYPED;
    if (!weak)
      return;
    const auto navigation = page_->GetController().LoadURLWithParams(load);
    if (!weak)
      return;
    CaptureSubmitFocus(navigation, input_site);
    Focus();
  }

  void Handle(Action action, size_t argument = 0) {
    if (hover_close_ && hover_close_.Run(action))
      return;
    if (action == Action::kFind) {
      if (argument <= 2)
        RunFind(argument == 0, argument != 2);
      return;
    }
    if (argument && (action != Action::kReload ||
                     argument != kPrivateNavigationButtonArgument)) {
      return;
    }
    // WinUI issues Select as it retires the Command Bar and lays out the page.
    if (action != Action::kSelect)
      CancelPageFocus();
    if (action == Action::kLocation || action == Action::kNewTab ||
        action == Action::kCloseWindow)
      DismissFind(false);
    if (tabs_) {
      HandleTabbedWindowAction(action, argument);
      return;
    }
    if (action == Action::kEndCommandSession) {
      command_open_ = false;
      return;
    }
    if (action == Action::kClose && command_open_) {
      if (CanAcceptInput())
        ui_->command_bar(key_, nullptr);
      return;
    }
    if (action == Action::kClose || action == Action::kCloseWindow) {
      // Closing a background owned HWND by its native caption is still valid.
      if (!IsOwnedWindow() || close_requested_ || close_pending_ || dialog_)
        return;
      close_requested_ = true;
      if (page_ && !page_->IsCrashed()) {
        if (page_->NeedToFireBeforeUnloadOrUnloadEvents()) {
          CaptureCloseVetoFocus();
          page_->DispatchBeforeUnload(false);
        } else {
          close_pending_ = true;
          page_->ClosePage();
        }
      } else {
        close_pending_ = true;
        PostClose();
      }
      return;
    }
    if (!CanAcceptInput())
      return;
    switch (action) {
      case Action::kLocation:
      case Action::kNewTab: {
        if (command_open_ || (action == Action::kNewTab && page_))
          break;
        command_open_ = true;
        const std::wstring address =
            action == Action::kLocation && page_
                ? base::UTF8ToWide(page_->GetVisibleURL().spec())
                : L"";
        ui_->command_bar(key_, address.c_str());
        break;
      }
      case Action::kSelect:
      case Action::kDismiss:
        Focus();
        break;
      case Action::kToggleSidebar:
        sidebar_ = !sidebar_;
        ui_->sidebar(key_, sidebar_);
        Focus();
        break;
      case Action::kBack:
        if (page_ && page_->GetController().CanGoBack())
          page_->GetController().GoBack();
        break;
      case Action::kForward:
        if (page_ && page_->GetController().CanGoForward())
          page_->GetController().GoForward();
        break;
      case Action::kReload:
        if (!command_open_)
          ReloadOrStop(argument);
        break;
      default:
        break;
    }
  }

  void Layout(int x,
              int y,
              int width,
              int height,
              bool visible,
              bool library,
              bool closing_media = false) {
    if (!widget_ || !web_ || !IsOwnedWindow())
      return;
    const auto weak = weak_.GetWeakPtr();
    if (!visible || library)
      DismissFind(false);
    if (!weak)
      return;
    const RECT requested{x, y, x + width, y + height};
    if (split_gesture_ && !EqualRect(&requested, &page_layout_))
      CancelSplit(0);
    if (!weak || !widget_ || !web_)
      return;
    const auto widget = widget_->GetWeakPtr();
    const HWND renderer = views::HWNDForWidget(widget_.get());
    const auto owns = base::BindRepeating(
        [](base::WeakPtr<PinnedPrivatePage> page,
           base::WeakPtr<views::Widget> widget) {
          return page && widget && page->IsOwnedWindow() &&
                 page->widget_.get() == widget.get();
        },
        weak, widget);
    RECT client{};
    if (!renderer || GetParent(renderer) != key_.window ||
        !GetClientRect(key_.window, &client) ||
        (tabs_ && (!CurrentPage() || tabs_presentation_failed_)) || x < 0 ||
        y < 0 || width <= 0 || height <= 0 || x > client.right ||
        y > client.bottom || width > client.right - x ||
        height > client.bottom - y ||
        ((visible || (closing_media && library_page_fade_.covered())) &&
         (!library_page_fade_.PrepareBounds(
              *widget, key_.window, visible, library,
              {x, y, x + width, y + height}, owns) ||
          !weak || !widget || widget_.get() != widget.get() ||
          !SetWindowPos(renderer, nullptr, x, y, width, height,
                        SWP_NOZORDER | SWP_NOACTIVATE)))) {
      if (!weak)
        return;
      RejectPagePresentation();
      if (weak && widget && widget_.get() == widget.get())
        widget->Hide();
      return;
    }
    if (!weak || !widget || widget_.get() != widget.get())
      return;
    if (present_page_ && !page_presentation_bound_) {
      const bool bound =
          present_page_(key_, page_presentation_context_, nullptr);
      if (!weak || !widget || widget_.get() != widget.get())
        return;
      if (!bound) {
        RejectPagePresentation();
        if (weak && widget && widget_.get() == widget.get())
          widget->Hide();
        return;
      }
      page_presentation_bound_ = true;
    }
    const RECT bounds{x, y, x + width, y + height};
    if (!EqualRect(&page_layout_, &bounds) || page_visible_ != visible ||
        page_library_ != library) {
      library_focus_after_presentation_.Reset();
      ++page_layout_serial_;
    }
    page_layout_ = bounds;
    page_visible_ = visible;
    page_library_ = library;
    const auto serial = page_layout_serial_;
    base::OnceClosure presented;
    if (page_presentation_bound_) {
      presented = base::BindOnce(
          [](base::WeakPtr<PinnedPrivatePage> page,
             base::WeakPtr<views::Widget> widget, uint64_t serial) {
            if (page && widget && page->widget_.get() == widget.get() &&
                page->IsOwnedWindow() && page->page_layout_serial_ == serial &&
                page->page_visible_ && !page->page_library_)
              page->PublishPage(widget.get());
          },
          weak, widget, serial);
    }
    if (!library_page_fade_.Apply(*widget, key_.window, visible, library, owns,
                                  std::move(presented))) {
      if (weak && widget && widget_.get() == widget.get()) {
        RejectPagePresentation();
        if (weak && widget && widget_.get() == widget.get())
          widget->Hide();
      }
      return;
    }
    if (!weak || !widget || widget_.get() != widget.get())
      return;
    if (page_presentation_bound_) {
      if (visible && !library && library_page_fade_.ready())
        PublishPage(widget.get());
      else if (!present_page_(key_, page_presentation_context_, nullptr) &&
               weak && widget_.get() == widget.get() &&
               page_layout_serial_ == serial)
        RejectPagePresentation();
    }
    if (weak)
      QueuePageActionsUpdate();
    if (weak && visible) {
      if (split_ui_)
        PublishSplit();
      if (weak)
        MaybeQueuePageFocus();
    }
  }

  void Refresh(const wchar_t* status = L"", bool legacy_only = false) {
    QueuePageActionsUpdate();
    const auto hover_lifetime = weak_.GetWeakPtr();
    PublishSplitResize();
    if (!hover_lifetime)
      return;
    if (hover_changed_)
      hover_changed_.Run();
    if (!hover_lifetime)
      return;
    if (!IsOwnedWindow() || (close_pending_ && !legacy_only))
      return;
    const auto epoch = ++navigation_update_epoch_;
    navigation_presentation_.reset();
    auto* page = CurrentPage();
    if (downloads_enabled_ && page) {
      RegisterPinnedPrivateDownloadOrigin(
          *page, base::BindRepeating(
                     [](base::WeakPtr<PinnedPrivatePage> owner,
                        base::WeakPtr<content::WebContents> source,
                        const GURL& url, bool chooser_result) {
                       return owner && source
                                  ? owner->DownloadViewport(*source.get(), url,
                                                            chooser_result)
                                  : HWND{};
                     },
                     weak_.GetWeakPtr(), page->GetWeakPtr()));
    }
    const bool ready =
        !tabs_ || (!tabs_presentation_failed_ && !tabs_->projection_failed() &&
                   !tabs_close_dispatched_);
    const GURL visible = page ? page->GetVisibleURL() : GURL();
    const std::wstring title = page ? base::UTF16ToWide(page->GetTitle()) : L"";
    const std::wstring address = address_label_.Run(visible);
    const PrivateWindowPage display{
        title.c_str(),
        address.c_str(),
        status,
        ready && page && page->GetController().CanGoBack(),
        ready && page && page->GetController().CanGoForward(),
        ready && page && page->GetDelegate() == this &&
            page->GetBrowserContext() == &*profile_ && is_insecure_.Run(page),
        !!page,
        ready};
    const auto action = Desktop::PageReloadAction(page);
    if (set_reload_eligibility_)
      set_reload_eligibility_(
          key_.window, page_presentation_context_, key_.generation,
          ready && action != Desktop::ReloadAction::kUnavailable);
    if (!update_page_ || legacy_only) {
      ui_->update(key_, display);
      return;
    }
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    const auto* retained = action == Desktop::ReloadAction::kRetryInitial
                               ? page->GetController().GetPendingEntry()
                               : nullptr;
    const NavigationPresentation expected{
        page ? page->GetWeakPtr() : base::WeakPtr<content::WebContents>(),
        frame ? frame->GetWeakDocumentPtr() : content::WeakDocumentPtr(),
        frame != nullptr,
        page && page->IsCrashed(),
        EntryID(page),
        action,
        retained ? retained->GetUniqueID() : 0,
        retained ? retained->GetURL() : GURL()};
    const auto weak = weak_.GetWeakPtr();
    const bool accepted = update_page_(
        key_, display, ready && action == Desktop::ReloadAction::kStop);
    if (!weak || epoch != navigation_update_epoch_)
      return;
    if (accepted && IsOwnedWindow() && CurrentPage() == expected.page.get() &&
        (!page || NavigationPageMatches(expected))) {
      if (ready && page)
        navigation_presentation_ = expected;
      return;
    }
    // A rejected or superseded publication must reset both UI and dispatch.
    Refresh(status, /*legacy_only=*/true);
    if (weak && accepted) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(
                         [](base::WeakPtr<PinnedPrivatePage> owner) {
                           if (owner)
                             owner->Refresh();
                         },
                         weak));
    }
  }

  void ObserveFocusInput(const MSG& message) {
    if (!IsFocusInterruptingInput(message.message))
      return;
    ++split_resize_input_;
    CancelPageFocus();
    if (!command_open_ && command_return_pending_)
      command_return_cancelled_ = true;
    if (close_veto_focus_ && close_veto_focus_->dialog_site)
      CancelCloseVetoFocus();
  }

  void FinishPrompt(uint64_t token, bool allow) {
    if (!token || token != prompt_ || !dialog_)
      return;
    if (tabs_) {
      FinishTabbedPrompt(token, allow);
      return;
    }
    prompt_ = 0;
    const bool restore_after_reply = !allow && !close_requested_;
    if (!allow && close_requested_) {
      CaptureRetiringDialogSite(token);
    } else {
      CancelCloseVetoFocus();
    }
    auto weak = weak_.GetWeakPtr();
    std::move(dialog_).Run(allow, {});
    if (restore_after_reply) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&PinnedPrivatePage::Focus, weak));
    }
  }

 private:
  using content::WebContentsObserver::BeforeUnloadFired;

  class FindSession final : public content::WebContentsObserver {
   public:
    FindSession(PinnedPrivatePage& owner, content::WebContents* page);
    ~FindSession() override;
    void Search(const std::u16string& text, bool forward, bool next) {
      if (dismiss_pending_ || !web_contents())
        return;
      next = next && request_id_ >= 0;
      if (!next) {
        total_ = ordinal_ = 0;
        Publish();
      }
      auto options = blink::mojom::FindOptions::New();
      options->forward = forward;
      options->new_session = !next;
      web_contents()->Find(text, std::move(options), false,
                           [this](int id) { request_id_ = id; });
    }
    void Stop() {
      request_id_ = -1;
      total_ = ordinal_ = 0;
      if (web_contents())
        web_contents()->StopFinding(content::STOP_FIND_ACTION_CLEAR_SELECTION);
    }
    void Publish() {
      owner_->find_api_->result(
          owner_->key_, owner_->page_presentation_context_, total_, ordinal_);
    }

   private:
    void DidReceiveFindReply(int id,
                             int total,
                             const gfx::Rect&,
                             int ordinal,
                             bool) override;
    void PrimaryPageChanged(content::Page&) override;
    void WebContentsDestroyed() override;
    void ScheduleDismiss() {
      if (dismiss_pending_)
        return;
      dismiss_pending_ = true;
      request_id_ = -1;
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(
                         [](base::WeakPtr<FindSession> session) {
                           if (session)
                             session->owner_->DismissFind(false);
                         },
                         weak_.GetWeakPtr()));
    }
    const raw_ref<PinnedPrivatePage> owner_;
    int request_id_ = -1, total_ = 0, ordinal_ = 0;
    bool dismiss_pending_ = false;
    base::WeakPtrFactory<FindSession> weak_{this};
  };
  raw_ptr<const PrivateFindApi> find_api_ = nullptr;
  std::unique_ptr<FindSession> find_;
  std::u16string find_query_;

  PinnedFileInput file_input_;

  void RunFileChooser(content::RenderFrameHost* frame,
                      scoped_refptr<content::FileSelectListener> listener,
                      const blink::mojom::FileChooserParams& params) override;

  content::WebContents* CurrentPage() const {
    return tabs_ ? tabs_->selected() : page_.get();
  }

  base::RepeatingClosure page_actions_changed_;
  base::RepeatingCallback<bool(content::WebContents*)> reader_covers_;
  bool ReaderCoversPage(content::WebContents* page) const {
    return reader_covers_ && reader_covers_.Run(page);
  }

  base::RepeatingClosure reader_layout_;
  bool reader_layout_pending_ = false;
  void QueueReaderLayout() {
    if (reader_layout_pending_ || !reader_layout_ ||
        !ReaderCoversPage(CurrentPage()))
      return;
    // Mount can still be changing the selection. Read the actual bounds
    // after that transaction and coalesce frames without rebuilding the panel.
    reader_layout_pending_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<PinnedPrivatePage> owner) {
                         if (!owner)
                           return;
                         owner->reader_layout_pending_ = false;
                         if (owner->ReaderCoversPage(owner->CurrentPage()))
                           owner->reader_layout_.Run();
                       },
                       weak_.GetWeakPtr()));
  }

  bool page_actions_update_pending_ = false;
  void QueuePageActionsUpdate() {
    if (!page_actions_changed_ || page_actions_update_pending_)
      return;
    page_actions_update_pending_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<PinnedPrivatePage> owner) {
                         if (owner) {
                           owner->page_actions_update_pending_ = false;
                           owner->page_actions_changed_.Run();
                         }
                       },
                       weak_.GetWeakPtr()));
  }

  bool browser_shortcut_routing_ = false;
  WebsiteFullscreen website_fullscreen_;
  ShortcutRouteKey website_route_;

  content::WebContents* WebsitePage() const {
    const auto page = BrowserShortcutPage();
    if (!page || Desktop::ApplicationQuitPending() ||
        !profile_->IsOffTheRecord() || !split_board_ ||
        split_board_->rearranging() || split_resize_ || split_gesture_ ||
        command_open_ || tab_command_ || !web_ ||
        web_->web_contents() != page.get() ||
        split_board_->selected_view() != web_.get())
      return nullptr;
    const auto endpoint = MountedPrivateRenderer(page.get());
    const auto focus = GetFocus();
    return endpoint && focus &&
                   (focus == endpoint || focus == GetParent(endpoint))
               ? page.get()
               : nullptr;
  }

  bool CanEnterFullscreenModeForTab(content::RenderFrameHost* frame) override;

  void EnterFullscreenModeForTab(
      content::RenderFrameHost* frame,
      const blink::mojom::FullscreenOptions&) override;

  void ExitFullscreenModeForTab(content::WebContents* page) override;

  bool IsFullscreenForTabOrPending(const content::WebContents* page) override;

  void RefreshWebsiteLayout() {
    if (!split_board_ || !IsOwnedWindow())
      return;
    const auto weak = weak_.GetWeakPtr();
    split_board_->SetWebsiteFullscreen(website_fullscreen_.active());
    if (weak)
      PublishSplit();
  }

  bool CanAcceptTabInput() const {
    return CanAcceptInput() && tabs_ && !tabs_->busy() &&
           !tabs_presentation_failed_ && !tabs_close_dispatched_;
  }

  HWND MountedPrivateRenderer(content::WebContents* page) const;
  void ContentsMouseEvent(content::WebContents* source,
                          const ui::Event& event) override;

  bool CanAcceptCommandInput() const {
    if (recent_presented_ || !IsOwnedWindow() ||
        !IsWindowVisible(key_.window) || !IsWindowEnabled(key_.window) ||
        close_requested_ || close_pending_ || dialog_)
      return false;
    const HWND foreground = GetForegroundWindow();
    return foreground == key_.window ||
           (IsOwnWindowClass(foreground,
                             L"Microsoft.UI.Content.PopupWindowSiteBridge") &&
            GetWindow(foreground, GW_OWNER) == key_.window &&
            IsWindowVisible(foreground) && IsWindowEnabled(foreground));
  }

  bool CanAcceptTabCommandInput() const {
    return CanAcceptCommandInput() && tabs_ && !tabs_->busy() &&
           !tabs_presentation_failed_ && !tabs_close_dispatched_;
  }

  HWND DownloadViewport(content::WebContents& page,
                        const GURL& url,
                        bool chooser_result) const;
  std::unique_ptr<views::Widget> MakeViewport(views::WebView** view);
  static void UpdateViewportBackground(views::Widget& widget);
  views::WebView* EnsureTabbedViewport();
  bool SyncTabbedRows();
  void PublishFavicons();
  void OnTabbedRowsChanged(PrivateWindowKey key);
  void HandleTabbedWindowAction(Action action, size_t argument = 0);
  void SubmitTabbedAddress(const GURL& url, bool restore_focus = true);
  void RetireTabbedCommand(uint64_t epoch);
  struct CommandOrigin {
    std::optional<base::Uuid> tab;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    uint64_t epoch;
  };
  struct CommandSnapshot {
    std::vector<CommandRow> rows;
    std::u16string provider;
    std::optional<CommandDecoration> decoration;
  };
  bool CommandSessionIsCurrent() const;
  bool CommandOriginIsCurrent() const;
  bool CommandIsCurrent(const PinnedPrivateCommand* command) const;
  std::optional<CommandSnapshot> ReadCommandSnapshot();
  void ReturnFromCommand();
  void RequestTabbedClose(std::optional<base::Uuid> tab);
  void FinishTabbedPrompt(uint64_t token, bool allow);
  void OnTabbedCloseRefused(PrivateWindowKey key);
  void CloseTabbedWindow(PrivateWindowKey key);
  void ResetTabbedWindow();

  bool IsOwnedWindow() const {
    return key_.generation && IsWindow(owner_) && IsWindow(key_.window) &&
           GetWindow(key_.window, GW_OWNER) == owner_ &&
           GetWindowThreadProcessId(key_.window, nullptr) ==
               GetCurrentThreadId();
  }

  struct NavigationPresentation {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    bool had_document;
    bool crashed;
    int entry;
    Desktop::ReloadAction action;
    int retained_entry;
    GURL retained_url;
  };

  static int EntryID(content::WebContents* page) {
    const auto* entry =
        page ? page->GetController().GetLastCommittedEntry() : nullptr;
    return entry ? entry->GetUniqueID() : 0;
  }

  bool NavigationPageMatches(const NavigationPresentation& expected) const {
    auto* page = expected.page.get();
    if (!page || page != CurrentPage() || page->IsBeingDestroyed() ||
        page->IsCrashed() != expected.crashed ||
        EntryID(page) != expected.entry ||
        Desktop::PageReloadAction(page) != expected.action ||
        page->GetDelegate() != this || page->GetBrowserContext() != &*profile_)
      return false;
    if (expected.action == Desktop::ReloadAction::kRetryInitial) {
      const auto* retained = page->GetController().GetPendingEntry();
      if (!retained || retained->GetUniqueID() != expected.retained_entry ||
          retained->GetURL() != expected.retained_url)
        return false;
    }
    // A crash can invalidate the weak document. Match the exact WebContents
    // and history entry instead of endlessly re-publishing a dead frame.
    if (expected.crashed)
      return true;
    auto* frame = page->GetPrimaryMainFrame();
    return expected.had_document
               ? frame && expected.document.AsRenderFrameHostIfValid() == frame
               : frame == nullptr;
  }

  void ReloadOrStop(size_t argument) {
    if (argument && argument != kPrivateNavigationButtonArgument)
      return;
    auto* page = CurrentPage();
    if (!page || page->IsBeingDestroyed() || page->GetDelegate() != this ||
        page->GetBrowserContext() != &*profile_)
      return;
    const auto action = Desktop::PageReloadAction(page);
    if (action == Desktop::ReloadAction::kUnavailable)
      return;
    const bool retry_initial = action == Desktop::ReloadAction::kRetryInitial;
    if (argument == kPrivateNavigationButtonArgument || page->IsCrashed() ||
        retry_initial) {
      if (!navigation_presentation_ ||
          !NavigationPageMatches(*navigation_presentation_)) {
        Refresh();
        return;
      }
      if (navigation_presentation_->action == Desktop::ReloadAction::kStop) {
        page->Stop();
        return;
      }
    }
    if (page->IsCrashed() || retry_initial) {
      const auto expected = *navigation_presentation_;
      const auto weak = weak_.GetWeakPtr();
      const auto url =
          retry_initial ? expected.retained_url : page->GetLastCommittedURL();
      if (!(tabs_ ? tabs_->Permits(page, url) : permits_.Run(url)) || !weak ||
          !NavigationPageMatches(expected) ||
          (tabs_ ? !CanAcceptTabInput() : !CanAcceptInput()) || command_open_)
        return;
    }
    page->GetController().Reload(content::ReloadType::NORMAL, true);
  }

  struct PageFocus {
    uint64_t serial;
    HWND input_site;
    std::optional<int64_t> navigation_id;
    content::WeakDocumentPtr document;
    base::WeakPtr<content::WebContents> page;
    std::optional<base::Uuid> tab;
    uint64_t command_epoch;
    bool queued = false;
  };

  static bool IsFocusInterruptingInput(UINT event) {
    return (event >= WM_LBUTTONDOWN && event <= WM_MOUSELAST) ||
           (event >= WM_NCLBUTTONDOWN && event <= WM_NCXBUTTONDBLCLK) ||
           event == WM_POINTERDOWN || event == WM_NCPOINTERDOWN ||
           event == WM_KEYDOWN || event == WM_SYSKEYDOWN;
  }

  struct CloseVetoFocus {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    base::WeakPtr<views::Widget> widget;
    base::WeakPtr<aura::Window> render_view;
    HWND viewport;
    HWND renderer_focus;
    HWND dialog_site = nullptr;
    uint64_t prompt = 0;
    bool dialog_focus_lost = false;
    std::optional<GURL> whole_window_close_url = std::nullopt;
    bool background_prompt = false;
  };

  static bool IsOwnWindowClass(HWND hwnd, std::wstring_view name) {
    DWORD process = 0;
    wchar_t actual[64] = {};
    return hwnd &&
           GetWindowThreadProcessId(hwnd, &process) == GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           GetClassNameW(hwnd, actual, 64) && actual == name;
  }

  bool IsPrivateDialogSite(HWND site) const {
    return IsOwnWindowClass(site, L"InputSiteWindowClass") &&
           IsChild(key_.window, site) &&
           GetAncestor(site, GA_ROOT) == key_.window;
  }

  bool IsPrivateRowSite(HWND site) const {
    const HWND bridge = GetParent(site);
    return IsPrivateDialogSite(site) &&
           IsOwnWindowClass(bridge,
                            L"Microsoft.UI.Content.DesktopChildSiteBridge") &&
           GetParent(bridge) == key_.window && IsWindowVisible(bridge) &&
           IsWindowEnabled(bridge);
  }

  bool PrivateRowCanTransferFocus() const {
    // Menu tracking may keep the same foreground HWND.
    const HMODULE user32 = GetModuleHandleW(L"user32.dll");
    const auto get_thread_info =
        user32 ? reinterpret_cast<decltype(&::GetGUIThreadInfo)>(
                     GetProcAddress(user32, "GetGUIThreadInfo"))
               : nullptr;
    GUITHREADINFO info = {};
    info.cbSize = sizeof(info);
    return get_thread_info && get_thread_info(GetCurrentThreadId(), &info) &&
           info.hwndActive == key_.window &&
           !(info.flags & (GUI_INMENUMODE | GUI_INMOVESIZE | GUI_POPUPMENUMODE |
                           GUI_SYSTEMMENUMODE));
  }

  void CaptureSubmitFocus(
      const base::WeakPtr<content::NavigationHandle>& navigation,
      HWND input_site) {
    auto* page = CurrentPage();
    if (navigation && !navigation->IsSameDocument() && page &&
        navigation->GetWebContents() == page) {
      CapturePageFocus(input_site, *page, {}, navigation->GetNavigationId());
    }
  }

  bool CapturePageFocus(HWND input_site,
                        content::WebContents& page,
                        content::WeakDocumentPtr document,
                        std::optional<int64_t> navigation_id) {
    const auto tab = tabs_ ? tabs_->selected_id() : std::nullopt;
    const HWND capture = GetCapture();
    // A row Click may finish releasing its own pointer capture on return.
    const bool admissible_capture =
        !capture || (!navigation_id && (capture == input_site ||
                                        capture == GetParent(input_site)));
    if (page_focus_ || command_open_ || !admissible_capture ||
        (tabs_ ? (!tab || !CanAcceptTabInput()) : !CanAcceptInput()) ||
        GetFocus() != input_site || !IsPrivateDialogSite(input_site) ||
        !SetWindowSubclass(input_site, WatchPageFocus,
                           reinterpret_cast<UINT_PTR>(this),
                           reinterpret_cast<DWORD_PTR>(this))) {
      return false;
    }
    page_focus_ = PageFocus{.serial = ++next_focus_serial_,
                            .input_site = input_site,
                            .navigation_id = navigation_id,
                            .document = std::move(document),
                            .page = page.GetWeakPtr(),
                            .tab = tab,
                            .command_epoch = tab_command_epoch_};
    // The keyed page already has a metadata observer. Observe it here only
    // for the lifetime of this exact focus handoff.
    if (tabs_)
      Observe(&page);
    return true;
  }

  void QueuePrivateRowFocus(HWND input_site) {
    if (ReaderCoversPage(CurrentPage()) || !IsPrivateRowSite(input_site) ||
        !PrivateRowCanTransferFocus())
      return;
    auto* page = CurrentPage();
    auto* frame = page && !page->GetController().GetPendingEntry()
                      ? page->GetPrimaryMainFrame()
                      : nullptr;
    if (frame && CapturePageFocus(input_site, *page,
                                  frame->GetWeakDocumentPtr(), std::nullopt)) {
      PostPageFocus();
    }
  }

  static LRESULT CALLBACK WatchPageFocus(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR,
                                         DWORD_PTR data) {
    auto* page = reinterpret_cast<PinnedPrivatePage*>(data);
    // A sent deactivation can precede the posted Media close callback and
    // never pass through the keyboard or pointer input observer.
    if (hwnd == page->key_.window && message == WM_ACTIVATE &&
        LOWORD(wparam) == WA_INACTIVE)
      ++page->library_activation_epoch_;
    if (hwnd == page->key_.window && message == WM_ACTIVATE &&
        LOWORD(wparam) != WA_INACTIVE && page->clipboard_activated_) {
      const auto lifetime = page->weak_.GetWeakPtr();
      page->clipboard_activated_.Run();
      if (!lifetime)
        return DefSubclassProc(hwnd, message, wparam, lparam);
    }
    const bool blocked =
        hwnd == page->key_.window &&
        (message == WM_CANCELMODE ||
         (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) ||
         (message == WM_ENABLE && !wparam) ||
         (message == WM_SHOWWINDOW && !wparam));
    if (blocked || message == WM_KILLFOCUS || message == WM_NCDESTROY ||
        IsFocusInterruptingInput(message)) {
      page->CancelPageFocus();
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
  }

  void CancelPageFocus() {
    library_focus_after_presentation_.Reset();
    if (!page_focus_)
      return;
    if (row_focus_visibility_.IsObserving()) {
      row_focus_visibility_.Reset();
      if (!clipboard_activation_bound_)
        RemoveWindowSubclass(key_.window, WatchPageFocus,
                             reinterpret_cast<UINT_PTR>(this));
    }
    RemoveWindowSubclass(page_focus_->input_site, WatchPageFocus,
                         reinterpret_cast<UINT_PTR>(this));
    page_focus_.reset();
    if (tabs_)
      Observe(nullptr);
  }

  HWND PageFocusRenderer(const PageFocus& focus,
                         aura::Window** hidden_row_view = nullptr) const {
    auto* page = focus.page.get();
    if (!page || page != CurrentPage() || ReaderCoversPage(page) ||
        command_open_ || GetCapture() ||
        (tabs_ ? (!CanAcceptTabInput() || tabs_->selected_id() != focus.tab ||
                  tab_command_epoch_ != focus.command_epoch)
               : !CanAcceptInput()) ||
        !web_ || !widget_ || widget_->IsClosed() || !widget_->IsVisible() ||
        page->IsBeingDestroyed() || page->IsCrashed() ||
        page->GetDelegate() != this || web_->web_contents() != page) {
      return nullptr;
    }
    if (!focus.navigation_id &&
        (tab_command_ || !IsPrivateRowSite(focus.input_site) ||
         !PrivateRowCanTransferFocus() ||
         page->GetController().GetPendingEntry())) {
      return nullptr;
    }
    auto* frame = focus.document.AsRenderFrameHostIfValid();
    auto* view = page->GetRenderWidgetHostView();
    auto* native_view = view ? view->GetNativeView() : nullptr;
    auto* widget_view = widget_->GetNativeWindow();
    const HWND viewport = views::HWNDForWidget(widget_.get());
    if (!frame || frame != page->GetPrimaryMainFrame() || !native_view ||
        frame->GetView() != view || !widget_view ||
        !widget_view->Contains(native_view) ||
        (row_focus_visibility_.IsObserving() &&
         row_focus_visibility_.GetSource() != native_view) ||
        !IsOwnWindowClass(viewport, L"Chrome_WidgetWin_1") ||
        GetParent(viewport) != key_.window || !IsWindowVisible(viewport) ||
        !IsWindowEnabled(viewport)) {
      return nullptr;
    }

    if (!view->IsShowing()) {
      if (hidden_row_view && !focus.navigation_id)
        *hidden_row_view = native_view;
      return nullptr;
    }

    if (split_board_ && split_board_->split())
      return MountedPrivateRenderer(page);
    HWND panel = dock_ ? dock_->PanelEndpoint(page, viewport) : nullptr;
    HWND renderer = nullptr;
    for (HWND child = GetWindow(viewport, GW_CHILD); child;
         child = GetWindow(child, GW_HWNDNEXT)) {
      if (!IsOwnWindowClass(child, L"Chrome_RenderWidgetHostHWND") ||
          !IsWindowVisible(child) || !IsWindowEnabled(child)) {
        continue;
      }
      if (child == panel) {
        panel = nullptr;
        continue;
      }
      if (renderer)
        return nullptr;
      renderer = child;
    }
    return !panel && renderer ==
                         static_cast<content::RenderWidgetHostViewBase*>(view)
                             ->AccessibilityGetAcceleratedWidget()
               ? renderer
               : nullptr;
  }

  void MaybeQueuePageFocus() {
    if (page_focus_ && !page_focus_->queued &&
        PageFocusRenderer(*page_focus_)) {
      PostPageFocus();
    }
  }

  void PostPageFocus() {
    page_focus_->queued = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&PinnedPrivatePage::RestorePageFocus,
                                  weak_.GetWeakPtr(), page_focus_->serial));
  }

  void RestorePageFocus(uint64_t serial) {
    if (!page_focus_ || page_focus_->serial != serial)
      return;
    const auto saved = *page_focus_;
    if (GetFocus() != saved.input_site ||
        !IsPrivateDialogSite(saved.input_site)) {
      CancelPageFocus();
      return;
    }
    aura::Window* hidden_row_view = nullptr;
    const HWND renderer = PageFocusRenderer(saved, &hidden_row_view);
    // Reattaching a retained page can leave its Aura view hidden until Views
    // lays out the newly attached native view.
    if (hidden_row_view && !row_focus_visibility_.IsObserving() &&
        SetWindowSubclass(key_.window, WatchPageFocus,
                          reinterpret_cast<UINT_PTR>(this),
                          reinterpret_cast<DWORD_PTR>(this))) {
      row_focus_visibility_.Observe(hidden_row_view);
      page_focus_->queued = false;
      return;
    }
    CancelPageFocus();
    if (!renderer)
      return;
    const auto weak = weak_.GetWeakPtr();
    ::SetFocus(renderer);
    if (!weak || GetFocus() != renderer ||
        PageFocusRenderer(saved) != renderer) {
      return;
    }
    web_->RequestFocus();
    if (weak && GetFocus() == renderer &&
        PageFocusRenderer(saved) == renderer) {
      saved.page->Focus();
    }
  }

  bool MatchesCloseVetoPage(const CloseVetoFocus& saved) const {
    auto* page = CurrentPage();
    const auto* frame = saved.document.AsRenderFrameHostIfValid();
    if (!saved.page || saved.page.get() != page || !saved.widget ||
        saved.widget.get() != widget_.get() || saved.widget->IsClosed() ||
        !saved.render_view || !web_ || page->IsBeingDestroyed() ||
        page->IsCrashed() || page->GetDelegate() != this || !frame ||
        frame != page->GetPrimaryMainFrame() || !IsOwnedWindow()) {
      return false;
    }
    auto* view = page->GetRenderWidgetHostView();
    return view && view->GetNativeView() == saved.render_view.get();
  }

  bool MatchesCloseVetoFocus(const CloseVetoFocus& saved) const {
    if (!MatchesCloseVetoPage(saved) ||
        views::HWNDForWidget(widget_.get()) != saved.viewport ||
        !IsOwnWindowClass(saved.viewport, L"Chrome_WidgetWin_1") ||
        GetParent(saved.viewport) != key_.window ||
        !IsOwnWindowClass(saved.renderer_focus,
                          L"Chrome_RenderWidgetHostHWND") ||
        !IsChild(saved.viewport, saved.renderer_focus)) {
      return false;
    }
    auto* widget_view = widget_->GetNativeWindow();
    return widget_view && widget_view->Contains(saved.render_view.get());
  }

  // A background prompt can return focus only to the original selected page
  // of an explicitly requested whole-window close.
  bool MatchesBackgroundVetoOrigin(const CloseVetoFocus& saved) const {
    return saved.whole_window_close_url && saved.page &&
           !saved.page->GetController().GetPendingEntry() &&
           saved.page->GetLastCommittedURL() == *saved.whole_window_close_url;
  }

  void CaptureCloseVetoFocus(bool whole_window = false) {
    CancelCloseVetoFocus();
    auto* page = CurrentPage();
    if (!page || !widget_ || widget_->IsClosed() ||
        GetForegroundWindow() != key_.window) {
      return;
    }
    const HWND viewport = views::HWNDForWidget(widget_.get());
    const HWND focus = GetFocus();
    auto* frame = page->GetPrimaryMainFrame();
    auto* view = page->GetRenderWidgetHostView();
    auto* native_view = view ? view->GetNativeView() : nullptr;
    if (!frame || !native_view || !IsWindowVisible(viewport) ||
        !IsWindowEnabled(viewport) || !IsWindowVisible(focus) ||
        !IsWindowEnabled(focus)) {
      return;
    }
    CloseVetoFocus saved{page->GetWeakPtr(),
                         frame->GetWeakDocumentPtr(),
                         widget_->GetWeakPtr(),
                         native_view->GetWeakPtrAsWindow(),
                         viewport,
                         focus};
    if (MatchesCloseVetoFocus(saved)) {
      if (whole_window && !page->GetController().GetPendingEntry())
        saved.whole_window_close_url = page->GetLastCommittedURL();
      close_veto_focus_ = std::move(saved);
    }
  }

  static LRESULT CALLBACK WatchDialogFocus(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam,
                                           UINT_PTR id,
                                           DWORD_PTR data) {
    auto* page = reinterpret_cast<PinnedPrivatePage*>(data);
    if (page->close_veto_focus_ &&
        page->close_veto_focus_->dialog_site == hwnd) {
      if (message == WM_KILLFOCUS) {
        page->close_veto_focus_->dialog_focus_lost = true;
      }
      if (message == WM_NCDESTROY) {
        page->close_veto_focus_->dialog_site = nullptr;
        RemoveWindowSubclass(hwnd, WatchDialogFocus, id);
      }
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
  }

  void CaptureRetiringDialogSite(uint64_t token, bool background = false) {
    if (!close_veto_focus_) {
      return;
    }
    const HWND site = GetFocus();
    auto& saved = *close_veto_focus_;
    // The hidden Chromium renderer HWND is temporarily reparented. Check
    // its native ancestry after the viewport is shown and Chromium acks.
    if (GetForegroundWindow() != key_.window || !IsPrivateDialogSite(site) ||
        !MatchesCloseVetoPage(saved) || IsWindowVisible(saved.viewport) ||
        (background && !MatchesBackgroundVetoOrigin(saved)) ||
        !SetWindowSubclass(site, WatchDialogFocus,
                           reinterpret_cast<UINT_PTR>(this),
                           reinterpret_cast<DWORD_PTR>(this))) {
      CancelCloseVetoFocus();
      return;
    }
    saved.dialog_site = site;
    saved.prompt = token;
    saved.background_prompt = background;
  }

  void CancelCloseVetoFocus() {
    if (!close_veto_focus_) {
      return;
    }
    if (const HWND site = close_veto_focus_->dialog_site) {
      RemoveWindowSubclass(site, WatchDialogFocus,
                           reinterpret_cast<UINT_PTR>(this));
    }
    close_veto_focus_.reset();
  }

  void RestoreCloseVetoFocus(uint64_t token) {
    if (!close_veto_focus_ || token != close_veto_focus_->prompt) {
      return;
    }
    const auto saved = *close_veto_focus_;
    CancelCloseVetoFocus();
    const auto can_restore = [&] {
      return !ReaderCoversPage(saved.page.get()) &&
             (tabs_ ? CanAcceptTabInput() : CanAcceptInput()) &&
             !command_open_ && next_prompt_ == token && !GetCapture() &&
             MatchesCloseVetoFocus(saved) &&
             (!saved.background_prompt || MatchesBackgroundVetoOrigin(saved)) &&
             IsWindowVisible(saved.viewport) &&
             IsWindowEnabled(saved.viewport) &&
             IsWindowVisible(saved.renderer_focus) &&
             IsWindowEnabled(saved.renderer_focus);
    };
    if (saved.dialog_focus_lost || !can_restore() ||
        GetFocus() != saved.dialog_site ||
        !IsPrivateDialogSite(saved.dialog_site)) {
      return;
    }
    const auto weak = weak_.GetWeakPtr();
    ::SetFocus(saved.renderer_focus);
    if (!weak || !can_restore() || GetFocus() != saved.renderer_focus) {
      return;
    }
    if (tabs_) {
      if (web_->HasFocus())
        CurrentPage()->Focus();
      else
        web_->RequestFocus();
      return;
    }
    web_->RequestFocus();
    if (weak && can_restore() && GetFocus() == saved.renderer_focus) {
      CurrentPage()->Focus();
    }
  }

  bool Mount() {
    if (!IsPinnedPrivateBrowserContext(&*profile_))
      return false;
    auto page = content::WebContents::Create(
        content::WebContents::CreateParams(&*profile_));
    if (!page || !ProtectPinnedPrivatePage(*page, permits_))
      return false;

    views::WebView* web = nullptr;
    auto widget = MakeViewport(&web);
    if (!widget)
      return false;
    tools::PreparePage(page.get());
    page->SetDelegate(this);
    Observe(page.get());
    page_ = std::move(page);
    widget_ = std::move(widget);
    widget_->AddObserver(this);
    web_ = web;
    web_->SetWebContents(page_.get());
    Refresh();
    return true;
  }

  void Focus() {
    if (tabs_) {
      auto* page = CurrentPage();
      if (!page || ReaderCoversPage(page) || page->IsCrashed() ||
          page->IsBeingDestroyed() || !web_ || !widget_ ||
          !widget_->IsVisible() || command_open_ || !CanAcceptTabInput()) {
        return;
      }
      if (!web_->HasFocus()) {
        // WebView::OnFocus forwards the request to the attached WebContents.
        web_->RequestFocus();
      } else {
        const HWND native = GetFocus();
        if (!IsOwnWindowClass(native, L"Chrome_RenderWidgetHostHWND") ||
            !IsChild(views::HWNDForWidget(widget_.get()), native)) {
          page->Focus();
        }
      }
      return;
    }
    if (web_ && widget_ && widget_->IsVisible() && CanAcceptInput()) {
      web_->RequestFocus();
      page_->Focus();
    }
  }

  void ResetPage() {
    library_page_fade_.Reset();
    navigation_presentation_.reset();
    CancelPageFocus();
    CancelCloseVetoFocus();
    if (!page_)
      return;
    CancelDialogs(page_.get(), true);
    Observe(nullptr);
    page_->SetDelegate(nullptr);
    if (widget_) {
      if (web_) {
        widget_->RemoveObserver(this);
        web_->SetWebContents(nullptr);
      }
      web_ = nullptr;
      split_board_ = nullptr;
      widget_.reset();
    }
    page_.reset();
  }

  void PostClose() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&PinnedPrivatePage::FinishClose, weak_.GetWeakPtr()));
  }

  void FinishClose() {
    if (!close_requested_ || !close_pending_ || !IsOwnedWindow())
      return;
    ResetPage();
    ui_->close(key_);
  }

  void UpdateTargetURL(content::WebContents* page, const GURL& url) override;
  bool PreHandleMouseEvent(content::WebContents* page,
                           const blink::WebMouseEvent& event) override;
  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;

  void DidStartNavigation(content::NavigationHandle* navigation) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void DidChangeVisibleSecurityState() override;
  void RenderViewReady() override;
  void WebContentsDestroyed() override;

  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes flags) override;
  void LoadingStateChanged(content::WebContents* source, bool) override;

  void BeforeUnloadFired(content::WebContents* page,
                         bool proceed,
                         bool* proceed_to_fire_unload) override;

  void CloseContents(content::WebContents* page) override;
  void OnWidgetDestroying(views::Widget* widget) override;
  void OnWidgetThemeChanged(views::Widget* widget) override;
  void OnWindowVisibilityChanged(aura::Window* window, bool visible) override;
  void OnWindowDestroying(aura::Window* window) override;

  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents* page) override;

  void RunJavaScriptDialog(content::WebContents*,
                           content::RenderFrameHost*,
                           content::JavaScriptDialogType,
                           const std::u16string&,
                           const std::u16string&,
                           DialogClosedCallback,
                           bool* suppressed) override;

  void RunBeforeUnloadDialog(content::WebContents* page,
                             content::RenderFrameHost*,
                             bool reload,
                             DialogClosedCallback callback) override;

  void CancelDialogs(content::WebContents* page, bool) override;

  void CanDownload(const GURL&,
                   const std::string&,
                   base::OnceCallback<void(bool)> callback) override;

  bool HandleContextMenu(content::RenderFrameHost&,
                         const content::ContextMenuParams&) override;

  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents* page,
      const input::NativeWebKeyboardEvent& event) override;

  void RejectPagePresentation() {
    library_focus_after_presentation_.Reset();
    library_page_fade_.Settle(false);
  }

  void PublishPage(views::Widget* widget) {
    if (!page_presentation_bound_ || !IsOwnedWindow() ||
        widget_.get() != widget || !page_visible_ || page_library_ ||
        !library_page_fade_.ready())
      return;
    const auto weak = weak_.GetWeakPtr();
    const auto serial = page_layout_serial_;
    const bool published = present_page_(key_, page_presentation_context_,
                                         views::HWNDForWidget(widget));
    if (!weak || widget_.get() != widget || page_layout_serial_ != serial ||
        !page_visible_ || page_library_)
      return;
    if (!published)
      RejectPagePresentation();
    else if (library_page_fade_.ready() && library_focus_after_presentation_)
      std::move(library_focus_after_presentation_).Run();
  }

  const HWND owner_;
  const PrivateWindowKey key_;
  const raw_ref<Profile> profile_;
  const raw_ref<const PrivateWindowApi> ui_;
  const base::RepeatingCallback<bool(const GURL&)> permits_;
  const base::RepeatingCallback<void(const GURL&, std::u16string_view)> commit_;
  const base::RepeatingCallback<void(Action)> action_;
  const base::RepeatingCallback<bool(content::WebContents*)> is_insecure_;
  const base::RepeatingCallback<std::wstring(const GURL&)> address_label_;
  std::unique_ptr<content::WebContents> page_;
  std::unique_ptr<views::Widget> widget_;
  PinnedLibraryPageFade library_page_fade_;
  base::OnceClosure library_focus_after_presentation_;
  uint64_t library_activation_epoch_ = 0;
  PresentPinnedPrivateWindowPage present_page_ = nullptr;
  RAW_PTR_EXCLUSION void* page_presentation_context_ = nullptr;
  bool page_presentation_bound_ = false;
  RECT page_layout_{};
  uint64_t page_layout_serial_ = 0;
  bool page_visible_ = false, page_library_ = false;
  raw_ptr<views::WebView> web_ = nullptr;
  raw_ptr<PrivateSplitBoard> split_board_ = nullptr;
  raw_ptr<const PinnedSplitDropApi> split_ui_ = nullptr;
  raw_ptr<const SplitResizeApi> split_resize_ui_ = nullptr;
  RAW_PTR_EXCLUSION void* split_resize_context_ = nullptr;
  struct PrivateResize {
    uint64_t ticket, serial;
    PinnedPrivateSplit group;
    SplitResize draft;
    gfx::Rect bounds;
    RECT client, viewport_frame;
    UINT dpi;
    POINT origin;
    base::WeakPtr<views::Widget> widget;
  };
  std::optional<PrivateResize> split_resize_;
  struct ResizePane {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
  };
  std::vector<ResizePane> split_resize_panes_;
  std::optional<PinnedPrivateSplit> split_resize_group_;
  base::Uuid split_resize_selected_;
  uint64_t split_resize_generation_ = 0, split_resize_revision_ = 0,
           split_resize_input_ = 0;
  gfx::Rect split_resize_bounds_;
  UINT split_resize_dpi_ = 0;
  std::optional<PinnedPrivateSplit> ReadResizeGroup(uint64_t* revision);
  bool PublishSplitResize();
  bool MatchesResizePublication(const PinnedPrivateSplit& group,
                                uint64_t revision,
                                bool sizing_refresh = false) const;
  bool CurrentSplitResize();
  void RestoreSplitResize(const PrivateResize&);
  void CancelSplitResize(uint64_t serial = 0, bool restore = true);
  uint64_t BeginSplitResize(HWND,
                            uint64_t,
                            SplitResizeKind,
                            uint64_t,
                            POINT,
                            HWND);
  SplitResizeResult MoveSplitResize(HWND,
                                    uint64_t,
                                    uint64_t,
                                    POINT,
                                    HWND,
                                    bool released);
  bool EndSplitResize(HWND, uint64_t, uint64_t, POINT, HWND);
  bool AdjustSplitResize(HWND,
                         uint64_t,
                         SplitResizeKind,
                         SplitResizeAdjustment,
                         double);
  bool OwnsSplitResizeCapture(uint64_t, HWND, bool);
  bool ObserveSplitResize(const MSG&);
  RAW_PTR_EXCLUSION void* split_ui_context_ = nullptr;
  std::map<base::Uuid, uint64_t> split_rows_;
  uint64_t split_row_serial_ = 0;
  struct SplitGesture {
    uint64_t serial, ticket;
    base::Uuid source;
    content::WeakDocumentPtr document;
    base::WeakPtr<content::WebContents> page;
    base::Uuid selected;
    gfx::Rect bounds;
    bool released = false;
  };
  std::optional<SplitGesture> split_gesture_;
  bool split_command_ = false;
  bool PublishSplit();
  bool SplitAvailable(bool resize = false) const;
  bool SplitRow(const base::Uuid&, uint64_t) const;
  uint64_t PrepareSplitAction(const char*,
                              uint64_t,
                              PinnedSplitAction,
                              const char*,
                              bool query = false);
  bool CommitSplitAction(uint64_t);
  uint64_t PreviewSplit(const char*, uint64_t, uint64_t, POINT, bool);
  bool CommitSplitDrop(uint64_t, uint64_t);
  void CancelSplit(uint64_t);
  bool ReadSplitSource(const char*,
                       uint64_t,
                       void*,
                       VisitPinnedSplitDragSource);
  uint64_t PrepareSplitSidebar(const char*,
                               uint64_t,
                               int32_t,
                               const char*,
                               uint64_t,
                               bool);
  uint64_t PreparePrivatePlacement(const char*, uint64_t, int32_t, const char*);
  bool BeginSplitGesture(const base::Uuid&, uint64_t, uint64_t, bool);
  bool MatchSplitGesture(uint64_t, bool) const;
  bool sidebar_ = true;
  bool downloads_enabled_ = false;
  bool catalog_library_available_ = false;
  base::RepeatingCallback<bool(content::WebContents*,
                               const input::NativeWebKeyboardEvent&)>
      recent_key_;
  base::RepeatingClosure recent_changed_, recent_refused_;
  base::RepeatingCallback<bool(Action)> hover_close_;
  base::RepeatingClosure hover_changed_;
  base::RepeatingCallback<void(content::WebContents*, const GURL&)> hover_link_;
  base::RepeatingCallback<bool(content::WebContents*,
                               const blink::WebMouseEvent&)>
      hover_mouse_;

  base::RepeatingClosure clipboard_activated_;
  bool clipboard_activation_bound_ = false;
  PreparedCloseKey application_quit_key_;
  base::OnceCallback<void(bool)> application_quit_retired_;
  std::vector<content::WebContents::ScopedIgnoreInputEvents>
      application_quit_input_;
  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>
      application_quit_ax_;
  bool recent_presented_ = false;
  bool command_open_ = false;
  SetPageReloadEligibility set_reload_eligibility_ = nullptr;
  UpdatePinnedPrivateWindowPage update_page_ = nullptr;
  uint64_t navigation_update_epoch_ = 0;
  std::optional<NavigationPresentation> navigation_presentation_;
  bool close_requested_ = false;
  bool close_pending_ = false;
  uint64_t next_prompt_ = 0;
  uint64_t prompt_ = 0;
  DialogClosedCallback dialog_;
  std::optional<CloseVetoFocus> close_veto_focus_;
  std::optional<PageFocus> page_focus_;
  base::ScopedObservation<aura::Window, aura::WindowObserver>
      row_focus_visibility_{this};
  uint64_t next_focus_serial_ = 0;
  std::unique_ptr<PinnedPrivateTabPages> tabs_;
  raw_ptr<const SidebarFaviconsApi> favicons_api_ = nullptr;
  SyncPrivateWindowTabs sync_tabs_ = nullptr;
  PrivateTabAction tab_action_ = nullptr;
  std::optional<PinnedPrivateTabPages::CommandTarget> tab_command_;
  base::RepeatingCallback<std::unique_ptr<PinnedPrivateCommand>(bool, bool)>
      open_command_;
  base::RepeatingCallback<void(const std::string&)> catalog_action_;
  std::unique_ptr<PinnedPrivateCommand> private_command_;
  NativeCommandPresentation command_presentation_{true};
  std::wstring command_query_;
  std::optional<CommandOrigin> command_origin_;
  std::optional<std::pair<int32_t, std::string>> accepted_command_;
  HWND command_return_site_ = nullptr;
  bool command_return_pending_ = false;
  bool command_return_popup_ = false;
  bool command_return_cancelled_ = false;
  base::WeakPtr<content::WebContents> tab_dialog_page_;
  content::WeakDocumentPtr tab_dialog_document_;
  uint64_t tab_command_epoch_ = 0;
  bool tab_focus_after_command_ = false;
  bool tabs_presentation_failed_ = false;
  bool tabs_close_dispatched_ = false;
  base::WeakPtrFactory<PinnedPrivatePage> weak_{this};
};

inline PinnedPrivatePage::PinnedPrivatePage(
    HWND owner,
    PrivateWindowKey key,
    Profile& profile,
    const PrivateWindowApi& ui,
    base::RepeatingCallback<bool(const GURL&)> permits,
    base::RepeatingCallback<void(const GURL&, std::u16string_view)> commit,
    base::RepeatingCallback<void(Action)> action,
    base::RepeatingCallback<bool(content::WebContents*)> is_insecure,
    base::RepeatingCallback<std::wstring(const GURL&)> address_label)
    : owner_(owner),
      key_(key),
      profile_(profile),
      ui_(ui),
      permits_(std::move(permits)),
      commit_(std::move(commit)),
      action_(std::move(action)),
      is_insecure_(std::move(is_insecure)),
      address_label_(std::move(address_label)) {}

inline PinnedPrivatePage::~PinnedPrivatePage() {
  website_fullscreen_.Retire();
  DismissFind(false);
  CancelSplitResize(0, false);
  if (split_resize_ui_)
    split_resize_ui_->bind(key_.window, split_resize_context_, {});
  auto failed_quit = std::move(application_quit_retired_);
  RemoveWindowSubclass(key_.window, WatchPageFocus,
                       reinterpret_cast<UINT_PTR>(this));
  clipboard_activation_bound_ = false;
  clipboard_activated_.Reset();
  if (tabs_)
    ResetTabbedWindow();
  else
    ResetPage();
  if (failed_quit)
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(failed_quit), false));
}

inline std::unique_ptr<views::Widget> PinnedPrivatePage::MakeViewport(
    views::WebView** view) {
  auto widget = std::make_unique<tools::PageViewportWidget>();
  views::Widget::InitParams params(
      views::Widget::InitParams::CLIENT_OWNS_WIDGET,
      views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
  params.bounds = gfx::Rect(1, 1);
  params.opacity = views::Widget::InitParams::WindowOpacity::kTranslucent;
  widget->Init(std::move(params));
  widget->SetVisibilityAnimationTransition(views::Widget::ANIMATE_NONE);
  const HWND renderer = views::HWNDForWidget(widget.get());
  if (!IsWindow(renderer) || !IsOwnedWindow())
    return nullptr;
  SetWindowLongPtrW(
      renderer, GWL_STYLE,
      (GetWindowLongPtrW(renderer, GWL_STYLE) & ~WS_POPUP) | WS_CHILD);
  SetLastError(ERROR_SUCCESS);
  if ((!SetParent(renderer, key_.window) && GetLastError() != ERROR_SUCCESS) ||
      GetParent(renderer) != key_.window ||
      !InstallNativeResizeLoop(key_.window)) {
    return nullptr;
  }
  auto board = std::make_unique<PrivateSplitBoard>(
      *profile_,
      base::BindRepeating(
          [](base::WeakPtr<PinnedPrivatePage> owner,
             content::WebContents* page) {
            if (!owner || !owner->tabs_ || owner->tabs_->selected() == page)
              return;
            const auto id = std::ranges::find_if(
                owner->tabs_->rows(), [&](const auto& row) {
                  return owner->tabs_->Page(row.id) == page;
                });
            if (id == owner->tabs_->rows().end())
              return;
            const auto target = id->id;
            auto* frame = page->GetPrimaryMainFrame();
            if (!frame)
              return;
            base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                FROM_HERE,
                base::BindOnce(
                    [](base::WeakPtr<PinnedPrivatePage> owner, base::Uuid id,
                       base::WeakPtr<content::WebContents> page,
                       content::WeakDocumentPtr document) {
                      if (!owner || !page || !owner->SplitAvailable() ||
                          owner->split_resize_ || owner->split_gesture_ ||
                          owner->CurrentPage() == page.get() ||
                          owner->tabs_->Page(id) != page.get() ||
                          !document.AsRenderFrameHostIfValid() ||
                          document.AsRenderFrameHostIfValid() !=
                              page->GetPrimaryMainFrame())
                        return;
                      const HWND endpoint =
                          owner->MountedPrivateRenderer(page.get());
                      if (endpoint && GetFocus() == endpoint)
                        owner->tabs_->Select(owner->key_, id);
                    },
                    owner, target, page->GetWeakPtr(),
                    frame->GetWeakDocumentPtr()));
          },
          weak_.GetWeakPtr()),
      base::BindRepeating(
          [](base::WeakPtr<PinnedPrivatePage> owner, bool settled) {
            if (!owner)
              return;
            if (settled && !owner->split_gesture_ && !owner->command_open_)
              owner->PublishSplit();
            else
              owner->PublishSplitResize();
          },
          weak_.GetWeakPtr()));
  board->SetReaderLayout(base::BindRepeating(
      &PinnedPrivatePage::QueueReaderLayout, weak_.GetWeakPtr()));
  split_board_ = board.get();
  *view = board->selected_view();
  auto* dock = widget->InstallDock();
  dock_ = dock->GetDock();
  dock->AddChildView(std::unique_ptr<views::View>(std::move(board)));
  UpdateViewportBackground(*widget);
  return widget;
}

inline void PinnedPrivatePage::UpdateViewportBackground(views::Widget& widget) {
  const auto rgb = desktop::appearance::kPrivateBackground;
  const auto channel = [](double fraction) {
    return static_cast<uint8_t>(std::lround(fraction * 255));
  };
  const SkColor color =
      widget.GetNativeTheme()->forced_colors() !=
              ui::ColorProviderKey::ForcedColors::kNone
          ? widget.GetColorProvider()->GetColor(ui::kColorWindowBackground)
          : SkColorSetRGB(channel(rgb.red), channel(rgb.green),
                          channel(rgb.blue));
  widget.GetContentsView()->SetBackground(views::CreateSolidBackground(color));
}

inline views::WebView* PinnedPrivatePage::EnsureTabbedViewport() {
  if (!CanAcceptTabCommandInput())
    return nullptr;
  if (widget_)
    return web_.get();
  views::WebView* web = nullptr;
  auto widget = MakeViewport(&web);
  if (!widget)
    return nullptr;
  widget_ = std::move(widget);
  widget_->AddObserver(this);
  web_ = web;
  return web;
}

inline bool PinnedPrivatePage::BindTabs(
    PinnedPrivateTabPages::Callbacks callbacks,
    SyncPrivateWindowTabs sync,
    PrivateTabAction action) {
  if (!sync || !action || tabs_ || page_ || widget_)
    return false;
  const auto weak = weak_.GetWeakPtr();
  callbacks.ensure_viewport = base::BindRepeating(
      [](base::WeakPtr<PinnedPrivatePage> owner) -> views::WebView* {
        return owner ? owner->EnsureTabbedViewport() : nullptr;
      },
      weak);
  callbacks.owns_window = base::BindRepeating(
      [](base::WeakPtr<PinnedPrivatePage> owner, PrivateWindowKey key) {
        return owner && key == owner->key_ && owner->IsOwnedWindow();
      },
      weak);
  callbacks.can_accept_input = base::BindRepeating(
      [](base::WeakPtr<PinnedPrivatePage> owner, PrivateWindowKey key) {
        return owner && key == owner->key_ && owner->CanAcceptTabInput();
      },
      weak);
  callbacks.can_accept_command_input = base::BindRepeating(
      [](base::WeakPtr<PinnedPrivatePage> owner, PrivateWindowKey key) {
        return owner && key == owner->key_ && owner->CanAcceptTabCommandInput();
      },
      weak);
  if (callbacks.read_splits && callbacks.split) {
    callbacks.split_document_changed = base::BindRepeating(
        [](base::WeakPtr<PinnedPrivatePage> owner) {
          if (owner && owner->split_resize_group_ && owner->IsOwnedWindow())
            owner->PublishSplitResize();
        },
        weak);
    callbacks.mount = base::BindRepeating(
        [](base::WeakPtr<PinnedPrivatePage> owner,
           std::span<content::WebContents* const> pages,
           std::optional<SplitLayout> layout, content::WebContents* selected,
           SplitSizing sizing, bool animate) -> views::WebView* {
          if (!owner || !owner->IsOwnedWindow() ||
              (!owner->widget_ && !owner->EnsureTabbedViewport()) ||
              !owner->split_board_)
            return nullptr;
          if (owner->website_fullscreen_.active() &&
              !owner->website_fullscreen_.Owns(selected)) {
            owner->website_fullscreen_.Exit();
            if (!owner || !owner->split_board_ || !owner->IsOwnedWindow())
              return nullptr;
          }
          if (!owner->split_board_->Present(pages, layout, selected, animate,
                                            sizing) ||
              !owner)
            return nullptr;
          owner->web_ = owner->split_board_->selected_view();
          return owner->web_.get();
        },
        weak);
    callbacks.preview = base::BindRepeating(
        [](base::WeakPtr<PinnedPrivatePage> owner,
           std::span<content::WebContents* const> pages, SplitLayout layout,
           content::WebContents* moving) {
          return owner && owner->IsOwnedWindow() && owner->split_board_ &&
                 owner->split_board_->Preview(pages, layout, moving);
        },
        weak);
    callbacks.detach = base::BindRepeating(
        [](base::WeakPtr<PinnedPrivatePage> owner, content::WebContents* page) {
          if (owner && owner->split_board_)
            owner->split_board_->Detach(page);
        },
        weak);
  }
  callbacks.page_actions_changed =
      base::BindRepeating(&PinnedPrivatePage::QueuePageActionsUpdate, weak);
  callbacks.changed =
      base::BindRepeating(&PinnedPrivatePage::OnTabbedRowsChanged, weak);
  callbacks.close_window =
      base::BindRepeating(&PinnedPrivatePage::CloseTabbedWindow, weak);
  callbacks.close_refused =
      base::BindRepeating(&PinnedPrivatePage::OnTabbedCloseRefused, weak);
  tabs_ = PinnedPrivateTabPages::Create(key_, *profile_, *this,
                                        std::move(callbacks));
  if (!tabs_)
    return false;
  sync_tabs_ = sync;
  tab_action_ = action;
  return SyncTabbedRows() && weak && IsOwnedWindow();
}

inline PinnedPrivatePage::FindSession::FindSession(PinnedPrivatePage& owner,
                                                   content::WebContents* page)
    : WebContentsObserver(page), owner_(owner) {}
inline PinnedPrivatePage::FindSession::~FindSession() {
  Stop();
}

inline void PinnedPrivatePage::FindSession::DidReceiveFindReply(
    int id,
    int total,
    const gfx::Rect&,
    int ordinal,
    bool) {
  if (dismiss_pending_ || id != request_id_ ||
      web_contents() != owner_->CurrentPage())
    return;
  if (total >= 0)
    total_ = total;
  if (ordinal >= 0)
    ordinal_ = ordinal;
  if (!total_)
    ordinal_ = 0;
  Publish();
}
inline void PinnedPrivatePage::FindSession::PrimaryPageChanged(content::Page&) {
  ScheduleDismiss();
}
inline void PinnedPrivatePage::FindSession::WebContentsDestroyed() {
  ScheduleDismiss();
}

inline bool PinnedPrivatePage::RunFind(bool focus, bool forward) {
  auto* page = CurrentPage();
  if (!find_api_ || !CanAcceptTabCommandInput() || command_open_ ||
      !page_visible_ || page_library_ || !page || page->IsCrashed() ||
      page->IsBeingDestroyed() || page->GetDelegate() != this ||
      page->GetBrowserContext() != &*profile_ ||
      !page->IsDocumentOnLoadCompletedInPrimaryMainFrame())
    return false;
  CancelPageFocus();
  if (find_ && find_->web_contents() != page)
    DismissFind(false);
  const bool was_open = !!find_;
  if (!find_)
    find_ = std::make_unique<FindSession>(*this, page);
  if (!find_api_->show(key_, page_presentation_context_, focus)) {
    DismissFind(false);
    return false;
  }
  if (!focus || !was_open)
    FindText(find_query_, forward, !focus);
  return true;
}

inline void PinnedPrivatePage::FindText(std::u16string_view text,
                                        bool forward,
                                        bool next) {
  if (!find_ || !CanAcceptTabCommandInput() || command_open_ ||
      !page_visible_ || page_library_ || find_->web_contents() != CurrentPage())
    return;
  next = next && text == find_query_;
  find_query_ = text;
  if (text.empty() || text.find(u'\0') != text.npos) {
    find_->Stop();
    find_->Publish();
  } else {
    find_->Search(find_query_, forward, next);
  }
}

inline bool PinnedPrivatePage::DismissFind(bool focus) {
  if (!find_)
    return false;
  find_.reset();
  const auto weak = weak_.GetWeakPtr();
  find_api_->hide(key_, page_presentation_context_);
  if (weak && focus) {
    Focus();
    if (weak)
      QueuePrivateRowFocus(GetFocus());
  }
  return true;
}

inline bool PinnedPrivatePage::SyncTabbedRows() {
  if (find_ && find_->web_contents() != CurrentPage())
    DismissFind(false);
  const auto& rows = tabs_->rows();
  std::vector<std::string> ids;
  std::vector<std::wstring> titles;
  std::vector<PrivateTabRow> display;
  ids.reserve(rows.size());
  titles.reserve(rows.size());
  display.reserve(rows.size());
  for (const auto& row : rows) {
    ids.push_back(row.id.AsLowercaseString());
    titles.push_back(base::UTF16ToWide(row.title));
    display.push_back(
        {ids.back().c_str(), titles.back().c_str(), row.selected});
  }
  const auto weak = weak_.GetWeakPtr();
  const bool accepted =
      sync_tabs_(key_, display.data(), display.size(), tab_action_);
  if (!weak)
    return false;
  const bool split_accepted = accepted && (!split_ui_ || PublishSplit());
  if (weak && split_accepted && IsOwnedWindow())
    PublishFavicons();
  return split_accepted;
}

inline void PinnedPrivatePage::PublishFavicons() {
  if (!favicons_api_ || !tabs_ || !IsOwnedWindow() || tabs_close_dispatched_ ||
      tabs_presentation_failed_)
    return;
  struct Image {
    std::string id;
    std::vector<uint8_t> bytes;
  };
  std::vector<Image> images;
  for (const auto& row : tabs_->rows())
    images.push_back({row.id.AsLowercaseString(), tabs_->Favicon(row.id)});
  std::vector<SidebarFaviconDisplay> display;
  for (const auto& image : images)
    display.push_back({image.id.c_str(), 0, 0, L"", image.bytes.data(),
                       image.bytes.size(), nullptr, 0});
  favicons_api_->private_update(key_, display.data(), display.size());
}

inline void PinnedPrivatePage::OnTabbedRowsChanged(PrivateWindowKey key) {
  if (key != key_ || !IsOwnedWindow() || tabs_close_dispatched_ ||
      tabs_presentation_failed_)
    return;
  const auto weak = weak_.GetWeakPtr();
  const bool applied = !tabs_->projection_failed() && SyncTabbedRows();
  if (!weak || !IsOwnedWindow())
    return;
  tabs_presentation_failed_ = !applied;
  Refresh(applied ? L"" : L"Could not update private tabs.");
  if (weak && key == key_ && IsOwnedWindow() && recent_changed_)
    recent_changed_.Run();
}

inline bool PinnedPrivatePage::CommandSessionIsCurrent() const {
  return command_origin_ && tabs_ && CanAcceptTabCommandInput() &&
         command_origin_->epoch == tab_command_epoch_ && tab_command_ &&
         tabs_->TargetIsCurrent(*tab_command_);
}

inline bool PinnedPrivatePage::CommandOriginIsCurrent() const {
  if (!command_origin_ || !tabs_ || !CanAcceptTabCommandInput() ||
      command_origin_->epoch != tab_command_epoch_ ||
      command_origin_->tab != tabs_->selected_id())
    return false;
  auto* page = CurrentPage();
  if (!command_origin_->tab)
    return !page && !command_origin_->page;
  const auto* frame = command_origin_->document.AsRenderFrameHostIfValid();
  return page && page == command_origin_->page.get() &&
         !page->IsBeingDestroyed() && !page->IsCrashed() &&
         page->GetBrowserContext() == &*profile_ && frame &&
         page->GetPrimaryMainFrame() == frame &&
         !page->GetController().GetPendingEntry();
}

inline bool PinnedPrivatePage::CommandIsCurrent(
    const PinnedPrivateCommand* command) const {
  return command && private_command_.get() == command && command_open_ &&
         CommandSessionIsCurrent();
}

inline std::optional<PinnedPrivatePage::CommandSnapshot>
PinnedPrivatePage::ReadCommandSnapshot() {
  auto* const command = private_command_.get();
  if (!CommandIsCurrent(command))
    return std::nullopt;
  const auto rows = command->rows;
  const auto provider = command->provider;
  const auto decoration = command->decoration;
  const auto weak = weak_.GetWeakPtr();
  CommandSnapshot snapshot;
  snapshot.rows = rows.Run();
  if (!weak || !CommandIsCurrent(command))
    return std::nullopt;
  snapshot.provider = provider.Run();
  if (!weak || !CommandIsCurrent(command))
    return std::nullopt;
  if (!snapshot.provider.empty()) {
    snapshot.decoration = decoration.Run(-1);
    if (!weak || !CommandIsCurrent(command))
      return std::nullopt;
  }
  return snapshot;
}

inline void PinnedPrivatePage::QueryCommand(
    const wchar_t* query,
    int move,
    bool clear_provider,
    void* sink,
    CommandPresentationResults results) {
  if (!query || !results || command_presentation_.delivering() ||
      !CommandIsCurrent(private_command_.get()))
    return;
  auto* const command = private_command_.get();
  const auto weak = weak_.GetWeakPtr();
  const std::wstring text(query);
  if (command_query_ != text) {
    command_query_ = text;
    command_presentation_.Clear();
    const auto set_query = command->set_query;
    set_query.Run(base::WideToUTF16(text));
    if (!weak || !CommandIsCurrent(command))
      return;
  }
  if (clear_provider) {
    const auto clear = command->clear_provider;
    clear.Run();
    if (!weak || !CommandIsCurrent(command))
      return;
  }
  auto snapshot = ReadCommandSnapshot();
  if (!weak || !snapshot)
    return;
  if (move) {
    const auto change = command->move;
    change.Run(move);
    if (!weak || !CommandIsCurrent(command))
      return;
    snapshot = ReadCommandSnapshot();
    if (!weak || !snapshot)
      return;
  }
  command_presentation_.Publish(
      text, std::move(snapshot->rows), std::move(snapshot->provider),
      std::move(snapshot->decoration), false,
      base::BindRepeating(
          [](base::WeakPtr<PinnedPrivatePage> owner,
             const CommandDecoration& source, CommandPresentationKind, bool) {
            SidebarFaviconData icon;
            const auto tab = base::Uuid::ParseCaseInsensitive(source.tab);
            if (owner &&
                owner->CommandIsCurrent(owner->private_command_.get()) &&
                tab.is_valid())
              icon.live = owner->tabs_->Favicon(tab);
            return icon;
          },
          weak),
      sink, results);
}

inline bool PinnedPrivatePage::HoverCommand(uint64_t ticket, size_t index) {
  if (command_presentation_.delivering() ||
      command_presentation_.query() != command_query_)
    return false;
  const auto weak = weak_.GetWeakPtr();
  auto snapshot = ReadCommandSnapshot();
  if (!weak || !snapshot ||
      !command_presentation_.Matches(ticket, snapshot->rows, snapshot->provider,
                                     snapshot->decoration) ||
      index >= snapshot->rows.size() || !snapshot->rows[index].enabled)
    return false;
  const auto selected =
      std::ranges::find(snapshot->rows, true, &CommandRow::selected);
  if (selected == snapshot->rows.end())
    return false;
  const auto from = static_cast<size_t>(selected - snapshot->rows.begin());
  if (from == index)
    return false;
  const size_t distance = index > from ? index - from : from - index;
  if (distance > static_cast<size_t>(std::numeric_limits<int>::max()))
    return false;
  const int offset =
      index > from ? static_cast<int>(distance) : -static_cast<int>(distance);
  auto* const command = private_command_.get();
  const auto move = command->move;
  move.Run(offset);
  return weak && CommandIsCurrent(command);
}

inline CommandResult PinnedPrivatePage::SubmitCommand(uint64_t ticket,
                                                      size_t index,
                                                      bool use_index,
                                                      bool provider_only,
                                                      bool split) {
  if (split && (provider_only || !CommandOriginIsCurrent() ||
                CommandSplitStatus() != CommandSplitState::kReady))
    return CommandResult::kNone;
  if (command_presentation_.delivering() ||
      command_presentation_.query() != command_query_)
    return CommandResult::kNone;
  const auto weak = weak_.GetWeakPtr();
  auto snapshot = ReadCommandSnapshot();
  if (!weak || !snapshot ||
      !command_presentation_.Matches(ticket, snapshot->rows, snapshot->provider,
                                     snapshot->decoration) ||
      ((use_index || split) &&
       !NativeCommandPresentation::HasEnabledTarget(snapshot->rows, index,
                                                     use_index)))
    return CommandResult::kNone;
  auto* const command = private_command_.get();
  const auto submit = command->submit;
  auto result = submit.Run(
      use_index ? std::optional<size_t>(index) : std::nullopt, provider_only);
  if (!weak || !CommandIsCurrent(command))
    return CommandResult::kNone;
  if (result.first == AVEN_COMMAND_USE_PROVIDER) {
    command_query_.clear();
    command_presentation_.Clear();
    return CommandResult::kProvider;
  }
  if (provider_only)
    return CommandResult::kNone;
  if (result.first == AVEN_COMMAND_BROWSE_ACTIONS ||
      result.first == AVEN_COMMAND_RUN_ACTION) {
    if (split || split_command_ || !catalog_action_ || result.second.empty() ||
        !CommandOriginIsCurrent())
      return CommandResult::kNone;
    if (result.first == AVEN_COMMAND_BROWSE_ACTIONS)
      return CommandResult::kBrowse;
    accepted_command_ = std::move(result);
    return CommandResult::kDismiss;
  }
  if (result.first == AVEN_COMMAND_NAVIGATE ||
      result.first == AVEN_PROFILE_COMMAND_NEW_DOCUMENT) {
    const GURL url(result.second);
    if (result.first == AVEN_PROFILE_COMMAND_NEW_DOCUMENT &&
        (split || split_command_ || !url.SchemeIs("https")))
      return CommandResult::kNone;
    const GURL permitted =
        tabs_->Resolve(*tab_command_, base::UTF8ToUTF16(result.second));
    if (!weak || !CommandIsCurrent(command) || !url.is_valid() ||
        url != permitted)
      return CommandResult::kNone;
  } else if (result.first == AVEN_COMMAND_SELECT_TAB) {
    const auto tab = base::Uuid::ParseCaseInsensitive(result.second);
    if (!tab.is_valid() ||
        std::ranges::find(tabs_->rows(), tab, &PinnedPrivateTab::id) ==
            tabs_->rows().end())
      return CommandResult::kNone;
  } else {
    return CommandResult::kNone;
  }
  if (split || split_command_) {
    if (!CommandOriginIsCurrent())
      return CommandResult::kNone;
    // Keep the original document and revision until the command bar retires.
    PrivateSplitRequest request;
    request.target = tabs_->selected_id().value_or(base::Uuid());
    if (result.first == AVEN_COMMAND_NAVIGATE) {
      request.operation = 12;
      request.value = result.second;
    } else {
      request.operation = 0;
      request.target = base::Uuid::ParseCaseInsensitive(result.second);
    }
    if (!tabs_->PrepareCommandSplit(std::move(request)) || !weak)
      return CommandResult::kNone;
    split_command_ = true;
  }
  // Commit only when WinUI has hidden its command input and released browsing.
  accepted_command_ = std::move(result);
  return CommandResult::kDismiss;
}

inline bool PinnedPrivatePage::OpenNewDocument(
    base::RepeatingCallback<GURL(std::optional<base::Uuid>)> resolve) {
  if (!resolve || !tabs_ || command_open_ || tab_command_ ||
      !CanAcceptTabInput())
    return false;
  const auto weak = weak_.GetWeakPtr();
  const auto selected = tabs_->selected_id();
  const auto url = resolve.Run(selected);
  if (!weak || !url.SchemeIs("https") || !CanAcceptTabInput() ||
      tabs_->selected_id() != selected)
    return false;
  auto target = tabs_->BeginCommand(PinnedPrivateTabPages::Command::kNewTab);
  if (!weak)
    return false;
  if (!target)
    return false;
  const auto admitted = tabs_->Resolve(*target, base::UTF8ToUTF16(url.spec()));
  if (!weak)
    return false;
  if (admitted != url) {
    tabs_->CancelCommand();
    return false;
  }
  CancelPageFocus();
  base::WeakPtr<content::NavigationHandle> navigation;
  const bool opened = tabs_->Submit(*target, url, navigation);
  if (weak && opened && CanAcceptTabInput())
    Focus();
  return opened;
}

inline void PinnedPrivatePage::ReturnFromCommand() {
  command_return_pending_ = false;
  const HWND input_site = GetFocus();
  const bool same_site =
      input_site == command_return_site_ ||
      (command_return_popup_ && IsPrivateRowSite(input_site));
  const bool restore_focus =
      !command_return_cancelled_ && same_site && CanAcceptTabInput();
  const bool restore_origin = restore_focus && CommandOriginIsCurrent();
  const bool commit = CanAcceptTabInput() && CommandSessionIsCurrent() &&
                      (!split_command_ || CommandOriginIsCurrent());
  const bool dispatch = commit && CommandOriginIsCurrent();
  auto accepted = std::exchange(accepted_command_, std::nullopt);
  command_origin_.reset();
  const auto weak = weak_.GetWeakPtr();
  if (std::exchange(split_command_, false)) {
    tab_command_.reset();
    const bool saved = accepted && commit && tabs_->CommitCommandSplit();
    if (weak && !saved)
      tabs_->CancelCommand();
    if (weak && saved && restore_focus) {
      if (split_board_ && split_board_->split())
        QueuePrivateRowFocus(input_site);
      Focus();
    }
    if (weak && !saved)
      tabs_->RestoreSplit();
    if (weak && !accepted && restore_origin)
      Focus();
    if (weak)
      tabs_->CancelSplit();
    return;
  }
  if (accepted && accepted->first == AVEN_COMMAND_RUN_ACTION) {
    tab_command_.reset();
    tabs_->CancelCommand();
    if (weak && dispatch && restore_origin)
      Focus();
    if (weak && dispatch && catalog_action_ && CanAcceptTabInput() &&
        !command_open_ && !tab_command_) {
      const auto run = catalog_action_;
      run.Run(accepted->second);
    }
    return;
  }
  if (accepted && commit &&
      accepted->first == AVEN_PROFILE_COMMAND_NEW_DOCUMENT) {
    tab_command_.reset();
    tabs_->CancelCommand();
    tab_command_ = tabs_->BeginCommand(PinnedPrivateTabPages::Command::kNewTab);
    if (!weak || !tab_command_)
      return;
    tab_focus_after_command_ = restore_focus;
    SubmitTabbedAddress(GURL(accepted->second), restore_focus);
    return;
  }
  if (accepted && commit && accepted->first == AVEN_COMMAND_NAVIGATE) {
    tab_focus_after_command_ = restore_focus;
    SubmitTabbedAddress(GURL(accepted->second), restore_focus);
    return;
  }
  if (tab_command_) {
    tab_command_.reset();
    tabs_->CancelCommand();
  }
  if (accepted) {
    if (!commit || accepted->first != AVEN_COMMAND_SELECT_TAB)
      return;
    const auto tab = base::Uuid::ParseCaseInsensitive(accepted->second);
    if (!tabs_->Select(key_, tab) || !weak || tabs_->selected_id() != tab ||
        !restore_focus)
      return;
  } else if (!restore_origin) {
    return;
  }
  auto* const page = CurrentPage();
  const auto target = tabs_->selected_id();
  const auto epoch = tab_command_epoch_;
  const auto document = page && page->GetPrimaryMainFrame()
                            ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
                            : content::WeakDocumentPtr{};
  Focus();
  if (weak && !command_open_ && !tab_command_ && CanAcceptTabInput() &&
      tab_command_epoch_ == epoch && tabs_->selected_id() == target &&
      CurrentPage() == page && page &&
      document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame())
    QueuePrivateRowFocus(input_site);
}

inline bool PinnedPrivatePage::PasteAsNewTab(std::u16string_view text) {
  if (command_open_ || tab_command_ || !CanAcceptTabInput())
    return false;
  const auto weak = weak_.GetWeakPtr();
  auto target = tabs_->BeginCommand(PinnedPrivateTabPages::Command::kNewTab);
  if (!weak || !target)
    return false;
  const auto url = tabs_->Resolve(*target, text);
  if (!weak || !tabs_ || !tabs_->TargetIsCurrent(*target))
    return false;
  if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || !CanAcceptTabInput()) {
    tabs_->CancelCommand();
    return false;
  }
  CancelPageFocus();
  base::WeakPtr<content::NavigationHandle> navigation;
  const bool opened = tabs_->Submit(*target, url, navigation);
  if (weak && opened && CanAcceptTabInput())
    Focus();
  return opened;
}

inline GURL PinnedPrivatePage::ResolveTabbedAddress(
    std::u16string_view text) const {
  return command_open_ && tab_command_ && CanAcceptTabCommandInput()
             ? tabs_->Resolve(*tab_command_, text)
             : GURL();
}

inline void PinnedPrivatePage::SubmitTabbedAddress(const GURL& url,
                                                   bool restore_focus) {
  if (command_open_ || !tab_command_ || !CanAcceptTabCommandInput())
    return;
  auto target = std::exchange(tab_command_, std::nullopt);
  const bool previously_blank = !CurrentPage();
  const bool overlay_returned = std::exchange(tab_focus_after_command_, false);
  const auto epoch = tab_command_epoch_;
  const HWND input_site = GetFocus();
  const auto weak = weak_.GetWeakPtr();
  base::WeakPtr<content::NavigationHandle> navigation;
  const bool submitted = tabs_->Submit(*target, url, navigation);
  if (!weak)
    return;
  if (restore_focus && submitted && !tab_command_ &&
      tab_command_epoch_ == epoch)
    CaptureSubmitFocus(navigation, input_site);
  if (restore_focus && (overlay_returned || (submitted && previously_blank)))
    Focus();
}

inline void PinnedPrivatePage::RetireTabbedCommand(uint64_t epoch) {
  if (epoch != tab_command_epoch_ || command_open_ || !tab_command_ ||
      accepted_command_)
    return;
  tab_command_.reset();
  if (std::exchange(split_command_, false)) {
    tabs_->CancelSplit();
    tabs_->RestoreSplit();
  }
  tabs_->CancelCommand();
  if (std::exchange(tab_focus_after_command_, false))
    Focus();
}

inline void PinnedPrivatePage::HandleTabAction(PrivateWindowKey key,
                                               Action action,
                                               const char* id) {
  if (key != key_ || command_open_ || tab_command_ || !CanAcceptTabInput())
    return;
  if (action == Action::kNewTab && !id) {
    HandleTabbedWindowAction(action);
    return;
  }
  if (!id || (action != Action::kSelect && action != Action::kClose))
    return;
  const auto tab = base::Uuid::ParseLowercase(id);
  if (!tab.is_valid())
    return;
  CancelPageFocus();
  if (action == Action::kClose) {
    RequestTabbedClose(tab);
    return;
  }
  const auto epoch = tab_command_epoch_;
  const HWND input_site = GetFocus();
  const auto weak = weak_.GetWeakPtr();
  if (!tabs_->Select(key, tab) || !weak || tabs_->selected_id() != tab)
    return;
  Focus();
  if (weak && CanAcceptTabInput() && !tab_command_ && !command_open_ &&
      tab_command_epoch_ == epoch && tabs_->selected_id() == tab) {
    QueuePrivateRowFocus(input_site);
  }
}

inline void PinnedPrivatePage::HandleTabbedWindowAction(Action action,
                                                        size_t argument) {
  if (action == Action::kEndCommandSession) {
    if (!command_open_)
      return;
    command_open_ = false;
    command_return_pending_ = true;
    command_return_site_ = GetFocus();
    const HWND popup = GetAncestor(command_return_site_, GA_ROOT);
    command_return_popup_ =
        IsOwnWindowClass(popup,
                         L"Microsoft.UI.Content.PopupWindowSiteBridge") &&
        GetWindow(popup, GW_OWNER) == key_.window && IsWindowVisible(popup) &&
        IsWindowEnabled(popup);
    command_return_cancelled_ =
        !command_return_popup_ && !IsPrivateRowSite(command_return_site_);
    private_command_.reset();
    command_presentation_.Clear();
    // The WinUI legacy submit callback follows dismissal on this same stack.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&PinnedPrivatePage::RetireTabbedCommand,
                                  weak_.GetWeakPtr(), tab_command_epoch_));
    return;
  }
  if (action == Action::kClose && command_open_) {
    if (CanAcceptTabInput())
      ui_->command_bar(key_, nullptr);
    return;
  }
  if (action == Action::kCloseWindow) {
    if (!IsOwnedWindow() || dialog_ || tabs_->closing() ||
        tabs_close_dispatched_)
      return;
    const auto weak = weak_.GetWeakPtr();
    if (command_open_)
      ui_->command_bar(key_, nullptr);
    if (weak)
      RequestTabbedClose(std::nullopt);
    return;
  }
  // Dismissal is a one-shot callback. Always retire pending state, even
  // when the window lost foreground during the popup fade. ReturnFromCommand
  // independently checks input eligibility before committing or focusing.
  if (!command_open_ && command_return_pending_ &&
      (action == Action::kSelect || action == Action::kDismiss)) {
    ReturnFromCommand();
    return;
  }
  if (!CanAcceptTabInput())
    return;
  auto* page = CurrentPage();
  switch (action) {
    case Action::kLocation:
    case Action::kNewTab: {
      if (command_open_ || tab_command_)
        return;
      const bool location = action == Action::kLocation && page;
      const auto command = location ? PinnedPrivateTabPages::Command::kLocation
                                    : PinnedPrivateTabPages::Command::kNewTab;
      tab_command_ = tabs_->BeginCommand(command);
      if (!tab_command_)
        return;
      ++tab_command_epoch_;
      command_return_pending_ = false;
      command_return_cancelled_ = false;
      accepted_command_.reset();
      command_origin_ = CommandOrigin{
          tabs_->selected_id(), page ? page->GetWeakPtr() : nullptr,
          page && page->GetPrimaryMainFrame()
              ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
              : content::WeakDocumentPtr{},
          tab_command_epoch_};
      command_query_.clear();
      command_presentation_.Clear();
      command_open_ = true;
      const auto weak = weak_.GetWeakPtr();
      const auto epoch = tab_command_epoch_;
      if (open_command_) {
        const auto open = open_command_;
        auto command_session = open.Run(location, !split_command_);
        if (!weak || tab_command_epoch_ != epoch)
          return;
        if (!command_session || !command_open_ || !CommandSessionIsCurrent()) {
          command_open_ = false;
          tab_command_.reset();
          tabs_->CancelCommand();
          command_origin_.reset();
          command_presentation_.Clear();
          return;
        }
        if (!split_command_ && catalog_action_ &&
            command_session->configure_catalog) {
          int32_t capabilities =
              browser_shortcut_routing_ ? AVEN_COMMAND_SHORTCUTS : 0;
          if (browser_shortcut_routing_ && downloads_enabled_ &&
              catalog_library_available_)
            capabilities |= AVEN_COMMAND_DOWNLOADS | AVEN_COMMAND_MEDIA;
          command_session->configure_catalog.Run(capabilities);
        }
        private_command_ = std::move(command_session);
      }
      const std::wstring address =
          location ? base::UTF8ToWide(page->GetVisibleURL().spec()) : L"";
      ui_->command_bar(key_, address.c_str());
      return;
    }
    case Action::kClose:
      RequestTabbedClose(tabs_->selected_id());
      return;
    case Action::kSelect:
    case Action::kDismiss:
      if (!command_open_ && tab_command_)
        tab_focus_after_command_ = true;
      else
        Focus();
      return;
    case Action::kToggleSidebar: {
      if (command_open_)
        return;
      sidebar_ = !sidebar_;
      const auto weak = weak_.GetWeakPtr();
      ui_->sidebar(key_, sidebar_);
      if (weak)
        Focus();
      return;
    }
    case Action::kBack:
      if (!command_open_ && page && page->GetController().CanGoBack())
        page->GetController().GoBack();
      return;
    case Action::kForward:
      if (!command_open_ && page && page->GetController().CanGoForward())
        page->GetController().GoForward();
      return;
    case Action::kReload:
      if (!command_open_)
        ReloadOrStop(argument);
      return;
    default:
      return;
  }
}

inline void PinnedPrivatePage::RequestTabbedClose(
    std::optional<base::Uuid> tab) {
  if (!IsOwnedWindow() || dialog_ || tabs_->closing() ||
      tabs_close_dispatched_ || (tab && !CanAcceptTabInput()))
    return;
  CancelPageFocus();
  CaptureCloseVetoFocus(/*whole_window=*/!tab);
  const bool requested = tab ? tabs_->RequestTabClose(key_, *tab)
                             : tabs_->RequestWindowClose(key_);
  if (!requested) {
    CancelCloseVetoFocus();
    return;
  }
  tab_command_.reset();
  tab_focus_after_command_ = false;
}

inline void PinnedPrivatePage::FinishTabbedPrompt(uint64_t token, bool allow) {
  auto* page = tab_dialog_page_.get();
  const auto* frame = tab_dialog_document_.AsRenderFrameHostIfValid();
  tab_dialog_page_.reset();
  tab_dialog_document_ = {};
  prompt_ = 0;
  const bool eligible = page && frame && page->GetPrimaryMainFrame() == frame &&
                        tabs_->CanPresentUnload(page);
  allow = allow && eligible;
  const bool closing = tabs_->closing();
  const bool background = page != CurrentPage();
  if (!allow && eligible && closing) {
    CaptureRetiringDialogSite(token, background);
  } else {
    CancelCloseVetoFocus();
  }
  const auto weak = weak_.GetWeakPtr();
  std::move(dialog_).Run(allow, {});
  if (!allow && eligible && !closing) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&PinnedPrivatePage::Focus, weak));
  }
}

inline void PinnedPrivatePage::OnTabbedCloseRefused(PrivateWindowKey key) {
  if (key != key_ || !IsOwnedWindow())
    return;
  const auto weak = weak_.GetWeakPtr();
  if (recent_refused_)
    recent_refused_.Run();
  if (!weak || key != key_ || !IsOwnedWindow())
    return;
  if (!close_veto_focus_ || !close_veto_focus_->dialog_site) {
    CancelCloseVetoFocus();
    return;
  }
  const auto token = close_veto_focus_->prompt;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&PinnedPrivatePage::RestoreCloseVetoFocus,
                                weak_.GetWeakPtr(), token));
}

inline void PinnedPrivatePage::CloseTabbedWindow(PrivateWindowKey key) {
  if (key != key_ || !IsOwnedWindow() ||
      std::exchange(tabs_close_dispatched_, true))
    return;
  CancelCloseVetoFocus();
  ui_->close(key_);
}

inline void PinnedPrivatePage::ResetTabbedWindow() {
  const auto resize_weak = weak_.GetWeakPtr();
  CancelSplitResize(0, false);
  if (!resize_weak)
    return;
  if (split_resize_ui_) {
    split_resize_ui_->bind(key_.window, split_resize_context_, {});
    if (!resize_weak)
      return;
    split_resize_ui_ = nullptr;
    split_resize_context_ = nullptr;
    split_resize_group_.reset();
    split_resize_panes_.clear();
  }
  private_command_.reset();
  command_presentation_.Clear();
  command_origin_.reset();
  accepted_command_.reset();
  command_return_pending_ = false;
  library_page_fade_.Reset();
  navigation_presentation_.reset();
  CancelPageFocus();
  split_gesture_.reset();
  if (tabs_)
    tabs_->DetachAll();
  weak_.InvalidateWeakPtrs();
  CancelCloseVetoFocus();
  if (dialog_) {
    auto dismissed = std::move(dialog_);
    tab_dialog_page_.reset();
    tab_dialog_document_ = {};
    prompt_ = 0;
    if (IsOwnedWindow())
      ui_->unload(key_, 0, false);
    std::move(dismissed).Run(false, {});
  }
  tabs_.reset();
  if (widget_ && web_)
    widget_->RemoveObserver(this);
  web_ = nullptr;
  split_board_ = nullptr;
  split_ui_ = nullptr;
  widget_.reset();
}

inline void PinnedPrivatePage::UpdateTargetURL(content::WebContents* page,
                                               const GURL& url) {
  if (hover_link_)
    hover_link_.Run(page, url);
}

inline bool PinnedPrivatePage::PreHandleMouseEvent(
    content::WebContents* page,
    const blink::WebMouseEvent& event) {
  return hover_mouse_ && hover_mouse_.Run(page, event);
}

inline content::WebContents* PinnedPrivatePage::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (params.disposition != WindowOpenDisposition::kCurrentTab ||
      (tabs_ ? (tabs_close_dispatched_ || !tabs_->Permits(source, params.url))
             : (source != page_.get() || close_requested_ ||
                !permits_.Run(params.url)))) {
    return nullptr;
  }
  auto navigation = source->GetController().LoadURLWithParams(
      content::NavigationController::LoadURLParams(params));
  if (callback && navigation)
    std::move(callback).Run(*navigation);
  return source;
}

inline void PinnedPrivatePage::RenderViewReady() {
  MaybeQueuePageFocus();
}

inline void PinnedPrivatePage::WebContentsDestroyed() {
  navigation_presentation_.reset();
  CancelPageFocus();
}

inline void PinnedPrivatePage::DidStartNavigation(
    content::NavigationHandle* navigation) {
  if (page_focus_ && navigation->IsInPrimaryMainFrame() &&
      (!page_focus_->navigation_id ||
       navigation->GetNavigationId() != *page_focus_->navigation_id)) {
    CancelPageFocus();
  }
}

inline void PinnedPrivatePage::DidFinishNavigation(
    content::NavigationHandle* navigation) {
  const bool committed =
      navigation->IsInPrimaryMainFrame() && navigation->HasCommitted() &&
      !navigation->IsErrorPage() &&
      (tabs_
           ? tabs_->Permits(navigation->GetWebContents(), navigation->GetURL())
           : permits_.Run(navigation->GetURL()));
  if (page_focus_ && page_focus_->navigation_id &&
      navigation->GetNavigationId() == *page_focus_->navigation_id) {
    if (committed && !navigation->IsSameDocument()) {
      page_focus_->document =
          navigation->GetRenderFrameHost()->GetWeakDocumentPtr();
    } else {
      CancelPageFocus();
    }
  }
  if (tabs_) {
    MaybeQueuePageFocus();
    return;
  }
  const auto weak = weak_.GetWeakPtr();
  if (committed)
    commit_.Run(navigation->GetURL(), page_->GetTitle());
  if (!weak)
    return;
  Refresh();
  if (weak)
    MaybeQueuePageFocus();
}

inline void PinnedPrivatePage::DidChangeVisibleSecurityState() {
  if (!tabs_)
    Refresh();
}

inline void PinnedPrivatePage::NavigationStateChanged(
    content::WebContents* source,
    content::InvalidateTypes flags) {
  if (tabs_) {
    const auto weak = weak_.GetWeakPtr();
    if (source && tabs_->OwnsPage(source) &&
        (flags &
         (content::INVALIDATE_TYPE_TAB | content::INVALIDATE_TYPE_ICON)))
      PublishFavicons();
    if (weak && source && source == CurrentPage() && !tabs_->busy() &&
        !tabs_presentation_failed_)
      Refresh();
    return;
  }
  if (flags & content::INVALIDATE_TYPE_TITLE) {
    const GURL& committed = page_->GetLastCommittedURL();
    if (permits_.Run(committed))
      commit_.Run(committed, page_->GetTitle());
  }
  Refresh();
}

inline void PinnedPrivatePage::LoadingStateChanged(content::WebContents* source,
                                                   bool) {
  if (source && source == CurrentPage() && source->GetDelegate() == this &&
      source->GetBrowserContext() == &*profile_)
    Refresh();
}

inline void PinnedPrivatePage::BeforeUnloadFired(content::WebContents* page,
                                                 bool proceed,
                                                 bool* proceed_to_fire_unload) {
  if (tabs_) {
    tabs_->BeforeUnloadFired(page, proceed, proceed_to_fire_unload);
    return;
  }
  *proceed_to_fire_unload = false;
  if (page == page_.get() && close_requested_) {
    close_requested_ = proceed;
    close_pending_ = proceed;
    *proceed_to_fire_unload = proceed;
    if (!proceed && close_veto_focus_ && close_veto_focus_->dialog_site) {
      // The close latch is clear only after Chromium acknowledges the veto.
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&PinnedPrivatePage::RestoreCloseVetoFocus,
                         weak_.GetWeakPtr(), close_veto_focus_->prompt));
    } else {
      CancelCloseVetoFocus();
    }
  }
}

inline void PinnedPrivatePage::CloseContents(content::WebContents* page) {
  if (tabs_) {
    tabs_->CloseContents(page);
    return;
  }
  if (page == page_.get() && close_requested_ && close_pending_)
    PostClose();
}

inline void PinnedPrivatePage::OnWidgetDestroying(views::Widget* widget) {
  const auto resize_weak = weak_.GetWeakPtr();
  CancelSplitResize(0, false);
  if (!resize_weak)
    return;
  if (split_resize_ui_) {
    split_resize_group_.reset();
    split_resize_panes_.clear();
    split_resize_ui_->update(key_.window, split_resize_context_,
                             split_resize_generation_, nullptr, 0);
    if (!resize_weak)
      return;
  }
  if (widget == widget_.get()) {
    library_page_fade_.Reset();
    CancelPageFocus();
    if (tabs_) {
      tabs_->DetachAll();
      tabs_->ViewportDestroyed();
    }
    split_board_ = nullptr;
    web_ = nullptr;
    widget_->RemoveObserver(this);
  }
}

inline void PinnedPrivatePage::OnWidgetThemeChanged(views::Widget* widget) {
  if (widget == widget_.get())
    UpdateViewportBackground(*widget);
}

inline void PinnedPrivatePage::OnWindowVisibilityChanged(aura::Window* window,
                                                         bool visible) {
  auto* renderer = row_focus_visibility_.GetSource();
  if (!renderer || (window != renderer && !window->Contains(renderer)))
    return;
  if (!visible) {
    CancelPageFocus();
    return;
  }
  // Finish after Aura and the owning native site have completed showing.
  if (renderer->IsVisible() && page_focus_ && !page_focus_->queued)
    PostPageFocus();
}

inline void PinnedPrivatePage::OnWindowDestroying(aura::Window* window) {
  if (row_focus_visibility_.GetSource() == window)
    CancelPageFocus();
}

inline content::JavaScriptDialogManager*
PinnedPrivatePage::GetJavaScriptDialogManager(content::WebContents* page) {
  return (tabs_ ? tabs_->OwnsPage(page) : page == page_.get()) ? this : nullptr;
}

inline void PinnedPrivatePage::RunJavaScriptDialog(
    content::WebContents*,
    content::RenderFrameHost*,
    content::JavaScriptDialogType,
    const std::u16string&,
    const std::u16string&,
    DialogClosedCallback,
    bool* suppressed) {
  *suppressed = true;
}

inline void PinnedPrivatePage::RunBeforeUnloadDialog(
    content::WebContents* page,
    content::RenderFrameHost*,
    bool reload,
    DialogClosedCallback callback) {
  CancelPageFocus();
  const auto ticket = application_quit_key_;
  if (tabs_ && tabs_->HasPreparedClose(ticket) &&
      tabs_->CanPresentUnload(page) && !dialog_ && IsOwnedWindow() &&
      GetForegroundWindow() != key_.window) {
    const auto weak = weak_.GetWeakPtr();
    const auto retained = page->GetWeakPtr();
    ui_->activate(key_);
    if (!weak || !retained || !tabs_ || !tabs_->HasPreparedClose(ticket)) {
      std::move(callback).Run(false, {});
      return;
    }
  }
  if ((tabs_ ? !tabs_->CanPresentUnload(page) : page != page_.get()) ||
      dialog_ || !IsOwnedWindow() || GetForegroundWindow() != key_.window) {
    std::move(callback).Run(false, {});
    return;
  }
  if (!(tabs_ ? tabs_->closing() : close_requested_) ||
      (close_veto_focus_ && close_veto_focus_->dialog_site)) {
    CancelCloseVetoFocus();
  }
  if (tabs_) {
    auto* frame = page->GetPrimaryMainFrame();
    if (!frame) {
      std::move(callback).Run(false, {});
      return;
    }
    tab_dialog_page_ = page->GetWeakPtr();
    tab_dialog_document_ = frame->GetWeakDocumentPtr();
  }
  prompt_ = ++next_prompt_;
  dialog_ = std::move(callback);
  ui_->unload(key_, prompt_, reload);
}

inline void PinnedPrivatePage::CancelDialogs(content::WebContents* page, bool) {
  if (tabs_) {
    if (!dialog_ || !page || tab_dialog_page_.get() != page)
      return;
    CancelCloseVetoFocus();
    tab_dialog_page_.reset();
    tab_dialog_document_ = {};
    prompt_ = 0;
    auto dismissed = std::move(dialog_);
    if (IsOwnedWindow())
      ui_->unload(key_, 0, false);
    std::move(dismissed).Run(false, {});
    return;
  }
  if (page == page_.get() && dialog_) {
    CancelCloseVetoFocus();
    prompt_ = 0;
    if (IsOwnedWindow())
      ui_->unload(key_, 0, false);
    std::move(dialog_).Run(false, {});
  }
}

inline HWND PinnedPrivatePage::DownloadViewport(content::WebContents& page,
                                                const GURL& url,
                                                bool chooser_result) const {
  if (!CanUsePrivateDownloads() || (!chooser_result && !CanAcceptInput()) ||
      &page != CurrentPage() || page.GetDelegate() != this ||
      page.GetBrowserContext() != &*profile_ || page.IsBeingDestroyed() ||
      page.IsCrashed() || !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
      url.has_password() || !web_ || web_->web_contents() != &page ||
      !widget_ || !widget_->IsVisible() || widget_->IsClosed() ||
      !(tabs_ ? tabs_->Permits(&page, url) : permits_.Run(url))) {
    return nullptr;
  }
  const HWND viewport = views::HWNDForWidget(widget_.get());
  if (!viewport || GetParent(viewport) != key_.window ||
      GetWindowThreadProcessId(viewport, nullptr) != GetCurrentThreadId() ||
      !IsWindowVisible(viewport)) {
    return nullptr;
  }
  return viewport;
}

inline void PinnedPrivatePage::RunFileChooser(
    content::RenderFrameHost* frame,
    scoped_refptr<content::FileSelectListener> listener,
    const blink::mojom::FileChooserParams& params) {
  file_input_.Run(
      frame, std::move(listener), params, CurrentPage(), key_.window,
      widget_.get(),
      base::BindRepeating(
          [](base::WeakPtr<PinnedPrivatePage> owner, PrivateWindowKey key,
             content::WebContents* page) {
            return owner && owner->key_ == key && owner->IsOwnedWindow() &&
                   !Desktop::ApplicationQuitPending() &&
                   !owner->close_requested_ && !owner->close_pending_ &&
                   !owner->dialog_ && !owner->command_open_ &&
                   !owner->recent_presented_ && !owner->page_library_ &&
                   owner->page_visible_ && owner->library_page_fade_.ready() &&
                   !owner->tabs_presentation_failed_ &&
                   !owner->tabs_close_dispatched_ &&
                   (!owner->tabs_ ||
                    (!owner->tabs_->busy() && !owner->tabs_->closing())) &&
                   owner->CurrentPage() == page &&
                   page->GetDelegate() == owner.get() &&
                   page->GetBrowserContext() == &*owner->profile_ &&
                   owner->profile_->IsOffTheRecord() &&
                   !owner->profile_->ShutdownStarted() && owner->web_ &&
                   owner->web_->web_contents() == page &&
                   owner->web_->IsDrawn();
          },
          weak_.GetWeakPtr(), key_));
}

inline void PinnedPrivatePage::CanDownload(
    const GURL&,
    const std::string&,
    base::OnceCallback<void(bool)> callback) {
  std::move(callback).Run(false);
}

inline bool PinnedPrivatePage::HandleContextMenu(
    content::RenderFrameHost&,
    const content::ContextMenuParams&) {
  return true;
}

inline content::KeyboardEventProcessingResult
PinnedPrivatePage::PreHandleKeyboardEvent(
    content::WebContents* page,
    const input::NativeWebKeyboardEvent& event) {
  using Key = blink::WebInputEvent;
  using Result = content::KeyboardEventProcessingResult;
  if (website_fullscreen_.HandleEscape(page, event))
    return Result::HANDLED;
  const int modifiers = event.GetModifiers();
  if (page == CurrentPage() && !(modifiers & Key::kIsComposing) &&
      recent_key_ && recent_key_.Run(page, event))
    return Result::HANDLED;
  if (browser_shortcut_routing_)
    return Result::NOT_HANDLED;
  const bool find_key =
      (event.windows_key_code == ui::VKEY_F &&
       (modifiers & Key::kKeyModifiers) == Key::kControlKey) ||
      (event.windows_key_code == ui::VKEY_G &&
       ((modifiers & Key::kKeyModifiers) == Key::kControlKey ||
        (modifiers & Key::kKeyModifiers) ==
            (Key::kControlKey | Key::kShiftKey)));
  const bool dismiss_find = find_ &&
                            event.windows_key_code == ui::VKEY_ESCAPE &&
                            !(modifiers & Key::kKeyModifiers);
  if ((find_key || dismiss_find) && page == CurrentPage() &&
      CanAcceptTabInput() && event.GetType() == Key::Type::kRawKeyDown &&
      !(modifiers & Key::kIsComposing)) {
    auto* frame = page->GetPrimaryMainFrame();
    if (frame && !(modifiers & Key::kIsAutoRepeat))
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(
                         [](base::WeakPtr<PinnedPrivatePage> owner,
                            base::WeakPtr<content::WebContents> page,
                            content::WeakDocumentPtr document, bool dismiss,
                            bool focus, bool forward) {
                           if (!owner || !page ||
                               page.get() != owner->CurrentPage() ||
                               !owner->CanAcceptTabInput() ||
                               document.AsRenderFrameHostIfValid() !=
                                   page->GetPrimaryMainFrame())
                             return;
                           if (dismiss)
                             owner->DismissFind(true);
                           else
                             owner->RunFind(focus, forward);
                         },
                         weak_.GetWeakPtr(), page->GetWeakPtr(),
                         frame->GetWeakDocumentPtr(), dismiss_find,
                         event.windows_key_code == ui::VKEY_F,
                         !(modifiers & Key::kShiftKey)));
    return Result::HANDLED;
  }
  if (page != CurrentPage() ||
      !(tabs_ ? CanAcceptTabInput() : CanAcceptInput()) ||
      event.GetType() != Key::Type::kRawKeyDown ||
      (modifiers & Key::kIsComposing) ||
      (modifiers & Key::kKeyModifiers) != Key::kControlKey) {
    return Result::NOT_HANDLED;
  }
  Action action;
  switch (event.windows_key_code) {
    case ui::VKEY_L:
      action = Action::kLocation;
      break;
    case ui::VKEY_T:
      action = Action::kNewTab;
      break;
    case ui::VKEY_W:
      action = Action::kClose;
      break;
    case ui::VKEY_R:
      action = Action::kReload;
      break;
    case ui::VKEY_S:
      action = Action::kToggleSidebar;
      break;
    default:
      return Result::NOT_HANDLED;
  }
  if (!(modifiers & Key::kIsAutoRepeat)) {
    auto* runner = base::SingleThreadTaskRunner::GetCurrentDefault().get();
    auto* frame = page->GetPrimaryMainFrame();
    if (!frame)
      return Result::NOT_HANDLED;
    runner->PostTask(FROM_HERE,
                     base::BindOnce(
                         [](base::WeakPtr<PinnedPrivatePage> owner,
                            base::WeakPtr<content::WebContents> page,
                            content::WeakDocumentPtr document, Action key) {
                           const auto* frame =
                               document.AsRenderFrameHostIfValid();
                           if (owner && page && frame &&
                               page.get() == owner->CurrentPage() &&
                               (owner->tabs_ ? owner->CanAcceptTabInput()
                                             : owner->CanAcceptInput()) &&
                               frame == page->GetPrimaryMainFrame()) {
                             owner->Handle(key);
                           }
                         },
                         weak_.GetWeakPtr(), page->GetWeakPtr(),
                         frame->GetWeakDocumentPtr(), action));
  }
  return Result::HANDLED;
}

inline content::WebContents* PinnedPrivatePage::AddNewContents(
    content::WebContents* source,
    std::unique_ptr<content::WebContents> page,
    const GURL&,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures&,
    bool user_gesture,
    bool* was_blocked) {
  if (disposition == WindowOpenDisposition::kNewPictureInPicture) {
    auto* manager = PictureInPictureWindowManager::GetInstance();
    if (!source || source != CurrentPage() || !page ||
        page->GetBrowserContext() != source->GetBrowserContext() ||
        !page->GetPictureInPictureOptions() ||
        !manager->IsSupportedForDocumentPictureInPicture(
            source->GetLastCommittedURL())) {
      if (was_blocked)
        *was_blocked = true;
      return nullptr;
    }
    auto options = *page->GetPictureInPictureOptions();
    auto child = page->GetWeakPtr();
    manager->EnterStandaloneDocumentPictureInPicture(
        source, std::move(page), std::move(options), user_gesture);
    if (!child && was_blocked)
      *was_blocked = true;
    return child.get();
  }
  if (was_blocked)
    *was_blocked = true;
  return nullptr;
}
inline content::PictureInPictureResult PinnedPrivatePage::EnterPictureInPicture(
    content::WebContents* source) {
  if (!source || source != CurrentPage() || source->IsBeingDestroyed())
    return content::PictureInPictureResult::kNotSupported;
  return EnterVideoPicture(source);
}
inline void PinnedPrivatePage::ExitPictureInPicture() {
  auto* current =
      PictureInPictureWindowManager::GetInstance()->GetWebContents();
  if (current && current->GetDelegate() == this)
    DeferPictureExit(current);
}
inline bool PinnedPrivatePage::CanEnterFullscreenModeForTab(
    content::RenderFrameHost* frame) {
  return website_fullscreen_.CanEnter(frame, this, WebsitePage(),
                                      website_route_);
}

inline void PinnedPrivatePage::EnterFullscreenModeForTab(
    content::RenderFrameHost* frame,
    const blink::mojom::FullscreenOptions&) {
  website_fullscreen_.Enter(
      frame, this, WebsitePage(), website_route_,
      base::BindRepeating(&PinnedPrivatePage::RefreshWebsiteLayout,
                          weak_.GetWeakPtr()));
}

inline void PinnedPrivatePage::ExitFullscreenModeForTab(
    content::WebContents* page) {
  website_fullscreen_.End(page);
}

inline bool PinnedPrivatePage::IsFullscreenForTabOrPending(
    const content::WebContents* page) {
  return website_fullscreen_.Owns(page);
}

}  // namespace aven

#include "aven_desktop/pinned_private_split.h"
#include "aven_desktop/pinned_private_split_resize.h"

#endif
