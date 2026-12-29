#ifndef AVEN_DESKTOP_DESKTOP_H_
#define AVEN_DESKTOP_DESKTOP_H_

#include <stdint.h>

#include <array>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/desktop_navigation.h"
#include "aven_desktop/split_resizing.h"
#include "base/functional/callback.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "build/build_config.h"
#if BUILDFLAG(IS_LINUX)
#include "aven_desktop/aven_core_bridge.h"
#endif
#if BUILDFLAG(IS_WIN)
#include "aven_desktop/private_split_model.h"
#include "aven_desktop/application_quit.h"
#endif
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/weak_document_ptr.h"
#include "ui/gfx/geometry/point_f.h"
#include "ui/gfx/geometry/size.h"
#include "url/gurl.h"

#if BUILDFLAG(IS_WIN)
#include "base/time/time.h"
#include "base/uuid.h"
#include "aven_desktop/traffic_control_bridge.h"
#include "aven_desktop/site_styles_core.h"
#include "aven_desktop/content_blocking_core.h"
#include "aven_desktop/profile_settings_core.h"
#include "aven_desktop/website_profiles_core.h"
#include "aven_desktop/links_settings_core.h"
#include "aven_desktop/settings_links_bridge.h"
#endif

class ChromeBrowserMainExtraParts;
class Profile;
class ScopedProfileKeepAlive;
namespace views { class WebView; }
namespace base {
class FilePath;
class CommandLine;
class SequencedTaskRunner;
}
namespace content {
class NavigationHandle;
}  // namespace content

namespace aven {

enum class PinnedCreateKind : uint32_t;

#if BUILDFLAG(IS_LINUX)
class LinuxVault;
class LinuxVaultEvents;
using SpaceGradientResolver = decltype(&aven_core_space_gradient_resolve);
#endif

#if BUILDFLAG(IS_WIN)
class WindowsVault;
struct ShortcutRouteKey;
struct WindowsVaultAuthentication;
struct WindowsVaultAuthenticationOptions;
class WindowsVaultExitWatch;
scoped_refptr<base::SequencedTaskRunner> WindowsPrivateSpaceWorker();
namespace windows {
struct SpaceSecret;
}
enum class PinnedFolderEdit : uint32_t;
enum class PinnedFolderEditResult : uint32_t;
struct PinnedGlanceKey;
bool CanOpenProtectedWorkspace(const base::FilePath& directory);
#endif

class DesktopDownloadIndex;
class DesktopParts;

enum class SidebarTabPlacement {
  kPins,
  kEssentials,
  kFolder,
  kTabs,
  kIndentPin,
  kOutdentPin
};
enum class SidebarDropMode { kPlace, kGroupWithPin, kFolderEdge };

enum class Command {
  kNewTab,
  kLocation,
  kCloseTab,
  kBack,
  kForward,
  kReload,
  kDevTools,
  kFind,
  kFindNext,
  kFindPrevious,
  kExplicitReload
};

struct Destination {
  GURL url;
  std::u16string label;
  bool opens_new_tab = false;
};

struct DesktopPageActionPresentation {
  std::u16string security;
  int32_t zoom_percent;
  bool insecure;
  std::u16string detail;
  std::u16string symbol;
  bool can_inspect = false;
};

struct PrimaryWindowPlacement {
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
};

struct SavedRegularWindowLayout {
  struct Window {
    std::string id;
    std::optional<PrimaryWindowPlacement> frame;
  };
  std::optional<PrimaryWindowPlacement> primary_frame;
  bool primary_hidden = false;
  std::vector<Window> windows;
};

enum class CommandRowType {
  kProvider,
  kNavigation,
  kOpenTab,
  kClosedTab,
  kHistory,
#if BUILDFLAG(IS_WIN)
  kSuggestion,
  kAction,
  kBrowse,
  kFrequent,
  kFolio
#endif
};

#if BUILDFLAG(IS_WIN)
struct CommandDecoration {
  std::string profile, id, tab;
  GURL url;
  std::u16string custom_icon;
  std::vector<uint8_t> saved;
};
#endif

struct CommandRow {
  std::u16string title;
  std::u16string detail;
  std::u16string action;
  bool selected;
  bool enabled;
  CommandRowType type = CommandRowType::kNavigation;
#if BUILDFLAG(IS_WIN)
  std::string id;
  std::optional<CommandDecoration> decoration;
  std::wstring completion;
  bool preview = false;
#endif
};

struct SplitGroup {
  SplitLayout layout;
  raw_ptr<content::WebContents> anchor;
  raw_ptr<content::WebContents> selected;
  std::vector<raw_ptr<content::WebContents>> pages;
  std::string id;
  SplitSizing sizing;
  // Presentation projections may include sleeping or native panes.
  // Renderer-only commands continue to require fully live groups.
  std::vector<std::string> pane_ids = {};
  std::string anchor_id = {};
};

enum class SidebarPinAction { kReset, kCloseUnloaded };

struct SidebarFaviconData {
  std::u16string custom_icon;
  std::vector<uint8_t> live, saved;
};
// Idempotent and regular-profile-only; attach before any page navigation.
void InitializeRegularPageFavicon(content::WebContents* page);
// Attach only after the existing driver; OTR drivers keep their null service.
void InitializeLargePageFavicon(content::WebContents* page);
// Copies only the actual current document's already-decoded, bounded image.
std::vector<uint8_t> LivePageFavicon(content::WebContents* page);

struct SidebarSavedPinRemoval {
  std::string profile;
  GURL url;
  bool pending_web_navigation;

  bool operator==(const SidebarSavedPinRemoval&) const = default;
};

struct EssentialTab {
  std::string id;
  base::WeakPtr<content::WebContents> page;
  std::u16string title;
  std::u16string icon;
  bool in_other_window = false;
  std::optional<SidebarPinAction> pin_action = std::nullopt;
  base::WeakPtr<content::WebContents> pin_page;
  std::string profile_id = {};
  bool shared = false;
};

struct SidebarPinReturn {
  GURL destination;
  int64_t navigation_id;

  bool operator==(const SidebarPinReturn&) const = default;
};

struct SidebarEntry {
  enum class Kind { kPin, kFolder, kFolderTab, kDivider, kNewTab, kTab };

  bool IsPin() const { return kind == Kind::kPin || kind == Kind::kFolderTab; }
  bool IsTab() const { return IsPin() || kind == Kind::kTab; }

  Kind kind;
  std::string id;
  base::WeakPtr<content::WebContents> page;
  std::u16string title;
  std::u16string icon;
  bool collapsed = false;
  std::optional<SidebarPinAction> pin_action = std::nullopt;
  bool in_other_window = false;
  std::optional<SidebarPinReturn> pin_return = std::nullopt;
  bool pin_away = false;
  std::string profile_id = {};
  base::WeakPtr<content::WebContents> pin_page;
  std::string folder_id = {};
};

struct SidebarDisplay {
  std::string space_id;
  std::string selected_tab_id;
  std::u16string space_title;
  bool pins_collapsed = false;
  bool supports_pin_return = false;
  std::vector<EssentialTab> essentials;
  std::vector<SidebarEntry> entries;
};

struct SplitShortcutBinding {
  int32_t action;
  std::u16string key;
  uint64_t modifiers;
};

#if BUILDFLAG(IS_WIN)
struct RecentTabSnapshot {
  std::string id, space, profile;
  std::u16string title, space_title;
  bool highlighted;
};
struct RecentTabsBinding {
  int32_t action;
  std::u16string key;
  uint64_t modifiers, held;
};

struct PinnedPrivateTab {
  base::Uuid id;
  GURL url;
  std::u16string title;
  bool selected;
};
#endif

enum class CommandSubmission { kNone, kProvider, kDismiss };

struct SpaceDisplay {
  std::string id;
  std::u16string title;
  std::u16string symbol;
  bool selected;
  bool pins_collapsed = false;
};

struct SidebarPreferences {
  bool visible;
  bool right;
};

struct SpaceBackdropStyle {
  struct Gradient {
    std::array<double, 3> hues;
    double saturation;
    bool third;
  };

  std::optional<bool> dark;
  std::string tint;
  double opacity;
  std::optional<Gradient> gradient;
  double effective_grain = 0;
};

struct SpaceEditorDraft {
  std::string id;
  std::u16string name;
  std::u16string symbol;
  SpaceBackdropStyle backdrop;
  std::optional<double> opacity;
  std::optional<double> grain;
  double gradient_spread = 1.0 / 3;
};

#if BUILDFLAG(IS_WIN)
struct PinnedPrivateCommand {
  base::ScopedClosureRunner close;
  base::RepeatingCallback<void(int32_t)> configure_catalog;
  base::RepeatingCallback<void(std::u16string_view)> set_query;
  base::RepeatingCallback<void(int)> move;
  base::RepeatingClosure clear_provider;
  base::RepeatingCallback<std::vector<CommandRow>()> rows;
  base::RepeatingCallback<std::u16string()> provider;
  base::RepeatingCallback<std::optional<CommandDecoration>(int64_t)> decoration;
  base::RepeatingCallback<std::pair<int32_t, std::string>(std::optional<size_t>,
                                                          bool)>
      submit;
};

#endif

class Desktop : public content::WebContentsDelegate {
 public:
  explicit Desktop(Profile* profile);
  ~Desktop() override;

  enum class ReloadAction { kUnavailable, kStop, kReload, kRetryInitial };
  static ReloadAction PageReloadAction(content::WebContents* page,
                                       bool saved_retry = false);

