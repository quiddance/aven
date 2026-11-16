#include "aven_desktop/desktop.h"

#include "aven_desktop/download_index.h"

#include <algorithm>
#include <array>
#include <iterator>
#include <optional>
#include <set>
#include <utility>

#include "aven_desktop/aven_core_bridge.h"
#include "base/base_paths.h"
#include "base/check.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/raw_ref.h"
#include "base/numerics/safe_conversions.h"
#include "base/path_service.h"
#include "base/scoped_native_library.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/supports_user_data.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/timer/timer.h"
#include "base/uuid.h"
#include "build/build_config.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/chrome_browser_main_extra_parts.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/ui/simple_message_box.h"
#include "components/history/content/browser/history_context_helper.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/javascript_dialogs/app_modal_dialog_manager.h"
#include "components/javascript_dialogs/app_modal_dialog_queue.h"
#include "components/keep_alive_registry/keep_alive_types.h"
#include "components/keep_alive_registry/scoped_keep_alive.h"
#include "components/search_engines/template_url_service.h"
#include "components/url_formatter/url_fixer.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/restore_type.h"
#include "content/public/browser/site_instance.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/common/referrer.h"
#include "net/http/http_response_headers.h"
#include "services/network/public/cpp/resource_request_body.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "third_party/blink/public/mojom/loader/referrer.mojom.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "url/origin.h"

#if BUILDFLAG(IS_WIN)
#include <windows.h>

// The Windows SDK macro conflicts with Aven's factory.
#undef CreateWindow
#endif

namespace aven {
namespace {

bool IsPageURL(const GURL& url) {
  return url.is_valid() && url.SchemeIsHTTPOrHTTPS() && url.has_host() &&
         !url.has_username() && !url.has_password();
}

base::FilePath WorkspaceProfilePath(const base::FilePath& root,
                                    std::string_view id) {
  const auto uuid = base::Uuid::ParseCaseInsensitive(id);
  if (!uuid.is_valid() || base::ToUpperASCII(uuid.AsLowercaseString()) != id)
    return {};
  return root.AppendASCII("Profile " + std::string(id));
}

bool IsWorkspaceProfilePathSafe(const base::FilePath& path) {
  if (base::IsLink(path))
    return false;
  if (!base::PathExists(path))
    return true;
  base::FilePath real_root;
  base::FilePath real_path;
  if (!base::DirectoryExists(path) ||
      !base::NormalizeFilePath(path.DirName(), &real_root) ||
      !base::NormalizeFilePath(path, &real_path)) {
    return false;
  }
  return real_path == real_root.Append(path.BaseName());
}

constexpr int kNavigationCheckKey = 0;
constexpr char kProfileReplacementSwitch[] =
    "aven-desktop-website-profile-replacement";
constexpr size_t kHistoryLimit = 20;
constexpr size_t kHistoryURLLimit = 16384;
constexpr size_t kHistoryTitleLimit = 2048;

struct NavigationCheck : public base::SupportsUserData::Data {
  using Result = content::NavigationThrottle::ThrottleAction;
  using Check = base::RepeatingCallback<Result(content::NavigationHandle&)>;
  explicit NavigationCheck(Check check) : check(std::move(check)) {}

  Check check;
};

class DesktopNavigationThrottle : public content::NavigationThrottle {
 public:
  DesktopNavigationThrottle(content::NavigationThrottleRegistry& registry,
                            NavigationCheck::Check check)
      : NavigationThrottle(registry), check_(std::move(check)) {}

  ThrottleCheckResult WillStartRequest() override { return Check(); }
  ThrottleCheckResult WillRedirectRequest() override { return Check(); }
  const char* GetNameForLogging() override { return "AvenNavigationProfile"; }

 private:
  ThrottleCheckResult Check() { return check_.Run(*navigation_handle()); }

  NavigationCheck::Check check_;
};

}  // namespace

class DesktopParts final : public ChromeBrowserMainExtraParts {
 public:
  void PostBrowserStart() override {
    auto* profile = ProfileManager::GetLastUsedProfile();
    if (!profile || !profile->IsRegularProfile()) {
      LOG(ERROR) << "Aven requires a regular Chromium profile";
      return;
    }

    keep_alive_ = std::make_unique<ScopedKeepAlive>(
        KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
    profile_alive_ = std::make_unique<ScopedProfileKeepAlive>(
        profile, ProfileKeepAliveOrigin::kBrowserWindow);
    window_ = CreateWindow(profile, base::BindOnce(&DesktopParts::WindowClosed,
                                                   weak_.GetWeakPtr()));
    window_->parts_ = this;
    const auto& command = *base::CommandLine::ForCurrentProcess();
    if (command.HasSwitch("aven-desktop-swift")) {
      window_->OpenSwiftWorkspace(
          base::BindOnce(&DesktopParts::WorkspaceReady, weak_.GetWeakPtr()));
      return;
    }
    WorkspaceReady({});
  }

  void PostMainMessageLoopRun() override {
    weak_.InvalidateWeakPtrs();
    child_.reset();
    window_.reset();
    profile_alive_.reset();
    keep_alive_.reset();
  }

  Desktop* OtherWindow(const Desktop& source) const {
    if (!child_ || !child_published_)
      return nullptr;
    if (window_.get() == &source)
      return child_.get();
    return child_.get() == &source && !primary_closed_ ? window_.get()
                                                       : nullptr;
  }

  bool CanBorrowRegularTab(const Desktop& source) const {
    return window_.get() == &source && !primary_closed_ && !primary_parked_ &&
           !child_;
  }

  void ShowTabInNewWindow(Desktop& source, content::WebContents* page);
  bool ReturnBorrowedTab(Desktop& source);

  void ShowRegularWindow(const Desktop& source) {
    if (!source.CanOpenRegularWindow() || !source.CanFocusAfterSpaceSwitch() ||
        primary_closed_) {
      return;
    }
    if (child_) {
      if (child_published_ && !child_->closing_ && child_->tab_closes_.empty())
        child_->ActivateRegularWindow();
      return;
    }
    auto child =
        CreateWindow(window_->profile_,
                     base::BindOnce(&DesktopParts::ChildClosed,
                                    weak_.GetWeakPtr(), ++child_generation_));
    child->parts_ = this;
    if (child->OpenRegularWorkspace(*window_)) {
      child_ = std::move(child);
      child_->ShowRegularChild(
          *window_, base::BindOnce(&DesktopParts::NativeRegularChildReady,
                                   weak_.GetWeakPtr(), child_generation_));
      return;
    }
    WarnRegularChildOpenFailed();
  }

  bool ParkPrimaryIfChildExists(Desktop& source) {
    if (!child_ || window_.get() != &source)
      return false;
    if (child_published_ && !primary_parked_ && !child_->closing_ &&
        child_->tab_closes_.empty() && !source.closing_ &&
        source.tab_closes_.empty() && !source.profile_replacement_ &&
        !source.retiring_profile_page_ && !source.switching_space_ &&
        !javascript_dialogs::AppModalDialogQueue::GetInstance()
             ->HasActiveDialog()) {
      primary_parked_ = true;
      if (!source.ParkPrimaryForRegularChild(*child_))
        primary_parked_ = false;
    }
    return true;
  }

 private:
  void WorkspaceReady(std::string error) {
    if (!error.empty()) {
      LOG(ERROR) << error;
      chrome::ShowWarningMessageBoxAsync(
          nullptr, u"Aven", base::UTF8ToUTF16(error),
          base::BindOnce(
              [](base::WeakPtr<DesktopParts> parts, chrome::MessageBoxResult) {
                if (parts)
                  parts->WindowClosed();
              },
              weak_.GetWeakPtr()));
      return;
    }
    window_->ShowPrimary(
        base::BindOnce(&DesktopParts::NativePrimaryReady, weak_.GetWeakPtr()));
  }

  void NativePrimaryReady(bool ready) {
    if (primary_closed_)
      return;
    if (!ready) {
      WindowClosed();
      return;
    }
    window_->RestoreTabs();
    const auto args = base::CommandLine::ForCurrentProcess()->GetArgs();
    if (!args.empty()) {
      GURL url(base::FilePath(args.front()).AsUTF8Unsafe());
      if (IsPageURL(url))
        window_->Submit(url, true);
    }
  }

  void WindowClosed() {
    if (std::exchange(primary_closed_, true))
      return;
    if (!child_)
      keep_alive_.reset();
  }

  void ChildClosed(unsigned generation) {
    if (!child_ || generation != child_generation_)
      return;
    const bool published = std::exchange(child_published_, false);
    child_.reset();
    if (primary_closed_) {
      keep_alive_.reset();
      return;
    }
    if (!published)
      return;
    window_->RefreshAfterChildClose();
    if (std::exchange(primary_parked_, false))
      window_->ActivateRegularWindow();
  }

  void NativeRegularChildReady(unsigned generation, bool ready) {
    if (!child_ || generation != child_generation_)
      return;
    if (ready) {
      if (primary_closed_) {
        child_->CloseWindow();
        return;
      }
      child_published_ = true;
      child_->OpenCommandBar(true);
      return;
    }
    ChildClosed(generation);
    WarnRegularChildOpenFailed();
  }

  void WarnRegularChildOpenFailed() {
#if BUILDFLAG(IS_WIN)
    if (primary_closed_ || !window_->CanFocusAfterSpaceSwitch())
      return;
#endif
    chrome::ShowWarningMessageBoxAsync(nullptr, u"Aven",
                                       u"Could not open a new window.");
  }

  std::unique_ptr<ScopedKeepAlive> keep_alive_;
  std::unique_ptr<ScopedProfileKeepAlive> profile_alive_;
  std::unique_ptr<Desktop> window_;
  std::unique_ptr<Desktop> child_;
  unsigned child_generation_ = 0;
  bool child_published_ = false;
  bool primary_parked_ = false;
  bool primary_closed_ = false;
  base::WeakPtrFactory<DesktopParts> weak_{this};
};

struct Desktop::WorkspaceSpace {
  struct Tab {
    std::string id;
    std::string profile_id;
    GURL url;
    std::u16string title;
    bool selected;
    bool pending_web_navigation;
  };
  std::string space_id;
  std::string profile_id;
  std::vector<Tab> tabs;
};

struct Desktop::RegularWindow {
  using Handle = std::unique_ptr<AvenCoreRegularWindow,
                                 decltype(&aven_core_regular_window_close)>;

  explicit RegularWindow(Handle handle) : handle(std::move(handle)) {}

  Handle handle;
  // Release tab identities only after all child renderers have retired.
  std::set<std::string, std::less<>> tab_ids;
  base::WeakPtr<content::WebContents> borrowed_tab;
  std::set<std::string, std::less<>> borrowed_tab_predecessors;
  bool restore_borrowed_focus = false;
};

struct Desktop::ProfileReplacement {
  base::WeakPtr<content::WebContents> page;
  content::WeakDocumentPtr document;
  int64_t navigation;
  GURL source;
  GURL destination;
  std::string source_profile;
  std::string target_profile;
  bool waiting_for_unload = false;
};

class Desktop::SwiftWorkspace {
 public:
  struct Split {
    std::string id;
    std::string anchor;
    std::string selected;
    int32_t layout = AVEN_SPLIT_SIDE_BY_SIDE;
    std::vector<std::string> panes;
    bool valid = true;
  };

  SwiftWorkspace(const base::FilePath& directory,
                 const base::FilePath& path,
                 std::string& error) {
    const std::string name =
        base::GetNativeLibraryName("AvenCoreDesktopBridge");
    const base::FilePath library_path = directory.AppendASCII(name);
#if BUILDFLAG(IS_WIN)
    base::ScopedNativeLibrary library(::LoadLibraryExW(
        library_path.value().c_str(), nullptr,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32));
    if (!library.is_valid())
      PLOG(ERROR) << name;
#else
    base::ScopedNativeLibrary library(library_path);
    if (!library.is_valid())
      LOG(ERROR) << name << ": " << library.GetError()->ToString();
#endif
    if (!library.is_valid()) {
      error =
          "Could not load AvenCore. Check that the Swift library and its "
          "runtime dependencies are installed.";
      return;
    }
    const auto open =
        Symbol<&aven_core_workspace_open>(library, "aven_core_workspace_open");
    close_ = Symbol<&aven_core_workspace_close>(library,
                                                "aven_core_workspace_close");
    pinned_return_url_ = Symbol<&aven_core_workspace_pinned_return_url>(
        library, "aven_core_workspace_pinned_return_url");
    close_unloaded_pin_ = Symbol<&aven_core_workspace_close_unloaded_pin>(
        library, "aven_core_workspace_close_unloaded_pin");
    reorder_ordinary_tab_ = Symbol<&aven_core_workspace_reorder_ordinary_tab>(
        library, "aven_core_workspace_reorder_ordinary_tab");
    dispose_ =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    visit_workspace_ = Symbol<&aven_core_workspace_visit>(
        library, "aven_core_workspace_visit");
    open_regular_ = Symbol<&aven_core_regular_window_open>(
        library, "aven_core_regular_window_open");
    close_regular_ = Symbol<&aven_core_regular_window_close>(
        library, "aven_core_regular_window_close");
    visit_regular_ = Symbol<&aven_core_regular_window_visit>(
        library, "aven_core_regular_window_visit");
    select_regular_ = Symbol<&aven_core_regular_window_select>(
        library, "aven_core_regular_window_select");
    apply_regular_ = Symbol<&aven_core_regular_window_apply>(
        library, "aven_core_regular_window_apply");
    check_regular_profile_ =
        Symbol<&aven_core_regular_window_check_navigation_profile>(
            library, "aven_core_regular_window_check_navigation_profile");
    open_regular_command_ = Symbol<&aven_core_regular_window_command_open>(
        library, "aven_core_regular_window_command_open");
    begin_child_tab_close_ = Symbol<&aven_core_regular_window_begin_tab_close>(
        library, "aven_core_regular_window_begin_tab_close");
    finish_child_tab_close_ =
        Symbol<&aven_core_regular_window_finish_tab_close>(
            library, "aven_core_regular_window_finish_tab_close");
    visit_splits_ = Symbol<&aven_core_workspace_visit_splits>(
        library, "aven_core_workspace_visit_splits");
    visit_space_style_ = Symbol<&aven_core_workspace_visit_space_style>(
        library, "aven_core_workspace_visit_space_style");
    edit_space_ = Symbol<&aven_core_workspace_edit_space>(
        library, "aven_core_workspace_edit_space");
    resolve_shortcut_ =
        Symbol<&aven_core_workspace_resolve_navigation_shortcut>(
            library, "aven_core_workspace_resolve_navigation_shortcut");
    apply_ = Symbol<&aven_core_workspace_apply>(library,
                                                "aven_core_workspace_apply");
    get_primary_placement_ =
        Symbol<&aven_core_workspace_get_primary_window_placement>(
            library, "aven_core_workspace_get_primary_window_placement");
    set_primary_placement_ =
        Symbol<&aven_core_workspace_set_primary_window_placement>(
            library, "aven_core_workspace_set_primary_window_placement");
    check_profile_ = Symbol<&aven_core_workspace_check_navigation_profile>(
        library, "aven_core_workspace_check_navigation_profile");
    prepare_replacement_ =
        Symbol<&aven_core_workspace_prepare_profile_replacement>(
            library, "aven_core_workspace_prepare_profile_replacement");
    commit_replacement_ =
        Symbol<&aven_core_workspace_commit_profile_replacement>(
            library, "aven_core_workspace_commit_profile_replacement");
    acknowledge_replacement_ =
        Symbol<&aven_core_workspace_acknowledge_profile_replacement>(
            library, "aven_core_workspace_acknowledge_profile_replacement");
    find_ = Symbol<&aven_core_find_action>(library, "aven_core_find_action");
    open_command_ =
        Symbol<&aven_core_command_open>(library, "aven_core_command_open");
    close_command_ =
        Symbol<&aven_core_command_close>(library, "aven_core_command_close");
    set_query_ = Symbol<&aven_core_command_set_query>(
        library, "aven_core_command_set_query");
    visit_ =
        Symbol<&aven_core_command_visit>(library, "aven_core_command_visit");
    submit_ =
        Symbol<&aven_core_command_submit>(library, "aven_core_command_submit");
    begin_history_ = Symbol<&aven_core_command_begin_history>(
        library, "aven_core_command_begin_history");
    finish_history_ = Symbol<&aven_core_command_finish_history>(
        library, "aven_core_command_finish_history");
    history_unavailable_ = Symbol<&aven_core_command_history_unavailable>(
        library, "aven_core_command_history_unavailable");
    move_selection_ = Symbol<&aven_core_command_move_selection>(
        library, "aven_core_command_move_selection");
    clear_provider_ = Symbol<&aven_core_command_clear_provider>(
        library, "aven_core_command_clear_provider");
    provider_name_ = Symbol<&aven_core_command_provider_name>(
        library, "aven_core_command_provider_name");
    if (!open || !close_ || !dispose_ || !visit_workspace_ || !apply_ ||
        !check_profile_ || !find_ || !open_command_ || !close_command_ ||
        !set_query_ || !visit_ || !submit_) {
      error =
          "The installed AvenCore library does not match this version of "
          "Aven.";
      return;
    }

    // Even a failed Swift workspace open can register process-wide metadata.
    (void)library.release();
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    workspace_ = open(path.AsUTF8Unsafe().c_str(), &status, &message);
    const std::unique_ptr<char, decltype(dispose_)> owned(message, dispose_);
    if (!workspace_ || status != AVEN_WORKSPACE_OK) {
      error =
          owned && *owned ? owned.get() : "Could not open the Aven workspace.";
      return;
    }
  }

