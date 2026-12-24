#include <windows.h>
#include <commctrl.h>
#include <shlobj.h>
#include <shellapi.h>

#include <algorithm>
#include <charconv>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <iterator>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "../chromium/page_actions_bridge.h"
#include "../chromium/ui_bridge.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/cef_app.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_find_handler.h"
#include "include/cef_focus_handler.h"
#include "include/cef_input_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_parser.h"
#include "include/cef_request_handler.h"
#include "include/cef_sandbox_win.h"
#include "include/cef_task.h"
#include "include/cef_version_info.h"
#include "include/wrapper/cef_closure_task.h"
#include "appearance.h"
#include "aven_store.h"
#include "navigation.h"
#if defined(AVEN_CORE_BRIDGE)
#include "cef_page_actions.h"
#include "download_path.h"
#include "download_repository.h"
#include "../chromium/download_library_bridge.h"
#include "../chromium/inline_tab_rename_bridge.h"
#include "../chromium/ordinary_tab_reorder_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/primary_placement_bridge.h"
#include "../chromium/space_editor_bridge.h"
#include "downloads.h"
#include "glance_window.h"
#include "private_window.h"
#include "profile_contexts.h"
#include "regular_child.h"
#include "../../desktop/prototype/split_geometry.h"
#include "workspace.h"
#endif

namespace {

using aven::Action;
using RunApplication = int (*)(void (*)(void*), void*);
#if defined(AVEN_CORE_BRIDGE)
using aven::desktop::BrowserPreference;
using aven::desktop::NavigationProfileDecision;
using aven::desktop::ProfileContexts;
using aven::desktop::Workspace;
using aven::desktop::WorkspaceAction;
using aven::desktop::WorkspaceRow;
using aven::desktop::WorkspaceRowKind;
constexpr int kSplitRingDips = 4;
constexpr int kSplitAccentDips = 2;
constexpr int kQuickViewHeaderDips = 24;

std::optional<RECT> NativePrimaryFrame(
    const std::optional<aven::desktop::PrimaryWindowFrame>& saved) {
  if (!saved)
    return std::nullopt;
  const double left = std::round(saved->x);
  const double top = std::round(saved->y);
  const double right = std::round(saved->x + saved->width);
  const double bottom = std::round(saved->y + saved->height);
  constexpr double minimum = std::numeric_limits<LONG>::lowest();
  constexpr double maximum = std::numeric_limits<LONG>::max();
  if (!(left >= minimum && top >= minimum && right <= maximum &&
        bottom <= maximum && left < right && top < bottom)) {
    return std::nullopt;
  }
  return RECT{static_cast<LONG>(left), static_cast<LONG>(top),
              static_cast<LONG>(right), static_cast<LONG>(bottom)};
}

std::wstring FormatArchiveDate(double seconds) {
  if (!std::isfinite(seconds) || seconds < -11644473600.0 ||
      seconds > 253402300799.0) {
    return {};
  }
  constexpr int64_t kEpochDifference = 11644473600LL;
  const uint64_t ticks =
      (static_cast<int64_t>(seconds) + kEpochDifference) * 10000000ULL;
  const FILETIME utc{static_cast<DWORD>(ticks),
                     static_cast<DWORD>(ticks >> 32)};
  FILETIME local{};
  SYSTEMTIME date{};
  wchar_t text[96];
  if (!FileTimeToLocalFileTime(&utc, &local) ||
      !FileTimeToSystemTime(&local, &date) ||
      !GetDateFormatEx(LOCALE_NAME_USER_DEFAULT, DATE_SHORTDATE, &date, nullptr,
                       text, std::size(text), nullptr)) {
    return {};
  }
  return text;
}

std::string NewPageInstanceID() {
  GUID id{};
  if (FAILED(CoCreateGuid(&id)))
    return {};
  wchar_t text[39];
  if (!StringFromGUID2(id, text, std::size(text)))
    return {};
  return CefString(std::wstring(text + 1, 36)).ToString();
}

#endif

bool RendererAccessibilityForced() {
  const auto command = CefCommandLine::GetGlobalCommandLine();
  return !command->HasSwitch("disable-renderer-accessibility") &&
         command->HasSwitch("force-renderer-accessibility");
}

class BrowserApartment {
 public:
  BrowserApartment()
      : result_(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)) {}
  ~BrowserApartment() {
    if (SUCCEEDED(result_))
      CoUninitialize();
  }
  HRESULT result() const { return result_; }

 private:
  HRESULT result_;
};

#if defined(AVEN_CORE_BRIDGE)
struct PendingArchive {
  std::string id, profile, source, space;
  bool library;
  uint64_t presentation = 0;
};
#endif

class BrowserShell : public CefClient,
                     public CefContextMenuHandler,
                     public CefDisplayHandler,
                     public CefDownloadHandler,
                     public CefFindHandler,
                     public CefFocusHandler,
                     public CefInputHandler,
                     public CefJSDialogHandler,
                     public CefKeyboardHandler,
                     public CefLifeSpanHandler,
                     public CefLoadHandler,
                     public CefRequestHandler {
 public:
#if defined(AVEN_CORE_BRIDGE)
  BrowserShell(
      const aven::UiApi& ui,
      Workspace workspace,
      std::filesystem::path profile_root,
      std::string default_profile_id,
      aven::SplitCommandPreview split_command_preview,
      const aven::QuickViewApi* quick_view_api,
      const aven::QuickViewPromotionApi* quick_view_promotion_api,
      const aven::QuickViewRailApi* quick_view_rail_api,
      const aven::RecentTabsApi* recent_tabs_api,
      const aven::SettingsApi* settings_api,
      aven::BindWebsiteProfileSettings bind_website_profiles,
      const aven::ArchiveApi* archive_api,
      const aven::ReopenArchiveApi* reopen_archive_api,
      const aven::PrivateWindowApi* private_window_api,
      const aven::GlanceApi* glance_api,
      const aven::RegularChildApi* regular_child_api,
      const aven::RegularChildIslandApi* regular_child_island,
      aven::BindShowTabInWindow bind_show_tab_in_window,
      const aven::PageActionsApi* page_actions_api,
      aven::SetPageActionDevTools set_page_action_devtools,
      aven::CanRestorePageFocus can_restore_page_focus,
      const aven::PrimaryPlacementApi* placement,
      decltype(&aven_core_workspace_set_primary_window_placement) set_placement,
      const aven::SpaceEditorAutosaveApi* space_editor,
      decltype(&aven_core_space_editor_name) space_editor_name,
      aven::BindOrdinaryTabReorder bind_reorder,
      decltype(&aven_core_workspace_reorder_ordinary_tab) reorder_ordinary_tab,
      aven::BindInlineTabRename bind_inline_rename)
      : ui_(ui),
        workspace_(std::move(workspace)),
        data_root_(std::move(profile_root)),
        profiles_(data_root_),
        default_profile_id_(std::move(default_profile_id)),
        split_command_preview_(split_command_preview),
        quick_view_api_(quick_view_api),
        quick_view_promotion_api_(quick_view_promotion_api),
        quick_view_rail_api_(quick_view_rail_api),
        recent_tabs_api_(recent_tabs_api),
        settings_api_(settings_api),
        bind_website_profiles_(bind_website_profiles),
        archive_api_(archive_api),
        reopen_archive_api_(reopen_archive_api),
        private_window_api_(private_window_api),
        glance_api_(glance_api),
        regular_child_api_(regular_child_api),
        regular_child_island_(regular_child_island),
        bind_show_tab_in_window_(bind_show_tab_in_window),
        page_actions_api_(page_actions_api),
        set_page_action_devtools_(set_page_action_devtools),
        can_restore_page_focus_(can_restore_page_focus),
        placement_(placement),
        set_placement_(set_placement),
        space_editor_(space_editor),
        space_editor_name_(space_editor_name),
        bind_reorder_(bind_reorder),
        reorder_ordinary_tab_(reorder_ordinary_tab),
        bind_inline_rename_(bind_inline_rename) {}
#else
  explicit BrowserShell(const aven::UiApi& ui) : ui_(ui) {}
#endif

  aven::UiCallbacks Callbacks() {
    return {
        this,
        [](void* ctx, Action action, size_t index) {
          static_cast<BrowserShell*>(ctx)->Run(action, index);
        },
        [](void* ctx, const wchar_t* text, bool* valid) {
          return static_cast<BrowserShell*>(ctx)->Resolve(text, valid);
        },
        [](void* ctx) { static_cast<BrowserShell*>(ctx)->Submit(); },
        [](void* ctx, int x, int y, int width, int height, bool show) {
          auto& self = *static_cast<BrowserShell*>(ctx);
          self.bounds_ = CefRect(x, y, width, height);
          self.show_page_ = show;
          self.Layout();
        },
        [](void* ctx) {
          auto& self = *static_cast<BrowserShell*>(ctx);
#if defined(AVEN_CORE_BRIDGE)
          self.inline_tab_rename_.reset();
#endif
          self.window_ = nullptr;
          self.StopPump();
        },
        [](void* ctx, double leading, double trailing) {
          auto& self = *static_cast<BrowserShell*>(ctx);
          self.leading_clip_ = leading;
          self.trailing_clip_ = trailing;
        },
#if defined(AVEN_CORE_BRIDGE)
        [](void* ctx, aven::WorkspaceCommand action, const char* id,
           const wchar_t* value) {
          static_cast<BrowserShell*>(ctx)->RunWorkspace(action, id, value);
        },
        [](void* ctx, const wchar_t* text, int move, bool clear_provider,
           void* sink, aven::CommandResults results) {
          static_cast<BrowserShell*>(ctx)->CommandResults(
              text, move, clear_provider, sink, results);
        },
        [](void* ctx, size_t index, bool use_index, bool provider_only) {
          return static_cast<BrowserShell*>(ctx)->SubmitCommand(
              use_index ? std::optional(index) : std::nullopt, provider_only);
        },
        [](void* ctx, const aven::SpaceStyleDisplay& style) {
          return static_cast<BrowserShell*>(ctx)->EditSpaceStyle(style);
        },
        [](void* ctx, const wchar_t* query, bool forward, bool next) {
          static_cast<BrowserShell*>(ctx)->FindInPage(query, forward, next);
        },
        [](void* ctx) { static_cast<BrowserShell*>(ctx)->DismissFind(true); },
        [](void* ctx, aven::DownloadAction action, uint64_t id) {
          static_cast<BrowserShell*>(ctx)->RunDownloadAction(action, id);
        },
#endif
    };
  }

  void SetPageHistoryGate(aven::CanUsePageHistory query) {
    can_use_page_history_ = query;
  }

  void SetConfirmUnloadWithPage(aven::ConfirmUnloadWithPage confirm) {
    confirm_unload_with_page_ = confirm;
  }

#if defined(AVEN_CORE_BRIDGE)
  void SavePrimaryFrame(HWND owner, const RECT& frame) {
    if (!placement_ || owner != window_ || primary_parked_ ||
        IsRectEmpty(&frame)) {
      return;
    }
    workspace_.SetPrimaryWindowFrame(
        set_placement_,
        {static_cast<double>(frame.left), static_cast<double>(frame.top),
         static_cast<double>(frame.right) - frame.left,
         static_cast<double>(frame.bottom) - frame.top});
  }
#endif

  void Open(HWND window, const aven::PrimaryIslandApi* island) {
    window_ = window;
    primary_island_ = island;
#if defined(AVEN_CORE_BRIDGE)
    if (window_ && download_library_api_) {
      download_library_api_->bind(
          this, [](void* context, aven::DownloadLibraryAction action,
                   const wchar_t* text) {
            return static_cast<BrowserShell*>(context)->RunDownloadLibrary(
                action, text);
          });
    }
    if (window_ && quick_view_api_ && quick_view_promotion_api_) {
      quick_view_promotion_api_->bind(this, [](void* context) {
        static_cast<BrowserShell*>(context)->QueueQuickViewPromotion();
      });
    }
    if (window_ && recent_tabs_api_) {
      recent_tabs_api_->bind(
          this,
          [](void* context, aven::RecentTabsAction action, const char* id) {
            static_cast<BrowserShell*>(context)->RunRecentTabs(action, id);
          });
    }
    if (window_ && settings_api_) {
      settings_api_->bind(this, [](void* context) {
        static_cast<BrowserShell*>(context)->ShowSettings();
      });
      if (bind_website_profiles_) {
        bind_website_profiles_({
            this,
            [](void* context, void* sink, aven::WebsiteProfileSnapshot visit) {
              static_cast<BrowserShell*>(context)->ReadWebsiteProfiles(sink,
                                                                       visit);
            },
            [](void* context, const wchar_t* host, const char* profile) {
              const auto& shell = *static_cast<BrowserShell*>(context);
              return shell.CanEditWebsiteProfiles() && host && profile &&
                     shell.workspace_.CanAssignWebsiteProfile(
                         CefString(host).ToString(), profile);
            },
            [](void* context, const wchar_t* host, const char* profile,
               void* sink, void (*error)(void*, const wchar_t*)) {
              return static_cast<BrowserShell*>(context)->SetWebsiteProfile(
                  host, profile, sink, error);
            },
        });
      }
    }
    if (window_ && archive_api_) {
      archive_api_->bind(this, [](void* context, aven::ArchiveAction action,
                                  const wchar_t* value) {
        static_cast<BrowserShell*>(context)->RunArchive(action, value);
      });
    }
    if (window_ && library_rail_api_) {
      library_rail_api_->bind(
          this, [](void* context, aven::LibrarySection section) {
            static_cast<BrowserShell*>(context)->SelectLibrarySection(section);
          });
    }
    if (window_ && archive_api_ && reopen_archive_api_) {
      reopen_archive_api_->bind(
          this,
          [](void* context) {
            static_cast<BrowserShell*>(context)->ReopenLastClosed();
          },
          [](void* context) {
            auto* shell = static_cast<BrowserShell*>(context);
            return shell->CanReopenArchive() && !shell->pending_archive_ &&
                   !shell->workspace_.archive_rows().empty();
          });
    }
    if (window_ && private_window_api_) {
      private_window_api_->bind(this, [](void* context) {
        static_cast<BrowserShell*>(context)->OpenPrivateWindow();
      });
    }
    if (window_ && glance_api_) {
      glance_api_->bind(this, [](void* context) {
        static_cast<BrowserShell*>(context)->OpenGlance();
      });
    }
    if (window_ && regular_child_api_) {
      regular_child_api_->bind(this, [](void* context) {
        static_cast<BrowserShell*>(context)->OpenRegularChild({});
      });
      if (bind_show_tab_in_window_) {
        bind_show_tab_in_window_(this, [](void* context, const char* id) {
          auto& self = *static_cast<BrowserShell*>(context);
          return !self.regular_child_ && self.TabForNewWindow(id);
        });
      }
    }
    if (window_ && page_actions_api_) {
      page_actions_api_->bind(this, [](void* context, aven::PageAction action) {
        static_cast<BrowserShell*>(context)->RunPageAction(action);
      });
    }
    if (window_ && primary_island_ && space_editor_ && space_editor_name_)
      space_editor_autosave_ = space_editor_->enable(window_);
    if (window_ && primary_island_ && bind_reorder_ && reorder_ordinary_tab_) {
      bind_reorder_(
          window_,
          {this,
           [](void* context) {
             return static_cast<BrowserShell*>(context)->tab_lifecycle_;
           },
           [](void* context, const aven::OrdinaryTabReorder& move) {
             return static_cast<BrowserShell*>(context)->ReorderOrdinaryTab(
                 move);
           }});
    }
    if (window_ && primary_island_ && bind_inline_rename_) {
      bind_inline_rename_(
          window_,
          {this,
           [](void* context, const char* tab, const wchar_t* displayed_title) {
             return static_cast<BrowserShell*>(context)->BeginInlineTabRename(
                 tab, displayed_title);
           },
           [](void* context, uint64_t token, const wchar_t* title) {
             return static_cast<BrowserShell*>(context)->FinishInlineTabRename(
                 token, title);
           }});
    }
#endif
  }

#if defined(AVEN_CORE_BRIDGE)
  void SetDownloadLibraryApi(const aven::DownloadLibraryApi* api,
                             aven::UpdateDownloadLibraryReveal reveal,
                             aven::UpdateDownloadLibraryGrouped grouped) {
    download_library_api_ = api;
    update_download_library_reveal_ = reveal;
    update_download_library_grouped_ = grouped;
  }

  void SetLibraryRailApi(const aven::LibraryRailApi* api) {
    if (archive_api_ && download_library_api_ && api && api->bind &&
        api->select && api->close) {
      library_rail_api_ = api;
    }
  }

  void SetPinnedReturnApi(
      aven::UpdatePinnedReturn update,
      decltype(&aven_core_workspace_pinned_return_url) destination) {
    update_pinned_return_ = update;
    pinned_return_url_ = destination;
  }
#endif

  void StartBrowsing() {
    initialized_ = true;
#if defined(AVEN_CORE_BRIDGE)
    profiles_.SetDefault(default_profile_id_);
    download_repository_ =
        aven::windows::DownloadRepositoryWorker::Start(data_root_);
#endif
    // shortcut: poll the CEF loop for this preview, schedule its wakeups in the
    // integrated build.
    active_shell_ = this;
    timer_ = SetTimer(nullptr, 0, 10, [](HWND, UINT, UINT_PTR, DWORD) {
      auto* shell = active_shell_;
      if (!shell || shell->pumping_)
        return;
      shell->pumping_ = true;
      CefDoMessageLoopWork();
      shell->pumping_ = false;
#if defined(AVEN_CORE_BRIDGE)
      shell->ObserveRecentModifiers();
      shell->UpdateLibrary();
      if (shell->pending_archive_ && !shell->pending_archive_->library &&
          !shell->ArchiveRestoreCurrent(*shell->pending_archive_))
        shell->CancelDirectArchiveRestore();
#endif
      if (shell->close_pending_)
        shell->CloseWindow();
    });
    std::vector<CefString> arguments;
    CefCommandLine::GetGlobalCommandLine()->GetArguments(arguments);
    const auto initial = arguments.empty()
                             ? std::string{}
                             : aven::Resolve(arguments.front().ToString()).url;
    if (!initial.empty())
      Add(initial);
#if defined(AVEN_CORE_BRIDGE)
    else
      RestoreSelection();
#endif
  }

  void StopPump() {
    if (timer_) {
      KillTimer(nullptr, timer_);
      timer_ = 0;
    }
    if (active_shell_ == this)
      active_shell_ = nullptr;
  }

  void StopBrowsing() {
    StopPump();
    if (!initialized_)
      return;
    initialized_ = false;
#if defined(AVEN_CORE_BRIDGE)
    downloads_.clear();
    download_repository_.reset();
    profiles_.Clear();
    recent_tabs_.reset();
    if (!quick_view_.id.empty()) {
      workspace_.DiscardQuickView(quick_view_.id, quick_view_.instance);
      quick_view_ = {};
    }
#endif
    CefShutdown();
  }

  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
#if defined(AVEN_CORE_BRIDGE)
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }
#endif
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
#if defined(AVEN_CORE_BRIDGE)
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefInputHandler> GetInputHandler() override {
    return quick_view_api_ || recent_tabs_api_ ? this : nullptr;
  }

  bool CanDownload(CefRefPtr<CefBrowser> browser,
                   const CefString& url,
                   const CefString&) override {
    if (!window_ || window_close_browser_ || !browser ||
        BorrowedBrowserOwner(browser))
      return false;
    const auto* tab = Find(browser);
    const auto profile =
        profiles_.ProfileFor(browser->GetHost()->GetRequestContext());
    const auto address = aven::ValidateHttpURL(url.ToString());
    return tab && profile == tab->identity.profile && !address.empty() &&
           AllowNavigation(address, *profile, tab->identity.tab, false);
  }

  bool OnBeforeDownload(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefDownloadItem> item,
      const CefString& suggested_name,
      CefRefPtr<CefBeforeDownloadCallback> callback) override {
    if (!item->IsValid() || !CanDownload(browser, item->GetURL(), {}))
      return true;
    const auto key = DownloadIdentity(browser, item->GetId());
    if (!key || downloads_.contains(*key))
      return true;
    const auto target =
        aven::windows::NewDownloadPath(data_root_, suggested_name.ToWString());
    const auto id = ++next_download_id_;
    const auto name = target
                          ? CefString(target->filename().wstring()).ToString()
                          : "Download could not be saved";
    const auto path = target ? CefString(target->wstring()).ToString() : "";
    const auto source = item->GetURL().ToString();
    const auto mime = item->GetMimeType().ToString();
    if (!download_records_.Update(
            {id, key->first, name, path, source, mime,
             target ? AVEN_DOWNLOAD_RUNNING : AVEN_DOWNLOAD_INTERRUPTED})) {
      return true;
    }
    NativeDownload transfer{id, browser->GetIdentifier(), nullptr};
    if (target && download_repository_) {
      CefURLParts url;
      CefTime time;
      const auto directory =
          aven::windows::DownloadUtf8(target->parent_path().filename());
      if (directory.size() == 38 && CefParseURL(source, url) &&
          cef_time_from_basetime(item->GetStartTime(), &time)) {
        transfer.context = browser->GetHost()->GetRequestContext();
        transfer.completed =
            aven::windows::CompletedDownload{key->first,
                                             directory.substr(1, 36),
                                             CefString(&url.origin).ToString(),
                                             mime,
                                             *target,
                                             time.GetDoubleT(),
                                             0,
                                             -1};
      }
    }
    downloads_.emplace(*key, std::move(transfer));
    UpdateDownloads(key->first);
    if (target)
      callback->Continue(target->wstring(), false);
    return true;
  }

  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> item,
                         CefRefPtr<CefDownloadItemCallback> callback) override {
    if (!window_ || !item->IsValid())
      return;
    const auto key = DownloadIdentity(browser, item->GetId());
    if (!key)
      return;
    const auto found = downloads_.find(*key);
    if (found == downloads_.end())
      return;
    auto& transfer = found->second;
    const auto state = item->IsComplete()      ? AVEN_DOWNLOAD_COMPLETE
                       : item->IsCanceled()    ? AVEN_DOWNLOAD_CANCELLED
                       : item->IsInterrupted() ? AVEN_DOWNLOAD_INTERRUPTED
                                               : AVEN_DOWNLOAD_RUNNING;
    const auto reason = item->GetInterruptReason();
    const bool blocked =
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_VIRUS_INFECTED ||
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_BLOCKED ||
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_SECURITY_CHECK_FAILED;
    const bool running = state == AVEN_DOWNLOAD_RUNNING && !blocked;
    if (!running && transfer.completed) {
      auto completed = std::exchange(transfer.completed, std::nullopt);
      const auto context = std::exchange(transfer.context, nullptr);
      if (state == AVEN_DOWNLOAD_COMPLETE && !blocked && download_repository_ &&
          !transfer.detached &&
          browser->GetIdentifier() == transfer.browser_id && context &&
          context->IsSame(browser->GetHost()->GetRequestContext()) &&
          Find(browser) && !BorrowedBrowserOwner(browser) &&
          item->GetFullPath().ToWString() == completed->path.native()) {
        completed->received = item->GetReceivedBytes();
        completed->total = item->GetTotalBytes();
        download_repository_->Capture(std::move(*completed));
      }
    }
    if (download_records_.Update({transfer.id,
                                  key->first,
                                  {},
                                  {},
                                  {},
                                  {},
                                  state,
                                  item->GetReceivedBytes(),
                                  item->GetTotalBytes(),
                                  item->GetCurrentSpeed(),
                                  item->IsPaused(),
                                  false,
                                  blocked})) {
      transfer.callback = running ? callback : nullptr;
      transfer.detached = false;
      UpdateDownloads(key->first);
    }
  }

  CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }

  bool OnSetFocus(CefRefPtr<CefBrowser> browser, FocusSource source) override {
    if (const auto child = BorrowedBrowserOwner(browser))
      return !child->CanFocusBorrowedBrowser();
    if (recent_tabs_ || LibraryOpen())
      return true;
    if (!quick_view_.id.empty())
      return !IsQuickView(browser);
    return source == FOCUS_SOURCE_NAVIGATION &&
           (!Current() || !browser->IsSame(Current()));
  }

  void OnGotFocus(CefRefPtr<CefBrowser> browser) override {
    if (BorrowedBrowserOwner(browser) || !quick_view_.id.empty() ||
        recent_tabs_ || LibraryOpen())
      return;
    const auto* tab = Find(browser);
    if (!tab || tab->identity.tab == selected_workspace_tab_ ||
        !IsActiveSplitPane(tab->identity.tab))
      return;
    CefPostTask(TID_UI, base::BindOnce(&BrowserShell::ConfirmPaneFocus,
                                       CefRefPtr<BrowserShell>(this), browser));
  }

  void OnFindResult(CefRefPtr<CefBrowser> browser,
                    int request,
                    int count,
                    const CefRect&,
                    int active,
                    bool final_update) override {
    if (!find_browser_ || !browser->IsSame(find_browser_) ||
        find_query_.empty() || request < find_request_)
      return;
    find_request_ = request;
    if (count >= 0)
      find_count_ = count;
    if (active >= 0)
      find_active_ = active;
    if (final_update || count >= 0 || active >= 0)
      ui_.find_result(find_count_, find_active_);
    if (final_update && find_seek_pending_) {
      find_seek_pending_ = false;
      if (find_count_ > 0 && find_active_ == 0)
        find_browser_->GetHost()->Find(find_query_, find_forward_, false, true);
    }
  }

  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                  TerminationStatus,
                                  int,
                                  const CefString&) override {
    if (auto* tab = Find(browser)) {
      ++tab_lifecycle_;
      InvalidatePageActions(*tab);
      tab->committed_web_document = false;
      tab->committed_web_frame.clear();
      UpdateWorkspace();
    }
  }

  bool OnPreMouseEvent(CefRefPtr<CefBrowser> browser,
                       const CefMouseInputEvent& event) override {
    if (BorrowedBrowserOwner(browser))
      return false;
    if (recent_tabs_)
      return true;
    if (!quick_view_.id.empty())
      return !IsQuickView(browser);
    if (event.type == CEF_MOUSE_EVENT_MOVE)
      return false;
    constexpr uint32_t kModifiers =
        CEF_EVENTFLAG_SHIFT_DOWN | CEF_EVENTFLAG_CONTROL_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    const auto current = Current();
    const auto frame = browser->GetFocusedFrame();
    if (!current || !browser->IsSame(current) || !frame || !frame->IsMain() ||
        event.button != CEF_MOUSE_BUTTON_LEFT ||
        event.pointer_type != CEF_POINTER_TYPE_MOUSE ||
        (event.modifiers & kModifiers) != CEF_EVENTFLAG_SHIFT_DOWN ||
        window_close_browser_ || store_.command_bar_presented()) {
      quick_view_click_.reset();
      return false;
    }
    const auto browser_id = browser->GetIdentifier();
    const auto frame_id = frame->GetIdentifier().ToString();
    const auto now = std::chrono::steady_clock::now();
    if (event.type == CEF_MOUSE_EVENT_DOWN) {
      quick_view_click_ =
          QuickViewClick{browser_id, frame_id, now, event.x, event.y};
    } else if (event.type == CEF_MOUSE_EVENT_UP && quick_view_click_ &&
               quick_view_click_->browser_id == browser_id &&
               quick_view_click_->frame_id == frame_id &&
               std::hypot(event.x - quick_view_click_->x,
                          event.y - quick_view_click_->y) <= 2.0) {
      quick_view_click_->at = now;
      quick_view_click_->released = true;
    } else {
      quick_view_click_.reset();
    }
    return false;
  }

  bool OnPreKeyboardEvent(CefRefPtr<CefBrowser> browser,
                          const CefKeyboardInputEvent& event,
                          const CefInputEventContext&,
                          bool*) override {
    if (BorrowedBrowserOwner(browser))
      return false;
    if (event.type != CEF_KEY_EVENT_RAWKEYDOWN)
      return false;
    quick_view_click_.reset();
    if (recent_tabs_api_ && HandleRecentKey(event))
      return true;
    if (quick_view_.id.empty())
      return false;
    if (!IsQuickView(browser))
      return true;
    const auto modifiers =
        event.modifiers & (CEF_EVENTFLAG_SHIFT_DOWN |
                           CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_ALT_DOWN);
    if (event.windows_key_code == VK_ESCAPE ||
        (event.windows_key_code == 'W' &&
         modifiers == CEF_EVENTFLAG_CONTROL_DOWN)) {
      if (!(event.modifiers & CEF_EVENTFLAG_IS_REPEAT))
        RequestQuickViewClose();
      return true;
    }
    return false;
  }

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& url,
                        cef_window_open_disposition_t disposition,
                        bool user_gesture) override {
    if (BorrowedBrowserOwner(browser))
      return disposition != CEF_WOD_CURRENT_TAB;
    if (IsQuickView(browser))
      return disposition != CEF_WOD_CURRENT_TAB;
    return MaybeOpenQuickView(browser, frame, url, disposition, user_gesture);
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override {
    if (const auto child = BorrowedBrowserOwner(browser)) {
      return static_cast<CefRequestHandler*>(child.get())
          ->OnBeforeBrowse(browser, frame, request, user_gesture, is_redirect);
    }
    if (!frame->IsMain())
      return false;
    if (IsQuickView(browser)) {
      if (!AllowQuickViewNavigation(browser, request->GetURL().ToString()))
        return true;
      quick_view_.loaded_url.clear();
      UpdateQuickViewPromotion();
      return false;
    }
    if (archive_staged_browser_ == browser->GetIdentifier())
      return request->GetURL() != "about:blank";
    auto* tab = Find(browser);
    const auto* identity = tab ? &tab->identity : &opening_identity_;
    if (identity->tab.empty())
      return true;
    const auto context = profiles_.Find(identity->profile);
    if (!context ||
        !context->IsSame(browser->GetHost()->GetRequestContext()) ||
        !AllowNavigation(request->GetURL().ToString(), identity->profile,
                         identity->tab, identity->tab == selected_workspace_tab_))
      return true;
    if (tab)
      InvalidatePageActions(*tab);
    return false;
  }

  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int,
                     const CefString& target_url,
                     const CefString&,
                     cef_window_open_disposition_t disposition,
                     bool user_gesture,
                     const CefPopupFeatures&,
                     CefWindowInfo&,
                     CefRefPtr<CefClient>&,
                     CefBrowserSettings&,
                     CefRefPtr<CefDictionaryValue>&,
                     bool*) override {
    if (BorrowedBrowserOwner(browser))
      return true;
    if (IsQuickView(browser) || MaybeOpenQuickView(browser, frame, target_url,
                                                   disposition, user_gesture)) {
      return true;
    }
    const auto* source = Find(browser);
    const auto url = aven::ValidateHttpURL(target_url.ToString());
    if (user_gesture && source &&
        source->identity.tab == selected_workspace_tab_ && !url.empty() &&
        !window_close_browser_) {
      CefPostTask(TID_UI, base::BindOnce(&BrowserShell::OpenPopupTab,
                                         CefRefPtr<BrowserShell>(this),
                                         source->identity, url));
    }
    return true;
  }
