#ifndef AVEN_DESKTOP_DESKTOP_H_
#define AVEN_DESKTOP_DESKTOP_H_

#include <stdint.h>

#include <array>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "aven_desktop/split_frames.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "content/public/browser/web_contents_delegate.h"
#include "ui/gfx/geometry/size.h"
#include "url/gurl.h"

class ChromeBrowserMainExtraParts;
class Profile;
class ScopedProfileKeepAlive;
namespace base {
class FilePath;
}
namespace content {
class NavigationHandle;
class NavigationThrottleRegistry;
}  // namespace content

namespace aven {

class DesktopDownloadIndex;
class DesktopParts;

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
  kFindPrevious
};

struct Destination {
  GURL url;
  std::u16string label;
};

struct PrimaryWindowPlacement {
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
};

enum class CommandRowType {
  kProvider,
  kNavigation,
  kOpenTab,
  kClosedTab,
  kHistory
};

struct CommandRow {
  std::u16string title;
  std::u16string detail;
  std::u16string action;
  bool selected;
  bool enabled;
  CommandRowType type = CommandRowType::kNavigation;
};

struct SplitGroup {
  SplitLayout layout;
  raw_ptr<content::WebContents> anchor;
  raw_ptr<content::WebContents> selected;
  std::vector<raw_ptr<content::WebContents>> pages;
};

struct EssentialTab {
  std::string id;
  base::WeakPtr<content::WebContents> page;
  std::u16string title;
  std::u16string icon;
  bool in_other_window = false;
};

enum class SidebarPinAction { kReset, kCloseUnloaded };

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
};

struct SidebarDisplay {
  std::string space_id;
  std::u16string space_title;
  bool pins_collapsed = false;
  bool supports_pin_return = false;
  std::vector<EssentialTab> essentials;
  std::vector<SidebarEntry> entries;
};

enum class CommandSubmission { kNone, kProvider, kDismiss };

struct SpaceDisplay {
  std::string id;
  std::u16string title;
  std::u16string symbol;
  bool selected;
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

class Desktop : public content::WebContentsDelegate {
 public:
  explicit Desktop(Profile* profile);
  ~Desktop() override;