  ~SwiftWorkspace() {
    if (workspace_)
      close_(workspace_);
  }

  bool SupportsHistory() const {
    return begin_history_ && finish_history_ && history_unavailable_ &&
           move_selection_ && clear_provider_ && provider_name_;
  }

  bool SupportsRegularWindow() const {
    return open_regular_ && close_regular_ && visit_regular_ &&
           select_regular_ && apply_regular_ && check_regular_profile_ &&
           open_regular_command_;
  }

  std::unique_ptr<RegularWindow> OpenRegularWindow() const {
    if (!SupportsRegularWindow())
      return nullptr;
    RegularWindow::Handle handle(open_regular_(workspace_, nullptr),
                                 close_regular_);
    return handle ? std::make_unique<RegularWindow>(std::move(handle))
                  : nullptr;
  }

  bool SupportsChildTabClose() const {
    return begin_child_tab_close_ && finish_child_tab_close_;
  }

  std::pair<std::string, std::u16string> BeginChildTabClose(
      const RegularWindow& window,
      const std::string& tab,
      const std::string& page) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> token(
        begin_child_tab_close_(window.handle.get(), tab.c_str(), page.c_str(),
                               &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && token && *token)
      return {token.get(), {}};
    return {
        {},
        error ? base::UTF8ToUTF16(error.get()) : u"Could not close the tab."};
  }

  std::u16string FinishChildTabClose(const RegularWindow& window,
                                     const std::string& tab,
                                     const std::string& page,
                                     const std::string& token,
                                     bool approved) const {
    char* message = nullptr;
    const int32_t status =
        finish_child_tab_close_(window.handle.get(), tab.c_str(), page.c_str(),
                                token.c_str(), approved, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get()) : u"Could not close the tab.";
  }

  bool CanNavigate(const GURL& url,
                   const std::string& profile_id,
                   const std::string& tab_id,
                   const RegularWindow* window) const {
    if (!IsPageURL(url) || profile_id.empty())
      return false;
    const auto status =
        window
            ? check_regular_profile_(window->handle.get(), url.spec().c_str(),
                                     profile_id.c_str(), tab_id.c_str())
            : check_profile_(workspace_, url.spec().c_str(), profile_id.c_str(),
                             tab_id.c_str());
    return status == AVEN_NAVIGATION_PROFILE_ALLOWED;
  }

  bool SupportsProfileReplacement() const {
    return prepare_replacement_ && commit_replacement_ &&
           acknowledge_replacement_;
  }

  bool SupportsUnloadedPinClose() const { return close_unloaded_pin_; }

  bool SupportsPinnedReturn() const { return pinned_return_url_; }

  GURL PinnedReturnURL(const std::string& space, const std::string& tab) const {
    if (!pinned_return_url_)
      return {};
    const std::unique_ptr<char, decltype(dispose_)> address(
        pinned_return_url_(workspace_, space.c_str(), tab.c_str()), dispose_);
    return address ? GURL(address.get()) : GURL();
  }

  bool CloseUnloadedPin(const std::string& id) {
    CHECK(close_unloaded_pin_);
    char* message = nullptr;
    const auto status = close_unloaded_pin_(workspace_, id.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return true;
    WarnSaveFailure(error.get());
    return false;
  }

  std::string PrepareReplacement(const ProfileReplacement& route,
                                 const std::string& tab,
                                 const std::string& space) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    const std::unique_ptr<char, decltype(dispose_)> target(
        prepare_replacement_(workspace_, nullptr, tab.c_str(), space.c_str(),
                             route.source_profile.c_str(),
                             route.source.spec().c_str(),
                             route.destination.spec().c_str(), &status),
        dispose_);
    return status == AVEN_WORKSPACE_OK && target ? target.get() : "";
  }

  std::string CommitReplacement(const ProfileReplacement& route,
                                const std::string& tab,
                                const std::string& space) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> replacement(
        commit_replacement_(workspace_, nullptr, tab.c_str(), space.c_str(),
                            route.source_profile.c_str(),
                            route.source.spec().c_str(),
                            route.destination.spec().c_str(),
                            route.target_profile.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && replacement ? replacement.get() : "";
  }

  bool AcknowledgeReplacement(const std::string& tab,
                              const std::string& space,
                              const std::string& profile,
                              const GURL& pending,
                              const GURL& committed,
                              const std::u16string& title) const {
    char* message = nullptr;
    const auto status = acknowledge_replacement_(
        workspace_, nullptr, tab.c_str(), space.c_str(), profile.c_str(),
        pending.spec().c_str(), committed.spec().c_str(),
        base::UTF16ToUTF8(title).c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK;
  }

  AvenCoreFindAction FindAction(const std::string& text,
                                bool forward,
                                bool next) const {
    return static_cast<AvenCoreFindAction>(find_(text.c_str(), forward, next));
  }

  std::optional<SpaceEditorDraft> SpaceStyle(const std::string& id) const {
    std::optional<SpaceEditorDraft> style;
    if (visit_space_style_ && !id.empty()) {
      visit_space_style_(
          workspace_, id.c_str(), &style,
          [](void* context, const char* name, const char* symbol,
             const char* tint, int32_t appearance, double opacity, double grain,
             double effective_opacity, double, int32_t count, double hue,
             double spread, double saturation, double second_hue,
             double third_hue) {
            auto& draft = static_cast<std::optional<SpaceEditorDraft>*>(context)
                              ->emplace();
            draft.name = base::UTF8ToUTF16(name);
            draft.symbol = base::UTF8ToUTF16(symbol);
            if (opacity >= 0)
              draft.opacity = opacity;
            if (grain >= 0)
              draft.grain = grain;
            auto& value = draft.backdrop;
            if (appearance == AVEN_SPACE_LIGHT || appearance == AVEN_SPACE_DARK)
              value.dark = appearance == AVEN_SPACE_DARK;
            value.tint = tint;
            value.opacity = effective_opacity;
            if (count == 2 || count == 3) {
              draft.gradient_spread = spread;
              value.gradient = SpaceBackdropStyle::Gradient{
                  {hue, second_hue, third_hue}, saturation, count == 3};
            }
          });
    }
    if (style)
      style->id = id;
    return style;
  }

  bool SupportsSpaceEditing() const {
    return visit_space_style_ && edit_space_;
  }

  std::u16string EditSpace(const SpaceEditorDraft& draft,
                           std::u16string_view current_name) const {
    auto name = base::TrimWhitespace(draft.name, base::TRIM_ALL);
    if (name.empty())
      name = current_name;
    if (name.find(u'\0') != std::u16string_view::npos ||
        draft.symbol.find(u'\0') != std::u16string::npos ||
        draft.backdrop.tint.find('\0') != std::string::npos) {
      return u"Invalid Space details.";
    }
    const auto& style = draft.backdrop;
    const auto& gradient = style.gradient;
    const int appearance = !style.dark   ? AVEN_SPACE_AUTOMATIC
                           : *style.dark ? AVEN_SPACE_DARK
                                         : AVEN_SPACE_LIGHT;
    char* message = nullptr;
    const auto status = edit_space_(
        workspace_, draft.id.c_str(), base::UTF16ToUTF8(name).c_str(),
        base::UTF16ToUTF8(draft.symbol).c_str(), style.tint.c_str(), appearance,
        draft.opacity.value_or(-1), draft.grain.value_or(-1),
        gradient ? (gradient->third ? 3 : 2) : 0,
        gradient ? gradient->hues[0] : 0, draft.gradient_spread,
        gradient ? gradient->saturation : 0, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get())
                 : u"Could not save Space changes.";
  }

  WorkspaceSpace Space(std::string_view id = {},
                       const RegularWindow* window = nullptr) const {
    struct Request {
      std::string_view id;
      WorkspaceSpace result;
    } request{id, {}};
    Visit(window, &request,
          [](void* context, int32_t kind, const char* id, const char* space_id,
             const char* profile_id, const char* title, const char* url,
             const char*, uint32_t flags) {
            auto& [requested, projection] = *static_cast<Request*>(context);
            if (kind == AVEN_WORKSPACE_SPACE &&
                (requested.empty() ? (flags & AVEN_WORKSPACE_SELECTED)
                                   : requested == id)) {
              projection.space_id = id;
              projection.profile_id = profile_id;
            } else if (kind == AVEN_WORKSPACE_TAB &&
                       !projection.space_id.empty() &&
                       projection.space_id == space_id) {
              projection.tabs.push_back({
                  id,
                  profile_id,
                  GURL(url),
                  base::UTF8ToUTF16(title),
                  !!(flags & AVEN_WORKSPACE_SELECTED),
                  !!(flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION),
              });
            }
          });
    return std::move(request.result);
  }

  std::vector<SpaceDisplay> Spaces(const RegularWindow* window) const {
    std::vector<SpaceDisplay> spaces;
    Visit(window, &spaces,
          [](void* context, int32_t kind, const char* id, const char*,
             const char*, const char* title, const char*, const char* symbol,
             uint32_t flags) {
            if (kind == AVEN_WORKSPACE_SPACE) {
              static_cast<std::vector<SpaceDisplay>*>(context)->push_back(
                  {id, base::UTF8ToUTF16(title), base::UTF8ToUTF16(symbol),
                   !!(flags & AVEN_WORKSPACE_SELECTED)});
            }
          });
    return spaces;
  }

  std::optional<SidebarPreferences> GetSidebarPreferences() const {
    std::optional<SidebarPreferences> preferences;
    visit_workspace_(
        workspace_, &preferences,
        [](void* context, int32_t kind, const char*, const char*, const char*,
           const char*, const char*, const char*, uint32_t flags) {
          if (kind == AVEN_WORKSPACE_SIDEBAR) {
            *static_cast<std::optional<SidebarPreferences>*>(context) =
                SidebarPreferences{!!(flags & AVEN_WORKSPACE_VISIBLE),
                                   !!(flags & AVEN_WORKSPACE_RIGHT)};
          }
        });
    return preferences;
  }

  std::optional<gfx::Size> GetPrimaryWindowSize() const {
    const auto placement = ReadPrimaryPlacement();
    if (!placement)
      return std::nullopt;
    return PlacementSize(*placement);
  }

  void SavePrimaryWindowSize(const gfx::Size& size) {
    if (!SupportsPrimaryWindowPlacement() || size.IsEmpty())
      return;
    const auto previous = ReadPrimaryPlacement();
    if (previous && size == PlacementSize(*previous))
      return;
    // Keep an existing origin even though the Linux compositor owns position.
    SavePrimaryPlacement({previous ? previous->x : 0,
                          previous ? previous->y : 0,
                          static_cast<double>(size.width()),
                          static_cast<double>(size.height())});
  }

  bool SupportsPrimaryWindowPlacement() const {
    return get_primary_placement_ && set_primary_placement_;
  }

  std::optional<PrimaryWindowPlacement> ReadPrimaryPlacement() const {
    PrimaryWindowPlacement placement;
    if (!SupportsPrimaryWindowPlacement() ||
        get_primary_placement_(workspace_, &placement.x, &placement.y,
                               &placement.width,
                               &placement.height) != AVEN_WORKSPACE_OK) {
      return std::nullopt;
    }
    return placement;
  }

  void SavePrimaryPlacement(const PrimaryWindowPlacement& placement) {
    if (!SupportsPrimaryWindowPlacement())
      return;
    char* message = nullptr;
    const auto status =
        set_primary_placement_(workspace_, placement.x, placement.y,
                               placement.width, placement.height, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status != AVEN_WORKSPACE_OK && status != AVEN_WORKSPACE_UNSUPPORTED) {
      LOG(WARNING) << "Could not save the Aven primary window placement: "
                   << (error ? error.get() : "unknown workspace error");
    }
  }

  SidebarDisplay Sidebar(const RegularWindow* window) const {
    SidebarDisplay sidebar;
    Visit(window, &sidebar,
          [](void* context, int32_t kind, const char* id, const char*,
             const char*, const char* title, const char*, const char* icon,
             uint32_t flags) {
            auto& sidebar = *static_cast<SidebarDisplay*>(context);
            if (kind == AVEN_WORKSPACE_SPACE &&
                (flags & AVEN_WORKSPACE_SELECTED)) {
              sidebar.space_id = id;
              sidebar.space_title = base::UTF8ToUTF16(title);
              sidebar.pins_collapsed = flags & AVEN_WORKSPACE_COLLAPSED;
              return;
            }
            if (kind == AVEN_WORKSPACE_ESSENTIAL) {
              sidebar.essentials.push_back(
                  {id, {}, base::UTF8ToUTF16(title), base::UTF8ToUTF16(icon)});
              return;
            }
            using Kind = SidebarEntry::Kind;
            Kind entry;
            switch (kind) {
              case AVEN_WORKSPACE_PIN:
                entry = Kind::kPin;
                break;
              case AVEN_WORKSPACE_FOLDER:
                entry = Kind::kFolder;
                break;
              case AVEN_WORKSPACE_FOLDER_TAB:
                entry = Kind::kFolderTab;
                break;
              case AVEN_WORKSPACE_DIVIDER:
                entry = Kind::kDivider;
                break;
              case AVEN_WORKSPACE_NEW_TAB:
                entry = Kind::kNewTab;
                break;
              case AVEN_WORKSPACE_REGULAR:
                entry = Kind::kTab;
                break;
              default:
                return;
            }
            sidebar.entries.push_back({entry,
                                       id,
                                       {},
                                       base::UTF8ToUTF16(title),
                                       base::UTF8ToUTF16(icon),
                                       !!(flags & AVEN_WORKSPACE_COLLAPSED)});
          });
    return sidebar;
  }

  bool SupportsOrdinaryTabReorder() const { return reorder_ordinary_tab_; }

  std::u16string ReorderOrdinaryTab(const std::string& space_id,
                                    const std::string& tab_id,
                                    const std::string& anchor_id,
                                    bool after) {
    char* message = nullptr;
    const auto status =
        reorder_ordinary_tab_(workspace_, space_id.c_str(), tab_id.c_str(),
                              anchor_id.c_str(), after, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get())
                 : u"Could not reorder the tab.";
  }

  std::pair<std::string, bool> ResolveSpaceShortcut(int kind,
                                                    int ordinal) const {
    if (!resolve_shortcut_)
      return {};
    int32_t target = AVEN_SHORTCUT_TARGET_NONE;
    int32_t focus = 0;
    const std::unique_ptr<char, decltype(dispose_)> result(
        resolve_shortcut_(workspace_, kind, ordinal, false, &target, &focus),
        dispose_);
    if (target != AVEN_SHORTCUT_TARGET_SPACE || !result)
      return {};
    return {result.get(), !!focus};
  }

  std::set<std::string> ProfileIDs() const {
    std::set<std::string> ids;
    visit_workspace_(
        workspace_, &ids,
        [](void* context, int32_t kind, const char* id, const char*,
           const char*, const char*, const char*, const char*, uint32_t) {
          if (kind == AVEN_WORKSPACE_PROFILE)
            static_cast<std::set<std::string>*>(context)->insert(id);
        });
    return ids;
  }

  std::vector<Split> SplitGroups(bool& complete) const {
    complete = false;
    if (!visit_splits_)
      return {};
    struct Projection {
      std::vector<Split> groups;
      bool valid = true;
    } projection;
    visit_splits_(
        workspace_, &projection,
        [](void* context, const char* id, const char* anchor, int32_t layout,
           const char* selected, const char* pane, int32_t index) {
          auto& [groups, valid] = *static_cast<Projection*>(context);
          if (!*id) {
            valid = false;
            return;
          }
          auto group = std::ranges::find(groups, id, &Split::id);
          if (group == groups.end()) {
            groups.push_back({id, anchor, selected, layout, {}});
            group = std::prev(groups.end());
          }
          if (!*pane || group->anchor != anchor ||
              group->selected != selected || group->layout != layout ||
              index < 0 || index > 3 ||
              static_cast<size_t>(index) != group->panes.size() ||
              std::ranges::find(group->panes, pane) != group->panes.end()) {
            group->valid = false;
            return;
          }
          group->panes.emplace_back(pane);
        });
    const size_t removed =
        std::erase_if(projection.groups, [](const Split& split) {
          return !split.valid ||
                 std::ranges::find(split.panes, split.anchor) ==
                     split.panes.end() ||
                 (!split.selected.empty() &&
                  std::ranges::find(split.panes, split.selected) ==
                      split.panes.end());
        });
    complete = projection.valid && removed == 0;
    return std::move(projection.groups);
  }

  std::optional<std::string> Apply(AvenCoreWorkspaceAction action,
                                   const std::string& id = {},
                                   const std::string& value = {},
                                   const std::string& argument = {},
                                   const RegularWindow* window = nullptr,
                                   const std::string& profile = {},
                                   std::u16string* save_error = nullptr) {
    if (id.contains('\0') || value.contains('\0') || argument.contains('\0'))
      return std::nullopt;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> result(
        window ? apply_regular_(window->handle.get(), action, id.c_str(),
                                value.c_str(), argument.c_str(),
                                profile.c_str(), &status, &message)
               : apply_(workspace_, action, id.c_str(), value.c_str(),
                        argument.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return result ? result.get() : "";
    if (save_error) {
      *save_error = error ? base::UTF8ToUTF16(error.get())
                          : u"Could not save the workspace.";
    } else {
      WarnSaveFailure(error.get());
    }
    return std::nullopt;
  }

  bool Select(AvenCoreWorkspaceAction action,
              const std::string& id,
              const RegularWindow* window,
              std::u16string* selection_error = nullptr) {
    if (!window)
      return Apply(action, id).has_value();
    if (id.contains('\0'))
      return false;
    char* message = nullptr;
    const auto status =
        select_regular_(window->handle.get(), action, id.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return true;
    if (selection_error) {
      *selection_error = error ? base::UTF8ToUTF16(error.get())
                               : u"Could not save the workspace.";
    } else {
      WarnSaveFailure(error.get());
    }
    return false;
  }

  Destination Resolve(const std::string& input,
                      bool new_tab,
                      const RegularWindow* window) const {
    const std::unique_ptr<void, decltype(close_command_)> command(
        OpenCommand(!new_tab, window), close_command_);
    if (!command)
      return {{}, u"Search is unavailable"};
    set_query_(command.get(), input.c_str());
    struct Selection {
      int64_t next = 0;
      std::optional<int64_t> index;
      std::u16string label;
    } selection;
    // The source shell currently presents one action. Select it by kind even
    // when Swift ranks a provider shortcut or a tab match ahead of it.
    visit_(command.get(), &selection,
           [](void* context, int32_t kind, const char*, const char*,
              const char*, const char* action, int32_t, int32_t enabled) {
             auto& row = *static_cast<Selection*>(context);
             if (kind == AVEN_COMMAND_NAVIGATION) {
               row.label = base::UTF8ToUTF16(action);
               if (enabled)
                 row.index = row.next;
             }
             ++row.next;
           });
    if (!selection.index)
      return {{}, std::move(selection.label)};
    int32_t kind = AVEN_COMMAND_NONE;
    const std::unique_ptr<char, decltype(dispose_)> value(
        submit_(command.get(), *selection.index, false, &kind), dispose_);
    if (kind != AVEN_COMMAND_NAVIGATE || !value)
      return {{}, u"Cannot Open Address"};
    GURL url(value.get());
    if (!IsPageURL(url))
      return {{}, u"Cannot Open Address"};
    return {std::move(url), std::move(selection.label)};
  }

 private:
  friend class CommandSession;

  void Visit(const RegularWindow* window,
             void* context,
             AvenCoreWorkspaceVisitor visitor) const {
    if (window)
      visit_regular_(window->handle.get(), context, visitor);
    else
      visit_workspace_(workspace_, context, visitor);
  }

  AvenCoreCommandBarHandle OpenCommand(bool edit_current,
                                       const RegularWindow* window) const {
    return window ? open_regular_command_(window->handle.get(), edit_current)
                  : open_command_(workspace_, edit_current);
  }

  static gfx::Size PlacementSize(const PrimaryWindowPlacement& placement) {
    return {base::ClampRound(placement.width),
            base::ClampRound(placement.height)};
  }

  static void WarnSaveFailure(const char* error) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](std::u16string message) {
                         chrome::ShowWarningMessageBoxAsync(nullptr, u"Aven",
                                                            message);
                       },
                       error ? base::UTF8ToUTF16(error)
                             : u"Could not save the workspace."));
  }

  template <auto Function>
  static decltype(Function) Symbol(const base::ScopedNativeLibrary& library,
                                   const char* name) {
    return reinterpret_cast<decltype(Function)>(
        library.GetFunctionPointer(name));
  }

  decltype(&aven_core_workspace_close) close_ = nullptr;
  decltype(&aven_core_workspace_close_unloaded_pin) close_unloaded_pin_ =
      nullptr;
  decltype(&aven_core_workspace_reorder_ordinary_tab) reorder_ordinary_tab_ =
      nullptr;
  decltype(&aven_core_dispose_string) dispose_ = nullptr;
  decltype(&aven_core_workspace_visit) visit_workspace_ = nullptr;
  decltype(&aven_core_workspace_pinned_return_url) pinned_return_url_ = nullptr;
  decltype(&aven_core_regular_window_open) open_regular_ = nullptr;
  decltype(&aven_core_regular_window_close) close_regular_ = nullptr;
  decltype(&aven_core_regular_window_visit) visit_regular_ = nullptr;
  decltype(&aven_core_regular_window_select) select_regular_ = nullptr;
  decltype(&aven_core_regular_window_apply) apply_regular_ = nullptr;
  decltype(&aven_core_regular_window_check_navigation_profile)
      check_regular_profile_ = nullptr;
  decltype(&aven_core_regular_window_command_open) open_regular_command_ =
      nullptr;
  decltype(&aven_core_regular_window_begin_tab_close) begin_child_tab_close_ =
      nullptr;
  decltype(&aven_core_regular_window_finish_tab_close) finish_child_tab_close_ =
      nullptr;
  decltype(&aven_core_workspace_visit_splits) visit_splits_ = nullptr;
  decltype(&aven_core_workspace_visit_space_style) visit_space_style_ = nullptr;
  decltype(&aven_core_workspace_edit_space) edit_space_ = nullptr;
  decltype(&aven_core_workspace_resolve_navigation_shortcut) resolve_shortcut_ =
      nullptr;
  decltype(&aven_core_workspace_apply) apply_ = nullptr;
  decltype(&aven_core_workspace_get_primary_window_placement)
      get_primary_placement_ = nullptr;
  decltype(&aven_core_workspace_set_primary_window_placement)
      set_primary_placement_ = nullptr;
  decltype(&aven_core_workspace_check_navigation_profile) check_profile_ =
      nullptr;
  decltype(&aven_core_workspace_prepare_profile_replacement)
      prepare_replacement_ = nullptr;
  decltype(&aven_core_workspace_commit_profile_replacement)
      commit_replacement_ = nullptr;
  decltype(&aven_core_workspace_acknowledge_profile_replacement)
      acknowledge_replacement_ = nullptr;
  decltype(&aven_core_find_action) find_ = nullptr;
  decltype(&aven_core_command_open) open_command_ = nullptr;
  decltype(&aven_core_command_close) close_command_ = nullptr;
  decltype(&aven_core_command_set_query) set_query_ = nullptr;
  decltype(&aven_core_command_visit) visit_ = nullptr;
  decltype(&aven_core_command_submit) submit_ = nullptr;
  decltype(&aven_core_command_begin_history) begin_history_ = nullptr;
  decltype(&aven_core_command_finish_history) finish_history_ = nullptr;
  decltype(&aven_core_command_history_unavailable) history_unavailable_ =
      nullptr;
  decltype(&aven_core_command_move_selection) move_selection_ = nullptr;
  decltype(&aven_core_command_clear_provider) clear_provider_ = nullptr;
  decltype(&aven_core_command_provider_name) provider_name_ = nullptr;
  AvenCoreWorkspaceHandle workspace_ = nullptr;
};

class Desktop::CommandSession {
 public:
  CommandSession(SwiftWorkspace& workspace,
                 Desktop& desktop,
                 bool new_tab,
                 base::RepeatingClosure update)
      : workspace_(workspace),
        desktop_(desktop),
        new_tab_(new_tab),
        update_(std::move(update)),
        command_(workspace.OpenCommand(!new_tab, desktop.regular_window_.get()),
                 workspace.close_command_) {}

