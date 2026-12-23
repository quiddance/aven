#include "aven_desktop/desktop.h"
#if BUILDFLAG(IS_WIN)
#include "aven_desktop/content_blocking.h"
#include "aven_desktop/extension_routes.h"
#include "aven_desktop/picture_in_picture.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#endif
#include "aven_desktop/workspace_create.h"

#include "aven_desktop/download_index.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <deque>
#include <iterator>
#include <limits>
#include <optional>
#include <set>
#include <tuple>
#include <utility>

#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/settings_shortcut_icon_core_bridge.h"
#include "aven_desktop/application_quit_core_bridge.h"
#include "aven_desktop/traffic_control_core_bridge.h"
#include "aven_desktop/page_favicon.h"
#include "base/auto_reset.h"
#include "base/barrier_closure.h"
#include "base/base_paths.h"
#include "base/check.h"
#include "base/callback_list.h"
#include "base/command_line.h"
#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ref.h"
#include "base/numerics/safe_conversions.h"
#include "base/path_service.h"
#include "base/scoped_native_library.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/supports_user_data.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/bind_post_task.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/timer/timer.h"
#include "base/time/time.h"
#include "base/uuid.h"
#include "build/build_config.h"
#include "chrome/browser/favicon/favicon_utils.h"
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
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/javascript_dialog_manager.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/restore_type.h"
#include "content/public/browser/site_instance.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/common/referrer.h"
#include "net/base/filename_util.h"
#include "net/http/http_response_headers.h"
#include "services/network/public/cpp/resource_request_body.h"
#include "third_party/blink/public/common/input/web_mouse_event.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "third_party/blink/public/mojom/loader/referrer.mojom.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/image/image.h"
#include "url/origin.h"

#if BUILDFLAG(IS_LINUX)
#include "aven_desktop/vault.h"
#include "aven_desktop/protected_profile_ui.h"
#include "chrome/browser/browser_features.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/common/chrome_paths_internal.h"
#include "chrome/common/pref_names.h"
#include "components/download/public/common/download_item.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/download_manager.h"
#endif

#if BUILDFLAG(IS_WIN)
#include <windows.h>
#include "components/download/public/common/download_item.h"
#include "content/public/browser/download_manager.h"

#include "aven_desktop/aven_download_repository_bridge.h"
#include "aven_desktop/vault.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_observer.h"
#if BUILDFLAG(IS_WIN)
#include "chrome/browser/gcm/gcm_profile_service_factory.h"
#include "components/gcm_driver/gcm_driver.h"
#include "components/gcm_driver/gcm_profile_service.h"
#endif
#include "components/leveldb_proto/public/proto_database_provider.h"
#include "base/task/sequenced_task_runner.h"
#include "base/win/object_watcher.h"
#include "chrome/browser/browser_features.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/common/chrome_paths_internal.h"
#include "content/public/browser/navigation_entry_restore_context.h"
#include "third_party/blink/public/common/page_state/page_state.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/peer_connection_tracker_host_observer.h"
#include "mojo/public/cpp/bindings/receiver.h"

#include "aven_desktop/pinned_create_new_bridge.h"
#include "aven_desktop/pinned_folder_bridge.h"
#include "aven_desktop/protected_page_hold.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/media/webrtc/media_stream_capture_indicator.h"
#include "aven_desktop/protected_profile_ui.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/ui/passwords/manage_passwords_ui_controller.h"
#include "components/permissions/permission_request_manager.h"
#include "components/permissions/request_type.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/prefs/incognito_mode_prefs.h"
#include "chrome/browser/profiles/profile_destroyer.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service_observer.h"
#include "content/public/browser/storage_partition.h"
#include "net/base/load_flags.h"
#include "net/base/net_errors.h"
#include "components/security_interstitials/content/security_interstitial_tab_helper.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/cpp/shared_url_loader_factory.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/mojom/url_response_head.mojom.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"

// The Windows SDK macro conflicts with Aven's factory.
#undef CreateWindow
#endif

namespace aven {
#if BUILDFLAG(IS_WIN)
uint64_t video_picture_generation = 0;

scoped_refptr<base::SequencedTaskRunner> WindowsPrivateSpaceWorker() {
  static const base::NoDestructor<scoped_refptr<base::SequencedTaskRunner>>
      worker(base::ThreadPool::CreateCOMSTATaskRunner(
          {base::MayBlock(), base::TaskPriority::USER_BLOCKING,
           base::TaskShutdownBehavior::BLOCK_SHUTDOWN}));
  return *worker;
}

class WindowsVaultExitWatch final : private base::win::ObjectWatcher::Delegate {
 public:
  explicit WindowsVaultExitWatch(base::RepeatingClosure exited);
  ~WindowsVaultExitWatch() override;
  bool Start(HANDLE process) {
    return process && watcher_.StartWatchingOnce(process, this);
  }

 private:
  void OnObjectSignaled(HANDLE) override {
    // The callback may retire this watcher while revoking access.
    const auto exited = exited_;
    exited.Run();
  }
  base::RepeatingClosure exited_;
  base::win::ObjectWatcher watcher_;
};

WindowsVaultExitWatch::WindowsVaultExitWatch(base::RepeatingClosure exited)
    : exited_(std::move(exited)) {}
WindowsVaultExitWatch::~WindowsVaultExitWatch() = default;

bool RetireWindowsProtectionStorage(std::shared_ptr<WindowsVault> vault) {
  return vault->CommitRemoval() && vault->CompleteRemovalCleanup();
}
#endif
namespace {

void CloseApprovedPage(base::WeakPtr<content::WebContents> page) {
#if BUILDFLAG(IS_WIN)
  Desktop::StopDeviceCapture(page.get());
#endif
  if (page)
    page->ClosePage();
}

#if BUILDFLAG(IS_WIN)
class PrivateProfileCreationObservation;
using PrivateProfileObserved =
    base::RepeatingCallback<void(std::shared_ptr<bool>)>;
std::shared_ptr<bool> PrivateProfileCloseState(Profile* profile);
std::shared_ptr<PrivateProfileCreationObservation>
ObservePrivateProfileCreation(ProfileManager* manager,
                              const base::FilePath& path,
                              bool no_prior_object,
                              PrivateProfileObserved observed);
void PrivateProfileCreationCallReturned(
    const std::shared_ptr<PrivateProfileCreationObservation>& observation);
bool PrivateProfileRejectedWithoutObject(
    const std::shared_ptr<PrivateProfileCreationObservation>& observation);
#endif

bool IsPageURL(const GURL& url) {
  return url.is_valid() && url.SchemeIsHTTPOrHTTPS() && url.has_host() &&
         !url.has_username() && !url.has_password();
}

#if BUILDFLAG(IS_WIN)
// Local documents are never web destinations. A picker-created tab also
// has to match the exact URL, tab and profile in the workspace below.
bool IsPickedFileURL(const GURL& url) {
  if (!url.is_valid() || !url.SchemeIsFile() || url.has_host() ||
      url.has_query() || url.has_ref())
    return false;
  base::FilePath path;
  if (!net::FileURLToFilePath(url, &path) || path.ReferencesParent() ||
      net::FilePathToFileURL(path) != url)
    return false;
  const auto& text = path.value();
  if (text.size() <= 3 || !base::IsAsciiAlpha(text[0]) || text[1] != L':' ||
      text[2] != L'\\' || text.find(L':', 2) != std::wstring::npos ||
      path.EndsWithSeparator())
    return false;
  const auto drive = GetDriveTypeW(text.substr(0, 3).c_str());
  return drive == DRIVE_FIXED || drive == DRIVE_REMOVABLE ||
         drive == DRIVE_CDROM || drive == DRIVE_RAMDISK;
}
#endif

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

// A single-action address field always submits navigation, even when a tab
// or a provider ranks higher in the full command bar.
struct NavigationSelection {
  int64_t next = 0;
  std::optional<int64_t> index;
  std::u16string label;

  static void Visit(void* context,
                    int32_t kind,
                    const char*,
                    const char*,
                    const char*,
                    const char* action,
                    int32_t,
                    int32_t enabled) {
    auto& row = *static_cast<NavigationSelection*>(context);
    if (kind == AVEN_COMMAND_NAVIGATION) {
      row.label = base::UTF8ToUTF16(action);
      if (enabled)
        row.index = row.next;
    }
    ++row.next;
  }
};

constexpr int kNavigationCheckKey = 0;
#if BUILDFLAG(IS_WIN)
constexpr int kRendererCreatedSourceKey = 0;
struct RendererCreatedSource : base::SupportsUserData::Data {
  RendererCreatedSource(base::WeakPtr<content::WebContents> page,
                        content::WeakDocumentPtr primary,
                        std::optional<content::WeakDocumentPtr> creator)
      : page(std::move(page)), primary(primary), creator(creator) {}
  base::WeakPtr<content::WebContents> page;
  content::WeakDocumentPtr primary;
  std::optional<content::WeakDocumentPtr> creator;
};
#endif
#if BUILDFLAG(IS_WIN)
constexpr int kPinnedPrivateContextKey = 0;
constexpr char kProfileSearchSettingsURL[] = "chrome://settings/searchEngines";

std::optional<CommandDecoration> ReadCommandDecoration(
    decltype(&aven_core_command_visit_decoration1) visit,
    AvenCoreCommandBarHandle command,
    int64_t index) {
  if (!visit || !command)
    return std::nullopt;
  struct Result {
    CommandDecoration value;
    bool called = false;
    bool valid = true;
  } result;
  const auto accepted =
      visit(command, index, &result,
            [](void* context, const char* profile, const char* id,
               const char* tab, const char* address, const char* custom,
               const uint8_t* bytes, int32_t count) {
              auto& result = *static_cast<Result*>(context);
              if (result.called || !profile || !id || !tab || !address ||
                  !custom || count < 0 || count > (1 << 20) ||
                  (count && !bytes) || !base::IsStringUTF8(profile) ||
                  !base::IsStringUTF8(id) || !base::IsStringUTF8(tab) ||
                  !base::IsStringUTF8(address) || !base::IsStringUTF8(custom) ||
                  !base::Uuid::ParseCaseInsensitive(profile).is_valid() ||
                  (*id && !base::Uuid::ParseCaseInsensitive(id).is_valid()) ||
                  (*tab && !base::Uuid::ParseCaseInsensitive(tab).is_valid())) {
                result.valid = false;
                return;
              }
              result.called = true;
              result.value.profile = profile;
              result.value.id = id;
              result.value.tab = tab;
              result.value.url = GURL(address);
              result.value.custom_icon = base::UTF8ToUTF16(custom);
              if (count) {
                const auto source = UNSAFE_BUFFERS(base::span<const uint8_t>(
                    bytes, static_cast<size_t>(count)));
                result.value.saved.assign(source.begin(), source.end());
              }
            });
  return accepted == 1 && result.called && result.valid
             ? std::make_optional(std::move(result.value))
             : std::nullopt;
}

struct PrivateSwiftWorkspace {
  using Handle = std::unique_ptr<AvenCorePrivateWindow,
                                 decltype(&aven_core_private_window_close)>;

  Handle handle;
  decltype(&aven_core_dispose_string) dispose;
  decltype(&aven_core_private_window_command_open) command_open;
  decltype(&aven_core_command_close) command_close;
  decltype(&aven_core_command_set_query) set_query;
  decltype(&aven_core_command_visit) visit;
  decltype(&aven_core_command_submit) submit;
  decltype(&aven_core_private_window_check_navigation) check;
  decltype(&aven_core_private_window_apply) apply;
  decltype(&aven_core_private_window_visit) visit_workspace;
  decltype(&aven_core_private_window_identity) read_identity;
  std::string generation;
  std::string space;
  std::string tab;
  decltype(&aven_core_command_set_native_search) set_native_search = nullptr;
  raw_ptr<Profile> native_context = nullptr;
  std::string command_profile;
  decltype(&aven_core_private_window_recent_tabs_open) recent_open = nullptr;
  decltype(&aven_core_command_move_selection) move_selection = nullptr;
  decltype(&aven_core_command_clear_provider) clear_provider = nullptr;
  decltype(&aven_core_command_provider_name) provider_name = nullptr;
  decltype(&aven_core_command_visit_decoration1) decoration = nullptr;
  decltype(&aven_core_private_window_hover_action) hover_action = nullptr;
  decltype(&aven_core_private_window_visit_splits) visit_splits = nullptr;
  decltype(&aven_core_private_window_split) split = nullptr;
  decltype(&aven_core_private_window_new_document) new_document = nullptr;
  decltype(&aven_core_command_enable_new_document) enable_new_document =
      nullptr;
  decltype(&aven_core_private_window_shortcut_intent) shortcut_intent = nullptr;
  decltype(&aven_core_private_window_application_quit_stamp)
      application_quit_stamp = nullptr;
  decltype(&aven_core_private_preview_application_quit_stamp)
      preview_quit_stamp = nullptr;
  decltype(&aven_core_private_window_split_sizing) split_sizing = nullptr;
  decltype(&aven_core_private_window_resize_split) resize_split = nullptr;
  decltype(&aven_core_command_windows_catalog) catalog = nullptr;
  decltype(&aven_core_command_is_local) local = nullptr;

  std::optional<std::vector<PinnedPrivateSplit>> ReadSplits() const {
    if (!visit_splits || !split)
      return std::nullopt;
    struct Projection {
      std::vector<PinnedPrivateSplit> groups;
      bool valid = true;
    } projection;
    visit_splits(
        handle.get(), generation.c_str(), &projection,
        [](void* opaque, const char* group, const char* anchor, int32_t layout,
           const char*, const char* pane, int32_t index) {
          auto& result = *static_cast<Projection*>(opaque);
          const auto id =
              group ? base::Uuid::ParseCaseInsensitive(group) : base::Uuid();
          const auto first =
              anchor ? base::Uuid::ParseCaseInsensitive(anchor) : base::Uuid();
          const auto member =
              pane ? base::Uuid::ParseCaseInsensitive(pane) : base::Uuid();
          if (!id.is_valid() || !first.is_valid() || !member.is_valid() ||
              layout < 0 || layout > 7 || index < 0 || index > 3) {
            result.valid = false;
            return;
          }
          auto existing =
              std::ranges::find(result.groups, id, &PinnedPrivateSplit::id);
          if (index == 0) {
            if (existing != result.groups.end()) {
              result.valid = false;
              return;
            }
            result.groups.push_back(
                {id, first, static_cast<SplitLayout>(layout), {}});
            existing = std::prev(result.groups.end());
          }
          if (existing == result.groups.end() || existing->anchor != first ||
              existing->layout != static_cast<SplitLayout>(layout) ||
              existing->panes.size() != static_cast<size_t>(index)) {
            result.valid = false;
            return;
          }
          existing->panes.push_back(member);
        });
    const auto rows = ReadTabs();
    if (!projection.valid || !rows)
      return std::nullopt;
    std::set<base::Uuid> members;
    for (auto& group : projection.groups) {
      if (group.panes.size() < 2 || group.panes.size() > 4 ||
          SplitFrames(gfx::Rect(100, 100), group.layout).size() !=
              group.panes.size() ||
          std::ranges::find(group.panes, group.anchor) == group.panes.end())
        return std::nullopt;
      group.sizing = SplitSizing::Defaults(group.layout);
      if (split_sizing && resize_split) {
        const auto id = group.id.AsLowercaseString();
        if (split_sizing(handle.get(), generation.c_str(), id.c_str(),
                         &group.sizing.primary, &group.sizing.secondary,
                         &group.sizing.tertiary,
                         &group.sizing.axis) != AVEN_WORKSPACE_OK ||
            !group.sizing.Valid(group.layout))
          return std::nullopt;
      }
      for (const auto& id : group.panes) {
        if (!members.insert(id).second ||
            std::ranges::find(*rows, id, &PinnedPrivateTab::id) == rows->end())
          return std::nullopt;
      }
    }
    return std::move(projection.groups);
  }

  bool Split(PrivateSplitRequest& request, bool commit) {
    if (!split || !visit_splits || !request.target.is_valid())
      return false;
    const auto selected = request.selected.is_valid()
                              ? request.selected.AsLowercaseString()
                              : std::string();
    const auto target = request.target.AsLowercaseString();
    if (request.sizing) {
      const auto& sizing = *request.sizing;
      return split_sizing && resize_split && request.selected.is_valid() &&
             resize_split(handle.get(), generation.c_str(), commit ? 1 : 0,
                          selected.c_str(), target.c_str(), sizing.primary,
                          sizing.secondary, sizing.tertiary, sizing.axis,
                          &request.revision) == AVEN_WORKSPACE_OK;
    }
    std::vector<std::string> storage;
    for (const auto& id : request.order)
      storage.push_back(id.AsLowercaseString());
    std::vector<const char*> order;
    for (const auto& id : storage)
      order.push_back(id.c_str());
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* error = nullptr;
    const std::unique_ptr<char, decltype(dispose)> result(
        split(handle.get(), generation.c_str(), commit ? 1 : 0,
              request.operation, selected.c_str(), target.c_str(),
              request.value.c_str(), order.data(), order.size(),
              &request.revision, &status, &error),
        dispose);
    const std::unique_ptr<char, decltype(dispose)> message(error, dispose);
    if (status != AVEN_WORKSPACE_OK)
      return false;
    if (commit && request.operation == PrivateSplitRequest::kDuplicatePane &&
        result)
      request.duplicate = base::Uuid::ParseCaseInsensitive(result.get());
    return !commit || result || request.operation == AVEN_SPLIT_CLOSE_GROUP;
  }

  bool Permits(const GURL& url) const {
    return PermitsAddress(url, tab.empty() ? nullptr : tab.c_str());
  }

  bool PermitsAddress(const GURL& url, const char* tab_id) const {
    return IsPageURL(url) &&
           check(handle.get(), generation.c_str(), url.spec().c_str(),
                 tab_id) == AVEN_NAVIGATION_PROFILE_ALLOWED;
  }

  GURL Resolve(std::u16string_view input) const {
    const GURL url = ResolveCommand(input, !tab.empty());
    return Permits(url) ? url : GURL();
  }

  GURL ResolveCommand(std::u16string_view input, bool edit_current) const {
    std::unique_ptr<void, decltype(command_close)> command(
        command_open(handle.get(), edit_current), command_close);
    if (!command)
      return {};
    const auto query = base::UTF16ToUTF8(input);
    set_query(command.get(), query.c_str());
    if (set_native_search && !ProjectNativeSearch(command.get(), query))
      return {};
    NavigationSelection selection;
    visit(command.get(), &selection, NavigationSelection::Visit);
    if (!selection.index)
      return {};
    int32_t kind = AVEN_COMMAND_NONE;
    const std::unique_ptr<char, decltype(dispose)> value(
        submit(command.get(), *selection.index, false, &kind), dispose);
    return kind == AVEN_COMMAND_NAVIGATE && value ? GURL(value.get()) : GURL();
  }

  bool ProjectNativeSearch(AvenCoreCommandBarHandle command,
                           const std::string& query) const {
    // Factory selection redirects this service internally to the original
    // profile. Aven still requires this session's verified exact OTR context;
    // it never substitutes a loaded regular context or allows suggestions.
    if (!native_context || !native_context->IsOffTheRecord() ||
        !native_context->GetUserData(&kPinnedPrivateContextKey))
      return false;
    auto* service = TemplateURLServiceFactory::GetForProfile(native_context);
    const auto state =
        !service ? AVEN_NATIVE_SEARCH_UNAVAILABLE : AVEN_NATIVE_SEARCH_LOADING;
    if (!set_native_search(command, command_profile.c_str(), query.c_str(),
                           nullptr, nullptr, 0, state, false, 1))
      return false;
    if (!service || !service->loaded())
      return true;
    std::vector<std::string> texts;
    visit(command, &texts,
          [](void* context, int32_t kind, const char* id, const char* title,
             const char*, const char*, int32_t, int32_t) {
            if (kind == AVEN_COMMAND_NAVIGATION &&
                std::string_view(id) == AVEN_COMMAND_NATIVE_SEARCH_ID)
              static_cast<std::vector<std::string>*>(context)->emplace_back(
                  title);
          });
    std::vector<std::string> urls;
    for (const auto& text : texts) {
      const auto url = service->GenerateSearchURLForDefaultSearchProvider(
          base::UTF8ToUTF16(text));
      if (!IsPageURL(url)) {
        return set_native_search(command, command_profile.c_str(),
                                 query.c_str(), nullptr, nullptr, 0,
                                 AVEN_NATIVE_SEARCH_UNAVAILABLE, false, 1);
      }
      urls.push_back(url.spec());
    }
    std::vector<const char*> terms;
    std::vector<const char*> addresses;
    for (size_t i = 0; i < texts.size(); ++i) {
      terms.push_back(texts[i].c_str());
      addresses.push_back(urls[i].c_str());
    }
    return set_native_search(command, command_profile.c_str(), query.c_str(),
                             terms.empty() ? nullptr : terms.data(),
                             addresses.empty() ? nullptr : addresses.data(),
                             static_cast<int32_t>(terms.size()),
                             AVEN_NATIVE_SEARCH_READY, false, 1) != 0;
  }

  std::optional<std::vector<PinnedPrivateTab>> ReadTabs() const {
    struct Projection {
      std::string_view space;
      std::vector<PinnedPrivateTab> tabs;
      bool saw_space = false;
      bool valid = true;
    } projection{space, {}};
    visit_workspace(
        handle.get(), &projection,
        [](void* context, int32_t kind, const char* id, const char* container,
           const char*, const char* title, const char* url, const char*,
           uint32_t flags) {
          auto& rows = *static_cast<Projection*>(context);
          if (kind == AVEN_WORKSPACE_SPACE && id == rows.space &&
              (flags & AVEN_WORKSPACE_SELECTED)) {
            rows.saw_space = true;
          } else if (kind == AVEN_WORKSPACE_TAB && container == rows.space) {
            auto uuid = base::Uuid::ParseCaseInsensitive(id);
            const GURL address(url);
            if (!uuid.is_valid() || !IsPageURL(address) ||
                (flags & AVEN_WORKSPACE_PINNED) ||
                std::ranges::find(rows.tabs, uuid, &PinnedPrivateTab::id) !=
                    rows.tabs.end()) {
              rows.valid = false;
              return;
            }
            rows.tabs.push_back({std::move(uuid), address,
                                 base::UTF8ToUTF16(title),
                                 !!(flags & AVEN_WORKSPACE_SELECTED)});
          }
        });
    if (!projection.saw_space || !projection.valid ||
        std::ranges::count(projection.tabs, true, &PinnedPrivateTab::selected) >
            1) {
      return std::nullopt;
    }
    return std::move(projection.tabs);
  }

  bool SupportsTabClose() const {
    const auto rows = ReadTabs();
    if (!rows || !rows->empty() || !tab.empty()) {
      return false;
    }
    char* current = nullptr;
    char* parent = nullptr;
    const int32_t identity = read_identity(handle.get(), &current, &parent);
    const std::unique_ptr<char, decltype(dispose)> current_id(current, dispose);
    const std::unique_ptr<char, decltype(dispose)> parent_id(parent, dispose);
    if (identity != AVEN_WORKSPACE_OK || !current_id || !parent_id ||
        generation != current_id.get()) {
      return false;
    }
    // A supported CLOSE_TAB rejects the empty ID before mutating this
    // session. An older private bridge rejects the action as unsupported.
    int32_t status = AVEN_WORKSPACE_OK;
    char* error = nullptr;
    const std::unique_ptr<char, decltype(dispose)> result(
        apply(handle.get(), current_id.get(), AVEN_WORKSPACE_CLOSE_TAB, "",
              nullptr, nullptr, &status, &error),
        dispose);
    const std::unique_ptr<char, decltype(dispose)> message(error, dispose);
    return status == AVEN_WORKSPACE_INVALID && !result && message;
  }

  GURL ResolveNewTab(std::u16string_view input) const {
    const GURL url = ResolveCommand(input, /*edit_current=*/false);
    return PermitsAddress(url, nullptr) ? url : GURL();
  }

  GURL ResolveLocation(const base::Uuid& tab_id,
                       std::u16string_view input) const {
    const auto rows = ReadTabs();
    if (!rows || !std::ranges::any_of(*rows, [&](const PinnedPrivateTab& row) {
          return row.selected && row.id == tab_id;
        })) {
      return {};
    }
    const GURL url = ResolveCommand(input, /*edit_current=*/true);
    return PermitsTab(tab_id, url) ? url : GURL();
  }

  bool PermitsTab(const base::Uuid& tab_id, const GURL& url) const {
    return tab_id.is_valid() &&
           PermitsAddress(url, tab_id.AsLowercaseString().c_str());
  }

  std::pair<int32_t, std::string> Apply(int32_t action,
                                        const std::string& target,
                                        const char* value = nullptr,
                                        const char* argument = nullptr) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* error = nullptr;
    const std::unique_ptr<char, decltype(dispose)> result(
        apply(handle.get(), generation.c_str(), action, target.c_str(), value,
              argument, &status, &error),
        dispose);
    const std::unique_ptr<char, decltype(dispose)> message(error, dispose);
    return {status, result ? std::string(result.get()) : std::string()};
  }

  base::Uuid AddTab(const GURL& url, std::u16string_view title) const {
    if (!PermitsAddress(url, nullptr)) {
      return {};
    }
    const auto [status, id] =
        Apply(AVEN_WORKSPACE_ADD_TAB, space, url.spec().c_str(),
              base::UTF16ToUTF8(title).c_str());
    return status == AVEN_WORKSPACE_OK ? base::Uuid::ParseCaseInsensitive(id)
                                       : base::Uuid();
  }

  bool CommitTab(const base::Uuid& tab_id,
                 const GURL& url,
                 std::u16string_view title) const {
    return PermitsTab(tab_id, url) &&
           Apply(AVEN_WORKSPACE_UPDATE_TAB, tab_id.AsLowercaseString(),
                 url.spec().c_str(), base::UTF16ToUTF8(title).c_str())
                   .first == AVEN_WORKSPACE_OK;
  }

  bool ApplyTabAction(int32_t action, const base::Uuid& tab_id) const {
    return tab_id.is_valid() &&
           Apply(action, tab_id.AsLowercaseString()).first == AVEN_WORKSPACE_OK;
  }

  void Commit(const GURL& url, std::u16string_view title) {
    if (!Permits(url))
      return;
    const bool create = tab.empty();
    const auto [status, id] =
        Apply(create ? AVEN_WORKSPACE_ADD_TAB : AVEN_WORKSPACE_UPDATE_TAB,
              create ? space : tab, url.spec().c_str(),
              base::UTF16ToUTF8(title).c_str());
    if (create && status == AVEN_WORKSPACE_OK)
      tab = id;
  }
};
#endif
constexpr char kProfileReplacementSwitch[] =
    "aven-desktop-website-profile-replacement";
constexpr size_t kHistoryLimit = 20;
constexpr size_t kHistoryURLLimit = 16384;
constexpr size_t kHistoryTitleLimit = 2048;

struct NavigationCheck : public base::SupportsUserData::Data {
  using Result = content::NavigationThrottle::ThrottleAction;
  using Check = base::RepeatingCallback<Result(content::NavigationHandle&)>;
  explicit NavigationCheck(Check check, bool without_loader = false)
      : check(std::move(check)), check_without_loader(without_loader) {}

  Check check;
  const bool check_without_loader;
};

class DesktopNavigationThrottle : public content::NavigationThrottle {
 public:
  DesktopNavigationThrottle(content::NavigationThrottleRegistry& registry,
                            NavigationCheck::Check check,
                            bool check_without_loader = false)
      : NavigationThrottle(registry),
        check_(std::move(check)),
        check_without_loader_(check_without_loader) {}

  ThrottleCheckResult WillStartRequest() override { return Check(); }
  ThrottleCheckResult WillRedirectRequest() override { return Check(); }
  ThrottleCheckResult WillCommitWithoutUrlLoader() override {
    return check_without_loader_ ? Check() : PROCEED;
  }
  const char* GetNameForLogging() override { return "AvenNavigationProfile"; }

 private:
  ThrottleCheckResult Check() { return check_.Run(*navigation_handle()); }

  NavigationCheck::Check check_;
  const bool check_without_loader_;
};

}  // namespace

#if BUILDFLAG(IS_WIN)
namespace {
struct ExternalActivation {
  base::WeakPtr<DesktopParts> parts;
  std::deque<std::pair<GURL, bool>> early_links;
  bool enabled = false;
};

ExternalActivation& Activation() {
  static base::NoDestructor<ExternalActivation> state;
  return *state;
}
}  // namespace
#endif

class DesktopParts final : public ChromeBrowserMainExtraParts {
 public:
#if BUILDFLAG(IS_WIN)
  DesktopParts() {
    Activation().parts = weak_.GetWeakPtr();
    // The originating process URL precedes singleton notifications. Transfer
    // early notifications now, before later commands can reach this owner.
    HandleDesktopExternalCommandLine(*base::CommandLine::ForCurrentProcess());
    auto early = std::move(Activation().early_links);
    Activation().early_links.clear();
    for (const auto& [url, chord] : early)
      QueueExternal(url, chord);
  }

  std::shared_ptr<Desktop> ExternalWindow() const {
    std::shared_ptr<Desktop> fallback;
    for (const auto& candidate : Windows()) {
      auto owner = RetainRegisteredWindow(candidate.get());
      if (!owner || !owner->CanActivateExternalWindow())
        continue;
      if (owner->OwnsExternalActivation())
        return owner;
      if (!fallback)
        fallback = owner;
    }
    return fallback;
  }

  void ReopenExternalWindow() {
    if (!external_ready_ || ApplicationQuitPending())
      return;
    if (auto owner = ExternalWindow())
      owner->ActivateExternalWindow();
  }

  void QueueExternal(const GURL& url, bool chord) {
    auto request = std::make_shared<Desktop::ExternalLinkRequest>();
    request->url = url;
    request->glance_chord = chord;
    external_links_.push_back({{}, std::move(request)});
    WakeExternal();
  }

  bool IsWindowlessExternalOwner(const Desktop* owner) const {
    return owner && windowless_external_.get() == owner && primary_closed_ &&
           std::ranges::none_of(
               regular_windows_,
               [](const auto& entry) { return entry.second.published; }) &&
           !external_links_.empty() && external_links_.front().assigned &&
           external_links_.front().source.get() == owner;
  }

  bool PrepareWindowlessOwner();
  void PresentWindowlessOwner();

  void WakeExternal() {
    if (ApplicationQuitPending())
      return;
    if (!external_ready_ || external_dispatch_queued_ ||
        (external_links_.empty() && Activation().early_links.empty()))
      return;
    external_dispatch_queued_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<DesktopParts> parts) {
                         if (!parts)
                           return;
                         parts->external_dispatch_queued_ = false;
                         parts->DrainExternal();
                       },
                       weak_.GetWeakPtr()));
  }

  void DrainExternal() {
    if (ApplicationQuitPending())
      return;
    if (!external_ready_ || !window_ || draining_external_)
      return;
    if (external_links_.empty())
      return;
    draining_external_ = true;
    auto& queued = external_links_.front();
    if (!queued.assigned) {
      if (auto owner = ExternalWindow()) {
        queued.source = owner->weak_.GetWeakPtr();
      } else if (Windows().empty()) {
        if (!PrepareWindowlessOwner()) {
          external_links_.pop_front();
          draining_external_ = false;
          chrome::ShowWarningMessageBoxAsync(
              nullptr, u"Aven",
              u"Could not prepare Aven for this link. Open it again.");
          WakeExternal();
          return;
        }
        queued.source = windowless_external_->weak_.GetWeakPtr();
      } else {
        // The surviving window is still being published or retired.
        draining_external_ = false;
        return;
      }
      queued.assigned = true;
    }
    const auto parts = weak_.GetWeakPtr();
    const auto source = queued.source;
    const auto request = queued.request;
    auto progress = Desktop::ExternalLinkProgress::kWaiting;
    if (!source) {
      progress = Desktop::ExternalLinkProgress::kRefused;
    } else if (windowless_external_.get() == source.get()) {
      progress = source->TryOpenExternalLink(request, true);
    } else {
      progress = source->TryOpenExternalLink(request);
    }
    if (!parts)
      return;
    // Native/XAML presentation can reenter; identify the same head first.
    if (progress == Desktop::ExternalLinkProgress::kNeedsRegular) {
      PresentWindowlessOwner();
      if (parts)
        draining_external_ = false;
      return;
    }
    const bool completed = progress != Desktop::ExternalLinkProgress::kWaiting;
    if (!external_links_.empty() &&
        external_links_.front().request == request && completed) {
      external_links_.pop_front();
      if (windowless_external_.get() == source.get()) {
        windowless_external_.reset();
        if (primary_closed_ && regular_windows_.empty())
          keep_alive_.reset();
      }
      if (progress == Desktop::ExternalLinkProgress::kRefused && source)
        source->ShowRegularWindowWarning(
            u"Open link",
            u"The destination is no longer available. Open the link again "
            u"after choosing or unlocking its Space.");
    }
    if (!parts)
      return;
    draining_external_ = false;
    if (completed)
      WakeExternal();
  }
#endif

#if BUILDFLAG(IS_WIN)
  void PreProfileInit() override {
    // Before Chromium creates its protocol handler, discard any previous
    // session's opt-in, including after a crash. Respect managed settings.
    auto* state = g_browser_process->local_state();
    if (state && state->FindPreference(prefs::kDevToolsRemoteDebuggingEnabled) &&
        !state->IsManagedPreference(prefs::kDevToolsRemoteDebuggingEnabled))
      state->ClearPref(prefs::kDevToolsRemoteDebuggingEnabled);
  }
#endif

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
#if BUILDFLAG(IS_WIN)
    window_ = CreateWindow(
        profile, base::BindOnce(&DesktopParts::PrimaryClosed,
                                weak_.GetWeakPtr(), primary_generation_));
#else
    window_ = CreateWindow(profile, base::BindOnce(&DesktopParts::WindowClosed,
                                                   weak_.GetWeakPtr()));
#endif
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
#if BUILDFLAG(IS_WIN)
    Activation().enabled = false;
    if (window_ && primary_closed_ && regular_windows_.empty() &&
        !windowless_external_)
      window_->CommitBrowserUpdateAtShutdown();
    external_links_.clear();
    windowless_external_.reset();
    Activation().early_links.clear();
#endif
    weak_.InvalidateWeakPtrs();
#if BUILDFLAG(IS_WIN)
    if (window_)
      window_->ShutdownPinnedGlances();
    for (const auto& [generation, entry] : regular_windows_)
      retired_regular_windows_.push_back(entry.window->weak_.GetWeakPtr());
    regular_windows_.clear();
#else
    detached_windows_.clear();
    child_.reset();
#endif
    window_.reset();
    profile_alive_.reset();
    keep_alive_.reset();
  }

#if BUILDFLAG(IS_WIN)
  Desktop* ApplicationPrimaryOwner() const { return window_.get(); }

  bool PrimaryCloseReleasesApplication(const Desktop& source) const {
    return window_.get() == &source && !primary_closed_ && keep_alive_ &&
           regular_windows_.empty() && !windowless_external_;
  }
#endif

  std::vector<base::WeakPtr<Desktop>> Windows() const {
    std::vector<base::WeakPtr<Desktop>> windows;
    if (window_ && !primary_closed_)
      windows.push_back(window_->weak_.GetWeakPtr());
#if BUILDFLAG(IS_WIN)
    for (const auto& [generation, entry] : regular_windows_)
      windows.push_back(entry.window->weak_.GetWeakPtr());
#else
    if (child_ && child_published_)
      windows.push_back(child_->weak_.GetWeakPtr());
    for (const auto& [id, window] : detached_windows_)
      windows.push_back(window->weak_.GetWeakPtr());
#endif
    return windows;
  }

#if BUILDFLAG(IS_WIN)
  base::RepeatingCallback<std::vector<base::WeakPtr<Desktop>>()> Dispatcher() {
    return base::BindRepeating(
        [](base::WeakPtr<DesktopParts> parts) {
          return parts ? parts->Windows()
                       : std::vector<base::WeakPtr<Desktop>>{};
        },
        weak_.GetWeakPtr());
  }
#endif

#if BUILDFLAG(IS_WIN)
  std::shared_ptr<Desktop> RetainRegisteredWindow(
      Desktop* owner,
      bool provisional_tab_window = false) const {
    if (window_.get() == owner && !primary_closed_)
      return window_;
    for (const auto& [generation, entry] : regular_windows_) {
      if (entry.window.get() == owner &&
          (entry.published ||
           (provisional_tab_window && owner->IsDetachedWindow())))
        return entry.window;
    }
    return {};
  }

  std::shared_ptr<Desktop> RetainWorkspaceOwner() const { return window_; }
  bool GlobalGlanceOwner(const Desktop* owner) const {
    return external_ready_ && window_.get() == owner && !restoring_regular_ &&
           !retiring_regular_owners_;
  }
  bool PrimaryCloseComplete() const { return primary_closed_; }
  bool RegularOwnerRetiring() const { return retiring_regular_owners_ != 0; }

  base::ScopedClosureRunner ObserveRegularOwnerRetirement() {
    ++retiring_regular_owners_;
    return base::ScopedClosureRunner(base::BindOnce(
        [](base::WeakPtr<DesktopParts> parts) {
          if (parts) {
            DCHECK_GT(parts->retiring_regular_owners_, 0u);
            if (parts->retiring_regular_owners_)
              --parts->retiring_regular_owners_;
          }
        },
        weak_.GetWeakPtr()));
  }

  std::vector<base::WeakPtr<Desktop>> ObservedRegularWindows() {
    auto windows = Windows();
    const auto append = [&](base::WeakPtr<Desktop> owner) {
      if (owner && std::ranges::none_of(windows, [&](const auto& current) {
            return current.get() == owner.get();
          })) {
        windows.push_back(owner);
      }
    };
    if (window_)
      append(window_->weak_.GetWeakPtr());
    std::erase_if(retired_regular_windows_,
                  [](const auto& owner) { return !owner; });
    for (const auto& owner : retired_regular_windows_)
      append(owner);
    return windows;
  }

  base::WeakPtr<DesktopParts> GetWeakPtr() { return weak_.GetWeakPtr(); }

#include "aven_desktop/application_quit_parts.h"

  void ShowGlanceDestination(const GlanceDestinationSource& source,
                             base::OnceCallback<void(bool)> ready) {
    if (Desktop::ApplicationQuitPending() || !window_ || !source.context ||
        !Windows().empty() ||
        regular_generation_ == std::numeric_limits<uint64_t>::max()) {
      std::move(ready).Run(false);
      return;
    }
    const auto generation = ++regular_generation_;
    std::shared_ptr<Desktop> child = CreateWindow(
        window_->profile_, base::BindOnce(&DesktopParts::RegularClosed,
                                          weak_.GetWeakPtr(), generation));
    child->parts_ = this;
    if (!child->OpenGlanceRegularWorkspace(*window_)) {
      std::move(ready).Run(false);
      return;
    }
    if (!keep_alive_)
      keep_alive_ = std::make_unique<ScopedKeepAlive>(
          KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
    CHECK(regular_windows_
              .emplace(generation, RegularEntry{child, false, false, {}, true})
              .second);
    child->ShowGlanceRegularDestination(
        *window_, source,
        base::BindOnce(
            [](base::WeakPtr<DesktopParts> parts, uint64_t generation,
               base::OnceCallback<void(bool)> ready, bool opened) {
              if (!parts) {
                std::move(ready).Run(false);
                return;
              }
              const auto found = parts->regular_windows_.find(generation);
              const bool registered = found != parts->regular_windows_.end();
              if (!opened || !registered) {
                if (registered)
                  parts->RegularClosed(generation);
                std::move(ready).Run(false);
                return;
              }
              found->second.published = true;
              parts->WakeExternal();
              std::move(ready).Run(true);
            },
            weak_.GetWeakPtr(), generation, std::move(ready)));
  }

  void ReopenGlanceDestination(std::shared_ptr<Desktop> owner,
                               const GlanceDestinationSource& source,
                               base::OnceCallback<void(bool)> ready) {
    if (!window_ || !owner || owner->parts_ != this ||
        owner->swift_workspace_ != window_->swift_workspace_ ||
        !source.context || Desktop::ApplicationQuitPending()) {
      std::move(ready).Run(false);
      return;
    }
    const bool primary = owner == window_;
    if ((primary &&
         (!primary_closed_ || primary_reopening_ ||
          primary_generation_ == std::numeric_limits<uint64_t>::max())) ||
        (!primary &&
         (std::ranges::any_of(regular_windows_,
                              [&owner](const auto& entry) {
                                return entry.second.window == owner;
                              }) ||
          regular_generation_ == std::numeric_limits<uint64_t>::max()))) {
      std::move(ready).Run(false);
      return;
    }
    if (!owner->BeginPinnedGlanceReplacement()) {
      std::move(ready).Run(false);
      return;
    }
    // Advance BEFORE binding. Even a failed open permanently retires its epoch.
    const auto generation =
        primary ? ++primary_generation_ : ++regular_generation_;
    base::OnceClosure closed;
    if (primary)
      closed = base::BindOnce(&DesktopParts::PrimaryClosed, weak_.GetWeakPtr(),
                              generation);
    else
      closed = base::BindOnce(&DesktopParts::RegularClosed, weak_.GetWeakPtr(),
                              generation);
    if (primary) {
      primary_reopening_ = true;
    } else {
      CHECK(
          regular_windows_
              .emplace(generation, RegularEntry{owner, false, false, {}, true})
              .second);
    }
    if (!keep_alive_)
      keep_alive_ = std::make_unique<ScopedKeepAlive>(
          KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
    owner->ShowPinnedGlanceReplacement(
        *window_, source, std::move(closed),
        base::BindOnce(
            [](base::WeakPtr<DesktopParts> parts,
               base::WeakPtr<Desktop> expected, uint64_t generation,
               bool primary, base::OnceCallback<void(bool)> ready,
               bool opened) {
              if (!parts || !expected)
                return;
              // Stored readiness is non-owning. Pin only this exact current
              // slot while dispatching, including synchronous UI/teardown
              // reentry.
              std::shared_ptr<Desktop> owner;
              if (primary) {
                owner = parts->window_;
              } else {
                const auto found = parts->regular_windows_.find(generation);
                if (found != parts->regular_windows_.end())
                  owner = found->second.window;
              }
              if (!owner || owner.get() != expected.get()) {
                std::move(ready).Run(false);
                return;
              }
              if (primary) {
                if (parts->window_ != owner ||
                    generation != parts->primary_generation_) {
                  std::move(ready).Run(false);
                  return;
                }
                parts->primary_reopening_ = false;
                parts->primary_closed_ = !opened;
              } else {
                const auto found = parts->regular_windows_.find(generation);
                if (found == parts->regular_windows_.end() ||
                    found->second.window != owner) {
                  std::move(ready).Run(false);
                  return;
                }
                if (!opened) {
                  parts->retired_regular_windows_.push_back(
                      owner->weak_.GetWeakPtr());
                  parts->regular_windows_.erase(found);
                } else {
                  found->second.published = true;
                }
              }
              parts->WakeExternal();
              const bool complete =
                  opened && owner->CompletePinnedGlanceReplacement();
              std::move(ready).Run(complete);
            },
            weak_.GetWeakPtr(), owner->weak_.GetWeakPtr(), generation, primary,
            std::move(ready)));
  }
#endif

  bool CanBorrowRegularTab(const Desktop& source) const {
#if BUILDFLAG(IS_WIN)
    return false;
#else
    return window_.get() == &source && !primary_closed_ && !primary_parked_ &&
           !child_;
#endif
  }

  void ShowTabInNewWindow(Desktop& source, content::WebContents* page);
#if BUILDFLAG(IS_WIN)
  bool DetachRegularTab(Desktop& source,
                        content::WebContents* page,
                        uint64_t serial,
                        const gfx::Point& screen,
                        bool from_menu,
                        base::RepeatingCallback<bool(Desktop*)> current,
                        base::OnceCallback<void(bool)> done);
#endif
  bool ReturnBorrowedTab(Desktop& source);

  void ShowRegularWindow(Desktop& source, const std::string& target_tab = {});

#if BUILDFLAG(IS_WIN)
  bool PrimaryIsOrWillBeParked() const {
    return primary_parked_ || (restoring_regular_ && saved_regular_layout_ &&
                               saved_regular_layout_->primary_hidden);
  }
#endif

  bool ParkPrimaryIfChildExists(Desktop& source) {
#if BUILDFLAG(IS_WIN)
    if (regular_windows_.empty() || window_.get() != &source)
      return false;
    if (primary_parked_)
      return true;
    for (const auto& [generation, entry] : regular_windows_) {
      if (entry.published && !entry.window->closing_ &&
          entry.window->tab_closes_.empty() && !source.closing_ &&
          source.tab_closes_.empty() && !source.profile_replacement_ &&
          !source.retiring_profile_page_ && !source.switching_space_ &&
          !javascript_dialogs::AppModalDialogQueue::GetInstance()
               ->HasActiveDialog() &&
          source.ParkPrimaryForRegularChild(*entry.window)) {
        primary_parked_ = true;
        SaveRegularLayout(source);
        break;
      }
    }
    return true;
#else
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
#endif
  }

  void RecordRegularPlacement(Desktop& owner,
                              const PrimaryWindowPlacement& frame) {
#if BUILDFLAG(IS_WIN)
    if (window_.get() == &owner) {
      primary_frame_ = frame;
    } else {
      const auto found =
          std::ranges::find_if(regular_windows_, [&](const auto& entry) {
            return entry.second.window.get() == &owner;
          });
      if (found == regular_windows_.end())
        return;
      found->second.frame = frame;
    }
    SaveRegularLayout(owner);
#endif
  }

  bool CancelRegularRestore(Desktop& source) {
#if BUILDFLAG(IS_WIN)
    if (!restoring_regular_ ||
        std::ranges::none_of(Windows(), [&source](const auto& owner) {
          return owner.get() == &source;
        }))
      return false;
    const bool close_primary = window_.get() == &source;
    if (close_primary)
      restore_close_primary_ = window_->weak_.GetWeakPtr();
    FailRegularRestore();
    if (close_primary)
      CompleteRestorePrimaryClose();
    return true;
#else
    return false;
#endif
  }

  void CancelRegularRestoreCloseIntent(Desktop& source) {
#if BUILDFLAG(IS_WIN)
    if (window_.get() == &source ||
        std::ranges::any_of(regular_windows_, [&source](const auto& entry) {
          return entry.second.window.get() == &source;
        }))
      restore_close_primary_.reset();
#endif
  }

 private:
#if BUILDFLAG(IS_WIN)
  void PrimaryClosed(uint64_t generation) {
    if (generation == primary_generation_) {
      WindowClosed();
      if (window_)
        window_->ApplicationCloseRetired(true);
    }
  }

  bool CompleteRestorePrimaryClose() {
    if (!restore_close_primary_)
      return false;
    if (primary_closed_ || restore_close_primary_.get() != window_.get()) {
      restore_close_primary_.reset();
      return false;
    }
    if (!regular_windows_.empty())
      return false;
    const auto primary = std::exchange(restore_close_primary_, {});
    primary->RequestWindowClose();
    return true;
  }

  struct RegularEntry {
    std::shared_ptr<Desktop> window;
    bool published;
    bool restored;
    std::optional<PrimaryWindowPlacement> frame;
    bool native_requested = false;
    bool manager_target = false;
  };

  void SaveRegularLayout(Desktop& reporter) {
    if (ApplicationQuitPending())
      return;
    if (!window_ || primary_closed_ || restoring_regular_ ||
        regular_restore_failed_ || !window_->SupportsMultipleRegularWindows())
      return;
    std::vector<Desktop*> children;
    std::vector<std::optional<PrimaryWindowPlacement>> frames;
    for (const auto& [generation, entry] : regular_windows_) {
      if (!entry.published)
        return;
      children.push_back(entry.window.get());
      frames.push_back(entry.frame);
    }
    if (!window_->PersistRegularWindowLayout(children, frames, primary_frame_,
                                             primary_parked_)) {
      reporter.ShowRegularWindowWarning(
          u"Window layout",
          u"Could not save the browsing window layout. The previous saved "
          u"layout is unchanged.");
    }
  }

  bool BeginRegularRestore() {
    if (!window_->SupportsMultipleRegularWindows())
      return false;
    auto layout = window_->ReadRegularWindowLayout();
    if (!layout)
      return false;
    primary_frame_ = layout->primary_frame;
    if (layout->windows.empty())
      return false;
    restoring_regular_ = true;
    if (!window_->SetRegularRestoreBusy(true)) {
      FailRegularRestore();
      return true;
    }
    if (!restoring_regular_)
      return true;
    saved_regular_layout_ = std::move(layout);
    restored_index_ = 0;
    RestoreNextRegularWindow();
    return true;
  }

  void FailRegularRestore() {
    // Retire unopened wrappers now: no HWND exists to acknowledge CloseWindow.
    // Their weak profile continuations and active Core selections die with
    // them.
    restoring_regular_ = false;
    regular_restore_failed_ = true;
    saved_regular_layout_.reset();
    for (auto entry = regular_windows_.begin();
         entry != regular_windows_.end();) {
      if (entry->second.restored && !entry->second.native_requested) {
        retired_regular_windows_.push_back(
            entry->second.window->weak_.GetWeakPtr());
        entry = regular_windows_.erase(entry);
      } else {
        ++entry;
      }
    }
    const auto owners = Windows();
    for (const auto& owner : owners) {
      if (owner)
        owner->SetRegularRestoreBusy(false);
    }
    for (const auto& owner : owners) {
      if (owner && owner.get() != window_.get())
        owner->RequestWindowClose();
    }
    CompletePrimaryStartup();
    window_->ShowRegularWindowWarning(
        u"Window restore",
        u"Could not restore the complete browsing window layout. The previous "
        u"saved layout is unchanged.");
  }

  void RestoreNextRegularWindow() {
    if (!restoring_regular_ || !saved_regular_layout_ || primary_closed_)
      return;
    if (restored_index_ == saved_regular_layout_->windows.size()) {
      const auto restored = Windows();
      for (const auto& owner : restored) {
        if (!restoring_regular_ || !owner) {
          if (restoring_regular_)
            FailRegularRestore();
          return;
        }
        if (owner.get() != window_.get())
          owner->RestoreRegularWindowTabs();
      }
      if (!restoring_regular_)
        return;
      window_->RestoreRegularWindowTabs();
      if (!restoring_regular_)
        return;
      if (saved_regular_layout_->primary_hidden && !regular_windows_.empty()) {
        window_->ParkRegularWindow();
        primary_parked_ = true;
      }
      restoring_regular_ = false;
      saved_regular_layout_.reset();
      for (const auto& owner : restored) {
        if (owner)
          owner->SetRegularRestoreBusy(false);
      }
      window_->ReconcileRegularPageHosts();
      CompletePrimaryStartup();
      return;
    }
    if (regular_generation_ == std::numeric_limits<uint64_t>::max()) {
      FailRegularRestore();
      return;
    }
    const auto generation = ++regular_generation_;
    const auto saved = saved_regular_layout_->windows[restored_index_++];
    auto child = CreateWindow(window_->profile_,
                              base::BindOnce(&DesktopParts::RegularClosed,
                                             weak_.GetWeakPtr(), generation));
    child->parts_ = this;
    child->SetRegularRestoreBusy(true);
    const auto [entry, inserted] = regular_windows_.emplace(
        generation, RegularEntry{std::move(child), false, true, saved.frame});
    CHECK(inserted);
    entry->second.window->RestoreRegularWorkspace(
        *window_, saved.id,
        base::BindOnce(&DesktopParts::RestoredWorkspaceReady,
                       weak_.GetWeakPtr(), generation));
  }

  void RestoredWorkspaceReady(uint64_t generation, std::string error) {
    const auto entry = regular_windows_.find(generation);
    if (!restoring_regular_ || entry == regular_windows_.end())
      return;
    if (!error.empty()) {
      retired_regular_windows_.push_back(
          entry->second.window->weak_.GetWeakPtr());
      regular_windows_.erase(entry);
      FailRegularRestore();
      return;
    }
    entry->second.native_requested = true;
    entry->second.window->ShowRestoredRegularWindow(
        *window_, entry->second.frame,
        base::BindOnce(&DesktopParts::NativeRegularReady, weak_.GetWeakPtr(),
                       generation));
  }

  void RegularClosed(uint64_t generation) {
    const auto found = regular_windows_.find(generation);
    if (found == regular_windows_.end())
      return;
    const auto quit_owner =
        application_quit_ ? found->second.window : std::shared_ptr<Desktop>();
    const bool published = found->second.published;
    retired_regular_windows_.push_back(
        found->second.window->weak_.GetWeakPtr());
    regular_windows_.erase(found);
    WakeExternal();
    if (quit_owner) {
      if (primary_closed_ && regular_windows_.empty() && !windowless_external_)
        keep_alive_.reset();
      quit_owner->ApplicationCloseRetired(true);
      return;
    }
    if (primary_closed_) {
      if (regular_windows_.empty()) {
        if (!windowless_external_)
          external_links_.clear();
        if (!windowless_external_)
          keep_alive_.reset();
      }
      return;
    }
    if (restoring_regular_) {
      FailRegularRestore();
      return;
    }
    if (CompleteRestorePrimaryClose())
      return;
    if (!published)
      return;
    window_->RefreshAfterChildClose();
    for (const auto& owner : Windows()) {
      if (owner && owner.get() != window_.get())
        owner->Update();
    }
    if (regular_windows_.empty() && std::exchange(primary_parked_, false)) {
      window_->ActivateRegularWindow();
      // A child may have been the sole live host of our saved selection.
      if (!window_->active() && window_->CanTraversePageFocus())
        window_->RestoreTabs(false);
    }
    SaveRegularLayout(*window_);
  }

  void NativeRegularReady(uint64_t generation, bool ready);
#endif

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
#if BUILDFLAG(IS_WIN)
    if (!external_links_.empty() && window_->PrepareWindowlessExternal()) {
      primary_closed_ = true;
      external_ready_ = true;
      WakeExternal();
      return;
    }
#endif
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
#if BUILDFLAG(IS_WIN)
    if (BeginRegularRestore())
      return;
#endif
    CompletePrimaryStartup();
  }

  void CompletePrimaryStartup() {
    if (primary_closed_)
      return;
    window_->RestoreTabs();
#if !BUILDFLAG(IS_WIN)
    const auto args = base::CommandLine::ForCurrentProcess()->GetArgs();
    if (!args.empty()) {
      GURL url(base::FilePath(args.front()).AsUTF8Unsafe());
      if (IsPageURL(url))
        window_->Submit(url, true);
    }
#endif
#if BUILDFLAG(IS_WIN)
    window_->FocusRegularTabWhenActive(window_->active());
    window_->ShowStartupPrivateStorageNotice();
    external_ready_ = true;
    WakeExternal();
#endif
  }

  void WindowClosed() {
#if BUILDFLAG(IS_WIN)
    restore_close_primary_.reset();
#endif
    if (std::exchange(primary_closed_, true))
      return;
#if BUILDFLAG(IS_WIN)
    if (regular_windows_.empty() && !windowless_external_)
      external_links_.clear();
    WakeExternal();
    if (regular_windows_.empty())
#else
    if (!child_ && detached_windows_.empty())
#endif
      keep_alive_.reset();
  }

#if !BUILDFLAG(IS_WIN)
  void DetachedClosed(unsigned generation) {
    detached_windows_.erase(generation);
    if (primary_closed_ && !child_ && detached_windows_.empty())
      keep_alive_.reset();
    else if (!primary_closed_)
      window_->RefreshAfterChildClose();
  }

  void ChildClosed(unsigned generation) {
    if (!child_ || generation != child_generation_)
      return;
    const bool published = std::exchange(child_published_, false);
    child_.reset();
    if (primary_closed_) {
      if (detached_windows_.empty())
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

#endif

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
#if BUILDFLAG(IS_WIN)
  std::shared_ptr<Desktop> window_;
#else
  std::unique_ptr<Desktop> window_;
#endif
#if BUILDFLAG(IS_WIN)
  struct QueuedExternal {
    base::WeakPtr<Desktop> source;
    std::shared_ptr<Desktop::ExternalLinkRequest> request;
    bool assigned = false, activated = false;
  };
  std::deque<QueuedExternal> external_links_;
  std::shared_ptr<Desktop> windowless_external_;
  bool external_presenting_ = false;
  uint64_t windowless_generation_ = 0;
  bool external_ready_ = false, draining_external_ = false,
       external_dispatch_queued_ = false;
  std::map<uint64_t, RegularEntry> regular_windows_;
  std::vector<base::WeakPtr<Desktop>> retired_regular_windows_;
  size_t retiring_regular_owners_ = 0;
  uint64_t primary_generation_ = 1;
  bool primary_reopening_ = false;
  uint64_t regular_generation_ = 0;
  std::optional<PrimaryWindowPlacement> primary_frame_;
  std::optional<SavedRegularWindowLayout> saved_regular_layout_;
  size_t restored_index_ = 0;
  bool restoring_regular_ = false;
  bool regular_restore_failed_ = false;
  base::WeakPtr<Desktop> restore_close_primary_;
#else
  std::map<unsigned, std::unique_ptr<Desktop>> detached_windows_;
  unsigned detached_generation_ = 0;
  std::unique_ptr<Desktop> child_;
  unsigned child_generation_ = 0;
  bool child_published_ = false;
#endif
  bool primary_parked_ = false;
  bool primary_closed_ = false;
  base::WeakPtrFactory<DesktopParts> weak_{this};
};

bool HandleDesktopExternalCommandLine(const base::CommandLine& command) {
#if BUILDFLAG(IS_WIN)
  if (!Activation().enabled ||
      !base::CommandLine::ForCurrentProcess()->HasSwitch("aven-desktop"))
    return false;
  const bool chord =
      (::GetKeyState(VK_CONTROL) & 0x8000) && (::GetKeyState(VK_MENU) & 0x8000);
  const auto arguments = command.GetArgs();
  if (arguments.empty() && Activation().parts &&
      &command != base::CommandLine::ForCurrentProcess() &&
      !command.HasSwitch("no-startup-window") && !command.HasSwitch("headless"))
    Activation().parts->ReopenExternalWindow();
  for (const auto& argument : arguments) {
    const GURL url(base::FilePath(argument).AsUTF8Unsafe());
    if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS())
      continue;
    if (Activation().parts)
      Activation().parts->QueueExternal(url, chord);
    else
      Activation().early_links.emplace_back(url, chord);
  }
  return true;
#else
  return false;
#endif
}

struct Desktop::WorkspaceSpace {
  struct Tab {
    std::string id;
    std::string profile_id;
    GURL url;
    std::u16string title;
    bool selected;
    bool pending_web_navigation;
    bool pinned;
    std::string raw_url;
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
  bool detached = false;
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
  std::optional<WorkspaceSpace::Tab> renderer_source;
  std::string renderer_space;
  bool manager = false;
  base::RepeatingCallback<bool()> manager_current;
};

struct Desktop::SpaceProfileChange {
  struct Replacement {
    std::string previous;
    std::string next;
    GURL url;
    std::string profile;
    bool retained = false;
  };
  struct Page {
    base::WeakPtr<Desktop> owner;
    base::WeakPtr<content::WebContents> page;
    std::optional<content::WeakDocumentPtr> document;
    GURL url;
    std::string previous;
    std::string next;
    std::string source_space, source_profile;
    bool placeholder;
    GURL saved_url;
    bool pending_navigation;
    std::unique_ptr<content::WebContents> replacement;
    bool retained = false;
  };
  base::WeakPtr<Desktop> initiator;
  std::vector<base::WeakPtr<Desktop>> owners;
  std::vector<Page> pages;
  std::string space;
  std::string source;
  std::string target;
  uint64_t ticket = 0;
  size_t checked = 0;
  bool waiting = false, manager = false, authenticated = false;
#if BUILDFLAG(IS_WIN)
  bool startup_recovery = false;
  std::vector<content::WebContents::ScopedIgnoreInputEvents> selection_input;
#endif
  std::optional<SpaceChange> change;
  base::OnceCallback<void(bool, std::u16string)> change_done;
  std::vector<Replacement> replacements;
  base::OnceCallback<void(std::u16string)> done;
};

#if BUILDFLAG(IS_WIN)
struct Desktop::BackgroundLink {
  base::WeakPtr<content::WebContents> source;
  base::WeakPtr<content::WebContents> selected;
  content::WeakDocumentPtr document;
  std::string opener;
  std::string space;
  std::string source_profile;
  std::string tab;
  std::optional<WorkspaceSpace::Tab> target;
  content::OpenURLParams params;
  base::OnceCallback<void(content::NavigationHandle&)> callback;
  bool extension_request = false;
  bool profile_replacement = false;
};
#endif

class Desktop::SwiftWorkspace {
 public:
  struct Split {
    std::string id;
    std::string anchor;
    std::string selected;
    int32_t layout = AVEN_SPLIT_SIDE_BY_SIDE;
    std::vector<std::string> panes;
    bool valid = true;
    SplitSizing sizing;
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
    matches_opener_ = Symbol<&aven_core_workspace_matches_opener>(
        library, "aven_core_workspace_matches_opener");
    selected_close_action_ = Symbol<&aven_core_workspace_selected_close_action>(
        library, "aven_core_workspace_selected_close_action");
    has_open_tabs_ = Symbol<&aven_core_workspace_has_open_tabs>(
        library, "aven_core_workspace_has_open_tabs");
    close_unloaded_pin_ = Symbol<&aven_core_workspace_close_unloaded_pin>(
        library, "aven_core_workspace_close_unloaded_pin");
    reorder_ordinary_tab_ = Symbol<&aven_core_workspace_reorder_ordinary_tab>(
        library, "aven_core_workspace_reorder_ordinary_tab");
    dispose_ =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    profile_accessible_ = Symbol<&aven_core_workspace_profile_accessible>(
        library, "aven_core_workspace_profile_accessible");
#if BUILDFLAG(IS_WIN)
    media_dismissal_ = Symbol<&aven_core_media_dismissal>(
        library, "aven_core_media_dismissal");
    visit_captures_ = Symbol<&aven_core_workspace_visit_device_captures>(
        library, "aven_core_workspace_visit_device_captures");
#endif
    visit_archive_ = Symbol<&aven_core_workspace_visit_archive>(
        library, "aven_core_workspace_visit_archive");
    prepare_archive_ = Symbol<&aven_core_workspace_prepare_archive_restore>(
        library, "aven_core_workspace_prepare_archive_restore");
    restore_archive_ = Symbol<&aven_core_workspace_restore_archived_tab>(
        library, "aven_core_workspace_restore_archived_tab");
    restore_archive_window_ =
        Symbol<&aven_core_workspace_restore_archived_tab_in_window>(
            library, "aven_core_workspace_restore_archived_tab_in_window");
    create_profile_space_ = reinterpret_cast<CreateProfileSpaceFunction>(
        library.GetFunctionPointer("aven_core_workspace_create_profile_space"));
    create_profile_space_with_icon_ =
        reinterpret_cast<CreateProfileSpaceWithIconFunction>(
            library.GetFunctionPointer(
                "aven_core_workspace_create_profile_space_with_icon"));
#if BUILDFLAG(IS_WIN)
    visit_manager_folder_ = Symbol<&aven_core_workspace_visit_manager_folder>(
        library, "aven_core_workspace_visit_manager_folder");
    can_clear_manager_tab_ = Symbol<&aven_core_workspace_can_clear_manager_tab>(
        library, "aven_core_workspace_can_clear_manager_tab");
    can_clear_tab_ = Symbol<&aven_core_workspace_can_clear_tab_in_window>(
        library, "aven_core_workspace_can_clear_tab_in_window");
    page_action_presentation_ = Symbol<&aven_core_page_action_presentation>(
        library, "aven_core_page_action_presentation");
    visit_page_action_presentation_ =
        Symbol<&aven_core_visit_page_action_presentation>(
            library, "aven_core_visit_page_action_presentation");
    display_address_ = Symbol<&aven_core_display_address>(
        library, "aven_core_display_address");
    begin_glance_ = Symbol<&aven_core_workspace_begin_glance_session>(
        library, "aven_core_workspace_begin_glance_session");
    begin_glance_from_glance_ =
        Symbol<&aven_core_workspace_begin_glance_from_glance>(
            library, "aven_core_workspace_begin_glance_from_glance");
    resolve_glance_ = Symbol<&aven_core_workspace_resolve_glance_input>(
        library, "aven_core_workspace_resolve_glance_input");
    check_glance_ = Symbol<&aven_core_workspace_check_glance_navigation>(
        library, "aven_core_workspace_check_glance_navigation");
    request_glance_close_ = Symbol<&aven_core_workspace_request_glance_close>(
        library, "aven_core_workspace_request_glance_close");
    finish_glance_close_ = Symbol<&aven_core_workspace_finish_glance_close>(
        library, "aven_core_workspace_finish_glance_close");
    discard_glance_ = Symbol<&aven_core_workspace_discard_glance>(
        library, "aven_core_workspace_discard_glance");
    visit_glance_shortcuts_ =
        Symbol<&aven_core_workspace_visit_glance_shortcuts>(
            library, "aven_core_workspace_visit_glance_shortcuts");
    update_glance_ = Symbol<&aven_core_workspace_update_glance_page>(
        library, "aven_core_workspace_update_glance_page");
    prepare_glance_ = Symbol<&aven_core_workspace_prepare_glance_promotion>(
        library, "aven_core_workspace_prepare_glance_promotion");
    commit_glance_ = Symbol<&aven_core_workspace_commit_glance_promotion>(
        library, "aven_core_workspace_commit_glance_promotion");
    open_private_ = Symbol<&aven_core_private_window_open>(
        library, "aven_core_private_window_open");
    private_identity_ = Symbol<&aven_core_private_window_identity>(
        library, "aven_core_private_window_identity");
    close_private_ = Symbol<&aven_core_private_window_close>(
        library, "aven_core_private_window_close");
    visit_private_ = Symbol<&aven_core_private_window_visit>(
        library, "aven_core_private_window_visit");
    open_private_command_ = Symbol<&aven_core_private_window_command_open>(
        library, "aven_core_private_window_command_open");
    open_recent_ = Symbol<&aven_core_recent_tabs_open>(
        library, "aven_core_recent_tabs_open");
    open_regular_recent_ = Symbol<&aven_core_regular_window_recent_tabs_open>(
        library, "aven_core_regular_window_recent_tabs_open");
    private_hover_action_ = Symbol<&aven_core_private_window_hover_action>(
        library, "aven_core_private_window_hover_action");
    private_visit_splits_ = Symbol<&aven_core_private_window_visit_splits>(
        library, "aven_core_private_window_visit_splits");
    private_split_ = Symbol<&aven_core_private_window_split>(
        library, "aven_core_private_window_split");
    private_split_sizing_ = Symbol<&aven_core_private_window_split_sizing>(
        library, "aven_core_private_window_split_sizing");
    private_resize_split_ = Symbol<&aven_core_private_window_resize_split>(
        library, "aven_core_private_window_resize_split");
    private_new_document_ = Symbol<&aven_core_private_window_new_document>(
        library, "aven_core_private_window_new_document");
    open_private_recent_ = Symbol<&aven_core_private_window_recent_tabs_open>(
        library, "aven_core_private_window_recent_tabs_open");
    close_recent_ = Symbol<&aven_core_recent_tabs_close>(
        library, "aven_core_recent_tabs_close");
    advance_recent_ = Symbol<&aven_core_recent_tabs_advance>(
        library, "aven_core_recent_tabs_advance");
    choice_recent_ = Symbol<&aven_core_recent_tabs_choice>(
        library, "aven_core_recent_tabs_choice");
    remove_recent_ = Symbol<&aven_core_recent_tabs_remove_closed_tab>(
        library, "aven_core_recent_tabs_remove_closed_tab");
    visit_recent_ = Symbol<&aven_core_recent_tabs_visit>(
        library, "aven_core_recent_tabs_visit");
    visit_recent_shortcuts_ = Symbol<&aven_core_recent_tabs_visit_shortcuts>(
        library, "aven_core_recent_tabs_visit_shortcuts");
    check_private_ = Symbol<&aven_core_private_window_check_navigation>(
        library, "aven_core_private_window_check_navigation");
    apply_private_ = Symbol<&aven_core_private_window_apply>(
        library, "aven_core_private_window_apply");
#endif
    split_sizing_ = Symbol<&aven_core_workspace_split_sizing_in_window>(
        library, "aven_core_workspace_split_sizing_in_window");
    resize_split_ = Symbol<&aven_core_workspace_resize_split_in_window>(
        library, "aven_core_workspace_resize_split_in_window");
    split_regular_ = Symbol<&aven_core_workspace_split_in_window>(
        library, "aven_core_workspace_split_in_window");
    drop_split_regular_ = Symbol<&aven_core_workspace_drop_split_in_window>(
        library, "aven_core_workspace_drop_split_in_window");
    drop_split_tab_regular_ =
        Symbol<&aven_core_workspace_drop_split_tab_in_window>(
            library, "aven_core_workspace_drop_split_tab_in_window");
    open_split_command_ = Symbol<&aven_core_command_open_split_in_window>(
        library, "aven_core_command_open_split_in_window");
    submit_split_command_ = Symbol<&aven_core_command_submit_split>(
        library, "aven_core_command_submit_split");
    visit_split_shortcuts_ = Symbol<&aven_core_workspace_visit_split_shortcuts>(
        library, "aven_core_workspace_visit_split_shortcuts");
    prepare_split_submission_ =
        Symbol<&aven_core_command_prepare_split_submission>(
            library, "aven_core_command_prepare_split_submission");

    visit_workspace_ = Symbol<&aven_core_workspace_visit>(
        library, "aven_core_workspace_visit");
    open_regular_ = Symbol<&aven_core_regular_window_open>(
        library, "aven_core_regular_window_open");
    close_regular_ = Symbol<&aven_core_regular_window_close>(
        library, "aven_core_regular_window_close");
    regular_sidebar_action_ =
        Symbol<&aven_core_workspace_regular_window_sidebar_action>(
            library, "aven_core_workspace_regular_window_sidebar_action");
#if BUILDFLAG(IS_WIN)
    visit_saved_regular_ =
        Symbol<&aven_core_workspace_visit_saved_regular_windows>(
            library, "aven_core_workspace_visit_saved_regular_windows");
    restore_regular_ = Symbol<&aven_core_regular_window_restore>(
        library, "aven_core_regular_window_restore");
    save_regular_layout_ =
        Symbol<&aven_core_workspace_save_regular_window_layout>(
            library, "aven_core_workspace_save_regular_window_layout");
    regular_page_host_ = Symbol<&aven_core_workspace_regular_window_page_host>(
        library, "aven_core_workspace_regular_window_page_host");
    regular_pinned_return_ =
        Symbol<&aven_core_workspace_regular_window_pinned_return_url>(
            library, "aven_core_workspace_regular_window_pinned_return_url");
    return_unloaded_pin_ =
        Symbol<&aven_core_workspace_return_unloaded_pin_in_window>(
            library, "aven_core_workspace_return_unloaded_pin_in_window");
    duplicate_tab_ = Symbol<&aven_core_workspace_duplicate_tab_in_window>(
        library, "aven_core_workspace_duplicate_tab_in_window");
#endif
    transfer_window_tab_ = Symbol<&aven_core_workspace_transfer_window_tab>(
        library, "aven_core_workspace_transfer_window_tab");
    visit_regular_ = Symbol<&aven_core_regular_window_visit>(
        library, "aven_core_regular_window_visit");
    visit_regular_splits_ = Symbol<&aven_core_regular_window_visit_splits>(
        library, "aven_core_regular_window_visit_splits");
    select_regular_ = Symbol<&aven_core_regular_window_select>(
        library, "aven_core_regular_window_select");
    create_regular_ = Symbol<&aven_core_regular_window_create>(
        library, "aven_core_regular_window_create");
    hover_modifier_ = Symbol<&aven_core_workspace_hover_modifier>(
        library, "aven_core_workspace_hover_modifier");
    set_hover_modifier_ = Symbol<&aven_core_workspace_set_hover_modifier>(
        library, "aven_core_workspace_set_hover_modifier");
    hover_profile_ = Symbol<&aven_core_workspace_hover_profile>(
        library, "aven_core_workspace_hover_profile");
    begin_hover_quick_view_ =
        Symbol<&aven_core_workspace_begin_hover_quick_view>(
            library, "aven_core_workspace_begin_hover_quick_view");
    resolve_quick_view_ =
        Symbol<&aven_core_workspace_resolve_link_presentation_in_window>(
            library, "aven_core_workspace_resolve_link_presentation_in_window");
    begin_quick_view_ = Symbol<&aven_core_workspace_begin_quick_view_in_window>(
        library, "aven_core_workspace_begin_quick_view_in_window");
    request_quick_view_close_ =
        Symbol<&aven_core_workspace_request_quick_view_close_in_window>(
            library, "aven_core_workspace_request_quick_view_close_in_window");
    finish_quick_view_close_ =
        Symbol<&aven_core_workspace_finish_quick_view_close_in_window>(
            library, "aven_core_workspace_finish_quick_view_close_in_window");
    discard_quick_view_ =
        Symbol<&aven_core_workspace_discard_quick_view_in_window>(
            library, "aven_core_workspace_discard_quick_view_in_window");
    promote_quick_view_ =
        Symbol<&aven_core_workspace_promote_quick_view_in_window>(
            library, "aven_core_workspace_promote_quick_view_in_window");
    VLOG(1) << "AVEN_QV_ADMIT stage=0 core_mask="
            << ((resolve_quick_view_ ? 1 : 0) | (begin_quick_view_ ? 2 : 0) |
                (request_quick_view_close_ ? 4 : 0) |
                (finish_quick_view_close_ ? 8 : 0) |
                (discard_quick_view_ ? 16 : 0) |
                (promote_quick_view_ ? 32 : 0));
    traffic_open_ = Symbol<&aven_core_traffic_control_open>(
        library, "aven_core_traffic_control_open");
    traffic_close_ = Symbol<&aven_core_traffic_control_close>(
        library, "aven_core_traffic_control_close");
    traffic_visit_ = Symbol<&aven_core_traffic_control_visit>(
        library, "aven_core_traffic_control_visit");
    traffic_edit_ = Symbol<&aven_core_traffic_control_edit>(
        library, "aven_core_traffic_control_edit");
    traffic_save_ = Symbol<&aven_core_traffic_control_save>(
        library, "aven_core_traffic_control_save");
    external_destination_ = Symbol<&aven_core_workspace_external_destination>(
        library, "aven_core_workspace_external_destination");
    external_page_ = Symbol<&aven_core_workspace_external_page>(
        library, "aven_core_workspace_external_page");
    begin_external_glance_ = Symbol<&aven_core_workspace_begin_external_glance>(
        library, "aven_core_workspace_begin_external_glance");
    parse_browser_update_ = Symbol<&aven_core_browser_update_parse_event>(
        library, "aven_core_browser_update_parse_event");
#if BUILDFLAG(IS_WIN)
    blocking_core_.visit_page =
        Symbol<&aven_core_workspace_visit_page_site_controls>(
            library, "aven_core_workspace_visit_page_site_controls");
    blocking_core_.visit = Symbol<&aven_core_workspace_visit_content_blocking>(library, "aven_core_workspace_visit_content_blocking");
    blocking_core_.set_exception = Symbol<&aven_core_workspace_set_content_blocking_exception>(library, "aven_core_workspace_set_content_blocking_exception");
    blocking_core_.set_preference = Symbol<&aven_core_workspace_set_browser_preference>(library, "aven_core_workspace_set_browser_preference");
    blocking_core_.dispose = Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    site_styles_core_.open = Symbol<&aven_core_site_styles_open>(
        library, "aven_core_site_styles_open");
    site_styles_core_.attach = Symbol<&aven_core_site_styles_attach>(
        library, "aven_core_site_styles_attach");
    site_styles_core_.close = Symbol<&aven_core_site_styles_close>(
        library, "aven_core_site_styles_close");
    site_styles_core_.visit = Symbol<&aven_core_site_styles_visit>(
        library, "aven_core_site_styles_visit");
    site_styles_core_.resolve = Symbol<&aven_core_site_styles_resolve>(
        library, "aven_core_site_styles_resolve");
    site_styles_core_.draft_open = Symbol<&aven_core_site_style_draft_open>(
        library, "aven_core_site_style_draft_open");
    site_styles_core_.draft_close = Symbol<&aven_core_site_style_draft_close>(
        library, "aven_core_site_style_draft_close");
    site_styles_core_.draft_edit = Symbol<&aven_core_site_style_draft_edit>(
        library, "aven_core_site_style_draft_edit");
    site_styles_core_.draft_visit = Symbol<&aven_core_site_style_draft_visit>(
        library, "aven_core_site_style_draft_visit");
    site_styles_core_.draft_save = Symbol<&aven_core_site_style_draft_save>(
        library, "aven_core_site_style_draft_save");
    site_styles_core_.update_begin =
        Symbol<&aven_core_site_styles_update_begin>(
            library, "aven_core_site_styles_update_begin");
    site_styles_core_.update_cancel =
        Symbol<&aven_core_site_styles_update_cancel>(
            library, "aven_core_site_styles_update_cancel");
    site_styles_core_.update_close =
        Symbol<&aven_core_site_styles_update_close>(
            library, "aven_core_site_styles_update_close");
    site_styles_core_.update_prepare =
        Symbol<&aven_core_site_styles_update_prepare>(
            library, "aven_core_site_styles_update_prepare");
    site_styles_core_.update_commit =
        Symbol<&aven_core_site_styles_update_commit>(
            library, "aven_core_site_styles_update_commit");
    site_styles_core_.prepared_close =
        Symbol<&aven_core_site_styles_prepared_close>(
            library, "aven_core_site_styles_prepared_close");
    site_styles_core_.redirect_allowed =
        Symbol<&aven_core_site_styles_redirect_allowed>(
            library, "aven_core_site_styles_redirect_allowed");
    site_styles_core_.get_preference =
        Symbol<&aven_core_workspace_get_browser_preference>(
            library, "aven_core_workspace_get_browser_preference");
    site_styles_core_.set_preference =
        Symbol<&aven_core_workspace_set_browser_preference>(
            library, "aven_core_workspace_set_browser_preference");
    site_styles_core_.dispose =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    profile_settings_core_.visit = Symbol<&aven_core_profile_settings_visit>(
        library, "aven_core_profile_settings_visit");
    profile_settings_core_.set_archive_hours =
        Symbol<&aven_core_profile_settings_set_archive_hours>(
            library, "aven_core_profile_settings_set_archive_hours");
    profile_settings_core_.set_document =
        Symbol<&aven_core_profile_settings_set_document>(
            library, "aven_core_profile_settings_set_document");
    profile_settings_core_.draft_open =
        Symbol<&aven_core_profile_settings_draft_open>(
            library, "aven_core_profile_settings_draft_open");
    profile_settings_core_.draft_visit =
        Symbol<&aven_core_profile_settings_draft_visit>(
            library, "aven_core_profile_settings_draft_visit");
    profile_settings_core_.draft_edit =
        Symbol<&aven_core_profile_settings_draft_edit>(
            library, "aven_core_profile_settings_draft_edit");
    profile_settings_core_.draft_save =
        Symbol<&aven_core_profile_settings_draft_save>(
            library, "aven_core_profile_settings_draft_save");
    profile_settings_core_.draft_close =
        Symbol<&aven_core_profile_settings_draft_close>(
            library, "aven_core_profile_settings_draft_close");
    profile_settings_core_.bookmark_targets =
        Symbol<&aven_core_bookmark_targets>(library,
                                            "aven_core_bookmark_targets");
    profile_settings_core_.bookmark_parse =
        Symbol<&aven_core_bookmark_parse>(library, "aven_core_bookmark_parse");
    profile_settings_core_.bookmark_close =
        Symbol<&aven_core_bookmark_close>(library, "aven_core_bookmark_close");
    profile_settings_core_.bookmark_apply =
        Symbol<&aven_core_bookmark_apply>(library, "aven_core_bookmark_apply");
    profile_settings_core_.recovery_directory =
        Symbol<&aven_core_workspace_recovery_directory>(
            library, "aven_core_workspace_recovery_directory");
    profile_settings_core_.export_capture =
        Symbol<&aven_core_workspace_export_capture>(
            library, "aven_core_workspace_export_capture");
    profile_settings_core_.export_write =
        Symbol<&aven_core_workspace_export_write>(
            library, "aven_core_workspace_export_write");
    profile_settings_core_.export_close =
        Symbol<&aven_core_workspace_export_close>(
            library, "aven_core_workspace_export_close");
    profile_settings_core_.page_url =
        Symbol<&aven_core_profile_settings_page_url>(
            library, "aven_core_profile_settings_page_url");
    profile_settings_core_.locked_space =
        Symbol<&aven_core_profile_settings_locked_space>(
            library, "aven_core_profile_settings_locked_space");
    profile_settings_core_.open_page =
        Symbol<&aven_core_profile_settings_open_page>(
            library, "aven_core_profile_settings_open_page");
    profile_settings_core_.archive_candidates =
        Symbol<&aven_core_profile_settings_visit_archive_candidates>(
            library, "aven_core_profile_settings_visit_archive_candidates");
    profile_settings_core_.archive_candidate =
        Symbol<&aven_core_profile_settings_archive_candidate>(
            library, "aven_core_profile_settings_archive_candidate");
    profile_settings_core_.enable_new_document =
        Symbol<&aven_core_command_enable_new_document>(
            library, "aven_core_command_enable_new_document");
    profile_settings_core_.dispose =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    website_profiles_core_.visit =
        Symbol<&aven_core_workspace_visit_website_profiles>(
            library, "aven_core_workspace_visit_website_profiles");
    website_profiles_core_.can_assign =
        Symbol<&aven_core_workspace_can_assign_website_profile>(
            library, "aven_core_workspace_can_assign_website_profile");
    website_profiles_core_.assign = Symbol<&aven_core_links_assign_website>(
        library, "aven_core_links_assign_website");
    website_profiles_core_.dispose =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");
    website_profiles_core_.page = Symbol<&aven_core_workspace_external_page>(
        library, "aven_core_workspace_external_page");

    links_settings_core_.visit = Symbol<&aven_core_links_settings_visit>(
        library, "aven_core_links_settings_visit");
    links_settings_core_.set = Symbol<&aven_core_links_settings_set>(
        library, "aven_core_links_settings_set");
    links_settings_core_.set_archive =
        Symbol<&aven_core_links_settings_set_archive>(
            library, "aven_core_links_settings_set_archive");
    links_settings_core_.link = Symbol<&aven_core_links_glance_request>(
        library, "aven_core_links_glance_request");
    links_settings_core_.auxiliary_revision =
        Symbol<&aven_core_links_auxiliary_revision>(
            library, "aven_core_links_auxiliary_revision");
    links_settings_core_.auxiliary_child =
        Symbol<&aven_core_links_auxiliary_child>(
            library, "aven_core_links_auxiliary_child");
    links_settings_core_.auxiliary_plan =
        Symbol<&aven_core_links_auxiliary_plan>(
            library, "aven_core_links_auxiliary_plan");
    links_settings_core_.auxiliary_plan_visit =
        Symbol<&aven_core_links_auxiliary_plan_visit>(
            library, "aven_core_links_auxiliary_plan_visit");
    links_settings_core_.auxiliary_plan_begin =
        Symbol<&aven_core_links_auxiliary_plan_begin>(
            library, "aven_core_links_auxiliary_plan_begin");
    links_settings_core_.auxiliary_plan_destroy =
        Symbol<&aven_core_links_auxiliary_plan_destroy>(
            library, "aven_core_links_auxiliary_plan_destroy");
    links_settings_core_.reload_plan = Symbol<&aven_core_links_reload_plan>(
        library, "aven_core_links_reload_plan");
    links_settings_core_.reload_visit = Symbol<&aven_core_links_reload_visit>(
        library, "aven_core_links_reload_visit");
    links_settings_core_.reload_save = Symbol<&aven_core_links_reload_save>(
        library, "aven_core_links_reload_save");
    links_settings_core_.reload_rollback =
        Symbol<&aven_core_links_reload_rollback>(
            library, "aven_core_links_reload_rollback");
    links_settings_core_.reload_ready = Symbol<&aven_core_links_reload_ready>(
        library, "aven_core_links_reload_ready");
    links_settings_core_.reload_destroy =
        Symbol<&aven_core_links_reload_destroy>(
            library, "aven_core_links_reload_destroy");
    links_settings_core_.touch = Symbol<&aven_core_links_glance_touch>(
        library, "aven_core_links_glance_touch");
    links_settings_core_.can_archive =
        Symbol<&aven_core_links_glance_can_archive>(
            library, "aven_core_links_glance_can_archive");
    links_settings_core_.archive = Symbol<&aven_core_links_glance_archive>(
        library, "aven_core_links_glance_archive");
    links_settings_core_.websites =
        Symbol<&aven_core_workspace_visit_website_profiles>(
            library, "aven_core_workspace_visit_website_profiles");
    links_settings_core_.can_assign =
        Symbol<&aven_core_workspace_can_assign_website_profile>(
            library, "aven_core_workspace_can_assign_website_profile");
    links_settings_core_.assign = Symbol<&aven_core_links_assign_website>(
        library, "aven_core_links_assign_website");
    links_settings_core_.dispose =
        Symbol<&aven_core_dispose_string>(library, "aven_core_dispose_string");

#endif

    private_preview_quit_stamp_ =
        Symbol<&aven_core_private_preview_application_quit_stamp>(
            library, "aven_core_private_preview_application_quit_stamp");
    application_quit_stamp_ =
        Symbol<&aven_core_workspace_application_quit_stamp>(
            library, "aven_core_workspace_application_quit_stamp");
    private_application_quit_stamp_ =
        Symbol<&aven_core_private_window_application_quit_stamp>(
            library, "aven_core_private_window_application_quit_stamp");
    commit_application_quit_ =
        Symbol<&aven_core_workspace_commit_application_quit>(
            library, "aven_core_workspace_commit_application_quit");
    shortcut_intent_ = Symbol<&aven_core_workspace_shortcut_intent>(
        library, "aven_core_workspace_shortcut_intent");
    private_shortcut_intent_ =
        Symbol<&aven_core_private_window_shortcut_intent>(
            library, "aven_core_private_window_shortcut_intent");
    normalize_shortcut_ = Symbol<&aven_core_normalize_shortcut>(
        library, "aven_core_normalize_shortcut");
    get_shortcut_catalog_ = Symbol<&aven_core_workspace_shortcut_catalog>(
        library, "aven_core_workspace_shortcut_catalog");
    set_shortcut_ = Symbol<&aven_core_workspace_set_shortcut>(
        library, "aven_core_workspace_set_shortcut");
    visit_shortcuts_ = Symbol<&aven_core_workspace_visit_shortcuts>(
        library, "aven_core_workspace_visit_shortcuts");
    integrations_ = Symbol<&aven_core_workspace_integrations>(
        library, "aven_core_workspace_integrations");
    get_application_icon_ = Symbol<&aven_core_workspace_get_application_icon>(
        library, "aven_core_workspace_get_application_icon");
    set_application_icon_ = Symbol<&aven_core_workspace_set_application_icon>(
        library, "aven_core_workspace_set_application_icon");
    get_browser_preference_ =
        Symbol<&aven_core_workspace_get_browser_preference>(
            library, "aven_core_workspace_get_browser_preference");
    set_browser_preference_ =
        Symbol<&aven_core_workspace_set_browser_preference>(
            library, "aven_core_workspace_set_browser_preference");
    visit_search_providers_ =
        Symbol<&aven_core_workspace_visit_search_providers>(
            library, "aven_core_workspace_visit_search_providers");
    validate_search_provider_ =
        Symbol<&aven_core_workspace_validate_search_provider>(
            library, "aven_core_workspace_validate_search_provider");
    add_search_provider_ = Symbol<&aven_core_workspace_add_search_provider>(
        library, "aven_core_workspace_add_search_provider");
    remove_search_provider_ =
        Symbol<&aven_core_workspace_remove_search_provider>(
            library, "aven_core_workspace_remove_search_provider");
    mirror_search_preferences_ =
        Symbol<&aven_core_workspace_mirror_search_preferences>(
            library, "aven_core_workspace_mirror_search_preferences");
    set_native_search_ = Symbol<&aven_core_command_set_native_search>(
        library, "aven_core_command_set_native_search");
    begin_suggestions_ = Symbol<&aven_core_command_begin_suggestions>(
        library, "aven_core_command_begin_suggestions");
    finish_suggestions_ = Symbol<&aven_core_command_finish_suggestions>(
        library, "aven_core_command_finish_suggestions");
    open_search_settings_ =
        Symbol<&aven_core_workspace_open_profile_search_settings>(
            library, "aven_core_workspace_open_profile_search_settings");
    apply_regular_ = Symbol<&aven_core_regular_window_apply>(
        library, "aven_core_regular_window_apply");
    check_regular_profile_ =
        Symbol<&aven_core_regular_window_check_navigation_profile>(
            library, "aven_core_regular_window_check_navigation_profile");
    open_regular_command_ = Symbol<&aven_core_regular_window_command_open>(
        library, "aven_core_regular_window_command_open");
    begin_tab_close_ = Symbol<&aven_core_workspace_begin_tab_close_in_window>(
        library, "aven_core_workspace_begin_tab_close_in_window");
    finish_tab_close_ = Symbol<&aven_core_workspace_finish_tab_close_in_window>(
        library, "aven_core_workspace_finish_tab_close_in_window");
    begin_child_tab_close_ = Symbol<&aven_core_regular_window_begin_tab_close>(
        library, "aven_core_regular_window_begin_tab_close");
    close_unloaded_child_tab_ =
        Symbol<&aven_core_regular_window_close_unloaded_tab>(
            library, "aven_core_regular_window_close_unloaded_tab");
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
    resolve_window_shortcut_ =
        Symbol<&aven_core_workspace_resolve_navigation_shortcut_in_window>(
            library,
            "aven_core_workspace_resolve_navigation_shortcut_in_window");
    change_space_profile_ =
        Symbol<&aven_core_workspace_change_space_profile>(
            library, "aven_core_workspace_change_space_profile");
    change_space_ = Symbol<&aven_core_workspace_change_space>(
        library, "aven_core_workspace_change_space");
    change_space_profile_manager_ =
        Symbol<&aven_core_workspace_change_space_profile_in_manager>(
            library, "aven_core_workspace_change_space_profile_in_manager");
    protection_ready_ = Symbol<&aven_core_workspace_protection_ready>(
        library, "aven_core_workspace_protection_ready");
    begin_space_authentication_ =
        Symbol<&aven_core_workspace_begin_space_authentication>(
            library, "aven_core_workspace_begin_space_authentication");
    inspect_space_protection_ =
        Symbol<&aven_core_workspace_inspect_space_protection>(
            library, "aven_core_workspace_inspect_space_protection");
    finish_space_authentication_ =
        Symbol<&aven_core_workspace_finish_space_authentication>(
            library, "aven_core_workspace_finish_space_authentication");
    lock_spaces_ = Symbol<&aven_core_workspace_lock_spaces>(
        library, "aven_core_workspace_lock_spaces");
    valid_space_secret_ = Symbol<&aven_core_space_secret_is_valid>(
        library, "aven_core_space_secret_is_valid");
    valid_space_name_ = Symbol<&aven_core_spaces_manager_name_valid>(
        library, "aven_core_spaces_manager_name_valid");
#if BUILDFLAG(IS_WIN)
    private_window_profile_ =
        Symbol<&aven_core_workspace_private_window_profile>(
            library, "aven_core_workspace_private_window_profile");
    sidebar_selection_ = Symbol<&aven_core_sidebar_selection>(
        library, "aven_core_sidebar_selection");
#endif
    visit_spaces_manager_ = Symbol<&aven_core_workspace_visit_spaces_manager>(
        library, "aven_core_workspace_visit_spaces_manager");
    apply_spaces_manager_ = Symbol<&aven_core_workspace_apply_spaces_manager>(
        library, "aven_core_workspace_apply_spaces_manager");
    space_accessible_ = Symbol<&aven_core_workspace_space_accessible>(
        library, "aven_core_workspace_space_accessible");
    visit_favicon_ = Symbol<&aven_core_workspace_visit_tab_favicon_in_window>(
        library, "aven_core_workspace_visit_tab_favicon_in_window");
    update_favicon_ = Symbol<&aven_core_workspace_update_navigation_favicon>(
        library, "aven_core_workspace_update_navigation_favicon");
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
#if BUILDFLAG(IS_WIN)
    extension_destination_allowed_ =
        Symbol<&aven_core_extension_destination_allowed>(
            library, "aven_core_extension_destination_allowed");
    restore_page_profile_ = Symbol<&aven_core_workspace_restore_page_profile>(
        library, "aven_core_workspace_restore_page_profile");
#endif
    open_background_link_ =
        Symbol<&aven_core_workspace_open_background_link_in_window>(
            library, "aven_core_workspace_open_background_link_in_window");
    adopt_renderer_tab_ =
        Symbol<&aven_core_workspace_adopt_renderer_tab_in_window>(
            library, "aven_core_workspace_adopt_renderer_tab_in_window");
    replace_renderer_tab_ =
        Symbol<&aven_core_workspace_replace_renderer_tab_for_profile_in_window>(
            library,
            "aven_core_workspace_replace_renderer_tab_for_profile_in_window");
    place_tab_ = Symbol<&aven_core_workspace_place_tab_in_window>(
        library, "aven_core_workspace_place_tab_in_window");
    placement_folders_ =
        Symbol<&aven_core_workspace_visit_placement_folders_in_window>(
            library, "aven_core_workspace_visit_placement_folders_in_window");
#if BUILDFLAG(IS_WIN)
    visit_folder_ = Symbol<&aven_core_workspace_visit_folder_in_window>(
        library, "aven_core_workspace_visit_folder_in_window");
    edit_folder_ = Symbol<&aven_core_workspace_edit_folder_in_window>(
        library, "aven_core_workspace_edit_folder_in_window");
#endif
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
#if BUILDFLAG(IS_WIN)
    command_settings_allowed_ = Symbol<&aven_core_command_settings_allowed>(
        library, "aven_core_command_settings_allowed");
    command_open_settings_ = Symbol<&aven_core_command_open_settings>(
        library, "aven_core_command_open_settings");
    command_catalog_ = Symbol<&aven_core_command_windows_catalog>(
        library, "aven_core_command_windows_catalog");
    command_local_ = Symbol<&aven_core_command_is_local>(
        library, "aven_core_command_is_local");
    command_decoration_ = Symbol<&aven_core_command_visit_decoration1>(
        library, "aven_core_command_visit_decoration1");
#endif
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
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
#if BUILDFLAG(IS_WIN)
    const auto protected_open = Symbol<&aven_core_workspace_open_with_protection>(
        library, "aven_core_workspace_open_with_protection");
    const bool protection_capable = protected_open && protection_ready_ &&
        begin_space_authentication_ && finish_space_authentication_ &&
        lock_spaces_ && profile_accessible_ && space_accessible_ && change_space_ &&
        change_space_profile_manager_ && valid_space_name_ && valid_space_secret_ &&
        SupportsSpacesManager() && CanOpenProtectedWorkspace(directory);
    const auto encrypted_open =
        Symbol<&aven_core_workspace_open_with_encrypted_storage>(
            library, "aven_core_workspace_open_with_encrypted_storage");
    admit_windows_encrypted_ =
        Symbol<&aven_core_workspace_admit_encrypted_windows_mount>(
            library, "aven_core_workspace_admit_encrypted_windows_mount");
    encrypted_state_ = Symbol<&aven_core_workspace_encrypted_storage_state>(
        library, "aven_core_workspace_encrypted_storage_state");
    enable_windows_custos_storage_v2_ =
        Symbol<&aven_core_workspace_enable_windows_crypto_storage_v2>(
            library, "aven_core_workspace_enable_windows_crypto_storage_v2");
    prepare_windows_removal_ =
        Symbol<&aven_core_workspace_prepare_windows_storage_removal>(
            library, "aven_core_workspace_prepare_windows_storage_removal");
    finish_windows_removal_ =
        Symbol<&aven_core_workspace_finish_windows_storage_removal>(
            library, "aven_core_workspace_finish_windows_storage_removal");
    retire_encrypted_ = Symbol<&aven_core_workspace_retire_encrypted_mount>(
        library, "aven_core_workspace_retire_encrypted_mount");
    // Reading sealed workspaces must not depend on provider installation.
    encrypted_storage_ = protection_capable && encrypted_open &&
                         admit_windows_encrypted_ && encrypted_state_ &&
                         enable_windows_custos_storage_v2_ &&
                         prepare_windows_removal_ && finish_windows_removal_ &&
                         retire_encrypted_;
    workspace_ = (encrypted_storage_ ? encrypted_open
                  : protection_capable
                      ? protected_open
                      : open)(path.AsUTF8Unsafe().c_str(), &status, &message);
#elif BUILDFLAG(IS_LINUX)
    const auto encrypted_open =
        Symbol<&aven_core_workspace_open_with_encrypted_storage>(
            library, "aven_core_workspace_open_with_encrypted_storage");
    admit_encrypted_ = Symbol<&aven_core_workspace_admit_encrypted_mount>(
        library, "aven_core_workspace_admit_encrypted_mount");
    retire_encrypted_ = Symbol<&aven_core_workspace_retire_encrypted_mount>(
        library, "aven_core_workspace_retire_encrypted_mount");
    base::FilePath cache;
    chrome::GetUserCacheDirectory(path.DirName(), &cache);
    encrypted_storage_ =
        encrypted_open && admit_encrypted_ && retire_encrypted_ &&
        protection_ready_ && change_space_ && begin_space_authentication_ &&
        finish_space_authentication_ && lock_spaces_ && profile_accessible_ &&
        SupportsSpacesManager() && LinuxVault::Available() &&
        cache == path.DirName() &&
        base::FeatureList::IsEnabled(features::kDestroyProfileOnBrowserClose) &&
        !base::CommandLine::ForCurrentProcess()->HasSwitch("disk-cache-dir");
    workspace_ = (encrypted_storage_ ? encrypted_open : open)(
        path.AsUTF8Unsafe().c_str(), &status, &message);
#else
    workspace_ = open(path.AsUTF8Unsafe().c_str(), &status, &message);
#endif
    (void)library.release();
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

  std::optional<std::u16string> DisplayAddress(const GURL& url,
                                               bool show_full) const {
    if (!display_address_)
      return std::nullopt;
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> label(
        display_address_(url.spec().c_str(), show_full), dispose_);
    if (!label)
      return std::nullopt;
    return base::UTF8ToUTF16(label.get());
  }

  bool SupportsPageActionPresentation() const {
    return visit_page_action_presentation_ || page_action_presentation_;
  }

  std::optional<DesktopPageActionPresentation> PresentPageActions(
      const GURL& url,
      int32_t security,
      double zoom_factor,
      bool has_certificate) const {
    if (visit_page_action_presentation_) {
      std::optional<DesktopPageActionPresentation> result;
      visit_page_action_presentation_(
          url.spec().c_str(), security, zoom_factor, has_certificate, &result,
          [](void* context, const char* title, const char* detail,
             const char* symbol, int32_t percent, int32_t insecure,
             int32_t can_inspect) {
            auto* output =
                static_cast<std::optional<DesktopPageActionPresentation>*>(
                    context);
            *output = DesktopPageActionPresentation{base::UTF8ToUTF16(title),
                                                    percent,
                                                    insecure != 0,
                                                    base::UTF8ToUTF16(detail),
                                                    base::UTF8ToUTF16(symbol),
                                                    can_inspect != 0};
          });
      return result;
    }
    if (!page_action_presentation_)
      return std::nullopt;
    int32_t percent = 0;
    int32_t insecure = 0;
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> title(
        page_action_presentation_(url.spec().c_str(), security, zoom_factor,
                                  &percent, &insecure),
        dispose_);
    if (!title)
      return std::nullopt;
    return DesktopPageActionPresentation{base::UTF8ToUTF16(title.get()),
                                         percent,
                                         insecure != 0,
                                         {},
                                         {},
                                         has_certificate};
  }

  bool SupportsHistory() const {
    return begin_history_ && finish_history_ && history_unavailable_ &&
           move_selection_ && clear_provider_ && provider_name_;
  }

  bool SupportsSpacesManager() const {
    return visit_spaces_manager_ && apply_spaces_manager_ &&
           SupportsSpaceEditing();
  }
#if BUILDFLAG(IS_WIN)
  bool SupportsSidebarSelection() const {
    return sidebar_selection_ && change_space_ && dispose_;
  }

  std::optional<std::string> ResolveSidebarSelection(const char* space,
                                                     const char* active,
                                                     const char* clicked,
                                                     const char* ordered_csv,
                                                     const char* selected_csv,
                                                     int32_t modifiers) const {
    if (!SupportsSidebarSelection() || !space || !active || !clicked ||
        !ordered_csv || !selected_csv)
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> result(
        sidebar_selection_(space, active, clicked, ordered_csv, selected_csv,
                           modifiers),
        dispose_);
    return result ? std::optional(std::string(result.get())) : std::nullopt;
  }
#endif
  std::optional<SpacesManagerSnapshot> ReadSpacesManager(
      const RegularWindow* window) const {
    if (!SupportsSpacesManager())
      return std::nullopt;
    SpacesManagerSnapshot result;
    const auto status = visit_spaces_manager_(
        workspace_, window ? window->handle.get() : nullptr, &result,
        [](void* value, const char* id, const char* profile,
           const char* name, const char* symbol, const char* profile_name,
           const char* tint, uint32_t flags, int32_t method) {
          auto& data = *static_cast<SpacesManagerSnapshot*>(value);
          data.columns.push_back(
              {id, profile, base::UTF8ToUTF16(name),
               base::UTF8ToUTF16(symbol), base::UTF8ToUTF16(profile_name),
               base::UTF8ToUTF16(tint), flags, method, {}, {}, {}});
        },
        [](void* value, int32_t kind, const char* space, const char* id,
           const char* folder, const char* profile, const char* title,
           const char* url, const char* icon, const char* pinned_url,
           const char* website_profile, uint32_t flags, int32_t muted,
           int32_t pin_away) {
          auto& data = *static_cast<SpacesManagerSnapshot*>(value);
          const auto column = std::ranges::find(
              data.columns, space, &SpacesManagerSnapshot::Column::id);
          if (column == data.columns.end() || (column->flags & 16))
            return;
          column->rows.push_back(
              {kind, id, space, folder, profile, website_profile,
               base::UTF8ToUTF16(title), base::UTF8ToUTF16(url),
               base::UTF8ToUTF16(icon), base::UTF8ToUTF16(pinned_url), flags,
               muted != 0, pin_away != 0});
        },
        [](void* value, const char* space, const char* id, const char* name,
           const char* icon) {
          auto& data = *static_cast<SpacesManagerSnapshot*>(value);
          SpacesManagerSnapshot::Profile profile{
              id, base::UTF8ToUTF16(name), base::UTF8ToUTF16(icon)};
          if (!*space) {
            data.profiles.push_back(std::move(profile));
            return;
          }
          const auto column = std::ranges::find(
              data.columns, space, &SpacesManagerSnapshot::Column::id);
          if (column != data.columns.end())
            column->profiles.push_back(std::move(profile));
        },
        [](void* value, const char* id, const char* anchor, int32_t layout,
           const char* selected, const char* pane, int32_t index) {
          auto& data = *static_cast<SpacesManagerSnapshot*>(value);
          auto group = std::ranges::find(
              data.splits, id, &SpacesManagerSnapshot::Split::id);
          if (group == data.splits.end()) {
            data.splits.push_back({id, anchor, selected, layout, {}});
            group = std::prev(data.splits.end());
          }
          if (index >= 0 && static_cast<size_t>(index) == group->panes.size())
            group->panes.emplace_back(pane);
        },
        &result.revision, &result.rows_revision);
    if (status != AVEN_WORKSPACE_OK)
      return std::nullopt;
    for (auto& column : result.columns)
      column.style = SpaceStyle(column.id);
    return result;
  }
  std::pair<std::string, std::u16string> ApplySpacesManager(
      const SpacesManagerSnapshot& expected,
      const RegularWindow* window,
      int32_t operation,
      const std::string& space,
      const std::string& row,
      const std::string& target,
      const std::u16string& text) {
    if (!SupportsSpacesManager() || space.contains('\0') ||
        row.contains('\0') || target.contains('\0'))
      return {{}, u"This Space is no longer available."};
    const auto input = base::UTF16ToUTF8(text);
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> id(
        apply_spaces_manager_(
            workspace_, window ? window->handle.get() : nullptr,
            expected.revision, expected.rows_revision, operation,
            space.c_str(), row.c_str(), target.c_str(), input.data(),
            input.size(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {id ? id.get() : "", {}};
    return {{}, error ? base::UTF8ToUTF16(error.get())
                      : u"Could not save this Space change."};
  }
  bool SpaceAccessible(const std::string& id) const {
    if (id.empty() || id.contains('\0'))
      return false;
    if (space_accessible_)
      return space_accessible_(workspace_, id.c_str()) == 1;
    return Space(id).space_id == id;
  }
  bool SupportsRegularWindow() const {
    return open_regular_ && close_regular_ && visit_regular_ &&
           select_regular_ && apply_regular_ && check_regular_profile_ &&
           open_regular_command_;
  }

  std::pair<std::optional<SpaceChange>, std::u16string> ChangeSpace(
      const RegularWindow* window, int32_t phase, SpaceChange plan,
      const std::u16string& name, bool authenticated) const {
    if (!change_space_ || plan.space.contains('\0'))
      return {std::nullopt, u"This Space change is unavailable."};
    const auto text = base::UTF16ToUTF8(name);
    if (phase != 0)
      plan.retiring.clear();
    char* message = nullptr;
    const auto status = change_space_(workspace_,
        window ? window->handle.get() : nullptr, phase, plan.operation,
        plan.space.c_str(), text.data(), text.size(), plan.method,
        plan.moving.c_str(), plan.target.c_str(), plan.folder.c_str(),
        plan.before.c_str(), plan.placement, &plan.token, authenticated, &plan,
        phase == 2 ? nullptr : +[](void* value, uint64_t token,
            const char* space, const char* profile, const char* credential,
            int32_t method, const char* previous, const char* next,
            const char* address, const char* source) {
          auto& result = *static_cast<SpaceChange*>(value);
          result.token = token;
          result.space = space;
          result.profile = profile;
          result.credential = credential;
          result.method = method;
          if (*previous)
            result.retiring.push_back({previous, next, source, GURL(address)});
        }, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK
               ? std::pair(std::optional(std::move(plan)), std::u16string())
               : std::pair(std::optional<SpaceChange>(),
                   error ? base::UTF8ToUTF16(error.get())
                         : u"The Space change could not be saved.");
  }
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  bool HasEncryptedStorage() const { return encrypted_storage_; }
#if BUILDFLAG(IS_LINUX)
  bool AdmitEncryptedMount(uint64_t token, int fd) const {
    if (!encrypted_storage_)
      return false;
    const auto status = admit_encrypted_(workspace_, token, fd);
    if (status != AVEN_WORKSPACE_OK)
      LOG(ERROR) << "Private Space mount admission failed with status "
                 << status;
    return status == AVEN_WORKSPACE_OK;
  }
#else
  int EncryptedStorageState(uint64_t token) const {
    return encrypted_storage_ ? encrypted_state_(workspace_, token) : -1;
  }
  bool AdmitEncryptedWindowsMount(uint64_t token, uintptr_t root) const {
    return encrypted_storage_ &&
           admit_windows_encrypted_(workspace_, token, root) ==
               AVEN_WORKSPACE_OK;
  }
  bool EnableWindowsCustosStorageV2() const {
    return encrypted_storage_ && enable_windows_custos_storage_v2_ &&
           enable_windows_custos_storage_v2_(workspace_) == AVEN_WORKSPACE_OK;
  }
  bool PrepareWindowsStorageRemoval(uint64_t token) const {
    return encrypted_storage_ &&
           prepare_windows_removal_(workspace_, token) == AVEN_WORKSPACE_OK;
  }
  bool FinishWindowsStorageRemoval(uint64_t token, uintptr_t root) const {
    return encrypted_storage_ &&
           finish_windows_removal_(workspace_, token, root) ==
               AVEN_WORKSPACE_OK;
  }
#endif
  bool RetireEncryptedMount(const std::string& profile) const {
    return encrypted_storage_ &&
           retire_encrypted_(workspace_, profile.c_str()) == AVEN_WORKSPACE_OK;
  }
#if BUILDFLAG(IS_WIN)
  int RetireWindowsEncryptedMount(const std::string& profile) const {
    return encrypted_storage_ ? retire_encrypted_(workspace_, profile.c_str())
                              : AVEN_WORKSPACE_UNSUPPORTED;
  }
#endif
#endif
  bool EnableSpaceProtection() const {
    return protection_ready_ && begin_space_authentication_ &&
           finish_space_authentication_ && lock_spaces_ &&
           valid_space_secret_ && valid_space_name_ &&
           protection_ready_(workspace_) == AVEN_WORKSPACE_OK;
  }
  bool ValidSpaceName(const std::u16string& text) const {
    const auto bytes = base::UTF16ToUTF8(text);
    return valid_space_name_ &&
           valid_space_name_(bytes.data(), bytes.size()) == 1;
  }
  bool ValidSpaceSecret(const std::string& text) const {
    return text.size() <= 1024 && valid_space_secret_ &&
           valid_space_secret_(text.data(), text.size()) == 1;
  }
  std::optional<SpaceAuthentication> BeginSpaceAuthentication(
      const RegularWindow* window, const std::string& space, int32_t purpose) const {
    if (!begin_space_authentication_ || space.contains('\0'))
      return std::nullopt;
    SpaceAuthentication result;
    const auto status = begin_space_authentication_(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        purpose, &result,
        [](void* value, uint64_t token, const char* id, const char* profile,
           const char* credential, int32_t method) {
          *static_cast<SpaceAuthentication*>(value) =
              {token, id, profile, credential, method};
        });
    return status == AVEN_WORKSPACE_OK && result.token
               ? std::optional(std::move(result)) : std::nullopt;
  }
  std::optional<SpaceAuthentication> InspectSpaceProtection(
      const RegularWindow* window,
      const std::string& space) const {
    if (!inspect_space_protection_ || space.contains('\0'))
      return std::nullopt;
    SpaceAuthentication result;
    const auto status = inspect_space_protection_(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        &result,
        [](void* value, uint64_t token, const char* id, const char* profile,
           const char* credential, int32_t method) {
          *static_cast<SpaceAuthentication*>(value) = {token, id, profile,
                                                       credential, method};
        });
    return status == AVEN_WORKSPACE_OK && !result.token && !result.space.empty()
               ? std::optional(std::move(result))
               : std::nullopt;
  }
  bool FinishSpaceAuthentication(const RegularWindow* window,
                                uint64_t token, bool authenticated) const {
    return finish_space_authentication_ &&
           finish_space_authentication_(workspace_,
               window ? window->handle.get() : nullptr, token, authenticated) ==
               AVEN_WORKSPACE_OK;
  }
  bool LockSpaces(const std::string& space, uint64_t preserving) const {
    return lock_spaces_ && !space.contains('\0') &&
           lock_spaces_(workspace_, space.c_str(), preserving) == AVEN_WORKSPACE_OK;
  }
#if BUILDFLAG(IS_WIN)
  bool SupportsGlance() const {
    return begin_glance_ && begin_glance_from_glance_ && resolve_glance_ &&
           check_glance_ && request_glance_close_ && finish_glance_close_ &&
           discard_glance_ && visit_glance_shortcuts_ && update_glance_ &&
           prepare_glance_ && commit_glance_;
  }

  bool SupportsPrivateWindow() const {
    return open_private_ && private_identity_ && close_private_ &&
           visit_private_ && open_private_command_ && check_private_ &&
           apply_private_ && close_command_ && set_query_ && visit_ && submit_;
  }

  std::string PrivateWindowProfile(const RegularWindow* source) const {
    if (!private_window_profile_)
      return Space({}, source).profile_id;
    const std::unique_ptr<char, decltype(dispose_)> id(
        private_window_profile_(workspace_,
                                source ? source->handle.get() : nullptr),
        dispose_);
    return id ? id.get() : "";
  }

  std::shared_ptr<PrivateSwiftWorkspace> OpenPrivateWindow(
      std::string_view parent_id,
      const RegularWindow* source = nullptr) {
    if (!SupportsPrivateWindow())
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* error = nullptr;
    PrivateSwiftWorkspace::Handle handle(
        open_private_(workspace_, source ? source->handle.get() : nullptr,
                      &status, &error),
        close_private_);
    const std::unique_ptr<char, decltype(dispose_)> message(error, dispose_);
    if (!handle)
      return {};
    char* generation = nullptr;
    char* parent = nullptr;
    const auto identity = private_identity_(handle.get(), &generation, &parent);
    const std::unique_ptr<char, decltype(dispose_)> owned_generation(generation,
                                                                     dispose_);
    const std::unique_ptr<char, decltype(dispose_)> owned_parent(parent,
                                                                 dispose_);
    if (status != AVEN_WORKSPACE_OK || identity != AVEN_WORKSPACE_OK ||
        !generation ||
        !base::Uuid::ParseCaseInsensitive(generation).is_valid() || !parent ||
        base::Uuid::ParseCaseInsensitive(parent_id) !=
            base::Uuid::ParseCaseInsensitive(parent)) {
      return {};
    }
    std::pair<std::string, std::string> selected;
    visit_private_(handle.get(), &selected,
                   [](void* context, int32_t kind, const char* id, const char*,
                      const char* profile, const char*, const char*,
                      const char*, uint32_t flags) {
                     if (kind == AVEN_WORKSPACE_SPACE && id && profile &&
                         (flags & AVEN_WORKSPACE_SELECTED)) {
                       *static_cast<std::pair<std::string, std::string>*>(
                           context) = {id, profile};
                     }
                   });
    if (!base::Uuid::ParseCaseInsensitive(selected.first).is_valid() ||
        (SupportsNativeSearch() &&
         !base::Uuid::ParseCaseInsensitive(selected.second).is_valid()))
      return {};
    return std::make_shared<PrivateSwiftWorkspace>(PrivateSwiftWorkspace{
        std::move(handle),
        dispose_,
        open_private_command_,
        close_command_,
        set_query_,
        visit_,
        submit_,
        check_private_,
        apply_private_,
        visit_private_,
        private_identity_,
        generation,
        std::move(selected.first),
        {},
        SupportsNativeSearch() ? set_native_search_ : nullptr,
        nullptr,
        std::move(selected.second),
        SupportsRecentTabs() ? open_private_recent_ : nullptr,
        move_selection_,
        clear_provider_,
        provider_name_,
        command_decoration_,
        private_hover_action_,
        private_visit_splits_,
        private_split_,
        private_new_document_,
        profile_settings_core_.enable_new_document,
        private_shortcut_intent_,
        private_application_quit_stamp_,
        private_preview_quit_stamp_,
        private_split_sizing_,
        private_resize_split_,
        command_catalog_,
        command_local_});
  }
#endif

  bool SupportsRegularSplitActions() const {
    return split_regular_ && open_split_command_ && submit_split_command_ &&
           visit_split_shortcuts_ && prepare_split_submission_;
  }
  bool SupportsRegularSplitDrop() const {
    return SupportsRegularSplitActions() && drop_split_regular_;
  }
  bool SupportsRegularSplitSidebarDrop() const {
    return SupportsRegularSplitDrop() && drop_split_tab_regular_;
  }
  bool ApplySplit(RegularSplitIntent& intent,
                  bool commit,
                  const RegularWindow* window,
                  std::u16string* save_error = nullptr) {
    if (!SupportsRegularSplitActions() || intent.space.contains('\0') ||
        intent.selected.contains('\0') || intent.target.contains('\0') ||
        intent.layout.contains('\0'))
      return false;
    if (intent.sizing) {
      const auto& sizing = *intent.sizing;
      const bool saved =
#if BUILDFLAG(IS_WIN)
          split_sizing_ &&
#endif
          resize_split_ &&
          resize_split_(workspace_, window ? window->handle.get() : nullptr,
                        commit ? AVEN_SPLIT_COMMIT : AVEN_SPLIT_VALIDATE,
                        intent.space.c_str(), intent.selected.c_str(),
                        intent.target.c_str(), sizing.primary, sizing.secondary,
                        sizing.tertiary, sizing.axis,
                        &intent.workspace_revision,
                        &intent.rows_revision) == AVEN_WORKSPACE_OK;
      if (!saved && save_error)
        *save_error = u"Could not save the Split View size. Try again.";
      return saved;
    }
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    std::vector<const char*> order;
    for (const auto& id : intent.order) {
      if (id.empty() || id.contains('\0'))
        return false;
      order.push_back(id.c_str());
    }
    if ((!order.empty() && !SupportsRegularSplitDrop()) ||
        (intent.sidebar_drop && !SupportsRegularSplitSidebarDrop()) ||
        intent.drop_anchor.contains('\0'))
      return false;
    const std::unique_ptr<char, decltype(dispose_)> selected(
        intent.sidebar_drop
            ? drop_split_tab_regular_(
                  workspace_, window ? window->handle.get() : nullptr,
                  commit ? AVEN_SPLIT_COMMIT : AVEN_SPLIT_VALIDATE,
                  intent.space.c_str(), intent.selected.c_str(),
                  intent.target.c_str(), *intent.sidebar_drop,
                  intent.drop_anchor.c_str(), &intent.workspace_revision,
                  &intent.rows_revision, &status, &message)
        : order.empty()
            ? split_regular_(workspace_,
                             window ? window->handle.get() : nullptr,
                             commit ? AVEN_SPLIT_COMMIT : AVEN_SPLIT_VALIDATE,
                             intent.operation, intent.space.c_str(),
                             intent.selected.c_str(), intent.target.c_str(),
                             intent.layout.c_str(), &intent.workspace_revision,
                             &intent.rows_revision, &status, &message)
            : drop_split_regular_(
                  workspace_, window ? window->handle.get() : nullptr,
                  commit ? AVEN_SPLIT_COMMIT : AVEN_SPLIT_VALIDATE,
                  intent.space.c_str(), intent.selected.c_str(),
                  intent.target.c_str(), intent.layout.c_str(), order.data(),
                  order.size(), &intent.workspace_revision,
                  &intent.rows_revision, &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return !commit || intent.operation == AVEN_SPLIT_CLOSE_GROUP ||
             (selected && *selected);
    if (save_error)
      *save_error = error ? base::UTF8ToUTF16(error.get())
                          : u"Could not save the Split View. Try again.";
    return false;
  }
  bool CanOpenSplitCommand(const RegularWindow* window) const {
    if (!SupportsRegularSplitActions())
      return false;
    const std::unique_ptr<void, decltype(close_command_)> command(
        open_split_command_(workspace_,
                            window ? window->handle.get() : nullptr),
        close_command_);
    return !!command;
  }
  std::vector<SplitShortcutBinding> SplitBindings() const {
    std::vector<SplitShortcutBinding> result;
    if (SupportsRegularSplitActions())
      visit_split_shortcuts_(
          workspace_, &result,
          [](void* context, int32_t action, const char* key,
             uint64_t modifiers) {
            if (key)
              static_cast<std::vector<SplitShortcutBinding>*>(context)
                  ->push_back({action, base::UTF8ToUTF16(key), modifiers});
          });
    return result;
  }
#if BUILDFLAG(IS_WIN)
  bool SupportsRecentTabs() const {
    return open_recent_ && open_regular_recent_ && open_private_recent_ &&
           close_recent_ && advance_recent_ && choice_recent_ &&
           remove_recent_ && visit_recent_ && visit_recent_shortcuts_;
  }
  std::vector<RecentTabsBinding> RecentBindings(uint64_t held) const {
    std::vector<RecentTabsBinding> result;
    if (SupportsRecentTabs())
      visit_recent_shortcuts_(
          workspace_, held, &result,
          [](void* context, int32_t action, const char* key, uint64_t modifiers,
             uint64_t held) {
            static_cast<std::vector<RecentTabsBinding>*>(context)->push_back(
                {action, base::UTF8ToUTF16(key), modifiers, held});
          });
    return result;
  }
#endif

  std::optional<int32_t> HoverModifier() const {
    if (!hover_modifier_ || !set_hover_modifier_ || !hover_profile_ ||
        !begin_hover_quick_view_)
      return std::nullopt;
    const auto value = hover_modifier_(workspace_);
    return value >= 0 && value <= 4 ? std::optional(value) : std::nullopt;
  }
  std::u16string SetHoverModifier(int32_t value) {
    if (!HoverModifier())
      return u"Link previews are unavailable.";
    char* error = nullptr;
    const auto status = set_hover_modifier_(workspace_, value, &error);
    const std::unique_ptr<char, decltype(dispose_)> owned_error(error,
                                                                dispose_);
    const auto message = error ? base::UTF8ToUTF16(error) : std::u16string();
    return status == AVEN_WORKSPACE_OK ? std::u16string()
           : message.empty()           ? u"Could not save link previews."
                                       : message;
  }
  std::string HoverProfile(const QuickViewSource& source,
                           const GURL& url,
                           const std::string& preview_profile,
                           bool can_reopen,
                           const RegularWindow* window) const {
    if (!HoverModifier())
      return {};
    const std::unique_ptr<char, decltype(dispose_)> profile(
        hover_profile_(
            workspace_, window ? window->handle.get() : nullptr,
            source.tab_id.c_str(), source.profile_id.c_str(),
            url.spec().c_str(),
            preview_profile.empty() ? nullptr : preview_profile.c_str(),
            can_reopen),
        dispose_);
    return profile ? profile.get() : "";
  }
  std::string BeginHoverQuickView(const QuickViewSource& source,
                                  const GURL& url,
                                  const std::string& instance,
                                  const RegularWindow* window) const {
    if (!HoverModifier())
      return {};
    const std::unique_ptr<char, decltype(dispose_)> id(
        begin_hover_quick_view_(
            workspace_, window ? window->handle.get() : nullptr,
            source.tab_id.c_str(), source.profile_id.c_str(),
            source.preview_profile_id.c_str(), url.spec().c_str(),
            instance.c_str()),
        dispose_);
    return id ? id.get() : "";
  }
  bool SupportsQuickView() const {
    return resolve_quick_view_ && begin_quick_view_ &&
           request_quick_view_close_ && finish_quick_view_close_ &&
           discard_quick_view_ && promote_quick_view_;
  }
  int32_t ResolveQuickView(const QuickViewSource& source,
                           const GURL& url,
                           uint32_t flags,
                           const RegularWindow* window) const {
    return SupportsQuickView()
               ? resolve_quick_view_(workspace_,
                                     window ? window->handle.get() : nullptr,
                                     url.spec().c_str(), source.tab_id.c_str(),
                                     source.profile_id.c_str(), flags)
               : AVEN_LINK_PRESENTATION_NONE;
  }
  std::string BeginQuickView(const QuickViewSource& source,
                             const GURL& url,
                             uint32_t flags,
                             const std::string& instance,
                             const RegularWindow* window) const {
    const std::unique_ptr<char, decltype(dispose_)> id(
        begin_quick_view_(workspace_, window ? window->handle.get() : nullptr,
                          url.spec().c_str(), source.tab_id.c_str(),
                          source.profile_id.c_str(), flags, instance.c_str()),
        dispose_);
    return id ? id.get() : "";
  }
  std::string RequestQuickViewClose(const std::string& id,
                                    const std::string& instance,
                                    const RegularWindow* window) const {
    const std::unique_ptr<char, decltype(dispose_)> token(
        request_quick_view_close_(workspace_,
                                  window ? window->handle.get() : nullptr,
                                  id.c_str(), instance.c_str()),
        dispose_);
    return token ? token.get() : "";
  }
  bool FinishQuickViewClose(const std::string& id,
                            const std::string& instance,
                            const std::string& token,
                            bool closed,
                            const RegularWindow* window) const {
    return finish_quick_view_close_(
               workspace_, window ? window->handle.get() : nullptr, id.c_str(),
               instance.c_str(), token.c_str(), closed) != 0;
  }
  bool DiscardQuickView(const std::string& id,
                        const std::string& instance,
                        const RegularWindow* window) const {
    return discard_quick_view_(workspace_,
                               window ? window->handle.get() : nullptr,
                               id.c_str(), instance.c_str()) != 0;
  }
  std::pair<std::string, std::u16string> PromoteQuickView(
      const std::string& id,
      const std::string& instance,
      const std::string& profile,
      const GURL& url,
      const std::u16string& title,
      const RegularWindow* window) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        promote_quick_view_(
            workspace_, window ? window->handle.get() : nullptr, id.c_str(),
            instance.c_str(), profile.c_str(), url.spec().c_str(),
            base::UTF16ToUTF8(title).c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && tab && id == tab.get())
      return {tab.get(), {}};
    return {{},
            error ? base::UTF8ToUTF16(error.get())
                  : u"Could not save this preview as a tab."};
  }

  std::unique_ptr<RegularWindow> OpenRegularWindow(
      const RegularWindow* source = nullptr) const {
    if (!SupportsRegularWindow())
      return nullptr;
    RegularWindow::Handle handle(
        open_regular_(workspace_, source ? source->handle.get() : nullptr),
        close_regular_);
    return handle ? std::make_unique<RegularWindow>(std::move(handle))
                  : nullptr;
  }

  bool SupportsRegularLayout() const {
    return visit_saved_regular_ && restore_regular_ && save_regular_layout_ &&
           regular_page_host_ && regular_sidebar_action_ &&
           regular_pinned_return_;
  }

  std::optional<SavedRegularWindowLayout> ReadRegularLayout() const {
    if (!SupportsRegularLayout())
      return std::nullopt;
    SavedRegularWindowLayout layout;
    const auto status = visit_saved_regular_(
        workspace_, &layout,
        [](void* context, const char* id, const double* frame, int32_t flags) {
          auto& layout = *static_cast<SavedRegularWindowLayout*>(context);
          std::optional<PrimaryWindowPlacement> placement;
          if (frame) {
            // Swift borrows exactly four placement doubles for this call.
            const auto values =
                UNSAFE_BUFFERS(base::span<const double, 4>(frame, 4u));
            placement = PrimaryWindowPlacement{values[0], values[1], values[2],
                                               values[3]};
          }
          if (flags & AVEN_REGULAR_LAYOUT_PRIMARY) {
            layout.primary_frame = placement;
            layout.primary_hidden = (flags & AVEN_REGULAR_LAYOUT_HIDDEN) != 0;
          } else if (id) {
            layout.windows.push_back({id, placement});
          }
        });
    return status == AVEN_WORKSPACE_OK ? std::optional(std::move(layout))
                                       : std::nullopt;
  }

  std::unique_ptr<RegularWindow> RestoreRegularWindow(
      const std::string& id) const {
    if (!SupportsRegularLayout())
      return nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    RegularWindow::Handle handle(
        restore_regular_(workspace_, id.c_str(), &status, &message),
        close_regular_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (!handle || status != AVEN_WORKSPACE_OK) {
      LOG(WARNING) << "Could not restore a regular window: "
                   << (error ? error.get() : "invalid saved window");
      return nullptr;
    }
    return std::make_unique<RegularWindow>(std::move(handle));
  }

  bool SaveRegularLayout(
      const std::vector<const RegularWindow*>& children,
      const std::vector<std::optional<PrimaryWindowPlacement>>& frames,
      const std::optional<PrimaryWindowPlacement>& primary,
      bool hidden) const {
    if (!SupportsRegularLayout() || children.size() != frames.size() ||
        children.size() >
            static_cast<size_t>(std::numeric_limits<int32_t>::max()))
      return false;
    std::vector<AvenCoreRegularWindowHandle> handles;
    std::vector<int32_t> present;
    std::vector<double> coordinates;
    for (size_t i = 0; i < children.size(); ++i) {
      if (!children[i])
        return false;
      handles.push_back(children[i]->handle.get());
      present.push_back(frames[i] ? 1 : 0);
      const auto frame = frames[i].value_or(PrimaryWindowPlacement{});
      coordinates.insert(coordinates.end(),
                         {frame.x, frame.y, frame.width, frame.height});
    }
    const std::array<double, 4> primary_frame{
        primary ? primary->x : 0, primary ? primary->y : 0,
        primary ? primary->width : 0, primary ? primary->height : 0};
    char* message = nullptr;
    const auto status = save_regular_layout_(
        workspace_, handles.data(), present.data(), coordinates.data(),
        static_cast<int32_t>(handles.size()),
        primary ? primary_frame.data() : nullptr, hidden ? 1 : 0, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status != AVEN_WORKSPACE_OK && status != AVEN_WORKSPACE_UNSUPPORTED) {
      LOG(WARNING) << "Could not save regular window layout: "
                   << (error ? error.get() : "invalid live window layout");
    }
    return status == AVEN_WORKSPACE_OK || status == AVEN_WORKSPACE_UNSUPPORTED;
  }

  std::optional<int32_t> RegularPageHost(
      const std::string& tab,
      const std::vector<const RegularWindow*>& children,
      const std::vector<int32_t>& visible,
      int32_t focused) const {
    if (!SupportsRegularLayout() || visible.size() != children.size() + 1 ||
        children.size() >
            static_cast<size_t>(std::numeric_limits<int32_t>::max()))
      return std::nullopt;
    std::vector<AvenCoreRegularWindowHandle> handles;
    for (const auto* child : children) {
      if (!child)
        return std::nullopt;
      handles.push_back(child->handle.get());
    }
    int32_t host = -1;
    return regular_page_host_(workspace_, tab.c_str(), handles.data(),
                              static_cast<int32_t>(handles.size()),
                              visible.data(), focused,
                              &host) == AVEN_WORKSPACE_OK
               ? std::optional(host)
               : std::nullopt;
  }

  std::vector<PinnedCreateProfile> CreateProfiles(
      std::string_view current_profile) const {
    struct Query {
      std::string_view current;
      std::vector<PinnedCreateProfile> profiles;
    } query{current_profile, {}};
    visit_workspace_(
        workspace_, &query,
        [](void* context, int32_t kind, const char* id, const char*,
           const char*, const char* title, const char*, const char*, uint32_t) {
          if (kind != AVEN_WORKSPACE_PROFILE || !id || !title ||
              !base::Uuid::ParseCaseInsensitive(id).is_valid()) {
            return;
          }
          auto& result = *static_cast<Query*>(context);
          result.profiles.push_back(
              {id, base::UTF8ToUTF16(title), result.current == id});
        });
    return std::move(query.profiles);
  }
  bool ProfileAccessible(const std::string& id) const {
    if (id.empty() || id.contains('\0'))
      return false;
    if (profile_accessible_)
      return profile_accessible_(workspace_, id.c_str()) == 1;
    const auto profiles = CreateProfiles({});
    return std::ranges::any_of(profiles, [&](const auto& profile) {
      return profile.id == id;
    });  // Legacy open refuses protected Workspaces.
  }
#if BUILDFLAG(IS_WIN)
  struct CaptureSnapshot {
    struct Live {
      base::WeakPtr<content::WebContents> page;
      std::string document;
      std::string url;
      int32_t bits;
      bool emitted = false;
    };
    bool valid = true;
    std::set<uint64_t> tickets;
    std::map<std::string, Live, std::less<>> live;
    std::vector<DeviceCapture> rows;
  };

  MediaDismissal PlaybackDismissal() const { return media_dismissal_; }
  bool SupportsDeviceCaptures() const { return visit_captures_ != nullptr; }
  bool ProjectDeviceCaptures(const RegularWindow* window,
                             CaptureSnapshot& snapshot) const {
    return visit_captures_ &&
           visit_captures_(
               workspace_, window ? window->handle.get() : nullptr, &snapshot,
               [](void* context, const char* tab, const char** document,
                  const char** url) -> int32_t {
                 const auto& live =
                     static_cast<CaptureSnapshot*>(context)->live;
                 const auto found = live.find(tab);
                 if (found == live.end())
                   return 0;
                 *document = found->second.document.c_str();
                 *url = found->second.url.c_str();
                 return found->second.bits;
               },
               [](void* context, const char* tab, uint64_t ticket,
                  const char* title, const char* host, const char* devices,
                  int32_t bits) {
                 auto& data = *static_cast<CaptureSnapshot*>(context);
                 const auto found = data.live.find(tab);
                 if (found == data.live.end() || found->second.bits != bits ||
                     found->second.emitted || !ticket ||
                     !data.tickets.insert(ticket).second) {
                   data.valid = false;
                   return;
                 }
                 found->second.emitted = true;
                 data.rows.push_back({ticket, found->second.page,
                                      base::UTF8ToUTF16(title),
                                      base::UTF8ToUTF16(host),
                                      base::UTF8ToUTF16(devices), bits});
               }) == AVEN_WORKSPACE_OK &&
           snapshot.valid && snapshot.rows.size() == snapshot.live.size();
  }
#endif
  bool SupportsArchive(const RegularWindow* window) const {
    return visit_archive_ && prepare_archive_ &&
           (window ? !!restore_archive_window_ : !!restore_archive_);
  }
  std::optional<std::vector<PinnedArchiveRow>> ArchiveRows(
      const std::string& query) const {
    std::vector<PinnedArchiveRow> rows;
    const auto status = visit_archive_(
        workspace_, query.c_str(), nullptr, &rows,
        [](void* context, const char* id, const char* title, const char* host,
           const char* profile, double closed, int32_t enabled) {
          static_cast<std::vector<PinnedArchiveRow>*>(context)->push_back(
              {id, profile, base::UTF8ToUTF16(title), base::UTF8ToUTF16(host),
               closed, enabled == 1});
        });
    return status == AVEN_WORKSPACE_OK ? std::optional(std::move(rows))
                                       : std::nullopt;
  }
  std::pair<GURL, std::string> PrepareArchive(const std::string& id) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* profile = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> address(
        prepare_archive_(workspace_, id.c_str(), &profile, &status), dispose_);
    const std::unique_ptr<char, decltype(dispose_)> required(profile, dispose_);
    const GURL url(address ? address.get() : "");
    return status == AVEN_WORKSPACE_OK && required && IsPageURL(url)
               ? std::pair(url, std::string(required.get()))
               : std::pair(GURL(), std::string());
  }
  std::pair<std::string, std::u16string> RestoreArchive(
      const std::string& id,
      const std::string& profile,
      const RegularWindow* window) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        window ? restore_archive_window_(workspace_, window->handle.get(),
                                         id.c_str(), profile.c_str(), &status,
                                         &message)
               : restore_archive_(workspace_, id.c_str(), profile.c_str(),
                                  &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && tab && *tab
               ? std::pair(std::string(tab.get()), std::u16string())
               : std::pair(
                     std::string(),
                     error
                         ? base::UTF8ToUTF16(error.get())
                         : u"Could not restore this archived tab. Try again.");
  }

  bool SupportsSelectedClosePolicy() const {
    return selected_close_action_ && has_open_tabs_;
  }

  bool MatchesOpener(const RegularWindow* window,
                     const std::string& tab,
                     const std::string& opener) const {
    return matches_opener_ &&
           matches_opener_(workspace_, window ? window->handle.get() : nullptr,
                           tab.c_str(), opener.c_str()) == 1;
  }

  int32_t SelectedCloseAction(const RegularWindow* window,
                              const std::string& tab,
                              bool command_bar,
                              bool library) const {
    return selected_close_action_(
        workspace_, window ? window->handle.get() : nullptr,
        tab.empty() ? nullptr : tab.c_str(), command_bar, library);
  }

  std::optional<bool> HasOpenTabs(const RegularWindow* window,
                                  const std::string& excluding,
                                  void* context,
                                  AvenCoreTabLoaded loaded) const {
    const auto result =
        has_open_tabs_(workspace_, window ? window->handle.get() : nullptr,
                       excluding.c_str(), context, loaded);
    return result == 0 || result == 1 ? std::optional(result == 1)
                                      : std::nullopt;
  }

  bool SupportsTabClose() const {
    return begin_tab_close_ && finish_tab_close_;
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

  std::pair<std::string, std::u16string> BeginTabClose(
      const RegularWindow* window,
      const std::string& tab,
      const std::string& page) const {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> token(
        begin_tab_close_(workspace_, window ? window->handle.get() : nullptr,
                         tab.c_str(), page.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && token && *token)
      return {token.get(), {}};
    return {
        {},
        error ? base::UTF8ToUTF16(error.get()) : u"Could not close the tab."};
  }

  std::u16string FinishTabClose(const RegularWindow* window,
                                const std::string& tab,
                                const std::string& page,
                                const std::string& token,
                                bool approved) const {
    char* message = nullptr;
    const int32_t status = finish_tab_close_(
        workspace_, window ? window->handle.get() : nullptr, tab.c_str(),
        page.c_str(), token.c_str(), approved, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get()) : u"Could not close the tab.";
  }

  bool CanNavigate(const GURL& url,
                   const std::string& profile_id,
                   const std::string& tab_id,
                   const RegularWindow* window) const {
    if (profile_id.empty())
      return false;
#if BUILDFLAG(IS_WIN)
    bool settings_page =
        SupportsNativeSearch() && url == GURL(kProfileSearchSettingsURL);
    const auto settings = GetProfileSettingsCore();
    if (!settings_page && url.SchemeIs("chrome") &&
        settings.pages_complete()) {
      // Only the fixed Chromium destinations can be restored here. The
      // document action between addresses and settings is a regular web URL.
      for (const auto page :
           {AVEN_PROFILE_PAGE_PRIVACY, AVEN_PROFILE_PAGE_COOKIES,
            AVEN_PROFILE_PAGE_PASSWORDS, AVEN_PROFILE_PAGE_PAYMENTS,
            AVEN_PROFILE_PAGE_NOTIFICATIONS, AVEN_PROFILE_PAGE_CLEAR_DATA,
            AVEN_PROFILE_PAGE_ADDRESSES, AVEN_PROFILE_PAGE_SETTINGS,
            AVEN_PROFILE_PAGE_EXTENSIONS}) {
        const std::unique_ptr<char, decltype(settings.dispose)> address(
            settings.page_url(settings.workspace, profile_id.c_str(), page),
            settings.dispose);
        if (address && url == GURL(address.get())) {
          settings_page = true;
          break;
        }
      }
    }
    // The same exact saved-tab/profile check below applies to command
    // destinations. A typed chrome URL cannot create a tab through this path.
    if (!settings_page && url.SchemeIs("chrome") && settings.pages_complete() &&
        command_settings_allowed_ &&
        command_settings_allowed_(url.spec().c_str()))
      settings_page = true;
    const bool picked_file = IsPickedFileURL(url);
    if ((settings_page || picked_file) && !tab_id.empty()) {
      struct Request {
        std::string_view tab;
        std::string_view profile;
        std::string_view address;
        bool picked_file;
        bool found = false;
      } request{tab_id, profile_id, url.spec(), picked_file};
      Visit(window, &request,
            [](void* context, int32_t kind, const char* id, const char*,
               const char* profile, const char*, const char* address,
               const char*, uint32_t flags) {
              auto& row = *static_cast<Request*>(context);
              if (kind == AVEN_WORKSPACE_TAB && id == row.tab &&
                  profile == row.profile &&
                  std::string_view(address) == row.address &&
                  (!row.picked_file ||
                   (flags & AVEN_WORKSPACE_PICKED_LOCAL_FILE)) &&
                  !(flags & AVEN_WORKSPACE_PINNED)) {
                row.found = true;
              }
            });
      return request.found;
    }
#endif
    if (!IsPageURL(url))
      return false;
    const auto status =
        window
            ? check_regular_profile_(window->handle.get(), url.spec().c_str(),
                                     profile_id.c_str(), tab_id.c_str())
            : check_profile_(workspace_, url.spec().c_str(), profile_id.c_str(),
                             tab_id.c_str());
    return status == AVEN_NAVIGATION_PROFILE_ALLOWED;
  }

#if BUILDFLAG(IS_WIN)
  bool SupportsRestoredPageProfile() const { return restore_page_profile_; }
  std::string RestoredPageProfile(const std::string& tab,
                                  const std::string& space,
                                  const std::string& profile,
                                  const std::string& raw_url,
                                  const RegularWindow* window,
                                  const char* ready = nullptr) const {
    if (!restore_page_profile_)
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> result(
        restore_page_profile_(workspace_,
                              window ? window->handle.get() : nullptr,
                              tab.c_str(), space.c_str(), profile.c_str(),
                              raw_url.c_str(), ready, &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && result ? result.get() : std::string();
  }
#endif

  bool SupportsProfileReplacement() const {
    return prepare_replacement_ && commit_replacement_ &&
           acknowledge_replacement_;
  }

  bool SupportsUnloadedPinClose(const RegularWindow* window = nullptr) const {
    return window ? !!close_unloaded_child_tab_ : !!close_unloaded_pin_;
  }

  bool SupportsPinnedReturn(const RegularWindow* window = nullptr) const {
    return window ? !!regular_pinned_return_ : !!pinned_return_url_;
  }

  GURL PinnedReturnURL(const std::string& space,
                       const std::string& tab,
                       const RegularWindow* window = nullptr,
                       std::string* saved_address = nullptr) const {
    if (saved_address)
      saved_address->clear();
    if (!SupportsPinnedReturn(window))
      return {};
    const std::unique_ptr<char, decltype(dispose_)> address(
        window ? regular_pinned_return_(workspace_, window->handle.get(),
                                        space.c_str(), tab.c_str())
               : pinned_return_url_(workspace_, space.c_str(), tab.c_str()),
        dispose_);
    if (address && saved_address)
      *saved_address = address.get();
    return address ? GURL(address.get()) : GURL();
  }

#if BUILDFLAG(IS_WIN)
  bool SupportsTabClear() const { return can_clear_tab_ && SupportsTabClose(); }

  std::optional<bool> CanClearTab(const std::string& space,
                                  const std::string& id,
                                  const std::string& profile,
                                  uint32_t media,
                                  const RegularWindow* window, bool manager = false) const {
    const auto query = manager ? can_clear_manager_tab_ : can_clear_tab_;
    if (!query || !SupportsTabClear() || space.contains('\0') || id.contains('\0') ||
        profile.contains('\0'))
      return std::nullopt;
    int32_t eligible = 0;
    char* message = nullptr;
    const auto status = query(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        id.c_str(), profile.c_str(), media, &eligible, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK ? std::optional(eligible == 1)
                                       : std::nullopt;
  }

  bool SupportsUnloadedPinReturn(const RegularWindow* window) const {
    return return_unloaded_pin_ && SupportsPinnedReturn(window);
  }

  bool ReturnUnloadedPin(const SidebarMetadataTarget& source,
                         const std::string& destination,
                         const RegularWindow* window,
                         std::u16string& failure) const {
    if (!SupportsUnloadedPinReturn(window) || source.space.contains('\0') ||
        source.id.contains('\0') || source.raw_url.contains('\0') ||
        source.profile.contains('\0') || destination.contains('\0')) {
      return false;
    }
    char* message = nullptr;
    const auto status = return_unloaded_pin_(
        workspace_, window ? window->handle.get() : nullptr,
        source.space.c_str(), source.id.c_str(), source.raw_url.c_str(),
        destination.c_str(), source.profile.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return true;
    failure = error ? base::UTF8ToUTF16(error.get())
                    : u"Could not return to the saved page. Try again.";
    return false;
  }
#endif

  bool CloseUnloadedPin(const std::string& id,
                        const RegularWindow* window = nullptr,
                        std::u16string* failure = nullptr) {
    if (!SupportsUnloadedPinClose(window))
      return false;
    char* message = nullptr;
    const auto status =
        window ? close_unloaded_child_tab_(window->handle.get(), id.c_str(), 1,
                                           &message)
               : close_unloaded_pin_(workspace_, id.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return true;
    if (failure)
      *failure = error ? base::UTF8ToUTF16(error.get())
                       : u"Could not save the workspace.";
    else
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
                              const std::u16string& title,
                              const RegularWindow* window) const {
    char* message = nullptr;
    const auto status = acknowledge_replacement_(
        workspace_, window ? window->handle.get() : nullptr, tab.c_str(),
        space.c_str(), profile.c_str(), pending.spec().c_str(),
        committed.spec().c_str(), base::UTF16ToUTF8(title).c_str(), &message);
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
                  !!(flags & AVEN_WORKSPACE_PINNED),
                  url,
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
                   !!(flags & AVEN_WORKSPACE_SELECTED),
                   !!(flags & AVEN_WORKSPACE_COLLAPSED)});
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
          [](void* context, int32_t kind, const char* id, const char* container,
             const char* profile_id, const char* title, const char*,
             const char* icon, uint32_t flags) {
            auto& sidebar = *static_cast<SidebarDisplay*>(context);
            if (kind == AVEN_WORKSPACE_SPACE &&
                (flags & AVEN_WORKSPACE_SELECTED)) {
              sidebar.space_id = id;
              sidebar.space_title = base::UTF8ToUTF16(title);
              sidebar.pins_collapsed = flags & AVEN_WORKSPACE_COLLAPSED;
              return;
            }
            if (kind == AVEN_WORKSPACE_TAB &&
                (flags & AVEN_WORKSPACE_SELECTED) &&
                container == sidebar.space_id) {
              sidebar.selected_tab_id = id;
              return;
            }
            if (kind == AVEN_WORKSPACE_ESSENTIAL) {
              sidebar.essentials.push_back(
                  {id, {}, base::UTF8ToUTF16(title), base::UTF8ToUTF16(icon)});
              sidebar.essentials.back().profile_id = profile_id;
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
            auto& row = sidebar.entries.back();
            if (row.IsTab() && profile_id)
              row.profile_id = profile_id;
          });
    return sidebar;
  }

  bool SupportsOrdinaryTabReorder() const { return reorder_ordinary_tab_; }

  bool SupportsBackgroundLinks() const {
    return open_background_link_ && acknowledge_replacement_;
  }

  std::pair<std::string, std::u16string> OpenBackgroundLink(
      const std::string& space,
      const std::string& opener,
      const std::string& profile,
      const GURL& address,
      const RegularWindow* window) const {
    if (!SupportsBackgroundLinks())
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        open_background_link_(workspace_,
                              window ? window->handle.get() : nullptr,
                              space.c_str(), opener.c_str(), profile.c_str(),
                              address.spec().c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && tab)
      return {tab.get(), {}};
    return {{},
            error ? base::UTF8ToUTF16(error.get())
                  : u"Could not save the background tab. Try again."};
  }

  bool SupportsRendererTabs() const {
    return adopt_renderer_tab_ && replace_renderer_tab_ &&
           SupportsBackgroundLinks() && check_profile_ &&
           check_regular_profile_ && regular_page_host_;
  }

  bool IsRendererBlankTab(const WorkspaceSpace& space,
                          const WorkspaceSpace::Tab& tab) const {
    return SupportsRendererTabs() && !space.space_id.empty() &&
           !tab.id.empty() && tab.raw_url == "about:blank" &&
           tab.url == GURL("about:blank") && !tab.pending_web_navigation &&
           ProfileIDs().contains(tab.profile_id);
  }

  bool RendererProfileMismatch(const GURL& destination,
                               const std::string& profile,
                               const std::string& tab,
                               const RegularWindow* window) const {
    if (!SupportsRendererTabs() || !IsPageURL(destination))
      return false;
    const auto result =
        window ? check_regular_profile_(window->handle.get(),
                                        destination.spec().c_str(),
                                        profile.c_str(), tab.c_str())
               : check_profile_(workspace_, destination.spec().c_str(),
                                profile.c_str(), tab.c_str());
    return result == AVEN_NAVIGATION_PROFILE_MISMATCH;
  }

  std::pair<std::string, std::u16string> AdoptRendererTab(
      const std::string& space,
      const std::string& opener,
      const std::string& profile,
      const std::string& page,
      const GURL& address,
      const std::u16string& title,
      bool foreground,
      const RegularWindow* window) const {
    if (!SupportsRendererTabs())
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        adopt_renderer_tab_(workspace_, window ? window->handle.get() : nullptr,
                            space.c_str(), opener.c_str(), profile.c_str(),
                            page.c_str(), address.spec().c_str(),
                            base::UTF16ToUTF8(title).c_str(), foreground,
                            &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && tab)
      return {tab.get(), {}};
    return {{},
            error ? base::UTF8ToUTF16(error.get())
                  : u"Could not save the new tab. Try again."};
  }

  std::optional<SpacesManagerSnapshot> ManagerWebsiteChoice(
      const std::string& space,
      const WorkspaceSpace::Tab& source,
      const std::string& target,
      const RegularWindow* window) const {
    auto snapshot = ReadSpacesManager(window);
    if (!snapshot || target.empty())
      return std::nullopt;
    const auto column = std::ranges::find(snapshot->columns, space,
                                          &SpacesManagerSnapshot::Column::id);
    if (column == snapshot->columns.end())
      return std::nullopt;
    const auto row = std::ranges::find(column->rows, source.id,
                                       &SpacesManagerSnapshot::Row::id);
    if (row == column->rows.end() ||
        !(row->flags & AVEN_WORKSPACE_SET_WEBSITE_PROFILE) ||
        row->profile != source.profile_id || row->website_profile != target ||
        row->url != base::UTF8ToUTF16(source.raw_url))
      return std::nullopt;
    return snapshot;
  }

  std::pair<std::string, std::u16string> ReplaceRendererTab(
      const std::string& space,
      const WorkspaceSpace::Tab& source,
      const GURL& destination,
      const RegularWindow* window,
      const std::string& expected_profile) {
    if (!SupportsRendererTabs())
      return {};
    if (!expected_profile.empty()) {
      const auto choice =
          ManagerWebsiteChoice(space, source, expected_profile, window);
      if (!choice || destination != source.url)
        return {{}, u"The website rule changed. Try again."};
      // The Core transaction checks both this snapshot and the exact binding.
      return ApplySpacesManager(*choice, window, 21, space, source.id,
                                expected_profile, {});
    }
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        replace_renderer_tab_(workspace_,
                              window ? window->handle.get() : nullptr,
                              source.id.c_str(), space.c_str(),
                              source.profile_id.c_str(), source.raw_url.c_str(),
                              destination.spec().c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && tab)
      return {tab.get(), {}};
    return {{},
            error ? base::UTF8ToUTF16(error.get())
                  : u"Could not save the website profile change."};
  }

  bool SupportsWindowTabTransfer() const { return transfer_window_tab_; }

  bool TransferWindowTab(const RegularWindow* source,
                         const RegularWindow* target,
                         const std::string& tab,
                         const std::string& before,
                         bool commit) const {
    return transfer_window_tab_ &&
           transfer_window_tab_(
               workspace_, source ? source->handle.get() : nullptr,
               target ? target->handle.get() : nullptr, tab.c_str(),
               before.c_str(), commit ? 1 : 0) == AVEN_WORKSPACE_OK;
  }

  bool SupportsTabPlacement() const { return place_tab_ && placement_folders_; }

  std::optional<std::vector<std::pair<std::string, std::u16string>>>
  PlacementFolders(const std::string& space,
                   const RegularWindow* window) const {
    if (!SupportsTabPlacement())
      return std::nullopt;
    struct Projection {
      std::string space;
      std::vector<std::pair<std::string, std::u16string>> folders;
      bool valid = true;
    } projection{space};
    const auto status = placement_folders_(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        &projection,
        [](void* context, int32_t kind, const char* id, const char* container,
           const char*, const char* title, const char*, const char*, uint32_t) {
          auto& value = *static_cast<Projection*>(context);
          if (kind != AVEN_WORKSPACE_FOLDER || !id || !*id || !container ||
              container != value.space || !title ||
              std::ranges::any_of(value.folders, [&](const auto& row) {
                return row.first == id;
              })) {
            value.valid = false;
            return;
          }
          value.folders.emplace_back(id, base::UTF8ToUTF16(title));
        });
    return status == AVEN_WORKSPACE_OK && projection.valid
               ? std::optional(std::move(projection.folders))
               : std::nullopt;
  }

  bool PlaceTab(const std::string& space,
                const std::string& tab,
                const std::string& profile,
                SidebarTabPlacement placement,
                const std::string& folder,
                const RegularWindow* window,
                bool commit,
                std::u16string* failure = nullptr) const {
    if (!place_tab_)
      return false;
    AvenCoreWorkspaceAction action;
    switch (placement) {
      case SidebarTabPlacement::kPins:
        action = AVEN_WORKSPACE_PIN_TAB;
        break;
      case SidebarTabPlacement::kEssentials:
        action = AVEN_WORKSPACE_MAKE_ESSENTIAL;
        break;
      case SidebarTabPlacement::kFolder:
        action = AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER;
        break;
      case SidebarTabPlacement::kTabs:
        action = AVEN_WORKSPACE_UNPIN_TAB;
        break;
      default:
        return false;
    }
    char* message = nullptr;
    const auto status = place_tab_(
        workspace_, window ? window->handle.get() : nullptr,
        commit ? AVEN_TAB_PLACEMENT_COMMIT : AVEN_TAB_PLACEMENT_VALIDATE,
        space.c_str(), tab.c_str(), profile.c_str(), action, folder.c_str(),
        failure ? &message : nullptr);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (failure && status != AVEN_WORKSPACE_OK) {
      *failure = error ? base::UTF8ToUTF16(error.get())
                       : u"Could not move the tab. Try again.";
    }
    return status == AVEN_WORKSPACE_OK;
  }
  bool SupportsDuplicateTab() const { return duplicate_tab_; }

  std::pair<std::string, std::string> DuplicateTab(
      const std::string& space,
      const std::string& id,
      AvenCoreDuplicateTabOperation operation,
      const std::string& address,
      const std::string& profile,
      const RegularWindow* window,
      std::u16string* error = nullptr) const {
    if (!duplicate_tab_)
      return {};
    char* resolved_profile = nullptr;
    char* message = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    const std::unique_ptr<char, decltype(dispose_)> value(
        duplicate_tab_(
            workspace_, window ? window->handle.get() : nullptr, space.c_str(),
            id.c_str(), operation,
            operation == AVEN_DUPLICATE_TAB_COMMIT ? address.c_str() : nullptr,
            operation == AVEN_DUPLICATE_TAB_COMMIT ? profile.c_str() : nullptr,
            &resolved_profile, &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> prepared(resolved_profile,
                                                             dispose_);
    const std::unique_ptr<char, decltype(dispose_)> failure(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && value && prepared)
      return {value.get(), prepared.get()};
    if (error)
      *error = failure ? base::UTF8ToUTF16(failure.get())
                       : u"Could not duplicate the tab. Try again.";
    return {};
  }

  bool PlaceTabBeside(const std::string& space,
                      const std::string& tab,
                      const std::string& anchor,
                      bool after,
                      bool folder_header,
                      const RegularWindow* window,
                      bool commit,
                      std::u16string* failure) const {
    if (!regular_sidebar_action_)
      return false;
    const auto operation = folder_header
                               ? AVEN_REGULAR_SIDEBAR_PLACE_FOLDER_FIRST
                           : after ? AVEN_REGULAR_SIDEBAR_PLACE_AFTER
                                   : AVEN_REGULAR_SIDEBAR_PLACE_BEFORE;
    char* message = nullptr;
    const auto status = regular_sidebar_action_(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        commit ? operation : operation + 256, tab.c_str(), anchor.c_str(),
        failure ? &message : nullptr);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (failure && status != AVEN_WORKSPACE_OK)
      *failure = error ? base::UTF8ToUTF16(error.get())
                       : u"Could not move the tab. Try again.";
    return status == AVEN_WORKSPACE_OK;
  }

  std::u16string ReorderOrdinaryTab(const std::string& space_id,
                                    const std::string& tab_id,
                                    const std::string& anchor_id,
                                    bool after,
                                    const RegularWindow* window = nullptr) {
    char* message = nullptr;
    const auto status =
        window && regular_sidebar_action_
            ? regular_sidebar_action_(
                  workspace_, window->handle.get(), space_id.c_str(),
                  after ? AVEN_REGULAR_SIDEBAR_REORDER_AFTER
                        : AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
                  tab_id.c_str(), anchor_id.c_str(), &message)
        : !window ? reorder_ordinary_tab_(workspace_, space_id.c_str(),
                                          tab_id.c_str(), anchor_id.c_str(),
                                          after, &message)
                  : AVEN_WORKSPACE_UNSUPPORTED;
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get())
                 : u"Could not reorder the tab.";
  }

  std::u16string ToggleRegularDisclosure(const std::string& space,
                                         const std::string& folder,
                                         const RegularWindow* window) {
    if (!regular_sidebar_action_)
      return u"Sidebar changes are unavailable.";
    char* message = nullptr;
    const auto status = regular_sidebar_action_(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        folder.empty() ? AVEN_REGULAR_SIDEBAR_TOGGLE_PINS
                       : AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
        folder.c_str(), nullptr, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK ? std::u16string()
           : error                     ? base::UTF8ToUTF16(error.get())
                                       : u"Could not save the sidebar change.";
  }

  std::pair<std::string, bool> ResolveSpaceShortcut(
      int kind,
      int ordinal,
      const RegularWindow* window) const {
    if (window ? !resolve_window_shortcut_ : !resolve_shortcut_)
      return {};
    int32_t target = AVEN_SHORTCUT_TARGET_NONE;
    int32_t focus = 0;
    const std::unique_ptr<char, decltype(dispose_)> result(
        window ? resolve_window_shortcut_(workspace_, window->handle.get(),
                                          kind, ordinal, false, &target, &focus)
               : resolve_shortcut_(workspace_, kind, ordinal, false, &target,
                                   &focus),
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

#if BUILDFLAG(IS_WIN)
  bool SupportsTrafficControl() const {
    return traffic_open_ && traffic_close_ && traffic_visit_ && traffic_edit_ &&
           traffic_save_ && external_destination_ && external_page_ &&
           begin_external_glance_;
  }

  TrafficControlCallbacks TrafficCallbacks() const {
    TrafficControlCallbacks callbacks;
    callbacks.close = traffic_close_;
    callbacks.visit = traffic_visit_;
    callbacks.edit = traffic_edit_;
    callbacks.save = traffic_save_;
    callbacks.dispose_string = dispose_;
    return callbacks;
  }

  std::optional<ExternalLinkDestination> ExternalDestination(
      const GURL& url,
      bool chord,
      const RegularWindow* child) const {
    std::optional<ExternalLinkDestination> result;
    if (!SupportsTrafficControl())
      return result;
    const auto accepted = external_destination_(
        workspace_, child ? child->handle.get() : nullptr, url.spec().c_str(),
        chord, &result,
        [](void* context, int32_t glance, const char* space,
           const char* profile, int32_t available) {
          *static_cast<std::optional<ExternalLinkDestination>*>(context) =
              ExternalLinkDestination{glance != 0, space, profile,
                                      available != 0};
        });
    return accepted ? result : std::nullopt;
  }

  std::string ExternalPage(const GURL& url,
                           const ExternalLinkDestination& target,
                           const std::string& ready_profile,
                           bool commit,
                           const RegularWindow* child) const {
    if (!SupportsTrafficControl())
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> result(
        external_page_(workspace_, child ? child->handle.get() : nullptr,
                       url.spec().c_str(), target.space.c_str(),
                       target.profile.c_str(),
                       ready_profile.empty() ? nullptr : ready_profile.c_str(),
                       commit, &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && result ? result.get() : std::string();
  }

  void* OpenTrafficDraft(RegularWindow* child) const {
    return SupportsTrafficControl()
               ? traffic_open_(workspace_,
                               child ? child->handle.get() : nullptr)
               : nullptr;
  }

#if BUILDFLAG(IS_WIN)
  std::optional<std::string> ApplicationQuitStamp(RegularWindow* child) const {
    if (!application_quit_stamp_ || !commit_application_quit_)
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> text(
        application_quit_stamp_(workspace_,
                                child ? child->handle.get() : nullptr),
        dispose_);
    return text ? std::optional<std::string>(text.get()) : std::nullopt;
  }
  std::optional<std::string> CommitApplicationQuit(const std::string& json,
                                                   std::string* error) {
    if (!application_quit_stamp_ || !commit_application_quit_)
      return std::nullopt;
    char* message = nullptr;
    char* authorized = nullptr;
    const bool committed =
        commit_application_quit_(workspace_, json.c_str(), &authorized,
                                 &message) == AVEN_WORKSPACE_OK;
    const std::unique_ptr<char, decltype(dispose_)> text(message, dispose_);
    const std::unique_ptr<char, decltype(dispose_)> receipt(authorized,
                                                            dispose_);
    if (!committed && error)
      *error = text ? text.get() : "Could not save prepared application state.";
    return committed && receipt ? std::optional<std::string>(receipt.get())
                                : std::nullopt;
  }
  bool SupportsBrowserShortcuts() const {
    return shortcut_intent_ && normalize_shortcut_ && get_shortcut_catalog_ &&
           set_shortcut_ && visit_shortcuts_;
  }
  std::optional<std::string> BrowserShortcutIntentJSON(
      RegularWindow* child,
      const std::string& command,
      const std::string& selected,
      int32_t flags,
      int32_t library) const {
    if (!SupportsBrowserShortcuts())
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> text(
        shortcut_intent_(workspace_, child ? child->handle.get() : nullptr,
                         command.c_str(), selected.c_str(), flags, library),
        dispose_);
    return text ? std::optional<std::string>(text.get()) : std::nullopt;
  }
  std::optional<Desktop::BrowserShortcutBinding> NormalizeBrowserShortcut(
      const std::string& key,
      uint64_t modifiers) const {
    if (!SupportsBrowserShortcuts())
      return std::nullopt;
    uint64_t normalized = 0;
    const std::unique_ptr<char, decltype(dispose_)> text(
        normalize_shortcut_(key.c_str(), modifiers, &normalized), dispose_);
    return text ? std::optional<Desktop::BrowserShortcutBinding>(
                      Desktop::BrowserShortcutBinding{"", text.get(),
                                                      normalized})
                : std::nullopt;
  }
  std::optional<std::string> BrowserShortcutCatalog(
      RegularWindow* child,
      const std::string& query) const {
    if (!SupportsBrowserShortcuts())
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> value(
        get_shortcut_catalog_(workspace_, child ? child->handle.get() : nullptr,
                              query.c_str()),
        dispose_);
    return value ? std::optional<std::string>(value.get()) : std::nullopt;
  }
  std::optional<std::vector<Desktop::BrowserShortcutBinding>> BrowserShortcuts(
      int32_t scope) const {
    if (!SupportsBrowserShortcuts())
      return std::nullopt;
    std::vector<Desktop::BrowserShortcutBinding> result;
    const auto status = visit_shortcuts_(
        workspace_, scope, &result,
        [](void* sink, const char* command, const char* key,
           uint64_t modifiers) {
          if (command && key)
            static_cast<std::vector<Desktop::BrowserShortcutBinding>*>(sink)
                ->push_back({command, key, modifiers});
        });
    return status == AVEN_WORKSPACE_OK ? std::optional(std::move(result))
                                       : std::nullopt;
  }
  bool SetBrowserShortcut(const std::string& token,
                          int32_t action,
                          const std::string& command,
                          const std::string& key,
                          uint64_t modifiers,
                          std::string* error) {
    if (!SupportsBrowserShortcuts())
      return false;
    char* message = nullptr;
    const auto status =
        set_shortcut_(workspace_, token.c_str(), action, command.c_str(),
                      key.c_str(), modifiers, &message);
    const std::unique_ptr<char, decltype(dispose_)> text(message, dispose_);
    if (error)
      *error = message ? message : "";
    return status == AVEN_WORKSPACE_OK;
  }

#endif
  std::optional<std::string> Integrations(const std::string& request) const {
    if (!integrations_)
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> response(
        integrations_(workspace_, request.c_str()), dispose_);
    return response ? std::optional<std::string>(response.get()) : std::nullopt;
  }
  std::optional<std::string> ApplicationIcon() const {
    if (!get_application_icon_ || !set_application_icon_)
      return std::nullopt;
    const std::unique_ptr<char, decltype(dispose_)> value(
        get_application_icon_(workspace_), dispose_);
    return value ? std::optional<std::string>(value.get()) : std::nullopt;
  }
  bool SetApplicationIcon(const std::string& expected,
                          const std::string& choice) {
    if (!get_application_icon_ || !set_application_icon_)
      return false;
    char* message = nullptr;
    const auto status = set_application_icon_(workspace_, expected.c_str(),
                                              choice.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && ApplicationIcon() == choice;
  }

  std::optional<bool> PinnedLinksPreview() const {
    if (!get_browser_preference_ || !set_browser_preference_ ||
        !SupportsQuickView())
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_,
                                   AVEN_BROWSER_PREF_QUICK_VIEW_PINNED_LINKS,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0)
               : std::nullopt;
  }
  bool SetPinnedLinksPreview(bool expected, bool value) {
    if (PinnedLinksPreview() != expected)
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_QUICK_VIEW_PINNED_LINKS, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && PinnedLinksPreview() == value;
  }

  std::optional<bool> ShowFullURL() const {
    if (!get_browser_preference_ || !set_browser_preference_)
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_, AVEN_BROWSER_PREF_SHOW_FULL_URL,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0)
               : std::nullopt;
  }

  bool SetShowFullURL(bool value) {
    if (!get_browser_preference_ || !set_browser_preference_)
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_SHOW_FULL_URL, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK;
  }

  std::optional<bool> QuickViewShiftClick() const {
    if (!get_browser_preference_ || !set_browser_preference_)
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_,
                                   AVEN_BROWSER_PREF_QUICK_VIEW_SHIFT_CLICK,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0)
               : std::nullopt;
  }
  bool SetQuickViewShiftClick(bool value) {
    if (!QuickViewShiftClick())
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_QUICK_VIEW_SHIFT_CLICK, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && QuickViewShiftClick() == value;
  }
  std::optional<bool> RestoreSession() const {
    if (!get_browser_preference_ || !set_browser_preference_)
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_, AVEN_BROWSER_PREF_RESTORE_SESSION,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0) : std::nullopt;
  }

  bool SetRestoreSession(bool value) {
    if (!get_browser_preference_ || !set_browser_preference_)
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_RESTORE_SESSION, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && RestoreSession() == value;
  }

  std::optional<bool> WarnBeforeQuitting() const {
    if (!get_browser_preference_ || !set_browser_preference_)
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_,
                                   AVEN_BROWSER_PREF_WARN_BEFORE_QUITTING,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0)
               : std::nullopt;
  }

  bool SetWarnBeforeQuitting(bool value) {
    if (!get_browser_preference_ || !set_browser_preference_)
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_WARN_BEFORE_QUITTING, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && WarnBeforeQuitting() == value;
  }

#if BUILDFLAG(IS_WIN)
  std::optional<bool> AutomaticAppUpdates() const {
    if (!get_browser_preference_ || !set_browser_preference_)
      return std::nullopt;
    int32_t value = 0;
    return get_browser_preference_(workspace_,
                                   AVEN_BROWSER_PREF_AUTOMATIC_APP_UPDATES,
                                   &value) == AVEN_WORKSPACE_OK
               ? std::optional(value != 0)
               : std::nullopt;
  }
  bool SetAutomaticAppUpdates(bool value) {
    if (!get_browser_preference_ || !set_browser_preference_)
      return false;
    char* message = nullptr;
    const auto status = set_browser_preference_(
        workspace_, AVEN_BROWSER_PREF_AUTOMATIC_APP_UPDATES, value, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && AutomaticAppUpdates() == value;
  }
  LinksSettingsCore GetLinksSettingsCore() const {
    auto result = links_settings_core_;
    result.workspace = workspace_;
    return result;
  }
  WebsiteProfilesCore GetWebsiteProfilesCore() const {
    auto result = website_profiles_core_;
    result.workspace = workspace_;
    return result;
  }
  ProfileSettingsCore GetProfileSettingsCore() const {
    auto result = profile_settings_core_;
    result.workspace = workspace_;
    return result;
  }
  ContentBlockingCore GetContentBlockingCore() const {
    auto result = blocking_core_;
    result.workspace = workspace_;
    return result;
  }
  SiteStylesCore GetSiteStylesCore() const {
    auto result = site_styles_core_;
    result.workspace = workspace_;
    return result;
  }
  bool SupportsBrowserUpdateEvents() const { return parse_browser_update_; }
  std::optional<Desktop::BrowserUpdateEvent> ParseBrowserUpdateEvent(
      const std::string& bytes,
      const std::string& expected) const {
    if (!parse_browser_update_)
      return std::nullopt;
    struct Snapshot {
      Desktop::BrowserUpdateEvent event;
      unsigned calls = 0;
    } result;
    parse_browser_update_(
        reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size(),
        expected.c_str(), &result,
        [](void* sink, int32_t kind, const char* version, const char* notes,
           int64_t size, double expires, const char* error) {
          auto& result = *static_cast<Snapshot*>(sink);
          ++result.calls;
          result.event = {kind,
                          version ? version : "",
                          notes ? notes : "",
                          error ? error : "",
                          size,
                          expires};
        });
    return result.calls == 1 ? std::optional(std::move(result.event))
                             : std::nullopt;
  }
#endif


  bool SupportsNativeSearch() const {
    return mirror_search_preferences_ && set_native_search_ &&
           begin_suggestions_ && finish_suggestions_ && open_search_settings_;
  }

  bool ProjectNativeSearch(AvenCoreCommandBarHandle command,
                           const std::string& query,
                           const std::string& profile,
                           NativeSearchState& state,
                           std::optional<uint64_t>& epoch) const;

  std::u16string MirrorSearchPreferences(const std::string& profile,
                                         const std::u16string& keyword,
                                         bool suggestions) {
    if (!mirror_search_preferences_)
      return u"Search settings are unavailable.";
    std::string text;
    if (!base::UTF16ToUTF8(keyword.data(), keyword.size(), &text) ||
        text.contains('\0')) {
      return u"The current search engine is unavailable.";
    }
    char* message = nullptr;
    const auto status = mirror_search_preferences_(
        workspace_, profile.c_str(), text.c_str(), suggestions, &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    LOG(ERROR) << "Native search preference mirror save failed: "
               << (error ? error.get() : "No Core error detail");
    return u"Your change is active, but Aven could not save it. Retry to save "
           u"the current settings.";
  }

  std::vector<std::string> SearchSettingsProfiles(
      const std::string& target) const {
    struct Projection {
      std::string_view target;
      std::set<std::string> spaces;
      std::set<std::string> profiles;
    } projection{target, {}, {target}};
    Visit(nullptr, &projection,
          [](void* context, int32_t kind, const char* id, const char* container,
             const char* profile, const char*, const char*, const char*,
             uint32_t) {
            auto& rows = *static_cast<Projection*>(context);
            if (kind == AVEN_WORKSPACE_SPACE && profile == rows.target)
              rows.spaces.insert(id);
            else if (kind == AVEN_WORKSPACE_TAB &&
                     rows.spaces.contains(container))
              rows.profiles.insert(profile);
          });
    return {projection.profiles.begin(), projection.profiles.end()};
  }

  std::pair<std::string, std::u16string> OpenSearchSettings(
      const std::string& space,
      const std::string& selected_tab,
      const std::string& profile,
      const RegularWindow* window) {
    if (!SupportsNativeSearch())
      return {{}, u"Search settings are unavailable."};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> tab(
        open_search_settings_(
            workspace_, window ? window->handle.get() : nullptr, space.c_str(),
            selected_tab.empty() ? nullptr : selected_tab.c_str(),
            profile.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && tab && *tab)
      return {tab.get(), {}};
    return {{},
            error ? base::UTF8ToUTF16(error.get())
                  : u"Could not open search settings. Try again."};
  }

  bool SupportsSearchProviderSettings() const {
    return visit_search_providers_ && validate_search_provider_ &&
           add_search_provider_ && remove_search_provider_;
  }

  std::optional<std::vector<SearchProviderEntry>> SearchProviders(
      const std::string& profile) const {
    if (!SupportsSearchProviderSettings())
      return std::nullopt;
    struct Projection {
      std::vector<SearchProviderEntry> rows;
      bool valid = true;
    } projection;
    const auto status = visit_search_providers_(
        workspace_, profile.c_str(), &projection,
        [](void* context, const char* id, const char* name, const char* url) {
          auto& data = *static_cast<Projection*>(context);
          if (!id || !name || !url ||
              !base::Uuid::ParseCaseInsensitive(id).is_valid() ||
              !base::IsStringUTF8(name) || !base::IsStringUTF8(url) ||
              std::ranges::find(data.rows, id, &SearchProviderEntry::id) !=
                  data.rows.end()) {
            data.valid = false;
            return;
          }
          data.rows.push_back(
              {id, base::UTF8ToUTF16(name), base::UTF8ToUTF16(url)});
        });
    if (status != AVEN_WORKSPACE_OK || !projection.valid)
      return std::nullopt;
    return std::move(projection.rows);
  }

  std::optional<SearchProviderDraft> ValidateSearchProvider(
      const std::string& profile,
      const std::string& name,
      const std::string& query_url) const {
    if (!SupportsSearchProviderSettings())
      return std::nullopt;
    int32_t can_add = -1;
    int32_t duplicate = -1;
    if (validate_search_provider_(workspace_, profile.c_str(), name.c_str(),
                                  query_url.c_str(), &can_add,
                                  &duplicate) != AVEN_WORKSPACE_OK ||
        (can_add != 0 && can_add != 1) || (duplicate != 0 && duplicate != 1) ||
        (can_add && duplicate)) {
      return std::nullopt;
    }
    return SearchProviderDraft{can_add != 0, duplicate != 0};
  }

  std::u16string AddSearchProvider(const std::string& profile,
                                   const std::string& name,
                                   const std::string& query_url) {
    if (!SupportsSearchProviderSettings())
      return u"Search provider settings are unavailable.";
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> id(
        add_search_provider_(workspace_, profile.c_str(), name.c_str(),
                             query_url.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK && id)
      return {};
    return error ? base::UTF8ToUTF16(error.get())
                 : u"Could not save this search provider.";
  }

  std::u16string RemoveSearchProvider(const std::string& profile,
                                      const std::string& provider) {
    if (!SupportsSearchProviderSettings())
      return u"Search provider settings are unavailable.";
    char* message = nullptr;
    const auto status = remove_search_provider_(workspace_, profile.c_str(),
                                                provider.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return {};
    return error ? base::UTF8ToUTF16(error.get())
                 : u"Could not remove this search provider.";
  }
#endif

  bool SupportsRegularCreate() const { return create_regular_; }

  std::string CreateRegularEntry(const RegularWindow& window,
                                 AvenCoreWorkspaceAction action,
                                 const std::string& expected_space,
                                 const std::string& expected_profile,
                                 const std::string& target_profile,
                                 const std::string& name,
                                 const std::string& icon) {
    if (!create_regular_)
      return {};
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> result(
        create_regular_(window.handle.get(), expected_space.c_str(),
                        expected_profile.c_str(), action,
                        target_profile.c_str(), name.c_str(), icon.c_str(),
                        &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && result ? result.get() : "";
  }

  bool SupportsCreateProfileSpace() const { return create_profile_space_; }

  bool SupportsCreateProfileSpaceWithIcon() const {
    return create_profile_space_ && create_profile_space_with_icon_;
  }

  std::string CreateProfileSpace(const std::string& expected_space,
                                 const std::string& name,
                                 const std::string& icon) {
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* message = nullptr;
    const std::unique_ptr<char, decltype(dispose_)> result(
        icon.empty() ? create_profile_space_(workspace_, expected_space.c_str(),
                                             name.c_str(), &status, &message)
                     : create_profile_space_with_icon_(
                           workspace_, expected_space.c_str(), name.c_str(),
                           icon.c_str(), &status, &message),
        dispose_);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK && result ? result.get() : "";
  }

  std::u16string ChangeSpaceProfile(
      int32_t operation,
      const RegularWindow* window,
      const std::string& space,
      const std::string& source,
      const std::string& target,
      const std::u16string& name,
      const std::u16string& icon,
      uint64_t& ticket,
      std::string& profile,
      std::vector<SpaceProfileChange::Replacement>& replacements,
      bool manager = false) const {
    const auto operation_fn = manager ? change_space_profile_manager_ : change_space_profile_;
    if (!operation_fn)
      return u"Space profile changes are unavailable in this build.";
    struct Result {
      raw_ptr<std::string> profile;
      raw_ptr<std::vector<SpaceProfileChange::Replacement>> replacements;
    } result{&profile, &replacements};
    char* message = nullptr;
    const auto status = operation_fn(
        workspace_, window ? window->handle.get() : nullptr, operation,
        space.c_str(), source.c_str(),
        target.empty() ? nullptr : target.c_str(),
        base::UTF16ToUTF8(name).c_str(), base::UTF16ToUTF8(icon).c_str(),
        &ticket, &result,
        [](void* context, const char* previous, const char* next,
           const char* address, const char* selected_profile) {
          auto& value = *static_cast<Result*>(context);
          *value.profile = selected_profile;
          if (*previous)
            value.replacements->push_back({previous, next, GURL(address), {}});
        },
        &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status == AVEN_WORKSPACE_OK ? std::u16string()
           : error ? base::UTF8ToUTF16(error.get())
                   : u"The Space profile could not be changed.";
  }

  std::vector<Split> SplitGroups(bool& complete,
                                 const RegularWindow* window = nullptr) const {
    complete = false;
    if (window ? !visit_regular_splits_ : !visit_splits_)
      return {};
    struct Projection {
      std::vector<Split> groups;
      bool valid = true;
    } projection;
    const auto visitor = [](void* context, const char* id, const char* anchor,
                            int32_t layout, const char* selected,
                            const char* pane, int32_t index) {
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
      if (!*pane || group->anchor != anchor || group->selected != selected ||
          group->layout != layout || index < 0 || index > 3 ||
          static_cast<size_t>(index) != group->panes.size() ||
          std::ranges::find(group->panes, pane) != group->panes.end()) {
        group->valid = false;
        return;
      }
      group->panes.emplace_back(pane);
    };
    if (window)
      visit_regular_splits_(window->handle.get(), &projection, visitor);
    else
      visit_splits_(workspace_, &projection, visitor);
    const size_t removed =
        std::erase_if(projection.groups, [](const Split& split) {
          return !split.valid ||
                 std::ranges::find(split.panes, split.anchor) ==
                     split.panes.end() ||
                 (!split.selected.empty() &&
                  std::ranges::find(split.panes, split.selected) ==
                      split.panes.end());
        });
    const auto space = Space({}, window).space_id;
    for (auto& group : projection.groups) {
      const auto layout = static_cast<SplitLayout>(group.layout);
      group.sizing = SplitSizing::Defaults(layout);
      if (split_sizing_ &&
          split_sizing_(workspace_, window ? window->handle.get() : nullptr,
                        space.c_str(), group.id.c_str(), &group.sizing.primary,
                        &group.sizing.secondary, &group.sizing.tertiary,
                        &group.sizing.axis) != AVEN_WORKSPACE_OK)
        projection.valid = false;
    }
    complete = projection.valid && removed == 0;
    return std::move(projection.groups);
  }

  bool SupportsFavicons() const { return visit_favicon_ && update_favicon_; }

#if BUILDFLAG(IS_WIN)
  bool SupportsFolders() const { return visit_folder_ && edit_folder_; }

  std::optional<SidebarFolderSnapshot> Folder(
      const std::string& space,
      const std::string& profile,
      const std::string& id,
      const RegularWindow* window, bool manager = false) const {
    const auto query = manager ? visit_manager_folder_ : visit_folder_;
    if (!query || !SupportsFolders() || space.empty() || profile.empty() || id.empty() ||
        space.contains('\0') || profile.contains('\0') || id.contains('\0'))
      return std::nullopt;
    struct Result {
      SidebarFolderSnapshot folder;
      bool header = false, valid = true;
      std::set<std::string> members;
    } result;
    result.folder.space = space;
    result.folder.profile = profile;
    result.folder.id = id;
    result.folder.manager = manager;
    const int32_t status = query(
        workspace_, window ? window->handle.get() : nullptr, space.c_str(),
        profile.c_str(), id.c_str(), &result.folder.revision,
        &result.folder.rows_revision, &result,
        [](void* context, int32_t kind, const char* id, const char* container,
           const char* profile, const char* title, const char* url,
           const char* icon, uint32_t flags, int32_t has_visited,
           double visited) {
          auto& result = *static_cast<Result*>(context);
          const auto invalid = [&] { result.valid = false; };
          if (!result.valid || !id || !container || !profile || !title ||
              !url || !icon ||
              !base::Uuid::ParseCaseInsensitive(id).is_valid() ||
              !base::Uuid::ParseCaseInsensitive(container).is_valid() ||
              !base::Uuid::ParseCaseInsensitive(profile).is_valid() ||
              (has_visited != 0 && has_visited != 1) ||
              !std::isfinite(visited) || (!has_visited && visited != 0)) {
            invalid();
            return;
          }
          std::u16string text, glyph;
          if (!base::UTF8ToUTF16(title, strlen(title), &text) ||
              !base::UTF8ToUTF16(icon, strlen(icon), &glyph)) {
            invalid();
            return;
          }
          if (kind == AVEN_WORKSPACE_FOLDER) {
            if (result.header || id != result.folder.id ||
                container != result.folder.space ||
                profile != result.folder.profile || *url || has_visited ||
                (flags & ~AVEN_WORKSPACE_COLLAPSED)) {
              invalid();
              return;
            }
            result.header = true;
            result.folder.title = std::move(text);
            result.folder.icon = std::move(glyph);
            result.folder.collapsed = flags & AVEN_WORKSPACE_COLLAPSED;
            return;
          }
          constexpr uint32_t allowed = AVEN_WORKSPACE_SELECTED |
                                       AVEN_WORKSPACE_PINNED |
                                       AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION |
                                       AVEN_WORKSPACE_PENDING_WEB_NAVIGATION;
          if (kind != AVEN_WORKSPACE_FOLDER_TAB || !result.header ||
              container != result.folder.id ||
              !(flags & AVEN_WORKSPACE_PINNED) || (flags & ~allowed) ||
              !result.members.insert(id).second || !base::IsStringUTF8(url)) {
            invalid();
            return;
          }
          result.folder.members.push_back(
              {id, profile, url, std::move(text), std::move(glyph), flags,
               has_visited ? std::optional(visited) : std::nullopt});
        });
    return status == AVEN_WORKSPACE_OK && result.valid && result.header
               ? std::optional(std::move(result.folder))
               : std::nullopt;
  }

  int32_t EditFolder(const SidebarFolderSnapshot& expected,
                     PinnedFolderEdit operation,
                     const std::string& value,
                     const RegularWindow* window) const {
    if (!SupportsFolders() || value.contains('\0'))
      return AVEN_WORKSPACE_INVALID;
    AvenCoreFolderEdit action;
    switch (operation) {
      case PinnedFolderEdit::kRename:
        action = AVEN_FOLDER_RENAME;
        break;
      case PinnedFolderEdit::kIcon:
        action = AVEN_FOLDER_SET_ICON;
        break;
      case PinnedFolderEdit::kRemoveKeepPins:
        action = AVEN_FOLDER_REMOVE_KEEP_PINS;
        break;
      default:
        return AVEN_WORKSPACE_INVALID;
    }
    char* message = nullptr;
    const int32_t status =
        edit_folder_(workspace_, window ? window->handle.get() : nullptr,
                     expected.space.c_str(), expected.profile.c_str(),
                     expected.id.c_str(), expected.revision,
                     expected.rows_revision, action, value.c_str(), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    return status;
  }

  std::optional<SidebarFaviconData> FolderFavicon(
      const std::string& id,
      const RegularWindow* window) const {
    if (!visit_favicon_)
      return std::nullopt;
    struct Result {
      SidebarFaviconData image;
      bool emitted = false, valid = true;
    } result;
    const int32_t status = visit_favicon_(
        workspace_, window ? window->handle.get() : nullptr, id.c_str(),
        &result,
        [](void* context, const char* custom, const uint8_t* bytes,
           int32_t count) {
          auto& result = *static_cast<Result*>(context);
          if (result.emitted || !custom || count < 0 || count > (1 << 20) ||
              (count && !bytes) || !base::IsStringUTF8(custom)) {
            result.valid = false;
            return;
          }
          result.emitted = true;
          result.image.custom_icon = base::UTF8ToUTF16(custom);
          if (count) {
            const auto source = UNSAFE_BUFFERS(
                base::span<const uint8_t>(bytes, static_cast<size_t>(count)));
            result.image.saved.assign(source.begin(), source.end());
          }
        });
    return status == AVEN_WORKSPACE_OK && result.valid && result.emitted
               ? std::optional(std::move(result.image))
               : std::nullopt;
  }

#endif

  SidebarFaviconData Favicon(const std::string& id,
                             const RegularWindow* window) const {
    SidebarFaviconData result;
    if (visit_favicon_)
      visit_favicon_(
          workspace_, window ? window->handle.get() : nullptr, id.c_str(),
          &result,
          [](void* context, const char* custom, const uint8_t* bytes,
             int32_t count) {
            auto& image = *static_cast<SidebarFaviconData*>(context);
            if (!custom || count < 0 || count > (1 << 20) || (count && !bytes))
              return;
            image.custom_icon = base::UTF8ToUTF16(custom);
            if (count) {
              // Core lends exactly count bytes for this visitor call; the
              // non-null and bounded positive count were checked above.
              const auto source = UNSAFE_BUFFERS(
                  base::span<const uint8_t>(bytes, static_cast<size_t>(count)));
              image.saved.assign(source.begin(), source.end());
            }
          });
    return result;
  }

  bool SaveFavicon(const std::string& id,
                   const std::string& previous,
                   const std::string& address,
                   const std::string& title,
                   const std::string& profile,
                   const std::vector<uint8_t>& bytes,
                   const RegularWindow* window,
                   std::u16string* save_error) {
    if (!SupportsFavicons() || bytes.empty() || bytes.size() > (1 << 20) ||
        id.contains('\0') || previous.contains('\0') ||
        address.contains('\0') || title.contains('\0') ||
        profile.contains('\0'))
      return false;
    char* message = nullptr;
    const int32_t status = update_favicon_(
        workspace_, window ? window->handle.get() : nullptr, id.c_str(),
        previous.c_str(), address.c_str(), title.c_str(), profile.c_str(),
        bytes.data(), static_cast<int32_t>(bytes.size()), &message);
    const std::unique_ptr<char, decltype(dispose_)> error(message, dispose_);
    if (status == AVEN_WORKSPACE_OK)
      return true;
    if (save_error)
      *save_error = error ? base::UTF8ToUTF16(error.get())
                          : u"Could not save the workspace.";
    else
      WarnSaveFailure(error.get());
    return false;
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
    if (!window && selection_error)
      return Apply(action, id, {}, {}, nullptr, {}, selection_error)
          .has_value();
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
                      const RegularWindow* window,
                      Desktop* desktop = nullptr) const {
    const std::unique_ptr<void, decltype(close_command_)> command(
        OpenCommand(!new_tab, window), close_command_);
    if (!command)
      return {{}, u"Search is unavailable"};
    set_query_(command.get(), input.c_str());
#if BUILDFLAG(IS_WIN)
    if (SupportsNativeSearch()) {
      const auto* profile =
          desktop ? desktop->ProfileID(new_tab ? nullptr : desktop->active())
                  : nullptr;
      auto* state = profile ? desktop->NativeSearchStateFor(*profile) : nullptr;
      std::optional<uint64_t> epoch;
      if (!state ||
          !ProjectNativeSearch(command.get(), input, *profile, *state, epoch)) {
        return {{}, u"Search is unavailable"};
      }
    }
#endif
    NavigationSelection selection;
    visit_(command.get(), &selection, NavigationSelection::Visit);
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
#if BUILDFLAG(IS_WIN)
  friend class Desktop;
  friend class RecentTabsSession;
#endif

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

#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_recent_tabs_open) open_recent_ = nullptr;
  decltype(&aven_core_regular_window_recent_tabs_open) open_regular_recent_ =
      nullptr;
  decltype(&aven_core_private_window_hover_action) private_hover_action_ =
      nullptr;
  decltype(&aven_core_private_window_visit_splits) private_visit_splits_ =
      nullptr;
  decltype(&aven_core_private_window_split) private_split_ = nullptr;
  decltype(&aven_core_private_window_split_sizing) private_split_sizing_ =
      nullptr;
  decltype(&aven_core_private_window_resize_split) private_resize_split_ =
      nullptr;
  decltype(&aven_core_private_window_new_document) private_new_document_ =
      nullptr;
  decltype(&aven_core_private_window_recent_tabs_open) open_private_recent_ =
      nullptr;
  decltype(&aven_core_recent_tabs_close) close_recent_ = nullptr;
  decltype(&aven_core_recent_tabs_advance) advance_recent_ = nullptr;
  decltype(&aven_core_recent_tabs_choice) choice_recent_ = nullptr;
  decltype(&aven_core_recent_tabs_remove_closed_tab) remove_recent_ = nullptr;
  decltype(&aven_core_recent_tabs_visit) visit_recent_ = nullptr;
  decltype(&aven_core_recent_tabs_visit_shortcuts) visit_recent_shortcuts_ =
      nullptr;
#endif
  decltype(&aven_core_workspace_split_sizing_in_window) split_sizing_ = nullptr;
  decltype(&aven_core_workspace_resize_split_in_window) resize_split_ = nullptr;
  decltype(&aven_core_workspace_split_in_window) split_regular_ = nullptr;
  decltype(&aven_core_workspace_drop_split_in_window) drop_split_regular_ =
      nullptr;
  decltype(&aven_core_workspace_drop_split_tab_in_window)
      drop_split_tab_regular_ = nullptr;
  decltype(&aven_core_command_open_split_in_window) open_split_command_ =
      nullptr;
  decltype(&aven_core_command_submit_split) submit_split_command_ = nullptr;
  decltype(&aven_core_workspace_visit_split_shortcuts) visit_split_shortcuts_ =
      nullptr;
  decltype(&aven_core_command_prepare_split_submission)
      prepare_split_submission_ = nullptr;
  decltype(&aven_core_workspace_close) close_ = nullptr;
  decltype(&aven_core_workspace_matches_opener) matches_opener_ = nullptr;
  decltype(&aven_core_workspace_selected_close_action) selected_close_action_ =
      nullptr;
  decltype(&aven_core_workspace_has_open_tabs) has_open_tabs_ = nullptr;
  decltype(&aven_core_workspace_close_unloaded_pin) close_unloaded_pin_ =
      nullptr;
  decltype(&aven_core_workspace_reorder_ordinary_tab) reorder_ordinary_tab_ =
      nullptr;
  decltype(&aven_core_dispose_string) dispose_ = nullptr;
  decltype(&aven_core_page_action_presentation) page_action_presentation_ =
      nullptr;
  decltype(&aven_core_visit_page_action_presentation)
      visit_page_action_presentation_ = nullptr;
  decltype(&aven_core_display_address) display_address_ = nullptr;
  decltype(&aven_core_workspace_visit) visit_workspace_ = nullptr;
  decltype(&aven_core_workspace_pinned_return_url) pinned_return_url_ = nullptr;
  decltype(&aven_core_regular_window_open) open_regular_ = nullptr;
  decltype(&aven_core_workspace_profile_accessible) profile_accessible_ = nullptr;
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  bool encrypted_storage_ = false;
#if BUILDFLAG(IS_LINUX)
  decltype(&aven_core_workspace_admit_encrypted_mount) admit_encrypted_ = nullptr;
#else
  decltype(&aven_core_workspace_admit_encrypted_windows_mount)
      admit_windows_encrypted_ = nullptr;
  decltype(&aven_core_workspace_encrypted_storage_state) encrypted_state_ = nullptr;
  decltype(&aven_core_workspace_enable_windows_crypto_storage_v2)
      enable_windows_custos_storage_v2_ = nullptr;
  decltype(&aven_core_workspace_prepare_windows_storage_removal)
      prepare_windows_removal_ = nullptr;
  decltype(&aven_core_workspace_finish_windows_storage_removal)
      finish_windows_removal_ = nullptr;
#endif
  decltype(&aven_core_workspace_retire_encrypted_mount) retire_encrypted_ = nullptr;
#endif
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_media_dismissal) media_dismissal_ = nullptr;
  decltype(&aven_core_workspace_visit_device_captures) visit_captures_ =
      nullptr;
#endif
  decltype(&aven_core_workspace_visit_archive) visit_archive_ = nullptr;
  decltype(&aven_core_workspace_prepare_archive_restore) prepare_archive_ =
      nullptr;
  decltype(&aven_core_workspace_restore_archived_tab) restore_archive_ =
      nullptr;
  decltype(&aven_core_workspace_restore_archived_tab_in_window)
      restore_archive_window_ = nullptr;
  using CreateProfileSpaceFunction = char* (*)(AvenCoreWorkspaceHandle,
                                               const char*,
                                               const char*,
                                               int32_t*,
                                               char**);
  using CreateProfileSpaceWithIconFunction = char* (*)(AvenCoreWorkspaceHandle,
                                                       const char*,
                                                       const char*,
                                                       const char*,
                                                       int32_t*,
                                                       char**);
  CreateProfileSpaceFunction create_profile_space_ = nullptr;
  CreateProfileSpaceWithIconFunction create_profile_space_with_icon_ = nullptr;
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_workspace_visit_manager_folder) visit_manager_folder_ = nullptr;
  decltype(&aven_core_workspace_can_clear_manager_tab) can_clear_manager_tab_ = nullptr;
  decltype(&aven_core_workspace_can_clear_tab_in_window) can_clear_tab_ =
      nullptr;
  decltype(&aven_core_workspace_private_window_profile) private_window_profile_ =
      nullptr;
  decltype(&aven_core_workspace_begin_glance_session) begin_glance_ = nullptr;
  decltype(&aven_core_workspace_begin_glance_from_glance)
      begin_glance_from_glance_ = nullptr;
  decltype(&aven_core_workspace_resolve_glance_input) resolve_glance_ = nullptr;
  decltype(&aven_core_workspace_check_glance_navigation) check_glance_ =
      nullptr;
  decltype(&aven_core_workspace_request_glance_close) request_glance_close_ =
      nullptr;
  decltype(&aven_core_workspace_finish_glance_close) finish_glance_close_ =
      nullptr;
  decltype(&aven_core_workspace_discard_glance) discard_glance_ = nullptr;
  decltype(&aven_core_workspace_visit_glance_shortcuts)
      visit_glance_shortcuts_ = nullptr;
  decltype(&aven_core_workspace_update_glance_page) update_glance_ = nullptr;
  decltype(&aven_core_workspace_prepare_glance_promotion) prepare_glance_ =
      nullptr;
  decltype(&aven_core_workspace_commit_glance_promotion) commit_glance_ =
      nullptr;
  decltype(&aven_core_private_window_open) open_private_ = nullptr;
  decltype(&aven_core_private_window_identity) private_identity_ = nullptr;
  decltype(&aven_core_private_window_close) close_private_ = nullptr;
  decltype(&aven_core_private_window_visit) visit_private_ = nullptr;
  decltype(&aven_core_private_window_command_open) open_private_command_ =
      nullptr;
  decltype(&aven_core_private_window_check_navigation) check_private_ = nullptr;
  decltype(&aven_core_private_window_apply) apply_private_ = nullptr;
  decltype(&aven_core_sidebar_selection) sidebar_selection_ = nullptr;
#endif
  decltype(&aven_core_workspace_visit_spaces_manager) visit_spaces_manager_ =
      nullptr;
  decltype(&aven_core_workspace_apply_spaces_manager) apply_spaces_manager_ =
      nullptr;
  decltype(&aven_core_workspace_space_accessible) space_accessible_ = nullptr;
  decltype(&aven_core_workspace_change_space_profile) change_space_profile_ =
      nullptr;
  decltype(&aven_core_workspace_change_space) change_space_ = nullptr;
  decltype(&aven_core_workspace_change_space_profile_in_manager)
      change_space_profile_manager_ = nullptr;
  decltype(&aven_core_workspace_protection_ready) protection_ready_ = nullptr;
  decltype(&aven_core_workspace_begin_space_authentication)
      begin_space_authentication_ = nullptr;
  decltype(&aven_core_workspace_inspect_space_protection)
      inspect_space_protection_ = nullptr;
  decltype(&aven_core_workspace_finish_space_authentication)
      finish_space_authentication_ = nullptr;
  decltype(&aven_core_workspace_lock_spaces) lock_spaces_ = nullptr;
  decltype(&aven_core_space_secret_is_valid) valid_space_secret_ = nullptr;
  decltype(&aven_core_spaces_manager_name_valid) valid_space_name_ = nullptr;
  decltype(&aven_core_regular_window_close) close_regular_ = nullptr;
  decltype(&aven_core_workspace_visit_saved_regular_windows)
      visit_saved_regular_ = nullptr;
  decltype(&aven_core_regular_window_restore) restore_regular_ = nullptr;
  decltype(&aven_core_workspace_save_regular_window_layout)
      save_regular_layout_ = nullptr;
  decltype(&aven_core_workspace_regular_window_page_host) regular_page_host_ =
      nullptr;
  decltype(&aven_core_workspace_regular_window_sidebar_action)
      regular_sidebar_action_ = nullptr;
  decltype(&aven_core_workspace_regular_window_pinned_return_url)
      regular_pinned_return_ = nullptr;
  decltype(&aven_core_workspace_duplicate_tab_in_window) duplicate_tab_ =
      nullptr;
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_workspace_return_unloaded_pin_in_window)
      return_unloaded_pin_ = nullptr;
#endif
  decltype(&aven_core_regular_window_visit) visit_regular_ = nullptr;
  decltype(&aven_core_regular_window_visit_splits) visit_regular_splits_ =
      nullptr;
  decltype(&aven_core_workspace_transfer_window_tab) transfer_window_tab_ = nullptr;
  decltype(&aven_core_regular_window_select) select_regular_ = nullptr;
  decltype(&aven_core_regular_window_apply) apply_regular_ = nullptr;
  decltype(&aven_core_workspace_hover_modifier) hover_modifier_ = nullptr;
  decltype(&aven_core_workspace_set_hover_modifier) set_hover_modifier_ =
      nullptr;
  decltype(&aven_core_workspace_hover_profile) hover_profile_ = nullptr;
  decltype(&aven_core_workspace_begin_hover_quick_view)
      begin_hover_quick_view_ = nullptr;
  decltype(&aven_core_workspace_resolve_link_presentation_in_window)
      resolve_quick_view_ = nullptr;
  decltype(&aven_core_workspace_begin_quick_view_in_window) begin_quick_view_ =
      nullptr;
  decltype(&aven_core_workspace_request_quick_view_close_in_window)
      request_quick_view_close_ = nullptr;
  decltype(&aven_core_workspace_finish_quick_view_close_in_window)
      finish_quick_view_close_ = nullptr;
  decltype(&aven_core_workspace_discard_quick_view_in_window)
      discard_quick_view_ = nullptr;
  decltype(&aven_core_workspace_promote_quick_view_in_window)
      promote_quick_view_ = nullptr;
  decltype(&aven_core_traffic_control_open) traffic_open_ = nullptr;
  decltype(&aven_core_traffic_control_close) traffic_close_ = nullptr;
  decltype(&aven_core_traffic_control_visit) traffic_visit_ = nullptr;
  decltype(&aven_core_traffic_control_edit) traffic_edit_ = nullptr;
  decltype(&aven_core_traffic_control_save) traffic_save_ = nullptr;
  decltype(&aven_core_workspace_external_destination) external_destination_ =
      nullptr;
  decltype(&aven_core_workspace_external_page) external_page_ = nullptr;
  decltype(&aven_core_workspace_begin_external_glance) begin_external_glance_ =
      nullptr;
#if BUILDFLAG(IS_WIN)
  ContentBlockingCore blocking_core_;
  SiteStylesCore site_styles_core_;
  ProfileSettingsCore profile_settings_core_;
  WebsiteProfilesCore website_profiles_core_;
  LinksSettingsCore links_settings_core_;
#endif
  decltype(&aven_core_browser_update_parse_event) parse_browser_update_ =
      nullptr;
  decltype(&aven_core_workspace_application_quit_stamp)
      application_quit_stamp_ = nullptr;
  decltype(&aven_core_private_window_application_quit_stamp)
      private_application_quit_stamp_ = nullptr;
  decltype(&aven_core_workspace_commit_application_quit)
      commit_application_quit_ = nullptr;
  decltype(&aven_core_private_preview_application_quit_stamp)
      private_preview_quit_stamp_ = nullptr;
  decltype(&aven_core_workspace_shortcut_intent) shortcut_intent_ = nullptr;
  decltype(&aven_core_private_window_shortcut_intent) private_shortcut_intent_ =
      nullptr;
  decltype(&aven_core_normalize_shortcut) normalize_shortcut_ = nullptr;
  decltype(&aven_core_workspace_shortcut_catalog) get_shortcut_catalog_ =
      nullptr;
  decltype(&aven_core_workspace_set_shortcut) set_shortcut_ = nullptr;
  decltype(&aven_core_workspace_visit_shortcuts) visit_shortcuts_ = nullptr;
  decltype(&aven_core_workspace_integrations) integrations_ = nullptr;
  decltype(&aven_core_workspace_get_application_icon) get_application_icon_ = nullptr;
  decltype(&aven_core_workspace_set_application_icon) set_application_icon_ = nullptr;
  decltype(&aven_core_workspace_get_browser_preference)
      get_browser_preference_ = nullptr;
  decltype(&aven_core_workspace_set_browser_preference)
      set_browser_preference_ = nullptr;
  decltype(&aven_core_workspace_visit_search_providers)
      visit_search_providers_ = nullptr;
  decltype(&aven_core_workspace_validate_search_provider)
      validate_search_provider_ = nullptr;
  decltype(&aven_core_workspace_add_search_provider) add_search_provider_ =
      nullptr;
  decltype(&aven_core_workspace_remove_search_provider)
      remove_search_provider_ = nullptr;
  decltype(&aven_core_workspace_mirror_search_preferences)
      mirror_search_preferences_ = nullptr;
  decltype(&aven_core_command_set_native_search) set_native_search_ = nullptr;
  decltype(&aven_core_command_begin_suggestions) begin_suggestions_ = nullptr;
  decltype(&aven_core_command_finish_suggestions) finish_suggestions_ = nullptr;
  decltype(&aven_core_workspace_open_profile_search_settings)
      open_search_settings_ = nullptr;
  decltype(&aven_core_regular_window_create) create_regular_ = nullptr;
  decltype(&aven_core_regular_window_check_navigation_profile)
      check_regular_profile_ = nullptr;
  decltype(&aven_core_regular_window_command_open) open_regular_command_ =
      nullptr;
  decltype(&aven_core_regular_window_close_unloaded_tab)
      close_unloaded_child_tab_ = nullptr;
  decltype(&aven_core_workspace_begin_tab_close_in_window) begin_tab_close_ =
      nullptr;
  decltype(&aven_core_workspace_finish_tab_close_in_window) finish_tab_close_ =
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
  decltype(&aven_core_workspace_resolve_navigation_shortcut_in_window)
      resolve_window_shortcut_ = nullptr;
  decltype(&aven_core_workspace_apply) apply_ = nullptr;
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_workspace_visit_folder_in_window) visit_folder_ = nullptr;
  decltype(&aven_core_workspace_edit_folder_in_window) edit_folder_ = nullptr;
#endif
  decltype(&aven_core_workspace_visit_tab_favicon_in_window) visit_favicon_ =
      nullptr;
  decltype(&aven_core_workspace_update_navigation_favicon) update_favicon_ =
      nullptr;
  decltype(&aven_core_workspace_get_primary_window_placement)
      get_primary_placement_ = nullptr;
  decltype(&aven_core_workspace_set_primary_window_placement)
      set_primary_placement_ = nullptr;
  decltype(&aven_core_workspace_check_navigation_profile) check_profile_ =
      nullptr;
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_extension_destination_allowed)
      extension_destination_allowed_ = nullptr;
  decltype(&aven_core_workspace_restore_page_profile) restore_page_profile_ =
      nullptr;
#endif
  decltype(&aven_core_workspace_open_background_link_in_window)
      open_background_link_ = nullptr;
  decltype(&aven_core_workspace_adopt_renderer_tab_in_window)
      adopt_renderer_tab_ = nullptr;
  decltype(&aven_core_workspace_replace_renderer_tab_for_profile_in_window)
      replace_renderer_tab_ = nullptr;
  decltype(&aven_core_workspace_place_tab_in_window) place_tab_ = nullptr;
  decltype(&aven_core_workspace_visit_placement_folders_in_window)
      placement_folders_ = nullptr;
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
#if BUILDFLAG(IS_WIN)
  decltype(&aven_core_command_visit_decoration1) command_decoration_ = nullptr;
  decltype(&aven_core_command_settings_allowed) command_settings_allowed_ =
      nullptr;
  decltype(&aven_core_command_open_settings) command_open_settings_ = nullptr;
  decltype(&aven_core_command_windows_catalog) command_catalog_ = nullptr;
  decltype(&aven_core_command_is_local) command_local_ = nullptr;
#endif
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

#if BUILDFLAG(IS_WIN)
bool DesktopParts::PrepareWindowlessOwner() {
#if BUILDFLAG(IS_WIN)
  if (ApplicationQuitPending())
    return false;
#endif
  if (windowless_external_)
    return true;
  if (!window_ || !Windows().empty() || external_links_.empty() ||
      regular_generation_ == std::numeric_limits<uint64_t>::max())
    return false;
  const auto generation = ++regular_generation_;
  auto child = CreateWindow(window_->profile_,
                            base::BindOnce(&DesktopParts::RegularClosed,
                                           weak_.GetWeakPtr(), generation));
  child->parts_ = this;
  if (!child->OpenRegularWorkspace(*window_, true) ||
      !child->PrepareWindowlessExternal())
    return false;
  if (!keep_alive_)
    keep_alive_ = std::make_unique<ScopedKeepAlive>(
        KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
  windowless_generation_ = generation;
  windowless_external_ = std::move(child);
  return true;
}

void DesktopParts::PresentWindowlessOwner() {
#if BUILDFLAG(IS_WIN)
  if (ApplicationQuitPending())
    return;
#endif
  if (external_presenting_ || !windowless_external_ || !Windows().empty())
    return;
  external_presenting_ = true;
  const auto generation = windowless_generation_;
  const auto child = windowless_external_;
  const auto request =
      external_links_.empty() ? nullptr : external_links_.front().request;
  regular_windows_.emplace(generation,
                           RegularEntry{child, false, false, {}, true});
  child->ShowExternalRegularWindow(
      *window_,
      base::BindOnce(
          [](base::WeakPtr<DesktopParts> parts, uint64_t generation,
             std::shared_ptr<Desktop::ExternalLinkRequest> request,
             bool ready) {
            if (!parts)
              return;
            parts->external_presenting_ = false;
            const auto entry = parts->regular_windows_.find(generation);
            if (entry == parts->regular_windows_.end()) {
              if (!parts->external_links_.empty() &&
                  parts->external_links_.front().request == request)
                parts->external_links_.pop_front();
              if (parts->windowless_generation_ == generation)
                parts->windowless_external_.reset();
              parts->WakeExternal();
              return;
            }
            if (!ready) {
              parts->retired_regular_windows_.push_back(
                  entry->second.window->weak_.GetWeakPtr());
              parts->regular_windows_.erase(entry);
              if (!parts->external_links_.empty() &&
                  parts->external_links_.front().request == request)
                parts->external_links_.pop_front();
              parts->windowless_external_.reset();
              if (parts->primary_closed_ && parts->regular_windows_.empty())
                parts->keep_alive_.reset();
              chrome::ShowWarningMessageBoxAsync(
                  nullptr, u"Aven",
                  u"Could not open Aven for this link. Open it again.");
            } else {
              entry->second.published = true;
              const auto owner = entry->second.window->weak_.GetWeakPtr();
              parts->windowless_external_.reset();
              owner->SpaceChanged();
              if (!parts || !owner)
                return;
              owner->Update();
              if (!parts)
                return;
            }
            parts->WakeExternal();
          },
          weak_.GetWeakPtr(), generation, request));
}
#endif

void DesktopParts::ShowRegularWindow(Desktop& source,
                                     const std::string& target_tab) {
  bool permitted =
      source.CanOpenRegularWindow() && source.CanFocusAfterSpaceSwitch();
#if BUILDFLAG(IS_WIN)
  if (!target_tab.empty())
    permitted = source.CanOpenManagerWindow();
#endif
  if (source.RegularRestoreBusy() || primary_closed_ || !permitted)
    return;
#if BUILDFLAG(IS_WIN)
  restore_close_primary_.reset();
  if (!source.SupportsMultipleRegularWindows() && !regular_windows_.empty()) {
    auto& entry = regular_windows_.begin()->second;
    if (entry.published && !entry.window->closing_ &&
        entry.window->tab_closes_.empty()) {
      entry.window->ActivateRegularWindow();
    }
    return;
  }
  if (regular_generation_ == std::numeric_limits<uint64_t>::max())
    return;
  const auto generation = ++regular_generation_;
  auto child = CreateWindow(window_->profile_,
                            base::BindOnce(&DesktopParts::RegularClosed,
                                           weak_.GetWeakPtr(), generation));
  child->parts_ = this;
  if (!child->OpenRegularWorkspace(source)) {
    WarnRegularChildOpenFailed();
    return;
  }
  if (!target_tab.empty()) {
    if (!source.swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, target_tab,
                                         child->regular_window_.get()))
      return;
    const auto target =
        source.swift_workspace_->Space({}, child->regular_window_.get());
    child->active_space_id_ = target.space_id;
    child->space_profile_id_ = target.profile_id;
  }
  auto [entry, inserted] = regular_windows_.emplace(
      generation, RegularEntry{std::move(child), false, false, std::nullopt,
                               true, !target_tab.empty()});
  CHECK(inserted);
  entry->second.window->ShowRegularChild(
      source, base::BindOnce(&DesktopParts::NativeRegularReady,
                             weak_.GetWeakPtr(), generation));
#else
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
#endif
}

#if BUILDFLAG(IS_WIN)
void DesktopParts::NativeRegularReady(uint64_t generation, bool ready) {
  const auto found = regular_windows_.find(generation);
  if (found == regular_windows_.end())
    return;
  if (!ready) {
    RegularClosed(generation);
    if (!regular_restore_failed_)
      WarnRegularChildOpenFailed();
    return;
  }
  if (primary_closed_) {
    found->second.window->CloseWindow();
    return;
  }
  if (found->second.restored && !restoring_regular_ &&
      !found->second.published) {
    found->second.window->RequestWindowClose();
    return;
  }
  found->second.published = true;
  WakeExternal();
  if (found->second.restored) {
    RestoreNextRegularWindow();
    return;
  }
  const auto owner = found->second.window->weak_.GetWeakPtr();
  if (found->second.manager_target) {
    // Binding runs after this native-ready callback. Load only afterward,
    // so protected Profiles never initialize before the real owner is ready.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner) {
              if (!owner || owner->closing_)
                return;
              const auto space = owner->swift_workspace_->Space(
                  {}, owner->regular_window_.get());
              const auto pending = owner->PendingProfiles(space);
              if (!pending)
                return;
              owner->LoadWorkspaceProfiles(
                  *pending,
                  base::BindOnce(
                      [](base::WeakPtr<Desktop> owner, std::string error) {
                        if (owner && error.empty() && !owner->closing_)
                          owner->RestoreTabs(true);
                      },
                      owner));
            },
            owner));
  } else {
    owner->OpenCommandBar(true);
  }
  const auto current = regular_windows_.find(generation);
  if (owner && current != regular_windows_.end() &&
      current->second.window.get() == owner.get())
    SaveRegularLayout(*owner);
}
#endif

#if BUILDFLAG(IS_WIN)
class Desktop::NativeDownloadState {
 public:
  NativeDownloadState(base::WeakPtr<Desktop> owner,
                      std::string profile_id,
                      Profile* profile)
      : owner_(std::move(owner)),
        profile_id_(std::move(profile_id)),
        profile_(profile) {
    preferences_.Init(profile_->GetPrefs());
    for (const char* name :
         {prefs::kDownloadDefaultDirectory, prefs::kPromptForDownload}) {
      if (profile_->GetPrefs()->FindPreference(name))
        preferences_.Add(name,
                         base::BindRepeating(&NativeDownloadState::Changed,
                                             weak_.GetWeakPtr()));
    }
    Refresh();
    if (profile_->GetPrefs()->GetInitializationStatus() ==
        PrefService::INITIALIZATION_STATUS_WAITING) {
      profile_->GetPrefs()->AddPrefInitObserver(base::BindOnce(
          [](base::WeakPtr<NativeDownloadState> state, bool) {
            if (state)
              state->Changed();
          },
          weak_.GetWeakPtr()));
    }
  }

  bool MatchesProfile(Profile* profile) const { return profile_ == profile; }

  NativeDownloadSettings Read() {
    Refresh();
    return values_;
  }

  std::u16string SetAsk(uint64_t revision,
                        bool value,
                        base::RepeatingCallback<bool()> may_edit) {
    if (!MayEdit(revision, std::move(may_edit)) || !values_.can_set_ask)
      return u"These download settings changed or cannot be edited. "
             u"Read the current settings and try again.";
    const auto self = weak_.GetWeakPtr();
    profile_->GetPrefs()->SetBoolean(prefs::kPromptForDownload, value);
    if (!self)
      return u"This profile is no longer available.";
    Refresh();
    return values_.loaded && values_.can_set_ask &&
                   values_.ask_download_location == value
               ? std::u16string{}
               : u"Could not change Ask where to save. The current setting "
                 u"is shown; try again.";
  }

  std::u16string SetPath(uint64_t revision,
                         const base::FilePath& path,
                         base::RepeatingCallback<bool()> may_edit) {
    if (!path.IsAbsolute() || !MayEdit(revision, std::move(may_edit)) ||
        !values_.can_choose_folder)
      return u"These download settings changed or cannot be edited. "
             u"Choose the folder again.";
    const auto self = weak_.GetWeakPtr();
    DownloadPrefs::FromBrowserContext(profile_)->SetDownloadPath(path);
    if (!self)
      return u"This profile is no longer available.";
    Refresh();
    return values_.loaded && values_.can_choose_folder &&
                   values_.path == base::WideToUTF16(path.value())
               ? std::u16string{}
               : u"Could not change the download location. The current "
                 u"folder is shown; choose it again.";
  }

 private:
  void Refresh() {
    auto* prefs = profile_->GetPrefs();
    const auto* location =
        prefs->FindPreference(prefs::kDownloadDefaultDirectory);
    const auto* prompt = prefs->FindPreference(prefs::kPromptForDownload);
    const auto initialization = prefs->GetInitializationStatus();
    NativeDownloadSettings next;
    next.profile = profile_id_;
    next.revision = values_.revision;
    next.available = location && prompt &&
                     initialization != PrefService::INITIALIZATION_STATUS_ERROR;
    next.loaded = next.available &&
                  initialization != PrefService::INITIALIZATION_STATUS_WAITING;
    base::FilePath raw_path;
    bool raw_prompt = false;
    if (next.loaded) {
      auto* downloads = DownloadPrefs::FromBrowserContext(profile_);
      next.location_managed = downloads->IsDownloadPathManaged();
      next.prompt_managed = prompt->IsManaged();
      next.location_controlled =
          prefs->ReadOnly() || !location->IsUserModifiable();
      next.prompt_controlled = prefs->ReadOnly() || !prompt->IsUserModifiable();
      next.can_choose_folder =
          !next.location_controlled && !next.location_managed;
      next.can_set_ask = next.can_choose_folder && !next.prompt_controlled;
      // The target determiner suppresses ordinary preference prompting when
      // the location is managed. Preserve the underlying prompt preference.
      raw_prompt = downloads->PromptForDownload();
      next.ask_download_location = !next.location_managed && raw_prompt;
      const auto path = downloads->DownloadPath();
      next.path = base::WideToUTF16(path.value());
      next.folder_name = base::WideToUTF16(path.BaseName().value());
      raw_path = prefs->GetFilePath(prefs::kDownloadDefaultDirectory);
    }
    if (next == values_ && raw_path == raw_path_ && raw_prompt == raw_prompt_)
      return;
    if (next.revision == std::numeric_limits<uint64_t>::max()) {
      next.available = next.loaded = false;
      next.can_choose_folder = next.can_set_ask = false;
    } else {
      ++next.revision;
    }
    values_ = std::move(next);
    raw_path_ = std::move(raw_path);
    raw_prompt_ = raw_prompt;
  }

  bool MayEdit(uint64_t revision, base::RepeatingCallback<bool()> may_edit) {
    Refresh();
    const auto self = weak_.GetWeakPtr();
    if (!owner_ || !values_.loaded || revision != values_.revision ||
        may_edit.is_null() || !may_edit.Run() || !self)
      return false;
    Refresh();
    return owner_ && owner_->NativeDownloadStateFor(profile_id_) == this &&
           values_.loaded && revision == values_.revision;
  }

  void Changed() {
    Refresh();
    // UI refresh is posted; PrefService notification never enters XAML.
    if (owner_) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&Desktop::Update, owner_));
      owner_->NotifyOtherWindowOfWorkspaceChange();
    }
  }

  const base::WeakPtr<Desktop> owner_;
  const std::string profile_id_;
  const raw_ptr<Profile> profile_;
  PrefChangeRegistrar preferences_;
  NativeDownloadSettings values_;
  base::FilePath raw_path_;
  bool raw_prompt_ = false;
  base::WeakPtrFactory<NativeDownloadState> weak_{this};
};

class Desktop::NativeSearchState final : public TemplateURLServiceObserver {
 public:
  NativeSearchState(base::WeakPtr<Desktop> owner,
                    std::string profile_id,
                    Profile* profile)
      : owner_(std::move(owner)),
        profile_id_(std::move(profile_id)),
        profile_(profile),
        service_(TemplateURLServiceFactory::GetForProfile(profile)) {
    if (service_)
      service_->AddObserver(this);
    preferences_.Init(profile_->GetPrefs());
    if (profile_->GetPrefs()->FindPreference(prefs::kSearchSuggestEnabled)) {
      preferences_.Add(prefs::kSearchSuggestEnabled,
                       base::BindRepeating(&NativeSearchState::NativeChanged,
                                           weak_.GetWeakPtr()));
    }
    Refresh();
    if (service_)
      service_->Load();
    ScheduleSync();
  }

  ~NativeSearchState() override {
    if (service_)
      service_->RemoveObserver(this);
  }

  bool MatchesProfile(Profile* profile) const { return profile_ == profile; }

  // Subscribers cancel their pending work and post refreshes; they do not
  // enter UI or retire the state during CallbackList notification.
  base::CallbackListSubscription Subscribe(base::RepeatingClosure changed) {
    return changes_.Add(std::move(changed));
  }

  std::optional<std::vector<std::string>> Resolve(
      uint64_t revision,
      const std::vector<std::string>& texts) {
    Refresh();
    if (!values_.loaded || values_.revision != revision || texts.size() > 6)
      return std::nullopt;
    std::vector<std::string> urls;
    for (const auto& text : texts) {
      if (!base::IsStringUTF8(text) || text.contains('\0'))
        return std::nullopt;
      const auto url = service_->GenerateSearchURLForDefaultSearchProvider(
          base::UTF8ToUTF16(text));
      if (!IsPageURL(url))
        return std::nullopt;
      urls.push_back(url.spec());
    }
    Refresh();
    return values_.revision == revision ? std::optional(std::move(urls))
                                        : std::nullopt;
  }

  GURL SuggestionEndpoint(uint64_t revision, const std::string& query) {
    Refresh();
    if (!values_.loaded || !values_.suggestions ||
        values_.revision != revision || !base::IsStringUTF8(query) ||
        query.contains('\0')) {
      return {};
    }
    const auto* engine = service_->GetDefaultSearchProvider();
    if (!engine)
      return {};
    const GURL url(engine->suggestions_url_ref().ReplaceSearchTerms(
        TemplateURLRef::SearchTermsArgs(base::UTF8ToUTF16(query)),
        service_->search_terms_data()));
    Refresh();
    return values_.revision == revision && url.SchemeIs("https") &&
                   IsPageURL(url)
               ? url
               : GURL();
  }

  NativeSearchSettings Read() {
    const bool changed = Refresh();
    if (changed || (values_.loaded && !values_.keyword.empty() &&
                    last_mirror_attempt_ != values_.revision)) {
      ScheduleSync();
    }
    return values_;
  }

  std::u16string SetEngine(uint64_t revision,
                           const std::u16string& keyword,
                           base::RepeatingCallback<bool()> may_edit) {
    if (!MayEdit(revision, std::move(may_edit)))
      return u"Search settings changed. Select the setting again.";
    if (!values_.can_set_engine || keyword.empty() || keyword.contains(u'\0')) {
      return u"This search engine is unavailable or managed.";
    }
    auto* engine = service_->GetTemplateURLForKeyword(keyword);
    if (!engine || engine->type() != TemplateURL::NORMAL ||
        (engine != service_->GetDefaultSearchProvider() &&
         !service_->CanMakeDefault(engine))) {
      return u"This search engine is unavailable or managed.";
    }
    const auto self = weak_.GetWeakPtr();
    service_->SetUserSelectedDefaultSearchProvider(engine);
    if (!self)
      return u"Settings closed while applying this change. Read the "
             u"current settings when reopening.";
    Refresh();
    if (!values_.loaded || values_.keyword != keyword)
      return u"The search engine did not change. Read the current "
             u"settings and try again.";
    return Mirror();
  }

  std::u16string SetSuggestions(uint64_t revision,
                                bool value,
                                base::RepeatingCallback<bool()> may_edit) {
    if (!MayEdit(revision, std::move(may_edit)))
      return u"Search settings changed. Select the setting again.";
    if (!values_.can_set_suggestions)
      return u"Search suggestions are unavailable or managed.";
    const auto self = weak_.GetWeakPtr();
    profile_->GetPrefs()->SetBoolean(prefs::kSearchSuggestEnabled, value);
    if (!self)
      return u"Settings closed while applying this change. Read the "
             u"current settings when reopening.";
    Refresh();
    if (!values_.loaded || values_.suggestions != value)
      return u"The suggestion setting did not change. Read the "
             u"current settings and try again.";
    return Mirror();
  }

  std::u16string RetryMirror(uint64_t revision,
                             base::RepeatingCallback<bool()> may_edit) {
    if (!MayEdit(revision, std::move(may_edit)))
      return u"Search settings changed. Read the current settings before "
             u"retrying.";
    return Mirror();
  }

 private:
  using Fingerprint = std::tuple<TemplateURLID,
                                 std::string,
                                 std::string,
                                 std::string,
                                 std::string,
                                 std::string,
                                 std::vector<std::string>>;

  bool Refresh() {
    NativeSearchSettings next;
    next.profile = profile_id_;
    next.revision = values_.revision;
    next.mirror_synced = values_.mirror_synced;
    next.mirror_error = values_.mirror_error;
    Fingerprint fingerprint;
    if (service_) {
      next.available = true;
      next.loaded = service_->loaded();
      next.can_set_engine =
          next.loaded && service_->CanDefaultSearchProviderBeModifiedByUser();
      next.engine_controlled = next.loaded && !next.can_set_engine;
      const auto* preference =
          profile_->GetPrefs()->FindPreference(prefs::kSearchSuggestEnabled);
      next.can_set_suggestions =
          next.loaded && preference && preference->IsUserModifiable();
      next.suggestions_controlled =
          preference && !preference->IsUserModifiable();
      next.suggestions = preference && profile_->GetPrefs()->GetBoolean(
                                           prefs::kSearchSuggestEnabled);
      if (const auto* current = service_->GetDefaultSearchProvider()) {
        next.keyword = current->keyword();
        next.name = current->short_name();
        const auto& data = current->data();
        fingerprint = {current->id(),
                       current->sync_guid(),
                       data.url(),
                       data.suggestions_url,
                       data.search_url_post_params,
                       data.suggestions_url_post_params,
                       data.input_encodings};
      }
      if (next.loaded) {
        for (const auto& engine : service_->GetTemplateURLs()) {
          if (engine->type() == TemplateURL::NORMAL) {
            next.engines.push_back(
                {engine->short_name(), engine->keyword(),
                 engine.get() == service_->GetDefaultSearchProvider() ||
                     service_->CanMakeDefault(engine.get())});
          }
        }
      }
    }
    if (next == values_ && fingerprint == fingerprint_)
      return false;
    ++next.revision;
    next.mirror_synced = false;
    next.mirror_error.clear();
    values_ = std::move(next);
    fingerprint_ = std::move(fingerprint);
    if (!changes_posted_) {
      changes_posted_ = true;
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&NativeSearchState::NotifyChanged,
                                    weak_.GetWeakPtr()));
    }
    return true;
  }

  void NotifyChanged() {
    changes_posted_ = false;
    changes_.Notify();
  }

  bool MayEdit(uint64_t revision, base::RepeatingCallback<bool()> may_edit) {
    Refresh();
    const auto self = weak_.GetWeakPtr();
    if (!owner_ || !values_.loaded || revision != values_.revision ||
        may_edit.is_null() || !may_edit.Run() || !self) {
      return false;
    }
    Refresh();
    return owner_ && owner_->NativeSearchStateFor(profile_id_) == this &&
           values_.loaded && revision == values_.revision;
  }

  std::u16string Mirror() {
    Refresh();
    if (!owner_ || owner_->NativeSearchStateFor(profile_id_) != this ||
        !values_.loaded || values_.keyword.empty()) {
      return u"The current search settings are unavailable.";
    }
    const auto self = weak_.GetWeakPtr();
    const auto revision = values_.revision;
    last_mirror_attempt_ = revision;
    auto error = owner_->swift_workspace_->MirrorSearchPreferences(
        profile_id_, values_.keyword, values_.suggestions);
    if (!self)
      return error;
    Refresh();
    if (values_.revision != revision) {
      ScheduleSync();
      Publish();
      return u"Your search settings changed while saving. Read the current "
             u"settings and retry.";
    }
    values_.mirror_error = error;
    values_.mirror_synced = error.empty();
    Publish();
    return error;
  }

  void NativeChanged() {
    if (Refresh())
      ScheduleSync();
  }

  void ScheduleSync() {
    if (sync_posted_)
      return;
    sync_posted_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&NativeSearchState::Sync, weak_.GetWeakPtr()));
  }

  void Sync() {
    sync_posted_ = false;
    Refresh();
    if (values_.loaded && !values_.keyword.empty() &&
        last_mirror_attempt_ != values_.revision) {
      Mirror();
    } else {
      Publish();
    }
  }

  void Publish() {
    if (!owner_)
      return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&Desktop::Update, owner_));
    owner_->NotifyOtherWindowOfWorkspaceChange();
  }

  void OnTemplateURLServiceChanged() override { NativeChanged(); }

  void OnTemplateURLServiceShuttingDown() override {
    service_->RemoveObserver(this);
    service_ = nullptr;
    preferences_.Reset();
    NativeChanged();
  }

  const base::WeakPtr<Desktop> owner_;
  const std::string profile_id_;
  const raw_ptr<Profile> profile_;
  raw_ptr<TemplateURLService> service_;
  PrefChangeRegistrar preferences_;
  NativeSearchSettings values_;
  Fingerprint fingerprint_;
  base::RepeatingClosureList changes_;
  std::optional<uint64_t> last_mirror_attempt_;
  bool sync_posted_ = false;
  bool changes_posted_ = false;
  base::WeakPtrFactory<NativeSearchState> weak_{this};
};
#endif

#if BUILDFLAG(IS_WIN)
bool Desktop::SwiftWorkspace::ProjectNativeSearch(
    AvenCoreCommandBarHandle command,
    const std::string& query,
    const std::string& profile,
    NativeSearchState& state,
    std::optional<uint64_t>& epoch) const {
  const auto snapshot = state.Read();
  const bool new_epoch = !epoch || *epoch != snapshot.revision;
  if (!epoch || !snapshot.loaded) {
    const auto availability = snapshot.available
                                  ? AVEN_NATIVE_SEARCH_LOADING
                                  : AVEN_NATIVE_SEARCH_UNAVAILABLE;
    if (!set_native_search_(command, profile.c_str(), query.c_str(), nullptr,
                            nullptr, 0, availability, snapshot.suggestions,
                            snapshot.revision)) {
      return false;
    }
    epoch = snapshot.revision;
    if (!snapshot.loaded)
      return true;
  }
  struct Projection {
    bool field_only;
    std::vector<std::string> texts;
  } projection{new_epoch, {}};
  // Own every term before resolving destinations or mutating Core.
  visit_(command, &projection,
         [](void* context, int32_t kind, const char* id, const char* title,
            const char*, const char*, int32_t, int32_t) {
           auto& rows = *static_cast<Projection*>(context);
           if ((kind == AVEN_COMMAND_NAVIGATION &&
                std::string_view(id) == AVEN_COMMAND_NATIVE_SEARCH_ID) ||
               (!rows.field_only && kind == AVEN_COMMAND_SUGGESTION)) {
             if (std::ranges::find(rows.texts, title) == rows.texts.end())
               rows.texts.emplace_back(title);
           }
         });
  const auto urls = state.Resolve(snapshot.revision, projection.texts);
  if (!urls) {
    if (state.Read().revision != snapshot.revision)
      return false;
    if (!set_native_search_(command, profile.c_str(), query.c_str(), nullptr,
                            nullptr, 0, AVEN_NATIVE_SEARCH_UNAVAILABLE,
                            snapshot.suggestions, snapshot.revision)) {
      return false;
    }
    epoch = snapshot.revision;
    return true;
  }
  std::vector<const char*> texts;
  std::vector<const char*> addresses;
  for (size_t i = 0; i < urls->size(); ++i) {
    texts.push_back(projection.texts[i].c_str());
    addresses.push_back((*urls)[i].c_str());
  }
  if (!set_native_search_(command, profile.c_str(), query.c_str(),
                          texts.empty() ? nullptr : texts.data(),
                          addresses.empty() ? nullptr : addresses.data(),
                          static_cast<int32_t>(texts.size()),
                          AVEN_NATIVE_SEARCH_READY, snapshot.suggestions,
                          snapshot.revision)) {
    return false;
  }
  epoch = snapshot.revision;
  return state.Read().revision == snapshot.revision;
}
#endif

#if BUILDFLAG(IS_WIN)
class Desktop::RecentTabsSession {
 public:
  RecentTabsSession(SwiftWorkspace& workspace,
                    const RegularWindow* window,
                    bool backward,
                    base::RepeatingCallback<void*(bool)> private_open)
      : workspace_(workspace),
        handle_(
            private_open ? private_open.Run(backward)
            : window
                ? workspace.open_regular_recent_(window->handle.get(), backward)
                : workspace.open_recent_(workspace.workspace_, backward),
            workspace.close_recent_) {}
  bool valid() const { return handle_ != nullptr; }
  bool Advance(bool backward) {
    return workspace_->advance_recent_(handle_.get(), backward) != 0;
  }
  std::vector<RecentTabSnapshot> Rows() const {
    std::vector<RecentTabSnapshot> result;
    workspace_->visit_recent_(
        handle_.get(), &result,
        [](void* context, const char* id, const char* space,
           const char* profile, const char* title, const char* space_title,
           int32_t highlighted) {
          static_cast<std::vector<RecentTabSnapshot>*>(context)->push_back(
              {id, space, profile, base::UTF8ToUTF16(title),
               base::UTF8ToUTF16(space_title), highlighted != 0});
        });
    return result;
  }
  std::string Choice(const std::string& id) const {
    if (id.find('\0') != id.npos)
      return {};
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> value(
        workspace_->choice_recent_(handle_.get(), id.c_str()),
        workspace_->dispose_);
    return value ? value.get() : "";
  }
  bool Remove(const std::string& id) {
    return id.find('\0') == id.npos &&
           workspace_->remove_recent_(handle_.get(), id.c_str()) != 0;
  }

 private:
  const raw_ref<SwiftWorkspace> workspace_;
  std::unique_ptr<void, decltype(&aven_core_recent_tabs_close)> handle_;
};

bool Desktop::SupportsRecentTabs() const {
  return swift_workspace_ && swift_workspace_->SupportsRecentTabs() &&
         (!IsRegularChild() || SupportsMultipleRegularWindows());
}
#if BUILDFLAG(IS_WIN)
bool Desktop::SupportsPinnedGlance() const {
  return parts_ && swift_workspace_ && swift_workspace_->SupportsGlance() &&
         SupportsMultipleRegularWindows();
}

std::vector<SplitShortcutBinding> Desktop::GlanceShortcuts() const {
  std::vector<SplitShortcutBinding> result;
  if (SupportsPinnedGlance())
    swift_workspace_->visit_glance_shortcuts_(
        swift_workspace_->workspace_, &result,
        [](void* context, int32_t action, const char* key, uint64_t modifiers) {
          if (key && base::IsStringUTF8(key))
            static_cast<std::vector<SplitShortcutBinding>*>(context)->push_back(
                {action, base::UTF8ToUTF16(key), modifiers});
        });
  return result;
}

base::RepeatingClosure Desktop::ExternalLinkWake() const {
  return parts_ ? base::BindRepeating(
                      [](base::WeakPtr<DesktopParts> parts) {
                        if (parts)
                          parts->WakeExternal();
                      },
                      parts_->GetWeakPtr())
                : base::RepeatingClosure();
}

void Desktop::ExternalLinkStateChanged() {
  if (parts_)
    parts_->WakeExternal();
}

Desktop::ExternalLinkProgress Desktop::TryOpenExternalLink(
    std::shared_ptr<ExternalLinkRequest> request,
    bool windowless) {
  if (closing_ || !SupportsTrafficControl() ||
      !request->url.SchemeIsHTTPOrHTTPS())
    return ExternalLinkProgress::kRefused;
  if (windowless && !CanStartWindowlessExternal())
    return ExternalLinkProgress::kWaiting;
  if (!windowless &&
      (ApplicationQuitPending() || HasPendingSpaceProfileChange() ||
       regular_restore_busy_ || profile_replacement_ || switching_space_ ||
       !tab_closes_.empty()))
    return ExternalLinkProgress::kWaiting;
  const auto resolved = swift_workspace_->ExternalDestination(
      request->url, request->glance_chord, regular_window_.get());
  if (!resolved)
    return ExternalLinkProgress::kRefused;
  if (!request->destination)
    request->destination = *resolved;
  else if (!request->destination->SameTarget(*resolved))
    return ExternalLinkProgress::kRefused;
  const auto target = *request->destination;
  if (windowless && (!target.glance || !resolved->available))
    return ExternalLinkProgress::kNeedsRegular;
  if (!target.glance) {
    if (!CanReceiveExternalLinks() || !CanTraversePageFocus() ||
        !CanSwitchSpace())
      return ExternalLinkProgress::kWaiting;
    if (!RegularWindowHasForeground()) {
      // Request foreground once. Recheck the owner, draft and destination on
      // the next drain, even when restoration activated the HWND synchronously.
      if (!std::exchange(request->activation_requested, true)) {
        auto wake = ExternalLinkWake();
        ActivateExternalWindow();
        if (wake)
          wake.Run();
      }
      return ExternalLinkProgress::kWaiting;
    }
  }
  if (!target.glance && active_space_id_ != target.space) {
    if (request->switching)
      return ExternalLinkProgress::kRefused;
    request->switching = true;
    SelectSpace(target.space, false);
    return ExternalLinkProgress::kWaiting;
  }
  if (!resolved->available)
    return ExternalLinkProgress::kWaiting;
  std::string profile = target.glance ? target.profile
                                      : swift_workspace_->ExternalPage(
                                            request->url, target, {}, false,
                                            regular_window_.get());
  if (profile.empty() || (!request->navigation_profile.empty() &&
                          request->navigation_profile != profile))
    return ExternalLinkProgress::kRefused;
  request->navigation_profile = profile;
  if (request->loading)
    return ExternalLinkProgress::kWaiting;
  if (!request->load_error.empty())
    return ExternalLinkProgress::kRefused;
  if (!LoadedProfile(profile)) {
    if (request->loaded)
      return ExternalLinkProgress::kRefused;
    request->loading = true;
    LoadWorkspaceProfiles({profile},
                          base::BindOnce(
                              [](base::WeakPtr<Desktop> owner,
                                 std::shared_ptr<ExternalLinkRequest> request,
                                 std::string error) {
                                request->loading = false;
                                request->loaded = true;
                                request->load_error = std::move(error);
                                if (owner)
                                  owner->ExternalLinkStateChanged();
                              },
                              weak_.GetWeakPtr(), request));
    return ExternalLinkProgress::kWaiting;
  }
  if (!target.glance && !windowless && !RegularWindowHasForeground())
    return ExternalLinkProgress::kWaiting;
  if (target.glance && windowless)
    return ShowWindowlessExternalGlance(request->url, profile,
                                        request->glance_chord)
               ? ExternalLinkProgress::kOpened
               : ExternalLinkProgress::kRefused;
  if (target.glance)
    return ShowExternalGlance(request->url, profile, request->glance_chord)
               ? ExternalLinkProgress::kOpened
               : ExternalLinkProgress::kRefused;
  const auto created = swift_workspace_->ExternalPage(
      request->url, target, profile, true, regular_window_.get());
  if (created.empty())
    return ExternalLinkProgress::kRefused;
  const auto weak = weak_.GetWeakPtr();
  RestoreTabs(true);
  if (weak)
    NotifyOtherWindowOfWorkspaceChange();
  return ExternalLinkProgress::kOpened;
}

bool Desktop::CanStartWindowlessExternal() const {
  return parts_ && parts_->IsWindowlessExternalOwner(this) &&
         !HasPendingSpaceProfileChange() && !regular_restore_busy_ &&
         !profile_replacement_ && !switching_space_ && tab_closes_.empty() &&
         !javascript_dialogs::AppModalDialogQueue::GetInstance()
              ->HasActiveDialog();
}
bool Desktop::PrepareWindowlessExternal() {
  return false;
}
void Desktop::ShowExternalRegularWindow(Desktop&,
                                        base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(false);
}
bool Desktop::ShowWindowlessExternalGlance(const GURL&,
                                           const std::string&,
                                           bool) {
  return false;
}

bool Desktop::OwnsExternalActivation() const {
  return RegularWindowHasForeground();
}
bool Desktop::CanActivateExternalWindow() const {
  return !closing_;
}
void Desktop::ActivateExternalWindow() {
  ActivateRegularWindow();
}
bool Desktop::CanReceiveExternalLinks() const {
  return CanTraversePageFocus();
}
bool Desktop::ShowExternalGlance(const GURL&, const std::string&, bool) {
  return false;
}

bool Desktop::SupportsTrafficControl() const {
  return swift_workspace_ && swift_workspace_->SupportsTrafficControl() &&
         (!IsRegularChild() || SupportsMultipleRegularWindows());
}

TrafficControlCallbacks Desktop::TrafficCoreCallbacks() const {
  return SupportsTrafficControl() ? swift_workspace_->TrafficCallbacks()
                                  : TrafficControlCallbacks{};
}

void* Desktop::OpenTrafficControlDraft() const {
  return SupportsTrafficControl()
             ? swift_workspace_->OpenTrafficDraft(regular_window_.get())
             : nullptr;
}

std::string Desktop::PinnedGlanceProfileID() const {
  return IsWorkspaceProfileAccessible(space_profile_id_) ? space_profile_id_
                                                         : std::string();
}

std::unique_ptr<Desktop::PinnedGlanceSession>
Desktop::OpenPinnedGlanceSession() {
  return OpenPinnedGlanceSessionFor(space_profile_id_, false);
}

std::unique_ptr<Desktop::PinnedGlanceSession>
Desktop::OpenExternalGlanceSession(const GURL& url,
                                   const std::string& profile,
                                   bool chord,
                                   bool windowless) {
  return OpenPinnedGlanceSessionFor(profile, false, {}, {}, url, chord,
                                    windowless);
}

std::unique_ptr<Desktop::PinnedGlanceSession>
Desktop::OpenPinnedGlanceSessionFor(const std::string& profile_id,
                                    bool from_glance,
                                    const std::string& source_glance,
                                    const std::string& source_page,
                                    const GURL& external_url,
                                    bool external_chord,
                                    bool external_windowless,
                                    bool global_entry,
                                    const ModifierGlanceRequest* link,
                                    const PinnedGlanceLink* auxiliary) {
  if (!SupportsPinnedGlance() ||
      (global_entry && !CanOpenGlobalGlanceSession()) ||
      (external_windowless &&
       (!external_url.is_valid() || !CanStartWindowlessExternal())) ||
      (!from_glance && !external_url.is_valid() && !external_windowless &&
       !global_entry &&
       (!CanTraversePageFocus() || !parts_->RetainRegisteredWindow(this))))
    return nullptr;
  auto primary = parts_->RetainWorkspaceOwner();
  auto* profile = LoadedProfile(profile_id);
  if (!primary || (from_glance && primary.get() != this) ||
      primary->swift_workspace_ != swift_workspace_ || !profile ||
      !profile->IsRegularProfile() || profile->IsOffTheRecord())
    return nullptr;
  auto profile_alive = ScopedProfileKeepAlive::TryAcquire(
      profile, ProfileKeepAliveOrigin::kBrowserWindow);
  if (!profile_alive)
    return nullptr;
  const auto instance =
      base::ToUpperASCII(base::Uuid::GenerateRandomV4().AsLowercaseString());
  const auto* core = swift_workspace_.get();
  const std::unique_ptr<char, decltype(core->dispose_)> id(
      auxiliary ? core->links_settings_core_.auxiliary_plan_begin(
                      auxiliary->plan.get(), instance.c_str())
      : link    ? core->links_settings_core_.link(
                      core->workspace_,
                      regular_window_ ? regular_window_->handle.get() : nullptr,
                      link->source.tab_id.c_str(), link->source.profile_id.c_str(),
                      link->url.spec().c_str(), link->flags, link->profile.c_str(),
                      instance.c_str())
      : external_url.is_valid()
          ? (core->begin_external_glance_
                 ? core->begin_external_glance_(
                       core->workspace_,
                       regular_window_ ? regular_window_->handle.get()
                                       : nullptr,
                       external_url.spec().c_str(), profile_id.c_str(),
                       instance.c_str(), external_chord)
                 : nullptr)
      : from_glance
          ? core->begin_glance_from_glance_(
                core->workspace_, source_glance.c_str(), source_page.c_str(),
                profile_id.c_str(), instance.c_str())
          : core->begin_glance_(core->workspace_,
                                !global_entry && regular_window_
                                    ? regular_window_->handle.get()
                                    : nullptr,
                                profile_id.c_str(), instance.c_str()),
      core->dispose_);
  if (!id || !base::Uuid::ParseCaseInsensitive(id.get()).is_valid())
    return nullptr;
  struct State {
    std::unique_ptr<ScopedKeepAlive> application;
    std::shared_ptr<Desktop> primary;
    std::unique_ptr<ScopedProfileKeepAlive> profile;
    base::WeakPtr<DesktopParts> parts;
    base::WeakPtr<Desktop> origin;
    raw_ptr<const SwiftWorkspace> workspace;
    std::string id, instance, profile_id, close_token;
    bool retired = false, archived = false, promoted = false;
  };
  auto state = std::make_shared<State>();
  state->application = std::make_unique<ScopedKeepAlive>(
      KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
  state->primary = std::move(primary);
  state->profile = std::move(profile_alive);
  state->parts = parts_->GetWeakPtr();
  state->origin = weak_.GetWeakPtr();
  state->workspace = core;
  state->id = id.get();
  state->instance = instance;
  state->profile_id = profile_id;
  auto session = std::make_unique<PinnedGlanceSession>();
  session->workspace_identity = core->workspace_;
  session->application_quit = base::BindRepeating(
      [](std::shared_ptr<State> state, const ShortcutRouteKey& key) {
        return !state->retired &&
               state->primary->RequestScopedApplicationQuit(key);
      },
      state);
  session->quick_view = auxiliary && auxiliary->quick_view;
  session->profile = profile;
  session->id = state->id;
  session->instance = instance;
  session->profile_id = profile_id;
  session->selected_space = global_entry
                                ? swift_workspace_->Space({}, nullptr).space_id
                                : active_space_id_;
  session->accessible = base::BindRepeating(
      [](const std::shared_ptr<State>& state) {
        return (!state->retired || state->promoted) &&
               state->workspace->ProfileAccessible(state->profile_id);
      },
      state);
#if BUILDFLAG(IS_WIN)
  session->configure_site_styles = base::BindRepeating(
      [](std::shared_ptr<Desktop> primary,
         base::RepeatingCallback<bool()> accessible,
         content::WebContents* page) {
        if (primary)
          primary->ConfigureSiteStylePage(page, std::move(accessible));
      },
      state->primary, session->accessible);
#endif
  for (const auto& row : core->CreateProfiles(profile_id)) {
    if (row.id == profile_id)
      session->profile_title = row.title;
  }
  session->close = base::ScopedClosureRunner(base::BindOnce(
      [](const std::shared_ptr<State>& state) {
        if (state->retired)
          return;
        const auto* core = state->workspace.get();
        const bool closed =
            state->close_token.empty()
                ? core->discard_glance_(core->workspace_, state->id.c_str(),
                                        state->instance.c_str())
                : core->finish_glance_close_(core->workspace_,
                                             state->id.c_str(),
                                             state->instance.c_str(),
                                             state->close_token.c_str(), true);
        if (!closed)
          LOG(ERROR) << "Could not retire the exact Glance Core session";
        state->retired = true;
      },
      state));
  session->resolve = base::BindRepeating(
      [](const std::shared_ptr<State>& state, std::u16string_view input) {
        if (state->retired)
          return GURL();
        const auto text = base::UTF16ToUTF8(input);
        int32_t kind = AVEN_CORE_INVALID_NAVIGATION;
        const auto* core = state->workspace.get();
        const std::unique_ptr<char, decltype(core->dispose_)> address(
            core->resolve_glance_(
                core->workspace_, state->id.c_str(), state->instance.c_str(),
                state->profile_id.c_str(), text.c_str(), &kind),
            core->dispose_);
        const GURL url(address ? address.get() : "");
        return kind != AVEN_CORE_INVALID_NAVIGATION && IsPageURL(url) ? url
                                                                      : GURL();
      },
      state);
  session->permits = base::BindRepeating(
      [](const std::shared_ptr<State>& state, const GURL& url) {
        return !state->retired && IsPageURL(url) &&
               state->workspace->check_glance_(
                   state->workspace->workspace_, state->id.c_str(),
                   state->instance.c_str(), state->profile_id.c_str(),
                   url.spec().c_str()) == AVEN_NAVIGATION_PROFILE_ALLOWED;
      },
      state);
  session->update = base::BindRepeating(
      [](const std::shared_ptr<State>& state, const GURL& url,
         std::u16string_view title, bool ready) {
        const auto text = base::UTF16ToUTF8(title);
        return !state->retired &&
               state->workspace->update_glance_(
                   state->workspace->workspace_, state->id.c_str(),
                   state->instance.c_str(), state->profile_id.c_str(),
                   ready ? url.spec().c_str() : nullptr,
                   ready ? text.c_str() : nullptr, ready) == AVEN_WORKSPACE_OK;
      },
      state);
  session->request_close = base::BindRepeating(
      [](const std::shared_ptr<State>& state) {
        if (state->retired || !state->close_token.empty())
          return std::string();
        const auto* core = state->workspace.get();
        const std::unique_ptr<char, decltype(core->dispose_)> token(
            core->request_glance_close_(core->workspace_, state->id.c_str(),
                                        state->instance.c_str()),
            core->dispose_);
        state->close_token = token ? token.get() : "";
        return state->close_token;
      },
      state);
  session->finish_close = base::BindRepeating(
      [](const std::shared_ptr<State>& state, const std::string& token,
         bool closed) {
        if (state->retired || token.empty() || token != state->close_token ||
            (closed && !state->workspace->ProfileAccessible(state->profile_id)) ||
            !state->workspace->finish_glance_close_(
                state->workspace->workspace_, state->id.c_str(),
                state->instance.c_str(), token.c_str(), closed))
          return false;
        state->close_token.clear();
        state->retired = closed;
        if (closed && state->archived)
          state->primary->NotifyOtherWindowOfWorkspaceChange();
        return true;
      },
      state);
  const auto links = GetLinksSettingsCore();
  if (links) {
    session->revision = base::BindRepeating(
        [](std::shared_ptr<State> state,
           LinksSettingsCore core) -> std::optional<uint64_t> {
          uint64_t revision = 0;
          return !state->retired && state->close_token.empty() &&
                         core.auxiliary_revision(
                             core.workspace, state->id.c_str(),
                             state->instance.c_str(), state->profile_id.c_str(),
                             &revision) == 1
                     ? std::optional(revision)
                     : std::nullopt;
        },
        state, *links);
    session->preview_child = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore core) {
          const std::unique_ptr<char, decltype(core.dispose)> id(
              state->retired
                  ? nullptr
                  : core.auxiliary_child(core.workspace, state->id.c_str(),
                                         state->instance.c_str()),
              core.dispose);
          return id ? std::string(id.get()) : std::string();
        },
        state, *links);
    session->plan_link = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore core,
           const GURL& url, uint32_t flags, uint64_t revision,
           const GURL& source) -> std::shared_ptr<PinnedGlanceLink> {
          if (state->retired || !state->close_token.empty())
            return {};
          int32_t mode = 0;
          void* handle = core.auxiliary_plan(
              core.workspace, state->id.c_str(), state->instance.c_str(),
              state->profile_id.c_str(), revision, source.spec().c_str(),
              url.spec().c_str(), flags, &mode);
          if (!handle && !mode)
            return {};
          auto plan = std::make_shared<PinnedGlanceLink>();
          if (!handle) {
            plan->quick_view = mode == 1;
            plan->valid = base::BindRepeating([] { return false; });
            return plan;
          }
          plan->plan = std::shared_ptr<void>(
              handle, [state, destroy = core.auxiliary_plan_destroy](
                          void* value) { destroy(value); });
          struct Read {
            raw_ptr<PinnedGlanceLink> plan;
            unsigned calls = 0;
            bool valid = true;
          } read{plan.get()};
          const bool accepted = core.auxiliary_plan_visit(
              handle, &read,
              [](void* context, int32_t mode, const char* profile,
                 const char* owner) {
                auto& read = *static_cast<Read*>(context);
                ++read.calls;
                read.valid &= (mode == 1 || mode == 2) && profile && owner;
                read.plan->quick_view = mode == 1;
                read.plan->profile = profile ? profile : "";
                read.plan->owner = owner ? owner : "";
              });
          if (!accepted || read.calls != 1 || !read.valid ||
              !base::Uuid::ParseCaseInsensitive(plan->profile).is_valid() ||
              !base::Uuid::ParseCaseInsensitive(plan->owner).is_valid())
            return {};
          plan->valid = base::BindRepeating(
              [](std::shared_ptr<void> handle, LinksSettingsCore core) {
                return core.auxiliary_plan_visit(
                           handle.get(), nullptr,
                           +[](void*, int32_t, const char*, const char*) {}) ==
                       1;
              },
              plan->plan, core);
          return plan;
        },
        state, *links);
    session->load_link_profile = base::BindRepeating(
        [](std::shared_ptr<State> state, const std::string& profile,
           base::OnceCallback<void(std::string)> done) {
          if (state->retired) {
            std::move(done).Run("The source Glance retired.");
            return;
          }
          state->primary->LoadWorkspaceProfiles({profile}, std::move(done));
        },
        state);
    session->open_link = base::BindRepeating(
        [](std::shared_ptr<State> state,
           std::shared_ptr<PinnedGlanceLink> plan) {
          if (!plan || !plan->valid.Run())
            return std::unique_ptr<PinnedGlanceSession>();
          return state->primary->OpenPinnedGlanceSessionFor(
              plan->profile, true, state->id, state->instance, {}, false, false,
              false, nullptr, plan.get());
        },
        state);

    session->reload_target = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore core,
           const std::string& space) -> std::shared_ptr<PinnedGlanceReload> {
          if (state->retired || !state->close_token.empty())
            return {};
          void* handle = core.reload_plan(
              core.workspace, state->id.c_str(), state->instance.c_str(),
              state->profile_id.c_str(), space.c_str());
          if (!handle)
            return {};
          auto result = std::make_shared<PinnedGlanceReload>();
          result->plan = std::shared_ptr<void>(
              handle, [state, destroy = core.reload_destroy](void* value) {
                destroy(value);
              });
          struct Read {
            raw_ptr<PinnedGlanceReload> value;
            unsigned calls = 0;
            bool valid = true;
          } read{result.get()};
          const bool accepted = core.reload_visit(
              handle, &read,
              +[](void* context, const char* space, const char* profile,
                  const char* title, const char* url, const char* pending) {
                auto& read = *static_cast<Read*>(context);
                ++read.calls;
                read.valid &= space && profile && title && url && pending;
                read.value->space = space ? space : "";
                read.value->profile = profile ? profile : "";
                read.value->title =
                    title ? base::UTF8ToUTF16(title) : std::u16string();
                read.value->pending_tab = pending ? pending : "";
              });
          if (!accepted || read.calls != 1 || !read.valid ||
              !base::Uuid::ParseCaseInsensitive(result->profile).is_valid() ||
              !base::Uuid::ParseCaseInsensitive(result->space).is_valid() ||
              !base::Uuid::ParseCaseInsensitive(result->pending_tab).is_valid())
            return {};
          const auto plan = result->plan;
          const auto target = result->space;
          const auto profile = result->profile;
          const auto pending_id = result->pending_tab;
          auto saved = std::make_shared<std::string>();
          auto custody = std::make_shared<base::ScopedClosureRunner>();
          result->valid = base::BindRepeating(
              [](std::shared_ptr<void> plan, LinksSettingsCore core) {
                return core.reload_visit(
                           plan.get(), nullptr,
                           +[](void*, const char*, const char*, const char*,
                               const char*, const char*) {}) == 1;
              },
              plan, core);
          result->undo = base::BindRepeating(
              [](std::shared_ptr<State> state, std::shared_ptr<void> plan,
                 LinksSettingsCore core,
                 std::shared_ptr<base::ScopedClosureRunner> custody) {
                const bool undone = core.reload_rollback(plan.get()) == 1;
                custody->RunAndReset();
                state->primary->NotifyOtherWindowOfWorkspaceChange();
                return undone;
              },
              state, plan, core, custody);
          result->prepare = base::BindRepeating(
              [](std::shared_ptr<State> state, std::shared_ptr<void> plan,
                 LinksSettingsCore core, std::string target,
                 std::string profile,
                 base::OnceCallback<void(std::shared_ptr<Desktop>, std::string)>
                     done) {
                if (!state->parts || Desktop::ApplicationQuitPending()) {
                  std::move(done).Run({}, "The destination changed.");
                  return;
                }
                std::shared_ptr<Desktop> destination;
                for (const auto& owner : state->parts->Windows()) {
                  if (!owner)
                    continue;
                  auto retained =
                      state->parts->RetainRegisteredWindow(owner.get());
                  if (retained && retained->CanTraversePageFocus() &&
                      retained->RegularBrowsingContainerAvailable()) {
                    destination = std::move(retained);
                    break;
                  }
                }
                if (!destination) {
                  std::move(done).Run({},
                                      "The destination window is unavailable.");
                  return;
                }
                destination->PreparePinnedGlanceDestination(
                    target,
                    base::BindOnce(
                        [](std::shared_ptr<State> state,
                           std::shared_ptr<Desktop> destination,
                           std::shared_ptr<void> plan, LinksSettingsCore core,
                           std::string profile,
                           base::OnceCallback<void(std::shared_ptr<Desktop>,
                                                   std::string)> done,
                           std::string error) {
                          if (!error.empty() || !state->parts ||
                              Desktop::ApplicationQuitPending() ||
                              state->parts->RetainRegisteredWindow(
                                  destination.get()) != destination ||
                              core.reload_visit(
                                  plan.get(), nullptr,
                                  +[](void*, const char*, const char*,
                                      const char*, const char*,
                                      const char*) {}) != 1) {
                            std::move(done).Run(
                                {}, error.empty()
                                        ? "The destination or profile changed."
                                        : error);
                            return;
                          }
                          const std::vector<std::string> pending =
                              destination->LoadedProfile(profile)
                                  ? std::vector<std::string>{}
                                  : std::vector<std::string>{profile};
                          destination->LoadWorkspaceProfiles(
                              pending,
                              base::BindOnce(
                                  [](std::shared_ptr<State> state,
                                     std::shared_ptr<Desktop> destination,
                                     std::shared_ptr<void> plan,
                                     LinksSettingsCore core,
                                     std::string profile,
                                     base::OnceCallback<void(
                                         std::shared_ptr<Desktop>, std::string)>
                                         done,
                                     std::string error) {
                                    auto* loaded =
                                        destination->LoadedProfile(profile);
                                    if (!error.empty() || !state->parts ||
                                        Desktop::ApplicationQuitPending() ||
                                        state->parts->RetainRegisteredWindow(
                                            destination.get()) != destination ||
                                        !loaded || loaded->ShutdownStarted() ||
                                        !loaded->IsRegularProfile() ||
                                        loaded->IsOffTheRecord() ||
                                        core.reload_visit(
                                            plan.get(), nullptr,
                                            +[](void*, const char*, const char*,
                                                const char*, const char*,
                                                const char*) {}) != 1) {
                                      std::move(done).Run(
                                          {}, error.empty()
                                                  ? "The mapped destination "
                                                    "profile changed."
                                                  : error);
                                      return;
                                    }
                                    std::move(done).Run(destination, {});
                                  },
                                  state, destination, plan, core, profile,
                                  std::move(done)));
                        },
                        state, destination, plan, core, profile,
                        std::move(done)));
              },
              state, plan, core, target, profile);
          result->save = base::BindRepeating(
              [](std::shared_ptr<State> state, std::shared_ptr<void> plan,
                 LinksSettingsCore core, std::shared_ptr<std::string> saved,
                 std::shared_ptr<base::ScopedClosureRunner> custody,
                 std::string pending_id, std::shared_ptr<Desktop> destination)
                  -> std::pair<std::string, std::u16string> {
                if (!state->parts || !destination ||
                    Desktop::ApplicationQuitPending() ||
                    state->parts->RetainRegisteredWindow(destination.get()) !=
                        destination ||
                    !destination->CanTraversePageFocus())
                  return {{}, u"The destination window changed."};
                if (*custody || destination->HasPendingTabRestore(pending_id))
                  return {{}, u"This tab is already being prepared."};
                auto adoption =
                    destination->AcquirePinnedGlanceAdoption(pending_id);
                if (!adoption ||
                    !destination->restoring_tab_ids_.insert(pending_id).second)
                  return {{},
                          u"Could not reserve the new tab. The source was kept "
                          u"open."};
                *custody = base::ScopedClosureRunner(base::BindOnce(
                    [](std::shared_ptr<Desktop> owner, std::string id,
                       base::ScopedClosureRunner adoption) {
                      owner->restoring_tab_ids_.erase(id);
                      adoption.RunAndReset();
                    },
                    destination, pending_id, std::move(adoption)));
                char* message = nullptr;
                const std::unique_ptr<char, decltype(core.dispose)> id(
                    core.reload_save(
                        plan.get(),
                        destination->regular_window_
                            ? destination->regular_window_->handle.get()
                            : nullptr,
                        &message),
                    core.dispose);
                const std::unique_ptr<char, decltype(core.dispose)> error(
                    message, core.dispose);
                if (!id || id.get() != pending_id) {
                  if (id)
                    core.reload_rollback(plan.get());
                  custody->RunAndReset();
                  return {{},
                          error ? base::UTF8ToUTF16(error.get())
                                : u"Could not save the new tab. The source was "
                                  u"kept open."};
                }
                *saved = id.get();
                return {*saved, {}};
              },
              state, plan, core, saved, custody, pending_id);
          result->publish = base::BindRepeating(
              [](std::shared_ptr<State> state, std::shared_ptr<void> plan,
                 LinksSettingsCore core, std::string target,
                 std::string profile, std::shared_ptr<std::string> saved,
                 std::shared_ptr<base::ScopedClosureRunner> custody,
                 std::shared_ptr<Desktop> destination) {
                if (!state->retired || state->promoted || !state->parts ||
                    !destination || Desktop::ApplicationQuitPending() ||
                    state->parts->RetainRegisteredWindow(destination.get()) !=
                        destination ||
                    !destination->CanTraversePageFocus() ||
                    !destination->RegularBrowsingContainerAvailable() ||
                    saved->empty())
                  return false;
                const auto space = state->workspace->Space(
                    target, destination->regular_window_.get());
                const auto tab = std::ranges::find(space.tabs, *saved,
                                                   &WorkspaceSpace::Tab::id);
                if (space.space_id != target || tab == space.tabs.end() ||
                    tab->profile_id != profile ||
                    !destination->LoadedProfile(profile) ||
                    !tab->pending_web_navigation ||
                    core.reload_ready(plan.get()) != 1)
                  return false;
                // Prepare already loaded every destination profile. The normal
                // empty profile-load path completes synchronously and retains
                // Space guards.
                const auto pending = destination->PendingProfiles(space);
                if (!pending || !pending->empty())
                  return false;
                custody->RunAndReset();
                destination->SelectSpace(target, false);
                if (destination->active_space_id_ != target ||
                    !destination->CanTraversePageFocus() ||
                    !destination->swift_workspace_->Select(
                        AVEN_WORKSPACE_SELECT_TAB, *saved,
                        destination->regular_window_.get()))
                  return false;
                const auto selected = state->workspace->Space(
                    target, destination->regular_window_.get());
                destination->RestoreSpace(selected, false);
                destination->NotifyOtherWindowOfWorkspaceChange();
                if (!destination->RegularBrowsingContainerAvailable())
                  return false;
                destination->ActivateRegularWindow();
                destination->FocusActive(true);
                return true;
              },
              state, plan, core, target, profile, saved, custody);
          return result;
        },
        state, *links);
  }
  if (const auto archive = GetGlanceArchiveCore()) {
    session->touch = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore links) {
          if (!state->retired && state->close_token.empty())
            links.touch(links.workspace, state->id.c_str(),
                        state->instance.c_str(), state->profile_id.c_str(),
                        base::Time::Now().InSecondsFSinceUnixEpoch());
        },
        state, *archive);
    session->can_archive = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore links) {
          return !state->retired && state->close_token.empty() &&
                 links.can_archive(
                     links.workspace, state->id.c_str(),
                     state->instance.c_str(), state->profile_id.c_str(),
                     base::Time::Now().InSecondsFSinceUnixEpoch()) == 1;
        },
        state, *archive);
    session->archive = base::BindRepeating(
        [](std::shared_ptr<State> state, LinksSettingsCore links,
           const std::string& token, const GURL& url,
           std::u16string_view title) {
          if (state->retired || token.empty() || token != state->close_token)
            return std::u16string(u"This Glance changed. It was kept open.");
          char* message = nullptr;
          const auto label = base::UTF16ToUTF8(title);
          const auto result = links.archive(
              links.workspace, state->id.c_str(), state->instance.c_str(),
              state->profile_id.c_str(), token.c_str(), url.spec().c_str(),
              label.c_str(), base::Time::Now().InSecondsFSinceUnixEpoch(),
              &message);
          const std::unique_ptr<char, decltype(links.dispose)> error(
              message, links.dispose);
          if (result == AVEN_WORKSPACE_OK)
            state->archived = true;
          return result == AVEN_WORKSPACE_OK ? std::u16string()
                 : error ? base::UTF8ToUTF16(error.get())
                         : std::u16string(
                               u"Could not archive this Glance. Its page was "
                               u"kept open.");
        },
        state, *archive);
  }
  if (session->quick_view)
    session->configure_site_styles.Reset();
  session->browser_shortcuts = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         int32_t scope) -> std::optional<std::vector<BrowserShortcutBinding>> {
        return state->retired ? std::nullopt
                              : state->primary->BrowserShortcuts(scope);
      },
      state);
  session->shortcuts = base::BindRepeating(
      [](const std::shared_ptr<State>& state) {
        return state->retired ? std::vector<SplitShortcutBinding>()
                              : state->primary->GlanceShortcuts();
      },
      state);
  session->new_glance = base::BindRepeating(
      [](const std::shared_ptr<State>& state) {
        return state->retired
                   ? nullptr
                   : state->primary->OpenPinnedGlanceSessionFor(
                         state->profile_id, true, state->id, state->instance);
      },
      state);
  session->create_destination = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         const GlanceDestinationSource& source,
         base::OnceCallback<void(bool)> ready) {
        if (state->retired || !state->parts) {
          std::move(ready).Run(false);
        } else if (!state->parts->Windows().empty()) {
          std::move(ready).Run(true);
        } else {
          state->parts->ShowGlanceDestination(source, std::move(ready));
        }
      },
      state);
  session->reopen_destination = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         const PinnedGlancePromotion& intent,
         const GlanceDestinationSource& source,
         base::OnceCallback<void(bool)> ready) {
        if (!state->parts || !intent.destination ||
            intent.destination->swift_workspace_ != state->workspace) {
          std::move(ready).Run(false);
          return;
        }
        state->parts->ReopenGlanceDestination(intent.destination, source,
                                              std::move(ready));
      },
      state);
  const auto prepare = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         const std::string& space) -> std::optional<PinnedGlancePromotion> {
        if (state->retired || !state->parts ||
            !base::Uuid::ParseCaseInsensitive(space).is_valid())
          return std::nullopt;
        auto owners = state->parts->Windows();
        if (state->origin) {
          const auto found = std::ranges::find(owners, state->origin.get(),
                                               &base::WeakPtr<Desktop>::get);
          if (found != owners.end())
            std::rotate(owners.begin(), found, found + 1);
        }
        const auto* core = state->workspace.get();
        std::optional<PinnedGlancePromotion> minimized;
        for (const auto& owner : owners) {
          if (!owner || owner->swift_workspace_ != core ||
              !owner->CanTraversePageFocus())
            continue;
          const bool available = owner->RegularBrowsingContainerAvailable();
          if (!available &&
              (minimized || !owner->CanRestoreGlanceDestination()))
            continue;
          PinnedGlancePromotion intent;
          intent.destination =
              state->parts->RetainRegisteredWindow(owner.get());
          intent.space = space;
          if (!intent.destination)
            continue;
          int32_t status = AVEN_WORKSPACE_INVALID;
          char* message = nullptr;
          const std::unique_ptr<char, decltype(core->dispose_)> url(
              core->prepare_glance_(
                  core->workspace_,
                  owner->regular_window_ ? owner->regular_window_->handle.get()
                                         : nullptr,
                  state->id.c_str(), state->instance.c_str(),
                  state->profile_id.c_str(), space.c_str(),
                  &intent.workspace_revision, &intent.rows_revision,
                  &intent.navigation_revision, &status, &message),
              core->dispose_);
          const std::unique_ptr<char, decltype(core->dispose_)> error(
              message, core->dispose_);
          if (status == AVEN_WORKSPACE_OK && url &&
              IsPageURL(GURL(url.get()))) {
            intent.url = url.get();
            if (available)
              return intent;
            minimized = std::move(intent);
          }
        }
        return minimized;
      },
      state);
  session->prepare = prepare;
  session->targets = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         const decltype(PinnedGlanceSession::prepare)& prepare) {
        std::vector<PinnedGlanceTarget> result;
        if (state->retired)
          return result;
        const auto* core = state->workspace.get();
        for (const auto& row : core->Spaces(nullptr)) {
          bool enabled = prepare.Run(row.id).has_value();
          const auto links = state->workspace->GetLinksSettingsCore();
          if (!enabled && links.complete()) {
            void* reload = links.reload_plan(
                links.workspace, state->id.c_str(), state->instance.c_str(),
                state->profile_id.c_str(), row.id.c_str());
            enabled = reload != nullptr;
            if (reload)
              links.reload_destroy(reload);
          }
          if (!enabled && state->parts && state->parts->Windows().empty()) {
            uint64_t workspace = 0, rows = 0, navigation = 0;
            int32_t status = AVEN_WORKSPACE_INVALID;
            char* message = nullptr;
            const std::unique_ptr<char, decltype(core->dispose_)> url(
                core->prepare_glance_(
                    core->workspace_, nullptr, state->id.c_str(),
                    state->instance.c_str(), state->profile_id.c_str(),
                    row.id.c_str(), &workspace, &rows, &navigation, &status,
                    &message),
                core->dispose_);
            const std::unique_ptr<char, decltype(core->dispose_)> error(
                message, core->dispose_);
            enabled = status == AVEN_WORKSPACE_OK && url &&
                      IsPageURL(GURL(url.get()));
          }
          result.push_back({row.id, row.title, enabled});
        }
        return result;
      },
      state, prepare);
  session->commit = base::BindRepeating(
      [](const std::shared_ptr<State>& state,
         const PinnedGlancePromotion& intent)
          -> std::pair<std::string, std::u16string> {
        const auto owner = intent.destination;
        if (state->retired || !state->parts || !owner ||
            state->parts->RetainRegisteredWindow(owner.get()) != owner ||
            owner->swift_workspace_ != state->workspace ||
            !owner->CanTraversePageFocus() ||
            !owner->RegularBrowsingContainerAvailable())
          return {{}, u"The destination window changed. Try again."};
        const auto* core = state->workspace.get();
        int32_t status = AVEN_WORKSPACE_INVALID;
        char* message = nullptr;
        const std::unique_ptr<char, decltype(core->dispose_)> tab(
            core->commit_glance_(
                core->workspace_,
                owner->regular_window_ ? owner->regular_window_->handle.get()
                                       : nullptr,
                state->id.c_str(), state->instance.c_str(),
                state->profile_id.c_str(), intent.space.c_str(),
                intent.url.c_str(), intent.workspace_revision,
                intent.rows_revision, intent.navigation_revision, &status,
                &message),
            core->dispose_);
        const std::unique_ptr<char, decltype(core->dispose_)> error(
            message, core->dispose_);
        if (status != AVEN_WORKSPACE_OK || !tab || tab.get() != state->id)
          return {{},
                  error ? base::UTF8ToUTF16(error.get())
                        : u"Could not save this Glance as a tab."};
        state->promoted = true;
        state->retired = true;
        return {tab.get(), {}};
      },
      state);
  return session;
}
#endif

std::vector<RecentTabsBinding> Desktop::RecentTabsBindings(
    uint64_t held) const {
  return SupportsRecentTabs() ? swift_workspace_->RecentBindings(held)
                              : std::vector<RecentTabsBinding>{};
}
bool Desktop::BeginRecentTabs(
    bool backward,
    base::RepeatingCallback<void*(bool)> private_open) {
  if (!SupportsRecentTabs() || recent_tabs_ || !CanTraversePageFocus())
    return false;
  auto session = std::make_unique<RecentTabsSession>(
      *swift_workspace_, regular_window_.get(), backward,
      std::move(private_open));
  if (!session->valid() || session->Rows().empty())
    return false;
  ++recent_tabs_generation_;
  recent_tabs_ = std::move(session);
  return true;
}
bool Desktop::AdvanceRecentTabs(bool backward) {
  return recent_tabs_ && recent_tabs_->Advance(backward);
}
std::vector<RecentTabSnapshot> Desktop::RecentTabsRows() const {
  return recent_tabs_ ? recent_tabs_->Rows() : std::vector<RecentTabSnapshot>{};
}
std::string Desktop::RecentTabsChoice(const std::string& id) const {
  return recent_tabs_ ? recent_tabs_->Choice(id) : std::string{};
}
bool Desktop::RemoveRecentClosedTab(const std::string& id) {
  return recent_tabs_ && recent_tabs_->Remove(id);
}

base::OnceClosure Desktop::PrepareRecentTabSelection(
    std::string id,
    std::string space,
    std::string profile,
    base::RepeatingCallback<bool(bool)> may_finish,
    base::OnceCallback<void(std::u16string)> done) {
  if (!SupportsRecentTabs() || !CanSwitchSpace()) {
    return base::BindOnce(std::move(done),
                          u"The recent tab is no longer available.");
  }
  const auto origin = swift_workspace_->Space({}, regular_window_.get());
  auto target = swift_workspace_->Space(space, regular_window_.get());
  const auto tab = std::ranges::find(target.tabs, id, &WorkspaceSpace::Tab::id);
  const auto pending = PendingProfiles(target);
  if (tab == target.tabs.end() || tab->profile_id != profile || !pending) {
    return base::BindOnce(std::move(done),
                          u"This recent tab's profile is unavailable.");
  }
  const GURL address = tab->url;
  const auto selected = [](const WorkspaceSpace& value) {
    const auto item =
        std::ranges::find(value.tabs, true, &WorkspaceSpace::Tab::selected);
    return item == value.tabs.end() ? std::string{} : item->id;
  };
  const auto original_tab = selected(origin);
  auto complete = base::BindOnce(
      [](base::WeakPtr<Desktop> owner, std::string id, std::string space,
         std::string profile, GURL address, std::string original_space,
         std::string original_tab,
         base::RepeatingCallback<bool(bool)> may_finish,
         base::OnceCallback<void(std::u16string)> done, std::string error) {
        if (!owner || !may_finish.Run(false))
          return;
        const auto current =
            owner->swift_workspace_->Space({}, owner->regular_window_.get());
        const auto current_tab = std::ranges::find(
            current.tabs, true, &WorkspaceSpace::Tab::selected);
        if (!owner->CanSwitchSpace() || current.space_id != original_space ||
            (current_tab == current.tabs.end()
                 ? std::string{}
                 : current_tab->id) != original_tab)
          return;
        const auto target =
            owner->swift_workspace_->Space(space, owner->regular_window_.get());
        const auto tab =
            std::ranges::find(target.tabs, id, &WorkspaceSpace::Tab::id);
        const auto pending = owner->PendingProfiles(target);
        if (!error.empty() || tab == target.tabs.end() ||
            tab->profile_id != profile || tab->url != address || !pending ||
            !pending->empty()) {
          std::move(done).Run(
              u"Could not open this recent tab's browser profile.");
          return;
        }
        if (!owner->swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, id,
                                             owner->regular_window_.get())) {
          std::move(done).Run(u"Could not save this recent-tab selection.");
          return;
        }
        const auto still_selected = [&] {
          if (!owner || !may_finish.Run(true) || !owner->CanSwitchSpace())
            return false;
          const auto selected =
              owner->swift_workspace_->Space({}, owner->regular_window_.get());
          return selected.space_id == space &&
                 std::ranges::any_of(selected.tabs, [&](const auto& row) {
                   return row.id == id && row.selected &&
                          row.profile_id == profile && row.url == address;
                 });
        };
        if (!still_selected())
          return;
        owner->DismissFind(false);
        if (!still_selected())
          return;
        owner->RestoreSpace(
            owner->swift_workspace_->Space({}, owner->regular_window_.get()),
            false);
        if (!still_selected())
          return;
        owner->NotifyOtherWindowOfWorkspaceChange();
        if (still_selected())
          std::move(done).Run({});
      },
      weak_.GetWeakPtr(), std::move(id), std::move(space), std::move(profile),
      address, origin.space_id, original_tab, may_finish, std::move(done));
  return base::BindOnce(
      [](base::WeakPtr<Desktop> owner, std::string expected_space,
         std::string expected_tab, std::vector<std::string> pending,
         base::RepeatingCallback<bool(bool)> may_finish,
         WorkspaceReady complete) {
        if (!owner || !may_finish.Run(false) || !owner->CanSwitchSpace())
          return;
        const auto origin =
            owner->swift_workspace_->Space({}, owner->regular_window_.get());
        const auto selected = std::ranges::find(origin.tabs, true,
                                                &WorkspaceSpace::Tab::selected);
        if (origin.space_id != expected_space ||
            (selected == origin.tabs.end() ? std::string{} : selected->id) !=
                expected_tab)
          return;
        owner->LoadWorkspaceProfiles(std::move(pending), std::move(complete));
      },
      weak_.GetWeakPtr(), origin.space_id, original_tab, *pending,
      std::move(may_finish), std::move(complete));
}
#endif

class Desktop::CommandSession {
 public:
  CommandSession(SwiftWorkspace& workspace,
                 Desktop& desktop,
                 bool new_tab,
                 base::RepeatingClosure update,
                 [[maybe_unused]] bool adding_split = false)
      : workspace_(workspace),
        desktop_(desktop),
        new_tab_(new_tab),
        adding_split_(adding_split),
        update_(std::move(update)),
        command_(adding_split && workspace.SupportsRegularSplitActions()
                     ? workspace.open_split_command_(
                           workspace.workspace_,
                           desktop.regular_window_
                               ? desktop.regular_window_->handle.get()
                               : nullptr)
                     : workspace.OpenCommand(!new_tab,
                                             desktop.regular_window_.get()),
                 workspace.close_command_) {
    const auto source = workspace.Space({}, desktop.regular_window_.get());
    if (adding_split || workspace.SupportsRegularSplitActions()) {
      const auto selected =
          std::ranges::find(source.tabs, true, &WorkspaceSpace::Tab::selected);
      if (selected != source.tabs.end()) {
        if (adding_split) {
          split_source_ =
              desktop.PrepareRegularSplit(AVEN_SPLIT_OPEN, selected->id, "");
        } else {
          // The normal command bar is already open. Capture its original
          // documents now and validate the chosen destination at submission.
          RegularSplitIntent origin;
          origin.operation = AVEN_SPLIT_OPEN;
          origin.selected = origin.target = selected->id;
          origin.space = source.space_id;
          if (desktop.CaptureRegularSplitSources(origin))
            split_source_ = std::move(origin);
        }
      }
    }
#if BUILDFLAG(IS_WIN)
    native_profile_ = source.profile_id;
    if (!new_tab) {
      for (const auto& tab : source.tabs) {
        if (tab.selected) {
          native_profile_ = tab.profile_id;
          query_ = tab.url.spec();
        }
      }
    }
#endif
  }

  bool valid() const {
    if (adding_split_ && !split_source_)
      return false;
    return !!command_;
  }
  bool new_tab() const { return new_tab_; }
  struct SplitDestination {
    int32_t kind = AVEN_COMMAND_NONE;
    std::string value, url, profile, query, provider;
    uint64_t rows = 0, context = 0;
    bool operator==(const SplitDestination&) const = default;
  };
  struct PreparedSplit {
    SplitDestination destination;
    RegularSplitIntent source;
  };

  base::WeakPtr<CommandSession> GetWeakPtr() { return weak_.GetWeakPtr(); }
  bool BeginSplitLoad() {
    if (split_loading_)
      return false;
    split_loading_ = true;
    update_.Run();
    return true;
  }
  void EndSplitLoad() { split_loading_ = false; }

  std::optional<PreparedSplit> PrepareSplit(std::optional<size_t> index,
                                            bool provider_only) {
    if (!command_ || !split_source_ ||
        !workspace_->SupportsRegularSplitActions() ||
        !desktop_->MatchesRegularSplitSources(*split_source_))
      return std::nullopt;
#if BUILDFLAG(IS_WIN)
    if (workspace_->SupportsNativeSearch()) {
      const auto epoch = native_epoch_;
      if (!PrepareNative() || !epoch || epoch != native_epoch_) {
        PostNativeUpdate();
        return std::nullopt;
      }
    }
#endif
    struct Projection {
      int count = 0;
      bool valid = true;
      SplitDestination value;
    } projection;
    const auto prepared = workspace_->prepare_split_submission_(
        command_.get(), index ? static_cast<int64_t>(*index) : -1,
        provider_only, &projection,
        [](void* context, int32_t kind, const char* value, const char* url,
           const char* profile, uint64_t rows, uint64_t revision,
           const char* query, const char* provider) {
          auto& output = *static_cast<Projection*>(context);
          ++output.count;
          if (!value || !url || !profile || !query || !provider ||
              !base::IsStringUTF8(value) || !base::IsStringUTF8(url) ||
              !base::IsStringUTF8(profile) || !base::IsStringUTF8(query) ||
              !base::IsStringUTF8(provider)) {
            output.valid = false;
            return;
          }
          output.value = {kind,  value,    url,  profile,
                          query, provider, rows, revision};
        });
    if (prepared != 1 || !projection.valid || projection.count != 1)
      return std::nullopt;
    auto& destination = projection.value;
    if (destination.kind == AVEN_COMMAND_USE_PROVIDER) {
      if (destination.value.empty() || !destination.profile.empty() ||
          !destination.url.empty())
        return std::nullopt;
    } else if ((destination.kind != AVEN_COMMAND_NAVIGATE &&
                destination.kind != AVEN_COMMAND_SELECT_TAB) ||
               destination.value.empty() || destination.profile.empty() ||
               !IsPageURL(GURL(destination.url)) ||
               (destination.kind == AVEN_COMMAND_NAVIGATE &&
                destination.value != destination.url)) {
      return std::nullopt;
    }
    auto source = *split_source_;
    if (destination.kind == AVEN_COMMAND_SELECT_TAB)
      source.target = destination.value;
    if (!desktop_->CaptureRegularSplitSources(source))
      return std::nullopt;
    return PreparedSplit{std::move(destination), std::move(source)};
  }

  void Edit(std::u16string_view query) {
    std::string text;
    if (!base::UTF16ToUTF8(query.data(), query.size(), &text) ||
        text.contains('\0'))
      text.clear();
#if BUILDFLAG(IS_WIN)
    query_ = text;
    CancelSuggestions();
    suggestions_attempted_ = false;
#endif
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
#if BUILDFLAG(IS_WIN)
    CancelSuggestions();
    suggestions_attempted_ = false;
#endif
    workspace_->clear_provider_(command_.get());
    RequestHistory();
  }

  bool HistoryUnavailable() const {
    return workspace_->history_unavailable_(command_.get()) != 0;
  }

  // Only the native owner knows when a promoted tab belongs to a different
  // window. Keep the row visible and the Core cursor on the usable action.
  void SelectAvailableDefault(std::vector<CommandRow>& rows) {
    if (rows.empty() || !rows.front().selected || rows.front().enabled ||
        rows.front().type != CommandRowType::kOpenTab)
      return;
    auto navigation =
        std::ranges::find(rows, CommandRowType::kNavigation, &CommandRow::type);
    if (navigation == rows.end() || !navigation->enabled)
      return;
    Move(static_cast<int>(navigation - rows.begin()));
    rows.front().selected = false;
    navigation->selected = true;
  }

  std::vector<CommandRow> Rows() {
    if (split_loading_)
      return {{u"Opening browser profile…",
               {},
               {},
               false,
               false,
               CommandRowType::kNavigation}};
#if BUILDFLAG(IS_WIN)
    if (!LocalCommands()) {
      if (!PrepareNative())
        return {};
      ScheduleSuggestions();
    }
#endif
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
#if BUILDFLAG(IS_WIN)
            case AVEN_COMMAND_ACTION:
              type = CommandRowType::kAction;
              break;
            case AVEN_COMMAND_BROWSE:
              type = CommandRowType::kBrowse;
              break;
            case AVEN_COMMAND_SUGGESTION:
              type = CommandRowType::kSuggestion;
              break;
#endif
          }
          std::u16string label = base::UTF8ToUTF16(action);
          if (type == CommandRowType::kOpenTab && !desktop->OwnsTab(id)) {
            if (desktop->TabInOtherWindow(id)) {
              label = u"In another window";
              enabled = false;
            } else if (desktop->IsRegularChild() &&
                       !desktop->CanSelectSavedRegularTab(id)) {
              label = u"Unavailable in this window";
              enabled = false;
            }
          }
          rows.push_back({base::UTF8ToUTF16(title), base::UTF8ToUTF16(detail),
                          std::move(label), selected != 0, enabled != 0, type});
#if BUILDFLAG(IS_WIN)
          rows.back().id = id;
#endif
        });
    SelectAvailableDefault(projection.rows);
#if BUILDFLAG(IS_WIN)
    size_t copied = 0;
    for (size_t i = 0; i < projection.rows.size(); ++i) {
      auto data = ReadCommandDecoration(workspace_->command_decoration_,
                                        command_.get(), i);
      if (data) {
        if (data->saved.size() > (64 << 20) - copied)
          data->saved.clear();
        copied += data->saved.size();
        projection.rows[i].decoration = std::move(data);
      }
    }
#endif
    return std::move(projection.rows);
  }

#if BUILDFLAG(IS_WIN)
  void ConfigureCatalog(int32_t capabilities) {
    if (!adding_split_ && workspace_->command_catalog_ &&
        workspace_->command_local_)
      workspace_->command_catalog_(command_.get(), capabilities);
  }

  bool LocalCommands() const {
    return workspace_->command_local_ &&
           workspace_->command_local_(command_.get());
  }

  bool SupportsDecoration() const { return workspace_->command_decoration_; }

  std::optional<CommandDecoration> ProviderDecoration() const {
    return ReadCommandDecoration(workspace_->command_decoration_,
                                 command_.get(), -1);
  }
#endif

  std::pair<int32_t, std::string> Submit(std::optional<size_t> index,
                                         bool provider_only,
                                         bool split = false) {
    if (split_loading_)
      return {AVEN_COMMAND_NONE, {}};
    if (split && (!split_source_ ||
                  !desktop_->MatchesRegularSplitSources(*split_source_)))
      return {AVEN_SPLIT_COMMAND_NONE, {}};
#if BUILDFLAG(IS_WIN)
    if (!LocalCommands() && workspace_->SupportsNativeSearch()) {
      const auto epoch = native_epoch_;
      if (!PrepareNative() || !epoch || epoch != native_epoch_) {
        PostNativeUpdate();
        return {AVEN_COMMAND_NONE, {}};
      }
    }
#endif
    int32_t kind = AVEN_COMMAND_NONE;
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> value(
        (split ? workspace_->submit_split_command_ : workspace_->submit_)(
            command_.get(), index ? static_cast<int64_t>(*index) : -1,
            provider_only, &kind),
        workspace_->dispose_);
    if (kind == AVEN_COMMAND_USE_PROVIDER) {
#if BUILDFLAG(IS_WIN)
      CancelSuggestions();
      suggestions_attempted_ = false;
#endif
      debounce_.Stop();
      tasks_.TryCancelAll();
    }
    return {kind, value ? value.get() : ""};
  }

 private:
#if BUILDFLAG(IS_WIN)
  bool PrepareNative() {
    if (!workspace_->SupportsNativeSearch())
      return true;
    auto* state = desktop_->NativeSearchStateFor(native_profile_);
    if (!state)
      return false;
    if (!native_subscribed_) {
      native_subscription_ = state->Subscribe(base::BindRepeating(
          &CommandSession::NativeChanged, weak_.GetWeakPtr()));
      native_subscribed_ = true;
    }
    return workspace_->ProjectNativeSearch(
        command_.get(), query_, native_profile_, *state, native_epoch_);
  }

  void CancelSuggestions() {
    suggestion_debounce_.Stop();
    suggestion_loader_.reset();
  }

  void PostNativeUpdate() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<CommandSession> session) {
                         if (session)
                           session->update_.Run();
                       },
                       weak_.GetWeakPtr()));
  }

  void NativeChanged() {
    CancelSuggestions();
    suggestions_attempted_ = false;
    PostNativeUpdate();
  }

  void ScheduleSuggestions() {
    if (!workspace_->SupportsNativeSearch() || suggestions_attempted_ ||
        suggestion_debounce_.IsRunning() || suggestion_loader_)
      return;
    auto* state = desktop_->NativeSearchStateFor(native_profile_);
    if (!state || !native_epoch_)
      return;
    const auto snapshot = state->Read();
    if (!snapshot.loaded || !snapshot.suggestions ||
        snapshot.revision != *native_epoch_)
      return;
    // These bounds follow Aven's own macOS command transport.
    suggestion_debounce_.Start(FROM_HERE, base::Milliseconds(80), this,
                               &CommandSession::QuerySuggestions);
  }

  void QuerySuggestions() {
    suggestions_attempted_ = true;
    if (!PrepareNative())
      return;
    auto* state = desktop_->NativeSearchStateFor(native_profile_);
    if (!state || !native_epoch_)
      return;
    const auto snapshot = state->Read();
    if (!snapshot.suggestions || snapshot.revision != *native_epoch_)
      return;
    using Owned = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
    char* profile = nullptr;
    char* query = nullptr;
    const Owned token(
        workspace_->begin_suggestions_(command_.get(), &profile, &query),
        workspace_->dispose_);
    const Owned requested_profile(profile, workspace_->dispose_);
    const Owned text(query, workspace_->dispose_);
    if (!token || !requested_profile || !text ||
        native_profile_ != requested_profile.get() || query_ != text.get())
      return;
    const auto endpoint =
        state->Resolve(snapshot.revision, {text.get()})
            ? state->SuggestionEndpoint(snapshot.revision, text.get())
            : GURL();
    auto* context = desktop_->LoadedProfile(native_profile_);
    if (!endpoint.is_valid() || !context || !context->IsRegularProfile() ||
        context->IsOffTheRecord()) {
      if (workspace_->finish_suggestions_(command_.get(), token.get(),
                                          requested_profile.get(), nullptr,
                                          nullptr, 0, false))
        PostNativeUpdate();
      return;
    }
    auto request = std::make_unique<network::ResourceRequest>();
    request->url = endpoint;
    request->credentials_mode = network::mojom::CredentialsMode::kOmit;
    request->redirect_mode = network::mojom::RedirectMode::kError;
    request->load_flags = net::LOAD_BYPASS_CACHE | net::LOAD_DISABLE_CACHE;
    constexpr auto annotation = net::DefineNetworkTrafficAnnotation(
        "aven_command_search_suggestions", R"(
          semantics {
            sender: "Aven command bar"
            description: "Fetches suggestions for a user's current search text."
            trigger: "Typing with search engine suggestions enabled."
            data: "The current query, sent to its profile's selected search engine."
            destination: OTHER
            destination_other: "The selected search engine's HTTPS suggestion endpoint."
          }
          policy {
            cookies_allowed: NO
            setting: "Profiles: Include search engine suggestions. Disabled in private windows."
            policy_exception_justification: "The effective Chromium preference is checked."
          })");
    suggestion_loader_ =
        network::SimpleURLLoader::Create(std::move(request), annotation);
    suggestion_loader_->SetTimeoutDuration(base::Seconds(5));
    auto factory = context->GetDefaultStoragePartition()
                       ->GetURLLoaderFactoryForBrowserProcess();
    suggestion_loader_->DownloadToString(
        factory.get(),
        base::BindOnce(&CommandSession::OnSuggestions, weak_.GetWeakPtr(),
                       std::string(token.get()), std::string(text.get()),
                       endpoint, snapshot.revision, context),
        1024 * 1024);
  }

  void OnSuggestions(std::string token,
                     std::string query,
                     GURL endpoint,
                     uint64_t revision,
                     Profile* context,
                     std::optional<std::string> response) {
    auto* state = desktop_->NativeSearchStateFor(native_profile_);
    const bool current = state && native_epoch_ && *native_epoch_ == revision &&
                         desktop_->LoadedProfile(native_profile_) == context &&
                         !context->IsOffTheRecord() && query == query_ &&
                         state->SuggestionEndpoint(revision, query) == endpoint;
    const auto* info =
        suggestion_loader_ ? suggestion_loader_->ResponseInfo() : nullptr;
    const bool success = current && response && suggestion_loader_ &&
                         suggestion_loader_->NetError() == net::OK && info &&
                         info->headers && info->headers->response_code() == 200;
    if (state && !PrepareNative()) {
      CancelSuggestions();
      return;
    }
    const bool accepted = workspace_->finish_suggestions_(
        command_.get(), token.c_str(), native_profile_.c_str(),
        success ? endpoint.spec().c_str() : nullptr,
        success ? reinterpret_cast<const uint8_t*>(response->data()) : nullptr,
        success ? response->size() : 0, success);
    suggestion_loader_.reset();
    if (accepted)
      PostNativeUpdate();
  }
#endif

  void RequestHistory() {
    tasks_.TryCancelAll();
#if BUILDFLAG(IS_WIN)
    if (LocalCommands()) {
      debounce_.Stop();
      return;
    }
#endif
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
  const bool adding_split_;
  const base::RepeatingClosure update_;
  const std::unique_ptr<void, decltype(&aven_core_command_close)> command_;
  base::OneShotTimer debounce_;
  base::CancelableTaskTracker tasks_;
  std::optional<RegularSplitIntent> split_source_;
  bool split_loading_ = false;
#if BUILDFLAG(IS_WIN)
  std::string query_;
  std::string native_profile_;
  std::optional<uint64_t> native_epoch_;
  base::CallbackListSubscription native_subscription_;
  bool native_subscribed_ = false;
  bool suggestions_attempted_ = false;
  base::OneShotTimer suggestion_debounce_;
  std::unique_ptr<network::SimpleURLLoader> suggestion_loader_;
#endif
  base::WeakPtrFactory<CommandSession> weak_{this};
};

struct Desktop::QuickViewGesture {
  base::TimeTicks at;
  content::WeakDocumentPtr document;
  int modifiers;
  std::optional<gfx::PointF> anchor_dip;
};

class Desktop::TabState final
    : public NavigationCheck,
      public content::WebContentsObserver
#if BUILDFLAG(IS_WIN)
    ,
      public content::PeerConnectionTrackerHostObserver,
      public media_session::mojom::MediaSessionObserver
#endif
{
 public:
  TabState(base::WeakPtr<Desktop> desktop,
           content::WebContents* contents,
           bool save_history,
           std::string id,
           std::string space_id,
           [[maybe_unused]] bool observed_from_creation = false)
      : NavigationCheck(
            base::BindRepeating([](content::NavigationHandle& navigation) {
              using Throttle = content::NavigationThrottle;
              auto* page = navigation.GetWebContents();
              const auto* state = Get(page);
              auto* desktop = state ? state->desktop_.get() : nullptr;
              if (!desktop)
                return Throttle::BLOCK_REQUEST;
#if BUILDFLAG(IS_WIN)
              if (!desktop->IsWorkspacePageAccessible(page))
                return Throttle::CANCEL_AND_IGNORE;
              if (navigation.GetURL().SchemeIsFile() &&
                  (navigation.IsRendererInitiated() ||
                   !navigation.IsInPrimaryMainFrame() ||
                   navigation.WasServerRedirect()))
                return Throttle::CANCEL_AND_IGNORE;
#endif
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
#if BUILDFLAG(IS_WIN)
              if (desktop->RouteRendererProfileReplacement(navigation))
                return Throttle::CANCEL_AND_IGNORE;
#endif
              return desktop->RouteProfileReplacement(navigation)
                         ? Throttle::CANCEL_AND_IGNORE
                         : Throttle::BLOCK_REQUEST;
            })),
        WebContentsObserver(contents),
        id(std::move(id)),
        space_id(std::move(space_id)),
        desktop_(std::move(desktop)),
        save_history_(save_history) {
#if BUILDFLAG(IS_WIN)
    desktop_->ConfigureSitePermissionPage(contents);
    desktop_->ConfigureCredentialPage(contents);
#endif
#if BUILDFLAG(IS_WIN)
    ConfigureContentBlockingPage(contents);
    desktop_->ConfigureSiteStylePage(contents);
    media_observed_from_creation_ = observed_from_creation;
    content::MediaSession::Get(contents)->AddObserver(
        media_receiver_.BindNewPipeAndPassRemote());
    last_clear_media_flags_ = ClearMediaFlags();
#endif
  }

  static TabState* Get(content::WebContents* page) {
    return static_cast<TabState*>(page->GetUserData(&kNavigationCheckKey));
  }

  base::WeakPtr<TabState> GetWeakPtr() { return weak_.GetWeakPtr(); }

  void SetOwner(base::WeakPtr<Desktop> desktop) {
    desktop_ = std::move(desktop);
#if BUILDFLAG(IS_WIN)
    back_opener.reset();
    back_close_requested = false;
#endif
#if BUILDFLAG(IS_WIN)
    if (desktop_) {
      desktop_->ConfigureSitePermissionPage(web_contents());
      desktop_->ConfigureCredentialPage(web_contents());
    }
#endif
#if BUILDFLAG(IS_WIN)
    if (desktop_)
      desktop_->ConfigureSiteStylePage(web_contents());
#endif
  }

  void CancelRendererClose() {
#if BUILDFLAG(IS_WIN)
    if (renderer_close_profile) {
      if (desktop_) {
        if (child_close_lease) {
          desktop_->swift_workspace_->FinishTabClose(
              desktop_->regular_window_.get(), id, page_generation,
              child_close_lease->token, false);
        }
        desktop_->tab_closes_.erase(web_contents());
      }
      renderer_close_profile.reset();
      child_close_lease.reset();
    }
#endif
  }

  bool HasCurrentSavedTitle() const {
    auto* page = web_contents();
    return !save_error && !unpresented_placeholder && !pending_web_navigation &&
           saved_url == page->GetLastCommittedURL() &&
           saved_title == page->GetTitle();
  }

#if BUILDFLAG(IS_WIN)
  bool IsClearPlaceholder() const {
    auto* page = web_contents();
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    if (!page || page->IsBeingDestroyed() || page->IsCrashed() ||
        !unpresented_placeholder || save_error || pending_web_navigation ||
        attempted_pending_load || navigation_id || pending_navigation_id ||
        !frame || frame->IsRenderFrameLive() || frame->GetNavigationId() != 0 ||
        page->IsLoading() ||
        page->GetVisibility() != content::Visibility::HIDDEN ||
        page->NeedToFireBeforeUnloadOrUnloadEvents() || ClearMediaFlags() != 0)
      return false;
    const auto& address = frame->GetLastCommittedURL();
    auto& controller = page->GetController();
    const auto* entry = controller.GetLastCommittedEntry();
    return (address.is_empty() || address == GURL("about:blank")) &&
           frame->GetWeakDocumentPtr().AsRenderFrameHostIfValid() == frame &&
           controller.NeedsReload() && controller.GetEntryCount() == 1 &&
           !controller.GetPendingEntry() && entry &&
           entry->GetURL() == saved_url;
  }

  std::optional<uint32_t> ClearMediaFlags() const {
    auto* page = web_contents();
    if (!media_observed_from_creation_ || !page || page->IsBeingDestroyed())
      return std::nullopt;
    const bool meeting = IsMediaMeeting(
        page, !playing_media_.empty() || !capturing_frames_.empty(),
        connections_, MeetingDetection::kIncludeQuietCalls);
    return (page->IsCurrentlyAudible() ? AVEN_TAB_CLEAR_AUDIBLE : 0) |
           (meeting ? AVEN_TAB_CLEAR_MEETING : 0) |
           (page->HasPictureInPictureVideo() ||
                    page->HasPictureInPictureDocument()
                ? AVEN_TAB_CLEAR_PICTURE_IN_PICTURE
                : 0);
  }
#endif

#if BUILDFLAG(IS_WIN)
  std::unique_ptr<windows::ProtectedPageHold> protection_hold;
  bool protection_transition = false;
#endif
  const std::string id;
  std::string space_id;
  std::optional<QuickViewGesture> quick_view_gesture;
#if BUILDFLAG(IS_WIN)
  std::optional<QuickViewGesture> links_glance_gesture;
#endif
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
  // Engaged only for an adopted page requesting its own scoped close.
#if BUILDFLAG(IS_WIN)
  std::optional<std::string> renderer_close_profile;
#endif
  struct CrossPinClose {
    base::WeakPtr<Desktop> requester;
    std::string space;
    std::string profile;
    CloseLease lease;
  };
  std::optional<CrossPinClose> cross_pin_close;
#if BUILDFLAG(IS_WIN)
  struct WorkspaceClose {
    base::WeakPtr<Desktop> requester;
    std::optional<uint64_t> recent_generation;
    std::string space;
    std::string profile;
    CloseLease lease;
    base::RepeatingCallback<bool()> may_finish;
    base::OnceCallback<void(bool, std::u16string)> done;
  };
  std::optional<WorkspaceClose> workspace_close;
#endif
#if BUILDFLAG(IS_WIN)
  // Browser-owned relationship; this does not grant a DOM window.opener.
  base::WeakPtr<content::WebContents> back_opener;
  bool back_close_requested = false;
  // CloseContents can arrive in any order. Present the surviving selection
  // once, when the final approved page leaves this window.
  struct SplitRetirement {
    size_t remaining = 0;
    bool refocus = false;
  };
  std::shared_ptr<SplitRetirement> split_retirement;
#endif
  bool preserve_pin_close_focus = false;
  std::optional<PinReturnPrompt> pending_pin_return_prompt;
  GURL saved_url;
  std::u16string saved_title;
  std::vector<uint8_t> saved_favicon;
  bool close_committed = false;
  std::optional<content::WeakDocumentPtr> selected_close_document;
  bool save_error = false;
  bool load_saved_url = true;
  bool unpresented_placeholder = false;
  bool renderer_adopted = false;
  bool pending_web_navigation = false;
  bool attempted_pending_load = false;
  std::optional<url::Origin> pending_initiator;
  content::WeakDocumentPtr committed_profile_document;
  GURL committed_profile_url;
  int64_t navigation_id = 0;
  int64_t pending_navigation_id = 0;

 private:
#if BUILDFLAG(IS_WIN)
  void MediaStartedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& player_id) override {
    playing_media_.insert(player_id);
    RefreshClearAvailability();
  }
  void MediaStoppedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& player_id,
                           MediaStoppedReason) override {
    playing_media_.erase(player_id);
    RefreshClearAvailability();
  }
  void MediaDestroyed(const content::MediaPlayerId& player_id) override {
    playing_media_.erase(player_id);
    RefreshClearAvailability();
  }
  void OnAudioStateChanged(bool) override { RefreshClearAvailability(); }
  void MediaPictureInPictureChanged(bool) override {
    RefreshClearAvailability();
  }
  void OnPeerConnectionUpdated(content::GlobalRenderFrameHostId frame,
                               int lid,
                               const std::string& type,
                               const std::string& value) override {
    auto* host = content::RenderFrameHost::FromID(frame);
    if (!host ||
        content::WebContents::FromRenderFrameHost(host) != web_contents())
      return;
    UpdateMeetingPeer(connections_, frame, lid, type, value);
    RefreshClearAvailability();
  }
  void OnPeerConnectionRemoved(content::GlobalRenderFrameHostId frame,
                               int lid) override {
    connections_.erase({frame, lid});
    RefreshClearAvailability();
  }
  void RenderFrameDeleted(content::RenderFrameHost* host) override {
    std::erase_if(connections_, [host](const auto& value) {
      return value.first == host->GetGlobalId();
    });
    capturing_frames_.erase(host->GetGlobalId());
    std::erase_if(playing_media_, [host](const auto& id) {
      return id.frame_routing_id == host->GetGlobalId();
    });
    RefreshClearAvailability();
  }
  void OnFrameIsCapturingMediaStreamChanged(content::RenderFrameHost* frame,
                                            bool capturing) override {
    if (capturing)
      capturing_frames_.insert(frame->GetGlobalId());
    else
      capturing_frames_.erase(frame->GetGlobalId());
    RefreshClearAvailability();
  }
  void MediaSessionInfoChanged(
      media_session::mojom::MediaSessionInfoPtr) override {
    RefreshClearAvailability();
  }
  void MediaSessionActionsChanged(
      const std::vector<media_session::mojom::MediaSessionAction>&) override {
    RefreshClearAvailability();
  }
  void MediaSessionMetadataChanged(
      const std::optional<media_session::MediaMetadata>&) override {}
  void MediaSessionImagesChanged(
      const base::flat_map<media_session::mojom::MediaSessionImageType,
                           std::vector<media_session::MediaImage>>&) override {}
  void MediaSessionPositionChanged(
      const std::optional<media_session::MediaPosition>&) override {}
  void RefreshClearAvailability() {
    const auto flags = ClearMediaFlags();
    if (flags == last_clear_media_flags_)
      return;
    last_clear_media_flags_ = flags;
    if (desktop_ && web_contents() && !web_contents()->IsBeingDestroyed())
      desktop_->Update();
  }
  bool media_observed_from_creation_ = false;
  std::optional<uint32_t> last_clear_media_flags_;
  std::set<content::GlobalRenderFrameHostId> capturing_frames_;
  mojo::Receiver<media_session::mojom::MediaSessionObserver> media_receiver_{
      this};
  std::set<content::MediaPlayerId> playing_media_;
  MeetingPeers connections_;
#endif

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

#if BUILDFLAG(IS_WIN)
  // A failed cross-profile load keeps its original navigation lease. A
  // renderer reload cannot use it. Bind the hint to this error document only.
  content::WeakDocumentPtr pending_profile_error_;
  base::WeakPtr<Desktop> pending_profile_error_owner_;

  void TrackPendingProfileError(content::NavigationHandle& navigation) {
    pending_profile_error_ = {};
    pending_profile_error_owner_.reset();
    if (!desktop_ || !pending_web_navigation || !attempted_pending_load ||
        !pending_navigation_id || pending_navigation_id != navigation_id ||
        navigation.GetNavigationId() != pending_navigation_id ||
        navigation.IsSameDocument() || !navigation.IsErrorPage() ||
        navigation.IsPost() || navigation.GetRequestMethod() != "GET" ||
        !navigation.GetURL().SchemeIsHTTPOrHTTPS())
      return;
    const auto error = navigation.GetNetErrorCode();
    if (error == net::OK || error == net::ERR_ABORTED ||
        net::IsCertificateError(error) ||
        net::IsClientCertificateError(error) ||
        net::IsRequestBlockedError(error))
      return;
    auto* frame = navigation.GetRenderFrameHost();
    if (frame && frame == web_contents()->GetPrimaryMainFrame() &&
        frame->IsErrorDocument()) {
      pending_profile_error_ = frame->GetWeakDocumentPtr();
      pending_profile_error_owner_ = desktop_;
    }
  }

  void DOMContentLoaded(content::RenderFrameHost* frame) override {
    if (!frame || frame != pending_profile_error_.AsRenderFrameHostIfValid())
      return;
    pending_profile_error_ = {};
    auto* page = web_contents();
    if (!desktop_ || pending_profile_error_owner_.get() != desktop_.get() ||
        !page || close_committed || page->GetDelegate() != desktop_.get() ||
        !pending_web_navigation || !attempted_pending_load ||
        !pending_navigation_id || pending_navigation_id != navigation_id ||
        page->GetPrimaryMainFrame() != frame || !frame->IsActive() ||
        !frame->IsRenderFrameLive() || !frame->IsErrorDocument() ||
        page->GetController().GetPendingEntry() ||
        !desktop_->IsWorkspacePageAccessible(page))
      return;
    const auto* security =
        security_interstitials::SecurityInterstitialTabHelper::FromWebContents(
            page);
    if (!security || !security->HasPendingOrActiveInterstitial())
      desktop_->PresentPendingProfileError(frame);
  }
#endif

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (!handle->IsInPrimaryMainFrame() || !handle->HasCommitted())
      return;
#if BUILDFLAG(IS_WIN)
    TrackPendingProfileError(*handle);
#endif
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
    const auto* headers = handle->GetResponseHeaders();
    const int response_code = headers ? headers->response_code() : 0;
    const auto transition = handle->GetPageTransition();
    // The short AddPage overload only hides subframes. Chromium requires
    // every 404 visit to be hidden, including top-level navigations.
    const bool hidden = !ui::PageTransitionIsMainFrame(transition) ||
                        (response_code >= 400 && response_code < 600);
    service->AddPage(history::HistoryAddPageArgs(
        url, entry->GetTimestamp(),
        history::ContextIDForWebContents(web_contents()), entry->GetUniqueID(),
        /*local_navigation_id=*/std::nullopt, handle->GetReferrer().url,
        handle->GetRedirectChain(), transition, hidden, history::SOURCE_BROWSED,
        response_code == 404 ? history::VisitResponseCodeCategory::k404
                             : history::VisitResponseCodeCategory::kNot404,
        handle->DidReplaceEntry(), /*consider_for_ntp_most_visited=*/true));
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
#if BUILDFLAG(IS_WIN)
    if (workspace_close) {
      auto pending = std::exchange(workspace_close, std::nullopt);
      if (auto requester = pending->requester) {
        if (!close_committed)
          requester->swift_workspace_->FinishTabClose(
              requester->regular_window_.get(), id, page_generation,
              pending->lease.token, false);
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, base::BindOnce(std::move(pending->done), close_committed,
                                      std::u16string{}));
      }
    }
#endif
    CancelRendererClose();
    if (cross_pin_close) {
      auto pending = std::exchange(cross_pin_close, std::nullopt);
      if (auto requester = pending->requester) {
        requester->swift_workspace_->FinishTabClose(
            requester->regular_window_.get(), id, page_generation,
            pending->lease.token, false);
      }
    }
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
  base::WeakPtrFactory<TabState> weak_{this};
};

#if BUILDFLAG(IS_WIN)
bool Desktop::CanBeginRecentTabs(content::WebContents* source) const {
  if (!SupportsRecentTabs() || !CanTraversePageFocus() || source != active_)
    return false;
  if (!source)
    return true;
  const auto* state = TabState::Get(source);
  const auto* profile = ProfileID(source);
  if (!state || !profile || source->GetDelegate() != this ||
      source->IsBeingDestroyed() || source->IsCrashed() ||
      !InActiveSpace(source) ||
      LoadedProfile(*profile) != source->GetBrowserContext())
    return false;
  const auto scope = swift_workspace_->Space({}, regular_window_.get());
  return state->space_id == scope.space_id &&
         std::ranges::any_of(scope.tabs, [&](const auto& row) {
           return row.id == state->id && row.profile_id == *profile;
         });
}

void Desktop::EndRecentTabs() {
  const auto generation = recent_tabs_generation_++;
  recent_tabs_.reset();
  for (const auto& owner : RegularWindowOwners()) {
    if (!owner)
      continue;
    std::vector<base::WeakPtr<content::WebContents>> pages;
    for (const auto& page : owner->tabs_)
      pages.push_back(page->GetWeakPtr());
    for (const auto& page : pages) {
      auto* state = page ? TabState::Get(page.get()) : nullptr;
      if (!state || !state->workspace_close ||
          state->workspace_close->requester.get() != this ||
          state->workspace_close->recent_generation != generation ||
          state->close_committed)
        continue;
      auto pending = std::exchange(state->workspace_close, std::nullopt);
      swift_workspace_->FinishTabClose(regular_window_.get(), state->id,
                                       state->page_generation,
                                       pending->lease.token, false);
      owner->tab_closes_.erase(page.get());
      state->preserve_pin_close_focus = false;
      DevToolsWindow::OnPageCloseCanceled(page.get());
      if (owner && page)
        owner->GetJavaScriptDialogManager(page.get())
            ->CancelDialogs(page.get(), true);
    }
  }
}

void Desktop::CloseRecentTab(
    std::string id,
    base::RepeatingCallback<bool()> may_finish,
    base::OnceCallback<void(bool, std::u16string)> done) {
  if (!recent_tabs_ || !CanTraversePageFocus() || !may_finish.Run() ||
      RecentTabsChoice(id) != id || !swift_workspace_->SupportsTabClose()) {
    std::move(done).Run(false, u"This recent tab is no longer available.");
    return;
  }
  const auto rows = RecentTabsRows();
  const auto row = std::ranges::find(rows, id, &RecentTabSnapshot::id);
  if (row == rows.end()) {
    std::move(done).Run(false, u"This recent tab is no longer available.");
    return;
  }
  const auto generation = recent_tabs_generation_;
  auto valid = base::BindRepeating(
      [](base::WeakPtr<Desktop> owner, uint64_t generation, std::string id,
         base::RepeatingCallback<bool()> may_finish) {
        return owner && owner->recent_tabs_ &&
               owner->recent_tabs_generation_ == generation &&
               may_finish.Run() && owner && owner->RecentTabsChoice(id) == id;
      },
      weak_.GetWeakPtr(), generation, id, std::move(may_finish));
  CloseWorkspaceTab(std::move(id), row->space, row->profile, generation,
                    std::move(valid), std::move(done));
}

void Desktop::CloseWorkspaceTab(
    std::string id,
    std::string space,
    std::string profile,
    std::optional<uint64_t> recent_generation,
    base::RepeatingCallback<bool()> may_finish,
    base::OnceCallback<void(bool, std::u16string)> done, bool manager) {
  const auto saved = swift_workspace_->Space(space, regular_window_.get());
  const auto record =
      std::ranges::find(saved.tabs, id, &WorkspaceSpace::Tab::id);
  if (record == saved.tabs.end() || record->profile_id != profile ||
      record->pending_web_navigation) {
    std::move(done).Run(false,
                        recent_generation
                            ? u"This recent tab is still opening. Try again."
                            : u"This tab is still opening. Try again.");
    return;
  }
  const auto owners = RegularWindowOwners();
  for (const auto& owner : owners) {
    if (!owner)
      continue;
    for (const auto& page : owner->tabs_) {
      auto* state = TabState::Get(page.get());
      if (!state || state->id != id)
        continue;
      auto* frame = page->GetPrimaryMainFrame();
      const auto* actual_profile = owner->ProfileID(page.get());
      if ((!recent_generation && !manager && owner.get() != this) ||
          owner->swift_workspace_ != swift_workspace_ || !frame ||
          !actual_profile || *actual_profile != profile ||
          state->space_id != space ||
          owner->LoadedProfile(*actual_profile) != page->GetBrowserContext() ||
          page->GetDelegate() != owner.get() || page->IsBeingDestroyed() ||
          page->IsCrashed() || state->close_committed ||
          state->pending_web_navigation || state->cross_pin_close ||
          state->workspace_close || !owner->CanTraversePageFocus() ||
          page->GetController().GetPendingEntry()) {
        std::move(done).Run(false, recent_generation
                                       ? u"This recent tab is busy. Try again."
                                       : u"This tab is busy. Try again.");
        return;
      }
      DCHECK(recent_generation || manager || owner.get() == this);
      if (state->page_generation.empty())
        state->page_generation =
            base::Uuid::GenerateRandomV4().AsLowercaseString();
      auto [token, error] = swift_workspace_->BeginTabClose(
          regular_window_.get(), id, state->page_generation);
      if (token.empty()) {
        std::move(done).Run(false, std::move(error));
        return;
      }
      state->workspace_close = TabState::WorkspaceClose{
          weak_.GetWeakPtr(),
          recent_generation,
          space,
          profile,
          {std::move(token), frame->GetWeakDocumentPtr(),
           page->GetLastCommittedURL()},
          std::move(may_finish),
          std::move(done)};
      // The actual display owner owns the prompt; no selection or rehosting.
      state->preserve_pin_close_focus = true;
      owner->space_switch_canceled_ = true;
      owner->tab_closes_.emplace(page.get(), TabClosePhase::kChecking);
      if (!DevToolsWindow::InterceptPageBeforeUnload(page.get()))
        page->DispatchBeforeUnload(false);
      return;
    }
  }
  // A saved row has no document to unload. A reserved or pending native host
  // must finish or retire before this metadata-only close can start.
  const auto host = RegularPageHost(id, owners, false);
  if (!host || *host >= 0 || HasLiveTabInAnyWindow(id) ||
      (!recent_generation && !SavedPinPageAbsent(id))) {
    std::move(done).Run(false,
                        recent_generation
                            ? u"This recent tab is still opening. Try again."
                            : u"This tab is still opening. Try again.");
    return;
  }
  const auto operation = base::Uuid::GenerateRandomV4().AsLowercaseString();
  auto [token, error] =
      swift_workspace_->BeginTabClose(regular_window_.get(), id, operation);
  const bool approved = may_finish.Run();
  if (!token.empty())
    error = swift_workspace_->FinishTabClose(regular_window_.get(), id,
                                             operation, token, approved);
  const bool closed = approved && !token.empty() && error.empty();
  if (closed) {
    NotifyOtherWindowOfWorkspaceChange();
    Update();
  }
  std::move(done).Run(closed, std::move(error));
}

bool Desktop::FinishWorkspaceTabClose(content::WebContents* page,
                                      bool approved) {
  auto* state = TabState::Get(page);
  auto& pending = *state->workspace_close;
  const auto requester = pending.requester;
  auto* frame = pending.lease.document.AsRenderFrameHostIfValid();
  const auto space = requester
                         ? swift_workspace_->Space(
                               pending.space, requester->regular_window_.get())
                         : WorkspaceSpace{};
  const auto row =
      std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
  const bool valid =
      requester && pending.may_finish.Run() &&
      requester->swift_workspace_ == swift_workspace_ && !closing_ &&
      !unloading_ && !switching_space_ && !profile_replacement_ &&
      !retiring_profile_page_ && page->GetDelegate() == this &&
      !page->IsBeingDestroyed() && !page->IsCrashed() && frame &&
      frame == page->GetPrimaryMainFrame() &&
      page->GetLastCommittedURL() == pending.lease.url &&
      !page->GetController().GetPendingEntry() &&
      !state->pending_web_navigation && !state->close_committed &&
      state->space_id == pending.space &&
      LoadedProfile(pending.profile) == page->GetBrowserContext() &&
      row != space.tabs.end() && row->profile_id == pending.profile &&
      !row->pending_web_navigation;
  std::u16string error;
  if (requester)
    error = swift_workspace_->FinishTabClose(
        requester->regular_window_.get(), state->id, state->page_generation,
        pending.lease.token, approved && valid);
  const bool closed = approved && valid && error.empty();
  state->close_committed = closed;
  state->preserve_pin_close_focus = closed;
  if (!closed) {
    auto done = std::move(pending.done);
    state->workspace_close.reset();
    if (approved && error.empty())
      error = u"The tab changed before it could close. Try again.";
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(done), false, std::move(error)));
  }
  return closed;
}

struct Desktop::ClearTabsRequest {
  std::string space, space_profile;
  bool manager = false;
  std::vector<std::pair<std::string, std::string>> tabs;
  size_t next = 0;
  base::RepeatingCallback<bool()> can_begin, can_continue;
  struct Source {
    base::WeakPtr<content::WebContents> page;
    std::string generation;
    content::WeakDocumentPtr document;
    GURL url;
    base::RepeatingCallback<bool()> may_finish;
  };
  std::optional<Source> source;
};

std::optional<uint32_t> Desktop::ClearTabMedia(
    const std::string& space,
    const std::string& id,
    const std::string& profile,
    base::WeakPtr<content::WebContents>* source, bool manager) const {
  if (source)
    source->reset();
  if (!swift_workspace_ || !SupportsMultipleRegularWindows() || closing_ ||
      unloading_ || switching_space_ || regular_restore_busy_ ||
      profile_replacement_ || retiring_profile_page_ || IsQuickViewPresented() ||
      HasPendingSpaceProfileChange() || (!manager && space != active_space_id_) ||
      HasPendingTabRestore(id))
    return std::nullopt;
  const auto saved = swift_workspace_->Space(manager ? space : "", regular_window_.get());
  const auto row = std::ranges::find(saved.tabs, id, &WorkspaceSpace::Tab::id);
  if (saved.space_id != space || row == saved.tabs.end() || row->pinned ||
      row->profile_id != profile || row->pending_web_navigation)
    return std::nullopt;
  content::WebContents* found = nullptr;
  for (const auto& page : tabs_) {
    const auto* state = TabState::Get(page.get());
    if (!state || state->id != id)
      continue;
    const auto* actual_profile = ProfileID(page.get());
    if (found || !actual_profile || *actual_profile != profile ||
        LoadedProfile(profile) != page->GetBrowserContext() ||
        page->GetDelegate() != this || (!manager && !InActiveSpace(page.get())) ||
        page->IsBeingDestroyed() || page->IsCrashed() ||
        !page->GetPrimaryMainFrame() ||
        page->GetController().GetPendingEntry() ||
        state->pending_web_navigation || state->close_committed ||
        state->cross_pin_close || state->child_close_lease ||
        state->pending_pin_return_prompt || state->renderer_close_profile ||
        (state->workspace_close &&
         (state->workspace_close->recent_generation ||
          state->workspace_close->requester.get() != this)))
      return std::nullopt;
    found = page.get();
  }
  if (found) {
    const auto* state = TabState::Get(found);
    if ((state->unpresented_placeholder &&
         (found == active_ || state->saved_url != row->url ||
          !state->IsClearPlaceholder())) ||
        !SavedTabPageAbsent(id, false, found))
      return std::nullopt;
    if (source)
      *source = found->GetWeakPtr();
    return state->ClearMediaFlags();
  }
  return SavedPinPageAbsent(id) ? std::optional<uint32_t>(0) : std::nullopt;
}

std::optional<uint32_t> Desktop::ManagerClearTabMedia(const std::string& space,
    const std::string& id, const std::string& profile,
    base::WeakPtr<content::WebContents>* source) const {
  if (!IsWorkspaceProfileAccessible(profile) || !IsWorkspaceSpaceAccessible(space))
    return std::nullopt;
  if (auto media = ClearTabMedia(space, id, profile, source, true))
    return media;
  for (const auto& owner : RegularWindowOwners()) {
    if (owner && owner.get() != this) {
      if (auto media = owner->ClearTabMedia(space, id, profile, source, true))
        return media;
    }
  }
  return std::nullopt;
}
std::optional<Desktop::SidebarClearTarget> Desktop::CaptureManagerClear(
    const std::string& space) const {
  if (!swift_workspace_ || clear_tabs_ || !CanTraversePageFocus() ||
      !IsWorkspaceSpaceAccessible(space))
    return std::nullopt;
  const auto saved = swift_workspace_->Space(space, regular_window_.get());
  SidebarClearTarget target{true, space, saved.profile_id, {}};
  for (const auto& row : saved.tabs) {
    const auto media = ManagerClearTabMedia(space, row.id, row.profile_id);
    if (media && swift_workspace_->CanClearTab(space, row.id, row.profile_id,
             *media, regular_window_.get(), true) == true)
      target.tabs.emplace_back(row.id, row.profile_id);
  }
  return target.tabs.empty() ? std::nullopt : std::optional(std::move(target));
}
bool Desktop::ManagerPinCloseRemoves(const std::string& id) const {
  return !HasLiveTabInAnyWindow(id) && SavedPinPageAbsent(id);
}
bool Desktop::SelectionPinCloseRemoves(const std::string& id) const {
  if (ManagerPinCloseRemoves(id))
    return true;
  // A restored, never-presented pin has a placeholder WebContents. Check
  // every other possible owner before treating it like a saved-only pin.
  for (const auto& owner : RegularWindowOwners()) {
    if (!owner)
      continue;
    for (const auto& page : owner->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (state && state->id == id)
        return owner->active_ != page.get() && state->IsClearPlaceholder() &&
               owner->SavedTabPageAbsent(id, false, page.get());
    }
  }
  return false;
}
bool Desktop::CloseManagerTab(const SpacesManagerSnapshot& expected,
    const std::string& space, const std::string& id,
    base::RepeatingCallback<bool()> may_finish,
    base::OnceCallback<void(bool, std::u16string)> done) {
  const auto current = ReadSpacesManager();
  if (!current || current->revision != expected.revision ||
      current->rows_revision != expected.rows_revision || !may_finish || !may_finish.Run())
    return false;
  const auto column = std::ranges::find(current->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == current->columns.end() || (column->flags & 16))
    return false;
  const auto row = std::ranges::find(column->rows, id,
                                     &SpacesManagerSnapshot::Row::id);
  if (row == column->rows.end() || row->url.empty())
    return false;
  if ((row->flags & AVEN_WORKSPACE_PINNED) && ManagerPinCloseRemoves(id)) {
    std::u16string error;
    const bool removed = swift_workspace_->CloseUnloadedPin(id, regular_window_.get(), &error);
    if (removed) {
      RestoreTabs(false);
      NotifyOtherWindowOfWorkspaceChange();
    }
    std::move(done).Run(removed, std::move(error));
    return true;
  }
  CloseWorkspaceTab(id, space, row->profile, std::nullopt, std::move(may_finish),
                    std::move(done), true);
  return true;
}

std::optional<Desktop::SidebarClearTarget> Desktop::CaptureSidebarClear(
    const std::string& space) const {
  if (clear_tabs_ || !swift_workspace_ ||
      !swift_workspace_->SupportsTabClear() || !CanTraversePageFocus() ||
      !SupportsMultipleRegularWindows())
    return std::nullopt;
  const auto saved = swift_workspace_->Space({}, regular_window_.get());
  if (saved.space_id != space)
    return std::nullopt;
  SidebarClearTarget target{false, space, saved.profile_id, {}};
  for (const auto& row : saved.tabs) {
    if (row.pinned)
      continue;
    const auto media = ClearTabMedia(space, row.id, row.profile_id);
    if (media &&
        swift_workspace_->CanClearTab(space, row.id, row.profile_id, *media,
                                      regular_window_.get()) == true) {
      target.tabs.emplace_back(row.id, row.profile_id);
    }
  }
  return !target.tabs.empty() ? std::optional(std::move(target)) : std::nullopt;
}

void Desktop::ClearSidebarTabs(SidebarClearTarget expected,
                               base::RepeatingCallback<bool()> can_begin,
                               base::RepeatingCallback<bool()> can_continue) {
  const auto owner = weak_.GetWeakPtr();
  if (!can_begin || !can_continue || !can_begin.Run() || !owner ||
      (expected.manager ? CaptureManagerClear(expected.space) : CaptureSidebarClear(expected.space)) != expected)
    return;
  auto request = std::make_shared<ClearTabsRequest>();
  request->manager = expected.manager;
  request->space = std::move(expected.space);
  request->space_profile = std::move(expected.profile);
  request->tabs = std::move(expected.tabs);
  request->can_begin = std::move(can_begin);
  request->can_continue = std::move(can_continue);
  clear_tabs_ = request;
  AdvanceClearTabs(std::move(request));
}

void Desktop::AdvanceClearTabs(std::shared_ptr<ClearTabsRequest> request) {
  if (clear_tabs_ != request)
    return;
  request->source.reset();
  const auto owner = weak_.GetWeakPtr();
  const bool permitted = request->can_begin.Run();
  if (!owner)
    return;
  const auto current = swift_workspace_->Space(request->manager ? request->space : "", regular_window_.get());
  if (!permitted || !CanTraversePageFocus() ||
      current.space_id != request->space ||
      current.profile_id != request->space_profile) {
    clear_tabs_.reset();
    Update();
    return;
  }
  while (request->next < request->tabs.size()) {
    const auto [id, profile] = request->tabs[request->next++];
    base::WeakPtr<content::WebContents> source;
    const auto media = request->manager ? ManagerClearTabMedia(request->space, id, profile, &source)
                                        : ClearTabMedia(request->space, id, profile, &source);
    if (!media) {
      clear_tabs_.reset();
      Update();
      return;
    }
    const auto eligible = swift_workspace_->CanClearTab(
        request->space, id, profile, *media, regular_window_.get(), request->manager);
    if (!eligible) {
      clear_tabs_.reset();
      Update();
      return;
    }
    if (!*eligible)
      continue;
    // The stored callback captures the request weakly to avoid a cycle.
    auto valid = base::BindRepeating(
        [](base::WeakPtr<Desktop> owner,
           std::weak_ptr<ClearTabsRequest> pending, std::string id,
           std::string profile) {
          const auto request = pending.lock();
          if (!owner || !request || owner->clear_tabs_ != request ||
              !request->can_continue.Run() || !owner)
            return false;
          const auto saved =
              owner->swift_workspace_->Space(request->manager ? request->space : "", owner->regular_window_.get());
          return saved.space_id == request->space &&
                 saved.profile_id == request->space_profile &&
                 (request->manager ? owner->ManagerClearTabMedia(request->space, id, profile)
                                   : owner->ClearTabMedia(request->space, id, profile)) == 0;
        },
        weak_.GetWeakPtr(), std::weak_ptr<ClearTabsRequest>(request), id,
        profile);
    if (source) {
      auto* state = TabState::Get(source.get());
      if (state->page_generation.empty())
        state->page_generation =
            base::Uuid::GenerateRandomV4().AsLowercaseString();
      request->source = ClearTabsRequest::Source{
          source, state->page_generation,
          source->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
          source->GetLastCommittedURL(), valid};
    }
    CloseWorkspaceTab(
        id, request->space, profile, std::nullopt, std::move(valid),
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner,
               std::shared_ptr<ClearTabsRequest> request, bool closed,
               std::u16string error) {
              if (!owner || owner->clear_tabs_ != request)
                return;
              if (!closed) {
                owner->clear_tabs_.reset();
                if (!error.empty() && request->can_begin.Run() && owner)
                  owner->ShowRegularTabCloseError(std::move(error));
                if (owner)
                  owner->Update();
                return;
              }
              base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                  FROM_HERE, base::BindOnce(&Desktop::AdvanceClearTabs, owner,
                                            std::move(request)));
            },
            weak_.GetWeakPtr(), request), request->manager);
    return;
  }
  clear_tabs_.reset();
  Update();
}

#endif

class Desktop::QuickViewSession final : public content::WebContentsDelegate,
                                        public content::WebContentsObserver {
 public:
  enum class Phase { kLive, kChecking, kClosing, kPromoting, kCommitted };
  QuickViewSession(Desktop&,
                   QuickViewSource,
                   std::string id,
                   std::string instance,
                   std::unique_ptr<content::WebContents>);
  ~QuickViewSession() override;

 private:
  friend class Desktop;
  content::WebContents* page() const;
  bool Current() const;
  bool Presented() const;
  bool CanPromote() const;
  bool CanNavigate(const GURL&) const;
  bool StartClose(bool approved);
  void CloseSource(bool last, const content::WeakDocumentPtr* consent);
  void SourceConsent(bool proceed);
  void CancelSourceClose();
  bool SourceCloseStillValid() const;
  void ContinueClose(bool owner_preflight = false);
  void CloseAfterMotion();
  void CancelClose();
  NavigationCheck::Result CheckNavigation(content::NavigationHandle&);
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
                                       bool*) override;
  bool ShouldResumeRequestsForCreatedWindow() override;
  bool IsContentsActive(content::WebContents*) override;
  void ActivateContents(content::WebContents*) override;
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents*) override;
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent&) override;
  bool HandleKeyboardEvent(content::WebContents*,
                           const input::NativeWebKeyboardEvent&) override;
  using content::WebContentsObserver::BeforeUnloadFired;
  void BeforeUnloadFired(content::WebContents*, bool, bool*) override;
  void CloseContents(content::WebContents*) override;
  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes) override;
  void LoadingStateChanged(content::WebContents*, bool) override;
  void DidFinishNavigation(content::NavigationHandle*) override;

  base::WeakPtr<Desktop> desktop_;
  const raw_ref<SwiftWorkspace> workspace_;
  const raw_ptr<RegularWindow> window_;
  QuickViewSource source_;
  const std::string id_, instance_;
  std::unique_ptr<content::WebContents> owned_page_;
  base::WeakPtr<content::WebContents> adopted_page_;
  Phase phase_ = Phase::kLive;
  std::string close_token_;
  content::WeakDocumentPtr close_document_;
  bool core_retired_ = false;
  bool presentation_failed_ = false;
  bool prompt_resume_pending_ = false;
  bool close_page_requested_ = false;
  bool close_source_ = false;
  bool checking_source_ = false;
  bool close_source_window_ = false;
  content::WeakDocumentPtr source_close_document_;
  bool access_parked_ = false;
#if BUILDFLAG(IS_WIN)
  bool access_changing_ = false;
#endif
  std::u16string error_;
  base::WeakPtrFactory<QuickViewSession> weak_{this};
};

Desktop::QuickViewSession::QuickViewSession(
    Desktop& desktop,
    QuickViewSource source,
    std::string id,
    std::string instance,
    std::unique_ptr<content::WebContents> page)
    : WebContentsObserver(page.get()),
      desktop_(desktop.weak_.GetWeakPtr()),
      workspace_(*desktop.swift_workspace_),
      window_(desktop.regular_window_.get()),
      source_(std::move(source)),
      id_(std::move(id)),
      instance_(std::move(instance)),
      owned_page_(std::move(page)) {
  InitializeRegularPageFavicon(owned_page_.get());
  owned_page_->SetDelegate(this);
  owned_page_->SetUserData(
      &kNavigationCheckKey,
      std::make_unique<NavigationCheck>(base::BindRepeating(
          [](base::WeakPtr<QuickViewSession> session,
             content::NavigationHandle& navigation) {
            return session ? session->CheckNavigation(navigation)
                           : content::NavigationThrottle::CANCEL;
          },
          weak_.GetWeakPtr())));
}

Desktop::QuickViewSession::~QuickViewSession() {
  Observe(nullptr);
  if (owned_page_)
    owned_page_->SetDelegate(nullptr);
  owned_page_.reset();
  if (!core_retired_) {
    // The native page has gone before a consented close is committed in Core.
    const bool retired =
        close_token_.empty()
            ? workspace_->DiscardQuickView(id_, instance_, window_)
            : workspace_->FinishQuickViewClose(id_, instance_, close_token_,
                                               true, window_);
    if (!retired)
      LOG(ERROR) << "Could not retire the exact Quick View Core session";
  }
}

content::WebContents* Desktop::QuickViewSession::page() const {
  return owned_page_ ? owned_page_.get() : adopted_page_.get();
}

bool Desktop::QuickViewSession::Current() const {
  return desktop_ && desktop_->QuickViewForPage(page()) == this;
}
bool Desktop::QuickViewSession::Presented() const {
  return desktop_ && desktop_->quick_view_.get() == this;
}

bool Desktop::QuickViewSession::CanNavigate(const GURL& url) const {
  if (!desktop_)
    return false;
  if (!source_.preview_profile_id.empty()) {
    // A hover page can belong to a website-assigned profile independently of
    // its source Space. Revalidate that exact profile without reopening it.
    return desktop_->MatchesRetainedQuickViewSource(source_) &&
           workspace_->HoverProfile(source_, url, source_.preview_profile_id,
                                    false,
                                    window_) == source_.preview_profile_id;
  }
  return workspace_->CanNavigate(url, source_.profile_id, source_.tab_id,
                                 window_);
}

bool Desktop::QuickViewSession::CanPromote() const {
  auto* contents = page();
  return Presented() && phase_ == Phase::kLive && !access_parked_ &&
         !presentation_failed_ && !prompt_resume_pending_ &&
         !desktop_->closing_ && desktop_->CanTraversePageFocus() &&
         desktop_->MatchesQuickViewSource(source_) && contents &&
         !contents->IsCrashed() && !contents->IsLoading() &&
         contents->IsDocumentOnLoadCompletedInPrimaryMainFrame() &&
         !contents->GetController().GetPendingEntry() &&
         contents->GetController().GetLastCommittedEntry() &&
         !contents->GetPrimaryMainFrame()->IsErrorDocument() &&
         desktop_->MatchesQuickViewProfile(source_, contents) &&
         CanNavigate(contents->GetLastCommittedURL());
}

bool Desktop::QuickViewSession::SourceCloseStillValid() const {
  return !close_source_ ||
         (source_.page && source_.page->GetDelegate() == desktop_.get() &&
          source_close_document_.AsRenderFrameHostIfValid() ==
              source_.page->GetPrimaryMainFrame() &&
          !source_.page->GetController().GetPendingEntry());
}

void Desktop::QuickViewSession::CancelSourceClose() {
  if (desktop_ && close_source_ && source_.page)
    desktop_->tab_closes_.erase(source_.page.get());
  close_source_ = false;
  checking_source_ = false;
}

void Desktop::QuickViewSession::CloseSource(
    bool last,
    const content::WeakDocumentPtr* consent) {
  if (!Current() || close_source_ || phase_ != Phase::kLive || !source_.page ||
      desktop_->closing_)
    return;
  close_source_ = true;
  close_source_window_ = last;
  source_close_document_ =
      source_.page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  desktop_->tab_closes_.emplace(source_.page.get(), TabClosePhase::kChecking);
  if (consent || !source_.page->NeedToFireBeforeUnload()) {
    SourceConsent(true);
    return;
  }
  checking_source_ = true;
  const auto self = weak_.GetWeakPtr();
  if (desktop_->quick_view_ && !desktop_->SetQuickViewPromptPresented(true)) {
    if (self)
      CancelSourceClose();
    return;
  }
  if (self && source_.page &&
      !DevToolsWindow::InterceptPageBeforeUnload(source_.page.get()))
    source_.page->DispatchBeforeUnload(false);
}

void Desktop::QuickViewSession::SourceConsent(bool proceed) {
  if (!close_source_)
    return;
  checking_source_ = false;
  const auto self = weak_.GetWeakPtr();
  const bool resumed =
      !desktop_->quick_view_ || desktop_->SetQuickViewPromptPresented(false);
  if (!self)
    return;
  if (!proceed || !resumed || !SourceCloseStillValid() || !StartClose(false))
    CancelSourceClose();
}

bool Desktop::QuickViewSession::StartClose(bool approved) {
  if (!Current() || phase_ != Phase::kLive || !owned_page_ ||
      !SourceCloseStillValid())
    return false;
  if (approved && (close_document_.AsRenderFrameHostIfValid() !=
                       owned_page_->GetPrimaryMainFrame() ||
                   owned_page_->GetController().GetPendingEntry())) {
    error_ = u"The preview changed before it could close. Try again.";
    desktop_->RefreshQuickViewPresentation();
    return false;
  }
  close_token_ = workspace_->RequestQuickViewClose(id_, instance_, window_);
  if (close_token_.empty()) {
    error_ = u"Could not close this preview. Try again.";
    desktop_->RefreshQuickViewPresentation();
    return false;
  }
  if (!approved)
    close_document_ = owned_page_->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  phase_ = Phase::kChecking;
  if (!approved &&
      (owned_page_->NeedToFireBeforeUnload() ||
       DevToolsWindow::NeedsToInterceptBeforeUnload(owned_page_.get()))) {
    const auto self = weak_.GetWeakPtr();
    const bool shown =
        !desktop_->quick_view_ || desktop_->SetQuickViewPromptPresented(true);
    if (!self || !Current())
      return false;
    if (!shown) {
      CancelClose();
      return false;
    }
    if (!DevToolsWindow::InterceptPageBeforeUnload(owned_page_.get()))
      owned_page_->DispatchBeforeUnload(false);
    return true;
  }
  ContinueClose(approved);
  return true;
}

void Desktop::QuickViewSession::ContinueClose(bool owner_preflight) {
  phase_ = Phase::kClosing;
  auto close =
      base::BindOnce(
          [](base::WeakPtr<QuickViewSession> session) {
            if (session && session->Current() && session->owned_page_ &&
                session->phase_ == Phase::kClosing) {
              if (!session->SourceCloseStillValid() ||
                  session->close_document_.AsRenderFrameHostIfValid() !=
                      session->owned_page_->GetPrimaryMainFrame() ||
                  session->owned_page_->GetController().GetPendingEntry()) {
                session->error_ =
                    u"The preview changed before it could close. Try again.";
                session->CancelClose();
                return;
              }
              if (session->Presented())
                session->desktop_->AnimateQuickViewClose(base::BindOnce(
                    &QuickViewSession::CloseAfterMotion, session));
              else
                session->CloseAfterMotion();
            }
          },
          weak_.GetWeakPtr());
  const auto self = weak_.GetWeakPtr();
  if (owner_preflight)
    std::move(close).Run();
  else
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, std::move(close));
  if (self && Current())
    desktop_->RefreshQuickViewPresentation();
}

void Desktop::QuickViewSession::CloseAfterMotion() {
  if (!Current() || !owned_page_ || phase_ != Phase::kClosing ||
      close_page_requested_)
    return;
  if (!SourceCloseStillValid() ||
      close_document_.AsRenderFrameHostIfValid() !=
          owned_page_->GetPrimaryMainFrame() ||
      owned_page_->GetController().GetPendingEntry()) {
    error_ = u"The preview changed before it could close. Try again.";
    CancelClose();
    return;
  }
  close_page_requested_ = true;
  const auto self = weak_.GetWeakPtr();
  owned_page_->ClosePage();
  if (self && Current())
    desktop_->RefreshQuickViewPresentation();
}

void Desktop::QuickViewSession::CancelClose() {
  CancelSourceClose();
  close_page_requested_ = false;
  if (!workspace_->FinishQuickViewClose(id_, instance_, close_token_, false,
                                        window_)) {
    error_ = u"Could not cancel this preview's close request.";
  } else {
    close_token_.clear();
    phase_ = Phase::kLive;
  }
  desktop_->RefreshQuickViewPresentation();
}

NavigationCheck::Result Desktop::QuickViewSession::CheckNavigation(
    content::NavigationHandle& navigation) {
  if (!Current() || !owned_page_ ||
      navigation.GetWebContents() != owned_page_.get() ||
      phase_ != Phase::kLive ||
      !desktop_->MatchesRetainedQuickViewSource(source_) ||
      !desktop_->MatchesQuickViewProfile(source_, owned_page_.get()) ||
      !CanNavigate(navigation.GetURL())) {
    error_ = u"This address cannot open in this preview's profile.";
    if (desktop_)
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Desktop::RefreshQuickViewPresentation, desktop_));
    return content::NavigationThrottle::BLOCK_REQUEST;
  }
  return content::NavigationThrottle::PROCEED;
}

content::WebContents* Desktop::QuickViewSession::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (!Current() || source != owned_page_.get() || phase_ != Phase::kLive ||
      (params.source_site_instance &&
       params.source_site_instance->GetBrowserContext() !=
           source->GetBrowserContext()) ||
      params.disposition != WindowOpenDisposition::kCurrentTab ||
      !IsPageURL(params.url) || !CanNavigate(params.url))
    return nullptr;
  const auto page = source->GetWeakPtr();
  auto navigation = source->GetController().LoadURLWithParams(
      content::NavigationController::LoadURLParams(params));
  if (callback && navigation)
    std::move(callback).Run(*navigation);
  return page.get();
}

content::WebContents* Desktop::QuickViewSession::AddNewContents(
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

bool Desktop::QuickViewSession::ShouldResumeRequestsForCreatedWindow() {
  return false;
}
bool Desktop::QuickViewSession::IsContentsActive(
    content::WebContents* contents) {
  return Presented() && contents == page();
}
void Desktop::QuickViewSession::ActivateContents(
    content::WebContents* contents) {
  if (!contents || !Current() || !desktop_->CanFocusQuickView(contents))
    return;
  desktop_->FocusQuickView(*contents);
}

content::JavaScriptDialogManager*
Desktop::QuickViewSession::GetJavaScriptDialogManager(content::WebContents*) {
  return javascript_dialogs::AppModalDialogManager::GetInstance();
}

content::KeyboardEventProcessingResult
Desktop::QuickViewSession::PreHandleKeyboardEvent(
    content::WebContents* contents,
    const input::NativeWebKeyboardEvent& event) {
  if (!Presented() || contents != page() ||
      !desktop_->CanFocusQuickView(contents))
    return content::KeyboardEventProcessingResult::NOT_HANDLED;
  return desktop_->PreHandleKeyboardEvent(source_.page.get(), event);
}

bool Desktop::QuickViewSession::HandleKeyboardEvent(
    content::WebContents* contents,
    const input::NativeWebKeyboardEvent& event) {
  using Key = blink::WebInputEvent;
  if (!Current() || contents != page() ||
      event.GetType() != Key::Type::kRawKeyDown ||
      (event.GetModifiers() & Key::kIsComposing))
    return false;
  const int modifiers = event.GetModifiers() & Key::kKeyModifiers;
  if (!((event.windows_key_code == ui::VKEY_ESCAPE && !modifiers) ||
        (event.windows_key_code == ui::VKEY_W &&
         modifiers == Key::kControlKey)))
    return false;
  if (!(event.GetModifiers() & Key::kIsAutoRepeat))
    desktop_->RequestQuickViewClose();
  return true;
}

void Desktop::QuickViewSession::BeforeUnloadFired(
    content::WebContents* contents,
    bool proceed,
    bool* fire_unload) {
  *fire_unload = false;
  if (!Current() || contents != page())
    return;
  if (desktop_->closing_ && !desktop_->unloading_ &&
      desktop_->checking_page_ == contents) {
    desktop_->BeforeUnloadFired(contents, proceed, fire_unload);
    return;
  }
  if (phase_ != Phase::kChecking)
    return;
  DevToolsWindow::OnPageCloseCanceled(contents);
  const auto self = weak_.GetWeakPtr();
  const bool resumed =
      !desktop_->quick_view_ || desktop_->SetQuickViewPromptPresented(false);
  if (!self || !Current())
    return;
  prompt_resume_pending_ = !resumed;
  if (!resumed && !presentation_failed_)
    error_ =
        u"The preview is still open. Restore this window to show it again.";
  if (proceed &&
      close_document_.AsRenderFrameHostIfValid() ==
          contents->GetPrimaryMainFrame() &&
      !contents->GetController().GetPendingEntry())
    ContinueClose();
  else
    CancelClose();
}

void Desktop::QuickViewSession::CloseContents(content::WebContents* contents) {
  if (!Current() || contents != owned_page_.get())
    return;
  if (phase_ != Phase::kClosing) {
    StartClose(false);
    return;
  }
  // A renderer close request cannot skip the approved presentation exit.
  if (!close_page_requested_)
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Desktop::FinishQuickViewClose, desktop_, id_, instance_));
}

void Desktop::QuickViewSession::NavigationStateChanged(
    content::WebContents*,
    content::InvalidateTypes changed) {
  if (!Current())
    return;
  const auto owner = desktop_;
  if (changed & content::INVALIDATE_TYPE_ICON)
    owner->QuickViewFaviconChanged();
  if (owner)
    owner->RefreshQuickViewPresentation();
}
void Desktop::QuickViewSession::LoadingStateChanged(content::WebContents*,
                                                    bool) {
  if (Current())
    desktop_->RefreshQuickViewPresentation();
}
void Desktop::QuickViewSession::DidFinishNavigation(
    content::NavigationHandle* navigation) {
  if (Current() && navigation->IsInPrimaryMainFrame() &&
      navigation->HasCommitted()) {
#if !BUILDFLAG(IS_WIN)
    // Windows displays the renderer error document in the preview.
    if (navigation->IsErrorPage())
      error_ = u"This preview could not load the page.";
#endif
    desktop_->RefreshQuickViewPresentation();
  }
}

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

#if BUILDFLAG(IS_WIN)
base::ScopedClosureRunner Desktop::AcquirePinnedGlanceAdoption(
    const std::string& instance) {
  auto owner = parts_ ? parts_->RetainRegisteredWindow(this) : nullptr;
  if (!owner || !CanTraversePageFocus() ||
      (!RegularBrowsingContainerAvailable() &&
       !CanRestoreGlanceDestination()) ||
      instance.empty() || !glance_adoptions_.insert(instance).second)
    return {};
  return base::ScopedClosureRunner(base::BindOnce(
      [](const std::shared_ptr<Desktop>& owner, const std::string& instance) {
        owner->glance_adoptions_.erase(instance);
      },
      owner, instance));
}

bool Desktop::BeginPinnedGlanceReplacement() {
  if (glance_adoptions_.empty() || closing_ || unloading_ || checking_page_ ||
      !close_checks_.empty() || !tab_closes_.empty() || profile_replacement_ ||
      retiring_profile_page_ || switching_space_ ||
      (regular_restore_busy_ && !glance_replacement_pending_))
    return false;
  glance_replacement_pending_ = true;
  return SetRegularRestoreBusy(true);
}

bool Desktop::CompletePinnedGlanceReplacement() {
  if (!glance_replacement_pending_ || !SetRegularRestoreBusy(false))
    return false;
  glance_replacement_pending_ = false;
  return RegularBrowsingContainerAvailable();
}

void Desktop::PreparePinnedGlanceDestination(
    const std::string& id,
    base::OnceCallback<void(std::string)> ready) {
  if (!parts_ || !parts_->RetainRegisteredWindow(this) ||
      !CanTraversePageFocus() ||
      (!RegularBrowsingContainerAvailable() &&
       !CanRestoreGlanceDestination())) {
    std::move(ready).Run("The destination window changed.");
    return;
  }
  const auto space = swift_workspace_->Space(id, regular_window_.get());
  const auto pending = PendingProfiles(space);
  if (space.space_id != id || !pending) {
    std::move(ready).Run("The destination Space changed.");
    return;
  }
  LoadWorkspaceProfiles(*pending, std::move(ready));
}

bool Desktop::AdoptPinnedGlancePage(
    const PinnedGlancePromotion& intent,
    const std::string& id,
    std::unique_ptr<content::WebContents>& page) {
  // Registration is memory-only and survives a retired HWND. The exact lease
  // blocks ordinary close until the saved page has a usable presentation.
  if (intent.destination.get() != this || !parts_ || !page ||
      !glance_adoptions_.contains(id) || closing_ || unloading_ ||
      checking_page_ || !tab_closes_.empty() || profile_replacement_ ||
      retiring_profile_page_)
    return false;
  const auto space =
      swift_workspace_->Space(intent.space, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (space.space_id != intent.space || tab == space.tabs.end() ||
      tab->url.spec() != intent.url ||
      LoadedProfile(tab->profile_id) != page->GetBrowserContext() ||
      std::ranges::any_of(tabs_, [&](const auto& existing) {
        return TabState::Get(existing.get())->id == id;
      }))
    return false;
  page->SetDelegate(nullptr);
  page->RemoveUserData(&kNavigationCheckKey);
  auto* retained = page.get();
  Add(std::move(page), tab->selected && active_space_id_ == intent.space, id,
      intent.space);
  auto* state = TabState::Get(retained);
  state->saved_url = tab->url;
  state->saved_title = tab->title;
  return true;
}

bool Desktop::FinishPinnedGlancePage(const PinnedGlancePromotion& intent,
                                     const std::string& id,
                                     content::WebContents* page) {
  if (intent.destination.get() != this || !parts_ || !page ||
      parts_->RetainRegisteredWindow(this) != intent.destination ||
      !CanTraversePageFocus() || !RegularBrowsingContainerAvailable() ||
      !std::ranges::any_of(
          tabs_, [page](const auto& owned) { return owned.get() == page; }))
    return false;
  const auto* state = TabState::Get(page);
  const auto space =
      swift_workspace_->Space(intent.space, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (!state || state->id != id || state->space_id != intent.space ||
      space.space_id != intent.space || tab == space.tabs.end() ||
      LoadedProfile(tab->profile_id) != page->GetBrowserContext())
    return false;
  const auto current = swift_workspace_->Space({}, regular_window_.get());
  if (current.space_id != intent.space || !tab->selected) {
    NotifyOtherWindowOfWorkspaceChange();
    return true;
  }
  RestoreSpace(space, false);
  if (!RegularBrowsingContainerAvailable() || active() != page ||
      !RegularPageMounted(page))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

bool Desktop::OpenGlanceRegularWorkspace(Desktop& primary) {
  CHECK(!swift_workspace_);
  if (!primary.swift_workspace_ || !primary.parts_)
    return false;
  auto window = primary.swift_workspace_->OpenRegularWindow(nullptr);
  if (!window)
    return false;
  const auto space = primary.swift_workspace_->Space({}, window.get());
  if (space.space_id.empty() || !primary.LoadedProfile(space.profile_id) ||
      std::ranges::any_of(space.tabs, &WorkspaceSpace::Tab::selected))
    return false;
  primary_ = &primary;
  swift_workspace_ = primary.swift_workspace_.get();
  regular_window_ = std::move(window);
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  return true;
}

void Desktop::ShowGlanceRegularDestination(
    Desktop&,
    const GlanceDestinationSource&,
    base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(false);
}

void Desktop::ShowPinnedGlanceReplacement(
    Desktop&,
    const GlanceDestinationSource&,
    base::OnceClosure,
    base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(false);
}

void Desktop::ShutdownPinnedGlances() {}
#endif

#if BUILDFLAG(IS_WIN)
#include "aven_desktop/application_quit_owner.h"
#endif

Desktop::Desktop(Profile* profile) : profile_(profile) {
  if (auto* search = TemplateURLServiceFactory::GetForProfile(profile_))
    search->Load();
}

Desktop::~Desktop() {
#if BUILDFLAG(IS_WIN)
  ApplicationCloseRetired(false);
#endif
  CancelSpaceProfileChange({});
#if BUILDFLAG(IS_WIN)
  if (parts_)
    retirement_observation_ = parts_->ObserveRegularOwnerRetirement();
  // Release self-requested leases while this owner and its Core handle are
  // live.
  for (const auto& page : tabs_) {
    if (auto* state = TabState::Get(page.get()))
      state->CancelRendererClose();
  }
#endif
}

bool Desktop::SelectCreatedTab(const std::string& space,
                               const std::string& tab) {
  return space == active_space_id_ && !TabInOtherWindow(tab) &&
         SelectRegularTab(tab);
}

void Desktop::ShowCreatedTabToast(const std::string& space,
                                  const std::string& tab,
                                  bool duplicate) {}
void Desktop::ShowRendererProfileWarning() {}

bool Desktop::IsMountedQuickViewSource(const QuickViewSource&) const {
  return false;
}

bool Desktop::CanPresentQuickView(const QuickViewSource&) const {
  return false;
}
bool Desktop::MountQuickView(const QuickViewSource&,
                             content::WebContents&,
                             bool) {
  return false;
}
void Desktop::FocusQuickView(content::WebContents&) {}
void Desktop::UpdateQuickViewPresentation(const QuickViewDisplay&) {}
void Desktop::AnimateQuickViewClose(base::OnceClosure complete) {
  std::move(complete).Run();
}
bool Desktop::SetQuickViewPromptPresented(bool) {
  return false;
}
bool Desktop::StageQuickViewPromotion(content::WebContents&,
                                      QuickViewPromotionStage) {
  return false;
}
void Desktop::RetireQuickViewPresentation(QuickViewEnd, bool) {}
bool Desktop::IsQuickViewOpen() const {
  return quick_view_ != nullptr;
}
bool Desktop::IsQuickViewPresented() const {
  return quick_view_ && !quick_view_->access_parked_;
}

std::vector<Desktop::QuickViewSession*> Desktop::QuickViews() const {
  std::vector<QuickViewSession*> result;
  if (quick_view_)
    result.push_back(quick_view_.get());
  for (const auto& [id, session] : retained_quick_views_)
    result.push_back(session.get());
  return result;
}

Desktop::QuickViewSession* Desktop::QuickViewForPage(
    content::WebContents* page) const {
  if (!page)
    return nullptr;
  for (auto* session : QuickViews())
    if (session->page() == page && page->GetDelegate() == session)
      return session;
  return nullptr;
}

bool Desktop::HasRetainedQuickView(std::string_view tab) const {
  return std::ranges::any_of(QuickViews(), [this, tab](const auto* session) {
    return session->source_.tab_id == tab &&
           IsWorkspaceProfileAccessible(session->source_.profile_id) &&
           MatchesQuickViewProfile(session->source_, session->page());
  });
}

SidebarFaviconData Desktop::QuickViewFavicon(std::string_view tab) const {
  SidebarFaviconData result;
  for (const auto* session : QuickViews()) {
    if (session->source_.tab_id == tab && session->Current() &&
        MatchesRetainedQuickViewSource(session->source_) &&
        MatchesQuickViewProfile(session->source_, session->page())) {
      result.live = LivePageFavicon(session->page());
      break;
    }
  }
  return result;
}

void Desktop::QuickViewFaviconChanged() {}

bool Desktop::MatchesRetainedQuickViewSource(
    const QuickViewSource& source) const {
  auto* page = source.page.get();
  if (!page || page->GetDelegate() != this || page->IsBeingDestroyed() ||
      page->IsCrashed() || !IsWorkspacePageAccessible(page))
    return false;
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  return state && !state->close_committed && !state->pending_web_navigation &&
         state->id == source.tab_id && state->space_id == source.space_id &&
         profile && *profile == source.profile_id &&
         LoadedProfile(*profile) == page->GetBrowserContext();
}

void Desktop::SynchronizeQuickViewSelection(bool restore) {
  if (synchronizing_quick_views_ || closing_ || !tab_closes_.empty())
    return;
  const auto owner = weak_.GetWeakPtr();
  synchronizing_quick_views_ = true;
  base::ScopedClosureRunner guard(base::BindOnce(
      [](base::WeakPtr<Desktop> owner) {
        if (owner)
          owner->synchronizing_quick_views_ = false;
      },
      owner));
  if (quick_view_ && quick_view_->source_.page.get() != active()) {
    if (quick_view_->phase_ != QuickViewSession::Phase::kLive)
      return;
    const auto session = quick_view_->weak_.GetWeakPtr();
    RetireQuickViewPresentation(QuickViewEnd::kOwnerRetired, false);
    if (!owner || !session || quick_view_.get() != session.get())
      return;
    const auto id = session->source_.tab_id;
    retained_quick_views_.emplace(id, std::move(quick_view_));
  }
  if (!restore || quick_view_ || !active())
    return;
  const auto* state = TabState::Get(active());
  if (!state)
    return;
  const auto found = retained_quick_views_.find(state->id);
  if (found == retained_quick_views_.end() ||
      found->second->phase_ != QuickViewSession::Phase::kLive ||
      !MatchesRetainedQuickViewSource(found->second->source_) ||
      !MatchesQuickViewProfile(found->second->source_, found->second->page()))
    return;
  auto source = found->second->source_;
  source.document = active()->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  source.anchor_dip.reset();
  if (!CanPresentQuickView(source))
    return;
  quick_view_ = std::move(found->second);
  retained_quick_views_.erase(found);
  quick_view_->source_ = source;
  const auto session = quick_view_->weak_.GetWeakPtr();
  const bool mounted = MountQuickView(source, *session->page(), true);
  if (!owner || !session || quick_view_.get() != session.get())
    return;
  if (!mounted) {
    RetireQuickViewPresentation(QuickViewEnd::kOwnerRetired, false);
    if (owner && session && quick_view_.get() == session.get())
      retained_quick_views_.emplace(source.tab_id, std::move(quick_view_));
    return;
  }
  RefreshQuickViewPresentation();
}

bool Desktop::CanFocusQuickView(content::WebContents* page) const {
  return page && quick_view_ && quick_view_->Current() &&
         !quick_view_->access_parked_ &&
         quick_view_->owned_page_.get() == page &&
         quick_view_->phase_ == QuickViewSession::Phase::kLive &&
         !quick_view_->presentation_failed_ &&
         !quick_view_->prompt_resume_pending_ && CanTraversePageFocus() &&
         MatchesQuickViewSource(quick_view_->source_) &&
         MatchesQuickViewProfile(quick_view_->source_, page);
}

std::optional<Desktop::QuickViewSource> Desktop::QuickViewSourceFor(
    content::WebContents* page,
    const QuickViewSource* mounted_source) const {
  const auto visible = [&] {
    const auto visibility = page->GetVisibility();
    return visibility == content::Visibility::VISIBLE ||
           (visibility == content::Visibility::OCCLUDED && mounted_source &&
            mounted_source->page.get() == page &&
            IsMountedQuickViewSource(*mounted_source));
  };
  if (!swift_workspace_ || !swift_workspace_->SupportsQuickView() ||
      !CanTraversePageFocus() || !page || page->GetDelegate() != this ||
      page->IsBeingDestroyed() || page->IsCrashed() || !InActiveSpace(page) ||
      !visible() || !page->GetRenderWidgetHostView() ||
      !page->GetRenderWidgetHostView()->IsShowing())
    return std::nullopt;
  const auto* state = TabState::Get(page);
  auto* frame = page->GetPrimaryMainFrame();
  const auto* profile = ProfileID(page);
  if (!state || state->close_committed || state->pending_web_navigation ||
      !frame || !frame->IsRenderFrameLive() || !profile ||
      LoadedProfile(*profile) != page->GetBrowserContext())
    return std::nullopt;
  const auto split = GetActiveSplit();
  if (page != active() &&
      (!split || std::ranges::find(split->pages, page) == split->pages.end()))
    return std::nullopt;
  return QuickViewSource{page->GetWeakPtr(), frame->GetWeakDocumentPtr(),
                         state->id,          state->space_id,
                         *profile,           std::nullopt};
}

bool Desktop::MatchesQuickViewSource(const QuickViewSource& source,
                                     bool require_visible) const {
#if BUILDFLAG(IS_WIN)
  if (!IsWorkspacePageAccessible(source.page.get()))
    return false;
#endif
  if (require_visible) {
    const auto current = QuickViewSourceFor(source.page.get(), &source);
    return current && current->document.AsRenderFrameHostIfValid() &&
           current->document.AsRenderFrameHostIfValid() ==
               source.document.AsRenderFrameHostIfValid() &&
           current->tab_id == source.tab_id &&
           current->space_id == source.space_id &&
           current->profile_id == source.profile_id;
  }
  // Reversible promotion staging may detach the retained source's main view.
  auto* page = source.page.get();
  const auto* frame = source.document.AsRenderFrameHostIfValid();
  if (!CanTraversePageFocus() || !page || page->GetDelegate() != this ||
      page->IsBeingDestroyed() || page->IsCrashed() || !InActiveSpace(page) ||
      !frame || frame != page->GetPrimaryMainFrame())
    return false;
  const auto split = GetActiveSplit();
  if (page != active() &&
      (!split || std::ranges::find(split->pages, page) == split->pages.end()))
    return false;
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  return state && !state->close_committed && !state->pending_web_navigation &&
         state->id == source.tab_id && state->space_id == source.space_id &&
         profile && *profile == source.profile_id &&
         LoadedProfile(*profile) == page->GetBrowserContext();
}

std::optional<Desktop::QuickViewSource> Desktop::CaptureHoverSource(
    content::WebContents* page) const {
  return QuickViewSourceFor(page);
}
bool Desktop::MatchesHoverSource(const QuickViewSource& source) const {
  return MatchesQuickViewSource(source);
}
std::optional<int32_t> Desktop::HoverModifier() const {
  return swift_workspace_ ? swift_workspace_->HoverModifier() : std::nullopt;
}
std::u16string Desktop::SetHoverModifier(int32_t value) {
  if (closing_ || !swift_workspace_)
    return u"Link previews are unavailable.";
  const auto error = swift_workspace_->SetHoverModifier(value);
  if (error.empty())
    NotifyOtherWindowOfWorkspaceChange();
  return error;
}
std::string Desktop::HoverProfile(const QuickViewSource& source,
                                  const GURL& url,
                                  const std::string& preview_profile,
                                  bool can_reopen) const {
  return MatchesQuickViewSource(source)
             ? swift_workspace_->HoverProfile(source, url, preview_profile,
                                              can_reopen, regular_window_.get())
             : std::string();
}
void Desktop::PrepareHoverProfile(
    std::string profile,
    base::OnceCallback<void(std::u16string)> ready) {
  EnsurePinnedLibraryProfile(std::move(profile), std::move(ready));
}
Profile* Desktop::HoverBrowserProfile(const std::string& profile) const {
  return IsWorkspaceProfileAccessible(profile) ? LoadedProfile(profile)
                                               : nullptr;
}
bool Desktop::MatchesQuickViewProfile(const QuickViewSource& source,
                                      content::WebContents* page) const {
  const auto& id = source.preview_profile_id.empty()
                       ? source.profile_id
                       : source.preview_profile_id;
  return page && IsWorkspaceProfileAccessible(id) &&
         LoadedProfile(id) == page->GetBrowserContext();
}
bool Desktop::PromoteHoverPreview(QuickViewSource source,
                                  const GURL& url,
                                  std::string profile,
                                  std::unique_ptr<content::WebContents> page) {
  if (!MatchesQuickViewSource(source) ||
      HoverProfile(source, url, profile, false) != profile || !page ||
      HoverBrowserProfile(profile) != page->GetBrowserContext())
    return false;
  source.preview_profile_id = std::move(profile);
  return BeginQuickView(std::move(source), url, AVEN_LINK_SHIFT_ONLY,
                        std::move(page), false, true) != nullptr;
}

bool Desktop::PreHandleMouseEvent(content::WebContents* page,
                                  const blink::WebMouseEvent& event) {
  if (event.GetType() == blink::WebInputEvent::Type::kMouseDown &&
      swift_workspace_ && swift_workspace_->SupportsQuickView()) {
    auto* state =
        page && page->GetDelegate() == this ? TabState::Get(page) : nullptr;
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    if (state && frame) {
      std::optional<gfx::PointF> anchor;
      if (auto* view = page->GetRenderWidgetHostView()) {
        const auto point = event.PositionInScreen();
        const auto bounds = view->GetViewBounds();
        const gfx::PointF relative(point.x() - bounds.x(),
                                   point.y() - bounds.y());
        if (std::isfinite(relative.x()) && std::isfinite(relative.y()) &&
            relative.x() >= 0 && relative.y() >= 0 &&
            relative.x() < bounds.width() && relative.y() < bounds.height())
          anchor = relative;
      }
      state->quick_view_gesture = QuickViewGesture{
          base::TimeTicks::Now(), frame->GetWeakDocumentPtr(),
          event.GetModifiers() &
              (blink::WebInputEvent::kShiftKey |
               blink::WebInputEvent::kControlKey |
               blink::WebInputEvent::kAltKey | blink::WebInputEvent::kMetaKey),
          anchor};
    }
  }
  return false;
}

std::optional<std::pair<Desktop::QuickViewSource, uint32_t>>
Desktop::QuickViewLink(content::WebContents* page,
                       const GURL& url,
                       bool opens_new_page,
                       bool from_context_menu) const {
  if (quick_view_ || !IsPageURL(url)) {
    VLOG(1) << "AVEN_QV_ADMIT stage=2 accepted=0 child="
            << static_cast<int>(regular_window_ != nullptr)
            << " source=-1 platform=-1 gesture=-1 document=-1 age_us=-1 "
               "flags=-1 core=-1";
    return std::nullopt;
  }
  auto source = QuickViewSourceFor(page);
  if (!source) {
    VLOG(1) << "AVEN_QV_ADMIT stage=3 accepted=0 child="
            << static_cast<int>(regular_window_ != nullptr)
            << " source=0 platform=-1 gesture=-1 document=-1 age_us=-1 "
               "flags=-1 core=-1";
    return std::nullopt;
  }
  if (!CanPresentQuickView(*source)) {
    VLOG(1) << "AVEN_QV_ADMIT stage=4 accepted=0 child="
            << static_cast<int>(regular_window_ != nullptr)
            << " source=1 platform=0 gesture=-1 document=-1 age_us=-1 flags=-1 "
               "core=-1";
    return std::nullopt;
  }
  int modifiers = 0;
  const auto& gesture = TabState::Get(page)->quick_view_gesture;
  const bool gesture_present = gesture.has_value();
  const int cached_modifiers = gesture_present ? gesture->modifiers : 0;
  std::optional<base::TimeDelta> gesture_age;
  int gesture_document = -1;
  if (gesture_present &&
      (gesture_document = gesture->document.AsRenderFrameHostIfValid() ==
                          page->GetPrimaryMainFrame())) {
    gesture_age = base::TimeTicks::Now() - gesture->at;
    if (*gesture_age < base::Seconds(1)) {
      modifiers = gesture->modifiers;
      source->anchor_dip = gesture->anchor_dip;
    }
  }
  // Match Mac's last-observed-down policy; disposition never supplies
  // modifiers.
  uint32_t flags = opens_new_page ? AVEN_LINK_OPENS_NEW_PAGE : 0;
  if (from_context_menu)
    flags |= AVEN_LINK_FROM_CONTEXT_MENU;
  if (modifiers == blink::WebInputEvent::kShiftKey)
    flags |= AVEN_LINK_SHIFT_ONLY;
  else if (modifiers == 0)
    flags |= AVEN_LINK_NO_MODIFIERS;
  const int32_t presentation = swift_workspace_->ResolveQuickView(
      *source, url, flags, regular_window_.get());
  const bool accepted = presentation == AVEN_LINK_PRESENTATION_QUICK_VIEW;
  VLOG(1) << "AVEN_QV_ADMIT stage=5 accepted=" << static_cast<int>(accepted)
          << " child=" << static_cast<int>(regular_window_ != nullptr)
          << " source=1 platform=1 gesture="
          << static_cast<int>(gesture_present)
          << " document=" << gesture_document
          << " age_us=" << (gesture_age ? gesture_age->InMicroseconds() : -1)
          << " cached_modifiers=" << cached_modifiers
          << " modifiers=" << modifiers << " flags=" << flags
          << " core=" << presentation;
  if (!accepted)
    return std::nullopt;
  return std::pair(std::move(*source), flags);
}

bool Desktop::ShouldResumeRequestsForCreatedWindow() {
#if BUILDFLAG(IS_WIN)
  if (SupportsRendererTabAdoption())
    return false;
#endif
  if (quick_view_)
    return false;
  if (swift_workspace_ && swift_workspace_->SupportsQuickView()) {
    for (const auto& page : tabs_) {
      const auto source = QuickViewSourceFor(page.get());
      if (source && CanPresentQuickView(*source))
        return false;
    }
  }
  return true;
}

content::WebContents* Desktop::BeginQuickView(
    QuickViewSource source,
    const GURL& url,
    uint32_t flags,
    std::unique_ptr<content::WebContents> created,
    bool resume_created,
    bool hover) {
  if (quick_view_ || HasRetainedQuickView(source.tab_id) ||
      !MatchesQuickViewSource(source) || !CanPresentQuickView(source) ||
      !IsPageURL(url) ||
      (created && (!MatchesQuickViewProfile(source, created.get()) ||
                   created->GetUserData(&kNavigationCheckKey)))) {
    VLOG(1) << "AVEN_QV_ADMIT stage=9 begin_entry=0";
    return nullptr;
  }
  const std::string instance =
      base::ToUpperASCII(base::Uuid::GenerateRandomV4().AsLowercaseString());
  auto id = hover ? swift_workspace_->BeginHoverQuickView(source, url, instance,
                                                          regular_window_.get())
                  : swift_workspace_->BeginQuickView(
                        source, url, flags, instance, regular_window_.get());
  if (id.empty()) {
    VLOG(1) << "AVEN_QV_ADMIT stage=9 core_begin=0";
    return nullptr;
  }
  if (!created) {
    content::WebContents::CreateParams params(source.page->GetBrowserContext());
    params.initially_hidden = true;
    created = content::WebContents::Create(params);
  }
  quick_view_ = std::make_unique<QuickViewSession>(
      *this, source, std::move(id), instance, std::move(created));
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  const auto page = quick_view_->page()->GetWeakPtr();
  const bool mounted = MountQuickView(source, *page);
  if (!owner || !session || quick_view_.get() != session.get()) {
    VLOG(1) << "AVEN_QV_ADMIT stage=9 mount_lifetime=0";
    return nullptr;
  }
  if (!mounted || !MatchesQuickViewSource(source)) {
    VLOG(1) << "AVEN_QV_ADMIT stage=9 mounted=" << static_cast<int>(mounted)
            << " source=" << (mounted ? 0 : -1);
    RetireQuickViewPresentation(QuickViewEnd::kCreationFailed, false);
    if (owner && session && quick_view_.get() == session.get())
      quick_view_.reset();
    return nullptr;
  }
  if (resume_created) {
    // ShowCreatedWindow sets pending resume before AddNewContents. Never resume
    // a renderer-created request from inside that ownership-transfer callback.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> pending_owner,
               base::WeakPtr<QuickViewSession> pending_session,
               base::WeakPtr<content::WebContents> pending_page) {
              if (pending_owner && pending_session && pending_page &&
                  pending_session->Current() &&
                  pending_session->phase_ == QuickViewSession::Phase::kLive &&
                  pending_owner->MatchesRetainedQuickViewSource(
                      pending_session->source_))
                pending_page->ResumeLoadingCreatedWebContents();
            },
            owner, session, page));
  }
  RefreshQuickViewPresentation();
  if (owner && session)
    Update();
  return owner && session ? page.get() : nullptr;
}

void Desktop::RefreshQuickViewPresentation() {
  if (!quick_view_)
    return;
  const auto* page = quick_view_->page();
  UpdateQuickViewPresentation(
      {page ? page->GetLastCommittedURL() : GURL(), quick_view_->error_,
       quick_view_->CanPromote(),
       quick_view_->phase_ == QuickViewSession::Phase::kClosing});
}

void Desktop::FailQuickViewPresentation(content::WebContents& preview,
                                        bool unrevealed) {
  if (!quick_view_ || quick_view_->owned_page_.get() != &preview)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  if (unrevealed && session->phase_ == QuickViewSession::Phase::kLive) {
    RetireQuickViewPresentation(QuickViewEnd::kCreationFailed, false);
    if (owner && session && quick_view_.get() == session.get())
      quick_view_.reset();
    return;
  }
  session->presentation_failed_ = true;
  session->error_ =
      u"Quick View could not be shown. Close this preview to return.";
  RequestQuickViewClose();
  if (owner && session && quick_view_.get() == session.get())
    RefreshQuickViewPresentation();
}

void Desktop::RestoreQuickViewPresentation() {
  if (!quick_view_ || !quick_view_->prompt_resume_pending_ || closing_ ||
      quick_view_->phase_ != QuickViewSession::Phase::kLive)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  // A synchronous layout from the hook must not start a second resume.
  session->prompt_resume_pending_ = false;
  const bool resumed = SetQuickViewPromptPresented(false);
  if (!owner || !session || quick_view_.get() != session.get())
    return;
  session->prompt_resume_pending_ = !resumed;
  if (resumed) {
    if (!session->presentation_failed_)
      session->error_.clear();
    RefreshQuickViewPresentation();
  }
}

void Desktop::RequestQuickViewClose() {
  if (!quick_view_ || closing_)
    return;
  if (quick_view_->phase_ == QuickViewSession::Phase::kCommitted) {
    CompleteQuickViewPromotion();
    return;
  }
  quick_view_->StartClose(false);
}

void Desktop::FinishQuickViewClose(std::string id, std::string instance) {
  QuickViewSession* found = nullptr;
  for (auto* candidate : QuickViews())
    if (candidate->id_ == id && candidate->instance_ == instance)
      found = candidate;
  if (!found || found->phase_ != QuickViewSession::Phase::kClosing)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = found->weak_.GetWeakPtr();
  if (session->Presented()) {
    const bool restore = !closing_ && MatchesQuickViewSource(session->source_);
    RetireQuickViewPresentation(QuickViewEnd::kClosed, restore);
  }
  if (!owner || !session || !session->Current())
    return;
#if BUILDFLAG(IS_WIN)
  if (application_close_ && application_close_->committing) {
    auto* const retired = session->page();
    std::erase_if(application_close_->pages, [retired](const auto& target) {
      return target.page.get() == retired;
    });
  }
#endif
  const auto source = session->close_source_ ? session->source_.page : nullptr;
  const auto consent = session->source_close_document_;
  const bool last = session->close_source_window_;
  session->CancelSourceClose();
  if (session->Presented())
    quick_view_.reset();
  else
    retained_quick_views_.erase(session->source_.tab_id);
  if (source) {
    RequestTabClose(source.get(), last, &consent);
    if (!owner)
      return;
  }
  if (closing_ && !unloading_) {
    CheckWindowClose();
    return;
  }
  if (unloading_ && tabs_.empty() && QuickViews().empty())
    CloseWindow();
  else
    Update();
}

void Desktop::PromoteQuickView() {
  if (!quick_view_)
    return;
  if (quick_view_->phase_ == QuickViewSession::Phase::kCommitted) {
    CompleteQuickViewPromotion();
    return;
  }
  if (!quick_view_->CanPromote())
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  const auto page = session->page()->GetWeakPtr();
  const auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const GURL address = page->GetLastCommittedURL();
  session->phase_ = QuickViewSession::Phase::kPromoting;
  const bool prepared =
      StageQuickViewPromotion(*page, QuickViewPromotionStage::kPrepare);
  if (!owner || !session || quick_view_.get() != session.get() || !page)
    return;
  std::string adopted;
  std::u16string error;
  if (prepared && !closing_ && CanTraversePageFocus() &&
      MatchesQuickViewSource(session->source_, false) &&
      document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame() &&
      address == page->GetLastCommittedURL() &&
      !page->GetController().GetPendingEntry()) {
    std::tie(adopted, error) = swift_workspace_->PromoteQuickView(
        session->id_, session->instance_,
        session->source_.preview_profile_id.empty()
            ? session->source_.profile_id
            : session->source_.preview_profile_id,
        address, page->GetTitle(), regular_window_.get());
  }
  if (adopted.empty()) {
    const bool restored =
        StageQuickViewPromotion(*page, QuickViewPromotionStage::kRollback);
    if (owner && session && quick_view_.get() == session.get()) {
      session->phase_ = QuickViewSession::Phase::kLive;
      session->presentation_failed_ = !restored;
      session->error_ = error.empty() ? u"Could not open this preview as a tab."
                                      : std::move(error);
      RefreshQuickViewPresentation();
    }
    return;
  }
  session->core_retired_ = true;
  session->phase_ = QuickViewSession::Phase::kCommitted;
  CompleteQuickViewPromotion();
}

void Desktop::CompleteQuickViewPromotion() {
  if (!quick_view_ ||
      quick_view_->phase_ != QuickViewSession::Phase::kCommitted)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  auto* page = session->page();
  if (!page || space.space_id.empty()) {
    session->error_ =
        u"The tab was saved, but its browser window is not ready. Try again.";
    RefreshQuickViewPresentation();
    return;
  }
  if (session->owned_page_) {
    session->Observe(nullptr);
    page->SetDelegate(nullptr);
    page->RemoveUserData(&kNavigationCheckKey);
    session->adopted_page_ = page->GetWeakPtr();
    if (regular_window_)
      regular_window_->tab_ids.insert(session->id_);
    // Register the existing live page before restore can create placeholders.
    Add(std::move(session->owned_page_), true, session->id_, space.space_id);
#if BUILDFLAG(IS_WIN)
    const auto tab =
        std::ranges::find(space.tabs, session->id_, &WorkspaceSpace::Tab::id);
    if (tab != space.tabs.end()) {
      auto* state = TabState::Get(page);
      state->saved_url = tab->url;
      state->saved_title = tab->title;
    }
#endif
    RestoreSpace(space, false);
  }
  if (!owner || !session || quick_view_.get() != session.get() ||
      !session->page())
    return;
  const bool committed = StageQuickViewPromotion(
      *session->page(), QuickViewPromotionStage::kCommit);
  if (!owner || !session || quick_view_.get() != session.get())
    return;
  if (!committed) {
    session->error_ =
        u"The tab was saved, but Aven could not finish showing it. Try again.";
    RefreshQuickViewPresentation();
    return;
  }
  const auto adopted_page = session->page()->GetWeakPtr();
  RetireQuickViewPresentation(QuickViewEnd::kPromoted, false);
  if (!owner || !session || quick_view_.get() != session.get())
    return;
  quick_view_.reset();
  Update();
  if (!owner)
    return;
  if (adopted_page && active() == adopted_page.get() &&
      CanFocusAfterSpaceSwitch())
    FocusRegularTabWhenActive(adopted_page.get());
  if (owner)
    NotifyOtherWindowOfWorkspaceChange();
}

bool Desktop::CanCreatePinnedWorkspaceEntry(
    std::string_view expected_space) const {
#if BUILDFLAG(IS_WIN)
  if (IsDetachedWindow())
    return false;
#endif
  if ((!owned_swift_workspace_ && !IsRegularChild()) ||
      (IsRegularChild() && !swift_workspace_->SupportsRegularCreate()) ||
      expected_space.empty() || expected_space != active_space_id_ ||
      !CanTraversePageFocus() || !CanSwitchSpace()) {
    return false;
  }
  const auto current = swift_workspace_->Space({}, regular_window_.get());
  return current.space_id == expected_space &&
         current.profile_id == space_profile_id_ &&
         LoadedProfile(current.profile_id);
}

uint32_t Desktop::QueryPinnedWorkspaceCreate(
    std::string_view expected_space,
    std::vector<PinnedCreateProfile>* profiles) const {
  if (!CanCreatePinnedWorkspaceEntry(expected_space))
    return 0;
  if (profiles)
    *profiles = swift_workspace_->CreateProfiles(space_profile_id_);
  auto options = static_cast<uint32_t>(PinnedCreateKind::kFolder) |
                 static_cast<uint32_t>(PinnedCreateKind::kSpace);
  if (IsRegularChild() || swift_workspace_->SupportsCreateProfileSpace())
    options |= static_cast<uint32_t>(PinnedCreateKind::kProfile);
  return options;
}

bool Desktop::SupportsPinnedCreateProfileIcon() const {
  return IsRegularChild()
             ? swift_workspace_->SupportsRegularCreate()
             : owned_swift_workspace_ &&
                   swift_workspace_->SupportsCreateProfileSpaceWithIcon();
}

bool Desktop::CreatePinnedWorkspaceEntry(
    PinnedCreateKind kind,
    std::string expected_space,
    std::string profile_id,
    std::u16string_view name,
    std::u16string_view icon,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> report_failure) {
  const auto title = base::TrimWhitespace(name, base::TRIM_ALL);
  icon = base::TrimWhitespace(icon, base::TRIM_ALL);
  if (title.empty() || title.contains(u'\0') ||
      (kind != PinnedCreateKind::kFolder && kind != PinnedCreateKind::kSpace &&
       kind != PinnedCreateKind::kProfile) ||
      (kind == PinnedCreateKind::kSpace) != !profile_id.empty() ||
      (!icon.empty() &&
       (kind != PinnedCreateKind::kProfile || icon.contains(u'\0') ||
        !SupportsPinnedCreateProfileIcon())) ||
      !(QueryPinnedWorkspaceCreate(expected_space, nullptr) &
        static_cast<uint32_t>(kind))) {
    return false;
  }
  const auto weak = weak_.GetWeakPtr();
  if (!PrepareSpaceSwitch() || !weak || !can_activate.Run() || !weak ||
      !CanCreatePinnedWorkspaceEntry(expected_space)) {
    return false;
  }
  auto value = base::UTF16ToUTF8(title);
  if (kind == PinnedCreateKind::kFolder) {
    std::u16string ignored_error;
    const auto folder =
        IsRegularChild()
            ? std::optional(swift_workspace_->CreateRegularEntry(
                  *regular_window_, AVEN_WORKSPACE_ADD_FOLDER, expected_space,
                  space_profile_id_, {}, value, {}))
            : swift_workspace_->Apply(AVEN_WORKSPACE_ADD_FOLDER, {}, value, {},
                                      nullptr, {}, &ignored_error);
    if (!folder || folder->empty())
      return false;
    NotifyOtherWindowOfWorkspaceChange();
    Update();
    return true;
  }

  std::vector<std::string> pending;
  std::string saved_space_id;
  if (kind == PinnedCreateKind::kSpace) {
    const auto profiles = swift_workspace_->ProfileIDs();
    if (!profiles.contains(profile_id) ||
        !base::Uuid::ParseCaseInsensitive(profile_id).is_valid()) {
      return false;
    }
    if (!LoadedProfile(profile_id))
      pending.push_back(profile_id);
  } else {
    saved_space_id =
        IsRegularChild()
            ? swift_workspace_->CreateRegularEntry(
                  *regular_window_, AVEN_WORKSPACE_ADD_PROFILE, expected_space,
                  space_profile_id_, {}, value, base::UTF16ToUTF8(icon))
            : swift_workspace_->CreateProfileSpace(expected_space, value,
                                                   base::UTF16ToUTF8(icon));
    if (saved_space_id.empty())
      return false;
    const auto created =
        swift_workspace_->Space(saved_space_id, regular_window_.get());
    profile_id = created.profile_id;
    auto needed = PendingProfiles(created);
    NotifyOtherWindowOfWorkspaceChange();
    if (!needed || !created.tabs.empty() || profile_id == space_profile_id_) {
      SpaceChanged();
      if (weak) {
        std::move(report_failure)
            .Run(
                u"The Profile and Space were created, but the Space could not "
                u"open.");
      }
      return true;
    }
    pending = std::move(*needed);
  }
  switching_space_ = true;
  space_switch_canceled_ = false;
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(&Desktop::FinishPinnedWorkspaceCreate, weak,
                     std::move(expected_space), std::move(profile_id),
                     std::move(value), std::move(saved_space_id),
                     std::move(can_activate), std::move(report_failure)));
  return true;
}

void Desktop::FinishPinnedWorkspaceCreate(
    std::string expected_space,
    std::string profile_id,
    std::string name,
    std::string saved_space_id,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> report_failure,
    std::string load_error) {
  switching_space_ = false;
  const bool created_profile = !saved_space_id.empty();
  const auto weak = weak_.GetWeakPtr();
  const auto failure = [&](std::u16string message) {
    if (created_profile) {
      if (!closing_ && !space_switch_canceled_ &&
          CanCreatePinnedWorkspaceEntry(expected_space)) {
        SpaceChanged();
      }
      message =
          u"The Profile and Space were created, but the Space could not open.";
    }
    if (weak)
      std::move(report_failure).Run(std::move(message));
  };

  if (space_switch_canceled_ ||
      !CanCreatePinnedWorkspaceEntry(expected_space) || !can_activate.Run() ||
      !weak || !CanCreatePinnedWorkspaceEntry(expected_space)) {
    if (weak)
      failure(u"Could not create the Space after the active window changed.");
    return;
  }
  if (!load_error.empty() || !LoadedProfile(profile_id) ||
      !swift_workspace_->ProfileIDs().contains(profile_id)) {
    failure(u"Could not open the selected browser profile.");
    return;
  }

  std::u16string save_error;
  if (created_profile) {
    const auto created =
        swift_workspace_->Space(saved_space_id, regular_window_.get());
    if (created.space_id != saved_space_id ||
        created.profile_id != profile_id || !created.tabs.empty() ||
        !(IsRegularChild()
              ? swift_workspace_->Select(AVEN_WORKSPACE_SELECT_SPACE,
                                         saved_space_id, regular_window_.get(),
                                         &save_error)
              : swift_workspace_
                    ->Apply(AVEN_WORKSPACE_SELECT_SPACE, saved_space_id, {}, {},
                            nullptr, {}, &save_error)
                    .has_value())) {
      failure({});
      return;
    }
  } else {
    const auto created =
        IsRegularChild()
            ? std::optional(swift_workspace_->CreateRegularEntry(
                  *regular_window_, AVEN_WORKSPACE_ADD_SPACE, expected_space,
                  space_profile_id_, profile_id, name, {}))
            : swift_workspace_->Apply(AVEN_WORKSPACE_ADD_SPACE, profile_id,
                                      name, {}, nullptr, {}, &save_error);
    if (!created || created->empty()) {
      failure(save_error.empty() ? u"Could not create the Space."
                                 : std::move(save_error));
      return;
    }
    saved_space_id = *created;
  }

  const auto selected = swift_workspace_->Space({}, regular_window_.get());
  if (selected.space_id != saved_space_id ||
      selected.profile_id != profile_id || !selected.tabs.empty()) {
    failure(u"The Space was saved, but it could not open.");
    return;
  }
  DismissFind(false);
  NotifyOtherWindowOfWorkspaceChange();
  RestoreSpace(selected, CanFocusAfterSpaceSwitch());
}

#if BUILDFLAG(IS_WIN)
Profile* Desktop::PinnedDownloadsProfile() const {
  if (!swift_workspace_ || (!owned_swift_workspace_ && !IsRegularChild()))
    return nullptr;
  auto* page = active();
  if (page && (page->GetDelegate() != this || page->IsBeingDestroyed()))
    return nullptr;
  const auto* id = ProfileID(page);
  auto* profile = id ? LoadedProfile(*id) : nullptr;
  return profile && profile->IsRegularProfile() && !profile->IsOffTheRecord()
             ? profile
             : nullptr;
}

bool Desktop::SupportsPinnedPrivateSession() const {
  return swift_workspace_ &&
         (!IsRegularChild() || SupportsMultipleRegularWindows()) &&
         swift_workspace_->SupportsPrivateWindow();
}

std::string Desktop::PinnedPrivateParentProfileID() const {
  return swift_workspace_
             ? swift_workspace_->PrivateWindowProfile(regular_window_.get())
             : std::string();
}

std::unique_ptr<Desktop::PinnedPrivateSession>
Desktop::OpenPinnedPrivateSession() {
#if BUILDFLAG(IS_WIN)
  if (ApplicationQuitPending())
    return {};
#endif
  const auto* command = base::CommandLine::ForCurrentProcess();
  const auto* local_state = g_browser_process->local_state();
  if (!SupportsPinnedPrivateSession() || !CanTraversePageFocus() ||
      command->HasSwitch("remote-debugging-port") ||
      command->HasSwitch("remote-debugging-pipe") || !local_state ||
      (local_state->FindPreference(prefs::kDevToolsRemoteDebuggingEnabled) &&
       local_state->GetBoolean(prefs::kDevToolsRemoteDebuggingEnabled))) {
    return {};
  }
  const auto parent_id = PinnedPrivateParentProfileID();
  Profile* parent = IsWorkspaceProfileAccessible(parent_id)
                        ? LoadedProfile(parent_id)
                        : nullptr;
  if (!parent || !parent->IsRegularProfile() || parent->IsOffTheRecord() ||
      parent->HasPrimaryOTRProfile() ||
      !IncognitoModePrefs::IsIncognitoTypeAllowed(
          parent, IncognitoModePrefs::IncognitoModeType::kStandard)) {
    return {};
  }
  auto parent_alive = ScopedProfileKeepAlive::TryAcquire(
      parent, ProfileKeepAliveOrigin::kBrowserWindow);
  if (!parent_alive)
    return {};
  auto workspace = swift_workspace_->OpenPrivateWindow(parent_id,
                                                       regular_window_.get());
  if (!workspace)
    return {};
  Profile* context = parent->GetPrimaryOTRProfile(/*create_if_needed=*/true);
  // This is a freshly created Chromium profile, with an independent in-memory
  // storage partition. It is never registered in the regular Workspace map.
  if (!context || !context->IsOffTheRecord() ||
      context->GetOriginalProfile() != parent) {
    return {};
  }
  context->SetUserData(&kPinnedPrivateContextKey,
                       std::make_unique<base::SupportsUserData::Data>());
  workspace->native_context = context;
  auto session = std::make_unique<PinnedPrivateSession>();
  session->profile = context;
  session->close = base::ScopedClosureRunner(base::BindOnce(
      [](Profile* context,
         std::unique_ptr<ScopedProfileKeepAlive> parent_alive) {
        ProfileDestroyer::DestroyOTRProfileWhenAppropriate(context);
        parent_alive.reset();
      },
      context, std::move(parent_alive)));
  session->resolve = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         std::u16string_view text) { return workspace->Resolve(text); },
      workspace);
  session->permits = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const GURL& url) { return workspace->Permits(url); },
      workspace);
  session->commit = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const GURL& url,
         std::u16string_view title) { workspace->Commit(url, title); },
      workspace);
  if (workspace->visit_splits && workspace->split) {
    session->read_splits = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace) {
          return workspace->ReadSplits();
        },
        workspace);
    session->split = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
           PrivateSplitRequest& request,
           bool commit) { return workspace->Split(request, commit); },
        workspace);
  }
  if (workspace->new_document) {
    session->new_document = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
           std::optional<base::Uuid> selected) {
          const auto id =
              selected ? selected->AsLowercaseString() : std::string();
          const std::unique_ptr<char, decltype(workspace->dispose)> address(
              workspace->new_document(workspace->handle.get(),
                                      workspace->generation.c_str(),
                                      id.empty() ? nullptr : id.c_str()),
              workspace->dispose);
          const GURL url(address ? address.get() : "");
          return url.SchemeIs("https") &&
                         workspace->PermitsAddress(url, nullptr)
                     ? url
                     : GURL();
        },
        workspace);
  }
  if (workspace->shortcut_intent) {
    session->shortcut_intent = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& owner,
           const std::string& command, const std::string& selected,
           int32_t flags, int32_t library) -> std::optional<std::string> {
          const std::unique_ptr<char, decltype(owner->dispose)> text(
              owner->shortcut_intent(owner->handle.get(),
                                     owner->generation.c_str(), command.c_str(),
                                     selected.c_str(), flags, library),
              owner->dispose);
          return text ? std::optional<std::string>(text.get()) : std::nullopt;
        },
        workspace);
  }
  if (workspace->preview_quit_stamp) {
    session->preview_quit_stamp = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& owner,
           const std::string& id,
           const std::string& page) -> std::optional<std::string> {
          const std::unique_ptr<char, decltype(owner->dispose)> text(
              owner->preview_quit_stamp(owner->handle.get(),
                                        owner->generation.c_str(), id.c_str(),
                                        page.c_str()),
              owner->dispose);
          return text ? std::optional<std::string>(text.get()) : std::nullopt;
        },
        workspace);
  }
  if (workspace->application_quit_stamp) {
    session->application_quit_stamp = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& owner)
            -> std::optional<std::string> {
          const std::unique_ptr<char, decltype(owner->dispose)> text(
              owner->application_quit_stamp(owner->handle.get(),
                                            owner->generation.c_str()),
              owner->dispose);
          return text ? std::optional<std::string>(text.get()) : std::nullopt;
        },
        workspace);
  }
  session->read_tabs = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace) {
        return workspace->ReadTabs();
      },
      workspace);
  if (workspace->hover_action) {
    session->hover_action = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
           int32_t action, const std::string& source, const std::string& page,
           const std::string& token, const GURL& url,
           std::u16string_view title) {
          const auto label = base::UTF16ToUTF8(title);
          const std::unique_ptr<char, decltype(workspace->dispose)> result(
              workspace->hover_action(workspace->handle.get(),
                                      workspace->generation.c_str(), action,
                                      source.c_str(), page.c_str(),
                                      token.empty() ? nullptr : token.c_str(),
                                      url.spec().c_str(), label.c_str()),
              workspace->dispose);
          return result ? std::string(result.get()) : std::string();
        },
        workspace);
  }
  session->supports_tab_close = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace) {
        return workspace->SupportsTabClose();
      },
      workspace);
  session->resolve_new_tab = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         std::u16string_view text) { return workspace->ResolveNewTab(text); },
      workspace);
  session->resolve_location = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const base::Uuid& id, std::u16string_view text) {
        return workspace->ResolveLocation(id, text);
      },
      workspace);
  session->permits_tab = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const base::Uuid& id,
         const GURL& url) { return workspace->PermitsTab(id, url); },
      workspace);
  session->add_tab = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const GURL& url,
         std::u16string_view title) { return workspace->AddTab(url, title); },
      workspace);
  session->commit_tab = base::BindRepeating(
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         const base::Uuid& id, const GURL& url, std::u16string_view title) {
        return workspace->CommitTab(id, url, title);
      },
      workspace);
  const auto tab_action =
      [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
         int32_t action, const base::Uuid& id) {
        return workspace->ApplyTabAction(action, id);
      };
  if (workspace->recent_open) {
    session->open_recent_tabs = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
           decltype(&aven_core_private_window_recent_tabs_open) open,
           bool backward) { return open(workspace->handle.get(), backward); },
        workspace, workspace->recent_open);
  }
  session->select_tab =
      base::BindRepeating(tab_action, workspace, AVEN_WORKSPACE_SELECT_TAB);
  session->commit_consented_close =
      base::BindRepeating(tab_action, workspace, AVEN_WORKSPACE_CLOSE_TAB);
  if (workspace->move_selection && workspace->clear_provider &&
      workspace->provider_name && workspace->decoration) {
    session->open_command = base::BindRepeating(
        [](const std::shared_ptr<PrivateSwiftWorkspace>& workspace,
           bool edit_current,
           bool allow_actions) -> std::unique_ptr<PinnedPrivateCommand> {
          struct State {
            std::shared_ptr<PrivateSwiftWorkspace> workspace;
            std::unique_ptr<void, decltype(&aven_core_command_close)> handle;
            std::string query;
          };
          auto* handle =
              workspace->command_open(workspace->handle.get(), edit_current);
          if (!handle)
            return {};
          auto state = std::make_shared<State>(
              State{workspace, {handle, workspace->command_close}, {}});
          auto command = std::make_unique<PinnedPrivateCommand>();
          command->close = base::ScopedClosureRunner(base::BindOnce(
              [](std::shared_ptr<State> state) { state->handle.reset(); },
              state));
          if (allow_actions && workspace->catalog && workspace->local) {
            command->configure_catalog = base::BindRepeating(
                [](std::shared_ptr<State> state, int32_t capabilities) {
                  if (state->handle)
                    state->workspace->catalog(state->handle.get(),
                                              capabilities);
                },
                state);
          }
          command->set_query = base::BindRepeating(
              [](std::shared_ptr<State> state, std::u16string_view query) {
                if (!state->handle)
                  return;
                state->query = base::UTF16ToUTF8(query);
                state->workspace->set_query(state->handle.get(),
                                            state->query.c_str());
              },
              state);
          command->move = base::BindRepeating(
              [](std::shared_ptr<State> state, int offset) {
                if (state->handle)
                  state->workspace->move_selection(state->handle.get(), offset);
              },
              state);
          command->clear_provider = base::BindRepeating(
              [](std::shared_ptr<State> state) {
                if (state->handle)
                  state->workspace->clear_provider(state->handle.get());
              },
              state);
          command->provider = base::BindRepeating(
              [](std::shared_ptr<State> state) {
                if (!state->handle)
                  return std::u16string();
                const std::unique_ptr<char, decltype(state->workspace->dispose)>
                    name(state->workspace->provider_name(state->handle.get()),
                         state->workspace->dispose);
                return name ? base::UTF8ToUTF16(name.get()) : std::u16string();
              },
              state);
          command->decoration = base::BindRepeating(
              [](std::shared_ptr<State> state, int64_t index) {
                return ReadCommandDecoration(state->workspace->decoration,
                                             state->handle.get(), index);
              },
              state);
          command->rows = base::BindRepeating(
              [](std::shared_ptr<State> state) {
                struct Rows {
                  bool valid = true;
                  std::vector<CommandRow> rows;
                } result;
                if (!state->handle ||
                    (state->workspace->set_native_search &&
                     !(state->workspace->local &&
                       state->workspace->local(state->handle.get())) &&
                     !state->workspace->ProjectNativeSearch(state->handle.get(),
                                                            state->query)))
                  return result.rows;
                state->workspace->visit(
                    state->handle.get(), &result,
                    [](void* context, int32_t kind, const char* id,
                       const char* title, const char* detail,
                       const char* action, int32_t selected, int32_t enabled) {
                      auto& result = *static_cast<Rows*>(context);
                      if (kind < AVEN_COMMAND_PROVIDER ||
                          kind > AVEN_COMMAND_BROWSE || !id || !title ||
                          !detail || !action || !base::IsStringUTF8(id) ||
                          !base::IsStringUTF8(title) ||
                          !base::IsStringUTF8(detail) ||
                          !base::IsStringUTF8(action)) {
                        result.valid = false;
                        return;
                      }
                      constexpr std::array types = {CommandRowType::kProvider,
                                                    CommandRowType::kNavigation,
                                                    CommandRowType::kOpenTab,
                                                    CommandRowType::kClosedTab,
                                                    CommandRowType::kHistory,
                                                    CommandRowType::kSuggestion,
                                                    CommandRowType::kAction,
                                                    CommandRowType::kBrowse};
                      result.rows.push_back(
                          {base::UTF8ToUTF16(title), base::UTF8ToUTF16(detail),
                           base::UTF8ToUTF16(action), selected != 0,
                           enabled != 0, types.at(kind)});
                      result.rows.back().id = id;
                    });
                if (!result.valid)
                  return std::vector<CommandRow>();
                for (size_t index = 0; index < result.rows.size(); ++index) {
                  auto image = ReadCommandDecoration(
                      state->workspace->decoration, state->handle.get(), index);
                  if (image) {
                    // Even a faulty provider cannot import saved regular data
                    // into this independently owned OTR presentation.
                    image->saved.clear();
                    result.rows[index].decoration = std::move(image);
                  }
                }
                return std::move(result.rows);
              },
              state);
          command->submit = base::BindRepeating(
              [](std::shared_ptr<State> state, std::optional<size_t> index,
                 bool provider_only) {
                int32_t kind = AVEN_COMMAND_NONE;
                if (!state->handle ||
                    (index && *index > static_cast<uint64_t>(INT64_MAX)))
                  return std::pair<int32_t, std::string>(kind, {});
                const std::unique_ptr<char, decltype(state->workspace->dispose)>
                    value(state->workspace->submit(
                              state->handle.get(),
                              index ? static_cast<int64_t>(*index) : -1,
                              provider_only, &kind),
                          state->workspace->dispose);
                if (kind == AVEN_COMMAND_USE_PROVIDER)
                  state->query.clear();
                return std::pair<int32_t, std::string>(
                    kind, value ? value.get() : "");
              },
              state);
          return command;
        },
        workspace);
  }
  return session;
}
#endif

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
  return CanTransferRegularTab(page);
#else
  return false;
#endif
}

bool Desktop::CanTransferRegularTab(content::WebContents* page) const {
#if BUILDFLAG(IS_WIN) || BUILDFLAG(IS_LINUX)
  if (!page || page->GetDelegate() != this ||
      std::ranges::none_of(
          tabs_, [page](const auto& tab) { return tab.get() == page; }) ||
#if BUILDFLAG(IS_WIN)
      !SupportsRegularTabWindows() || !swift_workspace_ ||
      !swift_workspace_->SupportsWindowTabTransfer() || closing_ ||
      switching_space_ || retiring_profile_page_ || profile_replacement_ ||
      !tab_closes_.empty() || !CanTraversePageFocus() ||
      !IsWorkspacePageAccessible(page) ||
#else
      !CanOpenRegularWindow() ||
#endif
      !InActiveSpace(page)) {
    return false;
  }
  const auto* state = TabState::Get(page);
  const auto& url = page->GetLastCommittedURL();
  if (state->pending_web_navigation || state->close_committed ||
      state->save_error || state->unpresented_placeholder ||
      page->IsLoading() || page->GetController().NeedsReload() ||
      page->GetController().GetPendingEntry() || !IsPageURL(url) ||
      !CanNavigate(url, page) ||
      (!ProfileID(page) ||
       LoadedProfile(*ProfileID(page)) != page->GetBrowserContext())) {
    return false;
  }
  const auto space =
      swift_workspace_->Space(active_space_id_, regular_window_.get());
  const auto saved =
      std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
  if (saved == space.tabs.end() || !ProfileID(page) ||
      saved->profile_id != *ProfileID(page) || saved->pending_web_navigation) {
    return false;
  }
  const auto sidebar = Sidebar();
  if (sidebar.space_id != active_space_id_ ||
      !std::ranges::any_of(sidebar.entries, [&](const auto& row) {
        return row.kind == SidebarEntry::Kind::kTab && row.id == state->id;
      })) {
    return false;
  }
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  return complete && std::ranges::none_of(groups, [&](const auto& split) {
           return std::ranges::contains(split.panes, state->id);
         });
#else
  return false;
#endif
}

void Desktop::ShowTabInNewWindow(content::WebContents* page) {
  if (CanShowTabInNewWindow(page))
    parts_->ShowTabInNewWindow(*this, page);
}

#if BUILDFLAG(IS_LINUX)
void DesktopParts::ShowTabInNewWindow(Desktop& source,
                                      content::WebContents* page) {
  const auto generation = ++detached_generation_;
  auto child = CreateWindow(source.profile_,
                            base::BindOnce(&DesktopParts::DetachedClosed,
                                           weak_.GetWeakPtr(), generation));
  child->parts_ = this;
  if (!child->OpenRegularWorkspace(source))
    return;
  child->regular_window_->detached = true;
  auto* target = child.get();
  detached_windows_.emplace(generation, std::move(child));
  if (!target->PrepareRegularTabHost() ||
      !target->ReceiveDraggedTab(source, page)) {
    target->closing_ = true;
    target->unloading_ = true;
    target->CloseWindow();
    source.ShowRegularWindowWarning(u"Could not open a new window",
                                    u"The tab is still open here.");
    return;
  }
  target->FocusRegularTabWhenActive(page);
  target->PresentPreparedRegularTab();
}

#else
void DesktopParts::ShowTabInNewWindow(Desktop&, content::WebContents*) {}
#endif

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

bool Desktop::IsDetachedWindow() const {
  return regular_window_ && regular_window_->detached;
}

bool Desktop::CanReceiveDraggedTab(const Desktop& source,
                                   content::WebContents* page,
                                   const std::string& before) const {
#if BUILDFLAG(IS_WIN) || BUILDFLAG(IS_LINUX)
  return &source != this && parts_ == source.parts_ &&
         swift_workspace_ == source.swift_workspace_ && !closing_ &&
         !switching_space_ && !retiring_profile_page_ && tab_closes_.empty() &&
#if BUILDFLAG(IS_WIN)
         SupportsRegularTabWindows() && CanTraversePageFocus() &&
#endif
         !profile_replacement_ && source.CanTransferRegularTab(page) &&
         !OwnsTab(TabState::Get(page)->id) &&
         swift_workspace_->TransferWindowTab(source.regular_window_.get(),
                                             regular_window_.get(),
                                             TabState::Get(page)->id,
#if BUILDFLAG(IS_WIN)
                                             before,
#else
                                             {},
#endif
                                             false);
#else
  return false;
#endif
}

bool Desktop::ReceiveDraggedTab(Desktop& source,
                                content::WebContents* page,
                                const std::string& before) {
#if BUILDFLAG(IS_WIN)
  const auto original =
      page ? page->GetWeakPtr() : base::WeakPtr<content::WebContents>();
  const auto destination = weak_.GetWeakPtr();
  const auto origin = source.weak_.GetWeakPtr();
  auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
  const auto document =
      frame ? frame->GetWeakDocumentPtr() : content::WeakDocumentPtr();
  const auto retained = parts_ ? parts_->RetainRegisteredWindow(this, true)
                               : std::shared_ptr<Desktop>();
  const auto retained_source = parts_ ? parts_->RetainRegisteredWindow(&source)
                                      : std::shared_ptr<Desktop>();
  if (!retained || !retained_source)
    return false;
#endif
  if (!CanReceiveDraggedTab(source, page, before) || !PrepareRegularTabHost())
    return false;
#if BUILDFLAG(IS_WIN)
  if (!destination || !origin || !original ||
      original->GetDelegate() != &source ||
      !document.AsRenderFrameHostIfValid() ||
      original->GetPrimaryMainFrame() != document.AsRenderFrameHostIfValid() ||
      !CanReceiveDraggedTab(source, original.get(), before))
    return false;
#endif
  const auto id = TabState::Get(page)->id;
  if (!swift_workspace_->TransferWindowTab(source.regular_window_.get(),
                                           regular_window_.get(), id, before,
                                           true))
    return false;
  TabState::Get(page)->space_id = active_space_id_;
  auto insertion = std::ranges::find_if(tabs_, [&](const auto& tab) {
    return TabState::Get(tab.get())->id == before;
  });
  source.MoveRegularTabTo(*this, page, insertion - tabs_.begin(), true);
  // Select a surviving live page without reconstructing the moved document.
  if (
#if BUILDFLAG(IS_WIN)
      origin &&
#endif
      !source.active_) {
    const auto survivor = std::ranges::find_if(
        source.tabs_,
        [&](const auto& tab) { return source.InActiveSpace(tab.get()); });
    if (survivor != source.tabs_.end())
      source.SelectPage(survivor->get());
  }
  NotifyOtherWindowOfWorkspaceChange();
#if BUILDFLAG(IS_WIN)
  if (destination && original && original->GetDelegate() == this &&
      OwnsTab(id) && document.AsRenderFrameHostIfValid() &&
      document.AsRenderFrameHostIfValid() == original->GetPrimaryMainFrame())
    FocusRegularTabWhenActive(original.get());
#else
  FocusRegularTabWhenActive(page);
#endif
#if BUILDFLAG(IS_WIN)
  if (!source.HasLogicalOwnedTabs()) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<Desktop> source,
                          base::WeakPtr<Desktop> target, std::string id) {
                         if (source && target && target->OwnsTab(id) &&
                             !source->HasLogicalOwnedTabs())
                           source->RequestWindowClose();
                       },
                       source.weak_.GetWeakPtr(), weak_.GetWeakPtr(), id));
  }
#else
  if (source.tabs_.empty()) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> window) {
              if (window && window->tabs_.empty() && window->RequestClose())
                window->CloseWindow();
            },
            source.weak_.GetWeakPtr()));
  }
#endif
  return true;
}

#if BUILDFLAG(IS_WIN)
bool Desktop::SupportsRegularTabWindows() const {
  return false;
}

void Desktop::ShowDetachedRegularWindow(Desktop&,
                                        uint64_t,
                                        const gfx::Point&,
                                        bool,
                                        base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(false);
}

bool Desktop::HasLogicalOwnedTabs() const {
  if (!swift_workspace_ || closing_)
    return true;
  if (IsDetachedWindow())
    return !regular_window_->tab_ids.empty();
  for (const auto& summary : Spaces()) {
    if (!IsWorkspaceSpaceAccessible(summary.id))
      return true;  // A sealed Space is not evidence of an empty owner.
    const auto space =
        swift_workspace_->Space(summary.id, regular_window_.get());
    if (space.space_id != summary.id)
      return true;
    for (const auto& tab : space.tabs) {
      if (OwnsTab(tab.id) || !TabInOtherWindow(tab.id)) {
        return true;
      }
    }
  }
  return false;
}

bool Desktop::DetachRegularTab(content::WebContents* page,
                               uint64_t serial,
                               const gfx::Point& screen,
                               bool from_menu,
                               base::RepeatingCallback<bool(Desktop*)> current,
                               base::OnceCallback<void(bool)> done) {
  if (!parts_ || (from_menu != (serial == 0)) || !current ||
      !CanTransferRegularTab(page))
    return false;
  return parts_->DetachRegularTab(*this, page, serial, screen, from_menu,
                                  std::move(current), std::move(done));
}

bool DesktopParts::DetachRegularTab(
    Desktop& source,
    content::WebContents* page,
    uint64_t serial,
    const gfx::Point& screen,
    bool from_menu,
    base::RepeatingCallback<bool(Desktop*)> current,
    base::OnceCallback<void(bool)> done) {
  const auto parts = weak_.GetWeakPtr();
  const auto source_owner = source.weak_.GetWeakPtr();
  const auto retained_source = RetainRegisteredWindow(&source);
  const auto original =
      page ? page->GetWeakPtr() : base::WeakPtr<content::WebContents>();
  if ((from_menu != (serial == 0)) || !current || !done || !retained_source ||
      !source.CanTransferRegularTab(page) ||
      regular_generation_ == std::numeric_limits<uint64_t>::max() ||
      !current.Run(nullptr) || !parts || !source_owner || !original ||
      !RetainRegisteredWindow(source_owner.get()) ||
      !source_owner->CanTransferRegularTab(original.get()))
    return false;
  const auto generation = ++regular_generation_;
  auto child = CreateWindow(
      source.profile_,
      base::BindOnce(&DesktopParts::RegularClosed, parts, generation));
  child->parts_ = this;
  if (!child->OpenRegularWorkspace(source))
    return false;
  child->regular_window_->detached = true;
  const auto destination = child->weak_.GetWeakPtr();
  auto [entry, inserted] = regular_windows_.emplace(
      generation, RegularEntry{std::move(child), false, false, {}, true});
  CHECK(inserted);
  entry->second.window->ShowDetachedRegularWindow(
      source, serial, screen, from_menu,
      base::BindOnce(
          [](base::WeakPtr<DesktopParts> parts, base::WeakPtr<Desktop> source,
             base::WeakPtr<content::WebContents> page,
             base::WeakPtr<Desktop> destination, uint64_t generation,
             base::RepeatingCallback<bool(Desktop*)> current,
             base::OnceCallback<void(bool)> done, bool ready) {
            std::shared_ptr<Desktop> target;
            std::shared_ptr<Desktop> origin;
            if (parts && destination) {
              const auto found = parts->regular_windows_.find(generation);
              if (found != parts->regular_windows_.end() &&
                  found->second.window.get() == destination.get() &&
                  !found->second.published)
                target = found->second.window;
              origin = parts->RetainRegisteredWindow(source.get());
            }
            bool saved = false;
            if (ready && parts && origin && target && page &&
                !target->closing_ && !target->HasLogicalOwnedTabs() &&
                current.Run(target.get()) && parts && source && destination &&
                page && !target->closing_ && !target->HasLogicalOwnedTabs()) {
              saved = target->ReceiveDraggedTab(*origin, page.get());
            }
            if (saved && parts && destination) {
              const auto found = parts->regular_windows_.find(generation);
              if (found != parts->regular_windows_.end() &&
                  found->second.window == target) {
                found->second.published = true;
                parts->WakeExternal();
                target->PresentPreparedRegularTab();
                if (parts && destination)
                  parts->SaveRegularLayout(*target);
              }
            } else if (target && !target->HasLogicalOwnedTabs()) {
              // This unpublished empty destination has never owned a page.
              target->closing_ = true;
              target->unloading_ = true;
              target->CloseWindow();
            }
            std::move(done).Run(saved);
          },
          parts, source_owner, original, destination, generation,
          std::move(current), std::move(done)));
  return true;
}
#endif

bool Desktop::HandleRegularChildOnPrimaryClose() {
  return parts_ && parts_->ParkPrimaryIfChildExists(*this);
}

bool Desktop::SupportsSwiftRegularWindow() const {
  return swift_workspace_ && swift_workspace_->SupportsRegularWindow();
}

bool Desktop::CanOpenNativeRegularChild() const {
  return BUILDFLAG(IS_LINUX);
}

bool Desktop::SupportsMultipleRegularWindows() const {
  return false;
}

bool Desktop::SupportsRegularWindowLayout() const {
  return swift_workspace_ && swift_workspace_->SupportsRegularLayout();
}

void Desktop::ShowRestoredRegularWindow(Desktop&,
                                        std::optional<PrimaryWindowPlacement>,
                                        base::OnceCallback<void(bool)> ready) {
  std::move(ready).Run(false);
}

void Desktop::SaveRegularWindowPlacement(const PrimaryWindowPlacement& frame) {
  if (parts_ && SupportsMultipleRegularWindows())
    parts_->RecordRegularPlacement(*this, frame);
}

bool Desktop::RegularBrowsingContainerAvailable() const {
  return false;
}
bool Desktop::CanRestoreGlanceDestination() const {
  return false;
}
bool Desktop::RegularWindowHasForeground() const {
  return false;
}

bool Desktop::RegularPageMounted(content::WebContents*) const {
  return false;
}

void Desktop::ReconcileRegularPageHosts() {
  auto* root = primary_ ? primary_.get() : this;
  if (!SupportsMultipleRegularWindows() || root->reconciling_regular_pages_)
    return;
  base::AutoReset reconciling(&root->reconciling_regular_pages_, true);
  const auto owners = RegularWindowOwners();
  // Freeze weak identities before any client callback can close a window.
  std::vector<
      std::pair<base::WeakPtr<Desktop>, base::WeakPtr<content::WebContents>>>
      pages;
  for (const auto& owner : owners) {
    if (!owner)
      return;
    for (const auto& page : owner->tabs_)
      pages.emplace_back(owner, page->GetWeakPtr());
  }
  struct Handoff {
    base::WeakPtr<Desktop> source;
    base::WeakPtr<Desktop> target;
    std::vector<base::WeakPtr<content::WebContents>> pages;
  };
  std::vector<Handoff> handoffs;
  for (const auto& [owner, page] : pages) {
    if (!owner || !page || page->GetDelegate() != owner.get())
      continue;
    const auto* state = TabState::Get(page.get());
    if (!state)
      continue;
    const auto host = root->RegularPageHost(state->id, owners);
    if (!host || *host < 0 || static_cast<size_t>(*host) >= owners.size())
      continue;
    const auto& target = owners[*host];
    if (!target || target.get() == owner.get())
      continue;
    auto handoff = std::ranges::find_if(handoffs, [&](const auto& value) {
      return value.source.get() == owner.get() &&
             value.target.get() == target.get();
    });
    if (handoff == handoffs.end()) {
      handoffs.push_back({owner, target, {}});
      handoff = std::prev(handoffs.end());
    }
    handoff->pages.push_back(page);
  }
  // Move all panes destined for an owner together, before rebuilding its Split.
  for (const auto& handoff : handoffs) {
    if (handoff.source && handoff.target)
      handoff.source->TransferRegularPagesTo(*handoff.target, handoff.pages);
  }
}

std::vector<base::WeakPtr<Desktop>> Desktop::RegularWindowOwners() const {
  return parts_ ? parts_->Windows() : std::vector<base::WeakPtr<Desktop>>();
}

#if BUILDFLAG(IS_WIN)
base::RepeatingCallback<std::vector<base::WeakPtr<Desktop>>()>
Desktop::RegularWindowDispatcher() const {
  return parts_ ? parts_->Dispatcher() : base::BindRepeating([] {
    return std::vector<base::WeakPtr<Desktop>>{};
  });
}
#endif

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

bool Desktop::SetRegularRestoreBusy(bool busy) {
  regular_restore_busy_ = busy;
  return true;
}

bool Desktop::CancelRegularRestore() {
  return parts_ && parts_->CancelRegularRestore(*this);
}

void Desktop::CancelRegularRestoreCloseIntent() {
  if (parts_)
    parts_->CancelRegularRestoreCloseIntent(*this);
}

void Desktop::RestoreRegularWindowTabs() {
  base::AutoReset presenting(&presenting_regular_restore_, true);
  RestoreTabs(false);
}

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
  auto owners = RegularWindowOwners();
  if (!parts_)
    owners.push_back(weak_.GetWeakPtr());
  for (const auto& current : owners) {
    auto* owner = current.get();
    auto* preview = owner ? owner->QuickViewForPage(page) : nullptr;
    if (preview && (preview->phase_ == QuickViewSession::Phase::kChecking ||
                    owner->IsPendingWindowCloseCheck(page))) {
      return owner;
    }
  }
  for (const auto& current : owners) {
    auto* owner = current.get();
    if (!owner || page->GetDelegate() != owner)
      continue;
#if BUILDFLAG(IS_WIN)
    if (owner->profile_replacement_ &&
        owner->profile_replacement_->renderer_source &&
        owner->profile_replacement_->waiting_for_unload &&
        owner->profile_replacement_->page.get() == page &&
        owner->RecheckRendererProfileReplacement()) {
      return owner;
    }
#endif
    if (owner->IsPendingSpaceProfileUnload(page) ||
        owner->IsPendingWindowCloseCheck(page) ||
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
  return nullptr;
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

bool Desktop::SupportsRegularSplitActions() const {
  return swift_workspace_ && swift_workspace_->SupportsRegularSplitActions() &&
         SupportsSplitView() &&
         (!IsRegularChild() || SupportsMultipleRegularWindows() ||
          BUILDFLAG(IS_LINUX));
}

bool Desktop::CanApplyRegularSplit() const {
  return SupportsRegularSplitActions() && CanTraversePageFocus() &&
         !unloading_ && !IsQuickViewPresented() &&
#if BUILDFLAG(IS_WIN)
         !recent_tabs_ &&
#endif
         !switching_space_ &&
         !retiring_profile_page_ &&
         !(primary_ ? primary_->reconciling_regular_pages_
                    : reconciling_regular_pages_);
}

bool Desktop::CanBeginSplitCommand() {
  if (!CanApplyRegularSplit() || IsCommandBarOpen() ||
      !swift_workspace_->CanOpenSplitCommand(regular_window_.get()))
    return false;
  const auto snapshot = swift_workspace_->Space({}, regular_window_.get());
  const auto selected =
      std::ranges::find(snapshot.tabs, true, &WorkspaceSpace::Tab::selected);
  if (selected == snapshot.tabs.end())
    return false;
  const auto source = PrepareRegularSplit(AVEN_SPLIT_OPEN, selected->id, "");
  return source &&
         std::ranges::all_of(source->profiles, [&](const auto& profile) {
           return LoadedProfile(profile) != nullptr;
         });
}

std::vector<SplitShortcutBinding> Desktop::SplitShortcuts() const {
  return SupportsRegularSplitActions() ? swift_workspace_->SplitBindings()
                                       : std::vector<SplitShortcutBinding>();
}

std::optional<Desktop::RegularSplitIntent> Desktop::PrepareRegularSplit(
    int32_t operation,
    const std::string& target,
    const std::string& layout) {
  if (!CanApplyRegularSplit() || IsCommandBarOpen())
    return std::nullopt;
  const auto owner = weak_.GetWeakPtr();
  const auto snapshot = swift_workspace_->Space({}, regular_window_.get());
  const auto selected =
      std::ranges::find(snapshot.tabs, true, &WorkspaceSpace::Tab::selected);
  RegularSplitIntent intent;
  intent.operation = operation;
  intent.space = snapshot.space_id;
  intent.selected = selected == snapshot.tabs.end() ? "" : selected->id;
  intent.target = target;
  intent.layout = layout;
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  if (!complete)
    return std::nullopt;
  if (operation != AVEN_SPLIT_OPEN && operation != AVEN_SPLIT_DETACH) {
    const auto group = std::ranges::find_if(groups, [&](const auto& group) {
      return std::ranges::find(group.panes, target) != group.panes.end();
    });
    if (group == groups.end())
      return std::nullopt;
    intent.target = group->id;
  }
  if (intent.space != active_space_id_ ||
      !swift_workspace_->ApplySplit(intent, false, regular_window_.get()) ||
      !owner)
    return std::nullopt;
  if (!CaptureRegularSplitSources(intent))
    return std::nullopt;
  return owner && MatchesRegularSplitSources(intent)
             ? std::optional(std::move(intent))
             : std::nullopt;
}

std::optional<Desktop::RegularSplitIntent> Desktop::PrepareSplitResize() {
  if (!CanApplyRegularSplit() || IsCommandBarOpen())
    return std::nullopt;
  const auto group = GetActiveSplit();
  if (!group || !active())
    return std::nullopt;
  RegularSplitIntent intent;
  intent.space = active_space_id_;
  intent.selected = SidebarPageTabID(active());
  intent.target = group->id;
  intent.sizing = group->sizing;
  if (!swift_workspace_->ApplySplit(intent, false, regular_window_.get()) ||
      !CaptureRegularSplitSources(intent))
    return std::nullopt;
  return intent;
}

bool Desktop::SupportsRegularSplitDrop() const {
  return SupportsRegularSplitActions() &&
         swift_workspace_->SupportsRegularSplitDrop();
}

std::optional<Desktop::RegularSplitIntent> Desktop::PrepareRegularSplitDrop(
    const std::string& moving,
    SplitLayout layout,
    const std::vector<std::string>& order) {
  if (!CanApplyRegularSplit() || !SupportsRegularSplitDrop() ||
      IsCommandBarOpen())
    return std::nullopt;
  const auto name = SplitLayoutName(layout);
  if (name.empty())
    return std::nullopt;
  const auto owner = weak_.GetWeakPtr();
  const auto snapshot = swift_workspace_->Space({}, regular_window_.get());
  const auto selected =
      std::ranges::find(snapshot.tabs, true, &WorkspaceSpace::Tab::selected);
  if (selected == snapshot.tabs.end())
    return std::nullopt;
  RegularSplitIntent intent;
  intent.space = snapshot.space_id;
  intent.selected = selected->id;
  intent.target = moving;
  intent.layout = name;
  intent.order = order;
  if (intent.space != active_space_id_ ||
      !swift_workspace_->ApplySplit(intent, false, regular_window_.get()) ||
      !owner || !CaptureRegularSplitSources(intent))
    return std::nullopt;
  return MatchesRegularSplitSources(intent) ? std::optional(std::move(intent))
                                            : std::nullopt;
}

bool Desktop::SupportsRegularSplitSidebarDrop() const {
  return SupportsRegularSplitDrop() &&
         swift_workspace_->SupportsRegularSplitSidebarDrop();
}

std::optional<Desktop::RegularSplitIntent>
Desktop::PrepareRegularSplitSidebarDrop(const std::string& moving,
                                        int32_t placement,
                                        const std::string& anchor) {
  if (!CanApplyRegularSplit() || !SupportsRegularSplitSidebarDrop() ||
      IsCommandBarOpen())
    return std::nullopt;
  const auto owner = weak_.GetWeakPtr();
  const auto snapshot = swift_workspace_->Space({}, regular_window_.get());
  const auto selected =
      std::ranges::find(snapshot.tabs, true, &WorkspaceSpace::Tab::selected);
  if (selected == snapshot.tabs.end())
    return std::nullopt;
  RegularSplitIntent intent;
  intent.space = snapshot.space_id;
  intent.selected = selected->id;
  intent.target = moving;
  intent.sidebar_drop = placement;
  intent.drop_anchor = anchor;
  if (intent.space != active_space_id_ ||
      !swift_workspace_->ApplySplit(intent, false, regular_window_.get()) ||
      !owner || !CaptureRegularSplitSources(intent))
    return std::nullopt;
  return MatchesRegularSplitSources(intent) ? std::optional(std::move(intent))
                                            : std::nullopt;
}

bool Desktop::ValidateRegularSplitDrop(const RegularSplitIntent& intent) const {
  if (!SupportsRegularSplitDrop() ||
      (intent.order.empty() && !intent.sidebar_drop) || IsCommandBarOpen() ||
      !MatchesRegularSplitSources(intent))
    return false;
  auto current = intent;
  return swift_workspace_->ApplySplit(current, false, regular_window_.get()) &&
         current.workspace_revision == intent.workspace_revision &&
         current.rows_revision == intent.rows_revision;
}

bool Desktop::CaptureRegularSplitSources(RegularSplitIntent& intent) const {
  if (!CanApplyRegularSplit() || intent.space != active_space_id_)
    return false;
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  if (!complete)
    return false;
  intent.sources.clear();
  std::set<std::string> affected{intent.target};
  affected.insert(intent.order.begin(), intent.order.end());
  if (!intent.drop_anchor.empty())
    affected.insert(intent.drop_anchor);
  if (!intent.selected.empty())
    affected.insert(intent.selected);
  for (const auto& group : groups) {
    if (group.id == intent.target ||
        std::ranges::find(group.panes, intent.target) != group.panes.end() ||
        std::ranges::find(group.panes, intent.selected) != group.panes.end() ||
        std::ranges::find(group.panes, intent.drop_anchor) != group.panes.end())
      affected.insert(group.panes.begin(), group.panes.end());
  }
  const auto snapshot =
      swift_workspace_->Space(intent.space, regular_window_.get());
  std::set<std::string> profiles;
  for (const auto& tab : snapshot.tabs) {
    if (affected.contains(tab.id))
      profiles.insert(tab.profile_id);
  }
  intent.profiles.assign(profiles.begin(), profiles.end());
  if (intent.profiles.empty())
    return false;
  for (const auto& current : RegularWindowOwners()) {
    if (!current)
      return false;
    for (const auto& page : current->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || state->space_id != intent.space ||
          !affected.contains(state->id))
        continue;
      const auto* profile = current->ProfileID(page.get());
      const auto saved =
          std::ranges::find(snapshot.tabs, state->id, &WorkspaceSpace::Tab::id);
      auto* frame = page->GetPrimaryMainFrame();
      if (!current->CanApplyRegularSplit() || saved == snapshot.tabs.end() ||
          !profile || saved->profile_id != *profile ||
          (current.get() != this && current->IsCommandBarOpen()) || !frame ||
          !profile || page->GetDelegate() != current.get() ||
          page->IsBeingDestroyed() || page->IsCrashed() ||
          state->pending_web_navigation || state->close_committed ||
          page->GetController().GetPendingEntry())
        return false;
      intent.sources.push_back(
          {current, page->GetWeakPtr(), frame->GetWeakDocumentPtr(), state->id,
           *profile, page->GetLastCommittedURL(), state->navigation_id});
    }
  }
  return true;
}

bool Desktop::MatchesRegularSplitSources(
    const RegularSplitIntent& intent) const {
  if (!CanApplyRegularSplit() || intent.space != active_space_id_)
    return false;
  for (const auto& saved : intent.sources) {
    const auto* state = saved.page ? TabState::Get(saved.page.get()) : nullptr;
    const auto* frame = saved.document.AsRenderFrameHostIfValid();
    const auto* profile = saved.owner && saved.page
                              ? saved.owner->ProfileID(saved.page.get())
                              : nullptr;
    if (!saved.owner || !saved.page || !state || !frame || !profile ||
        !saved.owner->CanApplyRegularSplit() ||
        saved.page->GetDelegate() != saved.owner.get() ||
        saved.page->IsBeingDestroyed() || saved.page->IsCrashed() ||
        saved.page->GetPrimaryMainFrame() != frame ||
        saved.page->GetLastCommittedURL() != saved.url ||
        *profile != saved.profile || state->id != saved.id ||
        state->space_id != intent.space || state->pending_web_navigation ||
        state->close_committed || state->navigation_id != saved.navigation ||
        saved.page->GetController().GetPendingEntry())
      return false;
  }
  auto current = intent;
  if (!CaptureRegularSplitSources(current) ||
      current.profiles != intent.profiles ||
      current.sources.size() != intent.sources.size())
    return false;
  for (const auto& source : current.sources) {
    if (std::ranges::none_of(intent.sources, [&](const auto& original) {
          return source.owner.get() == original.owner.get() &&
                 source.page.get() == original.page.get();
        }))
      return false;
  }
  return true;
}

bool Desktop::CommitRegularSplit(const RegularSplitIntent& prepared,
                                 base::RepeatingCallback<bool()> may_focus,
                                 std::u16string* error) {
  if (IsCommandBarOpen() || !MatchesRegularSplitSources(prepared))
    return false;
  std::vector<std::string> pending;
  for (const auto& profile : prepared.profiles) {
    if (!LoadedProfile(profile))
      pending.push_back(profile);
  }
  if (pending.empty())
    return FinishRegularSplit(prepared, std::move(may_focus), error);
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, RegularSplitIntent prepared,
             base::RepeatingCallback<bool()> may_focus, std::string error) {
            if (!owner || !owner->MatchesRegularSplitSources(prepared) ||
                owner->IsCommandBarOpen())
              return;
            std::u16string message;
            if (!error.empty())
              message = base::UTF8ToUTF16(error);
            else
              owner->FinishRegularSplit(prepared, std::move(may_focus),
                                        &message);
            if (owner && !message.empty())
              owner->ShowRegularWindowWarning(u"Split View",
                                              std::move(message));
          },
          weak_.GetWeakPtr(), prepared, std::move(may_focus)));
  return true;
}

bool Desktop::FinishRegularSplit(const RegularSplitIntent& prepared,
                                 base::RepeatingCallback<bool()> may_focus,
                                 std::u16string* error) {
  if (IsCommandBarOpen() || !MatchesRegularSplitSources(prepared))
    return false;
  for (const auto& profile : prepared.profiles) {
    if (!LoadedProfile(profile)) {
      if (error)
        *error = u"The browser profile is unavailable. Try the action again.";
      return false;
    }
  }
  const auto owner = weak_.GetWeakPtr();
  auto intent = prepared;
  if (!swift_workspace_->ApplySplit(intent, true, regular_window_.get(),
                                    error) ||
      !owner)
    return false;
  PublishCommittedSplit(std::move(may_focus));
  return true;
}

void Desktop::PublishCommittedSplit(base::RepeatingCallback<bool()> may_focus) {
  if (!CanApplyRegularSplit())
    return;
  const auto owner = weak_.GetWeakPtr();
  ReconcileRegularPageHosts();
  if (!owner || !CanApplyRegularSplit())
    return;
  const auto current = swift_workspace_->Space({}, regular_window_.get());
  DismissFind(false);
  RestoreSpace(current, false);
  if (!owner)
    return;
  NotifyOtherWindowOfWorkspaceChange();
  if (active() && may_focus && may_focus.Run() && owner &&
      CanApplyRegularSplit() && CanFocusAfterSpaceSwitch())
    FocusRegularTabWhenActive(active());
}

bool Desktop::BeginSplitCommandBar(base::RepeatingClosure update) {
  if (!CanBeginSplitCommand() || IsCommandBarOpen())
    return false;
  EndCommandBar();
  auto session = std::make_unique<CommandSession>(
      *swift_workspace_, *this, true, std::move(update), true);
  if (!session->valid())
    return false;
  command_ = std::move(session);
  return true;
}

CommandSubmission Desktop::SubmitSplitCommand(
    std::optional<size_t> row,
    bool provider_only,
    base::RepeatingCallback<bool()> may_commit,
    base::RepeatingCallback<bool()> may_focus,
    base::OnceCallback<void(CommandSubmission)> done) {
  if (!CanApplyRegularSplit() || !command_ || !IsCommandBarOpen())
    return CommandSubmission::kNone;
  auto prepared = command_->PrepareSplit(row, provider_only);
  if (!prepared)
    return CommandSubmission::kNone;
  if (prepared->destination.kind == AVEN_COMMAND_USE_PROVIDER) {
    return command_->Submit(row, provider_only, true).first ==
                   AVEN_SPLIT_COMMAND_USE_PROVIDER
               ? CommandSubmission::kProvider
               : CommandSubmission::kNone;
  }
  if (!command_->BeginSplitLoad())
    return CommandSubmission::kNone;
  const auto owner = weak_.GetWeakPtr();
  const auto session = command_->GetWeakPtr();
  std::vector<std::string> pending;
  if (!LoadedProfile(prepared->destination.profile))
    pending.push_back(prepared->destination.profile);
  auto finish = base::BindOnce(
      [](base::WeakPtr<Desktop> owner, base::WeakPtr<CommandSession> session,
         CommandSession::PreparedSplit prepared, std::optional<size_t> row,
         bool provider_only, base::RepeatingCallback<bool()> may_commit,
         base::RepeatingCallback<bool()> may_focus,
         base::OnceCallback<void(CommandSubmission)> done, std::string error) {
        if (!owner || !session || owner->command_.get() != session.get())
          return;
        session->EndSplitLoad();
        if (!owner->CanApplyRegularSplit() || !owner->IsCommandBarOpen())
          return;
        if (!may_commit || !may_commit.Run() || !owner || !session ||
            owner->command_.get() != session.get()) {
          if (owner && session && owner->command_.get() == session.get())
            std::move(done).Run(CommandSubmission::kNone);
          return;
        }
        if (!error.empty()) {
          owner->ShowRegularWindowWarning(u"Split View",
                                          base::UTF8ToUTF16(error));
          if (owner)
            std::move(done).Run(CommandSubmission::kNone);
          return;
        }
        const auto fresh = session->PrepareSplit(row, provider_only);
        if (!fresh || fresh->destination != prepared.destination ||
            !owner->MatchesRegularSplitSources(prepared.source) ||
            !owner->LoadedProfile(prepared.destination.profile)) {
          owner->ShowRegularWindowWarning(
              u"Split View",
              u"The page or results changed while opening the profile. Choose "
              u"the result again.");
          if (owner)
            std::move(done).Run(CommandSubmission::kNone);
          return;
        }
        // Prepare and the existing Core commit run on this same UI sequence;
        // no UI/client callback separates their exact resolved-value check.
        const auto submitted = session->Submit(row, provider_only, true);
        if (submitted.first != AVEN_SPLIT_COMMAND_COMMITTED ||
            submitted.second.empty()) {
          owner->ShowRegularWindowWarning(
              u"Split View",
              u"Could not add the pane. Check the workspace and try again.");
          if (owner)
            std::move(done).Run(CommandSubmission::kNone);
          return;
        }
        owner->PublishCommittedSplit(std::move(may_focus));
        if (owner)
          std::move(done).Run(CommandSubmission::kDismiss);
      },
      owner, session, std::move(*prepared), row, provider_only,
      std::move(may_commit), std::move(may_focus), std::move(done));
  // Always leave the synchronous WinUI submit callback before completing it.
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::OnceCallback<void(std::string)> finish, std::string error) {
            base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                FROM_HERE, base::BindOnce(std::move(finish), std::move(error)));
          },
          std::move(finish)));
  return CommandSubmission::kNone;
}


bool Desktop::BeginCommandBar(bool new_tab, base::RepeatingClosure update) {
#if BUILDFLAG(IS_WIN)
  website_command_.Reset();
#endif
  if (regular_restore_busy_)
    return false;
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

#if BUILDFLAG(IS_WIN)
void Desktop::ConfigureCommandCatalog(int32_t capabilities) {
  if (!command_)
    return;
  const auto core = GetProfileSettingsCore();
  if (!core || !core->pages_complete() ||
      !swift_workspace_->command_settings_allowed_ ||
      !swift_workspace_->command_open_settings_)
    capabilities &= ~AVEN_COMMAND_CHROMIUM;
  command_->ConfigureCatalog(capabilities);
}

std::pair<int32_t, std::string> Desktop::SubmitCatalogCommand(
    std::optional<size_t> row) {
  if (!command_ || regular_restore_busy_ || closing_)
    return {AVEN_COMMAND_NONE, {}};
  return command_->Submit(row, false);
}

bool Desktop::SupportsCommandDecorations() const {
  return swift_workspace_ && swift_workspace_->command_decoration_;
}

std::optional<CommandDecoration> Desktop::CommandProviderDecoration() const {
  return command_ ? command_->ProviderDecoration() : std::nullopt;
}
#endif

CommandSubmission Desktop::SubmitCommand(std::optional<size_t> row,
                                         bool provider_only) {
  if (regular_restore_busy_ || !command_ || closing_)
    return CommandSubmission::kNone;
  auto [kind, value] = command_->Submit(row, provider_only);
  if (kind == AVEN_COMMAND_USE_PROVIDER)
    return CommandSubmission::kProvider;
#if BUILDFLAG(IS_WIN)
  if (kind == AVEN_PROFILE_COMMAND_NEW_DOCUMENT && value == "newDocument")
    return CommandSubmission::kNone;
#endif
  if (kind == AVEN_COMMAND_SELECT_TAB) {
    auto pages = tabs();
    auto selected = std::ranges::find_if(pages, [&](auto page) {
      return TabState::Get(page.get())->id == value;
    });
    if (selected == pages.end()) {
#if BUILDFLAG(IS_WIN)
      if (CanSelectSavedRegularTab(value)) {
        const auto expected =
            swift_workspace_->Space({}, regular_window_.get());
        // Selection runs after the command surface dismisses, only while its
        // original selection and Space still belong to this intent.
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE,
            base::BindOnce(
                [](base::WeakPtr<Desktop> owner, WorkspaceSpace expected,
                   std::string id) {
                  if (!owner || owner->closing_ || !owner->swift_workspace_)
                    return;
                  const auto current = owner->swift_workspace_->Space(
                      {}, owner->regular_window_.get());
                  const auto selected_id = [](const WorkspaceSpace& space) {
                    const auto tab = std::ranges::find(
                        space.tabs, true, &WorkspaceSpace::Tab::selected);
                    return tab == space.tabs.end() ? std::string() : tab->id;
                  };
                  if (current.space_id == expected.space_id &&
                      selected_id(current) == selected_id(expected))
                    owner->SelectRegularTab(id);
                },
                weak_.GetWeakPtr(), expected, value));
        return CommandSubmission::kDismiss;
      }
#endif
      return CommandSubmission::kNone;
    }
    auto* page = selected->get();
    SelectSidebarPage(page->GetWeakPtr());
    return active_ == page ? CommandSubmission::kDismiss
                           : CommandSubmission::kNone;
  }
  const GURL url(value);
  const bool new_tab = command_->new_tab();
  if (kind != AVEN_COMMAND_NAVIGATE)
    return CommandSubmission::kNone;
  if (!CanNavigate(url, new_tab ? nullptr : active_.get())) {
#if BUILDFLAG(IS_WIN)
    if (SubmitWebsiteCommand(url, new_tab))
      return CommandSubmission::kDismiss;
#endif
    return CommandSubmission::kNone;
  }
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
#if BUILDFLAG(IS_WIN)
  const bool use_download_index = true;
#else
  const bool use_download_index =
      base::CommandLine::ForCurrentProcess()->HasSwitch(
          "aven-desktop-durable-downloads");
#endif
  if (use_download_index) {
    download_index_ =
        std::make_unique<DesktopDownloadIndex>(directory, profile_->GetPath());
#if BUILDFLAG(IS_WIN)
    const auto protection = ReadSpacesManager();
    std::vector<std::string> denied;
    if (protection) {
      for (const auto& column : protection->columns) {
        if (column.flags & 8)
          denied.push_back(column.profile);
      }
    } else {
      const auto profiles = swift_workspace_->ProfileIDs();
      denied.assign(profiles.begin(), profiles.end());
    }
    download_index_->DenyProtectedProfiles(std::move(denied));
    download_index_->SetPrivateFileRetainer(base::BindRepeating(
        [](base::WeakPtr<Desktop> owner, const std::string& profile) {
          return owner ? owner->BeginPrivateSpaceFileOperation(profile)
                       : base::OnceClosure();
        },
        weak_.GetWeakPtr()));
#endif
  }
#if BUILDFLAG(IS_WIN)
  RecoverWindowsOrdinaryStorage(std::move(ready));
  return;
#else
  const auto space = swift_workspace_->Space();
  auto pending = PendingProfiles(space);
  if (!pending) {
    std::move(ready).Run("The workspace contains an invalid browser profile.");
    return;
  }
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  LoadWorkspaceProfiles(std::move(*pending), std::move(ready));
#endif
}

bool Desktop::OpenRegularWorkspace(Desktop& primary, bool retained_workspace) {
#if BUILDFLAG(IS_WIN)
  if (retained_workspace &&
      (!primary.parts_ ||
       primary.parts_->RetainWorkspaceOwner().get() != &primary ||
       !primary.parts_->Windows().empty()))
    return false;
#else
  if (retained_workspace)
    return false;
#endif
  CHECK(!swift_workspace_);
  auto window = primary.swift_workspace_->OpenRegularWindow(
      primary.regular_window_.get());
  if (!window)
    return false;
  auto space = primary.swift_workspace_->Space({}, window.get());
  if (space.space_id.empty() ||
      (!retained_workspace &&
       (space.space_id != primary.active_space_id_ ||
        space.profile_id != primary.space_profile_id_ ||
        (primary.IsWorkspaceSpaceAccessible(space.space_id) &&
         !primary.LoadedProfile(space.profile_id)))) ||
      std::ranges::any_of(space.tabs, &WorkspaceSpace::Tab::selected)) {
    return false;
  }
  primary_ = primary.primary_ ? primary.primary_.get() : &primary;
  swift_workspace_ = primary_->swift_workspace_.get();
  regular_window_ = std::move(window);
  active_space_id_ = std::move(space.space_id);
  space_profile_id_ = std::move(space.profile_id);
  return true;
}

std::optional<SavedRegularWindowLayout> Desktop::ReadRegularWindowLayout()
    const {
  return swift_workspace_ && !IsRegularChild()
             ? swift_workspace_->ReadRegularLayout()
             : std::nullopt;
}

void Desktop::RestoreRegularWorkspace(Desktop& primary,
                                      const std::string& id,
                                      WorkspaceReady ready) {
  CHECK(!swift_workspace_);
  auto window = primary.swift_workspace_->RestoreRegularWindow(id);
  if (!window) {
    std::move(ready).Run("Could not restore the saved window.");
    return;
  }
  primary_ = primary.primary_ ? primary.primary_.get() : &primary;
  swift_workspace_ = primary_->swift_workspace_.get();
  regular_window_ = std::move(window);
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  auto pending = PendingProfiles(space);
  if (!pending) {
    std::move(ready).Run("The saved window contains an invalid profile.");
    return;
  }
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  LoadWorkspaceProfiles(std::move(*pending), std::move(ready));
}

bool Desktop::PersistRegularWindowLayout(
    const std::vector<Desktop*>& children,
    const std::vector<std::optional<PrimaryWindowPlacement>>& frames,
    const std::optional<PrimaryWindowPlacement>& primary_frame,
    bool hidden) {
  if (!swift_workspace_ || IsRegularChild())
    return false;
  std::vector<const RegularWindow*> windows;
  for (const auto* child : children) {
    if (!child || child->primary_ != this || !child->regular_window_)
      return false;
    windows.push_back(child->regular_window_.get());
  }
  return swift_workspace_->SaveRegularLayout(windows, frames, primary_frame,
                                             hidden);
}

std::optional<int32_t> Desktop::RegularPageHost(
    const std::string& tab,
    const std::vector<base::WeakPtr<Desktop>>& owners,
    bool visible_only) const {
  if (owners.empty() || !owners.front() || owners.front()->IsRegularChild())
    return std::nullopt;
  std::vector<const RegularWindow*> children;
  std::vector<int32_t> visible;
  int32_t focused = -1;
  for (size_t i = 0; i < owners.size(); ++i) {
    const auto& owner = owners[i];
    if (!owner || owner->swift_workspace_ != swift_workspace_ ||
        (i && !owner->regular_window_))
      return std::nullopt;
    if (i)
      children.push_back(owner->regular_window_.get());
    visible.push_back((visible_only ? owner->RegularBrowsingContainerAvailable()
                                    : !owner->closing_)
                          ? 1
                          : 0);
    if (owner->RegularWindowHasForeground())
      focused = static_cast<int32_t>(i);
  }
  const auto host =
      swift_workspace_->RegularPageHost(tab, children, visible, focused);
#if BUILDFLAG(IS_WIN)
  // A parked primary cannot hand off a live page. Resolve a shared selection
  // against its children before creating the page, even while the primary
  // still has foreground during startup. Keep primary-only pages reserved.
  if (host == 0 && parts_ && parts_->PrimaryIsOrWillBeParked()) {
    visible.front() = 0;
    const auto child =
        swift_workspace_->RegularPageHost(tab, children, visible, focused);
    if (visible_only || child != -1)
      return child;
  }
#endif
  return host;
}

bool Desktop::OwnsTab(std::string_view id) const {
  if (regular_window_)
    return regular_window_->tab_ids.contains(id);
  return swift_workspace_ && std::ranges::any_of(tabs_, [&](const auto& page) {
           return TabState::Get(page.get())->id == id;
         });
}

bool Desktop::TabInOtherWindow(std::string_view id) const {
  return std::ranges::any_of(RegularWindowOwners(), [&](const auto& other) {
    return other && other.get() != this && other->OwnsTab(id);
  });
}

void Desktop::NotifyOtherWindowOfWorkspaceChange() {
  for (const auto& other : RegularWindowOwners()) {
    if (other && other.get() != this) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&Desktop::Update, other));
    }
  }
}

void Desktop::RefreshAfterChildClose() {
  if (!swift_workspace_ || closing_)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto space =
      swift_workspace_->Space(active_space_id_, regular_window_.get());
  for (const auto& tab : space.tabs) {
    if (!OwnsTab(tab.id) && !TabInOtherWindow(tab.id) &&
        LoadedProfile(tab.profile_id)) {
      RestoreTab(tab.id, space.space_id, tab.profile_id, tab.raw_url, tab.title,
                 false, tab.pending_web_navigation);
      if (!owner)
        return;
    }
  }
  Update();
}

std::optional<std::vector<std::string>> Desktop::PendingProfiles(
    const WorkspaceSpace& space) const {
  if (space.space_id.empty())
    return std::nullopt;
  if (!IsWorkspaceProfileAccessible(space.profile_id))
    return std::vector<std::string>();
  const auto profiles = swift_workspace_->ProfileIDs();
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  std::set<std::string> needed{space.profile_id};
  for (const auto& tab : space.tabs) {
    if (!IsRegularChild() || SupportsMultipleRegularWindows() ||
        OwnsTab(tab.id))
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
  if (!swift_workspace_ || !IsWorkspaceProfileAccessible(id)) {
    std::move(ready).Run("Unlock this Space before opening its profile.");
    return;
  }
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  const auto path = WorkspaceProfilePath(root, id);
#if BUILDFLAG(IS_WIN)
  auto* owner = primary_ ? primary_.get() : this;
  if (auto entry = owner->encrypted_profiles_.find(id);
      entry != owner->encrypted_profiles_.end()) {
    if (entry->second.sealing || !entry->second.vault) {
      std::move(ready).Run("This Space is still sealing its profile.");
      return;
    }
    ++entry->second.loading;
    base::ThreadPool::PostTaskAndReplyWithResult(
        FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_BLOCKING},
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault) {
              return vault->ValidateProfileRoot();
            },
            entry->second.vault),
        base::BindOnce(
            [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> owner,
               base::FilePath path, std::string id,
               std::vector<std::string> pending, WorkspaceReady ready,
               bool safe) {
              if (root) {
                if (auto entry = root->encrypted_profiles_.find(id);
                    entry != root->encrypted_profiles_.end())
                  --entry->second.loading;
              }
              if (!owner) {
                std::move(ready).Run(
                    "The window closed while opening its profile.");
                return;
              }
              owner->LoadWorkspaceProfile(path, std::move(id),
                                          std::move(pending), std::move(ready),
                                          safe);
            },
            owner->weak_.GetWeakPtr(), weak_.GetWeakPtr(), path, std::move(id),
            std::move(pending), std::move(ready)));
    return;
  }
#endif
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
  if (!safe_path || !swift_workspace_ || !IsWorkspaceProfileAccessible(id)) {
    std::move(ready).Run("An Aven browser profile path is unavailable.");
    return;
  }
#if BUILDFLAG(IS_WIN)
  std::shared_ptr<PrivateProfileCreationObservation> creation_observation;
#endif
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  auto& root = primary_ ? *primary_ : *this;
  if (auto entry = root.encrypted_profiles_.find(id);
      entry != root.encrypted_profiles_.end()) {
#if BUILDFLAG(IS_WIN)
    auto* existing_profile =
        g_browser_process->profile_manager()->GetProfileByPath(path);
    if (!existing_profile && entry->second.destroyed &&
        !*entry->second.destroyed) {
      std::move(ready).Run(
          "This private profile is still closing. Try again shortly.");
      return;
    }
    const bool prior_closed =
        entry->second.destroyed && *entry->second.destroyed;
    const bool no_prior_object =
        (!entry->second.profile_creation_started || prior_closed) &&
        !entry->second.loading && !root.workspace_profiles_.contains(id) &&
        !existing_profile;
    if (!existing_profile && !entry->second.loading && prior_closed)
      entry->second.destroyed.reset();
    entry->second.profile_creation_started = true;
    creation_observation = ObservePrivateProfileCreation(
        g_browser_process->profile_manager(), path, no_prior_object,
        base::BindRepeating(
            [](base::WeakPtr<Desktop> root, const std::string& id,
               std::shared_ptr<bool> state) {
              if (!root)
                return;
              const auto entry = root->encrypted_profiles_.find(id);
              if (entry != root->encrypted_profiles_.end())
                entry->second.destroyed = std::move(state);
            },
            root.weak_.GetWeakPtr(), id));
#endif
    ++entry->second.loading;
  }
#endif
  base::OnceCallback<void(Profile*)> initialized = base::BindOnce(
      [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> owner,
         base::FilePath path, std::string id,
         std::vector<std::string> remaining, WorkspaceReady ready,
         Profile* profile) {
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
        if (root) {
          if (auto entry = root->encrypted_profiles_.find(id);
              entry != root->encrypted_profiles_.end())
            --entry->second.loading;
        }
#endif
        if (owner)
          owner->WorkspaceProfileLoaded(path, std::move(id),
                                        std::move(remaining), std::move(ready),
                                        profile);
        else
          std::move(ready).Run("The window closed while opening its profile.");
      },
      (primary_ ? primary_.get() : this)->weak_.GetWeakPtr(),
      weak_.GetWeakPtr(), path, id, std::move(remaining), std::move(ready));
#if BUILDFLAG(IS_WIN)
  if (creation_observation) {
    initialized = base::BindOnce(
        [](base::WeakPtr<Desktop> root, std::string id,
           std::shared_ptr<PrivateProfileCreationObservation> observation,
           base::OnceCallback<void(Profile*)> initialized, Profile* profile) {
          if (!profile && root &&
              PrivateProfileRejectedWithoutObject(observation)) {
            const auto entry = root->encrypted_profiles_.find(id);
            if (entry != root->encrypted_profiles_.end())
              entry->second.profile_creation_started = false;
          }
          std::move(initialized).Run(profile);
        },
        root.weak_.GetWeakPtr(), id, creation_observation,
        std::move(initialized));
  }
#endif
  g_browser_process->profile_manager()->CreateProfileAsync(
      path, std::move(initialized));
#if BUILDFLAG(IS_WIN)
  PrivateProfileCreationCallReturned(creation_observation);
#endif
}

void Desktop::WorkspaceProfileLoaded(const base::FilePath& path,
                                     std::string id,
                                     std::vector<std::string> remaining,
                                     WorkspaceReady ready,
                                     Profile* profile) {
  if (!swift_workspace_ || !IsWorkspaceProfileAccessible(id)) {
    std::move(ready).Run("This Space locked before its profile was ready.");
    return;
  }
  if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord() ||
      profile->GetPath() != path || profile == profile_) {
    std::move(ready).Run("Could not open an Aven browser profile.");
    return;
  }
  auto& owner = primary_ ? *primary_ : *this;
#if BUILDFLAG(IS_WIN)
  if (owner.encrypted_profiles_.contains(id) &&
      g_browser_process->profile_manager()->GetProfileByPath(path) != profile) {
    std::move(ready).Run("Could not open an Aven browser profile.");
    return;
  }
#endif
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
  bool private_profile = false;
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  private_profile = owner.encrypted_profiles_.contains(id);
  if (private_profile) {
#if BUILDFLAG(IS_WIN)
    if (!profile->GetPrefs()->HasPrefPath(prefs::kDownloadDefaultDirectory))
#endif
      profile->GetPrefs()->SetFilePath(prefs::kDownloadDefaultDirectory,
                                       path.AppendASCII("Downloads"));
#if BUILDFLAG(IS_WIN)
    if (!profile->GetPrefs()->HasPrefPath(prefs::kSaveFileDefaultDirectory))
#endif
      profile->GetPrefs()->SetFilePath(prefs::kSaveFileDefaultDirectory,
                                       path.AppendASCII("Downloads"));
  }
#endif
#if BUILDFLAG(IS_WIN)
  if (private_profile) {
    auto& state = owner.encrypted_profiles_.at(id);
    if (!owner.download_index_ || state.sealing || !state.vault) {
      std::move(ready).Run("The private Library is unavailable.");
      return;
    }
    state.destroyed = PrivateProfileCloseState(profile);
    if (!state.destroyed) {
      std::move(ready).Run("An Aven browser profile is closing.");
      return;
    }
    state.index_closed = false;
    ++state.loading;
    owner.download_index_->ObservePrivate(
        id, profile, state.vault,
        base::BindOnce(
            [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> owner,
               std::string id, std::vector<std::string> remaining,
               WorkspaceReady ready, bool attached) {
              if (root) {
                if (auto state = root->encrypted_profiles_.find(id);
                    state != root->encrypted_profiles_.end())
                  --state->second.loading;
              }
              if (!attached || !owner ||
                  !owner->IsWorkspaceProfileAccessible(id)) {
                std::move(ready).Run(
                    "The private Library could not be opened.");
                return;
              }
              owner->LoadWorkspaceProfiles(std::move(remaining),
                                           std::move(ready));
            },
            owner.weak_.GetWeakPtr(), weak_.GetWeakPtr(), id,
            std::move(remaining), std::move(ready)));
    return;
  }
#endif
  if (owner.download_index_ && !private_profile)
    owner.download_index_->Observe(std::move(id), profile);
  LoadWorkspaceProfiles(std::move(remaining), std::move(ready));
}

Profile* Desktop::LoadedProfile(const std::string& id) const {
  const auto& profiles =
      primary_ ? primary_->workspace_profiles_ : workspace_profiles_;
  const auto profile = profiles.find(id);
  return profile == profiles.end() ? nullptr : profile->second.profile;
}

std::string Desktop::PinnedLibraryProfileID() const {
  const auto* profile = ProfileID(active());
  return profile && IsWorkspaceProfileAccessible(*profile) ? *profile
                                                          : std::string();
}

bool Desktop::IsWorkspaceProfileAccessible(const std::string& id) const {
  if (!swift_workspace_ || !swift_workspace_->ProfileAccessible(id))
    return false;
#if BUILDFLAG(IS_WIN)
  const auto* root = primary_ ? primary_.get() : this;
  if (const auto state = root->encrypted_profiles_.find(id);
      state != root->encrypted_profiles_.end() &&
      (state->second.sealing || state->second.enrollment_cleanup_pending))
    return false;
#endif
  if (!(primary_ ? primary_->space_protection_ready_
                 : space_protection_ready_)) {
    const auto manager = ReadSpacesManager();
    if (manager &&
        std::ranges::any_of(manager->columns, [&](const auto& column) {
          return column.profile == id && (column.flags & 8);
        }))
      return false;
  }
  return true;
}

std::vector<Desktop::PinnedCreateProfile> Desktop::PinnedLibraryProfiles()
    const {
  auto profiles = swift_workspace_
                      ? swift_workspace_->CreateProfiles(space_profile_id_)
                      : std::vector<PinnedCreateProfile>();
  std::erase_if(profiles, [&](const auto& profile) {
    return !IsWorkspaceProfileAccessible(profile.id);
  });
  return profiles;
}

bool Desktop::SupportsLibraryProfiles() const {
  return swift_workspace_ != nullptr;
}

Profile* Desktop::PinnedLibraryProfile(const std::string& id) const {
  const auto profiles = PinnedLibraryProfiles();
  if (std::ranges::find(profiles, id, &PinnedCreateProfile::id) ==
      profiles.end())
    return nullptr;
  auto* profile = LoadedProfile(id);
  return profile && profile->IsRegularProfile() && !profile->IsOffTheRecord()
             ? profile
             : nullptr;
}

void Desktop::EnsurePinnedLibraryProfile(
    std::string id,
    base::OnceCallback<void(std::u16string)> ready) {
  const auto profiles = PinnedLibraryProfiles();
  if (!swift_workspace_ || closing_ || unloading_ ||
      std::ranges::find(profiles, id, &PinnedCreateProfile::id) ==
          profiles.end()) {
    std::move(ready).Run(u"This browser profile is unavailable.");
    return;
  }
  std::vector<std::string> pending;
  if (!PinnedLibraryProfile(id))
    pending.push_back(id);
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string id,
             base::OnceCallback<void(std::u16string)> ready,
             std::string error) {
            if (!owner)
              return;
            if (error.empty() && !owner->PinnedLibraryProfile(id))
              error = "The browser profile changed. Open the Library again.";
            std::move(ready).Run(base::UTF8ToUTF16(error));
          },
          weak_.GetWeakPtr(), std::move(id), std::move(ready)));
}

bool Desktop::SupportsPinnedArchive() const {
  return swift_workspace_ &&
         swift_workspace_->SupportsArchive(regular_window_.get());
}

std::optional<std::vector<Desktop::PinnedArchiveRow>>
Desktop::PinnedArchiveRows(const std::string& query) const {
  return SupportsPinnedArchive() ? swift_workspace_->ArchiveRows(query)
                                 : std::nullopt;
}

#if BUILDFLAG(IS_WIN)
DesktopDownloadIndex* Desktop::PinnedLibraryDownloadIndex() const {
  return primary_ ? primary_->download_index_.get() : download_index_.get();
}

#endif

void Desktop::RestorePinnedArchive(
    std::string id,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> done) {
  if (!SupportsPinnedArchive() || !CanTraversePageFocus() ||
      !can_activate.Run()) {
    std::move(done).Run(
        u"This archived tab is no longer available. Select it again.");
    return;
  }
  auto [url, profile] = swift_workspace_->PrepareArchive(id);
  if (!url.is_valid() || profile.empty()) {
    std::move(done).Run(u"This archived address or profile is unavailable.");
    return;
  }
  if (LoadedProfile(profile)) {
    FinishPinnedArchiveRestore(std::move(id), std::move(url),
                               std::move(profile), std::move(can_activate),
                               std::move(done), {});
    return;
  }
  std::vector<std::string> pending{profile};
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(&Desktop::FinishPinnedArchiveRestore, weak_.GetWeakPtr(),
                     std::move(id), std::move(url), std::move(profile),
                     std::move(can_activate), std::move(done)));
}

void Desktop::FinishPinnedArchiveRestore(
    std::string id,
    GURL address,
    std::string profile,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> done,
    std::string load_error) {
  if (!load_error.empty() || !CanTraversePageFocus() || !can_activate.Run() ||
      !SupportsPinnedArchive() ||
      swift_workspace_->PrepareArchive(id) != std::pair(address, profile)) {
    std::move(done).Run(
        load_error.empty()
            ? u"This archived tab is no longer available. Select it again."
            : base::UTF8ToUTF16(load_error));
    return;
  }
  auto* context = LoadedProfile(profile);
  if (!context || !context->IsRegularProfile() || context->IsOffTheRecord()) {
    std::move(done).Run(u"The original profile is unavailable. Try again.");
    return;
  }
  content::WebContents::CreateParams params(context);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  if (!page || !can_activate.Run()) {
    std::move(done).Run(u"Could not prepare the restored page. Try again.");
    return;
  }
  auto [tab, error] =
      swift_workspace_->RestoreArchive(id, profile, regular_window_.get());
  if (tab.empty()) {
    std::move(done).Run(std::move(error));
    return;
  }
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  const auto restored =
      std::ranges::find(space.tabs, tab, &WorkspaceSpace::Tab::id);
  CHECK(restored != space.tabs.end());
  CHECK_EQ(restored->profile_id, profile);
  CHECK_EQ(restored->url, address);
  auto* contents = page.get();
  if (regular_window_)
    regular_window_->tab_ids.insert(tab);
  Add(std::move(page), false, std::move(tab), space.space_id, true);
  auto* state = TabState::Get(contents);
  state->saved_url = address;
  state->saved_title = restored->title;
  state->load_saved_url = true;
  state->unpresented_placeholder = true;
  auto entry = content::NavigationEntry::Create();
  entry->SetURL(address);
  entry->SetTitle(restored->title);
  std::vector<std::unique_ptr<content::NavigationEntry>> entries;
  entries.push_back(std::move(entry));
  contents->GetController().Restore(0, content::RestoreType::kRestored,
                                    &entries);
  RestoreSpace(space, false);
  NotifyOtherWindowOfWorkspaceChange();
  std::move(done).Run({});
}

Profile* Desktop::NewTabProfile() const {
  return swift_workspace_ ? LoadedProfile(space_profile_id_) : profile_.get();
}

std::optional<SpaceBackdropStyle> Desktop::GetActiveSpaceBackdrop() const {
  auto style = swift_workspace_ ? swift_workspace_->SpaceStyle(active_space_id_)
                                : std::nullopt;
  return style ? std::optional(std::move(style->backdrop)) : std::nullopt;
}

bool Desktop::HasPendingSpaceProfileChange() const {
#if BUILDFLAG(IS_WIN)
  const auto* root = primary_ ? primary_.get() : this;
  if (root->space_profile_change_ &&
      root->space_profile_change_->startup_recovery)
    return true;
#endif
  return space_profile_change_ != nullptr;
}

bool Desktop::IsPendingSpaceProfileUnload(
    const content::WebContents* page) const {
  const auto& request = space_profile_change_;
  return request && request->waiting &&
         request->checked < request->pages.size() &&
         request->pages[request->checked].owner.get() == this &&
         request->pages[request->checked].page.get() == page;
}

uint64_t Desktop::QuerySpaceProfiles(
    const std::string& space,
    std::vector<PinnedCreateProfile>* profiles) {
  if (!profiles || !GetActiveSpaceEdit() || space != active_space_id_ ||
      !RegularWindowHasForeground())
    return 0;
  std::vector<SpaceProfileChange::Replacement> replacements;
  std::string profile;
  uint64_t ticket = 0;
  const auto error = swift_workspace_->ChangeSpaceProfile(
      0, regular_window_.get(), space, space_profile_id_, space_profile_id_, {},
      {}, ticket, profile, replacements);
  if (!error.empty() || !ticket || profile != space_profile_id_ ||
      !replacements.empty())
    return 0;
  space_profile_menu_ticket_ = ticket;
  space_profile_menu_space_ = space;
  space_profile_menu_source_ = profile;
  *profiles = swift_workspace_->CreateProfiles(profile);
  return ticket;
}

bool Desktop::AssignSpaceProfile(uint64_t ticket,
                                 const std::string& target,
                                 const std::u16string& name,
                                 const std::u16string& icon) {
  if (!ticket || ticket != space_profile_menu_ticket_ ||
      space_profile_menu_space_ != active_space_id_ ||
      space_profile_menu_source_ != space_profile_id_ ||
      !GetActiveSpaceEdit() || !RegularWindowHasForeground())
    return false;
  space_profile_menu_ticket_ = 0;
  return BeginSpaceProfileChange(active_space_id_, space_profile_id_, ticket,
                                target, name, icon, false, {});
}

bool Desktop::AssignManagerSpaceProfile(const SpacesManagerSnapshot& expected,
    const std::string& space, const std::string& target,
    const std::u16string& name, const std::u16string& icon,
    base::OnceCallback<void(std::u16string)> done) {
  const auto current = ReadSpacesManager();
  if (!current || current->revision != expected.revision ||
      current->rows_revision != expected.rows_revision ||
      !CanTraversePageFocus() || !RegularWindowHasForeground())
    return false;
  const auto source = std::ranges::find(current->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  return source != current->columns.end() && !(source->flags & 8) &&
         BeginSpaceProfileChange(space, source->profile, 0, target, name, icon,
                                 true, std::move(done));
}

bool Desktop::BeginSpaceProfileChange(std::string space, std::string source,
    uint64_t ticket, const std::string& target, const std::u16string& name,
    const std::u16string& icon, bool manager,
    base::OnceCallback<void(std::u16string)> done) {
#if BUILDFLAG(IS_WIN)
  if (HasPendingSpaceProfileChange())
    return false;
#endif
  auto request = std::make_shared<SpaceProfileChange>();
  request->initiator = weak_.GetWeakPtr();
  request->space = std::move(space);
  request->source = std::move(source);
  request->manager = manager;
  request->done = std::move(done);
  request->ticket = ticket;
  std::vector<SpaceProfileChange::Replacement> replacements;
  auto error = swift_workspace_->ChangeSpaceProfile(
      0, regular_window_.get(), request->space, request->source, target, name,
      icon, request->ticket, request->target, replacements, request->manager);
  if (!error.empty()) {
    ShowRegularTabCloseError(std::move(error));
    return false;
  }
  request->replacements = std::move(replacements);
  return StartSpaceChangeRenderers(std::move(request));
}

bool Desktop::StartSpaceChangeRenderers(
    std::shared_ptr<SpaceProfileChange> request) {
  const auto& replacements = request->replacements;
  const auto cancel = [&] {
    if (request->change) {
      CancelSpaceChange(*request->change);
    } else {
      std::string ignored;
      std::vector<SpaceProfileChange::Replacement> rows;
      swift_workspace_->ChangeSpaceProfile(2, regular_window_.get(),
          request->space, request->source, {}, {}, {}, request->ticket,
          ignored, rows, request->manager);
    }
  };
#if BUILDFLAG(IS_WIN)
  if (HasPendingSpaceProfileChange()) {
    cancel();
    return false;
  }
#endif
  auto owners = RegularWindowOwners();
  if (!parts_)
    owners.push_back(weak_.GetWeakPtr());
  // Every live owner participates, even if only its saved selection changes.
  for (const auto& owner : owners) {
    if (!owner || owner->swift_workspace_.get() != swift_workspace_.get() ||
        !owner->CanTraversePageFocus() || owner->IsQuickViewPresented() ||
        owner->IsCommandBarOpen() || !owner->retiring_space_pages_.empty()) {
      cancel();
      return false;
    }
  }
  for (const auto& owner : owners) {
    request->owners.push_back(owner);
    for (const auto& page : owner->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || (!request->change && state->space_id != request->space))
        continue;
      const auto replacement = std::ranges::find(
          replacements, state->id, &SpaceProfileChange::Replacement::previous);
      if (replacement == replacements.end())
        continue;
      auto* frame = page->GetPrimaryMainFrame();
      const auto* profile = owner->ProfileID(page.get());
      const bool placeholder =
          state->unpresented_placeholder && !state->attempted_pending_load &&
          !page->IsLoading() && (!frame || !frame->IsRenderFrameLive()) &&
          state->saved_url == replacement->url;
#if BUILDFLAG(IS_WIN)
      if (request->change && !request->change->selection.empty() &&
          (state->space_id != request->change->selection_space ||
           (placeholder && !state->IsClearPlaceholder()))) {
        cancel();
        return false;
      }
#endif
      if ((!placeholder &&
           (!frame || !frame->IsRenderFrameLive() || page->IsLoading() ||
            state->pending_web_navigation ||
            !page->GetController().GetLastCommittedEntry() ||
            page->GetController().NeedsReload() ||
            page->GetLastCommittedURL() != replacement->url ||
            state->saved_url != replacement->url)) ||
          page->GetDelegate() != owner.get() || page->IsBeingDestroyed() ||
          !profile || *profile != (replacement->profile.empty() ? request->source : replacement->profile) || state->close_committed ||
          state->save_error ||
          owner->LoadedProfile(*profile) != page->GetBrowserContext() ||
          page->GetController().GetPendingEntry()) {
        cancel();
        return false;
      }
      request->pages.push_back(
          {owner,
           page->GetWeakPtr(),
           frame ? std::optional(frame->GetWeakDocumentPtr()) : std::nullopt,
           page->GetLastCommittedURL(),
           state->id,
           replacement->next,
           state->space_id,
           *profile,
           placeholder,
           state->saved_url,
           state->pending_web_navigation,
           {},
           replacement->retained});
    }
  }
#if BUILDFLAG(IS_WIN)
  if (request->change && !request->change->selection.empty()) {
    const auto index = [&](const auto& page) {
      return std::ranges::find(replacements, page.previous,
                               &SpaceProfileChange::Replacement::previous);
    };
    // Core supplies the visual order, independently of renderer creation
    // order or which regular window hosts each page.
    std::ranges::sort(request->pages, {}, index);
    for (const auto& current : request->pages) {
      if (!current.placeholder)
        request->selection_input.push_back(
            current.page->IgnoreInputEvents(std::nullopt));
    }
  }
#endif
  for (const auto& owner : request->owners)
    owner->space_profile_change_ = request;
  if (request->change) {
    AdvanceSpaceProfileChange({}, true);
    return true;
  }
  LoadWorkspaceProfiles(
      {request->target},
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string error) {
            if (owner)
              owner->AdvanceSpaceProfileChange(std::move(error), true);
          },
          weak_.GetWeakPtr()));
  return true;
}

#if BUILDFLAG(IS_WIN)
const Desktop::SpaceProfileChange* Desktop::PendingSelectionChange() const {
  const auto* request = space_profile_change_.get();
  return request && request->change && !request->change->selection.empty()
             ? request
             : nullptr;
}

bool Desktop::SelectionPagesCurrent(const SpaceProfileChange& request) const {
  const auto& plan = *request.change;
  if ((plan.selection_current && !plan.selection_current.Run()) ||
      !IsWorkspaceSpaceAccessible(plan.selection_space) ||
      !IsWorkspaceSpaceAccessible(plan.space) ||
      RegularWindowOwners().size() != request.owners.size())
    return false;
  for (const auto& member : plan.selection) {
    if (!IsWorkspaceProfileAccessible(member.profile))
      return false;
    const auto current = std::ranges::find(request.pages, member.previous,
                                           &SpaceProfileChange::Page::previous);
    if (current == request.pages.end()) {
      if (!SavedTabPageAbsent(member.previous, false, nullptr, &request))
        return false;
      continue;
    }
    // A saved-only member must still be absent and a live one must still
    // be unique across the registered, borrowed and retiring owners.
    auto* page = current->page.get();
    auto* owner = current->owner.get();
    const auto* state = page ? TabState::Get(page) : nullptr;
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    if (!state || !owner || !frame || page->IsCrashed() || !current->document ||
        current->document->AsRenderFrameHostIfValid() != frame ||
        !owner->SavedTabPageAbsent(member.previous, false, page, &request) ||
        (current->placeholder ? !state->IsClearPlaceholder()
                              : !frame->IsRenderFrameLive()))
      return false;
  }
  return true;
}
#endif

bool Desktop::RecheckSpaceProfileChange() const {
  const auto& request = space_profile_change_;
  if (!request || !request->initiator || !swift_workspace_)
    return false;
#if BUILDFLAG(IS_WIN)
  if (request->change && !request->change->selection.empty() &&
      !SelectionPagesCurrent(*request))
    return false;
#endif
  for (const auto& owner : request->owners) {
    if (!owner || owner->space_profile_change_ != request || owner->closing_ ||
        owner->switching_space_ || !owner->tab_closes_.empty() ||
        owner->profile_replacement_ || owner->IsQuickViewPresented() ||
        owner->IsCommandBarOpen())
      return false;
  }
  for (const auto& current : request->pages) {
    const auto* owner = current.owner.get();
    auto* page = current.page.get();
    const auto* state = page ? TabState::Get(page) : nullptr;
    const auto* profile = owner && page ? owner->ProfileID(page) : nullptr;
    if (!owner || !page || page->GetDelegate() != owner || !state ||
        state->id != current.previous || state->space_id != current.source_space ||
        !profile || *profile != current.source_profile || state->close_committed ||
        state->save_error || page->IsBeingDestroyed() ||
        owner->LoadedProfile(*profile) != page->GetBrowserContext() ||
        state->saved_url != current.saved_url ||
        state->pending_web_navigation != current.pending_navigation ||
        (current.placeholder
             ? (!state->unpresented_placeholder ||
                state->attempted_pending_load || page->IsLoading() ||
                state->saved_url != current.saved_url ||
                state->pending_web_navigation != current.pending_navigation ||
                (page->GetPrimaryMainFrame() &&
                 page->GetPrimaryMainFrame()->IsRenderFrameLive()))
             : (!current.document || page->IsLoading() ||
                state->pending_web_navigation ||
                !page->GetController().GetLastCommittedEntry() ||
                page->GetController().NeedsReload() ||
                current.saved_url != page->GetLastCommittedURL() ||
                current.document->AsRenderFrameHostIfValid() !=
                    page->GetPrimaryMainFrame())) ||
        current.url != page->GetLastCommittedURL() ||
        page->GetController().GetPendingEntry())
      return false;
  }
  return true;
}

void Desktop::CancelSpaceProfileChange(std::u16string error) {
  const auto request = space_profile_change_;
#if BUILDFLAG(IS_WIN)
  if (request && request->startup_recovery)
    return;
#endif
  if (!request)
    return;
#if BUILDFLAG(IS_WIN)
  request->selection_input.clear();
#endif
  if (const auto initiator = request->initiator;
      initiator && initiator->swift_workspace_) {
    if (request->change) {
      initiator->CancelSpaceChange(*request->change);
    } else {
      std::string ignored;
      std::vector<SpaceProfileChange::Replacement> replacements;
      initiator->swift_workspace_->ChangeSpaceProfile(
          2, initiator->regular_window_.get(), request->space, request->source,
          {}, {}, {}, request->ticket, ignored, replacements, request->manager);
    }
  }
  for (const auto& owner : request->owners) {
    if (owner && owner->space_profile_change_ == request)
      owner->space_profile_change_.reset();
  }
  if (request->change_done)
    std::move(request->change_done).Run(false, error.empty() ? u"The Space change was cancelled." : std::move(error));
  else if (request->done)
    std::move(request->done).Run(error.empty() ? u"The Space change was cancelled." : std::move(error));
  else if (request->initiator && !error.empty())
    request->initiator->ShowRegularTabCloseError(std::move(error));
}

void Desktop::AdvanceSpaceProfileChange(std::string error, bool approved) {
  const auto request = space_profile_change_;
  const auto alive = weak_.GetWeakPtr();
  if (!request || request->initiator.get() != this)
    return;
  if (!error.empty() || !approved || !RecheckSpaceProfileChange()) {
#if BUILDFLAG(IS_WIN)
    if (request->change && !request->change->selection.empty()) {
      CancelSpaceProfileChange(approved ? u"The tabs changed. Try again."
                                        : u"The tabs were kept open.");
      return;
    }
#endif
    CancelSpaceProfileChange(error.empty()
                                 ? u"The Space profile was not changed."
                                 : base::UTF8ToUTF16(error));
    return;
  }
  if (request->waiting)
    return;
  while (request->checked < request->pages.size()) {
    auto* page = request->pages[request->checked].page.get();
    if (!request->pages[request->checked].retained &&
        !request->pages[request->checked].placeholder &&
        (page->NeedToFireBeforeUnload() ||
         DevToolsWindow::NeedsToInterceptBeforeUnload(page))) {
      request->waiting = true;
      if (!DevToolsWindow::InterceptPageBeforeUnload(page))
        page->DispatchBeforeUnload(false);
      return;
    }
    ++request->checked;
  }
  if (request->change) {
    const auto committed = swift_workspace_->ChangeSpace(
        regular_window_.get(), 1, *request->change, {}, request->authenticated);
    if (!committed.first) {
      CancelSpaceProfileChange(committed.second);
      return;
    }
    // Core accepted the durable/authenticated transaction. Only now remove
    // retired identities; future protected Profiles may initialize after here.
    for (const auto& current : request->pages) {
      if (current.retained) {
        if (current.page)
          TabState::Get(current.page.get())->space_id = request->change->space;
        continue;
      }
      auto* owner = current.owner.get();
      auto* page = current.page.get();
      if (!owner || !page)
        continue;
      const auto slot = std::ranges::find(owner->tabs_, page,
          &std::unique_ptr<content::WebContents>::get);
      if (slot == owner->tabs_.end())
        continue;
#if BUILDFLAG(IS_WIN)
      // The shared commit may have reset this pin under the same ID. A
      // closing renderer must never save its previous URL over that reset.
      if (!request->change->selection.empty())
        TabState::Get(page)->close_committed = true;
#endif
      if (owner->active_ == page)
        owner->active_ = nullptr;
      if (owner->regular_window_)
        owner->regular_window_->tab_ids.erase(current.previous);
      owner->retiring_space_pages_.push_back(std::move(*slot));
      owner->tabs_.erase(slot);
    }
    for (const auto& owner : request->owners) {
      if (!owner)
        continue;
      if (!request->change->moving.empty()) {
        const auto target = owner->swift_workspace_->Space(request->change->space,
                                                           owner->regular_window_.get());
        for (const auto& page : owner->tabs_) {
          auto* state = TabState::Get(page.get());
          if (state && state->id == request->change->moving &&
              std::ranges::any_of(target.tabs, [&](const auto& tab) { return tab.id == state->id; }))
            state->space_id = target.space_id;
        }
      }
      owner->space_profile_change_.reset();
    }
    for (const auto& current : request->pages) {
#if BUILDFLAG(IS_WIN)
      // A retained page can leave the Space without being destroyed. Hide
      // its Find bar only after every owner has applied the committed change.
      const bool leaves_space = current.source_space != request->change->space;
      if (!request->change->selection.empty() &&
          (!current.retained || leaves_space) && current.owner &&
          current.page && current.owner->find_ &&
          current.owner->find_->web_contents() == current.page.get() &&
          current.document &&
          current.document->AsRenderFrameHostIfValid() ==
              current.page->GetPrimaryMainFrame()) {
        current.owner->DismissFind(false);
      }
#endif
      if (current.page && !current.retained)
        CloseApprovedPage(current.page);
    }
#if BUILDFLAG(IS_WIN)
    request->selection_input.clear();
#endif
    auto finish = base::BindOnce(
        [](std::shared_ptr<SpaceProfileChange> change, std::string error) {
          for (const auto& owner : change->owners) {
            if (owner)
              owner->RestoreTabs(false);
          }
          if (change->change_done)
            std::move(change->change_done).Run(true, base::UTF8ToUTF16(error));
        }, request);
    if (request->change->operation == AVEN_SPACE_CHANGE_DELETE ||
        request->change->operation == AVEN_SPACE_CHANGE_CLOSE_SELECTION ||
        request->change->operation == AVEN_SPACE_CHANGE_MOVE_SELECTION)
      std::move(finish).Run({});
    else {
#if BUILDFLAG(IS_WIN)
      auto* root = primary_ ? primary_.get() : this;
      if (request->change->operation == AVEN_SPACE_CHANGE_REMOVE_PROTECTION &&
          root->download_index_ &&
          !root->encrypted_profiles_.contains(request->change->profile))
        root->download_index_->CommitOrdinaryProfile(request->change->profile);
      const auto state =
          root->encrypted_profiles_.find(request->change->profile);
      if (state != root->encrypted_profiles_.end() &&
          state->second.enrollment) {
        // Durable Core commit precedes retirement and every profile consumer.
        state->second.enrollment_committed = true;
        ++state->second.loading;
        WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
            FROM_HERE,
            base::BindOnce(
                [](std::shared_ptr<WindowsVault> vault) {
                  return vault->CommitEnrollment();
                },
                state->second.vault),
            base::BindOnce(
                [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> owner,
                   std::string profile, WorkspaceReady finish, bool cleaned) {
                  if (!root)
                    return;
                  auto& state = root->encrypted_profiles_.at(profile);
                  --state.loading;
                  state.enrollment_cleanup_pending = !cleaned;
                  if (!cleaned || !owner || owner->closing_) {
                    root->SealPrivateSpace(state.space);
                    std::move(finish).Run(
                        "Encryption is incomplete. Keep Aven open until "
                        "storage cleanup finishes.");
                    return;
                  }
                  owner->LoadWorkspaceProfiles({profile}, std::move(finish));
                },
                root->weak_.GetWeakPtr(), weak_.GetWeakPtr(),
                request->change->profile, std::move(finish)));
        return;
      }
#endif
      LoadWorkspaceProfiles({request->change->profile}, std::move(finish));
    }
    return;
  }
  auto* profile = LoadedProfile(request->target);
  if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord()) {
    CancelSpaceProfileChange(u"The selected profile is unavailable.");
    return;
  }
  for (auto& current : request->pages) {
    content::WebContents::CreateParams params(profile);
    params.initially_hidden = true;
    current.replacement = content::WebContents::Create(params);
    if (!alive)
      return;
    if (!current.replacement || !RecheckSpaceProfileChange()) {
      CancelSpaceProfileChange(
          u"The page changed before its profile could change.");
      return;
    }
  }
  for (const auto& current : request->pages) {
    if (current.owner && current.owner->find_ &&
        current.owner->find_->web_contents() == current.page.get())
      current.owner->DismissFind(false);
    if (!alive)
      return;
    if (!RecheckSpaceProfileChange()) {
      CancelSpaceProfileChange(
          u"The page changed before its profile could change.");
      return;
    }
  }
  std::string selected_profile;
  std::vector<SpaceProfileChange::Replacement> replacements;
  const auto save_error = swift_workspace_->ChangeSpaceProfile(
      1, regular_window_.get(), request->space, request->source, {}, {}, {},
      request->ticket, selected_profile, replacements, request->manager);
  if (!save_error.empty()) {
    CancelSpaceProfileChange(save_error);
    return;
  }
  // Persistence accepted. Only now retire old renderers and install new IDs.
  for (auto& current : request->pages) {
    auto* owner = current.owner.get();
    auto* page = current.page.get();
    const auto slot = std::ranges::find(
        owner->tabs_, page, &std::unique_ptr<content::WebContents>::get);
    CHECK(slot != owner->tabs_.end());
    auto* replacement = current.replacement.get();
    auto state = std::make_unique<TabState>(
        owner->weak_.GetWeakPtr(), replacement, owner->CanRankCommands(),
        current.next, request->space, true);
    const auto saved = owner->swift_workspace_->Space(
        request->space, owner->regular_window_.get());
    const auto tab =
        std::ranges::find(saved.tabs, current.next, &WorkspaceSpace::Tab::id);
    CHECK(tab != saved.tabs.end());
    state->unpresented_placeholder = true;
    state->saved_url = tab->url;
    state->saved_title = tab->title;
    state->pending_web_navigation = tab->pending_web_navigation;
    state->load_saved_url = !tab->pending_web_navigation;
    InitializeRegularPageFavicon(replacement);
    if (!tab->pending_web_navigation) {
      auto entry = content::NavigationEntry::Create();
      entry->SetURL(tab->url);
      entry->SetTitle(tab->title);
      std::vector<std::unique_ptr<content::NavigationEntry>> entries;
      entries.push_back(std::move(entry));
      replacement->GetController().Restore(0, content::RestoreType::kRestored,
                                           &entries);
    }
    replacement->SetUserData(&kNavigationCheckKey, std::move(state));
    replacement->SetDelegate(owner);
    if (owner->active_ == page)
      owner->active_ = replacement;
    if (owner->regular_window_) {
      owner->regular_window_->tab_ids.erase(current.previous);
      owner->regular_window_->tab_ids.insert(current.next);
    }
    owner->retiring_space_pages_.push_back(std::move(*slot));
    *slot = std::move(current.replacement);
  }
  for (const auto& owner : request->owners) {
    if (owner)
      owner->space_profile_change_.reset();
  }
  for (const auto& current : request->pages) {
    if (current.page)
      CloseApprovedPage(current.page);
  }
  for (const auto& owner : request->owners) {
    if (owner)
      owner->RestoreTabs(false);
  }
  if (request->done)
    std::move(request->done).Run({});
  else if (request->initiator && request->initiator->CanFocusAfterSpaceSwitch())
    request->initiator->FocusRegularTabWhenActive(request->initiator->active());
}

std::optional<SpaceEditorDraft> Desktop::GetActiveSpaceEdit() const {
  if ((IsRegularChild() && !SupportsMultipleRegularWindows()) ||
      !CanSwitchSpace() || switching_space_ || retiring_profile_page_ ||
      !swift_workspace_->SupportsSpaceEditing()) {
    return std::nullopt;
  }
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  if (space.space_id != active_space_id_ ||
      (IsRegularChild() && space.profile_id != space_profile_id_)) {
    return std::nullopt;
  }
  return swift_workspace_->SpaceStyle(active_space_id_);
}

std::u16string Desktop::SaveActiveSpaceEdit(const SpaceEditorDraft& draft) {
  if ((IsRegularChild() && !SupportsMultipleRegularWindows()) ||
      !CanSwitchSpace() || switching_space_ || retiring_profile_page_ ||
      draft.id.empty() || draft.id != active_space_id_ ||
      !swift_workspace_->SupportsSpaceEditing()) {
    return u"This Space is unavailable for editing.";
  }
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  if (space.space_id != draft.id ||
      (IsRegularChild() && space.profile_id != space_profile_id_)) {
    return u"This Space is unavailable for editing.";
  }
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

#if BUILDFLAG(IS_WIN)
std::vector<raw_ptr<content::WebContents>> Desktop::RetainedWorkspacePages() const {
  std::vector<raw_ptr<content::WebContents>> pages;
  pages.reserve(tabs_.size());
  for (const auto& page : tabs_)
    pages.push_back(page.get());
  return pages;
}

bool Desktop::SetProtectedPageSurfacesLocked(content::WebContents* page,
                                             bool locked) {
  if (!page || page->IsBeingDestroyed())
    return false;
  const auto retained = page->GetWeakPtr();
  if (!locked) {
    if (auto* permissions =
            permissions::PermissionRequestManager::FromWebContents(page))
      permissions->set_web_contents_supports_permission_requests(true);
    return retained != nullptr;
  }
  StopDeviceCapture(page);
  if (!retained)
    return false;
  if (auto* delegate = page->GetDelegate()) {
    if (auto* dialogs = delegate->GetJavaScriptDialogManager(page))
      dialogs->CancelDialogs(page, true);
  }
  if (!retained)
    return false;
  if (auto* passwords = ManagePasswordsUIController::FromWebContents(page))
    passwords->HideBubble(true);
  if (!retained)
    return false;
  auto* picture = PictureInPictureWindowManager::GetInstance();
  if (picture->GetWebContents() == page)
    picture->ExitPictureInPicture();
  if (!retained)
    return false;
  if (auto* tools = DevToolsWindow::GetInstanceForInspectedWebContents(page))
    static_cast<DevToolsUIBindings::Delegate*>(tools)->CloseWindow();
  if (!retained)
    return false;
  if (auto* permissions =
          permissions::PermissionRequestManager::FromWebContents(page)) {
    permissions->set_web_contents_supports_permission_requests(false);
    for (int type = 0;
         type <= static_cast<int>(permissions::RequestType::kMaxValue);
         ++type) {
      permissions->CancelAllRequestsWithType(
          static_cast<permissions::RequestType>(type));
      if (!retained)
        return false;
    }
  }
  return true;
}

bool Desktop::UpdateProtectedPageHold(content::WebContents* page,
                                      views::WebView* view) {
  auto* state = page ? TabState::Get(page) : nullptr;
  if (!state || state->protection_transition)
    return false;
  const auto source = state->GetWeakPtr();
  const auto retained = page->GetWeakPtr();
  const auto owner = weak_.GetWeakPtr();
  state->protection_transition = true;
  base::ScopedClosureRunner transition(base::BindOnce(
      [](base::WeakPtr<TabState> state) {
        if (state)
          state->protection_transition = false;
      },
      source));
  if (IsWorkspacePageAccessible(page)) {
    auto* hold = state->protection_hold.get();
    if (hold) {
      const bool released = hold->Release(base::BindRepeating(
          [](base::WeakPtr<Desktop> owner,
             base::WeakPtr<content::WebContents> page) {
            return owner && page &&
                   owner->IsWorkspacePageAccessible(page.get());
          },
          owner, retained));
      if (released && source && source->protection_hold.get() == hold) {
        source->protection_hold.reset();
        if (owner && retained &&
            owner->IsWorkspacePageAccessible(retained.get())) {
          if (auto* permissions =
                  permissions::PermissionRequestManager::FromWebContents(
                      retained.get()))
            permissions->set_web_contents_supports_permission_requests(true);
        }
      }
    }
    return owner && retained && source && !source->protection_hold &&
           owner->IsWorkspacePageAccessible(retained.get());
  }
  if (!state->protection_hold) {
    if (!SetProtectedPageSurfacesLocked(page, true) || !owner || !source)
      return false;
    auto hold = windows::ProtectedPageHold::Acquire(*page, view);
    if (source)
      source->protection_hold = std::move(hold);
  }
  return false;
}

bool Desktop::SetProtectedQuickViewParked(bool, const QuickViewSource&) {
  return false;
}
void Desktop::UpdateProtectedQuickView() {
  if (!swift_workspace_ || !quick_view_ || quick_view_->access_changing_)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto session = quick_view_->weak_.GetWeakPtr();
  session->access_changing_ = true;
  base::ScopedClosureRunner changing(base::BindOnce(
      [](base::WeakPtr<QuickViewSession> session) {
        if (session)
          session->access_changing_ = false;
      },
      session));
  auto source = session->source_;
  const bool allowed = IsWorkspaceProfileAccessible(source.profile_id) &&
                       IsWorkspaceSpaceAccessible(source.space_id) &&
                       MatchesQuickViewProfile(source, session->page());
  if (!allowed) {
    session->access_parked_ = true;
    SetProtectedQuickViewParked(true, source);
    return;
  }
  if (!session->access_parked_ || !source.page ||
      !InActiveSpace(source.page.get()) ||
      !IsWorkspacePageAccessible(source.page.get()))
    return;
  auto* frame = source.page->GetPrimaryMainFrame();
  if (!frame || !frame->IsRenderFrameLive())
    return;
  // Access is an exact Space/Profile enrollment. A retained source document
  // may finish loading during lock; refresh only its same-page document proof.
  source.document = frame->GetWeakDocumentPtr();
  if (SetProtectedQuickViewParked(false, source) && owner && session &&
      quick_view_.get() == session.get() &&
      IsWorkspaceProfileAccessible(source.profile_id) &&
      MatchesQuickViewProfile(source, session->page())) {
    session->source_ = source;
    session->access_parked_ = false;
    RefreshQuickViewPresentation();
  }
}

bool Desktop::RebindManagerWebsiteProfile(
    const std::string& space,
    const std::string& id,
    const std::string& target,
    base::RepeatingCallback<bool()> current) {
  if (!swift_workspace_ || !current || !current.Run() || !CanSwitchSpace() ||
      !IsWorkspaceSpaceAccessible(space) || target.empty() ||
      !IsWorkspaceProfileAccessible(target))
    return false;
  const auto snapshot = swift_workspace_->Space(space, regular_window_.get());
  const auto tab =
      std::ranges::find(snapshot.tabs, id, &WorkspaceSpace::Tab::id);
  if (tab == snapshot.tabs.end() || !IsPageURL(tab->url) ||
      !IsWorkspaceProfileAccessible(tab->profile_id) ||
      !swift_workspace_->ManagerWebsiteChoice(space, *tab, target,
                                              regular_window_.get()))
    return false;
  if (!swift_workspace_->RendererProfileMismatch(tab->url, tab->profile_id, id,
                                                 regular_window_.get()))
    return true;
  auto owners = RegularWindowOwners();
  if (!parts_)
    owners.push_back(weak_.GetWeakPtr());
  for (const auto& owner : owners) {
    if (!owner || owner->swift_workspace_.get() != swift_workspace_.get())
      continue;
    for (const auto& page : owner->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || state->id != id)
        continue;
      auto* frame = page->GetPrimaryMainFrame();
      if (!frame || !owner->IsWorkspacePageAccessible(page.get()) ||
          owner->profile_replacement_ || owner->retiring_profile_page_ ||
          !owner->tab_closes_.empty() || !owner->CanSwitchSpace() ||
          state->pending_web_navigation || state->close_committed ||
          state->child_close_lease || page->GetController().GetPendingEntry() ||
          state->space_id != space || page->GetLastCommittedURL() != tab->url)
        return false;
      auto route = std::make_unique<ProfileReplacement>(ProfileReplacement{
          page->GetWeakPtr(), frame->GetWeakDocumentPtr(), state->navigation_id,
          page->GetLastCommittedURL(), tab->url, tab->profile_id, target});
      route->renderer_source = *tab;
      route->renderer_space = space;
      route->manager = true;
      route->manager_current = std::move(current);
      owner->profile_replacement_ = std::move(route);
      owner->PrepareRendererProfileReplacement(state->navigation_id);
      return true;
    }
  }
  // No live page needs consent or immediate loading. Reuse the same durable
  // replacement; selecting the saved row later uses its normal profile loader.
  const auto result = swift_workspace_->ReplaceRendererTab(
      space, *tab, tab->url, regular_window_.get(), target);
  if (result.first.empty())
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  Update();
  return true;
}

bool Desktop::CanOpenManagerWindow() const {
  return false;
}
bool Desktop::ShowManagerTabInNewWindow(const SpacesManagerSnapshot& expected,
                                        const std::string& space,
                                        const std::string& tab) {
  const auto current = ReadSpacesManager();
  if (!current || current->revision != expected.revision ||
      current->rows_revision != expected.rows_revision || !parts_ ||
      !SupportsMultipleRegularWindows() || !CanOpenManagerWindow() ||
      !IsWorkspaceSpaceAccessible(space))
    return false;
  const auto column = std::ranges::find(current->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == current->columns.end() ||
      std::ranges::none_of(column->rows, [&](const auto& row) {
        return row.id == tab && !row.url.empty();
      }))
    return false;
  parts_->ShowRegularWindow(*this, tab);
  return true;
}
#endif

std::pair<std::optional<Desktop::SpaceChange>, std::u16string>
Desktop::PrepareSpaceChange(int32_t operation, const std::string& space,
    const std::u16string& name, int32_t method, const std::string& moving,
    const std::string& target, const std::string& folder,
    const std::string& before, int32_t placement) {
  if (!swift_workspace_ || !CanTraversePageFocus())
    return {std::nullopt, u"This Space is unavailable."};
  SpaceChange plan;
  plan.space = space;
  plan.operation = operation;
  plan.method = method;
  plan.moving = moving;
  plan.target = target;
  plan.folder = folder;
  plan.before = before;
  plan.placement = placement;
  return swift_workspace_->ChangeSpace(regular_window_.get(), 0,
                                       std::move(plan), name, false);
}
void Desktop::CancelSpaceChange(const SpaceChange& plan) {
  if (swift_workspace_)
    swift_workspace_->ChangeSpace(regular_window_.get(), 2, plan, {}, false);
}
bool Desktop::CommitSpaceChange(
    SpaceChange plan,
    bool authenticated,
    base::OnceCallback<void(bool, std::u16string)> done) {
  if (!swift_workspace_ || !CanTraversePageFocus()) {
    CancelSpaceChange(plan);
    return false;
  }
  auto request = std::make_shared<SpaceProfileChange>();
  request->initiator = weak_.GetWeakPtr();
  request->space = plan.space;
  request->target = plan.profile;
  request->ticket = plan.token;
  request->manager = true;
  request->authenticated = authenticated;
  request->change_done = std::move(done);
  for (const auto& row : plan.retiring)
    request->replacements.push_back(
        {row.previous, row.next, row.url, row.profile});
#if BUILDFLAG(IS_WIN)
  for (const auto& row : plan.selection) {
    if (std::ranges::none_of(plan.retiring, [&](const auto& other) {
          return other.previous == row.previous;
        })) {
      request->replacements.push_back(
          {row.previous, {}, row.url, row.profile, true});
    }
  }
#endif
  request->change = std::move(plan);
  return StartSpaceChangeRenderers(std::move(request));
}

bool Desktop::EnableSpaceProtection() {
  space_protection_ready_ =
      swift_workspace_ && swift_workspace_->EnableSpaceProtection();
#if BUILDFLAG(IS_LINUX)
  if (!primary_ && SupportsEncryptedSpaces() && !private_space_events_) {
    private_space_events_ =
        std::make_unique<LinuxVaultEvents>(base::BindRepeating(
            [](base::WeakPtr<Desktop> owner) {
              if (owner)
                owner->SealPrivateSpace({});
            },
            weak_.GetWeakPtr()));
  }
#endif
  return space_protection_ready_;
}
bool Desktop::ValidateSpaceName(const std::u16string& text) const {
  return swift_workspace_ && swift_workspace_->ValidSpaceName(text);
}
bool Desktop::ValidateSpaceSecret(const std::string& text) const {
#if BUILDFLAG(IS_WIN)
  return custos::windows::Client::ValidateSecret(text) == CUSTOS_OK;
#else
  return swift_workspace_ && swift_workspace_->ValidSpaceSecret(text);
#endif
}
std::optional<Desktop::SpaceAuthentication> Desktop::BeginSpaceAuthentication(
    const std::string& space,
    int32_t purpose) {
  return swift_workspace_ ? swift_workspace_->BeginSpaceAuthentication(
                                regular_window_.get(), space, purpose)
                          : std::nullopt;
}
std::optional<Desktop::SpaceAuthentication> Desktop::InspectSpaceProtection(
    const std::string& space) const {
  return swift_workspace_ ? swift_workspace_->InspectSpaceProtection(
                                regular_window_.get(), space)
                          : std::nullopt;
}
bool Desktop::FinishSpaceAuthentication(uint64_t token, bool authenticated) {
  if (!swift_workspace_ || !swift_workspace_->FinishSpaceAuthentication(
                               regular_window_.get(), token, authenticated))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}
void Desktop::LockProtectedSpaces(const std::string& space,
                                  uint64_t preserving) {
  if (swift_workspace_ && swift_workspace_->LockSpaces(space, preserving))
    NotifyOtherWindowOfWorkspaceChange();
}

#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
namespace {
const int kPrivateProfileLifetime = 0;
#if BUILDFLAG(IS_WIN)
std::vector<scoped_refptr<base::SequencedTaskRunner>>
PrivateProfileStorageRunners(
    const base::FilePath& path,
    scoped_refptr<base::SequencedTaskRunner> profile_io) {
  std::vector<scoped_refptr<base::SequencedTaskRunner>> runners = {
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::BEST_EFFORT},
          path.AppendASCII("heavy_ad_intervention_opt_out.db")),
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::BEST_EFFORT,
           base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
          path.AppendASCII("DataSharing").AppendASCII("DataSharingDB")),
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::BEST_EFFORT,
           base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
          path.AppendASCII("Collaboration").AppendASCII("MessageDB")),
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::BEST_EFFORT,
           base::ThreadPolicy::PREFER_BACKGROUND},
          path.AppendASCII("DIPS")),
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::BEST_EFFORT,
           base::TaskShutdownBehavior::BLOCK_SHUTDOWN},
          path.AppendASCII("BookmarkMergedSurfaceOrdering")),
      base::ThreadPool::CreateSequencedTaskRunnerForResource(
          {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
           base::TaskShutdownBehavior::CONTINUE_ON_SHUTDOWN},
          path.AppendASCII("BookmarkMergedSurfaceOrdering")
              .AddExtensionASCII("load"))};
  if (profile_io)
    runners.push_back(std::move(profile_io));
  return runners;
}
#endif

#if BUILDFLAG(IS_WIN)
class PrivateProfileLifetime : public base::SupportsUserData::Data,
                               public ProfileObserver {
#else
class PrivateProfileLifetime : public base::SupportsUserData::Data {
#endif
 public:
#if BUILDFLAG(IS_WIN)
  explicit PrivateProfileLifetime(Profile* profile)
      : destroyed_(std::make_shared<bool>(false)) {
    observation_.Observe(profile);
  }
  std::shared_ptr<bool> destroyed() const { return destroyed_; }

  void OnProfileWillBeDestroyed(Profile* profile) override {
    CHECK_EQ(observation_.GetSource(), profile);
    observation_.Reset();
    runners_ = PrivateProfileStorageRunners(profile->GetPath(),
                                            profile->GetIOTaskRunner());
    std::vector<leveldb_proto::ProtoDatabaseProvider*> providers;
    profile->ForEachLoadedStoragePartition(
        [&](content::StoragePartition* partition) {
          providers.push_back(partition->GetProtoDatabaseProvider());
        });
    auto* gcm_service =
        gcm::GCMProfileServiceFactory::GetForProfileIfExists(profile);
    auto completed = base::BarrierClosure(
        providers.size() + 1 + (gcm_service ? 1 : 0),
        base::BindOnce([](std::shared_ptr<bool> state) { *state = true; },
                       destroyed_));
    queues_closed_ = completed;
    for (auto* provider : providers) {
      // A refused observer leaves the combined close incomplete.
      provider->ObserveClose(base::BindOnce(
          [](base::RepeatingClosure completed) { completed.Run(); },
          completed));
    }
    if (gcm_service && gcm_service->driver()) {
      // Observe the existing service before keyed-service shutdown. Missing or
      // refused driver observation leaves the combined close incomplete.
      gcm_service->driver()->ObserveStorageClose(base::BindOnce(
          [](base::RepeatingClosure completed) { completed.Run(); },
          completed));
    }
  }

  ~PrivateProfileLifetime() override {
    observation_.Reset();
    if (!queues_closed_)
      return;
    // User-data removal can precede member destruction. Capture sequence tails
    // only once the synchronous profile destructor has returned.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostNonNestableTask(
        FROM_HERE,
        base::BindOnce(
            [](base::RepeatingClosure queues_closed,
               std::vector<scoped_refptr<base::SequencedTaskRunner>> runners) {
              const auto done = base::BarrierClosure(
                  runners.size(),
                  base::BindOnce(
                      [](base::RepeatingClosure queues_closed,
                         std::vector<
                             scoped_refptr<base::SequencedTaskRunner>>) {
                        queues_closed.Run();
                      },
                      std::move(queues_closed), runners));
              for (const auto& runner : runners)
                runner->PostTaskAndReply(FROM_HERE, base::BindOnce([]{}), done);
            },
            std::move(queues_closed_), std::move(runners_)));
  }
#else
  explicit PrivateProfileLifetime(std::shared_ptr<bool> destroyed)
      : destroyed_(std::move(destroyed)) {}
  ~PrivateProfileLifetime() override { *destroyed_ = true; }
#endif

 private:
  std::shared_ptr<bool> destroyed_;
#if BUILDFLAG(IS_WIN)
  base::ScopedObservation<Profile, ProfileObserver> observation_{this};
  base::RepeatingClosure queues_closed_;
  std::vector<scoped_refptr<base::SequencedTaskRunner>> runners_;
#endif
};

#if BUILDFLAG(IS_WIN)
std::shared_ptr<bool> PrivateProfileCloseState(Profile* profile) {
  auto* lifetime = static_cast<PrivateProfileLifetime*>(
      profile->GetUserData(&kPrivateProfileLifetime));
  if (!lifetime) {
    if (profile->ShutdownStarted())
      return {};
    auto observed = std::make_unique<PrivateProfileLifetime>(profile);
    lifetime = observed.get();
    profile->SetUserData(&kPrivateProfileLifetime, std::move(observed));
  }
  return lifetime->destroyed();
}

class PrivateProfileCreationObservation final : public ProfileManagerObserver {
 public:
  PrivateProfileCreationObservation(ProfileManager* manager,
                                    const base::FilePath& path,
                                    bool no_prior_object,
                                    PrivateProfileObserved observed)
      : path_(path),
        no_prior_object_(no_prior_object),
        observed_(std::move(observed)) {
    observation_.Observe(manager);
    if (auto* profile = manager->GetProfileByPath(path))
      OnProfileCreationStarted(profile);
  }

  void OnProfileCreationStarted(Profile* profile) override {
    if (profile->GetPath() != path_)
      return;
    saw_object_ = true;
    observation_.Reset();
    observed_.Run(PrivateProfileCloseState(profile));
  }

  void OnProfileManagerDestroying() override {
    manager_destroying_ = true;
    observation_.Reset();
  }

  void CreationCallReturned() { call_active_ = false; }
  bool RejectedWithoutObject() const {
    return call_active_ && no_prior_object_ && !saw_object_ &&
           !manager_destroying_;
  }

 private:
  const base::FilePath path_;
  const bool no_prior_object_;
  PrivateProfileObserved observed_;
  bool saw_object_ = false;
  bool call_active_ = true;
  bool manager_destroying_ = false;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> observation_{
      this};
};

std::shared_ptr<PrivateProfileCreationObservation>
ObservePrivateProfileCreation(ProfileManager* manager,
                              const base::FilePath& path,
                              bool no_prior_object,
                              PrivateProfileObserved observed) {
  return std::make_shared<PrivateProfileCreationObservation>(
      manager, path, no_prior_object, std::move(observed));
}

void PrivateProfileCreationCallReturned(
    const std::shared_ptr<PrivateProfileCreationObservation>& observation) {
  if (observation)
    observation->CreationCallReturned();
}

bool PrivateProfileRejectedWithoutObject(
    const std::shared_ptr<PrivateProfileCreationObservation>& observation) {
  return observation && observation->RejectedWithoutObject();
}
#endif
}  // namespace

bool Desktop::SupportsEncryptedSpaces() const {
  const auto* root = primary_ ? primary_.get() : this;
  return root->space_protection_ready_ && swift_workspace_ &&
         swift_workspace_->HasEncryptedStorage()
#if BUILDFLAG(IS_WIN)
         && base::FeatureList::IsEnabled(
                features::kDestroyProfileOnBrowserClose) &&
         !base::CommandLine::ForCurrentProcess()->HasSwitch("disk-cache-dir")
#endif
      ;
}

#if BUILDFLAG(IS_WIN)
void Desktop::SetSDKPrivateStorageReady(bool ready, bool bundled_crypto) {
  auto* root = primary_ ? primary_.get() : this;
  root->sdk_private_storage_ready_ = ready && bundled_crypto;
  root->sdk_private_crypto_bundled_ = bundled_crypto;
}
bool Desktop::SupportsBundledSDKPrivateSpaces() const {
  const auto* root = primary_ ? primary_.get() : this;
  return root->space_protection_ready_ && root->sdk_private_crypto_bundled_ &&
         swift_workspace_ && swift_workspace_->HasEncryptedStorage();
}
bool Desktop::SupportsSDKPrivateSpaces() const {
  const auto* root = primary_ ? primary_.get() : this;
  return SupportsEncryptedSpaces() && root->sdk_private_storage_ready_ &&
         SupportsBundledSDKPrivateSpaces() &&
         swift_workspace_->EnableWindowsCustosStorageV2();
}
#endif

bool Desktop::PrivateSpaceBusy() const {
  const auto* root = primary_ ? primary_.get() : this;
  return root->opening_encrypted_profile_ ||
         std::ranges::any_of(root->encrypted_profiles_, [](const auto& entry) {
           return entry.second.sealing;
         });
}

void Desktop::CancelPrivateSpaceOpen() {
  auto* root = primary_ ? primary_.get() : this;
  ++root->encrypted_generation_;
  CancelSpaceProfileChange({});
}

std::u16string Desktop::PrivateSpaceStatus(const std::string& space) const {
  const auto* root = primary_ ? primary_.get() : this;
  for (const auto& [profile, state] : root->encrypted_profiles_) {
#if BUILDFLAG(IS_WIN)
    if (state.space == space && state.removing && state.sealing)
      return u"Removing protection… Finishing this Space’s files.";
    if (state.space == space && state.enrollment_cleanup_pending &&
        !state.sealing)
      return u"Preparing encrypted storage…";
#endif
    if (state.space == space && state.sealing)
#if BUILDFLAG(IS_WIN)
      return u"Sealing… Waiting for this Space’s files to close.";
#else
      return u"Locking… Waiting for this Space’s files to close.";
#endif
  }
  return {};
}

void Desktop::PrivateSpaceAccessChanged() {
  Update();
}

#if BUILDFLAG(IS_LINUX)
void Desktop::OpenPrivateSpace(std::string space,
                               std::u16string name,
                               std::string password,
                               bool protect,
                               base::FilePath recovery,
                               bool reset,
                               base::OnceCallback<void(std::u16string)> done) {
  auto* root = primary_ ? primary_.get() : this;
  if (!SupportsEncryptedSpaces() || PrivateSpaceBusy() ||
      !ValidateSpaceSecret(password) ||
      password.find_first_of("\r\n\0", 0, 3) != password.npos) {
    explicit_bzero(password.data(), password.size());
    std::move(done).Run(u"This private Space cannot be opened right now.");
    return;
  }
  std::optional<SpaceChange> plan;
  std::optional<SpaceAuthentication> request;
  if (space.empty() || protect) {
    auto prepared =
        PrepareSpaceChange(space.empty() ? AVEN_SPACE_CHANGE_CREATE_PRIVATE
                                         : AVEN_SPACE_CHANGE_PROTECT,
                           space, name, 2);
    if (!prepared.first) {
      explicit_bzero(password.data(), password.size());
      std::move(done).Run(std::move(prepared.second));
      return;
    }
    plan = std::move(prepared.first);
    request = *plan;
  } else {
    request = BeginSpaceAuthentication(space, 0);
  }
  if (!request) {
    explicit_bzero(password.data(), password.size());
    std::move(done).Run(u"Select this private Space and try again.");
    return;
  }
  root->opening_encrypted_profile_ = true;
  const auto generation = ++root->encrypted_generation_;
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_BLOCKING},
      base::BindOnce(&LinuxVault::Open,
                     g_browser_process->profile_manager()->user_data_dir(),
                     request->space, request->profile, request->credential,
                     plan.has_value(), std::move(password), std::move(recovery), reset),
      base::BindOnce(&Desktop::FinishPrivateSpaceOpen, root->weak_.GetWeakPtr(),
                     weak_.GetWeakPtr(), *request, std::move(plan), generation,
                     std::move(done)));
}

void Desktop::FinishPrivateSpaceOpen(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    uint64_t generation,
    base::OnceCallback<void(std::u16string)> done,
    std::unique_ptr<LinuxVault> vault) {
  opening_encrypted_profile_ = false;
  if (!initiator || closing_ || generation != encrypted_generation_ || !vault || vault->descriptor() < 0 ||
      !swift_workspace_->AdmitEncryptedMount(request.token,
                                             vault->descriptor())) {
    if (initiator) {
      if (plan)
        initiator->CancelSpaceChange(*plan);
      else
        initiator->FinishSpaceAuthentication(request.token, false);
    }
    std::move(done).Run(
        !initiator || closing_ || generation != encrypted_generation_
            ? u"Opening the private Space was canceled. Try again."
        : vault && vault->descriptor() < 0 ? vault->error()
        : !vault ? u"Could not open the private Space."
                 : u"The encrypted Space could not be restored. Try again.");
    return;
  }
  vault->ReleaseDirectory();
  encrypted_profiles_.emplace(
      request.profile,
      EncryptedProfile{request.space, std::move(vault), {}, false});
  if (plan) {
    auto completed = base::BindOnce(
        [](base::WeakPtr<Desktop> root, std::string space,
           base::OnceCallback<void(std::u16string)> done, bool saved,
           std::u16string error) {
          if (root && !saved)
            root->SealPrivateSpace(space);
          std::move(done).Run(saved ? std::u16string() : std::move(error));
        },
        weak_.GetWeakPtr(), request.space, std::move(done));
    auto callbacks = base::SplitOnceCallback(std::move(completed));
    if (!initiator->CommitSpaceChange(std::move(*plan), true,
                                      std::move(callbacks.first)))
      std::move(callbacks.second)
          .Run(false, u"The Space changed before it could be saved.");
    return;
  }
  if (!initiator->FinishSpaceAuthentication(request.token, true)) {
    SealPrivateSpace(request.space);
    std::move(done).Run(
        u"The Space changed while it was unlocking. Try again.");
    return;
  }
  initiator->LoadWorkspaceProfiles(
      {request.profile},
      base::BindOnce(
          [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
             std::string space, base::OnceCallback<void(std::u16string)> done,
             std::string error) {
            if (!error.empty() || !initiator) {
              if (root)
                root->SealPrivateSpace(space);
              std::move(done).Run(u"The private profile could not be opened.");
              return;
            }
            initiator->RestoreTabs(false);
            initiator->NotifyOtherWindowOfWorkspaceChange();
            std::move(done).Run({});
          },
          weak_.GetWeakPtr(), initiator, request.space, std::move(done)));
}
#endif

#if BUILDFLAG(IS_WIN)
void Desktop::ShowStartupPrivateStorageNotice() {
  auto notice = std::exchange(startup_private_storage_notice_, {});
  if (!notice.empty())
    ShowRegularWindowWarning(u"Protected-data cleanup is unfinished",
                             std::move(notice));
}

void Desktop::FinishWindowsWorkspaceOpen(
    base::OnceCallback<void(std::string)> ready) {
  if (closing_) {
    CheckWindowClose();
    return;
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

void Desktop::RecoverWindowsOrdinaryStorage(
    base::OnceCallback<void(std::string)> ready) {
  const auto snapshot = ReadSpacesManager();
  if (!snapshot || primary_ || regular_window_ || !tabs_.empty() ||
      !workspace_profiles_.empty() || opening_encrypted_profile_ ||
      HasPendingSpaceProfileChange()) {
    std::move(ready).Run(
        "The ordinary profile cleanup authority is unavailable.");
    return;
  }
  struct Candidate {
    std::string space, profile;
  };
  struct Result {
    Candidate candidate;
    std::shared_ptr<WindowsVault> vault;
    bool cleaned = false;
    std::u16string error;
  };
  const auto profiles = swift_workspace_->ProfileIDs();
  std::map<std::string, size_t> owners;
  std::set<std::string> protected_profiles, seen;
  for (const auto& column : snapshot->columns) {
    ++owners[column.profile];
    if ((column.flags & 8) || column.protection)
      protected_profiles.insert(column.profile);
  }
  std::vector<Candidate> candidates;
  for (const auto& column : snapshot->columns) {
    if (!profiles.contains(column.profile) ||
        protected_profiles.contains(column.profile) ||
        !seen.insert(column.profile).second)
      continue;
    const bool exclusive = owners.at(column.profile) == 1;
    candidates.push_back(
        {exclusive ? column.id : std::string(), column.profile});
  }
  auto lease = std::make_shared<SpaceProfileChange>();
  lease->initiator = weak_.GetWeakPtr();
  lease->owners.push_back(weak_.GetWeakPtr());
  lease->startup_recovery = true;
  space_profile_change_ = lease;
  opening_encrypted_profile_ = true;
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](base::FilePath root, uint64_t revision,
             std::vector<Candidate> candidates) {
            std::vector<Result> results;
            for (auto& candidate : candidates) {
              const auto directory =
                  WorkspaceProfilePath(root, candidate.profile);
              if (directory.empty()) {
                results.push_back({std::move(candidate),
                                   {},
                                   false,
                                   u"An invalid ordinary profile identity "
                                   u"prevented old protected-data cleanup."});
                continue;
              }
              if (candidate.space.empty()) {
                const auto path = directory.AppendASCII(".aven-private")
                                      .AppendASCII("Removal.json");
                const auto receipt =
                    windows::InspectDownloadPath(path.value(), false);
                if (receipt.state != windows::DownloadFileState::kMissing)
                  results.push_back(
                      {std::move(candidate),
                       {},
                       false,
                       u"Old protected-data cleanup was refused because an "
                       u"ordinary profile is shared. Its files and credentials "
                       u"were preserved."});
                continue;
              }
              auto recovered = WindowsVault::RecoverOrdinary(
                  root, candidate.space, candidate.profile, revision);
              if (!recovered)
                continue;
              auto vault = std::shared_ptr<WindowsVault>(
                  recovered.release(),
                  base::OnTaskRunnerDeleter(WindowsPrivateSpaceWorker()));
              bool cleaned = false;
              if (vault->cleanup_only() && !vault->pending_cleanup())
                cleaned = vault->CompleteRemovalCleanup();
              auto error = vault->error();
              if (!cleaned && error.empty())
                error =
                    u"Old protected-storage cleanup is "
                    u"incomplete. Its exact recovery record was retained; "
                    u"ordinary browsing remains available.";
              results.push_back({std::move(candidate), std::move(vault),
                                 cleaned, std::move(error)});
            }
            return results;
          },
          g_browser_process->profile_manager()->user_data_dir(),
          snapshot->revision, std::move(candidates)),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner,
             std::shared_ptr<SpaceProfileChange> lease,
             base::OnceCallback<void(std::string)> ready,
             std::vector<Result> results) {
            if (!owner)
              return;
            CHECK(owner->space_profile_change_ == lease &&
                  lease->startup_recovery);
            const auto current = owner->ReadSpacesManager();
            const auto profiles = owner->swift_workspace_->ProfileIDs();
            bool relationships_current = current.has_value();
            for (const auto& result : results) {
              if (!result.candidate.space.empty()) {
                relationships_current &=
                    current && profiles.contains(result.candidate.profile) &&
                    std::ranges::count(
                        current->columns, result.candidate.profile,
                        &SpacesManagerSnapshot::Column::profile) == 1 &&
                    std::ranges::any_of(
                        current->columns, [&](const auto& column) {
                          return column.id == result.candidate.space &&
                                 column.profile == result.candidate.profile &&
                                 !(column.flags & 8) && !column.protection;
                        });
              }
              if (!result.cleaned &&
                  owner->startup_private_storage_notice_.empty())
                owner->startup_private_storage_notice_ = result.error;
              if (!result.cleaned && result.vault &&
                  (result.vault->cleanup_only() || result.vault->ordinary_usable())) {
                EncryptedProfile passive;
                passive.space = result.candidate.space;
                passive.vault = result.vault;
                passive.removal_committed = true;
                passive.removal_cleanup_pending = true;
                owner->inert_private_cleanup_.try_emplace(
                    result.candidate.profile, std::move(passive));
              }
            }
            owner->space_profile_change_.reset();
            owner->opening_encrypted_profile_ = false;
            if (owner->closing_) {
              owner->CheckWindowClose();
              return;
            }
            if (!relationships_current) {
              std::move(ready).Run(
                  "The ordinary profile relationship changed during cleanup.");
              return;
            }
            owner->FinishWindowsWorkspaceOpen(std::move(ready));
          },
          weak_.GetWeakPtr(), std::move(lease), std::move(ready)));
}

int Desktop::PrivateSpaceStorageState(uint64_t token) const {
  return swift_workspace_ ? swift_workspace_->EncryptedStorageState(token) : -1;
}

void Desktop::ClosePrivateSpaceConsumers(const std::set<std::string>&) {}

void Desktop::WithdrawPrivateSpaceConsumers(
    const std::string&,
    const std::shared_ptr<WindowsVault>&) {}

bool Desktop::IsEncryptedPrivateProfile(const std::string& profile) const {
  const auto* root = primary_ ? primary_.get() : this;
  return root->encrypted_profiles_.contains(profile);
}

std::shared_ptr<WindowsVault> Desktop::PrivateSpaceVault(
    const std::string& profile) const {
  const auto* root = primary_ ? primary_.get() : this;
  const auto state = root->encrypted_profiles_.find(profile);
  return state != root->encrypted_profiles_.end() && !state->second.sealing &&
                 IsWorkspaceProfileAccessible(profile)
             ? state->second.vault
             : nullptr;
}

base::OnceClosure Desktop::BeginPrivateSpaceFileOperation(
    const std::string& profile) {
  auto* root = primary_ ? primary_.get() : this;
  if (!PrivateSpaceVault(profile))
    return {};
  ++root->encrypted_profiles_.at(profile).loading;
  return base::BindPostTaskToCurrentDefault(base::BindOnce(
      [](base::WeakPtr<Desktop> root, std::string profile) {
        if (!root)
          return;
        const auto state = root->encrypted_profiles_.find(profile);
        if (state == root->encrypted_profiles_.end())
          return;
        --state->second.loading;
        if (state->second.sealing)
          root->DrainPrivateProfile(profile);
      },
      root->weak_.GetWeakPtr(), profile));
}

bool Desktop::DrainWindowsPrivateSpace(const SpaceAuthentication& request,
                                       base::OnceClosure done) {
  auto* root = primary_ ? primary_.get() : this;
  auto [entry, inserted] =
      root->encrypted_profiles_.try_emplace(request.profile);
  if (!inserted && entry->second.sealing)
    return false;
  entry->second.space = request.space;
  if (!swift_workspace_->LockSpaces(request.space, request.token)) {
    if (inserted)
      root->encrypted_profiles_.erase(entry);
    return false;
  }
  entry->second.sealing = true;
  entry->second.drained = std::move(done);
  root->ClosePrivateProfiles({request.profile});
  root->FlushWindowsPrivateProfile(request.profile);
  return true;
}

void Desktop::MarkPrivateRecovery(const std::string& profile) {
  const auto state = encrypted_profiles_.find(profile);
  if (state == encrypted_profiles_.end() ||
      !pending_private_recovery_.try_emplace(profile, state->second.space)
           .second)
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Desktop> owner, std::string profile) {
                       if (owner && !owner->closing_ &&
                           owner->pending_private_recovery_.contains(profile))
                         owner->ShowRegularWindowWarning(
                             u"Private changes need recovery",
                             u"Some private changes are kept in memory. Unlock "
                             u"this Space again before closing Aven.");
                     },
                     weak_.GetWeakPtr(), profile));
}

bool Desktop::WatchWindowsPrivateProvider(const std::string& profile) {
  const auto found = encrypted_profiles_.find(profile);
  if (found == encrypted_profiles_.end() || !found->second.vault)
    return false;
  auto& state = found->second;
  if (state.exit_watch || state.provider_exited)
    return true;
  auto watch = std::make_unique<WindowsVaultExitWatch>(
      base::BindRepeating(&Desktop::WindowsPrivateProviderExited,
                          weak_.GetWeakPtr(), profile, state.vault));
  if (!watch->Start(state.vault->process_handle()))
    return false;
  state.exit_watch = std::move(watch);
  return true;
}

void Desktop::WindowsPrivateProviderExited(
    std::string profile,
    std::shared_ptr<WindowsVault> expected) {
  const auto state = encrypted_profiles_.find(profile);
  if (state == encrypted_profiles_.end() || state->second.vault != expected)
    return;
  state->second.provider_exited = true;
  state->second.exit_watch.reset();
  const auto space = state->second.space;
  SealPrivateSpace(space);
  // A normal lock may already be waiting on a now-disconnected cookie service.
  FlushWindowsPrivateProfile(profile);
}

void Desktop::ConfirmWindowsPrivateWithdrawal(std::string profile) {
  const auto state = encrypted_profiles_.find(profile);
  if (state == encrypted_profiles_.end() || !state->second.provider_exited ||
      state->second.withdrawal_confirmed ||
      state->second.withdrawal_probe_running)
    return;
  state->second.withdrawal_probe_running = true;
  ++state->second.loading;
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](std::shared_ptr<WindowsVault> vault) {
            return vault->ConfirmWithdrawn();
          },
          state->second.vault),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string profile,
             std::shared_ptr<WindowsVault> expected, bool withdrawn) {
            if (!owner)
              return;
            const auto found = owner->encrypted_profiles_.find(profile);
            if (found == owner->encrypted_profiles_.end() ||
                found->second.vault != expected)
              return;
            auto& state = found->second;
            state.withdrawal_probe_running = false;
            --state.loading;
            const auto retry = [&] {
              base::SingleThreadTaskRunner::GetCurrentDefault()
                  ->PostDelayedTask(
                      FROM_HERE,
                      base::BindOnce(&Desktop::ConfirmWindowsPrivateWithdrawal,
                                     owner, profile),
                      base::Seconds(1));
            };
            if (!withdrawn ||
                !owner->swift_workspace_->LockSpaces(state.space, 0)) {
              retry();
              return;
            }
            const auto retired =
                owner->swift_workspace_->RetireWindowsEncryptedMount(profile);
            if (retired != AVEN_WORKSPACE_OK &&
                retired != AVEN_WORKSPACE_BUSY) {
              retry();
              return;
            }
            if (retired == AVEN_WORKSPACE_BUSY)
              owner->MarkPrivateRecovery(profile);
            state.core_admitted = false;
            state.withdrawal_confirmed = true;
            // Disconnected callbacks may never arrive. Cancel only after both
            // exact withdrawal proofs; this is not a flush/durability
            // acknowledgment.
            if (state.flush_waiting) {
              state.flush_waiting = false;
              ++state.flush_generation;
              --state.loading;
            }
            auto consumers = owner->RegularWindowOwners();
            if (consumers.empty())
              consumers.push_back(owner);
            for (const auto& consumer : consumers) {
              if (consumer)
                consumer->WithdrawPrivateSpaceConsumers(profile, expected);
              if (!owner)
                return;
            }
            owner->DrainPrivateProfile(profile);
          },
          weak_.GetWeakPtr(), profile, state->second.vault));
}

void Desktop::FlushWindowsPrivateProfile(const std::string& id) {
  const auto entry = encrypted_profiles_.find(id);
  if (entry == encrypted_profiles_.end() || !entry->second.sealing)
    return;
  auto* profile = LoadedProfile(id);
  if (profile) {
    content::DownloadManager::DownloadVector downloads;
    profile->GetDownloadManager()->GetAllDownloads(&downloads);
    for (const auto& download : downloads) {
      if (download->GetState() == download::DownloadItem::IN_PROGRESS)
        download->Cancel(false);
    }
  }
  if (entry->second.provider_exited) {
    ConfirmWindowsPrivateWithdrawal(id);
    if (entry->second.withdrawal_confirmed)
      DrainPrivateProfile(id);
    return;
  }
  if (entry->second.flush_waiting)
    return;
  if (profile) {
    ++entry->second.loading;
    entry->second.flush_waiting = true;
    const auto generation = ++entry->second.flush_generation;
    const auto flushed = base::BarrierClosure(
        profile->GetLoadedStoragePartitionCount() + 1,
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner, std::string id,
               uint64_t generation, std::shared_ptr<WindowsVault> expected) {
              if (!owner)
                return;
              const auto found = owner->encrypted_profiles_.find(id);
              if (found == owner->encrypted_profiles_.end() ||
                  found->second.vault != expected ||
                  !found->second.flush_waiting ||
                  found->second.flush_generation != generation)
                return;
              found->second.flush_waiting = false;
              --found->second.loading;
              owner->DrainPrivateProfile(id);
            },
            weak_.GetWeakPtr(), id, generation, entry->second.vault));
    profile->ForEachLoadedStoragePartition(
        [&](content::StoragePartition* partition) {
          partition->Flush();
          partition->GetCookieManagerForBrowserProcess()->FlushCookieStore(
              flushed);
        });
    profile->GetPrefs()->CommitPendingWrite(flushed);
  } else {
    DrainPrivateProfile(id);
  }
}

void Desktop::ReadWindowsPrivateSpaceAuthentication(
    SpaceAuthentication request,
    base::OnceCallback<void(WindowsVaultAuthenticationOptions)> done) {
  auto* root = primary_ ? primary_.get() : this;
  const auto existing = root->encrypted_profiles_.find(request.profile);
  if (existing != root->encrypted_profiles_.end() &&
      (existing->second.space != request.space || !existing->second.vault ||
       existing->second.vault->credential_id() !=
           base::ToUpperASCII(request.credential))) {
    std::move(done).Run({CUSTOS_IDENTITY_ERROR});
    return;
  }
  if (existing != root->encrypted_profiles_.end() && existing->second.vault) {
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault) {
              return vault->AuthenticationOptions();
            },
            existing->second.vault),
        std::move(done));
    return;
  }
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(&WindowsVault::ReadAuthenticationOptions,
                     g_browser_process->profile_manager()->user_data_dir(),
                     request.space, request.profile, request.credential),
      std::move(done));
}

void Desktop::OpenWindowsPrivateSpace(
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    std::unique_ptr<windows::SpaceSecret> password,
    WindowsVaultAuthentication authentication,
    base::FilePath recovery_destination,
    bool removing,
    base::OnceCallback<void(std::u16string, bool)> done) {
  auto* root = primary_ ? primary_.get() : this;
  const auto cancel = [&] {
    if (plan)
      CancelSpaceChange(*plan);
    else
      FinishSpaceAuthentication(request.token, false);
  };
  if (!SupportsSDKPrivateSpaces() || PrivateSpaceBusy() || !password ||
      (plan && authentication.mode != 2 &&
       !ValidateSpaceSecret(password->utf8)) ||
      (plan && authentication.mode == 2 && !password->utf8.empty())) {
    cancel();
    std::move(done).Run(u"Private storage is unavailable. Try again.", false);
    return;
  }
  root->opening_encrypted_profile_ = true;
  const auto generation = ++root->encrypted_generation_;
  const auto existing = root->encrypted_profiles_.find(request.profile);
  if (existing != root->encrypted_profiles_.end() &&
      (existing->second.space != request.space || !existing->second.vault ||
       existing->second.vault->credential_id() !=
           base::ToUpperASCII(request.credential))) {
    root->opening_encrypted_profile_ = false;
    cancel();
    std::move(done).Run(WindowsVault::FailureMessage(CUSTOS_IDENTITY_ERROR,
                                                     authentication.credential),
                        false);
    return;
  }
  if (removing && existing != root->encrypted_profiles_.end() &&
      existing->second.vault && existing->second.vault->ready() &&
      !existing->second.sealing) {
    // Fresh SDK proof does not revoke a live Space on a typo or cancellation.
    const auto vault = existing->second.vault;
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault,
               std::unique_ptr<windows::SpaceSecret> secret,
               WindowsVaultAuthentication authentication) {
              uint32_t result = CUSTOS_STATE_ERROR;
              vault->Authenticate(std::move(secret), authentication, &result);
              return result;
            },
            vault, std::move(password), authentication),
        base::BindOnce(
            [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
               SpaceAuthentication request, std::optional<SpaceChange> plan,
               uint64_t generation, std::shared_ptr<WindowsVault> vault,
               uint32_t credential,
               base::OnceCallback<void(std::u16string, bool)> done,
               uint32_t result) {
              if (!root)
                return;
              const bool current = initiator && !root->closing_ &&
                                   generation == root->encrypted_generation_;
              if (!current || result != CUSTOS_OK) {
                root->opening_encrypted_profile_ = false;
                if (initiator)
                  initiator->FinishSpaceAuthentication(request.token, false);
                std::move(done).Run(
                    !current ? u"Removing protection was cancelled."
                    : vault->error().empty()
                        ? WindowsVault::FailureMessage(result, credential)
                        : vault->error(),
                    current && credential == 1 &&
                        result == CUSTOS_AUTHENTICATION);
                return;
              }
              auto complete = base::BindOnce(
                  [](base::OnceCallback<void(std::u16string, bool)> done,
                     std::u16string error) {
                    std::move(done).Run(std::move(error), false);
                  },
                  std::move(done));
              root->FinishWindowsPrivateSpaceOpen(
                  initiator, request, std::move(plan), generation, true,
                  std::move(complete), std::move(vault));
            },
            root->weak_.GetWeakPtr(), weak_.GetWeakPtr(), request,
            std::move(plan), generation, vault, authentication.credential,
            std::move(done)));
    return;
  }
  std::vector<std::wstring> forbidden{
      g_browser_process->profile_manager()->user_data_dir().value()};
  base::FilePath executable;
  if (base::PathService::Get(base::DIR_EXE, &executable))
    forbidden.push_back(executable.value());
  const auto cache = base::CommandLine::ForCurrentProcess()->GetSwitchValuePath(
      "disk-cache-dir");
  if (!cache.empty() && base::DirectoryExists(cache))
    forbidden.push_back(cache.value());
  struct Outcome {
    std::shared_ptr<WindowsVault> vault;
    uint32_t result = CUSTOS_STATE_ERROR;
  };
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](base::FilePath directory, SpaceAuthentication request, bool create,
             std::unique_ptr<windows::SpaceSecret> secret,
             WindowsVaultAuthentication authentication, base::FilePath recovery,
             std::vector<std::wstring> forbidden) {
            Outcome result;
            auto vault = WindowsVault::Open(
                directory, request.space, request.profile, request.credential,
                create, std::move(secret), authentication, std::move(recovery),
                std::move(forbidden), &result.result);
            result.vault = std::shared_ptr<WindowsVault>(
                vault.release(),
                base::OnTaskRunnerDeleter(WindowsPrivateSpaceWorker()));
            return result;
          },
          g_browser_process->profile_manager()->user_data_dir(), request,
          plan.has_value(), std::move(password), authentication,
          std::move(recovery_destination), std::move(forbidden)),
      base::BindOnce(
          [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
             SpaceAuthentication request, std::optional<SpaceChange> plan,
             uint64_t generation, bool removing, uint32_t credential,
             base::OnceCallback<void(std::u16string, bool)> done,
             Outcome outcome) {
            if (!root)
              return;
            if (!outcome.vault ||
                (!outcome.vault->ready() && !outcome.vault->pending_cleanup() &&
                 !outcome.vault->HasActiveMounts())) {
              root->opening_encrypted_profile_ = false;
              if (initiator) {
                if (plan)
                  initiator->CancelSpaceChange(*plan);
                else
                  initiator->FinishSpaceAuthentication(request.token, false);
              }
              std::move(done).Run(
                  outcome.vault && !outcome.vault->error().empty()
                      ? outcome.vault->error()
                      : WindowsVault::FailureMessage(outcome.result,
                                                     credential),
                  credential == 1 && outcome.result == CUSTOS_AUTHENTICATION);
              return;
            }
            auto complete = base::BindOnce(
                [](base::OnceCallback<void(std::u16string, bool)> done,
                   bool rejected, std::u16string error) {
                  std::move(done).Run(std::move(error), rejected);
                },
                std::move(done),
                credential == 1 && outcome.result == CUSTOS_AUTHENTICATION);
            root->FinishWindowsPrivateSpaceOpen(
                initiator, request, std::move(plan), generation, removing,
                std::move(complete), std::move(outcome.vault));
          },
          root->weak_.GetWeakPtr(), weak_.GetWeakPtr(), request,
          std::move(plan), generation, removing, authentication.credential,
          std::move(done)));
}

void Desktop::FinishWindowsPrivateSpaceOpen(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    uint64_t generation,
    bool removing,
    base::OnceCallback<void(std::u16string)> done,
    std::shared_ptr<WindowsVault> vault) {
  const bool current =
      initiator && !closing_ && generation == encrypted_generation_;
  auto complete = base::BindOnce(
      [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
         SpaceAuthentication request, std::optional<SpaceChange> plan,
         base::OnceCallback<void(std::u16string)> done, std::u16string error) {
        if (root)
          root->opening_encrypted_profile_ = false;
        if (!error.empty()) {
          if (initiator) {
            if (plan)
              initiator->CancelSpaceChange(*plan);
            else
              initiator->FinishSpaceAuthentication(request.token, false);
          }
          if (root) {
            root->SealPrivateSpace(request.space);
            root->DrainPrivateProfile(request.profile);
          }
        }
        std::move(done).Run(std::move(error));
      },
      weak_.GetWeakPtr(), initiator, request, plan, std::move(done));
  if (!vault) {
    std::move(complete).Run(u"Private storage could not be opened.");
    return;
  }
  const auto active = encrypted_profiles_.find(request.profile);
  if (removing && active != encrypted_profiles_.end() &&
      active->second.vault == vault) {
    // AUTHENTICATE leaves the live mount, Core admission and index unchanged.
    // Reuse their existing ownership instead of reopening an active repository.
    if (!current || !active->second.core_admitted ||
        active->second.index_closed || active->second.sealing ||
        !vault->ready()) {
      std::move(complete).Run(u"The Space changed before removal could start.");
      return;
    }
    ++active->second.loading;
    ContinueWindowsPrivateSpace(initiator, request, std::move(plan), generation,
                                true, std::move(complete));
    return;
  }
  auto& state = encrypted_profiles_[request.profile];
  state.space = request.space;
  state.vault = std::move(vault);
  state.sealing = false;
  state.enrollment = plan.has_value();
  state.removing = removing;
  if (!current || !state.vault->ready() || state.vault->pending_cleanup()) {
    std::move(complete).Run(
        !current ? u"Opening the private Space was cancelled."
        : state.vault->error().empty()
            ? u"Private storage needs recovery. Its files were preserved."
            : state.vault->error());
    return;
  }
  if (!WatchWindowsPrivateProvider(request.profile) || !download_index_) {
    std::move(complete).Run(u"The private Library could not be prepared.");
    return;
  }
  state.index_closed = false;
  ++state.loading;
  download_index_->PreparePrivate(
      request.profile, state.vault, false,
      base::BindOnce(&Desktop::PrivateWindowsIndexPrepared, weak_.GetWeakPtr(),
                     initiator, request, std::move(plan), generation, removing,
                     std::move(complete)));
}

void Desktop::PrivateWindowsIndexPrepared(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    uint64_t generation,
    bool removing,
    base::OnceCallback<void(std::u16string)> complete,
    bool prepared) {
  --encrypted_profiles_.at(request.profile).loading;
  if (!prepared || !initiator || closing_ ||
      generation != encrypted_generation_) {
    std::move(complete).Run(prepared
                                ? u"Opening the private Space was cancelled."
                                : u"The private Library could not be opened.");
    return;
  }
  AdmitWindowsPrivateSpace(initiator, request, std::move(plan), generation,
                           removing, std::move(complete));
}

void Desktop::AdmitWindowsPrivateSpace(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    uint64_t generation,
    bool removing,
    base::OnceCallback<void(std::u16string)> complete) {
  auto& state = encrypted_profiles_.at(request.profile);
  const bool admitted = removing && state.core_admitted
                            ? true
                            : swift_workspace_->AdmitEncryptedWindowsMount(
                                  request.token, state.vault->descriptor());
  if (!admitted) {
    std::move(complete).Run(
        u"The private Space could not be restored. Try again.");
    return;
  }
  state.core_admitted = true;
  state.enrollment_cleanup_pending = plan.has_value();
  ++state.loading;
  WindowsPrivateSpaceWorker()->PostTaskAndReply(
      FROM_HERE,
      base::BindOnce(
          [](std::shared_ptr<WindowsVault> vault) {
            vault->ReleaseDirectory();
          },
          state.vault),
      base::BindOnce(&Desktop::ContinueWindowsPrivateSpace, weak_.GetWeakPtr(),
                     initiator, request, std::move(plan), generation, removing,
                     std::move(complete)));
}

void Desktop::ContinueWindowsPrivateSpace(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    std::optional<SpaceChange> plan,
    uint64_t generation,
    bool removing,
    base::OnceCallback<void(std::u16string)> complete) {
  auto& state = encrypted_profiles_.at(request.profile);
  --state.loading;
  if (!initiator || closing_ || generation != encrypted_generation_) {
    std::move(complete).Run(u"Opening the private Space was cancelled.");
    return;
  }
  chrome::SetAvenProfileCacheInside(
      WorkspaceProfilePath(
          g_browser_process->profile_manager()->user_data_dir(),
          request.profile),
      true);
  pending_private_recovery_.erase(request.profile);
  if (removing) {
    // Revoke public Core access immediately; SDK revocation runs on its owner
    // before any browser/profile drain begins. Preserve this removal proof.
    if (!swift_workspace_->LockSpaces(request.space, request.token)) {
      std::move(complete).Run(u"The Space changed before removal could start.");
      return;
    }
    ++state.loading;
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault) {
              return vault->BeginLock();
            },
            state.vault),
        base::BindOnce(
            [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
               SpaceAuthentication request, uint64_t generation,
               base::OnceCallback<void(std::u16string)> complete, bool begun) {
              if (!root)
                return;
              --root->encrypted_profiles_.at(request.profile).loading;
              if (!begun || !initiator || root->closing_ ||
                  generation != root->encrypted_generation_) {
                std::move(complete).Run(
                    u"Private storage could not revoke access. Keep Aven open "
                    u"and try again.");
                return;
              }
              auto callbacks = base::SplitOnceCallback(std::move(complete));
              if (!initiator->DrainWindowsPrivateSpace(
                      request,
                      base::BindOnce(&Desktop::BeginWindowsStorageRemoval, root,
                                     initiator, request, generation,
                                     std::move(callbacks.first))))
                std::move(callbacks.second)
                    .Run(
                        u"The private profile could not close before removing "
                        u"protection.");
            },
            weak_.GetWeakPtr(), initiator, request, generation,
            std::move(complete)));
    return;
  }
  if (plan) {
    auto callbacks = base::SplitOnceCallback(base::BindOnce(
        [](base::OnceCallback<void(std::u16string)> complete, bool saved,
           std::u16string error) {
          std::move(complete).Run(saved && error.empty() ? std::u16string()
                                                         : std::move(error));
        },
        std::move(complete)));
    if (!initiator->CommitSpaceChange(std::move(*plan), true,
                                      std::move(callbacks.first)))
      std::move(callbacks.second)
          .Run(false, u"The Space changed before it could be saved.");
    return;
  }
  if (!initiator->FinishSpaceAuthentication(request.token, true)) {
    std::move(complete).Run(
        u"The Space changed while it was unlocking. Try again.");
    return;
  }
  initiator->LoadWorkspaceProfiles(
      {request.profile},
      base::BindOnce(
          [](base::WeakPtr<Desktop> initiator,
             base::OnceCallback<void(std::u16string)> complete,
             std::string error) {
            if (!initiator || !error.empty()) {
              std::move(complete).Run(
                  u"The private profile could not be opened.");
              return;
            }
            initiator->RestoreTabs(false);
            initiator->NotifyOtherWindowOfWorkspaceChange();
            std::move(complete).Run({});
          },
          initiator, std::move(complete)));
}

void Desktop::BeginWindowsStorageRemoval(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    uint64_t generation,
    base::OnceCallback<void(std::u16string)> complete) {
  auto& state = encrypted_profiles_.at(request.profile);
  if (!initiator || closing_ || generation != encrypted_generation_ ||
      !swift_workspace_->PrepareWindowsStorageRemoval(request.token)) {
    std::move(complete).Run(
        u"The Space changed before protection could be removed.");
    return;
  }
  state.core_admitted = false;
  ++state.loading;
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](std::shared_ptr<WindowsVault> vault, uint64_t token) {
            return vault->PrepareRemoval(token);
          },
          state.vault, request.token),
      base::BindOnce(
          [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
             SpaceAuthentication request, uint64_t generation,
             base::OnceCallback<void(std::u16string)> complete, bool copied) {
            if (!root)
              return;
            if (!copied) {
              auto& state = root->encrypted_profiles_.at(request.profile);
              --state.loading;
              state.removal_rollback_pending = true;
              std::move(complete).Run(
                  u"The ordinary profile copy could not be verified. "
                  u"Protection remains enabled.");
              return;
            }
            root->RebindWindowsRemovalIndex(initiator, request, generation,
                                            std::move(complete));
          },
          weak_.GetWeakPtr(), initiator, request, generation,
          std::move(complete)));
}

void Desktop::RebindWindowsRemovalIndex(
    base::WeakPtr<Desktop> initiator,
    SpaceAuthentication request,
    uint64_t generation,
    base::OnceCallback<void(std::u16string)> complete) {
  auto& state = encrypted_profiles_.at(request.profile);
  if (!initiator || closing_ || generation != encrypted_generation_) {
    --state.loading;
    state.removal_rollback_pending = true;
    state.removal_cancelled_index = true;
    std::move(complete).Run(
        u"Removing protection was cancelled. Protection remains enabled.");
    return;
  }
  state.index_closed = false;
  download_index_->RebindPrivateRemoval(
      request.profile, state.vault,
      base::BindOnce(
          [](base::WeakPtr<Desktop> root, base::WeakPtr<Desktop> initiator,
             SpaceAuthentication request, uint64_t generation,
             base::OnceCallback<void(std::u16string)> complete,
             int32_t status) {
            if (!root)
              return;
            auto& state = root->encrypted_profiles_.at(request.profile);
            if (!initiator || root->closing_ ||
                generation != root->encrypted_generation_) {
              --state.loading;
              state.index_closed = status == AVEN_DOWNLOAD_REPOSITORY_OK;
              state.removal_rollback_pending = true;
              state.removal_cancelled_index = true;
              std::move(complete).Run(
                  u"Removing protection was cancelled. Protection remains "
                  u"enabled.");
              return;
            }
            if (status == AVEN_DOWNLOAD_REPOSITORY_BUSY ||
                status == AVEN_DOWNLOAD_REPOSITORY_STORAGE) {
              base::SingleThreadTaskRunner::GetCurrentDefault()
                  ->PostDelayedTask(
                      FROM_HERE,
                      base::BindOnce(&Desktop::RebindWindowsRemovalIndex, root,
                                     initiator, request, generation,
                                     std::move(complete)),
                      base::Seconds(1));
              return;
            }
            if (status != AVEN_DOWNLOAD_REPOSITORY_OK) {
              --state.loading;
              state.removal_rollback_pending = true;
              std::move(complete).Run(
                  u"The copied download history could not be verified. "
                  u"Protection remains enabled.");
              return;
            }
            state.index_closed = true;
            state.exit_watch.reset();
            const bool publish = initiator && !root->closing_ &&
                                 generation == root->encrypted_generation_;
            WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
                FROM_HERE,
                base::BindOnce(
                    [](std::shared_ptr<WindowsVault> vault, bool publish) {
                      const bool accepted = vault->AcceptRemovalIndexCopy();
                      const bool published =
                          accepted && publish && vault->PublishRemoval();
                      const bool fenced =
                          published && vault->PreserveRemovalPublication();
                      return std::array<bool, 3>{accepted, published, fenced};
                    },
                    state.vault, publish),
                base::BindOnce(
                    [](base::WeakPtr<Desktop> root,
                       base::WeakPtr<Desktop> initiator,
                       SpaceAuthentication request, uint64_t generation,
                       base::OnceCallback<void(std::u16string)> complete,
                       std::array<bool, 3> result) {
                      if (!root)
                        return;
                      auto& state =
                          root->encrypted_profiles_.at(request.profile);
                      if (!result[0] || !result[1] || !result[2] ||
                          !initiator || root->closing_ ||
                          generation != root->encrypted_generation_) {
                        --state.loading;
                        state.removal_publication_uncertain = result[1];
                        state.removal_rollback_pending = !result[1];
                        std::move(complete).Run(
                            result[1]
                                ? u"Publication is unfinished. Both copies and "
                                  u"recovery metadata were preserved."
                                : u"Removing protection was cancelled. The "
                                  u"encrypted copy remains authoritative.");
                        return;
                      }
                      // From this call onward a false return may already mean
                      // ordinary metadata was saved. Never infer rollback
                      // safety.
                      state.removal_publication_uncertain = true;
                      if (!root->swift_workspace_->FinishWindowsStorageRemoval(
                              request.token,
                              state.vault->ordinary_descriptor())) {
                        --state.loading;
                        state.removal_rollback_pending = false;
                        const auto current = root->ReadSpacesManager();
                        const bool ordinary =
                            current &&
                            std::ranges::any_of(
                                current->columns, [&](const auto& column) {
                                  return column.id == request.space &&
                                         column.profile == request.profile &&
                                         !(column.flags & 8) &&
                                         !column.protection;
                                });
                        if (ordinary && state.vault->ordinary_usable())
                          root->FinishWindowsStorageRemoval(request.profile,
                                                            false);
                        std::move(complete).Run(
                            u"The Workspace publication could not be confirmed "
                            u"durable. Both copies and SDK recovery metadata "
                            u"were preserved.");
                        return;
                      }
                      state.removal_publication_uncertain = false;
                      state.removal_committed = true;
                      state.removal_cleanup_pending = true;
                      WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
                          FROM_HERE,
                          base::BindOnce(&RetireWindowsProtectionStorage,
                                         state.vault),
                          base::BindOnce(
                              [](base::WeakPtr<Desktop> root,
                                 base::WeakPtr<Desktop> initiator,
                                 std::string profile,
                                 base::OnceCallback<void(std::u16string)>
                                     complete,
                                 bool cleaned) {
                                if (!root)
                                  return;
                                --root->encrypted_profiles_.at(profile).loading;
                                if (!root->FinishWindowsStorageRemoval(
                                        profile, cleaned)) {
                                  std::move(complete).Run(
                                      u"Protection was removed, but old "
                                      u"encrypted storage cleanup is pending. "
                                      u"Keep Aven open.");
                                  return;
                                }
                                if (!initiator || initiator->closing_) {
                                  std::move(complete).Run({});
                                  return;
                                }
                                initiator->LoadWorkspaceProfiles(
                                    {profile},
                                    base::BindOnce(
                                        [](base::WeakPtr<Desktop> owner,
                                           bool cleanup_pending,
                                           base::OnceCallback<void(
                                               std::u16string)> complete,
                                           std::string error) {
                                          if (owner && error.empty())
                                            owner->RestoreTabs(false);
                                          std::move(complete).Run(
                                              base::UTF8ToUTF16(error));
                                          if (owner && error.empty() &&
                                              cleanup_pending)
                                            owner->ShowRegularWindowWarning(
                                                u"Protection removed",
                                                u"Your ordinary Space is "
                                                u"available. Old "
                                                u"protected-data cleanup is "
                                                u"incomplete; its recovery "
                                                u"record is retained.");
                                        },
                                        initiator, !cleaned,
                                        std::move(complete)));
                              },
                              root, initiator, request.profile,
                              std::move(complete)));
                    },
                    root, initiator, request, generation, std::move(complete)));
          },
          weak_.GetWeakPtr(), initiator, request, generation,
          std::move(complete)));
}

bool Desktop::FinishWindowsStorageRemoval(std::string profile, bool cleaned) {
  const auto state = encrypted_profiles_.find(profile);
  if (state == encrypted_profiles_.end())
    return false;
  state->second.removal_cleanup_pending = !cleaned;
  if (!cleaned) {
    if ((!state->second.removal_committed &&
         !state->second.removal_publication_uncertain) ||
        !state->second.vault ||
        (!state->second.vault->cleanup_only() &&
         !state->second.vault->ordinary_usable()))
      return false;
    // Core's verified ordinary commit and the durable exact provider receipt
    // are authoritative. No mount or live profile handle remains in this
    // record.
    if (!inert_private_cleanup_.try_emplace(profile, std::move(state->second))
             .second)
      return false;
    LOG(WARNING) << "Old protected-data cleanup is incomplete; ordinary Space "
                    "remains available";
  }
  encrypted_profiles_.erase(state);
  CHECK(download_index_);
  download_index_->CommitOrdinaryProfile(profile);
  chrome::SetAvenProfileCacheInside(
      WorkspaceProfilePath(
          g_browser_process->profile_manager()->user_data_dir(), profile),
      false);
  PrivateSpaceAccessChanged();
  NotifyOtherWindowOfWorkspaceChange();
  if (closing_ && encrypted_profiles_.empty())
    CheckWindowClose();
  return true;
}
#endif

void Desktop::SealPrivateSpace(const std::string& space) {
  auto* root = primary_ ? primary_.get() : this;
  if (root != this) {
    root->SealPrivateSpace(space);
    return;
  }
  ++encrypted_generation_;
  if (!swift_workspace_)
    return;
  const bool saved = swift_workspace_->LockSpaces(space, 0);
  std::set<std::string> profiles;
  for (auto& [profile, state] : encrypted_profiles_) {
    if ((space.empty() || state.space == space) && !state.sealing) {
      state.sealing = true;
#if BUILDFLAG(IS_LINUX)
      if (state.vault) state.vault->BeginLock();
#endif
      profiles.insert(profile);
    }
  }
#if BUILDFLAG(IS_WIN)
  // Core access is already revoked. SDK revocation runs on its owner before
  // profile, database and file-consumer draining starts.
  PrivateSpaceAccessChanged();
  NotifyOtherWindowOfWorkspaceChange();
  for (const auto& id : profiles) {
    auto& state = encrypted_profiles_.at(id);
    if (!state.vault) {
      ClosePrivateProfiles({id});
      FlushWindowsPrivateProfile(id);
      continue;
    }
    ++state.loading;
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault) {
              return vault->BeginLock();
            },
            state.vault),
        base::BindOnce(
            [](base::WeakPtr<Desktop> root, std::string id, bool begun) {
              if (!root)
                return;
              const auto found = root->encrypted_profiles_.find(id);
              if (found == root->encrypted_profiles_.end())
                return;
              --found->second.loading;
              if (!begun)
                root->MarkPrivateRecovery(id);
              root->ClosePrivateProfiles({id});
              root->FlushWindowsPrivateProfile(id);
            },
            weak_.GetWeakPtr(), id));
  }
#else
  ClosePrivateProfiles(profiles);
  for (const auto& id : profiles) {
    auto* profile = LoadedProfile(id);
    if (!profile) {
      DrainPrivateProfile(id);
      continue;
    }
    content::DownloadManager::DownloadVector downloads;
    profile->GetDownloadManager()->GetAllDownloads(&downloads);
    for (const auto& download : downloads) {
      if (download->GetState() == download::DownloadItem::IN_PROGRESS)
        download->Cancel(false);
    }
    profile->GetPrefs()->CommitPendingWrite(
        base::BindOnce(&Desktop::DrainPrivateProfile, weak_.GetWeakPtr(), id));
  }
#endif
  if (!saved && !profiles.empty())
    ShowRegularWindowWarning(u"Private Space",
                             u"Private tabs could not be saved yet. Access is "
                             u"locked; Aven will retry before sealing storage. "
                             u"Keep Aven open until locking finishes.");
}

void Desktop::ClosePrivateProfiles(const std::set<std::string>& profiles) {
  auto owners = RegularWindowOwners();
  if (owners.empty())
    owners.push_back(weak_.GetWeakPtr());
  std::vector<std::unique_ptr<content::WebContents>> retired;
  for (const auto& owner : owners) {
    if (!owner)
      continue;
    owner->EndCommandBar();
    owner->CancelSpaceProfileChange({});
    owner->DismissFind(false);
#if BUILDFLAG(IS_WIN)
    owner->clear_tabs_.reset();
    owner->ClosePrivateSpaceConsumers(profiles);
    if (!owner)
      continue;
    for (auto* session : owner->QuickViews()) {
      const auto* id = owner->ProfileID(session->page());
      if (!profiles.contains(session->source_.profile_id) &&
          (!id || !profiles.contains(*id)))
        continue;
      if (session->Presented()) {
        owner->RetireQuickViewPresentation(QuickViewEnd::kOwnerRetired, false);
        if (!owner)
          break;
        owner->quick_view_.reset();
      } else {
        owner->retained_quick_views_.erase(session->source_.tab_id);
      }
    }
    if (!owner)
      continue;
#endif
    for (auto iterator = owner->tabs_.begin();
         iterator != owner->tabs_.end();) {
      const auto* id = owner->ProfileID(iterator->get());
      if (!id || !profiles.contains(*id)) {
        ++iterator;
        continue;
      }
      const auto* page = iterator->get();
      std::erase(owner->close_checks_, page);
      owner->tab_closes_.erase(iterator->get());
      if (owner->checking_page_ == page)
        owner->checking_page_ = nullptr;
      if (owner->profile_replacement_ &&
          owner->profile_replacement_->page.get() == page)
        owner->profile_replacement_.reset();
      if (owner->active_ == iterator->get())
        owner->active_ = nullptr;
      (*iterator)->SetDelegate(nullptr);
      retired.push_back(std::move(*iterator));
      iterator = owner->tabs_.erase(iterator);
    }
    const auto retire = [&](std::unique_ptr<content::WebContents>& page) {
      if (!page)
        return false;
      const auto* id = owner->ProfileID(page.get());
      if (!id || !profiles.contains(*id))
        return false;
      page->SetDelegate(nullptr);
      retired.push_back(std::move(page));
      return true;
    };
    retire(owner->retiring_profile_page_);
    for (auto page = owner->retiring_space_pages_.begin();
         page != owner->retiring_space_pages_.end();) {
      if (retire(*page))
        page = owner->retiring_space_pages_.erase(page);
      else
        ++page;
    }
    owner->PrivateSpaceAccessChanged();
  }
  retired.clear();
}

void Desktop::DrainPrivateProfile(std::string id) {
  auto entry = encrypted_profiles_.find(id);
  if (entry == encrypted_profiles_.end() || !entry->second.sealing)
    return;
  CHECK_GE(entry->second.loading, 0);
#if BUILDFLAG(IS_WIN)
  CHECK(!entry->second.removal_committed ||
        !entry->second.removal_rollback_pending);
#endif
  const auto retry = [&] {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(&Desktop::DrainPrivateProfile, weak_.GetWeakPtr(), id),
        base::Milliseconds(100));
  };
#if BUILDFLAG(IS_WIN)
  if (entry->second.provider_exited && !entry->second.withdrawal_confirmed) {
    ConfirmWindowsPrivateWithdrawal(id);
    return;
  }
#endif
  auto* manager = g_browser_process->profile_manager();
  const auto path = WorkspaceProfilePath(manager->user_data_dir(), id);
  if (entry->second.loading) {
    retry();
    return;
  }
#if BUILDFLAG(IS_WIN)
  if (entry->second.removal_publication_uncertain) {
    const auto current = ReadSpacesManager();
    const bool ordinary =
        current &&
        std::ranges::any_of(current->columns, [&](const auto& column) {
          return column.profile == id && !(column.flags & 8) &&
                 !column.protection;
        });
    if (ordinary && entry->second.vault &&
        entry->second.vault->ordinary_usable())
      FinishWindowsStorageRemoval(id, false);
    else
      MarkPrivateRecovery(id);
    return;
  }
  if (entry->second.removal_committed) {
    if (entry->second.cleanup_running)
      return;
    entry->second.cleanup_running = true;
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(&RetireWindowsProtectionStorage, entry->second.vault),
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner, std::string id, bool cleaned) {
              if (!owner)
                return;
              owner->encrypted_profiles_.at(id).cleanup_running = false;
              if (!owner->FinishWindowsStorageRemoval(id, cleaned))
                base::SingleThreadTaskRunner::GetCurrentDefault()
                    ->PostDelayedTask(
                        FROM_HERE,
                        base::BindOnce(&Desktop::DrainPrivateProfile, owner,
                                       id),
                        base::Seconds(1));
            },
            weak_.GetWeakPtr(), id));
    return;
  }
  if (entry->second.enrollment_cleanup_pending &&
      entry->second.enrollment_committed) {
    if (entry->second.cleanup_running)
      return;
    entry->second.cleanup_running = true;
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault) {
              return vault->CommitEnrollment();
            },
            entry->second.vault),
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner, std::string id, bool cleaned) {
              if (!owner)
                return;
              auto& state = owner->encrypted_profiles_.at(id);
              state.cleanup_running = false;
              state.enrollment_cleanup_pending = !cleaned;
              base::SingleThreadTaskRunner::GetCurrentDefault()
                  ->PostDelayedTask(
                      FROM_HERE,
                      base::BindOnce(&Desktop::DrainPrivateProfile, owner, id),
                      cleaned ? base::Milliseconds(0) : base::Seconds(1));
            },
            weak_.GetWeakPtr(), id));
    return;
  }
  if (!entry->second.index_closed) {
    if (!entry->second.index_draining) {
      entry->second.index_draining = true;
      if (download_index_) {
        if (entry->second.withdrawal_confirmed) {
          download_index_->DetachPrivateUnavailable(
              id, entry->second.vault,
              base::BindOnce(
                  [](base::WeakPtr<Desktop> owner, std::string id, bool closed,
                     bool recovery_pending) {
                    if (!owner)
                      return;
                    const auto current = owner->encrypted_profiles_.find(id);
                    if (current == owner->encrypted_profiles_.end())
                      return;
                    current->second.index_draining = false;
                    current->second.index_closed = closed;
                    if (recovery_pending)
                      owner->MarkPrivateRecovery(id);
                    base::SingleThreadTaskRunner::GetCurrentDefault()
                        ->PostDelayedTask(
                            FROM_HERE,
                            base::BindOnce(&Desktop::DrainPrivateProfile, owner,
                                           id),
                            closed ? base::Milliseconds(0) : base::Seconds(1));
                  },
                  weak_.GetWeakPtr(), id));
          return;
        }
        download_index_->DetachPrivate(
            id,
            base::BindOnce(
                [](base::WeakPtr<Desktop> owner, std::string id, bool closed) {
                  if (!owner)
                    return;
                  const auto current = owner->encrypted_profiles_.find(id);
                  if (current == owner->encrypted_profiles_.end())
                    return;
                  current->second.index_draining = false;
                  current->second.index_closed = closed;
                  base::SingleThreadTaskRunner::GetCurrentDefault()
                      ->PostDelayedTask(
                          FROM_HERE,
                          base::BindOnce(&Desktop::DrainPrivateProfile, owner,
                                         id),
                          closed ? base::Milliseconds(0) : base::Seconds(1));
                },
                weak_.GetWeakPtr(), id));
        return;
      }
      entry->second.index_closed = true;
    } else {
      return;
    }
  }
  native_search_.erase(id);
  native_downloads_.erase(id);
#endif
#if BUILDFLAG(IS_WIN)
  auto* profile = manager->GetProfileByPath(path);
  if (profile) {
    auto state = PrivateProfileCloseState(profile);
    if (!state) {
      entry->second.destroyed.reset();
      entry->second.profile_creation_started = true;
      MarkPrivateRecovery(id);
      return;
    }
    entry->second.destroyed = std::move(state);
  } else if (!entry->second.destroyed &&
             (entry->second.profile_creation_started ||
              workspace_profiles_.contains(id))) {
    // An unobserved prior/inflight object cannot be declared closed by absence.
    MarkPrivateRecovery(id);
    return;
  }
  if (profile)
    manager->ClearFirstBrowserWindowKeepAlive(profile);
#else
  if (auto* profile = manager->GetProfileByPath(path)) {
    if (!entry->second.destroyed) {
      entry->second.destroyed = std::make_shared<bool>(false);
      profile->SetUserData(
          &kPrivateProfileLifetime,
          std::make_unique<PrivateProfileLifetime>(entry->second.destroyed));
    }
    manager->ClearFirstBrowserWindowKeepAlive(profile);
  }
#endif
  workspace_profiles_.erase(id);
  if (manager->GetProfileByPath(path) ||
      (entry->second.destroyed && !*entry->second.destroyed)) {
    retry();
    return;
  }
#if BUILDFLAG(IS_WIN)
  if (entry->second.drained) {
    std::move(entry->second.drained).Run();
    return;
  }
  if (!entry->second.vault)
    return;
  if (entry->second.removal_rollback_pending) {
    if (entry->second.cleanup_running)
      return;
    entry->second.cleanup_running = true;
    entry->second.exit_watch.reset();
    CHECK(entry->second.index_closed);
    WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<WindowsVault> vault, bool cancelled_index) {
              return vault->RollbackRemoval(cancelled_index);
            },
            entry->second.vault, entry->second.removal_cancelled_index),
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner, std::string id, bool restored) {
              if (!owner)
                return;
              auto& state = owner->encrypted_profiles_.at(id);
              state.cleanup_running = false;
              state.removal_rollback_pending = !restored;
              if (!restored && state.vault->process_handle())
                owner->WatchWindowsPrivateProvider(id);
              if (restored) {
                state.removing = false;
                state.removal_cancelled_index = false;
              }
              base::SingleThreadTaskRunner::GetCurrentDefault()
                  ->PostDelayedTask(
                      FROM_HERE,
                      base::BindOnce(&Desktop::DrainPrivateProfile, owner, id),
                      restored ? base::Milliseconds(0) : base::Seconds(1));
            },
            weak_.GetWeakPtr(), id));
    return;
  }
  if (entry->second.core_admitted) {
    if (!swift_workspace_->LockSpaces(entry->second.space, 0)) {
      retry();
      return;
    }
    const auto retired = swift_workspace_->RetireWindowsEncryptedMount(id);
    if (retired == AVEN_WORKSPACE_BUSY) {
      MarkPrivateRecovery(id);
    } else if (retired != AVEN_WORKSPACE_OK) {
      retry();
      return;
    }
    entry->second.core_admitted = false;
  }
#else
  if (!swift_workspace_->LockSpaces(entry->second.space, 0) ||
      !swift_workspace_->RetireEncryptedMount(id)) {
    retry();
    return;
  }
#endif
#if BUILDFLAG(IS_WIN)
  entry->second.exit_watch.reset();
#endif
  auto vault = std::move(entry->second.vault);
#if BUILDFLAG(IS_WIN)
  CHECK(entry->second.index_closed);
#endif
  using VaultSession = decltype(vault);
#if BUILDFLAG(IS_WIN)
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
#else
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
#endif
      base::BindOnce(
          [](VaultSession vault) {
            const bool sealed = vault->Seal();
            return std::make_pair(std::move(vault), sealed);
          }, std::move(vault)),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string id,
             std::pair<VaultSession, bool> result) {
            if (!owner)
              return;
            if (result.second) {
#if BUILDFLAG(IS_WIN)
              chrome::SetAvenProfileCacheInside(
                  WorkspaceProfilePath(
                      g_browser_process->profile_manager()->user_data_dir(),
                      id),
                  false);
#endif
              owner->encrypted_profiles_.erase(id);
              auto& attributes = g_browser_process->profile_manager()
                                     ->GetProfileAttributesStorage();
              const auto path = WorkspaceProfilePath(
                  g_browser_process->profile_manager()->user_data_dir(), id);
              if (attributes.GetProfileAttributesWithPath(path))
                attributes.RemoveProfile(path);
              owner->PrivateSpaceAccessChanged();
              owner->NotifyOtherWindowOfWorkspaceChange();
              if (owner->closing_ && owner->encrypted_profiles_.empty())
                owner->CheckWindowClose();
            } else {
              owner->encrypted_profiles_.at(id).vault = std::move(result.first);
#if BUILDFLAG(IS_WIN)
              if (owner->encrypted_profiles_.at(id).vault->process_handle())
                owner->WatchWindowsPrivateProvider(id);
#endif
              base::SingleThreadTaskRunner::GetCurrentDefault()
                  ->PostDelayedTask(
                      FROM_HERE,
                      base::BindOnce(&Desktop::DrainPrivateProfile, owner, id),
                      base::Seconds(1));
            }
          },
          weak_.GetWeakPtr(), std::move(id)));
}
#endif

std::u16string Desktop::SaveManagerSpaceEdit(const SpaceEditorDraft& draft) {
  if (!swift_workspace_ || !IsWorkspaceSpaceAccessible(draft.id) ||
      !CanTraversePageFocus())
    return u"This Space is unavailable for editing.";
  const auto current = swift_workspace_->SpaceStyle(draft.id);
  if (!current)
    return u"This Space is unavailable for editing.";
  auto error = swift_workspace_->EditSpace(draft, current->name);
  if (error.empty()) {
    if (draft.id == active_space_id_)
      SpaceChanged();
    NotifyOtherWindowOfWorkspaceChange();
  }
  return error;
}

bool Desktop::SupportsSpacesManager() const {
  return swift_workspace_ && swift_workspace_->SupportsSpacesManager();
}

#if BUILDFLAG(IS_WIN)
bool Desktop::SupportsSidebarSelection() const {
  return swift_workspace_ && swift_workspace_->SupportsSidebarSelection() &&
         !IsDetachedWindow();
}

bool Desktop::CloseSidebarSelection() {
  return false;
}

std::optional<std::string> Desktop::ResolveSidebarSelection(
    const char* space,
    const char* active,
    const char* clicked,
    const char* ordered_csv,
    const char* selected_csv,
    int32_t modifiers) const {
  if (!SupportsSidebarSelection())
    return std::nullopt;
  return swift_workspace_->ResolveSidebarSelection(
      space, active, clicked, ordered_csv, selected_csv, modifiers);
}
#endif

void Desktop::SelectManagerTab(const SpacesManagerSnapshot& expected,
                               std::string space,
                               std::string tab,
                               base::OnceCallback<void(bool)> done) {
  const auto current = ReadSpacesManager();
  if (!current || current->revision != expected.revision ||
      current->rows_revision != expected.rows_revision || !CanSwitchSpace() ||
      switching_space_ || !IsWorkspaceSpaceAccessible(space)) {
    std::move(done).Run(false);
    return;
  }
  const auto column = std::ranges::find(current->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == current->columns.end() ||
      std::ranges::none_of(column->rows, [&](const auto& row) {
        return row.id == tab && !row.url.empty();
      })) {
    std::move(done).Run(false);
    return;
  }
  const auto pending =
      PendingProfiles(swift_workspace_->Space(space, regular_window_.get()));
  if (!pending) {
    std::move(done).Run(false);
    return;
  }
  LoadWorkspaceProfiles(
      *pending,
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, uint64_t revision, uint64_t rows,
             std::string space, std::string tab,
             base::OnceCallback<void(bool)> done, std::string error) {
            const auto current =
                owner ? owner->ReadSpacesManager() : std::nullopt;
            if (!current || !error.empty() || current->revision != revision ||
                current->rows_revision != rows || !owner->CanSwitchSpace() ||
                !owner->CanFocusAfterSpaceSwitch() ||
                !owner->IsWorkspaceSpaceAccessible(space) ||
                !owner->swift_workspace_->Select(
                    AVEN_WORKSPACE_SELECT_TAB, tab,
                    owner->regular_window_.get())) {
              std::move(done).Run(false);
              return;
            }
            owner->RestoreSpace(owner->swift_workspace_->Space(
                                    {}, owner->regular_window_.get()),
                                false);
            const bool selected = owner && owner->active_ &&
                                  TabState::Get(owner->active_)->id == tab;
            std::move(done).Run(selected);
          },
          weak_.GetWeakPtr(), expected.revision, expected.rows_revision,
          std::move(space), std::move(tab), std::move(done)));
}

std::optional<Desktop::SpacesManagerSnapshot> Desktop::ReadSpacesManager()
    const {
  return SupportsSpacesManager()
             ? swift_workspace_->ReadSpacesManager(regular_window_.get())
             : std::nullopt;
}

std::pair<std::string, std::u16string> Desktop::ApplySpacesManager(
    const SpacesManagerSnapshot& expected,
    int32_t operation,
    const std::string& space,
    const std::string& row,
    const std::string& target,
    const std::u16string& text) {
  if (!SupportsSpacesManager() || !CanTraversePageFocus())
    return {{}, u"This Space is not available for editing."};
  auto result = swift_workspace_->ApplySpacesManager(
      expected, regular_window_.get(), operation, space, row, target, text);
  if (result.second.empty())
    NotifyOtherWindowOfWorkspaceChange();
  return result;
}

bool Desktop::IsWorkspaceSpaceAccessible(const std::string& id) const {
#if BUILDFLAG(IS_WIN)
  const auto* root = primary_ ? primary_.get() : this;
  for (const auto& [profile, state] : root->encrypted_profiles_) {
    if (state.space == id &&
        (state.sealing || state.enrollment_cleanup_pending))
      return false;
  }
#endif
  return swift_workspace_ && swift_workspace_->SpaceAccessible(id);
}

std::optional<SidebarPreferences> Desktop::GetSidebarPreferences() const {
  return swift_workspace_ ? swift_workspace_->GetSidebarPreferences()
                          : std::nullopt;
}

#if BUILDFLAG(IS_WIN)
std::optional<std::string> Desktop::ReadApplicationQuitStamp() const {
  return swift_workspace_
             ? swift_workspace_->ApplicationQuitStamp(regular_window_.get())
             : std::nullopt;
}
std::optional<std::string> Desktop::CommitApplicationQuitBatch(
    const std::string& json,
    std::string* error) {
  return swift_workspace_ ? swift_workspace_->CommitApplicationQuit(json, error)
                          : std::nullopt;
}
bool Desktop::RequestApplicationQuit(ApplicationQuitConsent consent,
                                     base::OnceCallback<void(bool)> finished,
                                     bool restart) {
  return parts_ && parts_->RequestApplicationQuit(std::move(consent),
                                                  std::move(finished), restart);
}
bool Desktop::ApplicationQuitPending() {
  return Activation().parts && Activation().parts->ApplicationQuitPending();
}
bool Desktop::ApplicationQuitSucceeded(uint64_t serial) const {
  return parts_ && parts_->ApplicationQuitSucceeded(serial);
}
void Desktop::ApplicationQuitStateChanged(PreparedCloseKey, bool) {}
std::optional<std::string> Desktop::CaptureApplicationQuitDraft(
    PreparedCloseKey) {
  return std::string("null");
}
void Desktop::ApplicationQuitCompleted(uint64_t, bool, bool) {}
bool Desktop::RequestScopedApplicationQuit(const ShortcutRouteKey&) {
  return false;
}
bool Desktop::CollectApplicationQuitParticipants(
    std::vector<ApplicationQuitParticipant>& result) {
  if (!parts_)
    return false;
  const auto generation = parts_->ApplicationQuitOwnerGeneration(this);
  if (!generation)
    return true;  // A retained closed owner is a model stamp only.
  if ((closing_ && !application_close_) || unloading_ || !tab_closes_.empty() ||
      regular_restore_busy_ || HasPendingSpaceProfileChange() ||
      profile_replacement_ || retiring_profile_page_)
    return false;
  const auto owner = weak_.GetWeakPtr();
  result.push_back({{reinterpret_cast<uintptr_t>(this), generation, 0},
                    std::nullopt,
                    IsRegularChild() ? 3u : 4u,
                    base::BindRepeating(
                        [](base::WeakPtr<Desktop> owner, PreparedCloseKey key,
                           base::OnceCallback<void(bool)> ready) {
                          return owner && owner->PrepareApplicationClose(
                                              key, std::move(ready));
                        },
                        owner),
                    base::BindRepeating(
                        [](base::WeakPtr<Desktop> owner, PreparedCloseKey key) {
                          return owner && owner->ValidateApplicationClose(key);
                        },
                        owner),
                    base::BindRepeating(
                        [](base::WeakPtr<Desktop> owner, PreparedCloseKey key) {
                          return owner && owner->CancelApplicationClose(key);
                        },
                        owner),
                    base::BindRepeating(
                        [](base::WeakPtr<Desktop> owner, PreparedCloseKey key,
                           base::OnceCallback<void(bool)> retired) {
                          return owner && owner->CommitApplicationClose(
                                              key, std::move(retired));
                        },
                        owner)});
  return true;
}

bool Desktop::SupportsBrowserShortcuts() const {
  return swift_workspace_ && swift_workspace_->SupportsBrowserShortcuts();
}
std::optional<std::string> Desktop::BrowserShortcutIntentJSON(
    const std::string& command,
    const std::string& selected,
    int32_t flags,
    int32_t library) const {
  return swift_workspace_
             ? swift_workspace_->BrowserShortcutIntentJSON(
                   regular_window_.get(), command, selected, flags, library)
             : std::nullopt;
}
std::optional<Desktop::BrowserShortcutBinding>
Desktop::NormalizeBrowserShortcut(const std::string& key,
                                  uint64_t modifiers) const {
  return swift_workspace_
             ? swift_workspace_->NormalizeBrowserShortcut(key, modifiers)
             : std::nullopt;
}
std::optional<std::vector<Desktop::BrowserShortcutBinding>>
Desktop::BrowserShortcuts(int32_t scope) const {
  return swift_workspace_ ? swift_workspace_->BrowserShortcuts(scope)
                          : std::nullopt;
}
std::optional<std::string> Desktop::BrowserShortcutCatalog(
    const std::string& query) const {
  return swift_workspace_ ? swift_workspace_->BrowserShortcutCatalog(
                                regular_window_.get(), query)
                          : std::nullopt;
}
bool Desktop::SetBrowserShortcut(const std::string& token,
                                 int32_t action,
                                 const std::string& command,
                                 const std::string& key,
                                 uint64_t modifiers,
                                 std::string* error) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetBrowserShortcut(token, action, command, key,
                                            modifiers, error))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::optional<std::string> Desktop::IntegrationRequest(
    const std::string& request) const {
  if (closing_ || !swift_workspace_)
    return std::nullopt;
  return swift_workspace_->Integrations(request);
}

std::optional<std::string> Desktop::GetApplicationIcon() const {
  return swift_workspace_ ? swift_workspace_->ApplicationIcon() : std::nullopt;
}
bool Desktop::SetApplicationIcon(const std::string& expected,
                                 const std::string& choice) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetApplicationIcon(expected, choice))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::optional<bool> Desktop::GetPinnedLinksPreview() const {
  return swift_workspace_ ? swift_workspace_->PinnedLinksPreview()
                          : std::nullopt;
}
bool Desktop::SetPinnedLinksPreview(bool expected, bool value) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetPinnedLinksPreview(expected, value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::optional<bool> Desktop::GetShowFullURL() const {
  return swift_workspace_ ? swift_workspace_->ShowFullURL() : std::nullopt;
}

bool Desktop::SetShowFullURL(bool value) {
  if (closing_ || !swift_workspace_ || !swift_workspace_->SetShowFullURL(value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::optional<bool> Desktop::GetQuickViewShiftClick() const {
  return swift_workspace_ ? swift_workspace_->QuickViewShiftClick()
                          : std::nullopt;
}
bool Desktop::SetQuickViewShiftClick(bool value) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetQuickViewShiftClick(value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}
std::optional<bool> Desktop::GetRestoreSession() const {
  return swift_workspace_ ? swift_workspace_->RestoreSession() : std::nullopt;
}

bool Desktop::SetRestoreSession(bool value) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetRestoreSession(value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::optional<bool> Desktop::GetWarnBeforeQuitting() const {
  return swift_workspace_ ? swift_workspace_->WarnBeforeQuitting()
                          : std::nullopt;
}

bool Desktop::SetWarnBeforeQuitting(bool value) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetWarnBeforeQuitting(value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

bool Desktop::PrimaryCloseReleasesApplication() const {
  return parts_ && parts_->PrimaryCloseReleasesApplication(*this);
}

std::optional<bool> Desktop::GetAutomaticAppUpdates() const {
  return swift_workspace_ ? swift_workspace_->AutomaticAppUpdates()
                          : std::nullopt;
}

bool Desktop::SetAutomaticAppUpdates(bool value) {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SetAutomaticAppUpdates(value))
    return false;
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

bool Desktop::SupportsBrowserUpdateEvents() const {
  return swift_workspace_ && swift_workspace_->SupportsBrowserUpdateEvents();
}

std::optional<Desktop::BrowserUpdateEvent> Desktop::ParseBrowserUpdateEvent(
    const std::string& bytes,
    const std::string& expected) const {
  return swift_workspace_
             ? swift_workspace_->ParseBrowserUpdateEvent(bytes, expected)
             : std::nullopt;
}

void Desktop::ObserveModifierGlanceMouse(content::WebContents* page,
                                         const blink::WebMouseEvent& event) {
  if (!page || event.GetType() != blink::WebInputEvent::Type::kMouseDown)
    return;
  auto* state = TabState::Get(page);
  if (!state)
    return;
  state->links_glance_gesture.reset();
  const int modifiers = event.GetModifiers();
  constexpr int chord =
      blink::WebInputEvent::kControlKey | blink::WebInputEvent::kAltKey;
  if (event.button != blink::WebPointerProperties::Button::kLeft ||
      (modifiers & chord) != chord ||
      (modifiers & blink::WebInputEvent::kAltGrKey))
    return;
  const auto source = CaptureHoverSource(page);
  if (source)
    state->links_glance_gesture = QuickViewGesture{
        base::TimeTicks::Now(), source->document, modifiers, std::nullopt};
}
std::optional<Desktop::ModifierGlanceRequest> Desktop::ModifierGlanceLink(
    content::WebContents* page,
    const GURL& url,
    bool opens_new_page,
    bool context_menu) {
  auto* state = page ? TabState::Get(page) : nullptr;
  if (!state || !state->links_glance_gesture)
    return std::nullopt;
  // Consume even a rejected intent. A later navigation must never inherit it.
  const auto down = std::exchange(state->links_glance_gesture, std::nullopt);
  const auto age = base::TimeTicks::Now() - down->at;
  if (context_menu || !url.SchemeIsHTTPOrHTTPS() || age < base::TimeDelta() ||
      age >= base::Seconds(1) ||
      down->document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame())
    return std::nullopt;
  const auto source = CaptureHoverSource(page);
  const auto core = GetModifierGlanceCore();
  const auto values = core ? ReadLinksSettings(*core) : std::nullopt;
  if (!source || !values || !values->flags[AVEN_LINKS_MODIFIER_GLANCE])
    return std::nullopt;
  const uint32_t flags =
      AVEN_LINK_GLANCE_CHORD | (opens_new_page ? AVEN_LINK_OPENS_NEW_PAGE : 0);
  const std::unique_ptr<char, decltype(core->dispose)> profile(
      core->link(core->workspace,
                 regular_window_ ? regular_window_->handle.get() : nullptr,
                 source->tab_id.c_str(), source->profile_id.c_str(),
                 url.spec().c_str(), flags, nullptr, nullptr),
      core->dispose);
  const auto observed_at = down->at;
  return ModifierGlanceRequest{*source, url, flags,
                               profile ? profile.get() : "", observed_at};
}
bool Desktop::MatchesModifierGlance(const ModifierGlanceRequest& request,
                                    bool presenting) const {
  const auto core = GetModifierGlanceCore();
  const auto age = base::TimeTicks::Now() - request.observed_at;
  if (!core || request.profile.empty() || request.observed_at.is_null() ||
      age < base::TimeDelta() || age >= base::Seconds(1) ||
      !MatchesHoverSource(request.source) ||
      (!presenting && !CanPresentModifierGlance()))
    return false;
  const std::unique_ptr<char, decltype(core->dispose)> profile(
      core->link(core->workspace,
                 regular_window_ ? regular_window_->handle.get() : nullptr,
                 request.source.tab_id.c_str(),
                 request.source.profile_id.c_str(), request.url.spec().c_str(),
                 request.flags, nullptr, nullptr),
      core->dispose);
  return profile && request.profile == profile.get();
}
content::WebContents* Desktop::DispatchModifierGlance(
    ModifierGlanceRequest request,
    std::unique_ptr<content::WebContents> created,
    const content::OpenURLParams* params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (modifier_glance_ticket_ == std::numeric_limits<uint64_t>::max())
    return nullptr;
  const auto ticket = ++modifier_glance_ticket_;
  if (!MatchesModifierGlance(request)) {
    ShowRegularWindowWarning(
        u"Glance",
        u"This link or its profile changed. The source page was kept open.");
    return nullptr;
  }
  if (created &&
      created->GetBrowserContext() != LoadedProfile(request.profile)) {
    ShowRegularWindowWarning(
        u"Glance",
        u"This new page belongs to a different profile. Open the link directly "
        u"in its assigned profile.");
    return nullptr;
  }
  if (LoadedProfile(request.profile))
    return PresentModifierGlance(request, std::move(created), params,
                                 std::move(callback));
  // A created page is never replaced/replayed in a new context. Fresh GET links
  // may prepare their actual target profile through the existing house loader.
  if (created || !params || params->post_data)
    return nullptr;
  const auto target = request.profile;
  LoadWorkspaceProfiles(
      {target},
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, uint64_t ticket,
             ModifierGlanceRequest request, content::OpenURLParams params,
             base::OnceCallback<void(content::NavigationHandle&)> callback,
             std::string error) {
            if (!owner || owner->modifier_glance_ticket_ != ticket)
              return;
            if (!error.empty() || !owner->MatchesModifierGlance(request) ||
                !owner->LoadedProfile(request.profile)) {
              owner->ShowRegularWindowWarning(
                  u"Glance",
                  u"The link or profile could not be prepared. The source page "
                  u"was kept open.");
              return;
            }
            owner->PresentModifierGlance(request, {}, &params,
                                         std::move(callback));
          },
          weak_.GetWeakPtr(), ticket, std::move(request), *params,
          std::move(callback)));
  return nullptr;
}
bool Desktop::CanPresentModifierGlance() const {
  return false;
}
content::WebContents* Desktop::PresentModifierGlance(
    const ModifierGlanceRequest&,
    std::unique_ptr<content::WebContents>,
    const content::OpenURLParams*,
    base::OnceCallback<void(content::NavigationHandle&)>) {
  return nullptr;
}
std::unique_ptr<Desktop::PinnedGlanceSession>
Desktop::OpenModifierGlanceSession(const ModifierGlanceRequest& request) {
  return MatchesModifierGlance(request)
             ? OpenPinnedGlanceSessionFor(request.profile, false, {}, {}, {},
                                          false, false, false, &request)
             : nullptr;
}

std::optional<LinksSettingsCore> Desktop::GetGlanceArchiveCore() const {
  const auto core = GetLinksPreferencesCore();
  return core && core->set_archive && core->touch && core->can_archive &&
                 core->archive
             ? core
             : std::nullopt;
}

// The launcher can offer modifier-click without the archive or reload editor.
std::optional<LinksSettingsCore> Desktop::GetModifierGlanceCore() const {
  const auto core = GetLinksPreferencesCore();
  return core && core->link ? core : std::nullopt;
}

std::optional<LinksSettingsCore> Desktop::GetLinksPreferencesCore() const {
  if (!swift_workspace_)
    return std::nullopt;
  auto result = swift_workspace_->GetLinksSettingsCore();
  return result.preferences_available() ? std::optional(result) : std::nullopt;
}
std::optional<LinksSettingsCore> Desktop::GetLinksSettingsCore() const {
  const auto result = GetLinksPreferencesCore();
  return result && result->complete() ? result : std::nullopt;
}
bool Desktop::CanOpenGlobalGlanceSession() const {
  return parts_ && parts_->GlobalGlanceOwner(this) && SupportsPinnedGlance() &&
         (!closing_ || parts_->PrimaryCloseComplete()) &&
         !HasPendingSpaceProfileChange() && !regular_restore_busy_ &&
         tab_closes_.empty() && !profile_replacement_ &&
         !retiring_profile_page_ && !switching_space_;
}
std::pair<std::string, std::string> Desktop::GlobalGlanceSelection() const {
  if (!CanOpenGlobalGlanceSession())
    return {};
  const auto space = swift_workspace_->Space({}, nullptr);
  return {space.space_id, space.profile_id};
}
std::unique_ptr<Desktop::PinnedGlanceSession>
Desktop::OpenGlobalGlanceSession() {
  if (!CanOpenGlobalGlanceSession())
    return {};
  const auto space = swift_workspace_->Space({}, nullptr);
  if (!IsWorkspaceProfileAccessible(space.profile_id))
    return {};
  return OpenPinnedGlanceSessionFor(space.profile_id, false, {}, {}, {}, false,
                                    false, true);
}

bool Desktop::SubmitWebsiteCommand(const GURL& url, bool new_tab) {
  const auto core = GetWebsiteProfilesCore();
  const auto* current_profile = ProfileID(new_tab ? nullptr : active_.get());
  if (!core || !current_profile || !IsPageURL(url) || closing_ ||
      regular_restore_busy_ || HasPendingSpaceProfileChange() ||
      !swift_workspace_->SupportsBackgroundLinks() ||
      !SupportsMultipleRegularWindows())
    return false;
  const auto source = swift_workspace_->Space({}, regular_window_.get());
  const std::unique_ptr<char, decltype(core->dispose)> target(
      core->page(core->workspace,
                 regular_window_ ? regular_window_->handle.get() : nullptr,
                 url.spec().c_str(), source.space_id.c_str(),
                 source.profile_id.c_str(), nullptr, 0, nullptr, nullptr),
      core->dispose);
  if (!target || *current_profile == target.get() ||
      !IsWorkspaceProfileAccessible(target.get()))
    return false;
  const auto source_page =
      active_ ? active_->GetWeakPtr() : base::WeakPtr<content::WebContents>();
  const auto document =
      active_ ? active_->GetPrimaryMainFrame()->GetWeakDocumentPtr()
              : content::WeakDocumentPtr();
  const auto source_url = active_ ? active_->GetVisibleURL() : GURL();
  const auto source_current = base::BindRepeating(
      [](base::WeakPtr<Desktop> owner, base::WeakPtr<content::WebContents> page,
         content::WeakDocumentPtr document, GURL url) {
        return owner && owner->active_.get() == page.get() &&
               (!page || (document.AsRenderFrameHostIfValid() ==
                              page->GetPrimaryMainFrame() &&
                          page->GetVisibleURL() == url &&
                          !page->GetController().GetPendingEntry()));
      },
      weak_.GetWeakPtr(), source_page, document, source_url);
  // The popup owns input until its closing animation reports dismissal.
  website_command_ = base::BindOnce(
      [](base::WeakPtr<Desktop> owner, WorkspaceSpace source, GURL url,
         std::string target, base::RepeatingCallback<bool()> source_current) {
        if (!owner)
          return;
        const auto matches = base::BindRepeating(
            [](base::WeakPtr<Desktop> owner, const WorkspaceSpace& source,
               const GURL& url, const std::string& target,
               base::RepeatingCallback<bool()> source_current) {
              if (!source_current.Run() || !owner || !owner->swift_workspace_ ||
                  !owner->CanSwitchSpace() || owner->IsCommandBarOpen() ||
                  !owner->RegularWindowHasForeground() ||
                  !owner->IsWorkspaceProfileAccessible(target))
                return false;
              const auto current = owner->swift_workspace_->Space(
                  {}, owner->regular_window_.get());
              const auto selected = [](const WorkspaceSpace& space) {
                const auto row = std::ranges::find(
                    space.tabs, true, &WorkspaceSpace::Tab::selected);
                return row == space.tabs.end() ? std::string() : row->id;
              };
              if (current.space_id != source.space_id ||
                  current.profile_id != source.profile_id ||
                  selected(current) != selected(source))
                return false;
              const auto core = owner->GetWebsiteProfilesCore();
              if (!core)
                return false;
              const std::unique_ptr<char, decltype(core->dispose)> fresh(
                  core->page(core->workspace,
                             owner->regular_window_
                                 ? owner->regular_window_->handle.get()
                                 : nullptr,
                             url.spec().c_str(), source.space_id.c_str(),
                             source.profile_id.c_str(), nullptr, 0, nullptr,
                             nullptr),
                  core->dispose);
              return fresh && target == fresh.get();
            },
            owner, source, url, target, source_current);
        if (!matches.Run())
          return;
        owner->LoadWorkspaceProfiles(
            owner->LoadedProfile(target) ? std::vector<std::string>()
                                         : std::vector<std::string>{target},
            base::BindOnce(
                [](base::WeakPtr<Desktop> owner, WorkspaceSpace source,
                   GURL url, std::string target,
                   base::RepeatingCallback<bool()> matches, std::string error) {
                  if (!owner || !matches.Run())
                    return;
                  const auto core = owner->GetWebsiteProfilesCore();
                  auto* profile = owner->LoadedProfile(target);
                  if (!error.empty() || !profile ||
                      !profile->IsRegularProfile() ||
                      profile->IsOffTheRecord() || !core) {
                    owner->ShowRegularWindowWarning(
                        u"Website Profile",
                        u"Could not load the browsing profile. Try opening "
                        u"the address again.");
                    return;
                  }
                  const std::unique_ptr<char, decltype(core->dispose)> tab(
                      core->page(core->workspace,
                                 owner->regular_window_
                                     ? owner->regular_window_->handle.get()
                                     : nullptr,
                                 url.spec().c_str(), source.space_id.c_str(),
                                 source.profile_id.c_str(), target.c_str(), 1,
                                 nullptr, nullptr),
                      core->dispose);
                  if (!tab || !owner->SelectRegularTab(tab.get())) {
                    owner->ShowRegularWindowWarning(
                        u"Website Profile",
                        u"Could not open this page. Select its tab to "
                        u"retry.");
                  }
                },
                owner, source, url, target, matches));
      },
      weak_.GetWeakPtr(), source, url, std::string(target.get()),
      source_current);
  return true;
}

void Desktop::WebsiteCommandDismissed() {
  if (website_command_) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, std::move(website_command_));
  }
}

std::optional<WebsiteProfilesCore> Desktop::GetWebsiteProfilesCore() const {
  if (!swift_workspace_)
    return std::nullopt;
  auto result = swift_workspace_->GetWebsiteProfilesCore();
  return result.complete() ? std::optional(result) : std::nullopt;
}

std::optional<ProfileSettingsCore> Desktop::GetProfileSettingsCore() const {
  if (!swift_workspace_)
    return std::nullopt;
  auto result = swift_workspace_->GetProfileSettingsCore();
  return result.complete() ? std::optional(std::move(result)) : std::nullopt;
}

Profile* Desktop::SettingsProfileContext(const std::string& profile) const {
  auto* context =
      IsWorkspaceProfileAccessible(profile) ? LoadedProfile(profile) : nullptr;
  return context && context->IsRegularProfile() && !context->IsOffTheRecord() &&
                 !context->ShutdownStarted()
             ? context
             : nullptr;
}

void Desktop::PrepareSettingsProfile(
    std::string profile,
    base::RepeatingCallback<bool()> admitted,
    base::OnceCallback<void(std::u16string)> ready) {
  if (!GetProfileSettingsCore() || !admitted || !admitted.Run() ||
      !IsWorkspaceProfileAccessible(profile)) {
    std::move(ready).Run(u"This profile is unavailable. Select it again.");
    return;
  }
  std::vector<std::string> pending;
  if (!SettingsProfileContext(profile))
    pending.push_back(profile);
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string profile,
             base::RepeatingCallback<bool()> admitted,
             base::OnceCallback<void(std::u16string)> ready,
             std::string error) {
            if (!owner)
              return;
            std::move(ready).Run(error.empty() && admitted.Run() &&
                                         owner->SettingsProfileContext(profile)
                                     ? u""
                                     : u"This profile could not open. Select "
                                       u"another profile or reopen Settings.");
          },
          weak_.GetWeakPtr(), std::move(profile), std::move(admitted),
          std::move(ready)));
}

bool Desktop::OpenNewDocument() {
  if (!CanSwitchSpace() || !GetProfileSettingsCore() ||
      !SettingsProfileContext(space_profile_id_))
    return false;
  const auto weak = weak_.GetWeakPtr();
  OpenProfileSettingsPage(
      space_profile_id_, AVEN_PROFILE_PAGE_NEW_DOCUMENT,
      base::BindRepeating(
          [](base::WeakPtr<Desktop> owner) {
            return owner && owner->CanSwitchSpace();
          },
          weak),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::u16string error) {
            if (owner && !error.empty())
              owner->ShowRegularTabCloseError(std::move(error));
          },
          weak));
  return true;
}

void Desktop::OpenProfileSettingsPage(
    std::string profile,
    int32_t page,
    base::RepeatingCallback<bool()> admitted,
    base::OnceCallback<void(std::u16string)> done,
    std::string command_address) {
  const auto core = GetProfileSettingsCore();
  if (!core || !core->pages_complete() || !admitted || !admitted.Run() ||
      !CanSwitchSpace() ||
      !SettingsProfileContext(profile) || !PrepareSpaceSwitch()) {
    std::move(done).Run(
        u"This profile or browser action is unavailable. Try again.");
    return;
  }
  const bool catalog = !command_address.empty();
  if (catalog &&
      (!swift_workspace_->command_open_settings_ ||
       !swift_workspace_->command_settings_allowed_ ||
       !swift_workspace_->command_settings_allowed_(command_address.c_str()))) {
    std::move(done).Run(u"This command destination is unavailable.");
    return;
  }
  if (!catalog) {
    const std::unique_ptr<char, decltype(core->dispose)> address(
        core->page_url(core->workspace, profile.c_str(), page), core->dispose);
    if (address)
      command_address = address.get();
  }
  if (!GURL(command_address).is_valid()) {
    std::move(done).Run(u"This settings destination is unavailable.");
    return;
  }
  const auto source = swift_workspace_->Space({}, regular_window_.get());
  std::string selected;
  for (const auto& tab : source.tabs)
    if (tab.selected)
      selected = tab.id;
  if (source.space_id != active_space_id_ ||
      source.profile_id != space_profile_id_) {
    std::move(done).Run(u"The current Space changed. Select the action again.");
    return;
  }
  std::vector<std::string> pending;
  const auto valid = swift_workspace_->ProfileIDs();
  for (const auto& id : swift_workspace_->SearchSettingsProfiles(profile)) {
    if (!valid.contains(id) || !IsWorkspaceProfileAccessible(id)) {
      std::move(done).Run(
          u"Unlock this profile's Space before opening its settings.");
      return;
    }
    if (!LoadedProfile(id))
      pending.push_back(id);
  }
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, ProfileSettingsCore core,
             std::string profile, int32_t page, bool catalog,
             std::string address, std::string source_space,
             std::string source_profile, std::string selected,
             base::RepeatingCallback<bool()> admitted,
             base::OnceCallback<void(std::u16string)> done, std::string error) {
            if (!owner)
              return;
            if (!error.empty() || !admitted.Run() || !owner->CanSwitchSpace() ||
                !owner->SettingsProfileContext(profile)) {
              std::move(done).Run(
                  u"This profile or browser action changed. Try again.");
              return;
            }
            const auto source = owner->swift_workspace_->Space(
                {}, owner->regular_window_.get());
            std::string fresh_selected;
            for (const auto& tab : source.tabs)
              if (tab.selected)
                fresh_selected = tab.id;
            const std::unique_ptr<char, decltype(core.dispose)> fresh_address(
                catalog ? nullptr
                        : core.page_url(core.workspace, profile.c_str(), page),
                core.dispose);
            if (source.space_id != source_space || fresh_selected != selected ||
                source.profile_id != source_profile ||
                source_space != owner->active_space_id_ ||
                source_profile != owner->space_profile_id_ ||
                (!catalog &&
                 (!fresh_address || address != fresh_address.get()))) {
              std::move(done).Run(
                  u"The current profile, Space or destination changed. Select "
                  u"the action again.");
              return;
            }
            int32_t status = AVEN_WORKSPACE_INVALID;
            char* message = nullptr;
            auto* child = owner->regular_window_
                              ? owner->regular_window_->handle.get()
                              : nullptr;
            const char* tab_id = selected.empty() ? nullptr : selected.c_str();
            const std::unique_ptr<char, decltype(core.dispose)> created(
                catalog
                    ? owner->swift_workspace_->command_open_settings_(
                          core.workspace, child, source_space.c_str(), tab_id,
                          profile.c_str(), address.c_str(), &status, &message)
                    : core.open_page(core.workspace, child,
                                     source_space.c_str(), tab_id,
                                     profile.c_str(), page, &status, &message),
                core.dispose);
            const std::unique_ptr<char, decltype(core.dispose)> failure(
                message, core.dispose);
            if (status != AVEN_WORKSPACE_OK || !created) {
              std::move(done).Run(
                  failure
                      ? base::UTF8ToUTF16(failure.get())
                      : u"Could not open this profile's settings. Try again.");
              return;
            }
            const auto destination = owner->swift_workspace_->Space(
                {}, owner->regular_window_.get());
            const auto tab =
                std::ranges::find(destination.tabs, std::string(created.get()),
                                  &WorkspaceSpace::Tab::id);
            const auto needed = owner->PendingProfiles(destination);
            if (tab == destination.tabs.end() || !tab->selected ||
                tab->profile_id != profile || tab->url != GURL(address) ||
                !needed || !needed->empty()) {
              std::move(done).Run(
                  u"The page was saved but could not open. Reopen this "
                  u"profile's Space.");
              return;
            }
            owner->RestoreTab(tab->id, destination.space_id, profile,
                              tab->raw_url, tab->title, false, false);
            if (!owner)
              return;
            owner->DismissFind(false);
            if (!owner)
              return;
            owner->RestoreSpace(destination, false);
            if (!owner)
              return;
            owner->NotifyOtherWindowOfWorkspaceChange();
            std::move(done).Run({});
          },
          weak_.GetWeakPtr(), *core, std::move(profile), page, catalog,
          std::move(command_address), source.space_id, source.profile_id,
          std::move(selected), std::move(admitted), std::move(done)));
}

std::u16string Desktop::ArchiveInactiveProfileTabs() {
  const auto core = GetProfileSettingsCore();
  if (!core || !core->archive_complete() || ApplicationPrimaryOwner() != this ||
      closing_ || regular_restore_busy_ || HasPendingSpaceProfileChange())
    return {};
  struct Candidate {
    std::string id, space, profile, url;
    double visited;
  };
  std::vector<Candidate> candidates;
  const double now = base::Time::Now().InSecondsFSinceUnixEpoch();
  if (!core->archive_candidates(
          core->workspace, now, &candidates,
          [](void* sink, const char* id, const char* space, const char* profile,
             const char* url, double visited) {
            if (id && space && profile && url)
              static_cast<std::vector<Candidate>*>(sink)->push_back(
                  {id, space, profile, url, visited});
          }))
    return {};
  const auto owners = RegularWindowOwners();
  const auto primary = weak_.GetWeakPtr();
  bool changed = false, failed = false;
  for (const auto& candidate : candidates) {
    if (!primary || closing_ || HasPendingSpaceProfileChange() ||
        !IsWorkspaceProfileAccessible(candidate.profile))
      break;
    base::WeakPtr<Desktop> page_owner;
    base::WeakPtr<content::WebContents> retained;
    bool safe = true;
    for (const auto& owner : owners) {
      if (!owner)
        continue;
      if (owner->closing_ || owner->unloading_ || owner->switching_space_ ||
          owner->HasPendingTabRestore(candidate.id) ||
          owner->regular_restore_busy_ ||
          owner->HasPendingSpaceProfileChange() ||
          owner->profile_replacement_ || owner->retiring_profile_page_ ||
          !owner->tab_closes_.empty() || !owner->close_checks_.empty()) {
        safe = false;
        break;
      }
      for (const auto& page : owner->tabs_) {
        auto* state = TabState::Get(page.get());
        if (!state || state->id != candidate.id)
          continue;
        if (retained) {
          safe = false;
          break;
        }
        const auto media = state->ClearMediaFlags();
        const bool saved_placeholder =
            state->unpresented_placeholder &&
            state->saved_url == GURL(candidate.url) &&
            state->IsClearPlaceholder();
        if (!owner->IsWorkspacePageAccessible(page.get()) ||
            owner->active() == page.get() ||
            page->GetVisibility() != content::Visibility::HIDDEN ||
            page->IsBeingDestroyed() || page->IsCrashed() ||
            page->IsLoading() || page->NeedToFireBeforeUnloadOrUnloadEvents() ||
            state->close_committed ||
            (!saved_placeholder && !state->HasCurrentSavedTitle()) || !media ||
            *media != 0 ||
            (!saved_placeholder &&
             page->GetLastCommittedURL() != GURL(candidate.url)) ||
            state->space_id != candidate.space ||
            owner->LoadedProfile(candidate.profile) !=
                page->GetBrowserContext()) {
          safe = false;
          break;
        }
        page_owner = owner;
        retained = page->GetWeakPtr();
      }
      if (!safe)
        break;
    }
    if (!safe || (retained ? !page_owner->SavedTabPageAbsent(
                                 candidate.id, false, retained.get())
                           : !SavedPinPageAbsent(candidate.id)))
      continue;
    // The Core commit rechecks age, exact URL/visit/profile and all live-window
    // selections. Failed persistence never marks or closes a native page.
    char* message = nullptr;
    const auto result = core->archive_candidate(
        core->workspace, candidate.id.c_str(), candidate.space.c_str(),
        candidate.profile.c_str(), candidate.url.c_str(), candidate.visited,
        now, &message);
    const std::unique_ptr<char, decltype(core->dispose)> error(message,
                                                               core->dispose);
    if (result != AVEN_WORKSPACE_OK) {
      failed = true;
      continue;
    }
    changed = true;
    if (page_owner && retained) {
      auto* state = TabState::Get(retained.get());
      state->close_committed = true;
      page_owner->tab_closes_[retained.get()] = TabClosePhase::kUnloading;
      // No unload/beforeunload handler was present; use the normal
      // CloseContents and posted Remove cleanup rather than destroying a
      // browsing widget.
      CloseApprovedPage(retained);
    }
  }
  if (primary && changed) {
    NotifyOtherWindowOfWorkspaceChange();
    if (primary)
      Update();
  }
  return failed
             ? u"Some inactive tabs could not be archived. Aven will try again."
             : u"";
}
std::optional<ContentBlockingCore> Desktop::GetContentBlockingCore() const {
  if (!swift_workspace_)
    return std::nullopt;
  auto result = swift_workspace_->GetContentBlockingCore();
  return result.complete() ? std::optional(std::move(result)) : std::nullopt;
}

std::optional<SiteStylesCore> Desktop::GetSiteStylesCore() const {
  if (!swift_workspace_)
    return std::nullopt;
  auto result = swift_workspace_->GetSiteStylesCore();
  return result.complete() ? std::optional(std::move(result)) : std::nullopt;
}

void Desktop::ConfigureSiteStylePage(content::WebContents*,
                                     base::RepeatingCallback<bool()>) {}

bool Desktop::ApplicationRestartReady() const {
  return false;
}

void Desktop::CommitBrowserUpdateAtShutdown() {}

Desktop* Desktop::ApplicationPrimaryOwner() const {
  return parts_ ? parts_->ApplicationPrimaryOwner() : nullptr;
}

std::u16string Desktop::AddressLabel(const GURL& url) const {
  if (!url.is_valid())
    return u"Search or Enter URL…";
  const bool full = GetShowFullURL().value_or(false);
  if (swift_workspace_) {
    if (const auto label = swift_workspace_->DisplayAddress(url, full))
      return *label;
  }
  // Compatibility for older libraries and URLs Foundation cannot represent.
  if ((full || !url.has_host()) && !url.has_username() && !url.has_password())
    return base::UTF8ToUTF16(url.spec());
  return url.has_host() ? base::UTF8ToUTF16(url.host())
                        : u"Search or Enter URL…";
}

bool Desktop::SupportsNativeDownloadSettings() const {
  return SupportsSearchProviderSettings();
}

Desktop::NativeDownloadState* Desktop::NativeDownloadStateFor(
    const std::string& profile) {
  if (!SupportsNativeDownloadSettings() ||
      !swift_workspace_->ProfileIDs().contains(profile))
    return nullptr;
  auto* context = LoadedProfile(profile);
  if (!context || !context->IsRegularProfile() || context->IsOffTheRecord())
    return nullptr;
  auto& owner = primary_ ? *primary_ : *this;
  auto& state = owner.native_downloads_[profile];
  if (state && !state->MatchesProfile(context))
    return nullptr;
  if (!state)
    state = std::make_unique<NativeDownloadState>(owner.weak_.GetWeakPtr(),
                                                  profile, context);
  return state.get();
}

std::optional<Desktop::NativeDownloadSettings>
Desktop::ReadNativeDownloadSettings(const std::string& profile) {
  auto* state = NativeDownloadStateFor(profile);
  return state ? std::optional(state->Read()) : std::nullopt;
}

std::u16string Desktop::SetNativeDownloadAsk(
    const std::string& profile,
    uint64_t revision,
    bool value,
    base::RepeatingCallback<bool()> may_edit) {
  auto* state = NativeDownloadStateFor(profile);
  return state ? state->SetAsk(revision, value, std::move(may_edit))
               : u"Download settings are unavailable for this profile.";
}

void Desktop::SetNativeDownloadPath(
    std::string profile,
    uint64_t revision,
    base::FilePath path,
    base::RepeatingCallback<bool()> may_edit,
    base::OnceCallback<void(std::u16string)> done) {
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_BLOCKING},
      base::BindOnce(
          [](const base::FilePath& path) {
            return path.IsAbsolute() && base::DirectoryExists(path) &&
                   base::PathIsWritable(path);
          },
          path),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string profile,
             uint64_t revision, base::FilePath path,
             base::RepeatingCallback<bool()> may_edit,
             base::OnceCallback<void(std::u16string)> done, bool writable) {
            if (!owner)
              return;
            auto* state = owner->NativeDownloadStateFor(profile);
            std::move(done).Run(
                !writable
                    ? u"Choose an existing folder that you can save files in."
                : state
                    ? state->SetPath(revision, path, std::move(may_edit))
                    : u"Download settings are unavailable for this profile.");
          },
          weak_.GetWeakPtr(), std::move(profile), revision, path,
          std::move(may_edit), std::move(done)));
}

void Desktop::PrepareNativeDownloadProfile(
    std::string profile,
    base::RepeatingCallback<bool()> may_read,
    base::OnceCallback<void(std::u16string)> ready) {
  const auto weak = weak_.GetWeakPtr();
  if (!SupportsNativeDownloadSettings() || may_read.is_null() ||
      !may_read.Run() || !weak ||
      !swift_workspace_->ProfileIDs().contains(profile)) {
    if (weak)
      std::move(ready).Run(u"This profile is unavailable. Select it again.");
    return;
  }
  std::vector<std::string> pending;
  if (!LoadedProfile(profile))
    pending.push_back(profile);
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string profile,
             base::RepeatingCallback<bool()> may_read,
             base::OnceCallback<void(std::u16string)> ready,
             std::string load_error) {
            if (!owner)
              return;
            if (!load_error.empty() || !may_read.Run() || !owner ||
                !owner->ReadNativeDownloadSettings(profile)) {
              if (owner)
                std::move(ready).Run(
                    u"This profile could not open. Try again.");
              return;
            }
            std::move(ready).Run({});
          },
          weak, std::move(profile), std::move(may_read), std::move(ready)));
}

bool Desktop::SupportsNativeSearchSettings() const {
  return SupportsSearchProviderSettings() &&
         swift_workspace_->SupportsNativeSearch();
}

Desktop::NativeSearchState* Desktop::NativeSearchStateFor(
    const std::string& profile) {
  if (!SupportsNativeSearchSettings() || !IsWorkspaceProfileAccessible(profile))
    return nullptr;
  const auto profiles = swift_workspace_->CreateProfiles(space_profile_id_);
  if (std::ranges::find(profiles, profile, &PinnedCreateProfile::id) ==
      profiles.end()) {
    return nullptr;
  }
  auto* context = LoadedProfile(profile);
  if (!context || !context->IsRegularProfile() || context->IsOffTheRecord())
    return nullptr;
  auto& owner = primary_ ? *primary_ : *this;
  auto& state = owner.native_search_[profile];
  if (state && !state->MatchesProfile(context))
    return nullptr;
  if (!state) {
    state = std::make_unique<NativeSearchState>(owner.weak_.GetWeakPtr(),
                                                profile, context);
  }
  return state.get();
}

std::optional<Desktop::NativeSearchSettings> Desktop::ReadNativeSearchSettings(
    const std::string& profile) {
  auto* state = NativeSearchStateFor(profile);
  return state ? std::optional(state->Read()) : std::nullopt;
}

std::u16string Desktop::SetNativeSearchEngine(
    const std::string& profile,
    uint64_t revision,
    const std::u16string& keyword,
    base::RepeatingCallback<bool()> may_edit) {
  auto* state = NativeSearchStateFor(profile);
  return state ? state->SetEngine(revision, keyword, std::move(may_edit))
               : u"Search settings are unavailable for this profile.";
}

std::u16string Desktop::SetNativeSearchSuggestions(
    const std::string& profile,
    uint64_t revision,
    bool value,
    base::RepeatingCallback<bool()> may_edit) {
  auto* state = NativeSearchStateFor(profile);
  return state ? state->SetSuggestions(revision, value, std::move(may_edit))
               : u"Search settings are unavailable for this profile.";
}

std::u16string Desktop::RetryNativeSearchMirror(
    const std::string& profile,
    uint64_t revision,
    base::RepeatingCallback<bool()> may_edit) {
  auto* state = NativeSearchStateFor(profile);
  return state ? state->RetryMirror(revision, std::move(may_edit))
               : u"Search settings are unavailable for this profile.";
}

void Desktop::PrepareNativeSearchProfile(
    std::string profile,
    base::RepeatingCallback<bool()> may_read,
    base::OnceCallback<void(std::u16string)> ready) {
  const auto weak = weak_.GetWeakPtr();
  if (!SupportsNativeSearchSettings() || may_read.is_null() ||
      !may_read.Run() || !weak ||
      !swift_workspace_->ProfileIDs().contains(profile)) {
    if (weak)
      std::move(ready).Run(u"This profile is unavailable. Select it again.");
    return;
  }
  std::vector<std::string> pending;
  if (!LoadedProfile(profile))
    pending.push_back(profile);
  LoadWorkspaceProfiles(
      std::move(pending),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, std::string profile,
             base::RepeatingCallback<bool()> may_read,
             base::OnceCallback<void(std::u16string)> ready,
             std::string load_error) {
            if (!owner)
              return;
            if (!load_error.empty() || !may_read.Run() || !owner ||
                !owner->ReadNativeSearchSettings(profile)) {
              if (owner)
                std::move(ready).Run(
                    u"This profile could not open. Try again.");
              return;
            }
            std::move(ready).Run({});
          },
          weak, std::move(profile), std::move(may_read), std::move(ready)));
}

bool Desktop::CanManageNativeSearchSettings() const {
  return CanSwitchSpace();
}

void Desktop::OpenNativeSearchSettings(
    std::string profile,
    uint64_t revision,
    base::RepeatingCallback<bool()> may_edit,
    base::OnceCallback<void(std::u16string)> done) {
  const auto weak = weak_.GetWeakPtr();
  auto current = ReadNativeSearchSettings(profile);
  if (!current || !current->loaded || current->revision != revision ||
      !CanSwitchSpace() || may_edit.is_null() || !may_edit.Run() || !weak ||
      !PrepareSpaceSwitch() || !weak) {
    if (weak)
      std::move(done).Run(u"Search settings changed. Select the action again.");
    return;
  }
  const auto source = swift_workspace_->Space({}, regular_window_.get());
  std::string selected;
  for (const auto& tab : source.tabs) {
    if (tab.selected)
      selected = tab.id;
  }
  if (source.space_id != active_space_id_ ||
      source.profile_id != space_profile_id_) {
    std::move(done).Run(u"The current Space changed. Select the action again.");
    return;
  }
  std::vector<std::string> pending;
  const auto valid_profiles = swift_workspace_->ProfileIDs();
  for (const auto& id : swift_workspace_->SearchSettingsProfiles(profile)) {
    if (!valid_profiles.contains(id)) {
      std::move(done).Run(u"This profile is unavailable. Select it again.");
      return;
    }
    if (!LoadedProfile(id))
      pending.push_back(id);
  }
  LoadWorkspaceProfiles(std::move(pending),
                        base::BindOnce(&Desktop::FinishNativeSearchSettings,
                                       weak, std::move(profile), revision,
                                       source.space_id, std::move(selected),
                                       std::move(may_edit), std::move(done)));
}

void Desktop::FinishNativeSearchSettings(
    std::string profile,
    uint64_t revision,
    std::string source_space,
    std::string source_tab,
    base::RepeatingCallback<bool()> may_edit,
    base::OnceCallback<void(std::u16string)> done,
    std::string load_error) {
  const auto weak = weak_.GetWeakPtr();
  const auto current = ReadNativeSearchSettings(profile);
  if (!load_error.empty() || !current || !current->loaded ||
      current->revision != revision || !CanSwitchSpace() || !may_edit.Run() ||
      !weak || !CanSwitchSpace()) {
    if (weak)
      std::move(done).Run(u"Search settings changed. Select the action again.");
    return;
  }
  const auto fresh = ReadNativeSearchSettings(profile);
  const auto source = swift_workspace_->Space({}, regular_window_.get());
  std::string selected;
  for (const auto& tab : source.tabs) {
    if (tab.selected)
      selected = tab.id;
  }
  if (!fresh || fresh->revision != revision ||
      source.space_id != source_space || selected != source_tab ||
      source_space != active_space_id_ ||
      source.profile_id != space_profile_id_) {
    std::move(done).Run(u"The current Space changed. Select the action again.");
    return;
  }
  auto [tab, error] = swift_workspace_->OpenSearchSettings(
      source_space, source_tab, profile, regular_window_.get());
  if (tab.empty()) {
    std::move(done).Run(std::move(error));
    return;
  }
  const auto destination = swift_workspace_->Space({}, regular_window_.get());
  const auto created =
      std::ranges::find(destination.tabs, tab, &WorkspaceSpace::Tab::id);
  const auto needed = PendingProfiles(destination);
  if (created == destination.tabs.end() || !created->selected ||
      created->profile_id != profile ||
      created->url != GURL(kProfileSearchSettingsURL) || !needed ||
      !needed->empty()) {
    std::move(done).Run(
        u"Search settings were saved, but the page could not open.");
    return;
  }
  RestoreTab(created->id, destination.space_id, profile, created->raw_url,
             created->title, false, false);
  if (!weak)
    return;
  DismissFind(false);
  if (!weak)
    return;
  RestoreSpace(destination, false);
  if (!weak)
    return;
  NotifyOtherWindowOfWorkspaceChange();
  std::move(done).Run({});
}

bool Desktop::SupportsSearchProviderSettings() const {
  if (!swift_workspace_ || (!owned_swift_workspace_ && !IsRegularChild()) ||
      (IsRegularChild() && !regular_window_) || !CanTraversePageFocus() ||
      !swift_workspace_->SupportsSearchProviderSettings())
    return false;
  const auto current = swift_workspace_->Space({}, regular_window_.get());
  return !current.space_id.empty() && current.space_id == active_space_id_ &&
         current.profile_id == space_profile_id_ &&
         LoadedProfile(current.profile_id);
}

std::optional<Desktop::SearchProviderSettings>
Desktop::ReadSearchProviderSettings(const char* requested_profile) const {
  if (!SupportsSearchProviderSettings())
    return std::nullopt;
  SearchProviderSettings result;
  result.profile_id = requested_profile ? requested_profile : space_profile_id_;
  result.profiles = swift_workspace_->CreateProfiles(space_profile_id_);
  if (std::ranges::find(result.profiles, result.profile_id,
                        &PinnedCreateProfile::id) == result.profiles.end())
    return std::nullopt;
  auto providers = swift_workspace_->SearchProviders(result.profile_id);
  if (!providers)
    return std::nullopt;
  result.providers = std::move(*providers);
  return result;
}

std::optional<Desktop::SearchProviderDraft> Desktop::ValidateSearchProvider(
    const std::string& profile,
    const std::string& name,
    const std::string& query_url) const {
  return SupportsSearchProviderSettings()
             ? swift_workspace_->ValidateSearchProvider(profile, name,
                                                        query_url)
             : std::nullopt;
}

std::u16string Desktop::AddSearchProvider(const std::string& profile,
                                          const std::string& name,
                                          const std::string& query_url) {
  if (!SupportsSearchProviderSettings())
    return u"Search provider settings are unavailable.";
  auto error = swift_workspace_->AddSearchProvider(profile, name, query_url);
  if (error.empty())
    NotifyOtherWindowOfWorkspaceChange();
  return error;
}

std::u16string Desktop::RemoveSearchProvider(const std::string& profile,
                                             const std::string& provider) {
  if (!SupportsSearchProviderSettings())
    return u"Search provider settings are unavailable.";
  auto error = swift_workspace_->RemoveSearchProvider(profile, provider);
  if (error.empty())
    NotifyOtherWindowOfWorkspaceChange();
  return error;
}

#endif

bool Desktop::SupportsPageActionPresentation() const {
  return swift_workspace_ && swift_workspace_->SupportsPageActionPresentation();
}

std::optional<DesktopPageActionPresentation> Desktop::PresentPageActions(
    const GURL& url,
    int32_t security,
    double zoom_factor,
    bool has_certificate) const {
  return swift_workspace_ ? swift_workspace_->PresentPageActions(
                                url, security, zoom_factor, has_certificate)
                          : std::nullopt;
}

bool Desktop::SetSidebarVisible(bool visible) {
  return !closing_ && (IsRegularChild() || !swift_workspace_ ||
                       swift_workspace_
                           ->Apply(AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE, {},
                                   visible ? "true" : "false")
                           .has_value());
}

bool Desktop::SetSidebarOnRight(bool right, std::u16string* save_error) {
  return !closing_ &&
         (IsRegularChild() || !swift_workspace_ ||
          swift_workspace_
              ->Apply(AVEN_WORKSPACE_SET_SIDEBAR_POSITION, {},
                      right ? "right" : "left", {}, nullptr, {}, save_error)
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
#if BUILDFLAG(IS_WIN)
  if (ApplicationQuitPending())
    return false;
#endif
  return !HasPendingSpaceProfileChange() && !regular_restore_busy_ &&
         SupportsSpaceSwitching() && !closing_ &&
         tab_closes_.empty() && !profile_replacement_ && !IsCommandBarOpen() &&
         !javascript_dialogs::AppModalDialogQueue::GetInstance()
              ->HasActiveDialog();
}

void Desktop::SelectSpace(std::string id, bool focus_page) {
#if BUILDFLAG(IS_WIN)
  if (IsDetachedWindow())
    return;
#endif
  const bool was_accessible = IsWorkspaceSpaceAccessible(id);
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
                     std::move(id), focus_page, was_accessible));
}

void Desktop::FinishSpaceSwitch(const std::string& id,
                                bool focus_page,
                                bool was_accessible,
                                std::string error) {
  switching_space_ = false;
  if (space_switch_canceled_ || !CanSwitchSpace() ||
      (was_accessible && !IsWorkspaceSpaceAccessible(id)) ||
      swift_workspace_->Space({}, regular_window_.get()).space_id !=
          active_space_id_) {
    return;
  }
  auto space = swift_workspace_->Space(id, regular_window_.get());
  const auto pending = PendingProfiles(space);
  if (error.empty() && (!pending || !pending->empty()))
    error = "Could not open all browser profiles for this Space.";
  if (error.empty()
      && IsWorkspaceProfileAccessible(space.profile_id)
  ) {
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
  if ((IsRegularChild() && !SupportsMultipleRegularWindows()) ||
      !SupportsSpaceSwitching() || !alt)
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
  auto [id, focus] = swift_workspace_->ResolveSpaceShortcut(
      kind, ordinal, regular_window_.get());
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

void Desktop::RestoreTabs(bool focus_page) {
  if (!swift_workspace_)
    return;
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  auto pending = PendingProfiles(space);
  if (pending && !pending->empty()) {
    // Manager actions can select a Space whose profiles have not opened yet.
    LoadWorkspaceProfiles(
        std::move(*pending),
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner, std::string id,
               std::string profile, bool focus_page, std::string error) {
              if (!owner || owner->closing_ || !owner->swift_workspace_)
                return;
              const auto current = owner->swift_workspace_->Space(
                  {}, owner->regular_window_.get());
              if (current.space_id != id || current.profile_id != profile)
                return;
              const auto pending = owner->PendingProfiles(current);
              if (!error.empty() || !pending || !pending->empty()) {
                chrome::ShowWarningMessageBoxAsync(
                    nullptr, u"Aven",
                    u"The Space was saved, but its browser profile could not "
                    u"open. Select the Space to try again.");
                return;
              }
              owner->RestoreSpace(
                  current, focus_page && owner->CanFocusAfterSpaceSwitch());
            },
            weak_.GetWeakPtr(), space.space_id, space.profile_id, focus_page));
    return;
  }
  RestoreSpace(space, focus_page);
}

void Desktop::RestoreSpace(const WorkspaceSpace& space, bool focus_page) {
  if (regular_restore_busy_ && !presenting_regular_restore_)
    return;
  const auto owner = weak_.GetWeakPtr();
  active_space_id_ = space.space_id;
  space_profile_id_ = space.profile_id;
  active_ = nullptr;
  if (!IsWorkspaceProfileAccessible(space.profile_id)) {
    SpaceChanged();
    Update();
    return;
  }
  std::map<std::string_view, content::WebContents*> live;
  for (const auto& page : tabs_) {
    const auto* state = TabState::Get(page.get());
    if (state->space_id == space.space_id)
      live.emplace(state->id, page.get());
  }
  for (const auto& tab : space.tabs) {
    auto page = live.find(tab.id);
    if (page == live.end()) {
      if ((!IsRegularChild() || SupportsMultipleRegularWindows()) &&
          !TabInOtherWindow(tab.id)) {
        RestoreTab(tab.id, space.space_id, tab.profile_id, tab.raw_url,
                   tab.title, tab.selected, tab.pending_web_navigation);
        if (!owner)
          return;
      }
    } else if (tab.selected) {
      active_ = page->second;
    }
  }
  SpaceChanged();
  if (!owner)
    return;
  FocusActive(focus_page);
}

void Desktop::RestoreTab(const std::string& id,
                         const std::string& space_id,
                         const std::string& profile_id,
                         const std::string& raw_url,
                         const std::u16string& title,
                         bool selected,
                         bool pending_web_navigation,
                         base::RepeatingCallback<bool()> can_restore) {
#if BUILDFLAG(IS_WIN)
  if (HasPendingTabRestore(id))
    return;
#endif
  const auto owner = weak_.GetWeakPtr();
  // Bind against the exact workspace value. GURL may add a slash or
  // normalize escapes, so its serialization cannot identify the saved row.
  const GURL url(raw_url);
  bool restored_blank = false;
  const auto current = [&] {
    if (!owner || closing_ || !swift_workspace_ || OwnsTab(id) ||
        TabInOtherWindow(id))
      return false;
    const auto space = swift_workspace_->Space(space_id, regular_window_.get());
    const auto saved =
        std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
    if (!owner || space.space_id != space_id || saved == space.tabs.end() ||
        saved->profile_id != profile_id || saved->raw_url != raw_url ||
        saved->pending_web_navigation != pending_web_navigation ||
        (selected && (active_space_id_ != space_id || !saved->selected)))
      return false;
    if (swift_workspace_->SupportsBackgroundLinks() &&
        SupportsMultipleRegularWindows()) {
      const auto owners = RegularWindowOwners();
      const auto host = RegularPageHost(id, owners, false);
      if (!host || *host < -1 ||
          (*host >= 0 && (static_cast<size_t>(*host) >= owners.size() ||
                          owners[*host].get() != this)))
        return false;
    }
#if BUILDFLAG(IS_WIN)
    restored_blank = SupportsRendererTabAdoption() &&
                     swift_workspace_->IsRendererBlankTab(space, *saved);
#endif
    return true;
  };
  if (!current())
    return;
  std::string creation_profile = profile_id;
#if BUILDFLAG(IS_WIN)
  const bool resolve_binding =
      IsPageURL(url) && swift_workspace_->SupportsRestoredPageProfile();
  if (resolve_binding) {
    creation_profile = swift_workspace_->RestoredPageProfile(
        id, space_id, profile_id, raw_url, regular_window_.get());
    if (creation_profile.empty())
      return;
    if (!LoadedProfile(creation_profile)) {
      if (!restoring_tab_ids_.insert(id).second)
        return;
      LoadWorkspaceProfiles(
          {creation_profile},
          base::BindOnce(
              [](base::WeakPtr<Desktop> owner, std::string id,
                 std::string space, std::string profile, std::string raw_url,
                 std::u16string title, bool pending, std::string expected,
                 base::RepeatingCallback<bool()> can_restore,
                 std::string error) {
                if (!owner)
                  return;
                owner->restoring_tab_ids_.erase(id);
                if (owner->closing_ || !error.empty() ||
                    !owner->swift_workspace_ ||
                    owner->active_space_id_ != space ||
                    owner->swift_workspace_->RestoredPageProfile(
                        id, space, profile, raw_url,
                        owner->regular_window_.get()) != expected)
                  return;
                const auto current = owner->swift_workspace_->Space(
                    space, owner->regular_window_.get());
                const auto saved = std::ranges::find(current.tabs, id,
                                                     &WorkspaceSpace::Tab::id);
                if (saved == current.tabs.end())
                  return;
                owner->RestoreTab(id, space, profile, raw_url, title,
                                  saved->selected, pending,
                                  std::move(can_restore));
                if (owner) {
                  owner->FocusActive(owner->CanFocusAfterSpaceSwitch());
                  owner->Update();
                }
              },
              owner, id, space_id, profile_id, raw_url, title,
              pending_web_navigation, creation_profile, can_restore));
      return;
    }
  }
#endif
  auto* profile = LoadedProfile(creation_profile);
  if (!profile || !current())
    return;
#if BUILDFLAG(IS_WIN)
  if (!restoring_tab_ids_.insert(id).second)
    return;
  DCHECK(HasPendingTabRestore(id));
  base::ScopedClosureRunner release_restore(base::BindOnce(
      [](base::WeakPtr<Desktop> owner, std::string id) {
        if (owner) {
          const auto erased = owner->restoring_tab_ids_.erase(id);
          DCHECK_EQ(erased, 1u);
        }
      },
      owner, id));
#endif
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  if (!page || !current() || (can_restore && !can_restore.Run()) || !owner ||
      !current())
    return;
  if (restored_blank &&
      (!profile->IsRegularProfile() || profile->IsOffTheRecord()))
    return;
#if BUILDFLAG(IS_WIN)
  if (resolve_binding &&
      swift_workspace_->RestoredPageProfile(
          id, space_id, profile_id, raw_url, regular_window_.get(),
          creation_profile.c_str()) != creation_profile)
    return;
#endif
  // A different profile must not inherit the prior profile's page title.
  const auto restored_title =
      creation_profile == profile_id ? title : base::UTF8ToUTF16(url.host());
  auto* contents = page.get();
#if BUILDFLAG(IS_WIN)
  DCHECK(restoring_tab_ids_.contains(id));
#endif
  Add(std::move(page), selected, id, space_id, true);

  auto* state = TabState::Get(contents);
  state->renderer_adopted = restored_blank;
  state->unpresented_placeholder = true;
  if (pending_web_navigation) {
    state->saved_url = url;
    state->saved_title = restored_title;
    state->pending_web_navigation = true;
    return;
  }

  // Preserve the row and its identity even if the saved address is unusable.
  const bool can_load = CanNavigate(url, contents);
  const GURL address = can_load ? url : GURL("about:blank");
  auto entry = content::NavigationEntry::Create();
  entry->SetURL(address);
  entry->SetTitle(restored_title);
  std::vector<std::unique_ptr<content::NavigationEntry>> entries;
  entries.push_back(std::move(entry));
  state->saved_url = address;
  state->saved_title = restored_title;
  // A rebuilt blank has only this new local entry, never retained web intent.
  state->load_saved_url = can_load || restored_blank;
  contents->GetController().Restore(0, content::RestoreType::kRestored,
                                    &entries);
}

bool Desktop::CanNavigate(const GURL& url, content::WebContents* page) const {
#if BUILDFLAG(IS_WIN)
  if (page && !IsWorkspacePageAccessible(page))
    return false;
#endif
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

bool Desktop::SupportsPendingWebNavigation() const {
#if BUILDFLAG(IS_WIN)
  if (swift_workspace_ && swift_workspace_->SupportsBackgroundLinks() &&
      (!IsRegularChild() ||
       (regular_window_ && SupportsMultipleRegularWindows())))
    return true;
#endif
  return SupportsProfileReplacement();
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
#if BUILDFLAG(IS_WIN)
  if (profile_replacement_ && profile_replacement_->renderer_source) {
    PrepareRendererProfileReplacement(navigation_id);
    return;
  }
#endif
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
#if BUILDFLAG(IS_WIN)
  if (profile_replacement_ && profile_replacement_->renderer_source) {
    FinishRendererProfileReplacement(navigation_id, approved);
    return;
  }
#endif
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
                                          old->space_id, true);
  state->saved_url = route->destination;
  state->pending_web_navigation = true;
  replacement_page->SetUserData(&kNavigationCheckKey, std::move(state));
  InitializeRegularPageFavicon(replacement_page);
  replacement_page->SetDelegate(this);
  if (active_ == page)
    active_ = replacement_page;
  retiring_profile_page_ = std::move(*slot);
  *slot = std::move(replacement);
  FocusActive(false);
  if (active_ == replacement_page && CanFocusAfterSpaceSwitch())
    replacement_page->Focus();
  CloseApprovedPage(page->GetWeakPtr());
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
  if (state->attempted_pending_load || !SupportsPendingWebNavigation() ||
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
  if (closing_ || !SupportsPendingWebNavigation() || !profile ||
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
  if (!profile || !SupportsPendingWebNavigation())
    return;
  const auto& title = page->GetTitle();
  if (swift_workspace_->AcknowledgeReplacement(
          state->id, state->space_id, *profile, state->saved_url,
          state->committed_profile_url, title, regular_window_.get())) {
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
    return swift_workspace_->Resolve(text, new_tab, regular_window_.get(),
                                     const_cast<Desktop*>(this));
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
                  std::string space_id,
                  bool observed_from_creation) {
  if (swift_workspace_) {
    CHECK(!id.empty());
    CHECK(!space_id.empty());
    if (regular_window_)
      regular_window_->tab_ids.insert(id);
    page->SetUserData(
        &kNavigationCheckKey,
        std::make_unique<TabState>(
            weak_.GetWeakPtr(), page.get(), CanRankCommands(), std::move(id),
            std::move(space_id), observed_from_creation));
  }
  InitializeRegularPageFavicon(page.get());
  page->SetDelegate(this);
  if (activate || (!swift_workspace_ && !active_))
    active_ = page.get();
  tabs_.push_back(std::move(page));
}

bool Desktop::TransferRegularPagesTo(
    Desktop& target,
    const std::vector<base::WeakPtr<content::WebContents>>& pages) {
  if (&target == this || pages.empty())
    return false;
  const auto source = weak_.GetWeakPtr();
  const auto destination = target.weak_.GetWeakPtr();
  struct Record {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    base::WeakPtr<TabState> state;
    std::string id;
    size_t index;
  };
  std::vector<Record> records;
  std::set<std::string> ids;
  for (const auto& page : pages) {
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    auto* state = page ? TabState::Get(page.get()) : nullptr;
    const auto slot = std::ranges::find(
        tabs_, page.get(), &std::unique_ptr<content::WebContents>::get);
    if (!state || !frame || slot == tabs_.end() ||
        !ids.insert(state->id).second)
      return false;
    records.push_back({page, frame->GetWeakDocumentPtr(), state->GetWeakPtr(),
                       state->id, static_cast<size_t>(slot - tabs_.begin())});
  }
  std::ranges::sort(records, {}, &Record::index);
  const auto current_documents = [&](Desktop* owner) {
    return std::ranges::all_of(records, [&](const auto& record) {
      return record.page && record.state && !record.page->IsBeingDestroyed() &&
             !record.page->IsCrashed() && record.page->GetDelegate() == owner &&
             TabState::Get(record.page.get()) == record.state.get() &&
             record.page->GetPrimaryMainFrame() ==
                 record.document.AsRenderFrameHostIfValid();
    });
  };
  const auto can_transfer = [&] {
    if (!source || !destination || !current_documents(source.get()) ||
        source->swift_workspace_ != destination->swift_workspace_ ||
        !source->tab_closes_.empty() || !source->QuickViews().empty() ||
        destination->quick_view_ || source->profile_replacement_ ||
        source->retiring_profile_page_ || source->switching_space_ ||
        source->unloading_ || source->checking_page_ ||
        !source->close_checks_.empty() ||
        !destination->CanTraversePageFocus() ||
        !source->PrepareRegularTabHost() ||
        !destination->PrepareRegularTabHost() ||
        !destination->RegularBrowsingContainerAvailable())
      return false;
    const auto snapshot = destination->swift_workspace_->Space(
        {}, destination->regular_window_.get());
    const auto owners = source->RegularWindowOwners();
    return std::ranges::all_of(records, [&](const auto& record) {
      const auto* profile = source->ProfileID(record.page.get());
      const auto tab =
          std::ranges::find(snapshot.tabs, record.id, &WorkspaceSpace::Tab::id);
      const auto host = source->RegularPageHost(record.id, owners);
      return !destination->OwnsTab(record.id) && profile &&
             destination->LoadedProfile(*profile) ==
                 record.page->GetBrowserContext() &&
             tab != snapshot.tabs.end() && tab->profile_id == *profile &&
             host && *host >= 0 && static_cast<size_t>(*host) < owners.size() &&
             owners[*host].get() == destination.get() &&
             !record.state->close_committed &&
             !record.state->child_close_lease &&
             !record.state->selected_close_document &&
             !record.page->GetController().GetPendingEntry();
    });
  };
  if (!can_transfer())
    return false;
  const auto old_active =
      active_ ? active_->GetWeakPtr() : base::WeakPtr<content::WebContents>();
  if (find_ && std::ranges::any_of(records, [&](const auto& record) {
        return record.page.get() == find_->web_contents();
      }))
    DismissFind(false);
  if (active_ && ids.contains(TabState::Get(active_)->id))
    active_ = nullptr;
  Update();
  if (!can_transfer()) {
    if (source) {
      source->active_ = old_active.get();
      source->Update();
    }
    return false;
  }
  for (const auto& record : records) {
    const auto slot = std::ranges::find(
        tabs_, record.page.get(), &std::unique_ptr<content::WebContents>::get);
    CHECK(slot != tabs_.end());
    if (regular_window_)
      regular_window_->tab_ids.erase(record.id);
    if (target.regular_window_)
      target.regular_window_->tab_ids.insert(record.id);
    target.tabs_.push_back(std::move(*slot));
    tabs_.erase(slot);
    record.state->SetOwner(destination);
    record.page->SetDelegate(destination.get());
  }
  const auto snapshot =
      target.swift_workspace_->Space({}, target.regular_window_.get());
  for (const auto& record : records) {
    const auto selected =
        std::ranges::find(snapshot.tabs, record.id, &WorkspaceSpace::Tab::id);
    if (selected != snapshot.tabs.end() && selected->selected)
      target.active_ = record.page.get();
  }
  target.Update();
  if (source && destination && current_documents(destination.get()) &&
      destination->PrepareRegularTabHost() &&
      std::ranges::all_of(records, [&](const auto& record) {
        const auto owners = source->RegularWindowOwners();
        const auto host = source->RegularPageHost(record.id, owners);
        return host && *host >= 0 &&
               static_cast<size_t>(*host) < owners.size() &&
               owners[*host].get() == destination.get() &&
               destination->RegularPageMounted(record.page.get());
      })) {
    source->Update();
    return true;
  }
  if (!source || !destination)
    return false;
  // Remove every new host before remounting the old owner. This also preserves
  // a complete Split when a late native layout/callback refuses one pane.
  target.active_ = nullptr;
  target.Update();
  if (!source || !destination)
    return false;
  for (const auto& record : records) {
    if (!record.page || !record.state ||
        TabState::Get(record.page.get()) != record.state.get())
      continue;
    const auto moved =
        std::ranges::find(target.tabs_, record.page.get(),
                          &std::unique_ptr<content::WebContents>::get);
    if (moved == target.tabs_.end())
      continue;
    tabs_.insert(tabs_.begin() + std::min(record.index, tabs_.size()),
                 std::move(*moved));
    target.tabs_.erase(moved);
    if (target.regular_window_)
      target.regular_window_->tab_ids.erase(record.id);
    if (regular_window_)
      regular_window_->tab_ids.insert(record.id);
    record.state->SetOwner(source);
    record.page->SetDelegate(source.get());
  }
  target.RestoreSpace(
      target.swift_workspace_->Space({}, target.regular_window_.get()), false);
  RestoreSpace(swift_workspace_->Space({}, regular_window_.get()), false);
  return false;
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
#if BUILDFLAG(IS_WIN)
  const auto destination = target.weak_.GetWeakPtr();
  const auto original = page->GetWeakPtr();
  const auto id = state->id;
#endif
  Update();
#if BUILDFLAG(IS_WIN)
  if (!destination || !original ||
      original->GetDelegate() != destination.get() || !destination->OwnsTab(id))
    return;
  if (select)
    destination->active_ = original.get();
  destination->Update();
  if (destination && !original && destination->active_ == page)
    destination->active_ = nullptr;
#else
  if (select)
    target.active_ = page;
  target.Update();
#endif
}

#if BUILDFLAG(IS_WIN)
bool Desktop::OpenPickedFile(const base::FilePath& path,
                             const std::string& space,
                             const std::string& profile) {
  if (closing_ || !swift_workspace_ || HasPendingSpaceProfileChange() ||
      regular_restore_busy_ || !tab_closes_.empty() || IsDetachedWindow() ||
      space != active_space_id_ || profile != space_profile_id_ ||
      !IsWorkspaceSpaceAccessible(space) ||
      !IsWorkspaceProfileAccessible(profile))
    return false;
  const auto url = net::FilePathToFileURL(path);
  if (!IsPickedFileURL(url))
    return false;
  auto* page = CreateTab(url, true, /*picked_file=*/true);
  if (!page || page != active())
    return false;
  const auto owner = weak_.GetWeakPtr();
  auto retained = page->GetWeakPtr();
  DismissFind(false);
  if (!owner || !retained || retained.get() != active() ||
      !CanNavigate(url, retained.get()))
    return false;
  retained->GetController().LoadURL(url, content::Referrer(),
                                    ui::PAGE_TRANSITION_TYPED, {});
  if (owner && retained && retained.get() == active() &&
      IsWorkspacePageAccessible(retained.get()))
    retained->Focus();
  return true;
}
#endif

content::WebContents* Desktop::CreateTab(const GURL& url,
                                         bool activate,
                                         bool picked_file) {
  auto* profile = NewTabProfile();
  if (!profile || (!picked_file && !CanNavigate(url, nullptr)))
    return nullptr;
  std::string id;
  if (swift_workspace_) {
    auto created = swift_workspace_->Apply(
        picked_file ? AVEN_WORKSPACE_OPEN_PICKED_FILE : AVEN_WORKSPACE_ADD_TAB,
        regular_window_ || picked_file ? active_space_id_ : "", url.spec(),
        picked_file ? space_profile_id_ : "", regular_window_.get(),
        space_profile_id_);
    if (!created || created->empty())
      return nullptr;
    id = std::move(*created);
    if (regular_window_)
      regular_window_->tab_ids.insert(id);
  }
  auto page =
      content::WebContents::Create(content::WebContents::CreateParams(profile));
  auto* contents = page.get();
  Add(std::move(page), activate, std::move(id), active_space_id_, true);
  if (picked_file && swift_workspace_)
    TabState::Get(contents)->saved_url = url;
  Update();
  NotifyOtherWindowOfWorkspaceChange();
  return contents;
}

bool Desktop::Submit(const GURL& url, bool new_tab) {
  if (HasPendingSpaceProfileChange() || regular_restore_busy_ || closing_ ||
      (IsRegularChild() && !tab_closes_.empty()))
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
  if (page && !closing_ && SelectPage(page.get())) {
#if BUILDFLAG(IS_WIN)
    ArmPendingWebNavigationRetry(page, false);
#endif
    FocusActive();
  }
}

bool Desktop::CanSelectSavedRegularTab(
    const std::string& id,
    bool* in_other_window,
    std::optional<bool> expected_pinned,
    std::optional<SavedRegularTab>* saved) const {
  if (saved)
    saved->reset();
  if (in_other_window)
    *in_other_window = false;
#if BUILDFLAG(IS_WIN)
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SupportsBackgroundLinks() ||
      !SupportsMultipleRegularWindows() ||
      (IsRegularChild() && !regular_window_) || OwnsTab(id) ||
      TabInOtherWindow(id))
    return false;
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (space.space_id != active_space_id_ || tab == space.tabs.end() ||
      (expected_pinned && tab->pinned != *expected_pinned) ||
      (tab->pinned && !swift_workspace_->SupportsTabPlacement()))
    return false;
  const bool blank = SupportsRendererTabAdoption() &&
                     swift_workspace_->IsRendererBlankTab(space, *tab);
  if ((!blank && !IsPageURL(tab->url) && !IsPickedFileURL(tab->url)) ||
      !swift_workspace_->ProfileIDs().contains(tab->profile_id) ||
      (!blank && !swift_workspace_->CanNavigate(tab->url, tab->profile_id, id,
                                                regular_window_.get())))
    return false;
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  const bool grouped = std::ranges::any_of(groups, [&](const auto& group) {
    return std::ranges::find(group.panes, id) != group.panes.end();
  });
  // Only a verified sleeping split member can use saved-row restoration.
  // During RestoreTab the current owner already holds its own restore marker.
  if (!complete || (grouped && !SavedPinPageAbsent(id, true)))
    return false;
  const auto owners = RegularWindowOwners();
  const auto host = RegularPageHost(id, owners, false);
  if (!host || *host < -1 ||
      (*host >= 0 && static_cast<size_t>(*host) >= owners.size()))
    return false;
  const bool elsewhere = *host >= 0 && owners[*host].get() != this;
  if (in_other_window)
    *in_other_window = elsewhere;
  if (saved && !elsewhere && !tab->pinned && !tab->pending_web_navigation)
    *saved = SavedRegularTab{space.space_id, id, tab->profile_id, tab->raw_url};
  return !elsewhere;
#else
  return false;
#endif
}

#if BUILDFLAG(IS_WIN)
bool Desktop::CloseSplitPane(base::WeakPtr<content::WebContents> page,
                             content::WeakDocumentPtr document) {
  const auto* frame = document.AsRenderFrameHostIfValid();
  if (!page || !frame || page->GetPrimaryMainFrame() != frame ||
      page->GetController().GetPendingEntry() ||
      !CanCloseSidebarTab(page.get()) ||
      !IsWorkspacePageAccessible(page.get()) || !swift_workspace_ ||
      !swift_workspace_->SupportsTabClose())
    return false;
  const auto* profile = ProfileID(page.get());
  const auto* state = TabState::Get(page.get());
  if (!profile || !state || state->space_id != active_space_id_)
    return false;
  // A tile need not be selected. Use the workspace close lease, which binds
  // the split membership, profile, URL and document until consent returns.
  const auto owner = weak_.GetWeakPtr();
  CloseWorkspaceTab(
      state->id, state->space_id, *profile, std::nullopt,
      base::BindRepeating(
          [](base::WeakPtr<Desktop> owner,
             base::WeakPtr<content::WebContents> page,
             content::WeakDocumentPtr expected) {
            const auto* frame = expected.AsRenderFrameHostIfValid();
            return owner && page && frame &&
                   page->GetPrimaryMainFrame() == frame &&
                   !page->GetController().GetPendingEntry() &&
                   owner->CanCloseSidebarTab(page.get()) &&
                   owner->IsWorkspacePageAccessible(page.get());
          },
          owner, page, document),
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner, bool closed, std::u16string error) {
            if (owner && !closed && !error.empty())
              owner->ShowRegularTabCloseError(std::move(error));
          },
          owner));
  return true;
}

void Desktop::CloseSavedRegularTab(const SavedRegularTab& expected) {
  std::optional<SavedRegularTab> current;
  if (!CanSwitchSpace() || !RegularWindowHasForeground() ||
      !CanTraversePageFocus() || !RegularBrowsingContainerAvailable() ||
      !CanSelectSavedRegularTab(expected.id, nullptr, false, &current) ||
      current != expected || !swift_workspace_->SupportsTabClose() ||
      !SavedTabPageAbsent(expected.id, false, nullptr))
    return;

  // The workspace can assign this row to our window before a page exists.
  // Only the absence of a document in every owner permits a metadata close.
  const auto owner = weak_.GetWeakPtr();
  const auto operation = base::Uuid::GenerateRandomV4().AsLowercaseString();
  auto [token, error] = swift_workspace_->BeginTabClose(regular_window_.get(),
                                                        expected.id, operation);
  if (!token.empty()) {
    const bool approved = SavedTabPageAbsent(expected.id, false, nullptr);
    error = swift_workspace_->FinishTabClose(regular_window_.get(), expected.id,
                                             operation, token, approved);
    if (!approved)
      return;
  }
  if (!owner)
    return;
  if (!error.empty()) {
    ShowRegularTabCloseError(std::move(error));
    return;
  }
  NotifyOtherWindowOfWorkspaceChange();
  if (owner && active_space_id_ == expected.space) {
    if (!active_)
      RestoreSpace(swift_workspace_->Space({}, regular_window_.get()), false);
    if (owner)
      Update();
  }
}
#endif

bool Desktop::MatchesSavedRegularTabSelection(const WorkspaceSpace& expected,
                                              const std::string& id) const {
  if (closing_ || !swift_workspace_ ||
      !swift_workspace_->SupportsBackgroundLinks() ||
      !SupportsMultipleRegularWindows() ||
      (IsRegularChild() && !regular_window_) ||
      expected.space_id != active_space_id_)
    return false;
  const auto current = swift_workspace_->Space({}, regular_window_.get());
  const auto tab =
      std::ranges::find(current.tabs, id, &WorkspaceSpace::Tab::id);
  const auto before =
      std::ranges::find(expected.tabs, id, &WorkspaceSpace::Tab::id);
  if (current.space_id != expected.space_id || tab == current.tabs.end() ||
      before == expected.tabs.end() || !tab->selected ||
      tab->raw_url != before->raw_url ||
      tab->profile_id != before->profile_id ||
      tab->pending_web_navigation != before->pending_web_navigation)
    return false;
  const auto owners = RegularWindowOwners();
  const auto host = RegularPageHost(id, owners, false);
  return host && *host >= 0 && static_cast<size_t>(*host) < owners.size() &&
         owners[*host].get() == this && !TabInOtherWindow(id);
}

void Desktop::FinishSavedRegularTabSelection(WorkspaceSpace expected,
                                             std::string id,
                                             std::string load_error) {
  if (!MatchesSavedRegularTabSelection(expected, id) ||
      !CanSelectSavedRegularTab(id))
    return;
  if (!load_error.empty()) {
    ShowRegularWindowWarning(u"Tab",
                             u"Could not load this tab. Select it to retry.");
    return;
  }
  const auto tab =
      std::ranges::find(expected.tabs, id, &WorkspaceSpace::Tab::id);
  const auto owner = weak_.GetWeakPtr();
  if (!LoadedProfile(tab->profile_id))
    return;
  RestoreTab(id, expected.space_id, tab->profile_id, tab->raw_url, tab->title,
             true, tab->pending_web_navigation,
             base::BindRepeating(
                 [](base::WeakPtr<Desktop> owner,
                    const WorkspaceSpace& expected, const std::string& id) {
                   return owner &&
                          owner->MatchesSavedRegularTabSelection(expected,
                                                                 id) &&
                          owner->CanSelectSavedRegularTab(id);
                 },
                 owner, expected, id));
  if (!owner || !MatchesSavedRegularTabSelection(expected, id))
    return;
  if (!active_ || TabState::Get(active_)->id != id) {
    ShowRegularWindowWarning(
        u"Tab", u"Could not prepare this tab. Select it to retry.");
    return;
  }
#if BUILDFLAG(IS_WIN)
  ArmPendingWebNavigationRetry(active_->GetWeakPtr(), false);
#endif
  // An asynchronous completion may present the selected page, never take focus.
  FocusActive(false);
}

bool Desktop::SelectRegularTab(const std::string& id) {
  if (!SupportsMultipleRegularWindows() || !CanSwitchSpace() ||
      !CanFocusAfterSpaceSwitch() || !RegularBrowsingContainerAvailable())
    return false;
  const auto space = swift_workspace_->Space({}, regular_window_.get());
#if BUILDFLAG(IS_WIN)
  const bool saved = CanSelectSavedRegularTab(id);
  if (swift_workspace_->SupportsBackgroundLinks() && !OwnsTab(id) &&
      !TabInOtherWindow(id) && !saved)
    return false;
#endif
  if (space.space_id != active_space_id_ ||
      std::ranges::none_of(space.tabs,
                           [&](const auto& tab) { return tab.id == id; }) ||
      !swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, id,
                                regular_window_.get()))
    return false;
#if BUILDFLAG(IS_WIN)
  if (saved) {
    const auto owner = weak_.GetWeakPtr();
    const auto expected = swift_workspace_->Space({}, regular_window_.get());
    const auto tab =
        std::ranges::find(expected.tabs, id, &WorkspaceSpace::Tab::id);
    if (tab == expected.tabs.end() || !tab->selected)
      return false;
    const auto profile = tab->profile_id;
    active_ = nullptr;
    FocusActive(false);
    if (!owner)
      return true;
    NotifyOtherWindowOfWorkspaceChange();
    if (!MatchesSavedRegularTabSelection(expected, id))
      return true;
    if (LoadedProfile(profile)) {
      FinishSavedRegularTabSelection(expected, id, {});
      if (owner && MatchesSavedRegularTabSelection(expected, id) && active_ &&
          TabState::Get(active_)->id == id && CanFocusAfterSpaceSwitch())
        FocusActive(true);
    } else {
      LoadWorkspaceProfiles(
          {profile}, base::BindOnce(&Desktop::FinishSavedRegularTabSelection,
                                    owner, expected, id));
    }
    return true;
  }
#endif
  RestoreSpace(swift_workspace_->Space({}, regular_window_.get()), false);
  if (!active_ || TabState::Get(active_)->id != id)
    return false;
#if BUILDFLAG(IS_WIN)
  ArmPendingWebNavigationRetry(active_->GetWeakPtr(), false);
#endif
  FocusActive(true);
  NotifyOtherWindowOfWorkspaceChange();
  return true;
}

std::string Desktop::SidebarPageTabID(content::WebContents* page) const {
  if (!page || page->GetDelegate() != this || !InActiveSpace(page))
    return {};
  const auto* state = TabState::Get(page);
  return state ? state->id : std::string();
}

bool Desktop::SupportsDuplicateTab() const {
  return swift_workspace_ && swift_workspace_->SupportsDuplicateTab() &&
         (!IsRegularChild() || SupportsMultipleRegularWindows());
}

bool Desktop::CanDuplicateSidebarTab(const std::string& space,
                                     const std::string& id) const {
  return SupportsDuplicateTab() && space == active_space_id_ &&
         !switching_space_ && !retiring_profile_page_ && CanSwitchSpace() &&
         !swift_workspace_
              ->DuplicateTab(space, id, AVEN_DUPLICATE_TAB_PREPARE, {}, {},
                             regular_window_.get())
              .first.empty();
}

void Desktop::DuplicateSidebarTab(
    std::string space,
    std::string id,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> done) {
  if (!CanDuplicateSidebarTab(space, id) || !can_activate.Run()) {
    std::move(done).Run(u"This tab is no longer available. Select it again.");
    return;
  }
  auto [address, profile] = swift_workspace_->DuplicateTab(
      space, id, AVEN_DUPLICATE_TAB_PREPARE, {}, {}, regular_window_.get());
  const GURL url(address);
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  if (!IsPageURL(url) || WorkspaceProfilePath(root, profile).empty()) {
    std::move(done).Run(
        u"The tab's address or browser profile is unavailable.");
    return;
  }
  const std::vector<std::string> pending =
      LoadedProfile(profile) ? std::vector<std::string>()
                             : std::vector<std::string>{profile};
  LoadWorkspaceProfiles(
      pending,
      base::BindOnce(&Desktop::FinishDuplicateSidebarTab, weak_.GetWeakPtr(),
                     std::move(space), std::move(id), url, std::move(address),
                     std::move(profile), std::move(can_activate),
                     std::move(done)));
}

void Desktop::FinishDuplicateSidebarTab(
    std::string space,
    std::string id,
    GURL address,
    std::string prepared_address,
    std::string profile,
    base::RepeatingCallback<bool()> can_activate,
    base::OnceCallback<void(std::u16string)> done,
    std::string load_error) {
  if (!load_error.empty() || !CanDuplicateSidebarTab(space, id) ||
      !can_activate.Run() ||
      swift_workspace_->DuplicateTab(space, id, AVEN_DUPLICATE_TAB_PREPARE, {},
                                     {}, regular_window_.get()) !=
          std::pair(prepared_address, profile)) {
    std::move(done).Run(
        load_error.empty()
            ? u"This tab is no longer available. Select it again."
            : base::UTF8ToUTF16(load_error));
    return;
  }
  auto* context = LoadedProfile(profile);
  if (!context || !context->IsRegularProfile() || context->IsOffTheRecord()) {
    std::move(done).Run(u"The browser profile is unavailable. Try again.");
    return;
  }
  content::WebContents::CreateParams params(context);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  if (!page || !can_activate.Run()) {
    std::move(done).Run(u"Could not prepare the duplicate page. Try again.");
    return;
  }
  std::u16string error;
  auto [copy, resolved_profile] = swift_workspace_->DuplicateTab(
      space, id, AVEN_DUPLICATE_TAB_COMMIT, prepared_address, profile,
      regular_window_.get(), &error);
  if (copy.empty()) {
    std::move(done).Run(std::move(error));
    return;
  }
  const auto snapshot = swift_workspace_->Space({}, regular_window_.get());
  const auto tab =
      std::ranges::find(snapshot.tabs, copy, &WorkspaceSpace::Tab::id);
  CHECK(tab != snapshot.tabs.end());
  CHECK_EQ(resolved_profile, profile);
  CHECK_EQ(tab->profile_id, profile);
  CHECK_EQ(tab->url, address);
  auto* contents = page.get();
  if (regular_window_)
    regular_window_->tab_ids.insert(copy);
  Add(std::move(page), false, copy, space, true);
  auto* state = TabState::Get(contents);
  state->saved_url = address;
  state->saved_title = tab->title;
  state->load_saved_url = true;
  state->unpresented_placeholder = true;
  auto entry = content::NavigationEntry::Create();
  entry->SetURL(address);
  entry->SetTitle(tab->title);
  std::vector<std::unique_ptr<content::NavigationEntry>> entries;
  entries.push_back(std::move(entry));
  contents->GetController().Restore(0, content::RestoreType::kRestored,
                                    &entries);
  DismissFind(false);
  RestoreSpace(snapshot, false);
  if (can_activate.Run())
    FocusActive(true);
  const auto owner = weak_.GetWeakPtr();
  NotifyOtherWindowOfWorkspaceChange();
  std::move(done).Run({});
  if (owner)
    ShowCreatedTabToast(space, copy, true);
}

bool Desktop::CanReorderOrdinarySidebarTab(content::WebContents* page) const {
  if ((IsRegularChild() && !IsDetachedWindow() && !SupportsMultipleRegularWindows()) || !page ||
      page->GetDelegate() != this || switching_space_ ||
      retiring_profile_page_ || !CanSwitchSpace() ||
      !swift_workspace_->SupportsOrdinaryTabReorder()) {
    return false;
  }
  const auto* state = TabState::Get(page);
  return state && state->space_id == active_space_id_ &&
         !state->pending_web_navigation && !state->close_committed;
}

#if BUILDFLAG(IS_WIN)
Desktop::SidebarDragPageState Desktop::GetSidebarDragPageState(
    content::WebContents* page) const {
  if (!page || page->GetDelegate() != this || page->IsBeingDestroyed())
    return SidebarDragPageState::kUnavailable;
  const auto* state = TabState::Get(page);
  if (!state || state->pending_web_navigation || state->close_committed ||
      state->save_error || page->GetController().GetPendingEntry())
    return SidebarDragPageState::kUnavailable;
  return state->unpresented_placeholder ? SidebarDragPageState::kPlaceholder
                                        : SidebarDragPageState::kLive;
}
#endif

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
      after, regular_window_.get());
  if (error.empty()) {
    Update();
    NotifyOtherWindowOfWorkspaceChange();
  }
  return error;
}

bool Desktop::PlaceSidebarTabBeside(const std::string& space,
                                    const std::string& id,
                                    const std::string& profile,
                                    const std::string& anchor,
                                    const std::string& anchor_profile,
                                    bool after,
                                    bool folder_header,
                                    bool commit,
                                    std::u16string* error) {
  const auto current = TabPlacementProfile(space, id);
  if (!current || *current != profile)
    return false;
  if (folder_header) {
    const auto folders = SidebarPlacementFolders(space, id);
    if (!anchor_profile.empty() || !folders ||
        std::ranges::none_of(*folders, [&](const auto& folder) {
          return folder.first == anchor;
        }))
      return false;
  } else {
    const auto target = TabPlacementProfile(space, anchor);
    if (!target || *target != anchor_profile)
      return false;
  }
  const auto owner = weak_.GetWeakPtr();
  if (!swift_workspace_->PlaceTabBeside(space, id, anchor, after, folder_header,
                                        regular_window_.get(), commit, error))
    return false;
  if (commit && owner) {
    Update();
    if (owner)
      NotifyOtherWindowOfWorkspaceChange();
  }
  return true;
}

bool Desktop::SupportsTabPlacement() const {
  return swift_workspace_ && swift_workspace_->SupportsTabPlacement() &&
         swift_workspace_->SupportsBackgroundLinks() &&
         (!IsRegularChild() || SupportsMultipleRegularWindows());
}

std::optional<std::vector<std::pair<std::string, std::u16string>>>
Desktop::SidebarPlacementFolders(const std::string& space,
                                 const std::string& id) const {
  if (!TabPlacementProfile(space, id))
    return std::nullopt;
  return swift_workspace_->PlacementFolders(space, regular_window_.get());
}

std::optional<std::string> Desktop::TabPlacementProfile(
    const std::string& space_id,
    const std::string& id) const {
  if (!SupportsTabPlacement() || space_id.empty() || id.empty() ||
      space_id != active_space_id_ || !CanTraversePageFocus() ||
      !RegularWindowHasForeground())
    return std::nullopt;
  const auto space = swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (space.space_id != space_id || tab == space.tabs.end() ||
      tab->profile_id.empty())
    return std::nullopt;
  const auto valid_pages = [&](const Desktop& owner) {
    for (const auto& page : owner.tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || state->id != id)
        continue;
      const auto* profile = owner.ProfileID(page.get());
      if (owner.swift_workspace_ != swift_workspace_ || owner.closing_ ||
          page.get() == owner.retiring_profile_page_.get() ||
          page->GetDelegate() != &owner || page->IsBeingDestroyed() ||
          state->space_id != space_id || state->close_committed ||
          state->save_error || owner.tab_closes_.contains(page.get()) ||
          !profile || *profile != tab->profile_id ||
          owner.LoadedProfile(*profile) != page->GetBrowserContext())
        return false;
    }
    return true;
  };
  if (!valid_pages(*this))
    return std::nullopt;
  for (const auto& owner : RegularWindowOwners()) {
    if (owner && owner.get() != this && !valid_pages(*owner))
      return std::nullopt;
  }
  return tab->profile_id;
}

bool Desktop::PlaceSidebarTab(const std::string& space,
                              const std::string& id,
                              const std::string& profile,
                              SidebarTabPlacement placement,
                              const std::string& folder,
                              bool commit,
                              std::u16string* error) {
#if BUILDFLAG(IS_WIN)
  if (IsDetachedWindow() && placement != SidebarTabPlacement::kTabs)
    return false;
#endif
  const auto current = TabPlacementProfile(space, id);
  if (!current || *current != profile)
    return false;
  const auto owner = weak_.GetWeakPtr();
  if (!swift_workspace_->PlaceTab(space, id, profile, placement, folder,
                                  regular_window_.get(), commit, error))
    return false;
  if (commit && owner) {
    Update();
    if (owner)
      NotifyOtherWindowOfWorkspaceChange();
  }
  return true;
}

bool Desktop::CanChangeSidebarPin(content::WebContents* page) const {
#if BUILDFLAG(IS_WIN)
  if (IsDetachedWindow())
    return false;
#endif
  return (!IsRegularChild() || SupportsMultipleRegularWindows()) &&
         CanUseSidebarPage(page);
}

bool Desktop::CanUseSidebarPage(content::WebContents* page) const {
  if (!page || page->GetDelegate() != this || switching_space_ ||
      retiring_profile_page_ || !CanSwitchSpace() || !InActiveSpace(page)) {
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
    SidebarEntry::Kind expected_kind,
    bool expected_essential) {
  using Kind = SidebarEntry::Kind;
  if (space_id.empty() || space_id != active_space_id_ ||
      !CanChangeSidebarPin(page.get()) ||
      (expected_kind != Kind::kTab && expected_kind != Kind::kPin &&
       expected_kind != Kind::kFolderTab)) {
    return std::nullopt;
  }
  const auto& id = TabState::Get(page.get())->id;
  const auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
  if (sidebar.space_id != space_id)
    return std::nullopt;
  if (expected_essential) {
    if (expected_kind != Kind::kPin ||
        std::ranges::count(sidebar.essentials, id, &EssentialTab::id) != 1 ||
        std::ranges::any_of(sidebar.entries, [&](const auto& row) {
          return row.IsTab() && row.id == id;
        })) {
      return std::nullopt;
    }
    const auto expected_profile = TabPlacementProfile(space_id, id);
    const auto* profile = ProfileID(page.get());
    if (!expected_profile || !profile || *profile != *expected_profile)
      return std::nullopt;
  } else {
    const auto entry =
        std::ranges::find_if(sidebar.entries, [&](const auto& row) {
          return row.kind == expected_kind && row.id == id;
        });
    if (entry == sidebar.entries.end() || entry->kind != expected_kind)
      return std::nullopt;
    if (IsRegularChild()) {
      const auto* profile = ProfileID(page.get());
      if (!profile || *profile != entry->profile_id)
        return std::nullopt;
    }
  }
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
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

std::optional<Desktop::SidebarMetadataTarget> Desktop::CaptureSidebarMetadata(
    const std::string& space_id,
    const std::string& id,
    SidebarEntry::Kind kind,
    bool essential) {
  const auto profile = TabPlacementProfile(space_id, id);
  if (!profile || !swift_workspace_->ProfileIDs().contains(*profile))
    return std::nullopt;
  const auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
  const auto space = swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  using Kind = SidebarEntry::Kind;
  if ((kind != Kind::kTab && kind != Kind::kPin && kind != Kind::kFolderTab) ||
      (essential && kind != Kind::kPin))
    return std::nullopt;
  const auto ordinary_row =
      std::ranges::find(sidebar.entries, id, &SidebarEntry::id);
  const auto essential_count =
      std::ranges::count(sidebar.essentials, id, &EssentialTab::id);
  const auto ordinary_count = std::ranges::count_if(
      sidebar.entries,
      [&](const auto& row) { return row.IsTab() && row.id == id; });
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  if (sidebar.space_id != space_id || space.space_id != space_id ||
      tab == space.tabs.end() || tab->pinned != (kind != Kind::kTab) ||
      tab->profile_id != *profile ||
      std::ranges::count(space.tabs, id, &WorkspaceSpace::Tab::id) != 1 ||
      (essential ? essential_count != 1 || ordinary_count != 0
                 : essential_count != 0 || ordinary_count != 1 ||
                       ordinary_row == sidebar.entries.end() ||
                       ordinary_row->kind != kind ||
                       ordinary_row->profile_id != *profile) ||
      !complete || std::ranges::any_of(groups, [&](const auto& group) {
        return std::ranges::contains(group.panes, id);
      })) {
    return std::nullopt;
  }
  SidebarMetadataTarget target;
  target.kind = kind;
  target.essential = essential;
  if (kind == Kind::kFolderTab) {
    for (auto row = sidebar.entries.begin(); row != ordinary_row; ++row) {
      if (row->kind == Kind::kFolder)
        target.folder = row->id;
    }
    if (target.folder.empty())
      return std::nullopt;
  }
  target.space = space_id;
  target.id = id;
  target.profile = *profile;
  target.raw_url = tab->raw_url;
  target.title = tab->title;
  target.pending_web_navigation = tab->pending_web_navigation;
  size_t claims = 0, pages = 0;
  const auto inspect = [&](Desktop& owner) {
    if (owner.swift_workspace_ != swift_workspace_)
      return true;
    claims += owner.OwnsTab(id);
    for (const auto& page : owner.tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || state->id != id)
        continue;
      if (++pages != 1 || !owner.OwnsTab(id) || owner.closing_ ||
          owner.HasPendingSpaceProfileChange() || owner.profile_replacement_ ||
          owner.switching_space_ || owner.retiring_profile_page_ ||
          page->IsBeingDestroyed() || page->GetDelegate() != &owner ||
          state->space_id != space_id || state->child_close_lease ||
          state->cross_pin_close || state->selected_close_document ||
          owner.tab_closes_.contains(page.get())) {
        return false;
      }
      target.had_page = true;
      target.page_owner = owner.weak_.GetWeakPtr();
      target.page = page->GetWeakPtr();
      auto* frame = page->GetPrimaryMainFrame();
      if (frame && frame->IsRenderFrameLive()) {
        target.had_document = true;
        target.document = frame->GetWeakDocumentPtr();
      }
      if (const auto* entry = page->GetController().GetLastCommittedEntry())
        target.entry = entry->GetUniqueID();
    }
    return true;
  };
  if (!inspect(*this))
    return std::nullopt;
  for (const auto& owner : RegularWindowOwners()) {
    if (owner && owner.get() != this && !inspect(*owner))
      return std::nullopt;
  }
  if (claims > 1 || pages > claims || (claims && !pages))
    return std::nullopt;
  return target;
}

bool Desktop::MatchesSidebarMetadata(const SidebarMetadataTarget& expected) {
  if ((expected.had_page && (!expected.page_owner || !expected.page)) ||
      (expected.had_document && !expected.document.AsRenderFrameHostIfValid()))
    return false;
  const auto current = CaptureSidebarMetadata(
      expected.space, expected.id, expected.kind, expected.essential);
  return current && current->kind == expected.kind &&
         current->essential == expected.essential &&
         current->folder == expected.folder &&
         current->profile == expected.profile &&
         current->raw_url == expected.raw_url &&
         current->title == expected.title &&
         current->pending_web_navigation == expected.pending_web_navigation &&
         current->had_page == expected.had_page &&
         current->had_document == expected.had_document &&
         current->page_owner.get() == expected.page_owner.get() &&
         current->page.get() == expected.page.get() &&
         current->document.AsRenderFrameHostIfValid() ==
             expected.document.AsRenderFrameHostIfValid() &&
         current->entry == expected.entry;
}

std::optional<std::u16string> Desktop::RenameSidebarMetadata(
    const SidebarMetadataTarget& expected,
    std::u16string_view draft) {
  if (!MatchesSidebarMetadata(expected))
    return std::nullopt;
  const auto title = base::TrimWhitespace(draft, base::TRIM_ALL);
  if (title.empty() || title == expected.title)
    return std::u16string();
  const auto owner = weak_.GetWeakPtr();
  std::u16string error;
  if (!swift_workspace_->Apply(AVEN_WORKSPACE_RENAME_TAB, expected.id,
                               base::UTF16ToUTF8(title), {}, nullptr, {},
                               &error)) {
    return u"Could not rename the tab. " + error;
  }
  if (!owner)
    return std::nullopt;
  Update();
  if (owner)
    NotifyOtherWindowOfWorkspaceChange();
  return std::u16string();
}

std::optional<std::u16string> Desktop::ChangeSidebarMetadataPin(
    const SidebarMetadataTarget& expected) {
  if (!MatchesSidebarMetadata(expected))
    return std::nullopt;
  const bool pin = expected.kind == SidebarEntry::Kind::kTab;
  std::u16string error;
  if (!PlaceSidebarTab(
          expected.space, expected.id, expected.profile,
          pin ? SidebarTabPlacement::kPins : SidebarTabPlacement::kTabs, {},
          true, &error)) {
    return (pin ? u"Could not pin the tab. " : u"Could not remove the pin. ") +
           error;
  }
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

#if BUILDFLAG(IS_WIN)
bool Desktop::SupportsSidebarFolders() const {
  return swift_workspace_ && swift_workspace_->SupportsFolders() &&
         SupportsMultipleRegularWindows() &&
         (!IsRegularChild() || regular_window_);
}

std::optional<Desktop::SidebarFolderSnapshot> Desktop::ReadSidebarFolder(
    const std::string& space,
    const std::string& folder, bool manager) const {
  if (!SupportsSidebarFolders() || (!manager && space != active_space_id_) ||
      !CanTraversePageFocus() || !CanSwitchSpace())
    return std::nullopt;
  const auto current = swift_workspace_->Space(manager ? space : "", regular_window_.get());
  if (current.space_id != space || (!manager && current.profile_id != space_profile_id_) ||
      !IsWorkspaceSpaceAccessible(space))
    return std::nullopt;
  auto result = swift_workspace_->Folder(space, current.profile_id, folder,
                                         regular_window_.get(), manager);
  if (!result)
    return std::nullopt;
  std::map<std::string, const WorkspaceSpace::Tab*> tabs;
  for (const auto& tab : current.tabs) {
    if (!tabs.emplace(tab.id, &tab).second)
      return std::nullopt;
    if (tab.selected) {
      if (!result->selected.empty())
        return std::nullopt;
      result->selected = tab.id;
    }
  }
  for (const auto& member : result->members) {
    const auto found = tabs.find(member.id);
    if (found == tabs.end())
      return std::nullopt;
    const auto& tab = *found->second;
    if (tab.profile_id != member.profile || tab.raw_url != member.raw_url ||
        !tab.pinned ||
        tab.selected != !!(member.flags & AVEN_WORKSPACE_SELECTED) ||
        tab.pending_web_navigation !=
            !!(member.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION))
      return std::nullopt;
  }
  return result;
}

PinnedFolderEditResult Desktop::EditSidebarFolder(
    const SidebarFolderSnapshot& expected,
    PinnedFolderEdit operation,
    std::u16string_view value) {
  using Result = PinnedFolderEditResult;
  const auto current = ReadSidebarFolder(expected.space, expected.id);
  if (!current || *current != expected)
    return Result::kStale;
  std::string text;
  if (!base::UTF16ToUTF8(value.data(), value.size(), &text) ||
      text.contains('\0') ||
      (operation == PinnedFolderEdit::kRename &&
       base::TrimWhitespace(value, base::TRIM_ALL).empty()) ||
      (operation == PinnedFolderEdit::kIcon && text.empty()) ||
      (operation == PinnedFolderEdit::kRemoveKeepPins && !text.empty()) ||
      (operation != PinnedFolderEdit::kRename &&
       operation != PinnedFolderEdit::kIcon &&
       operation != PinnedFolderEdit::kRemoveKeepPins))
    return Result::kInvalidValue;
  const auto owner = weak_.GetWeakPtr();
  const int32_t status = swift_workspace_->EditFolder(expected, operation, text,
                                                      regular_window_.get());
  if (status != AVEN_WORKSPACE_OK) {
    const auto after = ReadSidebarFolder(expected.space, expected.id);
    if (!after || *after != expected)
      return Result::kStale;
    if (status == AVEN_WORKSPACE_INVALID)
      return Result::kInvalidValue;
    return status == AVEN_WORKSPACE_IO_ERROR ? Result::kRetry : Result::kStale;
  }
  Update();
  if (owner)
    NotifyOtherWindowOfWorkspaceChange();
  return Result::kDone;
}

std::optional<Desktop::SidebarFolderPage> Desktop::CaptureSidebarFolderPage(
    const SidebarFolderSnapshot& snapshot,
    const SidebarFolderMember& member) const {
  if (clear_tabs_ || !tab_closes_.empty() ||
      (!snapshot.manager && !RegularBrowsingContainerAvailable()))
    return std::nullopt;
  SidebarFolderPage result;
  if (snapshot.manager) {
    std::vector<base::WeakPtr<const Desktop>> owners;
    for (const auto& owner : RegularWindowOwners())
      owners.push_back(owner);
    if (!parts_)
      owners.push_back(weak_.GetWeakPtr());
    for (const auto& owner : owners) {
      if (!owner || owner->swift_workspace_.get() != swift_workspace_.get())
        continue;
      for (const auto& page : owner->tabs_) {
        const auto* state = TabState::Get(page.get());
        if (!state || state->id != member.id)
          continue;
        const auto* profile = owner->ProfileID(page.get());
        if (result.page || !profile || *profile != member.profile ||
            state->space_id != snapshot.space ||
            !owner->IsWorkspacePageAccessible(page.get()) ||
            state->saved_url != GURL(member.raw_url) ||
            state->close_committed || state->workspace_close ||
            state->child_close_lease ||
            state->pending_web_navigation !=
                !!(member.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION))
          return std::nullopt;
        result.page = page->GetWeakPtr();
        result.had_page = true;
        if (auto* frame = page->GetPrimaryMainFrame())
          result.document = frame->GetWeakDocumentPtr();
        if (const auto* entry = page->GetController().GetLastCommittedEntry())
          result.entry = entry->GetUniqueID();
      }
    }
    return !result.page && !SavedPinPageAbsent(member.id)
               ? std::nullopt
               : std::optional(result);
  }
  for (const auto& page : tabs_) {
    const auto* state = TabState::Get(page.get());
    if (!state || state->id != member.id)
      continue;
    const auto* profile = ProfileID(page.get());
    auto* frame = page->GetPrimaryMainFrame();
    if (result.page || !frame || !profile || *profile != member.profile ||
        LoadedProfile(*profile) != page->GetBrowserContext() ||
        state->space_id != snapshot.space ||
        state->saved_url != GURL(member.raw_url) ||
        state->pending_web_navigation !=
            !!(member.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) ||
        (state->unpresented_placeholder && !state->pending_web_navigation &&
         (!page->GetController().GetLastCommittedEntry() ||
          page->GetController().GetLastCommittedEntry()->GetURL() !=
              state->saved_url)) ||
        state->workspace_close || state->child_close_lease ||
        state->cross_pin_close || state->selected_close_document ||
        state->close_committed || page->IsBeingDestroyed() ||
        page->IsCrashed() || !SavedTabPageAbsent(member.id, false, page.get()))
      return std::nullopt;
    result.page = page->GetWeakPtr();
    result.had_page = true;
    result.document = frame->GetWeakDocumentPtr();
    if (const auto* entry = page->GetController().GetLastCommittedEntry())
      result.entry = entry->GetUniqueID();
  }
  if (!result.page && !SavedPinPageAbsent(member.id))
    return std::nullopt;
  return result;
}

std::optional<Desktop::SidebarFolderSelection>
Desktop::CaptureSidebarFolderSelection(const SidebarFolderSnapshot& expected,
                                       const std::string& id) const {
  const auto current = ReadSidebarFolder(expected.space, expected.id);
  if (!current || *current != expected)
    return std::nullopt;
  const auto member =
      std::ranges::find(current->members, id, &SidebarFolderMember::id);
  if (member == current->members.end() ||
      (member->flags & AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION) ||
      !swift_workspace_->CanNavigate(GURL(member->raw_url), member->profile, id,
                                     regular_window_.get()))
    return std::nullopt;
  auto source = CaptureSidebarFolderPage(*current, *member);
  if (!source)
    return std::nullopt;
  return SidebarFolderSelection{*current, *member, std::move(*source)};
}

bool Desktop::MatchesSidebarFolderSelection(
    const SidebarFolderSelection& expected) const {
  if (expected.source.had_page &&
      (!expected.source.page ||
       !expected.source.document.AsRenderFrameHostIfValid()))
    return false;
  const auto current =
      CaptureSidebarFolderSelection(expected.folder, expected.member.id);
  return current && current->member == expected.member &&
         current->source.had_page == expected.source.had_page &&
         current->source.page.get() == expected.source.page.get() &&
         current->source.document.AsRenderFrameHostIfValid() ==
             expected.source.document.AsRenderFrameHostIfValid() &&
         current->source.entry == expected.source.entry;
}

bool Desktop::MatchesSelectedSidebarFolderMember(
    const SidebarFolderSelection& expected,
    bool restoring_here) const {
  const auto current =
      ReadSidebarFolder(expected.folder.space, expected.folder.id);
  if (!current || current->profile != expected.folder.profile ||
      current->selected != expected.member.id || clear_tabs_ ||
      !tab_closes_.empty() || !RegularBrowsingContainerAvailable())
    return false;
  const auto member = std::ranges::find(current->members, expected.member.id,
                                        &SidebarFolderMember::id);
  if (member == current->members.end() ||
      member->raw_url != expected.member.raw_url ||
      member->profile != expected.member.profile ||
      !(member->flags & AVEN_WORKSPACE_SELECTED) ||
      (member->flags & AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION))
    return false;
  content::WebContents* source = nullptr;
  for (const auto& page : tabs_) {
    const auto* state = TabState::Get(page.get());
    if (!state || state->id != member->id)
      continue;
    const auto* profile = ProfileID(page.get());
    if (source || !profile || *profile != member->profile ||
        LoadedProfile(*profile) != page->GetBrowserContext() ||
        state->space_id != current->space ||
        state->saved_url != GURL(member->raw_url) ||
        state->pending_web_navigation !=
            !!(member->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) ||
        (state->unpresented_placeholder && !state->pending_web_navigation &&
         (!page->GetController().GetLastCommittedEntry() ||
          page->GetController().GetLastCommittedEntry()->GetURL() !=
              state->saved_url)) ||
        state->workspace_close || state->child_close_lease ||
        state->cross_pin_close || state->selected_close_document ||
        state->close_committed || page->IsBeingDestroyed() || page->IsCrashed())
      return false;
    source = page.get();
  }
  return source ? SavedTabPageAbsent(member->id, false, source)
                : SavedPinPageAbsent(member->id, restoring_here);
}

bool Desktop::SelectSidebarFolderMember(
    SidebarFolderSelection expected,
    base::RepeatingCallback<bool()> can_activate,
    base::RepeatingCallback<bool()> can_present,
    base::OnceClosure selected,
    base::OnceClosure done) {
  const auto owner = weak_.GetWeakPtr();
  if (!can_activate || !can_present || !selected || !can_activate.Run() ||
      !owner || !MatchesSidebarFolderSelection(expected))
    return false;
  const auto profile = expected.member.profile;
  LoadWorkspaceProfiles(
      LoadedProfile(profile) ? std::vector<std::string>()
                             : std::vector<std::string>{profile},
      base::BindOnce(&Desktop::FinishSidebarFolderSelection, weak_.GetWeakPtr(),
                     std::move(expected), std::move(can_activate),
                     std::move(can_present), std::move(selected),
                     std::move(done)));
  return true;
}

void Desktop::FinishSidebarFolderSelection(
    SidebarFolderSelection expected,
    base::RepeatingCallback<bool()> can_activate,
    base::RepeatingCallback<bool()> can_present,
    base::OnceClosure selected,
    base::OnceClosure done,
    std::string load_error) {
  base::ScopedClosureRunner complete(std::move(done));
  const auto owner = weak_.GetWeakPtr();
  if (!can_activate.Run() || !owner || !MatchesSidebarFolderSelection(expected))
    return;
  auto* profile = LoadedProfile(expected.member.profile);
  if (!load_error.empty() || !profile || !profile->IsRegularProfile() ||
      profile->IsOffTheRecord()) {
    ShowRegularWindowWarning(u"Tab",
                             u"Could not load this tab. Select it to retry.");
    return;
  }
  std::u16string selection_error;
  if (!swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, expected.member.id,
                                regular_window_.get(), &selection_error)) {
    if (owner && can_activate.Run() && owner &&
        MatchesSidebarFolderSelection(expected))
      ShowRegularWindowWarning(
          u"Tab", u"Could not save this tab selection. Try again.");
    return;
  }
  std::move(selected).Run();
  const auto may_present = [&] {
    return owner && can_present.Run() && owner &&
           MatchesSelectedSidebarFolderMember(expected) &&
           LoadedProfile(expected.member.profile) == profile;
  };
  if (!may_present())
    return;
  if (!expected.source.had_page) {
    RestoreTab(
        expected.member.id, expected.folder.space, expected.member.profile,
        expected.member.raw_url, expected.member.title, true,
        expected.member.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION,
        base::BindRepeating(
            [](base::WeakPtr<Desktop> owner,
               const SidebarFolderSelection& expected,
               base::RepeatingCallback<bool()> can_present) {
              return owner && can_present.Run() && owner &&
                     owner->MatchesSelectedSidebarFolderMember(expected, true);
            },
            owner, expected, can_present));
    if (!may_present())
      return;
  }
  base::WeakPtr<content::WebContents> page = expected.source.page;
  if (!page) {
    for (const auto& candidate : tabs_) {
      if (TabState::Get(candidate.get())->id == expected.member.id)
        page = candidate->GetWeakPtr();
    }
  }
  if (!may_present())
    return;
  if (!page) {
    ShowRegularWindowWarning(
        u"Tab", u"Could not prepare this tab. Select it to retry.");
    return;
  }
  const auto entry_id = [&]() -> std::optional<int> {
    if (!page)
      return std::nullopt;
    const auto* entry = page->GetController().GetLastCommittedEntry();
    return entry ? std::optional(entry->GetUniqueID()) : std::nullopt;
  };
  auto* frame = page->GetPrimaryMainFrame();
  if (!frame ||
      (expected.source.had_page &&
       (expected.source.document.AsRenderFrameHostIfValid() != frame ||
        entry_id() != expected.source.entry)))
    return;
  const auto before_document = frame->GetWeakDocumentPtr();
  const auto before_entry = entry_id();
  DismissFind(false);
  if (!may_present() || !page || page->GetDelegate() != this ||
      before_document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame() ||
      entry_id() != before_entry)
    return;
  active_ = page.get();
  LoadVisiblePage(page.get());
  if (!owner || !page || !page->GetPrimaryMainFrame())
    return;
  // Our own load may replace the initial restored document. Later callbacks
  // must retain the fresh document, not the obsolete pre-load witness.
  const auto presented_document =
      page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const auto presented_entry = entry_id();
  const auto may_present_document = [&] {
    return may_present() && page && active_ == page.get() &&
           page->GetDelegate() == this &&
           presented_document.AsRenderFrameHostIfValid() ==
               page->GetPrimaryMainFrame() &&
           entry_id() == presented_entry;
  };
  if (!may_present_document())
    return;
  Update();
  if (!may_present_document())
    return;
  NotifyOtherWindowOfWorkspaceChange();
  if (!may_present_document())
    return;
  if (CanFocusAfterSpaceSwitch()) {
    FocusRegularTabWhenActive(page.get());
    if (!may_present_document())
      return;
  }
}
#endif

std::optional<std::u16string> Desktop::RenameSidebarTab(
    const std::string& space_id,
    content::WebContents* page,
    SidebarEntry::Kind expected_kind,
    std::u16string_view original_title,
    std::u16string_view draft,
    bool expected_essential) {
  if (space_id.empty() || space_id != active_space_id_ ||
      !SidebarRenameNavigationID(page)) {
    return std::nullopt;
  }
  const auto& id = TabState::Get(page)->id;
  const auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
  if (sidebar.space_id != space_id)
    return std::nullopt;
  std::u16string_view current_title;
  if (expected_essential) {
    if (expected_kind != SidebarEntry::Kind::kPin ||
        std::ranges::count(sidebar.essentials, id, &EssentialTab::id) != 1 ||
        std::ranges::any_of(sidebar.entries, [&](const auto& row) {
          return row.IsTab() && row.id == id;
        })) {
      return std::nullopt;
    }
    current_title =
        std::ranges::find(sidebar.essentials, id, &EssentialTab::id)->title;
    const auto expected_profile = TabPlacementProfile(space_id, id);
    const auto* profile = ProfileID(page);
    if (!expected_profile || !profile || *profile != *expected_profile)
      return std::nullopt;
  } else {
    const auto entry =
        std::ranges::find(sidebar.entries, id, &SidebarEntry::id);
    if (entry == sidebar.entries.end() || !entry->IsTab() ||
        entry->kind != expected_kind) {
      return std::nullopt;
    }
    current_title = entry->title;
    if (IsRegularChild()) {
      const auto* profile = ProfileID(page);
      if (!profile || *profile != entry->profile_id)
        return std::nullopt;
    }
  }
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  if (!complete || std::ranges::any_of(groups, [&](const auto& group) {
        return std::ranges::contains(group.panes, id);
      })) {
    return std::nullopt;
  }

  const auto title = base::TrimWhitespace(draft, base::TRIM_ALL);
  if (title.empty() || title == original_title || title == current_title)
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

std::optional<SidebarSavedPinRemoval> Desktop::SavedSidebarPinRemoval(
    const std::string& id) const {
  if (!SupportsTabPlacement() || !CanTraversePageFocus() ||
      !swift_workspace_->SupportsUnloadedPinClose(regular_window_.get()) ||
      OwnsTab(id) || TabInOtherWindow(id) || HasLiveTabInAnyWindow(id))
    return std::nullopt;
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (space.space_id != active_space_id_ || tab == space.tabs.end() ||
      !tab->pinned || tab->profile_id.empty() ||
      !swift_workspace_->ProfileIDs().contains(tab->profile_id))
    return std::nullopt;
  bool complete = false;
  const auto groups =
      swift_workspace_->SplitGroups(complete, regular_window_.get());
  if (!complete || std::ranges::any_of(groups, [&](const auto& group) {
        return std::ranges::find(group.panes, id) != group.panes.end();
      }))
    return std::nullopt;
  return SidebarSavedPinRemoval{tab->profile_id, tab->url,
                                tab->pending_web_navigation};
}

void Desktop::RunSavedSidebarPinRemoval(
    const std::string& space,
    const std::string& id,
    const SidebarSavedPinRemoval& expected) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&Desktop::PerformSavedSidebarPinRemoval,
                                weak_.GetWeakPtr(), space, id, expected));
}

void Desktop::PerformSavedSidebarPinRemoval(std::string space,
                                            std::string id,
                                            SidebarSavedPinRemoval expected) {
  if (space != active_space_id_ || !RegularWindowHasForeground() ||
      SavedSidebarPinRemoval(id) != expected)
    return;
  const auto owner = weak_.GetWeakPtr();
  std::u16string error;
  if (!swift_workspace_->CloseUnloadedPin(id, regular_window_.get(), &error)) {
    if (owner && space == active_space_id_ && RegularWindowHasForeground())
      ShowRegularWindowWarning(u"Close Pinned Tab", std::move(error));
    return;
  }
  if (!owner)
    return;
  // There was no native container to close. Pending loaders recheck this row.
  Update();
  if (owner)
    NotifyOtherWindowOfWorkspaceChange();
}

base::WeakPtr<content::WebContents> Desktop::SidebarPinPage(
    const std::string& id) const {
  base::WeakPtr<content::WebContents> result;
  size_t claims = 0, pages = 0;
  const auto inspect = [&](const Desktop& owner) {
    if (owner.swift_workspace_ != swift_workspace_)
      return;
    claims += owner.OwnsTab(id);
    for (const auto& page : owner.tabs_) {
      const auto* state = TabState::Get(page.get());
      if (state && state->id == id && page->GetDelegate() == &owner) {
        result = page->GetWeakPtr();
        ++pages;
      }
    }
  };
  inspect(*this);
  for (const auto& owner : RegularWindowOwners()) {
    if (owner && owner.get() != this)
      inspect(*owner);
  }
  return claims == 1 && pages == 1 ? result
                                   : base::WeakPtr<content::WebContents>();
}

std::optional<SidebarPinAction> Desktop::PinActionForPage(
    content::WebContents* page) const {
  if (!swift_workspace_ || !page || closing_ || switching_space_ ||
      retiring_profile_page_ || !CanSwitchSpace() ||
      (IsRegularChild() && !SupportsMultipleRegularWindows()))
    return std::nullopt;
  Desktop* owner =
      page->GetDelegate() == this ? const_cast<Desktop*>(this) : nullptr;
  for (const auto& candidate : RegularWindowOwners()) {
    if (candidate && page->GetDelegate() == candidate.get())
      owner = candidate.get();
  }
  const auto* state = TabState::Get(page);
  if (!owner || owner->swift_workspace_ != swift_workspace_ || !state ||
      (owner == this && !CanCloseSidebarTab(page)) ||
      state->space_id != active_space_id_ ||
      SidebarPinPage(state->id).get() != page || !owner->CanSwitchSpace() ||
      owner->switching_space_ || owner->retiring_profile_page_ ||
      state->close_committed || state->pending_web_navigation ||
      page->IsBeingDestroyed() || page->IsCrashed() ||
      page->GetController().GetPendingEntry())
    return std::nullopt;
  const auto* profile = owner->ProfileID(page);
  const auto space = swift_workspace_->Space({}, regular_window_.get());
  if (!profile || space.space_id != active_space_id_ ||
      owner->LoadedProfile(*profile) != page->GetBrowserContext() ||
      std::ranges::none_of(space.tabs, [&](const auto& tab) {
        return tab.id == state->id && tab.pinned &&
               !tab.pending_web_navigation && tab.profile_id == *profile;
      }))
    return std::nullopt;
  if (owner != this && (!SupportsMultipleRegularWindows() ||
                        !owner->SupportsMultipleRegularWindows() ||
                        !RegularBrowsingContainerAvailable()))
    return std::nullopt;
  if (!HasLiveTabInAnyWindow(state->id) && page != owner->active_ &&
      state->unpresented_placeholder &&
      page->GetVisibility() == content::Visibility::HIDDEN &&
      !page->IsLoading() && !page->NeedToFireBeforeUnloadOrUnloadEvents()) {
    return swift_workspace_->SupportsUnloadedPinClose(regular_window_.get())
               ? std::optional(SidebarPinAction::kCloseUnloaded)
               : std::nullopt;
  }
  if (owner != this && (!swift_workspace_->SupportsTabClose() ||
                        state->unpresented_placeholder ||
                        !owner->RegularBrowsingContainerAvailable()))
    return std::nullopt;
  return SidebarPinAction::kReset;
}

void Desktop::BeginCrossOwnerPinClose(base::WeakPtr<Desktop> requester,
                                      base::WeakPtr<content::WebContents> page,
                                      const std::string& space) {
  if (!requester || requester.get() == this || !page ||
      page->GetDelegate() != this || requester->active_space_id_ != space ||
      requester->PinActionForPage(page.get()) != SidebarPinAction::kReset)
    return;
  auto* state = TabState::Get(page.get());
  auto* frame = page->GetPrimaryMainFrame();
  const auto* profile = ProfileID(page.get());
  if (!frame || !profile || state->cross_pin_close)
    return;
  if (state->page_generation.empty())
    state->page_generation = base::Uuid::GenerateRandomV4().AsLowercaseString();
  auto [token, error] = swift_workspace_->BeginTabClose(
      requester->regular_window_.get(), state->id, state->page_generation);
  if (token.empty()) {
    requester->ShowRegularWindowWarning(u"Could not reset pin", error);
    return;
  }
  state->cross_pin_close =
      TabState::CrossPinClose{requester,
                              space,
                              *profile,
                              {std::move(token), frame->GetWeakDocumentPtr(),
                               page->GetLastCommittedURL()}};
  state->selected_close_document.reset();
  state->preserve_pin_close_focus = true;
  space_switch_canceled_ = true;
  tab_closes_.emplace(page.get(), TabClosePhase::kChecking);
  if (!DevToolsWindow::InterceptPageBeforeUnload(page.get()))
    page->DispatchBeforeUnload(false);
}

bool Desktop::FinishCrossOwnerPinClose(content::WebContents* page,
                                       bool approved) {
  auto* state = TabState::Get(page);
  auto pending = std::exchange(state->cross_pin_close, std::nullopt);
  CHECK(pending);
  auto requester = pending->requester;
  if (!requester) {
    state->preserve_pin_close_focus = false;
    return false;
  }
  const auto source =
      swift_workspace_->Space(pending->space, requester->regular_window_.get());
  const bool valid =
      !closing_ && !unloading_ && !switching_space_ && !profile_replacement_ &&
      !retiring_profile_page_ && !requester->closing_ &&
      !requester->switching_space_ && !requester->profile_replacement_ &&
      !requester->retiring_profile_page_ &&
      requester->RegularBrowsingContainerAvailable() &&
      requester->swift_workspace_ == swift_workspace_ &&
      requester->active_space_id_ == pending->space &&
      state->space_id == pending->space &&
      requester->SidebarPinPage(state->id).get() == page &&
      page->GetDelegate() == this && !page->IsBeingDestroyed() &&
      !page->IsCrashed() && !state->pending_web_navigation &&
      !state->close_committed && !page->GetController().GetPendingEntry() &&
      pending->lease.document.AsRenderFrameHostIfValid() ==
          page->GetPrimaryMainFrame() &&
      pending->lease.url == page->GetLastCommittedURL() &&
      LoadedProfile(pending->profile) == page->GetBrowserContext() &&
      source.space_id == pending->space &&
      std::ranges::any_of(source.tabs, [&](const auto& tab) {
        return tab.id == state->id && tab.pinned &&
               !tab.pending_web_navigation &&
               tab.profile_id == pending->profile;
      });
  auto error = swift_workspace_->FinishTabClose(
      requester->regular_window_.get(), state->id, state->page_generation,
      pending->lease.token, approved && valid);
  const bool retire = approved && valid && error.empty();
  state->preserve_pin_close_focus = retire;
  state->close_committed = retire;
  if (approved && !retire) {
    if (error.empty())
      error = u"The pin changed before it could reset. Try again.";
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> requester, std::u16string message) {
              if (requester)
                requester->ShowRegularWindowWarning(u"Could not reset pin",
                                                    std::move(message));
            },
            requester, std::move(error)));
  }
  return retire;
}

void Desktop::PerformSidebarPinAction(base::WeakPtr<content::WebContents> page,
                                      const std::string& expected_space,
                                      SidebarPinAction expected_action) {
  if (!page || expected_space.empty() || expected_space != active_space_id_ ||
      switching_space_ || retiring_profile_page_ || !CanSwitchSpace()) {
    return;
  }
  if (PinActionForPage(page.get()) != expected_action)
    return;
  const auto sidebar = Sidebar();
  const auto matches = [&](const auto& row) {
    return row.pin_page.get() == page.get() &&
           row.pin_action == expected_action;
  };
  if (std::ranges::none_of(sidebar.entries, matches) &&
      std::ranges::none_of(sidebar.essentials, matches))
    return;
  Desktop* owner = nullptr;
  for (const auto& candidate : RegularWindowOwners()) {
    if (candidate && page->GetDelegate() == candidate.get())
      owner = candidate.get();
  }
  if (page->GetDelegate() == this)
    owner = this;
  if (!owner)
    return;
  const auto retained_owner = owner->weak_.GetWeakPtr();
  if (expected_action == SidebarPinAction::kReset) {
    if (owner == this)
      RequestTabClose(page.get());
    else
      owner->BeginCrossOwnerPinClose(weak_.GetWeakPtr(), page, expected_space);
    return;
  }
  auto* state = TabState::Get(page.get());
  if (!swift_workspace_->CloseUnloadedPin(state->id, regular_window_.get()))
    return;
  if (!retained_owner || !page)
    return;
  state->close_committed = true;
  retained_owner->Remove(page);
  DCHECK(!page);
  NotifyOtherWindowOfWorkspaceChange();
}

#if BUILDFLAG(IS_WIN)
bool Desktop::HasPendingTabRestore(std::string_view id) const {
  if (restoring_tab_ids_.contains(id))
    return true;
  return parts_ &&
         std::ranges::any_of(
             parts_->ObservedRegularWindows(), [&](const auto& owner) {
               return owner && owner->restoring_tab_ids_.contains(id);
             });
}

bool Desktop::SavedPinPageAbsent(const std::string& id,
                                 bool restoring_here) const {
  return SavedTabPageAbsent(id, restoring_here, nullptr);
}

bool Desktop::SavedTabPageAbsent(const std::string& id,
                                 bool restoring_here,
                                 content::WebContents* clear_source,
                                 const SpaceProfileChange* selection) const {
  if (clear_source) {
    if (clear_source->GetDelegate() != this)
      return false;
    const auto* state = TabState::Get(clear_source);
    auto* frame = clear_source->GetPrimaryMainFrame();
    const auto pending = tab_closes_.find(clear_source);
    if (!state || state->id != id || !OwnsTab(id) || !frame ||
        frame->GetWeakDocumentPtr().AsRenderFrameHostIfValid() != frame ||
        tab_closes_.size() != (pending == tab_closes_.end() ? 0u : 1u) ||
        std::ranges::count(tabs_, clear_source,
                           &std::unique_ptr<content::WebContents>::get) != 1)
      return false;
    if (pending == tab_closes_.end()) {
      if (state->workspace_close)
        return false;
    } else {
      const auto request = clear_tabs_;
      const auto* source =
          request && request->source ? &*request->source : nullptr;
      const auto* close =
          state->workspace_close ? &*state->workspace_close : nullptr;
      if (pending->second != TabClosePhase::kChecking || !source || !close ||
          source->page.get() != clear_source || source->generation.empty() ||
          source->generation != state->page_generation ||
          source->document.AsRenderFrameHostIfValid() != frame ||
          close->lease.document.AsRenderFrameHostIfValid() != frame ||
          source->url != clear_source->GetLastCommittedURL() ||
          close->lease.url != source->url || close->lease.token.empty() ||
          !source->may_finish || close->may_finish != source->may_finish ||
          close->requester.get() != this || close->recent_generation ||
          request->space != close->space || state->space_id != request->space ||
          !request->next || request->next > request->tabs.size() ||
          request->tabs[request->next - 1].first != id ||
          request->tabs[request->next - 1].second != close->profile)
        return false;
    }
  }
  if (!parts_ || !swift_workspace_ || parts_->RegularOwnerRetiring() ||
      !parts_->RetainRegisteredWindow(const_cast<Desktop*>(this))) {
    return false;
  }
  const auto primary = parts_->RetainWorkspaceOwner();
  const auto owners = parts_->ObservedRegularWindows();
  if (!primary || primary->swift_workspace_ != swift_workspace_ ||
      std::ranges::none_of(
          owners, [this](const auto& owner) { return owner.get() == this; })) {
    return false;
  }
  for (const auto& owner : owners) {
    if (!owner || owner->parts_ != parts_ ||
        owner->swift_workspace_ != swift_workspace_ ||
        (owner->HasPendingSpaceProfileChange() &&
         (!selection || owner->space_profile_change_.get() != selection)) ||
        owner->regular_restore_busy_ || owner->switching_space_ ||
        owner->profile_replacement_ || owner->reconciling_regular_pages_ ||
        (owner->OwnsTab(id) && !(clear_source && owner.get() == this)) ||
        (owner->restoring_tab_ids_.contains(id) &&
         !(restoring_here && owner.get() == this)) ||
        owner->glance_adoptions_.contains(id)) {
      return false;
    }
    const auto matches = [&](content::WebContents* page,
                             bool allow_clear_source = false) {
      if (!page)
        return false;
      if (allow_clear_source && clear_source && owner.get() == this &&
          page == clear_source)
        return false;
      if (auto* preview = owner->QuickViewForPage(page))
        return preview->source_.tab_id == id || preview->id_ == id;
      if (page->GetDelegate() != owner.get())
        return true;
      const auto* state = TabState::Get(page);
      return !state || state->id == id;
    };
    if (matches(owner->retiring_profile_page_.get()) ||
        matches(owner->checking_page_) ||
        std::ranges::any_of(
            owner->tabs_,
            [&](const auto& page) { return matches(page.get(), true); }) ||
        std::ranges::any_of(
            owner->retiring_space_pages_,
            [&](const auto& page) { return matches(page.get()); }) ||
        std::ranges::any_of(
            owner->close_checks_,
            [&](const auto& page) { return matches(page.get()); }) ||
        std::ranges::any_of(owner->tab_closes_, [&](const auto& close) {
          return matches(close.first, true);
        })) {
      return false;
    }
    if (owner->regular_window_ &&
        (matches(owner->regular_window_->borrowed_tab.get()) ||
         owner->regular_window_->borrowed_tab_predecessors.contains(id))) {
      return false;
    }
    if (std::ranges::any_of(owner->QuickViews(), [&](const auto* preview) {
          return preview->source_.tab_id == id || preview->id_ == id;
        })) {
      return false;
    }
  }
  return true;
}

std::optional<Desktop::SidebarSavedPinReturn>
Desktop::CaptureSavedSidebarPinReturn(const std::string& space,
                                      const std::string& id,
                                      SidebarEntry::Kind kind) {
  if (!swift_workspace_ || !SupportsMultipleRegularWindows() ||
      !swift_workspace_->SupportsBackgroundLinks() ||
      !swift_workspace_->SupportsUnloadedPinReturn(regular_window_.get()) ||
      !CanTraversePageFocus() || !CanSwitchSpace() ||
      !RegularBrowsingContainerAvailable() || !RegularWindowHasForeground() ||
      (kind != SidebarEntry::Kind::kPin &&
       kind != SidebarEntry::Kind::kFolderTab)) {
    return std::nullopt;
  }
  auto source = CaptureSidebarMetadata(space, id, kind);
  if (!source || source->had_document || source->pending_web_navigation)
    return std::nullopt;
  content::WeakDocumentPtr placeholder_document;
  if (source->had_page) {
    const auto page = source->page;
    const auto* state = page ? TabState::Get(page.get()) : nullptr;
    if (!page || source->page_owner.get() != this || page.get() == active_ ||
        !state || !state->IsClearPlaceholder() ||
        state->saved_url != GURL(source->raw_url) ||
        !SavedTabPageAbsent(id, false, page.get()))
      return std::nullopt;
    placeholder_document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  } else if (!SavedPinPageAbsent(id)) {
    return std::nullopt;
  }
  std::string address;
  const auto destination = swift_workspace_->PinnedReturnURL(
      space, id, regular_window_.get(), &address);
  auto* profile = LoadedProfile(source->profile);
  const auto& root = g_browser_process->profile_manager()->user_data_dir();
  if (!IsPageURL(destination) ||
      (profile &&
       (!profile->IsRegularProfile() || profile->IsOffTheRecord())) ||
      (!profile && WorkspaceProfilePath(root, source->profile).empty()) ||
      !swift_workspace_->CanNavigate(destination, source->profile, id,
                                     regular_window_.get())) {
    return std::nullopt;
  }
  const auto saved = swift_workspace_->Space({}, regular_window_.get());
  if (saved.space_id != space)
    return std::nullopt;
  const auto selected =
      std::ranges::find(saved.tabs, true, &WorkspaceSpace::Tab::selected);
  return SidebarSavedPinReturn{
      std::move(*source), std::move(address),
      selected == saved.tabs.end() ? std::string() : selected->id,
      std::move(placeholder_document)};
}

void Desktop::RunSavedSidebarPinReturn(
    SidebarSavedPinReturn expected,
    base::RepeatingCallback<bool()> can_activate,
    base::RepeatingCallback<bool()> can_present) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Desktop::PerformSavedSidebarPinReturn, weak_.GetWeakPtr(),
                     std::move(expected), std::move(can_activate),
                     std::move(can_present)));
}

void Desktop::PerformSavedSidebarPinReturn(
    SidebarSavedPinReturn expected,
    base::RepeatingCallback<bool()> can_activate,
    base::RepeatingCallback<bool()> can_present) {
  const auto owner = weak_.GetWeakPtr();
  if (!can_activate || !can_present || !can_activate.Run() || !owner ||
      !can_present.Run() || !owner) {
    return;
  }
  const auto current = CaptureSavedSidebarPinReturn(
      expected.source.space, expected.source.id, expected.source.kind);
  if (!current || current->destination != expected.destination ||
      current->selected != expected.selected ||
      current->placeholder_document.AsRenderFrameHostIfValid() !=
          expected.placeholder_document.AsRenderFrameHostIfValid() ||
      !MatchesSidebarMetadata(expected.source)) {
    return;
  }
  if (LoadedProfile(expected.source.profile)) {
    FinishSavedSidebarPinReturn(std::move(expected), std::move(can_activate),
                                std::move(can_present), {});
    return;
  }
  const auto profile = expected.source.profile;
  LoadWorkspaceProfiles(
      {profile},
      base::BindOnce(&Desktop::FinishSavedSidebarPinReturn, weak_.GetWeakPtr(),
                     std::move(expected), std::move(can_activate),
                     std::move(can_present)));
}

void Desktop::FinishSavedSidebarPinReturn(
    SidebarSavedPinReturn expected,
    base::RepeatingCallback<bool()> can_activate,
    base::RepeatingCallback<bool()> can_present,
    std::string load_error) {
  const auto owner = weak_.GetWeakPtr();
  if (!can_activate || !can_present || !can_activate.Run() || !owner ||
      !can_present.Run() || !owner) {
    return;
  }
  const auto current = CaptureSavedSidebarPinReturn(
      expected.source.space, expected.source.id, expected.source.kind);
  if (!current || current->destination != expected.destination ||
      current->selected != expected.selected ||
      current->placeholder_document.AsRenderFrameHostIfValid() !=
          expected.placeholder_document.AsRenderFrameHostIfValid() ||
      !MatchesSidebarMetadata(expected.source)) {
    return;
  }
  auto* initialized = LoadedProfile(expected.source.profile);
  if (!load_error.empty() || !initialized || !initialized->IsRegularProfile() ||
      initialized->IsOffTheRecord()) {
    ShowRegularWindowWarning(
        u"Return to Pinned URL",
        u"Could not open this pin's Website Profile. Try again.");
    return;
  }
  const auto source = expected.source;
  const auto destination = expected.destination;
  auto* profile = LoadedProfile(source.profile);
  if (source.had_page) {
    const auto page = source.page;
    auto* state = page ? TabState::Get(page.get()) : nullptr;
    auto* frame = expected.placeholder_document.AsRenderFrameHostIfValid();
    auto* entry =
        page ? page->GetController().GetLastCommittedEntry() : nullptr;
    const GURL home(destination);
    const auto home_state = blink::PageState::CreateFromURL(home);
    auto restore_context = content::NavigationEntryRestoreContext::Create();
    if (!page || !state || !frame || !entry || !source.entry ||
        source.page_owner.get() != this || page->GetDelegate() != this ||
        page->GetBrowserContext() != profile ||
        LoadedProfile(source.profile) != profile ||
        state->saved_url != GURL(source.raw_url) ||
        frame != page->GetPrimaryMainFrame() ||
        entry->GetUniqueID() != *source.entry || !state->IsClearPlaceholder() ||
        !restore_context || !home_state.IsValid() ||
        !CanNavigate(home, page.get()) ||
        !SavedTabPageAbsent(source.id, false, page.get()))
      return;
    std::u16string error;
    if (!swift_workspace_->ReturnUnloadedPin(source, destination,
                                             regular_window_.get(), error)) {
      if (owner && can_present.Run() && owner && RegularWindowHasForeground())
        ShowRegularWindowWarning(u"Return to Pinned URL", std::move(error));
      return;
    }
    // The synchronous Core call publishes no native/UI callbacks. Rebind before
    // any such callback can select this container and load its restored entry.
    entry->SetURL(home);
    entry->SetPageState(home_state, restore_context.get());
    entry->SetVirtualURL(home);
    entry->SetOriginalRequestURL(home);
    state->saved_url = home;
    state->load_saved_url = true;
    const auto saved = swift_workspace_->Space({}, regular_window_.get());
    const auto tab =
        std::ranges::find(saved.tabs, source.id, &WorkspaceSpace::Tab::id);
    if (saved.space_id != source.space || tab == saved.tabs.end() ||
        !tab->selected || !tab->pinned || tab->pending_web_navigation ||
        tab->raw_url != destination || tab->profile_id != source.profile)
      return;
    entry->SetTitle(tab->title);
    state->saved_title = tab->title;
    const auto may_present_home = [&] {
      if (!owner || !page || !can_present.Run() || !owner || !page ||
          page->IsBeingDestroyed() || page->IsCrashed() ||
          !CanTraversePageFocus() || !CanSwitchSpace() ||
          !RegularBrowsingContainerAvailable() ||
          !RegularWindowHasForeground() ||
          LoadedProfile(source.profile) != profile ||
          page->GetDelegate() != this || page->GetBrowserContext() != profile ||
          !MatchesSavedRegularTabSelection(saved, source.id) ||
          !SavedTabPageAbsent(source.id, false, page.get()))
        return false;
      const auto current =
          CaptureSidebarMetadata(source.space, source.id, source.kind);
      return current && current->had_page && !current->essential &&
             !current->pending_web_navigation &&
             current->page_owner.get() == this &&
             current->page.get() == page.get() &&
             current->raw_url == destination &&
             current->profile == source.profile &&
             current->kind == source.kind && current->folder == source.folder &&
             current->title == tab->title;
    };
    DismissFind(false);
    if (!may_present_home() ||
        expected.placeholder_document.AsRenderFrameHostIfValid() !=
            page->GetPrimaryMainFrame() ||
        !TabState::Get(page.get())->IsClearPlaceholder() ||
        page->GetController().GetLastCommittedEntry()->GetUniqueID() !=
            *source.entry)
      return;
    active_ = page.get();
    LoadVisiblePage(page.get());
    if (!may_present_home())
      return;
    Update();
    if (!may_present_home() || active_ != page.get())
      return;
    NotifyOtherWindowOfWorkspaceChange();
    if (may_present_home() && active_ == page.get() &&
        CanFocusAfterSpaceSwitch())
      FocusRegularTabWhenActive(page.get());
    return;
  }
  std::u16string error;
  if (!swift_workspace_->ReturnUnloadedPin(source, destination,
                                           regular_window_.get(), error)) {
    if (owner && can_present.Run() && owner && RegularWindowHasForeground())
      ShowRegularWindowWarning(u"Return to Pinned URL", std::move(error));
    return;
  }
  if (!owner || !can_present.Run() || !owner)
    return;
  const auto saved = swift_workspace_->Space({}, regular_window_.get());
  const auto tab =
      std::ranges::find(saved.tabs, source.id, &WorkspaceSpace::Tab::id);
  if (saved.space_id != source.space || tab == saved.tabs.end() ||
      !tab->selected || !tab->pinned || tab->pending_web_navigation ||
      tab->raw_url != destination || tab->profile_id != source.profile ||
      LoadedProfile(source.profile) != profile ||
      !SavedPinPageAbsent(source.id)) {
    return;
  }
  // UI callbacks may publish another row vector; retain this exact home row.
  const auto target = *tab;
  const auto may_restore = base::BindRepeating(
      [](base::WeakPtr<Desktop> owner, const WorkspaceSpace& expected,
         const SidebarMetadataTarget& source, const std::string& destination,
         Profile* context, base::RepeatingCallback<bool()> can_present) {
        if (!owner || !can_present.Run() || !owner ||
            !owner->CanTraversePageFocus() || !owner->CanSwitchSpace() ||
            !owner->RegularBrowsingContainerAvailable() ||
            !owner->RegularWindowHasForeground() ||
            owner->LoadedProfile(source.profile) != context ||
            !owner->MatchesSavedRegularTabSelection(expected, source.id) ||
            !owner->SavedPinPageAbsent(source.id, true)) {
          return false;
        }
        const auto current =
            owner->CaptureSidebarMetadata(source.space, source.id, source.kind);
        const auto tab = std::ranges::find(expected.tabs, source.id,
                                           &WorkspaceSpace::Tab::id);
        return current && tab != expected.tabs.end() && !current->had_page &&
               !current->pending_web_navigation && !current->essential &&
               current->raw_url == destination &&
               current->profile == source.profile &&
               current->kind == source.kind &&
               current->folder == source.folder && current->title == tab->title;
      },
      owner, saved, source, destination, profile, can_present);
  DismissFind(false);
  if (!owner || !may_restore.Run())
    return;
  active_ = nullptr;
  RestoreTab(target.id, saved.space_id, target.profile_id, target.raw_url,
             target.title, true, false, may_restore);
  if (!owner || !can_present.Run() || !owner ||
      !MatchesSavedRegularTabSelection(saved, target.id))
    return;
  const auto page =
      active_ ? active_->GetWeakPtr() : base::WeakPtr<content::WebContents>();
  if (!page || TabState::Get(page.get())->id != target.id) {
    Update();
    if (owner && can_present.Run() && owner && RegularWindowHasForeground()) {
      ShowRegularWindowWarning(u"Return to Pinned URL",
                               u"Could not open this pin. Select it to retry.");
    }
    return;
  }
  FocusActive(false);
  if (!owner || !can_present.Run() || !owner)
    return;
  NotifyOtherWindowOfWorkspaceChange();
  if (page && can_present.Run() && owner && active_ == page.get() &&
      MatchesSavedRegularTabSelection(saved, target.id) &&
      CanFocusAfterSpaceSwitch()) {
    FocusRegularTabWhenActive(page.get());
  }
}
#endif

void Desktop::ReturnToSidebarPin(const std::string& space_id,
                                 base::WeakPtr<content::WebContents> page,
                                 SidebarEntry::Kind kind,
                                 const SidebarPinReturn& expected) {
  if ((IsRegularChild() && !SupportsMultipleRegularWindows()) ||
      space_id != active_space_id_ || !CanUseSidebarPage(page.get()))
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
  if (!page || page.get() != active_ || !CanUseSidebarPage(page.get()) ||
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
#if BUILDFLAG(IS_WIN)
  // A beforeunload dialog can activate a background pane in any owner.
  if (page != active_ && PendingSelectionChange())
    return false;
#endif
  if (regular_restore_busy_ || !InActiveSpace(page) ||
      (IsRegularChild() && !tab_closes_.empty()))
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
  sidebar.supports_pin_return =
      swift_workspace_->SupportsPinnedReturn(regular_window_.get());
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
  for (auto& essential : sidebar.essentials) {
    resolve_page(essential);
    if (!essential.page && !essential.in_other_window)
      CanSelectSavedRegularTab(essential.id, &essential.in_other_window, true);
    essential.pin_page = SidebarPinPage(essential.id);
    if (essential.pin_page)
      essential.pin_action = PinActionForPage(essential.pin_page.get());
  }
  if (!IsRegularChild()) {
    std::erase_if(sidebar.essentials, [this](const auto& essential) {
      return !essential.page && !essential.in_other_window &&
             !CanSelectSavedRegularTab(essential.id, nullptr, true);
    });
  }
  for (auto& row : sidebar.entries) {
    if (row.IsTab()) {
      resolve_page(row);
      if (!row.page && !row.in_other_window)
        CanSelectSavedRegularTab(row.id, &row.in_other_window, row.IsPin());
      if (row.page) {
        const auto* profile_id = ProfileID(row.page.get());
        if (!profile_id || *profile_id != row.profile_id)
          row.profile_id.clear();
      }
    }
    if (row.kind == SidebarEntry::Kind::kTab && row.page &&
        !TabState::Get(row.page.get())->HasCurrentSavedTitle()) {
      row.title = row.page->GetTitle();
    }
    if (!row.IsPin())
      continue;
    row.pin_page = SidebarPinPage(row.id);
    if (row.pin_page)
      row.pin_action = PinActionForPage(row.pin_page.get());
    auto destination = swift_workspace_->PinnedReturnURL(
        sidebar.space_id, row.id, regular_window_.get());
    row.pin_away = IsPageURL(destination);
    if (!row.page)
      continue;
    const auto* state = TabState::Get(row.page.get());
    if (!sidebar.supports_pin_return || state->unpresented_placeholder ||
        state->pending_web_navigation ||
        state->saved_url != row.page->GetLastCommittedURL()) {
      continue;
    }
    if (row.pin_away &&
        (!IsRegularChild() || SupportsMultipleRegularWindows()) &&
        CanUseSidebarPage(row.page.get()) &&
        CanNavigate(destination, row.page.get())) {
      row.pin_return =
          SidebarPinReturn{std::move(destination), state->navigation_id};
    }
  }
  if (IsDetachedWindow()) {
    sidebar.essentials.clear();
    std::erase_if(sidebar.entries, [&](const auto& row) {
      return row.kind != SidebarEntry::Kind::kNewTab &&
             (row.kind != SidebarEntry::Kind::kTab || !row.page);
    });
  } else {
    const auto owners = RegularWindowOwners();
    std::erase_if(sidebar.entries, [&](const auto& row) {
      return row.kind == SidebarEntry::Kind::kTab &&
             std::ranges::any_of(owners, [&](const auto& owner) {
               return owner && owner->IsDetachedWindow() && owner->OwnsTab(row.id);
             });
    });
  }
  return sidebar;
}

void Desktop::ToggleSidebarDisclosure(const std::string& expected_space,
                                      const std::string& folder_id) {
  if ((IsRegularChild() && !SupportsMultipleRegularWindows()) ||
      expected_space.empty() || expected_space != active_space_id_ ||
      switching_space_ || !CanSwitchSpace()) {
    return;
  }
  if (SupportsMultipleRegularWindows()) {
    const auto error = swift_workspace_->ToggleRegularDisclosure(
        expected_space, folder_id, regular_window_.get());
    if (!error.empty()) {
      ShowRegularWindowWarning(u"Sidebar", error);
      return;
    }
    Update();
    NotifyOtherWindowOfWorkspaceChange();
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

#if BUILDFLAG(IS_WIN)
bool Desktop::ProjectMissingSplitPane(const std::string& id,
                                      std::set<std::string>& elsewhere) const {
  // Only the sidebar may show a reference to another regular window's
  // pane. Never expose its WebContents or treat it as a restorable tab.
  if (!IsWorkspaceSpaceAccessible(active_space_id_))
    return false;
  const auto* selection = PendingSelectionChange();
  for (const auto& owner : RegularWindowOwners()) {
    if (!owner || owner.get() == this || !owner->OwnsTab(id))
      continue;
    if (!SupportsMultipleRegularWindows())
      return false;
    for (const auto& page : owner->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (!state || state->id != id)
        continue;
      if (state->space_id != active_space_id_ || state->close_committed ||
          !owner->IsWorkspacePageAccessible(page.get()) ||
          !owner->SavedTabPageAbsent(id, false, page.get(), selection))
        return false;
      elsewhere.insert(id);
      return true;
    }
    return false;
  }
  return SavedTabPageAbsent(id, false, nullptr, selection);
}
#endif

std::vector<SplitGroup> Desktop::GetSplitGroups(
    bool* complete,
    bool include_saved,
    std::set<std::string>* sidebar_elsewhere) const {
#if !BUILDFLAG(IS_LINUX)
  if (IsRegularChild() && !SupportsMultipleRegularWindows()) {
    if (complete)
      *complete = true;
    return {};
  }
#endif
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
  std::set<std::string> grouped;
  bool valid_rows = false;
  const auto saved_groups =
      swift_workspace_->SplitGroups(valid_rows, regular_window_.get());
  for (const auto& saved : saved_groups) {
    if (saved.layout < 0 || static_cast<size_t>(saved.layout) >= layouts.size())
      continue;
    const auto [layout, count] = layouts[saved.layout];
    if (saved.panes.size() != count)
      continue;
    SplitGroup group{layout, nullptr, nullptr, {}, saved.id, saved.sizing};
    if (std::ranges::find(saved.panes, saved.anchor) == saved.panes.end())
      continue;
    for (const auto& id : saved.panes) {
      if (id.empty() || grouped.contains(id) ||
          std::ranges::find(group.pane_ids, id) != group.pane_ids.end())
        break;
      const auto pane = by_id.find(id);
      if (pane == by_id.end()) {
#if BUILDFLAG(IS_WIN)
        if (!include_saved || !(sidebar_elsewhere ? ProjectMissingSplitPane(
                                                        id, *sidebar_elsewhere)
                                                  : SavedPinPageAbsent(id)))
#endif
          break;
      }
      group.pane_ids.push_back(id);
      if (pane == by_id.end()) {
        group.pages.push_back(nullptr);
        continue;
      }
      group.pages.push_back(pane->second);
      if (id == saved.anchor)
        group.anchor = pane->second;
      if (id == saved.selected && pane->second == active_)
        group.selected = pane->second;
    }
    if (group.pages.size() != count)
      continue;
    group.anchor_id = saved.anchor;
    grouped.insert(saved.panes.begin(), saved.panes.end());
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
  ReconcileRegularPageHosts();
  Update();
  if (active_) {
    LoadVisiblePage(active_);
    if (const auto split = GetActiveSplit()) {
      for (auto page : split->pages) {
        if (page != active_)
          LoadVisiblePage(page);
      }
    }
    if (focus_page) {
      if (quick_view_ && CanFocusQuickView(quick_view_->page()))
        FocusQuickView(*quick_view_->page());
      else
        active_->Focus();
    }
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

void Desktop::RequestTabClose(content::WebContents* page,
                              bool close_window_if_last,
                              const content::WeakDocumentPtr* prior_consent) {
  if (prior_consent && (!page ||
                        prior_consent->AsRenderFrameHostIfValid() !=
                            page->GetPrimaryMainFrame() ||
                        page->GetController().GetPendingEntry()))
    return;
  if (HasPendingSpaceProfileChange() || closing_ || !CanCloseSidebarTab(page) || tab_closes_.contains(page) ||
      profile_replacement_ || page == retiring_profile_page_.get()) {
    return;
  }
  for (auto* preview : QuickViews()) {
    if (preview->source_.page.get() == page) {
      preview->CloseSource(close_window_if_last, prior_consent);
      return;
    }
  }
  if (swift_workspace_) {
    auto* state = TabState::Get(page);
    auto* frame = page->GetPrimaryMainFrame();
    if (!state || (close_window_if_last && !frame))
      return;
    state->selected_close_document =
        close_window_if_last ? std::optional(frame->GetWeakDocumentPtr())
                             : std::nullopt;
  }
  const auto owner = weak_.GetWeakPtr();
  const auto original = page->GetWeakPtr();
  const auto clear_unused_intent = [owner, original] {
    if (!owner || !original || original->GetDelegate() != owner.get() ||
        owner->tab_closes_.contains(original.get())) {
      return;
    }
    if (auto* state = TabState::Get(original.get()))
      state->selected_close_document.reset();
  };
  if (IsRegularChild()) {
    BeginChildTabClose(page, prior_consent != nullptr);
    clear_unused_intent();
    return;
  }
  space_switch_canceled_ = true;
  if (!prior_consent && page->NeedToFireBeforeUnloadOrUnloadEvents()) {
    tab_closes_.emplace(page, TabClosePhase::kChecking);
    page->DispatchBeforeUnload(false);
  } else if (!swift_workspace_ || CommitTabClose(page)) {
    tab_closes_.emplace(page, TabClosePhase::kUnloading);
    CloseApprovedPage(original);
  }
  clear_unused_intent();
}

void Desktop::BeginChildTabClose(content::WebContents* page,
                                 bool prior_consent) {
  auto* state = TabState::Get(page);
  if ((!prior_consent && !CanSwitchSpace()) || state->pending_web_navigation ||
      state->close_committed || !OwnsTab(state->id) ||
      page->GetController().GetPendingEntry()) {
    return;
  }
  if (SupportsMultipleRegularWindows()) {
    const auto space = swift_workspace_->Space({}, regular_window_.get());
    const auto* profile = ProfileID(page);
    if (space.space_id != active_space_id_ || !profile ||
        std::ranges::none_of(space.tabs, [&](const auto& tab) {
          return tab.id == state->id && tab.profile_id == *profile;
        }))
      return;
  } else {
    const auto sidebar = swift_workspace_->Sidebar(regular_window_.get());
    if (sidebar.space_id != active_space_id_ ||
        std::ranges::none_of(sidebar.entries, [&](const auto& row) {
          return row.kind == SidebarEntry::Kind::kTab && row.id == state->id;
        }))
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
  if (prior_consent) {
    if (FinishChildTabClose(page, true)) {
      tab_closes_[page] = TabClosePhase::kUnloading;
      CloseApprovedPage(page->GetWeakPtr());
    } else
      tab_closes_.erase(page);
  } else if (!DevToolsWindow::InterceptPageBeforeUnload(page))
    page->DispatchBeforeUnload(false);
}

#if BUILDFLAG(IS_WIN)
base::ScopedClosureRunner Desktop::PrepareSidebarCloseChecks(
    std::vector<base::WeakPtr<content::WebContents>> pages) {
  // The saved group can have fewer than two live documents.
  if (!CanTraversePageFocus() || pages.size() > 4)
    return {};
  std::set<content::WebContents*> unique;
  for (const auto& page : pages) {
    if (!page || page->GetDelegate() != this ||
        !CanCloseSidebarTab(page.get()) || !unique.insert(page.get()).second)
      return {};
  }
  for (const auto& page : pages)
    tab_closes_.emplace(page.get(), TabClosePhase::kPreparingGroup);
  return base::ScopedClosureRunner(base::BindOnce(
      [](base::WeakPtr<Desktop> owner,
         std::set<content::WebContents*> identities) {
        if (!owner)
          return;
        // Addresses are lookup identities only; a retired page is never read.
        for (auto* identity : identities) {
          const auto found = owner->tab_closes_.find(identity);
          if (found != owner->tab_closes_.end() &&
              found->second == TabClosePhase::kPreparingGroup)
            owner->tab_closes_.erase(found);
        }
      },
      weak_.GetWeakPtr(), std::move(unique)));
}
bool Desktop::CanTraversePreparedSidebarClose(
    std::span<const base::WeakPtr<content::WebContents>> pages) const {
  if (!PageFocusStateAvailable() || pages.size() > 4 ||
      tab_closes_.size() != pages.size())
    return false;
  std::set<content::WebContents*> unique;
  for (const auto& page : pages) {
    if (!page || page->GetDelegate() != this ||
        !unique.insert(page.get()).second)
      return false;
    const auto found = tab_closes_.find(page.get());
    if (found == tab_closes_.end() ||
        found->second != TabClosePhase::kPreparingGroup)
      return false;
  }
  return true;
}
bool Desktop::ValidateSidebarSplitClose(RegularSplitIntent& intent) {
  return swift_workspace_ && intent.space == active_space_id_ &&
         intent.operation == AVEN_SPLIT_CLOSE_GROUP &&
         swift_workspace_->ApplySplit(intent, false, regular_window_.get());
}
bool Desktop::CommitSidebarSplitClose(
    RegularSplitIntent intent,
    std::span<const base::WeakPtr<content::WebContents>> pages) {
  if (!CanTraversePreparedSidebarClose(pages) || !swift_workspace_ ||
      intent.operation != AVEN_SPLIT_CLOSE_GROUP ||
      intent.space != active_space_id_)
    return false;
  for (const auto& page : pages) {
    const auto* state = TabState::Get(page.get());
    if (!state || state->close_committed ||
        page->GetController().GetPendingEntry())
      return false;
    for (auto* preview : QuickViews()) {
      if (preview->source_.page.get() == page.get())
        return false;
    }
  }
  const auto owner = weak_.GetWeakPtr();
  if (!swift_workspace_->ApplySplit(intent, true, regular_window_.get()) ||
      !owner)
    return false;
  // Publish one archive and selection change before retiring any live host.
  const auto retirement = std::make_shared<TabState::SplitRetirement>();
  retirement->remaining = pages.size();
  for (const auto& page : pages) {
    auto* state = TabState::Get(page.get());
    retirement->refocus |= page.get() == active_;
    state->split_retirement = retirement;
    state->close_committed = true;
    tab_closes_.at(page.get()) = TabClosePhase::kUnloading;
  }
  NotifyOtherWindowOfWorkspaceChange();
  if (owner && pages.empty())
    Update();
  for (const auto& page : pages) {
    if (owner && page && page->GetDelegate() == this)
      CloseApprovedPage(page);
  }
  return true;
}
#endif

bool Desktop::FinishChildTabClose(content::WebContents* page, bool approved) {
  auto* state = TabState::Get(page);
  auto lease = std::exchange(state->child_close_lease, std::nullopt);
  CHECK(lease);
  const bool same_document = lease->document.AsRenderFrameHostIfValid() ==
                                 page->GetPrimaryMainFrame() &&
                             lease->url == page->GetLastCommittedURL() &&
                             !page->GetController().GetPendingEntry();
  const bool retire = approved && same_document && IsCurrentSelectedClose(page);
  auto error = swift_workspace_->FinishChildTabClose(
      *regular_window_, state->id, state->page_generation, lease->token,
      retire);
  if (approved && !retire && error.empty())
    error = u"The page changed before the tab could close.";
  if (!error.empty()) {
    ShowRegularTabCloseError(std::move(error));
    return false;
  }
  state->close_committed = retire;
  return retire;
}

bool Desktop::SupportsSelectedClosePolicy() const {
  return swift_workspace_ && swift_workspace_->SupportsSelectedClosePolicy();
}

bool Desktop::IsCurrentSelectedClose(content::WebContents* page) const {
  const auto* state = TabState::Get(page);
#if BUILDFLAG(IS_WIN)
  if (state->back_close_requested && !BackOpener(page))
    return false;
#endif
  if (!state->selected_close_document)
    return true;
  const auto* document =
      state->selected_close_document->AsRenderFrameHostIfValid();
  return document && document == page->GetPrimaryMainFrame() &&
         swift_workspace_->SelectedCloseAction(regular_window_.get(), state->id,
                                               false, false) ==
             AVEN_SELECTED_CLOSE_TAB;
}

bool Desktop::HasLiveTabInAnyWindow(std::string_view id) const {
  const auto owns = [id](const Desktop& owner) {
    return std::ranges::any_of(owner.tabs_, [&](const auto& page) {
      const auto* state = TabState::Get(page.get());
      return page->GetDelegate() == &owner && state && state->id == id &&
             !state->unpresented_placeholder && !state->close_committed;
    });
  };
  if (owns(*this))
    return true;
  return std::ranges::any_of(RegularWindowOwners(), [&](const auto& other) {
    return other && other.get() != this && owns(*other);
  });
}

bool Desktop::CanCloseSelectedTab() const {
  if (!SupportsSelectedClosePolicy() || !CanTraversePageFocus() || !active_)
    return false;
  const auto* state = TabState::Get(active_);
  return state && InActiveSpace(active_) && !state->close_committed &&
         swift_workspace_->SelectedCloseAction(regular_window_.get(), state->id,
                                               false, false) ==
             AVEN_SELECTED_CLOSE_TAB;
}

int32_t Desktop::CloseSelectedTab(bool command_bar,
                                  bool library,
                                  bool tab_only) {
  if (!SupportsSelectedClosePolicy() || closing_ || !tab_closes_.empty() ||
      switching_space_ || profile_replacement_ || retiring_profile_page_) {
    return AVEN_SELECTED_CLOSE_UNAVAILABLE;
  }
#if BUILDFLAG(IS_WIN)
  // Both the WinUI command and the renderer shortcut fallback enter here.
  // An explicit close-current-tab response to Quit must stay single-tab.
  if (!tab_only && !command_bar && !library && CloseSidebarSelection())
    return AVEN_SELECTED_CLOSE_TAB;
#endif
  const auto* state = active_ ? TabState::Get(active_) : nullptr;
  if (active_ && (!state || !InActiveSpace(active_) || state->close_committed))
    return AVEN_SELECTED_CLOSE_UNAVAILABLE;
  const auto action = swift_workspace_->SelectedCloseAction(
      regular_window_.get(), state ? state->id : "", command_bar, library);
  if (tab_only && action != AVEN_SELECTED_CLOSE_TAB)
    return AVEN_SELECTED_CLOSE_UNAVAILABLE;
  if (action == AVEN_SELECTED_CLOSE_WINDOW) {
    RequestWindowClose();
  } else if (action == AVEN_SELECTED_CLOSE_TAB) {
    if (!active_)
      return AVEN_SELECTED_CLOSE_UNAVAILABLE;
    RequestTabClose(active_, true);
  }
  return action;
}

void Desktop::RequestWindowClose() {
  if (HandleRegularChildOnPrimaryClose())
    return;
  const auto owner = weak_.GetWeakPtr();
  if (RequestClose()) {
    if (owner)
      owner->CloseWindow();
  } else if (owner && !owner->closing_) {
    owner->CancelRegularRestoreCloseIntent();
  }
}

bool Desktop::CanGoBack(content::WebContents* page) const {
  if (!page || page->GetDelegate() != this || page->IsBeingDestroyed())
    return false;
  if (page->GetController().CanGoBack())
    return true;
#if BUILDFLAG(IS_WIN)
  return BackOpener(page) != nullptr;
#else
  return false;
#endif
}

#if BUILDFLAG(IS_WIN)
bool Desktop::IsBackOpenerAvailable(content::WebContents* opener,
                                    const std::string& space) const {
  if (!opener || opener->GetDelegate() != this || opener->IsBeingDestroyed() ||
      !InActiveSpace(opener) || tab_closes_.contains(opener) ||
      opener == retiring_profile_page_.get() ||
      !IsWorkspacePageAccessible(opener))
    return false;
  const auto* state = TabState::Get(opener);
  return state && !state->close_committed && state->space_id == space;
}

content::WebContents* Desktop::BackOpener(content::WebContents* page) const {
  if (!swift_workspace_ || !page || page != active_ ||
      page->GetDelegate() != this || page->IsBeingDestroyed() ||
      !InActiveSpace(page) || !IsWorkspacePageAccessible(page) ||
      page->GetController().CanGoBack() ||
      !page->GetController().GetLastCommittedEntry() ||
      page->GetController().GetPendingEntry())
    return nullptr;
  const auto* state = TabState::Get(page);
  if (!state || state->close_committed || state->pending_web_navigation ||
      !state->back_opener || state->back_opener.get() == page ||
      !IsBackOpenerAvailable(state->back_opener.get(), state->space_id) ||
      state->back_opener->GetBrowserContext() != page->GetBrowserContext() ||
      !swift_workspace_->MatchesOpener(regular_window_.get(), state->id,
                                       TabState::Get(state->back_opener.get())->id) ||
      swift_workspace_->SelectedCloseAction(regular_window_.get(), state->id,
                                            false,
                                            false) != AVEN_SELECTED_CLOSE_TAB)
    return nullptr;
  return state->back_opener.get();
}

void Desktop::BackToOpener() {
  if (!CanTraversePageFocus() || !RegularWindowHasForeground() ||
      IsCommandBarOpen() || !BackOpener(active_))
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto page = active_->GetWeakPtr();
  TabState::Get(page.get())->back_close_requested = true;
  RequestTabClose(page.get(), true);
  if (owner && page && !tab_closes_.contains(page.get()))
    TabState::Get(page.get())->back_close_requested = false;
}
#endif

void Desktop::Run(Command command) {
#if BUILDFLAG(IS_WIN)
  if (command != Command::kNewTab && command != Command::kLocation &&
      !IsWorkspacePageAccessible(active()))
    return;
#endif
  if (regular_restore_busy_ || closing_ ||
      (IsRegularChild() && !tab_closes_.empty()))
    return;
  if (command == Command::kNewTab || command == Command::kLocation) {
    space_switch_canceled_ = true;
    DismissFind(false);
    OpenCommandBar(command == Command::kNewTab || !active_);
    return;
  }
  if (command == Command::kCloseTab && SupportsSelectedClosePolicy()) {
    CloseSelectedTab(IsCommandBarOpen(), false);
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

  if (command == Command::kExplicitReload &&
      (!CanTraversePageFocus() || IsCommandBarOpen() ||
       !InActiveSpace(active_) || active_->IsBeingDestroyed())) {
    return;
  }
#if BUILDFLAG(IS_WIN)
  if (const auto* state = TabState::Get(active_);
      state &&
      (command == Command::kExplicitReload ||
       (command == Command::kReload && !active_->IsLoading())) &&
      state->pending_web_navigation) {
    ReloadPendingWebNavigation(active_->GetWeakPtr());
    return;
  }
#endif
  auto& navigation = active_->GetController();
  switch (command) {
    case Command::kCloseTab:
      RequestTabClose(active_.get());
      break;
    case Command::kBack:
      if (navigation.CanGoBack())
        navigation.GoBack();
#if BUILDFLAG(IS_WIN)
      else
        BackToOpener();
#endif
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
    case Command::kExplicitReload:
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
#if BUILDFLAG(IS_WIN)
  if (!primary_ && !pending_private_recovery_.empty()) {
    ShowRegularWindowWarning(u"Private changes need recovery",
                             u"Unlock the private Space again to save its "
                             u"recovered changes before closing Aven.");
    return false;
  }
#endif
#if BUILDFLAG(IS_WIN)
  auto* root = primary_ ? primary_.get() : this;
  if (root->space_profile_change_ &&
      root->space_profile_change_->startup_recovery) {
    closing_ = true;
    return false;
  }
#endif
  if (HasPendingSpaceProfileChange())
    return false;
#if BUILDFLAG(IS_WIN)
  if (!glance_adoptions_.empty()) {
    ShowRegularWindowWarning(u"Opening tab",
                             u"A Glance is opening here. Finish opening it, "
                             u"then close the window again.");
    return false;
  }
#endif
  if (unloading_ && tabs_.empty() && QuickViews().empty())
    return true;
  if (closing_ || !tab_closes_.empty() || profile_replacement_ ||
      retiring_profile_page_ ||
      std::ranges::any_of(QuickViews(),
                          [](const auto* preview) {
                            return preview->phase_ !=
                                   QuickViewSession::Phase::kLive;
                          }) ||
      (IsRegularChild() &&
       javascript_dialogs::AppModalDialogQueue::GetInstance()
           ->HasActiveDialog())) {
    return false;
  }
  space_switch_canceled_ = true;
  if (tabs_.empty() && QuickViews().empty()) {
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
    if (!primary_ && (!encrypted_profiles_.empty() || opening_encrypted_profile_)) {
      closing_ = true;
      CheckWindowClose();
      return false;
    }
#endif
    return true;
  }
  closing_ = true;
  // A page selected by a remaining regular owner survives this owner. The
  // transfer itself remains fail-closed; untransferred pages use normal unload.
  ReconcileRegularPageHosts();
  for (auto* preview : QuickViews()) {
    if (preview->owned_page_) {
      preview->close_document_ = {};
      close_checks_.push_back(preview->page());
    }
  }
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
#if BUILDFLAG(IS_WIN)
  if (application_close_ && !application_close_->normal_tail_started) {
    const auto key = application_close_->key;
    if (!ValidateApplicationClose(key)) {
      if (!application_close_->committing)
        CancelApplicationClose(key);
      else
        ApplicationCloseRetired(false);
      return;
    }
  }
#endif

#if BUILDFLAG(IS_WIN)
  if (!primary_ && !pending_private_recovery_.empty()) {
    closing_ = false;
    CancelRegularRestoreCloseIntent();
    close_checks_.clear();
    const auto owner = weak_.GetWeakPtr();
    PrivateSpaceAccessChanged();
    if (!owner)
      return;
    ShowRegularWindowWarning(u"Private changes need recovery",
                             u"Unlock the private Space again to save its "
                             u"recovered changes before closing Aven.");
    return;
  }
#endif
#if BUILDFLAG(IS_WIN)
  if (space_profile_change_ && space_profile_change_->startup_recovery)
    return;
#endif
  while (!close_checks_.empty()) {
    auto* page = close_checks_.back().get();
    close_checks_.pop_back();
    if (auto* preview = QuickViewForPage(page))
      preview->close_document_ =
          page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    if (page->NeedToFireBeforeUnload() ||
        DevToolsWindow::NeedsToInterceptBeforeUnload(page)) {
      checking_page_ = page;
      if (quick_view_) {
        const auto owner = weak_.GetWeakPtr();
        const auto session = quick_view_->weak_.GetWeakPtr();
        const auto retained_page = page->GetWeakPtr();
        const bool shown = SetQuickViewPromptPresented(true);
        if (!owner)
          return;
        if (!shown || !session || !retained_page ||
            quick_view_.get() != session.get()) {
#if BUILDFLAG(IS_WIN)
          if (application_close_) {
            CancelApplicationClose(application_close_->key);
            return;
          }
#endif
          checking_page_ = nullptr;
          closing_ = false;
          CancelRegularRestoreCloseIntent();
          close_checks_.clear();
          return;
        }
      }
      if (!DevToolsWindow::InterceptPageBeforeUnload(page))
        page->DispatchBeforeUnload(false);
      return;
    }
  }
#if BUILDFLAG(IS_WIN)
  if (application_close_ && !application_close_->committing) {
    application_close_->prepared = true;
    auto ready = std::move(application_close_->ready);
    if (ready)
      std::move(ready).Run(true);
    return;
  }
#endif
  if (regular_window_ && regular_window_->borrowed_tab &&
#if BUILDFLAG(IS_WIN)
      !application_close_ &&
#endif
      !parts_->ReturnBorrowedTab(*this)) {
    closing_ = false;
    CancelRegularRestoreCloseIntent();
    ShowRegularWindowWarning(
        u"Could not close window",
        u"Could not return this tab. Try closing the window again.");
    return;
  }
  if (const auto previews = QuickViews(); !previews.empty()) {
    const auto owner = weak_.GetWeakPtr();
    const bool started = previews.front()->StartClose(true);
    if (!owner)
      return;
    if (!started) {
      closing_ = false;
      CancelRegularRestoreCloseIntent();
#if BUILDFLAG(IS_WIN)
      if (application_close_)
        ApplicationCloseRetired(false);
#endif
      return;
    }
    return;  // Resume only after this exact child actually retires.
  }
#if BUILDFLAG(IS_WIN)
  if (application_close_)
    application_close_->normal_tail_started = true;
#endif
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  if (!primary_ && opening_encrypted_profile_) {
    CancelPrivateSpaceOpen();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(&Desktop::CheckWindowClose, weak_.GetWeakPtr()), base::Milliseconds(100));
    return;
  }
  if (!primary_ && !encrypted_profiles_.empty()) {
    SealPrivateSpace({});
    return;
  }
#endif
  DismissFind(false);
  unloading_ = true;
  std::vector<base::WeakPtr<content::WebContents>> pages;
  for (const auto& tab : tabs_)
    pages.push_back(tab->GetWeakPtr());
  const auto owner = weak_.GetWeakPtr();
  for (const auto& page : pages) {
    if (!owner)
      return;
    CloseApprovedPage(page);
  }
  if (owner && tabs_.empty() && QuickViews().empty())
    CloseWindow();
}

void Desktop::QueueRegularCloseRecovery() {
  if (!SupportsMultipleRegularWindows())
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Desktop> owner) {
                       if (!owner || owner->closing_ || owner->unloading_ ||
                           owner->quick_view_ || !owner->CanTraversePageFocus())
                         return;
                       owner->RestoreSpace(
                           owner->swift_workspace_->Space(
                               {}, owner->regular_window_.get()),
                           false);
                       // The platform callback retains its existing exact
                       // current renderer, document, foreground, native-focus
                       // and intervening-input guards.
                       if (owner)
                         owner->FocusRegularTabWhenActive(owner->active());
                     },
                     weak_.GetWeakPtr()));
}

void Desktop::BeforeUnloadFired(content::WebContents* page,
                                bool proceed,
                                bool* proceed_to_fire_unload) {
  *proceed_to_fire_unload = false;
  if (!page || (page->GetDelegate() != this && !QuickViewForPage(page)))
    return;
  for (auto* preview : QuickViews()) {
    if (preview->checking_source_ && preview->source_.page.get() == page) {
      DevToolsWindow::OnPageCloseCanceled(page);
      preview->SourceConsent(proceed);
      return;
    }
  }
  if (IsPendingSpaceProfileUnload(page)) {
    const auto request = space_profile_change_;
    request->waiting = false;
    if (proceed)
      ++request->checked;
    DevToolsWindow::OnPageCloseCanceled(page);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](std::shared_ptr<SpaceProfileChange> pending, bool proceed) {
              auto owner = pending->initiator;
              if (owner && owner->space_profile_change_ == pending)
                owner->AdvanceSpaceProfileChange({}, proceed);
            },
            request, proceed));
    return;
  }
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
#if BUILDFLAG(IS_WIN)
  if (application_close_ && closing_ && !unloading_ && page == checking_page_) {
    const auto key = application_close_->key;
    const bool approved = proceed && ValidateApplicationClose(key);
    checking_page_ = nullptr;
    DevToolsWindow::OnPageCloseCanceled(page);
    const auto weak = weak_.GetWeakPtr();
    if (quick_view_ && !SetQuickViewPromptPresented(false)) {
      if (weak)
        CancelApplicationClose(key);
      return;
    }
    if (!weak)
      return;
    if (!approved) {
      CancelApplicationClose(key);
      return;
    }
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&Desktop::CheckWindowClose, weak));
    return;
  }
#endif
  if (closing_ && !unloading_ && page == checking_page_) {
    if (auto* preview = QuickViewForPage(page)) {
      proceed = proceed &&
                preview->close_document_.AsRenderFrameHostIfValid() ==
                    page->GetPrimaryMainFrame() &&
                !page->GetController().GetPendingEntry();
    }
    if (quick_view_) {
      if (page == quick_view_->page()) {
        proceed = proceed &&
                  quick_view_->close_document_.AsRenderFrameHostIfValid() ==
                      page->GetPrimaryMainFrame() &&
                  !page->GetController().GetPendingEntry();
      }
      const auto owner = weak_.GetWeakPtr();
      const auto session = quick_view_->weak_.GetWeakPtr();
      const auto retained_page = page->GetWeakPtr();
      const bool resumed = SetQuickViewPromptPresented(false);
      if (!owner)
        return;
      if (!session || !retained_page || quick_view_.get() != session.get()) {
        checking_page_ = nullptr;
        closing_ = false;
        CancelRegularRestoreCloseIntent();
        close_checks_.clear();
        return;
      }
      session->prompt_resume_pending_ = !resumed;
      if (!resumed) {
        proceed = false;
        if (!session->presentation_failed_)
          session->error_ =
              u"The preview is still open. Restore this window to show it "
              u"again.";
      }
    }
    checking_page_ = nullptr;
    DevToolsWindow::OnPageCloseCanceled(page);
    if (proceed) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Desktop::CheckWindowClose, weak_.GetWeakPtr()));
    } else {
      closing_ = false;
      CancelRegularRestoreCloseIntent();
      close_checks_.clear();
      QueueRegularCloseRecovery();
      RefreshQuickViewPresentation();
    }
    return;
  }
  const auto tab = tab_closes_.find(page);
  if (tab == tab_closes_.end() || tab->second != TabClosePhase::kChecking)
    return;
  auto* state = TabState::Get(page);
#if BUILDFLAG(IS_WIN)
  if (state && state->renderer_close_profile) {
    const auto owner = weak_.GetWeakPtr();
    const auto retained = page->GetWeakPtr();
    const bool close = FinishRendererTabClose(page, proceed);
    if (!owner || !retained)
      return;
    const auto pending = tab_closes_.find(page);
    if (pending == tab_closes_.end())
      return;
    if (close) {
      pending->second = TabClosePhase::kUnloading;
      *proceed_to_fire_unload = true;
      StopDeviceCapture(page);
    } else {
      DevToolsWindow::OnPageCloseCanceled(page);
      TabState::Get(page)->selected_close_document.reset();
      tab_closes_.erase(pending);
    }
    return;
  }
#endif
  const bool close =
#if BUILDFLAG(IS_WIN)
      state && state->workspace_close ? FinishWorkspaceTabClose(page, proceed) :
#endif
      state && state->cross_pin_close ? FinishCrossOwnerPinClose(page, proceed)
      : IsRegularChild()
          ? FinishChildTabClose(page, proceed)
          : proceed && (!swift_workspace_ ||
                        (IsCurrentSelectedClose(page) && CommitTabClose(page)));
  if (close) {
    tab->second = TabClosePhase::kUnloading;
    *proceed_to_fire_unload = true;
#if BUILDFLAG(IS_WIN)
    StopDeviceCapture(page);
#endif
    return;
  }
  DevToolsWindow::OnPageCloseCanceled(page);
  if (swift_workspace_) {
    TabState::Get(page)->selected_close_document.reset();
#if BUILDFLAG(IS_WIN)
    TabState::Get(page)->back_close_requested = false;
#endif
  }
  tab_closes_.erase(tab);
}

void Desktop::CloseContents(content::WebContents* page) {
  if (!page || page->GetDelegate() != this)
    return;
  if (std::ranges::any_of(retiring_space_pages_, [page](const auto& value) {
        return value.get() == page;
      })) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
            [](base::WeakPtr<Desktop> owner,
               base::WeakPtr<content::WebContents> page) {
              if (owner && page)
                std::erase_if(owner->retiring_space_pages_,
                              [&](const auto& value) {
                                return value.get() == page.get();
                              });
            }, weak_.GetWeakPtr(), page->GetWeakPtr()));
    return;
  }
  if (HasPendingSpaceProfileChange())
    return;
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
#if BUILDFLAG(IS_WIN)
  if (!closing_) {
    auto* state = TabState::Get(page);
    if (state && state->renderer_adopted && !state->close_committed) {
      BeginRendererTabClose(page);
      return;
    }
  }
#endif
  if (IsRegularChild() && !closing_ && retiring_profile_page_.get() != page) {
    const auto close = tab_closes_.find(page);
    if (close == tab_closes_.end() ||
        close->second != TabClosePhase::kUnloading)
      return;
  }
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
    if (state->close_committed) {
      NotifyOtherWindowOfWorkspaceChange();
      return true;
    }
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
  const auto owner = weak_.GetWeakPtr();
  std::string closed_id;
  std::string closed_space;
  bool close_window_if_last = false;
  const bool was_active_space = InActiveSpace(page);
  const bool was_selected = active_ == page;
  const auto* original_state = TabState::Get(page);
  const bool preserve_pin_focus =
      original_state && original_state->preserve_pin_close_focus;
  const bool requires_owned_focus =
      IsRegularChild() || (original_state && original_state->renderer_adopted)
#if BUILDFLAG(IS_WIN)
      || (original_state && original_state->back_close_requested)
#endif
      ;
#if BUILDFLAG(IS_WIN)
  const auto back_opener =
      original_state && original_state->back_close_requested
          ? original_state->back_opener
          : base::WeakPtr<content::WebContents>();
#endif
  bool renderer_close_committed = false;
#if BUILDFLAG(IS_WIN)
  renderer_close_committed = original_state &&
                             original_state->close_committed &&
                             original_state->renderer_close_profile.has_value();
#endif
  if (swift_workspace_ && !closing_) {
    auto* state = TabState::Get(page);
    if (!state || (IsRegularChild() && !state->close_committed))
      return;
    closed_id = state->id;
    closed_space = state->space_id;
    if (!IsRegularChild() && !CommitTabClose(page)) {
      if (owner && closing && page->GetDelegate() == this) {
        tab_closes_.erase(page);
        TabState::Get(page)->selected_close_document.reset();
      }
      return;
    }
    if (!owner || !closing || page->GetDelegate() != this)
      return;
    state = TabState::Get(page);
    close_window_if_last =
        state->close_committed && state->selected_close_document.has_value();
  }
  if (find_ && find_->web_contents() == page)
    DismissFind(false);
  if (!owner || !closing || page->GetDelegate() != this)
    return;
  found = std::ranges::find(tabs_, page,
                            &std::unique_ptr<content::WebContents>::get);
  if (found == tabs_.end())
    return;
  const size_t index = found - tabs_.begin();
  auto closing_page = std::move(*found);
  tab_closes_.erase(page);
  tabs_.erase(found);
  if (IsRegularChild() && !closing_)
    regular_window_->tab_ids.erase(closed_id);
  if (swift_workspace_ && !closing_) {
    if (was_active_space)
      active_ = nullptr;
#if BUILDFLAG(IS_WIN)
    if (was_selected && was_active_space &&
        IsBackOpenerAvailable(back_opener.get(), closed_space)) {
      swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB,
                               TabState::Get(back_opener.get())->id,
                               regular_window_.get());
    }
#endif
    for (const auto& saved :
         swift_workspace_->Space(closed_space, regular_window_.get()).tabs) {
      if (saved.id == closed_id &&
          (!IsRegularChild() || SupportsMultipleRegularWindows()) &&
          !TabInOtherWindow(saved.id) && LoadedProfile(saved.profile_id)) {
        RestoreTab(saved.id, closed_space, saved.profile_id, saved.raw_url,
                   saved.title, was_active_space && saved.selected,
                   saved.pending_web_navigation);
        if (!owner)
          return;
        const auto replacement =
            std::ranges::find_if(tabs_, [&](const auto& candidate) {
              const auto* state = TabState::Get(candidate.get());
              return candidate->GetDelegate() == this && state &&
                     state->id == closed_id && state->space_id == closed_space;
            });
        if (replacement != tabs_.end()) {
          const auto position =
              tabs_.begin() + std::min(index, tabs_.size() - 1);
          if (replacement > position)
            std::rotate(position, replacement, replacement + 1);
          else if (replacement < position)
            std::rotate(replacement, replacement + 1, position + 1);
        }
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
#if BUILDFLAG(IS_WIN)
  if (!closing_ && original_state && original_state->split_retirement) {
    const auto& retirement = original_state->split_retirement;
    --retirement->remaining;
    if (!retirement->remaining && was_active_space)
      FocusActive(retirement->refocus && CanFocusAfterSpaceSwitch());
    return;
  }
#endif
  if (closing_) {
    Update();
  } else if (was_active_space) {
    FocusActive(was_selected && !preserve_pin_focus &&
                (!requires_owned_focus || CanFocusAfterSpaceSwitch()));
  }
  if (!owner)
    return;
  if (IsRegularChild() && !closing_) {
    closing_page.reset();
    if (!owner)
      return;
    NotifyOtherWindowOfWorkspaceChange();
  } else if ((preserve_pin_focus || renderer_close_committed) && !closing_) {
    NotifyOtherWindowOfWorkspaceChange();
  }
  if (!owner)
    return;
  if (unloading_ && tabs_.empty() && QuickViews().empty()) {
    CloseWindow();
  } else if (close_window_if_last && !closing_) {
    closing_page.reset();
    const auto remaining = swift_workspace_->HasOpenTabs(
        regular_window_.get(), closed_id, this,
        [](void* context, const char* id) -> int32_t {
          return static_cast<Desktop*>(context)->HasLiveTabInAnyWindow(id);
        });
    if (remaining && !*remaining)
      RequestWindowClose();
  }
}

#if BUILDFLAG(IS_WIN)
bool Desktop::ArmPendingWebNavigationRetry(
    base::WeakPtr<content::WebContents> page,
    bool reload) {
  if (!page || page.get() != active_ || page->GetDelegate() != this ||
      page->IsBeingDestroyed() || !CanTraversePageFocus() ||
      !RegularWindowHasForeground() || !InActiveSpace(page.get()) ||
      !SupportsPendingWebNavigation() || quick_view_ ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()->HasActiveDialog())
    return false;
  auto* state = TabState::Get(page.get());
  auto* frame = page->GetPrimaryMainFrame();
  const auto* profile = ProfileID(page.get());
  if (!state || !frame || !profile || state->close_committed ||
      !state->pending_web_navigation || !state->attempted_pending_load ||
      state->committed_profile_url.is_valid() ||
      (!reload &&
       (page->IsLoading() || page->GetController().GetPendingEntry())))
    return false;
  const auto owner = weak_.GetWeakPtr();
  const auto retained = state->GetWeakPtr();
  const auto document = frame->GetWeakDocumentPtr();
  const auto id = state->id;
  const auto space_id = state->space_id;
  const auto address = state->saved_url;
  const auto actual_profile = *profile;
  const auto space = swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (!owner || !page || !retained || page.get() != active_ ||
      page->GetDelegate() != this || !CanTraversePageFocus() ||
      !RegularWindowHasForeground() || !InActiveSpace(page.get()) ||
      !document.AsRenderFrameHostIfValid() ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
      retained->saved_url != address || !retained->pending_web_navigation ||
      retained->committed_profile_url.is_valid() ||
      (!reload &&
       (page->IsLoading() || page->GetController().GetPendingEntry())) ||
      space.space_id != space_id || tab == space.tabs.end() || !tab->selected ||
      tab->url != address || tab->profile_id != actual_profile ||
      !tab->pending_web_navigation ||
      LoadedProfile(actual_profile) != page->GetBrowserContext())
    return false;
  // Only this explicit intent arms a fresh attempt. Failed automatic completion
  // leaves attempted_pending_load set, preventing layout/loading retry loops.
  retained->attempted_pending_load = false;
  retained->pending_navigation_id = 0;
  retained->pending_initiator.reset();
  return true;
}

void Desktop::ReloadPendingWebNavigation(
    base::WeakPtr<content::WebContents> page) {
  auto* state = page ? TabState::Get(page.get()) : nullptr;
  if (!state || state->close_committed || !state->pending_web_navigation)
    return;
  if (!state->committed_profile_url.is_valid()) {
    if (ArmPendingWebNavigationRetry(page, true))
      LoadVisiblePage(page.get());
    return;
  }
  auto* frame = page->GetPrimaryMainFrame();
  if (!frame)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto retained = state->GetWeakPtr();
  const auto document = frame->GetWeakDocumentPtr();
  const auto id = state->id;
  const auto space_id = state->space_id;
  const auto committed = state->committed_profile_url;
  const auto* profile = ProfileID(page.get());
  if (!profile)
    return;
  const auto actual_profile = *profile;
  const auto current = [&] {
    return owner && page && retained && page.get() == active_ &&
           page->GetDelegate() == this && !page->IsBeingDestroyed() &&
           CanTraversePageFocus() && RegularWindowHasForeground() &&
           InActiveSpace(page.get()) && !quick_view_ &&
           !javascript_dialogs::AppModalDialogQueue::GetInstance()
                ->HasActiveDialog() &&
           document.AsRenderFrameHostIfValid() &&
           document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame() &&
           page->GetLastCommittedURL() == committed &&
           !retained->close_committed && retained->id == id &&
           retained->space_id == space_id &&
           LoadedProfile(actual_profile) == page->GetBrowserContext();
  };
  if (!current())
    return;
  RetryProfileAcknowledgment(page.get());
  if (!current())
    return;
  if (retained->pending_web_navigation) {
    ShowRegularWindowWarning(u"Reload",
                             u"Could not save the page. Try Reload again.");
    return;
  }
  const auto space = swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab = std::ranges::find(space.tabs, id, &WorkspaceSpace::Tab::id);
  if (!current() || space.space_id != space_id || tab == space.tabs.end() ||
      !tab->selected || tab->pending_web_navigation || tab->url != committed ||
      tab->profile_id != actual_profile ||
      !swift_workspace_->CanNavigate(committed, actual_profile, id,
                                     regular_window_.get()) ||
      !current())
    return;
  // ACK recovery and this user request are one intent. Reload only its retained
  // document, never whichever page a reentrant callback may have selected.
  page->GetController().Reload(content::ReloadType::NORMAL, true);
}

void Desktop::WebContentsCreated(
    content::WebContents* source,
    const content::GlobalRenderFrameHostId& opener_id,
    const std::string&,
    const GURL&,
    content::WebContents* created) {
  auto* creator = content::RenderFrameHost::FromID(opener_id);
  if (!SupportsRendererTabAdoption() || !source || !created || !creator ||
      source->GetDelegate() != this ||
      content::WebContents::FromRenderFrameHost(creator) != source ||
      !creator->IsRenderFrameLive() ||
      source->GetBrowserContext() != created->GetBrowserContext())
    return;
  InitializeRegularPageFavicon(created);
  created->SetUserData(&kRendererCreatedSourceKey,
                       std::make_unique<RendererCreatedSource>(
                           source->GetWeakPtr(),
                           source->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                           creator->GetWeakDocumentPtr()));
}

bool Desktop::SupportsRendererTabAdoption() const {
  return swift_workspace_ && swift_workspace_->SupportsRendererTabs() &&
         swift_workspace_->SupportsTabClose() &&
         SupportsMultipleRegularWindows() &&
         (!IsRegularChild() ||
          (regular_window_ && swift_workspace_->SupportsChildTabClose()));
}

bool Desktop::IsOwnedRendererTab(content::WebContents* page,
                                 bool completing_close) const {
  if (!SupportsRendererTabAdoption() || closing_ || !page ||
      page->IsBeingDestroyed() || page->IsCrashed() ||
      page->GetDelegate() != this ||
      std::ranges::find(tabs_, page,
                        &std::unique_ptr<content::WebContents>::get) ==
          tabs_.end())
    return false;
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  const auto close = tab_closes_.find(page);
  const bool owned_close =
      completing_close && state && state->renderer_close_profile &&
      state->child_close_lease && close != tab_closes_.end() &&
      close->second == TabClosePhase::kChecking;
  if ((completing_close && !owned_close) || !state ||
      !state->renderer_adopted || state->close_committed ||
      (state->child_close_lease && !owned_close) ||
      state->selected_close_document || state->pending_web_navigation ||
      !profile || LoadedProfile(*profile) != page->GetBrowserContext() ||
      !LoadedProfile(*profile)->IsRegularProfile() ||
      LoadedProfile(*profile)->IsOffTheRecord() ||
      (tab_closes_.contains(page) && !owned_close))
    return false;
  const auto space =
      swift_workspace_->Space(state->space_id, regular_window_.get());
  const auto tab =
      std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
  if (space.space_id != state->space_id || tab == space.tabs.end() ||
      tab->profile_id != *profile || tab->pending_web_navigation ||
      TabInOtherWindow(state->id))
    return false;
  const auto owners = RegularWindowOwners();
  const auto host = RegularPageHost(state->id, owners, false);
  return host && (*host == -1 ||
                  (*host >= 0 && static_cast<size_t>(*host) < owners.size() &&
                   owners[*host].get() == this));
}

content::WebContents* Desktop::AdoptRendererTab(
    content::WebContents* source,
    std::unique_ptr<content::WebContents> page,
    bool foreground,
    bool resume_created) {
  auto* frame = source ? source->GetPrimaryMainFrame() : nullptr;
  auto* state = source ? TabState::Get(source) : nullptr;
  const auto* profile = source ? ProfileID(source) : nullptr;
  if (!SupportsRendererTabAdoption() || !source || !frame || !state ||
      !profile || source->IsBeingDestroyed() || source->IsCrashed() || !page ||
      page->IsBeingDestroyed() || page->IsCrashed() ||
      page->GetBrowserContext() != source->GetBrowserContext() ||
      page->GetUserData(&kNavigationCheckKey) || page->GetDelegate() ||
      !frame->IsRenderFrameLive() || !InActiveSpace(source) ||
      !CanTraversePageFocus() || state->close_committed ||
      state->pending_web_navigation || state->child_close_lease ||
      state->selected_close_document ||
      LoadedProfile(*profile) != source->GetBrowserContext())
    return nullptr;
  const auto owner = weak_.GetWeakPtr();
  const auto opener = source->GetWeakPtr();
  const auto document = frame->GetWeakDocumentPtr();
  const auto source_state = state->GetWeakPtr();
  const auto source_profile = *profile;
  const auto space_id = state->space_id;
  const auto* witness = static_cast<const RendererCreatedSource*>(
      page->GetUserData(&kRendererCreatedSourceKey));
  if ((resume_created && !witness) ||
      (witness && (witness->page.get() != source ||
                   witness->primary.AsRenderFrameHostIfValid() != frame)))
    return nullptr;
  const auto creator =
      witness ? witness->creator : std::optional<content::WeakDocumentPtr>();
  const auto source_current = [&] {
    return owner && opener && source_state && !closing_ &&
           !opener->IsBeingDestroyed() && !opener->IsCrashed() &&
           opener->GetDelegate() == this &&
           document.AsRenderFrameHostIfValid() ==
               opener->GetPrimaryMainFrame() &&
           TabState::Get(opener.get()) == source_state.get() &&
           !source_state->close_committed && !source_state->child_close_lease &&
           !source_state->selected_close_document &&
           !source_state->pending_web_navigation &&
           LoadedProfile(source_profile) == opener->GetBrowserContext() &&
           (!creator ||
            (creator->AsRenderFrameHostIfValid() &&
             content::WebContents::FromRenderFrameHost(
                 creator->AsRenderFrameHostIfValid()) == opener.get()));
  };
  if (!RegularPageMounted(source) || !source_current())
    return nullptr;
  if (!CanFocusAfterSpaceSwitch() || !source_current())
    return nullptr;
  if (!PrepareRegularTabHost() || !source_current())
    return nullptr;
  const std::string proposed =
      base::ToUpperASCII(base::Uuid::GenerateRandomV4().AsLowercaseString());
  auto [id, error] = swift_workspace_->AdoptRendererTab(
      space_id, state->id, source_profile, proposed, page->GetVisibleURL(),
      page->GetTitle(), foreground, regular_window_.get());
  if (!owner)
    return nullptr;
  if (id.empty()) {
    if (!error.empty())
      ShowRegularWindowWarning(u"New tab", std::move(error));
    return nullptr;
  }
  if (!source_current() ||
      opener->GetBrowserContext() != page->GetBrowserContext() ||
      LoadedProfile(source_profile) != page->GetBrowserContext() ||
      OwnsTab(id) || HasLiveTabInAnyWindow(id))
    return nullptr;
  const auto snapshot =
      swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab =
      std::ranges::find(snapshot.tabs, id, &WorkspaceSpace::Tab::id);
  if (snapshot.space_id != space_id || tab == snapshot.tabs.end() ||
      tab->profile_id != source_profile || tab->pending_web_navigation)
    return nullptr;
  const auto saved = *tab;
  auto retained = page->GetWeakPtr();
  page->RemoveUserData(&kRendererCreatedSourceKey);
  Add(std::move(page), foreground, id, space_id);
  auto* adopted = TabState::Get(retained.get());
  adopted->renderer_adopted = true;
  adopted->back_opener = opener;
  adopted->saved_url = saved.url;
  adopted->saved_title = saved.title;
  // Chromium already owns this document/navigation. Publishing cannot load it.
  adopted->load_saved_url = false;
  if (!IsOwnedRendererTab(retained.get()))
    return nullptr;
  if (!foreground)
    retained->WasHidden();
  NotifyOtherWindowOfWorkspaceChange();
  if (!owner || !retained)
    return nullptr;
  Update();
  if (!owner || !retained || !IsOwnedRendererTab(retained.get()))
    return nullptr;
  if (foreground && active_ == retained.get() &&
      InActiveSpace(retained.get())) {
    const bool focused_owner = RegularWindowHasForeground();
    if (!owner || !retained)
      return nullptr;
    const bool focus_available = CanFocusAfterSpaceSwitch();
    if (!owner || !retained)
      return nullptr;
    if (focused_owner && focus_available && active_ == retained.get() &&
        IsOwnedRendererTab(retained.get()))
      retained->Focus();
  }
  if (!owner || !retained)
    return nullptr;
  if (!foreground)
    ShowCreatedTabToast(space_id, id, false);
  if (!owner || !retained)
    return nullptr;
  if (resume_created) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner,
               base::WeakPtr<content::WebContents> page) {
              if (owner && page && owner->IsOwnedRendererTab(page.get()))
                page->ResumeLoadingCreatedWebContents();
            },
            owner, retained));
  }
  return retained.get();
}

void Desktop::BeginRendererTabClose(content::WebContents* page) {
  if (!IsOwnedRendererTab(page) || !CanTraversePageFocus() || unloading_ ||
      quick_view_ || page->GetController().GetPendingEntry())
    return;
  auto* state = TabState::Get(page);
  auto* frame = page->GetPrimaryMainFrame();
  const auto* profile = ProfileID(page);
  if (!frame || !frame->IsRenderFrameLive() || !profile)
    return;
  const auto owner = weak_.GetWeakPtr();
  const auto retained = page->GetWeakPtr();
  const auto current_state = state->GetWeakPtr();
  const auto actual_profile = *profile;
  const auto document = frame->GetWeakDocumentPtr();
  const auto address = page->GetLastCommittedURL();
  if (state->page_generation.empty())
    state->page_generation = base::Uuid::GenerateRandomV4().AsLowercaseString();
  auto [token, error] = swift_workspace_->BeginTabClose(
      regular_window_.get(), state->id, state->page_generation);
  if (!owner || !retained || !current_state)
    return;
  if (token.empty()) {
    ShowRegularWindowWarning(u"Could not close tab", std::move(error));
    return;
  }
  if (!IsOwnedRendererTab(page) || !CanTraversePageFocus() ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
      page->GetLastCommittedURL() != address ||
      page->GetController().GetPendingEntry()) {
    swift_workspace_->FinishTabClose(regular_window_.get(), state->id,
                                     state->page_generation, token, false);
    return;
  }
  state->child_close_lease =
      TabState::CloseLease{std::move(token), document, address};
  state->renderer_close_profile = actual_profile;
  state->selected_close_document.reset();
  state->preserve_pin_close_focus = active_ != page || !InActiveSpace(page);
  space_switch_canceled_ = true;
  tab_closes_.emplace(page, TabClosePhase::kChecking);
  if (!DevToolsWindow::InterceptPageBeforeUnload(page))
    page->DispatchBeforeUnload(false);
}

bool Desktop::FinishRendererTabClose(content::WebContents* page,
                                     bool approved) {
  auto* state = TabState::Get(page);
  const auto profile = state->renderer_close_profile;
  const auto lease = state->child_close_lease;
  CHECK(profile && lease);
  const auto owner = weak_.GetWeakPtr();
  const auto retained = page->GetWeakPtr();
  const auto current_state = state->GetWeakPtr();
  const bool valid = IsOwnedRendererTab(page, true) && !unloading_ &&
                     !switching_space_ && !regular_restore_busy_ &&
                     !profile_replacement_ && !retiring_profile_page_ &&
                     !quick_view_ &&
                     lease->document.AsRenderFrameHostIfValid() ==
                         page->GetPrimaryMainFrame() &&
                     lease->url == page->GetLastCommittedURL() &&
                     !page->GetController().GetPendingEntry() &&
                     ProfileID(page) && *ProfileID(page) == *profile;
  state->renderer_close_profile.reset();
  state->child_close_lease.reset();
  auto error = swift_workspace_->FinishTabClose(
      regular_window_.get(), state->id, state->page_generation, lease->token,
      approved && valid);
  if (!owner || !retained || !current_state ||
      TabState::Get(page) != current_state.get())
    return false;
  const bool retire = approved && valid && error.empty();
  state->close_committed = retire;
  if (retire)
    state->renderer_close_profile =
        profile;  // Retain publication intent until Remove.
  if (!retire) {
    state->preserve_pin_close_focus = false;
    if (approved) {
      if (error.empty())
        error = u"The page changed before the tab could close. Try again.";
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&Desktop::ShowRegularWindowWarning, owner,
                                    std::u16string(u"Could not close tab"),
                                    std::move(error)));
    }
  }
  return retire;
}

bool Desktop::RouteRendererProfileReplacement(
    content::NavigationHandle& navigation) {
  auto* page = navigation.GetWebContents();
  auto* state = TabState::Get(page);
  if (!IsOwnedRendererTab(page) || !state || !IsPageURL(navigation.GetURL()) ||
      state->navigation_id != navigation.GetNavigationId() ||
      !swift_workspace_->RendererProfileMismatch(navigation.GetURL(),
                                                 *ProfileID(page), state->id,
                                                 regular_window_.get()))
    return false;
  const auto owner = weak_.GetWeakPtr();
  const auto retained = page->GetWeakPtr();
  const auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  if (navigation.GetRequestMethod() != "GET" || navigation.IsPost() ||
      navigation.GetPostData()) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<Desktop> owner,
                          base::WeakPtr<content::WebContents> page,
                          content::WeakDocumentPtr document) {
                         if (owner && page &&
                             owner->IsOwnedRendererTab(page.get()) &&
                             document.AsRenderFrameHostIfValid() ==
                                 page->GetPrimaryMainFrame())
                           owner->ShowRendererProfileWarning();
                       },
                       owner, retained, document));
    return true;
  }
  if (profile_replacement_ || retiring_profile_page_ || !tab_closes_.empty() ||
      regular_restore_busy_ || unloading_ || switching_space_ || quick_view_)
    return true;
  const auto snapshot =
      swift_workspace_->Space(state->space_id, regular_window_.get());
  const auto tab =
      std::ranges::find(snapshot.tabs, state->id, &WorkspaceSpace::Tab::id);
  if (snapshot.space_id != state->space_id || tab == snapshot.tabs.end())
    return false;
  auto route = std::make_unique<ProfileReplacement>(
      ProfileReplacement{retained,
                         document,
                         navigation.GetNavigationId(),
                         page->GetLastCommittedURL(),
                         navigation.GetURL(),
                         *ProfileID(page),
                         {}});
  route->renderer_source = *tab;
  route->renderer_space = snapshot.space_id;
  profile_replacement_ = std::move(route);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&Desktop::PrepareRendererProfileReplacement,
                                owner, navigation.GetNavigationId()));
  return true;
}

bool Desktop::RecheckRendererProfileReplacement() const {
  if (!profile_replacement_ || !profile_replacement_->renderer_source)
    return false;
  const auto& route = *profile_replacement_;
  auto* page = route.page.get();
  const bool owned = route.manager ? page && IsWorkspacePageAccessible(page) &&
                                         route.manager_current &&
                                         route.manager_current.Run()
                                   : IsOwnedRendererTab(page);
  if (!owned || unloading_ || switching_space_ || regular_restore_busy_ ||
      IsQuickViewPresented() || !tab_closes_.empty() ||
      route.document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame() ||
      route.source != page->GetLastCommittedURL())
    return false;
  const auto* state = TabState::Get(page);
  const auto snapshot =
      swift_workspace_->Space(route.renderer_space, regular_window_.get());
  const auto tab = std::ranges::find(snapshot.tabs, route.renderer_source->id,
                                     &WorkspaceSpace::Tab::id);
  return state->navigation_id == route.navigation &&
         state->space_id == route.renderer_space &&
         snapshot.space_id == route.renderer_space &&
         tab != snapshot.tabs.end() &&
         tab->profile_id == route.renderer_source->profile_id &&
         tab->raw_url == route.renderer_source->raw_url &&
         tab->pending_web_navigation ==
             route.renderer_source->pending_web_navigation &&
         (!route.manager ||
          (IsWorkspaceProfileAccessible(route.target_profile) &&
           swift_workspace_->ManagerWebsiteChoice(route.renderer_space, *tab,
                                                  route.target_profile,
                                                  regular_window_.get()))) &&
         swift_workspace_->RendererProfileMismatch(
             route.destination, route.source_profile, state->id,
             regular_window_.get());
}

void Desktop::PrepareRendererProfileReplacement(int64_t navigation_id) {
  if (!profile_replacement_ ||
      profile_replacement_->navigation != navigation_id ||
      !profile_replacement_->renderer_source)
    return;
  if (!RecheckRendererProfileReplacement() ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()
          ->HasActiveDialog()) {
    profile_replacement_.reset();
    return;
  }
  auto* page = profile_replacement_->page.get();
  if (page->NeedToFireBeforeUnload() ||
      DevToolsWindow::NeedsToInterceptBeforeUnload(page)) {
    profile_replacement_->waiting_for_unload = true;
    if (!DevToolsWindow::InterceptPageBeforeUnload(page))
      page->DispatchBeforeUnload(false);
    return;
  }
  FinishRendererProfileReplacement(navigation_id, true);
}

void Desktop::FinishRendererProfileReplacement(int64_t navigation_id,
                                               bool approved) {
  if (!profile_replacement_ ||
      profile_replacement_->navigation != navigation_id ||
      !profile_replacement_->renderer_source)
    return;
  if (!approved || !RecheckRendererProfileReplacement()) {
    profile_replacement_.reset();
    return;
  }
  const auto owner = weak_.GetWeakPtr();
  const auto page = profile_replacement_->page;
  const auto document = profile_replacement_->document;
  const auto source = *profile_replacement_->renderer_source;
  const auto space_id = profile_replacement_->renderer_space;
  const auto destination = profile_replacement_->destination;
  const auto expected_profile = profile_replacement_->target_profile;
  auto [id, error] = swift_workspace_->ReplaceRendererTab(
      space_id, source, destination, regular_window_.get(), expected_profile);
  if (!owner)
    return;
  profile_replacement_.reset();
  if (id.empty()) {
    ShowRegularWindowWarning(u"Website Profile", std::move(error));
    return;
  }
  const auto snapshot =
      swift_workspace_->Space(space_id, regular_window_.get());
  const auto tab =
      std::ranges::find(snapshot.tabs, id, &WorkspaceSpace::Tab::id);
  if (!page || page->GetDelegate() != this ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
      snapshot.space_id != space_id || tab == snapshot.tabs.end() ||
      tab->url != destination || !tab->pending_web_navigation ||
      (!expected_profile.empty() && tab->profile_id != expected_profile) ||
      tab->profile_id == source.profile_id)
    return;
  const auto target = *tab;
  if (find_ && find_->web_contents() == page.get())
    DismissFind(false);
  if (!owner || !page ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame())
    return;
  const auto slot = std::ranges::find(
      tabs_, page.get(), &std::unique_ptr<content::WebContents>::get);
  if (slot == tabs_.end())
    return;
  if (regular_window_)
    regular_window_->tab_ids.erase(source.id);
  if (active_ == page.get())
    active_ = nullptr;
  // Consent and the successful save authorize retiring only this document.
  retiring_profile_page_ = std::move(*slot);
  tabs_.erase(slot);
  CloseApprovedPage(page);
  if (!owner)
    return;
  NotifyOtherWindowOfWorkspaceChange();
  if (!owner)
    return;
  Update();
  if (!owner)
    return;
  content::OpenURLParams params(destination, content::Referrer(),
                                WindowOpenDisposition::kNewBackgroundTab,
                                ui::PAGE_TRANSITION_LINK, false);
  auto request =
      std::make_unique<BackgroundLink>(BackgroundLink{{},
                                                      {},
                                                      {},
                                                      source.id,
                                                      space_id,
                                                      source.profile_id,
                                                      id,
                                                      target,
                                                      std::move(params),
                                                      {}});
  if (!OwnsBackgroundLinkTarget(*request))
    return;
  if (LoadedProfile(target.profile_id)) {
    LoadRendererReplacement(std::move(request), {});
  } else {
    LoadWorkspaceProfiles({target.profile_id},
                          base::BindOnce(&Desktop::LoadRendererReplacement,
                                         owner, std::move(request)));
  }
}

void Desktop::LoadRendererReplacement(std::unique_ptr<BackgroundLink> request,
                                      std::string load_error) {
  if (!OwnsBackgroundLinkTarget(*request))
    return;
  if (!load_error.empty()) {
    ShowRegularWindowWarning(u"Website Profile",
                             u"Could not load this tab. Select it to retry.");
    return;
  }
  request->profile_replacement = true;
  FinishBackgroundLink(std::move(request), {});
}

bool Desktop::MatchesBackgroundLink(const BackgroundLink& request) const {
  auto* source = request.source.get();
  auto* frame = request.document.AsRenderFrameHostIfValid();
  if (!swift_workspace_ || !swift_workspace_->SupportsBackgroundLinks() ||
      (IsRegularChild() &&
       (!regular_window_ || !SupportsMultipleRegularWindows())) ||
      !CanTraversePageFocus() || !RegularWindowHasForeground() ||
      IsCommandBarOpen() || quick_view_ ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()
          ->HasActiveDialog() ||
      !source || source->GetDelegate() != this || source->IsBeingDestroyed() ||
      source->IsCrashed() || !InActiveSpace(source) ||
      !RegularPageMounted(source) || !frame ||
      frame != source->GetPrimaryMainFrame() || !frame->IsRenderFrameLive() ||
      request.selected.get() != active_ || active_space_id_ != request.space ||
      request.params.disposition != WindowOpenDisposition::kNewBackgroundTab ||
      (!request.params.user_gesture && !request.extension_request) ||
      request.params.post_data ||
      !ui::PageTransitionCoreTypeIs(request.params.transition,
                                    ui::PAGE_TRANSITION_LINK) ||
      !IsPageURL(request.params.url) ||
      (request.params.source_site_instance &&
       request.params.source_site_instance->GetBrowserContext() !=
           source->GetBrowserContext()))
    return false;
  const auto* state = TabState::Get(source);
  const auto* profile = ProfileID(source);
  auto* context = profile ? LoadedProfile(*profile) : nullptr;
  return state && !state->close_committed && !state->pending_web_navigation &&
         state->id == request.opener && state->space_id == request.space &&
         profile && *profile == request.source_profile && context &&
         context == source->GetBrowserContext() &&
         context->IsRegularProfile() && !context->IsOffTheRecord();
}

content::WebContents* Desktop::OpenBackgroundLink(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  auto* state =
      source && source->GetDelegate() == this ? TabState::Get(source) : nullptr;
  auto* frame = source ? source->GetPrimaryMainFrame() : nullptr;
  const auto* profile = source ? ProfileID(source) : nullptr;
  if (!state || !frame || !profile || !active_)
    return nullptr;
  auto request = std::make_unique<BackgroundLink>(
      BackgroundLink{source->GetWeakPtr(),
                     active_->GetWeakPtr(),
                     frame->GetWeakDocumentPtr(),
                     state->id,
                     state->space_id,
                     *profile,
                     {},
                     {},
                     params,
                     std::move(callback)});
  request->extension_request = extension_open == &params;
  if (!MatchesBackgroundLink(*request))
    return nullptr;
  const auto owner = weak_.GetWeakPtr();
  auto [created, error] = swift_workspace_->OpenBackgroundLink(
      request->space, request->opener, request->source_profile, params.url,
      regular_window_.get());
  if (!owner)
    return nullptr;
  if (created.empty()) {
    if (!error.empty())
      ShowRegularWindowWarning(u"Open in background", std::move(error));
    return nullptr;
  }
  request->tab = std::move(created);
  // Capture the committed target before UI publication can reenter or change
  // it.
  const auto space =
      swift_workspace_->Space(request->space, regular_window_.get());
  const auto tab =
      std::ranges::find(space.tabs, request->tab, &WorkspaceSpace::Tab::id);
  if (!owner || closing_ || space.space_id != request->space ||
      tab == space.tabs.end() || tab->selected ||
      tab->url != request->params.url || OwnsTab(request->tab) ||
      TabInOtherWindow(request->tab))
    return nullptr;
  request->target = *tab;
  NotifyOtherWindowOfWorkspaceChange();
  Update();
  if (!owner || closing_)
    return nullptr;
  ShowCreatedTabToast(request->space, request->tab, false);
  if (!owner || !OwnsBackgroundLinkTarget(*request))
    return nullptr;
  if (LoadedProfile(tab->profile_id))
    return FinishBackgroundLink(std::move(request), {});
  const std::vector<std::string> pending{tab->profile_id};
  LoadWorkspaceProfiles(
      pending,
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner,
             std::unique_ptr<BackgroundLink> request, std::string error) {
            if (owner)
              owner->FinishBackgroundLink(std::move(request), std::move(error));
          },
          owner, std::move(request)));
  // Public PageNavigator permits nullptr when a URL cannot open immediately.
  return nullptr;
}

bool Desktop::OwnsBackgroundLinkTarget(const BackgroundLink& request) {
  if (closing_ || !swift_workspace_ || !request.target ||
      !swift_workspace_->SupportsBackgroundLinks() ||
      (IsRegularChild() &&
       (!regular_window_ || !SupportsMultipleRegularWindows())))
    return false;
  const auto owner = weak_.GetWeakPtr();
  const auto space =
      swift_workspace_->Space(request.space, regular_window_.get());
  const auto tab =
      std::ranges::find(space.tabs, request.tab, &WorkspaceSpace::Tab::id);
  return owner && !closing_ && space.space_id == request.space &&
         tab != space.tabs.end() && tab->pinned == request.target->pinned &&
         tab->url == request.params.url &&
         tab->profile_id == request.target->profile_id &&
         tab->pending_web_navigation ==
             request.target->pending_web_navigation &&
         !OwnsTab(request.tab) && !TabInOtherWindow(request.tab);
}

content::WebContents* Desktop::FinishBackgroundLink(
    std::unique_ptr<BackgroundLink> request,
    std::string load_error) {
  if (!OwnsBackgroundLinkTarget(*request))
    return nullptr;
  if (!load_error.empty()) {
    ShowRegularWindowWarning(
        u"Open in background",
        u"Could not load the background tab. Select it to retry.");
    return nullptr;
  }
  const auto owner = weak_.GetWeakPtr();
  // Resolve a current-Space selection through its existing loader now, rather
  // than dropping the durable request while another profile callback waits.
  std::optional<bool> split_pane_selected;
  auto load_owner = owner;
  const auto selected_owner_acquired = [&]() {
    split_pane_selected.reset();
    load_owner = owner;
    const auto owners = RegularWindowOwners();
    const auto host = RegularPageHost(request->tab, owners, false);
    if (!host || *host < -1 ||
        (*host >= 0 && static_cast<size_t>(*host) >= owners.size()))
      return true;
    if (*host == -1)
      return false;
    const auto selected = owners[*host];
    if (!selected || !selected->swift_workspace_)
      return true;
    const auto expected =
        selected->swift_workspace_->Space({}, selected->regular_window_.get());
    // Standalone selection excludes split members. Recheck the owner, pane
    // and selection on both sides of WebContents creation so replacing an
    // inactive pane does not take focus from the selected sibling.
    if (request->profile_replacement && expected.space_id == request->space) {
      bool complete = false;
      const auto groups = selected->swift_workspace_->SplitGroups(
          complete, selected->regular_window_.get());
      if (complete && std::ranges::any_of(groups, [&](const auto& group) {
            return std::ranges::contains(group.panes, request->tab);
          })) {
        const auto pane = std::ranges::find(expected.tabs, request->tab,
                                            &WorkspaceSpace::Tab::id);
        // Focus may have transferred this entire split to another window
        // while loading the profile or creating the new page.
        if (pane == expected.tabs.end() ||
            selected->active_space_id_ != request->space ||
            !selected->OwnsBackgroundLinkTarget(*request) ||
            !selected->IsWorkspaceSpaceAccessible(request->space) ||
            !selected->IsWorkspaceProfileAccessible(pane->profile_id) ||
            !selected->swift_workspace_->CanNavigate(
                pane->url, pane->profile_id, pane->id,
                selected->regular_window_.get()))
          return true;
        load_owner = selected;
        split_pane_selected = pane->selected;
        return false;
      }
    }
    selected->FinishSavedRegularTabSelection(expected, request->tab, {});
    if (owner && selected.get() == this) {
      const auto acquired = std::ranges::find_if(tabs_, [&](const auto& page) {
        const auto* state = TabState::Get(page.get());
        return state && state->id == request->tab &&
               state->space_id == request->space;
      });
      if (acquired != tabs_.end()) {
        TabState::Get(acquired->get())->back_opener = request->source;
        Update();
      }
    }
    if (!owner || !OwnsBackgroundLinkTarget(*request))
      return true;
    const auto current_owners = RegularWindowOwners();
    const auto current_host =
        RegularPageHost(request->tab, current_owners, false);
    // A later choice may have released the selection during that callback.
    // Continue hidden only if the same target still has no acquired host.
    return !current_host || *current_host != -1;
  };
  if (selected_owner_acquired() || !load_owner)
    return nullptr;
  const auto tab = *request->target;
  auto* context = load_owner->LoadedProfile(tab.profile_id);
  if (!context || !context->IsRegularProfile() || context->IsOffTheRecord() ||
      !load_owner->swift_workspace_->CanNavigate(
          tab.url, tab.profile_id, tab.id, load_owner->regular_window_.get()) ||
      !owner || !load_owner || !load_owner->OwnsBackgroundLinkTarget(*request))
    return nullptr;
  content::WebContents::CreateParams create(context);
  create.initially_hidden = true;
  auto page = content::WebContents::Create(create);
  if (!owner || !OwnsBackgroundLinkTarget(*request))
    return nullptr;
  if (!page) {
    ShowRegularWindowWarning(
        u"Open in background",
        u"Could not prepare the background tab. Select it to retry.");
    return nullptr;
  }
  if (selected_owner_acquired() || !load_owner ||
      load_owner->LoadedProfile(tab.profile_id) != context)
    return nullptr;
  const auto retained = page->GetWeakPtr();
  load_owner->Add(std::move(page), split_pane_selected.value_or(false), tab.id,
                  request->space, true);
  if (!retained || !load_owner)
    return nullptr;
  auto* state = TabState::Get(retained.get());
  state->back_opener = request->source;
  state->saved_url = tab.url;
  state->saved_title = tab.title;
  state->pending_web_navigation = tab.pending_web_navigation;
  content::NavigationController::LoadURLParams load =
      tab.pending_web_navigation
          ? content::NavigationController::LoadURLParams(tab.url)
          : content::NavigationController::LoadURLParams(request->params);
  if (tab.pending_web_navigation) {
    // Match Mac's assigned-profile web-link reopen. No source-context frame,
    // SiteInstance or renderer capability crosses into the assigned context.
    state->attempted_pending_load = true;
    state->pending_initiator.emplace();
    load.initiator_origin = state->pending_initiator;
  } else {
    // A same-profile source subframe is not the new WebContents' destination.
    load.frame_tree_node_id = {};
  }
  auto navigation = retained->GetController().LoadURLWithParams(load);
  if (request->callback && navigation)
    std::move(request->callback).Run(*navigation);
  if (load_owner && retained && split_pane_selected.has_value())
    load_owner->Update();
  return retained.get();
}
#endif

content::WebContents* Desktop::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& incoming,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
#if BUILDFLAG(IS_WIN)
  if (source && !IsWorkspacePageAccessible(source))
    return nullptr;
  if (extension_open == &incoming) {
    // Do this before adopting a foreground tab or committing a background
    // one. Normal link routing may replace a tab in another profile.
    const auto* profile = source ? ProfileID(source) : nullptr;
    if (!profile || !swift_workspace_ || !SupportsRendererTabAdoption() ||
        source != active() || source->GetDelegate() != this ||
        source->GetBrowserContext()->IsOffTheRecord() ||
        !swift_workspace_->extension_destination_allowed_ ||
        !swift_workspace_->extension_destination_allowed_(
            swift_workspace_->workspace_, profile->c_str(),
            incoming.url.spec().c_str()))
      return nullptr;
  }
  // Chromium reports Ctrl+Alt-click as a split request. Run it through
  // the normal Ctrl-click route so Glance gets first refusal and disabling
  // the preference still leaves the source tab intact.
  std::optional<content::OpenURLParams> background;
  if (incoming.disposition == WindowOpenDisposition::kNewSplitView &&
      incoming.user_gesture && !incoming.started_from_context_menu &&
      !incoming.post_data &&
      ui::PageTransitionCoreTypeIs(incoming.transition,
                                   ui::PAGE_TRANSITION_LINK)) {
    background.emplace(incoming);
    background->disposition = WindowOpenDisposition::kNewBackgroundTab;
  }
  const auto& params = background ? *background : incoming;
#else
  const auto& params = incoming;
#endif
  if (closing_ || (source && source == retiring_profile_page_.get()) ||
      (IsRegularChild() && source && tab_closes_.contains(source)) ||
      !IsPageURL(params.url)) {
    VLOG(1) << "AVEN_QV_ADMIT stage=1 accepted=0 child="
            << static_cast<int>(regular_window_ != nullptr)
            << " outer=-1 source=-1 platform=-1 gesture=-1 document=-1 "
               "age_us=-1 flags=-1 core=-1";
    return nullptr;
  }

  const bool opens_new_page =
      params.disposition == WindowOpenDisposition::kNewForegroundTab ||
      params.disposition == WindowOpenDisposition::kNewBackgroundTab ||
      params.disposition == WindowOpenDisposition::kNewWindow ||
      params.disposition == WindowOpenDisposition::kNewPopup;
  int link_source = -1, link_gesture = -1, link_no_post = -1;
  int link_transition = -1, link_disposition = -1, link_context = -1;
  const bool quick_view_eligible =
#if BUILDFLAG(IS_WIN)
      extension_open != &params &&
#endif
      (link_source = source != nullptr) &&
      (link_gesture = params.user_gesture) &&
      (link_no_post = !params.post_data) &&
      (link_transition = ui::PageTransitionCoreTypeIs(
           params.transition, ui::PAGE_TRANSITION_LINK)) &&
      (link_disposition =
           opens_new_page ||
           params.disposition == WindowOpenDisposition::kCurrentTab) &&
      (link_context = !params.source_site_instance ||
                      params.source_site_instance->GetBrowserContext() ==
                          source->GetBrowserContext());
#if BUILDFLAG(IS_WIN)
  if (quick_view_eligible)
    if (auto link = ModifierGlanceLink(source, params.url, opens_new_page,
                                       params.started_from_context_menu))
      return DispatchModifierGlance(std::move(*link), {}, &params,
                                    std::move(callback));
#endif
  if (quick_view_eligible) {
    if (auto link = QuickViewLink(source, params.url, opens_new_page,
                                  params.started_from_context_menu)) {
      auto* preview =
          BeginQuickView(std::move(link->first), params.url, link->second);
      if (!preview)
        return nullptr;
      const auto retained = preview->GetWeakPtr();
      content::NavigationController::LoadURLParams load(params);
      // The source subframe belongs to a different WebContents.
      load.frame_tree_node_id = {};
      auto navigation = preview->GetController().LoadURLWithParams(load);
      if (callback && navigation)
        std::move(callback).Run(*navigation);
      return retained.get();
    }
  } else {
    VLOG(1) << "AVEN_QV_ADMIT stage=6 accepted=0 child="
            << static_cast<int>(regular_window_ != nullptr)
            << " outer=0 source=" << link_source
            << " user_gesture=" << link_gesture << " no_post=" << link_no_post
            << " transition=" << link_transition
            << " disposition_ok=" << link_disposition
            << " context=" << link_context
            << " platform=-1 core=-1 disposition="
            << static_cast<int>(params.disposition);
  }
  if (quick_view_ && opens_new_page)
    return nullptr;

#if BUILDFLAG(IS_WIN)
  if (swift_workspace_ && SupportsRendererTabAdoption() &&
      params.disposition == WindowOpenDisposition::kNewForegroundTab) {
    if (!source || (!params.user_gesture && extension_open != &params) ||
        (params.source_site_instance &&
         params.source_site_instance->GetBrowserContext() !=
             source->GetBrowserContext()))
      return nullptr;
    const auto owner = weak_.GetWeakPtr();
    const auto opener = source->GetWeakPtr();
    const auto document = source->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    std::optional<content::WeakDocumentPtr> creator;
    if (params.initiator_frame_token) {
      auto* frame = content::RenderFrameHost::FromFrameToken(
          {params.initiator_process_id, *params.initiator_frame_token});
      if (!frame || content::WebContents::FromRenderFrameHost(frame) != source)
        return nullptr;
      creator = frame->GetWeakDocumentPtr();
    }
    content::WebContents::CreateParams create(source->GetBrowserContext(),
                                              params.source_site_instance);
    create.initially_hidden = true;
    auto page = content::WebContents::Create(create);
    if (!owner || !opener || !page ||
        document.AsRenderFrameHostIfValid() != opener->GetPrimaryMainFrame() ||
        (creator && !creator->AsRenderFrameHostIfValid()))
      return nullptr;
    page->SetUserData(
        &kRendererCreatedSourceKey,
        std::make_unique<RendererCreatedSource>(opener, document, creator));
    auto* adopted =
        AdoptRendererTab(opener.get(), std::move(page), true, false);
    if (!owner || !adopted)
      return nullptr;
    const auto retained = adopted->GetWeakPtr();
    content::NavigationController::LoadURLParams load(params);
    load.frame_tree_node_id = {};
    auto navigation = adopted->GetController().LoadURLWithParams(load);
    if (callback && navigation)
      std::move(callback).Run(*navigation);
    return retained.get();
  }
  if (swift_workspace_ &&
      params.disposition == WindowOpenDisposition::kNewBackgroundTab)
    return OpenBackgroundLink(source, params, std::move(callback));
#endif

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

WEB_CONTENTS_USER_DATA_KEY_IMPL(PageFavicon);

void InitializeLargePageFavicon(content::WebContents* page) {
  if (page && favicon::ContentFaviconDriver::FromWebContents(page))
    PageFavicon::CreateForWebContents(page);
}

void InitializeRegularPageFavicon(content::WebContents* page) {
  auto* profile =
      page ? Profile::FromBrowserContext(page->GetBrowserContext()) : nullptr;
  if (profile && profile->IsRegularProfile() && !profile->IsOffTheRecord()) {
    favicon::CreateContentFaviconDriverForWebContents(page);
    InitializeLargePageFavicon(page);
  }
}

std::vector<uint8_t> LivePageFavicon(content::WebContents* page) {
  if (!page || page->IsBeingDestroyed() ||
      page->GetController().GetPendingEntry())
    return {};
  auto* entry = page->GetController().GetLastCommittedEntry();
  if (!entry || entry->GetURL() != page->GetLastCommittedURL() ||
      !IsPageURL(entry->GetURL()))
    return {};
  // Keep the saved full-size icon while its current-page lookup is pending.
  if (const auto* large = PageFavicon::FromWebContents(page))
    return large->image();
  const auto& favicon = entry->GetFavicon();
  return favicon.valid ? PageFavicon::Encode(favicon.image)
                       : std::vector<uint8_t>{};
}

#if BUILDFLAG(IS_WIN)
std::optional<std::vector<Desktop::SidebarFolderMemberPresentation>>
Desktop::PresentSidebarFolder(const SidebarFolderSnapshot& expected) const {
  const auto current = ReadSidebarFolder(expected.space, expected.id, expected.manager);
  if (!current || *current != expected)
    return std::nullopt;
  std::vector<SidebarFolderMemberPresentation> rows;
  rows.reserve(current->members.size());
  // These private/cache queries do not call UI or mutate Core. Keep this one
  // validated immutable snapshot across the synchronous member batch.
  for (const auto& member : current->members) {
    auto& row = rows.emplace_back();
    row.id = member.id;
    auto saved =
        swift_workspace_->FolderFavicon(member.id, regular_window_.get());
    row.cache_available = saved.has_value();
    if (saved)
      row.image = std::move(*saved);
    const auto source = CaptureSidebarFolderPage(*current, member);
    row.can_select =
        source.has_value() &&
        !(member.flags & AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION) &&
        swift_workspace_->CanNavigate(GURL(member.raw_url), member.profile,
                                      member.id, regular_window_.get());
    if (source && source->page &&
        source->page->GetLastCommittedURL() == GURL(member.raw_url) &&
        !(member.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION))
      row.image.live = LivePageFavicon(source->page.get());
    const auto home = swift_workspace_->PinnedReturnURL(
        current->space, member.id, regular_window_.get(), &row.return_url);
    if (!IsPageURL(home))
      row.return_url.clear();
  }
  const auto after = ReadSidebarFolder(expected.space, expected.id, expected.manager);
  return after && *after == expected ? std::optional(std::move(rows))
                                     : std::nullopt;
}

#endif

SidebarFaviconData Desktop::SidebarFavicon(const std::string& id,
                                           content::WebContents* page) const {
  auto result = swift_workspace_
                    ? swift_workspace_->Favicon(id, regular_window_.get())
                    : SidebarFaviconData{};
  if (page && swift_workspace_) {
    const auto* profile =
        Profile::FromBrowserContext(page->GetBrowserContext());
    const auto* state = TabState::Get(page);
    if (profile && profile->IsRegularProfile() && !profile->IsOffTheRecord() &&
        state && state->id == id && page->GetDelegate() == this) {
      const auto snapshot =
          swift_workspace_->Space(state->space_id, regular_window_.get());
      const auto row =
          std::ranges::find(snapshot.tabs, id, &WorkspaceSpace::Tab::id);
      const auto* actual_profile = ProfileID(page);
      if (row != snapshot.tabs.end() && actual_profile &&
          row->profile_id == *actual_profile && !row->pending_web_navigation &&
          row->url == page->GetLastCommittedURL())
        result.live = LivePageFavicon(page);
    }
  }
  return result;
}

#if BUILDFLAG(IS_WIN)
bool Desktop::SupportsDeviceCaptures() const {
  return swift_workspace_ && swift_workspace_->SupportsDeviceCaptures();
}

Desktop::MediaDismissal Desktop::PlaybackDismissal() const {
  return swift_workspace_ ? swift_workspace_->PlaybackDismissal() : nullptr;
}

bool Desktop::CanRetainDeviceCapture(content::WebContents* page) const {
  return CanRetainRegularPage(page);
}

bool Desktop::CanRetainRegularPage(content::WebContents* page) const {
  if (!page || !swift_workspace_ || unloading_ ||
      page == retiring_profile_page_.get() || !IsWorkspacePageAccessible(page))
    return false;
  const auto* state = TabState::Get(page);
  const auto close = tab_closes_.find(page);
  return state && !state->close_committed && !state->protection_hold &&
         !page->GetBrowserContext()->IsOffTheRecord() &&
         (close == tab_closes_.end() ||
          close->second != TabClosePhase::kUnloading) &&
         std::ranges::find(tabs_, page,
                           &std::unique_ptr<content::WebContents>::get) !=
             tabs_.end();
}

std::optional<std::vector<Desktop::DeviceCapture>> Desktop::DeviceCaptures() {
  if (!SupportsDeviceCaptures())
    return std::nullopt;
  auto indicator = MediaCaptureDevicesDispatcher::GetInstance()
                       ->GetMediaStreamCaptureIndicator();
  SwiftWorkspace::CaptureSnapshot snapshot;
  // tabs() only exposes the active Space. Keep the engine snapshot scoped
  // to this owner's actual retained pages, including background Spaces.
  for (const auto& tab : tabs_) {
    auto* page = tab.get();
    const int32_t bits = (indicator->IsCapturingVideo(page) ? 1 : 0) |
                         (indicator->IsCapturingAudio(page) ? 2 : 0);
    if (!bits || !CanRetainDeviceCapture(page))
      continue;
    const auto* frame = page->GetPrimaryMainFrame();
    if (!frame || !frame->IsActive())
      return std::nullopt;
    SwiftWorkspace::CaptureSnapshot::Live live{
        page->GetWeakPtr(), frame->GetDocumentToken().ToString(),
        page->GetLastCommittedURL().spec(), bits};
    if (!snapshot.live.emplace(TabState::Get(page)->id, std::move(live)).second)
      return std::nullopt;
  }
  // Visit once on the transition to idle to invalidate tickets. Avoid
  // traversing every saved tab during ordinary idle navigation updates.
  if (snapshot.live.empty() && !capture_projection_active_)
    return std::vector<DeviceCapture>();
  if (!swift_workspace_->ProjectDeviceCaptures(regular_window_.get(), snapshot))
    return std::nullopt;
  capture_projection_active_ = !snapshot.rows.empty();
  return std::move(snapshot.rows);
}

void Desktop::SelectCapture(uint64_t ticket) {
  if (!CanSwitchSpace() || switching_space_ || !CanFocusAfterSpaceSwitch())
    return;
  const auto rows = DeviceCaptures();
  if (!rows) {
    DeviceCaptureUnavailable();
    return;
  }
  const auto row = std::ranges::find(*rows, ticket, &DeviceCapture::ticket);
  if (row == rows->end() || !row->page)
    return;
  const auto* state = TabState::Get(row->page.get());
  if (InActiveSpace(row->page.get())) {
    SelectSidebarPage(row->page);
    return;
  }
  if (IsDetachedWindow())
    return;
  const auto space =
      swift_workspace_->Space(state->space_id, regular_window_.get());
  const auto pending = PendingProfiles(space);
  if (!pending)
    return;
  if (!pending->empty()) {
    LoadWorkspaceProfiles(*pending, base::BindOnce(
                                        [](base::WeakPtr<Desktop> owner,
                                           uint64_t ticket, std::string error) {
                                          if (owner && error.empty())
                                            owner->SelectCapture(ticket);
                                        },
                                        weak_.GetWeakPtr(), ticket));
    return;
  }
  if (!swift_workspace_->Select(AVEN_WORKSPACE_SELECT_TAB, state->id,
                                regular_window_.get()))
    return;
  DismissFind(false);
  RestoreSpace(swift_workspace_->Space({}, regular_window_.get()), true);
}

void Desktop::DeviceCaptureUnavailable() {
  StopOwnedDeviceCaptures();
}

void Desktop::StopOwnedDeviceCaptures() {
  // Projection may be unavailable. Snapshot engine ownership directly, then
  // recheck it after each potentially reentrant Chromium stop callback.
  const auto owner = weak_.GetWeakPtr();
  std::vector<base::WeakPtr<content::WebContents>> pages;
  auto indicator = MediaCaptureDevicesDispatcher::GetInstance()
                       ->GetMediaStreamCaptureIndicator();
  for (const auto& tab : tabs_) {
    if (tab->GetDelegate() == this && !tab->IsBeingDestroyed() &&
        !tab->GetBrowserContext()->IsOffTheRecord() &&
        indicator->IsCapturingUserMedia(tab.get()))
      pages.push_back(tab->GetWeakPtr());
  }
  for (const auto& page : pages) {
    if (!owner)
      return;
    if (page && page->GetDelegate() == this &&
        std::ranges::find(tabs_, page.get(),
                          &std::unique_ptr<content::WebContents>::get) !=
            tabs_.end())
      StopDeviceCapture(page.get());
  }
}

void Desktop::StopDeviceCapture(content::WebContents* page) {
  if (page && !page->IsBeingDestroyed()) {
    auto indicator = MediaCaptureDevicesDispatcher::GetInstance()
                         ->GetMediaStreamCaptureIndicator();
    if (indicator->IsCapturingUserMedia(page))
      indicator->StopMediaCapturing(page,
                                    MediaStreamCaptureIndicator::kUserMedia);
  }
}

void Desktop::ConfigureSitePermissionPage(content::WebContents*) {}
void Desktop::ConfigureCredentialPage(content::WebContents*) {}
#endif

bool Desktop::IsWorkspacePageAccessible(content::WebContents* page) const {
  if (!page || page->GetDelegate() != this || page->IsBeingDestroyed() ||
      !page->GetBrowserContext() ||
      page->GetBrowserContext()->ShutdownStarted())
    return false;
  if (!swift_workspace_)
    return true;
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  if (!state || !profile ||
      LoadedProfile(*profile) != page->GetBrowserContext() ||
      !IsWorkspaceProfileAccessible(*profile) ||
      !IsWorkspaceSpaceAccessible(state->space_id))
    return false;
  const auto space =
      swift_workspace_->Space(state->space_id, regular_window_.get());
  return std::ranges::any_of(space.tabs, [&](const auto& tab) {
    return tab.id == state->id && tab.profile_id == *profile;
  });
}

SidebarFaviconData Desktop::ManagerSidebarFavicon(const std::string& space,
                                                  const std::string& id) const {
  if (!IsWorkspaceSpaceAccessible(space))
    return {};
  std::vector<base::WeakPtr<const Desktop>> owners;
  for (const auto& owner : RegularWindowOwners())
    owners.push_back(owner);
  if (!parts_)
    owners.push_back(weak_.GetWeakPtr());
  for (const auto& owner : owners) {
    if (!owner || owner->swift_workspace_.get() != swift_workspace_.get())
      continue;
    for (const auto& page : owner->tabs_) {
      const auto* state = TabState::Get(page.get());
      if (state && state->id == id && state->space_id == space &&
          owner->IsWorkspacePageAccessible(page.get()))
        return owner->SidebarFavicon(id, page.get());
    }
  }
  return SidebarFavicon(id);
}

SidebarFaviconData Desktop::TabFavicon(content::WebContents* page) const {
  const auto* state = page ? TabState::Get(page) : nullptr;
  if (state)
    return SidebarFavicon(state->id, page);
  SidebarFaviconData result;
  result.live = LivePageFavicon(page);
  return result;
}

void Desktop::NavigationStateChanged(content::WebContents* page,
                                     content::InvalidateTypes flags) {
#if BUILDFLAG(IS_WIN)
  if (flags & content::INVALIDATE_TYPE_TAB) {
    const auto owner = weak_.GetWeakPtr();
    const auto retained = page->GetWeakPtr();
    // An approved request can start after unload consent or a Space lock.
    if (MediaCaptureDevicesDispatcher::GetInstance()
            ->GetMediaStreamCaptureIndicator()
            ->IsCapturingUserMedia(page) &&
        !CanRetainDeviceCapture(page))
      StopDeviceCapture(page);
    if (!owner || !retained)
      return;
  }
#endif
  SaveTab(page);
  if (InActiveSpace(page))
    Update();
#if BUILDFLAG(IS_WIN)
  else if (flags &
           (content::INVALIDATE_TYPE_TAB | content::INVALIDATE_TYPE_TITLE |
            content::INVALIDATE_TYPE_URL))
    DeviceCaptureChanged();
#endif
}

void Desktop::LoadingStateChanged(content::WebContents* page, bool) {
  if (InActiveSpace(page))
    Update();
}

#if BUILDFLAG(IS_WIN)
Desktop::DocumentEntry Desktop::AdmitDocumentPicture(
    content::WebContents* source) {
  return source == active() ? DocumentEntry::kManual : DocumentEntry::kReject;
}

bool Desktop::ActivatePlayback(content::WebContents*) {
  return false;
}

bool Desktop::ReturnToPlayback(content::WebContents* page) {
  if (closing_ || !CanRetainRegularPage(page) || !CanFocusAfterSpaceSwitch())
    return false;
  if (InActiveSpace(page)) {
    if (!SelectPage(page))
      return false;
    FocusActive();
    return true;
  }
  if (IsDetachedWindow() || !CanSwitchSpace() || switching_space_)
    return false;
  const auto* state = TabState::Get(page);
  const auto* profile = ProfileID(page);
  if (!state || !profile)
    return false;
  // Profile loading can outlive the document or the original selection.
  // Use the same guarded Space transition as the recent-tabs picker.
  auto current = base::BindRepeating(
      [](base::WeakPtr<Desktop> owner, base::WeakPtr<content::WebContents> tab,
         content::WeakDocumentPtr document, bool) {
        return owner && tab && !owner->closing_ &&
               owner->CanFocusAfterSpaceSwitch() &&
               owner->CanRetainRegularPage(tab.get()) &&
               document.AsRenderFrameHostIfValid() ==
                   tab->GetPrimaryMainFrame();
      },
      weak_.GetWeakPtr(), page->GetWeakPtr(),
      page->GetPrimaryMainFrame()->GetWeakDocumentPtr());
  auto select = PrepareRecentTabSelection(
      state->id, state->space_id, *profile, current,
      base::BindOnce(
          [](base::WeakPtr<Desktop> owner,
             base::WeakPtr<content::WebContents> tab,
             base::RepeatingCallback<bool(bool)> current,
             std::u16string error) {
            if (error.empty() && current.Run(true) &&
                owner->active() == tab.get())
              owner->FocusActive();
          },
          weak_.GetWeakPtr(), page->GetWeakPtr(), current));
  if (!select)
    return false;
  std::move(select).Run();
  return true;
}
#endif

void Desktop::ActivateContents(content::WebContents* page) {
#if BUILDFLAG(IS_WIN)
  if (page && ActivatePlayback(page))
    return;
#endif
  if (page != active_ &&
      std::ranges::find(tabs_, page,
                        &std::unique_ptr<content::WebContents>::get) !=
          tabs_.end()) {
#if BUILDFLAG(IS_WIN)
    // Chromium container activation is not a user reselect/retry intent.
    if (!closing_ && SelectPage(page))
      FocusActive();
#else
    SelectSidebarPage(page->GetWeakPtr());
#endif
  }
}

void Desktop::SaveTab(content::WebContents* page) {
  if (!swift_workspace_ || closing_ || page->GetController().NeedsReload())
    return;
  auto* state = TabState::Get(page);
  if (!state || state->close_committed || state->pending_web_navigation ||
      page == retiring_profile_page_.get()) {
    return;
  }
  const auto& url = page->GetLastCommittedURL();
  const auto& title = page->GetTitle();
  const auto* profile = ProfileID(page);
  const auto favicon =
      swift_workspace_->SupportsFavicons() && !tab_closes_.contains(page)
          ? LivePageFavicon(page)
          : std::vector<uint8_t>{};
  const bool favicon_changed =
      !favicon.empty() && favicon != state->saved_favicon;
  bool blank = false;
#if BUILDFLAG(IS_WIN)
  if (profile && state->renderer_adopted && url == GURL("about:blank") &&
      IsOwnedRendererTab(page)) {
    const auto space =
        swift_workspace_->Space(state->space_id, regular_window_.get());
    const auto tab =
        std::ranges::find(space.tabs, state->id, &WorkspaceSpace::Tab::id);
    blank = tab != space.tabs.end() &&
            swift_workspace_->IsRendererBlankTab(space, *tab);
  }
#endif
  if (!profile || (!blank && !CanNavigate(url, page)) ||
      (!state->save_error && url == state->saved_url &&
       title == state->saved_title && !favicon_changed)) {
    return;
  }
  std::string address = url.spec();
#if BUILDFLAG(IS_WIN)
  if (blank)
    address.clear();
#endif
#if BUILDFLAG(IS_WIN)
  if (url.SchemeIs("chrome") || IsPickedFileURL(url)) {
    // CanNavigate authenticated this saved tab/profile. Only save its title;
    // the generic navigation mutation deliberately refuses internal URLs.
    if (state->saved_url != url)
      return;
    address.clear();
  }
#endif
  // A later page event can retry without repeating the first save warning.
  std::u16string retry_error;
  bool saved = false;
  if (!favicon.empty() && !address.empty()) {
    const auto snapshot =
        swift_workspace_->Space(state->space_id, regular_window_.get());
    const auto row =
        std::ranges::find(snapshot.tabs, state->id, &WorkspaceSpace::Tab::id);
    // The fresh catalog is not authority for an old page: it must still match
    // the URL this exact live page last saved (before this navigation).
    if (row == snapshot.tabs.end() || row->profile_id != *profile ||
        row->pending_web_navigation || row->url != state->saved_url)
      return;
    saved = swift_workspace_->SaveFavicon(
        state->id, row->raw_url, address, base::UTF16ToUTF8(title), *profile,
        favicon, regular_window_.get(),
        state->save_error ? &retry_error : nullptr);
  } else {
    saved = swift_workspace_
                ->Apply(AVEN_WORKSPACE_UPDATE_TAB, state->id, address,
                        base::UTF16ToUTF8(title), regular_window_.get(),
                        *profile, state->save_error ? &retry_error : nullptr)
                .has_value();
  }
  if (saved) {
    if (!favicon.empty() || state->saved_url != url)
      state->saved_favicon = favicon;
    state->saved_url = url;
    state->saved_title = title;
    if (!blank)
      state->load_saved_url = true;
    state->save_error = false;
    NotifyOtherWindowOfWorkspaceChange();
  } else {
    state->save_error = true;
  }
}

bool Desktop::IsContentsActive(content::WebContents* page) {
#if BUILDFLAG(IS_WIN)
  return active_ == page && IsWorkspacePageAccessible(page);
#else
  return active_ == page;
#endif
}
bool Desktop::ShouldSuppressDialogs(content::WebContents* page) {
#if BUILDFLAG(IS_WIN)
  return !IsWorkspacePageAccessible(page);
#else
  return false;
#endif
}

content::JavaScriptDialogManager* Desktop::GetJavaScriptDialogManager(
    content::WebContents*) {
  return javascript_dialogs::AppModalDialogManager::GetInstance();
}

content::WebContents* Desktop::AddNewContents(
    content::WebContents* source,
    std::unique_ptr<content::WebContents> page,
    const GURL& target_url,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures&,
    bool user_gesture,
    bool* was_blocked) {
#if BUILDFLAG(IS_WIN)
  if (source && !IsWorkspacePageAccessible(source)) {
    if (was_blocked)
      *was_blocked = true;
    return nullptr;
  }
  if (disposition == WindowOpenDisposition::kNewPictureInPicture) {
    auto* manager = PictureInPictureWindowManager::GetInstance();
    if (closing_ || !source || source->IsBeingDestroyed() ||
        !source->GetPrimaryMainFrame()->IsRenderFrameLive() || !page ||
        page->GetBrowserContext() != source->GetBrowserContext() ||
        !page->GetPictureInPictureOptions() ||
        !manager->IsSupportedForDocumentPictureInPicture(
            source->GetLastCommittedURL())) {
      if (was_blocked)
        *was_blocked = true;
      return nullptr;
    }
    const auto entry = AdmitDocumentPicture(source);
    if (entry == DocumentEntry::kReject) {
      if (was_blocked)
        *was_blocked = true;
      return nullptr;
    }
    auto options = *page->GetPictureInPictureOptions();
    auto child = page->GetWeakPtr();
    const auto opener = source->GetWeakPtr();
    const auto document = source->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    const auto owner = weak_.GetWeakPtr();
    manager->EnterStandaloneDocumentPictureInPicture(
        source, std::move(page), std::move(options),
        user_gesture && entry == DocumentEntry::kManual);
    if (!child) {
      if (was_blocked)
        *was_blocked = true;
      return nullptr;
    }
    if (entry == DocumentEntry::kAutomatic && owner && opener &&
        manager->GetWebContents() == opener.get() &&
        manager->GetChildWebContents() == child.get() &&
        document.AsRenderFrameHostIfValid() == opener->GetPrimaryMainFrame() &&
        owner->CanRetainRegularPage(opener.get()))
      owner->AutomaticDocumentEntered(opener.get());
    // Like renderer-created tabs, this child is pending resume. Wait for
    // ownership transfer to finish before allowing its first frame to paint.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Desktop> owner,
               base::WeakPtr<content::WebContents> opener,
               content::WeakDocumentPtr document,
               base::WeakPtr<content::WebContents> child) {
              auto* current = PictureInPictureWindowManager::GetInstance();
              if (!owner || !opener || !child || child->IsBeingDestroyed() ||
                  current->GetWebContents() != opener.get() ||
                  current->GetChildWebContents() != child.get() ||
                  document.AsRenderFrameHostIfValid() !=
                      opener->GetPrimaryMainFrame() ||
                  !owner->IsWorkspacePageAccessible(opener.get()))
                return;
              child->ResumeLoadingCreatedWebContents();
            },
            owner, opener, document, child));
    return child.get();
  }
  if (user_gesture && disposition == WindowOpenDisposition::kNewSplitView)
    disposition = WindowOpenDisposition::kNewBackgroundTab;
#endif
  const bool opens_new_page =
      disposition == WindowOpenDisposition::kNewForegroundTab ||
      disposition == WindowOpenDisposition::kNewBackgroundTab ||
      disposition == WindowOpenDisposition::kNewWindow ||
      disposition == WindowOpenDisposition::kNewPopup;
#if BUILDFLAG(IS_WIN)
  if (user_gesture && !closing_ && source && page && opens_new_page)
    if (auto link = ModifierGlanceLink(source, target_url, true, false)) {
      auto* glance = DispatchModifierGlance(std::move(*link), std::move(page),
                                            nullptr, {});
      if (was_blocked)
        *was_blocked = !glance;
      return glance;
    }
#endif
  if (user_gesture && !closing_ && source && page && opens_new_page) {
    if (auto link = QuickViewLink(source, target_url, true, false)) {
      auto* preview = BeginQuickView(std::move(link->first), target_url,
                                     link->second, std::move(page), true);
      if (was_blocked)
        *was_blocked = !preview;
      return preview;
    }
  }
#if BUILDFLAG(IS_WIN)
  if (swift_workspace_ && SupportsRendererTabAdoption() && user_gesture &&
      (disposition == WindowOpenDisposition::kNewForegroundTab ||
       disposition == WindowOpenDisposition::kNewBackgroundTab)) {
    auto* adopted = AdoptRendererTab(
        source, std::move(page),
        disposition == WindowOpenDisposition::kNewForegroundTab, true);
    if (!adopted && was_blocked)
      *was_blocked = true;
    return adopted;
  }
#endif
  if (!user_gesture || closing_ || swift_workspace_ || quick_view_) {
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
        if (page != active_ ||
            (event.GetModifiers() & (blink::WebInputEvent::kIsComposing |
                                     blink::WebInputEvent::kIsAutoRepeat))) {
          return Result::NOT_HANDLED;
        }
        Run(Command::kExplicitReload);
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
#if BUILDFLAG(IS_WIN)
  Activation().enabled = true;
#endif
  return std::make_unique<DesktopParts>();
}

void AddDesktopNavigationThrottle(
    content::NavigationThrottleRegistry& registry) {
  auto& navigation = registry.GetNavigationHandle();
#if BUILDFLAG(IS_WIN) || BUILDFLAG(IS_LINUX)
  if (base::CommandLine::ForCurrentProcess()->HasSwitch("aven-desktop")) {
    registry.AddThrottle(std::make_unique<DesktopNavigationThrottle>(
        registry, base::BindRepeating([](content::NavigationHandle& handle) {
          return windows::IsChromiumProfileURL(handle.GetURL())
                     ? content::NavigationThrottle::CANCEL
                     : content::NavigationThrottle::PROCEED;
        }), /*check_without_loader=*/true));
  }
#endif
#if BUILDFLAG(IS_WIN)
  if (IsPinnedPrivateBrowserContext(
          navigation.GetWebContents()->GetBrowserContext())) {
    const auto* check = static_cast<const NavigationCheck*>(
        navigation.GetWebContents()->GetUserData(&kNavigationCheckKey));
    registry.AddThrottle(std::make_unique<DesktopNavigationThrottle>(
        registry,
        check ? check->check
              : base::BindRepeating([](content::NavigationHandle&) {
                  return content::NavigationThrottle::CANCEL;
                }),
        /*check_without_loader=*/true));
    return;
  }
#endif
  if (!navigation.IsInPrimaryMainFrame())
    return;
  const auto* check = static_cast<const NavigationCheck*>(
      navigation.GetWebContents()->GetUserData(&kNavigationCheckKey));
  if (check) {
    registry.AddThrottle(std::make_unique<DesktopNavigationThrottle>(
        registry, check->check, check->check_without_loader));
  }
}

#if BUILDFLAG(IS_WIN)
bool IsPinnedPrivateBrowserContext(content::BrowserContext* context) {
  return context && context->IsOffTheRecord() &&
         context->GetUserData(&kPinnedPrivateContextKey);
}

bool ProtectPinnedGlancePage(
    content::WebContents& page,
    base::RepeatingCallback<bool(const GURL&)> permits) {
  auto* profile = Profile::FromBrowserContext(page.GetBrowserContext());
  if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord() ||
      page.GetUserData(&kNavigationCheckKey))
    return false;
  ConfigureContentBlockingPage(&page);
  page.SetUserData(
      &kNavigationCheckKey,
      std::make_unique<NavigationCheck>(
          base::BindRepeating(
              [](const base::RepeatingCallback<bool(const GURL&)>& permits,
                 content::NavigationHandle& request) {
                return IsPageURL(request.GetURL()) &&
                               (!request.IsInPrimaryMainFrame() ||
                                permits.Run(request.GetURL()))
                           ? content::NavigationThrottle::PROCEED
                           : content::NavigationThrottle::CANCEL;
              },
              std::move(permits)),
          true));
  return true;
}

namespace {
constexpr int kLinkHoverPageKey = 0;
}
bool ProtectLinkHoverPage(
    content::WebContents& page,
    base::RepeatingCallback<bool(const GURL&, bool)> permits) {
  if (!permits || page.GetUserData(&kNavigationCheckKey) ||
      page.GetUserData(&kLinkHoverPageKey))
    return false;
  ConfigureContentBlockingPage(&page);
  page.SetUserData(&kLinkHoverPageKey,
                   std::make_unique<base::SupportsUserData::Data>());
  page.SetUserData(
      &kNavigationCheckKey,
      std::make_unique<NavigationCheck>(
          base::BindRepeating(
              [](const base::RepeatingCallback<bool(const GURL&, bool)>&
                     permits,
                 content::NavigationHandle& request) {
                const auto& url = request.GetURL();
                return url.SchemeIsHTTPOrHTTPS() && !url.has_username() &&
                               !url.has_password() &&
                               (!request.IsInPrimaryMainFrame() ||
                                permits.Run(
                                    url, request.GetRequestMethod() == "GET" &&
                                             !request.IsPost() &&
                                             !request.GetPostData()))
                           ? content::NavigationThrottle::PROCEED
                           : content::NavigationThrottle::CANCEL;
              },
              std::move(permits)),
          true));
  return true;
}
void ReleaseLinkHoverPage(content::WebContents& page) {
  if (!page.GetUserData(&kLinkHoverPageKey))
    return;
  page.RemoveUserData(&kLinkHoverPageKey);
  page.RemoveUserData(&kNavigationCheckKey);
}

bool RebindPinnedPrivatePageForAdoption(
    content::WebContents& page,
    content::WebContentsDelegate* expected,
    content::WebContentsDelegate* destination,
    base::RepeatingCallback<bool(const GURL&)> permits) {
  if (!expected || !destination || !permits || page.GetDelegate() != expected ||
      !IsPinnedPrivateBrowserContext(page.GetBrowserContext()) ||
      !page.GetUserData(&kNavigationCheckKey))
    return false;
  auto check = std::make_unique<NavigationCheck>(base::BindRepeating(
      [](const base::RepeatingCallback<bool(const GURL&)>& permits,
         content::NavigationHandle& request) {
        return IsPageURL(request.GetURL()) &&
                       (!request.IsInPrimaryMainFrame() ||
                        permits.Run(request.GetURL()))
                   ? content::NavigationThrottle::PROCEED
                   : content::NavigationThrottle::CANCEL;
      },
      std::move(permits)));
  page.SetDelegate(destination);
  page.SetUserData(&kNavigationCheckKey, std::move(check));
  return true;
}

bool ProtectPinnedPrivatePage(
    content::WebContents& page,
    base::RepeatingCallback<bool(const GURL&)> permits) {
  if (!IsPinnedPrivateBrowserContext(page.GetBrowserContext()) ||
      page.GetUserData(&kNavigationCheckKey)) {
    return false;
  }
  ConfigureContentBlockingPage(&page);
  page.SetUserData(
      &kNavigationCheckKey,
      std::make_unique<NavigationCheck>(base::BindRepeating(
          [](const base::RepeatingCallback<bool(const GURL&)>& permits,
             content::NavigationHandle& request) {
            if (IsPageURL(request.GetURL()) &&
                (!request.IsInPrimaryMainFrame() ||
                 permits.Run(request.GetURL()))) {
              return content::NavigationThrottle::PROCEED;
            }
            return content::NavigationThrottle::CANCEL;
          },
          std::move(permits))));
  return true;
}
#endif

}  // namespace aven
