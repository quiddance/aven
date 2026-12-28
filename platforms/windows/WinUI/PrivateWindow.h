#ifndef AVEN_WINDOWS_WINUI_PRIVATE_WINDOW_H_
#define AVEN_WINDOWS_WINUI_PRIVATE_WINDOW_H_

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <limits>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "AvenPrompt.h"
#include "../chromium/private_window_bridge.h"
#include "AppIcon.h"
#include "AddressBar.h"
#include "CommandBar.h"
#include "CommandScrim.h"
#include "DownloadViews.h"
#include "LibraryView.h"
#include "PageFindBar.h"
#include "SidebarIcons.h"
#include "SidebarMotion.h"
#include "RecentTabs.h"
#include "QuickView.h"
#include "PrivateSplitSurface.h"
#include "ShortcutUi.h"
#include "WebsiteFullscreen.h"
#include "TitleBar.h"
#include "Toast.h"
#include "PageActions.h"

namespace aven::winui {

class PrivateWindow : public std::enable_shared_from_this<PrivateWindow> {
 public:
  PrivateWindow(PrivateWindowCallbacks callbacks,
                std::function<void()> retire,
                bool pinned = false)
      : callbacks_(callbacks),
        retire_(std::move(retire)),
        pinned_(pinned),
        address_(style_),
        find_bar_(
            style_,
            [this](const wchar_t* text, bool forward, bool next) {
              if (callbacks_.browser.find)
                callbacks_.browser.find(callbacks_.browser.context, text,
                                        forward, next);
            },
            [this] {
              if (callbacks_.browser.dismiss_find)
                callbacks_.browser.dismiss_find(callbacks_.browser.context);
            }) {}

  ~PrivateWindow() {
    sidebar_animations_changed_.revoke();
    sidebar_motion_shown_ = false;
    StopSidebarMotion(false);
  }

  bool Open(HWND owner, uint64_t generation, bool right) {
    window_ = Window();
    window_.Title(L"Aven — Private Browsing");
    SetAppIcon(window_.AppWindow());
    HWND hwnd = nullptr;
    check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
    if (GetWindow(hwnd, GW_OWNER) != owner) {
      window_.Close();
      window_ = nullptr;
      return false;
    }
    key_ = {hwnd, generation};
    auto app_window = window_.AppWindow();
    app_window.IsShownInSwitchers(false);
    Build(right);
    window_.Content(root_);
    const auto weak = weak_from_this();
    if (title_bar_) {
      InstallTitleBar(app_window);
      root_.LayoutUpdated([weak](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->UpdateTitleInputRegions();
      });
    }
    window_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Layout();
    });
    if (Windows::Foundation::Metadata::ApiInformation::IsEventPresent(
            L"Windows.UI.ViewManagement.UISettings",
            L"AnimationsEnabledChanged"))
      sidebar_animations_changed_ = colors_.AnimationsEnabledChanged(
          auto_revoke, [weak, queue = root_.DispatcherQueue()](auto&&, auto&&) {
            queue.TryEnqueue([weak] {
              if (auto self = weak.lock()) {
                if (self->downloads_)
                  self->downloads_->MotionChanged();
                self->StopSidebarMotion();
              }
            });
          });
    sidebar_host_.Unloaded([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->StopSidebarMotion();
    });
    window_.Activated([weak](auto&&, const auto& args) {
      if (auto self = weak.lock()) {
        // AbortOpen detaches the XAML window before Close can synchronously
        // deliver a final deactivation. Its browser callbacks may be retired.
        if (!self->window_ || self->close_queued_ ||
            self->application_quit_key_)
          return;
        if (args.WindowActivationState() ==
            WindowActivationState::Deactivated) {
          self->website_.Exit();
          if (!self->window_ || self->close_queued_)
            return;
          if (self->library_)
            self->library_->CancelReturn();
          if (self->split_surface_)
            self->split_surface_->InterruptSelectedTabReveal();
          self->StopSidebarMotion();
        }
        self->ApplyTheme();
        if (args.WindowActivationState() ==
                WindowActivationState::Deactivated &&
            self->page_actions_)
          self->page_actions_->OnOwnerDeactivated();
        if (args.WindowActivationState() ==
                WindowActivationState::Deactivated &&
            self->recent_ && self->recent_->open() &&
            !self->recent_->OwnsForeground())
          self->recent_->Cancel();
        if (args.WindowActivationState() ==
                WindowActivationState::Deactivated &&
            self->downloads_) {
          self->downloads_->OnOwnerDeactivated();
        }
        if (args.WindowActivationState() ==
                WindowActivationState::Deactivated &&
            self->library_ && self->library_->open() &&
            !self->library_->media_open() &&
            !IsDownloadPrintDialog(self->key_.window,
                                   self->activation_target_) &&
            !IsDownloadPrintDialog(self->key_.window, GetForegroundWindow()) &&
            !self->CanUseTitleMenu())
          self->CloseLibrary(false);
      }
    });
    SetWindowSubclass(hwnd, WindowSubclass, 1,
                      reinterpret_cast<DWORD_PTR>(this));
    app_window.Closing([weak](auto&&, const auto& args) {
      if (auto self = weak.lock(); self && !self->close_queued_) {
        args.Cancel(true);
        self->website_.Exit();
        if (!self->window_ || self->close_queued_)
          return;
        if (!self->close_request_queued_) {
          self->close_request_queued_ =
              self->window_.DispatcherQueue().TryEnqueue([weak] {
                if (auto current = weak.lock(); current && current->window_) {
                  current->close_request_queued_ = false;
                  if (!current->close_queued_)
                    current->Send(Action::kCloseWindow);
                }
              });
        }
      }
    });
    window_.Closed([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->OnClosed();
    });