  bool valid() const { return !!command_; }
  bool new_tab() const { return new_tab_; }

  void Edit(std::u16string_view query) {
    std::string text;
    if (!base::UTF16ToUTF8(query.data(), query.size(), &text) ||
        text.contains('\0'))
      text.clear();
    workspace_->set_query_(command_.get(), text.c_str());
    RequestHistory();
  }

  void Move(int offset) { workspace_->move_selection_(command_.get(), offset); }

  std::u16string Provider() const {
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> name(
        workspace_->provider_name_(command_.get()), workspace_->dispose_);
    return name ? base::UTF8ToUTF16(name.get()) : std::u16string();
  }

  void ClearProvider() {
    workspace_->clear_provider_(command_.get());
    RequestHistory();
  }

  bool HistoryUnavailable() const {
    return workspace_->history_unavailable_(command_.get()) != 0;
  }

  std::vector<CommandRow> Rows() const {
    struct Projection {
      raw_ref<const Desktop> desktop;
      std::vector<CommandRow> rows;
    } projection{raw_ref<const Desktop>(*desktop_), {}};
    workspace_->visit_(
        command_.get(), &projection,
        [](void* context, int32_t kind, const char* id, const char* title,
           const char* detail, const char* action, int32_t selected,
           int32_t enabled) {
          auto& [desktop, rows] = *static_cast<Projection*>(context);
          CommandRowType type = CommandRowType::kNavigation;
          switch (kind) {
            case AVEN_COMMAND_PROVIDER:
              type = CommandRowType::kProvider;
              break;
            case AVEN_COMMAND_OPEN_TAB:
              type = CommandRowType::kOpenTab;
              break;
            case AVEN_COMMAND_CLOSED_TAB:
              type = CommandRowType::kClosedTab;
              break;
            case AVEN_COMMAND_HISTORY:
              type = CommandRowType::kHistory;
              break;
            case AVEN_COMMAND_NAVIGATION:
              break;
          }
          std::u16string label = base::UTF8ToUTF16(action);
          if (type == CommandRowType::kOpenTab && !desktop->OwnsTab(id)) {
            if (desktop->TabInOtherWindow(id)) {
              label = u"In another window";
              enabled = false;
            } else if (desktop->IsRegularChild()) {
              label = u"Unavailable in this window";
              enabled = false;
            }
          }
          rows.push_back({base::UTF8ToUTF16(title), base::UTF8ToUTF16(detail),
                          std::move(label), selected != 0, enabled != 0, type});
        });
    return std::move(projection.rows);
  }

  std::pair<int32_t, std::string> Submit(std::optional<size_t> index,
                                         bool provider_only) {
    int32_t kind = AVEN_COMMAND_NONE;
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> value(
        workspace_->submit_(command_.get(),
                            index ? static_cast<int64_t>(*index) : -1,
                            provider_only, &kind),
        workspace_->dispose_);
    if (kind == AVEN_COMMAND_USE_PROVIDER) {
      debounce_.Stop();
      tasks_.TryCancelAll();
    }
    return {kind, value ? value.get() : ""};
  }

 private:
  void RequestHistory() {
    tasks_.TryCancelAll();
    debounce_.Start(FROM_HERE, base::Milliseconds(100), this,
                    &CommandSession::QueryHistory);
  }

  void QueryHistory() {
    using OwnedString =
        std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
    char* profile_id = nullptr;
    char* query = nullptr;
    const OwnedString token(
        workspace_->begin_history_(command_.get(), &profile_id, &query),
        workspace_->dispose_);
    const OwnedString requested_profile(profile_id, workspace_->dispose_);
    const OwnedString search(query, workspace_->dispose_);
    if (!token || !requested_profile || !search) {
      return;
    }
    update_.Run();
    auto* profile = desktop_->LoadedProfile(requested_profile.get());
    auto* service = profile ? HistoryServiceFactory::GetForProfile(
                                  profile, ServiceAccessType::EXPLICIT_ACCESS)
                            : nullptr;
    if (!service) {
      if (workspace_->finish_history_(command_.get(), token.get(),
                                      requested_profile.get(), nullptr, nullptr,
                                      nullptr, -1)) {
        update_.Run();
      }
      return;
    }
    history::QueryOptions options;
    options.max_count = kHistoryLimit;
    options.matching_algorithm =
        query_parser::MatchingAlgorithm::ALWAYS_PREFIX_SEARCH;
    options.policy_for_404_visits = history::VisitQuery404sPolicy::kExclude404s;
    service->QueryHistory(
        base::UTF8ToUTF16(search.get()), options,
        base::BindOnce(&CommandSession::OnHistory, weak_.GetWeakPtr(),
                       std::string(token.get()),
                       std::string(requested_profile.get())),
        &tasks_);
  }

  void OnHistory(const std::string& token,
                 const std::string& profile_id,
                 history::QueryResults results) {
    std::array<const char*, kHistoryLimit> urls;
    std::array<std::string, kHistoryLimit> labels;
    std::array<const char*, kHistoryLimit> titles;
    std::array<double, kHistoryLimit> visited;
    size_t count = 0;
    for (const auto& row : results) {
      if (!IsPageURL(row.url()) || row.url().spec().size() > kHistoryURLLimit)
        continue;
      urls[count] = row.url().spec().c_str();
      labels[count] =
          base::UTF16ToUTF8(row.title().substr(0, kHistoryTitleLimit));
      titles[count] =
          labels[count].contains('\0') ? nullptr : labels[count].c_str();
      visited[count++] = row.visit_time().InSecondsFSinceUnixEpoch();
      if (count == kHistoryLimit)
        break;
    }
    if (workspace_->finish_history_(
            command_.get(), token.c_str(), profile_id.c_str(), urls.data(),
            titles.data(), visited.data(), static_cast<int32_t>(count))) {
      update_.Run();
    }
  }

  const raw_ref<SwiftWorkspace> workspace_;
  const raw_ref<Desktop> desktop_;
  const bool new_tab_;
  const base::RepeatingClosure update_;
  const std::unique_ptr<void, decltype(&aven_core_command_close)> command_;
  base::OneShotTimer debounce_;
  base::CancelableTaskTracker tasks_;
  base::WeakPtrFactory<CommandSession> weak_{this};
};

class Desktop::TabState final : public NavigationCheck,
                                public content::WebContentsObserver {
 public:
  TabState(base::WeakPtr<Desktop> desktop,
           content::WebContents* contents,
           bool save_history,
           std::string id,
           std::string space_id)
      : NavigationCheck(
            base::BindRepeating([](content::NavigationHandle& navigation) {
              using Throttle = content::NavigationThrottle;
              auto* page = navigation.GetWebContents();
              const auto* state = Get(page);
              auto* desktop = state ? state->desktop_.get() : nullptr;
              if (!desktop)
                return Throttle::BLOCK_REQUEST;
              if (page == desktop->retiring_profile_page_.get() ||
                  (desktop->IsRegularChild() &&
                   desktop->tab_closes_.contains(page))) {
                return Throttle::CANCEL_AND_IGNORE;
              }
              if (state->pending_web_navigation &&
                  state->pending_navigation_id !=
                      navigation.GetNavigationId()) {
                return Throttle::CANCEL_AND_IGNORE;
              }
              if (desktop->CanNavigate(navigation.GetURL(), page))
                return Throttle::PROCEED;
              return desktop->RouteProfileReplacement(navigation)
                         ? Throttle::CANCEL_AND_IGNORE
                         : Throttle::BLOCK_REQUEST;
            })),
        WebContentsObserver(contents),
        id(std::move(id)),
        space_id(std::move(space_id)),
        desktop_(std::move(desktop)),
        save_history_(save_history) {}

  static TabState* Get(content::WebContents* page) {
    return static_cast<TabState*>(page->GetUserData(&kNavigationCheckKey));
  }

  void SetOwner(base::WeakPtr<Desktop> desktop) {
    desktop_ = std::move(desktop);
  }

  bool HasCurrentSavedTitle() const {
    auto* page = web_contents();
    return !save_error && !unpresented_placeholder && !pending_web_navigation &&
           saved_url == page->GetLastCommittedURL() &&
           saved_title == page->GetTitle();
  }

  const std::string id;
  const std::string space_id;
  struct CloseLease {
    std::string token;
    content::WeakDocumentPtr document;
    GURL url;
  };
  struct PinReturnPrompt {
    content::WeakDocumentPtr document;
    base::WeakPtr<content::NavigationHandle> navigation;
  };
  std::string page_generation;
  std::optional<CloseLease> child_close_lease;
  std::optional<PinReturnPrompt> pending_pin_return_prompt;
  GURL saved_url;
  std::u16string saved_title;
  bool close_committed = false;
  bool save_error = false;
  bool load_saved_url = true;
  bool unpresented_placeholder = false;
  bool pending_web_navigation = false;
  bool attempted_pending_load = false;
  std::optional<url::Origin> pending_initiator;
  content::WeakDocumentPtr committed_profile_document;
  GURL committed_profile_url;
  int64_t navigation_id = 0;
  int64_t pending_navigation_id = 0;

 private:
  history::HistoryService* HistoryService() const {
    auto* profile =
        Profile::FromBrowserContext(web_contents()->GetBrowserContext());
    return profile->IsOffTheRecord()
               ? nullptr
               : HistoryServiceFactory::GetForProfile(
                     profile, ServiceAccessType::IMPLICIT_ACCESS);
  }

  void DidStartNavigation(content::NavigationHandle* handle) override {
    if (!handle->IsInPrimaryMainFrame())
      return;
    pending_pin_return_prompt.reset();
    unpresented_placeholder = false;
    navigation_id = handle->GetNavigationId();
    if (pending_initiator && !pending_navigation_id &&
        handle->GetURL() == saved_url &&
        handle->GetInitiatorOrigin() == pending_initiator) {
      pending_navigation_id = navigation_id;
      pending_initiator.reset();
    }
  }

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (!handle->IsInPrimaryMainFrame() || !handle->HasCommitted())
      return;
    if (pending_web_navigation && desktop_)
      desktop_->AcknowledgeProfileReplacement(*handle);
    if (!save_history_)
      return;
    history_url_ = GURL();
    const auto& url = handle->GetURL();
    if (handle->IsErrorPage() || !handle->ShouldUpdateHistory() ||
        !IsPageURL(url))
      return;
    auto* service = HistoryService();
    if (!service)
      return;
    const auto* entry = web_contents()->GetController().GetLastCommittedEntry();
    service->AddPage(
        url, entry->GetTimestamp(),
        history::ContextIDForWebContents(web_contents()), entry->GetUniqueID(),
        handle->GetReferrer().url, handle->GetRedirectChain(),
        handle->GetPageTransition(), history::SOURCE_BROWSED,
        handle->GetResponseHeaders() &&
                handle->GetResponseHeaders()->response_code() == 404
            ? history::VisitResponseCodeCategory::k404
            : history::VisitResponseCodeCategory::kNot404,
        handle->DidReplaceEntry());
    history_url_ = url;
    recorded_history_ = true;
    if (handle->IsSameDocument() ||
        handle->GetReloadType() != content::ReloadType::NONE)
      service->SetPageTitle(url, web_contents()->GetTitle());
  }