#endif

#if defined(AVEN_CORE_BRIDGE)
  void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefContextMenuParams>,
                           CefRefPtr<CefMenuModel> menu) override {
    if (BorrowedBrowserOwner(browser))
      menu->Clear();
  }
#endif

  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override {
#if defined(AVEN_CORE_BRIDGE)
    if (IsQuickView(browser)) {
      quick_view_.title = title.ToString();
      return;
    }
#endif
    if (auto* tab = Find(browser)) {
      tab->title = title.ToWString();
#if defined(AVEN_CORE_BRIDGE)
      if (const auto child = BorrowedBrowserOwner(browser)) {
        static_cast<CefDisplayHandler*>(child.get())
            ->OnTitleChange(browser, title);
        return;
      }
      SavePage(*tab);
#endif
      Update();
    }
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override {
#if defined(AVEN_CORE_BRIDGE)
    if (IsQuickView(browser) && frame->IsMain()) {
      UpdateQuickViewOrigin(url);
      return;
    }
#endif
    if (frame->IsMain()) {
      if (auto* tab = Find(browser)) {
        tab->url = url;
#if defined(AVEN_CORE_BRIDGE)
        tab->committed_web_document =
            frame->GetURL() == url &&
            !aven::ValidateHttpURL(url.ToString()).empty();
        tab->committed_web_frame = tab->committed_web_document
                                       ? frame->GetIdentifier().ToString()
                                       : std::string{};
        if (!tab->document_url.empty() &&
            tab->document_url != url.ToString()) {
          InvalidatePageActions(*tab);
        }
        if (const auto child = BorrowedBrowserOwner(browser)) {
          static_cast<CefDisplayHandler*>(child.get())
              ->OnAddressChange(browser, frame, url);
          return;
        }
        SavePage(*tab);
#endif
        Update();
      }
    }
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool loading,
                            bool can_go_back,
                            bool can_go_forward) override {
#if defined(AVEN_CORE_BRIDGE)
    if (const auto child = BorrowedBrowserOwner(browser)) {
      static_cast<CefLoadHandler*>(child.get())
          ->OnLoadingStateChange(browser, loading, can_go_back, can_go_forward);
      return;
    }
    if (IsQuickView(browser)) {
      if (loading)
        quick_view_.title.clear();
      UpdateQuickViewPromotion();
      return;
    }
#else
    static_cast<void>(browser);
    static_cast<void>(loading);
    static_cast<void>(can_go_back);
    static_cast<void>(can_go_forward);
#endif
    Update();
  }

#if defined(AVEN_CORE_BRIDGE)
  void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                   TransitionType) override {
    if (frame->IsMain()) {
      if (auto* tab = Find(browser)) {
        InvalidatePageActions(*tab);
        tab->document_frame = frame->GetIdentifier().ToString();
        tab->document_url = aven::ValidateHttpURL(frame->GetURL().ToString());
      }
    }
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int status) override {
    if (IsQuickView(browser) && frame->IsMain()) {
      quick_view_.loaded_url =
          status > 0 ? aven::ValidateHttpURL(frame->GetURL().ToString())
                     : std::string();
      UpdateQuickViewPromotion();
      return;
    }
    if (frame->IsMain()) {
      if (auto* tab = Find(browser);
          tab && status >= 200 && status < 600 &&
          !tab->document_frame.empty() &&
          tab->document_frame == frame->GetIdentifier().ToString() &&
          tab->document_url == frame->GetURL().ToString()) {
        tab->document_loaded = true;
      }
      UpdatePageActions();
    }
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode error,
                   const CefString& error_text,
                   const CefString& failed_url) override {
    if (IsQuickView(browser) && frame->IsMain()) {
      quick_view_.loaded_url.clear();
      UpdateQuickViewPromotion();
      return;
    }
    if (frame->IsMain()) {
      if (auto* tab = Find(browser)) {
        InvalidatePageActions(*tab);
        if (error != ERR_ABORTED)
          tab->committed_web_frame.clear();
      }
    }
    if (const auto child = BorrowedBrowserOwner(browser)) {
      static_cast<CefLoadHandler*>(child.get())
          ->OnLoadError(browser, frame, error, error_text, failed_url);
    }
  }
#endif

  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser,
                     const CefKeyEvent& event,
                     CefEventHandle os_event,
                     bool* is_keyboard_shortcut) override {
#if defined(AVEN_CORE_BRIDGE)
    if (const auto child = BorrowedBrowserOwner(browser)) {
      return static_cast<CefKeyboardHandler*>(child.get())
          ->OnPreKeyEvent(browser, event, os_event, is_keyboard_shortcut);
    }
#else
    static_cast<void>(os_event);
    static_cast<void>(is_keyboard_shortcut);
#endif
    const auto current = Current();
    if (!current || !current->IsValid() || !browser->IsSame(current) ||
        event.type != KEYEVENT_RAWKEYDOWN)
      return false;
    if ((event.windows_key_code == VK_LEFT ||
         event.windows_key_code == VK_RIGHT) &&
        (event.modifiers & (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN |
                            EVENTFLAG_SHIFT_DOWN | EVENTFLAG_COMMAND_DOWN |
                            EVENTFLAG_ALTGR_DOWN)) == EVENTFLAG_ALT_DOWN) {
      const auto* tab = Find(current);
      const HWND page = current->GetHost()->GetWindowHandle();
      const HWND focus = GetFocus();
      const bool back = event.windows_key_code == VK_LEFT;
      if ((event.modifiers & EVENTFLAG_IS_REPEAT) || !window_ ||
          GetForegroundWindow() != window_ || !IsWindowEnabled(window_) ||
          window_close_browser_ || pending_unload_browser_ || !show_page_ ||
          !tab || !tab->visible || store_.command_bar_presented() || !page ||
          GetParent(page) != window_ || !IsWindowVisible(page) ||
          !IsWindowEnabled(page) || !focus ||
          (focus != page && !IsChild(page, focus)) ||
          (can_use_page_history_ && !can_use_page_history_(window_)) ||
          !(back ? current->CanGoBack() : current->CanGoForward())) {
        return false;
      }
#if defined(AVEN_CORE_BRIDGE)
      if (close_pending_ || primary_parked_ || LibraryOpen() || recent_tabs_ ||
          !quick_view_.id.empty() || tab->close_requested ||
          tab->source_input_suspended ||
          (!can_use_page_history_ && can_restore_page_focus_ &&
           !can_restore_page_focus_(window_))) {
        return false;
      }
#endif
      Run(back ? Action::kBack : Action::kForward, 0);
      return true;
    }
#if defined(AVEN_CORE_BRIDGE)
    if (event.windows_key_code == VK_ESCAPE && find_browser_) {
      DismissFind(true);
      return true;
    }
    if (event.windows_key_code == 'G' &&
        (event.modifiers & EVENTFLAG_CONTROL_DOWN) &&
        !(event.modifiers & EVENTFLAG_ALT_DOWN)) {
      Run(Action::kFind, event.modifiers & EVENTFLAG_SHIFT_DOWN ? 2 : 1);
      return true;
    }
#endif
    if (event.windows_key_code == VK_F12) {
      Run(Action::kDevTools, store_.selected_tab_index());
      return true;
    }
#if defined(AVEN_CORE_BRIDGE)
    const auto modifiers =
        event.modifiers &
        (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN);
    const int key = event.windows_key_code;
    using aven::SidebarNavigation;
    if (key == VK_OEM_COMMA && modifiers == EVENTFLAG_CONTROL_DOWN &&
        settings_api_) {
      ShowSettings();
      return true;
    }
    if (key == VK_OEM_PLUS &&
        modifiers == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN)) {
      return OpenSplitCommand();
    }
    if (key == 'T' && archive_api_ && reopen_archive_api_ &&
        modifiers == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN) &&
        !(event.modifiers & (EVENTFLAG_COMMAND_DOWN | EVENTFLAG_ALTGR_DOWN))) {
      if (!(event.modifiers & EVENTFLAG_IS_REPEAT)) {
        CefPostTask(TID_UI, base::BindOnce(&BrowserShell::ReopenLastClosed,
                                           CefRefPtr<BrowserShell>(this)));
      }
      return true;
    }
    if (key == 'N' && regular_child_api_ &&
        modifiers == EVENTFLAG_CONTROL_DOWN &&
        !(event.modifiers & (EVENTFLAG_COMMAND_DOWN | EVENTFLAG_ALTGR_DOWN))) {
      if (!(event.modifiers & EVENTFLAG_IS_REPEAT)) {
        CefPostTask(TID_UI, base::BindOnce(&BrowserShell::OpenRegularChild,
                                           CefRefPtr<BrowserShell>(this),
                                           std::string{}));
      }
      return true;
    }
    if (key == 'N' && private_window_api_ &&
        modifiers == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN)) {
      OpenPrivateWindow();
      return true;
    }
    if (modifiers == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN)) {
      if (key == 'N' && glance_api_) {
        OpenGlance();
        return true;
      }
      std::optional<SidebarNavigation> shortcut;
      switch (key) {
        case VK_DOWN:
          shortcut = SidebarNavigation::kNextTab;
          break;
        case VK_UP:
          shortcut = SidebarNavigation::kPreviousTab;
          break;
        case VK_RIGHT:
          shortcut = SidebarNavigation::kNextSpace;
          break;
        case VK_LEFT:
          shortcut = SidebarNavigation::kPreviousSpace;
          break;
      }
      if (shortcut) {
        Run(Action::kNavigateSidebar,
            aven::SidebarNavigationArgument(*shortcut));
        return true;
      }
    }
    if (key >= '1' && key <= '9' &&
        (modifiers == EVENTFLAG_CONTROL_DOWN ||
         modifiers == EVENTFLAG_ALT_DOWN)) {
      const auto shortcut = modifiers == EVENTFLAG_ALT_DOWN
                                ? SidebarNavigation::kNumberedSpace
                            : key == '9' ? SidebarNavigation::kLastTab
                                         : SidebarNavigation::kNumberedTab;
      Run(Action::kNavigateSidebar,
          aven::SidebarNavigationArgument(
              shortcut,
              shortcut == SidebarNavigation::kLastTab ? 0 : key - '0'));
      return true;
    }
#endif
    if ((event.modifiers & (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN |
                            EVENTFLAG_SHIFT_DOWN)) != EVENTFLAG_CONTROL_DOWN)
      return false;
    switch (event.windows_key_code) {
      case 'L':
        Run(Action::kLocation, store_.selected_tab_index());
        return true;
      case 'T':
        Run(Action::kNewTab, store_.selected_tab_index());
        return true;
      case 'W':
        Run(Action::kClose, store_.selected_tab_index());
        return true;
      case 'R':
        Run(Action::kReload, store_.selected_tab_index());
        return true;
#if defined(AVEN_CORE_BRIDGE)
      case 'F':
        Run(Action::kFind, 0);
        return true;
#endif
      case 'S':
        Run(Action::kToggleSidebar, store_.selected_tab_index());
        return true;
      default:
        return false;
    }
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
#if defined(AVEN_CORE_BRIDGE)
    if (const auto child = BorrowedBrowserOwner(browser))
      return static_cast<CefLifeSpanHandler*>(child.get())->DoClose(browser);
    if (auto* tab = Find(browser))
      tab->close_requested = true;
#endif
    if (!Find(browser)
#if defined(AVEN_CORE_BRIDGE)
        && !IsQuickView(browser)
#endif
    )
      return false;
    const HWND page = browser->GetHost()->GetWindowHandle();
    const HWND parent = page ? GetParent(page) : nullptr;
    CefPostTask(TID_UI,
                base::BindOnce(
                    [](CefRefPtr<CefBrowser> closing, HWND page, HWND parent) {
                      if (parent && closing->IsValid() &&
                          closing->GetHost()->GetWindowHandle() == page &&
                          GetParent(page) == parent) {
                        DestroyWindow(page);
                      }
                    },
                    browser, page, parent));
    return true;
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString& message,
                            bool is_reload,
                            CefRefPtr<CefJSDialogCallback> callback) override {
    const int browser_id = browser->GetIdentifier();
#if defined(AVEN_CORE_BRIDGE)
    if (const auto child = BorrowedBrowserOwner(browser)) {
      return static_cast<CefJSDialogHandler*>(child.get())
          ->OnBeforeUnloadDialog(browser, message, is_reload,
                                 std::move(callback));
    }
    if (recent_tabs_ && recent_closing_browser_ == browser_id) {
      if (pending_unload_browser_) {
        callback->Continue(false, {});
        return true;
      }
      pending_unload_browser_ = browser_id;
      recent_tabs_api_->close();
      auto* request = new UnloadRequest{CefRefPtr<BrowserShell>(this),
                                        std::move(callback), browser_id};
      ui_.confirm_unload(is_reload, request, [](void* context, bool approved) {
        std::unique_ptr<UnloadRequest> request(
            static_cast<UnloadRequest*>(context));
        auto& shell = *request->shell;
        shell.pending_unload_browser_ = 0;
        if (shell.recent_closing_browser_ != request->browser_id) {
          request->callback->Continue(false, {});
          return;
        }
        if (!approved) {
          shell.recent_closing_browser_ = 0;
          shell.recent_commit_after_close_ = false;
          shell.recent_restore_release_ =
              !(GetAsyncKeyState(VK_CONTROL) & 0x8000);
        }
        request->callback->Continue(approved, {});
        if (!approved) {
          if (shell.recent_tabs_api_->open())
            shell.ShowRecentTabs();
          else
            shell.DismissRecentTabs();
        }
      });
      return true;
    }
    if (IsQuickView(browser) && !quick_view_.close_token.empty()) {
      if (pending_unload_browser_) {
        callback->Continue(false, {});
        return true;
      }
      pending_unload_browser_ = browser_id;
      quick_view_api_->prompt(true);
      auto* request = new UnloadRequest{CefRefPtr<BrowserShell>(this),
                                        std::move(callback), browser_id};
      ui_.confirm_unload(is_reload, request, [](void* context, bool approved) {
        std::unique_ptr<UnloadRequest> request(
            static_cast<UnloadRequest*>(context));
        auto& shell = *request->shell;
        shell.pending_unload_browser_ = 0;
        auto& view = shell.quick_view_;
        if (view.browser_id != request->browser_id) {
          request->callback->Continue(false, {});
          return;
        }
        if (!approved) {
          shell.workspace_.FinishQuickViewClose(view.id, view.instance,
                                                view.close_token, false);
          view.close_token.clear();
          view.closing_window = false;
        }
        request->callback->Continue(approved, {});
        if (!approved && view.browser) {
          shell.quick_view_api_->prompt(false);
          view.browser->GetHost()->SetFocus(true);
          shell.UpdateQuickViewPromotion();
        }
      });
      return true;
    }
#else
    static_cast<void>(message);
#endif
    auto* tab = Find(browser);
    if (!tab)
      return false;
    const bool whole_window = window_close_browser_ == browser_id;
#if defined(AVEN_CORE_BRIDGE)
    const auto current = Current();
    const bool interactive = current && browser->IsSame(current) &&
                             tab->visible && OwnsRecentForeground();
    const bool owned_tab_prompt =
        bind_show_tab_in_window_ && window_ &&
        GetParent(browser->GetHost()->GetWindowHandle()) == window_ &&
        (tab->close_requested || interactive);
    if (!whole_window && !owned_tab_prompt)
      return false;
#else
    if (!whole_window)
      return false;
#endif
    if (pending_unload_browser_) {
#if defined(AVEN_CORE_BRIDGE)
      if (pending_unload_browser_ != browser_id)
        tab->close_requested = false;
#endif
      callback->Continue(false, {});
      return true;
    }
    pending_unload_browser_ = browser_id;
    auto* request = new UnloadRequest{CefRefPtr<BrowserShell>(this),
                                      std::move(callback), browser_id};
    request->browser = browser;
    request->parent = window_;
#if defined(AVEN_CORE_BRIDGE)
    if (!whole_window)
      request->document_generation = tab->document_generation;
#endif
    const auto resolved = [](void* context, bool approved) {
      std::unique_ptr<UnloadRequest> request(
          static_cast<UnloadRequest*>(context));
      auto& shell = *request->shell;
      if (shell.pending_unload_browser_ != request->browser_id) {
        request->callback->Continue(false, {});
        return;
      }
      shell.pending_unload_browser_ = 0;
      auto* target = shell.Find(request->browser);
      const bool same_owner =
          target && request->browser->IsValid() && request->parent &&
          shell.window_ == request->parent &&
          GetParent(request->browser->GetHost()->GetWindowHandle()) ==
              request->parent;
      approved = approved && same_owner;
#if defined(AVEN_CORE_BRIDGE)
      approved = approved &&
                 (!request->document_generation ||
                  *request->document_generation == target->document_generation);
      if (!approved && target)
        target->close_requested = false;
#endif
      if (!approved && shell.window_close_browser_ == request->browser_id) {
        shell.window_close_browser_ = 0;
        shell.Update();
      }
      request->callback->Continue(approved, {});
      if (!approved && same_owner) {
#if defined(AVEN_CORE_BRIDGE)
        shell.RestoreSelection();
#else
        shell.FocusPage();
#endif
      }
    };
#if defined(AVEN_CORE_BRIDGE)
    if (confirm_unload_with_page_) {
      const auto origin = CommittedUnloadPageOrigin(*tab, request->parent);
      if (!origin.empty()) {
        confirm_unload_with_page_(request->parent, is_reload, origin.c_str(),
                                  request, resolved);
        return true;
      }
    }
#endif
    ui_.confirm_unload(is_reload, request, resolved);
    return true;
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
#if defined(AVEN_CORE_BRIDGE)
    if (const auto child = BorrowedBrowserOwner(browser)) {
      static_cast<CefJSDialogHandler*>(child.get())
          ->OnResetDialogState(browser);
      return;
    }
#endif
    if (pending_unload_browser_ == browser->GetIdentifier())
      ui_.cancel_unload();
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
#if defined(AVEN_CORE_BRIDGE)
    if (archive_staged_browser_ == browser->GetIdentifier()) {
      archive_staged_browser_ = 0;
      if (archive_waiting_to_quit_) {
        CefPostTask(TID_UI, base::BindOnce(&BrowserShell::ContinueWindowClose,
                                           CefRefPtr<BrowserShell>(this)));
      }
      return;
    }
    if (IsQuickView(browser)) {
      const int id = browser->GetIdentifier();
      const auto instance = quick_view_.instance;
      CefPostTask(TID_UI,
                  base::BindOnce(&BrowserShell::FinishQuickViewClose,
                                 CefRefPtr<BrowserShell>(this), id, instance));
      return;
    }
#endif
    auto* tab = Find(browser);
    if (!tab)
      return;
#if defined(AVEN_CORE_BRIDGE)
    ++tab_lifecycle_;
    InvalidateInlineTabRename(tab->identity.tab);
    if (find_browser_ && browser->IsSame(find_browser_))
      DismissFind(false);
    const int closed_browser_id = browser->GetIdentifier();
    for (auto& entry : downloads_) {
      auto& transfer = entry.second;
      if (transfer.browser_id != closed_browser_id)
        continue;
      transfer.callback = nullptr;
      transfer.completed.reset();
      transfer.context = nullptr;
      transfer.detached = true;
    }
    UpdateDownloads(tab->identity.profile);
#endif
    const size_t index = tab - tabs_.data();
    const bool closing_window =
        window_close_browser_ == browser->GetIdentifier();
#if defined(AVEN_CORE_BRIDGE)
    const bool recent_close =
        recent_tabs_ && recent_closing_browser_ == browser->GetIdentifier();
    const auto closed_tab = tab->identity.tab;
    if (const auto child = BorrowedBrowserOwner(browser)) {
      lost_regular_tabs_.insert(closed_tab);
      store_.FinishClosingTab(index, tabs_.size());
      tabs_.erase(tabs_.begin() + index);
      static_cast<CefLifeSpanHandler*>(child.get())->OnBeforeClose(browser);
      return;
    }
    const bool committed =
        !closing_window &&
        ApplyWorkspace(WorkspaceAction::kCloseTab, closed_tab);
#endif
    store_.FinishClosingTab(index, tabs_.size());
    tabs_.erase(tabs_.begin() + index);
    if (closing_window) {
      Update();
      CefPostTask(TID_UI, base::BindOnce(&BrowserShell::ContinueWindowClose,
                                         CefRefPtr<BrowserShell>(this)));
      return;
    }
#if defined(AVEN_CORE_BRIDGE)
    if (recent_close && recent_tabs_) {
      recent_closing_browser_ = 0;
      const bool commit = std::exchange(recent_commit_after_close_, false) ||
                          !(GetAsyncKeyState(VK_CONTROL) & 0x8000);
      if (committed)
        recent_tabs_->RemoveClosedTab(closed_tab);
      RestoreSelection(false);
      if (commit && committed) {
        FinishRecentTabs();
      } else if (recent_tabs_api_->open()) {
        ShowRecentTabs();
      } else {
        DismissRecentTabs();
      }
      return;
    }
    RestoreSelection();
#else
    Update();
    FocusPage();
#endif
  }

 private:
  struct UnloadRequest {
    CefRefPtr<BrowserShell> shell;
    CefRefPtr<CefJSDialogCallback> callback;
    int browser_id;
    CefRefPtr<CefBrowser> browser = nullptr;
    HWND parent = nullptr;
    std::optional<uint64_t> document_generation;
  };

