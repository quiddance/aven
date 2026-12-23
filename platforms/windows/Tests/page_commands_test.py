"""Exercise Windows dispatch against controlled chooser, clipboard and page owners."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test

NATIVE = Path(__file__).resolve().parents[1] / "chromium"


class PageCommandTests(unittest.TestCase):
    def test_chooser_rechecks_focus_window_and_selection_on_return(self):
        native = (NATIVE / "open_file.h").read_text()
        picker = (
            native[: native.index("static HRESULT ChooseLocalFile(")] + native[native.index("void PickLocalFile(") :]
        )
        fixture = r"""
#include <cassert>
#include <functional>
#include <optional>
#include <string>
struct ShortcutRouteKey {
  int scope, window, context;
  bool operator==(const ShortcutRouteKey&) const = default;
};
namespace base { struct FilePath {}; }
using HRESULT = int;
constexpr int ERROR_CANCELLED = -1, E_INVALIDARG = -2;
bool SUCCEEDED(int result) { return result >= 0; }
int HRESULT_FROM_WIN32(int code) { return code; }
enum class PinnedToastSymbol { kPage };
struct Window {
  ShortcutRouteKey route{0, 1, 2};
  int host_ = 1, foreground = 1, shown = 0, opened = 0, errors = 0;
  bool enabled = true, closing = false, detached = false;
  bool pinned_close_queued_ = false, pinned_quick_view_surface_ = false;
  bool command_open_ = false, pinned_library_ = false;
  bool pinned_permission_ = false, pinned_password_ = false;
  bool pinned_page_action_target_ = false, pinned_recent_ = false;
  struct {bool open=false;} native_spaces_;
  struct {
    bool alive = true;
    struct Weak { const bool* live; explicit operator bool() const { return *live; } };
    Weak GetWeakPtr() const { return {&alive}; }
  } weak_factory_;
  std::string selected = "tab", space_id = "work";
  auto CurrentShortcutRoute() const { return std::optional(route); }
  auto ShortcutSelected(ShortcutRouteKey) const { return selected; }
  const auto& Sidebar() const { return *this; }
  bool IsPinnedRegularOwner() const { return true; }
  bool IsDetachedWindow() const { return detached; }
  bool ApplicationQuitPending() const { return false; }
  bool WindowClosePending() const { return closing; }
  bool CanTraversePageFocus() const { return true; }
  int GetForegroundWindow() const { return foreground; }
  bool IsWindowEnabled(int) const { return enabled; }
  int PresentationContext() const { return route.context; }
  std::function<void(int,int,const wchar_t*,PinnedToastSymbol)> show_pinned_toast_ =
      [this](int, int, const wchar_t*, PinnedToastSymbol) { ++errors; };
  std::function<HRESULT(Window&)> interact = [](Window&) { return 0; };
  HRESULT ChooseLocalFile(int owner, base::FilePath&) {
    assert(owner == host_ && file_picker_open_);
    ++shown;
    return interact(*this);
  }
  bool OpenPickedFile(const base::FilePath&, std::string space, std::string profile) {
    assert(space == "work" && profile == "profile" && !file_picker_open_);
    ++opened;
    return true;
  }
  PICKER
  void Open() { PickLocalFile(route, "tab", "work", "profile"); }
};
int main() {
  Window regular;
  regular.interact = [](auto& w) { w.Open(); return 0; };
  regular.Open();
  assert(regular.shown == 1 && regular.opened == 1 && !regular.errors);
  Window cancelled;
  cancelled.interact = [](auto&) { return ERROR_CANCELLED; };
  cancelled.Open();
  assert(cancelled.shown == 1 && !cancelled.opened && !cancelled.errors && !cancelled.file_picker_open_);
  cancelled.interact = [](auto&) { return E_INVALIDARG; };
  cancelled.Open();
  assert(cancelled.shown == 2 && !cancelled.opened && cancelled.errors == 1);
  auto reject = [](auto change) {
    Window before;
    change(before);
    before.Open();
    assert(!before.shown && !before.opened);
    Window during;
    during.interact = [&](auto& w) { change(w); return 0; };
    during.Open();
    assert(during.shown == 1 && !during.opened && !during.errors);
  };
  reject([](auto& w){ w.foreground = 3; });
  reject([](auto& w){ w.detached = true; });
  reject([](auto& w){ w.closing = true; });
  reject([](auto& w){ w.enabled = false; });
  reject([](auto& w){ w.route.scope = 1; });
  reject([](auto& w){ w.route.window = 7; });
  reject([](auto& w){ w.selected = "other"; });
  reject([](auto& w){ w.space_id = "other"; });
  reject([](auto& w){ w.command_open_ = true; });
  reject([](auto& w){ w.pinned_permission_ = true; });
  reject([](auto& w){ w.pinned_library_ = true; });
  Window owner;
  owner.interact = [](auto& w) { ++w.route.context; return 0; };
  owner.Open();
  assert(!owner.opened && !owner.errors);
  owner.interact = [](auto& w) { w.weak_factory_.alive = false; return 0; };
  owner.Open();
  assert(!owner.opened && !owner.errors);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("PICKER", picker))

    def test_links_and_menu_share_reject_replacement_documents(self):
        source = (NATIVE / "shortcut_native.h").read_text()
        share = source[source.index('  if (*kind == "sharePage"') : source.index('  if (*kind == "pasteAsTab"')]
        copy = source[source.index('  if (*kind == "copyFormattedLink"') : source.index('  if (*kind == "tabAction"')]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