  void TitleWasSet(content::NavigationEntry* entry) override {
    if (entry && history_url_.is_valid() &&
        history_url_ == entry->GetVirtualURL()) {
      if (auto* service = HistoryService())
        service->SetPageTitle(history_url_, entry->GetTitleForDisplay());
    }
  }

  void DidStopLoading() override {
    TitleWasSet(web_contents()->GetController().GetLastCommittedEntry());
  }

  void WebContentsDestroyed() override {
    if (recorded_history_) {
      if (auto* service = HistoryService())
        service->ClearCachedDataForContextID(
            history::ContextIDForWebContents(web_contents()));
    }
  }

  GURL history_url_;
  bool recorded_history_ = false;
  base::WeakPtr<Desktop> desktop_;
  bool save_history_;
};

class Desktop::FindSession final : public content::WebContentsObserver {
 public:
  FindSession(Desktop& desktop, content::WebContents* page)
      : WebContentsObserver(page), desktop_(desktop) {}

  void Search(const std::u16string& text, bool forward, bool next) {
    if (dismiss_pending_)
      return;
    if (next && request_id_ < 0)
      next = false;
    if (!next) {
      total_ = 0;
      ordinal_ = 0;
      desktop_->UpdateFindCount(total_, ordinal_, false);
    }
    auto options = blink::mojom::FindOptions::New();
    options->forward = forward;
    options->new_session = !next;
    web_contents()->Find(text, std::move(options), false,
                         [this](int request_id) { request_id_ = request_id; });
  }

  void Stop() {
    request_id_ = -1;
    total_ = 0;
    ordinal_ = 0;
    if (web_contents())
      web_contents()->StopFinding(content::STOP_FIND_ACTION_CLEAR_SELECTION);
  }

 private:
  void DidReceiveFindReply(int request_id,
                           int number_of_matches,
                           const gfx::Rect&,
                           int active_match_ordinal,
                           bool final_update) override {
    if (request_id != request_id_ || web_contents() != desktop_->active())
      return;
    if (number_of_matches >= 0)
      total_ = number_of_matches;
    if (active_match_ordinal >= 0)
      ordinal_ = active_match_ordinal;
    if (!total_)
      ordinal_ = 0;
    desktop_->UpdateFindCount(total_, ordinal_, final_update);
  }

  void PrimaryPageChanged(content::Page&) override { ScheduleDismiss(); }

  void WebContentsDestroyed() override { ScheduleDismiss(); }

  void ScheduleDismiss() {
    if (dismiss_pending_)
      return;
    dismiss_pending_ = true;
    request_id_ = -1;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<FindSession> session) {
                         if (session)
                           session->desktop_->DismissFind(false);
                       },
                       weak_.GetWeakPtr()));
  }

  const raw_ref<Desktop> desktop_;
  int request_id_ = -1;
  int total_ = 0;
  int ordinal_ = 0;
  bool dismiss_pending_ = false;
  base::WeakPtrFactory<FindSession> weak_{this};
};

Desktop::Desktop(Profile* profile) : profile_(profile) {
  if (auto* search = TemplateURLServiceFactory::GetForProfile(profile_))
    search->Load();
}

Desktop::~Desktop() = default;

void Desktop::ShowPrimary(base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(Show());
}

bool Desktop::CanOpenRegularWindow() const {
  return parts_ && SupportsSwiftRegularWindow() &&
         CanOpenNativeRegularChild() && !switching_space_ &&
         !retiring_profile_page_ && CanSwitchSpace();
}

void Desktop::OpenRegularWindow() {
  if (!CanOpenRegularWindow())
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Desktop> source) {
                       if (source)
                         source->parts_->ShowRegularWindow(*source);
                     },
                     weak_.GetWeakPtr()));
}

bool Desktop::CanShowTabInNewWindow(content::WebContents* page) const {
#if BUILDFLAG(IS_LINUX)
  if (!page || page != active_ || !CanOpenRegularWindow() ||
      !parts_->CanBorrowRegularTab(*this) || !InActiveSpace(page)) {
    return false;
  }
  const auto* state = TabState::Get(page);
  const auto& url = page->GetLastCommittedURL();
  if (state->pending_web_navigation || state->close_committed ||
      state->save_error || state->unpresented_placeholder ||
      page->IsLoading() || page->GetController().NeedsReload() ||
      page->GetController().GetPendingEntry() || !IsPageURL(url) ||
      !CanNavigate(url, page) ||
      LoadedProfile(space_profile_id_) != page->GetBrowserContext()) {
    return false;
  }
  const auto space = swift_workspace_->Space(active_space_id_);
  const auto saved =
      std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
  if (saved == space.tabs.end() || !saved->selected ||
      saved->profile_id != space_profile_id_ || saved->pending_web_navigation) {
    return false;
  }
  const auto sidebar = swift_workspace_->Sidebar(nullptr);
  if (sidebar.space_id != active_space_id_ ||
      !std::ranges::any_of(sidebar.entries, [&](const auto& row) {
        return row.kind == SidebarEntry::Kind::kTab && row.id == state->id;
      })) {
    return false;
  }
  bool complete = false;
  const auto groups = swift_workspace_->SplitGroups(complete);
  return complete && std::ranges::none_of(groups, [&](const auto& split) {
           return std::ranges::contains(split.panes, state->id);
         });
#else
  return false;
#endif
}

void Desktop::ShowTabInNewWindow(content::WebContents* page) {
  if (CanShowTabInNewWindow(page) && CanFocusAfterSpaceSwitch())
    parts_->ShowTabInNewWindow(*this, page);
}

void DesktopParts::ShowTabInNewWindow(Desktop& source,
                                      content::WebContents* page) {
  auto child = CreateWindow(
      source.profile_, base::BindOnce(&DesktopParts::ChildClosed,
                                      weak_.GetWeakPtr(), ++child_generation_));
  child->parts_ = this;
  if (!child->OpenRegularWorkspace(source)) {
    source.ShowRegularWindowWarning(u"Could not open a new window",
                                    u"The tab is still open here.");
    return;
  }
  child_ = std::move(child);
  const auto& id = Desktop::TabState::Get(page)->id;
  std::u16string error;
  if (!child_->PrepareRegularTabHost() ||
      !source.swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, id,
                                       child_->regular_window_.get(), &error)) {
    // Keep the hidden child owned until its native close callback runs.
    child_->closing_ = true;
    child_->unloading_ = true;
    child_->CloseWindow();
    if (!error.empty())
      error += u"\n\n";
    error += u"The tab is still open here.";
    source.ShowRegularWindowWarning(u"Could not open a new window",
                                    std::move(error));
    return;
  }

  auto& child_window = *child_->regular_window_;
  child_window.borrowed_tab = page->GetWeakPtr();
  for (const auto& source_page : source.tabs_) {
    if (source_page.get() == page)
      break;
    child_window.borrowed_tab_predecessors.insert(
        Desktop::TabState::Get(source_page.get())->id);
  }
  child_published_ = true;
  source.MoveRegularTabTo(*child_, page, 0, true);
  child_->FocusRegularTabWhenActive(page);
  child_->PresentPreparedRegularTab();
}

bool DesktopParts::ReturnBorrowedTab(Desktop& source) {
  auto& child_window = *source.regular_window_;
  auto* page = child_window.borrowed_tab.get();
  if (!page)
    return true;
  auto* primary = window_.get();
  if (primary_closed_ || primary->closing_ || primary->switching_space_ ||
      !primary->tab_closes_.empty() || primary->profile_replacement_ ||
      primary->retiring_profile_page_ || page->IsLoading() ||
      page->GetController().GetPendingEntry() ||
      !primary->PrepareRegularTabHost()) {
    return false;
  }
  const auto* state = Desktop::TabState::Get(page);
  const auto space =
      primary->swift_workspace_->Space(primary->active_space_id_);
  const bool select = std::ranges::any_of(space.tabs, [&](const auto& tab) {
    return tab.selected && tab.id == state->id;
  });
  const bool focus = select && child_window.restore_borrowed_focus;
  const auto before =
      std::ranges::find_if(primary->tabs_, [&](const auto& tab) {
        return !child_window.borrowed_tab_predecessors.contains(
            Desktop::TabState::Get(tab.get())->id);
      });
  source.MoveRegularTabTo(*primary, page, before - primary->tabs_.begin(),
                          select);
  child_window.borrowed_tab.reset();
  child_window.borrowed_tab_predecessors.clear();
  if (focus)
    primary->FocusRegularTabWhenActive(page);
  return true;
}

bool Desktop::IsRegularChild() const {
  return !!regular_window_;
}

bool Desktop::HandleRegularChildOnPrimaryClose() {
  return parts_ && parts_->ParkPrimaryIfChildExists(*this);
}

bool Desktop::SupportsSwiftRegularWindow() const {
  return swift_workspace_ && swift_workspace_->SupportsRegularWindow();
}

bool Desktop::CanOpenNativeRegularChild() const {
  return BUILDFLAG(IS_LINUX);
}

void Desktop::ShowRegularChild(Desktop&, base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(Show());
}

void Desktop::ActivateRegularWindow() {}

bool Desktop::ParkPrimaryForRegularChild(Desktop& child) {
  ParkRegularWindow();
  child.ActivateRegularWindow();
  return true;
}

void Desktop::ParkRegularWindow() {}

bool Desktop::PrepareRegularTabHost() {
  return false;
}

void Desktop::PresentPreparedRegularTab() {}

void Desktop::FocusRegularTabWhenActive(content::WebContents* page) {}

void Desktop::ShowRegularWindowWarning(std::u16string title,
                                       std::u16string message) {}

void Desktop::ShowRegularTabCloseError(std::u16string message) {}

Desktop* Desktop::FindPendingBeforeUnloadWindow(content::WebContents* page) {
  if (!page)
    return nullptr;
  auto* owner = page->GetDelegate() == this
                    ? this
                    : (parts_ ? parts_->OtherWindow(*this) : nullptr);
  if (!owner || page->GetDelegate() != owner)
    return nullptr;
  if (owner->IsPendingWindowCloseCheck(page) ||
      owner->IsPendingTabCloseCheck(page)) {
    return owner;
  }
  if (owner->IsRegularChild() || owner->active_ != page || owner->closing_ ||
      !owner->tab_closes_.empty() || owner->switching_space_ ||
      owner->profile_replacement_ || owner->retiring_profile_page_ ||
      !owner->InActiveSpace(page)) {
    return nullptr;
  }
  const auto* state = TabState::Get(page);
  if (!state || !state->pending_pin_return_prompt)
    return nullptr;
  const auto& prompt = *state->pending_pin_return_prompt;
  const auto* pending = page->GetController().GetPendingEntry();
  return prompt.navigation && pending &&
                 prompt.navigation->GetNavigationEntry() == pending &&
                 prompt.document.AsRenderFrameHostIfValid() ==
                     page->GetPrimaryMainFrame() &&
                 owner->CanNavigate(prompt.navigation->GetURL(), page)
             ? owner
             : nullptr;
}

bool Desktop::HandlePlatformShortcut(int key, bool shift) {
  return false;
}

bool Desktop::CanFocusAfterSpaceSwitch() const {
  return true;
}

bool Desktop::PrepareSpaceSwitch() {
  return true;
}

void Desktop::FocusEmptyPage() {}

void Desktop::SpaceChanged() {}

bool Desktop::SupportsCommandHistory() const {
  return false;
}

bool Desktop::SupportsSplitView() const {
  return false;
}

bool Desktop::CanRankCommands() const {
  return SupportsCommandHistory() && swift_workspace_ &&
         swift_workspace_->SupportsHistory();
}

bool Desktop::BeginCommandBar(bool new_tab, base::RepeatingClosure update) {
  EndCommandBar();
  if (!CanRankCommands())
    return false;
  auto session = std::make_unique<CommandSession>(*swift_workspace_, *this,
                                                  new_tab, std::move(update));
  if (!session->valid())
    return false;
  command_ = std::move(session);
  return true;
}

void Desktop::EndCommandBar() {
  command_.reset();
}

void Desktop::EditCommandBar(std::u16string_view query) {
  command_->Edit(query);
}

void Desktop::MoveCommandSelection(int offset) {
  command_->Move(offset);
}

void Desktop::ClearCommandProvider() {
  command_->ClearProvider();
}

std::u16string Desktop::CommandProvider() const {
  return command_->Provider();
}

bool Desktop::CommandHistoryUnavailable() const {
  return command_->HistoryUnavailable();
}

std::vector<CommandRow> Desktop::CommandRows() const {
  return command_->Rows();
}

CommandSubmission Desktop::SubmitCommand(std::optional<size_t> row,
                                         bool provider_only) {
  if (!command_ || closing_)
    return CommandSubmission::kNone;
  auto [kind, value] = command_->Submit(row, provider_only);
  if (kind == AVEN_COMMAND_USE_PROVIDER)
    return CommandSubmission::kProvider;
  if (kind == AVEN_COMMAND_SELECT_TAB) {
    auto pages = tabs();
    auto selected = std::ranges::find_if(pages, [&](auto page) {
      return TabState::Get(page.get())->id == value;
    });
    if (selected == pages.end())
      return CommandSubmission::kNone;
    auto* page = selected->get();
    SelectSidebarPage(page->GetWeakPtr());
    return active_ == page ? CommandSubmission::kDismiss
                           : CommandSubmission::kNone;
  }
  const GURL url(value);
  const bool new_tab = command_->new_tab();
  if (kind != AVEN_COMMAND_NAVIGATE ||
      !CanNavigate(url, new_tab ? nullptr : active_.get()))
    return CommandSubmission::kNone;
  return Submit(url, new_tab) ? CommandSubmission::kDismiss
                              : CommandSubmission::kNone;
}

void Desktop::FindText(std::u16string_view text, bool forward, bool next) {
  if (!find_ || !active_ || find_->web_contents() != active_)
    return;
  next = next && text == find_query_;
  std::string utf8;
  if (!base::UTF16ToUTF8(text.data(), text.size(), &utf8) ||
      utf8.contains('\0'))
    utf8.clear();
  find_query_ = text;
  if (!swift_workspace_ && !utf8.empty()) {
    find_->Search(find_query_, forward, next);
    return;
  }
  const auto action = swift_workspace_
                          ? swift_workspace_->FindAction(utf8, forward, next)
                          : AVEN_FIND_STOP;
  switch (action) {
    case AVEN_FIND_STOP:
      find_->Stop();
      UpdateFindCount(0, 0, false);
      break;
    case AVEN_FIND_SEARCH_INITIAL_FORWARD:
      find_->Search(find_query_, true, false);
      break;
    case AVEN_FIND_SEARCH_INITIAL_BACKWARD:
      find_->Search(find_query_, false, false);
      break;
    case AVEN_FIND_SEARCH_NEXT_FORWARD:
      find_->Search(find_query_, true, true);
      break;
    case AVEN_FIND_SEARCH_NEXT_BACKWARD:
      find_->Search(find_query_, false, true);
      break;
  }
}

