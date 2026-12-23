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
    harness = (
        r"""
#include <cassert>
#include <memory>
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
  bool operator!=(const URL& other) const { return value != other.value; }
  bool has_host() const { return true; }
  bool has_username() const { return false; }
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
  URL frame_url, visible_url;
  auto& GetController() { return navigation; }
  bool IsBeingDestroyed() const { return destroying; }
  bool IsCrashed() const { return crashed; }
  Page* GetPrimaryMainFrame() { return this; }
  bool IsRenderFrameLive() const { return live; }
  bool IsErrorDocument() const { return error; }
  const URL& GetLastCommittedURL() const { return frame_url; }
  const URL& GetVisibleURL() const { return visible_url; }
};
namespace content { using WebContents = Page; }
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
struct WeakPage { Page* value; Page* get() const { return value; } };
struct Document { bool live = true; bool AsRenderFrameHostIfValid() const { return live; } };
struct PinnedPageActionTarget { WeakPage page; Document document; int entry_id = 1; URL url; };
ACTUAL
int main() {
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
    print("Certificate: same committed HTTPS document only; pending/stale/missing certificate refused: PASS")


if __name__ == "__main__":
    main()