  virtual bool Show() = 0;
  virtual void ShowPrimary(base::OnceCallback<void(bool)> ready);
  void OpenSwiftWorkspace(base::OnceCallback<void(std::string)> ready);
  void RestoreTabs();
  Destination Resolve(std::u16string_view input, bool new_tab) const;
  bool CanRankCommands() const;
  bool BeginCommandBar(bool new_tab, base::RepeatingClosure update);
  void EndCommandBar();
  void EditCommandBar(std::u16string_view query);
  void MoveCommandSelection(int offset);
  void ClearCommandProvider();
  std::u16string CommandProvider() const;
  bool CommandHistoryUnavailable() const;
  std::vector<CommandRow> CommandRows() const;
  CommandSubmission SubmitCommand(std::optional<size_t> row,
                                  bool provider_only);
  bool Submit(const GURL& url, bool new_tab);
  bool CanOpenRegularWindow() const;
  void OpenRegularWindow();
  bool CanShowTabInNewWindow(content::WebContents* page) const;
  void ShowTabInNewWindow(content::WebContents* page);
  bool IsRegularChild() const;
  bool HandleRegularChildOnPrimaryClose();
  void Select(size_t index);
  void SelectSidebarPage(base::WeakPtr<content::WebContents> page);
  bool CanReorderOrdinarySidebarTab(content::WebContents* page) const;
  std::u16string ReorderOrdinarySidebarTab(
      const std::string& space_id,
      base::WeakPtr<content::WebContents> page,
      base::WeakPtr<content::WebContents> anchor,
      bool after);
  bool CanChangeSidebarPin(content::WebContents* page) const;
  // A missing result means the original row is no longer eligible.
  std::optional<std::u16string> ChangeSidebarPin(
      const std::string& space_id,
      base::WeakPtr<content::WebContents> page,
      SidebarEntry::Kind expected_kind);
  std::optional<int64_t> SidebarRenameNavigationID(
      content::WebContents* page) const;
  std::optional<std::u16string> RenameSidebarTab(
      const std::string& space_id,
      content::WebContents* page,
      SidebarEntry::Kind expected_kind,
      std::u16string_view original_title,
      std::u16string_view draft);
  std::vector<SpaceDisplay> Spaces() const;
  std::optional<SidebarPreferences> GetSidebarPreferences() const;
  bool SetSidebarVisible(bool visible);
  bool SetSidebarOnRight(bool right);
  bool SupportsPrimaryWindowPlacement() const;
  std::optional<PrimaryWindowPlacement> GetPrimaryWindowPlacement() const;
  void SavePrimaryWindowPlacement(const PrimaryWindowPlacement& placement);
  std::optional<gfx::Size> GetPrimaryWindowSize() const;
  void SavePrimaryWindowSize(const gfx::Size& size);
  std::optional<SpaceBackdropStyle> GetActiveSpaceBackdrop() const;
  std::optional<SpaceEditorDraft> GetActiveSpaceEdit() const;
  std::u16string SaveActiveSpaceEdit(const SpaceEditorDraft& draft);
  void SelectSpace(std::string id, bool focus_page);
  bool HandleSpaceShortcut(int key, bool control, bool alt);
  void CloseTab(size_t index);
  bool CanCloseSidebarTab(content::WebContents* page) const;
  void CloseSidebarPage(base::WeakPtr<content::WebContents> page);
  void RunSidebarPinAction(base::WeakPtr<content::WebContents> page,
                           const std::string& expected_space,
                           SidebarPinAction expected_action);
  void ReturnToSidebarPin(const std::string& space_id,
                          base::WeakPtr<content::WebContents> page,
                          SidebarEntry::Kind kind,
                          const SidebarPinReturn& expected);
  void Run(Command command);
  bool RequestClose();
  void FindText(std::u16string_view text, bool forward, bool next);
  bool DismissFind(bool focus_page);
  SidebarDisplay Sidebar() const;
  void ToggleSidebarDisclosure(const std::string& expected_space,
                               const std::string& folder_id);
  std::optional<SplitGroup> GetActiveSplit() const;
  std::vector<SplitGroup> GetSplitGroups(bool* complete = nullptr) const;
  void SelectFocusedPane(content::WebContents* page);

  content::WebContents* active() const;
  std::vector<raw_ptr<content::WebContents>> tabs() const;

 protected:
  virtual void Update() = 0;
  virtual void OpenCommandBar(bool new_tab) = 0;
  virtual void CloseWindow() = 0;
  bool SupportsSwiftRegularWindow() const;
  virtual bool CanOpenNativeRegularChild() const;
  virtual void ShowRegularChild(Desktop& primary,
                                base::OnceCallback<void(bool)> ready);
  virtual void ActivateRegularWindow();
  virtual bool ParkPrimaryForRegularChild(Desktop& child);
  virtual void ParkRegularWindow();
  virtual bool PrepareRegularTabHost();
  virtual void PresentPreparedRegularTab();
  virtual void FocusRegularTabWhenActive(content::WebContents* page);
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
  bool CanTraversePageFocus() const {
    return !closing_ && tab_closes_.empty() && !profile_replacement_ &&
           !retiring_profile_page_ && !switching_space_;
  }
  bool IsPendingWindowCloseCheck(const content::WebContents* page) const {
    return closing_ && !unloading_ && checking_page_ == page;
  }
  bool IsPendingTabCloseCheck(content::WebContents* page) const;
  Desktop* FindPendingBeforeUnloadWindow(content::WebContents* page);

 private:
  friend class DesktopParts;

  class TabState;
  class SwiftWorkspace;
  class FindSession;
  class CommandSession;
  struct RegularWindow;
  struct ProfileReplacement;
  struct WorkspaceSpace;
  using WorkspaceReady = base::OnceCallback<void(std::string)>;

