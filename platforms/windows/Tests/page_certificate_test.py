"""Exercise the actual certificate selector against stale navigation/document state."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source: Path | None = None) -> None:
    source = source or ROOT / "platforms/windows/chromium/window.cc"
    method = body(source.read_text(), "static scoped_refptr<net::X509Certificate> PinnedPageCertificate(")
    harness = r"""
#include <cassert>
#include <memory>
#include <string>
template<class T> using scoped_refptr = std::shared_ptr<T>;
namespace net { struct X509Certificate {}; }
struct URL {
  std::string value = "https://one.test";
  bool SchemeIs(const char* scheme) const { return value.starts_with(std::string(scheme) + ":"); }
  bool operator!=(const URL& other) const { return value != other.value; }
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
struct Page { Navigation navigation; auto& GetController() { return navigation; } };
struct WeakPage { Page* value; Page* get() const { return value; } };
struct Document { bool live = true; bool AsRenderFrameHostIfValid() const { return live; } };
struct PinnedPageActionTarget { WeakPage page; Document document; int entry_id = 1; URL url; };
ACTUAL
int main() {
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
