"""Run the native selection and Space consent code with disposable host peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test

ROOT = Path(__file__).resolve().parents[2]
DESKTOP = ROOT / "platforms/desktop/chromium"
WINDOWS = ROOT / "platforms/windows/chromium"


def method(source, signature):
    start = source.index(signature)
    return source[start : source.index("\n}", start) + 2]


def native_selection():
    source = (DESKTOP / "desktop.cc").read_text()
    native = (WINDOWS / "spaces_manager_native.h").read_text()
    bridge = (WINDOWS / "spaces_manager_bridge.h").read_text()
    # Complete the profile load synchronously. Use the actual consent, save
    # and renderer retirement paths with a lightweight placeholder instead
    # of Chromium navigation history, favicon setup and profile enrollment.
    start = method(source, "bool Desktop::StartSpaceChangeRenderers(")
    start = start[: start.index("  LoadWorkspaceProfiles(")] + "  AdvanceSpaceProfileChange({}, true); return true;\n}"
    advance = method(source, "void Desktop::AdvanceSpaceProfileChange(")
    advance = (
        advance[: advance.index("    else {\n#if BUILDFLAG(IS_WIN)")]
        + "    else std::abort();\n    return;\n  }\n"
        + advance[advance.index("  auto* profile = LoadedProfile(request->target);") :]
    )
    advance = (
        advance[: advance.index("    auto state = std::make_unique<TabState>(")]
        + "    replacement->owner = owner; replacement->id = current.next;\n"
        + advance[
            advance.index("    if (owner->active_ == page)", advance.index("    replacement->SetDelegate(owner);")) :
        ]
    )
    unload = method(source, "void Desktop::BeforeUnloadFired(")
    unload = unload[
        unload.index("  if (IsPendingSpaceProfileUnload(page))") : unload.index("  if (profile_replacement_")
    ]
    manager = method(native, "bool RunNativeSpaces(")
    manager = manager[
        manager.index("  if (request.action == SpacesManagerAction::kCloseSplit)") : manager.index(
            "  if (request.action == SpacesManagerAction::kCopyLink"
        )
    ]
    definitions = [
        method(source, "struct Desktop::SpaceProfileChange {") + ";",
        method(bridge, "enum class SpacesManagerAction") + ";",
        method(bridge, "enum class SpacesManagerPlacement") + ";",
        method(bridge, "enum class SpacesManagerProtectionMethod") + ";",
        method(bridge, "struct SpacesManagerRequest") + ";",
        method(native, "bool RunNativeSelection("),
        method(native, "void CancelSpacePinPrompt("),
        method(native, "void ShowSpacePinPrompt("),
        method(native, "bool ConfirmResetSpacePins("),
        method(source, "bool Desktop::CurrentSpacePinReset("),
        method(source, "void Desktop::AnswerSpacePinReset("),
        method(source, "bool Desktop::CommitSpaceChange("),
        start,
        method(source, "const Desktop::SpaceProfileChange* Desktop::PendingSpacePageConsent("),
        method(source, "bool Desktop::SelectPage("),
        method(source, "void Desktop::ActivateContents("),
        method(source, "bool Desktop::ProjectMissingSplitPane("),
        method(source, "std::vector<SplitGroup> Desktop::GetSplitGroups("),
        method(source, "bool Desktop::SpaceChangePagesCurrent("),
        method(source, "bool Desktop::RecheckSpaceProfileChange("),
        method(source, "void Desktop::CancelSpaceProfileChange("),
        method(source, "bool Desktop::IsPendingSpaceProfileUnload("),
        "void Reply(TabState* page, bool proceed) {" + unload + "std::abort(); }",
        """bool Manager(const SpacesManagerRequest& request, const SpacesManagerSnapshot::Column* column,
                        const SpacesManagerSnapshot& snapshot, const std::string& row) {"""
        + manager
        + "std::abort(); }",
        advance,
    ]
    return "\n".join(definitions).replace("Desktop::", "")


class NativeSelectionTests(unittest.TestCase):
    def test_protection_cannot_prepare_against_core_that_omits_managed_rows(self):
        source = (DESKTOP / "desktop.cc").read_text()
        prepare = method(
            source, "std::pair<std::optional<Desktop::SpaceChange>, std::u16string>\nDesktop::PrepareSpaceChange("
        )
        bridge = (DESKTOP.parent / "prototype/aven_core_bridge.h").read_text()
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>
SPACE_OPERATIONS;
struct Desktop {
  struct SpaceChange {
    std::string space, moving, target, folder, before;
    int32_t operation, method, placement;
  };
  struct LegacyCore {
    std::pair<std::optional<SpaceChange>, std::u16string> ChangeSpace(
        int*, int phase, SpaceChange plan, const std::u16string&, bool) {
      // Legacy Core accepts only phases 0 through 2. Its old prepare would
      // return an apparently valid plan with no retiring Live Folder items.
      if (phase > 2) return {std::nullopt, u"unsupported"};
      return {plan, {}};
    }
  } core;
  LegacyCore* swift_workspace_ = &core;
  std::unique_ptr<int> regular_window_;
  bool CanTraversePageFocus() const { return true; }
  PREPARE
};
int main() {
  Desktop owner;
  auto prepare = [&](int op) {
    return owner.PrepareSpaceChange(op, "space", {}, 2, {}, {}, {}, {}, 0);
  };
  assert(prepare(AVEN_SPACE_CHANGE_CREATE_PRIVATE).first);
  auto protect = prepare(AVEN_SPACE_CHANGE_PROTECT);
  assert(!protect.first && protect.second == u"unsupported");
}
"""
        fixture = fixture.replace("SPACE_OPERATIONS", method(bridge, "enum AvenCoreSpaceChangeOperation"))
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("PREPARE", prepare.replace("Desktop::", ""))
        )

    def test_late_refusal_exact_ownership_and_retry(self):
        peers = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdlib>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#define BUILDFLAG(x) 1