  virtual bool Show() = 0;
  virtual void ShowPrimary(base::OnceCallback<void(bool)> ready);
  void OpenSwiftWorkspace(base::OnceCallback<void(std::string)> ready);
  void RestoreTabs(bool focus_page = true);
  Destination Resolve(std::u16string_view input, bool new_tab) const;
  bool CanRankCommands() const;
  bool BeginCommandBar(bool new_tab, base::RepeatingClosure update);
  void EndCommandBar();
  void EditCommandBar(std::u16string_view query);
  void MoveCommandSelection(int offset);
  void ClearCommandProvider();
  std::u16string CommandProvider() const;
  bool CommandHistoryUnavailable() const;
  std::vector<CommandRow> CommandRows(bool frequent = false) const;
#if BUILDFLAG(IS_WIN)
  void ResetEmptySearch(bool pause, bool clear_provider);
  bool SupportsCommandDecorations() const;
  void ConfigureCommandCatalog(int32_t capabilities);
  void EnableFolioCommands();
  std::pair<int32_t, std::string> SubmitCatalogCommand(
      std::optional<size_t> row);
  std::optional<CommandDecoration> CommandProviderDecoration() const;
#endif
  CommandSubmission SubmitCommand(std::optional<size_t> row,
                                  bool provider_only);
  bool Submit(const GURL& url, bool new_tab);
#if BUILDFLAG(IS_WIN)
  bool OpenPickedFile(const base::FilePath& path,
                      const std::string& space,
                      const std::string& profile);
#endif
  bool CanOpenRegularWindow() const;
  void OpenRegularWindow();
  bool CanShowTabInNewWindow(content::WebContents* page) const;
  void ShowTabInNewWindow(content::WebContents* page);
  bool IsRegularChild() const;
  bool IsDetachedWindow() const;
  bool CanReceiveDraggedTab(const Desktop& source,
                            content::WebContents* page,
                            const std::string& before = {}) const;
  bool ReceiveDraggedTab(Desktop& source, content::WebContents* page,
                         const std::string& before = {});
#if BUILDFLAG(IS_WIN)
  // Accepted pointer release or explicit row command; readiness can finish
  // later.
  bool DetachRegularTab(content::WebContents* page,
                        uint64_t serial,
                        const gfx::Point& screen,
                        bool from_menu,
                        base::RepeatingCallback<bool(Desktop*)> current,
                        base::OnceCallback<void(bool)> done);
  bool HasLogicalOwnedTabs() const;
#endif
  bool HandleRegularChildOnPrimaryClose();
  void Select(size_t index);
  void SelectSidebarPage(base::WeakPtr<content::WebContents> page);
  std::string SidebarPageTabID(content::WebContents* page) const;
  bool SelectRegularTab(const std::string& id);
  struct SavedRegularTab {
    std::string space, id, profile, raw_url;
    bool operator==(const SavedRegularTab&) const = default;
  };
#if BUILDFLAG(IS_WIN)
  void CloseSavedRegularTab(const SavedRegularTab& expected);
  bool CloseSplitPane(base::WeakPtr<content::WebContents> page,
                      content::WeakDocumentPtr document);
#endif
  bool CanSelectSavedRegularTab(
      const std::string& id,
      bool* in_other_window = nullptr,
      std::optional<bool> expected_pinned = std::nullopt,
      std::optional<SavedRegularTab>* saved = nullptr) const;
  bool SupportsDuplicateTab() const;
  bool CanDuplicateSidebarTab(const std::string& space,
                              const std::string& id) const;
  void DuplicateSidebarTab(std::string space,
                           std::string id,
                           base::RepeatingCallback<bool()> can_activate,
                           base::OnceCallback<void(std::u16string)> done);
  bool CanReorderOrdinarySidebarTab(content::WebContents* page) const;
  std::u16string ReorderOrdinarySidebarTab(
      const std::string& space_id,
      base::WeakPtr<content::WebContents> page,
      base::WeakPtr<content::WebContents> anchor,
      bool after);
  bool PlaceSidebarTabBeside(
      const std::string& space,
      const std::string& id,
      const std::string& profile,
      const std::string& anchor,
      const std::string& anchor_profile,
      bool after,
      bool folder_header,
      bool commit,
      std::u16string* error = nullptr,
      SidebarDropMode mode = SidebarDropMode::kPlace,
      base::RepeatingCallback<bool()> preview_current = {});
  bool SupportsTabPlacement() const;
  std::optional<std::vector<std::pair<std::string, std::u16string>>>
  SidebarPlacementFolders(const std::string& space,
                          const std::string& id) const;
  std::optional<std::string> TabPlacementProfile(
      const std::string& space,
      const std::string& id,
      base::RepeatingCallback<bool()> preview_current = {}) const;
  bool PlaceSidebarTab(const std::string& space,
                       const std::string& id,
                       const std::string& profile,
                       SidebarTabPlacement placement,
                       const std::string& folder,
                       bool commit,
                       std::u16string* error = nullptr);
  bool CanChangeSidebarPin(content::WebContents* page) const;
  // A missing result means the original row is no longer eligible.
  std::optional<std::u16string> ChangeSidebarPin(
      const std::string& space_id,
      base::WeakPtr<content::WebContents> page,
      SidebarEntry::Kind expected_kind,
      bool expected_essential = false);
  struct SidebarMetadataTarget {
    SidebarEntry::Kind kind = SidebarEntry::Kind::kPin;
    bool essential = false;
    std::string folder;
    std::string space, id, profile, raw_url;
    std::u16string title;
    bool pending_web_navigation = false;
    bool had_page = false;
    bool had_document = false;
    base::WeakPtr<Desktop> page_owner;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    std::optional<int> entry;
  };
#if BUILDFLAG(IS_WIN)
  struct SidebarFolderMember {
    std::string id, profile, raw_url;
    std::u16string title, icon;
    uint32_t flags = 0;
    std::optional<double> visited;
    bool operator==(const SidebarFolderMember&) const = default;
  };
  struct SidebarFolderSnapshot {
    std::string space, profile, id, selected;
    std::u16string title, icon;
    bool collapsed = false;
    uint64_t revision = 0, rows_revision = 0;
    std::vector<SidebarFolderMember> members;
    bool manager = false, managed = false;
    bool operator==(const SidebarFolderSnapshot&) const = default;
    bool SameAuthority(const SidebarFolderSnapshot& other) const {
      if (manager != other.manager || managed != other.managed ||
          space != other.space || profile != other.profile || id != other.id ||
          selected != other.selected || collapsed != other.collapsed ||
          members.size() != other.members.size())
        return false;
      for (size_t index = 0; index < members.size(); ++index) {
        const auto& a = members[index];
        const auto& b = other.members[index];
        if (a.id != b.id || a.profile != b.profile || a.raw_url != b.raw_url ||
            a.flags != b.flags)
          return false;
      }
      return true;
    }
  };
  struct SidebarFolderPage {
    bool had_page = false;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    std::optional<int> entry;
  };
  struct SidebarFolderSelection {
    SidebarFolderSnapshot folder;
    SidebarFolderMember member;
    SidebarFolderPage source;
  };
  struct SidebarFolderMemberPresentation {
    std::string id, return_url;
    bool cache_available = false, can_select = false;
    SidebarFaviconData image;
  };
  bool SupportsSidebarFolders() const;
  std::optional<SidebarFolderSnapshot> ReadSidebarFolder(
      const std::string& space,
      const std::string& folder, bool manager = false) const;
  std::optional<std::vector<SidebarFolderMemberPresentation>>
  PresentSidebarFolder(const SidebarFolderSnapshot& expected) const;
  PinnedFolderEditResult EditSidebarFolder(
      const SidebarFolderSnapshot& expected,
      PinnedFolderEdit operation,
      std::u16string_view value);
  std::optional<SidebarFolderSelection> CaptureSidebarFolderSelection(
      const SidebarFolderSnapshot& expected,
      const std::string& member) const;
  bool MatchesSidebarFolderSelection(
      const SidebarFolderSelection& expected) const;
  bool SelectSidebarFolderMember(SidebarFolderSelection expected,
                                 base::RepeatingCallback<bool()> can_activate,
                                 base::RepeatingCallback<bool()> can_present,
                                 base::OnceClosure selected,
                                 base::OnceClosure done);
  struct SidebarSavedPinReturn {
    SidebarMetadataTarget source;
    std::string destination, selected;
    content::WeakDocumentPtr placeholder_document;
  };
  std::optional<SidebarSavedPinReturn> CaptureSavedSidebarPinReturn(
      const std::string& space,
      const std::string& id,
      SidebarEntry::Kind kind);
  void RunSavedSidebarPinReturn(SidebarSavedPinReturn expected,
                                base::RepeatingCallback<bool()> can_activate,
                                base::RepeatingCallback<bool()> can_present);
#endif
  std::optional<SidebarMetadataTarget> CaptureSidebarMetadata(
      const std::string& space,
      const std::string& id,
      SidebarEntry::Kind kind,
      bool essential = false);
  bool MatchesSidebarMetadata(const SidebarMetadataTarget& expected);
  std::optional<std::u16string> RenameSidebarMetadata(
      const SidebarMetadataTarget& expected,
      std::u16string_view draft);
  std::optional<std::u16string> ChangeSidebarMetadataPin(
      const SidebarMetadataTarget& expected);
  std::optional<int64_t> SidebarRenameNavigationID(
      content::WebContents* page) const;
  std::optional<std::u16string> RenameSidebarTab(
      const std::string& space_id,
      content::WebContents* page,
      SidebarEntry::Kind expected_kind,
      std::u16string_view original_title,
      std::u16string_view draft,
      bool expected_essential = false);
  std::vector<SpaceDisplay> Spaces() const;
  std::optional<SidebarPreferences> GetSidebarPreferences() const;
#if BUILDFLAG(IS_WIN)
  struct BrowserShortcutBinding {
    std::string command, key;
    uint64_t modifiers = 0;
  };
  virtual bool RequestScopedApplicationQuit(const ShortcutRouteKey&);
  bool RequestApplicationQuit(ApplicationQuitConsent consent,
                              base::OnceCallback<void(bool)> finished,
                              bool restart = false);
  static bool ApplicationQuitPending();
  bool ApplicationQuitSucceeded(uint64_t serial) const;
  virtual bool CollectApplicationQuitParticipants(
      std::vector<ApplicationQuitParticipant>&);
  virtual void ApplicationQuitStateChanged(PreparedCloseKey, bool pending);
  virtual std::optional<std::string> CaptureApplicationQuitDraft(
      PreparedCloseKey);
  virtual void ApplicationQuitCompleted(uint64_t serial,
                                        bool restart,
                                        bool success);
  bool PrepareApplicationClose(PreparedCloseKey,
                               base::OnceCallback<void(bool)>);
  bool ValidateApplicationClose(PreparedCloseKey) const;
  bool CancelApplicationClose(PreparedCloseKey);
  bool AuthorizeApplicationCloseModel(PreparedCloseKey,
                                      const std::string& before,
                                      const std::string& after);
  bool CommitApplicationClose(PreparedCloseKey, base::OnceCallback<void(bool)>);
  void ApplicationCloseRetired(bool success);
  std::optional<std::string> ReadApplicationQuitStamp() const;
  std::optional<std::string> CommitApplicationQuitBatch(const std::string& json,
                                                        std::string* error);
  int32_t DeveloperMode(const GURL& url, int32_t setting) const;
  bool SupportsBrowserShortcuts() const;
  std::optional<std::string> BrowserShortcutIntentJSON(
      const std::string& command,
      const std::string& selected,
      int32_t flags,
      int32_t library) const;
  std::optional<BrowserShortcutBinding> NormalizeBrowserShortcut(
      const std::string& key,
      uint64_t modifiers) const;
  std::optional<std::vector<BrowserShortcutBinding>> BrowserShortcuts(
      int32_t scope) const;
  std::optional<std::string> BrowserShortcutCatalog(
      const std::string& query) const;
  bool SetBrowserShortcut(const std::string& token,
                          int32_t action,
                          const std::string& command,
                          const std::string& key,
                          uint64_t modifiers,
                          std::string* error);
  using DiagnosticsProbe =
      base::OnceCallback<bool(const std::string&, const std::string&)>;
  DiagnosticsProbe BeginDiagnosticsProbe();
  std::optional<std::string> DiagnosticsRequest(int32_t action) const;
  std::optional<std::string> IntegrationRequest(const std::string& request) const;
  std::optional<std::string> SharedEssentialsRequest(
      const std::string& request) const;
  std::optional<std::string> GetApplicationIcon() const;
  bool SetApplicationIcon(const std::string& expected, const std::string& choice);
  std::optional<bool> GetShowFullURL() const;
  bool SetShowFullURL(bool value);
  std::optional<bool> GetPinnedLinksPreview() const;
  bool SetPinnedLinksPreview(bool expected, bool value);
  std::optional<bool> GetQuickViewShiftClick() const;
  bool SetQuickViewShiftClick(bool);
  std::optional<bool> GetRestoreSession() const;
  bool SetRestoreSession(bool value);
  std::optional<bool> GetWarnBeforeQuitting() const;
  bool SetWarnBeforeQuitting(bool value);
  bool PrimaryCloseReleasesApplication() const;
  struct BrowserUpdateEvent {
    int32_t kind = 0;
    std::string version, notes, error;
    int64_t size = 0;
    double expires = 0;
  };
  std::optional<bool> GetAutomaticAppUpdates() const;
  bool SetAutomaticAppUpdates(bool);
  struct ReleaseBlock {
    int32_t kind;
    std::string text, url;
  };
  std::vector<ReleaseBlock> InstalledRelease(const std::string& receipt,
                                             const std::string& version) const;
  bool SupportsBrowserUpdateEvents() const;
  std::optional<BrowserUpdateEvent> ParseBrowserUpdateEvent(
      const std::string&,
      const std::string& expected_version) const;
  virtual bool ApplicationRestartReady() const;
  virtual void CommitBrowserUpdateAtShutdown();
  Desktop* ApplicationPrimaryOwner() const;
  std::optional<SiteStylesCore> GetSiteStylesCore() const;
  std::optional<ContentBlockingCore> GetContentBlockingCore() const;
  std::optional<ProfileSettingsCore> GetProfileSettingsCore() const;
  std::optional<WebsiteProfilesCore> GetWebsiteProfilesCore() const;
  bool SubmitWebsiteCommand(const GURL&, bool new_tab);
  void WebsiteCommandDismissed();
  std::optional<LinksSettingsCore> GetLinksSettingsCore() const;
  std::optional<LinksSettingsCore> GetLinksPreferencesCore() const;
#if BUILDFLAG(IS_WIN)
  // A local tab has no underlying page. Only presentation code may project
  // it into a split. Renderer-only commands keep requiring live contents.
  struct LocalFolioTab {
    std::string document;
    std::u16string title;
    bool selected;
  };
  using LocalFolios = std::map<std::string, LocalFolioTab>;
  LocalFolios LocalFolioTabs() const;
  std::string SelectedFolioTab() const;
  void RefreshFolioSelection();
  // Borrow on the UI thread for the regular Library or native tab surface.
  uintptr_t LocalFolioModule() const;
  bool LocalFolioOwner(void** workspace, void** child) const;
#endif
  std::optional<LinksSettingsCore> GetGlanceArchiveCore() const;
  std::optional<LinksSettingsCore> GetModifierGlanceCore() const;
  bool CanOpenGlobalGlanceSession() const;
  std::pair<std::string, std::string> GlobalGlanceSelection() const;
  Profile* SettingsProfileContext(const std::string&) const;
  void PrepareSettingsProfile(std::string,
                              base::RepeatingCallback<bool()>,
                              base::OnceCallback<void(std::u16string)>);
  bool OpenNewDocument();
  void OpenProfileSettingsPage(std::string,
                               int32_t,
                               base::RepeatingCallback<bool()>,
                               base::OnceCallback<void(std::u16string)>,
                               std::string command_address = {});
  std::u16string ArchiveInactiveProfileTabs();
  virtual void ConfigureSiteStylePage(
      content::WebContents*,
      base::RepeatingCallback<bool()> accessible = {});
  std::u16string AddressLabel(const GURL& url) const;
#endif
#if BUILDFLAG(IS_WIN)
  struct DeviceCapture {
    uint64_t ticket;
    base::WeakPtr<content::WebContents> page;
    std::u16string title, host, devices;
    int32_t bits;
  };
  using MediaDismissal = int32_t (*)(int32_t, int32_t, int32_t, int32_t);
  MediaDismissal PlaybackDismissal() const;
  bool CanRetainRegularPage(content::WebContents* page) const;
  bool ReturnToPlayback(content::WebContents* page);
  virtual bool ActivatePlayback(content::WebContents*);
  enum class DocumentEntry { kReject, kManual, kAutomatic };
  virtual DocumentEntry AdmitDocumentPicture(content::WebContents*);
  virtual void AutomaticDocumentEntered(content::WebContents*) {}
  bool SupportsDeviceCaptures() const;
  bool CanRetainDeviceCapture(content::WebContents* page) const;
  std::optional<std::vector<DeviceCapture>> DeviceCaptures();
  void SelectCapture(uint64_t ticket);
  static void StopDeviceCapture(content::WebContents* page);
  void StopOwnedDeviceCaptures();
  virtual void DeviceCaptureUnavailable();
  virtual void DeviceCaptureChanged() {}
  virtual void ConfigureSitePermissionPage(content::WebContents*);
  virtual void ConfigureCredentialPage(content::WebContents*);
  virtual void PresentPendingProfileError(content::RenderFrameHost*) {}
#endif
  bool IsWorkspacePageAccessible(content::WebContents* page) const;
  SidebarFaviconData ManagerSidebarFavicon(const std::string& space,
                                           const std::string& id) const;
  SidebarFaviconData SidebarFavicon(const std::string& id,
                                    content::WebContents* page = nullptr) const;
  SidebarFaviconData TabFavicon(content::WebContents* page) const;
  bool SupportsPageActionPresentation() const;
  std::optional<DesktopPageActionPresentation> PresentPageActions(
      const GURL& url,
      int32_t security,
      double zoom_factor,
      bool has_certificate = false) const;
  bool SetSidebarVisible(bool visible);
  bool SetSidebarOnRight(bool right, std::u16string* save_error = nullptr);
  bool SupportsPrimaryWindowPlacement() const;
  std::optional<PrimaryWindowPlacement> GetPrimaryWindowPlacement() const;
  void SavePrimaryWindowPlacement(const PrimaryWindowPlacement& placement);
  std::optional<gfx::Size> GetPrimaryWindowSize() const;
  void SavePrimaryWindowSize(const gfx::Size& size);
  std::optional<SpaceBackdropStyle> GetActiveSpaceBackdrop() const;
#if BUILDFLAG(IS_LINUX)
  SpaceGradientResolver GetSpaceGradientResolver() const;
#endif
  std::optional<SpaceEditorDraft> GetActiveSpaceEdit() const;
  std::u16string SaveActiveSpaceEdit(const SpaceEditorDraft& draft);
  struct SpacesManagerSnapshot {
    struct Profile {
      std::string id;
      std::u16string name, icon;
    };
    struct Row {
      int32_t kind;
      std::string id, space, folder, profile, website_profile;
      std::u16string title, url, icon, pinned_url;
      uint32_t flags;
      bool muted, pin_away;
    };
    struct Column {
      std::string id, profile;
      std::u16string name, symbol, profile_name, tint;
      uint32_t flags;
      int32_t protection;
      std::optional<SpaceEditorDraft> style;
      std::vector<Row> rows;
      std::vector<Profile> profiles;
    };
    struct Split {
      std::string id, anchor, selected;
      int32_t layout;
      std::vector<std::string> panes;
    };
    uint64_t revision = 0, rows_revision = 0;
    std::vector<Column> columns;
    std::vector<Profile> profiles;
    std::vector<Split> splits;
  };
  bool SupportsSpacesManager() const;
#if BUILDFLAG(IS_WIN)
  bool SetRegularPageMuted(content::WebContents* page, bool muted);
  bool SupportsSidebarSelection() const;
  std::optional<std::string> ResolveSidebarSelection(const char* space,
                                                     const char* active,
                                                     const char* clicked,
                                                     const char* ordered_csv,
                                                     const char* selected_csv,
                                                     int32_t modifiers) const;
  virtual bool CloseSidebarSelection();
#endif
  std::optional<SpacesManagerSnapshot> ReadSpacesManager() const;
  std::pair<std::string, std::u16string> ApplySpacesManager(
      const SpacesManagerSnapshot& expected,
      int32_t operation,
      const std::string& space,
      const std::string& row,
      const std::string& target,
      const std::u16string& text);
  bool IsWorkspaceSpaceAccessible(const std::string& id) const;
  std::u16string SaveManagerSpaceEdit(const SpaceEditorDraft& draft);
  void SelectManagerTab(const SpacesManagerSnapshot& expected,
                        std::string space, std::string tab,
                        base::OnceCallback<void(bool)> done);
  struct PinnedCreateProfile {
    std::string id;
    std::u16string title;
    bool current;
  };
  uint64_t QuerySpaceProfiles(const std::string& space,
                              std::vector<PinnedCreateProfile>* profiles);
  bool AssignSpaceProfile(uint64_t ticket,
                          const std::string& target,
                          const std::u16string& name,
                          const std::u16string& icon);

