"""Run the installed startup, effective-handler and activation code with shell peers."""

import importlib.util
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

CLIENT = Path(__file__).resolve().parents[1]
CHROMIUM = CLIENT / "chromium"
DESKTOP = CLIENT.parent / "desktop/chromium/desktop.cc"


def section(source, start, end):
    first = source.index(start)
    return source[first : source.index(end, first)]


class InstalledBrowserTest(unittest.TestCase):
    def run_peer(self, source, *, nightly=False):
        compiler = shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-installed-") as directory:
            root = Path(directory)
            for name in ("windows.h", "shlwapi.h"):
                (root / name).touch()
            overlay = root / "chromium"
            overlay.mkdir()
            for name in ("installed_browser.h", "installed_browser_path.h"):
                shutil.copyfile(CHROMIUM / name, overlay / name)
            spec = importlib.util.spec_from_file_location("desktop_build", CLIENT.parent / "desktop/build.py")
            builder = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(builder)
            builder.stage_windows_channel(CLIENT, overlay, nightly=not nightly)
            builder.stage_windows_channel(CLIENT, overlay, nightly=nightly)
            test = root / "test.cc"
            test.write_text(source)
            binary = root / "test"
            subprocess.run(
                [compiler, "-std=c++20", "-I", str(root), "-I", str(CLIENT), str(test), "-o", str(binary)], check=True
            )
            subprocess.run([str(binary)], check=True)

    def test_bare_relaunch_registered_profile_identity_and_default_choices(self):
        patch = (CHROMIUM / "installed_browser.patch").read_text()
        after = "\n".join(line[1:] for line in patch.splitlines() if line.startswith((" ", "+")))
        startup = section(after, "  if (!command_line->HasSwitch(switches::kProcessType)", "    rv = RunAvenBrowser(")
        guard = section(after, "bool IsLaunchedFromChromeExe()", "// Returns the full path")
        fast = section(after, "  // The EXE's fast singleton", "  if (!base::PathService::Get")
        harness = r"""
#include <cassert>
#include <cwchar>
#include <map>
#include <string>
#include <vector>
using DWORD = unsigned;
constexpr int TRUE=1, CSTR_EQUAL=2, MAX_PATH=260, S_OK=0, ERROR_NO_ASSOCIATION=1155,
              ASSOCF_IS_PROTOCOL=1, ASSOCSTR_EXECUTABLE=2, CHROME_RESULT_CODE_MISSING_DATA=3;
constexpr int HRESULT_FROM_WIN32(int value){return -value;}
bool FAILED(int code){return code<0;}
std::wstring image=L"C:\\Program Files\\Aven\\AVEN.EXE", http=image, https=image, id;
std::wstring profile=L"C:\\User\\Local\\Aven\\User Data";
bool invalid=false;
int CompareStringOrdinal(const wchar_t* a,int n,const wchar_t* b,int m,int ignore){
  assert(ignore && n==m);
  return (n<0 ? wcscasecmp(a,b) : wcsncasecmp(a,b,n)) ? 1 : CSTR_EQUAL;
}
DWORD GetModuleFileNameW(void*,wchar_t* out,DWORD n){
  assert(image.size()<n);std::wcscpy(out,image.c_str());return image.size();
}
int AssocQueryStringW(int flags,int kind,std::wstring protocol,std::wstring verb,wchar_t* out,DWORD* n){
  assert(flags==ASSOCF_IS_PROTOCOL && kind==ASSOCSTR_EXECUTABLE && verb==L"open");
  const auto& path=protocol==L"http" ? http : https;
  if(path.empty())return HRESULT_FROM_WIN32(ERROR_NO_ASSOCIATION);
  if(path==L"error")return -1;
  assert(path.size()<*n);std::wcscpy(out,path.c_str());return S_OK;
}
int SetCurrentProcessExplicitAppUserModelID(const wchar_t* value){id=value;return S_OK;}
bool GetUserDataDirectoryThunk(wchar_t* out,size_t,wchar_t* bad,size_t,bool*){
  std::wcscpy(out,profile.c_str());if(invalid)bad[0]=L'x';return true;
}
#include "chromium/installed_browser.h"
#include "WinUI/DefaultBrowserStatus.h"
namespace aven { constexpr char kPinnedWinUiSwitch[]="aven-winui-island"; }
namespace switches { constexpr char kProcessType[]="type", kUserDataDir[]="user-data-dir"; }
namespace base {
struct FilePath {
  std::wstring path;
  FilePath BaseName()const{return {path.substr(path.find_last_of(L"\\")+1)};}
  const std::wstring& value()const{return path;}
  bool IsAbsolute()const{return path.starts_with(L"C:\\");}
  FilePath Append(const wchar_t* suffix)const{return {path+L"\\"+suffix};}
};
constexpr int FILE_EXE=1;
struct PathService {
  static bool Get(int,FilePath* path){path->path=image;return !image.empty();}
};
}
namespace chrome { constexpr wchar_t kBrowserProcessExecutableName[]=L"chrome.exe"; }
LAUNCH_GUARD
struct Command {
  std::map<std::string,std::wstring> flags;
  std::vector<std::string> urls;
  bool HasSwitch(std::string key) const {return flags.contains(key);}
  std::wstring GetSwitchValueNative(std::string key) const {return flags.at(key);}
  void RemoveSwitch(std::string key){flags.erase(key);}
  void AppendSwitch(std::string key){assert(flags.emplace(key,L"").second);}
  void AppendSwitchPath(std::string key,base::FilePath path){assert(flags.emplace(key,path.path).second);}
};
namespace install_static {
std::wstring GetEnvironmentString(std::wstring key){assert(key==L"LOCALAPPDATA");return L"C:\\User\\Local";}
}
bool FastRoot(base::FilePath* result){
  constexpr wchar_t kUserDataDirname[]=L"User Data";
FAST_ROOT
  return false;
}
int Launch(Command* command_line,bool headless_mode_handle=false){
STARTUP
    return 1;
  }
  return 0;
}
int main(){
  base::FilePath root;
  assert(FastRoot(&root) && root.path==profile);
  assert(IsLaunchedFromChromeExe());
  Command bare;
  assert(Launch(&bare)==1 && id==L"Quiddance.Aven");
  assert(bare.flags["user-data-dir"]==profile && bare.HasSwitch("aven-desktop-swift"));
  assert(bare.urls.empty());
  Command empty;empty.AppendSwitch("user-data-dir");
  assert(Launch(&empty)==CHROME_RESULT_CODE_MISSING_DATA);
  Command registered=bare;
  registered.flags["user-data-dir"]=L"D:\\Saved Data";
  profile=registered.flags["user-data-dir"];
  registered.urls={"https://example.test/a?x=1&y=2"};
  assert(Launch(&registered)==1 && registered.flags["user-data-dir"]==L"D:\\Saved Data");
  assert(registered.urls.size()==1 && registered.urls.front()=="https://example.test/a?x=1&y=2");
  profile=L"C:\\Policy Profile";
  assert(Launch(&registered)==1 && registered.flags["user-data-dir"]==profile);
  invalid=true;Command broken;assert(Launch(&broken)==CHROME_RESULT_CODE_MISSING_DATA);
  invalid=false;id.clear();
  Command child;child.AppendSwitch("type");assert(!Launch(&child) && child.flags.size()==1 && id.empty());
  Command hidden;assert(!Launch(&hidden,true) && hidden.flags.empty() && id.empty());
  auto status=[] {return std::wstring(aven::winui::DefaultBrowserStatus());};
  assert(status().find(L"is your default")!=std::wstring::npos);
  http=L"C:\\Dev\\chrome.exe";assert(status().starts_with(L"Aven opens HTTPS"));
  https=L"";assert(status().starts_with(L"Choose Aven"));
  http=image;assert(status().starts_with(L"Aven opens HTTP"));
  https=L"error";assert(status().starts_with(L"Could not check"));
  image=L"C:\\Aven.exe\\chrome.exe";
  assert(IsLaunchedFromChromeExe());
  Command dev;assert(!Launch(&dev) && dev.flags.empty() && !FastRoot(&root));
  dev.AppendSwitch("aven-desktop");dev.AppendSwitch("aven-winui-island");
  assert(Launch(&dev)==1 && dev.flags.size()==2 && id.empty());
  image=L"C:\\Aven.exe\\unrelated.exe";assert(!IsLaunchedFromChromeExe());
  image.clear();assert(!IsLaunchedFromChromeExe());
}
"""
        peer = harness.replace("STARTUP", startup).replace("FAST_ROOT", fast).replace("LAUNCH_GUARD", guard)
        self.run_peer(peer)
        nightly = peer.replace(r"Aven\\User Data", r"Aven Nightly\\User Data").replace(
            'L"Quiddance.Aven"', 'L"Quiddance.Aven.Nightly"'
        )
        self.run_peer(nightly, nightly=True)

    def test_first_run_holds_external_links_until_the_primary_is_ready(self):
        desktop = DESKTOP.read_text()
        window = (CHROMIUM / "window.cc").read_text()
        gate = section(window, "  bool PrepareWindowlessExternal()", "  void ShowExternalRegularWindow(")
        primary = section(window, "  void ShowPrimary(", "  void StartPrimaryOwner()")
        primary = primary[: primary.index(" private:")]
        boot = section(desktop, "  void WorkspaceReady(", "  void WindowClosed()")
        queue = section(desktop, "  void QueueExternal(", "  bool IsWindowlessExternalOwner(")
        drain = section(desktop, "  void DrainExternal()", "#endif")
        harness = r"""
#include <cassert>
#include <deque>
#include <functional>
#include <iostream>
#include <memory>
#include <string>
#include <utility>
#include <vector>
#define BUILDFLAG(x) 1
#define LOG(x) std::cerr
namespace chrome {
struct MessageBoxResult {};
template<class... T> void ShowWarningMessageBoxAsync(T...) { assert(false); }
}
namespace base {
template<class T> using OnceCallback = std::function<T>;
template<class T> using WeakPtr = T*;
template<class T> struct Factory { T* ptr; T* GetWeakPtr() { return ptr; } };
template<class F, class P> auto BindOnce(F f, P p) { return std::bind_front(f,p); }
auto UTF8ToUTF16(std::string s) { return s; }
struct CommandLine {
  static CommandLine* ForCurrentProcess() { static CommandLine cmd;return &cmd; }
  bool HasSwitch(const std::string& flag) const { return flag=="island"; }
};
}
using GURL = std::string;
constexpr char kPinnedWinUiSwitch[]="island";
struct Fallback { void ShowPrimary(std::function<void(bool)>) { assert(false); } };
struct Desktop : Fallback {
  bool pending=true, fail_setup=false, loading_full_regular_=false, child=false;
  bool IsRegularChild() const { return child; }
  bool host_=false, renderer_=false, regular_child_ready_=false;
  bool full_regular_ui_=true,pinned_api_=true;
  int opened=0, setups=0;
  struct Traffic {bool open_regular=true,open_glance=true;} traffic;
  Traffic* pinned_traffic_=&traffic;
  std::function<void(bool)> primary_ready_;
  base::Factory<Desktop> weak_{this};
  bool NeedsOnboarding() const { return pending; }
  bool LoadUi() { return true; }
  bool OpenSetup(bool replay) {assert(!replay);++setups;return !fail_setup;}
  void StartPrimaryOwner() { ++opened;std::exchange(primary_ready_,{})(true); }
  void FailPrimaryShow() {assert(false);}
  void RestoreTabs() {}
  int active() {return 1;}
  void FocusRegularTabWhenActive(int) {}
  void ShowStartupPrivateStorageNotice() {}
  struct ExternalLinkRequest {GURL url;bool glance_chord;};
  enum class ExternalLinkProgress {kWaiting,kNeedsRegular,kRefused,kDone};
  std::vector<std::string> delivered;
  static inline std::vector<std::string> glances;
  ExternalLinkProgress TryOpenExternalLink(std::shared_ptr<ExternalLinkRequest> link,bool windowless=false) {
    if (windowless) {
      assert(child && !opened && !setups && link->glance_chord);
      glances.push_back(link->url);
    } else {
      delivered.push_back(link->url);
    }
    return ExternalLinkProgress::kDone;
  }
  void ShowRegularWindowWarning(const char16_t*,const char16_t*) {assert(false);}
GATE
PRIMARY
};
struct DesktopParts {
  bool external_ready_=false,draining_external_=false,primary_closed_=false;
  base::Factory<DesktopParts> weak_{this};
  std::shared_ptr<Desktop> window_=std::make_shared<Desktop>(),windowless_external_;
  struct WeakSource {
    Desktop* ptr=nullptr;
    Desktop* get() const {return ptr;}
    Desktop* operator->() const {return ptr;}
    explicit operator bool() const {return ptr;}
    void operator=(Desktop* value) {ptr=value;}
  };
  struct Queued {WeakSource source;std::shared_ptr<Desktop::ExternalLinkRequest> request;bool assigned=false;};
  std::deque<Queued> external_links_;
  std::vector<int> regular_windows_;
  std::shared_ptr<int> keep_alive_;
  bool ApplicationQuitPending() {return false;}
  bool BeginRegularRestore() {return false;}
  void WindowClosed() {assert(false);}
  auto ExternalWindow() {return primary_closed_ ? nullptr : window_;}
  auto Windows() {return regular_windows_;}
  bool PrepareWindowlessOwner() {
    windowless_external_=std::make_shared<Desktop>();
    windowless_external_->child=true;
    windowless_external_->pending=window_->pending;
    return windowless_external_->PrepareWindowlessExternal();
  }
  void PresentWindowlessOwner() {assert(false);}
  void WakeExternal() {DrainExternal();}
QUEUE
DRAIN
BOOT
};
int main() {
  DesktopParts app;
  app.QueueExternal("https://one.test/",false);
  app.WorkspaceReady("");
  app.QueueExternal("https://two.test/",true);
  auto& browser=*app.window_;
  assert(!app.external_ready_ && browser.setups==1 && !browser.opened && browser.delivered.empty());
  browser.StartPrimaryOwner();
  app.WakeExternal();
  assert(browser.opened==1 && app.external_links_.empty());
  assert((browser.delivered==std::vector<std::string>{"https://one.test/","https://two.test/"}));
  // Browse Without Finishing leaves pending set. Once the regular window
  // closes, a new incoming link still has a retained Glance destination.
  assert(browser.pending);
  app.primary_closed_=true;
  app.QueueExternal("https://retained.test/",true);
  app.WakeExternal();
  assert((Desktop::glances==std::vector<std::string>{"https://retained.test/"}));
  assert(app.external_links_.empty() && browser.setups==1 && browser.opened==1);
  DesktopParts failure;
  failure.window_->fail_setup=true;
  failure.WorkspaceReady("");
  assert(failure.window_->opened==1 && failure.external_ready_);
  DesktopParts legacy;
  legacy.window_->pending=false;
  legacy.WorkspaceReady("");
  assert(!legacy.window_->setups && legacy.window_->opened==1);
}
"""
        self.run_peer(
            harness.replace("GATE", gate.replace(" override", ""))
            .replace(
                "PRIMARY", primary.replace(" override", "").replace("Desktop::ShowPrimary", "Fallback::ShowPrimary")
            )
            .replace("QUEUE", queue)
            .replace("DRAIN", drain)
            .replace("BOOT", boot)
        )

    def test_tour_retirement_releases_only_the_initiating_window(self):
        source = (CHROMIUM / "window.cc").read_text()
        retire = section(source, "  void RetirePresentation()", "  struct PrivateTabContext")
        dismiss = section(source, "  void DismissSetup()", "  SetupPage MoveSetup(")
        harness = r"""
#include <cassert>
#include <memory>
#include <string>
#include <utility>
using HWND=void*;
#include "chromium/onboarding_bridge.h"
using namespace aven;
struct Workspace {
  SetupPage page=SetupPage::kClosed;
  int dismissals=0;
};
struct Window {
  Workspace& shared;
  bool child=false, primary_ready_=false;
  HWND setup_window_=nullptr;
  SetupPage setup_page_=SetupPage::kClosed;
  std::string setup_profile_;
  struct Context {bool retiring=false;};
  std::unique_ptr<Context> primary_context_=std::make_unique<Context>();
  std::unique_ptr<Context> regular_child_context_=std::make_unique<Context>();
  std::unique_ptr<int> pinned_folder_session_,pinned_folder_intent_;
  struct Chooser {
    bool invalidated=false;
    void Invalidate() {invalidated=true;}
  };
  std::unique_ptr<Chooser> passkey_chooser_;
  struct WeakFactory {
    Window* owner;
    Window* GetWeakPtr() const {return owner;}
  } weak_factory_{this};
  struct WebPrompt { uint64_t id() const { return 0; } } web_prompt_;
  void CancelWebPrompt(uint64_t) {}
  void CancelArchiveDecision() {}
  bool IsRegularChild() const {return child;}
  void Replay() {
    assert(!setup_window_ && shared.page==SetupPage::kClosed);
    setup_window_=this;
    shared.page=setup_page_=SetupPage::kSpaces;
  }
  void MoveSetup(SetupAction action,SetupPage expected,bool,bool,const char*,void*,AvenOnboardingVisitor) {
    assert(action==SetupAction::kDismiss && !setup_window_);
    assert(shared.page==expected && expected==SetupPage::kSpaces);
    shared.page=setup_page_=SetupPage::kClosed;
    ++shared.dismissals;
  }
RETIRE
DISMISS
};
int main() {
  for(bool child : {false,true}) {
    Workspace shared;
    Window owner{shared,child}, survivor{shared,!child}, unrelated{shared};
    owner.Replay();
    owner.passkey_chooser_=std::make_unique<Window::Chooser>();
    unrelated.RetirePresentation();
    assert(!owner.passkey_chooser_->invalidated);
    assert(!shared.dismissals && owner.setup_window_);
    owner.RetirePresentation();
    assert(!owner.setup_window_ && shared.dismissals==1);
    assert(owner.passkey_chooser_->invalidated);
    survivor.Replay();
    owner.RetirePresentation(); // OnClosed may retire the same token again.
    assert(shared.dismissals==1 && shared.page==SetupPage::kSpaces);
    survivor.RetirePresentation();
    assert(shared.dismissals==2 && !survivor.setup_window_);
  }
}
"""
        self.run_peer(harness.replace("RETIRE", retire).replace("DISMISS", dismiss))

    def test_live_singleton_filters_and_restores_surviving_owner(self):
        desktop = DESKTOP.read_text()
        owners = section(desktop, "  std::shared_ptr<Desktop> ExternalWindow()", "  void QueueExternal(")
        handle = section(desktop, "bool HandleDesktopExternalCommandLine(", "struct Desktop::WorkspaceSpace")
        route = section(
            desktop,
            "Desktop::ExternalLinkProgress Desktop::TryOpenExternalLink(",
            "bool Desktop::CanStartWindowlessExternal()",
        )
        foreground = section(route, "  if (!target.glance) {", "  if (!target.glance && active_space_id_")
        window = (CHROMIUM / "window.cc").read_text()
        activate = section(window, "  bool CanActivateExternalWindow()", "  bool CanReceiveExternalLinks()")
        harness = r"""
#include <cassert>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>
#define BUILDFLAG(x) 1
constexpr int VK_CONTROL=1,VK_MENU=2,SW_RESTORE=9;
int GetKeyState(int){return 0;}
using HWND=int;
HWND popup=0, foreground=0;
bool iconic=false, retiring=false, quitting=false;
bool IsWindowVisible(HWND h){return h!=0;}
bool IsWindowEnabled(HWND h){return h!=0;}
bool IsIconic(HWND){return iconic;}
void ShowWindow(HWND,int how){assert(how==SW_RESTORE);iconic=false;}
HWND GetLastActivePopup(HWND h){return popup?popup:h;}
HWND GetForegroundWindow(){return foreground;}
void SetForegroundWindow(HWND h){foreground=h;}
bool ApplicationQuitPending(){return quitting;}
struct GURL {
  std::string url;
  bool is_valid()const{return !url.empty();}
  bool SchemeIsHTTPOrHTTPS()const{return url.starts_with("https://")||url.starts_with("http://");}
};
namespace base {
struct FilePath {std::string path;auto AsUTF8Unsafe() const {return path;}};
struct CommandLine {
  std::vector<std::string> args;
  std::set<std::string> flags;
  auto GetArgs()const{return args;}
  bool HasSwitch(std::string key)const{return flags.contains(key);}
  static CommandLine* ForCurrentProcess(){static CommandLine cold{{},{"aven-desktop"}};return &cold;}
};
}
struct Desktop {
  HWND host_=1;
  bool parked_=false,primary_ready_=false,regular_child_ready_=false,pinned_close_queued_=false;
  bool pinned_retire_failed_=false,active=false,published=true;
  bool IsPinnedRegularOwner()const{return true;}
  bool WindowClosePending()const{return false;}
  bool OwnsExternalActivation()const{return active;}
  struct Weak {bool GetWeakPtr()const{return !retiring;}} weak_factory_;
ACTIVATE
  enum class ExternalLinkProgress { kWaiting, kReady };
  struct Request {bool activation_requested=false;};
  struct Destination {bool glance=false;};
  struct Wake {int* count; explicit operator bool()const{return true;} void Run(){++*count;}};
  bool draft=false;
  int wakes=0;
  bool CanReceiveExternalLinks()const{return !draft;}
  bool CanTraversePageFocus()const{return true;}
  bool CanSwitchSpace()const{return true;}
  bool RegularWindowHasForeground()const{return !iconic && foreground==host_;}
  Wake ExternalLinkWake(){return {&wakes};}
  ExternalLinkProgress Route(Destination target, Request* request){
FOREGROUND
    return ExternalLinkProgress::kReady;
  }
};
struct Parts {
  bool external_ready_=true;
  std::vector<std::shared_ptr<Desktop>> windows;
  std::vector<std::string> urls;
  auto Windows()const{return windows;}
  std::shared_ptr<Desktop> RetainRegisteredWindow(Desktop* owner)const{
    for(auto window:windows) if(window.get()==owner && owner->published)return window;
    return {};
  }
OWNERS
  void QueueExternal(GURL url,bool chord){assert(!chord);urls.push_back(url.url);}
};
struct State {bool enabled=true;Parts* parts=nullptr;std::vector<std::pair<GURL,bool>> early_links;};
State& Activation(){static State state;return state;}
HANDLE
int main(){
  Parts parts;
  auto a=std::make_shared<Desktop>(),b=std::make_shared<Desktop>();
  b->host_=2;b->active=true;parts.windows={a,b};Activation().parts=&parts;
  assert(HandleDesktopExternalCommandLine(*base::CommandLine::ForCurrentProcess()) && !foreground);
  iconic=true;
  assert(HandleDesktopExternalCommandLine({}) && foreground==2 && !iconic);
  b->pinned_close_queued_=true;
  assert(HandleDesktopExternalCommandLine({}) && foreground==1);
  b->pinned_close_queued_=false;b->published=false;popup=8;
  assert(HandleDesktopExternalCommandLine({}) && foreground==8 && parts.urls.empty());
  popup=foreground=0;
  assert(HandleDesktopExternalCommandLine({{"file:///unsafe", "https://a.test/", "http://b.test/"}}));
  assert(!foreground && parts.urls.size()==2 && parts.urls.front()=="https://a.test/");
  assert(HandleDesktopExternalCommandLine({{},{"headless"}}) && !foreground);
  quitting=true;assert(HandleDesktopExternalCommandLine({}) && !foreground);
  quitting=false;parts.external_ready_=false;
  assert(HandleDesktopExternalCommandLine({}) && !foreground);
  using Progress=Desktop::ExternalLinkProgress;
  Desktop::Request request;
  iconic=true;
  assert(a->Route({true},&request)==Progress::kReady && iconic && !foreground);
  a->draft=true;
  assert(a->Route({false},&request)==Progress::kWaiting && iconic && !foreground);
  a->draft=false;
  assert(a->Route({false},&request)==Progress::kWaiting && !iconic && foreground==1 && a->wakes==1);
  assert(a->Route({false},&request)==Progress::kReady && a->wakes==1);
  foreground=0;
  assert(a->Route({false},&request)==Progress::kWaiting && a->wakes==1 && !foreground);
}
"""
        self.run_peer(
            harness.replace("ACTIVATE", activate.replace(" override", ""))
            .replace("FOREGROUND", foreground)
            .replace("OWNERS", owners)
            .replace("HANDLE", handle)
        )


if __name__ == "__main__":
    unittest.main()
