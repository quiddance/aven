"""Exercise Windows recent download routing, callbacks and retries with inert peers."""

import unittest
from pathlib import Path

import download_hover_open_test
import glance_links_test
import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class RecentDownloadTests(unittest.TestCase):
    def test_escape_in_a_focused_download_precedes_sidebar_find_and_reader(self):
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        private = (WINDOWS / "WinUI/PrivateWindow.h").read_text()
        window = (WINDOWS / "WinUI/window.cpp").read_text()
        route = glance_links_test.method(window, "bool PerformShortcutRoute(")
        route = route[route.index('if (id.starts_with("settings/"))') : -1]
        panel = (WINDOWS / "WinUI/DownloadViews.h").read_text()
        actions = (WINDOWS / "WinUI/PageActions.h").read_text()
        # Exercise both pretranslation and the root's native Escape fallback.
        prefix = view.index("if (FolderEditor())", view.index("root_.PreviewKeyDown("))
        end = view.index("if ((key != VirtualKey::Left", prefix)
        dismiss = 'if (command == "dismissFeature") {'
        fixture = r"""
#include <cassert>
#include <string_view>

bool native_focus = true;
bool GetFocus(){return native_focus;}
bool IsNativeSidebarFocus(bool focus){return focus;}
int focused = 0;
bool ShortcutFocusedElement(int root){return root == focused;}
struct Hover {
  int content_ = 1;
  bool hover_open_ = true;
  void Close(bool focus){
    assert(focus && hover_open_);
    hover_open_ = false;
    focused = 2;
  }
  DISMISS_PANEL
};
struct Surface {
  bool CancelReturn(){return false;}
  bool CancelSpaceSwipe(){return false;}
  bool InlineTabRenameActive(){return false;}
  bool DragActive(){return false;}
  bool open(){return false;}
  void Dismiss(){assert(false);}
  void Escape(){assert(false);}
  bool CancelSpacesDrag(){return false;}
  bool SpacesModalPresented(){return false;}
  bool DismissSpacesModal(){assert(false); return false;}
  bool presented(){return false;}
  void Close(){assert(false);}
  bool CancelDrag(){return false;}
  bool DismissFolderPreview(){return false;}
  bool essential = false;
  bool DismissEssentialPreview(){
    if (!essential) return false;
    essential = false;
    return true;
  }
  bool DeselectTabs(){return false;}
};
enum class PageAction { kExitReader };
struct Actions {
  bool open_ = false, reader_showing_ = false;
  bool open(){return open_;}
  void Escape(){open_ = false;}
  void* context_ = this;
  void (*action_)(void*, PageAction) = [](void* context, PageAction action){
    auto* owner = static_cast<Actions*>(context);
    assert(action == PageAction::kExitReader && owner->reader_showing_);
    owner->reader_showing_ = false;
  };
  DISMISS_READER
};
int find_dismissals = 0;
struct Callbacks {
  void* context = nullptr;
  void (*dismiss_find)(void*) = [](void*){++find_dismissals;};
};
enum class VirtualKey {Escape, Other};
struct Args {
  VirtualKey key = VirtualKey::Escape;
  bool handled = false;
  VirtualKey Key(){return key;}
  VirtualKey OriginalKey(){return key;}
  void Handled(bool value){handled = value;}
};
struct View {
  struct Capture {bool dismissed=false; void Dismiss(){dismissed=true;}};
  Capture* developer_capture_ = nullptr;
  Hover downloads_;
  struct Update {bool DismissFocused(){return false;}} update_ready_;
  bool find_open_ = false, browser_shortcut_routing_ = false, revealed = true;
  Surface spaces_, library_, quick_view_, command_bar_, space_editor_;
  Actions page_actions_;
  Callbacks callbacks_;
  bool FolderEditor(){return false;}
  bool BrowsingFocusAvailable(bool){return true;}
  bool DismissSidebarReveal(){revealed = false;return true;}
  REGULAR
  bool PerformBrowserShortcut(std::string_view command){
    DISMISS_REGULAR
    return false;
  }
  void Preview(Args& args){
    PREVIEW
    (void)key;
  }
};
using HWND = int;
namespace Microsoft::UI {int GetWindowFromWindowId(int site){return site;}}
int GetParent(int site){return site == 10 ? 1 : 0;}
struct Window {
  View* view_;
  struct {int window = 1;} key{};
  struct {bool SelectCommandSection(std::string_view){return false;}} settings_{};
  struct Site {
    explicit operator bool()const{return true;}
    int WindowId()const{return 10;}
  } site_{};
  bool island_ = true;
  bool IsIslandTabFocused(HWND)const{return native_focus;}
  OWNER
  bool Perform(std::string_view command){
    const auto id = command;
    ROUTE
  }
};
struct Private {
  Hover* downloads_;
  Actions* page_actions_;
  bool command_open_ = false, find_open_ = true;
  Surface *command_ = nullptr, *library_ = nullptr;
  struct {Callbacks browser;} callbacks_{};
  bool Perform(std::string_view command){
    PRIVATE
    return true;
  }
};
int main(){
  View view;
  Window window{&view};
  focused = 1;
  native_focus = false;
  view.find_open_ = true;
  View::Capture capture;
  view.developer_capture_ = &capture;
  assert(window.Perform("dismissFeature") && capture.dismissed && !find_dismissals);
  view.developer_capture_ = nullptr;
  view.spaces_.essential = true;
  assert(window.Perform("dismissFeature") && !view.spaces_.essential && !find_dismissals);
  assert(window.Perform("dismissFeature") && find_dismissals == 1 && view.downloads_.hover_open_);
  native_focus = true;
  focused = 3;
  assert(window.Perform("dismissFeature") && find_dismissals == 2 && view.downloads_.hover_open_);
  view.find_open_ = false;
  focused = 1;
  assert(window.Perform("dismissFeature") && !view.downloads_.hover_open_ && focused == 2);
  assert(view.revealed && find_dismissals == 2);
  assert(window.Perform("dismissFeature") && !view.revealed);
  View fallback;
  Args key;
  key.key = VirtualKey::Other;
  focused = 1;
  fallback.Preview(key);
  assert(!key.handled && fallback.downloads_.hover_open_);
  key.key = VirtualKey::Escape;
  fallback.Preview(key);
  assert(key.handled && !fallback.downloads_.hover_open_ && fallback.revealed && focused == 2);
  View outside;
  outside.find_open_ = true;
  key.handled = false;
  outside.Preview(key);
  assert(!key.handled && outside.downloads_.hover_open_);
  outside.spaces_.essential = true;
  outside.Preview(key);
  assert(key.handled && !outside.spaces_.essential && outside.revealed);
  Hover hover;
  Actions reader;
  Private priv{&hover, &reader};
  reader.reader_showing_ = view.page_actions_.reader_showing_ = true;
  assert(priv.Perform("dismissFeature") && find_dismissals == 3 && hover.hover_open_);
  focused = 1;
  assert(priv.Perform("dismissFeature") && !hover.hover_open_ && focused == 2 && find_dismissals == 3);
  assert(reader.reader_showing_ && view.page_actions_.reader_showing_);
  priv.find_open_ = false;
  assert(priv.Perform("dismissFeature") && !reader.reader_showing_);
  assert(!priv.Perform("dismissFeature") && view.page_actions_.reader_showing_);
  view.page_actions_.open_ = true;
  assert(window.Perform("dismissFeature") && !view.page_actions_.open_);
  view.find_open_ = true;
  assert(window.Perform("dismissFeature") && find_dismissals == 4 && view.page_actions_.reader_showing_);
  view.find_open_ = false;
  assert(window.Perform("dismissFeature") && !view.page_actions_.reader_showing_);
}
"""
        for marker, source, signature in (
            ("DISMISS_PANEL", panel, "bool DismissFocusedHover("),
            ("DISMISS_READER", actions, "bool DismissReader("),
            ("DISMISS_REGULAR", view, dismiss),
            ("REGULAR", view, "bool DismissFocusedDownloadHover("),
            ("OWNER", window, "bool OwnsIslandFocus("),
            ("PRIVATE", private, dismiss),
        ):
            fixture = fixture.replace(marker, glance_links_test.method(source, signature))
        fixture = fixture.replace("PREVIEW", view[prefix:end]).replace("ROUTE", route)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_staggered_completions_wait_for_their_own_index_writes(self):
        source = (WINDOWS / "WinUI/DownloadViews.h").read_text()
        schedule = links_settings_test.method(source, "  void ScheduleRetry(")
        tick = links_settings_test.method(source, "  void RetryDuePreviews(")
        fixture = r"""
#include <array>
#include <algorithm>
#include <cassert>
#include <chrono>
#include <optional>
using namespace std::chrono_literals;
struct Panel {
  using Clock = std::chrono::steady_clock;
  struct Row {
    std::optional<Clock::time_point> retry;
    bool retried = false;
  };
  struct Timer {
    bool running = false;
    std::chrono::milliseconds interval{};
    bool IsRunning() {return running;}
    void Interval(std::chrono::milliseconds delay) {interval=delay;}
    void Start(){running = true;}
    void Stop(){running = false;}
  } retry_timer_;
  std::array<Row, 2> controls_;
  int requests = 0;
  void ClearArtwork(Row& row) {row = {};}
  void StartPreviews() {++requests;}
  SCHEDULE
  TICK
};
int main() {
  Panel panel;
  const auto now = Panel::Clock::now();
  auto& first = panel.controls_[0];
  auto& second = panel.controls_[1];
  auto& timer = panel.retry_timer_;
  panel.ScheduleRetry(first, now);
  panel.ScheduleRetry(second, now + 420ms);
  assert(timer.running && timer.interval == 450ms);
  panel.RetryDuePreviews(now + 449ms);
  assert(timer.running && timer.interval == 1ms && !panel.requests);
  panel.RetryDuePreviews(now + 450ms);
  assert(first.retried && !second.retried && panel.requests == 1);
  assert(timer.running && timer.interval == 420ms);
  panel.ScheduleRetry(first, now + 451ms);
  assert(!first.retry);
  panel.RetryDuePreviews(now + 870ms);
  assert(second.retried && !timer.running && panel.requests == 2);
  panel.ScheduleRetry(second, now + 900ms);
  assert(!timer.running);
  panel.ClearArtwork(second);
  panel.ScheduleRetry(second, now + 1s);
  panel.ClearArtwork(second);
  panel.RetryDuePreviews(now + 2s);
  assert(!timer.running && panel.requests == 2);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("SCHEDULE", schedule).replace("TICK", tick)
        )

    def test_async_checks_stale_replies_private_retry_and_activation(self):
        source = (WINDOWS / "chromium/window.cc").read_text()
        action = links_settings_test.method(source, "  void RecentDownloadAction(")
        pinned = (WINDOWS / "chromium/pinned_downloads.h").read_text()
        can_open = download_hover_open_test.method(pinned, "CanOpen")
        bridge = (WINDOWS / "chromium/ui_bridge.h").read_text()
        abi = bridge[bridge.index("enum class DownloadAction") : bridge.index("using UpdateRecentDownloads")]
        fixture = r"""