  bool AssignManagerSpaceProfile(const SpacesManagerSnapshot& expected,
      const std::string& space, const std::string& target,
      const std::u16string& name, const std::u16string& icon,
      base::OnceCallback<void(std::u16string)> done);
  bool EnableSpaceProtection();
  bool ValidateSpaceName(const std::u16string& name) const;
  bool ValidateSpaceSecret(const std::string& secret) const;
  struct SpaceAuthentication {
    uint64_t token = 0;
    std::string space, profile, credential;
    int32_t method = 0;
  };
  struct SpaceChange : SpaceAuthentication {
    struct Retirement {
      std::string previous, next, profile;
      GURL url;
    };
    int32_t operation = 0, placement = 0;
    std::string moving, target, folder, before;
    std::vector<Retirement> retiring;
#if BUILDFLAG(IS_WIN)
    // The selection includes retained pages when a move keeps their profile.
    // Only Core's retiring subset needs consent or a replacement.
    std::vector<Retirement> selection;
    std::string selection_space;
    base::RepeatingCallback<bool()> selection_current;
#endif
  };
  std::pair<std::optional<SpaceChange>, std::u16string> PrepareSpaceChange(
      int32_t operation,
      const std::string& space,
      const std::u16string& name,
      int32_t method,
      const std::string& moving = {},
      const std::string& target = {},
      const std::string& folder = {},
      const std::string& before = {},
      int32_t placement = 0);
  void CancelSpaceChange(const SpaceChange& plan);
  bool CommitSpaceChange(SpaceChange plan,
                         bool authenticated,
                         base::OnceCallback<void(bool, std::u16string)> done);
#if BUILDFLAG(IS_WIN)
  bool CurrentSpacePinReset(uint64_t token) const;
  void AnswerSpacePinReset(uint64_t token, bool accepted);
#endif
  std::optional<SpaceAuthentication> BeginSpaceAuthentication(
      const std::string& space,
      int32_t purpose);
  std::optional<SpaceAuthentication> InspectSpaceProtection(
      const std::string& space) const;
  bool FinishSpaceAuthentication(uint64_t token, bool authenticated);
  void LockProtectedSpaces(const std::string& space = {},
                           uint64_t preserving = 0);
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  bool SupportsEncryptedSpaces() const;
  bool PrivateSpaceBusy() const;
  base::WeakPtr<Desktop> PrivateSpaceOwner() { return weak_.GetWeakPtr(); }
  void CancelPrivateSpaceOpen();
#if BUILDFLAG(IS_WIN)
  void CancelManagerSpaceChange(std::optional<uint64_t> draft_token);
#endif
#if BUILDFLAG(IS_LINUX)
  void OpenPrivateSpace(std::string space,
                        std::u16string name,
                        std::string password,
                        bool protect,
                        base::FilePath recovery,
                        bool reset,
                        base::OnceCallback<void(std::u16string)> done);
#endif
  void SealPrivateSpace(const std::string& space);
  std::u16string PrivateSpaceStatus(const std::string& space) const;
  virtual void PrivateSpaceAccessChanged();
#endif
#if BUILDFLAG(IS_WIN)
  enum class PrivateSeal { kUnknown, kRetrying, kSealed };
  PrivateSeal PrivateSealFor(const std::string& space,
                             const std::string& profile) const;
  bool SupportsSDKPrivateSpaces() const;
  bool SupportsBundledSDKPrivateSpaces() const;
  void SetSDKPrivateStorageReady(bool ready, bool bundled_crypto);
  int PrivateSpaceStorageState(uint64_t token) const;
  void OpenWindowsPrivateSpace(
      SpaceAuthentication request,
      std::optional<SpaceChange> plan,
      std::unique_ptr<windows::SpaceSecret> password,
      WindowsVaultAuthentication authentication,
      base::FilePath recovery_destination,
      bool removing,
      base::OnceCallback<void(std::u16string, bool password_rejected)> done);
  void ReadWindowsPrivateSpaceAuthentication(
      SpaceAuthentication request,
      base::OnceCallback<void(WindowsVaultAuthenticationOptions)> done);
  virtual void ClosePrivateSpaceConsumers(
      const std::set<std::string>& profiles);
  void ResumePrivateUnload();
  virtual void CancelPrivateCloseChecks(const std::set<std::string>& profiles);
  virtual void WithdrawPrivateSpaceConsumers(
      const std::string& profile,
      const std::shared_ptr<WindowsVault>& expected_vault);
  bool IsEncryptedPrivateProfile(const std::string& profile) const;
  std::shared_ptr<WindowsVault> PrivateSpaceVault(
      const std::string& profile) const;
  base::OnceClosure BeginPrivateSpaceFileOperation(const std::string& profile);
#endif

