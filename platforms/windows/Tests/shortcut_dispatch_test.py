"""Compile the actual scoped dispatch loop against controlled admission peers.

This checks dispatch ordering, scope, IME, repeat and legacy-alias behavior. It
is not a Windows message-pump, Chromium page effect or WinUI admission test.
"""

import os
import shutil
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

from platforms.windows.Tests.glance_links_test import method
from platforms.windows.Tests.shortcut_keys_test import WINDOWS_PEER

ROOT = Path(__file__).resolve().parents[3]


class ShortcutDispatchTest(unittest.TestCase):
    def test_pin_reset_keeps_browser_shortcuts_out_of_the_sheet(self):
        native = ROOT / "platforms/windows/chromium"
        window = (native / "window.cc").read_text()
        shortcuts = (native / "shortcut_native.h").read_text()
        pre = window.index("  bool PreTranslate(const MSG& message) {")
        translate = window[window.index("    if (message.message == WM_KEYDOWN && host_", pre) :]
        translate = translate[: translate.index("    if (message.message == WM_KEYDOWN ||")]
        run = shortcuts[shortcuts.index("bool RunBrowserShortcut(") :]
        guard = run[run.index("  if (WebsiteFullscreen::ExitCommand(") : run.index("  const bool editor_popup")]
        keyboard = window[window.index("\n  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(") :]
        keyboard = keyboard[keyboard.index("    if (") : keyboard.index("    if (page && page == active()")]
        self.compile_run(
            r"""
#include <cassert>
#include <memory>
#include <string_view>
enum { WM_KEYDOWN=256, WM_KEYFIRST=256, WM_KEYLAST=265,
       WM_MOUSEFIRST=512, WM_MOUSELAST=526, VK_ESCAPE=27, VK_LEFT=37, VK_DOWN=40, VK_F11=122, GA_ROOTOWNER=3 };
using HWND=int;
struct MSG { HWND hwnd; int message, wParam; bool ctrl=false; };
HWND GetForegroundWindow(){return 1;}
HWND GetAncestor(HWND,int){return 1;}
enum class LibrarySection { kFolios, kArchive };
constexpr int VK_CONTROL = 17, VK_SHIFT = 16, VK_OEM_PLUS = 187, WM_SYSKEYDOWN = 260, kFolioClaimsShortcut = 0x8269;
bool shifted=false;
int SendMessageW(HWND target,int message,int key,int unused) {
  assert(target==5 && message==kFolioClaimsShortcut && !unused);
  return key=='G' || key=='K';
}
HWND focus = 0;
bool control = false;
HWND GetFocus(){return focus;}
HWND GetParent(HWND h){return h==6 ? 5 : 1;}
HWND GetPropW(HWND h, std::wstring_view name){return h==5 && name==L"Aven.FolioCanvas" ? h : 0;}
int GetKeyState(int key){return (key==VK_CONTROL && control) || (key==VK_SHIFT && shifted) ? 0x8000 : 0;}
bool IsChild(HWND parent,HWND child){return parent==1 ? child>1 : parent==2 && child==3;}
bool IsWindowEnabled(HWND){return true;}
namespace views { HWND HWNDForWidget(int* widget){return *widget;} }
struct LocalFormSession { static bool IsPresenting(auto&){return false;} };
enum class Result { HANDLED, NOT_HANDLED };
struct Window {
  struct Key { int scope; };
  struct WebsiteFullscreen {
    static inline bool active=false;
    static bool ExitCommand(Key key,std::string_view command){
      if(!active || key.scope!=0 || command!="fullscreen")return false;
      active=false;
      return true;
    }
    bool HandleEscape(int page,int event){
      return page==3 && event==VK_ESCAPE && ExitCommand({0},"fullscreen");
    }
  } website_fullscreen_;
  struct { int pin_prompt=1,pin_reset=1; } native_spaces_;
  bool folio_tabs_visible_=false;
  struct Library { LibrarySection section=LibrarySection::kFolios; } *pinned_library_=nullptr;
  int resized=0;
  Window* ExtensionViewport(bool priv){return priv ? nullptr : this;}
  bool HandleResizeKey(MSG message){assert(message.wParam==VK_LEFT); ++resized;return true;}
  struct { bool id(){return false;} } web_prompt_;
  struct { bool pending=false; bool drawsNothing(){return pending;} } output;
  Window* capture_=nullptr;
  Window* reader_=this;
  bool showing=true,command_open_=false,pinned_page_action_target_=false,archive_confirmation_=false;
  HWND host_=1;
  std::shared_ptr<int> renderer_=std::make_shared<int>(2);
  enum class CaptureEvent { kDismiss };
  bool ApplicationQuitPending(){return false;}
  bool OwnsPinnedLibraryForeground(){return true;}
  bool full=false;
  bool full_page() const {return full;}
  int canceled=0,dismissed=0;
  void EndDeveloperCapture(void*,bool restore){assert(restore==!full);++canceled;capture_=nullptr;}
  void PresentCapture(CaptureEvent event){assert(event==CaptureEvent::kDismiss);++dismissed;}
  void ExitReader(){assert(false);}
  bool CancelTabWindowDragForEscape(MSG){return false;}
  Window* PresentationContext(){return this;}
  bool (*prompt_key_)(HWND,int)=[](HWND hwnd,int key){return hwnd==1 && key==VK_ESCAPE;};
  int sheet=0,browser=0;
  bool (*pinned_pretranslate_)(Window*,HWND,HWND,const MSG*)=
    [](Window* window, HWND, HWND, const MSG* message){
      ++window->sheet;
      return message->wParam==13 || message->wParam==9;
    };
  bool PreTranslate(MSG message){
    TRANSLATE
    ++browser;
    return true;
  }
  bool Admit(Key key,std::string_view command="newTab") {
GUARD
    return true;
  }
  Result Renderer(int page=3,int event=VK_F11){
    KEYBOARD
    return Result::NOT_HANDLED;
  }
};
int main(){
  Window w;
  for(auto event : {MSG{4,WM_KEYDOWN,VK_F11},MSG{4,WM_KEYDOWN,'W',true},MSG{4,WM_KEYDOWN,'T',true}}){
    assert(!w.PreTranslate(event)); // XAML declined. The browser never sees it.
    event.hwnd=3;
    assert(w.PreTranslate(event));  // Renderer child input is consumed.
  }
  assert(w.sheet==3 && !w.browser && w.Renderer()==Result::HANDLED);
  assert(w.PreTranslate({4,WM_KEYDOWN,9}) && w.PreTranslate({4,WM_KEYDOWN,13}));
  assert(w.PreTranslate({3,WM_KEYDOWN,VK_ESCAPE}));
  assert(w.sheet==5 && !w.browser && !w.Admit({0}) && w.Admit({1}));
  assert(!w.Admit({0},"fullscreen")); // F11 cannot start browser fullscreen under the sheet.
  assert(w.PreTranslate({3,WM_KEYDOWN,VK_LEFT}) && !w.resized);
  w.native_spaces_.pin_prompt=0;
  assert(!w.Admit({0})); // Page consent is still outstanding.
  w.website_fullscreen_.active=true;
  assert(!w.Admit({0},"resetSpacePins") && w.website_fullscreen_.active);
  assert(w.Admit({0},"fullscreen") && !w.website_fullscreen_.active);
  w.native_spaces_.pin_reset=0;
  assert(w.PreTranslate({2,WM_KEYDOWN,VK_LEFT}) && w.resized==1 && !w.browser);
  assert(w.Admit({0}) && w.Renderer()==Result::NOT_HANDLED);
  w.website_fullscreen_.active=true;
  assert(w.Renderer(4,VK_ESCAPE)==Result::NOT_HANDLED && w.website_fullscreen_.active);
  assert(w.Renderer(3,VK_ESCAPE)==Result::HANDLED && !w.website_fullscreen_.active);
  assert(w.Renderer(3,VK_ESCAPE)==Result::NOT_HANDLED);
  assert(w.PreTranslate({4,WM_KEYDOWN,VK_F11}) && w.browser==1);
  // Once fullscreen and the sheet are gone, Escape belongs to a live camera.
  w.prompt_key_=nullptr;
  w.capture_=&w;
  assert(w.PreTranslate({3,WM_KEYDOWN,VK_ESCAPE}) && w.dismissed==1 && !w.canceled);
  w.output.pending=true;
  assert(w.PreTranslate({3,WM_KEYDOWN,VK_ESCAPE}) && w.canceled==1 && w.browser==1);
  w.capture_=&w;
  w.full=true;
  assert(w.PreTranslate({3,WM_KEYDOWN,VK_ESCAPE}) && w.canceled==2 && w.browser==1);
  Window::Library library;
  w.pinned_library_=&library;
  for(focus=5; focus<=6; ++focus) {
    control=false;
    assert(!w.PreTranslate({focus,WM_KEYDOWN,VK_LEFT}) && w.resized==1);
    control=true;
    assert(!w.PreTranslate({focus,WM_KEYDOWN,'Z'}));
    assert(w.PreTranslate({focus,WM_KEYDOWN,'T'}));
    assert(w.PreTranslate({focus,WM_KEYDOWN,'G'}) == (focus==6));
    assert(w.PreTranslate({focus,WM_KEYDOWN,'K'}) == (focus==6));
    assert(w.PreTranslate({focus,WM_SYSKEYDOWN,'K'}) == (focus==6));
    shifted=true;
    assert(w.PreTranslate({focus,WM_KEYDOWN,VK_OEM_PLUS}) == (focus==5));
    shifted=false;
  }
  focus=5;
  library.section=LibrarySection::kArchive;
  assert(w.PreTranslate({focus,WM_KEYDOWN,VK_LEFT}) && w.resized==2);
}
""".replace("TRANSLATE", translate)
            .replace("GUARD", textwrap.indent(guard, "  "))
            .replace("KEYBOARD", keyboard)
        )

    def test_space_pin_reset_rechecks_space_and_returns_only_the_original_renderer(self):
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        dispatch = method(source, '  if (*kind == "resetPins"')
        restore = method(source, "base::OnceClosure CaptureSpacePinResetFocus(")
        self.compile_run(
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
using HWND = int;
HWND focus = 3;
bool capture = false;
HWND GetFocus() { return focus; }
bool GetCapture() { return capture; }
namespace base {
template<class T> using WeakPtr = std::shared_ptr<T>;
using OnceClosure = std::function<void()>;
auto DoNothing(){return []{};}
template<class F, class... Args>
auto BindOnce(F f, Args... args) { return std::bind(f,args...); }
struct Check { std::function<bool()> run; bool Run(){return run();} };
template<class F, class... Args>
Check BindRepeating(F f, Args... args) { return {std::bind(f,args...)}; }
bool EqualsCaseInsensitiveASCII(std::string a,std::string b){return a==b;}
}
namespace content {
struct WebContents {
  int document = 1;
  bool pending = false;
  auto& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
};
}
namespace views { HWND HWNDForWidget(int* widget){return *widget;} }
struct ShortcutRouteKey { int scope; bool operator==(const ShortcutRouteKey&)const=default; };
struct PinnedRendererFocusTarget { HWND hwnd; int document; };
struct WindowsWindow : std::enable_shared_from_this<WindowsWindow> {
  auto GetWeakPtr(){return shared_from_this();}
  WindowsWindow& weak_factory_ = *this;
  bool can_use_page_history_=true, split_layout_=false, accessible=true;
  int pinned_split_input_=0, prompts=0, splits=0;
  std::string space_id="work";
  auto& Sidebar(){return *this;}
  bool ConfirmResetSpacePins(const std::string& space){
    assert(space=="work");++prompts;return true;
  }
  bool Run(ShortcutRouteKey key,const std::string& command,const std::string& expected){
    std::string plan="resetPins";
    const auto* kind=&plan;
    const auto* id=&expected;
    bool weak=true;
    DISPATCH
    return false;
  }
  ShortcutRouteKey route{0};
  auto RegularApplicationQuitSource(){return ShortcutRouteKey{0};}
  auto CurrentShortcutRoute(){return std::optional(route);}
  std::shared_ptr<int> renderer_=std::make_shared<int>(2);
  std::shared_ptr<content::WebContents> active=std::make_shared<content::WebContents>();
  auto ShortcutPage(ShortcutRouteKey){return accessible?active:nullptr;}
  bool ShortcutPageHasFocus(ShortcutRouteKey,auto&){return focus==3;}
  auto CapturePinnedRendererFocusTarget(auto& page, HWND viewport, HWND hwnd){
    assert(viewport==2 && hwnd==3);
    return std::optional(PinnedRendererFocusTarget{hwnd,page.document});
  }
  bool MatchesPinnedRendererFocusTarget(const auto& target,auto& page,HWND viewport){
    return target.document==page.document && *renderer_==viewport;
  }
  bool IsRegularChild(){return false;}
  void FocusPinnedSplitAfterCommand(){++splits;}
  base::Check queued;
  void QueuePinnedPageFocus(auto&,auto,auto,auto,bool,bool,base::Check check){
    queued=std::move(check);
  }
  RESTORE
};
int main(){
  auto owner=std::make_shared<WindowsWindow>();
  assert(!owner->Run({1},"resetSpacePins","work"));
  assert(!owner->Run({0},"resetPin","work"));
  assert(!owner->Run({0},"resetSpacePins","other") && !owner->prompts);
  assert(owner->Run({0},"resetSpacePins","work") && owner->prompts==1);
  auto dismiss=[&]{
    auto reply=owner->CaptureSpacePinResetFocus();
    focus=1;
    reply();
  };
  focus=1;dismiss();assert(!owner->queued.run);
  focus=3;auto stale=owner->CaptureSpacePinResetFocus();
  owner->active->document++;stale();assert(!owner->queued.run);
  focus=3;dismiss();assert(owner->queued.Run());
  for (bool* blocked : {&capture,&owner->active->pending}) {
    *blocked=true;assert(!owner->queued.Run());*blocked=false;
  }
  owner->route.scope=1;assert(!owner->queued.Run());owner->route.scope=0;
  owner->accessible=false;assert(!owner->queued.Run());owner->accessible=true;
  focus=3;assert(owner->queued.Run());
  owner->pinned_split_input_++;assert(!owner->queued.Run());
  owner->queued={};
  owner->split_layout_=true;dismiss();assert(owner->splits==1);
  focus=3;auto replaced=owner->CaptureSpacePinResetFocus();
  owner->active=std::make_shared<content::WebContents>();
  replaced();assert(owner->splits==1);
}
""".replace("DISPATCH", dispatch).replace("RESTORE", restore)
        )

    def test_replace_pin_rechecks_selection_destination_and_eligibility(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("bool ReplaceSelectedPin(")
        methods = source[start : source.index("bool RunBrowserShortcut(", start)]
        harness = r"""
#include <algorithm>
#include <cassert>
#include <optional>
#include <string>
#include <vector>

using GURL = std::u16string;
enum { AVEN_WORKSPACE_SELECTED = 1, AVEN_WORKSPACE_REPLACE_PINNED_URL = 1024,
       AVEN_SPACES_REPLACE_PINNED_URL = 10 };
struct SpacesManagerSnapshot {
  struct Row {std::string id; unsigned flags; GURL url;};
  struct Column {std::string id; unsigned flags; std::vector<Row> rows;};
  std::vector<Column> columns;
};
struct Host {
  bool accessible=true, current=true;
  int saves=0, updates=0;
  std::string space_id="work";
  SpacesManagerSnapshot state;
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  Host& Sidebar(){return *this;}
  auto ReadSpacesManager(){return std::optional(state);}
  bool IsWorkspaceSpaceAccessible(const std::string&){return accessible;}
  bool CanUseManagerPage(const SpacesManagerSnapshot::Row&){return current;}
  void ShowRegularWindowWarning(const char16_t*,const std::u16string&){assert(false);}
  void Update(){++updates;}
  std::pair<std::string,std::u16string> ApplySpacesManager(const SpacesManagerSnapshot&,int op,
      const std::string& space,const std::string& tab,const std::string&,const std::u16string&){
    assert(space=="work" && tab=="selected" && op==AVEN_SPACES_REPLACE_PINNED_URL);
    ++saves;
    return {};
  }
METHODS
};
int main(){
  Host host;
  const GURL address=u"https://example.test/new?q=1#part";
  constexpr int allowed=AVEN_WORKSPACE_SELECTED|AVEN_WORKSPACE_REPLACE_PINNED_URL;
  host.state.columns.push_back({"work",0,{{"selected",allowed,address}}});
  auto& column=host.state.columns.front();
  auto replace=[&]{return host.ReplaceSelectedPin("selected",address);};
  assert(!host.ReplaceSelectedPin("selected",u"https://example.test/old"));
  column.flags=16;assert(!replace());
  column.flags=0;host.accessible=false;assert(!replace());
  host.accessible=true;
  column.rows.front().flags=AVEN_WORKSPACE_SELECTED;
  assert(!replace());
  column.rows.front().flags=AVEN_WORKSPACE_REPLACE_PINNED_URL;
  assert(!replace() && !host.saves);
  column.rows.front().flags=allowed;
  host.current=false;assert(!replace() && !host.saves);
  host.current=true;assert(replace() && host.saves==1 && host.updates==1);
}
""".replace("METHODS", methods)
        with tempfile.TemporaryDirectory(prefix="aven-tab-actions-") as temporary:
            exe = str(Path(temporary) / "test")
            subprocess.run(
                [
                    compiler,
                    "-std=c++23",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-x",
                    "c++",
                    "-",
                    "-o",
                    exe,
                ],
                input=harness,
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True)

    def test_paste_as_tab_rechecks_owner_and_document_after_clipboard_read(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("void FinishPasteAsNewTab(")
        method = source[start : source.index("\n}", start) + 2]
        harness = r"""
#include <cassert>
#include <optional>
#include <string>
#include <string_view>
namespace base {
constexpr int TRIM_ALL=0;
std::u16string_view TrimWhitespace(std::u16string_view s,int) {
  const auto start=s.find_first_not_of(u" \t\r\n");
  return start==s.npos ? std::u16string_view{} : s.substr(start, s.find_last_not_of(u" \t\r\n")-start+1);
}
}
namespace ui {
using ClipboardSequenceNumberToken=int;
enum class ClipboardBuffer {kCopyPaste};
struct Clipboard {
  static Clipboard* GetForCurrentThread(){static Clipboard c;return &c;}
  int GetSequenceNumber(ClipboardBuffer){return 10;}
};
}
namespace content {struct WeakDocumentPtr {int AsRenderFrameHostIfValid() const{return 12;}};}
struct ShortcutRouteKey {int scope, generation; bool operator==(const ShortcutRouteKey&) const=default;};
struct Owner {
  ShortcutRouteKey route{0,1};
  int frame=12, regular=0, incognito=0;
  std::string selected="one", space_id="desk";
  bool command_open_=false, pinned_library_=false, open=false, allowed=true, change=false;
  Owner *private_page_=this, *private_media_=this, *pinned_settings_shortcut_icon_=this;
  struct Weak {bool GetWeakPtr(){return true;}} weak_factory_;
  bool ApplicationQuitPending(){return false;}
  ShortcutRouteKey CurrentShortcutRoute(){return route;}
  bool can_route(ShortcutRouteKey,const char*){return allowed;}
  std::string ShortcutSelected(ShortcutRouteKey){return selected;}
  Owner& Sidebar(){return *this;}
  bool ShortcutCommandOpen(){return command_open_;}
  Owner* ShortcutPage(ShortcutRouteKey){return selected.empty()?nullptr:this;}
  bool pending=false;
  Owner& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  int GetPrimaryMainFrame(){return frame;}
  void PasteAsNewTab(std::u16string_view text){assert(text==u"query");++incognito;}
  struct URL {bool is_valid() const{return true;} bool SchemeIsHTTPOrHTTPS() const{return true;}};
  struct Result {URL url;};
  Result Resolve(std::u16string_view text,bool fresh){
    assert(fresh && text==u"query");if(change)++frame;return {};
  }
  void Submit(URL,bool fresh){assert(fresh);++regular;}
  METHOD
};
int main(){
  const auto run=[](Owner& o,int seq=10,std::u16string text=u" query "){
    o.FinishPasteAsNewTab({0,1},"one","desk",{},seq,text);
  };
  Owner o;
  run(o,10,std::u16string(32769,u'z'));run(o,9);run(o,10,u"   ");run(o,10,std::u16string(u"x\0y",3));
  o.route.generation=2;run(o);
  o.route={0,1};o.selected="two";run(o);
  o.selected="one";o.space_id="other";run(o);
  o.space_id="desk";o.command_open_=true;run(o);
  o.command_open_=false;o.pinned_library_=true;run(o);
  o.pinned_library_=false;o.allowed=false;run(o);
  o.allowed=true;o.pending=true;run(o);o.pending=false;
  o.frame=13;run(o);
  o.frame=12;o.change=true;run(o);
  assert(!o.regular && !o.incognito);
  o.change=false;o.frame=12;run(o);
  assert(o.regular==1 && !o.incognito);
  o.route={1,1};run(o);
  o.FinishPasteAsNewTab(o.route,"one","",{},10,u"query");
  assert(o.regular==1 && o.incognito==1);
}
""".replace("METHOD", method)
        with tempfile.TemporaryDirectory(prefix="aven-paste-tab-") as temporary:
            folder = Path(temporary)
            test = folder / "test.cc"
            test.write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++23",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    str(test),
                    "-o",
                    str(folder / "test"),
                ],
                check=True,
            )
            subprocess.run([str(folder / "test")], check=True)

    def test_scoped_effective_binding_ime_repeat_refusal_and_default_retirement(self):
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("static bool IsQuickViewTabShortcut(")
        helper = source[start : source.index("\n}", start) + 2]
        start = source.index("std::optional<ShortcutRouteKey> EditorPopupShortcutRoute(")
        popup = source[start : source.index("\n}", start) + 2]
        dispatch = source[source.index("static bool IsBrowserShortcutEditing(") :]
        native = (ROOT / "platforms/windows/chromium/devtools_native.h").read_text()
        start = native.index("std::optional<DevToolsWindow*> FocusedDockedTools(")
        focused = native[start : native.index("\n}", start) + 2]
        method = "\n".join((helper, popup, focused, dispatch))
        peer = (
            WINDOWS_PEER
            + r"""
using HWND=void*;
constexpr unsigned WM_KEYDOWN=256,WM_SYSKEYDOWN=260,WM_KILLFOCUS=8,WM_ACTIVATE=6,
WM_IME_STARTCOMPOSITION=269,WM_IME_ENDCOMPOSITION=270,WA_INACTIVE=0;
inline unsigned LOWORD(uintptr_t value){return value&65535;}
inline bool IsChild(HWND parent,HWND child){return parent&&child==reinterpret_cast<HWND>(3);}
struct CHROME_MSG {MSG input;};
inline MSG* ChromeToWindowsType(CHROME_MSG* native){return &native->input;}
"""
        )
        harness = r"""
#include <memory>
#include <ranges>
#include <optional>
#include <string>
#include <vector>
#include "ACTUAL_KEYS"
namespace windows=aven::windows;
namespace base {inline std::u16string UTF8ToUTF16(const std::string& text){return {text.begin(),text.end()};}}
struct Route {
  HWND window=reinterpret_cast<HWND>(1), parent=nullptr;
  void* context=nullptr;
  int generation=0;
  int32_t scope=0;
  bool operator==(const Route&)const=default;
};
using ShortcutRouteKey = Route;
bool enabled=true,foreground=true;
bool IsWindowEnabled(HWND){return enabled;}
HWND GetForegroundWindow(){return foreground ? reinterpret_cast<HWND>(1) : nullptr;}
constexpr int GA_ROOTOWNER=3;
HWND focus = reinterpret_cast<HWND>(5), root_owner = reinterpret_cast<HWND>(1);
HWND GetFocus(){return focus;}
HWND GetAncestor(HWND, int mode){assert(mode==GA_ROOTOWNER);return root_owner;}
struct Binding {std::string command,key;uint64_t modifiers;};
namespace content {
struct RenderWidgetHostViewBase {
  HWND endpoint=reinterpret_cast<HWND>(5);
  HWND AccessibilityGetAcceleratedWidget(){return endpoint;}
};
}
struct DevToolsWindow;
struct Page : std::vector<std::string> {
  int profile=1;
  DevToolsWindow* inspector=nullptr;
  content::RenderWidgetHostViewBase view;
  auto* GetRenderWidgetHostView(){return &view;}
  int GetBrowserContext(){return profile;}
};
struct WebsiteFullscreen {
  static inline std::optional<Route> owner;
  static inline Page* document=nullptr;
  static bool IsCurrent(Route route,Page* page=nullptr){
    return owner==route && (!page || page==document);
  }
};
struct DevToolsWindow {
  Page* frontend;
  static DevToolsWindow* GetInstanceForInspectedWebContents(Page* page){return page->inspector;}
  bool IsDocked(){return true;}
  Page* GetDevToolsWebContents(){return frontend;}
};
struct WebView {
  Page* page;
  Page* web_contents(){return page;}
  bool IsDrawn(){return true;}
};
namespace views { HWND HWNDForWidget(int*){return reinterpret_cast<HWND>(1);} }
namespace aven::windows {
inline bool PerformShortcutPageAction(Page& frontend, const std::string& command) {
  frontend.push_back(command); return true;
}
}
class WindowsWindow {
 public:
  Page frontend,page,other;
  DevToolsWindow inspector{&frontend};
  WebView dock{nullptr},web{&page};
  struct Pane {WebView* tools;WebView* web;} panes_[1]{{&dock,&web}};
  std::unique_ptr<int> renderer_=std::make_unique<int>();
  bool available=true,accessible=true,inspectable=true,selected=true;
  bool DeveloperActionsAvailable()const{return available;}
  bool IsWorkspacePageAccessible(Page*)const{return accessible;}
  bool CanInspectPinnedPage(Page*)const{return inspectable;}
  bool IsRendererFocusChild(HWND child,HWND owner)const{return child==focus&&owner==host_;}
  const Page* active()const{return selected ? &page : &other;}
  void CloseDockedTools(DevToolsWindow* tools){assert(tools==&inspector);dock.page=nullptr;}
  std::shared_ptr<int> life=std::make_shared<int>(0);
  struct Weak {std::weak_ptr<int> life;explicit operator bool()const{return !life.expired();}};
  struct Factory {WindowsWindow* owner;Weak GetWeakPtr(){return {owner->life};}} weak_factory_{this};
  bool pinned_recent_=false,shortcut_composing_=false,composition=false,admitted=true,retire=false;
  std::optional<Route> route=Route{};
  HWND host_=reinterpret_cast<HWND>(1);
  bool command_presentation_bound_=false, visible=true;
  struct { uint64_t ticket()const{return 17;} } command_presentation_;
  WindowsWindow* command_presentation_api_=this;
  int version=4, activations=0;
  bool CanUseCommandPresentation()const{return command_presentation_bound_;}
  bool frequent_shortcut(HWND window,void* context,uint64_t ticket,uint32_t key,bool repeat){
    assert(window==host_ && context==this && ticket==17);
    if (!visible || key!='1')return false;
    if (!repeat)++activations;
    return true;
  }
  bool shortcut_regular_bound_=true, pinned_space_editor_bound_=true;
  WindowsWindow* pinned_settings_shortcut_icon_=this;
  bool IsPinnedRegularOwner()const{return true;}
  void* PinnedSettingsContext(){return this;}
  bool can_route(Route input,std::string_view command)const{
    if (!input.parent && dock.page) return admitted;
    return input.window==host_ && input.parent==focus && input.context==this &&
           command=="nextSpace" && admitted;
  }
  std::vector<Binding> effective{{"reload","k",aven::windows::kShortcutControl}},
      defaults{{"reload","r",aven::windows::kShortcutControl}};
  std::vector<int32_t> scopes;
  std::vector<std::string> effects;
  uint64_t generation=1;
  bool rebind=false, native=false;
  uint64_t ShortcutGeneration()const{return generation;}
  std::optional<Route> CurrentShortcutRoute(){return route;}
  bool RecentTabsComposition(bool)const{return composition;}
  std::optional<std::vector<Binding>> BrowserShortcuts(int32_t scope){
    scopes.push_back(scope);if(retire){life.reset();return std::nullopt;}
    if(rebind)++generation;
    return scope<4?effective:defaults;
  }
  static bool MatchesDesktopShortcut(const std::u16string& key,uint64_t modifiers,const MSG& message){
    return aven::windows::ShortcutVirtualKey(key,modifiers)==message.wParam&&
        aven::windows::ShortcutModifiers()==modifiers;
  }
  bool quitting=false,archive_confirmation_=false,focused=true;
  struct { bool pin_reset=false; } native_spaces_;
  bool ApplicationQuitPending()const{return quitting;}
  struct PageRef {
    Page* page;
    explicit operator bool()const{return page;}
    Page* get()const{return page;}
    Page& operator*()const{return *page;}
  };
  PageRef ShortcutPage(Route key){
    assert(key==route);return {accessible ? &page : nullptr};
  }
  bool ShortcutPageHasFocus(Route key,Page& target)const{
    return focused && key==route && &target==&page;
  }
  int library=-1, flags=0;
  bool editor_popup=false, preview=true;
  std::vector<std::string> previews;
  bool perform_ui(Route key,const char* command){
    assert(key==route);
    if(preview)previews.push_back(command);
    return preview;
  }
  bool RunBrowserShortcut(Route key,const std::string& command,uint64_t token,const MSG* input){
    assert(token==0);native=input!=nullptr;
    if(!admitted)return false;
    auto* ui=this;
    DOWNLOADS_ROUTE
    effects.push_back(command);return true;
  }
ACTUAL_METHOD
};
MSG key(unsigned code,unsigned message=WM_KEYDOWN,intptr_t flags=0){return {code,flags,message,reinterpret_cast<HWND>(1)};}
int main(){
  WindowsWindow owner;keyboard[VK_CONTROL]=0x80;
  {
    WindowsWindow bar;
    // Use the peer's non-Latin layout to exercise the number-row positions.
    russian=true;
    bar.command_presentation_bound_=true;
    bar.effective={{"reload","1",aven::windows::kShortcutControl}};
    bar.defaults={{"firstTab","1",aven::windows::kShortcutControl}};
    assert(bar.PreTranslateBrowserShortcut(key('1'))&&bar.activations==1&&bar.effects.empty());
    assert(bar.PreTranslateBrowserShortcut(key('1',WM_KEYDOWN,1L<<30))&&bar.activations==1);
    bar.shortcut_composing_=true;
    assert(!bar.PreTranslateBrowserShortcut(key('1'))&&bar.activations==1);
    bar.shortcut_composing_=false;
    assert(!bar.PreTranslateBrowserShortcut(key('2'))&&bar.activations==1);
    bar.visible=false;
    assert(bar.PreTranslateBrowserShortcut(key('1'))&&bar.effects.back()=="reload"&&bar.activations==1);
    bar.visible=true;
    bar.effective.clear();
    assert(bar.PreTranslateBrowserShortcut(key('1'))&&bar.activations==2);
    bar.version=3;
    assert(bar.PreTranslateBrowserShortcut(key('1'))&&bar.activations==2);
    russian=false;
  }
  for(int scope:{0,1}){
    WindowsWindow downloads;
    downloads.route->scope=scope;
    downloads.library=0;
    downloads.defaults={{"printPage","p",aven::windows::kShortcutControl}};
    for(const auto* name:{"zoomIn","zoomOut","resetZoom","printPage","savePage"}){
      downloads.effective={{name,"k",aven::windows::kShortcutControl}};
      auto count=downloads.previews.size();
      assert(downloads.PreTranslateBrowserShortcut(key('P')) && downloads.previews.size()==count);
      assert(downloads.PreTranslateBrowserShortcut(key('K')));
      assert(downloads.previews.size()==count+1 && downloads.previews.back()==name);
      downloads.preview=false;
      assert(downloads.PreTranslateBrowserShortcut(key('K')));
      downloads.preview=true;
      downloads.flags=1;
      assert(downloads.PreTranslateBrowserShortcut(key('K')));
      downloads.flags=0;
      assert(downloads.previews.size()==count+1 && downloads.effects.empty());
    }
    downloads.library=-1;
    assert(downloads.PreTranslateBrowserShortcut(key('K')) && downloads.effects.back()=="savePage");
    WindowsWindow site;
    site.route->scope=scope;
    site.route->generation=scope;
    site.admitted=false; // Normal WinUI actions are blocked by the fullscreen cue.
    WebsiteFullscreen::owner=site.route;
    WebsiteFullscreen::document=&site.page;
    site.defaults={{"paste","v",aven::windows::kShortcutControl}};
    for(const auto* command:{"copy","cut","selectAll","undo","redo","pasteMatchingStyle","paste"}){
      site.effective={{command,"k",aven::windows::kShortcutControl}};
      const auto count=site.page.size();
      assert(site.PreTranslateBrowserShortcut(key('K')));
      assert(site.PreTranslateBrowserShortcut(CHROME_MSG{key('K')}));
      assert(site.page.size()==count+2 && site.page[count]==command && site.page.back()==command);
    }
    const auto before_reset=site.page.size();
    site.native_spaces_.pin_reset=true;
    assert(site.PreTranslateBrowserShortcut(key('K')));
    assert(site.page.size()==before_reset+(scope==1)); // A regular pin reset does not block private editing.
    site.native_spaces_.pin_reset=false;
    const auto count=site.page.size();
    assert(site.PreTranslateBrowserShortcut(key('V'))); // Old alias stays retired.
    site.composition=true;
    assert(!site.PreTranslateBrowserShortcut(key('K')));
    site.composition=false;
    for(bool* gate:{&site.focused,&site.accessible,&enabled,&foreground,&site.quitting,&site.archive_confirmation_}){
      *gate=!*gate;
      assert(site.PreTranslateBrowserShortcut(key('K')));
      *gate=!*gate;
    }
    WebsiteFullscreen::document=&site.other;
    assert(site.PreTranslateBrowserShortcut(key('K')));
    WebsiteFullscreen::document=&site.page;
    ++WebsiteFullscreen::owner->generation;
    assert(site.PreTranslateBrowserShortcut(key('K')));
    assert(site.page.size()==count && site.other.empty() && site.effects.empty() && site.frontend.empty());
    WebsiteFullscreen::owner.reset();
    WebsiteFullscreen::document=nullptr;
  }
  WindowsWindow inspector;
  inspector.dock.page=&inspector.frontend;
  inspector.page.inspector=&inspector.inspector;
  inspector.effective={{"paste","k",aven::windows::kShortcutControl},{"closeTab","w",aven::windows::kShortcutControl}};
  const auto blocked = [&] {
    assert(inspector.PreTranslateBrowserShortcut(key('K')));
    assert(inspector.PreTranslateBrowserShortcut(key('W')));
    assert(inspector.dock.page && inspector.frontend.empty() && inspector.effects.empty());
  };
  for (bool* gate : {&inspector.available,&inspector.selected,&inspector.accessible,&inspector.inspectable}) {
    *gate=false;blocked();*gate=true;
  }
  inspector.frontend.profile=2;blocked();inspector.frontend.profile=1;
  inspector.page.inspector=nullptr;blocked();inspector.page.inspector=&inspector.inspector;
  inspector.inspector.frontend=&inspector.other;blocked();inspector.inspector.frontend=&inspector.frontend;
  inspector.effective={{"paste","k",aven::windows::kShortcutControl}};
  inspector.defaults={{"paste","v",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('V')) && inspector.frontend.empty());
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30)));
  inspector.admitted=false;
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.frontend==std::vector<std::string>{"paste"} && inspector.effects.empty());
  inspector.admitted=true;
  inspector.effective={{"find","f",aven::windows::kShortcutControl}};
  assert(!inspector.PreTranslateBrowserShortcut(key('F')));
  inspector.effective={{"closeTab","w",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('W',WM_KEYDOWN,1L<<30)) && inspector.dock.page);
  assert(inspector.PreTranslateBrowserShortcut(key('W')) && !inspector.dock.page && inspector.effects.empty());
  inspector.effective={{"paste","k",aven::windows::kShortcutControl}};
  assert(inspector.PreTranslateBrowserShortcut(key('K')));
  assert(inspector.frontend.size()==1 && inspector.effects==std::vector<std::string>{"paste"});
  WindowsWindow renderer;
  assert(renderer.PreTranslateBrowserShortcut(CHROME_MSG{key('K')}) && !renderer.native);
  assert(renderer.effects==std::vector<std::string>{"reload"});
  renderer.rebind=true;
  assert(!renderer.PreTranslateBrowserShortcut(key('K')) && renderer.effects.size()==1);
  renderer.rebind=false;renderer.effective.clear();
  assert(renderer.PreTranslateBrowserShortcut(key('R')) && renderer.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects==std::vector<std::string>{"reload"});
  assert(owner.native);
  assert(owner.PreTranslateBrowserShortcut(key('R'))&&owner.effects.size()==1);
  assert(!owner.PreTranslateBrowserShortcut(key('Q'))&&owner.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.size()==1);
  owner.effective={{"resetSpacePins","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="resetSpacePins");
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.size()==2);
  owner.effective={{"copy","c",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('C',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="copy");
  owner.effective={{"zoomIn","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="zoomIn");
  owner.route->scope=1;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=4;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==0);
  russian=true;
  for (int scope : {0,1}) {
    owner.route->scope=scope;
    owner.effective={{"reader","k",aven::windows::kShortcutControl}};
    owner.admitted=false;
    assert(!owner.PreTranslateBrowserShortcut(key('K')));
    owner.admitted=true;
    assert(owner.PreTranslateBrowserShortcut(key('K')) && owner.effects.back()=="reader");
    const auto opened=owner.effects.size();
    assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30)) && owner.effects.size()==opened);
    owner.effective={{"find","k",aven::windows::kShortcutControl},{"addSplit","f",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="find"&&owner.scopes.back()==scope);
    assert(owner.PreTranslateBrowserShortcut(key('F'))&&owner.effects.back()=="addSplit");
    owner.effective={{"copy","c",aven::windows::kShortcutControl},{"paste","v",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('C'))&&owner.effects.back()=="copy");
    assert(owner.PreTranslateBrowserShortcut(key('V'))&&owner.effects.back()=="paste");
  }
  russian=false;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
  const auto count=owner.effects.size();owner.admitted=false;
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  owner.admitted=true;owner.composition=true;
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);owner.composition=false;
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_IME_STARTCOMPOSITION))&&owner.shortcut_composing_);
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_KILLFOCUS))&&!owner.shortcut_composing_);
  assert(owner.PreTranslateBrowserShortcut(key('K')));
  keyboard[VK_RMENU]=0x80;assert(!owner.PreTranslateBrowserShortcut(key('K')));keyboard[VK_RMENU]=0;
  owner.pinned_recent_=true;assert(!owner.PreTranslateBrowserShortcut(key('K')));owner.pinned_recent_=false;
  WindowsWindow popup;
  auto input=key('K');input.hwnd=focus;
  assert(!popup.PreTranslateBrowserShortcut(input));  // Reload stays with the popup.
  popup.effective={{"nextSpace","k",aven::windows::kShortcutControl}};
  assert(popup.PreTranslateBrowserShortcut(input) && popup.native && popup.effects.size()==1);
  assert(!popup.PreTranslateBrowserShortcut(CHROME_MSG{input}));
  popup.route.reset();
  assert(popup.PreTranslateBrowserShortcut(input) && popup.effects.size()==2);
  popup.admitted=false;
  assert(!popup.PreTranslateBrowserShortcut(input));
  popup.admitted=true;
  root_owner=reinterpret_cast<HWND>(9);
  assert(!popup.PreTranslateBrowserShortcut(input));
  root_owner=popup.host_;
  popup.pinned_space_editor_bound_=false;
  assert(!popup.PreTranslateBrowserShortcut(input) && popup.effects.size()==2);
  auto sibling=key('K');sibling.hwnd=reinterpret_cast<HWND>(9);
  assert(!owner.PreTranslateBrowserShortcut(sibling));
  owner.route->scope=7;owner.effective={{"quit","k",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  owner.defaults={{"quit","q",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="quit"&&owner.scopes.back()==0);
  assert(!owner.PreTranslateBrowserShortcut(key('R'))); // Other QV commands retain their existing controller route.
  assert(owner.PreTranslateBrowserShortcut(key('Q'))); // Retire only Quit's superseded default.
  owner.effective.push_back({"nextTab","t",aven::windows::kShortcutControl});
  assert(owner.PreTranslateBrowserShortcut(key('T'))&&owner.effects.back()=="nextTab");
  owner.route->scope=6;
  assert(!owner.PreTranslateBrowserShortcut(key('T')));
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=0;keyboard[VK_CONTROL]=0;
  owner.effective={{"dismissFeature","\x1b",0}};
  owner.defaults=owner.effective;owner.admitted=false;
  assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE))); // Native menu/dialog owns cancellation.
  owner.admitted=true;assert(owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  owner.effective.clear();assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  keyboard[VK_CONTROL]=0x80;
  owner.route.reset();assert(!owner.PreTranslateBrowserShortcut(key('K')));
  WindowsWindow retired;retired.retire=true;
  assert(!retired.PreTranslateBrowserShortcut(key('K'))&&retired.effects.empty());
}
""".replace("ACTUAL_KEYS", str(ROOT / "platforms/windows/chromium/shortcut_keys.h")).replace("ACTUAL_METHOD", method)
        route = source[source.index("if (library == 0 &&") :]
        harness = harness.replace("DOWNLOADS_ROUTE", route[: route.index("\n  }") + 4])
        self.compile_run(harness, peer)

    def test_regular_and_private_split_shortcut_mapping(self):
        native = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        private = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
        mapping = private[
            private.index("inline constexpr std::array<PinnedSplitAction") : private.index(
                "inline bool PinnedPrivatePage::ObserveSplit("
            )
        ]
        dispatch = native[
            native.index("bool RunBrowserSplitShortcut(") : native.index("static bool IsQuickViewTabShortcut(")
        ]
        harness = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

enum class PinnedSplitAction { kAddPane, kMoveLeft, kMoveRight, kMoveUp, kMoveDown, kRotate, kDetach };
using Action = PinnedSplitAction;
struct PinnedPrivatePage {
  struct Tab { std::string AsLowercaseString() const { return "private"; } };
  PinnedPrivatePage* tabs_ = this;
  std::optional<Tab> selected_id() { return Tab{}; }
  bool SplitAvailable() { return true; }
  bool GetCapture() { return false; }
  bool RecentTabsComposition() { return composing; }
  bool composing = false;
  std::optional<Action> action;
  int PrepareSplitAction(const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitSplitAction(int token) { return token == 1; }
  bool RunSplitShortcut(int32_t);
};
ACTUAL_MAPPING
struct ShortcutRouteKey { int scope; };
struct Window {
  PinnedPrivatePage* private_page_;
  std::optional<Action> action;
  int host_ = 1;
  struct State { std::string selected_tab_id = "regular"; };
  State Sidebar() { return {}; }
  bool CanRunPinnedSplit() { return true; }
  bool OpenSplitCommand() { action = Action::kAddPane; return true; }
  int PreparePinnedSplit(int, const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitPinnedSplit(int, int token) { return token == 1; }
  ACTUAL_DISPATCH
};
int main() {
  PinnedPrivatePage page;
  Window owner{&page, {}};
  struct Case { const char* name; Action expected; };
  for (auto [name, expected] : {
      Case{"addSplit", Action::kAddPane}, Case{"moveSplitLeft", Action::kMoveLeft},
      Case{"moveSplitRight", Action::kMoveRight}, Case{"moveSplitUp", Action::kMoveUp},
      Case{"moveSplitDown", Action::kMoveDown}, Case{"rotateSplits", Action::kRotate},
      Case{"closeSplit", Action::kDetach}}) {
    assert(owner.RunBrowserSplitShortcut({0}, name));
    assert(owner.action == expected && !page.action);
    owner.action.reset();
    assert(owner.RunBrowserSplitShortcut({1}, name));
    assert(!owner.action && page.action == expected);
    page.action.reset();
  }
  assert(!page.RunSplitShortcut(-1) && !page.RunSplitShortcut(7));
  page.composing = true;
  assert(!owner.RunBrowserSplitShortcut({1}, "rotateSplits"));
  assert(!owner.RunBrowserSplitShortcut({0}, "unknown"));
  assert(!owner.RunBrowserSplitShortcut({7}, "closeSplit"));
  assert(!owner.action && !page.action);
}
""".replace("ACTUAL_MAPPING", mapping).replace("ACTUAL_DISPATCH", dispatch)
        self.compile_run(harness)

    def compile_run(self, harness: str, peer: str = "") -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-shortcut-dispatch-") as temporary:
            folder = Path(temporary)
            (folder / "windows.h").write_text(peer)
            (folder / "test.cc").write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(folder),
                    str(folder / "test.cc"),
                    "-o",
                    str(folder / "test"),
                ],
                check=True,
            )
            subprocess.run([str(folder / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