#if defined(AVEN_CORE_BRIDGE)
  struct QuickViewClick {
    int browser_id;
    std::string frame_id;
    std::chrono::steady_clock::time_point at;
    float x;
    float y;
    bool released = false;
  };

  struct QuickViewState {
    std::string id;
    std::string instance;
    std::string source_tab;
    std::string profile;
    std::string close_token;
    std::string loaded_url;
    std::string title;
    CefRefPtr<CefBrowser> browser;
    HWND window = nullptr;
    int browser_id = 0;
    bool opening = false;
    bool closing_window = false;
    bool promotion_pending = false;
  };
#endif

  struct Tab {
    CefRefPtr<CefBrowser> browser;
    CefString url;
    std::wstring title;
    bool clipped = false;
    bool visible = false;
    CefRect laid_out_bounds;
    int laid_out_leading = 0;
    int laid_out_trailing = 0;
    UINT laid_out_dpi = 0;
#if defined(AVEN_CORE_BRIDGE)
    bool source_input_suspended = false;
    uint64_t document_generation = 0;
    std::string document_frame, document_url;
    std::string committed_web_frame;
    bool document_loaded = false;
    bool committed_web_document = false;
    bool close_requested = false;
    struct Identity {
      std::string tab;
      std::string profile;
    } identity;
#endif
  };

#if defined(AVEN_CORE_BRIDGE)
  static std::wstring CommittedUnloadPageOrigin(const Tab& tab, HWND owner) {
    if (!owner || !tab.committed_web_document ||
        tab.committed_web_frame.empty() || !tab.browser ||
        !tab.browser->IsValid()) {
      return {};
    }
    const auto frame = tab.browser->GetMainFrame();
    const auto host = tab.browser->GetHost();
    const HWND page = host ? host->GetWindowHandle() : nullptr;
    if (!frame || !frame->IsValid() || !frame->IsMain() || !page ||
        !(GetWindowLongPtrW(page, GWL_STYLE) & WS_CHILD) ||
        GetParent(page) != owner ||
        frame->GetIdentifier().ToString() != tab.committed_web_frame ||
        frame->GetURL() != tab.url) {
      return {};
    }
    CefURLParts parts;
    if (!CefParseURL(tab.url, parts) || !parts.host.length ||
        parts.username.length || parts.password.length) {
      return {};
    }
    const auto scheme = CefString(&parts.scheme).ToString();
    if (scheme != "http" && scheme != "https")
      return {};
    auto origin = CefString(&parts.origin).ToWString();
    if (origin.ends_with(L'/'))
      origin.pop_back();
    return origin;
  }

  struct DevToolsFocusTicket {
    HWND owner;
    int source_browser;
    uint64_t generation;
    uint64_t document_generation;
    std::string tab, profile, frame, url;
  };

  class DevToolsClient final : public CefClient, public CefLifeSpanHandler {
   public:
    DevToolsClient(CefRefPtr<BrowserShell> shell, DevToolsFocusTicket ticket)
        : shell_(std::move(shell)), ticket_(std::move(ticket)) {}

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
      if (browser->IsPopup() &&
          browser->GetHost()->GetOpenerIdentifier() == ticket_.source_browser) {
        inspector_ = browser->GetIdentifier();
      }
    }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
      if (browser->GetIdentifier() != inspector_)
        return;
      inspector_ = 0;
      const auto hwnd = browser->GetHost()->GetWindowHandle();
      const auto window = hwnd ? GetAncestor(hwnd, GA_ROOT) : nullptr;
      if (!window || !IsWindow(window)) {
        PostRestore(window);
        return;
      }
      DWORD process = 0;
      if (window == ticket_.owner ||
          GetWindowThreadProcessId(window, &process) != GetCurrentThreadId() ||
          process != GetCurrentProcessId()) {
        return;
      }
      AddRef();
      if (!SetWindowSubclass(window, NativeRetirement, 1,
                             reinterpret_cast<DWORD_PTR>(this))) {
        Release();
      }
    }

   private:
    static LRESULT CALLBACK NativeRetirement(HWND window,
                                             UINT message,
                                             WPARAM wparam,
                                             LPARAM lparam,
                                             UINT_PTR id,
                                             DWORD_PTR data) {
      if (message != WM_NCDESTROY)
        return DefSubclassProc(window, message, wparam, lparam);

      CefRefPtr<DevToolsClient> client(reinterpret_cast<DevToolsClient*>(data));
      const bool removed = RemoveWindowSubclass(window, NativeRetirement, id);
      const auto result = DefSubclassProc(window, message, wparam, lparam);
      if (removed)
        client->PostRestore(window);
      client->Release();
      return result;
    }

    void PostRestore(HWND window) {
      CefPostTask(TID_UI, base::BindOnce(&BrowserShell::RestoreDevToolsFocus,
                                         shell_, std::move(ticket_), window));
    }

    CefRefPtr<BrowserShell> shell_;
    DevToolsFocusTicket ticket_;
    int inspector_ = 0;

    IMPLEMENT_REFCOUNTING(DevToolsClient);
  };
#endif

  CefRefPtr<CefBrowser> Current() const {
#if defined(AVEN_CORE_BRIDGE)
    if (!window_close_browser_) {
      for (const auto& tab : tabs_) {
        if (tab.identity.tab == selected_workspace_tab_ &&
            !BorrowedBrowserOwner(tab.browser))
          return tab.browser;
      }
      return nullptr;
    }
#endif
    return tabs_.empty() ? nullptr : tabs_[store_.selected_tab_index()].browser;
  }

  Tab* Find(CefRefPtr<CefBrowser> browser) {
    for (auto& tab : tabs_) {
      if (tab.browser->IsSame(browser))
        return &tab;
    }
    return nullptr;
  }

#if defined(AVEN_CORE_BRIDGE)
  CefRefPtr<aven::windows::RegularChild> BorrowedBrowserOwner(
      const CefRefPtr<CefBrowser>& browser) const {
    return regular_child_ && regular_child_->OwnsBorrowedBrowser(browser)
               ? regular_child_
               : nullptr;
  }

  bool IsQuickView(CefRefPtr<CefBrowser> browser) const {
    return browser && !quick_view_.id.empty() &&
           browser->GetIdentifier() == quick_view_.browser_id;
  }

  bool AllowQuickViewNavigation(CefRefPtr<CefBrowser> browser,
                                const std::string& address) {
    const auto context = profiles_.Find(quick_view_.profile);
    const auto url = aven::ValidateHttpURL(address);
    if (!context || !context->IsSame(browser->GetHost()->GetRequestContext()) ||
        url.empty()) {
      quick_view_api_->origin(L"Quick View cannot open this address.");
      return false;
    }
    const auto result = workspace_.CheckNavigationProfile(
        url, quick_view_.profile, quick_view_.source_tab);
    if (result == NavigationProfileDecision::kAllowed)
      return true;
    quick_view_api_->origin(result ==
                                    NavigationProfileDecision::kProfileMismatch
                                ? L"This address requires a different profile."
                                : L"Quick View cannot open this address.");
    return false;
  }

  bool MaybeOpenQuickView(CefRefPtr<CefBrowser> browser,
                          CefRefPtr<CefFrame> frame,
                          const CefString& address,
                          cef_window_open_disposition_t disposition,
                          bool user_gesture) {
    if (!quick_view_api_ || disposition != CEF_WOD_NEW_WINDOW ||
        !quick_view_click_)
      return false;
    const auto click = std::exchange(quick_view_click_, std::nullopt);
    if (!browser || !frame || !frame->IsMain() || !user_gesture ||
        !click->released || click->browser_id != browser->GetIdentifier() ||
        click->frame_id != frame->GetIdentifier().ToString() ||
        std::chrono::steady_clock::now() - click->at >
            std::chrono::milliseconds(250)) {
      return false;
    }
    const auto current = Current();
    const auto* source = Find(browser);
    const auto url = aven::ValidateHttpURL(address.ToString());
    if (!current || !current->IsSame(browser) || !source || url.empty())
      return false;
    const auto result = workspace_.ResolveLinkPresentation(
        url, source->identity.tab, source->identity.profile,
        aven::desktop::kShiftOnly | aven::desktop::kOpensNewPage);
    if (result == aven::desktop::LinkPresentationDecision::kProfileMismatch) {
      ShowWorkspaceStatus(L"This address requires a different profile.");
      return true;
    }
    if (result != aven::desktop::LinkPresentationDecision::kQuickView)
      return false;
    CefPostTask(TID_UI, base::BindOnce(&BrowserShell::OpenQuickView,
                                       CefRefPtr<BrowserShell>(this),
                                       click->browser_id, url));
    return true;
  }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    ++tab_lifecycle_;
    if (quick_view_.opening)
      quick_view_.browser_id = browser->GetIdentifier();
    if (archive_preparing_page_)
      archive_staged_browser_ = browser->GetIdentifier();
  }

  void OpenQuickView(int source_browser_id, std::string url) {
    const auto browser = Current();
    const auto* source = browser ? Find(browser) : nullptr;
    if (!window_ || !source || source_browser_id != browser->GetIdentifier() ||
        window_close_browser_ || pending_unload_browser_ ||
        store_.command_bar_presented() || !quick_view_.id.empty()) {
      return;
    }
    const auto context = profiles_.Find(source->identity.profile);
    if (!context || !context->IsSame(browser->GetHost()->GetRequestContext()))
      return;
    auto instance = NewPageInstanceID();
    if (instance.empty())
      return;
    auto id = workspace_.BeginQuickView(
        url, source->identity.tab, source->identity.profile,
        aven::desktop::kShiftOnly | aven::desktop::kOpensNewPage, instance);
    if (id.empty())
      return;
    quick_view_.id = std::move(id);
    quick_view_.instance = std::move(instance);
    quick_view_.source_tab = source->identity.tab;
    quick_view_.profile = source->identity.profile;
    const auto bounds = QuickViewSourceBounds(*source);
    DismissFind(false);
    const auto open = quick_view_rail_api_ ? quick_view_rail_api_->open
                                           : quick_view_api_->open;
    quick_view_.window = open(
        this,
        [](void* context) {
          static_cast<BrowserShell*>(context)->RequestQuickViewClose();
        },
        &bounds);
    if (!quick_view_.window) {
      ClearQuickView();
      return;
    }
    SetSourceInputEnabled(false);
    CefWindowInfo info;
    info.SetAsChild(quick_view_.window, QuickViewViewport(quick_view_.window));
    info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
    quick_view_.opening = true;
    quick_view_.browser = CefBrowserHost::CreateBrowserSync(info, this, url, {},
                                                            nullptr, context);
    quick_view_.opening = false;
    if (!quick_view_.browser) {
      ClearQuickView();
      return;
    }
    quick_view_.browser_id = quick_view_.browser->GetIdentifier();
    if (RendererAccessibilityForced()) {
      quick_view_.browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
    }
    quick_view_.browser->GetHost()->SetFocus(true);
    UpdateQuickViewPromotion();
  }

  RECT QuickViewSourceBounds(const Tab& source) const {
    const auto& frame = source.laid_out_bounds;
    return {frame.x, frame.y, frame.x + frame.width, frame.y + frame.height};
  }

  CefRect QuickViewViewport(HWND window) const {
    RECT client{};
    if (quick_view_rail_api_ &&
        quick_view_rail_api_->viewport(window, &client)) {
      return CefRect(client.left, client.top, client.right - client.left,
                     client.bottom - client.top);
    }
    GetClientRect(window, &client);
    const int header =
        MulDiv(kQuickViewHeaderDips, GetDpiForWindow(window), 96);
    return CefRect(0, header, client.right,
                   std::max(0, static_cast<int>(client.bottom) - header));
  }

  void PositionQuickView() {
    if (!quick_view_.window || !quick_view_.browser)
      return;
    const auto source = std::ranges::find_if(tabs_, [this](const auto& tab) {
      return tab.identity.tab == quick_view_.source_tab;
    });
    if (source == tabs_.end())
      return;
    const auto bounds = QuickViewSourceBounds(*source);
    quick_view_api_->position(&bounds);
    const auto page = QuickViewViewport(quick_view_.window);
    const auto child = quick_view_.browser->GetHost()->GetWindowHandle();
    if (child) {
      SetWindowPos(child, nullptr, page.x, page.y, page.width, page.height,
                   SWP_NOACTIVATE | SWP_NOZORDER);
    }
  }

  void SetSourceInputEnabled(bool enabled) {
    const bool accessibility_allowed =
        !CefCommandLine::GetGlobalCommandLine()->HasSwitch(
            "disable-renderer-accessibility");
    for (auto& tab : tabs_) {
      const auto host = tab.browser->GetHost();
      const auto child = host->GetWindowHandle();
      if (!enabled) {
        if (!child || !IsWindowVisible(child) || !IsWindowEnabled(child))
          continue;
        tab.source_input_suspended = true;
        EnableWindow(child, false);
        host->SetFocus(false);
        if (accessibility_allowed)
          host->SetAccessibilityState(STATE_DISABLED);
      } else if (std::exchange(tab.source_input_suspended, false) && child) {
        EnableWindow(child, true);
        // CEF's default state does not undo the explicit suspension.
        if (accessibility_allowed)
          host->SetAccessibilityState(STATE_ENABLED);
      }
    }
  }

  void RequestQuickViewClose() {
    if (!quick_view_.browser || !quick_view_.close_token.empty() ||
        pending_unload_browser_ || quick_view_.promotion_pending)
      return;
    quick_view_.close_token =
        workspace_.RequestQuickViewClose(quick_view_.id, quick_view_.instance);
    if (!quick_view_.close_token.empty()) {
      UpdateQuickViewPromotion();
      quick_view_.browser->GetHost()->CloseBrowser(false);
    }
  }

  bool CanPromoteQuickView() const {
    const auto& view = quick_view_;
    if (!window_ || !view.window || !view.browser || !view.browser->IsValid() ||
        !IsQuickView(view.browser) || view.loaded_url.empty() ||
        view.browser->IsLoading() || view.closing_window ||
        !view.close_token.empty() || pending_unload_browser_ ||
        window_close_browser_ || view.source_tab != selected_workspace_tab_) {
      return false;
    }
    const auto frame = view.browser->GetMainFrame();
    return frame &&
           aven::ValidateHttpURL(frame->GetURL().ToString()) ==
               view.loaded_url &&
           profiles_.ProfileFor(view.browser->GetHost()->GetRequestContext()) ==
               view.profile;
  }

  void UpdateQuickViewPromotion(const wchar_t* error = L"") {
    if (quick_view_promotion_api_) {
      quick_view_promotion_api_->update(
          CanPromoteQuickView() && !quick_view_.promotion_pending, error);
    }
  }

  void QueueQuickViewPromotion() {
    if (quick_view_.promotion_pending || !CanPromoteQuickView())
      return;
    quick_view_.promotion_pending = true;
    UpdateQuickViewPromotion();
    if (!CefPostTask(TID_UI,
                     base::BindOnce(&BrowserShell::PromoteQuickView,
                                    CefRefPtr<BrowserShell>(this),
                                    quick_view_.id, quick_view_.instance))) {
      QuickViewPromotionFailed();
    }
  }

  void QuickViewPromotionFailed() {
    const bool close_window = std::exchange(quick_view_.closing_window, false);
    quick_view_.promotion_pending = false;
    UpdateQuickViewPromotion(L"Could not maximize this preview.");
    if (close_window) {
      quick_view_.closing_window = true;
      RequestQuickViewClose();
    }
  }

  void PromoteQuickView(const std::string& id, const std::string& instance) {
    auto& view = quick_view_;
    if (view.id != id || view.instance != instance || !view.promotion_pending)
      return;
    if (!CanPromoteQuickView()) {
      QuickViewPromotionFailed();
      return;
    }
    const auto browser = view.browser;
    const auto cef_host = browser->GetHost();
    const auto child = cef_host->GetWindowHandle();
    const HWND previous = view.window;
    const HWND destination = window_;
    DWORD child_pid = 0, old_pid = 0, destination_pid = 0;
    const DWORD child_thread = GetWindowThreadProcessId(child, &child_pid);
    const DWORD old_thread = GetWindowThreadProcessId(previous, &old_pid);
    const DWORD destination_thread =
        GetWindowThreadProcessId(destination, &destination_pid);
    const auto child_dpi = GetWindowDpiAwarenessContext(child);
    if (child_pid != GetCurrentProcessId() || old_pid != child_pid ||
        destination_pid != child_pid || child_thread != GetCurrentThreadId() ||
        old_thread != child_thread || destination_thread != child_thread ||
        GetParent(child) != previous ||
        !AreDpiAwarenessContextsEqual(child_dpi,
                                      GetWindowDpiAwarenessContext(previous)) ||
        !AreDpiAwarenessContextsEqual(
            child_dpi, GetWindowDpiAwarenessContext(destination))) {
      QuickViewPromotionFailed();
      return;
    }
    const bool restore_focus = OwnsRecentForeground();
    const auto url = view.loaded_url;
    auto title = CefString(view.title).ToWString();
    auto attach = [child](HWND from, HWND to) {
      SetLastError(ERROR_SUCCESS);
      const HWND old = SetParent(child, to);
      return (old == from || (!old && GetLastError() == ERROR_SUCCESS)) &&
             GetParent(child) == to;
    };
    ShowWindow(child, SW_HIDE);
    const bool moved = attach(previous, destination);
    const auto restore_preview = [&] {
      if (view.id != id || view.instance != instance || view.browser != browser)
        return;
      if (GetParent(child) == destination)
        attach(destination, previous);
      if (GetParent(child) == previous) {
        ShowWindow(child, SW_SHOWNA);
        if (restore_focus && OwnsRecentForeground())
          cef_host->SetFocus(true);
      } else if (GetParent(child) == destination && IsWindow(child)) {
        // Keep a failed rollback interactive through the normal unload flow.
        const auto page = QuickViewViewport(previous);
        POINT origin{page.x, page.y};
        if (ClientToScreen(previous, &origin) &&
            ScreenToClient(destination, &origin)) {
          SetWindowPos(child, HWND_TOP, origin.x, origin.y, page.width,
                       page.height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }
        view.promotion_pending = false;
        quick_view_promotion_api_->update(
            false, L"Could not restore the Quick View window.");
        if (view.closing_window)
          RequestQuickViewClose();
        return;
      }
      QuickViewPromotionFailed();
    };
    const auto actual = profiles_.ProfileFor(cef_host->GetRequestContext());
    if (!moved || !actual || !CanPromoteQuickView() || view.id != id ||
        view.instance != instance || view.browser != browser ||
        view.window != previous || window_ != destination ||
        view.loaded_url != url || !IsWindow(child) ||
        cef_host->GetWindowHandle() != child || !IsWindow(previous) ||
        !IsWindow(destination) || GetParent(child) != destination) {
      restore_preview();
      return;
    }
    const auto result =
        workspace_.PromoteQuickView(id, instance, *actual, url, view.title);
    if (!result || result.id != id) {
      restore_preview();
      return;
    }
    tabs_.push_back({browser, url, std::move(title)});
    tabs_.back().identity = {result.id, *actual};
    const bool close_window = view.closing_window;
    view = {};
    quick_view_api_->close();
    SetSourceInputEnabled(true);
    RestoreSelection(false);
    if (close_window) {
      ContinueWindowClose();
      return;
    }
    if (restore_focus) {
      const auto foreground = GetForegroundWindow();
      if (!foreground || OwnsRecentForeground()) {
        SetActiveWindow(window_);
        FocusPage();
      }
    }
  }

  void FinishQuickViewClose(int id, const std::string& instance) {
    if (quick_view_.browser_id != id || quick_view_.instance != instance)
      return;
    if (!quick_view_.close_token.empty()) {
      workspace_.FinishQuickViewClose(quick_view_.id, quick_view_.instance,
                                      quick_view_.close_token, true);
    }
    const bool close_window = quick_view_.closing_window;
    ClearQuickView();
    if (close_window)
      ContinueWindowClose();
  }

  void ClearQuickView() {
    const bool acquired = quick_view_.window != nullptr;
    if (quick_view_.close_token.empty())
      workspace_.DiscardQuickView(quick_view_.id, quick_view_.instance);
    quick_view_ = {};
    if (!acquired)
      return;
    quick_view_api_->close();
    SetSourceInputEnabled(true);
    SetActiveWindow(window_);
    FocusPage();
  }

  void UpdateQuickViewOrigin(const CefString& url) {
    CefURLParts parts;
    if (!CefParseURL(url, parts) || !parts.host.length)
      return;
    const auto host = CefString(&parts.host).ToWString();
    const auto port = CefString(&parts.port).ToWString();
    const bool insecure = CefString(&parts.scheme).ToString() == "http";
    const auto origin =
        std::wstring(insecure ? L"Quick View, Not secure, " : L"Quick View, ") +
        host + (port.empty() ? L"" : L":" + port);
    quick_view_api_->origin(origin.c_str());
  }

  bool HandleRecentKey(const CefKeyboardInputEvent& event) {
    constexpr uint32_t kChord =
        CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_SHIFT_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    const auto modifiers = event.modifiers & kChord;
    const int key = event.windows_key_code;
    const bool reverse =
        (key == VK_TAB && modifiers == (CEF_EVENTFLAG_CONTROL_DOWN |
                                        CEF_EVENTFLAG_SHIFT_DOWN)) ||
        (key == VK_OEM_3 && modifiers == CEF_EVENTFLAG_CONTROL_DOWN);
    if (reverse || (key == VK_TAB && modifiers == CEF_EVENTFLAG_CONTROL_DOWN)) {
      if (!CanCycleRecentTabs())
        return false;
      CycleRecentTabs(reverse);
      return true;
    }
    if (!recent_tabs_ || pending_unload_browser_)
      return false;
    if (key == VK_ESCAPE) {
      DismissRecentTabs();
    } else if (key == VK_RETURN && !modifiers) {
      FinishRecentTabs();
    } else if (key == 'W' && modifiers == CEF_EVENTFLAG_CONTROL_DOWN) {
      if (!(event.modifiers & CEF_EVENTFLAG_IS_REPEAT))
        CloseRecentTab();
    }
    return true;
  }

  bool CanCycleRecentTabs() const {
    return OwnsRecentForeground() && !window_close_browser_ &&
           !pending_unload_browser_ && quick_view_.id.empty() &&
           !LibraryOpen() && !store_.command_bar_presented() && !find_browser_;
  }

  bool OwnsRecentForeground() const {
    const auto foreground = GetForegroundWindow();
    return window_ && foreground &&
           (foreground == window_ ||
            GetAncestor(foreground, GA_ROOTOWNER) == window_);
  }

  void ObserveRecentModifiers() {
    if (!recent_tabs_ || pending_unload_browser_)
      return;
    if (!OwnsRecentForeground()) {
      if (!recent_closing_browser_)
        DismissRecentTabs(false);
      return;
    }
    if (GetAsyncKeyState(VK_CONTROL) & 0x8000) {
      recent_restore_release_ = false;
    } else {
      if (recent_closing_browser_)
        recent_commit_after_close_ = true;
      else if (!recent_restore_release_)
        FinishRecentTabs();
    }
  }

  void RunRecentTabs(aven::RecentTabsAction action, const char* id) {
    using RecentAction = aven::RecentTabsAction;
    switch (action) {
      case RecentAction::kForward:
      case RecentAction::kBackward:
        if (CanCycleRecentTabs())
          CycleRecentTabs(action == RecentAction::kBackward);
        break;
      case RecentAction::kCancel:
        if (!recent_closing_browser_ && !pending_unload_browser_)
          DismissRecentTabs(OwnsRecentForeground());
        break;
      case RecentAction::kCommit:
        FinishRecentTabs();
        break;
      case RecentAction::kChoose:
        FinishRecentTabs(id);
        break;
      case RecentAction::kClose:
        CloseRecentTab();
        break;
    }
  }

  void CycleRecentTabs(bool reverse) {
    if (recent_closing_browser_)
      return;
    if (recent_tabs_) {
      if (!recent_tabs_->Advance(reverse)) {
        DismissRecentTabs();
        return;
      }
    } else {
      auto session = workspace_.NewRecentTabs(reverse);
      if (!session || !recent_tabs_api_->open())
        return;
      recent_tabs_.emplace(std::move(session));
      recent_restore_release_ = false;
      SetSourceInputEnabled(false);
    }
    ShowRecentTabs();
  }

  void ShowRecentTabs() {
    const auto rows = recent_tabs_->rows();
    if (rows.empty()) {
      DismissRecentTabs();
      return;
    }
    std::vector<std::pair<std::wstring, std::wstring>> strings;
    std::vector<aven::RecentTabDisplay> display;
    strings.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      const auto& label =
          strings.emplace_back(CefString(row.title).ToWString(),
                               CefString(row.space_title).ToWString());
      display.push_back({row.tab_id.c_str(), label.first.c_str(),
                         label.second.c_str(), row.highlighted});
    }
    recent_tabs_api_->update(display.data(), display.size());
  }

  void DismissRecentTabs(bool focus = true) {
    if (!recent_tabs_)
      return;
    recent_tabs_.reset();
    recent_restore_release_ = false;
    recent_commit_after_close_ = false;
    recent_tabs_api_->close();
    SetSourceInputEnabled(true);
    if (focus)
      FocusPage();
  }

  void FinishRecentTabs(std::string_view explicit_id = {}) {
    if (!recent_tabs_ || recent_closing_browser_ || pending_unload_browser_)
      return;
    const auto id = recent_tabs_->Choice(explicit_id);
    DismissRecentTabs(false);
    SelectRecentTab(id, true);
  }

  void SelectRecentTab(const std::string& id, bool allow_initialize) {
    if (regular_child_ && regular_child_->OwnsTab(id)) {
      ShowWorkspaceStatus(L"This tab is open in another window.");
      FocusPage();
      return;
    }
    const auto rows = workspace_.rows();
    const auto row = std::ranges::find_if(rows, [&](const auto& candidate) {
      return candidate.id == id && candidate.kind == WorkspaceRowKind::kTab;
    });
    if (row != rows.end() &&
        !(row->flags & WorkspaceRow::kUnsupportedNavigation) &&
        AllowNavigation(row->url, row->profile_id, id, false)) {
      const auto live_tab = std::ranges::find_if(
          tabs_, [&](const auto& tab) { return tab.identity.tab == id; });
      const auto context = profiles_.Find(row->profile_id);
      if (!context && allow_initialize && live_tab == tabs_.end()) {
        const auto current_tab = selected_workspace_tab_;
        pending_recent_selection_ = {id, row->profile_id, current_tab};
        if (profiles_.Start(row->profile_id,
                            base::BindOnce(&BrowserShell::OnProfileInitialized,
                                           CefRefPtr<BrowserShell>(this),
                                           row->profile_id))) {
          return;
        }
        pending_recent_selection_.reset();
        ShowWorkspaceStatus(L"Could not open this profile's browser storage.");
      }
      if (context &&
          (live_tab == tabs_.end() ||
           (live_tab->identity.profile == row->profile_id &&
            context->IsSame(
                live_tab->browser->GetHost()->GetRequestContext()))) &&
          ApplyWorkspace(WorkspaceAction::kSelectTab, id)) {
        RestoreSelection();
        return;
      }
    }
    FocusPage();
  }

  void CloseRecentTab() {
    if (!recent_tabs_ || recent_closing_browser_ || pending_unload_browser_)
      return;
    const auto id = recent_tabs_->Choice();
    if (id.empty() || (regular_child_ && regular_child_->OwnsTab(id)))
      return;
    const auto tab = std::ranges::find_if(
        tabs_, [&](const auto& item) { return item.identity.tab == id; });
    if (tab != tabs_.end()) {
      recent_closing_browser_ = tab->browser->GetIdentifier();
      tab->browser->GetHost()->CloseBrowser(false);
    } else if (ApplyWorkspace(WorkspaceAction::kCloseTab, id)) {
      recent_tabs_->RemoveClosedTab(id);
      RestoreSelection(false);
      ShowRecentTabs();
    }
  }