  void SelectSpace(std::string id, bool focus_page);
  bool HandleSpaceShortcut(int key, bool control, bool alt);
  void CloseTab(size_t index);
  bool CanCloseSidebarTab(content::WebContents* page) const;
  void CloseSidebarPage(base::WeakPtr<content::WebContents> page);
  std::optional<SidebarSavedPinRemoval> SavedSidebarPinRemoval(
      const std::string& id) const;
  void RunSavedSidebarPinRemoval(const std::string& space,
                                 const std::string& id,
                                 const SidebarSavedPinRemoval& expected);
  void RunSidebarPinAction(base::WeakPtr<content::WebContents> page,
                           const std::string& expected_space,
                           SidebarPinAction expected_action);
  void ReturnToSidebarPin(const std::string& space_id,
                          base::WeakPtr<content::WebContents> page,
                          SidebarEntry::Kind kind,
                          const SidebarPinReturn& expected);
  void Run(Command command);
  bool SupportsSelectedClosePolicy() const;
  bool CanCloseSelectedTab() const;
  int32_t CloseSelectedTab(bool command_bar,
                           bool library,
                           bool tab_only = false);
  bool RequestClose();
  void FindText(std::u16string_view text, bool forward, bool next);
  bool DismissFind(bool focus_page);
  SidebarDisplay Sidebar() const;
  void ToggleSidebarDisclosure(const std::string& expected_space,
                               const std::string& folder_id);
  std::optional<SplitGroup> GetActiveSplit() const;
  // For visibility checks only. Native panes have a null page.
  std::optional<SplitGroup> DisplaySplit() const;
  std::vector<SplitGroup> GetSplitGroups(
      bool* complete = nullptr,
      bool include_saved = false,
      std::set<std::string>* sidebar_elsewhere = nullptr,
      bool include_folios = false) const;
  void SelectFocusedPane(content::WebContents* page);

  content::WebContents* active() const;
  std::vector<raw_ptr<content::WebContents>> tabs() const;

 protected:
  struct QuickViewSource {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    std::string tab_id, space_id, profile_id;
    std::optional<gfx::PointF> anchor_dip;
    // Hover may resolve a Website Profile without changing the source tab.
    std::string preview_profile_id;
  };
  struct QuickViewDisplay {
    GURL committed_url;
    std::u16string error;
    bool can_promote = false;
    bool closing = false;
  };
  enum class QuickViewPromotionStage { kPrepare, kRollback, kCommit };
  enum class QuickViewEnd {
    kClosed,
    kPromoted,
    kCreationFailed,
    kOwnerRetired
  };

  bool PreHandleMouseEvent(content::WebContents*,
                           const blink::WebMouseEvent&) override;
  std::optional<QuickViewSource> CaptureHoverSource(
      content::WebContents*) const;
  bool MatchesHoverSource(const QuickViewSource&) const;
  std::optional<int32_t> HoverModifier() const;
  std::u16string SetHoverModifier(int32_t);
  std::string HoverProfile(const QuickViewSource&,
                           const GURL&,
                           const std::string& preview_profile = {},
                           bool can_reopen = true) const;
  void PrepareHoverProfile(std::string,
                           base::OnceCallback<void(std::u16string)>);
  Profile* HoverBrowserProfile(const std::string&) const;
  bool PromoteHoverPreview(QuickViewSource,
                           const GURL&,
                           std::string profile,
                           std::unique_ptr<content::WebContents>);
  bool MatchesQuickViewProfile(const QuickViewSource&,
                               content::WebContents*) const;

  void RequestQuickViewClose();
  void RestoreQuickViewPresentation();
  void PromoteQuickView();
  bool IsQuickViewOpen() const;
  bool IsQuickViewPresented() const;
  bool HasRetainedQuickView(std::string_view tab) const;
  SidebarFaviconData QuickViewFavicon(std::string_view tab) const;
  virtual void QuickViewFaviconChanged();
  void SynchronizeQuickViewSelection(bool restore);
  // Only a platform-owned existing preview may retain an occluded source.
  virtual bool IsMountedQuickViewSource(const QuickViewSource&) const;
  virtual bool CanPresentQuickView(const QuickViewSource&) const;
  virtual bool MountQuickView(const QuickViewSource&,
                              content::WebContents&,
                              bool restoring = false);
  bool CanFocusQuickView(content::WebContents*) const;
  virtual void FocusQuickView(content::WebContents&);
  virtual void UpdateQuickViewPresentation(const QuickViewDisplay&);
  void RefreshQuickViewPresentation();
  void FailQuickViewPresentation(content::WebContents&, bool unrevealed);
  virtual void AnimateQuickViewClose(base::OnceClosure);
  virtual bool SetQuickViewPromptPresented(bool presented);
  virtual bool StageQuickViewPromotion(content::WebContents&,
                                       QuickViewPromotionStage);
  virtual void RetireQuickViewPresentation(QuickViewEnd,
                                           bool restore_source_focus);
#if BUILDFLAG(IS_WIN)
  enum class SidebarDragPageState { kUnavailable, kPlaceholder, kLive };
  SidebarDragPageState GetSidebarDragPageState(
      content::WebContents* page) const;

  struct PinnedGlancePromotion {
    // A registered owner lease, not merely a surviving HWND/weak reference.
    std::shared_ptr<Desktop> destination;
    std::string space, url;
    uint64_t workspace_revision = 0, rows_revision = 0, navigation_revision = 0;
  };
  struct PinnedGlanceTarget {
    std::string id;
    std::u16string title;
    bool enabled = false;
  };
  struct PinnedGlanceLink {
    std::shared_ptr<void> plan;
    std::string profile, owner;
    bool quick_view = false;
    base::RepeatingCallback<bool()> valid;
  };
  struct PinnedGlanceReload {
    std::shared_ptr<void> plan;
    std::string space, profile, pending_tab;
    std::u16string title;
    base::RepeatingCallback<bool()> valid, undo;
    base::RepeatingCallback<void(
        base::OnceCallback<void(std::shared_ptr<Desktop>, std::string)>)>
        prepare;
    base::RepeatingCallback<std::pair<std::string, std::u16string>(
        std::shared_ptr<Desktop>)>
        save;
    base::RepeatingCallback<bool(std::shared_ptr<Desktop>)> publish;
  };
  struct PinnedGlanceSession {
    base::ScopedClosureRunner close;
    base::RepeatingCallback<bool()> accessible;
#if BUILDFLAG(IS_WIN)
    base::RepeatingCallback<void(content::WebContents*)> configure_site_styles;
#endif
    raw_ptr<Profile> profile = nullptr;
    std::string id, instance, profile_id, selected_space;
    std::u16string profile_title;
    base::RepeatingCallback<GURL(std::u16string_view)> resolve;
    base::RepeatingCallback<bool(const GURL&)> permits;
    base::RepeatingCallback<bool(const GURL&, std::u16string_view, bool)>
        update;
    base::RepeatingCallback<std::string()> request_close;
    base::RepeatingCallback<bool(const std::string&, bool)> finish_close;
    bool quick_view = false;
    raw_ptr<void> workspace_identity = nullptr;
    base::RepeatingCallback<bool(const ShortcutRouteKey&)> application_quit;
    base::RepeatingCallback<std::optional<uint64_t>()> revision;
    base::RepeatingCallback<std::string()> preview_child;
    base::RepeatingCallback<std::shared_ptr<
        PinnedGlanceLink>(const GURL&, uint32_t, uint64_t, const GURL&)>
        plan_link;
    base::RepeatingCallback<void(const std::string&,
                                 base::OnceCallback<void(std::string)>)>
        load_link_profile;
    base::RepeatingCallback<std::unique_ptr<PinnedGlanceSession>(
        std::shared_ptr<PinnedGlanceLink>)>
        open_link;
    base::RepeatingCallback<std::shared_ptr<PinnedGlanceReload>(
        const std::string&)>
        reload_target;
    base::RepeatingClosure touch;
    base::RepeatingCallback<bool()> can_archive;
    base::RepeatingCallback<
        std::u16string(const std::string&, const GURL&, std::u16string_view)>
        archive;
    base::RepeatingCallback<std::vector<SplitShortcutBinding>()> shortcuts;
    base::RepeatingCallback<std::optional<std::vector<BrowserShortcutBinding>>(
        int32_t)>
        browser_shortcuts;
    base::RepeatingCallback<std::vector<PinnedGlanceTarget>()> targets;
    base::RepeatingCallback<std::unique_ptr<PinnedGlanceSession>()> new_glance;
    base::RepeatingCallback<void(const GlanceDestinationSource&,
                                 base::OnceCallback<void(bool)>)>
        create_destination;
    base::RepeatingCallback<void(const PinnedGlancePromotion&,
                                 const GlanceDestinationSource&,
                                 base::OnceCallback<void(bool)>)>
        reopen_destination;
    base::RepeatingCallback<std::optional<PinnedGlancePromotion>(
        const std::string&)>
        prepare;
    base::RepeatingCallback<std::pair<std::string, std::u16string>(
        const PinnedGlancePromotion&)>
        commit;
  };
  struct ExternalLinkDestination {
    bool glance = false;
    std::string space, profile;
    bool available = false;
    bool SameTarget(const ExternalLinkDestination& other) const {
      return glance == other.glance && space == other.space &&
             profile == other.profile;
    }
  };
  struct ExternalLinkRequest {
    GURL url;
    bool glance_chord = false;
    bool activation_requested = false;
    std::optional<ExternalLinkDestination> destination;
    std::string navigation_profile, load_error;
    bool switching = false, loading = false, loaded = false;
  };
  enum class ExternalLinkProgress {
    kWaiting,
    kOpened,
    kRefused,
    kNeedsRegular
  };
  void ExternalLinkStateChanged();
  base::RepeatingClosure ExternalLinkWake() const;
  bool CanStartWindowlessExternal() const;
  virtual bool PrepareWindowlessExternal();
  virtual void ShowExternalRegularWindow(Desktop& primary,
                                         base::OnceCallback<void(bool)> ready);
  ExternalLinkProgress TryOpenExternalLink(
      std::shared_ptr<ExternalLinkRequest> request,
      bool windowless = false);
  virtual bool OwnsExternalActivation() const;
  virtual bool CanActivateExternalWindow() const;
  virtual void ActivateExternalWindow();
  virtual bool CanReceiveExternalLinks() const;
  virtual bool ShowWindowlessExternalGlance(const GURL& url,
                                            const std::string& profile,
                                            bool chord);
  virtual bool ShowExternalGlance(const GURL& url,
                                  const std::string& profile,
                                  bool chord);
  bool SupportsTrafficControl() const;
  TrafficControlCallbacks TrafficCoreCallbacks() const;
  void* OpenTrafficControlDraft() const;
  bool SupportsPinnedGlance() const;
  std::string PinnedGlanceProfileID() const;
  std::vector<SplitShortcutBinding> GlanceShortcuts() const;
  std::unique_ptr<PinnedGlanceSession> OpenPinnedGlanceSession();
  std::unique_ptr<PinnedGlanceSession> OpenGlobalGlanceSession();
  struct ModifierGlanceRequest {
    QuickViewSource source;
    GURL url;
    uint32_t flags = 0;
    std::string profile;
    base::TimeTicks observed_at;
  };
  void ObserveModifierGlanceMouse(content::WebContents*,
                                  const blink::WebMouseEvent&);
  bool MatchesModifierGlance(const ModifierGlanceRequest&,
                             bool presenting = false) const;
  virtual bool CanPresentModifierGlance() const;
  virtual content::WebContents* PresentModifierGlance(
      const ModifierGlanceRequest&,
      std::unique_ptr<content::WebContents>,
      const content::OpenURLParams*,
      base::OnceCallback<void(content::NavigationHandle&)>);
  std::unique_ptr<PinnedGlanceSession> OpenModifierGlanceSession(
      const ModifierGlanceRequest&);

