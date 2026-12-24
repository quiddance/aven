"""Exercise the WinUI and native folder projection methods with controlled host peers."""

import importlib.util
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class FolderProjectionTests(unittest.TestCase):
    def test_counts_edit_trim_and_motion_only_for_changed_children(self):
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <span>
#include <string>
#include <vector>
using hstring = std::wstring;
enum class SidebarRowKind { kFolder, kFolderTab, kSplit, kSidebar, kRegular };
struct Row {
  SidebarRowKind kind;
  std::string id;
  bool collapsed = false;
  size_t visible_children = 0;
};
COUNT
STATUS
TRIM
CHANGE;
MOTION
int main() {
  using enum SidebarRowKind;
  std::vector<Row> full{{kFolder, "one"}, {kFolderTab, "a"}, {kFolderTab, "b"},
                        {kFolderTab, "c"}, {kFolderTab, "d"}, {kFolder, "two"},
                        {kSplit, "split"}, {kRegular, "r"}, {kSidebar, "hidden"}};
  std::vector<Row> partial{{kFolder, "one", true}, {kFolderTab, "b"}, {kFolderTab, "d"},
                           {kFolder, "two", true}, {kSplit, "split"}, {kRegular, "r"},
                           {kSidebar, "a"}, {kSidebar, "c"}};
  CountFolderChildren(full);
  CountFolderChildren(partial);
  CountFolderChildren(partial);
  assert(full[0].visible_children == 4 && !full[5].visible_children);
  assert(partial[0].visible_children == 2 && !partial[3].visible_children);
  assert(FolderStatus(true, 0) == L"Collapsed");
  assert(FolderStatus(true, 1) == L"Partially expanded, 1 open pin");
  assert(FolderStatus(true, 2) == L"Partially expanded, 2 open pins");
  assert(FolderStatus(false, 0) == L"Expanded, 0 pins");
  assert(FolderStatus(false, 1) == L"Expanded, 1 pin");
  assert(FolderStatus(false, 4) == L"Expanded, 4 pins");
  const auto delta = ChangedFolderRows(full, partial);
  assert(delta.size() == 2);
  assert(delta[0].header == 0 && delta[0].child == 1 && delta[0].offset == 0);
  assert(delta[1].header == 0 && delta[1].child == 3 && delta[1].offset == 2);
  assert(ChangedFolderRows(partial, full).empty());
  assert(ChangedFolderRows(full, {}).empty());
  assert(ChangedFolderRows(full, full).empty());
  assert(Trim(L"   Projects  \t") == L"Projects");
  assert(Trim(L" \r\n").empty());
}
"""
        source = source.replace("TRIM", PEER.method(preview, "static std::wstring Trim("))
        for marker, signature in {
            "COUNT": "static void CountFolderChildren(",
            "STATUS": "static std::wstring FolderStatus(",
            "CHANGE": "struct FolderChange {",
            "MOTION": "static std::vector<FolderChange> ChangedFolderRows(",
        }.items():
            source = source.replace(marker, PEER.method(sidebar, signature))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_live_pending_and_stale_manager_authority(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        manager = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <memory>
#include <string>
#include <vector>
struct SpacesManagerSnapshot {
  struct Row { int kind; std::string id, folder; };
  struct Column { std::string id; std::vector<Row> rows; };
  unsigned revision, rows_revision;
  std::vector<Column> columns;
};
COMPARE
struct Desktop {
  struct TabState {
    std::string id;
    bool close_committed, unpresented_placeholder, pending_web_navigation;
    const Desktop* owner;
    const Desktop* GetDelegate() const { return owner; }
    static const TabState* Get(const TabState* page) { return page; }
  };
  std::vector<std::shared_ptr<TabState>> tabs_;
  std::vector<std::shared_ptr<Desktop>> others;
  const auto& RegularWindowOwners() const { return others; }
  bool HasLiveTabInAnyWindow(std::string_view, bool = false) const;
};
LIVE
int main() {
  Desktop window;
  auto page = std::make_shared<Desktop::TabState>("x", false, true, false, &window);
  window.tabs_.push_back(page);
  assert(!window.HasLiveTabInAnyWindow("x", true));
  page->pending_web_navigation = true;
  assert(window.HasLiveTabInAnyWindow("x", true));
  assert(!window.HasLiveTabInAnyWindow("x"));
  page->unpresented_placeholder = false;
  assert(window.HasLiveTabInAnyWindow("x"));
  auto peer = std::make_shared<Desktop>();
  page->owner = peer.get();
  assert(!window.HasLiveTabInAnyWindow("x", true));
  peer->tabs_.push_back(page);
  window.others.push_back(peer);
  assert(window.HasLiveTabInAnyWindow("x", true));
  page->close_committed = true;
  assert(!window.HasLiveTabInAnyWindow("x", true));
  const SpacesManagerSnapshot original{5, 7, {{"space", {{6, "folder", ""}, {7, "x", "folder"},
                                                         {3, "y", "folder"}}}}};
  auto newer = original;
  assert(SameNativeSpacesRows(original, newer));
  newer.columns[0].rows[1].kind = 3;
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  std::swap(newer.columns[0].rows[1], newer.columns[0].rows[2]);
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  newer.columns[0].rows[2].folder = "moved";
  assert(!SameNativeSpacesRows(original, newer));
  newer = original;
  newer.rows_revision++;
  assert(!SameNativeSpacesRows(original, newer));
}
"""
        source = source.replace("COMPARE", PEER.method(manager, "static bool SameNativeSpacesRows("))
        source = source.replace("LIVE", PEER.method(desktop, "bool Desktop::HasLiveTabInAnyWindow("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_expanded_neighbor_keeps_pending_close_and_only_current_picker_owns_popup(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        picker = (WINDOWS / "WinUI/IconPicker.h").read_text()
        source = r"""
#include <cassert>
#include <memory>
#include <string>
#include <vector>

struct FlyoutPresenter {};
struct UIElement {
  int id = 0, content = 0, root = 1;
  bool open = false, loaded = true, presenter = false;
  explicit operator bool() const { return id != 0; }
  bool operator==(const UIElement& other) const { return id == other.id; }
  int XamlRoot() const { return root; }
  bool IsLoaded() const { return loaded; }
  bool IsOpen() const { return open; }
  UIElement Content() const { return {content}; }
  template<class T> UIElement try_as() const { return presenter ? *this : UIElement{}; }
  std::vector<UIElement> Items() const { return {}; }
};
using DependencyObject = UIElement;
struct VisualTreeHelper {
  static UIElement GetParent(UIElement) { return {}; }
};
struct Picker {
  UIElement view{1}, emoji{2}, emoji_flyout_{3, 4, 1, true}, emoji_panel_{4};
  PICKER_OPEN
  EMOJI
};
struct Preview {
  enum class Phase { kIdle, kPreview, kMenu, kRename, kIcon };
  using Button = int;
  struct Source { std::string id; bool collapsed; uint64_t ticket = 3; int button = 4; };
  struct Anchor { int get() const { return 4; } } anchor_;
  uint64_t header_ticket_ = 3;
  const Source current{"a", true};
  Source other{"c", true};
  const Source* source_(const std::string& id) {
    return id == current.id ? &current : id == other.id ? &other : nullptr;
  }
  int closes = 0, opens = 0;
  void Open(const Source&) { ++opens; }
  void Close(bool) { ++closes; }
  FINISH
  void Abort(bool) { scheduled = "aborted"; }
  Phase phase_ = Phase::kPreview;
  bool intent_ = false, in_panel_ = false, closing_ = false;
  std::string folder_ = "a", scheduled;
  int delay = 0, stops = 0;
  bool opening = false;
  bool bound() const { return true; }
  bool editing() const { return phase_ == Phase::kRename || phase_ == Phase::kIcon; }
  void StopHover() { ++stops; scheduled.clear(); }
  void Schedule(const Source& source, int ms, bool open) {
    scheduled = source.id;
    delay = ms;
    opening = open;
  }
  HOVER
  int session_ = 42, root_ = 1;
  UIElement popup_, panel_, menu_, dialog_{5}, icon_input_{2};
  std::shared_ptr<Picker> icon_picker_ = std::make_shared<Picker>();
  static bool Within(UIElement item, UIElement child) { return item == child; }
  OWNS
};

int main() {
  Preview preview;
  preview.Hover({"a", true}, false);
  assert(preview.scheduled == "a" && preview.delay == 180 && !preview.opening);
  preview.Hover({"b", false}, true);
  preview.Hover({"b", false}, false);
  assert(preview.stops == 1 && preview.scheduled == "a" && preview.delay == 180 && !preview.opening);
  preview.Hover({"c", true}, true);
  assert(preview.stops == 2 && preview.scheduled == "c" && preview.delay == 450 && preview.opening);
  preview.Hover({"c", true}, false);
  assert(preview.scheduled == "a" && preview.delay == 180 && !preview.opening);
  preview.Hover({"a", true}, true);
  assert(preview.scheduled.empty());
  preview.header_ticket_ = 5;
  preview.Hover({"c", true}, false);
  assert(preview.scheduled == "aborted");
  preview.FinishHover("missing", 3, 4, true);
  preview.other.collapsed = false;
  preview.FinishHover("c", 3, 4, true);
  preview.other.collapsed = true;
  preview.FinishHover("c", 2, 4, true);
  preview.FinishHover("c", 3, 5, true);
  assert(preview.closes == 4 && preview.opens == 0);
  preview.FinishHover("c", 3, 4, true);
  preview.in_panel_ = true;
  preview.FinishHover("missing", 3, 4, true);
  assert(preview.closes == 4 && preview.opens == 1);

  const UIElement presenter{6, 4, 1, true, true, true};
  assert(!preview.OwnsPopup(presenter));
  preview.phase_ = Preview::Phase::kIcon;
  assert(preview.OwnsPopup(preview.dialog_));
  assert(preview.OwnsPopup(presenter));
  assert(!preview.OwnsPopup({}));
  assert(!preview.OwnsPopup({7, 4, 1, true, true, false}));
  assert(!preview.OwnsPopup({8, 4, 2, true, true, true}));
  assert(!preview.OwnsPopup({9, 10, 1, true, true, true}));
  auto& picker = *preview.icon_picker_;
  picker.emoji_flyout_.open = false;
  assert(!preview.OwnsPopup(presenter));
  picker.emoji_flyout_.open = true;
  picker.emoji_flyout_.content = 11;
  assert(!preview.OwnsPopup(presenter));
  picker.emoji_flyout_.content = 4;
  picker.view.loaded = false;
  assert(!preview.OwnsPopup(presenter));
  picker.view.loaded = true;
  preview.root_ = 2;
  assert(!preview.OwnsPopup(presenter));
  preview.root_ = 1;
  preview.icon_input_.id = 12;
  assert(!preview.OwnsPopup(presenter));
  preview.icon_input_.id = 2;
  preview.session_ = 0;
  assert(!preview.OwnsPopup(presenter));
  preview.session_ = 43;
  preview.icon_picker_.reset();
  assert(!preview.OwnsPopup(presenter));
}
"""
        source = source.replace("HOVER", PEER.BASE.method(preview, "void Hover("))
        source = source.replace("FINISH", PEER.method(preview, "void FinishHover("))
        source = source.replace("OWNS", PEER.method(preview, "bool OwnsPopup("))
        source = source.replace("PICKER_OPEN", PEER.method(picker, "bool EmojiPopupOpen("))
        source = source.replace("EMOJI", PEER.method(picker, "bool OwnsEmojiPopup("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_manager_folder_root_size_resize_and_dismiss_all_columns(self):
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        source = r"""
#include <cassert>
#include <map>
#include <memory>
#include <string>
#include <vector>
struct Sidebar {
  float width = 0, height = 0;
  int dismissed = 0;
  void FolderResize(float w, float h, bool left) {
    assert(left);
    width = w;
    height = h;
  }
  void FolderDismiss() { ++dismissed; }
};
struct Column {
  bool folder_bound = true, locked = false;
  std::unique_ptr<Sidebar> sidebar = std::make_unique<Sidebar>();
};
struct Manager {
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  struct Root {
    float Width = 1200, Height = 900;
    bool loaded = true;
    Root XamlRoot() const { return *this; }
    explicit operator bool() const { return Width != 0; }
    bool IsLoaded() const { return loaded; }
    Root Size() const { return *this; }
  } root_;
  struct Anchor { Root get() const { return {0, 0}; } } sidebar_editor_anchor_;
  double editor_sidebar_ = 0;
  bool editor_left_ = true;
  struct Dialog {
    explicit operator bool() const { return false; }
    bool operator==(const Dialog&) const = default;
    void Hide() const {}
  } dialog_;
  struct Editor {
    void Close(bool) {}
    void Layout(double, double, double, bool) {}
  } *editor_ = nullptr;
  std::map<std::string, std::unique_ptr<Column>> entries_;
  std::vector<std::string> ordered_{"one", "two", "three"};
  int form_generation_ = 0;
  void CancelGroupFocus() {}
  void FinishDrag(bool) {}
  void ResetFormState() {}
  RESIZE
  LAYOUT
  DISMISS
};
int main() {
  Manager manager;
  for (const auto& id : manager.ordered_)
    manager.entries_[id] = std::make_unique<Column>();
  auto& one = *manager.entries_.at("one");
  auto& two = *manager.entries_.at("two");
  auto& three = *manager.entries_.at("three");
  two.locked = true;
  three.folder_bound = false;
  manager.root_.loaded = false;
  manager.Layout(300, 600);
  assert(one.sidebar->width == 0);
  manager.root_.loaded = true;
  manager.Layout(300, 600);
  assert(one.sidebar->width == 1200 && one.sidebar->height == 900);
  assert(two.sidebar->width == 0 && three.sidebar->width == 0);
  manager.root_ = {840, 680};
  two.locked = false;
  manager.ResizeFolderPreviews();
  assert(one.sidebar->width == 840 && two.sidebar->height == 680);
  manager.DismissForms();
  assert(one.sidebar->dismissed == 1 && two.sidebar->dismissed == 1 && three.sidebar->dismissed == 1);
}
"""
        source = source.replace("RESIZE", PEER.BASE.method(manager, "void ResizeFolderPreviews("))
        source = source.replace("LAYOUT", PEER.method(manager, "void Layout(double width,"))
        source = source.replace("DISMISS", PEER.method(manager, "void DismissForms("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_first_presentation_and_pending_changes_refresh_owners_after_current_turn(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        source = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <utility>
#include <vector>
#define BUILDFLAG(flag) 1
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr {
  std::weak_ptr<T> object;
  explicit operator bool() const { return !object.expired(); }
  T* operator->() const { return object.lock().get(); }
  WeakPtr GetWeakPtr() { return *this; }
};
template<class F, class W> auto BindOnce(F fn, W weak) { return [fn, weak] { fn(weak); }; }
struct SingleThreadTaskRunner {
  static SingleThreadTaskRunner* GetCurrentDefault() {
    static SingleThreadTaskRunner runner;
    return &runner;
  }
  std::vector<std::function<void()>> tasks;
  void PostTask(int, std::function<void()> task) { tasks.push_back(task); }
  void Drain() { for (const auto& task : std::exchange(tasks, {})) task(); }
};
}
struct Desktop {
  base::WeakPtr<Desktop> weak_;
  bool closing_ = false, folder_projection_queued_ = false;
  int updates = 0;
  std::vector<base::WeakPtr<Desktop>> owners;
  const auto& RegularWindowOwners() const { return owners; }
  void Update() { ++updates; }
  void QueueFolderProjectionUpdate();
};
QUEUE
struct Page {
  base::WeakPtr<Desktop> desktop_;
  bool unpresented_placeholder = true;
  MARK
};
int main() {
  auto owner = std::make_shared<Desktop>();
  auto peer = std::make_shared<Desktop>();
  auto retiring = std::make_shared<Desktop>();
  owner->weak_ = {owner};
  owner->owners = {{owner}, {peer}, {retiring}};
  auto& runner = *base::SingleThreadTaskRunner::GetCurrentDefault();
  Page page{{owner}};
  page.MarkPresented();
  page.MarkPresented();
  owner->QueueFolderProjectionUpdate();
  assert(!page.unpresented_placeholder && runner.tasks.size() == 3);
  assert(!owner->updates && !peer->updates);
  retiring.reset();
  runner.Drain();
  assert(owner->updates == 1 && peer->updates == 1);
  page.MarkPresented();
  assert(runner.tasks.empty());
  owner->QueueFolderProjectionUpdate();
  peer->closing_ = true;
  runner.Drain();
  assert(owner->updates == 2 && peer->updates == 1);
}
"""
        source = source.replace("QUEUE", PEER.method(desktop, "void Desktop::QueueFolderProjectionUpdate("))
        source = source.replace("MARK", PEER.method(desktop, "void MarkPresented()"))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_detached_shortcuts_and_manager_icon_tickets(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        manager = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <cassert>
#include <cstdint>
#include <map>
#include <string>
#include <string_view>
#include <vector>
struct Desktop {
  bool detached;
  bool IsDetachedWindow() const { return detached; }
};
struct Workspace {
  bool visit_sidebar_ = true, sidebar_shortcut_ = true;
  LIVE
};
enum class SidebarRowKind { kEssential, kRegular, kPin, kFolderTab, kSplit, kSidebar, kFolder };
struct SpacesManagerRow {
  struct Display { SidebarRowKind kind; const char* id; } display;
  uint64_t ticket;
};
TICKET
struct Sidebar {
  struct Icon { std::string id; uint64_t ticket; int tab_token = 0; };
  struct Row {
    SidebarRowKind kind;
    std::string id;
    uint64_t ticket;
    std::vector<Icon> panes;
    bool quick_view = false;
  };
  std::vector<Row> last_;
  static std::string PinnedSidebarQuickViewID(std::string id) { return "quick:" + id; }
  bool Accept(const Icon& icon) const VALIDATE
};
int main() {
  Workspace workspace;
  assert(workspace.SupportsLiveSidebar({false}));
  assert(!workspace.SupportsLiveSidebar({true}));
  workspace.sidebar_shortcut_ = false;
  assert(!workspace.SupportsLiveSidebar({false}));
  using enum SidebarRowKind;
  const Sidebar sidebar{{{kFolder, "folder", 1, {}}, {kFolderTab, "live", 2, {}},
                         {kSplit, "x", 3, {{"x", 3}, {"y", 3}}}, {kRegular, "z", 4, {}},
                         {kSidebar, "y", 5, {}}, {kSidebar, "cold", 6, {}}}};
  const std::map<std::string_view, uint64_t> panes{{"x", 3}, {"y", 3}};
  int accepted = 0;
  for (const auto& row : sidebar.last_) {
    const auto ticket = NativeSpacesFaviconTicket({{row.kind, row.id.c_str()}, row.ticket}, panes);
    if (row.kind == kFolder || row.id == "cold") {
      assert(!ticket);
      continue;
    }
    assert(ticket && sidebar.Accept({row.id, ticket}));
    ++accepted;
  }
  assert(accepted == 4);
  assert(!sidebar.Accept({"cold", 6}) && !sidebar.Accept({"y", 5}));
}
"""
        source = source.replace("LIVE", PEER.method(desktop, "bool SupportsLiveSidebar("))
        source = source.replace("TICKET", PEER.method(manager, "static uint64_t NativeSpacesFaviconTicket("))
        first, end = PEER.braces(sidebar, sidebar.index("icons_.Replace(rows, [this](const auto& icon)"))
        source = source.replace("VALIDATE", sidebar[first:end])
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_escape_cancels_prepared_member_before_closed(self):
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        sidebar = (WINDOWS / "WinUI/SidebarSpaces.h").read_text()
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
#include <cstddef>
#include <string>
#include <utility>
#include <vector>
namespace Windows::System { enum class VirtualKey { Escape, Enter }; }
using Windows::System::VirtualKey;
struct Args {
  VirtualKey key;
  bool handled = false;
  VirtualKey Key() const { return key; }
  void Handled(bool value) { handled = value; }
};
enum class PopoverKind { kHover, kNone };
struct Policy { bool handles_escape; };
Policy ResolvePopover(PopoverKind, PopoverKind, bool composing) { return {!composing}; }
struct Preview {
  enum class Phase { kIdle, kPreview };
  Phase phase_ = Phase::kPreview;
  struct Guard { bool expired() const { return false; } };
  Guard Weak() const { return {}; }
  Guard Binding() const { return {}; }
  struct Menu {
    Menu(std::nullptr_t) {}
    explicit operator bool() const { return false; }
    void Hide() const {}
  } menu_{nullptr};
  struct Popup {
    bool IsOpen() const { return true; }
    void IsOpen(bool value) const { assert(!value); }
  } popup_;
  struct { void Stop() {} } motion_;
  struct { void revoke() {} } closed_;
  bool closing_ = false, composing_ = false, querying_ = false, refreshing_ = false, restore_ = false;
  int serial_ = 1, owner_ = 42, session_ = 7, intent_ = 0;
  int commits = 0, cancels = 0;
  struct Api {
    Preview* context;
    int prepare_select(Preview*, int, int session, const char*) const {
      assert(session == 7);
      return 9;
    }
    void commit_select(Preview* p, int, int token) const {
      assert(token == 9);
      ++p->commits;
    }
    void cancel(Preview* p, int, int token, bool restore) const {
      assert(token == 9 && !restore);
      ++p->cancels;
    }
  } api_{this};
  static constexpr int kPinnedFolderSelectAvailable = 1;
  struct Item { std::string id; int flags; };
  struct Snapshot { std::vector<Item> rows{{"pin", 1}}; } snapshot;
  Snapshot* data_ = &snapshot;
  bool Ready() const { return !closing_ && session_; }
  void StopHover() {}
  void changed_() {}
  void Close(bool restore) { closing_ = true; restore_ = restore; }
  void Reset() {
    ++serial_;
    phase_ = Phase::kIdle;
    closing_ = false;
    session_ = intent_ = 0;
  }
  CHOOSE
  DISMISS
  ABORT
  ON_CLOSED
  void Key(Args& args, Guard life = {}) KEY_HANDLER
  void Closed(int serial, Guard weak = {}, Guard binding = {}) CLOSED_HANDLER
};
struct Sidebar {
  Preview* folder_preview_;
  SIDEBAR_ESCAPE
};
struct Manager {
  bool picker = false;
  bool PickerOpen() const { return picker; }
  bool CancelDrag() const { return false; }
  bool dialog_ = false, form_composing_ = false;
  void DismissForms() { assert(false); }
  struct Editor {
    bool presented() const { return false; }
    bool composing() const { return false; }
    void Close() {}
  };
  Editor* editor_ = nullptr;
  struct Column { bool locked, folder_bound; Sidebar* sidebar; };
  struct Entry { int id; Column* column; };
  Entry entries_[1];
  MANAGER_ESCAPE
};
int main() {
  for (int route : {0, 1, 2}) {
    Preview p;
    const auto serial = p.serial_;
    p.Choose("pin");
    assert(p.closing_ && p.intent_ == 9 && !p.commits && !p.cancels);
    Args enter{VirtualKey::Enter};
    p.Key(enter);
    assert(enter.handled && p.intent_ == 9);
    Sidebar sidebar{&p};
    if (route == 0) {
      Args escape{VirtualKey::Escape};
      p.Key(escape);
      assert(escape.handled);
    } else if (route == 1) {
      assert(sidebar.DismissFolderPreview());
    } else {
      Manager manager;
      Manager::Column column{false, true, &sidebar};
      manager.entries_[0] = {1, &column};
      manager.picker = true;
      assert(manager.DismissModal() && p.intent_ == 9 && !p.cancels);
      manager.picker = false;
      assert(manager.DismissModal());
    }
    assert(!p.intent_ && p.cancels == 1 && !p.commits);
    p.phase_ = Preview::Phase::kPreview;
    p.session_ = 7;
    p.Choose("pin");
    p.Closed(serial);
    assert(p.intent_ == 9 && !p.commits && p.cancels == 1);
    p.Closed(p.serial_);
    assert(p.commits == 1 && p.cancels == 1);
  }
}
"""
        for marker, text, signature in (
            ("CHOOSE", preview, "void Choose("),
            ("DISMISS", preview, "bool DismissPreview()"),
            ("ABORT", preview, "void Abort("),
            ("ON_CLOSED", preview, "void OnClosed()"),
            ("SIDEBAR_ESCAPE", sidebar, "bool DismissFolderPreview()"),
            ("MANAGER_ESCAPE", manager, "bool DismissModal()"),
        ):
            source = source.replace(marker, PEER.method(text, signature))
        for marker, signature in (
            ("KEY_HANDLER", "panel_.PreviewKeyDown("),
            ("CLOSED_HANDLER", "closed_ = popup_.Closed("),
        ):
            first, end = PEER.braces(preview, preview.index(signature))
            source = source.replace(marker, preview[first:end])
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_folder_rename_and_icon_own_escape_and_text_shortcuts(self):
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        library = (WINDOWS / "WinUI/LibraryView.h").read_text()
        manager = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        preview = (WINDOWS / "WinUI/FolderPreview.h").read_text()
        shortcuts = (WINDOWS / "WinUI/ShortcutUi.h").read_text()
        source = r"""
#include <cassert>
#include <string>
#include <string_view>
struct Field {
  int id = 0;
  bool IsLoaded() const { return true; }
};
struct FolderPreview {
  Field field;
  Field EditField() const { return field; }
};
struct Surface {
  bool opened = false, ime = false;
  const FolderPreview* editor = nullptr;
  bool open() const { return opened; }
  bool presented() const { return opened; }
  bool composing() const { return ime; }
  bool picker = false;
  bool PickerOpen() const { return picker; }
  bool SpacesPickerOpen() const { return picker; }
  bool FolderComposing() const { return ime; }
  bool renaming = false;
  bool InlineTabRenameActive() const { return renaming; }
  const FolderPreview* FolderEditor() const { return editor; }
};
struct Args {
  bool handled = false;
  void Handled(bool value) { handled = value; }
};
struct Library : Surface {
  enum class LibrarySection { kSpaces, kDownloads };
  LibrarySection section_ = LibrarySection::kSpaces;
  bool composing_ = false;
  struct Manager : Surface {
    bool form_composing_ = false;
    Surface* editor_ = nullptr;
    struct Column { bool locked, folder_bound; Surface* sidebar; };
    struct Entry { int id; Column* column; };
    Surface sidebar;
    Column column{false, true, &sidebar};
    Entry entries_[1]{{0, &column}};
    MANAGER_RENAME
    MANAGER_COMPOSING
  } spaces_manager_;
  LIBRARY_RENAME
  bool SpacesModalPresented() const { return spaces_manager_.editor_ != nullptr; }
  bool focused = true, autosave = true;
  bool SidebarEditorPresented() const { return !opened && spaces_manager_.editor_; }
  bool SpaceAutosavePresented() const { return autosave; }
  bool CanInvokeSpacesManager(int request) const { return !request && focused; }
  LIBRARY_COMPOSING
  LIBRARY_EDITOR
  void Dismiss() { opened = false; }
  void Escape(Args& args) LIBRARY_ESCAPE
};
int GetForegroundWindow() { return 1; }
bool IsWindowVisible(int) { return true; }
bool IsWindowEnabled(int) { return true; }
bool GetCapture() { return false; }
bool menu = false;
bool ShortcutMenuOpen(Field) { return menu; }
bool ShortcutHasTextFocus(Field field) { return field.id != 0; }
EDITING
struct View {
  Field root_;
  Surface spaces_, command_bar_, find_bar_, recent_tabs_, quick_view_, page_actions_, space_editor_;
  Library library_;
  bool application_quit_key_ = false, browser_shortcut_routing_ = true;
  bool pinned_space_editor_ = true, focused_popup = false;
  bool FocusedSpaceEditorPopup() const { return focused_popup; }
  bool unload_prompt_presented_ = false, naming_presented_ = false, editing_presented_ = false;
  int native_ = 1, selected = 0;
  bool PerformShortcutEditing(Field field, std::string_view command) {
    assert(command == "selectAll");
    selected = field.id;
    return true;
  }
  COMPETING
  EDITOR
  CAN_ROUTE
  PERFORM_EDIT
};
namespace Windows::System { enum class VirtualKey { Escape, Enter }; }
enum class PinnedFolderEdit { kRename };
struct Rename {
  enum class Phase { kIdle, kRename };
  Phase phase_ = Phase::kRename;
  bool composing_ = false, committing_ = false;
  struct WeakHandle { bool expired() const { return false; } } weak, binding;
  WeakHandle Weak() const { return weak; }
  WeakHandle Binding() const { return binding; }
  int serial = 1, serial_ = 1;
  std::string folder_ = "Projects", restored;
  struct Name { std::string Text() { return "Draft"; } } rename_;
  void Abort(bool) { ++serial_; phase_ = Phase::kIdle; }
  void RestoreHeader(const std::string& id) { restored = id; }
  int saves = 0;
  void Save(PinnedFolderEdit, std::string, bool = true) { ++saves; }
  struct Input : Args {
    Windows::System::VirtualKey Key() { return Windows::System::VirtualKey::Escape; }
  };
  CANCEL
  void KeyDown(Input& args) RENAME_ESCAPE
  void LostFocus() RENAME_LOST
};
int main() {
  View view;
  FolderPreview rename{{11}}, icon{{12}};
  assert(view.CanBrowserShortcut("dismissFeature"));
  for (auto* field : {&view.page_actions_, &view.spaces_, &view.space_editor_}) {
    field->ime = true;
    assert(!view.CanBrowserShortcut("dismissFeature"));
    field->ime = false;
  }
  view.spaces_.renaming = true;
  assert(!view.CanBrowserShortcut("dismissFeature") && !view.CanBrowserShortcut("closeTab"));
  assert(view.CanBrowserShortcut("selectAll"));
  view.spaces_.renaming = false;
  view.spaces_.editor = &rename;
  assert(!view.CanBrowserShortcut("dismissFeature") && !view.CanBrowserShortcut("newTab"));
  assert(view.PerformBrowserShortcut("selectAll") && view.selected == 11);
  view.spaces_.editor = nullptr;
  view.library_.opened = true;
  auto& manager = view.library_.spaces_manager_;
  Surface editor;
  manager.sidebar.renaming = true;
  Args row;
  view.library_.Escape(row);
  assert(!row.handled && view.library_.open() && !view.CanBrowserShortcut("dismissFeature"));
  assert(view.CanBrowserShortcut("selectAll"));
  manager.sidebar.renaming = false;
  manager.editor_ = &editor;
  view.library_.picker = true;
  assert(!view.CanBrowserShortcut("dismissFeature"));
  view.library_.picker = false;
  assert(!view.CanBrowserShortcut("newTab") && view.CanBrowserShortcut("dismissFeature"));
  assert(view.CanBrowserShortcut("closeTab") && view.CanBrowserShortcut("selectAll"));
  for (auto* field : {&editor, &manager.sidebar}) {
    field->ime = true;
    Args composing;
    view.library_.Escape(composing);
    assert(!composing.handled && view.library_.open() && !view.CanBrowserShortcut("dismissFeature"));
    field->ime = false;
  }
  assert(!view.CanBrowserShortcut("nextSpace"));  // Manager card.
  view.library_.opened = false;
  view.root_.id = 21;  // Inline Name field.
  for (auto command : {"nextSpace", "previousSpace", "space1", "space9"}) {
    assert(view.CanBrowserShortcut(command));
    assert(!view.CanBrowserShortcut(command, true));
    view.focused_popup = true;
    assert(view.CanBrowserShortcut(command, true));
    view.focused_popup = false;
  }
  view.focused_popup = true;
  for (auto command : {"newTab", "nextTab", "spaceTheme", "spaceIcon", "space0", "space10", "quit"}) {
    assert(!view.CanBrowserShortcut(command));
    assert(!view.CanBrowserShortcut(command, true));
  }
  for (auto* guard : {&menu, &view.library_.picker, &editor.ime, &view.command_bar_.opened,
                      &view.recent_tabs_.opened, &view.quick_view_.opened, &view.page_actions_.opened,
                      &view.unload_prompt_presented_, &view.application_quit_key_}) {
    *guard = true;
    assert(!view.CanBrowserShortcut("nextSpace") && !view.CanBrowserShortcut("nextSpace", true));
    *guard = false;
  }
  for (auto* guard : {&view.library_.focused, &view.library_.autosave, &view.pinned_space_editor_}) {
    *guard = false;
    assert(!view.CanBrowserShortcut("previousSpace"));
    *guard = true;
  }
  manager.editor_ = nullptr;
  assert(!view.CanBrowserShortcut("nextSpace"));  // Unrelated text field.
  assert(!view.CanBrowserShortcut("nextSpace", true));
  view.root_.id = 0;
  view.library_.opened = true;
  view.library_.spaces_manager_.editor = &icon;
  Args args;
  view.library_.Escape(args);
  assert(view.library_.open() && !args.handled && !view.CanBrowserShortcut("dismissFeature"));
  assert(view.PerformBrowserShortcut("selectAll") && view.selected == 12);
  view.editing_presented_ = true;
  assert(!view.CanBrowserShortcut("selectAll"));
  view.editing_presented_ = false;
  view.library_.spaces_manager_.editor = nullptr;
  view.library_.Escape(args);
  assert(args.handled && !view.library_.open());
  Rename field;
  Rename::Input escape;
  field.composing_ = true;
  field.KeyDown(escape);
  assert(!escape.handled && field.restored.empty());
  field.composing_ = false;
  field.KeyDown(escape);
  field.LostFocus();
  assert(escape.handled && !field.saves && field.restored == "Projects");
}
"""
        for marker, text, signature in (
            ("MANAGER_RENAME", manager, "bool InlineTabRenameActive()"),
            ("LIBRARY_RENAME", library, "bool InlineTabRenameActive()"),
            ("MANAGER_COMPOSING", manager, "bool EditorComposing()"),
            ("LIBRARY_COMPOSING", library, "bool composing()"),
            ("LIBRARY_EDITOR", library, "const FolderPreview* FolderEditor()"),
            ("EDITING", shortcuts, "inline bool IsShortcutEditing("),
            ("COMPETING", view, "bool HasCompetingCommandSurface("),
            ("EDITOR", view, "const FolderPreview* FolderEditor()"),
            ("CAN_ROUTE", view, "bool CanBrowserShortcut("),
            ("CANCEL", preview, "void CancelHeaderEdit("),
        ):
            source = source.replace(marker, PEER.method(text, signature))
        for marker, text, signature in (
            ("LIBRARY_ESCAPE", library, "escape.Invoked("),
            ("RENAME_ESCAPE", preview, "rename_.PreviewKeyDown("),
            ("RENAME_LOST", preview, "rename_.LostFocus("),
        ):
            first, end = PEER.braces(text, text.index(signature))
            source = source.replace(marker, text[first:end])
        start = view.index("bool PerformBrowserShortcut(")
        end = view.index('if (command == "newTab")', start)
        source = source.replace("PERFORM_EDIT", view[start:end] + "return false; }")
        PEER.BASE.LinksSettingsTests.compile_run(self, source)