    RECT work{};
    MONITORINFO monitor{sizeof(monitor)};
    if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                        &monitor))
      work = monitor.rcWork;
    RECT source{};
    if (GetWindowRect(owner, &source) && work.right > work.left &&
        work.bottom > work.top) {
      const auto dpi = GetDpiForWindow(owner);
      const int initial_width =
          pinned_ ? appearance::kInitialWindowWidth : 1000;
      const int initial_height =
          pinned_ ? appearance::kInitialWindowHeight : 720;
      const auto width =
          std::min<int>(work.right - work.left, MulDiv(initial_width, dpi, 96));
      const auto height = std::min<int>(work.bottom - work.top,
                                        MulDiv(initial_height, dpi, 96));
      const auto offset = MulDiv(44, dpi, 96);
      const auto x =
          std::clamp<int>(source.left + offset, work.left, work.right - width);
      const auto y =
          std::clamp<int>(source.top + offset, work.top, work.bottom - height);
      app_window.MoveAndResize({x, y, width, height});
    }
    Activate();
    Layout();
    return true;
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (application_quit_key_ && application_quit_key_ != key))
      return false;
    if (pending)
      website_.Exit();
    if (command_ && !command_->SetApplicationQuit(key, pending))
      return false;
    application_quit_key_ = pending ? key : PreparedCloseKey{};
    root_.IsHitTestVisible(!pending);
    return true;
  }
  Microsoft::UI::Xaml::XamlRoot ApplicationQuitRoot() const {
    return root_.XamlRoot();
  }
  Microsoft::UI::Xaml::XamlRoot ApplicationQuitPreviewRoot(
      void* context,
      PinnedQuickViewKey key) const {
    return OwnsHoverQuickView(context, key) ? root_.XamlRoot() : nullptr;
  }
  void ActivateApplicationQuit() {
    if (window_)
      window_.Activate();
  }

  bool BindPageActions(void* context, PageActionCallback action) {
    if (!OwnsRecentOwner(key_.window, context) || !page_actions_ ||
        close_queued_)
      return false;
    page_action_ = action;
    page_actions_->Bind(context, action);
    page_actions_->Update(nullptr);
    page_actions_->Anchor().Visibility(action ? Visibility::Visible
                                              : Visibility::Collapsed);
    Layout();
    return true;
  }
  void UpdatePageActions(const PageActionDisplay* display,
                         const PageConnectionDisplay* connection = nullptr,
                         const PageToolsDisplay* tools = nullptr) {
    if (page_actions_ && page_action_)
      page_actions_->Update(display, connection, tools);
  }
  void SetPageActionDevTools(bool available) {
    if (page_actions_)
      page_actions_->SetDevTools(available);
  }
  void SetPageActionCertificate(bool available) {
    if (page_actions_)
      page_actions_->SetCertificate(available);
  }
  void SetPageTools(const PageToolBinding* binding) {
    if (page_actions_ && page_action_)
      page_actions_->SetTools(binding);
  }

  bool SetReader(const ReaderDisplay& data, const ReaderBlockDisplay* blocks) {
    if (!page_actions_ || !page_action_ ||
        (data.event == ReaderEvent::kShow &&
         (page_actions_->open() || !CanUsePageActions())))
      return false;
    if (!page_actions_->SetReader(data, blocks))
      return false;
    if (data.event == ReaderEvent::kUnavailable && data.title)
      copy_toast_->Show(root_.XamlRoot(), data.title, PinnedToastSymbol::kPage);
    return true;
  }

  bool CanUsePageActions(bool allow_find = false,
                         bool allow_empty_launcher = false) const {
    if (!page_actions_ || !page_action_ ||
        (!mounted_ && !allow_empty_launcher) || !ready_ ||
        application_quit_key_ || !CanUseTitleMenu() || GetCapture() ||
        quick_view_ || (recent_ && recent_->open()) ||
        (library_ && library_->blocks_page()) ||
        (command_ && command_->composing()) || find_bar_.composing())
      return false;
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root_.XamlRoot())) {
      const auto child = popup.Child();
      if (!page_actions_->OwnsPopup(child) &&
          !page_actions_->OwnsReader(child) &&
          !(split_surface_ &&
            split_surface_->OwnsIdlePopup(key_.window, popup)) &&
          !(allow_find && find_open_ && find_bar_.OwnsPopup(child)) &&
          !copy_toast_->OwnsPopup(child) &&
          (!child || !child.try_as<ToolTip>()))
        return false;
    }
    return true;
  }
  bool OpenPageActions() {
    if (!CanUsePageActions() || page_actions_->open())
      return false;
    if (downloads_)
      downloads_->Close();
    copy_toast_->Close();
    return page_actions_->Open();
  }
  bool CanActInPageActions() const {
    return CanUsePageActions() && page_actions_->open();
  }
  void ClosePageActions() {
    if (page_actions_)
      page_actions_->Close();
  }
  void RetirePageActions() {
    if (page_actions_)
      page_actions_->Retire();
  }

  bool BindCopy(void* context, PrivateCopyCallback copy) {
    if (!OwnsRecentOwner(key_.window, context) || !title_bar_ || !copy ||
        close_queued_ || (copy_callback_ && copy_callback_ != copy))
      return false;
    copy_callback_ = copy;
    copy_.Visibility(Visibility::Visible);
    copy_.IsEnabled(mounted_ && ready_);
    Layout();
    return true;
  }

  bool CopyLink() {
    if (!copy_callback_ || !mounted_ || command_open_ ||
        !CanBrowserShortcut("copyURL"))
      return false;
    const auto self = shared_from_this();
    const auto key = key_;
    if (!copy_callback_(callbacks_.browser.context, key))
      return false;
    if (key_ == key && window_ && !close_queued_)
      ShowLinkCopied(L"Link copied");
    return true;
  }

  void ShowLinkCopied(const wchar_t* message) {
    try {
      copy_toast_->Show(root_.XamlRoot(), message, PinnedToastSymbol::kLink);
    } catch (const hresult_error& error) {
      copy_toast_->Close();
      OutputDebugStringW(error.message().c_str());
    }
  }

  void SetBrowserShortcutLabels(std::map<std::string, std::wstring> labels) {
    if (!title_bar_)
      return;
    title_bar_->SetShortcutLabels(std::move(labels));
    if (page_actions_)
      page_actions_->SetReaderShortcut(title_bar_->ShortcutLabel("reader"));
    find_bar_.SetShortcutHints(*title_bar_);
    title_bar_->SetButtonHint(new_tab_, L"New Tab", "newTab");
    title_bar_->SetButtonHint(search_, L"Search or enter a URL", "newTab");
    if (split_surface_)
      split_surface_->SetNewTabShortcut(title_bar_->ShortcutLabel("newTab"));
  }
  bool ShowWebsite(ShortcutRouteKey key, const WebsiteFullscreenDisplay& data) {
    using Event = WebsiteFullscreenEvent;
    if (key.scope != 1 || !key.parent || key.generation != key_.generation ||
        !OwnsRecentOwner(key.window, key.context) ||
        GetWindow(key.window, GW_OWNER) != key.parent)
      return false;
    const bool enter = data.event == Event::kEnter;
    const bool check = enter || data.event == Event::kCheck;
    if (!website_.Show(key, data, window_.AppWindow(), browsing_,
                       check && WebsiteAvailable()))
      return false;
    if (enter || data.event == Event::kExit) {
      Layout();
      if (!window_ || key_.window != key.window ||
          key_.generation != key.generation)
        return false;
      UpdateTitleInputRegions();
      if (enter && (!website_ || !region_site_ || !native_page_visible_))
        return false;
    }
    return true;
  }

  void BindBrowserShortcutRouting() {
    browser_shortcut_routing_ = true;
    DisableLegacyBrowserAccelerators(root_);
  }
  bool CanBrowserShortcut(std::string_view command) const {
    if (website_)
      return !application_quit_key_ && !close_queued_ &&
             GetForegroundWindow() == key_.window &&
             (command == "fullscreen" || command == "dismissFeature");
    if (command_open_ &&
        (command == "zoomIn" || command == "zoomOut" || command == "resetZoom"))
      return false;
    if (command == "dismissFeature" && ShortcutMenuOpen(root_))
      return false;
    if (application_quit_key_)
      return false;
    if (page_actions_ && page_actions_->open() &&
        (command != "dismissFeature" || page_actions_->composing()))
      return false;
    if (!browser_shortcut_routing_ || !pinned_ || !window_ || !ready_ ||
        close_queued_ || prompt_ || !root_.IsLoaded() ||
        GetForegroundWindow() != key_.window || !IsWindowVisible(key_.window) ||
        !IsWindowEnabled(key_.window) || GetCapture() ||
        (command_ && command_->composing()) || find_bar_.composing() ||
        (library_ && library_->composing()))
      return false;
    if (command == "reader")
      return CanUsePageActions(/*allow_find=*/true) && !ShortcutMenuOpen(root_);
    if (command == "reload" &&
        (command_open_ || find_open_ || (library_ && library_->open()) ||
         ShortcutMenuOpen(root_) || ShortcutHasTextFocus(root_)))
      return false;
    if (IsShortcutEditing(command))
      return true;
    if (quick_view_)
      return quick_view_->presented() &&
             (command == "dismissFeature" || command == "closeTab");
    if (ShortcutHasTextFocus(root_) &&
        (command == "back" || command == "forward" || command == "nextTab" ||
         command == "previousTab" || command.starts_with("tab") ||
         command == "lastTab"))
      return false;
    return true;
  }
  bool PerformBrowserShortcut(std::string_view command) {
    if (!CanBrowserShortcut(command))
      return false;
    if (website_) {
      website_.Exit();
      return true;
    }
    if (IsShortcutEditing(command))
      return PerformShortcutEditing(root_, command);
    if (quick_view_) {
      // Keep the shell alive until the preview approves unload.
      quick_view_callbacks_.request_close(quick_view_context_, quick_view_key_);
      return true;
    }
    if (command == "dismissFeature" && page_actions_ && page_actions_->open()) {
      page_actions_->Escape();
      return true;
    }
    if (!command_open_ && library_ && !ShortcutMenuOpen(root_) &&
        library_->DownloadPdfShortcut(command))
      return true;
    if (command == "copyURL")
      return CopyLink();
    if (command == "copyMarkdown" || command == "copyQuote") {
      // Native already wrote the validated, formatted link.
      ShowLinkCopied(command == "copyMarkdown" ? L"Link copied as Markdown"
                                               : L"Link copied as quote");
      return true;
    }
    if (command == "fullscreen") {
      const auto self = weak_from_this().lock();
      if (!self)
        return false;
      StopSidebarMotion();
      return CanBrowserShortcut(command) &&
             PerformShortcutWindow(window_.AppWindow(), command);
    }
    if (PerformShortcutWindow(window_.AppWindow(), command))
      return true;
    if (command == "library" || command == "downloads" || command == "media") {
      const auto weak = weak_from_this();
      const auto section = command == "media" ? LibrarySection::kMedia
                                              : LibrarySection::kDownloads;
      if (library_ && library_->open()) {
        if (command == "library" || library_->section() == section)
          library_->Dismiss();
        else
          library_->RequestShortcutSection(section);
      } else {
        if (!library_download_ || !library_available_ ||
            !library_download_(callbacks_.browser.context,
                               DownloadLibraryAction::kPrepare, L""))
          return false;
        if (weak.expired())
          return false;
        library_download_(callbacks_.browser.context,
                          DownloadLibraryAction::kOpen, L"");
        if (const auto self = weak.lock(); self && self->library_ &&
                                           self->library_->open() &&
                                           section == LibrarySection::kMedia)
          self->library_->RequestShortcutSection(section);
      }
      return true;
    }
    if (command == "newTab")
      Send(Action::kNewTab);
    else if (command == "openLocation")
      Send(Action::kLocation);
    else if (command == "closeTab")
      Send(Action::kClose);
    else if (command == "closeWindow")
      Send(Action::kCloseWindow);
    else if (command == "sidebar")
      Send(Action::kToggleSidebar);
    else if (command == "privateWindow")
      Send(Action::kSelect);
    else if (command == "dismissFeature") {
      if (downloads_ && IsNativeSidebarFocus(GetFocus()) &&
          downloads_->DismissFocusedHover())
        return true;
      if (library_ && library_->CancelReturn())
        return true;
      if (command_open_ && command_)
        command_->Dismiss();
      else if (library_ && library_->open())
        library_->Dismiss();
      else if (find_open_ && callbacks_.browser.dismiss_find)
        callbacks_.browser.dismiss_find(callbacks_.browser.context);
      else
        return page_actions_ && page_actions_->DismissReader();
    } else
      return false;
    return true;
  }

  PrivateWindowKey key() const { return key_; }

  bool ShowFind(void* context, bool focus) {
    if (!OwnsRecentOwner(key_.window, context) || !callbacks_.browser.find ||
        !callbacks_.browser.dismiss_find || application_quit_key_ || !ready_ ||
        close_queued_ || prompt_ || find_bar_.composing() ||
        !IsWindowVisible(key_.window) || !IsWindowEnabled(key_.window) ||
        GetForegroundWindow() != key_.window || GetCapture() || !mounted_ ||
        command_open_ || (library_ && library_->open()) ||
        pinned_recent_.generation)
      return false;
    if (quick_view_ && quick_view_->presented())
      return false;
    if (downloads_)
      downloads_->Close();
    find_open_ = find_bar_.Show(root_.XamlRoot(), focus);
    return find_open_;
  }
  void HideFind(void* context) {
    if (context != callbacks_.browser.context)
      return;
    find_open_ = false;
    find_bar_.Hide();
  }
  void UpdateFind(void* context, int total, int ordinal) {
    if (context == callbacks_.browser.context && find_open_)
      find_bar_.UpdateCount(total, ordinal);
  }

  bool OwnsRecentOwner(HWND owner, void* context) const {
    return pinned_ && window_ && key_.window == owner && context &&
           context == callbacks_.browser.context &&
           GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId();
  }
  PinnedQuickViewKey OpenHoverQuickView(void* context,
                                        PinnedQuickViewCallbacks callbacks,
                                        const RECT& source,
                                        const POINT* origin) {
    if (!OwnsRecentOwner(key_.window, context) || quick_view_ || !mounted_ ||
        !ready_ || close_queued_ || prompt_ || command_open_ ||
        (library_ && library_->open()) || (recent_ && recent_->open()) ||
        !IsWindowVisible(key_.window) || !IsWindowEnabled(key_.window) ||
        GetForegroundWindow() != key_.window || !callbacks.request_close ||
        !callbacks.request_promote)
      return {};
    RECT client{};
    if (!GetClientRect(key_.window, &client) || source.left < 0 ||
        source.top < 0 || source.right > client.right ||
        source.bottom > client.bottom || IsRectEmpty(&source))
      return {};
    if (quick_view_generation_ == std::numeric_limits<uint64_t>::max())
      return {};
    const auto generation = ++quick_view_generation_;
    if (!generation)
      return {};
    quick_view_ = std::make_unique<QuickView>(style_, key_.window);
    quick_view_->ApplyTheme({255, 26, 30, 38}, ElementTheme::Dark);
    quick_view_context_ = context;
    quick_view_callbacks_ = callbacks;
    quick_view_key_ = {key_.window, nullptr, generation};
    quick_view_->BindPromotion(this, [](void* target) {
      auto* self = static_cast<PrivateWindow*>(target);
      const auto callback = self->quick_view_callbacks_.request_promote;
      const auto key = self->quick_view_key_;
      if (callback)
        callback(self->quick_view_context_, key);
    });
    const auto shell = quick_view_->Open(
        this,
        [](void* target) {
          auto* self = static_cast<PrivateWindow*>(target);
          const auto callback = self->quick_view_callbacks_.request_close;
          const auto key = self->quick_view_key_;
          if (callback)
            callback(self->quick_view_context_, key);
        },
        source, true, true, origin);
    if (!shell) {
      CloseHoverQuickView(context, quick_view_key_);
      return {};
    }
    quick_view_key_.window = shell;
    BlockBrowsing(true);
    return quick_view_key_;
  }
  bool OwnsHoverQuickView(void* context, PinnedQuickViewKey key) const {
    return quick_view_ && OwnsRecentOwner(key.owner, context) &&
           context == quick_view_context_ &&
           key.owner == quick_view_key_.owner &&
           key.window == quick_view_key_.window &&
           key.generation == quick_view_key_.generation;
  }
  bool LayoutHoverQuickView(void* context,
                            PinnedQuickViewKey key,
                            const RECT* source,
                            RECT* viewport) {
    if (!source || !viewport || !OwnsHoverQuickView(context, key))
      return false;
    quick_view_->Position(*source);
    return quick_view_->Viewport(key.window, *viewport);
  }
  bool UpdateHoverQuickView(void* context,
                            PinnedQuickViewKey key,
                            PinnedQuickViewDisplay display) {
    if (!display.origin || !display.error || !OwnsHoverQuickView(context, key))
      return false;
    quick_view_->SetOrigin(display.origin);
    quick_view_->UpdatePromotion(display.can_promote, display.error);
    return true;
  }
  bool FrameHoverQuickView(void* context,
                           PinnedQuickViewKey key,
                           PinnedQuickViewMotionFrame frame) {
    return OwnsHoverQuickView(context, key) && quick_view_->Frame(frame);
  }
  bool SettleHoverQuickView(void* context, PinnedQuickViewKey key) {
    return OwnsHoverQuickView(context, key) && quick_view_->SettleMotion();
  }
  bool PromptHoverQuickView(void* context,
                            PinnedQuickViewKey key,
                            bool presented) {
    if (!OwnsHoverQuickView(context, key))
      return false;
    quick_view_->SetPromptPresented(presented);
    return true;
  }
  bool CloseHoverQuickView(void* context, PinnedQuickViewKey key) {
    if (!quick_view_ || context != quick_view_context_ ||
        key.owner != quick_view_key_.owner ||
        key.window != quick_view_key_.window ||
        key.generation != quick_view_key_.generation)
      return false;
    quick_view_->ClosePinned();
    quick_view_.reset();
    quick_view_key_ = {};
    quick_view_context_ = nullptr;
    quick_view_callbacks_ = {};
    BlockBrowsing(command_open_ || prompt_);
    return true;
  }

  bool PresentNativePage(void* context, HWND viewport) {
    if (!OwnsRecentOwner(key_.window, context) || close_queued_)
      return false;
    if (!viewport) {
      native_page_presentation_ = true;
      RestoreSiteRegion();
      return !region_site_;
    }
    if (!native_page_presentation_ || !native_page_visible_ || !mounted_ ||
        prompt_ || (library_ && library_->takeover()) ||
        (command_open_ && !command_->covers_page()) ||
        viewport != FindLayoutChild(L"Chrome_WidgetWin_1") ||
        !OwnsLayoutChild(viewport, L"Chrome_WidgetWin_1"))
      return false;
    RECT bounds{};
    if (!GetWindowRect(viewport, &bounds))
      return false;
    SetLastError(ERROR_SUCCESS);
    if (!MapWindowPoints(nullptr, key_.window,
                         reinterpret_cast<POINT*>(&bounds), 2) &&
        GetLastError() != ERROR_SUCCESS)
      return false;
    if (!EqualRect(&bounds, &native_page_bounds_))
      return false;
    const auto key = key_;
    const auto expected = native_page_bounds_;
    const bool published = PresentPinnedPage();
    if (key_ != key || !native_page_visible_ || close_queued_ || !mounted_ ||
        prompt_ || (library_ && library_->takeover()) ||
        (command_open_ && !command_->covers_page()) ||
        !EqualRect(&native_page_bounds_, &expected)) {
      RestoreSiteRegion();
      return false;
    }
    return published;
  }

  bool CanOpenPinnedRecentTabs(HWND owner, void* context) const {
    return OwnsRecentOwner(owner, context) && !close_queued_ &&
           !close_request_queued_ && !application_quit_key_ && !prompt_ &&
           !quick_view_ && !find_bar_.composing() &&
           (!command_ || !command_->composing()) &&
           !pinned_recent_.generation &&
           (!library_ ||
            (!library_->blocks_page() && !library_->composing())) &&
           IsWindowVisible(owner) && IsWindowEnabled(owner) &&
           !IsIconic(owner) && GetForegroundWindow() == owner;
  }
  PinnedRecentTabsKey OpenPinnedRecentTabs(
      HWND owner,
      void* context,
      PinnedRecentTabsActionCallback action) {
    if (!action || !CanOpenPinnedRecentTabs(owner, context))
      return {};
    if (command_) {
      command_->Dismiss(false, false);
      command_->FinishClosingForMenu();
    }
    if (!CanOpenPinnedRecentTabs(owner, context))
      return {};
    if (!recent_) {
      recent_ = std::make_unique<RecentTabs>(style_, owner);
      if (auto element = recent_->Root())
        root_.Children().Append(element);
      ApplyTheme();
    }
    pinned_recent_ = {owner, ++recent_generation_};
    recent_action_ = action;
    const auto key = pinned_recent_;
    bool opened = false;
    try {
      opened = recent_->Open(
          root_.XamlRoot(), this,
          [](void* context, RecentTabsAction action, const char* id) {
            auto* self = static_cast<PrivateWindow*>(context);
            const auto key = self->pinned_recent_;
            const auto callback = self->recent_action_;
            if (key.generation && callback)
              callback(self->callbacks_.browser.context, key, action, id);
          },
          false);
      if (opened) {
        find_bar_.BlockForRecentTabs(true);
        BlockBrowsing(true);
        Layout();
      }
    } catch (const hresult_error&) {
      ClosePinnedRecentTabs(context, key);
      throw;
    }
    if (!opened) {
      ClosePinnedRecentTabs(context, key);
      return {};
    }
    return pinned_recent_ == key ? key : PinnedRecentTabsKey{};
  }
  bool UpdatePinnedRecentTabs(void* context,
                              PinnedRecentTabsKey key,
                              const RecentTabDisplay* rows,
                              size_t count) {
    if (!OwnsRecentOwner(key.owner, context) || !key.generation ||
        key != pinned_recent_ || !recent_ || (!rows && count))
      return false;
    recent_->Update(std::span(rows, count));
    return key == pinned_recent_;
  }
  bool ClosePinnedRecentTabs(
      void* context,
      PinnedRecentTabsKey key,
      void* focus_context = nullptr,
      PinnedRecentTabsFocusCallback can_restore = nullptr) {
    if (!OwnsRecentOwner(key.owner, context) || !key.generation ||
        key != pinned_recent_)
      return false;
    pinned_recent_ = {};
    recent_action_ = nullptr;
    if (recent_)
      recent_->Close();
    find_bar_.BlockForRecentTabs(false);
    BlockBrowsing(command_open_);
    Layout();
    if (can_restore && can_restore(focus_context, key) &&
        recent_generation_ == key.generation && find_open_ && mounted_ &&
        ready_ && !command_open_ && !GetCapture() &&
        (!library_ || !library_->open()) &&
        CanOpenPinnedRecentTabs(key.owner, context))
      find_bar_.RestoreRecentFocus();
    return true;
  }

  bool CanPresentPinnedLibrary(HWND owner, void* context) const {
    return OwnsRecentOwner(owner, context) && ready_ && !close_queued_ &&
           !close_request_queued_ && !prompt_ && !command_open_ &&
           !pinned_recent_.generation && IsWindowVisible(owner) &&
           IsWindowEnabled(owner) && !IsIconic(owner);
  }
  bool BindPinnedLibrary(HWND owner,
                         void* context,
                         ArchiveActionCallback archive,
                         DownloadLibraryCallback downloads,
                         LibrarySectionCallback section,
                         PinnedLibraryActivation activation) {
    if (!OwnsRecentOwner(owner, context) || archive ||
        (downloads && (!section || !activation)))
      return false;
    if (library_ && library_->open())
      CloseLibrary(false);
    library_download_ = downloads;
    library_activation_ = activation;
    if (!library_) {
      library_ = std::make_unique<LibraryView>(style_);
      library_->print_focus_lost = [weak = weak_from_this()] {
        if (auto self = weak.lock())
          self->CloseLibrary(false);
      };
      root_.Children().Append(library_->Root());
      library_->BindBrowsing({sidebar_host_, empty_});
      library_->BindSwipeBack([weak = weak_from_this()] {
        const auto self = weak.lock();
        if (!self || !self->ready_ || self->prompt_ || self->command_open_ ||
            self->pinned_recent_.generation || !self->key_.window ||
            GetForegroundWindow() != self->key_.window ||
            !IsWindowEnabled(self->key_.window) || GetCapture() ||
            ShortcutMenuOpen(self->root_))
          return 0.0;
        return self->sidebar_visible_ ? self->layout_sidebar_width_
                                      : double(appearance::kSidebarWidth);
      });
    }
    library_->BindDownloads(context, downloads);
    library_->BindRail(context, section);
    library_->Bind(context, nullptr);
    ConfigureDownloadLibrary();
    return true;
  }
  bool BindMediaLibrary(HWND owner,
                        void* context,
                        MediaLibraryCallback action) {
    if (!OwnsRecentOwner(owner, context) || !library_)
      return false;
    library_->BindMedia(context, action, owner);
    media_bound_ = action != nullptr;
    return true;
  }
  bool MediaLibraryBound() const { return media_bound_; }
  bool BindMediaPanel(HWND owner, void* context, MediaPanelCallback action) {
    if (!OwnsRecentOwner(owner, context) || !library_)
      return false;
    const auto weak = weak_from_this();
    library_->BindMediaPanel(
        owner, context, action,
        [weak] {
          if (auto self = weak.lock()) {
            // Keep the page blocked until the Media exit animation ends.
            if (!self->library_->presented())
              self->BlockBrowsing(self->command_open_ || self->prompt_);
            self->Layout();
          }
        },
        [weak](HWND window, const auto& popup) {
          const auto self = weak.lock();
          return self && self->key_.window == window && self->split_surface_ &&
                 self->split_surface_->OwnsIdlePopup(window, popup);
        });
    return true;
  }
  bool MediaPanelBound() const {
    return library_ && library_->MediaPanelBound();
  }
  void UpdateMediaPanel(const MediaPanelRow* rows,
                        size_t count,
                        bool loading,
                        bool paused,
                        bool has_clipboard_entries,
                        bool private_window,
                        const wchar_t* notice) {
    if (library_)
      library_->UpdateMediaPanel(rows, count, loading, paused,
                                 has_clipboard_entries, private_window, notice);
  }
  bool PreviewMediaPanel(uint64_t token,
                         MediaPreviewState state,
                         const wchar_t* name,
                         const wchar_t* detail,
                         const wchar_t* mime,
                         IStream* stream,
                         bool thumbnail,
                         bool immediate) {
    const bool presented = library_ && library_->PreviewMediaPanel(
                                           token, state, name, detail, mime,
                                           stream, thumbnail, immediate);
    Layout();
    return presented;
  }
  void SetDownloadLibraryAvailable(bool available) {
    library_available_ = available && library_download_ && media_bound_;
    if (library_)
      library_->SetDownloadsAvailable(library_available_);
    ConfigureDownloadLibrary();
  }
  bool OpenDownloadLibrary(
      LibrarySection section = LibrarySection::kDownloads) {
    const auto self = weak_from_this().lock();
    const auto key = key_;
    const auto context = callbacks_.browser.context;
    const auto available = [&] {
      return self && key_ == key &&
             CanPresentPinnedLibrary(key.window, context) &&
             GetForegroundWindow() == key.window &&
             (library_available_ ||
              (section == LibrarySection::kMedia && MediaPanelBound())) &&
             library_ && !library_->open();
    };
    if (!available())
      return false;
    if (downloads_)
      downloads_->Close();
    if (!available())
      return false;
    // Publish the final viewport before handing the width to Library. Even a
    // refused open must leave the page aligned with the settled rail.
    StopSidebarMotion(false);
    Layout();
    if (!available() || sidebar_motion_ ||
        !library_->Open(true, sidebar_visible_ ? layout_sidebar_width_ : 0,
                        key.window, section))
      return false;
    if (library_activation_)
      library_activation_(callbacks_.browser.context, true);
    BlockBrowsing(false);
    Layout();
    // The opening click can still own the footer when LibraryView queues
    // search focus. Recheck after disabling that control and hiding the page.
    if (library_)
      library_->FocusAfterOwnerLayout(section);
    return library_ && library_->open() && library_->section() == section;
  }
  bool SelectLibrarySection(LibrarySection section, const wchar_t* query) {
    if (!library_ || !library_->open() || library_->composing() ||
        (section != LibrarySection::kMedia &&
         section != LibrarySection::kDownloads))
      return false;
    library_->SelectSection(section, query);
    BlockBrowsing(false);
    Layout();
    if (library_)
      library_->FocusAfterOwnerLayout(section);
    return library_ && library_->open() && library_->section() == section;
  }
  void CloseLibrary(bool focus_empty) {
    if (!library_ || !library_->open())
      return;
    library_->Close();
    if (library_activation_)
      library_activation_(callbacks_.browser.context, false);
    BlockBrowsing(command_open_ || prompt_);
    Layout();
    if (focus_empty && !mounted_ && !library_->blocks_page() &&
        CanPresentPinnedLibrary(key_.window, callbacks_.browser.context) &&
        GetForegroundWindow() == key_.window)
      search_.Focus(FocusState::Programmatic);
  }
  void UpdateMediaLibrary(LibrarySection section,
                          const MediaLibraryRow* rows,
                          size_t count,
                          const MediaLibraryProfile*,
                          size_t,
                          const wchar_t* kind,
                          int32_t state,
                          const wchar_t* message,
                          bool more) {
    if (library_)
      library_->UpdateMedia(section, rows, count, nullptr, 0, kind, state,
                            message, more);
  }
  void PreviewMediaLibrary(uint64_t token,
                           MediaPreviewState state,
                           const wchar_t* name,
                           const wchar_t* detail,
                           const wchar_t* mime,
                           IStream* stream,
                           bool thumbnail) {
    if (library_)
      library_->PreviewMedia(token, state, name, detail, mime, stream,
                             thumbnail);
  }

  void AbortOpen() {
    if (pinned_recent_.generation)
      ClosePinnedRecentTabs(callbacks_.browser.context, pinned_recent_);
    CloseLibrary(false);
    if (key_.window)
      RemoveWindowSubclass(key_.window, WindowSubclass, 1);
    key_ = {};
    if (downloads_)
      downloads_->Close();
    if (command_)
      command_->Close();
    if (auto window = std::exchange(window_, nullptr)) {
      close_queued_ = true;
      try {
        window.Close();
      } catch (const hresult_error&) {
      }
    }
  }

  void Activate() {
    if (window_) {
      if (IsIconic(key_.window))
        ShowWindow(key_.window, SW_RESTORE);
      window_.Activate();
    }
  }

  bool ShowInSwitchers(bool show) {
    if (!window_)
      return false;
    try {
      const auto app_window = window_.AppWindow();
      app_window.IsShownInSwitchers(show);
      return app_window.IsShownInSwitchers() == show;
    } catch (const hresult_error&) {
      return false;
    }
  }

  void Close() {
    website_.Exit();
    if (!window_ || close_queued_)
      return;
    if (copy_toast_)
      copy_toast_->Close();
    RetirePageActions();
    close_queued_ =
        window_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
          if (auto self = weak.lock(); self && self->window_) {
            const auto closing = self->window_;
            const auto key = self->key_;
            const auto foreground = GetForegroundWindow();
            self->return_focus_ =
                foreground == key.window ||
                (foreground && GetWindow(foreground, GW_OWNER) == key.window);
            const auto owner = GetWindow(key.window, GW_OWNER);
            if (self->return_focus_ && owner && IsWindowVisible(owner) &&
                !IsIconic(owner) &&
                GetWindowThreadProcessId(owner, nullptr) ==
                    GetCurrentThreadId()) {
              // Activate the visible owner before destroying the foreground
              // window, while both still share the foreground thread.
              SetActiveWindow(owner);
            }
            if (self->key_ == key)
              closing.Close();
          }
        });
  }

  bool SetReloadEligibility(void* context, bool enabled) {
    if (!context || callbacks_.browser.context != context || !window_ ||
        close_queued_)
      return false;
    reload_eligible_ = enabled;
    return true;
  }

  void Update(PrivateWindowPage page) {
    ++loading_update_epoch_;
    loading_update_accepted_ = false;
    UpdatePage(page, false);
  }

  bool UpdateWithLoading(PrivateWindowPage page, bool loading) {
    const uint64_t epoch = ++loading_update_epoch_;
    loading_update_accepted_ = false;
    SetReloadPresentation(false);
    if (!pinned_ || !window_ || close_queued_ || !callbacks_.browser.context ||
        !page.title || !page.address || !page.status ||
        (loading && (!page.ready || !page.mounted))) {
      return false;
    }
    const auto key = key_;
    UpdatePage(page, false);
    if (!window_ || key_ != key || close_queued_ ||
        loading_update_epoch_ != epoch) {
      loading_update_accepted_ = false;
      SetReloadPresentation(false);
      return false;
    }
    SetReloadPresentation(loading);
    if (!window_ || key_ != key || close_queued_ ||
        loading_update_epoch_ != epoch) {
      loading_update_accepted_ = false;
      SetReloadPresentation(false);
      return false;
    }
    loading_update_accepted_ = true;
    return true;
  }

  void SetReloadPresentation(bool loading) {
    const hstring reload_label(loading ? L"Stop Loading" : L"Reload");
    Name(reload_, reload_label);
    if (title_bar_)
      title_bar_->SetLoading(loading);
    else
      ToolTipService::SetToolTip(reload_, box_value(reload_label));
    reload_.Content(Glyph(loading ? L"\uE711" : L"\uE72C"));
  }

  void UpdatePage(PrivateWindowPage page, bool loading) {
    mounted_ = page.mounted;
    ready_ = page.ready;
    new_tab_.IsEnabled(ready_);
    tab_scroll_.IsEnabled(ready_);
    if (downloads_)
      downloads_->Control().IsEnabled(ready_);
    search_.IsEnabled(page.ready);
    address_.Control().IsEnabled(page.ready);
    back_.IsEnabled(page.back);
    forward_.IsEnabled(page.forward);
    reload_.IsEnabled(mounted_ && ready_ && reload_eligible_);
    copy_.IsEnabled(copy_callback_ && mounted_ && ready_);
    SetReloadPresentation(loading);
    address_.Update(page.address, page.insecure);
    if (!mounted_)
      Name(address_.Control(), L"Open Location");
    tab_.Content(box_value(page.title));
    Name(tab_, *page.title ? page.title : L"Private tab");
    ToolTipService::SetToolTip(tab_, box_value(page.title));
    tab_.Visibility(mounted_ && !tab_action_ ? Visibility::Visible
                                             : Visibility::Collapsed);
    empty_.Visibility(mounted_ ? Visibility::Collapsed : Visibility::Visible);
    // The last tab can close while Media is live. Restore the current empty
    // state when the drawer exits, including during its closing animation.
    if (library_ && library_->presented())
      library_->UpdateBrowsingVisibility(empty_);
    status_.Text(page.status);
    status_.Visibility(*page.status ? Visibility::Visible
                                    : Visibility::Collapsed);
    UpdateTitleMenu();
    Layout();
    if (command_ && command_->presented())
      command_->RefreshResults();
  }

  bool SyncTabs(const PrivateTabRow* display,
                size_t count,
                PrivateTabAction action) {
    if (!window_ || close_queued_ || !action || (count && !display) ||
        count > UINT32_MAX || (tab_action_ && action != tab_action_)) {
      return false;
    }

    std::vector<std::string> ids;
    ids.reserve(count);
    bool selected = false;
    for (size_t i = 0; i < count; ++i) {
      auto id = TabID(display[i].id);
      if (id.empty() || std::ranges::find(ids, id) != ids.end() ||
          (display[i].selected && std::exchange(selected, true))) {
        return false;
      }
      ids.push_back(std::move(id));
    }

    const auto xaml = root_.XamlRoot();
    const auto focus =
        xaml ? Input::FocusManager::GetFocusedElement(xaml) : nullptr;
    const auto focused = std::ranges::find_if(tabs_, [&](const auto& row) {
      return focus && (row->select == focus || row->close == focus);
    });
    const auto focused_row = focused == tabs_.end() ? nullptr : *focused;
    const auto native_focus =
        focused_row && OwnsSidebarInput() ? GetFocus() : nullptr;

    tabs_synchronized_ = false;
    std::vector<std::shared_ptr<TabRow>> next;
    next.reserve(count);
    Button selected_row{nullptr};
    for (size_t i = 0; i < count; ++i) {
      const auto old = std::ranges::find(tabs_, ids[i], &TabRow::id);
      auto row = old == tabs_.end() ? MakeTabRow(std::move(ids[i])) : *old;
      UpdateTabRow(*row, display[i]);
      if (row->selected)
        selected_row = row->select;
      next.push_back(std::move(row));
    }

    const auto kept_focus = std::ranges::find(next, focused_row);
    const auto children = tab_rows_.Children();
    for (uint32_t i = children.Size(); i > 0; --i) {
      const auto child = children.GetAt(i - 1);
      if (std::ranges::none_of(
              next, [&](const auto& row) { return row->root == child; })) {
        children.RemoveAt(i - 1);
      }
    }
    for (const auto& row : next) {
      uint32_t index = 0;
      if (!children.IndexOf(row->root, index))
        children.Append(row->root);
    }
    const auto place = [&](uint32_t index) {
      const auto& root = next[index]->root;
      uint32_t current = 0;
      if (children.IndexOf(root, current) && current != index) {
        children.RemoveAt(current);
        children.InsertAt(index, root);
      }
    };
    const auto anchor = static_cast<size_t>(kept_focus - next.begin());
    // Reorder siblings around the focused row, keeping its controls mounted.
    for (size_t i = 0; i < anchor; ++i)
      place(static_cast<uint32_t>(i));
    if (kept_focus != next.end()) {
      for (size_t i = count; i > anchor + 1; --i)
        place(static_cast<uint32_t>(i - 1));
    }

    const bool removed_focus = focused_row && kept_focus == next.end();
    tabs_ = std::move(next);
    tab_.Visibility(Visibility::Collapsed);
    tab_scroll_.Visibility(split_surface_ ? Visibility::Collapsed
                                          : Visibility::Visible);
    new_tab_.Visibility(Visibility::Visible);
    tab_action_ = action;
    tabs_synchronized_ = true;
    UpdateTitleMenu();
    if (removed_focus && OwnsSidebarInput() && GetFocus() == native_focus &&
        IsNativeSidebarFocus(native_focus)) {
      (selected_row ? selected_row : new_tab_).Focus(FocusState::Programmatic);
    }
    return true;
  }

  uint64_t Recent(const RecentDownloads& update) {
    return downloads_ && downloads_bound_ && !close_queued_
               ? downloads_->Recent(update)
               : 0;
  }

  void DownloadStarted(POINT origin) {
    if (downloads_ && downloads_bound_ && !close_queued_)
      downloads_->DownloadStarted(origin);
  }

  void UpdateDownloadOpenability(std::span<const uint64_t> tokens) {
    if (downloads_ && downloads_bound_ && !close_queued_)
      downloads_->SetOpenable(tokens);
  }

  bool SyncDownloads(std::span<const DownloadDisplay> rows,
                     size_t active,
                     double progress,
                     PrivateDownloadAction action) {
    if (!pinned_ || !window_ || close_queued_ || !callbacks_.browser.context)
      return false;
    if (!action) {
      if (!rows.empty() || active || progress != -1)
        return false;
      downloads_bound_ = false;
      if (downloads_) {
        downloads_->Close();
        downloads_->Control().Visibility(Visibility::Collapsed);
        downloads_->Update({}, 0, -1);
      }
      return true;
    }
    if ((downloads_action_ && downloads_action_ != action) ||
        !(progress == -1 || (progress >= 0 && progress <= 1)) ||
        std::ranges::any_of(rows, [](const DownloadDisplay& row) {
          return !row.transfer_id || !row.name || !row.status ||
                 !(row.progress == -1 ||
                   (row.progress >= 0 && row.progress <= 1));
        })) {
      return false;
    }
    const bool create_downloads = !downloads_;
    if (create_downloads) {
      const auto weak = weak_from_this();
      auto downloads = std::make_unique<DownloadViews>(
          style_, key_.window,
          [weak](DownloadAction action, uint64_t transfer) {
            if (const auto self = weak.lock();
                self && self->downloads_bound_ &&
                self->OwnsSidebarInput(/*allow_download_popup=*/true) &&
                self->downloads_->IsOpen()) {
              self->downloads_action_(self->callbacks_.browser.context,
                                      self->key_, action, transfer);
            }
          },
          [weak] {
            const auto self = weak.lock();
            return self && self->downloads_bound_ &&
                   self->OwnsSidebarInput(/*allow_download_popup=*/true);
          });
      const auto button = downloads->Control();
      button.VerticalAlignment(VerticalAlignment::Center);
      button.HorizontalAlignment(right_ ? HorizontalAlignment::Right
                                        : HorizontalAlignment::Left);
      button.Visibility(Visibility::Collapsed);
      button.IsEnabled(ready_);
      downloads->SetLeft(!right_);
      downloads->ApplyTheme(PopupColor(),
                            Color(appearance::kPrivateBackground));
      footer_.Children().Append(button);
      downloads->MountHover(sidebar_frame_, footer_host_);
      downloads_ = std::move(downloads);
    }
    ConfigureDownloadLibrary();
    downloads_->Update(rows, active, progress);
    downloads_action_ = action;
    downloads_bound_ = true;
    downloads_->Control().Visibility(Visibility::Visible);
    if (create_downloads)
      Layout();
    return true;
  }

  void Sidebar(bool visible) {
    sidebar_visible_ = visible;
    Layout();
  }

  void ShowCommand(const wchar_t* text) {
    if (!command_ || prompt_ || (library_ && library_->blocks_page()))
      return;
    if (text)
      command_->Open(text);
    else
      command_->Dismiss(false);
  }

  void Unload(uint64_t token, bool reload) {
    if (!token) {
      prompt_ = 0;
      if (auto closing = std::exchange(dialog_, nullptr))
        closing.Hide();
      BlockBrowsing(command_open_);
      Layout();
      return;
    }
    website_.Exit();
    if (!window_ || prompt_)
      return;
    prompt_ = token;
    command_->Dismiss(false);
    BlockBrowsing(true);
    Layout();
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.RequestedTheme(root_.RequestedTheme());
    dialog.Title(box_value(reload ? L"Reload this private page?"
                                  : L"Leave this private page?"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
    dialog.Content(box_value(L"Changes you made may not be saved."));
    dialog.PrimaryButtonText(reload ? L"Reload" : L"Leave Page");
    dialog.CloseButtonText(L"Stay on Page");
    dialog.DefaultButton(ContentDialogButton::Close);
    dialog_ = dialog;
    try {
      auto operation = dialog.ShowAsync();
      operation.Completed([weak = weak_from_this(), token](const auto& complete,
                                                           const auto status) {
        if (auto self = weak.lock()) {
          const bool allow =
              status == Windows::Foundation::AsyncStatus::Completed &&
              complete.GetResults() == ContentDialogResult::Primary;
          self->FinishPrompt(token, allow);
        }
      });
    } catch (const hresult_error&) {
      FinishPrompt(token, false);
    }
  }

  bool BindCommandPresentation(PrivateWindowKey key,
                               const CommandPresentationCallbacks& callbacks) {
    if (!window_ || key != key_ || close_queued_ || !command_ ||
        !OwnsRecentOwner(key.window, callbacks_.browser.context) ||
        (callbacks.context && callbacks.context != callbacks_.browser.context))
      return false;
    return command_->BindPresentation(callbacks);
  }

  bool BindSplit(PrivateWindowKey key,
                 PrivateSplitCallbacks callbacks,
                 SidebarSpaces::DragOverlay present,
                 std::function<void()> hide) {
    if (!pinned_ || key != key_ ||
        !OwnsRecentOwner(key.window, callbacks.owner_context) ||
        split_surface_ || !callbacks.query || !callbacks.prepare ||
        !callbacks.commit || !callbacks.preview || !callbacks.drop ||
        !callbacks.cancel || !callbacks.source || !callbacks.sidebar ||
        !callbacks.placement || !callbacks.row || !callbacks.blocked)
      return false;
    split_surface_ = std::make_unique<PrivateSplitSurface>(
        style_, key.window, key.generation, callbacks, root_,
        [this] {
          return window_ && ready_ && !close_queued_ &&
                 !close_request_queued_ && !command_open_ && !prompt_ &&
                 !quick_view_ && !(recent_ && recent_->open()) &&
                 !(library_ && library_->blocks_page()) && CanUseTitleMenu();
        },
        [this] { Send(Action::kNewTab); }, [this] { Send(Action::kDismiss); });
    if (title_bar_)
      split_surface_->SetNewTabShortcut(title_bar_->ShortcutLabel("newTab"));
    split_surface_->BindGhost(std::move(present), std::move(hide));
    Grid::SetRow(split_surface_->Sidebar(), 1);
    sidebar_frame_.Children().Append(split_surface_->Sidebar());
    browsing_.Children().Append(split_surface_->Board());
    tab_scroll_.Visibility(Visibility::Collapsed);
    ApplyTheme();
    return true;
  }
  bool BindSplitResize(PrivateWindowKey key,
                       void* context,
                       SplitResizeCallbacks callbacks) {
    const bool armed = callbacks.begin || callbacks.move || callbacks.end ||
                       callbacks.cancel || callbacks.adjust;
    if (key != key_ || !OwnsRecentOwner(key.window, context) ||
        !split_surface_ ||
        (armed && (!callbacks.context || !callbacks.begin || !callbacks.move ||
                   !callbacks.end || !callbacks.cancel || !callbacks.adjust)))
      return false;
    split_surface_->BindResize(callbacks);
    return true;
  }
  bool UpdateSplitResize(PrivateWindowKey key,
                         void* context,
                         uint64_t generation,
                         std::span<const SplitResizeDisplay> records) {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ && split_surface_->UpdateResize(generation, records);
  }
  bool CaptureSplitResize(PrivateWindowKey key,
                          void* context,
                          uint64_t serial,
                          HWND capture,
                          bool released) const {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ &&
           split_surface_->CaptureResize(serial, capture, released);
  }
  bool InvalidateSplitResize(PrivateWindowKey key,
                             void* context,
                             uint64_t serial) {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ && split_surface_->InvalidateResize(serial);
  }

  bool UpdateSplit(PrivateWindowKey key,
                   void* context,
                   std::span<const SidebarRowDisplay> rows,
                   std::span<const PinnedSidebarTarget> targets,
                   std::span<const PinnedSplitPaneDisplay> panes) {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ && split_surface_->Update(rows, targets, panes);
  }
  bool HoverSplit(PrivateWindowKey key, void* context, const char* id) {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ && split_surface_->Hover(id);
  }
  bool CaptureSplit(PrivateWindowKey key,
                    void* context,
                    uint64_t serial,
                    HWND capture,
                    bool released) const {
    return key == key_ && OwnsRecentOwner(key.window, context) &&
           split_surface_ &&
           split_surface_->Captured(serial, capture, released);
  }

  bool SetFavicons(PrivateWindowKey key,
                   std::span<const SidebarFaviconDisplay> rows) {
    if (!window_ || key != key_ || close_queued_ || !tabs_synchronized_)
      return false;
    if (split_surface_ && !split_surface_->Favicons(rows))
      return false;
    if (!icons_.Replace(rows, [this](const auto& icon) {
          return !icon.tab_token && !icon.ticket && !icon.saved_size &&
                 std::ranges::any_of(tabs_, [&](const auto& row) {
                   return row->id == icon.id;
                 });
        }))
      return false;
    for (const auto& row : tabs_) {
      row->icon.Children().Clear();
      row->icon.Children().Append(icons_.Make(row->id, 0, 0, L"", 16));
    }
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  struct TabRow {
    std::string id;
    Grid root;
    Button select{nullptr}, close{nullptr};
    TextBlock title;
    Grid icon;
    bool selected = false;
    bool hovered = false;
  };

  static std::string TabID(const char* input) {
    const std::string_view id = input ? input : "";
    if (id.size() != 36)
      return {};
    std::string result(id);
    for (size_t i = 0; i < result.size(); ++i) {
      auto& c = result[i];
      if (i == 8 || i == 13 || i == 18 || i == 23) {
        if (c != '-')
          return {};
      } else if (c >= 'A' && c <= 'F') {
        c += 'a' - 'A';
      } else if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f')) {
        return {};
      }
    }
    return result;
  }

  bool OwnsSidebarInput(bool allow_download_popup = false) const {
    if (!window_ || !key_.window || !ready_ || !sidebar_visible_ || prompt_ ||
        command_open_ || (library_ && library_->open()) || close_queued_ ||
        close_request_queued_ ||
        sidebar_frame_.Visibility() != Visibility::Visible ||
        !IsWindowVisible(key_.window) || !IsWindowEnabled(key_.window) ||
        IsIconic(key_.window)) {
      return false;
    }
    const auto foreground = GetForegroundWindow();
    if (!foreground ||
        GetWindowThreadProcessId(foreground, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    if (GetAncestor(foreground, GA_ROOT) == key_.window)
      return true;
    if (!allow_download_popup ||
        GetWindow(foreground, GW_OWNER) != key_.window ||
        !IsWindowVisible(foreground) || !IsWindowEnabled(foreground)) {
      return false;
    }
    wchar_t name[64]{};
    return GetClassNameW(foreground, name, 64) &&
           std::wstring_view(name) ==
               L"Microsoft.UI.Content.PopupWindowSiteBridge";
  }

  bool IsNativeSidebarFocus(HWND focus) const {
    if (!focus || GetAncestor(focus, GA_ROOT) != key_.window ||
        GetWindowThreadProcessId(focus, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    if (focus == key_.window)
      return true;
    wchar_t name[64]{};
    if (!GetClassNameW(focus, name, 64))
      return false;
    const std::wstring_view type = name;
    return type == L"InputSiteWindowClass" ||
           type == L"Microsoft.UI.Content.DesktopChildSiteBridge";
  }

  void RequestTabAction(Action action, const std::shared_ptr<TabRow>& row) {
    if (!tabs_synchronized_ || !tab_action_ || !OwnsSidebarInput() ||
        (row && std::ranges::find(tabs_, row) == tabs_.end())) {
      return;
    }
    tab_action_(callbacks_.browser.context, key_, action,
                row ? row->id.c_str() : nullptr);
  }

  void RefreshTabRow(const TabRow& row) const {
    const bool reveal = row.hovered ||
                        row.select.FocusState() != FocusState::Unfocused ||
                        row.close.FocusState() != FocusState::Unfocused;
    row.root.Background(row.selected  ? style_.selected()
                        : row.hovered ? style_.row_hover()
                                      : style_.clear());
    row.close.Opacity(reveal ? 1 : 0);
    row.close.IsHitTestVisible(reveal);
  }

  void UpdateTabRow(TabRow& row, const PrivateTabRow& display) {
    const hstring title(display.title && *display.title ? display.title
                                                        : L"Private tab");
    if (row.title.Text() == title && row.selected == display.selected)
      return;
    if (row.title.Text() != title)
      row.title.Text(title);
    row.selected = display.selected;
    row.title.FontWeight(Windows::UI::Text::FontWeight{
        static_cast<uint16_t>(row.selected ? 500 : 400)});
    const hstring close_name(L"Close " + std::wstring(title));
    Name(row.close, close_name);
    ToolTipService::SetToolTip(row.close, box_value(close_name));
    Name(row.select,
         row.selected ? hstring(std::wstring(title) + L", selected") : title);
    ToolTipService::SetToolTip(row.select, box_value(title));
    Automation::AutomationProperties::SetItemStatus(
        row.select, row.selected ? L"Selected" : L"");
    RefreshTabRow(row);
  }

  std::shared_ptr<TabRow> MakeTabRow(std::string id) {
    auto row = std::make_shared<TabRow>();
    row->id = std::move(id);
    row->root.Height(appearance::kTabRowHeight);
    row->root.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    row->root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition close_column;
    close_column.Width({40, GridUnitType::Pixel});
    row->root.ColumnDefinitions().Append(close_column);

    row->select = style_.MakeButton(L"Private tab");
    row->select.Height(appearance::kTabRowHeight);
    row->select.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    auto resources = row->select.Resources();
    resources.Insert(box_value(L"ButtonBackgroundPointerOver"), style_.clear());
    resources.Insert(box_value(L"ButtonBackgroundPressed"), style_.clear());
    row->select.HorizontalAlignment(HorizontalAlignment::Stretch);
    row->select.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    row->select.Padding({10, 0, 40, 0});
    Grid::SetColumnSpan(row->select, 2);
    row->icon.Width(16);
    row->icon.Height(16);
    row->icon.HorizontalAlignment(HorizontalAlignment::Left);
    row->icon.Children().Append(icons_.Make(row->id, 0, 0, L"", 16));
    const auto label = style_.RowLabel(row->icon, L"");
    row->title = label.Children().GetAt(1).as<TextBlock>();
    row->select.Content(label);
    row->close = style_.MakeButton(L"Close private tab", true);
    row->close.Content(Glyph(L"\uE711", 11));
    row->close.Width(24);
    row->close.Height(24);
    row->close.VerticalAlignment(VerticalAlignment::Center);
    row->close.HorizontalAlignment(HorizontalAlignment::Right);
    row->close.Margin({0, 0, 6, 0});
    Grid::SetColumn(row->close, 1);
    row->root.Children().Append(row->select);
    row->root.Children().Append(row->close);

    const auto window = weak_from_this();
    const auto weak = std::weak_ptr<TabRow>(row);
    row->select.Click([window, weak](auto&&, auto&&) {
      if (auto self = window.lock()) {
        if (auto row = weak.lock())
          self->RequestTabAction(Action::kSelect, row);
      }
    });
    row->close.Click([window, weak](auto&&, auto&&) {
      if (auto self = window.lock()) {
        if (auto row = weak.lock())
          self->RequestTabAction(Action::kClose, row);
      }
    });
    row->root.PointerEntered([window, weak](auto&&, auto&&) {
      if (auto self = window.lock()) {
        if (auto row = weak.lock()) {
          row->hovered = true;
          self->RefreshTabRow(*row);
        }
      }
    });
    row->root.PointerExited([window, weak](auto&&, auto&&) {
      if (auto self = window.lock()) {
        if (auto row = weak.lock()) {
          row->hovered = false;
          self->RefreshTabRow(*row);
        }
      }
    });
    const auto focus = [window, weak](auto&&, auto&&) {
      if (auto self = window.lock()) {
        if (auto row = weak.lock())
          self->RefreshTabRow(*row);
      }
    };
    row->root.GotFocus(focus);
    row->root.LostFocus(focus);
    return row;
  }

  static LRESULT CALLBACK WindowSubclass(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR state) {
    auto* window = reinterpret_cast<PrivateWindow*>(state);
    if (message == WM_ACTIVATE)
      window->activation_target_ = LOWORD(wparam) == WA_INACTIVE
                                       ? reinterpret_cast<HWND>(lparam)
                                       : nullptr;
    if (message == WM_KEYDOWN && wparam == VK_ESCAPE && window->website_) {
      const auto self = window->weak_from_this().lock();
      if (self)
        self->website_.Exit();
      return 0;
    }
    if (message == WM_SETTINGCHANGE || message == WM_THEMECHANGED)
      window->ApplyTheme();
    const bool constrain_size =
        message == WM_GETMINMAXINFO && window->pinned_ && lparam;
    if (message == WM_NCDESTROY)
      RemoveWindowSubclass(hwnd, WindowSubclass, id);
    const auto weak = window->weak_from_this();
    const auto result = DefSubclassProc(hwnd, message, wparam, lparam);
    if (message == WM_WINDOWPOSCHANGED) {
      if (auto self = weak.lock(); self && self->key_.window == hwnd) {
        if (self->downloads_)
          self->downloads_->RepositionPageShield();
        if (self->library_)
          self->library_->RepositionPreview();
      }
    }
    if (constrain_size) {
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = std::max(96u, GetDpiForWindow(hwnd));
      const auto fit = [dpi](LONG system_min, LONG system_max, int size) {
        const LONG minimum = MulDiv(size, dpi, 96);
        return std::max(system_min, system_max > 0
                                        ? std::min(minimum, system_max)
                                        : minimum);
      };
      limits->ptMinTrackSize.x =
          fit(limits->ptMinTrackSize.x, limits->ptMaxTrackSize.x,
              BrowserTitleBar::kMinimumWindowWidth);
      limits->ptMinTrackSize.y =
          fit(limits->ptMinTrackSize.y, limits->ptMaxTrackSize.y,
              appearance::kMinimumWindowHeight);
    }
    return result;
  }

  Button Control(const wchar_t* glyph, const wchar_t* name, Action action) {
    auto button = style_.MakeButton(name, true);
    button.Content(Glyph(glyph));
    button.Click([this, action](auto&&, auto&&) {
      Send(action, action == Action::kReload);
    });
    return button;
  }

  void Build(bool right) {
    right_ = right;
    root_.KeyboardAcceleratorPlacementMode(
        Input::KeyboardAcceleratorPlacementMode::Hidden);
    using Windows::System::VirtualKey;
    using Windows::System::VirtualKeyModifiers;
    browsing_input_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    browsing_input_.VerticalContentAlignment(VerticalAlignment::Stretch);
    browsing_input_.Content(browsing_);
    root_.Children().Append(browsing_input_);
    browsing_.ColumnDefinitions().Append(leading_);
    browsing_.ColumnDefinitions().Append(trailing_);
    browsing_.RowDefinitions().Append(header_row_);
    browsing_.RowDefinitions().Append(RowDefinition());
    header_row_.Height(
        {static_cast<double>(pinned_ ? kCaptionHeight
                                     : appearance::kSidebarHeaderHeight),
         GridUnitType::Pixel});

    auto toggle = Control(pinned_ ? L"\uE89F" : L"\uE700", L"Toggle Sidebar",
                          Action::kToggleSidebar);
    if (pinned_ && right_) {
      const auto icon = toggle.Content().as<FontIcon>();
      ScaleTransform mirror;
      mirror.ScaleX(-1);
      icon.RenderTransformOrigin({0.5f, 0.5f});
      icon.RenderTransform(mirror);
    }
    sidebar_toggle_ = toggle;
    back_ = Control(L"\uE72B", L"Back", Action::kBack);
    forward_ = Control(L"\uE72A", L"Forward", Action::kForward);
    reload_ = Control(L"\uE72C", L"Reload", Action::kReload);
    if (pinned_) {
      title_bar_ = std::make_unique<BrowserTitleBar>(style_);
      title_bar_->SetControls({toggle, back_, forward_, reload_}, address_);
      copy_ = style_.MakeCopyLinkButton();
      copy_.Visibility(Visibility::Collapsed);
      copy_.IsEnabled(false);
      copy_.Click([weak = weak_from_this()](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->CopyLink();
      });
      page_actions_ = std::make_unique<PageActions>(style_, key_.window);
      page_actions_->Anchor().Visibility(Visibility::Collapsed);
      title_bar_->AttachPageActions(
          copy_, page_actions_->ExtensionStrip(), page_actions_->ReaderAnchor(),
          page_actions_->Anchor(),
          [this](double width) { page_actions_->FitExtensions(width); });
      page_actions_->can_use_extensions = [weak = weak_from_this()] {
        auto self = weak.lock();
        return self &&
               self->CanUsePageActions(false, /*allow_empty_launcher=*/true);
      };
      title_bar_->menu_opening = [weak = weak_from_this()] {
        if (auto self = weak.lock())
          self->RetirePageActions();
      };
      title_bar_->close_window = [weak = weak_from_this()] {
        if (auto self = weak.lock(); self && self->CanUseTitleMenu())
          self->Send(Action::kCloseWindow);
      };
      Grid::SetColumnSpan(title_bar_->Root(), 2);
      browsing_.Children().Append(title_bar_->Root());
    } else {
      StackPanel heading_controls;
      heading_controls.Orientation(Orientation::Horizontal);
      heading_controls.Margin({10, 4, 10, 0});
      heading_controls.Spacing(4);
      heading_controls.VerticalAlignment(VerticalAlignment::Center);
      for (const auto& button : {toggle, back_, forward_, reload_})
        heading_controls.Children().Append(button);
      Grid::SetColumnSpan(heading_controls, 2);
      heading_controls.HorizontalAlignment(right ? HorizontalAlignment::Right
                                                 : HorizontalAlignment::Left);
      browsing_.Children().Append(heading_controls);
    }

    sidebar_frame_.Margin({0, 0, 0, 0});
    sidebar_.Spacing(0);
    for (const auto unit :
         {GridUnitType::Auto, GridUnitType::Star, GridUnitType::Auto}) {
      RowDefinition row;
      row.Height({1, unit});
      sidebar_frame_.RowDefinitions().Append(row);
    }
    sidebar_host_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    sidebar_host_.VerticalContentAlignment(VerticalAlignment::Stretch);
    sidebar_host_.IsTabStop(false);
    sidebar_host_.Content(sidebar_frame_);
    sidebar_host_.RenderTransform(sidebar_offset_);
    Grid::SetColumn(sidebar_host_, right ? 1 : 0);
    Grid::SetRow(sidebar_host_, 1);
    browsing_.Children().Append(sidebar_host_);
    sidebar_frame_.Children().Append(sidebar_);
    address_.Control().Click(
        [this](auto&&, auto&&) { Send(Action::kLocation); });
    if (!title_bar_)
      sidebar_.Children().Append(address_.Root());
    Border heading;
    heading.Height(28);
    heading.Margin({8, 22, 8, 3});
    heading.Padding({10, 0, 10, 0});
    auto privacy = NamedGlyph(L"eye.slash.fill", 15);
    privacy.Foreground(style_.secondary());
    privacy.HorizontalAlignment(HorizontalAlignment::Left);
    auto heading_label = style_.RowLabel(privacy, L"Private Browsing");
    auto heading_text = heading_label.Children().GetAt(1).as<TextBlock>();
    heading_text.FontSize(12);
    heading_text.FontWeight(Windows::UI::Text::FontWeight{600});
    heading_text.Foreground(style_.secondary());
    heading_text.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetHeadingLevel(
        heading_text, Automation::Peers::AutomationHeadingLevel::Level1);
    heading.Child(heading_label);
    sidebar_.Children().Append(heading);
    tab_ = style_.MakeButton(L"Private tab");
    tab_.HorizontalAlignment(HorizontalAlignment::Stretch);
    tab_.HorizontalContentAlignment(HorizontalAlignment::Left);
    tab_.Height(appearance::kTabRowHeight);
    tab_.Background(style_.selected());
    Automation::AutomationProperties::SetItemStatus(tab_, L"Selected");
    tab_.Click([this](auto&&, auto&&) { Send(Action::kSelect); });
    sidebar_.Children().Append(tab_);

    Grid::SetColumnSpan(page_host_, 2);
    Grid::SetRow(page_host_, 1);
    browsing_.Children().Append(page_host_);
    empty_.HorizontalAlignment(HorizontalAlignment::Center);
    empty_.VerticalAlignment(VerticalAlignment::Center);
    empty_.Spacing(16);
    empty_.Margin({12, 12, 12, 12});
    auto globe = Glyph(L"\uE774", 30);
    globe.Foreground(style_.secondary());
    empty_.Children().Append(globe);
    TextBlock title;
    title.Text(L"Private Browsing");
    title.FontSize(17);
    title.Foreground(style_.primary());
    title.TextAlignment(TextAlignment::Center);
    empty_.Children().Append(title);
    TextBlock explanation;
    explanation.Text(
        L"Cookies and browsing activity are cleared when this window closes.");
    explanation.FontSize(12);
    explanation.TextAlignment(TextAlignment::Center);
    explanation.TextWrapping(TextWrapping::Wrap);
    explanation.Foreground(style_.secondary());
    empty_.Children().Append(explanation);
    search_ = style_.MakeButton(L"Search or enter a URL");
    search_.Content(box_value(L"Search or enter a URL"));
    search_.HorizontalAlignment(HorizontalAlignment::Center);
    search_.Click([this](auto&&, auto&&) { Send(Action::kNewTab); });
    empty_.Children().Append(search_);
    page_host_.Children().Append(empty_);
    status_.Foreground(style_.primary());
    status_.IsHitTestVisible(false);
    status_.Margin({18, 4, 18, 0});
    status_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    sidebar_.Children().Append(status_);

    tab_scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    tab_scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    tab_scroll_.Visibility(Visibility::Collapsed);
    Name(tab_scroll_, L"Private tabs");
    tab_rows_.Spacing(3);
    StackPanel tab_content;
    tab_content.Margin({8, 0, 8, 0});
    tab_content.Spacing(3);
    Grid divider;
    divider.MinHeight(20);
    divider.Margin({10, 0, 10, 0});
    Border line;
    line.Height(0.5);
    line.VerticalAlignment(VerticalAlignment::Center);
    line.Background(style_.divider());
    line.IsHitTestVisible(false);
    divider.Children().Append(line);
    tab_content.Children().Append(divider);
    tab_scroll_.Content(tab_content);
    Grid::SetRow(tab_scroll_, 1);
    sidebar_frame_.Children().Append(tab_scroll_);

    new_tab_ = style_.NewTabButton();
    ToolTipService::SetToolTip(new_tab_, box_value(L"New Tab (Ctrl+T)"));
    new_tab_.Visibility(Visibility::Collapsed);
    new_tab_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->RequestTabAction(Action::kNewTab, nullptr);
    });
    footer_.Height(36);
    footer_.Margin({12, 0, 12, 8});
    tab_content.Children().Append(new_tab_);
    tab_content.Children().Append(tab_rows_);
    footer_host_.MinHeight(appearance::kSidebarFooterReservedHeight);
    footer_host_.Child(footer_);
    Grid::SetRow(footer_host_, 2);
    sidebar_frame_.Children().Append(footer_host_);

    command_ = std::make_unique<CommandBar>(
        callbacks_.browser, style_,
        [this](bool shown, bool restore_focus) {
          const auto self = weak_from_this().lock();
          if (!self)
            return;
          command_open_ = shown;
          BlockBrowsing(shown || prompt_);
          Layout();
          if (!shown && restore_focus && !prompt_) {
            Send(Action::kSelect);
            if (!mounted_ && window_ && CanUseTitleMenu() &&
                GetForegroundWindow() == key_.window)
              search_.Focus(FocusState::Programmatic);
          }
        },
        key_.window, /*private_mode=*/true);
    root_.Children().Append(command_->Root());
    copy_toast_ = std::make_unique<Toast>(style_);
    root_.Children().Append(copy_toast_->Root());
    for (const auto key : {VirtualKey::F, VirtualKey::G}) {
      for (const bool previous : {false, true}) {
        if (key == VirtualKey::F && previous)
          continue;
        Input::KeyboardAccelerator shortcut;
        shortcut.Key(key);
        shortcut.Modifiers(previous ? VirtualKeyModifiers::Control |
                                          VirtualKeyModifiers::Shift
                                    : VirtualKeyModifiers::Control);
        shortcut.Invoked([this, key, previous](auto&&, const auto& args) {
          if (application_quit_key_ || prompt_ || command_open_ ||
              find_bar_.composing() || (library_ && library_->open()))
            return;
          callbacks_.browser.action(callbacks_.browser.context, Action::kFind,
                                    key == VirtualKey::F ? 0
                                    : previous           ? 2
                                                         : 1);
          args.Handled(true);
        });
        root_.KeyboardAccelerators().Append(shortcut);
      }
    }
    Shortcut(VirtualKey::T, VirtualKeyModifiers::Control, Action::kNewTab);
    Shortcut(VirtualKey::L, VirtualKeyModifiers::Control, Action::kLocation);
    Shortcut(VirtualKey::W, VirtualKeyModifiers::Control, Action::kClose);
    Shortcut(VirtualKey::R, VirtualKeyModifiers::Control, Action::kReload);
    Shortcut(VirtualKey::S, VirtualKeyModifiers::Control,
             Action::kToggleSidebar);
    Shortcut(VirtualKey::N,
             VirtualKeyModifiers::Control | VirtualKeyModifiers::Shift,
             Action::kSelect);
    Update(
        {L"", L"Search or Enter URL…", L"", false, false, false, false, false});
    ApplyTheme();
  }

  bool CanUseTitleMenu() const {
    if (!key_.window || close_queued_ || close_request_queued_ ||
        command_open_ || prompt_ || !IsWindowVisible(key_.window) ||
        !IsWindowEnabled(key_.window) || IsIconic(key_.window)) {
      return false;
    }
    const HWND foreground = GetForegroundWindow();
    if (foreground == key_.window)
      return true;
    if (!foreground || GetWindow(foreground, GW_OWNER) != key_.window ||
        GetWindowThreadProcessId(foreground, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    const auto style = GetWindowLongPtrW(foreground, GWL_STYLE);
    return (style & WS_POPUP) && !(style & (WS_CAPTION | WS_THICKFRAME));
  }

  bool CanUseTitleNewTab() const {
    return ready_ && (!mounted_ || (tabs_synchronized_ && tab_action_));
  }

  void UpdateTitleMenu() {
    if (!title_bar_)
      return;
    if (CanUseTitleNewTab()) {
      title_bar_->new_tab = [weak = weak_from_this()] {
        if (auto self = weak.lock();
            self && self->CanUseTitleMenu() && self->CanUseTitleNewTab()) {
          self->Send(Action::kNewTab);
        }
      };
    } else {
      title_bar_->new_tab = {};
    }
  }

  void InstallTitleBar(const Microsoft::UI::Windowing::AppWindow& app_window) {
    using Microsoft::UI::Input::InputNonClientPointerSource;
    using Microsoft::UI::Windowing::AppWindowTitleBar;
    try {
      if (!AppWindowTitleBar::IsCustomizationSupported())
        return;
      title_input_ =
          InputNonClientPointerSource::GetForWindowId(app_window.Id());
      if (!title_input_)
        return;
      app_window.TitleBar().ExtendsContentIntoTitleBar(true);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
    }
  }

  void UseSystemTitleBar() {
    using Microsoft::UI::Input::NonClientRegionKind;
    if (auto input = std::exchange(title_input_, nullptr)) {
      for (auto kind :
           {NonClientRegionKind::Passthrough, NonClientRegionKind::Caption}) {
        try {
          input.ClearRegionRects(kind);
        } catch (const hresult_error&) {
        }
      }
    }
    title_caption_ = {};
    title_regions_.clear();
    const auto title = window_.AppWindow().TitleBar();
    if (title.ExtendsContentIntoTitleBar())
      title.ExtendsContentIntoTitleBar(false);
  }

  void UpdateTitleInputRegions() {
    using Microsoft::UI::Input::NonClientRegionKind;
    if (!title_input_ || !key_.window || close_queued_ || !root_.XamlRoot())
      return;
    try {
      if (website_.ClearTitle(title_input_, title_caption_, title_regions_))
        return;
      RECT client{};
      if (!GetClientRect(key_.window, &client))
        return;
      const auto title = window_.AppWindow().TitleBar();
      const double scale = root_.XamlRoot().RasterizationScale();
      const int left = title.LeftInset();
      const int right =
          std::max(left, static_cast<int>(client.right) - title.RightInset());
      const int height = std::clamp(
          std::max(title.Height(),
                   static_cast<int>(std::ceil(kCaptionHeight * scale))),
          0, static_cast<int>(client.bottom));
      const Windows::Graphics::RectInt32 caption{left, 0, right - left, height};
      auto regions = title_bar_->ControlRegions(root_, scale);
      for (auto& region : regions) {
        const int end = std::clamp(region.X + region.Width, left, right);
        const int bottom = std::clamp(region.Y + region.Height, 0, height);
        region.X = std::clamp(region.X, left, right);
        region.Y = std::clamp(region.Y, 0, height);
        region.Width = end - region.X;
        region.Height = bottom - region.Y;
      }
      std::erase_if(regions, [](const auto& bounds) {
        return bounds.Width == 0 || bounds.Height == 0;
      });
      if (caption == title_caption_ && regions == title_regions_)
        return;
      title_caption_ = caption;
      title_regions_ = std::move(regions);
      // Register the native drag band before exposing its WinUI controls.
      if (caption.Width && caption.Height)
        title_input_.SetRegionRects(NonClientRegionKind::Caption,
                                    {&caption, 1});
      else
        title_input_.ClearRegionRects(NonClientRegionKind::Caption);
      if (title_regions_.empty())
        title_input_.ClearRegionRects(NonClientRegionKind::Passthrough);
      else
        title_input_.SetRegionRects(NonClientRegionKind::Passthrough,
                                    title_regions_);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
      Layout();
    }
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers,
                Action action) {
    Input::KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked([this, action](auto&&, const auto& args) {
      if (prompt_ || (command_ && command_->composing()))
        return;
      Send(action);
      args.Handled(true);
    });
    shortcut.IsEnabled(!browser_shortcut_routing_);
    root_.KeyboardAccelerators().Append(shortcut);
  }

  Button copy_;
  PrivateCopyCallback copy_callback_ = nullptr;
  std::unique_ptr<Toast> copy_toast_;
  std::unique_ptr<PageActions> page_actions_;
  PageActionCallback page_action_ = nullptr;
  PreparedCloseKey application_quit_key_;
  bool browser_shortcut_routing_ = false;

  void Send(Action action, bool navigation_button = false) {
    if (library_ && library_->open()) {
      if (action == Action::kClose && library_->DismissMediaPreview())
        return;
      if (action == Action::kClose)
        library_->Dismiss();
      else if (action == Action::kCloseWindow)
        CloseLibrary(false);
      else if (!library_->media_open())
        return;
      if (action == Action::kClose)
        return;
    }
    if (key_.window) {
      const size_t argument = action == Action::kReload && navigation_button &&
                                      loading_update_accepted_
                                  ? kPrivateNavigationButtonArgument
                                  : 0;
      callbacks_.browser.action(callbacks_.browser.context, action, argument);
    }
  }

  static constexpr wchar_t kSiteClass[] =
      L"Microsoft.UI.Content.DesktopChildSiteBridge";

  bool OwnsLayoutChild(HWND child, std::wstring_view name) const {
    wchar_t actual[64]{};
    return child && GetParent(child) == key_.window &&
           GetWindowThreadProcessId(child, nullptr) == GetCurrentThreadId() &&
           GetClassNameW(child, actual, 64) && actual == name;
  }

  HWND FindLayoutChild(std::wstring_view name) const {
    HWND match = nullptr;
    for (HWND child = GetWindow(key_.window, GW_CHILD); child;
         child = GetWindow(child, GW_HWNDNEXT)) {
      if (OwnsLayoutChild(child, name)) {
        if (match)
          return nullptr;
        match = child;
      }
    }
    return match;
  }

  bool SetSiteRegion(HWND site, HRGN region) {
    if (setting_region_)
      return false;
    setting_region_ = true;
    const bool installed = SetWindowRgn(site, region, TRUE) != 0;
    setting_region_ = false;
    return installed;
  }

  void RestoreSiteRegion() {
    if (!region_site_)
      return;
    if (!OwnsLayoutChild(region_site_, kSiteClass) ||
        SetSiteRegion(region_site_, nullptr)) {
      region_site_ = nullptr;
    }
  }

  bool PresentPinnedPage() {
    const HWND site = FindLayoutChild(kSiteClass);
    const HWND viewport = FindLayoutChild(L"Chrome_WidgetWin_1");
    RECT island{}, page{};
    if (!site || !viewport || !IsWindowVisible(viewport) ||
        !GetWindowRect(site, &island) || !GetWindowRect(viewport, &page) ||
        page.left >= page.right || page.top >= page.bottom ||
        island.left >= island.right || island.top >= island.bottom) {
      RestoreSiteRegion();
      return false;
    }
    if (region_site_ != site) {
      RestoreSiteRegion();
      if (region_site_)
        return false;
    }
    const auto release = [](HRGN region) { DeleteObject(region); };
    using Region =
        std::unique_ptr<std::remove_pointer_t<HRGN>, decltype(release)>;
    Region page_region(CreateRectRgn(0, 0, 0, 0), release);
    Region chrome(
        CreateRectRgn(0, 0, page.right - page.left, page.bottom - page.top),
        release);
    if (!page_region || !chrome)
      return false;
    if (GetWindowRgn(viewport, page_region.get()) == ERROR) {
      if (!SetRectRgn(page_region.get(), 0, 0, page.right - page.left,
                      page.bottom - page.top)) {
        return false;
      }
    } else if (CombineRgn(page_region.get(), page_region.get(), chrome.get(),
                          RGN_AND) == ERROR) {
      return false;
    }
    if (!SetRectRgn(chrome.get(), 0, 0, island.right - island.left,
                    island.bottom - island.top) ||
        OffsetRgn(page_region.get(), page.left - island.left,
                  page.top - island.top) == ERROR ||
        CombineRgn(chrome.get(), chrome.get(), page_region.get(), RGN_DIFF) ==
            ERROR) {
      return false;
    }
    // Leave a preexisting native clip alone when adopting a SiteBridge.
    if (GetWindowRgn(site, page_region.get()) != ERROR &&
        (!region_site_ || EqualRgn(chrome.get(), page_region.get()))) {
      return region_site_ == site;
    }
    if (SetSiteRegion(site, chrome.get())) {
      chrome.release();  // Win32 owns the installed region.
      region_site_ = site;
      return true;
    }
    return false;
  }

  double PresentedSidebarWidth(double full_width) const {
    return sidebar_motion_ ? sidebar_motion_->current.inset
                           : (sidebar_visible_ ? full_width : 0);
  }

  void SetSidebarInteraction(bool shown) {
    sidebar_host_.IsHitTestVisible(shown);
    sidebar_host_.IsEnabled(shown);
    Automation::AutomationProperties::SetAccessibilityView(
        sidebar_host_, shown ? Automation::Peers::AccessibilityView::Content
                             : Automation::Peers::AccessibilityView::Raw);
  }

  void StopSidebarMotion(bool publish_layout = true) {
    const bool held = sidebar_motion_.has_value();
    ++sidebar_motion_generation_;
    sidebar_rendering_.revoke();
    sidebar_motion_.reset();
    sidebar_offset_.X(0);
    const bool shown = sidebar_motion_shown_.value_or(false) && !close_queued_;
    sidebar_host_.Visibility(shown ? Visibility::Visible
                                   : Visibility::Collapsed);
    SetSidebarInteraction(shown);
    if (held && publish_layout && key_.window && command_ && !close_queued_)
      Layout();
  }

  void PresentSidebar(bool shown,
                      double width,
                      double owner_width,
                      double height,
                      UINT dpi) {
    const bool geometry = sidebar_motion_width_ != width ||
                          sidebar_motion_owner_width_ != owner_width ||
                          sidebar_motion_height_ != height ||
                          sidebar_motion_dpi_ != dpi;
    const bool first = !sidebar_motion_shown_;
    const bool changed = first || *sidebar_motion_shown_ != shown;
    sidebar_motion_width_ = width;
    sidebar_motion_owner_width_ = owner_width;
    sidebar_motion_height_ = height;
    sidebar_motion_dpi_ = dpi;
    if (changed && !shown && split_surface_)
      split_surface_->InterruptSelectedTabReveal();
    if (changed && !shown && root_.XamlRoot() && key_.window &&
        GetForegroundWindow() == key_.window && IsWindowEnabled(key_.window) &&
        GetWindowThreadProcessId(key_.window, nullptr) ==
            GetCurrentThreadId() &&
        IsNativeSidebarFocus(GetFocus()) && !prompt_ && !command_open_ &&
        !close_request_queued_ && !close_queued_ &&
        (!library_ || !library_->open())) {
      auto focused = Input::FocusManager::GetFocusedElement(root_.XamlRoot())
                         .try_as<DependencyObject>();
      while (focused) {
        if (focused == sidebar_host_) {
          sidebar_toggle_.Focus(FocusState::Programmatic);
          break;
        }
        focused = VisualTreeHelper::GetParent(focused);
      }
    }
    sidebar_motion_shown_ = shown;
    if (changed)
      Automation::AutomationProperties::SetItemStatus(
          sidebar_toggle_, !shown   ? L"Hidden"
                           : right_ ? L"Docked right"
                                    : L"Docked left");
    if (geometry || first || !SidebarAnimationsEnabled() || !key_.window ||
        GetForegroundWindow() != key_.window || prompt_ || command_open_ ||
        close_queued_ || (library_ && library_->open())) {
      StopSidebarMotion(false);
      return;
    }
    if (!changed)
      return;
    const auto initial = sidebar_motion_
                             ? sidebar_motion_->current
                             : SidebarFrame::For(width, !shown, true);
    ++sidebar_motion_generation_;
    sidebar_rendering_.revoke();
    try {
      sidebar_motion_.emplace(initial, SidebarFrame::For(width, shown, true));
      sidebar_offset_.X(initial.Offset(width, !right_));
      sidebar_host_.Visibility(Visibility::Visible);
      SetSidebarInteraction(shown);
      sidebar_rendering_ = CompositionTarget::Rendering(
          auto_revoke,
          [weak = weak_from_this(), generation = sidebar_motion_generation_,
           key = key_](auto&&, auto&&) {
            const auto self = weak.lock();
            if (!self || self->key_ != key ||
                generation != self->sidebar_motion_generation_ ||
                !self->sidebar_motion_)
              return;
            auto& motion = *self->sidebar_motion_;
            const double previous = motion.current.inset;
            if (!motion.Advance(SidebarSlide::Clock::now())) {
              self->StopSidebarMotion();
              return;
            }
            if (previous == motion.current.inset)
              return;
            self->sidebar_offset_.X(motion.current.Offset(
                self->sidebar_motion_width_, !self->right_));
            self->Layout();
          });
    } catch (const hresult_error&) {
      StopSidebarMotion(false);
    } catch (...) {
      StopSidebarMotion(false);
      throw;
    }
  }

  bool WebsiteAvailable() const {
    if (!ready_ || !mounted_ || !native_page_presentation_ ||
        !native_page_visible_ || !region_site_ || setting_region_ ||
        sidebar_motion_ || application_quit_key_ || !CanUseTitleMenu() ||
        quick_view_ || dialog_ || find_open_ || pinned_recent_.generation ||
        !command_ || command_->presented() || command_->composing() ||
        (recent_ && recent_->open()) || (library_ && library_->presented()) ||
        (page_actions_ && page_actions_->open()) || !root_.XamlRoot())
      return false;
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root_.XamlRoot())) {
      if (split_surface_ && split_surface_->OwnsIdlePopup(key_.window, popup))
        continue;
      const auto child = popup.Child();
      if (!child || !child.try_as<ToolTip>())
        return false;
    }
    return true;
  }

  void Layout() {
    if (!key_.window || !command_)
      return;
    RECT bounds{};
    if (!GetClientRect(key_.window, &bounds))
      return;
    if (website_) {
      if (!mounted_ || prompt_ || close_queued_ || pinned_recent_.generation ||
          IsIconic(key_.window) || !IsWindowVisible(key_.window)) {
        website_.Exit();
        return;
      }
      website_.Resize();
      if (website_ && !setting_region_ && window_ && key_.window)
        PublishPageBounds(bounds, true);
      return;
    }
    const auto dpi = std::max(96u, GetDpiForWindow(key_.window));
    const double scale = dpi / 96.0;
    if (recent_)
      recent_->Resize(bounds.right / scale, bounds.bottom / scale);
    const double boundary = pinned_ ? appearance::kSidebarDividerWidth : 0;
    const auto full_sidebar =
        std::min<double>(appearance::kSidebarWidth + boundary,
                         std::max(0.0, bounds.right / scale - 240));
    sidebar_frame_.Padding({boundary / 2, 0, boundary / 2, 0});
    const bool library_open = library_ && library_->open();
    const bool library_presented = library_ && library_->presented();
    if (!library_presented)
      PresentSidebar(sidebar_visible_ && full_sidebar > 0, full_sidebar,
                     bounds.right / scale, bounds.bottom / scale, dpi);
    const auto sidebar = PresentedSidebarWidth(full_sidebar);
    layout_sidebar_width_ = sidebar;
    if (copy_toast_)
      copy_toast_->Layout(right_ ? 0 : sidebar,
                          bounds.right / scale - (right_ ? sidebar : 0), 0,
                          bounds.bottom / scale);
    // Translate the whole pane without reflowing its rows during the slide.
    (right_ ? trailing_ : leading_)
        .Width({sidebar_motion_ ? full_sidebar : sidebar, GridUnitType::Pixel});
    (right_ ? leading_ : trailing_).Width({1, GridUnitType::Star});
    if (!library_presented)
      empty_.Visibility(!mounted_ ? Visibility::Visible
                                  : Visibility::Collapsed);
    if (!sidebar && downloads_)
      downloads_->Close();
    double height =
        title_bar_ ? kCaptionHeight : appearance::kSidebarHeaderHeight;
    double caption_left = 0, caption_right = 0;
    if (title_bar_) {
      if (title_input_) {
        try {
          const auto caption = window_.AppWindow().TitleBar();
          const int left_inset = caption.LeftInset();
          const int right_inset = caption.RightInset();
          height = std::max(height, caption.Height() / scale);
          caption_left = left_inset / scale;
          caption_right = right_inset / scale;
        } catch (const hresult_error&) {
          UseSystemTitleBar();
        }
      }
      header_row_.Height({height, GridUnitType::Pixel});
    }
    const int top = static_cast<int>(std::lround(height * scale));
    command_->Resize(bounds.right / scale, bounds.bottom / scale,
                     title_bar_ ? top : 0);
    command_->RepositionScrim();
    if (library_)
      library_->Layout(bounds.right / scale, height);
    const auto insets =
        library_
            ? library_->PageInsets(right_ ? 0 : sidebar, right_ ? sidebar : 0)
            : std::pair{right_ ? 0 : sidebar, right_ ? sidebar : 0};
    if (title_bar_)
      title_bar_->Layout(bounds.right / scale, caption_left, caption_right,
                         height, insets.first,
                         bounds.right / scale - insets.second);
    page_host_.Margin({insets.first, 0, insets.second, 0});
    const int page_x = static_cast<int>(std::lround(insets.first * scale));
    const int page_right =
        static_cast<int>(std::lround(bounds.right - insets.second * scale));
    find_bar_.Layout(page_x / scale, page_right / scale, bounds.bottom / scale);
    if (page_actions_)
      page_actions_->Reposition();
    const bool visible = mounted_ && !prompt_ &&
                         (!command_open_ || command_->covers_page()) &&
                         (!library_ || !library_->takeover());
    if (downloads_) {
      downloads_->SetPageBounds({page_x, top, page_right, bounds.bottom},
                                visible);
    }
    PublishPageBounds({page_x, top, page_right, bounds.bottom}, visible);
  }

  void PublishPageBounds(const RECT& page_bounds, bool visible) {
    const bool show_region = pinned_ && visible && !close_queued_;
    const bool changed_bounds = !EqualRect(&native_page_bounds_, &page_bounds);
    native_page_bounds_ = page_bounds;
    native_page_visible_ = show_region;
    const auto weak = weak_from_this();
    const auto key = key_;
    if (!show_region || (native_page_presentation_ && changed_bounds))
      RestoreSiteRegion();
    if (weak.expired() || key_ != key ||
        !EqualRect(&native_page_bounds_, &page_bounds))
      return;
    // Private pages reject bounds outside the owner, even mid-slide.
    callbacks_.browser.layout(
        callbacks_.browser.context, page_bounds.left, page_bounds.top,
        std::max<LONG>(0, page_bounds.right - page_bounds.left),
        std::max<LONG>(0, page_bounds.bottom - page_bounds.top), visible);
    if (auto self = weak.lock();
        show_region && self && !self->native_page_presentation_ &&
        self->key_.window && self->mounted_ &&
        (!self->library_ || !self->library_->takeover()) && !self->prompt_ &&
        (!self->command_open_ || self->command_->covers_page()) &&
        !self->close_queued_) {
      self->PresentPinnedPage();
    }
  }

  Windows::UI::Color PopupColor() const {
    return access_.HighContrast()
               ? colors_.GetColorValue(
                     Windows::UI::ViewManagement::UIColorType::Background)
               : Windows::UI::Color{255, 26, 30, 38};
  }

  void ApplyTheme() {
    using namespace Windows::UI::ViewManagement;
    const bool high_contrast = access_.HighContrast();
    root_.RequestedTheme(high_contrast ? ElementTheme::Default
                                       : ElementTheme::Dark);
    const auto foreground = high_contrast
                                ? colors_.GetColorValue(UIColorType::Foreground)
                                : Windows::UI::Color{255, 245, 247, 250};
    const auto background = high_contrast
                                ? colors_.GetColorValue(UIColorType::Background)
                                : Color(appearance::kPrivateBackground);
    root_.Background(Brush(background));
    style_.Apply(foreground, high_contrast);
    address_.Theme(true, high_contrast);
    if (title_bar_)
      title_bar_->ApplyTheme(foreground);
    if (title_input_) {
      try {
        const auto title = window_.AppWindow().TitleBar();
        const auto color = [](Windows::UI::Color value) {
          return box_value(value)
              .as<Windows::Foundation::IReference<Windows::UI::Color>>();
        };
        title.ButtonForegroundColor(color(foreground));
        title.ButtonInactiveForegroundColor(
            color(high_contrast ? foreground
                                : Windows::UI::Color{255, 174, 183, 196}));
        title.ButtonBackgroundColor(color({0, 0, 0, 0}));
        title.ButtonInactiveBackgroundColor(color({0, 0, 0, 0}));
      } catch (const hresult_error&) {
        UseSystemTitleBar();
      }
    }
    const auto popup =
        high_contrast ? background : Windows::UI::Color{255, 26, 30, 38};
    find_bar_.ApplyTheme(popup);
    if (page_actions_)
      page_actions_->Theme(popup, root_.RequestedTheme(), high_contrast);
    if (copy_toast_)
      copy_toast_->ApplyTheme(popup, root_.RequestedTheme(), high_contrast);
    if (command_)
      command_->ApplyTheme(popup);
    if (library_)
      library_->ApplyTheme(popup);
    if (split_surface_)
      split_surface_->Theme(popup, root_.RequestedTheme(), high_contrast);
    if (recent_)
      recent_->ApplyTheme(popup, root_.RequestedTheme());
    if (downloads_)
      downloads_->ApplyTheme(popup, background);
    if (dialog_)
      dialog_.RequestedTheme(root_.RequestedTheme());
  }

  void FinishPrompt(uint64_t token, bool allow) {
    if (!key_.window || prompt_ != token)
      return;
    dialog_ = nullptr;
    BlockBrowsing(command_open_);
    prompt_ = 0;
    callbacks_.unload_result(callbacks_.browser.context, key_, token, allow);
    Layout();
  }

  void BlockBrowsing(bool blocked) {
    blocked = blocked || quick_view_ || (recent_ && recent_->open()) ||
              (library_ && library_->blocks_page());
    if (split_surface_)
      split_surface_->Block(blocked || close_queued_);
    if (blocked && downloads_)
      downloads_->Close();
    if (blocked && copy_toast_)
      copy_toast_->Close();
    if (blocked)
      RetirePageActions();
    if (title_bar_)
      title_bar_->SetBlocked(blocked || close_queued_);
    browsing_input_.IsEnabled(!blocked && !close_queued_);
    browsing_.IsHitTestVisible(!blocked && !close_queued_);
    browsing_.TabFocusNavigation(blocked
                                     ? Input::KeyboardNavigationMode::Cycle
                                     : Input::KeyboardNavigationMode::Local);
    Automation::AutomationProperties::SetAccessibilityView(
        browsing_, blocked ? Automation::Peers::AccessibilityView::Raw
                           : Automation::Peers::AccessibilityView::Content);
  }

  void OnClosed() {
    website_.Exit();
    RetirePageActions();
    HideFind(callbacks_.browser.context);
    if (quick_view_)
      CloseHoverQuickView(quick_view_context_, quick_view_key_);
    close_queued_ = true;
    sidebar_animations_changed_.revoke();
    sidebar_motion_shown_ = false;
    StopSidebarMotion(false);
    CloseLibrary(false);
    if (pinned_recent_.generation)
      ClosePinnedRecentTabs(callbacks_.browser.context, pinned_recent_);
    split_surface_.reset();
    const auto key = std::exchange(key_, {});
    if (key.window)
      RemoveWindowSubclass(key.window, WindowSubclass, 1);
    if (downloads_)
      downloads_->Close();
    if (command_)
      command_->Close();
    icons_.Clear();
    window_ = nullptr;
    if (key.window) {
      retire_();
      callbacks_.closed(callbacks_.browser.context, key, return_focus_);
    }
  }

  void ConfigureDownloadLibrary() {
    if (!downloads_)
      return;
    const auto weak = weak_from_this();
    downloads_->BindLibrary(
        [weak] {
          const auto self = weak.lock();
          return self && self->library_available_ && self->library_download_ &&
                 self->OwnsSidebarInput(true) &&
                 self->library_download_(self->callbacks_.browser.context,
                                         DownloadLibraryAction::kPrepare, L"");
        },
        [weak] {
          if (const auto self = weak.lock(); self && self->library_download_)
            self->library_download_(self->callbacks_.browser.context,
                                    DownloadLibraryAction::kOpen, L"");
        });
    downloads_->SetLibraryAvailable(library_available_);
  }

  const PrivateWindowCallbacks callbacks_;
  const std::function<void()> retire_;
  const bool pinned_;
  Window window_{nullptr};
  PrivateWindowKey key_{};
  WebsitePresentation website_;
  bool native_page_presentation_ = false, native_page_visible_ = false;
  RECT native_page_bounds_{};
  Grid root_, browsing_, sidebar_frame_, footer_;
  Border footer_host_;
  ContentControl browsing_input_, sidebar_host_;
  TranslateTransform sidebar_offset_;
  std::optional<SidebarSlide> sidebar_motion_;
  CompositionTarget::Rendering_revoker sidebar_rendering_;
  Windows::UI::ViewManagement::UISettings::AnimationsEnabledChanged_revoker
      sidebar_animations_changed_;
  std::optional<bool> sidebar_motion_shown_;
  uint64_t sidebar_motion_generation_ = 0;
  double layout_sidebar_width_ = 0;
  double sidebar_motion_width_ = 0, sidebar_motion_height_ = 0;
  double sidebar_motion_owner_width_ = 0;
  UINT sidebar_motion_dpi_ = 0;
  ColumnDefinition leading_, trailing_;
  RowDefinition header_row_;
  Grid page_host_;
  StackPanel sidebar_, empty_, tab_rows_;
  ScrollViewer tab_scroll_;
  SidebarStyle style_;
  std::unique_ptr<PrivateSplitSurface> split_surface_;
  std::unique_ptr<QuickView> quick_view_;
  PinnedQuickViewKey quick_view_key_{};
  uint64_t quick_view_generation_ = 0;
  void* quick_view_context_ = nullptr;
  PinnedQuickViewCallbacks quick_view_callbacks_{};
  AddressBar address_;
  PageFindBar find_bar_;
  bool find_open_ = false;
  std::unique_ptr<BrowserTitleBar> title_bar_;
  Microsoft::UI::Input::InputNonClientPointerSource title_input_{nullptr};
  Windows::Graphics::RectInt32 title_caption_{};
  std::vector<Windows::Graphics::RectInt32> title_regions_;
  TextBlock status_;
  Button back_{nullptr}, forward_{nullptr}, reload_{nullptr}, tab_{nullptr};
  Button search_{nullptr}, new_tab_{nullptr}, sidebar_toggle_{nullptr};
  std::vector<std::shared_ptr<TabRow>> tabs_;
  SidebarIcons icons_;
  PrivateTabAction tab_action_ = nullptr;
  std::unique_ptr<DownloadViews> downloads_;
  PrivateDownloadAction downloads_action_ = nullptr;
  bool downloads_bound_ = false;
  std::unique_ptr<LibraryView> library_;
  DownloadLibraryCallback library_download_ = nullptr;
  HWND activation_target_ = nullptr;
  PinnedLibraryActivation library_activation_ = nullptr;
  bool library_available_ = false, media_bound_ = false;
  ContentDialog dialog_{nullptr};
  Windows::UI::ViewManagement::AccessibilitySettings access_;
  Windows::UI::ViewManagement::UISettings colors_;
  std::unique_ptr<CommandBar> command_;
  std::unique_ptr<RecentTabs> recent_;
  PinnedRecentTabsKey pinned_recent_{};
  uint64_t recent_generation_ = 0;
  PinnedRecentTabsActionCallback recent_action_ = nullptr;
  uint64_t prompt_ = 0;
  bool mounted_ = false;
  bool reload_eligible_ = true;
  bool loading_update_accepted_ = false;
  uint64_t loading_update_epoch_ = 0;
  bool ready_ = false;
  bool tabs_synchronized_ = false;
  bool right_ = false;
  bool command_open_ = false;
  bool sidebar_visible_ = true;
  bool close_queued_ = false;
  bool close_request_queued_ = false;
  bool return_focus_ = false;
  HWND region_site_ = nullptr;
  bool setting_region_ = false;
};

}  // namespace aven::winui

#endif
