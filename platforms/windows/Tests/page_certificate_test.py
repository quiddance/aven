"""Exercise the actual certificate selector against stale navigation/document state."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source: Path | None = None) -> None:
    source = source or ROOT / "platforms/windows/chromium/window.cc"
    native = source.read_text()
    method = body(native, "static scoped_refptr<net::X509Certificate> PinnedPageCertificate(")
    address = body(native, "bool IsAddressInsecure(content::WebContents* page) const")
    refresh = body(native, "void RefreshPrivateAddresses()")
    eligible = body(native, "static bool EligiblePageActionURL(")
    same = body(native, "static bool SamePinnedPageActionTarget(")
    commit = body(native, "void CommitPageTool(")
    single = body(native, "std::optional<PinnedPageActionTarget> CurrentPinnedPageActionTarget(")
    harness = (
        r"""
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <vector>
struct PrivatePage {
  int refreshes = 0;
  void Refresh() { ++refreshes; }
};
struct WindowsWindow {
  PrivatePage* private_page_ = nullptr;
  std::vector<std::shared_ptr<WindowsWindow>> owners;
  auto RegularWindowOwners() const { return owners; }
  REFRESH
};
template<class T> using scoped_refptr = std::shared_ptr<T>;
namespace net { struct X509Certificate {}; }
struct URL {
  std::string value = "https://one.test";
  bool SchemeIs(const char* scheme) const { return value.starts_with(std::string(scheme) + ":"); }
  bool operator==(const URL&) const = default;
  bool is_valid() const { return !value.empty(); }
  bool SchemeIsFile() const { return SchemeIs("file"); }
  bool has_host() const { return !value.starts_with("file:///"); }
  bool has_username() const { return value.find('@') != std::string::npos; }
  bool IsSameOriginWith(const URL& other) const { return *this == other; }
  const auto& spec() const { return value; }
  bool has_password() const { return false; }
  bool SchemeIsHTTPOrHTTPS() const { return SchemeIs("https") || SchemeIs("http"); }
};
struct SSL { bool initialized = true; scoped_refptr<net::X509Certificate> certificate = std::make_shared<net::X509Certificate>(); };
struct Entry {
  int id = 1; URL url; SSL ssl;
  int GetUniqueID() const { return id; }
  const URL& GetURL() const { return url; }
  SSL& GetSSL() { return ssl; }
};
struct Navigation {
  Entry* committed = nullptr; Entry* visible = nullptr; Entry* pending = nullptr;
  bool reload = false;
  auto GetLastCommittedEntry() { return committed; }
  auto GetVisibleEntry() { return visible; }
  auto GetPendingEntry() { return pending; }
  bool NeedsReload() { return reload; }
};
struct Page {
  Navigation navigation;
  bool live = true, error = false, crashed = false, destroying = false;
  URL frame_url, visible_url, origin;
  std::string command;
  auto GetTitle() { return "Title"; }
  const URL& GetLastCommittedOrigin() const { return origin; }
  auto& GetController() { return navigation; }
  bool IsBeingDestroyed() const { return destroying; }
  bool IsCrashed() const { return crashed; }
  Page* GetPrimaryMainFrame() { return this; }
  bool IsRenderFrameLive() const { return live; }
  bool IsErrorDocument() const { return error; }
  const URL& GetLastCommittedURL() const { return frame_url; }
  const URL& GetVisibleURL() const { return visible_url; }
};
using GURL = URL;
namespace content { using WebContents = Page; using RenderFrameHost = Page; }
enum { AVEN_PAGE_SECURITY_WARNING = 2, AVEN_PAGE_SECURITY_DANGEROUS = 3 };
struct Owner {
  struct Presentation { bool insecure = true; } verdict;
  mutable int queries = 0;
  int security = 0;
  int PageActionSecurity(Page*) const { return security; }
  const Presentation* PresentPageActions(const URL&, int, double) const {
    ++queries;
    return &verdict;
  }
  ADDRESS
};
struct WeakPage {
  Page* value;
  Page* get() const { return value; }
  explicit operator bool() const { return value; }
  Page& operator*() const { return *value; }
};
struct Document { int live = 1; int AsRenderFrameHostIfValid() const { return live; } };
struct PinnedPageActionTarget {
  WeakPage page; Document document; int entry_id = 1; URL url; int viewport = 5;
};
ACTUAL
ELIGIBLE
SAME
using HWND = int;
struct PrivateWindowKey { int window=2, generation=1; bool operator==(const PrivateWindowKey&) const=default; };
enum class PageAction { kSave, kPrint, kShare, kSiteSettings, kReload };
enum class PinnedToastSymbol { kLink };
namespace windows {
bool PerformShortcutPageAction(Page& page, const char* command) { page.command=command; return true; }
}
namespace base {
auto UTF8ToWide(std::string value) { return value; }
auto UTF16ToWide(std::string value) { return value; }
}
struct ToolOwner {
  struct Factory { bool GetWeakPtr() { return true; } } weak_factory_;
  struct ShareService {
    std::string shared;
    bool Share(std::string url, std::string) { shared=url; return true; }
  } share;
  struct { ShareService* share; } native_spaces_{&share};
  struct Options { bool site_settings, blocking, can_save, can_print, can_share; };
  struct Tools { Options display; std::string settings="settings"; };
  std::optional<PinnedPageActionTarget> selected;
  bool pinned_permission_=false, pinned_password_=false, pinned_page_action_target_=false;
  bool private_page_action_target_=false, captured=false, enabled=true, quitting=false;
  bool exports=true;
  HWND host_=1, foreground=1;
  PrivateWindowKey private_key_;
  std::string catalog;
  auto CurrentPrivatePageActionTarget() { return selected; }
  bool split_layout_=false;
  auto CurrentPinnedPanelTarget() const { return selected; }
  SINGLE
  Tools ReadPageTools(const PinnedPageActionTarget&, bool otr) {
    return {{!otr,!otr,exports,exports,!otr}};
  }
  bool IsWindowEnabled(HWND) { return enabled; }
  bool ApplicationQuitPending() { return quitting; }
  bool GetCapture() { return captured; }
  int GetForegroundWindow() { return foreground; }
  bool (*can_use_page_history_)(HWND) = [](HWND){return true;};
  void (*show_pinned_toast_)(HWND,int,const wchar_t*,PinnedToastSymbol) = nullptr;
  int CaptureCatalogOrigin() { return 1; }
  int PresentationContext() { return 1; }
  void DispatchCatalogAction(std::string input, int) { catalog=input; }
  void ReloadPinnedSelectedPage(Page* page) { page->command="reload"; }
  COMMIT
};
void CheckTools() {
  Page first, second;
  PinnedPageActionTarget target{{&first}};
  for (int i=0; i!=14; ++i) {
    ToolOwner owner;
    owner.selected=target;
    assert(owner.CurrentPinnedPageActionTarget());
    owner.split_layout_=true;
    assert(!owner.CurrentPinnedPageActionTarget());
    if (i==1) owner.selected.reset();
    if (i==2) owner.selected->page.value=&second;
    if (i==3) owner.selected->document.live=2;
    if (i==4) owner.selected->url.value="http://one.test";
    if (i==5) ++owner.selected->entry_id;
    if (i==6) ++owner.selected->viewport;
    if (i==7) owner.captured=true;
    if (i==8) owner.enabled=false;
    if (i==9) owner.foreground=2;
    if (i==10) owner.pinned_permission_=true;
    if (i==11) owner.pinned_page_action_target_=true;
    if (i==12) owner.exports=false;
    if (i==13) owner.quitting=true;
    owner.CommitPageTool(target,PageAction::kSave,1,false,{});
    assert(first.command==(i==0 ? "savePage" : "") && second.command.empty());
    first.command.clear();
  }
  ToolOwner owner;
  owner.selected=target;
  owner.CommitPageTool(target,PageAction::kShare,1,false,{});
  assert(owner.share.shared==target.url.spec());
  owner.CommitPageTool(target,PageAction::kSiteSettings,1,false,{});
  assert(owner.catalog=="settings");
  owner.share.shared.clear();
  owner.catalog.clear();
  owner.foreground=2;
  owner.CommitPageTool(target,PageAction::kShare,2,true,{});
  owner.CommitPageTool(target,PageAction::kSiteSettings,2,true,{});
  assert(owner.share.shared.empty() && owner.catalog.empty());
  owner.CommitPageTool(target,PageAction::kPrint,2,true,{2,2});
  assert(first.command.empty());
  owner.CommitPageTool(target,PageAction::kPrint,2,true,{});
  assert(first.command=="printPage");
  target.document.live=0;
  assert(!SamePinnedPageActionTarget(target,target));
  for (const auto* url : {"https://one.test","http://one.test","file:///private",
                          "chrome://settings","file://server/a","https://u@one.test","data:text/plain"}) {
    first.frame_url=first.visible_url=first.origin=URL{url};
    const auto& value=first.frame_url;
    bool web=value.SchemeIsHTTPOrHTTPS() && !value.has_username();
    bool info=value.SchemeIs("chrome") || (value.SchemeIsFile() && !value.has_host());
    assert(EligiblePageActionURL(value,first,first,false)==web);
    assert(EligiblePageActionURL(value,first,first,true)==(web || info));
    first.visible_url.value="https://other.test";
    assert(!EligiblePageActionURL(value,first,first,true));
  }
}
int main() {
  CheckTools();
  WindowsWindow settings;
  PrivatePage private_page;
  auto other = std::make_shared<WindowsWindow>();
  other->private_page_ = &private_page;
  settings.owners = {nullptr, std::make_shared<WindowsWindow>(), other};
  settings.RefreshPrivateAddresses();
  assert(private_page.refreshes == 1);
  other->private_page_ = nullptr;
  settings.RefreshPrivateAddresses();
  assert(private_page.refreshes == 1);
  for (int scenario = 0; scenario != 11; ++scenario) {
    Owner owner; Entry entry, other; Page page{{&entry, &entry}};
    if (scenario == 1) page.navigation.pending = &other;
    if (scenario == 2) page.navigation.visible = &other;
    if (scenario == 3) page.navigation.reload = true;
    if (scenario == 4) page.frame_url.value = "https://two.test";
    if (scenario == 5) page.visible_url.value = "https://two.test";
    if (scenario == 6) page.error = true;
    if (scenario == 7) page.live = false;
    if (scenario == 8) page.crashed = true;
    if (scenario == 9) page.destroying = true;
    if (scenario == 10)
      entry.url.value = page.frame_url.value = page.visible_url.value = "chrome://settings";
    assert(owner.IsAddressInsecure(&page) == (scenario == 0));
    assert(owner.queries == (scenario == 0));
    owner.security = AVEN_PAGE_SECURITY_DANGEROUS;
    assert(owner.IsAddressInsecure(&page) == (scenario == 0 || scenario == 6));
    owner.verdict.insecure = false;
    assert(!owner.IsAddressInsecure(&page));
  }
  for (int scenario = 0; scenario != 11; ++scenario) {
    Entry entry, other; Page page{{&entry, &entry}}; PinnedPageActionTarget target{{&page}};
    if (scenario == 1) target.page.value = nullptr;
    if (scenario == 2) target.document.live = false;
    if (scenario == 3) target.url.value = entry.url.value = "http://one.test";
    if (scenario == 4) page.navigation.committed = nullptr;
    if (scenario == 5) page.navigation.visible = &other;
    if (scenario == 6) page.navigation.pending = &other;
    if (scenario == 7) page.navigation.reload = true;
    if (scenario == 8) ++entry.id;
    if (scenario == 9) entry.url.value = "https://two.test";
    if (scenario == 10) entry.ssl.initialized = false;
    assert(bool(PinnedPageCertificate(target)) == (scenario == 0));
    entry.ssl.certificate.reset();
    assert(!PinnedPageCertificate(target));
  }
}
""".replace("ACTUAL", method)
        .replace("ELIGIBLE", eligible)
        .replace("SAME", same)
        .replace("COMMIT", commit)
        .replace("SINGLE", single)
        .replace("ADDRESS", address)
        .replace("REFRESH", refresh)
    )
    with tempfile.TemporaryDirectory(prefix="aven-page-certificate-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Page tools: selected document, private restrictions, deferred cancellation and dispatch: PASS")
    print("Certificate: same committed HTTPS document only; pending/stale/missing certificate refused: PASS")


if __name__ == "__main__":
    main()