#endif

#if defined(AVEN_CORE_BRIDGE)
  bool ApplyWorkspace(WorkspaceAction action,
                      std::string_view id = {},
                      std::string_view value = {},
                      std::string_view argument = {}) {
    if (regular_child_ && regular_child_->OwnsTab(id)) {
      ShowWorkspaceStatus(L"This tab is open in another window.");
      return false;
    }
    std::string target, submitted_value, submitted_argument;
    if (space_editor_autosave_ && ChangesSpace(action, id)) {
      target = id;
      submitted_value = value;
      submitted_argument = argument;
      if (!FinishSpaceEdit())
        return false;
      id = target;
      value = submitted_value;
      argument = submitted_argument;
    }
    const auto result = workspace_.Apply(action, id, value, argument);
    if (result && action == WorkspaceAction::kSelectSpace && pending_glance_ &&
        pending_glance_->first != id)
      pending_glance_.reset();
    if (result && (action == WorkspaceAction::kSelectSpace ||
                   action == WorkspaceAction::kSelectTab))
      CancelDirectArchiveRestore();
    if (!result) {
      const auto error = CefString(result.error).ToWString();
      ShowWorkspaceStatus(error.c_str());
    } else {
      ShowWorkspaceStatus(L"");
    }
    return static_cast<bool>(result);
  }

  bool ChangesSpace(WorkspaceAction action, std::string_view id) const {
    if (action == WorkspaceAction::kAddSpace)
      return true;
    if (action != WorkspaceAction::kSelectSpace &&
        action != WorkspaceAction::kSelectTab) {
      return false;
    }
    const auto rows = workspace_.rows();
    const auto active = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    if (action == WorkspaceAction::kSelectSpace)
      return active == rows.end() || active->id != id;
    const auto tab = std::ranges::find_if(rows, [id](const auto& row) {
      return row.kind == WorkspaceRowKind::kTab && row.id == id;
    });
    return tab != rows.end() &&
           (active == rows.end() || tab->container_id != active->id);
  }

  bool FinishSpaceEdit() {
    return !space_editor_autosave_ || space_editor_->finish(window_);
  }

  void SavePage(const Tab& tab) {
    if (window_close_browser_ || tab.identity.tab.empty())
      return;
    const auto url = aven::ValidateHttpURL(tab.url.ToString());
    if (url.empty())
      return;
    const auto result =
        workspace_.Apply(WorkspaceAction::kUpdateTab, tab.identity.tab, url,
                         CefString(tab.title).ToString());
    if (!result)
      ShowWorkspaceStatus(CefString(result.error).ToWString().c_str());
  }

  bool IsActiveSplitPane(std::string_view id) const {
    return active_split_ && std::ranges::find(active_split_->pane_ids, id) !=
                                active_split_->pane_ids.end();
  }

  void ConfirmPaneFocus(CefRefPtr<CefBrowser> browser) {
    if (!window_ || window_close_browser_ || !show_page_ ||
        store_.command_bar_presented() || !quick_view_.id.empty() ||
        recent_tabs_)
      return;
    const auto* tab = Find(browser);
    if (!tab || tab->identity.tab == selected_workspace_tab_ ||
        !IsActiveSplitPane(tab->identity.tab))
      return;
    const HWND pane = browser->GetHost()->GetWindowHandle();
    const HWND focus = GetFocus();
    if (pane && focus && (pane == focus || IsChild(pane, focus)) &&
        ApplyWorkspace(WorkspaceAction::kSelectTab, tab->identity.tab)) {
      RestoreSelection(false);
    }
  }

  void RestoreSelection(bool focus = true) {
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    selected_workspace_tab_.clear();
    active_split_.reset();
    if (space != rows.end()) {
      const auto selected = std::ranges::find_if(rows, [&](const auto& row) {
        return row.kind == WorkspaceRowKind::kTab && row.selected() &&
               row.container_id == space->id;
      });
      if (selected != rows.end()) {
        selected_workspace_tab_ = selected->id;
        const auto groups = workspace_.split_groups();
        const auto split = std::ranges::find(
            groups, selected->id, &aven::desktop::SplitGroup::selected_tab_id);
        if (split != groups.end())
          active_split_ = *split;
        EnsurePage(*selected);
        if (active_split_) {
          for (const auto& id : active_split_->pane_ids) {
            if (id == selected->id)
              continue;
            const auto pane = std::ranges::find_if(rows, [&](const auto& row) {
              return row.kind == WorkspaceRowKind::kTab && row.id == id &&
                     row.container_id == space->id;
            });
            if (pane != rows.end())
              EnsurePage(*pane);
          }
        }
      }
    }
    if (find_browser_ && (!Current() || !find_browser_->IsSame(Current())))
      DismissFind(false);
    Update();
    if (focus)
      FocusPage();
  }

  void EnsurePage(const WorkspaceRow& row) {
    if ((regular_child_ && regular_child_->OwnsTab(row.id)) ||
        lost_regular_tabs_.contains(row.id) ||
        (row.flags & WorkspaceRow::kUnsupportedNavigation) ||
        std::ranges::any_of(
            tabs_, [&](const auto& tab) { return tab.identity.tab == row.id; }))
      return;
    const auto url = aven::ValidateHttpURL(row.url);
    if (url.empty() || !AllowNavigation(url, row.profile_id, row.id,
                                        row.id == selected_workspace_tab_))
      return;
    auto context = profiles_.Find(row.profile_id);
    if (context) {
      LoadPage(url, {row.id, row.profile_id}, std::move(context));
    } else if (!profiles_.Start(
                   row.profile_id,
                   base::BindOnce(&BrowserShell::OnProfileInitialized,
                                  CefRefPtr<BrowserShell>(this),
                                  row.profile_id))) {
      ShowWorkspaceStatus(L"Could not open this profile's browser storage.");
    }
  }

  void OnProfileInitialized(const std::string& profile_id,
                            CefRefPtr<CefRequestContext> context) {
    if (!window_)
      return;
    std::optional<std::pair<std::string, std::string>> ready_glance;
    if (pending_glance_ && pending_glance_->second == profile_id)
      ready_glance = std::exchange(pending_glance_, std::nullopt);
    if (!profiles_.Finish(profile_id, std::move(context))) {
      if (pending_recent_selection_ &&
          pending_recent_selection_->profile == profile_id) {
        pending_recent_selection_.reset();
        FocusPage();
      }
      if (pending_archive_ && pending_archive_->profile == profile_id) {
        const auto pending = std::exchange(pending_archive_, std::nullopt);
        if (ArchiveRestoreCurrent(*pending)) {
          ReportArchiveRestore(
              *pending, L"Could not open this profile's browser storage.");
        } else if (!pending->library) {
          CancelDirectArchiveRestore();
        } else if (library_rail_api_) {
          ShowArchive();
        }
        return;
      }
      ShowWorkspaceStatus(L"Could not open this profile's browser storage.");
      return;
    }
    if (ready_glance) {
      const auto rows = workspace_.rows();
      if (std::ranges::any_of(rows, [&](const auto& row) {
            return row.kind == WorkspaceRowKind::kSpace && row.selected() &&
                   row.id == ready_glance->first &&
                   row.profile_id == profile_id;
          })) {
        OpenGlance(/*deferred=*/true);
      }
    }
    if (pending_archive_ && pending_archive_->profile == profile_id) {
      const auto pending = std::exchange(pending_archive_, std::nullopt);
      if (ArchiveRestoreCurrent(*pending)) {
        RestoreArchive(std::move(*pending));
      } else if (pending->library) {
        ShowArchive(L"Select the archived tab again.");
      } else {
        CancelDirectArchiveRestore();
      }
      return;
    }
    if (pending_recent_selection_ &&
        pending_recent_selection_->profile == profile_id) {
      const auto selection =
          std::exchange(pending_recent_selection_, std::nullopt);
      if (CanCycleRecentTabs() && !recent_tabs_ &&
          selection->original_tab == selected_workspace_tab_) {
        SelectRecentTab(selection->tab, false);
        return;
      }
    }
    if (!window_close_browser_ && !recent_tabs_ && quick_view_.id.empty() &&
        !LibraryOpen()) {
      RestoreSelection(!store_.command_bar_presented());
    }
  }

  void ShowWorkspaceStatus(const wchar_t* message) {
    if (workspace_status_ == message)
      return;
    workspace_status_ = message;
    if (window_)
      ui_.workspace_status(workspace_status_.c_str());
  }

  std::optional<aven::desktop::CefPageActionFacts> PageFacts(
      CefRefPtr<CefBrowser> browser, const Tab* tab) {
    if (!tab || !browser || !tab->visible || !tab->document_loaded ||
        window_close_browser_ || pending_unload_browser_ || LibraryOpen() ||
        private_window_ || glance_ || recent_tabs_ || find_browser_ ||
        !quick_view_.id.empty() || store_.command_bar_presented() ||
        tab->document_url.empty()) {
      return std::nullopt;
    }
    const auto frame = browser->GetMainFrame();
    if (!frame || frame->GetIdentifier().ToString() != tab->document_frame)
      return std::nullopt;
    return aven::desktop::ReadCefPageActionFacts(browser, tab->document_url);
  }

  void InvalidatePageActions(Tab& tab) {
    InvalidateInlineTabRename(tab.identity.tab);
    ++tab.document_generation;
    tab.document_frame.clear();
    tab.document_url.clear();
    tab.document_loaded = false;
    if (tab.browser->GetIdentifier() == page_actions_browser_)
      DismissPageActions(false);
    UpdatePageActions();
  }

  bool CanOpenPageDevTools(CefRefPtr<CefBrowser> browser,
                           const Tab& tab) const {
    const auto expected = profiles_.Find(tab.identity.profile);
    const auto actual = browser->GetHost()->GetRequestContext();
    if (!expected || !actual || !expected->IsSame(actual))
      return false;
    const auto availability = actual->GetPreference("devtools.availability");
    // Chromium still enforces URL-specific and other detailed policies.
    return !availability || (availability->GetType() == VTYPE_INT &&
                             availability->GetInt() != 2);
  }

  void UpdatePageActions() {
    if (!page_actions_api_ || !window_)
      return;
    const auto browser = Current();
    const auto* tab = browser ? Find(browser) : nullptr;
    const auto facts = PageFacts(browser, tab);
    if (page_actions_api_->is_open() &&
        (!facts || page_actions_browser_ != browser->GetIdentifier() ||
         page_actions_generation_ != tab->document_generation)) {
      DismissPageActions(false);
    }
    if (!facts) {
      page_actions_api_->update(nullptr);
      return;
    }
    CefURLParts parts;
    int32_t percent = 0, insecure = 0;
    using Text = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
    const Text status(aven_core_page_action_presentation(
                          tab->document_url.c_str(), facts->security,
                          facts->zoom_factor, &percent, &insecure),
                      &aven_core_dispose_string);
    if (!status || !CefParseURL(tab->document_url, parts)) {
      page_actions_api_->update(nullptr);
      return;
    }
    auto origin = CefString(&parts.host).ToWString();
    if (parts.port.length)
      origin += L":" + CefString(&parts.port).ToWString();
    const auto security = CefString(status.get()).ToWString();
    const aven::PageActionDisplay display{
        origin.c_str(), security.c_str(), percent, insecure != 0,
        facts->can_zoom_out, facts->can_zoom_in};
    page_actions_api_->update(&display);
    if (set_page_action_devtools_)
      set_page_action_devtools_(CanOpenPageDevTools(browser, *tab));
  }

  void DismissPageActions(bool restore_focus) {
    if (!page_actions_api_)
      return;
    const bool was_open = page_actions_api_->is_open();
    const auto current = Current();
    const bool same = current && current->GetIdentifier() == page_actions_browser_;
    page_actions_browser_ = 0;
    page_actions_generation_ = 0;
    if (was_open)
      page_actions_api_->close();
    if (was_open && restore_focus && same && GetForegroundWindow() == window_)
      FocusPage();
  }

  void OpenPageDevTools(HWND owner,
                        CefRefPtr<CefBrowser> browser,
                        uint64_t generation,
                        const std::string& frame,
                        const std::string& url,
                        const std::string& profile) {
    const auto current = Current();
    const auto* tab = current ? Find(current) : nullptr;
    if (!owner || owner != window_ ||
        GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) != owner || !tab ||
        !current->IsSame(browser) || tab->document_generation != generation ||
        tab->document_frame != frame || tab->document_url != url ||
        tab->identity.profile != profile || !PageFacts(current, tab) ||
        !CanOpenPageDevTools(current, *tab)) {
      return;
    }
    Run(Action::kDevTools, 0);
  }

  void ShowDevTools(CefRefPtr<CefBrowser> browser) {
    const auto host = browser->GetHost();
    if (host->HasDevTools()) {
      host->ShowDevTools({}, this, {}, {});
      return;
    }
    const auto generation = ++devtools_generation_;
    const auto* tab = Find(browser);
    if (!can_restore_page_focus_ || GetForegroundWindow() != window_ ||
        !PageFacts(browser, tab) || !CanOpenPageDevTools(browser, *tab)) {
      host->ShowDevTools({}, this, {}, {});
      return;
    }
    DevToolsFocusTicket ticket{window_,
                               browser->GetIdentifier(),
                               generation,
                               tab->document_generation,
                               tab->identity.tab,
                               tab->identity.profile,
                               tab->document_frame,
                               tab->document_url};
    host->ShowDevTools({}, new DevToolsClient(this, std::move(ticket)), {}, {});
  }

  void RestoreDevToolsFocus(const DevToolsFocusTicket& ticket, HWND inspector) {
    if (!ticket.owner || ticket.owner != window_ ||
        GetForegroundWindow() != ticket.owner ||
        ticket.generation != devtools_generation_ ||
        (inspector && IsWindow(inspector)) || !IsWindowEnabled(ticket.owner) ||
        close_pending_) {
      return;
    }
    const auto browser = Current();
    const auto* tab = browser ? Find(browser) : nullptr;
    if (!tab || browser->GetIdentifier() != ticket.source_browser ||
        tab->identity.tab != ticket.tab ||
        tab->identity.profile != ticket.profile ||
        tab->document_generation != ticket.document_generation ||
        tab->document_frame != ticket.frame ||
        tab->document_url != ticket.url || tab->close_requested ||
        tab->source_input_suspended || !PageFacts(browser, tab) ||
        !CanOpenPageDevTools(browser, *tab)) {
      return;
    }
    const auto host = browser->GetHost();
    const auto page = host->GetWindowHandle();
    if (!host->HasDevTools() && page && GetParent(page) == ticket.owner &&
        IsWindowVisible(page) && IsWindowEnabled(page) &&
        can_restore_page_focus_(ticket.owner) &&
        GetForegroundWindow() == ticket.owner) {
      host->SetFocus(true);
    }
  }

  void RunPageAction(aven::PageAction action) {
    if (action == aven::PageAction::kDismiss) {
      DismissPageActions(true);
      return;
    }
    const auto browser = Current();
    const auto* tab = browser ? Find(browser) : nullptr;
    const auto facts = PageFacts(browser, tab);
    const auto foreground = GetForegroundWindow();
    if (!facts || !foreground || GetAncestor(foreground, GA_ROOTOWNER) != window_) {
      DismissPageActions(false);
      return;
    }
    if (action == aven::PageAction::kOpen) {
      UpdatePageActions();
      page_actions_browser_ = browser->GetIdentifier();
      page_actions_generation_ = tab->document_generation;
      if (!page_actions_api_->open() || !page_actions_api_->is_open())
        DismissPageActions(false);
      return;
    }
    if (!page_actions_api_->is_open() ||
        page_actions_browser_ != browser->GetIdentifier() ||
        page_actions_generation_ != tab->document_generation) {
      DismissPageActions(false);
      return;
    }
    if (action == aven::PageAction::kDevTools) {
      if (!set_page_action_devtools_ || !CanOpenPageDevTools(browser, *tab))
        return;
      auto task = base::BindOnce(
          &BrowserShell::OpenPageDevTools, CefRefPtr<BrowserShell>(this),
          window_, browser, tab->document_generation, tab->document_frame,
          tab->document_url, tab->identity.profile);
      DismissPageActions(true);
      CefPostTask(TID_UI, std::move(task));
      return;
    }
    const auto command = action == aven::PageAction::kZoomOut ? CEF_ZOOM_COMMAND_OUT
                         : action == aven::PageAction::kZoomIn ? CEF_ZOOM_COMMAND_IN
                                                             : CEF_ZOOM_COMMAND_RESET;
    const auto host = browser->GetHost();
    if (host->CanZoom(command))
      host->Zoom(command);
    UpdatePageActions();
  }

  bool CanOpenRegularChild() const {
    return regular_child_api_ && window_ && initialized_ && !close_pending_ &&
           !window_close_browser_ && !pending_unload_browser_ &&
           !private_window_ && !glance_ && !pending_glance_ &&
           !pending_archive_ && !LibraryOpen() && quick_view_.id.empty() &&
           !recent_tabs_ && !store_.command_bar_presented();
  }

  Tab* TabForNewWindow(std::string_view id) {
    if (!CanOpenRegularChild() || id.empty() || active_split_ ||
        id != selected_workspace_tab_) {
      return nullptr;
    }
    const auto browser = Current();
    if (!browser || !browser->IsValid() || browser->IsLoading() ||
        browser->GetHost()->IsReadyToBeClosed() ||
        GetParent(browser->GetHost()->GetWindowHandle()) != window_) {
      return nullptr;
    }
    auto* tab = Find(browser);
    const auto frame = browser->GetMainFrame();
    if (!tab || !show_page_ || !tab->visible || tab->close_requested ||
        !tab->document_loaded || !frame ||
        tab->document_frame != frame->GetIdentifier().ToString() ||
        tab->document_url != frame->GetURL().ToString()) {
      return nullptr;
    }
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    const auto row = std::ranges::find_if(rows, [&](const auto& item) {
      return item.kind == WorkspaceRowKind::kTab && item.id == id;
    });
    const auto context = profiles_.Find(tab->identity.profile);
    const auto actual = browser->GetHost()->GetRequestContext();
    if (space == rows.end() || row == rows.end() ||
        row->container_id != space->id ||
        row->profile_id != space->profile_id ||
        row->profile_id != tab->identity.profile ||
        (row->flags & WorkspaceRow::kUnsupportedNavigation) || !context ||
        !actual || !context->IsSame(actual) ||
        !AllowNavigation(tab->document_url, row->profile_id, id, false)) {
      return nullptr;
    }
    return tab;
  }

  void OpenRegularChild(const std::string& tab_id) {
    DismissPageActions(false);
    if (!CanOpenRegularChild())
      return;
    const HWND foreground = GetForegroundWindow();
    if (!foreground || GetAncestor(foreground, GA_ROOTOWNER) != window_)
      return;
    if (regular_child_) {
      if (tab_id.empty())
        regular_child_->Activate();
      return;
    }
    CefRefPtr<CefBrowser> candidate;
    if (!tab_id.empty()) {
      if (const auto* tab = TabForNewWindow(tab_id))
        candidate = tab->browser;
      if (!candidate) {
        ShowWorkspaceStatus(L"This tab cannot open in a new window right now.");
        return;
      }
    }
    auto session = workspace_.NewRegularWindow();
    if (!session) {
      ShowWorkspaceStatus(L"Could not open a new window.");
      return;
    }
    const auto opening =
        CefRefPtr<aven::windows::RegularChild>(new aven::windows::RegularChild(
            *regular_child_api_, regular_child_island_, can_use_page_history_,
            std::move(session), profiles_,
            workspace_.GetBrowserPreference(BrowserPreference::kShowFullURL)
                .value_or(false),
            base::BindRepeating(&BrowserShell::UpdateRegularWorkspace,
                                base::Unretained(this)),
            base::BindOnce(&BrowserShell::RegularChildClosed,
                           CefRefPtr<BrowserShell>(this))));
    regular_child_ = opening;
    regular_child_move_failed_ = false;
    if (!opening->Open(window_, !candidate)) {
      regular_child_ = nullptr;
      ShowWorkspaceStatus(L"Could not open a new window for this profile.");
      return;
    }
    DismissFind(false);
    regular_child_api_->main_status(L"");
    if (candidate) {
      auto* tab = TabForNewWindow(tab_id);
      if (tab) {
        tab->visible = false;
        tab->clipped = false;
      }
      const bool attached =
          tab && candidate->IsSame(tab->browser) &&
          opening->AttachExisting(window_, candidate, tab_id,
                                  tab->identity.profile, tab->document_url,
                                  CefString(tab->title).ToString());
      Update();
      Layout();
      if (!attached) {
        regular_child_move_failed_ = true;
        opening->CloseEmpty();
      }
      ShowWorkspaceStatus(attached
                              ? L"This tab is open in another window."
                              : L"Could not show this tab in a new window.");
    } else {
      ShowWorkspaceStatus(L"");
    }
  }

  void RegularChildClosed() {
    regular_child_ = nullptr;
    if (!window_)
      return;
    regular_child_api_->main_status(L"");
    RestoreSelection(false);
    if (lost_regular_tabs_.contains(selected_workspace_tab_)) {
      ShowWorkspaceStatus(
          L"The other window’s page closed unexpectedly. Select the tab to "
          L"reload it.");
    } else if (!regular_child_move_failed_) {
      ShowWorkspaceStatus(L"");
    }
    if (GetForegroundWindow() == window_)
      FocusPage();
  }

  void UpdateRegularWorkspace() {
    RestoreSelection(false);
    Layout();
  }

  void OpenGlance(bool deferred = false) {
    DismissPageActions(false);
    if (!glance_api_ || !window_ || !initialized_ || close_pending_ ||
        window_close_browser_ || pending_unload_browser_ || private_window_ ||
        !quick_view_.id.empty() || recent_tabs_ || LibraryOpen() ||
        store_.command_bar_presented())
      return;
    if (regular_child_) {
      regular_child_api_->main_status(
          L"Close the other window before opening Glance.");
      return;
    }
    const HWND foreground = GetForegroundWindow();
    if (foreground != window_ &&
        (deferred || !foreground ||
         GetAncestor(foreground, GA_ROOTOWNER) != window_))
      return;
    if (glance_) {
      glance_->Activate();
      return;
    }
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    if (space == rows.end())
      return;
    const auto profile = std::ranges::find_if(rows, [&](const auto& row) {
      return row.kind == WorkspaceRowKind::kProfile &&
             row.id == space->profile_id;
    });
    if (profile == rows.end()) {
      ShowWorkspaceStatus(L"This profile is unavailable.");
      return;
    }
    if (!profiles_.Find(profile->id)) {
      pending_glance_.emplace(space->id, profile->id);
      if (!profiles_.Start(
              profile->id,
              base::BindOnce(&BrowserShell::OnProfileInitialized,
                             CefRefPtr<BrowserShell>(this), profile->id))) {
        pending_glance_.reset();
        ShowWorkspaceStatus(L"Could not open this profile's browser storage.");
      }
      return;
    }
    auto session =
        workspace_.NewGlance(nullptr, profile->id, NewPageInstanceID());
    if (!session) {
      ShowWorkspaceStatus(L"Could not start Glance.");
      return;
    }
    auto opening = CefRefPtr<aven::windows::GlanceBrowser>(
        new aven::windows::GlanceBrowser(
            *glance_api_, std::move(*session), profiles_,
            base::BindOnce(&BrowserShell::GlanceClosed,
                           CefRefPtr<BrowserShell>(this))));
    glance_ = opening;
    if (!opening->Open(window_,
                       CefString(profile->title).ToWString().c_str())) {
      opening->FailedCreation();
      glance_ = nullptr;
      ShowWorkspaceStatus(L"Could not start Glance.");
      return;
    }
    DismissFind(false);
  }

  void GlanceClosed(bool return_focus) {
    glance_ = nullptr;
    if (return_focus && window_ && GetForegroundWindow() == window_)
      FocusPage();
  }

  void OpenPrivateWindow() {
    DismissPageActions(false);
    if (!private_window_api_ || !window_ || !initialized_ || close_pending_ ||
        window_close_browser_ || pending_unload_browser_ ||
        !quick_view_.id.empty() || recent_tabs_ || LibraryOpen() ||
        store_.command_bar_presented()) {
      return;
    }
    if (regular_child_) {
      regular_child_api_->main_status(
          L"Close the other window before opening Private Browsing.");
      return;
    }
    const auto foreground = GetForegroundWindow();
    if ((!foreground || GetAncestor(foreground, GA_ROOTOWNER) != window_) &&
        (!private_window_ || foreground != private_window_->key().window)) {
      return;
    }
    if (private_window_) {
      private_window_->Activate();
      return;
    }
    const auto flags = CefCommandLine::GetGlobalCommandLine();
    if (flags->HasSwitch("single-process") ||
        flags->HasSwitch("remote-debugging-port") ||
        flags->HasSwitch("remote-debugging-pipe") ||
        flags->HasSwitch("auto-open-devtools-for-tabs") ||
        flags->HasSwitch("ignore-certificate-errors") ||
        flags->HasSwitch("enable-media-stream") ||
        flags->HasSwitch("use-fake-ui-for-media-stream")) {
      ShowWorkspaceStatus(
          L"Private browsing is unavailable with the current browser flags.");
      return;
    }
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    if (space == rows.end() || space->profile_id != default_profile_id_) {
      ShowWorkspaceStatus(
          L"Private browsing is available from the default profile only.");
      return;
    }
    auto session = workspace_.NewPrivateWindow();
    if (!session || session.parent_profile_id() != default_profile_id_) {
      ShowWorkspaceStatus(L"Could not start a private browsing session.");
      return;
    }
    private_window_ = new aven::windows::PrivateBrowserWindow(
        *private_window_api_, std::move(session),
        base::BindOnce(&BrowserShell::VerifyPrivateContext,
                       CefRefPtr<BrowserShell>(this)),
        base::BindOnce(&BrowserShell::PrivateWindowClosed,
                       CefRefPtr<BrowserShell>(this)));
    const auto starting = private_window_;
    if (!starting->Start(window_)) {
      private_window_ = nullptr;
      ShowWorkspaceStatus(L"Could not start a private browsing session.");
      return;
    }
    ShowWorkspaceStatus(L"");
    DismissFind(false);
  }

  bool VerifyPrivateContext(CefRefPtr<CefRequestContext> context) const {
    if (!profiles_.Find(default_profile_id_))
      return false;
    for (const auto& row : workspace_.rows()) {
      if (row.kind != WorkspaceRowKind::kProfile)
        continue;
      const auto regular = profiles_.Find(row.id);
      if (regular &&
          (context->IsSame(regular) || context->IsSharingWith(regular) ||
           regular->IsSharingWith(context))) {
        return false;
      }
    }
    return true;
  }

  void PrivateWindowClosed(bool return_focus, const wchar_t* error) {
    private_window_ = nullptr;
    if (!window_)
      return;
    if (std::exchange(primary_parked_, false) &&
        !private_window_api_->restore_primary(window_, return_focus)) {
      ShowWindow(window_, SW_SHOWNA);
    }
    if (return_focus && GetForegroundWindow() == window_) {
      if (Current())
        FocusPage();
      else
        RestoreSelection();
    }
    if (*error)
      ShowWorkspaceStatus(error);
  }

  void RunArchive(aven::ArchiveAction action, const wchar_t* text) {
    if (!archive_api_ || !window_ || !initialized_)
      return;
    switch (action) {
      case aven::ArchiveAction::kOpen: {
        if (window_close_browser_ || pending_unload_browser_ || LibraryOpen() ||
            !quick_view_.id.empty() || recent_tabs_ ||
            store_.command_bar_presented()) {
          return;
        }
        if (library_rail_api_) {
          if (!OwnsRecentForeground())
            return;
          auto source = CaptureLibrarySource();
          if (!source)
            return;
          library_source_ = std::move(source);
          archive_presentation_ = ++download_library_serial_;
        }
        pending_recent_selection_.reset();
        CancelDirectArchiveRestore();
        archive_query_.clear();
        archive_open_ = true;
        SetSourceInputEnabled(false);
        if (!archive_api_->open()) {
          LeaveArchive();
          library_source_.reset();
          SetSourceInputEnabled(true);
          return;
        }
        DismissFind(false);
        ShowArchive();
        break;
      }
      case aven::ArchiveAction::kClose:
        if (archive_open_ && !window_close_browser_)
          CloseLibrary(true);
        break;
      case aven::ArchiveAction::kSearch:
        if (archive_open_ && (!library_rail_api_ || LibrarySourceCurrent())) {
          auto query = CefString(text).ToString();
          if (query == archive_query_)
            return;
          archive_query_ = std::move(query);
          ShowArchive(pending_archive_ ? L"Opening the original profile…"
                                       : L"");
        }
        break;
      case aven::ArchiveAction::kRestore:
        if (archive_open_ && !window_close_browser_ &&
            !pending_unload_browser_ && !pending_archive_ &&
            !archive_staged_browser_) {
          RestoreArchive({CefString(text).ToString(),
                          {},
                          selected_workspace_tab_,
                          {},
                          true,
                          archive_presentation_});
        }
        break;
    }
  }

  void LeaveArchive() {
    pending_archive_.reset();
    archive_open_ = false;
    archive_query_.clear();
    archive_presentation_ = 0;
    archive_refresh_pending_ = false;
  }

  struct LibrarySource {
    HWND owner, renderer;
    int browser;
    uint64_t document;
    std::string tab, profile;
  };

  struct DownloadLibraryState {
    struct Row {
      aven::windows::DownloadHistoryRow download;
      uint64_t token;
    };

    uint64_t presentation;
    std::string search;
    std::optional<aven::windows::DownloadHistoryQuery> request;
    std::optional<aven::windows::DownloadHistoryCursor> next;
    std::vector<Row> rows;
    std::optional<uint64_t> reveal;
  };

  bool LibraryOpen() const {
    return archive_open_ || download_library_.has_value();
  }

  bool CanOpenDownloadLibrary() const {
    return download_library_ready_ && initialized_ && OwnsRecentForeground() &&
           !primary_parked_ && !window_close_browser_ &&
           !pending_unload_browser_ && !LibraryOpen() && !recent_tabs_ &&
           !pending_archive_ && quick_view_.id.empty() &&
           !store_.command_bar_presented() &&
           (!page_actions_api_ || !page_actions_api_->is_open()) &&
           !download_profile_.empty();
  }

  std::optional<LibrarySource> CaptureLibrarySource() {
    const auto current = Current();
    const auto* tab = current ? Find(current) : nullptr;
    const auto renderer =
        current ? current->GetHost()->GetWindowHandle() : nullptr;
    if (current && (!tab || !renderer || GetParent(renderer) != window_))
      return std::nullopt;
    return LibrarySource{window_,
                         renderer,
                         current ? current->GetIdentifier() : 0,
                         tab ? tab->document_generation : 0,
                         selected_workspace_tab_,
                         download_profile_};
  }

  bool SameLibrarySource(const LibrarySource& source) {
    if (!window_ || source.owner != window_ ||
        source.profile != download_profile_ ||
        source.tab != selected_workspace_tab_) {
      return false;
    }
    const auto current = Current();
    if (!source.browser)
      return !current;
    const auto* tab = current ? Find(current) : nullptr;
    return tab && current->GetIdentifier() == source.browser &&
           tab->document_generation == source.document &&
           current->GetHost()->GetWindowHandle() == source.renderer &&
           GetParent(source.renderer) == window_;
  }

  bool LibrarySourceCurrent() {
    return library_source_ && SameLibrarySource(*library_source_);
  }

  void SelectLibrarySection(aven::LibrarySection section) {
    if (!library_rail_api_ || !LibraryOpen() || !LibrarySourceCurrent() ||
        GetForegroundWindow() != window_ || primary_parked_ || close_pending_ ||
        window_close_browser_ || pending_unload_browser_ ||
        archive_preparing_page_ || archive_staged_browser_ ||
        archive_waiting_to_quit_) {
      return;
    }
    auto query = std::wstring();
    switch (section) {
      case aven::LibrarySection::kDownloads:
        if (!archive_open_ || !download_library_ready_ ||
            library_source_->profile.empty()) {
          return;
        }
        LeaveArchive();
        download_library_ = DownloadLibraryState{++download_library_serial_,
                                                 library_download_search_};
        query = CefString(library_download_search_).ToWString();
        break;
      case aven::LibrarySection::kArchive:
        if (!download_library_)
          return;
        library_download_search_ = std::move(download_library_->search);
        LeaveDownloads();
        archive_open_ = true;
        archive_presentation_ = ++download_library_serial_;
        break;
      default:
        return;
    }
    library_rail_api_->select(section, query.c_str());
    if (!LibrarySourceCurrent() || GetForegroundWindow() != window_) {
      CloseLibrary(false);
    } else if (download_library_) {
      RequestDownloadHistory();
    } else {
      ShowArchive();
    }
  }

  bool CanRevealDownload() {
    return (update_download_library_grouped_ ||
            update_download_library_reveal_) &&
           download_library_ && window_ && GetForegroundWindow() == window_ &&
           !primary_parked_ && !window_close_browser_ &&
           !pending_unload_browser_ && !download_library_->request &&
           LibrarySourceCurrent();
  }

  bool RevealDownload(const wchar_t* value) {
    if (!CanRevealDownload() || download_library_->reveal || !value ||
        std::wstring_view(value).size() > 20) {
      return false;
    }
    const auto text = CefString(value).ToString();
    uint64_t token = 0;
    const auto end = text.data() + text.size();
    const auto parsed = std::from_chars(text.data(), end, token);
    if (parsed.ec != std::errc() || parsed.ptr != end || !token)
      return false;
    auto& library = *download_library_;
    using Row = DownloadLibraryState::Row;
    const auto row = std::ranges::find(library.rows, token, &Row::token);
    if (row == library.rows.end() ||
        !download_repository_->ReadReveal({token, library_source_->profile,
                                           row->download.guid,
                                           row->download.name})) {
      return false;
    }
    library.reveal = token;
    ShowDownloadLibrary(L"Checking download…");
    return true;
  }

  bool RunDownloadLibrary(aven::DownloadLibraryAction action,
                          const wchar_t* value) {
    switch (action) {
      case aven::DownloadLibraryAction::kPrepare: {
        prepared_download_source_.reset();
        if (!CanOpenDownloadLibrary())
          return false;
        prepared_download_source_ = CaptureLibrarySource();
        return prepared_download_source_.has_value();
      }
      case aven::DownloadLibraryAction::kOpen: {
        auto source = std::exchange(prepared_download_source_, std::nullopt);
        if (!source || !CanOpenDownloadLibrary() || !SameLibrarySource(*source))
          return false;
        library_source_ = std::move(source);
        download_library_ = DownloadLibraryState{++download_library_serial_};
        SetSourceInputEnabled(false);
        if (!download_library_api_->open()) {
          download_library_.reset();
          library_source_.reset();
          SetSourceInputEnabled(true);
          return false;
        }
        DismissFind(false);
        RequestDownloadHistory();
        return true;
      }
      case aven::DownloadLibraryAction::kClose:
        if (download_library_)
          CloseLibrary(true);
        return true;
      case aven::DownloadLibraryAction::kReveal:
        return RevealDownload(value);
      case aven::DownloadLibraryAction::kSearch:
      case aven::DownloadLibraryAction::kMore:
        if (!download_library_ || !OwnsRecentForeground() ||
            !LibrarySourceCurrent()) {
          return false;
        }
        if (action == aven::DownloadLibraryAction::kSearch) {
          const auto search = CefString(value).ToString();
          if (search != download_library_->search) {
            download_library_->search = search;
            download_library_->rows.clear();
            download_library_->next.reset();
            RequestDownloadHistory();
          }
        } else if (!download_library_->request && download_library_->next) {
          RequestDownloadHistory();
        }
        return true;
    }
    return false;
  }

  void RequestDownloadHistory() {
    auto& library = *download_library_;
    download_repository_->CancelHistory();
    download_repository_->CancelReveal();
    library.request.reset();
    library.reveal.reset();
    if (library.search.size() > 512) {
      ShowDownloadLibrary(L"Search Downloads is too long.");
      return;
    }
    aven::windows::DownloadHistoryQuery query{
        library.presentation, ++download_library_serial_,
        library_source_->profile, library.search, library.next};
    if (download_repository_->ReadHistory(query)) {
      library.request = std::move(query);
      ShowDownloadLibrary(L"Loading downloads…");
    } else {
      ShowDownloadLibrary(L"Could not read downloads.");
    }
  }

  void UpdateLibrary() {
    if (library_source_ && !LibrarySourceCurrent()) {
      CloseLibrary(false);
    }
    if (library_source_ && GetForegroundWindow() && !OwnsRecentForeground()) {
      if (download_library_) {
        CloseLibrary(false);
      } else if (pending_archive_ && pending_archive_->library) {
        pending_archive_.reset();
        archive_refresh_pending_ = true;
      }
    }
    if (archive_refresh_pending_ && GetForegroundWindow() == window_)
      ShowArchive();
    if (!window_ || !download_library_api_ || !download_repository_)
      return;
    if (!download_library_ready_ && download_repository_->HistoryAvailable()) {
      download_library_ready_ = true;
      download_library_api_->available(true);
    }
    if (!download_library_)
      return;
    if (!OwnsRecentForeground())
      return;
    UpdateDownloadReveal();
    if (!download_library_)
      return;
    auto page = download_repository_->TakeHistory();
    auto& library = *download_library_;
    if (!page || library.request != page->query)
      return;
    library.request.reset();
    if (page->status != AVEN_DOWNLOAD_REPOSITORY_OK) {
      ShowDownloadLibrary(L"Could not read downloads.");
      return;
    }
    library.next = std::move(page->next);
    for (auto& row : page->rows)
      library.rows.push_back({std::move(row), 0});
    for (auto& row : library.rows)
      row.token = ++download_library_serial_;
    ShowDownloadLibrary(
        library.rows.empty()
            ? (library.search.empty() ? L"No Downloads Yet" : L"No Matches")
            : L"");
  }

  void UpdateDownloadReveal() {
    constexpr wchar_t kRevealFailed[] =
        L"Could not show this download in File Explorer. Try again.";
    auto result = download_repository_->TakeReveal();
    if (!result || download_library_->reveal != result->token)
      return;
    if (!CanRevealDownload()) {
      CloseLibrary(false);
      return;
    }
    auto& library = *download_library_;
    using Row = DownloadLibraryState::Row;
    const auto row =
        std::ranges::find(library.rows, result->token, &Row::token);
    if (row == library.rows.end()) {
      library.reveal.reset();
      ShowDownloadLibrary(L"");
      return;
    }
    if (!result->item) {
      library.reveal.reset();
      if (result->unavailable)
        library.rows.erase(row);
      ShowDownloadLibrary(result->unavailable ? L"This download is unavailable."
                                              : kRevealFailed);
      return;
    }

    // The result keeps the original file and its checked ancestors open.
    const auto shown =
        SHOpenFolderAndSelectItems(result->item.get(), 0, nullptr, 0);
    if (download_library_ && download_library_->reveal == result->token &&
        CanRevealDownload()) {
      download_library_->reveal.reset();
      ShowDownloadLibrary(shown == S_OK ? L"" : kRevealFailed);
    }
  }

  void ShowDownloadLibrary(const wchar_t* status) {
    const auto& library = *download_library_;
    struct Row {
      std::wstring name, host, date;
    };
    std::vector<Row> text;
    std::vector<aven::CompletedDownloadDisplay> display;
    std::vector<uint64_t> reveal_tokens;
    std::vector<double> started;
    text.reserve(library.rows.size());
    display.reserve(library.rows.size());
    reveal_tokens.reserve(library.rows.size());
    if (update_download_library_grouped_)
      started.reserve(library.rows.size());
    for (const auto& row : library.rows) {
      const auto& labels =
          text.emplace_back(Row{CefString(row.download.name).ToWString(),
                                CefString(row.download.host).ToWString(),
                                FormatArchiveDate(row.download.started)});
      display.push_back(
          {labels.name.c_str(), labels.host.c_str(), labels.date.c_str()});
      reveal_tokens.push_back(library.request ? 0 : row.token);
      if (update_download_library_grouped_)
        started.push_back(row.download.started);
    }
    const bool more = library.next && !library.request;
    if (update_download_library_grouped_) {
      update_download_library_grouped_(display.data(), reveal_tokens.data(),
                                       started.data(), display.size(), status,
                                       more);
    } else if (update_download_library_reveal_) {
      update_download_library_reveal_(display.data(), reveal_tokens.data(),
                                      display.size(), status, more);
    } else {
      download_library_api_->update(display.data(), display.size(), status,
                                    more);
    }
  }

  void LeaveDownloads() {
    download_library_.reset();
    download_repository_->CancelHistory();
    download_repository_->CancelReveal();
  }

  void CloseLibrary(bool restore_focus) {
    const bool downloads = download_library_.has_value();
    if (!downloads && !archive_open_)
      return;
    const auto source = std::exchange(library_source_, std::nullopt);
    const bool restore = restore_focus && source &&
                         GetForegroundWindow() == window_ &&
                         SameLibrarySource(*source);
    if (downloads)
      LeaveDownloads();
    else
      LeaveArchive();
    library_download_search_.clear();
    SetSourceInputEnabled(true);
    if (library_rail_api_)
      library_rail_api_->close(restore && !source->browser);
    else if (downloads)
      download_library_api_->close(restore && !source->browser);
    else
      archive_api_->close();
    if ((restore && source->browser) ||
        (!source && restore_focus && OwnsRecentForeground())) {
      FocusPage();
    }
  }

  void ShowArchive(const wchar_t* message = L"") {
    if (!archive_open_)
      return;
    if (library_rail_api_) {
      if (!LibrarySourceCurrent())
        return;
      if (!OwnsRecentForeground()) {
        archive_refresh_pending_ = true;
        return;
      }
    }
    archive_refresh_pending_ = false;
    const auto rows = workspace_.archive_rows(archive_query_);
    struct Text {
      std::wstring id, title, origin, date;
    };
    std::vector<Text> text;
    std::vector<aven::ArchiveRowDisplay> display;
    text.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      const auto& name = text.emplace_back(Text{
          CefString(row.id).ToWString(), CefString(row.title).ToWString(),
          CefString(row.host).ToWString(), FormatArchiveDate(row.closed_at)});
      display.push_back({name.id.c_str(), name.title.c_str(),
                         name.origin.c_str(), name.date.c_str(),
                         row.restorable});
    }
    archive_api_->update(display.data(), display.size(), message,
                         pending_archive_.has_value());
  }

  std::string SelectedArchiveSourceSpace() const {
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    return space == rows.end() ? std::string() : space->id;
  }

  bool CanReopenArchive() const {
    return reopen_archive_api_ && window_ && initialized_ && !close_pending_ &&
           !window_close_browser_ && !pending_unload_browser_ &&
           !archive_waiting_to_quit_ && !LibraryOpen() && !recent_tabs_ &&
           quick_view_.id.empty() && !private_window_ && !glance_ &&
           !primary_parked_ && !store_.command_bar_presented() &&
           GetForegroundWindow() == window_ &&
           reopen_archive_api_->can_reopen();
  }

  void ReopenLastClosed() {
    if (!CanReopenArchive() || pending_archive_ || archive_staged_browser_)
      return;
    CancelDirectArchiveRestore();
    const auto rows = workspace_.archive_rows();
    if (rows.empty())
      return;
    RestoreArchive({rows.front().id,
                    {},
                    selected_workspace_tab_,
                    SelectedArchiveSourceSpace(),
                    false});
  }

  bool ArchiveRestoreCurrent(const PendingArchive& request) {
    if (!window_ || close_pending_ || pending_unload_browser_ ||
        window_close_browser_ || archive_waiting_to_quit_ ||
        request.source != selected_workspace_tab_)
      return false;
    if (request.library) {
      return archive_open_ && request.presentation == archive_presentation_ &&
             (!library_rail_api_ ||
              (LibrarySourceCurrent() && GetForegroundWindow() == window_));
    }
    return CanReopenArchive() && request.space == SelectedArchiveSourceSpace();
  }

  void ReportArchiveRestore(const PendingArchive& request,
                            const wchar_t* message) {
    if (request.library) {
      ShowArchive(message);
    } else if (ArchiveRestoreCurrent(request)) {
      reopen_archive_api_->status(message);
    }
  }

  void CancelDirectArchiveRestore() {
    if (pending_archive_ && !pending_archive_->library)
      pending_archive_.reset();
    if (reopen_archive_api_)
      reopen_archive_api_->status(L"");
  }

  void RestoreArchive(PendingArchive request) {
    if (!ArchiveRestoreCurrent(request))
      return;
    const auto plan = workspace_.PrepareArchiveRestore(request.id);
    const auto url = plan ? aven::ValidateHttpURL(plan.url) : std::string();
    if (!plan || url.empty() ||
        (!request.profile.empty() && plan.profile_id != request.profile)) {
      ReportArchiveRestore(request,
                           L"Could not open this archived tab in its profile.");
      return;
    }
    const auto context = profiles_.Find(plan.profile_id);
    if (!context) {
      request.profile = plan.profile_id;
      pending_archive_ = request;
      ReportArchiveRestore(request, L"Opening the original profile…");
      if (!profiles_.Start(
              plan.profile_id,
              base::BindOnce(&BrowserShell::OnProfileInitialized,
                             CefRefPtr<BrowserShell>(this), plan.profile_id))) {
        pending_archive_.reset();
        ReportArchiveRestore(request,
                             L"Could not open this profile's browser storage.");
      }
      return;
    }
    CefWindowInfo info;
    info.SetAsChild(window_, bounds_);
    info.style &= ~WS_VISIBLE;
    info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
    archive_preparing_page_ = true;
    auto browser = CefBrowserHost::CreateBrowserSync(info, this, "about:blank",
                                                     {}, nullptr, context);
    archive_preparing_page_ = false;
    const auto frame = browser ? browser->GetMainFrame() : nullptr;
    const auto created_context =
        browser ? browser->GetHost()->GetRequestContext() : nullptr;
    const auto actual = profiles_.ProfileFor(created_context);
    if (!frame || !created_context || !context->IsSame(created_context) ||
        !actual || *actual != plan.profile_id ||
        archive_staged_browser_ != browser->GetIdentifier() ||
        archive_waiting_to_quit_ || !ArchiveRestoreCurrent(request)) {
      if (browser)
        browser->GetHost()->CloseBrowser(true);
      ReportArchiveRestore(request,
                           L"Could not open the archived tab's browser page.");
      return;
    }
    const auto confirmed = workspace_.PrepareArchiveRestore(request.id);
    const auto result =
        confirmed && confirmed.url == plan.url &&
                confirmed.profile_id == *actual &&
                ArchiveRestoreCurrent(request)
            ? workspace_.RestoreArchivedTab(request.id, *actual)
            : aven::desktop::WorkspaceResult{
                  {}, {}, aven::desktop::WorkspaceStatus::kInvalid};
    if (!result) {
      browser->GetHost()->CloseBrowser(true);
      ReportArchiveRestore(
          request,
          L"Could not restore the archived tab. It is still in the Archive.");
      return;
    }
    archive_staged_browser_ = 0;
    if (RendererAccessibilityForced()) {
      browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
    }
    tabs_.push_back({browser, url, {}});
    tabs_.back().identity = {result.id, *actual};
    RestoreSelection(false);
    frame->LoadURL(url);
    if (request.library) {
      CloseLibrary(false);
    } else {
      CancelDirectArchiveRestore();
    }
    if (OwnsRecentForeground())
      FocusPage();
  }

  bool AllowNavigation(const std::string& url,
                       const std::string& profile_id,
                       std::string_view tab_id = {},
                       bool show_status = true) {
    switch (workspace_.CheckNavigationProfile(url, profile_id, tab_id)) {
      case NavigationProfileDecision::kAllowed:
        if (show_status)
          ShowWorkspaceStatus(L"");
        return true;
      case NavigationProfileDecision::kProfileMismatch:
        if (show_status)
          ShowWorkspaceStatus(L"This address requires a different profile.");
        break;
      case NavigationProfileDecision::kInvalid:
        if (show_status)
          ShowWorkspaceStatus(L"Aven cannot open this address.");
        break;
    }
    return false;
  }

  bool AddWorkspaceTab(const std::string& url) {
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    return space != rows.end() && AllowNavigation(url, space->profile_id) &&
           ApplyWorkspace(WorkspaceAction::kAddTab, {}, url);
  }

  void OpenPopupTab(const Tab::Identity& source, const std::string& url) {
    if (!window_ || window_close_browser_ ||
        selected_workspace_tab_ != source.tab ||
        (regular_child_ && regular_child_->OwnsTab(source.tab)))
      return;
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    if (space != rows.end() && space->profile_id == source.profile)
      Add(url);
  }

  aven::SettingsValues ReadSettings() const {
    const auto rows = workspace_.rows();
    const auto sidebar = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSidebar;
    });
    return {
        sidebar != rows.end() && (sidebar->flags & WorkspaceRow::kRight),
        workspace_.GetBrowserPreference(BrowserPreference::kShowFullURL)
            .value_or(false),
        workspace_.GetBrowserPreference(BrowserPreference::kQuickViewShiftClick)
            .value_or(true)};
  }

  void ShowSettings() {
    DismissPageActions(false);
    if (!settings_api_ || !window_ || !initialized_ || window_close_browser_ ||
        pending_unload_browser_ || !quick_view_.id.empty() || recent_tabs_ ||
        LibraryOpen() || store_.command_bar_presented()) {
      return;
    }
    if (settings_api_->open(
            ReadSettings(), this,
            [](void* context, aven::Setting setting, bool value) {
              return static_cast<BrowserShell*>(context)->ApplySetting(setting,
                                                                       value);
            },
            [](void* context) {
              static_cast<BrowserShell*>(context)->FocusPage();
            })) {
      DismissFind(false);
    }
  }

  bool ApplySetting(aven::Setting setting, bool value) {
    if (!window_ || window_close_browser_ || pending_unload_browser_)
      return false;
    aven::desktop::WorkspaceResult result;
    switch (setting) {
      case aven::Setting::kSidebarRight:
        result = workspace_.Apply(WorkspaceAction::kSetSidebarPosition, {},
                                  value ? "right" : "left");
        break;
      case aven::Setting::kShowFullURL:
        result = workspace_.SetBrowserPreference(
            BrowserPreference::kShowFullURL, value);
        break;
      case aven::Setting::kQuickViewShiftClick:
        result = workspace_.SetBrowserPreference(
            BrowserPreference::kQuickViewShiftClick, value);
        break;
    }
    if (!result)
      return false;
    settings_api_->update(ReadSettings());
    if (regular_child_ && setting == aven::Setting::kShowFullURL)
      regular_child_->SetShowFullURL(value);
    Update();
    return true;
  }

  bool CanEditWebsiteProfiles() const {
    return window_ && initialized_ && !window_close_browser_ &&
           !pending_unload_browser_;
  }

  void ReadWebsiteProfiles(void* sink, aven::WebsiteProfileSnapshot visit) {
    if (!CanEditWebsiteProfiles() || !visit)
      return;
    const auto rows = workspace_.rows();
    const auto rules = workspace_.website_profiles();
    std::vector<std::wstring> names;
    std::vector<aven::WebsiteProfileOption> profiles;
    names.reserve(rows.size());
    profiles.reserve(rows.size());
    const char* active = nullptr;
    for (const auto& row : rows) {
      if (row.kind == WorkspaceRowKind::kProfile) {
        names.push_back(CefString(row.title).ToWString());
        profiles.push_back({row.id.c_str(), names.back().c_str()});
      } else if (row.kind == WorkspaceRowKind::kSpace && row.selected()) {
        active = row.profile_id.c_str();
      }
    }
    std::vector<std::wstring> hosts;
    std::vector<aven::WebsiteProfileRuleDisplay> display;
    hosts.reserve(rules.size());
    display.reserve(rules.size());
    for (const auto& rule : rules) {
      hosts.push_back(CefString(rule.host).ToWString());
      display.push_back({hosts.back().c_str(), rule.profile_id.c_str()});
    }
    visit(sink, profiles.data(), profiles.size(), display.data(),
          display.size(), active);
  }

  bool SetWebsiteProfile(const wchar_t* host,
                         const char* profile,
                         void* sink,
                         void (*error)(void*, const wchar_t*)) {
    if (!CanEditWebsiteProfiles() || !host)
      return false;
    const auto result = workspace_.SetWebsiteProfile(
        CefString(host).ToString(),
        profile ? std::optional<std::string_view>(profile) : std::nullopt);
    if (!result && error && !result.error.empty()) {
      const auto message = CefString(result.error).ToWString();
      error(sink, message.c_str());
    }
    return static_cast<bool>(result);
  }

  void UpdateWorkspace() {
    const auto rows = workspace_.rows();
    const auto groups = workspace_.split_groups();
    const auto active_group = std::ranges::find_if(
        groups,
        [](const auto& group) { return !group.selected_tab_id.empty(); });
    struct Text {
      std::wstring title, icon;
    };
    std::vector<Text> text;
    std::vector<aven::SidebarRowDisplay> display;
    struct PaneRows {
      std::vector<std::wstring> titles;
      std::vector<aven::SplitPaneDisplay> rows;
    };
    std::vector<PaneRows> split_panes;
    text.reserve(rows.size());
    display.reserve(rows.size());
    split_panes.reserve(groups.size());
    for (const auto& row : rows) {
      if (regular_child_ && regular_child_->OwnsTab(row.id))
        continue;
      using aven::SidebarRowKind;
      SidebarRowKind kind;
      switch (row.kind) {
        case WorkspaceRowKind::kSidebar:
          kind = SidebarRowKind::kSidebar;
          break;
        case WorkspaceRowKind::kProfile:
          kind = SidebarRowKind::kProfile;
          break;
        case WorkspaceRowKind::kSpace:
          kind = SidebarRowKind::kSpace;
          break;
        case WorkspaceRowKind::kEssential:
          kind = SidebarRowKind::kEssential;
          break;
        case WorkspaceRowKind::kPin:
          kind = SidebarRowKind::kPin;
          break;
        case WorkspaceRowKind::kFolder:
          kind = SidebarRowKind::kFolder;
          break;
        case WorkspaceRowKind::kFolderTab:
          kind = SidebarRowKind::kFolderTab;
          break;
        case WorkspaceRowKind::kDivider:
          kind = SidebarRowKind::kDivider;
          break;
        case WorkspaceRowKind::kNewTab:
          kind = SidebarRowKind::kNewTab;
          break;
        case WorkspaceRowKind::kRegular:
          kind = SidebarRowKind::kRegular;
          break;
        default:
          continue;
      }
      const auto& converted = text.emplace_back(Text{
          CefString(row.title).ToWString(), CefString(row.icon).ToWString()});
      auto& item = display.emplace_back(aven::SidebarRowDisplay{
          kind, row.id.c_str(), converted.title.c_str(), converted.icon.c_str(),
          row.selected() || (row.flags & WorkspaceRow::kVisible),
          !!(row.flags & (WorkspaceRow::kCollapsed | WorkspaceRow::kRight)),
          !!(row.flags & WorkspaceRow::kPinned), row.profile_id.c_str()});
      const auto group = std::ranges::find(
          groups, row.id, &aven::desktop::SplitGroup::anchor_id);
      if (kind == SidebarRowKind::kRegular && group != groups.end()) {
        auto& panes = split_panes.emplace_back();
        panes.titles.reserve(group->pane_ids.size());
        panes.rows.reserve(group->pane_ids.size());
        for (const auto& id : group->pane_ids) {
          const auto tab = std::ranges::find_if(rows, [&](const auto& row) {
            return row.kind == WorkspaceRowKind::kTab && row.id == id;
          });
          if (tab == rows.end())
            continue;
          const auto& title =
              panes.titles.emplace_back(CefString(tab->title).ToWString());
          panes.rows.push_back(
              {id.c_str(), title.c_str(), id == group->selected_tab_id});
        }
        item.kind = SidebarRowKind::kSplit;
        item.split_id = group->id.c_str();
        item.split_panes = panes.rows.data();
        item.split_pane_count = panes.rows.size();
      } else if ((kind == SidebarRowKind::kRegular ||
                  kind == SidebarRowKind::kPin ||
                  kind == SidebarRowKind::kFolderTab ||
                  kind == SidebarRowKind::kEssential) &&
                 !selected_workspace_tab_.empty() &&
                 (active_group == groups.end() ||
                  active_group->pane_ids.size() < 4)) {
        const auto tab = std::ranges::find_if(rows, [&](const auto& candidate) {
          return candidate.kind == WorkspaceRowKind::kTab &&
                 candidate.id == row.id;
        });
        item.can_add_to_split =
            tab != rows.end() &&
            !(tab->flags & WorkspaceRow::kUnsupportedNavigation);
      }
    }
    ui_.workspace(display.data(), display.size());
    const auto selected = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    UpdatePinnedReturns(rows, groups,
                        selected == rows.end() ? nullptr : &*selected);
    const auto profile = selected == rows.end() ? "" : selected->profile_id;
    if (download_profile_ != profile) {
      download_profile_ = profile;
      UpdateDownloads(profile);
    }
    if (selected == rows.end())
      return;
    const auto style = workspace_.GetSpaceStyle(selected->id);
    if (!style)
      return;
    const auto name = CefString(style->name).ToWString();
    const auto symbol = CefString(style->symbol).ToWString();
    const auto tint = CefString(style->tint).ToWString();
    const auto gradient =
        style->gradient.value_or(aven::desktop::SpaceGradientStyle{});
    ui_.space_style(
        {selected->id.c_str(), name.c_str(), symbol.c_str(), tint.c_str(),
         static_cast<aven::SpaceAppearance>(style->appearance),
         style->opacity.value_or(-1), style->effective_opacity, gradient.count,
         gradient.hue, gradient.spread, gradient.saturation,
         gradient.second_hue, gradient.third_hue, style->grain.value_or(-1),
         style->effective_grain});
  }

  struct PinnedReturnTarget {
    HWND renderer;
    int browser;
    uint64_t document;
    std::string frame, space, selected_tab, tab, profile, placement, url,
        destination;
    WorkspaceRowKind kind;

    bool operator==(const PinnedReturnTarget&) const = default;
  };

  std::optional<PinnedReturnTarget> CapturePinnedReturn(
      const WorkspaceRow& sidebar,
      const WorkspaceRow& space,
      const std::vector<WorkspaceRow>& rows,
      const std::vector<aven::desktop::SplitGroup>& groups) {
    if ((sidebar.kind != WorkspaceRowKind::kPin &&
         sidebar.kind != WorkspaceRowKind::kFolderTab) ||
        sidebar.id == opening_identity_.tab ||
        (regular_child_ && regular_child_->OwnsTab(sidebar.id)) ||
        std::ranges::any_of(groups, [&](const auto& group) {
          return std::ranges::find(group.pane_ids, sidebar.id) !=
                 group.pane_ids.end();
        })) {
      return std::nullopt;
    }
    const auto saved = std::ranges::find_if(rows, [&](const auto& row) {
      return row.kind == WorkspaceRowKind::kTab && row.id == sidebar.id &&
             row.container_id == space.id &&
             row.profile_id == sidebar.profile_id;
    });
    const auto live = std::ranges::find_if(
        tabs_, [&](const auto& tab) { return tab.identity.tab == sidebar.id; });
    if (saved == rows.end() || saved->url != sidebar.url ||
        !(saved->flags & WorkspaceRow::kPinned) || live == tabs_.end() ||
        live->identity.profile != saved->profile_id || live->close_requested ||
        (saved->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) ||
        live->source_input_suspended || !live->committed_web_document) {
      return std::nullopt;
    }
    const auto& browser = live->browser;
    if (!browser || !browser->IsValid() || browser->IsLoading() ||
        BorrowedBrowserOwner(browser)) {
      return std::nullopt;
    }
    const auto host = browser->GetHost();
    const auto frame = browser->GetMainFrame();
    const HWND renderer = host->GetWindowHandle();
    // The CEF close-window predicate can be true after a refused navigation.
    // Aven's actual close request and DoClose mark the owned tab directly.
    if (!frame || !frame->IsValid() || !renderer ||
        GetParent(renderer) != window_ || saved->url != live->url.ToString() ||
        saved->url != frame->GetURL().ToString() ||
        profiles_.ProfileFor(host->GetRequestContext()) != saved->profile_id) {
      return std::nullopt;
    }
    auto destination = aven::ValidateHttpURL(
        workspace_.PinnedReturnURL(pinned_return_url_, space.id, saved->id));
    if (destination.empty() || destination == saved->url ||
        !AllowNavigation(destination, saved->profile_id, saved->id, false)) {
      return std::nullopt;
    }
    return PinnedReturnTarget{renderer,
                              browser->GetIdentifier(),
                              live->document_generation,
                              frame->GetIdentifier().ToString(),
                              space.id,
                              selected_workspace_tab_,
                              saved->id,
                              saved->profile_id,
                              sidebar.container_id,
                              saved->url,
                              std::move(destination),
                              sidebar.kind};
  }

  void UpdatePinnedReturns(const std::vector<WorkspaceRow>& rows,
                           const std::vector<aven::desktop::SplitGroup>& groups,
                           const WorkspaceRow* space) {
    if (!window_ || !update_pinned_return_ || !pinned_return_url_)
      return;
    decltype(pinned_returns_) next;
    if (space) {
      for (const auto& row : rows) {
        if (auto target = CapturePinnedReturn(row, *space, rows, groups)) {
          auto previous = pinned_returns_.find(row.id);
          const auto token = previous != pinned_returns_.end() &&
                                     previous->second.first == *target
                                 ? previous->second.second
                                 : ++pinned_return_token_;
          next.emplace(row.id, std::pair(std::move(*target), token));
        }
      }
    }
    if (next == pinned_returns_)
      return;
    pinned_returns_ = std::move(next);
    std::vector<aven::PinnedReturnDisplay> display;
    display.reserve(pinned_returns_.size());
    for (const auto& [id, target] : pinned_returns_)
      display.push_back({id.c_str(), target.second});
    update_pinned_return_(
        window_, display.data(), display.size(), this,
        [](void* context, const char* tab, uint64_t token) {
          if (tab) {
            static_cast<BrowserShell*>(context)->ReturnToPinnedURL(tab, token);
          }
        });
  }

  void ReturnToPinnedURL(const std::string& id, uint64_t token) {
    const auto record = pinned_returns_.find(id);
    if (record == pinned_returns_.end() || record->second.second != token ||
        !initialized_ || !window_ || GetForegroundWindow() != window_ ||
        !IsWindowEnabled(window_) || close_pending_ || window_close_browser_ ||
        pending_unload_browser_ || primary_parked_ || !show_page_ ||
        LibraryOpen() || pending_archive_ || recent_tabs_ ||
        !quick_view_.id.empty() || store_.command_bar_presented() ||
        page_actions_browser_) {
      return;
    }
    auto expected = record->second.first;
    const auto capture = [&]() -> std::optional<PinnedReturnTarget> {
      const auto rows = workspace_.rows();
      const auto space = std::ranges::find_if(rows, [&](const auto& row) {
        return row.kind == WorkspaceRowKind::kSpace && row.selected() &&
               row.id == expected.space;
      });
      const auto sidebar = std::ranges::find_if(rows, [&](const auto& row) {
        return row.id == id && row.kind == expected.kind;
      });
      return space != rows.end() && sidebar != rows.end()
                 ? CapturePinnedReturn(*sidebar, *space, rows,
                                       workspace_.split_groups())
                 : std::nullopt;
    };
    if (capture() != expected)
      return;
    if (selected_workspace_tab_ != id) {
      if (!ApplyWorkspace(WorkspaceAction::kSelectTab, id))
        return;
      RestoreSelection();
      expected.selected_tab = id;
    } else {
      FocusPage();
    }
    const auto browser = Current();
    if (GetForegroundWindow() == window_ && browser &&
        browser->GetIdentifier() == expected.browser && capture() == expected) {
      // OnAddressChange saves the URL after Chromium's own unload and commit.
      browser->GetMainFrame()->LoadURL(expected.destination);
    }
  }

  struct InlineTabRenameTarget {
    HWND owner;
    std::string space, selected_tab, id, profile, container, url;
    WorkspaceRowKind kind;
    bool pinned;
    int browser = 0;
    HWND renderer = nullptr;
    uint64_t document = 0;
    std::string frame;

    bool operator==(const InlineTabRenameTarget&) const = default;
  };

  void InvalidateInlineTabRename(std::string_view tab) {
    if (inline_tab_rename_ && (inline_tab_rename_->id == tab ||
                               inline_tab_rename_->selected_tab == tab)) {
      inline_tab_rename_.reset();
    }
  }

  std::optional<InlineTabRenameTarget> CaptureInlineTabRename(
      std::string_view id,
      std::optional<std::string_view> displayed_title) {
    if (!initialized_ || !window_ || GetForegroundWindow() != window_ ||
        !IsWindowEnabled(window_) || close_pending_ || window_close_browser_ ||
        pending_unload_browser_ || primary_parked_ || LibraryOpen() ||
        pending_archive_ || recent_tabs_ || !quick_view_.id.empty() ||
        store_.command_bar_presented() || page_actions_browser_ || id.empty() ||
        id == opening_identity_.tab ||
        (regular_child_ && regular_child_->OwnsTab(id))) {
      return std::nullopt;
    }
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected();
    });
    const auto sidebar = std::ranges::find_if(rows, [&](const auto& row) {
      return row.id == id && (row.kind == WorkspaceRowKind::kRegular ||
                              row.kind == WorkspaceRowKind::kPin ||
                              row.kind == WorkspaceRowKind::kFolderTab);
    });
    const auto saved = std::ranges::find_if(rows, [&](const auto& row) {
      return row.id == id && row.kind == WorkspaceRowKind::kTab;
    });
    if (space == rows.end() || sidebar == rows.end() || saved == rows.end() ||
        saved->container_id != space->id || saved->profile_id.empty() ||
        saved->profile_id != sidebar->profile_id ||
        saved->url != sidebar->url ||
        (displayed_title && sidebar->title != *displayed_title)) {
      return std::nullopt;
    }
    const auto groups = workspace_.split_groups();
    if (std::ranges::any_of(groups, [&](const auto& group) {
          return std::ranges::find(group.pane_ids, id) != group.pane_ids.end();
        })) {
      return std::nullopt;
    }
    InlineTabRenameTarget target{window_,
                                 space->id,
                                 selected_workspace_tab_,
                                 saved->id,
                                 saved->profile_id,
                                 sidebar->container_id,
                                 saved->url,
                                 sidebar->kind,
                                 !!(saved->flags & WorkspaceRow::kPinned)};
    const auto live = std::ranges::find_if(
        tabs_, [&](const auto& tab) { return tab.identity.tab == id; });
    if (live == tabs_.end())
      return target;
    const auto& browser = live->browser;
    if (!browser || !browser->IsValid() || browser->IsLoading() ||
        live->close_requested || live->source_input_suspended ||
        !live->document_loaded || live->identity.profile != target.profile ||
        BorrowedBrowserOwner(browser)) {
      return std::nullopt;
    }
    const auto host = browser->GetHost();
    const auto frame = browser->GetMainFrame();
    const auto renderer = host->GetWindowHandle();
    if (!frame || !renderer || GetParent(renderer) != window_ ||
        host->IsReadyToBeClosed() || live->document_url != saved->url ||
        frame->GetURL().ToString() != live->document_url ||
        frame->GetIdentifier().ToString() != live->document_frame ||
        profiles_.ProfileFor(host->GetRequestContext()) != target.profile) {
      return std::nullopt;
    }
    target.browser = browser->GetIdentifier();
    target.renderer = renderer;
    target.document = live->document_generation;
    target.frame = live->document_frame;
    return target;
  }

  uint64_t BeginInlineTabRename(const char* id,
                                const wchar_t* displayed_title) {
    if (!id || !displayed_title)
      return 0;
    inline_tab_rename_ =
        CaptureInlineTabRename(id, CefString(displayed_title).ToString());
    return inline_tab_rename_ ? ++inline_tab_rename_token_ : 0;
  }

  aven::InlineTabRenameResult FinishInlineTabRename(uint64_t token,
                                                    const wchar_t* title) {
    using Result = aven::InlineTabRenameResult;
    if (!inline_tab_rename_ || inline_tab_rename_token_ != token)
      return Result::kStale;
    if (!title) {
      inline_tab_rename_.reset();
      return Result::kDone;
    }
    const auto current =
        CaptureInlineTabRename(inline_tab_rename_->id, std::nullopt);
    if (!current || *current != *inline_tab_rename_) {
      inline_tab_rename_.reset();
      return Result::kStale;
    }
    const auto result = workspace_.Apply(
        WorkspaceAction::kRenameTab, current->id, CefString(title).ToString());
    if (!result && result.status != aven::desktop::WorkspaceStatus::kInvalid)
      return Result::kRetry;
    inline_tab_rename_.reset();
    if (result)
      UpdateWorkspace();
    return Result::kDone;
  }

  bool ReorderOrdinaryTab(const aven::OrdinaryTabReorder& move) {
    if (!initialized_ || !window_ || GetForegroundWindow() != window_ ||
        close_pending_ || window_close_browser_ || pending_unload_browser_ ||
        primary_parked_ || LibraryOpen() || pending_archive_ || recent_tabs_ ||
        !quick_view_.id.empty() || store_.command_bar_presented() ||
        page_actions_browser_ || move.generation != tab_lifecycle_ ||
        !move.space || !move.tab || !move.anchor || !move.profile ||
        !move.anchor_profile || std::string_view(move.tab) == move.anchor) {
      return false;
    }
    const auto rows = workspace_.rows();
    const auto space = std::ranges::find_if(rows, [&](const auto& row) {
      return row.kind == WorkspaceRowKind::kSpace && row.selected() &&
             row.id == move.space;
    });
    if (space == rows.end())
      return false;
    const auto groups = workspace_.split_groups();
    const auto valid = [&](std::string_view id, std::string_view profile) {
      if (id.empty() || profile.empty() || opening_identity_.tab == id ||
          (regular_child_ && regular_child_->OwnsTab(id)) ||
          std::ranges::any_of(groups, [&](const auto& group) {
            return std::ranges::find(group.pane_ids, id) !=
                   group.pane_ids.end();
          })) {
        return false;
      }
      const auto matches = [&](const auto& row, WorkspaceRowKind kind) {
        return row.kind == kind && row.id == id && row.profile_id == profile &&
               !(row.flags & WorkspaceRow::kPinned);
      };
      if (!std::ranges::any_of(rows,
                               [&](const auto& row) {
                                 return matches(row,
                                                WorkspaceRowKind::kRegular);
                               }) ||
          !std::ranges::any_of(rows, [&](const auto& row) {
            return matches(row, WorkspaceRowKind::kTab) &&
                   row.container_id == space->id &&
                   !(row.flags & WorkspaceRow::kUnsupportedNavigation);
          })) {
        return false;
      }
      const auto live = std::ranges::find_if(
          tabs_, [id](const auto& tab) { return tab.identity.tab == id; });
      if (live == tabs_.end())
        return true;
      const auto& browser = live->browser;
      if (!browser || !browser->IsValid() || browser->IsLoading() ||
          live->close_requested || live->identity.profile != profile ||
          BorrowedBrowserOwner(browser)) {
        return false;
      }
      const auto host = browser->GetHost();
      const auto hwnd = host->GetWindowHandle();
      return hwnd && GetParent(hwnd) == window_ && !host->IsReadyToBeClosed() &&
             profiles_.ProfileFor(host->GetRequestContext()) == profile;
    };
    if (!valid(move.tab, move.profile) ||
        !valid(move.anchor, move.anchor_profile))
      return false;
    const auto result = workspace_.ReorderOrdinaryTab(
        reorder_ordinary_tab_, move.space, move.tab, move.anchor, move.after);
    if (!result) {
      const auto error = CefString(result.error).ToWString();
      ShowWorkspaceStatus(error.empty() ? L"Could not move this tab."
                                        : error.c_str());
      return false;
    }
    ShowWorkspaceStatus(L"");
    UpdateWorkspace();
    return true;
  }

  using DownloadKey = std::pair<std::string, uint32_t>;
  struct NativeDownload {
    uint64_t id;
    int browser_id;
    CefRefPtr<CefDownloadItemCallback> callback;
    bool detached = false;
    CefRefPtr<CefRequestContext> context;
    std::optional<aven::windows::CompletedDownload> completed;
  };

  std::optional<DownloadKey> DownloadIdentity(CefRefPtr<CefBrowser> browser,
                                              uint32_t id) const {
    if (!browser)
      return std::nullopt;
    const auto profile =
        profiles_.ProfileFor(browser->GetHost()->GetRequestContext());
    return profile ? std::optional(DownloadKey{*profile, id}) : std::nullopt;
  }

  void UpdateDownloads(const std::string& profile) {
    if (!window_ || profile != download_profile_)
      return;
    if (profile.empty()) {
      ui_.downloads(nullptr, 0, 0, -1);
      return;
    }
    const auto rows = download_records_.rows(profile);
    struct Text {
      std::wstring name, status;
    };
    std::vector<Text> text;
    std::vector<aven::DownloadDisplay> display;
    text.reserve(rows.size());
    display.reserve(rows.size());
    size_t active = 0;
    bool any_detached = false;
    for (const auto& row : rows) {
      const auto* transfer = FindDownload(row.profile_id, row.transfer_id);
      const bool detached = row.state == AVEN_DOWNLOAD_RUNNING &&
                            !row.blocked && transfer && transfer->detached;
      any_detached |= detached;
      const auto running =
          row.state == AVEN_DOWNLOAD_RUNNING && !row.blocked && !detached;
      active += running;
      const auto& converted = text.emplace_back(
          Text{CefString(row.name).ToWString(),
               detached ? L"Status unavailable · source tab closed"
                        : CefString(row.status).ToWString()});
      const bool actionable = running && transfer && transfer->callback;
      display.push_back(
          {row.transfer_id, converted.name.c_str(), converted.status.c_str(),
           row.progress.value_or(-1), running, actionable && row.can_pause,
           actionable && row.can_resume_now, actionable && row.can_cancel});
    }
    const double progress =
        any_detached ? -1
                     : download_records_.overall_progress(profile).value_or(-1);
    ui_.downloads(display.data(), display.size(), active, progress);
  }

  const NativeDownload* FindDownload(const std::string& profile,
                                     uint64_t id) const {
    const auto entry = std::ranges::find_if(downloads_, [&](const auto& pair) {
      return pair.first.first == profile && pair.second.id == id;
    });
    return entry == downloads_.end() ? nullptr : &entry->second;
  }

  void RunDownloadAction(aven::DownloadAction action, uint64_t id) {
    if (!window_ || window_close_browser_ || download_profile_.empty())
      return;
    const auto* transfer = FindDownload(download_profile_, id);
    if (!transfer || !transfer->callback)
      return;
    const auto callback = transfer->callback;
    const auto rows = download_records_.rows(download_profile_);
    const auto row =
        std::ranges::find(rows, id, &aven::desktop::DownloadRow::transfer_id);
    if (row == rows.end())
      return;
    switch (action) {
      case aven::DownloadAction::kOpen:
        return;  // This host does not publish the optional open capability.
      case aven::DownloadAction::kPause:
        if (row->can_pause)
          callback->Pause();
        break;
      case aven::DownloadAction::kResume:
        if (row->can_resume_now)
          callback->Resume();
        break;
      case aven::DownloadAction::kCancel:
        if (row->can_cancel)
          callback->Cancel();
        break;
    }
  }

  bool EditSpaceStyle(const aven::SpaceStyleDisplay& edited) {
    if (window_close_browser_)
      return false;
    auto style = workspace_.GetSpaceStyle(edited.id);
    if (!style)
      return false;
    const auto draft_name = CefString(edited.name).ToString();
    if (space_editor_autosave_) {
      const std::unique_ptr<char, decltype(&aven_core_dispose_string)> name(
          space_editor_name_(draft_name.c_str(), style->name.c_str()),
          &aven_core_dispose_string);
      if (!name)
        return false;
      style->name = name.get();
    } else {
      style->name = draft_name;
    }
    style->symbol = CefString(edited.symbol).ToString();
    style->tint = CefString(edited.tint).ToString();
    style->appearance =
        static_cast<aven::desktop::SpaceAppearance>(edited.appearance);
    style->opacity =
        edited.opacity == -1 ? std::nullopt : std::optional(edited.opacity);
    style->grain =
        edited.grain == -1 ? std::nullopt : std::optional(edited.grain);
    if (edited.gradient_count > 1) {
      style->gradient = aven::desktop::SpaceGradientStyle{
          edited.gradient_count, edited.hue,        edited.spread,
          edited.saturation,     edited.second_hue, edited.third_hue};
    } else {
      style->gradient.reset();
    }
    const auto result = workspace_.EditSpace(edited.id, *style);
    if (!result) {
      const auto error = CefString(result.error).ToWString();
      ShowWorkspaceStatus(error.c_str());
      return false;
    }
    ShowWorkspaceStatus(L"");
    UpdateWorkspace();
    return true;
  }

  void NavigateSidebar(size_t argument) {
    using aven::desktop::NavigationShortcut;
    using aven::desktop::NavigationShortcutTarget;
    if (pending_unload_browser_ || store_.command_bar_presented())
      return;
    const auto value = argument >> 4;
    if (value > static_cast<size_t>(NavigationShortcut::kNumberedSpace))
      return;
    const auto shortcut = workspace_.ResolveNavigationShortcut(
        static_cast<NavigationShortcut>(value),
        static_cast<int32_t>(argument & 15));
    if (shortcut.target == NavigationShortcutTarget::kNone)
      return;
    const auto action = shortcut.target == NavigationShortcutTarget::kTab
                            ? WorkspaceAction::kSelectTab
                            : WorkspaceAction::kSelectSpace;
    if (ApplyWorkspace(action, shortcut.id))
      RestoreSelection(shortcut.focus);
  }

  void FindInPage(const wchar_t* query, bool forward, bool next) {
    if (!find_browser_ || window_close_browser_)
      return;
    const std::wstring next_query(query);
    const bool changed = find_query_ != next_query || !find_started_;
    if (changed) {
      if (find_started_)
        find_browser_->GetHost()->StopFinding(true);
      find_count_ = 0;
      find_active_ = 0;
      ui_.find_result(0, 0);
    }
    find_query_ = next_query;
    const auto search = aven::desktop::ResolveFindAction(
        CefString(find_query_).ToString(), forward, next && !changed);
    if (search == AVEN_FIND_STOP) {
      if (!changed && find_started_)
        find_browser_->GetHost()->StopFinding(true);
      find_started_ = false;
      find_seek_pending_ = false;
      return;
    }
    const bool forwards = search == AVEN_FIND_SEARCH_INITIAL_FORWARD ||
                          search == AVEN_FIND_SEARCH_NEXT_FORWARD;
    const bool again = search == AVEN_FIND_SEARCH_NEXT_FORWARD ||
                       search == AVEN_FIND_SEARCH_NEXT_BACKWARD;
    find_started_ = true;
    find_seek_pending_ = !again;
    find_forward_ = forwards;
    find_browser_->GetHost()->Find(find_query_, forwards, false, true);
  }

  void DismissFind(bool focus) {
    if (!find_browser_)
      return;
    if (find_browser_->IsValid())
      find_browser_->GetHost()->StopFinding(true);
    find_browser_ = nullptr;
    find_started_ = false;
    find_seek_pending_ = false;
    find_request_ = -1;
    find_count_ = find_active_ = 0;
    ui_.hide_find();
    if (focus)
      FocusPage();
  }

  void RunWorkspace(aven::WorkspaceCommand command,
                    std::string_view id,
                    const wchar_t* value) {
    if (window_close_browser_ || !quick_view_.id.empty() || recent_tabs_ ||
        LibraryOpen())
      return;
    DismissPageActions(false);
    if (regular_child_ && regular_child_->OwnsTab(id)) {
      ShowWorkspaceStatus(L"This tab is open in another window.");
      return;
    }
    pending_recent_selection_.reset();
    using Command = aven::WorkspaceCommand;
    WorkspaceAction action;
    switch (command) {
      case Command::kAddProfile:
        action = WorkspaceAction::kAddProfile;
        break;
      case Command::kCloseTab: {
        const auto tab = std::ranges::find_if(
            tabs_, [id](const auto& tab) { return tab.identity.tab == id; });
        if (tab != tabs_.end()) {
          if (tab->close_requested)
            return;
          tab->close_requested = bind_show_tab_in_window_ != nullptr;
          tab->browser->GetHost()->CloseBrowser(false);
          return;
        }
        action = WorkspaceAction::kCloseTab;
        break;
      }
      case Command::kAddSpace:
        action = WorkspaceAction::kAddSpace;
        break;
      case Command::kSelectSpace:
        action = WorkspaceAction::kSelectSpace;
        break;
      case Command::kSelectTab:
        lost_regular_tabs_.erase(std::string(id));
        action = WorkspaceAction::kSelectTab;
        break;
      case Command::kAddFolder:
        action = WorkspaceAction::kAddFolder;
        break;
      case Command::kToggleFolder:
        action = WorkspaceAction::kToggleFolder;
        break;
      case Command::kTogglePins:
        action = WorkspaceAction::kTogglePins;
        break;
      case Command::kPinTab:
        action = WorkspaceAction::kPinTab;
        break;
      case Command::kUnpinTab:
        action = WorkspaceAction::kUnpinTab;
        break;
      case Command::kMakeEssential:
        action = WorkspaceAction::kMakeEssential;
        break;
      case Command::kMoveTabToFolder:
        action = WorkspaceAction::kMoveTabToFolder;
        break;
      case Command::kRenameTab:
        action = WorkspaceAction::kRenameTab;
        break;
      case Command::kSetSidebarVisible:
        action = WorkspaceAction::kSetSidebarVisible;
        break;
      case Command::kSetSidebarPosition:
        action = WorkspaceAction::kSetSidebarPosition;
        break;
      case Command::kReturnToPinnedURL:
        return;
      case Command::kAddTabToSplit:
        if (id.empty()) {
          const HWND foreground = GetForegroundWindow();
          if (window_ && foreground &&
              GetAncestor(foreground, GA_ROOTOWNER) == window_ &&
              CefString(value).ToString() == selected_workspace_tab_) {
            OpenSplitCommand();
          }
          return;
        }
        action = WorkspaceAction::kOpenInSplit;
        break;
      case Command::kDetachSplitPane:
        action = WorkspaceAction::kDetachSplitPane;
        break;
      case Command::kSetSplitLayout:
        action = WorkspaceAction::kSetSplitLayout;
        break;
      case Command::kDissolveSplit:
        action = WorkspaceAction::kDissolveSplit;
        break;
      case Command::kShowTabInWindow:
        if (bind_show_tab_in_window_) {
          CefPostTask(TID_UI, base::BindOnce(&BrowserShell::OpenRegularChild,
                                             CefRefPtr<BrowserShell>(this),
                                             std::string(id)));
        }
        return;
    }
    if (!ApplyWorkspace(action, id, CefString(value).ToString()))
      return;
    if (command == Command::kSetSidebarPosition && settings_api_)
      settings_api_->update(ReadSettings());
    if (command == Command::kSelectTab || command == Command::kSelectSpace ||
        command == Command::kCloseTab || command == Command::kAddSpace ||
        command == Command::kAddTabToSplit ||
        command == Command::kDetachSplitPane ||
        command == Command::kSetSplitLayout ||
        command == Command::kDissolveSplit) {
      RestoreSelection();
    } else {
      UpdateWorkspace();
    }
  }

  void CommandResults(const wchar_t* query,
                      int move,
                      bool clear_provider,
                      void* sink,
                      aven::CommandResults results) {
    if (!command_ || !*command_ || window_close_browser_) {
      results(sink, nullptr, 0, L"");
      return;
    }
    command_->SetQuery(CefString(query).ToString());
    if (clear_provider)
      command_->ClearProvider();
    if (move) {
      command_->rows();
      command_->MoveSelection(move);
    }
    const auto rows = command_->rows();
    struct Text {
      std::wstring title, detail, action;
    };
    std::vector<Text> text;
    std::vector<aven::CommandRowDisplay> display;
    text.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      const auto& converted = text.emplace_back(Text{
          CefString(row.title).ToWString(), CefString(row.detail).ToWString(),
          CefString(row.action).ToWString()});
      using aven::CommandRowKind;
      using aven::desktop::CommandBarRowKind;
      CommandRowKind kind;
      switch (row.kind) {
        case CommandBarRowKind::kProvider:
          kind = CommandRowKind::kProvider;
          break;
        case CommandBarRowKind::kNavigation:
          kind = CommandRowKind::kNavigation;
          break;
        case CommandBarRowKind::kHistory:
          kind = CommandRowKind::kHistory;
          break;
        case CommandBarRowKind::kOpenTab:
          kind = CommandRowKind::kOpenTab;
          break;
        case CommandBarRowKind::kClosedTab:
          kind = CommandRowKind::kClosedTab;
          break;
      }
      const bool available = row.kind != CommandBarRowKind::kOpenTab ||
                             !regular_child_ ||
                             !regular_child_->OwnsTab(row.id);
      display.push_back(
          {kind, converted.title.c_str(), converted.detail.c_str(),
           available ? converted.action.c_str() : L"In another window",
           row.selected, row.enabled && available});
    }
    const auto provider = CefString(command_->provider_name()).ToWString();
    results(sink, display.data(), display.size(), provider.c_str());
  }

  bool OpenSplitCommand() {
    if (window_close_browser_ || pending_unload_browser_ ||
        store_.command_bar_presented() || LibraryOpen())
      return false;
    auto split = workspace_.NewSplitCommandBar();
    if (!split)
      return false;
    DismissFind(false);
    command_ = std::move(split);
    split_command_ = true;
    store_.ShowCommandBar(false, Current() != nullptr);
    Layout();
    ui_.command_bar(true, L"");
    return true;
  }

  aven::CommandResult SubmitCommand(std::optional<size_t> index,
                                    bool provider_only) {
    using aven::CommandResult;
    using aven::desktop::CommandBarSubmissionKind;
    if (!command_ || !*command_ || window_close_browser_)
      return CommandResult::kNone;
    if (split_command_) {
      using aven::desktop::SplitCommandSubmissionKind;
      switch (command_->SubmitSplit(index, provider_only).kind) {
        case SplitCommandSubmissionKind::kProvider:
          return CommandResult::kProvider;
        case SplitCommandSubmissionKind::kCommitted:
          split_command_ = false;
          RestoreSelection(false);
          return CommandResult::kDismiss;
        case SplitCommandSubmissionKind::kNone:
          return CommandResult::kNone;
      }
    }
    const auto submission = command_->Submit(index, provider_only);
    switch (submission.kind) {
      case CommandBarSubmissionKind::kProvider:
        return CommandResult::kProvider;
      case CommandBarSubmissionKind::kSelectTab:
        if (regular_child_ && regular_child_->OwnsTab(submission.value)) {
          ShowWorkspaceStatus(L"This tab is open in another window.");
          return CommandResult::kNone;
        }
        if (!ApplyWorkspace(WorkspaceAction::kSelectTab, submission.value))
          return CommandResult::kNone;
        RestoreSelection(false);
        return CommandResult::kDismiss;
      case CommandBarSubmissionKind::kNavigateNewTab:
      case CommandBarSubmissionKind::kNavigate: {
        const auto url = aven::ValidateHttpURL(submission.value);
        if (url.empty())
          return CommandResult::kNone;
        const auto page = Current();
        if (submission.kind == CommandBarSubmissionKind::kNavigateNewTab ||
            !store_.command_bar_edits_current_tab() || !page) {
          if (!AddWorkspaceTab(url))
            return CommandResult::kNone;
          RestoreSelection(false);
        } else if (const auto frame = page->GetMainFrame()) {
          const auto* tab = Find(page);
          if (!tab ||
              !AllowNavigation(url, tab->identity.profile, tab->identity.tab))
            return CommandResult::kNone;
          frame->LoadURL(url);
        } else {
          return CommandResult::kNone;
        }
        return CommandResult::kDismiss;
      }
      case CommandBarSubmissionKind::kNone:
        return CommandResult::kNone;
    }
    return CommandResult::kNone;
  }