  bool OpenRegularWorkspace(Desktop& primary);
  bool OwnsTab(std::string_view id) const;
  bool TabInOtherWindow(std::string_view id) const;
  void NotifyOtherWindowOfWorkspaceChange();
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
  bool CanSwitchSpace() const;
  void FinishSpaceSwitch(const std::string& id,
                         bool focus_page,
                         std::string error);
  void RestoreSpace(const WorkspaceSpace& space, bool focus_page);
  bool InActiveSpace(content::WebContents* page) const;
  Profile* LoadedProfile(const std::string& id) const;
  Profile* NewTabProfile() const;
  const std::string* ProfileID(content::WebContents* page) const;
  void Add(std::unique_ptr<content::WebContents> page,
           bool activate,
           std::string id = {},
           std::string space_id = {});
  void MoveRegularTabTo(Desktop& target,
                        content::WebContents* page,
                        size_t target_index,
                        bool select);
  content::WebContents* CreateTab(const GURL& url, bool activate);
  void FocusActive(bool focus_page = true);
  bool SelectPage(content::WebContents* page);
  SidebarPinAction PinActionForPage(content::WebContents* page) const;
  void PerformSidebarPinAction(base::WeakPtr<content::WebContents> page,
                               const std::string& expected_space,
                               SidebarPinAction expected_action);
  void RequestTabClose(content::WebContents* page);
  void BeginChildTabClose(content::WebContents* page);
  bool FinishChildTabClose(content::WebContents* page, bool approved);
  void Remove(base::WeakPtr<content::WebContents> page);
  void RestoreTab(const std::string& id,
                  const std::string& space_id,
                  const std::string& profile_id,
                  const GURL& url,
                  const std::u16string& title,
                  bool selected,
                  bool pending_web_navigation);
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

  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;

  void NavigationStateChanged(content::WebContents*,
                              content::InvalidateTypes) override;
  void LoadingStateChanged(content::WebContents*, bool) override;
  bool IsContentsActive(content::WebContents*) override;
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
  void BeforeUnloadFired(content::WebContents*, bool, bool*) override;
  raw_ptr<Profile> profile_;
  raw_ptr<DesktopParts> parts_ = nullptr;
  raw_ptr<Desktop> primary_ = nullptr;
  struct LoadedContext {
    raw_ptr<Profile> profile;
    std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
  };
  std::map<std::string, LoadedContext> workspace_profiles_;
  std::unique_ptr<DesktopDownloadIndex> download_index_;
  std::string active_space_id_;
  std::string space_profile_id_;
  std::unique_ptr<SwiftWorkspace> owned_swift_workspace_;
  raw_ptr<SwiftWorkspace> swift_workspace_ = nullptr;
  std::unique_ptr<RegularWindow> regular_window_;
  std::unique_ptr<CommandSession> command_;
  std::unique_ptr<FindSession> find_;
  std::u16string find_query_;
  std::vector<std::unique_ptr<content::WebContents>> tabs_;
  std::unique_ptr<ProfileReplacement> profile_replacement_;
  std::unique_ptr<content::WebContents> retiring_profile_page_;
  raw_ptr<content::WebContents> active_ = nullptr;
  enum class TabClosePhase { kChecking, kUnloading };
  std::map<content::WebContents*, TabClosePhase> tab_closes_;
  std::vector<raw_ptr<content::WebContents>> close_checks_;
  raw_ptr<content::WebContents> checking_page_ = nullptr;
  bool closing_ = false;
  bool unloading_ = false;
  bool switching_space_ = false;
  bool space_switch_canceled_ = false;
  base::WeakPtrFactory<Desktop> weak_{this};
};

std::unique_ptr<Desktop> CreateWindow(Profile* profile,
                                      base::OnceClosure closed);
std::unique_ptr<ChromeBrowserMainExtraParts> CreateDesktopParts();
void AddDesktopNavigationThrottle(
    content::NavigationThrottleRegistry& registry);

}  // namespace aven

#endif  // AVEN_DESKTOP_DESKTOP_H_