bool Desktop::DismissFind(bool focus_page) {
  if (!find_)
    return false;
  find_->Stop();
  find_.reset();
  HideFind();
  if (focus_page && active_)
    active_->Focus();
  return true;
}

void Desktop::OpenSwiftWorkspace(base::OnceCallback<void(std::string)> ready) {
  CHECK(!swift_workspace_);
  base::FilePath directory;
  if (!base::PathService::Get(base::DIR_EXE, &directory)) {
    std::move(ready).Run("Could not locate the Aven installation.");
    return;
  }
  std::string error;
  auto workspace = std::make_unique<SwiftWorkspace>(
      directory, profile_->GetPath().AppendASCII("Workspace.json"), error);
  if (!error.empty()) {
    std::move(ready).Run(std::move(error));
    return;
  }
  owned_swift_workspace_ = std::move(workspace);
  swift_workspace_ = owned_swift_workspace_.get();
  if (base::CommandLine::ForCurrentProcess()->HasSwitch(
          "aven-desktop-durable-downloads")) {
    download_index_ =
        std::make_unique<DesktopDownloadIndex>(directory, profile_->GetPath());
  }
  const auto space = swift_workspace_->Space();
  auto pending = PendingProfiles(space);
  if (!pending) {
    std::move(ready).Run("The workspace contains an invalid browser profile.");
    return;
  }
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  LoadWorkspaceProfiles(std::move(*pending), std::move(ready));
}

bool Desktop::OpenRegularWorkspace(Desktop& primary) {
  CHECK(!swift_workspace_);
  auto window = primary.swift_workspace_->OpenRegularWindow();
  if (!window)
    return false;
  auto space = primary.swift_workspace_->Space({}, window.get());
  if (space.space_id.empty() || space.space_id != primary.active_space_id_ ||
      space.profile_id != primary.space_profile_id_ ||
      !primary.LoadedProfile(space.profile_id) ||
      std::ranges::any_of(space.tabs, &WorkspaceSpace::Tab::selected)) {
    return false;
  }
  primary_ = &primary;
  swift_workspace_ = primary.swift_workspace_.get();
  regular_window_ = std::move(window);
  active_space_id_ = std::move(space.space_id);
  space_profile_id_ = std::move(space.profile_id);
  return true;
}

bool Desktop::OwnsTab(std::string_view id) const {
  if (regular_window_)
    return regular_window_->tab_ids.contains(id);
  return swift_workspace_ && std::ranges::any_of(tabs_, [&](const auto& page) {
           return TabState::Get(page.get())->id == id;
         });
}

bool Desktop::TabInOtherWindow(std::string_view id) const {
  const auto* other = parts_ ? parts_->OtherWindow(*this) : nullptr;
  return other && other->OwnsTab(id);
}

void Desktop::NotifyOtherWindowOfWorkspaceChange() {
  auto* other = parts_ ? parts_->OtherWindow(*this) : nullptr;
  if (other) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&Desktop::Update, other->weak_.GetWeakPtr()));
  }
}

void Desktop::RefreshAfterChildClose() {
  if (!swift_workspace_ || closing_)
    return;
  const auto space = swift_workspace_->Space(active_space_id_);
  for (const auto& tab : space.tabs) {
    if (!OwnsTab(tab.id) && LoadedProfile(tab.profile_id)) {
      RestoreTab(tab.id, space.space_id, tab.profile_id, tab.url, tab.title,
                 false, tab.pending_web_navigation);
    }
  }
  Update();
}

std::optional<std::vector<std::string>> Desktop::PendingProfiles(
    const WorkspaceSpace& space) const {
  if (space.space_id.empty())
    return std::nullopt;
  const auto profiles = swift_workspace_->ProfileIDs();
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  std::set<std::string> needed{space.profile_id};
  for (const auto& tab : space.tabs) {
    if (!IsRegularChild() || OwnsTab(tab.id))
      needed.insert(tab.profile_id);
  }
  std::vector<std::string> pending;
  for (const auto& id : needed) {
    if (!profiles.contains(id) || WorkspaceProfilePath(root, id).empty())
      return std::nullopt;
    if (!LoadedProfile(id))
      pending.push_back(id);
  }
  return pending;
}

void Desktop::LoadWorkspaceProfiles(std::vector<std::string> pending,
                                    WorkspaceReady ready) {
  if (pending.empty()) {
    std::move(ready).Run({});
    return;
  }
  auto id = std::move(pending.back());
  pending.pop_back();
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  const auto path = WorkspaceProfilePath(root, id);
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_BLOCKING},
      base::BindOnce(&IsWorkspaceProfilePathSafe, path),
      base::BindOnce(&Desktop::LoadWorkspaceProfile, weak_.GetWeakPtr(), path,
                     std::move(id), std::move(pending), std::move(ready)));
}

void Desktop::LoadWorkspaceProfile(base::FilePath path,
                                   std::string id,
                                   std::vector<std::string> remaining,
                                   WorkspaceReady ready,
                                   bool safe_path) {
  if (!safe_path) {
    std::move(ready).Run("An Aven browser profile path is unavailable.");
    return;
  }
  g_browser_process->profile_manager()->CreateProfileAsync(
      path,
      base::BindOnce(&Desktop::WorkspaceProfileLoaded, weak_.GetWeakPtr(), path,
                     std::move(id), std::move(remaining), std::move(ready)));
}

void Desktop::WorkspaceProfileLoaded(const base::FilePath& path,
                                     std::string id,
                                     std::vector<std::string> remaining,
                                     WorkspaceReady ready,
                                     Profile* profile) {
  if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord() ||
      profile->GetPath() != path || profile == profile_) {
    std::move(ready).Run("Could not open an Aven browser profile.");
    return;
  }
  auto& owner = primary_ ? *primary_ : *this;
  if (const auto existing = owner.workspace_profiles_.find(id);
      existing != owner.workspace_profiles_.end()) {
    if (existing->second.profile != profile) {
      std::move(ready).Run("An Aven browser profile changed while opening.");
      return;
    }
    LoadWorkspaceProfiles(std::move(remaining), std::move(ready));
    return;
  }
  auto keep_alive = ScopedProfileKeepAlive::TryAcquire(
      profile, ProfileKeepAliveOrigin::kBrowserWindow);
  if (!keep_alive) {
    std::move(ready).Run("An Aven browser profile is closing.");
    return;
  }
  owner.workspace_profiles_.emplace(
      id, LoadedContext{profile, std::move(keep_alive)});
  if (owner.download_index_)
    owner.download_index_->Observe(std::move(id), profile);
  LoadWorkspaceProfiles(std::move(remaining), std::move(ready));
}

Profile* Desktop::LoadedProfile(const std::string& id) const {
  const auto& profiles =
      primary_ ? primary_->workspace_profiles_ : workspace_profiles_;
  const auto profile = profiles.find(id);
  return profile == profiles.end() ? nullptr : profile->second.profile;
}

Profile* Desktop::NewTabProfile() const {
  return swift_workspace_ ? LoadedProfile(space_profile_id_) : profile_.get();
}

std::optional<SpaceBackdropStyle> Desktop::GetActiveSpaceBackdrop() const {
  auto style = swift_workspace_ ? swift_workspace_->SpaceStyle(active_space_id_)
                                : std::nullopt;
  return style ? std::optional(std::move(style->backdrop)) : std::nullopt;
}

std::optional<SpaceEditorDraft> Desktop::GetActiveSpaceEdit() const {
  if (IsRegularChild() || !CanSwitchSpace() || switching_space_ ||
      retiring_profile_page_ || !swift_workspace_->SupportsSpaceEditing() ||
      swift_workspace_->Space().space_id != active_space_id_) {
    return std::nullopt;
  }
  return swift_workspace_->SpaceStyle(active_space_id_);
}

std::u16string Desktop::SaveActiveSpaceEdit(const SpaceEditorDraft& draft) {
  if (IsRegularChild() || !CanSwitchSpace() || switching_space_ ||
      retiring_profile_page_ || draft.id.empty() ||
      draft.id != active_space_id_ ||
      !swift_workspace_->SupportsSpaceEditing()) {
    return u"This Space is unavailable for editing.";
  }
  if (swift_workspace_->Space().space_id != draft.id)
    return u"This Space is unavailable for editing.";
  const auto current = swift_workspace_->SpaceStyle(draft.id);
  if (!current)
    return u"This Space is unavailable for editing.";
  auto error = swift_workspace_->EditSpace(draft, current->name);
  if (error.empty())
    NotifyOtherWindowOfWorkspaceChange();
  return error;
}

std::vector<SpaceDisplay> Desktop::Spaces() const {
  return swift_workspace_ ? swift_workspace_->Spaces(regular_window_.get())
                          : std::vector<SpaceDisplay>();
}

std::optional<SidebarPreferences> Desktop::GetSidebarPreferences() const {
  return swift_workspace_ ? swift_workspace_->GetSidebarPreferences()
                          : std::nullopt;
}

bool Desktop::SetSidebarVisible(bool visible) {
  return !closing_ && (IsRegularChild() || !swift_workspace_ ||
                       swift_workspace_
                           ->Apply(AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE, {},
                                   visible ? "true" : "false")
                           .has_value());
}

bool Desktop::SetSidebarOnRight(bool right) {
  return !closing_ && (IsRegularChild() || !swift_workspace_ ||
                       swift_workspace_
                           ->Apply(AVEN_WORKSPACE_SET_SIDEBAR_POSITION, {},
                                   right ? "right" : "left")
                           .has_value());
}

bool Desktop::SupportsPrimaryWindowPlacement() const {
  return swift_workspace_ && !IsRegularChild() &&
         swift_workspace_->SupportsPrimaryWindowPlacement();
}

std::optional<PrimaryWindowPlacement> Desktop::GetPrimaryWindowPlacement()
    const {
  return swift_workspace_ && !IsRegularChild()
             ? swift_workspace_->ReadPrimaryPlacement()
             : std::nullopt;
}

void Desktop::SavePrimaryWindowPlacement(
    const PrimaryWindowPlacement& placement) {
  if (swift_workspace_ && !IsRegularChild())
    swift_workspace_->SavePrimaryPlacement(placement);
}

std::optional<gfx::Size> Desktop::GetPrimaryWindowSize() const {
  return swift_workspace_ && !IsRegularChild()
             ? swift_workspace_->GetPrimaryWindowSize()
             : std::nullopt;
}

void Desktop::SavePrimaryWindowSize(const gfx::Size& size) {
  if (swift_workspace_ && !IsRegularChild())
    swift_workspace_->SavePrimaryWindowSize(size);
}

bool Desktop::SupportsSpaceSwitching() const {
  return swift_workspace_ != nullptr;
}

bool Desktop::CanSwitchSpace() const {
  return SupportsSpaceSwitching() && !closing_ && tab_closes_.empty() &&
         !profile_replacement_ && !IsCommandBarOpen() &&
         !javascript_dialogs::AppModalDialogQueue::GetInstance()
              ->HasActiveDialog();
}

void Desktop::SelectSpace(std::string id, bool focus_page) {
  if (switching_space_ || id.empty() || id == active_space_id_ ||
      !CanSwitchSpace() || !PrepareSpaceSwitch()) {
    return;
  }
  auto pending =
      PendingProfiles(swift_workspace_->Space(id, regular_window_.get()));
  if (!pending) {
    chrome::ShowWarningMessageBoxAsync(
        nullptr, u"Aven", u"This Space has an invalid browser profile.");
    return;
  }
  switching_space_ = true;
  space_switch_canceled_ = false;
  LoadWorkspaceProfiles(
      std::move(*pending),
      base::BindOnce(&Desktop::FinishSpaceSwitch, weak_.GetWeakPtr(),
                     std::move(id), focus_page));
}

void Desktop::FinishSpaceSwitch(const std::string& id,
                                bool focus_page,
                                std::string error) {
  switching_space_ = false;
  if (space_switch_canceled_ || !CanSwitchSpace() ||
      swift_workspace_->Space({}, regular_window_.get()).space_id !=
          active_space_id_) {
    return;
  }
  auto space = swift_workspace_->Space(id, regular_window_.get());
  const auto pending = PendingProfiles(space);
  if (error.empty() && (!pending || !pending->empty()))
    error = "Could not open all browser profiles for this Space.";
  if (error.empty()) {
    for (const auto& page : tabs_) {
      const auto* state = TabState::Get(page.get());
      if (state->space_id != id)
        continue;
      const auto tab =
          std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
      if (tab == space.tabs.end() || state->close_committed ||
          LoadedProfile(tab->profile_id) != page->GetBrowserContext()) {
        error = "A live tab has a different browser profile for this Space.";
        break;
      }
    }
  }
  if (!error.empty()) {
    chrome::ShowWarningMessageBoxAsync(nullptr, u"Aven",
                                       base::UTF8ToUTF16(error));
    return;
  }
  if (!swift_workspace_->Select(AVEN_WORKSPACE_SELECT_SPACE, id,
                                regular_window_.get())) {
    return;
  }
  DismissFind(false);
  RestoreSpace(space, focus_page && CanFocusAfterSpaceSwitch());
}

bool Desktop::HandleSpaceShortcut(int key, bool control, bool alt) {
  if (IsRegularChild() || !SupportsSpaceSwitching() || !alt)
    return false;
  int kind = -1;
  int ordinal = 0;
  if (control && key == ui::VKEY_RIGHT) {
    kind = AVEN_SHORTCUT_NEXT_SPACE;
  } else if (control && key == ui::VKEY_LEFT) {
    kind = AVEN_SHORTCUT_PREVIOUS_SPACE;
  } else if (!control && key >= ui::VKEY_1 && key <= ui::VKEY_9) {
    kind = AVEN_SHORTCUT_NUMBERED_SPACE;
    ordinal = key - ui::VKEY_0;
  }
  if (kind < 0)
    return false;
  auto [id, focus] = swift_workspace_->ResolveSpaceShortcut(kind, ordinal);
  if (id.empty())
    return false;
  SelectSpace(std::move(id), focus);
  return true;
}

const std::string* Desktop::ProfileID(content::WebContents* page) const {
  auto* context = page ? page->GetBrowserContext() : NewTabProfile();
  const auto& profiles =
      primary_ ? primary_->workspace_profiles_ : workspace_profiles_;
  const auto profile = std::ranges::find_if(
      profiles,
      [context](const auto& known) { return known.second.profile == context; });
  return profile == profiles.end() ? nullptr : &profile->first;
}

void Desktop::RestoreTabs() {
  if (swift_workspace_)
    RestoreSpace(swift_workspace_->Space({}, regular_window_.get()), true);
}

void Desktop::RestoreSpace(const WorkspaceSpace& space, bool focus_page) {
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  active_ = nullptr;
  std::map<std::string_view, content::WebContents*> live;
  for (const auto& page : tabs_) {
    const auto* state = TabState::Get(page.get());
    if (state->space_id == space.space_id)
      live.emplace(state->id, page.get());
  }
  for (const auto& tab : space.tabs) {
    auto page = live.find(tab.id);
    if (page == live.end()) {
      if (!IsRegularChild() && !TabInOtherWindow(tab.id)) {
        RestoreTab(tab.id, space.space_id, tab.profile_id, tab.url, tab.title,
                   tab.selected, tab.pending_web_navigation);
      }
    } else if (tab.selected) {
      active_ = page->second;
    }
  }
  SpaceChanged();
  FocusActive(focus_page);
}

void Desktop::RestoreTab(const std::string& id,
                         const std::string& space_id,
                         const std::string& profile_id,
                         const GURL& url,
                         const std::u16string& title,
                         bool selected,
                         bool pending_web_navigation) {
  auto* profile = LoadedProfile(profile_id);
  CHECK(profile);
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  auto* contents = page.get();
  Add(std::move(page), selected, id, space_id);

  auto* state = TabState::Get(contents);
  state->unpresented_placeholder = true;
  if (pending_web_navigation) {
    state->saved_url = url;
    state->saved_title = title;
    state->pending_web_navigation = true;
    return;
  }

  // Preserve the row and its identity even if the saved address is unusable.
  const bool can_load = CanNavigate(url, contents);
  const GURL address = can_load ? url : GURL("about:blank");
  auto entry = content::NavigationEntry::Create();
  entry->SetURL(address);
  entry->SetTitle(title);
  std::vector<std::unique_ptr<content::NavigationEntry>> entries;
  entries.push_back(std::move(entry));
  state->saved_url = address;
  state->saved_title = title;
  state->load_saved_url = can_load;
  contents->GetController().Restore(0, content::RestoreType::kRestored,
                                    &entries);
}