  std::unique_ptr<PinnedGlanceSession> OpenExternalGlanceSession(
      const GURL& url,
      const std::string& profile,
      bool chord,
      bool windowless = false);
  base::ScopedClosureRunner AcquirePinnedGlanceAdoption(const std::string& id);
  bool BeginPinnedGlanceReplacement();
  bool CompletePinnedGlanceReplacement();
  virtual void ShowPinnedGlanceReplacement(
      Desktop& primary,
      const GlanceDestinationSource& source,
      base::OnceClosure closed,
      base::OnceCallback<void(bool)> ready);
  bool AdoptPinnedGlancePage(const PinnedGlancePromotion&,
                             const std::string& id,
                             std::unique_ptr<content::WebContents>& page);
  bool FinishPinnedGlancePage(const PinnedGlancePromotion&,
                              const std::string& id,
                              content::WebContents* page);
  void PreparePinnedGlanceDestination(
      const std::string& space,
      base::OnceCallback<void(std::string)> ready);
  virtual void ShowGlanceRegularDestination(
      Desktop& primary,
      const GlanceDestinationSource& source,
      base::OnceCallback<void(bool)> ready);
  virtual void ShutdownPinnedGlances();
#endif
 public:
  struct RegularSplitIntent {
    struct Source {
      base::WeakPtr<Desktop> owner;
      base::WeakPtr<content::WebContents> page;
      content::WeakDocumentPtr document;
      std::string id, profile;
      GURL url;
      int64_t navigation = 0;
    };
    int32_t operation = 0;
    std::string space, selected, target, layout;
    uint64_t workspace_revision = 0, rows_revision = 0;
    std::vector<Source> sources;
    std::vector<std::string> profiles;
    std::vector<std::string> order;
    std::optional<int32_t> sidebar_drop;
    std::string drop_anchor;
    std::optional<SplitSizing> sizing;
  };
  bool SupportsRegularSplitActions() const;
  bool SupportsRegularSplitDrop() const;
  std::optional<RegularSplitIntent> PrepareRegularSplitDrop(
      const std::string& moving,
      SplitLayout layout,
      const std::vector<std::string>& order);
  bool ValidateRegularSplitDrop(const RegularSplitIntent&) const;
  bool SupportsRegularSplitSidebarDrop() const;
  std::optional<RegularSplitIntent> PrepareRegularSplitSidebarDrop(
      const std::string& moving,
      int32_t placement,
      const std::string& anchor);
  bool CanBeginSplitCommand();
  std::vector<SplitShortcutBinding> SplitShortcuts() const;
  std::optional<RegularSplitIntent> PrepareRegularSplit(
      int32_t operation,
      const std::string& target,
      const std::string& layout);
  bool CommitRegularSplit(const RegularSplitIntent& intent,
                          base::RepeatingCallback<bool()> may_focus,
                          std::u16string* error);
  bool BeginSplitCommandBar(base::RepeatingClosure update);
  CommandSubmission SubmitSplitCommand(
      std::optional<size_t> row,
      bool provider_only,
      base::RepeatingCallback<bool()> may_commit,
      base::RepeatingCallback<bool()> may_focus,
      base::OnceCallback<void(CommandSubmission)> done);
  std::optional<RegularSplitIntent> PrepareSplitResize();
 protected:
  bool HasLiveTabInAnyWindow(std::string_view id,
                             bool include_pending = false) const;
  bool IsLiveSidebarPage(content::WebContents* page) const;
#if BUILDFLAG(IS_WIN)
  bool SupportsRecentTabs() const;
  bool CanBeginRecentTabs(content::WebContents* source) const;
  std::vector<RecentTabsBinding> RecentTabsBindings(uint64_t held = 0) const;
  bool BeginRecentTabs(bool backward,
                       base::RepeatingCallback<void*(bool)> private_open = {});
  bool AdvanceRecentTabs(bool backward);
  std::vector<RecentTabSnapshot> RecentTabsRows() const;
  std::string RecentTabsChoice(const std::string& id = {}) const;
  bool RemoveRecentClosedTab(const std::string& id);
  void EndRecentTabs();
  struct SidebarClearTarget {
    bool manager = false;
    std::string space, profile;
    std::vector<std::pair<std::string, std::string>> tabs;
    bool operator==(const SidebarClearTarget&) const = default;
  };
  std::optional<SidebarClearTarget> CaptureManagerClear(const std::string& space) const;
  bool ManagerPinCloseRemoves(const std::string& id) const;
  bool CanUseManagerPage(const SpacesManagerSnapshot::Row& row) const;
  bool CanReturnEssential(const SpacesManagerSnapshot::Row& row) const;
  bool SelectionPinCloseRemoves(const std::string& id) const;
  bool CloseManagerTab(const SpacesManagerSnapshot& expected,
      const std::string& space, const std::string& id,
      base::RepeatingCallback<bool()> may_finish,
      base::OnceCallback<void(bool, std::u16string)> done);
  std::optional<SidebarClearTarget> CaptureSidebarClear(
      const std::string& space) const;
  void ClearSidebarTabs(SidebarClearTarget expected,
                        base::RepeatingCallback<bool()> can_begin,
                        base::RepeatingCallback<bool()> can_continue);
  void CloseRecentTab(std::string id,
                      base::RepeatingCallback<bool()> may_finish,
                      base::OnceCallback<void(bool, std::u16string)> done);
  base::OnceClosure PrepareRecentTabSelection(
      std::string id,
      std::string space,
      std::string profile,
      base::RepeatingCallback<bool(bool)> may_finish,
      base::OnceCallback<void(std::u16string)> done,
      std::string essential_home = {});

  struct PinnedPrivateSession {
    base::ScopedClosureRunner close;
    base::RepeatingCallback<GURL(std::u16string_view)> resolve;
    base::RepeatingCallback<bool(const GURL&)> permits;
    base::RepeatingCallback<void(const GURL&, std::u16string_view)> commit;
    raw_ptr<Profile> profile = nullptr;

    // A multi-page owner uses these together, on the browser UI sequence.
    base::RepeatingCallback<std::optional<std::vector<PinnedPrivateTab>>()>
        read_tabs;
    // Probe once with an empty private session before binding keyed rows.
    base::RepeatingCallback<bool()> supports_tab_close;
    base::RepeatingCallback<GURL(std::u16string_view)> resolve_new_tab;
    base::RepeatingCallback<GURL(const base::Uuid&, std::u16string_view)>
        resolve_location;
    base::RepeatingCallback<bool(const base::Uuid&, const GURL&)> permits_tab;
    base::RepeatingCallback<base::Uuid(const GURL&, std::u16string_view)>
        add_tab;
    base::RepeatingCallback<
        bool(const base::Uuid&, const GURL&, std::u16string_view)>
        commit_tab;
    base::RepeatingCallback<bool(const base::Uuid&)> select_tab;
    base::RepeatingCallback<void*(bool)> open_recent_tabs;
    base::RepeatingCallback<std::unique_ptr<PinnedPrivateCommand>(bool, bool)>
        open_command;
    base::RepeatingCallback<std::string(int32_t,
                                        const std::string&,
                                        const std::string&,
                                        const std::string&,
                                        const GURL&,
                                        std::u16string_view)>
        hover_action;
    // Invoke only after the exact live page approves its pending unload.
    base::RepeatingCallback<bool(const base::Uuid&)> commit_consented_close;
    base::RepeatingCallback<std::optional<std::vector<PinnedPrivateSplit>>()>
        read_splits;
    base::RepeatingCallback<bool(PrivateSplitRequest&, bool)> split;
    base::RepeatingCallback<GURL(std::optional<base::Uuid>)> new_document;
    base::RepeatingCallback<std::optional<
        std::string>(const std::string&, const std::string&, int32_t, int32_t)>
        shortcut_intent;
    base::RepeatingCallback<std::optional<std::string>()>
        application_quit_stamp;
    base::RepeatingCallback<std::optional<std::string>(const std::string&,
                                                       const std::string&)>
        preview_quit_stamp;
  };

  bool UpdateProtectedPageHold(content::WebContents* page,
                               views::WebView* view);
  virtual bool CanOpenManagerWindow() const;
  bool RebindManagerWebsiteProfile(const std::string& space,
                                   const std::string& id,
                                   const std::string& target,
                                   base::RepeatingCallback<bool()> current);
  bool ShowManagerTabInNewWindow(const SpacesManagerSnapshot& expected,
                                 const std::string& space,
                                 const std::string& tab);
  static bool SetProtectedPageSurfacesLocked(content::WebContents* page,
                                             bool locked);
  std::vector<raw_ptr<content::WebContents>> RetainedWorkspacePages() const;

  void UpdateProtectedQuickView();
  virtual bool SetProtectedQuickViewParked(bool parked,
                                           const QuickViewSource& source);
  struct SearchProviderEntry {
    std::string id;
    std::u16string name;
    std::u16string query_url;
  };

  struct SearchProviderSettings {
    std::vector<PinnedCreateProfile> profiles;
    std::string profile_id;
    std::vector<SearchProviderEntry> providers;
  };

  struct SearchProviderDraft {
    bool can_add;
    bool duplicate;
  };

  struct NativeSearchEngine {
    std::u16string name;
    std::u16string keyword;
    bool selectable = false;
    bool operator==(const NativeSearchEngine&) const = default;
  };

  struct NativeSearchSettings {
    std::string profile;
    uint64_t revision = 0;
    bool available = false;
    bool loaded = false;
    bool can_set_engine = false;
    bool can_set_suggestions = false;
    bool engine_controlled = false;
    bool suggestions_controlled = false;
    bool suggestions = false;
    std::u16string keyword;
    std::u16string name;
    std::vector<NativeSearchEngine> engines;
    bool mirror_synced = false;
    std::u16string mirror_error;
    bool operator==(const NativeSearchSettings&) const = default;
  };

  struct NativeDownloadSettings {
    std::string profile;
    uint64_t revision = 0;
    bool available = false;
    bool loaded = false;
    bool location_controlled = false;
    bool prompt_controlled = false;
    bool location_managed = false;
    bool prompt_managed = false;
    bool can_choose_folder = false;
    bool can_set_ask = false;
    bool ask_download_location = false;
    std::u16string path;
    std::u16string folder_name;
    bool operator==(const NativeDownloadSettings&) const = default;
  };

  bool SupportsNativeDownloadSettings() const;
  std::optional<NativeDownloadSettings> ReadNativeDownloadSettings(
      const std::string& profile);
  std::u16string SetNativeDownloadAsk(const std::string& profile,
                                      uint64_t revision,
                                      bool value,
                                      base::RepeatingCallback<bool()> may_edit);
  void SetNativeDownloadPath(std::string profile,
                             uint64_t revision,
                             base::FilePath path,
                             base::RepeatingCallback<bool()> may_edit,
                             base::OnceCallback<void(std::u16string)> done);
  void PrepareNativeDownloadProfile(
      std::string profile,
      base::RepeatingCallback<bool()> may_read,
      base::OnceCallback<void(std::u16string)> ready);