#define FROM_HERE 0
enum {
  AVEN_WORKSPACE_SELECT_TAB = 3,
  AVEN_WORKSPACE_PINNED = 4
};
SPACE_OPERATIONS;
namespace base {
template<class T> struct WeakPtr {
  T* p;
  WeakPtr(T* value = nullptr) : p(value) {}
  T* get() const { return p; }
  T* operator->() const { return p; }
  T& operator*() const { return *p; }
  operator bool() const { return p; }
};
template<class T> struct OnceCallback;
struct Check {
  std::function<bool()> callback;
  operator bool() const { return !!callback; }
  bool Run() const { return callback(); }
};
template<class F, class... Bound> auto BindRepeating(F f, Bound... bound) {
  return Check{std::bind_front(f, bound...)};
}
template<class... Args> struct OnceCallback<void(Args...)> {
  std::function<void(Args...)> callback;
  operator bool() const { return !!callback; }
  void Run(Args... args) { std::exchange(callback, {})(args...); }
};
template<class F, class... Bound> auto BindOnce(F f, Bound... bound) {
  auto callback = std::bind_front(f, bound...);
  if constexpr (std::is_invocable_v<decltype(callback)>)
    return OnceCallback<void()>{callback};
  else if constexpr (std::is_invocable_v<decltype(callback), std::string>)
    return OnceCallback<void(std::string)>{callback};
  else
    return OnceCallback<void(bool, std::u16string)>{callback};
}
struct SingleThreadTaskRunner {
  static SingleThreadTaskRunner* GetCurrentDefault() {
    static SingleThreadTaskRunner loop;
    return &loop;
  }
  OnceCallback<void()> posted;
  bool PostTask(int, OnceCallback<void()> task) { assert(!posted); posted = task; return true; }
};
using OnceClosure = OnceCallback<void()>;
std::u16string UTF8ToUTF16(std::string s) { return {s.begin(), s.end()}; }
std::wstring UTF16ToWide(std::u16string s) { return {s.begin(), s.end()}; }
struct Uuid {
  bool valid;
  static Uuid ParseCaseInsensitive(const std::string& id) { return {id.size() == 1}; }
  bool is_valid() const { return valid; }
};
}
using GURL = std::u16string;
struct Desktop;
using WindowsWindow = Desktop;
struct Profile {
  bool IsRegularProfile() const { return true; }
  bool IsOffTheRecord() const { return false; }
} original_profile, target_profile;
namespace content {
struct WebContents;
struct WeakDocumentPtr {
  WebContents* page;
  int generation;
  WebContents* AsRenderFrameHostIfValid() const;
};
struct WebContents {
  using ScopedIgnoreInputEvents = int;
  struct CreateParams { Profile* profile; bool initially_hidden = false; };
  static inline int creations = 0;
  static std::unique_ptr<WebContents> Create(CreateParams params) {
    assert(params.profile == &target_profile && params.initially_hidden);
    ++creations;
    return std::make_unique<WebContents>(nullptr, "");
  }
  Desktop* owner;
  std::string id, space_id = "source", profile = "original";
  GURL saved_url = u"https://example.test";
  bool unpresented_placeholder = false, attempted_pending_load = false;
  bool save_error = false, pending_web_navigation = false, close_committed = false;
  bool pending = false, crashed = false;
  int generation = 1, prompts = 0, closes = 0;
  WebContents(Desktop* target, std::string name) : owner(target), id(name) {}
  static auto Get(WebContents* page) { return page; }
  auto GetDelegate() { return owner; }
  auto GetPrimaryMainFrame() { return this; }
  auto GetWeakPtr() { return base::WeakPtr<WebContents>(this); }
  auto GetWeakDocumentPtr() { return WeakDocumentPtr{this, generation}; }
  auto GetLastCommittedURL() { return saved_url; }
  auto GetBrowserContext() { return profile == "original" ? &original_profile : &target_profile; }
  auto& GetController() { return *this; }
  bool IsRenderFrameLive() { return !unpresented_placeholder; }
  bool IsClearPlaceholder() const { return unpresented_placeholder && !pending; }
  bool IsLoading() { return false; }
  bool IsBeingDestroyed() { return false; }
  bool IsCrashed() { return crashed; }
  bool GetLastCommittedEntry() { return true; }
  bool GetPendingEntry() { return pending; }
  bool NeedsReload() { return false; }
  bool NeedToFireBeforeUnload() { return true; }
  int IgnoreInputEvents(std::nullopt_t) { return 1; }
  void DispatchBeforeUnload(bool) { ++prompts; }
};
WebContents* WeakDocumentPtr::AsRenderFrameHostIfValid() const {
  return generation == page->generation ? page : nullptr;
}
}
using TabState = content::WebContents;
enum class SplitLayout {
  kSideBySide, kStacked, kColumns, kLeadingColumn, kTrailingColumn, kTopRow, kBottomRow, kGrid
};
struct SplitGroup {
  SplitLayout layout;
  TabState *anchor, *selected;
  std::vector<TabState*> pages;
  std::string id;
  int sizing;
  std::vector<std::string> pane_ids = {};
  std::string anchor_id = {};
};
struct DevToolsWindow {
  static void OnPageCloseCanceled(TabState*) {}
  static bool NeedsToInterceptBeforeUnload(TabState*) { return false; }
  static bool InterceptPageBeforeUnload(TabState*) { return false; }
};
struct Desktop {
  struct SpaceChange {
    struct Retirement {
      std::string previous, next, profile;
      GURL url;
    };
    std::string selection_space, space, profile, moving;
    base::Check selection_current;
    std::vector<Retirement> selection, retiring;
    int operation = 0;
    uint64_t token = 1;
  };
  struct SpacesManagerSnapshot {
    struct Split { std::string anchor; std::vector<std::string> panes; };
    std::vector<Split> splits;
    struct Row {
      std::string id, profile = "original";
      GURL url = u"https://example.test";
      uint32_t flags = 0;
    };
    struct Column {
      std::string id = "source";
      uint32_t flags = 1;
      std::vector<Row> rows;
      std::u16string name = u"Projects";
    };
    std::vector<Column> columns = {Column{}};
    uint64_t revision = 0, rows_revision = 0;
  };
  enum class PinnedToastSymbol { kCheckmark, kPage };
  enum class PromptKind { kDestructive };
  int host_ = 1, focus_returns = 0, published = 0;
  bool front = true;
  bool OwnsPinnedLibraryForeground() const { return front; }
  bool IsDetachedWindow() const { return false; }
  std::string PrivateSpaceStatus(const std::string&) const { return {}; }
  int PresentationContext() const { return 1; }
  int RegularApplicationQuitSource() const { return 1; }
  SpacesManagerSnapshot projection;
  auto ReadSpacesManager() const -> std::optional<SpacesManagerSnapshot> { return projection; }
  base::OnceClosure CaptureSpacePinResetFocus() {
    return base::BindOnce([this] { ++focus_returns; });
  }
  void PublishNativeSpaces() { ++published; }
  using PromptReply = void(*)(void*, bool, const wchar_t*, size_t, bool);
  std::function<bool(int, PromptKind, const wchar_t*, const wchar_t*, size_t,
                     const wchar_t*, const wchar_t*, size_t, const wchar_t*, const wchar_t*,
                     bool, void*, PromptReply)> show_prompt_;
  std::function<void(void*, bool)> end_prompt_;
  std::function<void(int, int, const wchar_t*, PinnedToastSymbol)> show_pinned_toast_;
  NATIVE_SELECTION
  struct State {
    bool selection_pending = false, busy = false, succeeded = false;
    bool open = true;
    uint64_t generation = 0;
    uint64_t opening = 1, pin_reset = 0;
    uintptr_t pin_prompt = 0;
    uint64_t request = 0;
    std::wstring error;
  } native_spaces_;
  struct Window { std::set<std::string> tab_ids; };
  std::shared_ptr<Window> regular_window_ = std::make_shared<Window>();
  struct Factory {
    Desktop* owner;
    base::WeakPtr<Desktop> GetWeakPtr() { return owner; }
  } weak_{this}, weak_factory_{this};
  struct Core {
    bool writable = true;
    int commits = 0;
    bool Select(int, std::string, Window*) { std::abort(); }
    struct Group {
      std::string id = "g", anchor = "s", selected = "";
      int layout = 2, sizing = 0;
      std::vector<std::string> panes = {"s", "d", "i"};
    };
    std::vector<Group> SplitGroups(bool& complete, Window*) {
      complete = true;
      return {Group{}};
    }
    struct SpaceData {
      std::string space_id;
      struct Row { std::string id; };
      std::vector<Row> tabs;
    };
    SpaceData Space(std::string, Window*) { std::abort(); }
    std::u16string ChangeSpaceProfile(int phase, Window*, std::string, std::string, std::string,
                                      std::u16string, std::u16string, uint64_t, std::string&,
                                      std::vector<SpaceProfileChange::Replacement>&, bool) {
      if (phase == 2) return {};
      assert(phase == 1);
      if (!writable) return u"storage unavailable";
      ++commits;
      return {};
    }
    std::pair<bool, std::u16string> ChangeSpace(Window*, int phase, SpaceChange, std::string, bool) {
      assert(phase == 1);
      if (!writable) return {false, u"storage unavailable"};
      ++commits;
      return {true, {}};
    }
  };
  std::shared_ptr<Core> swift_workspace_ = std::make_shared<Core>();
  std::shared_ptr<SpaceProfileChange> space_profile_change_;
  std::vector<base::WeakPtr<Desktop>> owners;
  std::vector<std::unique_ptr<TabState>> tabs_, retiring_space_pages_;
  std::set<TabState*> tab_closes_;
  TabState* active_ = nullptr;
  std::string active_space_id_ = "source";
  bool regular_restore_busy_ = false;
  bool SupportsSplitView() const { return true; }
  using LocalFolios = std::set<std::string>;
  LocalFolios folios;
  LocalFolios LocalFolioTabs() const { return folios; }
  bool SupportsMultipleRegularWindows() const { return true; }
  bool InActiveSpace(TabState* page) const { return page->space_id == active_space_id_; }
  bool IsRegularChild() const { return owners.front().get() != this; }
  struct Find {
    TabState* page;
    TabState* web_contents() const { return page; }
  };
  std::optional<Find> find_;
  void DismissFind(bool focus_page) {
    assert(!focus_page && swift_workspace_->commits == 1);
    // Hiding a popup can synchronously reenter the original window.
    for (const auto& owner : owners) assert(!owner->HasPendingSpaceProfileChange());
    assert(find_ && find_->page->owner == this);
    assert(find_->page->close_committed || !InActiveSpace(find_->page));
    find_.reset();
  }
  bool OwnsTab(const std::string& id) const {
    return std::ranges::any_of(tabs_, [&](const auto& page){ return page->id == id; });
  }
  bool IsWorkspacePageAccessible(TabState* page) const {
    return unlocked && page->owner == this && page->profile == "original";
  }
  std::vector<base::WeakPtr<TabState>> tabs() const {
    std::vector<base::WeakPtr<TabState>> result;
    for (const auto& page : tabs_) result.push_back(page->GetWeakPtr());
    return result;
  }
  bool SavedPinPageAbsent(const std::string& id) const {
    return SavedTabPageAbsent(id, false, nullptr, nullptr);
  }
  bool parts_ = true, closing_ = false, switching_space_ = false, profile_replacement_ = false;
  bool unlocked = true, incomplete = false;
  bool SupportsSidebarSelection() const { return !incomplete; }
  bool NativeSpacesOwner() const { return unlocked; }
  bool NativeSpacesCurrent() const { return NativeSpacesOwner() && native_spaces_.open; }
  int notifications = 0;
  void NotifyOtherWindowOfWorkspaceChange() { ++notifications; }
  int cancels = 0, restores = 0;
  std::u16string supplied;
  std::vector<base::WeakPtr<Desktop>> RegularWindowOwners() const { return owners; }
  Profile* LoadedProfile(std::string id) const {
    return id == "original" ? &original_profile : &target_profile;
  }
  bool ActivatePlayback(TabState*) { std::abort(); }
  void FocusActive() { std::abort(); }
  bool CanFocusAfterSpaceSwitch() const { return false; }
  void FocusRegularTabWhenActive(TabState*) { std::abort(); }
  TabState* active() { return active_; }
  void QueueFolderProjectionUpdate() { assert(swift_workspace_->commits == 1); }
  std::string* ProfileID(TabState* page) const { return &page->profile; }
  bool IsWorkspaceSpaceAccessible(const std::string& id) const { return unlocked && !id.empty(); }
  bool IsWorkspaceProfileAccessible(const std::string&) const { return unlocked; }
  bool IsQuickViewPresented() const { return false; }
  bool IsCommandBarOpen() const { return false; }
  bool HasPendingSpaceProfileChange() const { return !!space_profile_change_; }
  bool CanTraversePageFocus() const { return !space_profile_change_; }
  bool SavedTabPageAbsent(const std::string& id, bool, TabState* expected,
                          const SpaceProfileChange* request) const {
    bool seen = false;
    for (auto other : owners) {
      if (other->space_profile_change_.get() != request) return false;
      for (const auto& tab : other->tabs_) {
        if (tab->id != id) continue;
        if (tab.get() != expected || seen) return false;
        seen = true;
      }
    }
    return seen == !!expected;
  }
  bool SelectionPinCloseRemoves(const std::string& id) { return id == "p"; }
  void RestoreTabs(bool) { ++restores; }
  int restored_pin_actions = 0;
  void Update() {
    if (!space_profile_change_ && !native_spaces_.pin_reset && !native_spaces_.selection_pending)
      ++restored_pin_actions;
    PublishNativeSpaces();
  }
  void ShowRegularTabCloseError(std::u16string) { std::abort(); }
  void CancelSpaceChange(const SpaceChange&) { ++cancels; }
  void CloseApprovedPage(base::WeakPtr<TabState> tab) {
    assert(swift_workspace_->commits == 1 && tab->close_committed);
    for (auto owner : owners)
      for (const auto& page : owner->retiring_space_pages_)
        assert(page->close_committed);
    ++tab->closes;
  }
  std::pair<std::optional<SpaceChange>, std::u16string> PrepareSpaceChange(
      int operation, std::string source, std::u16string members, int, std::string = {},
      std::string destination = {}, std::string = {}, std::string = {}, int = 0) {
    if (operation == AVEN_SPACE_CHANGE_RESET_PINS) {
      assert(members.empty());
      members = u"pesd";
    }
    supplied = members;
    SpaceChange plan;
    plan.operation = operation;
    plan.space = destination.empty() ? source : destination;
    // Model the shared Core returning visual order, not input or renderer order.
    for (char id : std::string("peisd")) {
      if (members.find(id) == members.npos || (incomplete && id == 'd')) continue;
      if (operation == AVEN_SPACE_CHANGE_MOVE_SELECTION && id != 'd') continue;
      plan.retiring.push_back({std::string(1,id), {}, "original", u"https://example.test"});
    }
    return {plan, {}};
  }
  TabState* Add(std::string id) {
    tabs_.push_back(std::make_unique<TabState>(this, id));
    return tabs_.back().get();
  }
  void Decide(bool approved) {
    auto request = space_profile_change_;
    assert(request && request->waiting);
    Reply(request->pages[request->checked].page.get(), approved);
    assert(!request->waiting && !swift_workspace_->commits);
    base::SingleThreadTaskRunner::GetCurrentDefault()->posted.Run();
  }
};
"""
        main = r"""