#endif

  void Add(const std::string& url) {
    if (url.empty())
      return;
#if defined(AVEN_CORE_BRIDGE)
    if (AddWorkspaceTab(url))
      RestoreSelection();
  }

  void LoadPage(const std::string& url,
                Tab::Identity identity,
                CefRefPtr<CefRequestContext> context) {
#else
    CefRefPtr<CefRequestContext> context;
#endif
    CefWindowInfo info;
    info.SetAsChild(window_, bounds_);
    info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
#if defined(AVEN_CORE_BRIDGE)
    opening_identity_ = identity;
#endif
    auto browser = CefBrowserHost::CreateBrowserSync(
        info, this, url, {}, nullptr, std::move(context));
#if defined(AVEN_CORE_BRIDGE)
    opening_identity_ = {};
#endif
    if (!browser)
      return;
    if (RendererAccessibilityForced())
      browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
    tabs_.push_back({browser, url, {}});
#if defined(AVEN_CORE_BRIDGE)
    tabs_.back().identity = std::move(identity);
#endif
    store_.SelectTab(tabs_.size() - 1, tabs_.size());
#if !defined(AVEN_CORE_BRIDGE)
    Update();
    FocusPage();
#endif
  }

  const wchar_t* Resolve(const wchar_t* text, bool* valid) {
    destination_ = aven::Resolve(CefString(text).ToString());
    *valid = !destination_.url.empty();
    return !*valid               ? L""
           : destination_.search ? L"Search the web"
                                 : L"Open URL";
  }

  void Submit() {
    if (window_close_browser_ || destination_.url.empty())
      return;
    if (!store_.command_bar_edits_current_tab() || !Current())
      Add(destination_.url);
    else
      Current()->GetMainFrame()->LoadURL(destination_.url);
  }

  void Update() {
    if (!window_)
      return;
    std::vector<aven::TabDisplay> display;
    for (size_t i = 0; i < tabs_.size(); ++i) {
      display.push_back(
          {tabs_[i].title.empty() ? L"Loading…" : tabs_[i].title.c_str(),
           i == store_.selected_tab_index(),
           static_cast<uintptr_t>(tabs_[i].browser->GetIdentifier())});
    }
    const auto current = Current();
    CefURLParts parts;
    std::wstring address = L"Search or Enter URL…";
    const auto* tab = current ? Find(current) : nullptr;
    if (tab && CefParseURL(tab->url, parts) && parts.host.length) {
      address = CefString(&parts.host).ToWString();
#if defined(AVEN_CORE_BRIDGE)
      if (workspace_.GetBrowserPreference(BrowserPreference::kShowFullURL)
              .value_or(false)) {
        const auto safe = aven::ValidateHttpURL(tab->url.ToString());
        if (!safe.empty())
          address = CefString(safe).ToWString();
      }
#endif
      if (CefString(&parts.scheme) == "http")
        address.insert(0, L"Not secure  ·  ");
    }
    ui_.update(display.data(), display.size(), address.c_str(),
               current && current->CanGoBack(),
               current && current->CanGoForward(),
               current && current->IsLoading(), current != nullptr);
#if defined(AVEN_CORE_BRIDGE)
    UpdateWorkspace();
    UpdatePageActions();
#endif
  }

  void Layout() {
    if (!window_)
      return;
    const UINT dpi = GetDpiForWindow(window_);
    const int leading = static_cast<int>(std::round(leading_clip_ * dpi / 96));
    const int trailing =
        static_cast<int>(std::round(trailing_clip_ * dpi / 96));
    const auto active = Current();
    std::vector<HWND> visible_pages;
    std::vector<CefRect> pane_frames;
    CefRect ring;
#if defined(AVEN_CORE_BRIDGE)
    CefRect preview;
    if (split_command_ && !bounds_.IsEmpty() && !window_close_browser_) {
      using aven::desktop::SplitLayout;
      const auto count = active_split_ ? active_split_->pane_ids.size() : 1;
      const auto arrangement = count == 1   ? SplitLayout::kSideBySide
                               : count == 2 ? SplitLayout::kColumns
                                            : SplitLayout::kGrid;
      pane_frames = aven::desktop::SplitFrames(
          bounds_, MulDiv(aven::desktop::kSplitGutterDips, dpi, 96),
          arrangement);
      if (pane_frames.size() == count + 1) {
        preview = pane_frames.back();
        pane_frames.pop_back();
      } else {
        pane_frames.clear();
      }
    }
    if (pane_frames.empty() && active_split_ && !bounds_.IsEmpty() &&
        !window_close_browser_) {
      pane_frames = aven::desktop::SplitFrames(
          bounds_, MulDiv(aven::desktop::kSplitGutterDips, dpi, 96),
          active_split_->layout);
      if (pane_frames.size() != active_split_->pane_ids.size())
        pane_frames.clear();
    }
#endif
    for (auto& tab : tabs_) {
      HWND child = tab.browser->GetHost()->GetWindowHandle();
      if (!child)
        continue;
#if defined(AVEN_CORE_BRIDGE)
      if (BorrowedBrowserOwner(tab.browser) || GetParent(child) != window_) {
        tab.clipped = false;
        tab.visible = false;
        continue;
      }
#endif
      const bool selected = active && tab.browser->IsSame(active);
      CefRect frame = bounds_;
      bool mounted = selected;
#if defined(AVEN_CORE_BRIDGE)
      if (!pane_frames.empty()) {
        size_t index = 0;
        if (active_split_) {
          const auto& panes = active_split_->pane_ids;
          const auto pane = std::ranges::find(panes, tab.identity.tab);
          mounted = pane != panes.end();
          index = pane - panes.begin();
        }
        if (mounted) {
          frame = pane_frames[index];
          if (selected && show_page_)
            ring = frame;
          const int border = MulDiv(kSplitRingDips + kSplitAccentDips, dpi, 96);
          frame.Set(frame.x + border, frame.y + border,
                    std::max(0, frame.width - 2 * border),
                    std::max(0, frame.height - 2 * border));
        }
      }
#endif
      if (!mounted) {
        if (GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE)
          ShowWindow(child, SW_HIDE);
        tab.visible = false;
        continue;
      }
      const int clipped_left = std::clamp(bounds_.x + leading - frame.x, 0,
                                          std::max(0, frame.width));
      const int clipped_right = std::clamp(
          frame.x + frame.width - bounds_.x - bounds_.width + trailing, 0,
          std::max(0, frame.width));
      const bool geometry_changed = tab.laid_out_bounds != frame;
      const bool clip_changed = geometry_changed || tab.laid_out_dpi != dpi ||
                                tab.laid_out_leading != clipped_left ||
                                tab.laid_out_trailing != clipped_right;
      const bool visible = show_page_ && !frame.IsEmpty();
      if (geometry_changed || !tab.clipped || visible != tab.visible) {
        if (visible && geometry_changed)
          tab.browser->GetHost()->NotifyMoveOrResizeStarted();
        SetWindowPos(
            child, HWND_TOP, frame.x, frame.y, frame.width, frame.height,
            SWP_NOACTIVATE | (visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
        tab.visible = visible;
        if (visible && geometry_changed)
          RedrawWindow(child, nullptr, nullptr,
                       RDW_INVALIDATE | RDW_ALLCHILDREN);
      }
      if ((clip_changed || !tab.clipped) && !frame.IsEmpty()) {
        const int diameter =
            MulDiv(2 * aven::desktop::appearance::kPageCornerRadius, dpi, 96);
        HRGN clip = CreateRoundRectRgn(0, 0, frame.width + 1, frame.height + 1,
                                       diameter, diameter);
        if (clip) {
          if (clipped_left || clipped_right) {
            HRGN exposed = CreateRectRgn(
                clipped_left, 0,
                std::max(clipped_left, frame.width - clipped_right),
                frame.height);
            if (exposed) {
              CombineRgn(clip, clip, exposed, RGN_AND);
              DeleteObject(exposed);
            }
          }
          tab.clipped = SetWindowRgn(child, clip, TRUE) != 0;
          if (!tab.clipped)
            DeleteObject(clip);
        }
      }
      tab.laid_out_bounds = frame;
      tab.laid_out_dpi = dpi;
      tab.laid_out_leading = clipped_left;
      tab.laid_out_trailing = clipped_right;
      if (primary_island_ && visible && IsWindowVisible(child))
        visible_pages.push_back(child);
    }
    if (primary_island_ &&
        !primary_island_->present_pages(window_, visible_pages.data(),
                                        visible_pages.size())) {
      // Keep any live page and its draft mounted. A failed hole in the island
      // must not leave Chromium painted behind an input-blocking surface.
      for (const auto page : visible_pages)
        ShowWindow(page, SW_HIDE);
      for (auto& tab : tabs_) {
        if (std::ranges::find(visible_pages,
                              tab.browser->GetHost()->GetWindowHandle()) !=
            visible_pages.end()) {
          tab.visible = false;
        }
      }
      primary_island_->present_pages(window_, nullptr, 0);
      if (!std::exchange(primary_region_error_, true)) {
        ui_.workspace_status(
            L"Could not display the page. Resize the window to retry.");
      }
    } else if (std::exchange(primary_region_error_, false)) {
#if defined(AVEN_CORE_BRIDGE)
      ui_.workspace_status(workspace_status_.c_str());
#else
      ui_.workspace_status(L"");
#endif
    }
#if defined(AVEN_CORE_BRIDGE)
    const double scale = std::max(96u, dpi) / 96.0;
    ui_.split_ring(ring.x / scale, ring.y / scale, ring.width / scale,
                   ring.height / scale, !ring.IsEmpty());
    if (split_command_preview_) {
      split_command_preview_(split_command_, preview.x / scale,
                             preview.y / scale, preview.width / scale,
                             preview.height / scale);
    }
    PositionQuickView();
#endif
  }

  void FocusPage() {
#if defined(AVEN_CORE_BRIDGE)
    if (LibraryOpen())
      return;
#endif
    if (auto browser = Current())
      browser->GetHost()->SetFocus(true);
  }

  void ContinueWindowClose() {
#if defined(AVEN_CORE_BRIDGE)
    if (archive_staged_browser_) {
      archive_waiting_to_quit_ = true;
      return;
    }
    archive_waiting_to_quit_ = false;
#endif
    auto next = Current();
#if defined(AVEN_CORE_BRIDGE)
    if (!next && !tabs_.empty())
      next = tabs_.back().browser;
#endif
    if (!next) {
      close_pending_ = true;
      if (!pumping_)
        CloseWindow();
      return;
    }
    window_close_browser_ = next->GetIdentifier();
    next->GetHost()->CloseBrowser(false);
  }

  void CloseWindow() {
    close_pending_ = false;
#if defined(AVEN_CORE_BRIDGE)
    RECT frame{};
    if (placement_ && window_ && placement_->normal_frame(window_, &frame))
      SavePrimaryFrame(window_, frame);
#endif
    StopPump();
    ui_.close();
  }

  void Run(Action action, size_t index) {
#if defined(AVEN_CORE_BRIDGE)
    DismissPageActions(false);
    if (action == Action::kNewTab || action == Action::kLocation)
      CancelDirectArchiveRestore();
#endif
    if (window_close_browser_)
      return;
#if defined(AVEN_CORE_BRIDGE)
    if (action == Action::kCloseWindow && regular_child_) {
      regular_child_api_->main_status(
          L"Close the other window before closing this window.");
      return;
    }
    if (download_library_) {
      if (action != Action::kCloseWindow)
        return;
      CloseLibrary(false);
    }
    if (archive_open_) {
      if (action != Action::kCloseWindow)
        return;
      if (std::exchange(pending_archive_, std::nullopt))
        ShowArchive();
    }
    pending_recent_selection_.reset();
    if (recent_tabs_) {
      if (action == Action::kCloseWindow && !recent_closing_browser_) {
        DismissRecentTabs(false);
      } else if (action == Action::kClose) {
        CloseRecentTab();
        return;
      } else {
        return;
      }
    }
    if (!quick_view_.id.empty()) {
      if (action == Action::kCloseWindow)
        quick_view_.closing_window = true;
      if (action == Action::kCloseWindow || action == Action::kClose)
        RequestQuickViewClose();
      return;
    }
#endif
    auto browser = Current();
    switch (action) {
      case Action::kNewTab:
      case Action::kLocation:
#if defined(AVEN_CORE_BRIDGE)
        if (!FinishSpaceEdit())
          break;
        split_command_ = false;
        DismissFind(false);
#endif
        store_.ShowCommandBar(action == Action::kLocation, browser != nullptr);
#if defined(AVEN_CORE_BRIDGE)
        command_ =
            workspace_.NewCommandBar(store_.command_bar_edits_current_tab());
        Layout();
#endif
        {
          const auto frame = store_.command_bar_edits_current_tab()
                                 ? browser->GetMainFrame()
                                 : nullptr;
          const auto address =
              frame ? aven::ValidateHttpURL(frame->GetURL().ToString())
                    : std::string{};
          ui_.command_bar(!store_.command_bar_edits_current_tab(),
                          CefString(address).ToWString().c_str());
        }
        break;
      case Action::kSelect:
        if (store_.SelectTab(index, tabs_.size())) {
          Update();
          FocusPage();
        }
        break;
      case Action::kClose:
#if defined(AVEN_CORE_BRIDGE)
        RunWorkspace(aven::WorkspaceCommand::kCloseTab,
                     selected_workspace_tab_.c_str(), L"");
#else
        if (index < tabs_.size())
          tabs_[index].browser->GetHost()->CloseBrowser(false);
#endif
        break;
      case Action::kBack:
        if (browser)
          browser->GoBack();
        break;
      case Action::kForward:
        if (browser)
          browser->GoForward();
        break;
      case Action::kReload:
        if (browser && browser->IsLoading())
          browser->StopLoad();
        else if (browser)
          browser->Reload();
        break;
      case Action::kDevTools:
        if (browser) {
#if defined(AVEN_CORE_BRIDGE)
          ShowDevTools(browser);
#else
          browser->GetHost()->ShowDevTools({}, this, {}, {});
#endif
        }
        break;
      case Action::kDismiss:
        store_.DismissCommandBar();
        if (index == 0)
          FocusPage();
        break;
      case Action::kEndCommandSession:
#if defined(AVEN_CORE_BRIDGE)
        command_.reset();
        split_command_ = false;
        Layout();
#endif
        break;
      case Action::kToggleSidebar:
        ui_.toggle_sidebar();
        break;
      case Action::kCloseWindow:
#if defined(AVEN_CORE_BRIDGE)
        CancelDirectArchiveRestore();
        pending_glance_.reset();
        if (glance_) {
          ShowWorkspaceStatus(L"Close Glance before closing this window.");
          break;
        }
        if (private_window_) {
          if (!primary_parked_) {
            if (store_.command_bar_presented()) {
              store_.DismissCommandBar();
              ui_.command_bar(false, L"");
            }
            DismissFind(false);
            primary_parked_ = private_window_api_->park_primary(
                window_, private_window_->key());
            if (!primary_parked_)
              ShowWorkspaceStatus(
                  L"Close the private window before closing this window.");
          }
          break;
        }
        if (!FinishSpaceEdit())
          break;
        DismissFind(false);
#endif
        ContinueWindowClose();
        break;
      case Action::kNavigateSidebar:
#if defined(AVEN_CORE_BRIDGE)
        NavigateSidebar(index);
#endif
        break;
      case Action::kFind:
#if defined(AVEN_CORE_BRIDGE)
        if (browser && FinishSpaceEdit() && ui_.show_find(index == 0)) {
          find_browser_ = browser;
          FindInPage(find_query_.c_str(), index != 2, index != 0);
        }
#endif
        break;
    }
  }

  const aven::UiApi& ui_;
#if defined(AVEN_CORE_BRIDGE)
  Workspace workspace_;
  std::filesystem::path data_root_;
  ProfileContexts profiles_;
  aven::desktop::Downloads download_records_;
  std::unique_ptr<aven::windows::DownloadRepositoryWorker> download_repository_;
  const aven::DownloadLibraryApi* download_library_api_ = nullptr;
  aven::UpdateDownloadLibraryReveal update_download_library_reveal_ = nullptr;
  aven::UpdateDownloadLibraryGrouped update_download_library_grouped_ = nullptr;
  const aven::LibraryRailApi* library_rail_api_ = nullptr;
  std::optional<LibrarySource> prepared_download_source_;
  std::optional<LibrarySource> library_source_;
  std::string library_download_search_;
  std::optional<DownloadLibraryState> download_library_;
  uint64_t download_library_serial_ = 0;
  uint64_t archive_presentation_ = 0;
  bool download_library_ready_ = false;
  std::map<DownloadKey, NativeDownload> downloads_;
  std::string download_profile_;
  uint64_t next_download_id_ = 0;
  std::string default_profile_id_;
  const aven::SplitCommandPreview split_command_preview_;
  const aven::QuickViewApi* quick_view_api_;
  const aven::QuickViewPromotionApi* quick_view_promotion_api_;
  const aven::QuickViewRailApi* quick_view_rail_api_;
  const aven::RecentTabsApi* recent_tabs_api_;
  const aven::SettingsApi* settings_api_;
  const aven::BindWebsiteProfileSettings bind_website_profiles_;
  const aven::ArchiveApi* archive_api_;
  const aven::ReopenArchiveApi* reopen_archive_api_;
  const aven::PrivateWindowApi* private_window_api_;
  CefRefPtr<aven::windows::PrivateBrowserWindow> private_window_;
  const aven::GlanceApi* glance_api_;
  CefRefPtr<aven::windows::GlanceBrowser> glance_;
  const aven::RegularChildApi* regular_child_api_;
  const aven::RegularChildIslandApi* regular_child_island_;
  const aven::BindShowTabInWindow bind_show_tab_in_window_;
  const aven::PageActionsApi* page_actions_api_;
  const aven::SetPageActionDevTools set_page_action_devtools_;
  const aven::CanRestorePageFocus can_restore_page_focus_;
  const aven::PrimaryPlacementApi* placement_;
  const decltype(&aven_core_workspace_set_primary_window_placement)
      set_placement_;
  const aven::SpaceEditorAutosaveApi* space_editor_;
  const decltype(&aven_core_space_editor_name) space_editor_name_;
  const aven::BindOrdinaryTabReorder bind_reorder_;
  const decltype(&aven_core_workspace_reorder_ordinary_tab)
      reorder_ordinary_tab_;
  const aven::BindInlineTabRename bind_inline_rename_;
  std::optional<InlineTabRenameTarget> inline_tab_rename_;
  uint64_t inline_tab_rename_token_ = 0;
  aven::UpdatePinnedReturn update_pinned_return_ = nullptr;
  decltype(&aven_core_workspace_pinned_return_url) pinned_return_url_ = nullptr;
  std::map<std::string, std::pair<PinnedReturnTarget, uint64_t>>
      pinned_returns_;
  uint64_t pinned_return_token_ = 0;
  uint64_t tab_lifecycle_ = 1;
  bool space_editor_autosave_ = false;
  uint64_t devtools_generation_ = 0;
  int page_actions_browser_ = 0;
  uint64_t page_actions_generation_ = 0;
  CefRefPtr<aven::windows::RegularChild> regular_child_;
  bool regular_child_move_failed_ = false;
  std::set<std::string> lost_regular_tabs_;
  std::optional<std::pair<std::string, std::string>> pending_glance_;
  bool primary_parked_ = false;
  QuickViewState quick_view_;
  std::optional<QuickViewClick> quick_view_click_;
  std::optional<aven::desktop::RecentTabsSession> recent_tabs_;
  struct RecentSelection {
    std::string tab, profile, original_tab;
  };
  std::optional<RecentSelection> pending_recent_selection_;
  std::optional<PendingArchive> pending_archive_;
  std::string archive_query_;
  bool archive_open_ = false;
  bool archive_refresh_pending_ = false;
  bool archive_preparing_page_ = false;
  bool archive_waiting_to_quit_ = false;
  int archive_staged_browser_ = 0;
  int recent_closing_browser_ = 0;
  bool recent_commit_after_close_ = false;
  bool recent_restore_release_ = false;
  bool split_command_ = false;
  std::optional<aven::desktop::CommandBarSession> command_;
  std::optional<aven::desktop::SplitGroup> active_split_;
  Tab::Identity opening_identity_;
  std::wstring workspace_status_;
  CefRefPtr<CefBrowser> find_browser_;
  std::wstring find_query_;
  int find_request_ = -1;
  int find_count_ = 0;
  int find_active_ = 0;
  bool find_started_ = false;
  bool find_seek_pending_ = false;
  bool find_forward_ = true;
  std::string selected_workspace_tab_;
#endif
  HWND window_ = nullptr;
  const aven::PrimaryIslandApi* primary_island_ = nullptr;
  bool primary_region_error_ = false;
  UINT_PTR timer_ = 0;
  bool initialized_ = false;
  bool pumping_ = false;
  bool close_pending_ = false;
  static inline BrowserShell* active_shell_ = nullptr;
  CefRect bounds_;
  double leading_clip_ = 0;
  double trailing_clip_ = 0;
  aven::Destination destination_;
  std::vector<Tab> tabs_;
  aven::desktop::AvenStore store_;
  bool show_page_ = false;
  aven::CanUsePageHistory can_use_page_history_ = nullptr;
  aven::ConfirmUnloadWithPage confirm_unload_with_page_ = nullptr;

  int window_close_browser_ = 0;
  int pending_unload_browser_ = 0;
  IMPLEMENT_REFCOUNTING(BrowserShell);
};

}  // namespace