bool Desktop::CanNavigate(const GURL& url, content::WebContents* page) const {
  if (page && (page->GetDelegate() != this ||
               (IsRegularChild() && tab_closes_.contains(page)))) {
    return false;
  }
  if (!swift_workspace_)
    return IsPageURL(url);
  const auto* state = page ? TabState::Get(page) : nullptr;
  const auto* profile_id = ProfileID(page);
  return profile_id && (!page || state) &&
         swift_workspace_->CanNavigate(url, *profile_id,
                                       state ? state->id : std::string(),
                                       regular_window_.get());
}

bool Desktop::SupportsProfileReplacement() const {
  return !IsRegularChild() && swift_workspace_ &&
         swift_workspace_->SupportsProfileReplacement() &&
         base::CommandLine::ForCurrentProcess()->HasSwitch(
             kProfileReplacementSwitch);
}

bool Desktop::RouteProfileReplacement(content::NavigationHandle& navigation) {
  auto* page = navigation.GetWebContents();
  auto* frame = page->GetPrimaryMainFrame();
  if (!SupportsProfileReplacement() || !IsPageURL(navigation.GetURL()) ||
      !navigation.IsRendererInitiated() ||
      !navigation.StartedWithTransientActivation() ||
      !navigation.WasInitiatedByLinkClick() ||
      navigation.GetInitiatorFrameToken() != frame->GetFrameToken() ||
      navigation.GetInitiatorProcessId() != frame->GetProcess()->GetID() ||
      navigation.WasStartedFromContextMenu() || navigation.IsHistory() ||
      navigation.GetRequestMethod() != "GET" || navigation.IsPost() ||
      navigation.GetPostData() ||
      !ui::PageTransitionCoreTypeIs(navigation.GetPageTransition(),
                                    ui::PAGE_TRANSITION_LINK) ||
      (navigation.GetPageTransition() & ui::PAGE_TRANSITION_CLIENT_REDIRECT) ||
      closing_ || switching_space_ || IsCommandBarOpen() ||
      !tab_closes_.empty() || !InActiveSpace(page)) {
    return false;
  }
  auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  const auto split = page != active_ ? GetActiveSplit() : std::nullopt;
  if (!profile || !state || state->pending_web_navigation ||
      state->navigation_id != navigation.GetNavigationId() ||
      state->saved_url != page->GetLastCommittedURL() ||
      !IsPageURL(state->saved_url) ||
      (page != active_ && (!split || std::ranges::find(split->pages, page) ==
                                         split->pages.end()))) {
    return false;
  }

  auto route = std::make_unique<ProfileReplacement>(
      ProfileReplacement{page->GetWeakPtr(),
                         frame->GetWeakDocumentPtr(),
                         navigation.GetNavigationId(),
                         state->saved_url,
                         navigation.GetURL(),
                         *profile,
                         {}});
  route->target_profile =
      swift_workspace_->PrepareReplacement(*route, state->id, state->space_id);
  if (route->target_profile.empty())
    return false;
  if (profile_replacement_ || retiring_profile_page_)
    return true;
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  if (WorkspaceProfilePath(root, route->target_profile).empty())
    return true;
  profile_replacement_ = std::move(route);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Desktop::PrepareProfileReplacement, weak_.GetWeakPtr(),
                     navigation.GetNavigationId(), std::string()));
  return true;
}

bool Desktop::RecheckProfileReplacement() const {
  const auto& route = *profile_replacement_;
  auto* page = route.page.get();
  if (!page || closing_ || switching_space_ || IsCommandBarOpen() ||
      !tab_closes_.empty() || !InActiveSpace(page) ||
      route.document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame() ||
      route.source != page->GetLastCommittedURL()) {
    return false;
  }
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  const auto split = page != active_ ? GetActiveSplit() : std::nullopt;
  return state && profile && *profile == route.source_profile &&
         state->navigation_id == route.navigation &&
         (!split
              ? page == active_
              : std::ranges::find(split->pages, page) != split->pages.end()) &&
         swift_workspace_->PrepareReplacement(
             route, state->id, state->space_id) == route.target_profile;
}

void Desktop::PrepareProfileReplacement(int64_t navigation_id,
                                        std::string error) {
  if (!profile_replacement_ ||
      profile_replacement_->navigation != navigation_id) {
    return;
  }
  if (!error.empty() || !RecheckProfileReplacement()) {
    profile_replacement_.reset();
    return;
  }
  auto& route = *profile_replacement_;
  if (!LoadedProfile(route.target_profile)) {
    LoadWorkspaceProfiles({route.target_profile},
                          base::BindOnce(&Desktop::PrepareProfileReplacement,
                                         weak_.GetWeakPtr(), navigation_id));
    return;
  }
  if (javascript_dialogs::AppModalDialogQueue::GetInstance()
          ->HasActiveDialog()) {
    profile_replacement_.reset();
    return;
  }
  auto* page = route.page.get();
  if (page->NeedToFireBeforeUnload() ||
      DevToolsWindow::NeedsToInterceptBeforeUnload(page)) {
    route.waiting_for_unload = true;
    if (!DevToolsWindow::InterceptPageBeforeUnload(page))
      page->DispatchBeforeUnload(false);
    return;
  }
  FinishProfileReplacement(navigation_id, true);
}

void Desktop::FinishProfileReplacement(int64_t navigation_id, bool approved) {
  if (!profile_replacement_ ||
      profile_replacement_->navigation != navigation_id) {
    return;
  }
  if (!approved || !RecheckProfileReplacement()) {
    profile_replacement_.reset();
    return;
  }
  const auto route = std::move(profile_replacement_);
  auto* page = route->page.get();
  auto* profile = LoadedProfile(route->target_profile);
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  if (!profile ||
      profile->GetPath() != WorkspaceProfilePath(root, route->target_profile) ||
      profile == page->GetBrowserContext() || !profile->IsRegularProfile() ||
      profile->IsOffTheRecord()) {
    return;
  }
  const auto slot = std::ranges::find(
      tabs_, page, &std::unique_ptr<content::WebContents>::get);
  if (slot == tabs_.end())
    return;
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  auto replacement = content::WebContents::Create(params);
  auto* replacement_page = replacement.get();
  if (!replacement_page || replacement_page->GetBrowserContext() != profile)
    return;

  const auto* old = TabState::Get(page);
  auto id = swift_workspace_->CommitReplacement(*route, old->id, old->space_id);
  if (id.empty()) {
    chrome::ShowWarningMessageBoxAsync(
        nullptr, u"Aven", u"Could not save the website profile change.");
    return;
  }
  if (find_ && find_->web_contents() == page)
    DismissFind(false);
  auto state = std::make_unique<TabState>(weak_.GetWeakPtr(), replacement_page,
                                          CanRankCommands(), std::move(id),
                                          old->space_id);
  state->saved_url = route->destination;
  state->pending_web_navigation = true;
  replacement_page->SetUserData(&kNavigationCheckKey, std::move(state));
  replacement_page->SetDelegate(this);
  if (active_ == page)
    active_ = replacement_page;
  retiring_profile_page_ = std::move(*slot);
  *slot = std::move(replacement);
  FocusActive(false);
  if (active_ == replacement_page && CanFocusAfterSpaceSwitch())
    replacement_page->Focus();
  page->ClosePage();
}

void Desktop::LoadVisiblePage(content::WebContents* page) {
  auto* state = TabState::Get(page);
  if (!state)
    return;
  state->unpresented_placeholder = false;
  if (!state->pending_web_navigation) {
    if (state->load_saved_url)
      page->GetController().LoadIfNecessary();
    return;
  }
  if (state->attempted_pending_load || !SupportsProfileReplacement() ||
      !CanNavigate(state->saved_url, page)) {
    RetryProfileAcknowledgment(page);
    return;
  }
  state->attempted_pending_load = true;
  content::NavigationController::LoadURLParams params(state->saved_url);
  // Transfer only the destination. Use an opaque initiator for web-link
  // cookie and Fetch Metadata semantics in the new context.
  state->pending_initiator.emplace();
  params.initiator_origin = state->pending_initiator;
  page->GetController().LoadURLWithParams(params);
}

void Desktop::AcknowledgeProfileReplacement(
    content::NavigationHandle& navigation) {
  auto* page = navigation.GetWebContents();
  auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  if (closing_ || !SupportsProfileReplacement() || !profile ||
      state->pending_navigation_id != navigation.GetNavigationId() ||
      state->navigation_id != state->pending_navigation_id ||
      navigation.IsSameDocument() || navigation.IsErrorPage() ||
      !IsPageURL(navigation.GetURL())) {
    return;
  }
  state->committed_profile_document =
      page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  state->committed_profile_url = navigation.GetURL();
  RetryProfileAcknowledgment(page);
}

void Desktop::RetryProfileAcknowledgment(content::WebContents* page) {
  auto* state = TabState::Get(page);
  if (!state->pending_web_navigation || closing_ ||
      !IsPageURL(state->committed_profile_url) ||
      state->committed_profile_url != page->GetLastCommittedURL() ||
      state->committed_profile_document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame()) {
    return;
  }
  const auto* profile = ProfileID(page);
  if (!profile || !SupportsProfileReplacement())
    return;
  const auto& title = page->GetTitle();
  if (swift_workspace_->AcknowledgeReplacement(
          state->id, state->space_id, *profile, state->saved_url,
          state->committed_profile_url, title)) {
    state->pending_web_navigation = false;
    state->saved_url = std::move(state->committed_profile_url);
    state->saved_title = title;
    state->committed_profile_document = {};
  } else {
    LOG(ERROR) << "Could not acknowledge a committed Aven profile replacement";
  }
}

Destination Desktop::Resolve(std::u16string_view input, bool new_tab) const {
  if (swift_workspace_) {
    std::string text;
    if (!base::UTF16ToUTF8(input.data(), input.size(), &text) ||
        text.contains('\0')) {
      return {{}, u"Cannot Open Address"};
    }
    return swift_workspace_->Resolve(text, new_tab, regular_window_.get());
  }
  input = base::TrimWhitespace(input, base::TRIM_ALL);
  if (input.empty())
    return {};

  const std::string text = base::UTF16ToUTF8(input);
  if (text.contains('\0'))
    return {{}, u"Cannot Open Address"};
  const GURL parsed(text);
  const GURL fixed = url_formatter::FixupURL(text);
  const bool no_space = input.find_first_of(u" \t\r\n") == input.npos;
  const bool host_like = fixed.host().contains('.') ||
                         fixed.HostIsIPAddress() || fixed.host() == "localhost";
  if (no_space &&
      (parsed.SchemeIsHTTPOrHTTPS() || (!text.contains("://") && host_like))) {
    if (IsPageURL(fixed))
      return {fixed, u"Open URL"};
    return {{}, u"Cannot Open Address"};
  }
  if (text.contains("://") || parsed.SchemeIs("javascript") ||
      parsed.SchemeIs("data") || parsed.SchemeIsFile() ||
      parsed.SchemeIs("chrome") || parsed.SchemeIs("vbscript") ||
      parsed.SchemeIs("devtools") || parsed.SchemeIs("about") ||
      parsed.SchemeIs("view-source") || parsed.SchemeIs("chrome-untrusted")) {
    return {{}, u"Cannot Open Address"};
  }
  if (auto* search = TemplateURLServiceFactory::GetForProfile(profile_)) {
    GURL url = search->GenerateSearchURLForDefaultSearchProvider(
        std::u16string(input));
    if (IsPageURL(url))
      return {url, u"Search the Web"};
  }
  return {{}, u"Search is unavailable"};
}

content::WebContents* Desktop::active() const {
  return active_;
}

bool Desktop::InActiveSpace(content::WebContents* page) const {
  if (!page || page->GetDelegate() != this)
    return false;
  if (!swift_workspace_)
    return true;
  const auto* state = TabState::Get(page);
  return state && state->space_id == active_space_id_;
}

std::vector<raw_ptr<content::WebContents>> Desktop::tabs() const {
  std::vector<raw_ptr<content::WebContents>> pages;
  for (const auto& page : tabs_) {
    if (InActiveSpace(page.get()))
      pages.push_back(page.get());
  }
  return pages;
}

void Desktop::Add(std::unique_ptr<content::WebContents> page,
                  bool activate,
                  std::string id,
                  std::string space_id) {
  if (swift_workspace_) {
    CHECK(!id.empty());
    CHECK(!space_id.empty());
    page->SetUserData(&kNavigationCheckKey,
                      std::make_unique<TabState>(
                          weak_.GetWeakPtr(), page.get(), CanRankCommands(),
                          std::move(id), std::move(space_id)));
  }
  page->SetDelegate(this);
  if (activate || (!swift_workspace_ && !active_))
    active_ = page.get();
  tabs_.push_back(std::move(page));
}

void Desktop::MoveRegularTabTo(Desktop& target,
                               content::WebContents* page,
                               size_t target_index,
                               bool select) {
  auto found = std::ranges::find(tabs_, page,
                                 &std::unique_ptr<content::WebContents>::get);
  CHECK(found != tabs_.end());
  auto* state = TabState::Get(page);
  CHECK_EQ(page->GetDelegate(), this);
  CHECK(!target.OwnsTab(state->id));
  if (find_ && find_->web_contents() == page)
    DismissFind(false);
  if (active_ == page)
    active_ = nullptr;
  if (regular_window_)
    regular_window_->tab_ids.erase(state->id);
  if (target.regular_window_)
    target.regular_window_->tab_ids.insert(state->id);
  target.tabs_.insert(target.tabs_.begin() + target_index, std::move(*found));
  tabs_.erase(found);
  state->SetOwner(target.weak_.GetWeakPtr());
  page->SetDelegate(&target);

  // Unmount the old WebView before making the page active in the new owner.
  Update();
  if (select)
    target.active_ = page;
  target.Update();
}

content::WebContents* Desktop::CreateTab(const GURL& url, bool activate) {
  auto* profile = NewTabProfile();
  if (!profile || !CanNavigate(url, nullptr))
    return nullptr;
  std::string id;
  if (swift_workspace_) {
    auto created = swift_workspace_->Apply(
        AVEN_WORKSPACE_ADD_TAB, regular_window_ ? active_space_id_ : "",
        url.spec(), {}, regular_window_.get(), space_profile_id_);
    if (!created || created->empty())
      return nullptr;
    id = std::move(*created);
    if (regular_window_)
      regular_window_->tab_ids.insert(id);
  }
  auto page =
      content::WebContents::Create(content::WebContents::CreateParams(profile));
  auto* contents = page.get();
  Add(std::move(page), activate, std::move(id), active_space_id_);
  Update();
  NotifyOtherWindowOfWorkspaceChange();
  return contents;
}

bool Desktop::Submit(const GURL& url, bool new_tab) {
  if (closing_ || (IsRegularChild() && !tab_closes_.empty()))
    return false;
  if (new_tab || !active_) {
    if (!CreateTab(url, true))
      return false;
  } else if ((swift_workspace_ &&
              TabState::Get(active_)->pending_web_navigation) ||
             !CanNavigate(url, active_.get())) {
    return false;
  }
  DismissFind(false);
  active_->GetController().LoadURL(url, content::Referrer(),
                                   ui::PAGE_TRANSITION_TYPED, {});
  active_->Focus();
  return true;
}

void Desktop::Select(size_t index) {
  const auto pages = tabs();
  if (index < pages.size())
    SelectSidebarPage(pages[index]->GetWeakPtr());
}

void Desktop::SelectSidebarPage(base::WeakPtr<content::WebContents> page) {
  if (page && !closing_ && SelectPage(page.get()))
    FocusActive();
}

bool Desktop::CanReorderOrdinarySidebarTab(content::WebContents* page) const {
  if (IsRegularChild() || !page || page->GetDelegate() != this ||
      switching_space_ || retiring_profile_page_ || !CanSwitchSpace() ||
      !swift_workspace_->SupportsOrdinaryTabReorder()) {
    return false;
  }
  const auto* state = TabState::Get(page);
  return state && state->space_id == active_space_id_ &&
         !state->pending_web_navigation && !state->close_committed;
}

std::u16string Desktop::ReorderOrdinarySidebarTab(
    const std::string& space_id,
    base::WeakPtr<content::WebContents> page,
    base::WeakPtr<content::WebContents> anchor,
    bool after) {
  if (space_id.empty() || space_id != active_space_id_ ||
      page.get() == anchor.get() || !CanReorderOrdinarySidebarTab(page.get()) ||
      !CanReorderOrdinarySidebarTab(anchor.get())) {
    return u"The tabs are no longer available for this move.";
  }
  auto error = swift_workspace_->ReorderOrdinaryTab(
      space_id, TabState::Get(page.get())->id, TabState::Get(anchor.get())->id,
      after);
  if (error.empty()) {
    Update();
    NotifyOtherWindowOfWorkspaceChange();
  }
  return error;
}