  bool SupportsNativeSearchSettings() const;
  bool CanManageNativeSearchSettings() const;
  std::optional<NativeSearchSettings> ReadNativeSearchSettings(
      const std::string& profile);
  std::u16string SetNativeSearchEngine(
      const std::string& profile,
      uint64_t revision,
      const std::u16string& keyword,
      base::RepeatingCallback<bool()> may_edit);
  std::u16string SetNativeSearchSuggestions(
      const std::string& profile,
      uint64_t revision,
      bool value,
      base::RepeatingCallback<bool()> may_edit);
  std::u16string RetryNativeSearchMirror(
      const std::string& profile,
      uint64_t revision,
      base::RepeatingCallback<bool()> may_edit);

  void PrepareNativeSearchProfile(
      std::string profile,
      base::RepeatingCallback<bool()> may_read,
      base::OnceCallback<void(std::u16string)> ready);
  void OpenNativeSearchSettings(std::string profile,
                                uint64_t revision,
                                base::RepeatingCallback<bool()> may_edit,
                                base::OnceCallback<void(std::u16string)> done);

  bool SupportsSearchProviderSettings() const;
  std::optional<SearchProviderSettings> ReadSearchProviderSettings(
      const char* requested_profile) const;
  std::optional<SearchProviderDraft> ValidateSearchProvider(
      const std::string& profile,
      const std::string& name,
      const std::string& query_url) const;
  std::u16string AddSearchProvider(const std::string& profile,
                                   const std::string& name,
                                   const std::string& query_url);
  std::u16string RemoveSearchProvider(const std::string& profile,
                                      const std::string& provider);
#endif

  uint32_t QueryPinnedWorkspaceCreate(
      std::string_view expected_space,
      std::vector<PinnedCreateProfile>* profiles) const;
  bool SupportsPinnedCreateProfileIcon() const;
  bool CreatePinnedWorkspaceEntry(
      PinnedCreateKind kind,
      std::string expected_space,
      std::string profile_id,
      std::u16string_view name,
      std::u16string_view icon,
      base::RepeatingCallback<bool()> can_activate,
      base::OnceCallback<void(std::u16string)> report_failure);

  bool CanSwitchSpace() const;
  bool IsActiveSpace(std::string_view id) const {
    return active_space_id_ == id;
  }
  const std::string& ActiveSpaceProfileID() const { return space_profile_id_; }
  bool IsWorkspaceProfileAccessible(const std::string& id) const;
  void NotifyOtherWindowOfWorkspaceChange();

  std::string PinnedLibraryProfileID() const;
  bool SupportsLibraryProfiles() const;
  std::vector<PinnedCreateProfile> PinnedLibraryProfiles() const;
  Profile* PinnedLibraryProfile(const std::string& id) const;
  void EnsurePinnedLibraryProfile(
      std::string id,
      base::OnceCallback<void(std::u16string)> ready);

  struct PinnedArchiveRow {
    std::string id, profile;
    std::u16string title, host;
    double closed;
    bool enabled;
  };
  bool SupportsPinnedArchive() const;
  std::optional<std::vector<PinnedArchiveRow>> PinnedArchiveRows(
      const std::string& query) const;
  void RestorePinnedArchive(std::string id,
                            base::RepeatingCallback<bool()> can_activate,
                            base::OnceCallback<void(std::u16string)> done);

#if BUILDFLAG(IS_WIN)
  DesktopDownloadIndex* PinnedLibraryDownloadIndex() const;
  Profile* PinnedDownloadsProfile() const;
  bool SupportsPinnedPrivateSession() const;
  std::string PinnedPrivateParentProfileID() const;
  std::unique_ptr<PinnedPrivateSession> OpenPinnedPrivateSession();
#endif
  virtual void Update() = 0;
  // Complete a pending native attachment without showing a covered window.
  virtual void LayoutSelectedPage(content::WebContents* page) = 0;
  virtual void OpenCommandBar(bool new_tab) = 0;
  virtual void CloseWindow() = 0;
  virtual void RequestWindowClose();
  bool SupportsSwiftRegularWindow() const;
  virtual bool CanOpenNativeRegularChild() const;
  virtual bool SupportsMultipleRegularWindows() const;
  bool SupportsRegularWindowLayout() const;
  std::vector<base::WeakPtr<Desktop>> RegularWindowOwners() const;
#if BUILDFLAG(IS_WIN)
  std::set<base::Uuid> MountedWorkspaceTabIDs() const;
  base::RepeatingCallback<std::vector<base::WeakPtr<Desktop>>()>
  RegularWindowDispatcher() const;
#endif
  virtual void ShowRestoredRegularWindow(
      Desktop& primary,
      std::optional<PrimaryWindowPlacement> frame,
      base::OnceCallback<void(bool)> ready);
  void SaveRegularWindowPlacement(const PrimaryWindowPlacement& frame);
  virtual bool RegularBrowsingContainerAvailable() const;
  // Query only. A minimized window can accept an explicit Glance promotion
  // without becoming available to unrelated regular-window operations.
  virtual bool CanRestoreGlanceDestination() const;
  virtual bool RegularWindowHasForeground() const;
  virtual bool RegularPageMounted(content::WebContents* page) const;
  bool SelectCreatedTab(const std::string& space, const std::string& tab);
  ReloadAction SelectedReloadAction() const;
  bool CanGoBack(content::WebContents* page) const;
  virtual void ShowCreatedTabToast(const std::string& space,
                                   const std::string& tab,
                                   bool duplicate);
  virtual void ShowRendererProfileWarning();
  void ReconcileRegularPageHosts();
  virtual void ShowRegularChild(Desktop& primary,
                                base::OnceCallback<void(bool)> ready);
  virtual void ActivateRegularWindow();
  virtual bool ParkPrimaryForRegularChild(Desktop& child);
  virtual void ParkRegularWindow();
  virtual bool SetRegularRestoreBusy(bool busy);
  bool RegularRestoreBusy() const { return regular_restore_busy_; }
  bool CancelRegularRestore();
  void CancelRegularRestoreCloseIntent();
  virtual bool PrepareRegularTabHost();
  bool CanTransferRegularTab(content::WebContents* page) const;
  virtual void PresentPreparedRegularTab();
#if BUILDFLAG(IS_WIN)
  virtual bool SupportsRegularTabWindows() const;
  virtual void ShowDetachedRegularWindow(Desktop& source,
                                         uint64_t serial,
                                         const gfx::Point& screen,
                                         bool from_menu,
                                         base::OnceCallback<void(bool)> ready);
#endif
  virtual void FocusRegularTabWhenActive(content::WebContents* page);
  void BeforeUnloadFired(content::WebContents*, bool, bool*) override;
  virtual void ShowRegularWindowWarning(std::u16string title,
                                        std::u16string message);
  virtual void ShowRegularTabCloseError(std::u16string message);
  virtual bool HandlePlatformShortcut(int key, bool shift);
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent&) override;
  virtual bool IsCommandBarOpen() const = 0;
  virtual bool CanFocusAfterSpaceSwitch() const;
  virtual bool PrepareSpaceSwitch();
  virtual void FocusEmptyPage();
  virtual void SpaceChanged();
  virtual bool ShowFind(bool focus) = 0;
  virtual void HideFind() = 0;
  virtual void UpdateFindCount(int total, int ordinal, bool final) = 0;
  virtual bool SupportsCommandHistory() const;
  virtual bool SupportsSplitView() const;
  virtual bool SupportsSpaceSwitching() const;
  const std::string* ProfileID(content::WebContents* page) const;
  bool InActiveSpace(content::WebContents* page) const;
  bool WindowClosePending() const { return closing_; }
  bool CanTraversePageFocus() const {
    return PageFocusStateAvailable() && tab_closes_.empty();
  }
  bool IsPendingWindowCloseCheck(const content::WebContents* page) const {
    return closing_ && !unloading_ && checking_page_ == page;
  }
  bool HasPendingSpaceProfileChange() const;
  bool IsPendingSpaceProfileUnload(const content::WebContents* page) const;
  bool IsPendingTabCloseCheck(content::WebContents* page) const;
  bool CanApplyRegularSplit() const;
#if BUILDFLAG(IS_WIN)
  base::ScopedClosureRunner PrepareSidebarCloseChecks(
      std::vector<base::WeakPtr<content::WebContents>> pages);
  bool CanTraversePreparedSidebarClose(
      std::span<const base::WeakPtr<content::WebContents>> pages) const;
  bool ValidateSidebarSplitClose(RegularSplitIntent& intent);
  bool CommitSidebarSplitClose(
      RegularSplitIntent intent,
      std::span<const base::WeakPtr<content::WebContents>> pages);
#endif
  Desktop* FindPendingBeforeUnloadWindow(content::WebContents* page);

 private:
#if BUILDFLAG(IS_WIN)
  std::unique_ptr<PinnedGlanceSession> OpenPinnedGlanceSessionFor(
      const std::string& profile,
      bool from_glance,
      const std::string& source_glance = {},
      const std::string& source_page = {},
      const GURL& external_url = {},
      bool external_chord = false,
      bool external_windowless = false,
      bool global_entry = false,
      const ModifierGlanceRequest* link = nullptr,
      const PinnedGlanceLink* auxiliary = nullptr);
#endif
  bool CaptureRegularSplitSources(RegularSplitIntent&) const;
  bool MatchesRegularSplitSources(const RegularSplitIntent&) const;
  bool FinishRegularSplit(const RegularSplitIntent&,
                          base::RepeatingCallback<bool()> may_focus,
                          std::u16string* error);
  void PublishCommittedSplit(base::RepeatingCallback<bool()> may_focus);

  void FinishDuplicateSidebarTab(std::string space,
                                 std::string id,
                                 GURL address,
                                 std::string prepared_address,
                                 std::string profile,
                                 base::RepeatingCallback<bool()> can_activate,
                                 base::OnceCallback<void(std::u16string)> done,
                                 std::string load_error);
#if BUILDFLAG(IS_WIN)
  bool IsBackOpenerAvailable(content::WebContents* opener,
                             const std::string& space) const;
  content::WebContents* BackOpener(content::WebContents* page) const;
  void BackToOpener();
  struct BackgroundLink;
  void WebContentsCreated(content::WebContents* source,
                          const content::GlobalRenderFrameHostId& opener_id,
                          const std::string& frame_name,
                          const GURL& target_url,
                          content::WebContents* created) override;
  content::WebContents* MeetingLinkOpener(content::WebContents* child) const;
  bool CanParkPreviewForMeetingLink() const;
  virtual bool PrepareMeetingLinkHost();
  virtual void ActivateMeetingLink(content::WebContents* page);
  bool SupportsRendererTabAdoption() const;
  bool IsOwnedRendererTab(content::WebContents* page,
                          bool completing_close = false) const;
  void BeginRendererTabClose(content::WebContents* page);
  bool FinishRendererTabClose(content::WebContents* page, bool approved);
  content::WebContents* AdoptRendererTab(
      content::WebContents* source,
      std::unique_ptr<content::WebContents> page,
      bool foreground,
      bool resume_created);
  bool RouteRendererProfileReplacement(content::NavigationHandle& navigation);
  bool RecheckRendererProfileReplacement() const;
  void PrepareRendererProfileReplacement(int64_t navigation_id);
  void FinishRendererProfileReplacement(int64_t navigation_id, bool approved);
  void LoadRendererReplacement(std::unique_ptr<BackgroundLink> request,
                               std::string load_error);
  bool ArmPendingWebNavigationRetry(base::WeakPtr<content::WebContents> page,
                                    bool reload);
  void ReloadPendingWebNavigation(base::WeakPtr<content::WebContents> page);
  bool MatchesBackgroundLink(const BackgroundLink& request) const;
  bool OwnsBackgroundLinkTarget(const BackgroundLink& request,
                                bool* muted = nullptr);
  content::WebContents* OpenBackgroundLink(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback);
  content::WebContents* FinishBackgroundLink(
      std::unique_ptr<BackgroundLink> request,
      std::string load_error);
#endif
  bool SupportsPendingWebNavigation() const;
  friend class DesktopParts;