CEF_BOOTSTRAP_EXPORT int RunWinMain(HINSTANCE instance,
                                    LPWSTR,
                                    int,
                                    void* sandbox_info,
                                    cef_version_info_t*) {
  CefMainArgs args(instance);
  if (!sandbox_info)
    return ERROR_INVALID_PARAMETER;
  int argc = 0;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv)
    return GetLastError();
  std::filesystem::path profile;
  constexpr std::wstring_view profile_switch = L"--user-data-dir=";
  for (int i = 1; i < argc; ++i) {
    const std::wstring_view arg(argv[i]);
    if (arg.starts_with(profile_switch))
      profile = arg.substr(profile_switch.size());
  }
  const bool subprocess =
      std::any_of(argv + 1, argv + argc, [](const wchar_t* arg) {
        return std::wstring_view(arg).starts_with(L"--type=");
      });
  LocalFree(argv);
  if (subprocess)
    return CefExecuteProcess(args, nullptr, sandbox_info);

  if (profile.empty()) {
    PWSTR local_data = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                    &local_data)))
      return ERROR_PATH_NOT_FOUND;
#if defined(AVEN_CORE_BRIDGE)
    profile = std::filesystem::path(local_data) / L"AvenWorkspacePrototype";
#else
    profile = std::filesystem::path(local_data) / L"AvenPrototype";