bool Desktop::CanChangeSidebarPin(content::WebContents* page) const {
  if (IsRegularChild() || !page || page->GetDelegate() != this ||
      switching_space_ || retiring_profile_page_ || !CanSwitchSpace() ||
      !InActiveSpace(page)) {
    return false;
  }
  const auto* state = TabState::Get(page);
  auto& controller = page->GetController();
  return state && !state->unpresented_placeholder &&
         !state->pending_web_navigation && !state->close_committed &&
         !state->save_error && !page->IsLoading() &&
         controller.GetLastCommittedEntry() && !controller.NeedsReload() &&
         !controller.GetPendingEntry() &&
         IsPageURL(page->GetLastCommittedURL()) &&
         page->GetPrimaryMainFrame()->IsRenderFrameLive();
}

std::optional<std::u16string> Desktop::ChangeSidebarPin(
    const std::string& space_id,
    base::WeakPtr<content::WebContents> page,
    SidebarEntry::Kind expected_kind) {
  using Kind = SidebarEntry::Kind;
  if (space_id.empty() || space_id != active_space_id_ ||
      !CanChangeSidebarPin(page.get()) ||
      (expected_kind != Kind::kTab && expected_kind != Kind::kPin &&
       expected_kind != Kind::kFolderTab)) {
    return std::nullopt;
  }
  const auto& id = TabState::Get(page.get())->id;
  const auto sidebar = swift_workspace_->Sidebar(nullptr);
  if (sidebar.space_id != space_id ||
      std::ranges::none_of(sidebar.entries, [&](const auto& entry) {
        return entry.kind == expected_kind && entry.id == id;
      })) {
    return std::nullopt;
  }
  bool complete = false;
  const auto groups = swift_workspace_->SplitGroups(complete);
  if (!complete || std::ranges::any_of(groups, [&](const auto& group) {
        return std::ranges::contains(group.panes, id);
      })) {
    return std::nullopt;
  }

  const bool pin = expected_kind == Kind::kTab;
  std::u16string error;
  if (!swift_workspace_->Apply(
          pin ? AVEN_WORKSPACE_PIN_TAB : AVEN_WORKSPACE_UNPIN_TAB, id, {}, {},
          nullptr, {}, &error)) {
    return (pin ? u"Could not pin the tab. " : u"Could not remove the pin. ") +
           error;
  }
  Update();
  NotifyOtherWindowOfWorkspaceChange();
  return std::u16string();
}

std::optional<int64_t> Desktop::SidebarRenameNavigationID(
    content::WebContents* page) const {
  if (!CanChangeSidebarPin(page))
    return std::nullopt;
  const auto* state = TabState::Get(page);
  if (!state->HasCurrentSavedTitle())
    return std::nullopt;
  return state->navigation_id;
}

std::optional<std::u16string> Desktop::RenameSidebarTab(
    const std::string& space_id,
    content::WebContents* page,
    SidebarEntry::Kind expected_kind,
    std::u16string_view original_title,
    std::u16string_view draft) {
  if (space_id.empty() || space_id != active_space_id_ ||
      !SidebarRenameNavigationID(page)) {
    return std::nullopt;
  }
  const auto& id = TabState::Get(page)->id;
  const auto sidebar = swift_workspace_->Sidebar(nullptr);
  const auto entry = std::ranges::find(sidebar.entries, id, &SidebarEntry::id);
  if (sidebar.space_id != space_id || entry == sidebar.entries.end() ||
      !entry->IsTab() || entry->kind != expected_kind) {
    return std::nullopt;
  }
  bool complete = false;
  const auto groups = swift_workspace_->SplitGroups(complete);
  if (!complete || std::ranges::any_of(groups, [&](const auto& group) {
        return std::ranges::contains(group.panes, id);
      })) {
    return std::nullopt;
  }

  const auto title = base::TrimWhitespace(draft, base::TRIM_ALL);
  if (title.empty() || title == original_title || title == entry->title)
    return std::u16string();
  std::u16string error;
  if (!swift_workspace_->Apply(AVEN_WORKSPACE_RENAME_TAB, id,
                               base::UTF16ToUTF8(title), {}, nullptr, {},
                               &error)) {
    return u"Could not rename the tab. " + error;
  }
  Update();
  NotifyOtherWindowOfWorkspaceChange();
  return std::u16string();
}

void Desktop::CloseSidebarPage(base::WeakPtr<content::WebContents> page) {
  if (page)
    RequestTabClose(page.get());
}

void Desktop::RunSidebarPinAction(base::WeakPtr<content::WebContents> page,
                                  const std::string& expected_space,
                                  SidebarPinAction expected_action) {
  // The action may remove the row whose native button dispatched it.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Desktop::PerformSidebarPinAction, weak_.GetWeakPtr(),
                     std::move(page), expected_space, expected_action));
}

SidebarPinAction Desktop::PinActionForPage(content::WebContents* page) const {
  const auto* state = TabState::Get(page);
  if (swift_workspace_->SupportsUnloadedPinClose() && page != active_ &&
      state->unpresented_placeholder && !state->pending_web_navigation &&
      page->GetVisibility() == content::Visibility::HIDDEN &&
      !page->IsLoading() && !page->GetController().GetPendingEntry() &&
      !page->NeedToFireBeforeUnloadOrUnloadEvents()) {
    return SidebarPinAction::kCloseUnloaded;
  }
  return SidebarPinAction::kReset;
}

void Desktop::PerformSidebarPinAction(base::WeakPtr<content::WebContents> page,
                                      const std::string& expected_space,
                                      SidebarPinAction expected_action) {
  if (!CanCloseSidebarTab(page.get()) || expected_space.empty() ||
      expected_space != active_space_id_ || switching_space_ ||
      retiring_profile_page_ || !CanSwitchSpace()) {
    return;
  }
  const auto sidebar = Sidebar();
  if (std::ranges::none_of(sidebar.entries, [&](const auto& row) {
        return row.page.get() == page.get() &&
               row.pin_action == expected_action;
      })) {
    return;
  }
  if (expected_action == SidebarPinAction::kReset) {
    RequestTabClose(page.get());
    return;
  }
  auto* state = TabState::Get(page.get());
  if (!swift_workspace_->CloseUnloadedPin(state->id))
    return;
  state->close_committed = true;
  Remove(page);
  DCHECK(!page);
  NotifyOtherWindowOfWorkspaceChange();
}

void Desktop::ReturnToSidebarPin(const std::string& space_id,
                                 base::WeakPtr<content::WebContents> page,
                                 SidebarEntry::Kind kind,
                                 const SidebarPinReturn& expected) {
  if (space_id != active_space_id_ || !CanChangeSidebarPin(page.get()))
    return;
  const auto sidebar = Sidebar();
  if (std::ranges::none_of(sidebar.entries,
                           [&](const auto& row) {
                             return row.page.get() == page.get() &&
                                    row.kind == kind &&
                                    row.pin_return == expected;
                           }) ||
      !SelectPage(page.get())) {
    return;
  }
  FocusActive();
  if (!page || page.get() != active_ || !CanChangeSidebarPin(page.get()) ||
      TabState::Get(page.get())->navigation_id != expected.navigation_id ||
      !CanNavigate(expected.destination, page.get())) {
    return;
  }
  // Chromium drives the prompt and invalidates this handle if the navigation
  // is cancelled or replaced before DidStartNavigation.
  auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  auto navigation = page->GetController().LoadURLWithParams(
      content::NavigationController::LoadURLParams(expected.destination));
  if (!page || !navigation ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame()) {
    return;
  }
  auto* state = TabState::Get(page.get());
  if (state && state->navigation_id == expected.navigation_id) {
    state->pending_pin_return_prompt =
        TabState::PinReturnPrompt{std::move(document), std::move(navigation)};
  }
}

bool Desktop::SelectPage(content::WebContents* page) {
  if (!InActiveSpace(page) || (IsRegularChild() && !tab_closes_.empty()))
    return false;
  if (swift_workspace_) {
    const auto* state = TabState::Get(page);
    if (tab_closes_.contains(page) || state->close_committed ||
        (page != active_ &&
         !swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, state->id,
                                   regular_window_.get()))) {
      return false;
    }
  }
  if (page != active_)
    DismissFind(false);
  active_ = page;
  return true;
}

SidebarDisplay Desktop::Sidebar() const {
  if (!swift_workspace_)
    return {};

  auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
  if (sidebar.space_id != active_space_id_)
    return {};
  sidebar.supports_pin_return = swift_workspace_->SupportsPinnedReturn();
  std::map<std::string_view, content::WebContents*> by_id;
  for (auto page : tabs())
    by_id.emplace(TabState::Get(page.get())->id, page.get());
  const auto resolve_page = [&](auto& row) {
    const auto match = by_id.find(row.id);
    if (match != by_id.end())
      row.page = match->second->GetWeakPtr();
    else
      row.in_other_window = TabInOtherWindow(row.id);
  };
  for (auto& essential : sidebar.essentials)
    resolve_page(essential);
  if (!IsRegularChild()) {
    std::erase_if(sidebar.essentials, [](const auto& essential) {
      return !essential.page && !essential.in_other_window;
    });
  }
  for (auto& row : sidebar.entries) {
    if (row.IsTab())
      resolve_page(row);
    if (row.kind == SidebarEntry::Kind::kTab && row.page &&
        !TabState::Get(row.page.get())->HasCurrentSavedTitle()) {
      row.title = row.page->GetTitle();
    }
    if (IsRegularChild() || !row.page || !row.IsPin())
      continue;
    const auto* state = TabState::Get(row.page.get());
    if (!state->close_committed)
      row.pin_action = PinActionForPage(row.page.get());
    if (!sidebar.supports_pin_return || state->unpresented_placeholder ||
        state->pending_web_navigation ||
        state->saved_url != row.page->GetLastCommittedURL()) {
      continue;
    }
    auto destination =
        swift_workspace_->PinnedReturnURL(sidebar.space_id, row.id);
    row.pin_away = IsPageURL(destination);
    if (row.pin_away && CanChangeSidebarPin(row.page.get()) &&
        CanNavigate(destination, row.page.get())) {
      row.pin_return =
          SidebarPinReturn{std::move(destination), state->navigation_id};
    }
  }
  return sidebar;
}

void Desktop::ToggleSidebarDisclosure(const std::string& expected_space,
                                      const std::string& folder_id) {
  if (IsRegularChild() || expected_space.empty() ||
      expected_space != active_space_id_ || switching_space_ ||
      !CanSwitchSpace()) {
    return;
  }
  const auto action = folder_id.empty() ? AVEN_WORKSPACE_TOGGLE_PINS
                                        : AVEN_WORKSPACE_TOGGLE_FOLDER;
  if (swift_workspace_->Apply(action, folder_id)) {
    Update();
    NotifyOtherWindowOfWorkspaceChange();
  }
}

std::optional<SplitGroup> Desktop::GetActiveSplit() const {
  if (!active_)
    return std::nullopt;
  auto groups = GetSplitGroups();
  const auto group =
      std::ranges::find(groups, active_.get(), &SplitGroup::selected);
  return group == groups.end() ? std::nullopt
                               : std::optional(std::move(*group));
}

std::vector<SplitGroup> Desktop::GetSplitGroups(bool* complete) const {
  if (IsRegularChild()) {
    if (complete)
      *complete = true;
    return {};
  }
  if (complete)
    *complete = false;
  std::vector<SplitGroup> groups;
  if (!swift_workspace_ || !SupportsSplitView())
    return groups;
  const auto layouts = std::to_array<std::pair<SplitLayout, size_t>>({
      {SplitLayout::kSideBySide, 2},
      {SplitLayout::kStacked, 2},
      {SplitLayout::kColumns, 3},
      {SplitLayout::kLeadingColumn, 3},
      {SplitLayout::kTrailingColumn, 3},
      {SplitLayout::kTopRow, 3},
      {SplitLayout::kBottomRow, 3},
      {SplitLayout::kGrid, 4},
  });
  std::map<std::string_view, content::WebContents*> by_id;
  for (auto page : tabs())
    by_id.emplace(TabState::Get(page.get())->id, page.get());
  std::set<content::WebContents*> grouped;
  bool valid_rows = false;
  const auto saved_groups = swift_workspace_->SplitGroups(valid_rows);
  for (const auto& saved : saved_groups) {
    if (saved.layout < 0 || static_cast<size_t>(saved.layout) >= layouts.size())
      continue;
    const auto [layout, count] = layouts[saved.layout];
    if (saved.panes.size() != count)
      continue;
    SplitGroup group{layout, nullptr, nullptr, {}};
    for (const auto& id : saved.panes) {
      const auto pane = by_id.find(id);
      if (pane == by_id.end() || grouped.contains(pane->second))
        break;
      group.pages.push_back(pane->second);
      if (id == saved.anchor)
        group.anchor = pane->second;
      if (id == saved.selected && pane->second == active_)
        group.selected = pane->second;
    }
    if (!group.anchor || group.pages.size() != count)
      continue;
    for (auto page : group.pages)
      grouped.insert(page.get());
    groups.push_back(std::move(group));
  }
  if (complete)
    *complete = valid_rows && groups.size() == saved_groups.size();
  return groups;
}

void Desktop::SelectFocusedPane(content::WebContents* page) {
  if (closing_ || page == active_)
    return;
  const auto split = GetActiveSplit();
  if (!split || std::ranges::find(split->pages, page) == split->pages.end())
    return;
  if (SelectPage(page))
    Update();
  else if (active_)
    active_->Focus();
}

void Desktop::FocusActive(bool focus_page) {
  Update();
  if (active_) {
    LoadVisiblePage(active_);
    if (const auto split = GetActiveSplit()) {
      for (auto page : split->pages) {
        if (page != active_)
          LoadVisiblePage(page);
      }
    }
    if (focus_page)
      active_->Focus();
  } else if (focus_page) {
    FocusEmptyPage();
  }
}

void Desktop::CloseTab(size_t index) {
  const auto pages = tabs();
  if (index < pages.size())
    RequestTabClose(pages[index].get());
}

bool Desktop::CanCloseSidebarTab(content::WebContents* page) const {
  return InActiveSpace(page) &&
         (!IsRegularChild() || swift_workspace_->SupportsChildTabClose());
}

bool Desktop::IsPendingTabCloseCheck(content::WebContents* page) const {
  const auto tab = tab_closes_.find(page);
  return tab != tab_closes_.end() && tab->second == TabClosePhase::kChecking;
}

void Desktop::RequestTabClose(content::WebContents* page) {
  if (closing_ || !CanCloseSidebarTab(page) || tab_closes_.contains(page) ||
      profile_replacement_ || page == retiring_profile_page_.get()) {
    return;
  }
  if (IsRegularChild()) {
    BeginChildTabClose(page);
    return;
  }
  space_switch_canceled_ = true;
  if (page->NeedToFireBeforeUnloadOrUnloadEvents()) {
    tab_closes_.emplace(page, TabClosePhase::kChecking);
    page->DispatchBeforeUnload(false);
  } else if (!swift_workspace_ || CommitTabClose(page)) {
    tab_closes_.emplace(page, TabClosePhase::kUnloading);
    page->ClosePage();
  }
}

void Desktop::BeginChildTabClose(content::WebContents* page) {
  auto* state = TabState::Get(page);
  if (!CanSwitchSpace() || state->pending_web_navigation ||
      state->close_committed || !OwnsTab(state->id) ||
      page->GetController().GetPendingEntry()) {
    return;
  }
  const auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
  if (sidebar.space_id != active_space_id_ ||
      std::ranges::none_of(sidebar.entries, [&](const auto& row) {
        return row.kind == SidebarEntry::Kind::kTab && row.id == state->id;
      })) {
    return;
  }
  if (state->page_generation.empty())
    state->page_generation = base::Uuid::GenerateRandomV4().AsLowercaseString();
  auto [token, error] = swift_workspace_->BeginChildTabClose(
      *regular_window_, state->id, state->page_generation);
  if (token.empty()) {
    ShowRegularTabCloseError(std::move(error));
    return;
  }
  state->child_close_lease = TabState::CloseLease{
      std::move(token), page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
      page->GetLastCommittedURL()};
  space_switch_canceled_ = true;
  tab_closes_.emplace(page, TabClosePhase::kChecking);
  if (!DevToolsWindow::InterceptPageBeforeUnload(page))
    page->DispatchBeforeUnload(false);
}

bool Desktop::FinishChildTabClose(content::WebContents* page, bool approved) {
  auto* state = TabState::Get(page);
  auto lease = std::exchange(state->child_close_lease, std::nullopt);
  CHECK(lease);
  const bool same_document = lease->document.AsRenderFrameHostIfValid() ==
                                 page->GetPrimaryMainFrame() &&
                             lease->url == page->GetLastCommittedURL() &&
                             !page->GetController().GetPendingEntry();
  const bool retire = approved && same_document;
  auto error = swift_workspace_->FinishChildTabClose(
      *regular_window_, state->id, state->page_generation, lease->token,
      retire);
  if (approved && !same_document && error.empty())
    error = u"The page changed before the tab could close.";
  if (!error.empty()) {
    ShowRegularTabCloseError(std::move(error));
    return false;
  }
  state->close_committed = retire;
  return retire;
}