  class TabState;
  class QuickViewSession;
  std::vector<QuickViewSession*> QuickViews() const;
  QuickViewSession* QuickViewForPage(content::WebContents*) const;
  bool MatchesRetainedQuickViewSource(const QuickViewSource&) const;
#if BUILDFLAG(IS_WIN)
  class RecentTabsSession;
#endif
  struct QuickViewGesture;
  class SwiftWorkspace;
  class FindSession;
  class CommandSession;
#if BUILDFLAG(IS_WIN)
  class NativeDownloadState;
  NativeDownloadState* NativeDownloadStateFor(const std::string& profile);
  class NativeSearchState;
  NativeSearchState* NativeSearchStateFor(const std::string& profile);
  void FinishNativeSearchSettings(std::string profile,
                                  uint64_t revision,
                                  std::string source_space,
                                  std::string source_tab,
                                  base::RepeatingCallback<bool()> may_edit,
                                  base::OnceCallback<void(std::u16string)> done,
                                  std::string load_error);
#endif
  struct RegularWindow;
  struct ProfileReplacement;
  struct SpaceProfileChange;
  bool BeginSpaceProfileChange(std::string space, std::string source,
      uint64_t ticket, const std::string& target, const std::u16string& name,
      const std::u16string& icon, bool manager,
      base::OnceCallback<void(std::u16string)> done);
  bool StartSpaceChangeRenderers(std::shared_ptr<SpaceProfileChange> request);
#if BUILDFLAG(IS_WIN)
  const SpaceProfileChange* PendingSpacePageConsent() const;
  bool SpaceChangePagesCurrent(const SpaceProfileChange& request) const;
  bool ProjectMissingSplitPane(const std::string& id,
                               std::set<std::string>& elsewhere) const;
#endif
  bool RecheckSpaceProfileChange() const;
  void AdvanceSpaceProfileChange(std::string error, bool approved);
  void CancelSpaceProfileChange(std::u16string error);
  struct WorkspaceSpace;
  bool MatchesSavedRegularTabSelection(const WorkspaceSpace& expected,
                                       const std::string& id) const;
  void FinishSavedRegularTabSelection(WorkspaceSpace expected,
                                      std::string id,
                                      std::string load_error);

  using WorkspaceReady = base::OnceCallback<void(std::string)>;

  std::optional<QuickViewSource> QuickViewSourceFor(
      content::WebContents*,
      const QuickViewSource* mounted_source = nullptr) const;
  bool MatchesQuickViewSource(const QuickViewSource&,
                              bool require_visible = true) const;
#if BUILDFLAG(IS_WIN)
  std::optional<ModifierGlanceRequest> ModifierGlanceLink(
      content::WebContents*,
      const GURL&,
      bool opens_new_page,
      bool from_context_menu);
  content::WebContents* DispatchModifierGlance(
      ModifierGlanceRequest,
      std::unique_ptr<content::WebContents>,
      const content::OpenURLParams*,
      base::OnceCallback<void(content::NavigationHandle&)>);
  uint64_t modifier_glance_ticket_ = 0;
#endif
  std::optional<std::pair<QuickViewSource, uint32_t>> QuickViewLink(
      content::WebContents*,
      const GURL&,
      bool opens_new_page,
      bool from_context_menu) const;
  content::WebContents* BeginQuickView(
      QuickViewSource,
      const GURL&,
      uint32_t flags,
      std::unique_ptr<content::WebContents> created = nullptr,
      bool resume_created = false,
      bool hover = false);
  void FinishQuickViewClose(std::string id, std::string instance);
  void CompleteQuickViewPromotion();
  bool ShouldResumeRequestsForCreatedWindow() override;

  bool OpenRegularWorkspace(Desktop& primary, bool retained_workspace = false);
#if BUILDFLAG(IS_WIN)
  bool OpenGlanceRegularWorkspace(Desktop& primary);
#endif
  std::optional<SavedRegularWindowLayout> ReadRegularWindowLayout() const;
  void RestoreRegularWorkspace(Desktop& primary,
                               const std::string& id,
                               WorkspaceReady ready);
  bool PersistRegularWindowLayout(
      const std::vector<Desktop*>& children,
      const std::vector<std::optional<PrimaryWindowPlacement>>& frames,
      const std::optional<PrimaryWindowPlacement>& primary_frame,
      bool primary_hidden);
  std::optional<int32_t> RegularPageHost(
      const std::string& tab,
      const std::vector<base::WeakPtr<Desktop>>& owners,
      bool visible_only = true) const;
  bool OwnsTab(std::string_view id) const;
  bool TabInOtherWindow(std::string_view id) const;
  void RefreshAfterChildClose();
  std::optional<std::vector<std::string>> PendingProfiles(
      const WorkspaceSpace& space) const;
  void LoadWorkspaceProfiles(std::vector<std::string> pending,
                             WorkspaceReady ready);
  void LoadWorkspaceProfile(base::FilePath path,
                            std::string id,
                            std::vector<std::string> remaining,
                            WorkspaceReady ready,
                            bool safe_path);
  void WorkspaceProfileLoaded(const base::FilePath& path,
                              std::string id,
                              std::vector<std::string> remaining,
                              WorkspaceReady ready,
                              Profile* profile);
  void FinishPinnedArchiveRestore(std::string id,
                                  GURL address,
                                  std::string profile,
                                  base::RepeatingCallback<bool()> can_activate,
                                  base::OnceCallback<void(std::u16string)> done,
                                  std::string load_error);
  bool CanCreatePinnedWorkspaceEntry(std::string_view expected_space) const;
  void FinishPinnedWorkspaceCreate(
      std::string expected_space,
      std::string profile_id,
      std::string name,
      std::string saved_space_id,
      base::RepeatingCallback<bool()> can_activate,
      base::OnceCallback<void(std::u16string)> report_failure,
      std::string load_error);

  void FinishSpaceSwitch(const std::string& id,
                         bool focus_page,
                         bool was_accessible,
                         std::string error);
  void RestoreSpace(const WorkspaceSpace& space, bool focus_page);
  Profile* LoadedProfile(const std::string& id) const;
  Profile* NewTabProfile() const;
  void Add(std::unique_ptr<content::WebContents> page,
           bool activate,
           std::string id = {},
           std::string space_id = {},
           bool observed_from_creation = false);
  bool TransferRegularPagesTo(
      Desktop& target,
      const std::vector<base::WeakPtr<content::WebContents>>& pages);
  void MoveRegularTabTo(Desktop& target,
                        content::WebContents* page,
                        size_t target_index,
                        bool select);
  content::WebContents* CreateTab(const GURL& url,
                                  bool activate,
                                  bool picked_file = false);
  void FocusActive(bool focus_page = true);
  bool SelectPage(content::WebContents* page);
  bool CanUseSidebarPage(content::WebContents* page) const;
  std::optional<SidebarPinAction> PinActionForPage(
      content::WebContents* page) const;
  base::WeakPtr<content::WebContents> SidebarPinPage(
      const std::string& id) const;
  void BeginCrossOwnerPinClose(base::WeakPtr<Desktop> requester,
                               base::WeakPtr<content::WebContents> page,
                               const std::string& space);
  bool FinishCrossOwnerPinClose(content::WebContents* page, bool approved);
#if BUILDFLAG(IS_WIN)
  struct ClearTabsRequest;
  std::optional<uint32_t> ClearTabMedia(
      const std::string& space,
      const std::string& id,
      const std::string& profile,
      base::WeakPtr<content::WebContents>* source = nullptr,
      bool manager = false) const;
  std::optional<uint32_t> ManagerClearTabMedia(const std::string& space,
      const std::string& id, const std::string& profile,
      base::WeakPtr<content::WebContents>* source = nullptr) const;
  void AdvanceClearTabs(std::shared_ptr<ClearTabsRequest> request);
  void CloseWorkspaceTab(std::string id,
                         std::string space,
                         std::string profile,
                         std::optional<uint64_t> recent_generation,
                         base::RepeatingCallback<bool()> may_finish,
                         base::OnceCallback<void(bool, std::u16string)> done,
                         bool manager = false);
  bool FinishWorkspaceTabClose(content::WebContents*, bool);
#endif
  void PerformSavedSidebarPinRemoval(std::string space,
                                     std::string id,
                                     SidebarSavedPinRemoval expected);
  void PerformSidebarPinAction(base::WeakPtr<content::WebContents> page,
                               const std::string& expected_space,
                               SidebarPinAction expected_action);
  void RequestTabClose(content::WebContents* page,
                       bool close_window_if_last = false,
                       const content::WeakDocumentPtr* prior_consent = nullptr);
  void BeginChildTabClose(content::WebContents* page,
                          bool prior_consent = false);
  bool IsCurrentSelectedClose(content::WebContents* page) const;
  const TabState* LiveTabState(content::WebContents* page,
                               bool include_pending) const;
#if BUILDFLAG(IS_WIN)
  std::optional<SidebarFolderPage> CaptureSidebarFolderPage(
      const SidebarFolderSnapshot& snapshot,
      const SidebarFolderMember& member) const;
  void FinishSidebarFolderSelection(
      SidebarFolderSelection expected,
      base::RepeatingCallback<bool()> can_activate,
      base::RepeatingCallback<bool()> can_present,
      base::OnceClosure selected,
      base::OnceClosure done,
      std::string load_error);
  bool MatchesSelectedSidebarFolderMember(
      const SidebarFolderSelection& expected,
      bool restoring_here = false) const;
  void QueueFolderProjectionUpdate();
  bool HasPendingTabRestore(std::string_view id) const;
  enum class TabPageCheck { kExclusive, kEssentialOccupancy };
  bool TabPageOwnersClear(const std::string& id,
                          TabPageCheck check,
                          content::WebContents* clear_source,
                          bool restoring_here = false,
                          const SpaceProfileChange* selection = nullptr) const;
  bool RetainEssentialPage(const std::string& id) const;
  void RefreshEssentialPlaceholder(base::WeakPtr<content::WebContents> page,
                                   std::string id,
                                   std::string space,
                                   GURL address);
  bool SavedPinPageAbsent(const std::string& id,
                          bool restoring_here = false) const;
  bool SavedTabPageAbsent(const std::string& id,
                          bool restoring_here,
                          content::WebContents* clear_source,
                          const SpaceProfileChange* selection = nullptr) const;
  void PerformSavedSidebarPinReturn(
      SidebarSavedPinReturn expected,
      base::RepeatingCallback<bool()> can_activate,
      base::RepeatingCallback<bool()> can_present);
  bool CommitPlaceholderReturn(const SidebarMetadataTarget& source,
                               const std::string& destination,
                               std::u16string& error);
  bool CanReturnEssentialTarget(const SidebarMetadataTarget& source,
                                const GURL& home) const;
  bool SelectEssentialForReturn(const SidebarMetadataTarget& source,
                                const std::string& destination,
                                std::optional<SidebarPinReturn>& navigate,
                                std::u16string& error);
  void FinishSavedSidebarPinReturn(SidebarSavedPinReturn expected,
                                   base::RepeatingCallback<bool()> can_activate,
                                   base::RepeatingCallback<bool()> can_present,
                                   std::string load_error);
#endif
  bool FinishChildTabClose(content::WebContents* page, bool approved);
  void Remove(base::WeakPtr<content::WebContents> page);
  void RestoreTab(const std::string& id,
                  const std::string& space_id,
                  const std::string& profile_id,
                  const std::string& raw_url,
                  const std::u16string& title,
                  bool selected,
                  bool pending_web_navigation,
                  base::RepeatingCallback<bool()> can_restore = {});
  bool NavigateToPinnedPage(base::WeakPtr<content::WebContents> page,
                            const SidebarPinReturn& expected);
  bool CanNavigate(const GURL& url, content::WebContents* page) const;
  bool SupportsProfileReplacement() const;
  bool RouteProfileReplacement(content::NavigationHandle& navigation);
  bool RecheckProfileReplacement() const;
  void PrepareProfileReplacement(int64_t navigation_id, std::string error);
  void FinishProfileReplacement(int64_t navigation_id, bool approved);
  void LoadVisiblePage(content::WebContents* page);
  void AcknowledgeProfileReplacement(content::NavigationHandle& navigation);
  void RetryProfileAcknowledgment(content::WebContents* page);
  bool CommitTabClose(content::WebContents* page);
  void SaveTab(content::WebContents* page);
  void CheckWindowClose();
  void QueueRegularCloseRecovery();
  void RestoreRegularWindowTabs();

  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;

  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes) override;
  void LoadingStateChanged(content::WebContents*, bool) override;
  bool IsContentsActive(content::WebContents*) override;
  bool ShouldSuppressDialogs(content::WebContents*) override;
  void ActivateContents(content::WebContents* page) override;
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents*) override;
  content::WebContents* AddNewContents(content::WebContents*,
                                       std::unique_ptr<content::WebContents>,
                                       const GURL&,
                                       WindowOpenDisposition,
                                       const blink::mojom::WindowFeatures&,
                                       bool,
                                       bool*) override;
  void CloseContents(content::WebContents*) override;