#include <cassert>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <utility>
#include <memory>
#define AVEN_UI_BORROWED
ABI
struct PrivateWindowKey {
  int window;
  uint64_t generation;
  bool operator==(const PrivateWindowKey&) const = default;
};
struct File {
  std::string path = "file";
  bool operator==(const File&) const = default;
  bool empty() const {return path.empty();}
  std::string AsUTF8Unsafe() const {return path;}
  File BaseName() const {return *this;}
};
struct Item {
  enum State {COMPLETE};
  File target, full;
  bool web = true, safe = true;
  double started = 12;
  const File& GetFullPath() const {return full;}
  const File& GetTargetFilePath() const {return target;}
  File GetFileNameToReportUser() const {return target;}
  const Item& GetStartTime() const {return *this;}
  double InSecondsFSinceUnixEpoch() const {return started;}
  std::string GetGuid() const {return "guid";}
  const Item& GetURL() const {return *this;}
  bool SchemeIsHTTPOrHTTPS() const {return web;}
  bool has_username() const {return false;}
  bool has_password() const {return false;}
  std::string spec() const {return "https://example.test/";}
  State GetState() const {return COMPLETE;}
  bool GetFileExternallyRemoved() const {return false;}
  bool CanOpenDownload() const {return true;}
};
struct PinnedDownloads {
  enum class Scope {kRegular,kPrivate};
  Scope scope_;
  Item item;
  int opened = 0;
  explicit PinnedDownloads(Scope scope) : scope_(scope) {}
  bool Includes(const Item& i) const {return i.safe;}
  bool CanOpen(Item&) const;
  Item* Openable(int*,uint64_t token) {return token == 7 && CanOpen(item) ? &item : nullptr;}
  void Act(int*, DownloadAction action, uint64_t token) {
    assert(token == 7 && action == DownloadAction::kOpen);
    ++opened;
  }
};
CAN_OPEN
struct DesktopDownloadIndex {
  struct Stream {
    bool ok = false;
    explicit operator bool() const {return ok;}
    void* Get(){return this;}
  };
  struct LibraryFileResult {
    Stream stream;
    std::string identity;
    bool unavailable = false, renamed = false;
  };
  struct Done {
    std::function<void(LibraryFileResult)> deliver;
    void Run(LibraryFileResult result) {deliver(std::move(result));}
  };
  inline static Done pending;
  uint64_t revision = 1;
  uint64_t DragRevision() const {return revision;}
  bool DragCurrent(std::string profile, std::string id, uint64_t version) const {
    return id == profile + ":guid" && revision == version;
  }
  bool ready() const {return true;}
  void OpenLibraryFile(std::string,std::string,std::string,std::string,double,Done done,bool) {
    assert(!pending.deliver);
    pending = std::move(done);
  }
  static void OpenSessionLibraryFile(std::string,std::string identity,Done done,bool,bool) {
    assert(identity == "original" && !pending.deliver);
    pending = std::move(done);
  }
  static void reply(bool present = true, std::string identity = "original") {
    auto cb = std::exchange(pending,{});
    assert(cb.deliver);
    cb.Run({{present}, identity, !present, false});
  }
};
namespace base {
template<class T> using WeakPtr = T*;
std::string ToUpperASCII(const std::string& s) {return s;}
template<class Fn,class... Args> auto BindOnce(Fn fn,Args... args) {
  return DesktopDownloadIndex::Done{std::bind_front(fn,args...)};
}
}
using Event = RecentDownloads::Event;
uint64_t ticket = 9;
Event last = Event::kSnapshot;
uint64_t receive(int owner,uint64_t generation,const RecentDownloads* update) {
  assert(owner == (generation ? 2 : 1));
  if (update->event == Event::kTicket)
    return update->identity && std::string(update->identity) != "original" ? 0 : ticket;
  if (update->ticket == ticket) last = update->event;
  return 0;
}
struct WindowsWindow {
  PinnedDownloads regular{PinnedDownloads::Scope::kRegular}, session{PinnedDownloads::Scope::kPrivate};
  PinnedDownloads *pinned_downloads_ = &regular, *private_downloads_ = &session;
  struct Session {std::unique_ptr<int> profile = std::make_unique<int>();} active;
  Session* private_session_ = &active;
  struct Media {
    std::map<std::string,uint64_t> tokens;
    std::map<uint64_t,std::string> identities;
    std::set<uint64_t> unavailable;
  } media;
  Media* private_media_ = &media;
  PrivateWindowKey private_key_{2,3};
  int host_ = 1;
  std::string profile = "profile";
  bool allowed = true;
  int observations = 0;
  decltype(&receive) recent_downloads_ = receive;
  std::map<uint64_t, uint64_t> recent_drag_revisions_;
  bool encrypted = false;
  bool IsEncryptedPrivateProfile(std::string) const {return encrypted;}
  uint64_t press = 1;
  uint64_t DownloadGesture(PrivateWindowKey,uint64_t,Event){return press;}
  std::function<bool()> offer;
  void DragDownload(PrivateWindowKey,uint64_t,uint64_t gesture,
                    const DesktopDownloadIndex::LibraryFileResult&,
                    std::function<bool()> current) {
    offer = gesture && gesture == press && current() ? current : std::function<bool()>();
  }
  struct Factory {WindowsWindow* owner; auto GetWeakPtr(){return owner;}} weak_factory_{this};
  DesktopDownloadIndex index;
  auto PinnedLibraryDownloadIndex(){return &index;}
  auto PinnedDownloadsProfile(){return &host_;}
  auto PinnedLibraryProfile(const std::string&){return &host_;}
  auto PinnedLibraryProfileID() const {return profile;}
  bool CanActOnPinnedDownloads() const {return allowed;}
  bool CanActOnPrivateDownload() const {return allowed;}
  std::string EncryptedPrivateParentProfile() const {return {};}
  bool PrivateSpaceVault(const std::string&) const {return false;}
  bool BeginPrivateSpaceFileOperation(const std::string&) const {return false;}
  void ObservePrivateMediaFiles(){++observations; media.tokens["guid"]=5;}
ACTION
};
int main(){
  using A = DownloadAction;
  using D = DesktopDownloadIndex;
  WindowsWindow w;
  auto& item = w.regular.item;
  const auto request = [&](A a){w.RecentDownloadAction(false,a,7);};
  request(A::kInspect);
  D::reply();
  assert(last == Event::kInspect);
  request(A::kDrag);
  ++w.press;
  D::reply();
  assert(!w.offer);
  request(A::kDrag);
  D::reply(true,"replacement");
  assert(!w.offer);
  request(A::kDrag);
  D::reply();
  assert(w.offer && w.offer() && w.regular.opened == 0);
  w.allowed = false;
  assert(!w.offer());
  w.allowed = true;
  w.encrypted = true;
  assert(!w.offer());
  w.encrypted = false;
  ++w.index.revision;
  assert(!w.offer());
  request(A::kDrag);
  assert(!D::pending.deliver);
  request(A::kInspect);
  D::reply();
  request(A::kDrag);
  D::reply();
  assert(w.offer && w.offer());
  ++ticket;
  assert(!w.offer());
  request(A::kVerify);
  D::reply(false);
  assert(last == Event::kMissing);
  request(A::kVerify);
  ++ticket;
  D::reply();
  assert(last == Event::kMissing);
  request(A::kOpen);
  ++ticket;
  D::reply();
  request(A::kOpen);
  item.full.path = "different";
  D::reply();
  assert(last == Event::kUnavailable);
  request(A::kOpen);
  assert(!D::pending.deliver);
  item.full = item.target;
  request(A::kOpen);
  w.profile = "other";
  D::reply();
  request(A::kOpen);
  w.allowed = false;
  D::reply();
  w.allowed = true;
  request(A::kOpen);
  D::reply(true,"replacement");
  item.web = false;
  request(A::kOpen);
  assert(!D::pending.deliver && w.regular.opened == 0);
  item.web = true;
  request(A::kOpen);
  D::reply();
  assert(w.regular.opened == 1);
  const auto inspect = [&]{w.RecentDownloadAction(true,A::kInspect,7);};
  inspect();
  assert(last == Event::kUnavailable && w.observations == 1 && !D::pending.deliver);
  inspect();
  assert(w.observations == 2 && !D::pending.deliver);
  w.media.identities[5] = "original";
  inspect();
  D::reply();
  assert(last == Event::kInspect && w.observations == 2);
  w.RecentDownloadAction(true,A::kDrag,7);
  D::reply();
  assert(w.offer && w.offer() && w.session.opened == 0);
  w.media.identities[5] = "changed";
  assert(!w.offer());
  w.media.identities[5] = "original";
  ++w.private_key_.generation;
  assert(!w.offer());
  w.RecentDownloadAction(true,A::kOpen,7);
  ++w.private_key_.generation;
  D::reply();
  assert(!w.session.opened);
  w.RecentDownloadAction(true,A::kOpen,7);
  w.media.identities.clear();
  D::reply();
  assert(!w.session.opened);
  w.media.identities[5] = "original";
  w.RecentDownloadAction(true,A::kOpen,7);
  D::reply();
  assert(w.session.opened == 1);
}
"""
        fixture = fixture.replace("ABI", abi).replace("CAN_OPEN", can_open).replace("ACTION", action)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_drag_hover_and_release_dispatch(self):
        gesture = (WINDOWS / "WinUI/DownloadDrag.h").read_text()
        panel = (WINDOWS / "WinUI/DownloadViews.h").read_text()
        index = (WINDOWS.parent / "desktop/chromium/download_index.cc").read_text()
        batch = index[index.index("struct IndexWriteResult") : index.index("class Backend {")]
        tick = panel[panel.index("      if (over_button_ || over_panel_)") : panel.index("    button_.PointerEntered")]
        tick = tick[: tick.index("    });")]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <set>
#include <string>
BATCH
using HWND = int;
constexpr int VK_LBUTTON = 1;
bool down = true;
int GetAsyncKeyState(int){return down ? 0x8000 : 0;}
std::function<void()> next;
struct Button {
  Button get(){return {};}
  operator bool()const{return true;}
  Button DispatcherQueue() const {return {};}
  bool TryEnqueue(std::function<void()> callback){next = callback; return true;}
};
struct DownloadDrag {
  inline static std::weak_ptr<DownloadDrag> active_;
  HWND owner_ = 1;
  Button source_;
  uint64_t epoch_ = 0, ticket_ = 7;
  bool consumed_ = true, handed_off_ = false;
  void* pointer_ = nullptr;
ACTIVE
CLEAR
RESET
};
struct Popup {
  int owner_ = 1;
  bool over_button_ = false, over_panel_ = false;
  bool open_library_requested_ = false, hover_open_ = true;
  int deferred = 0;
  bool IsOpen(){return hover_open_;}
  void ShowHover(){assert(false);}
  void ScheduleHover(){++deferred;}
  void Close(){hover_open_ = false;}
  void tick(){
TICK
  }
};
int main(){
  IndexWriteResult mixed{false, true, false, {"profile:good"}};
  assert(mixed.CommittedForDrag("profile:good"));
  assert(!mixed.CommittedForDrag("profile:missing"));
  Popup popup;
  auto drag = std::make_shared<DownloadDrag>();
  DownloadDrag::active_ = drag;
  popup.tick();
  drag->handed_off_ = true;
  down = false;
  popup.tick();
  assert(popup.deferred == 2 && popup.hover_open_);
  drag->Reset();
  drag->ClearAfterRelease(drag);
  assert(drag->consumed_);
  next();
  assert(!drag->consumed_);
  popup.tick();
  assert(!popup.hover_open_);
  drag->consumed_ = true;
  drag->ClearAfterRelease(drag);
  ++drag->epoch_;
  next();
  assert(drag->consumed_);
}
"""
        for token, signature in (
            ("ACTIVE", "  static bool Active("),
            ("CLEAR", "  void ClearAfterRelease("),
            ("RESET", "  void Reset("),
        ):
            fixture = fixture.replace(token, links_settings_test.method(gesture, signature))
        fixture = fixture.replace("BATCH", batch).replace("TICK", tick)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_drag_forwards_only_owned_capture_motion_and_release(self):
        source = (WINDOWS / "chromium/window.cc").read_text()
        start = source.index("  struct DownloadMotion {")
        motion = source[start : source.index("\n  };", start) + 5]
        fixture = r"""
#include <atomic>
#include <cassert>
#include <cstdint>
#include <string_view>
#include <iterator>
#include <cwchar>
#define CALLBACK
using DWORD = unsigned;
using PTP_CALLBACK_INSTANCE = void*;
using PTP_TIMER = void*;
using WPARAM = uintptr_t;
using HWND = void*;
struct POINT {int x, y;};
enum {VK_LBUTTON = 1, VK_RBUTTON, VK_SHIFT, VK_CONTROL,
      MK_LBUTTON = 1, MK_RBUTTON = 2, MK_SHIFT = 4, MK_CONTROL = 8, WM_MOUSEMOVE = 512};
int first, second, count = 0;
HWND capture = &first;
bool owned = false, held = true;
struct GUITHREADINFO {unsigned cbSize; HWND hwndCapture;};
struct CURSORINFO {unsigned cbSize; POINT ptScreenPos;};
DWORD GetCurrentThreadId(){return 42;}
DWORD GetCurrentProcessId(){return 3;}
bool GetGUIThreadInfo(DWORD id, GUITHREADINFO* info){
  assert(id == 42);info->hwndCapture = capture;return true;
}
DWORD GetWindowThreadProcessId(HWND, DWORD* process){*process = owned ? 3 : 4;return 42;}
int GetClassNameW(HWND, wchar_t* name, int n){
  return static_cast<int>(std::swprintf(name,n,L"CLIPBRDWNDCLASS"));
}
bool GetCursorInfo(CURSORINFO* value){value->ptScreenPos = {155,240};return true;}
int GetAsyncKeyState(int key){return key == VK_LBUTTON && held ? 0x8000 : 0;}
bool ScreenToClient(HWND h,POINT* p){assert(h == capture);p->x -= 10;return true;}
POINT MAKELPARAM(int x,int y){return {x,y};}
bool PostMessageW(HWND h,int message,WPARAM keys,POINT pt){
  assert(h == &first && message == WM_MOUSEMOVE && pt.x == 145 && pt.y == 240);
  assert(keys == (held ? MK_LBUTTON : 0));
  ++count;
  return true;
}
MOTION
int main(){
  DownloadMotion motion;
  auto run = [&]{DownloadMotion::Tick(nullptr, &motion, nullptr);};
  run();
  owned = true;
  motion.updating.test_and_set();
  run();
  motion.updating.clear();
  assert(count == 0);
  run();
  run();
  assert(count == 1);
  capture = &second;
  held = false;
  run();
  assert(count == 1);
  capture = &first;
  run();
  assert(count == 2 && motion.forwarded == 2);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("MOTION", motion))