void Desktop::Run(Command command) {
  if (closing_ || (IsRegularChild() && !tab_closes_.empty()))
    return;
  if (command == Command::kNewTab || command == Command::kLocation) {
    space_switch_canceled_ = true;
    DismissFind(false);
    OpenCommandBar(command == Command::kNewTab || !active_);
    return;
  }
  if (!active_)
    return;
  if (command == Command::kFind || command == Command::kFindNext ||
      command == Command::kFindPrevious) {
    if (!active_->IsDocumentOnLoadCompletedInPrimaryMainFrame())
      return;
    const bool focus = command == Command::kFind;
    const bool was_open = !!find_;
    if (!find_)
      find_ = std::make_unique<FindSession>(*this, active_);
    if (!ShowFind(focus)) {
      DismissFind(false);
      return;
    }
    if (!focus || !was_open)
      FindText(find_query_, command != Command::kFindPrevious, !focus);
    return;
  }

  auto& navigation = active_->GetController();
  switch (command) {
    case Command::kCloseTab:
      RequestTabClose(active_.get());
      break;
    case Command::kBack:
      if (navigation.CanGoBack())
        navigation.GoBack();
      break;
    case Command::kForward:
      if (navigation.CanGoForward())
        navigation.GoForward();
      break;
    case Command::kReload:
      if (active_->IsLoading())
        active_->Stop();
      else
        navigation.Reload(content::ReloadType::NORMAL, true);
      break;
    case Command::kDevTools:
      DevToolsWindow::OpenDevToolsWindow(
          active_, DevToolsOpenedByAction::kMainMenuOrMainShortcut);
      break;
    default:
      break;
  }
}

bool Desktop::RequestClose() {
  if (unloading_ && tabs_.empty())
    return true;
  if (closing_ || !tab_closes_.empty() || profile_replacement_ ||
      retiring_profile_page_ ||
      (IsRegularChild() &&
       javascript_dialogs::AppModalDialogQueue::GetInstance()
           ->HasActiveDialog())) {
    return false;
  }
  space_switch_canceled_ = true;
  if (tabs_.empty())
    return true;
  closing_ = true;
  const auto* borrowed =
      regular_window_ ? regular_window_->borrowed_tab.get() : nullptr;
  for (const auto& tab : tabs_) {
    if (tab.get() != borrowed)
      close_checks_.push_back(tab.get());
  }
  if (borrowed) {
    regular_window_->restore_borrowed_focus = CanFocusAfterSpaceSwitch();
    // Returning the only page can close the native window immediately.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&Desktop::CheckWindowClose, weak_.GetWeakPtr()));
  } else {
    CheckWindowClose();
  }
  return false;
}

void Desktop::CheckWindowClose() {
  if (!closing_ || unloading_ || checking_page_)
    return;
  while (!close_checks_.empty()) {
    auto* page = close_checks_.back().get();
    close_checks_.pop_back();
    if (page->NeedToFireBeforeUnload() ||
        DevToolsWindow::NeedsToInterceptBeforeUnload(page)) {
      checking_page_ = page;
      if (!DevToolsWindow::InterceptPageBeforeUnload(page))
        page->DispatchBeforeUnload(false);
      return;
    }
  }
  if (regular_window_ && regular_window_->borrowed_tab &&
      !parts_->ReturnBorrowedTab(*this)) {
    closing_ = false;
    ShowRegularWindowWarning(
        u"Could not close window",
        u"Could not return this tab. Try closing the window again.");
    return;
  }
  DismissFind(false);
  unloading_ = true;
  for (const auto& tab : tabs_)
    tab->ClosePage();
  if (tabs_.empty())
    CloseWindow();
}

void Desktop::BeforeUnloadFired(content::WebContents* page,
                                bool proceed,
                                bool* proceed_to_fire_unload) {
  *proceed_to_fire_unload = false;
  if (!page || page->GetDelegate() != this)
    return;
  if (profile_replacement_ && profile_replacement_->waiting_for_unload &&
      profile_replacement_->page.get() == page) {
    profile_replacement_->waiting_for_unload = false;
    DevToolsWindow::OnPageCloseCanceled(page);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&Desktop::FinishProfileReplacement, weak_.GetWeakPtr(),
                       profile_replacement_->navigation, proceed));
    return;
  }
  if (closing_ && !unloading_ && page == checking_page_) {
    checking_page_ = nullptr;
    DevToolsWindow::OnPageCloseCanceled(page);
    if (proceed) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Desktop::CheckWindowClose, weak_.GetWeakPtr()));
    } else {
      closing_ = false;
      close_checks_.clear();
    }
    return;
  }
  const auto tab = tab_closes_.find(page);
  if (tab == tab_closes_.end() || tab->second != TabClosePhase::kChecking)
    return;
  const bool close =
      IsRegularChild() ? FinishChildTabClose(page, proceed)
                       : proceed && (!swift_workspace_ || CommitTabClose(page));
  if (close) {
    tab->second = TabClosePhase::kUnloading;
    *proceed_to_fire_unload = true;
    return;
  }
  DevToolsWindow::OnPageCloseCanceled(page);
  tab_closes_.erase(tab);
}

void Desktop::CloseContents(content::WebContents* page) {
  if (!page || page->GetDelegate() != this)
    return;
  if (IsRegularChild() && !closing_) {
    const auto close = tab_closes_.find(page);
    if (close == tab_closes_.end() ||
        close->second != TabClosePhase::kUnloading)
      return;
  }
  if (retiring_profile_page_.get() == page) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> desktop,
               base::WeakPtr<content::WebContents> page) {
              if (desktop && page &&
                  desktop->retiring_profile_page_.get() == page.get()) {
                desktop->retiring_profile_page_.reset();
              }
            },
            weak_.GetWeakPtr(), page->GetWeakPtr()));
    return;
  }
  if (profile_replacement_ && profile_replacement_->page.get() == page)
    return;
  if (closing_ && !unloading_)
    return;
  if (!closing_) {
    space_switch_canceled_ = true;
    // Keep a posted renderer close from overlapping a new window preflight.
    const auto tab =
        tab_closes_.try_emplace(page, TabClosePhase::kUnloading).first;
    if (tab->second != TabClosePhase::kUnloading)
      return;
  }
  // WebContents can still be executing its close callback.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Desktop::Remove, weak_.GetWeakPtr(), page->GetWeakPtr()));
}

bool Desktop::CommitTabClose(content::WebContents* page) {
  DCHECK(!IsRegularChild());
  auto* state = TabState::Get(page);
  if (!state->close_committed) {
    const std::string id = state->id;
    const auto closed = swift_workspace_->Apply(AVEN_WORKSPACE_CLOSE_TAB, id);
    state->close_committed = closed.has_value();
    if (state->close_committed)
      NotifyOtherWindowOfWorkspaceChange();
  }
  return state->close_committed;
}

void Desktop::Remove(base::WeakPtr<content::WebContents> closing) {
  auto* page = closing.get();
  if (!page || (closing_ && !unloading_))
    return;
  auto found = std::ranges::find(tabs_, page,
                                 &std::unique_ptr<content::WebContents>::get);
  if (found == tabs_.end())
    return;
  std::string closed_id;
  std::string closed_space;
  const bool was_active_space = InActiveSpace(page);
  const bool was_selected = active_ == page;
  if (find_ && find_->web_contents() == page)
    DismissFind(false);
  if (swift_workspace_ && !closing_) {
    auto* state = TabState::Get(page);
    if (IsRegularChild() && !state->close_committed)
      return;
    closed_id = state->id;
    closed_space = state->space_id;
    if (!IsRegularChild())
      CommitTabClose(page);
  }
  const size_t index = found - tabs_.begin();
  auto closing_page = std::move(*found);
  tab_closes_.erase(page);
  tabs_.erase(found);
  if (swift_workspace_ && !closing_) {
    if (was_active_space)
      active_ = nullptr;
    for (const auto& saved :
         swift_workspace_->Space(closed_space, regular_window_.get()).tabs) {
      if (!IsRegularChild() && saved.id == closed_id) {
        RestoreTab(saved.id, closed_space, saved.profile_id, saved.url,
                   saved.title, was_active_space && saved.selected,
                   saved.pending_web_navigation);
        std::rotate(tabs_.begin() + index, tabs_.end() - 1, tabs_.end());
      } else if (was_active_space && saved.selected) {
        const auto selected = std::ranges::find_if(tabs_, [&](const auto& tab) {
          return TabState::Get(tab.get())->id == saved.id;
        });
        if (selected != tabs_.end())
          active_ = selected->get();
      }
    }
  } else if (active_ == page) {
    active_ = closing_ || tabs_.empty()
                  ? nullptr
                  : tabs_[std::min(index, tabs_.size() - 1)].get();
  }
  if (closing_) {
    Update();
  } else if (was_active_space) {
    FocusActive(was_selected &&
                (!IsRegularChild() || CanFocusAfterSpaceSwitch()));
  }
  if (IsRegularChild() && !closing_) {
    closing_page.reset();
    regular_window_->tab_ids.erase(closed_id);
    NotifyOtherWindowOfWorkspaceChange();
  }
  if (unloading_ && tabs_.empty())
    CloseWindow();
}

content::WebContents* Desktop::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (closing_ || (source && source == retiring_profile_page_.get()) ||
      (IsRegularChild() && source && tab_closes_.contains(source)) ||
      !IsPageURL(params.url)) {
    return nullptr;
  }

  content::WebContents* destination = source ? source : active_.get();
  if (swift_workspace_) {
    if (params.is_renderer_initiated && !source)
      return nullptr;
    auto* context =
        params.disposition == WindowOpenDisposition::kCurrentTab
            ? (destination ? destination->GetBrowserContext() : nullptr)
            : NewTabProfile();
    if (!context || (source && source->GetBrowserContext() != context) ||
        (params.source_site_instance &&
         params.source_site_instance->GetBrowserContext() != context)) {
      return nullptr;
    }
  }
  switch (params.disposition) {
    case WindowOpenDisposition::kCurrentTab:
      if (!destination || !CanNavigate(params.url, destination))
        return nullptr;
      break;
    case WindowOpenDisposition::kNewForegroundTab:
    case WindowOpenDisposition::kNewBackgroundTab:
    case WindowOpenDisposition::kNewWindow:
    case WindowOpenDisposition::kNewPopup: {
      // The Swift add operation selects the new tab. Defer background
      // creation until the shared workspace supports inserting without focus.
      if (!params.user_gesture ||
          (swift_workspace_ &&
           (params.disposition == WindowOpenDisposition::kNewBackgroundTab ||
            (source && !InActiveSpace(source))))) {
        return nullptr;
      }
      destination =
          CreateTab(params.url, params.disposition !=
                                    WindowOpenDisposition::kNewBackgroundTab);
      if (!destination)
        return nullptr;
      break;
    }
    default:
      return nullptr;
  }

  auto navigation = destination->GetController().LoadURLWithParams(
      content::NavigationController::LoadURLParams(params));
  if (callback && navigation)
    std::move(callback).Run(*navigation);
  return destination;
}

void Desktop::NavigationStateChanged(content::WebContents* page,
                                     content::InvalidateTypes) {
  SaveTab(page);
  if (InActiveSpace(page))
    Update();
}

void Desktop::LoadingStateChanged(content::WebContents* page, bool) {
  if (InActiveSpace(page))
    Update();
}

void Desktop::ActivateContents(content::WebContents* page) {
  if (page != active_ &&
      std::ranges::find(tabs_, page,
                        &std::unique_ptr<content::WebContents>::get) !=
          tabs_.end()) {
    SelectSidebarPage(page->GetWeakPtr());
  }
}

void Desktop::SaveTab(content::WebContents* page) {
  if (!swift_workspace_ || closing_ || page->GetController().NeedsReload())
    return;
  auto* state = TabState::Get(page);
  if (!state || state->close_committed || state->save_error ||
      state->pending_web_navigation || page == retiring_profile_page_.get()) {
    return;
  }
  const auto& url = page->GetLastCommittedURL();
  const auto& title = page->GetTitle();
  const auto* profile = ProfileID(page);
  if (!profile || !CanNavigate(url, page) ||
      (url == state->saved_url && title == state->saved_title)) {
    return;
  }
  if (swift_workspace_->Apply(AVEN_WORKSPACE_UPDATE_TAB, state->id, url.spec(),
                              base::UTF16ToUTF8(title), regular_window_.get(),
                              *profile)) {
    state->saved_url = url;
    state->saved_title = title;
    state->load_saved_url = true;
    NotifyOtherWindowOfWorkspaceChange();
  } else {
    state->save_error = true;
  }
}

bool Desktop::IsContentsActive(content::WebContents* page) {
  return active_ == page;
}

content::JavaScriptDialogManager* Desktop::GetJavaScriptDialogManager(
    content::WebContents*) {
  return javascript_dialogs::AppModalDialogManager::GetInstance();
}

content::WebContents* Desktop::AddNewContents(
    content::WebContents*,
    std::unique_ptr<content::WebContents> page,
    const GURL&,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures&,
    bool user_gesture,
    bool* was_blocked) {
  if (!user_gesture || closing_ || swift_workspace_) {
    if (was_blocked)
      *was_blocked = true;
    return nullptr;
  }
  auto* result = page.get();
  Add(std::move(page), disposition != WindowOpenDisposition::kNewBackgroundTab);
  Update();
  return result;
}

content::KeyboardEventProcessingResult Desktop::PreHandleKeyboardEvent(
    content::WebContents* page,
    const input::NativeWebKeyboardEvent& event) {
  using Result = content::KeyboardEventProcessingResult;
  if (!InActiveSpace(page) ||
      event.GetType() != blink::WebInputEvent::Type::kRawKeyDown)
    return Result::NOT_HANDLED;
  const int modifiers =
      event.GetModifiers() &
      (blink::WebInputEvent::kControlKey | blink::WebInputEvent::kShiftKey |
       blink::WebInputEvent::kAltKey | blink::WebInputEvent::kMetaKey);
  if (!(modifiers &
        (blink::WebInputEvent::kShiftKey | blink::WebInputEvent::kMetaKey)) &&
      HandleSpaceShortcut(event.windows_key_code,
                          modifiers & blink::WebInputEvent::kControlKey,
                          modifiers & blink::WebInputEvent::kAltKey)) {
    return Result::HANDLED;
  }
  if (!closing_ &&
      (modifiers == blink::WebInputEvent::kControlKey ||
       modifiers == (blink::WebInputEvent::kControlKey |
                     blink::WebInputEvent::kShiftKey)) &&
      HandlePlatformShortcut(event.windows_key_code,
                             modifiers & blink::WebInputEvent::kShiftKey)) {
    return Result::HANDLED;
  }
  if (modifiers == 0 && event.windows_key_code == ui::VKEY_ESCAPE &&
      DismissFind(true)) {
    return Result::HANDLED;
  }
  if (event.windows_key_code == ui::VKEY_G &&
      modifiers == (blink::WebInputEvent::kControlKey |
                    blink::WebInputEvent::kShiftKey)) {
    Run(Command::kFindPrevious);
    return Result::HANDLED;
  }
  if (modifiers == blink::WebInputEvent::kControlKey) {
    switch (event.windows_key_code) {
      case ui::VKEY_N:
        if (!CanOpenRegularWindow())
          break;
        OpenRegularWindow();
        return Result::HANDLED;
      case ui::VKEY_T:
        Run(Command::kNewTab);
        return Result::HANDLED;
      case ui::VKEY_L:
        Run(Command::kLocation);
        return Result::HANDLED;
      case ui::VKEY_W:
        Run(Command::kCloseTab);
        return Result::HANDLED;
      case ui::VKEY_R:
        Run(Command::kReload);
        return Result::HANDLED;
      case ui::VKEY_F:
        Run(Command::kFind);
        return Result::HANDLED;
      case ui::VKEY_G:
        Run(Command::kFindNext);
        return Result::HANDLED;
    }
  }
  if (event.windows_key_code == ui::VKEY_F12 && !modifiers) {
    Run(Command::kDevTools);
    return Result::HANDLED;
  }
  return Result::NOT_HANDLED;
}

std::unique_ptr<ChromeBrowserMainExtraParts> CreateDesktopParts() {
  return std::make_unique<DesktopParts>();
}

void AddDesktopNavigationThrottle(
    content::NavigationThrottleRegistry& registry) {
  auto& navigation = registry.GetNavigationHandle();
  if (!navigation.IsInPrimaryMainFrame())
    return;
  const auto* check = static_cast<const NavigationCheck*>(
      navigation.GetWebContents()->GetUserData(&kNavigationCheckKey));
  if (check) {
    registry.AddThrottle(
        std::make_unique<DesktopNavigationThrottle>(registry, check->check));
  }
}

}  // namespace aven