#endif
    CoTaskMemFree(local_data);
  } else if (!profile.is_absolute()) {
    return ERROR_INVALID_PARAMETER;
  }

  HMODULE winui = LoadLibraryExW(
      L"AvenWinUI.dll", nullptr,
      LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!winui)
    return GetLastError();
  const auto run = reinterpret_cast<RunApplication>(
      GetProcAddress(winui, "AvenRunApplication"));
  const auto get_ui = reinterpret_cast<aven::GetUiApi>(
      GetProcAddress(winui, aven::kGetUiApiSymbol));
  const auto get_primary_island = reinterpret_cast<aven::GetPrimaryIslandApi>(
      GetProcAddress(winui, aven::kGetPrimaryIslandApiSymbol));
  if (!run || !get_ui)
    return ERROR_PROC_NOT_FOUND;

  BrowserApartment apartment;
  if (FAILED(apartment.result()))
    return apartment.result();

  CefSettings settings;
  settings.external_message_pump = true;
  CefString(&settings.root_cache_path) = profile.wstring();
#if defined(AVEN_CORE_BRIDGE)
  CefString(&settings.cache_path) = (profile / L"Chromium").wstring();
  std::error_code create_error;
  std::filesystem::create_directories(profile, create_error);
  std::string workspace_error;
  auto workspace =
      Workspace::Open(profile / L"Workspace.json", workspace_error);
  if (create_error || !workspace) {
    MessageBoxW(nullptr, CefString(workspace_error).ToWString().c_str(),
                L"Aven", MB_OK | MB_ICONERROR);
    return ERROR_INVALID_DATA;
  }
  const auto rows = workspace->rows();
  const auto profile_row = std::ranges::find_if(rows, [](const auto& row) {
    return row.kind == WorkspaceRowKind::kProfile &&
           (row.flags & WorkspaceRow::kDefaultProfile);
  });
  if (profile_row == rows.end())
    return ERROR_INVALID_DATA;
  const auto get_quick_view = reinterpret_cast<aven::GetQuickViewApi>(
      GetProcAddress(winui, aven::kGetQuickViewApiSymbol));
  const auto get_quick_view_promotion =
      reinterpret_cast<aven::GetQuickViewPromotionApi>(
          GetProcAddress(winui, aven::kGetQuickViewPromotionApiSymbol));
  const auto get_quick_view_rail = reinterpret_cast<aven::GetQuickViewRailApi>(
      GetProcAddress(winui, aven::kGetQuickViewRailApiSymbol));
  const auto get_recent_tabs = reinterpret_cast<aven::GetRecentTabsApi>(
      GetProcAddress(winui, aven::kGetRecentTabsApiSymbol));
  const auto get_settings = reinterpret_cast<aven::GetSettingsApi>(
      GetProcAddress(winui, aven::kGetSettingsApiSymbol));
  const auto get_archive = reinterpret_cast<aven::GetArchiveApi>(
      GetProcAddress(winui, aven::kGetArchiveApiSymbol));
  const auto get_download_library =
      reinterpret_cast<aven::GetDownloadLibraryApi>(
          GetProcAddress(winui, aven::kGetDownloadLibraryApiSymbol));
  const auto get_reopen_archive = reinterpret_cast<aven::GetReopenArchiveApi>(
      GetProcAddress(winui, aven::kGetReopenArchiveApiSymbol));
  const auto get_private_window = reinterpret_cast<aven::GetPrivateWindowApi>(
      GetProcAddress(winui, aven::kGetPrivateWindowApiSymbol));
  const auto get_glance = reinterpret_cast<aven::GetGlanceApi>(
      GetProcAddress(winui, aven::kGetGlanceApiSymbol));
  const auto get_regular_child = reinterpret_cast<aven::GetRegularChildApi>(
      GetProcAddress(winui, aven::kGetRegularChildApiSymbol));
  const auto get_regular_child_island =
      reinterpret_cast<aven::GetRegularChildIslandApi>(
          GetProcAddress(winui, aven::kGetRegularChildIslandApiSymbol));
  const auto get_page_actions = reinterpret_cast<aven::GetPageActionsApi>(
      GetProcAddress(winui, aven::kGetPageActionsApiSymbol));
  const auto get_space_editor = reinterpret_cast<aven::GetSpaceEditorAutosave>(
      GetProcAddress(winui, aven::kGetSpaceEditorAutosaveSymbol));
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  const auto get_primary_placement =
      reinterpret_cast<aven::GetPrimaryPlacementApi>(
          GetProcAddress(winui, aven::kGetPrimaryPlacementApiSymbol));
  const auto read_frame =
      core ? reinterpret_cast<
                 decltype(&aven_core_workspace_get_primary_window_placement)>(
                 GetProcAddress(
                     core, "aven_core_workspace_get_primary_window_placement"))
           : nullptr;
  const auto write_frame =
      core ? reinterpret_cast<
                 decltype(&aven_core_workspace_set_primary_window_placement)>(
                 GetProcAddress(
                     core, "aven_core_workspace_set_primary_window_placement"))
           : nullptr;
  const auto placement =
      get_primary_island && get_primary_placement && read_frame && write_frame
          ? get_primary_placement()
          : nullptr;
  const auto initial_frame =
      placement
          ? NativePrimaryFrame(workspace->GetPrimaryWindowFrame(read_frame))
          : std::nullopt;
  const auto space_editor_name =
      core ? reinterpret_cast<decltype(&aven_core_space_editor_name)>(
                 GetProcAddress(core, "aven_core_space_editor_name"))
           : nullptr;
  CefRefPtr<BrowserShell> shell = new BrowserShell(
      *get_ui(), std::move(*workspace), profile, profile_row->id,
      reinterpret_cast<aven::SplitCommandPreview>(
          GetProcAddress(winui, aven::kSplitCommandPreviewSymbol)),
      get_quick_view ? get_quick_view() : nullptr,
      get_quick_view_promotion ? get_quick_view_promotion() : nullptr,
      get_quick_view_rail ? get_quick_view_rail() : nullptr,
      get_recent_tabs ? get_recent_tabs() : nullptr,
      get_settings ? get_settings() : nullptr,
      reinterpret_cast<aven::BindWebsiteProfileSettings>(
          GetProcAddress(winui, aven::kBindWebsiteProfileSettingsSymbol)),
      get_archive ? get_archive() : nullptr,
      get_reopen_archive ? get_reopen_archive() : nullptr,
      get_private_window ? get_private_window() : nullptr,
      get_glance ? get_glance() : nullptr,
      get_regular_child ? get_regular_child() : nullptr,
      get_regular_child_island ? get_regular_child_island() : nullptr,
      reinterpret_cast<aven::BindShowTabInWindow>(
          GetProcAddress(winui, aven::kBindShowTabInWindowSymbol)),
      get_page_actions ? get_page_actions() : nullptr,
      reinterpret_cast<aven::SetPageActionDevTools>(
          GetProcAddress(winui, aven::kSetPageActionDevToolsSymbol)),
      reinterpret_cast<aven::CanRestorePageFocus>(
          GetProcAddress(winui, aven::kCanRestorePageFocusSymbol)),
      placement, write_frame, get_space_editor ? get_space_editor() : nullptr,
      space_editor_name,
      reinterpret_cast<aven::BindOrdinaryTabReorder>(
          GetProcAddress(winui, aven::kBindOrdinaryTabReorderSymbol)),
      core ? reinterpret_cast<
                 decltype(&aven_core_workspace_reorder_ordinary_tab)>(
                 GetProcAddress(core,
                                "aven_core_workspace_reorder_ordinary_tab"))
           : nullptr,
      reinterpret_cast<aven::BindInlineTabRename>(
          GetProcAddress(winui, aven::kBindInlineTabRenameSymbol)));
  if (get_download_library) {
    const auto* library = get_download_library();
    if (library && library->bind && library->available && library->open &&
        library->close && library->update) {
      shell->SetDownloadLibraryApi(
          library,
          reinterpret_cast<aven::UpdateDownloadLibraryReveal>(
              GetProcAddress(winui, aven::kUpdateDownloadLibraryRevealSymbol)),
          reinterpret_cast<aven::UpdateDownloadLibraryGrouped>(GetProcAddress(
              winui, aven::kUpdateDownloadLibraryGroupedSymbol)));
    }
  }
  const auto get_library_rail = reinterpret_cast<aven::GetLibraryRailApi>(
      GetProcAddress(winui, aven::kGetLibraryRailApiSymbol));
  if (get_library_rail)
    shell->SetLibraryRailApi(get_library_rail());
  if (core) {
    shell->SetPinnedReturnApi(
        reinterpret_cast<aven::UpdatePinnedReturn>(
            GetProcAddress(winui, aven::kUpdatePinnedReturnSymbol)),
        reinterpret_cast<decltype(&aven_core_workspace_pinned_return_url)>(
            GetProcAddress(core, "aven_core_workspace_pinned_return_url")));
  }