#if BUILDFLAG(IS_WIN)
  // Runs after page, profile and Core members finish retiring.
  base::ScopedClosureRunner retirement_observation_;
#endif
  raw_ptr<Profile> profile_;
  raw_ptr<DesktopParts> parts_ = nullptr;
  raw_ptr<Desktop> primary_ = nullptr;
  struct LoadedContext {
    raw_ptr<Profile> profile;
    std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
  };
  std::map<std::string, LoadedContext> workspace_profiles_;
#if BUILDFLAG(IS_WIN)
  // Destroy observers before the loaded profile keepalives.
  std::map<std::string, std::unique_ptr<NativeSearchState>> native_search_;
  std::map<std::string, std::unique_ptr<NativeDownloadState>> native_downloads_;
#endif
  std::unique_ptr<DesktopDownloadIndex> download_index_;
  bool space_protection_ready_ = false;
#if BUILDFLAG(IS_LINUX) || BUILDFLAG(IS_WIN)
  struct EncryptedProfile {
    std::string space;
#if BUILDFLAG(IS_WIN)
    std::shared_ptr<WindowsVault> vault;
    std::unique_ptr<WindowsVaultExitWatch> exit_watch;
    base::OnceClosure drained;
    bool core_admitted = false, index_draining = false, index_closed = true;
    bool cleanup_running = false;
    bool enrollment = false, enrollment_committed = false;
    bool enrollment_cleanup_pending = false;
    bool removing = false, removal_committed = false;
    bool removal_cleanup_pending = false, removal_rollback_pending = false;
    bool removal_publication_uncertain = false;
    bool removal_cancelled_index = false;
    bool profile_creation_started = false;
    bool provider_exited = false, withdrawal_confirmed = false;
    bool seal_retrying = false, sealing_admitted_profile = false;
    bool withdrawal_probe_running = false, flush_waiting = false;
    uint64_t flush_generation = 0;
#else
    std::unique_ptr<LinuxVault> vault;
#endif
    std::shared_ptr<bool> destroyed;
    bool sealing = false;
    int loading = 0;
  };
  std::map<std::string, EncryptedProfile> encrypted_profiles_;
#if BUILDFLAG(IS_WIN)
  std::map<std::string, std::string> pending_private_recovery_;
  // Process-local positive evidence only. A missing mount is not a seal.
  std::map<std::string, std::string> sealed_private_spaces_;
  void RecordPrivateSeal(const std::string& profile);
  void ReleasePrivateTabOwnership(content::WebContents* page);
  bool RestorePrivateSpaceOwners(const std::string& space,
                                 const std::string& profile);
  bool OwnsPrivateShutdown() const;
  bool PrivateShutdownBlocked() const;
  void RefreshPrivateSpaceOwners(const std::set<std::string>& profiles = {});
  std::map<std::string, EncryptedProfile> inert_private_cleanup_;
  std::u16string startup_private_storage_notice_;
#endif
#if BUILDFLAG(IS_LINUX)
  std::unique_ptr<LinuxVaultEvents> private_space_events_;
#endif
#if BUILDFLAG(IS_WIN)
  bool sdk_private_storage_ready_ = false;
  bool sdk_private_crypto_bundled_ = false;
#endif
  bool opening_encrypted_profile_ = false;
  uint64_t encrypted_generation_ = 0;
#if BUILDFLAG(IS_LINUX)
  void FinishPrivateSpaceOpen(base::WeakPtr<Desktop> initiator,
                              SpaceAuthentication request,
                              std::optional<SpaceChange> plan,
                              uint64_t generation,
                              base::OnceCallback<void(std::u16string)> done,
                              std::unique_ptr<LinuxVault> vault);
#else
  void FinishWindowsPrivateSpaceOpen(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      std::optional<SpaceChange> plan,
      uint64_t generation,
      bool removing,
      base::OnceCallback<void(std::u16string)> done,
      std::shared_ptr<WindowsVault> vault);
  void AdmitWindowsPrivateSpace(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      std::optional<SpaceChange> plan,
      uint64_t generation,
      bool removing,
      base::OnceCallback<void(std::u16string)> complete);
  void PrivateWindowsIndexPrepared(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      std::optional<SpaceChange> plan,
      uint64_t generation,
      bool removing,
      base::OnceCallback<void(std::u16string)> complete,
      bool prepared);
  void ContinueWindowsPrivateSpace(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      std::optional<SpaceChange> plan,
      uint64_t generation,
      bool removing,
      base::OnceCallback<void(std::u16string)> complete);
  bool DrainWindowsPrivateSpace(const SpaceAuthentication& request,
                                base::OnceClosure done);
  void FlushWindowsPrivateProfile(const std::string& profile);
  bool WatchWindowsPrivateProvider(const std::string& profile);
  void WindowsPrivateProviderExited(std::string profile,
                                    std::shared_ptr<WindowsVault> expected);
  void ConfirmWindowsPrivateWithdrawal(std::string profile);
  void MarkPrivateRecovery(const std::string& profile);
  void RecoverWindowsOrdinaryStorage(
      base::OnceCallback<void(std::string)> ready);
  void FinishWindowsWorkspaceOpen(base::OnceCallback<void(std::string)> ready);
  void ShowStartupPrivateStorageNotice();
  void BeginWindowsStorageRemoval(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      uint64_t generation,
      base::OnceCallback<void(std::u16string)> complete);
  bool FinishWindowsStorageRemoval(std::string profile, bool cleaned);
  void RebindWindowsRemovalIndex(
      base::WeakPtr<Desktop> initiator,
      SpaceAuthentication request,
      uint64_t generation,
      base::OnceCallback<void(std::u16string)> complete);
#endif
  void DrainPrivateProfile(std::string profile);
  void ClosePrivateProfiles(const std::set<std::string>& profiles);
#endif
  std::string active_space_id_;
  std::string space_profile_id_;
#if BUILDFLAG(IS_WIN)
  bool capture_projection_active_ = false;
#endif
  std::unique_ptr<SwiftWorkspace> owned_swift_workspace_;
  raw_ptr<SwiftWorkspace> swift_workspace_ = nullptr;
  std::unique_ptr<RegularWindow> regular_window_;
  std::unique_ptr<CommandSession> command_;
#if BUILDFLAG(IS_WIN)
  base::OnceClosure website_command_;
#endif
  std::unique_ptr<FindSession> find_;
  std::u16string find_query_;
  std::vector<std::unique_ptr<content::WebContents>> tabs_;
  std::unique_ptr<QuickViewSession> quick_view_;
  std::map<std::string, std::unique_ptr<QuickViewSession>>
      retained_quick_views_;
  bool synchronizing_quick_views_ = false;
  std::shared_ptr<SpaceProfileChange> space_profile_change_;
  uint64_t space_profile_menu_ticket_ = 0;
  std::string space_profile_menu_space_;
  std::string space_profile_menu_source_;
  std::vector<std::unique_ptr<content::WebContents>> retiring_space_pages_;
#if BUILDFLAG(IS_WIN)
  std::unique_ptr<RecentTabsSession> recent_tabs_;
  uint64_t recent_tabs_generation_ = 0;
  std::shared_ptr<ClearTabsRequest> clear_tabs_;
  std::set<std::string> glance_adoptions_;
  std::set<std::string, std::less<>> restoring_tab_ids_;
  bool folder_projection_queued_ = false;
  bool glance_replacement_pending_ = false;
#endif
  bool reconciling_regular_pages_ = false;
  std::unique_ptr<ProfileReplacement> profile_replacement_;
  std::unique_ptr<content::WebContents> retiring_profile_page_;
  raw_ptr<content::WebContents> active_ = nullptr;
  bool PageFocusStateAvailable() const {
#if BUILDFLAG(IS_WIN)
    if (ApplicationQuitPending())
      return false;
#endif
    return !HasPendingSpaceProfileChange() && !regular_restore_busy_ &&
           !closing_ && !profile_replacement_ && !retiring_profile_page_ &&
           !switching_space_;
  }
  enum class TabClosePhase { kChecking, kUnloading, kPreparingGroup };
  std::map<content::WebContents*, TabClosePhase> tab_closes_;
  std::vector<raw_ptr<content::WebContents>> close_checks_;
  raw_ptr<content::WebContents> checking_page_ = nullptr;
  bool regular_restore_busy_ = false;
  bool presenting_regular_restore_ = false;
#if BUILDFLAG(IS_WIN)
  struct ApplicationClosePreparation;
  std::unique_ptr<ApplicationClosePreparation> application_close_;
#endif
  bool closing_ = false;
  bool unloading_ = false;
  bool switching_space_ = false;
  bool space_switch_canceled_ = false;
  base::WeakPtrFactory<Desktop> weak_{this};
};

// WinUser defines CreateWindow before this declaration on Windows.
#if BUILDFLAG(IS_WIN)
#pragma push_macro("CreateWindow")
#undef CreateWindow
#endif
std::unique_ptr<Desktop> CreateWindow(Profile* profile,
                                      base::OnceClosure closed);
#if BUILDFLAG(IS_WIN)
#pragma pop_macro("CreateWindow")
#endif
std::unique_ptr<ChromeBrowserMainExtraParts> CreateDesktopParts();
bool HandleDesktopExternalCommandLine(const base::CommandLine& command);
#if BUILDFLAG(IS_WIN)
bool ProtectPinnedGlancePage(
    content::WebContents& page,
    base::RepeatingCallback<bool(const GURL&)> permits);
// Owned, inert HTTP(S) preview navigation; released only before live adoption.
bool ProtectLinkHoverPage(content::WebContents&,
                          base::RepeatingCallback<bool(const GURL&, bool)>);
void ReleaseLinkHoverPage(content::WebContents&);

bool RebindPinnedPrivatePageForAdoption(
    content::WebContents&,
    content::WebContentsDelegate* expected,
    content::WebContentsDelegate* destination,
    base::RepeatingCallback<bool(const GURL&)>);
bool ProtectPinnedPrivatePage(
    content::WebContents& page,
    base::RepeatingCallback<bool(const GURL&)> permits);
#endif

}  // namespace aven

#endif  // AVEN_DESKTOP_DESKTOP_H_