using GURL = std::string;
struct Route { int scope; bool operator==(const Route&) const = default; };
enum class PageAction { kShare };
enum class PinnedToastSymbol { kLink };
namespace base {
bool EqualsCaseInsensitiveASCII(std::string a, std::string b) { return a==b; }
auto UTF8ToUTF16(std::string text) { return text; }
}
namespace ui {
std::string clipboard;
enum class ClipboardBuffer { kCopyPaste };
struct ScopedClipboardWriter {
  explicit ScopedClipboardWriter(ClipboardBuffer) {}
  void WriteText(std::string text) { clipboard = text; }
};
}
struct Page {
  bool otr=false;
  Page* GetBrowserContext(){return this;}
  bool IsOffTheRecord(){return otr;}
};
struct Target {
  std::shared_ptr<Page> page;
  GURL url;
  int entry;
  bool operator==(const Target&) const = default;
};
struct Owner {
  std::shared_ptr<Page> page = std::make_shared<Page>();
  std::string url = "https://example.test/1", selected = "source";
  std::optional<Target> live = Target{page, url, 1};
  struct Tools { unsigned token; std::optional<Target> target; } toolbar_tools_{7,live};
  struct Document {
    int original=5;
    int AsRenderFrameHostIfValid(){return original;}
  } document;
  bool weak = true;
  int frame=5,host_=12,shares=0,barriers=0,notices=0,private_notices=0;
  int flags=16, library=-1;
  Route current{0};
  auto CurrentShortcutRoute(){return current;}
  auto CurrentPrivatePageActionTarget(){return live;}
  auto CurrentPinnedPanelTarget(){return live;}
  bool SamePinnedPageActionTarget(const Target& a,const Target& b){return a==b;}
  void CommitPageTool(Target source,PageAction,int host,bool priv,int){
    assert(!priv && host==host_ && source==*live);
    ++shares;
  }
  const std::string* FindString(const char*){return &url;}
  void MarkNativePrivateClipboard(){++barriers;}
  int PresentationContext(){return 3;}
  std::function<void(int,int,const wchar_t*,PinnedToastSymbol)> show_pinned_toast_ =
      [this](int,int,const wchar_t*,PinnedToastSymbol){++notices;};
  void perform_ui(Route owner,const char*) {assert(owner.scope==1);++private_notices;}
  bool Run(std::string command,unsigned share_token=0) {
    const std::string action = command=="sharePage" ? "sharePage" : "copyFormattedLink";
    const std::string label="formatted", tab="source";
    const auto *kind=&action,*value=&label,*id=&tab;
    auto *plan=this,*ui=this;
    const auto key=current;
    ACTUAL
    return false;
  }
};
int main(){
  Owner menu;
  assert(menu.Run("sharePage",7) && menu.shares==1);
  ++menu.toolbar_tools_.token;
  assert(!menu.Run("sharePage",7));
  ++menu.live->entry;
  assert(!menu.Run("sharePage",8));
  assert(menu.Run("sharePage") && menu.shares==2);
  menu.current.scope=1;
  assert(!menu.Run("sharePage") && menu.shares==2);
  auto refuse=[](auto change){
    Owner o;
    change(o);
    assert(!o.Run("copyMarkdown") && !o.Run("copyQuote") && !o.Run("sharePage"));
    assert(ui::clipboard.empty() && !o.shares && !o.notices && !o.private_notices);
  };
  refuse([](auto& o){o.live.reset();});
  refuse([](auto& o){o.live->page=std::make_shared<Page>();});
  refuse([](auto& o){o.selected="other";});
  refuse([](auto& o){++o.frame;});
  refuse([](auto& o){o.live->url+="#changed";});
  Owner normal;
  assert(normal.Run("copyMarkdown") && ui::clipboard=="formatted");
  assert(normal.notices==1 && !normal.private_notices && !normal.barriers);
  Owner incognito;
  incognito.current.scope=1;
  assert(!incognito.Run("copyQuote"));
  incognito.page->otr=true;
  assert(incognito.Run("copyQuote") && incognito.private_notices==1);
  assert(incognito.barriers==2 && !incognito.notices);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", share + copy))

    def test_regular_private_and_glance_require_current_output_document(self):
        actions = (NATIVE / "shortcut_page_actions.h").read_text()
        check = actions[
            actions.index("inline bool IsCurrentOutputDocument(") : actions.index("inline bool CanExportPage")
        ]
        fixture = r"""
#include <cassert>
namespace content {
struct WebContents {
  bool frame = true, pending = false, error = false;
  int visible = 1;
  WebContents* GetPrimaryMainFrame() { return frame ? this : nullptr; }
  WebContents& GetController() { return *this; }
  bool IsErrorDocument() const { return error; }
  bool GetPendingEntry() const { return pending; }
  int GetVisibleURL() const { return visible; }
  int GetLastCommittedURL() const { return 1; }
};
}
ACTUAL
int main() {
  content::WebContents page;
  assert(IsCurrentOutputDocument(page));
  page.pending = true;
  assert(!IsCurrentOutputDocument(page));
  page.pending = false;
  page.error = true;
  assert(!IsCurrentOutputDocument(page));
  page.error = false;
  page.visible = 2;
  assert(!IsCurrentOutputDocument(page));
  page.visible = 1;
  page.frame = false;
  assert(!IsCurrentOutputDocument(page));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", check))