int main() {
  // The sidebar may project a native pane, but renderer-only commands must
  // still reject the same group without a live page for every pane.
  {
    Desktop owner;
    owner.owners = {&owner};
    auto* first = owner.Add("s");
    auto* second = owner.Add("d");
    owner.folios.insert("i");
    bool complete = false;
    const auto mixed = owner.GetSplitGroups(&complete, false, nullptr, true);
    assert(complete && mixed.size() == 1);
    assert((mixed.front().pages == std::vector<TabState*>{first, second, nullptr}));
    assert(owner.GetSplitGroups(&complete, false, nullptr, false).empty() && !complete);
  }
  // A manager column has a live managed page in another window and an
  // unloaded row. No managed address may acquire a replacement.
  for (int change = 0; change <= 8; ++change) {
    Desktop first, second;
    second.swift_workspace_ = first.swift_workspace_;
    first.owners = second.owners = {&first, &second};
    auto* bound = first.active_ = first.Add("bound");
    first.find_ = Desktop::Find{bound};
    auto* managed = second.Add("managed");
    auto* other = change <= 1 || change == 8 ? second.Add("other") : nullptr;
    second.active_ = other ? other : managed;
    second.regular_window_->tab_ids.insert("managed");
    second.find_ = Desktop::Find{second.active_};
    TabState::creations = 0;
    auto request = std::make_shared<Desktop::SpaceProfileChange>();
    request->initiator = &first;
    request->source = "original";
    request->target = "destination";
    request->space = "source";
    request->manager = true;
    bool finished = false, saved = false;
    request->done = {[&](std::u16string error) { finished = true; saved = error.empty(); }};
    auto* ordinary = change == 7 ? nullptr : first.Add("ordinary");
    if (ordinary)
      request->replacements.push_back({"ordinary", "new", ordinary->saved_url, {}});
    request->replacements.push_back({"managed", "", managed->saved_url, {}});
    request->replacements.push_back({"unloaded", "", managed->saved_url, {}});
    if (change == 8) {
      request->change.emplace().operation = AVEN_SPACE_CHANGE_PROTECT;
      for (auto& row : request->replacements) row.profile = "original";
    }
    assert(first.StartSpaceChangeRenderers(request));
    if (ordinary) {
      assert(ordinary->prompts == 1 && !managed->prompts);
      // Windows activates the dialog's page before it displays the prompt.
      first.ActivateContents(ordinary);
      assert(!first.SelectPage(ordinary) && first.active_ == bound && first.find_ && first.find_->page == bound);
      first.Decide(true);
      assert(!ordinary->closes && !ordinary->close_committed);
    }
    assert(managed->prompts == 1 && !managed->closes && !finished && second.find_);
    second.ActivateContents(managed);
    if (other) assert(!second.SelectPage(managed) && second.active_ == other && second.find_ && second.find_->page == other);
    std::set<std::string> elsewhere;
    assert(first.ProjectMissingSplitPane("managed", elsewhere));
    assert(first.ProjectMissingSplitPane("unloaded", elsewhere));
    assert(elsewhere == std::set<std::string>{"managed"});
    if (change == 2) first.swift_workspace_->writable = false;
    if (change == 3) ++managed->generation;
    if (change == 4) first.unlocked = false;
    if (change == 5) first.Add("unloaded");
    if (change == 6) second.closing_ = true;
    second.Decide(change != 1 && change != 8);
    assert(finished && saved == (change == 0 || change == 7));
    assert(!first.space_profile_change_ && !second.space_profile_change_);
    assert(!bound->closes && !bound->prompts && first.active_ == bound && first.find_ && first.find_->page == bound);
    if (other) assert(second.active_ == other && second.find_ && second.find_->page == other);
    assert(TabState::creations == (change == 0 || change == 2));
    assert(first.swift_workspace_->commits == saved);
    if (!saved) {
      assert(!ordinary->closes && !managed->closes && second.find_ && second.active_ == (other ? other : managed));
      assert(!managed->close_committed && !ordinary->close_committed);
      assert(second.regular_window_->tab_ids.contains("managed") && !second.restores);
      continue;
    }
    assert(managed->closes == 1 && !second.OwnsTab("managed"));
    if (!other) assert(!second.find_ && !second.active_ && second.tabs_.empty());
    assert(second.regular_window_->tab_ids.empty() && first.restores == 1 && second.restores == 1);
    if (ordinary) assert(ordinary->closes == 1 && first.OwnsTab("new"));
  }
  using Action = Desktop::SpacesManagerAction;
  for (int change = 0; change <= 13; ++change) {
    Desktop first, second;
    second.swift_workspace_ = first.swift_workspace_;
    first.owners = second.owners = {&first, &second};
    auto& owner = change % 2 ? second : first;
    auto& state = owner.native_spaces_;
    auto& column = owner.projection.columns.front();
    auto* last = first.Add("d");
    auto* first_pin = second.Add("s");
    auto* essential = second.Add("e");
    essential->unpresented_placeholder = true;
    auto* survivor = first.active_ = first.Add("x");
    const bool shortcut = change == 12 || change == 13;
    const int serial = shortcut ? 0 : 42;
    if (shortcut) {
      state.open = false;
      state.opening = 0;
    }
    int prompts = 0, toasts = 0;
    std::function<void(bool)> respond;
    owner.show_prompt_ = [&](int, auto, auto, const wchar_t* message, size_t count, auto, auto,
                             size_t, auto, auto, bool, void* token, auto reply) {
      assert(std::wstring_view(message, count).find(L"Projects") != std::wstring_view::npos);
      ++prompts;
      if (change == 10) return false;
      respond = [token, reply](bool yes) { reply(token, yes, L"", 0, false); };
      return true;
    };
    owner.end_prompt_ = [&](void*, bool yes) { assert(!yes); respond(false); };
    owner.show_pinned_toast_ = [&](int, int, const wchar_t* text, auto) {
      assert(std::wstring_view(text).find(L"Projects") != std::wstring_view::npos);
      ++toasts;
    };
    assert(!owner.ConfirmResetSpacePins("source", serial));
    column.flags = (1 << 9) | 16;
    assert(!owner.ConfirmResetSpacePins("source", serial));
    column.flags &= ~16;
    assert(!owner.ConfirmResetSpacePins("missing", serial));
    assert(!owner.ConfirmResetSpacePins("source"));
    if (shortcut) column.flags |= 1;
    assert(owner.ConfirmResetSpacePins("source", serial));
    assert(!owner.ConfirmResetSpacePins("source", serial));
    assert(state.selection_pending && state.pin_reset && !first_pin->prompts && !last->prompts);
    if (change == 1) ++owner.projection.rows_revision;
    base::SingleThreadTaskRunner::GetCurrentDefault()->posted.Run();
    assert(prompts == (change != 1) && !first_pin->prompts && !last->prompts);
    if (change == 2) ++first_pin->generation;
    if (change == 3) ++owner.projection.revision;
    if (change == 4) ++state.opening;
    if (change == 5) owner.front = false;
    if (change == 11) owner.CancelSpacePinPrompt();
    else if (respond) respond(change != 6 && change != 13);
    if (change == 0 || change == 7 || change == 8 || change == 9 || change == 12) {
      assert(first_pin->prompts == 1 && !last->prompts && !essential->prompts);
      owner.AnswerSpacePinReset(state.pin_reset, true);
      assert(first_pin->prompts == 1);
      second.Decide(true);
      assert(last->prompts == 1 && !last->closes && !first_pin->closes && !essential->closes);
      if (change == 8) ++owner.projection.rows_revision;
      if (change == 9) first_pin->owner = &first;
      first.Decide(change != 7);
    } else assert(!first_pin->prompts && !last->prompts);
    const bool saved = change == 0 || change == 12;
    assert(!state.selection_pending && !state.pin_reset && !state.pin_prompt && state.succeeded == saved);
    assert(state.request == static_cast<uint64_t>(serial) && owner.published == 2);
    assert(owner.notifications == !saved);
    if (!saved) assert(owner.restored_pin_actions == 1);
    assert(toasts == 1 && owner.focus_returns == shortcut);
    assert(first_pin->closes == saved && last->closes == saved && essential->closes == saved);
    assert(first.swift_workspace_->commits == saved && !survivor->closes && !survivor->prompts);
    assert(first.active_ == survivor && !first.space_profile_change_ && !second.space_profile_change_);
  }
  for (bool secondary : {false, true}) {
    for (int change = 0; change < 14; ++change) {
      Desktop first, second;
      second.swift_workspace_ = first.swift_workspace_;
      first.owners = second.owners = {&first, &second};
      auto& owner = secondary ? second : first;
      Desktop::SpacesManagerSnapshot::Column source;
      for (char id : std::string("peisd")) {
        auto& row = source.rows.emplace_back();
        row.id = std::string(1,id);
        if (id == 'p' || id == 'e') row.flags = AVEN_WORKSPACE_PINNED;
      }
      auto* last = first.Add("d");
      auto* first_draft = second.Add("s");
      auto* essential = second.Add("e");
      essential->unpresented_placeholder = true;
      auto* survivor = first.active_ = first.Add("x");
      first.find_ = Desktop::Find{survivor};
      const std::vector<std::string> ids{"d", "p", "s", "i", "e"};
      Desktop::SpacesManagerRequest input{};
      input.request = 63;
      input.action = change >= 9 ? Action::kCloseSplit : Action::kCloseSelection;
      assert(!owner.RunNativeSelection(input, source, {"e", "e"}));
      assert(!owner.RunNativeSelection(input, source, {"-p", "s"}));
      owner.incomplete = true;
      assert(!owner.RunNativeSelection(input, source, ids));
      owner.incomplete = false;
      if (change == 8 || change >= 12) {
        second.active_ = first_draft;
        second.find_ = Desktop::Find{first_draft};
        input.action = Action::kCheckSelection;
        input.placement = Desktop::SpacesManagerPlacement::kTabs;
        input.destination_space = change == 12 ? "source" : "destination";
        assert(owner.RunNativeSelection(input, source, ids));
        assert(!owner.space_profile_change_ && !first_draft->prompts && !last->prompts);
        input.action = Action::kMoveSelection;
        if (change == 12) {
          assert(owner.RunNativeSelection(input, source, {"s", "e"}));
          assert(first.swift_workspace_->commits == 1 && first_draft->space_id == "source");
          assert(first.find_ && second.find_ && !first_draft->prompts);
          continue;
        }
        assert(owner.RunNativeSelection(input, source, ids));
        assert(!first_draft->prompts && last->prompts == 1 && second.find_);
        first.Decide(change != 13);
        if (change == 13) {
          assert(!first.swift_workspace_->commits && first_draft->space_id == "source");
          assert(first.find_ && second.find_);
          continue;
        }
        assert(first.find_ && !second.find_);
        assert(first_draft->space_id == "destination" && !first_draft->closes);
        assert(essential->space_id == "destination" && !essential->closes);
        assert(!essential->close_committed && !first_draft->close_committed);
        assert(last->closes == 1 && first.swift_workspace_->commits == 1);
        continue;
      }
      if (change >= 9) {
        source.flags = 0;
        Desktop::SpacesManagerSnapshot manager;
        manager.splits.push_back({"s", {"s", "d", "i", "e"}});
        assert(!owner.Manager(input, &source, manager, "x"));
        owner.incomplete = true;
        assert(!owner.Manager(input, &source, manager, "s"));
        owner.incomplete = false;
        assert(owner.Manager(input, &source, manager, "s"));
        assert(owner.supplied == u"s,d,i,e");
      } else {
        if (change == 1) {
          second.active_ = first_draft;
          second.find_ = Desktop::Find{first_draft};
        }
        assert(owner.RunNativeSelection(input, source, ids));
        assert(owner.supplied == u"d,-p,s,i,e");
      }
      assert(first_draft->prompts == 1);
      assert(!last->prompts && !essential->prompts && !owner.swift_workspace_->commits);
      assert(!first.SelectPage(last) && !second.SelectPage(change == 1 ? essential : first_draft));
      assert(first.active_ == survivor && second.active_ == (change == 1 ? first_draft : nullptr));
      // A refresh during the prompt must still project a remote pane and a
      // saved-only pane. Neither can be mistaken for a local live page.
      bool complete = false;
      std::set<std::string> elsewhere;
      const auto projected = owner.GetSplitGroups(&complete, true, &elsewhere, true);
      assert(complete && projected.size() == 1 && projected.front().pages.size() == 3);
      assert(elsewhere == std::set<std::string>{secondary ? "d" : "s"});
      assert(!projected.front().pages[secondary ? 1 : 0] && !projected.front().pages[2]);
      assert(projected.front().pages[secondary ? 0 : 1] == (secondary ? first_draft : last));
      assert(owner.GetSplitGroups(&complete, true, nullptr, false).empty() && !complete);
      auto& remote = secondary ? first : second;
      remote.unlocked = false;
      assert(owner.GetSplitGroups(&complete, true, &elsewhere, true).empty() && !complete);
      remote.unlocked = true;
      assert(!owner.RunNativeSelection(input, source, ids));
      second.Decide(true);
      assert(last->prompts == 1 && !first_draft->closes && !last->closes);
      // Find remains usable on the unrelated survivor through every decision.
      assert(first.find_);
      switch (change) {
        case 1: break;  // Veto at the final prompt.
        case 2: ++first_draft->generation; break;
        case 3: first_draft->pending = true; break;
        case 4: second.Add("i"); break;
        case 5: owner.unlocked = false; break;
        case 6: first.swift_workspace_->writable = false; break;
        case 7: first_draft->crashed = true; break;
        case 10: owner.native_spaces_.open = false; break;
        case 11: ++owner.native_spaces_.opening; break;
      }
      first.Decide(change != 1);
      assert(!first.space_profile_change_ && !second.space_profile_change_);
      assert(!owner.native_spaces_.selection_pending && owner.native_spaces_.request == 63);
      assert(first.active_ == survivor && !survivor->closes && first.find_);
      if ((change > 0 && change < 8) || change >= 10) {
        assert(!first.swift_workspace_->commits && !owner.native_spaces_.succeeded);
        assert(owner.notifications == 1);
        assert(!first_draft->close_committed && !last->close_committed && !essential->close_committed);
        assert(!first_draft->closes && !last->closes && !essential->closes);
        assert(!first.restores && !second.restores);
        if (change != 1) continue;
        assert(second.find_ && second.find_->page == first_draft);
        assert(owner.RunNativeSelection(input, source, ids));
        second.Decide(true);
        first.Decide(true);
        assert(!second.find_ && first.find_);
      }
      assert(owner.native_spaces_.succeeded && first.swift_workspace_->commits == 1);
      assert(first_draft->closes == 1 && last->closes == 1 && essential->closes == 1);
      assert(first.restores == 1 && second.restores == 1);
    }
  }
}
"""
        bridge = (DESKTOP.parent / "prototype/aven_core_bridge.h").read_text()
        peers = peers.replace("SPACE_OPERATIONS", method(bridge, "enum AvenCoreSpaceChangeOperation"))
        links_settings_test.LinksSettingsTests.compile_run(
            self, peers.replace("NATIVE_SELECTION", native_selection()) + main
        )

    def test_native_ctrl_w_respects_explicit_current_tab_and_modal_surfaces(self):
        desktop = (DESKTOP / "desktop.cc").read_text()
        native = (WINDOWS / "spaces_manager_native.h").read_text()
        close = method(desktop, "int32_t Desktop::CloseSelectedTab(").replace("Desktop::", "")
        sidebar = method(native, "bool CloseSidebarSelection()").replace(" override", "")
        peers = r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <set>
#include <string>
#define BUILDFLAG(x) 1
enum { AVEN_SELECTED_CLOSE_UNAVAILABLE, AVEN_SELECTED_CLOSE_WINDOW,
       AVEN_SELECTED_CLOSE_TAB, COMMAND, LIBRARY };
struct TabState {
  std::string id = "original";
  bool close_committed = false;
  static TabState* Get(TabState* tab) { return tab; }
};
struct Core {
  int SelectedCloseAction(int*, std::string id, bool bar, bool library) {
    if (bar) return COMMAND;
    if (library) return LIBRARY;
    return id.empty() ? AVEN_SELECTED_CLOSE_WINDOW : AVEN_SELECTED_CLOSE_TAB;
  }
};
struct Window {
  bool closing_ = false, switching_space_ = false, profile_replacement_ = false;
  bool retiring_profile_page_ = false, command_open_ = false, pinned_library_ = false;
  std::set<int> tab_closes_;
  TabState tab;
  TabState* active_ = &tab;
  std::shared_ptr<int> regular_window_;
  Core core;
  Core* swift_workspace_ = &core;
  bool SupportsSelectedClosePolicy() { return true; }
  bool InActiveSpace(TabState*) { return true; }
  int host_ = 42;
  int GetForegroundWindow() { return host_; }
  bool NativeSpacesOwner() { return true; }
  Window* PinnedLibraryContext() { return this; }
  struct { bool selection_bound = true, open = false; } native_spaces_;
  int single = 0, group = 0, windows = 0;
  bool selected = true;
  struct Bridge {
    bool close(int, Window* owner) {
      if (owner->selected) ++owner->group;
      return owner->selected;
    }
  } api;
  Bridge* sidebar_selection_api_ = &api;
  void RequestWindowClose() { ++windows; }
  void RequestTabClose(TabState* target, bool) { assert(target == active_); ++single; }
  CLOSE_SIDEBAR
  CLOSE_TAB
};
int main() {
  Window w;
  assert(w.CloseSelectedTab(false, false, false) == AVEN_SELECTED_CLOSE_TAB);
  assert(w.group == 1 && !w.single && !w.windows);
  assert(w.CloseSelectedTab(false, false, true) == AVEN_SELECTED_CLOSE_TAB);
  assert(w.single == 1 && w.group == 1);
  assert(w.CloseSelectedTab(true, false, false) == COMMAND);
  assert(w.CloseSelectedTab(false, true, false) == LIBRARY);
  assert(w.single == 1 && w.group == 1);
  w.selected = false;
  assert(w.CloseSelectedTab(false, false, false) == AVEN_SELECTED_CLOSE_TAB);
  assert(w.single == 2 && w.group == 1);
  w.active_ = nullptr;
  assert(w.CloseSelectedTab(false, false, false) == AVEN_SELECTED_CLOSE_WINDOW);
  w.selected = true;
  assert(w.CloseSelectedTab(false, false, false) == AVEN_SELECTED_CLOSE_TAB);
  assert(w.single == 2 && w.group == 2 && w.windows == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, peers.replace("CLOSE_SIDEBAR", sidebar).replace("  CLOSE_TAB\n", close)
        )