#else
  CefRefPtr<BrowserShell> shell = new BrowserShell(*get_ui());
#endif
  shell->SetPageHistoryGate(reinterpret_cast<aven::CanUsePageHistory>(
      GetProcAddress(winui, aven::kCanUsePageHistorySymbol)));
  shell->SetConfirmUnloadWithPage(reinterpret_cast<aven::ConfirmUnloadWithPage>(
      GetProcAddress(winui, aven::kConfirmUnloadWithPageSymbol)));
  struct Startup {
    BrowserShell* shell;
    const aven::UiApi& ui;
    const aven::PrimaryIslandApi* island;
    const CefMainArgs& args;
    const CefSettings& settings;
    void* sandbox_info;
#if defined(AVEN_CORE_BRIDGE)
    const aven::PrimaryPlacementApi* placement = nullptr;
    std::optional<RECT> frame;
#endif
    int error = 0;
  } startup{shell.get(),
            *get_ui(),
            get_primary_island ? get_primary_island() : nullptr,
            args,
            settings,
            sandbox_info};
#if defined(AVEN_CORE_BRIDGE)
  startup.placement = placement;
  startup.frame = initial_frame;
#endif
  static Startup* pending = nullptr;
  pending = &startup;
  const int result = run(
      [](void* context) {
        auto& startup = *static_cast<Startup*>(context);
        const auto opened = [](void* context, HWND owner) {
          auto& startup = *static_cast<Startup*>(context);
          if (!owner) {
            startup.error = GetLastError();
            PostQuitMessage(startup.error);
            return;
          }
          startup.shell->Open(owner, startup.island);
          SetTimer(nullptr, 0, 50, [](HWND, UINT, UINT_PTR timer, DWORD) {
            KillTimer(nullptr, timer);
            auto& startup = *pending;
            if (CefInitialize(startup.args, startup.settings, nullptr,
                              startup.sandbox_info)) {
              startup.shell->StartBrowsing();
            } else {
              startup.error = CefGetExitCode();
              PostQuitMessage(startup.error);
            }
          });
        };
        const auto callbacks = startup.shell->Callbacks();
#if defined(AVEN_CORE_BRIDGE)
        if (startup.placement &&
            startup.placement->open(
                callbacks, context, opened,
                startup.frame ? &*startup.frame : nullptr,
                [](void* context, HWND owner, RECT frame) {
                  static_cast<Startup*>(context)->shell->SavePrimaryFrame(
                      owner, frame);
                })) {
          return;
        }
#endif
        if (startup.island && startup.island->open(callbacks, context, opened))
          return;
        startup.island = nullptr;
        opened(context, startup.ui.open(callbacks));
      },
      &startup);
  pending = nullptr;
  shell->StopBrowsing();
  return result ? result : startup.error;
}
