"""Windows style lifecycle with synthetic UI, Core and synchronous frame peers."""

import unittest
from pathlib import Path

import links_settings_test
from glance_links_test import method

NATIVE = Path(__file__).resolve().parents[1] / "chromium"


class SiteStyleTests(unittest.TestCase):
    def test_pending_commit_streaming_and_cancellation(self):
        page = (NATIVE / "site_style_page.h").read_text()
        renderer = (NATIVE / "site_style_renderer.cc").read_text()
        fixture = r"""
#include <cassert>
#include <optional>
#include <string>
#include <utility>
struct Renderer {
  std::optional<std::string> next_css_;
  std::string css_, visible;
  bool root = true;
  void Apply() { if (root) visible = css_; }
  SET_STYLE
  CREATE
} frame;
namespace content {
struct NavigationHandle {
  int id;
  std::string destination;
  bool activation = false, error = false;
  bool IsInPrimaryMainFrame() { return true; }
  int GetNavigationId() { return id; }
  bool IsPageActivation() { return activation; }
  bool IsErrorPage() { return error; }
  auto GetRenderFrameHost() { return &frame; }
  auto GetURL() { return destination; }
};
}
struct Page {
  std::optional<int64_t> pending_;
  bool previewing_ = false;
  int revision = 0, sends = 0;
  std::string url = "old.test";
  struct { void Stop() {} } guard_;
  auto web_contents() { return this; }
  auto GetPrimaryMainFrame() { return &frame; }
  auto GetLastCommittedURL() { return url; }
  Page& GetController() { return *this; }
  content::NavigationHandle* GetPendingEntry() { return nullptr; }
  std::string Resolve(std::string host) { return host + std::to_string(revision); }
  void Background(Renderer*, std::string) {}
  void Apply(Renderer* target, std::string host, bool next, bool error=false) {
    ++sends;
    target->SetStyle(error ? "" : Resolve(host), next);
  }
  REFRESH
  READY
  FINISH
};
int main() {
  Page page;
  page.Refresh();
  assert(frame.visible == "old.test0");
  content::NavigationHandle first{1, "new.test"}, other{2, "other.test"};
  page.ReadyToCommitNavigation(&first);
  frame.root = false;
  frame.DidCreateNewDocument();
  ++page.revision;
  page.Refresh();
  page.DidFinishNavigation(&other);
  assert(page.sends == 2 && frame.css_ == "new.test0" && !frame.next_css_);
  page.url = first.destination;
  page.DidFinishNavigation(&first);
  frame.root = true;
  frame.Apply();
  assert(frame.visible == "new.test1" && !frame.next_css_);
  page.ReadyToCommitNavigation(&other);
  ++page.revision;
  page.DidFinishNavigation(&other);  // Cancelled before creating a document.
  assert(frame.visible == "new.test2" && !frame.next_css_);
  frame.DidCreateNewDocument();  // No associated rule for this document.
  assert(frame.css_.empty());
  other.activation = true;
  page.ReadyToCommitNavigation(&other);
  assert(frame.visible == "other.test2" && !frame.next_css_);
}
"""
        for token, source, signature in [
            ("SET_STYLE", renderer, "void SetStyle("),
            ("CREATE", renderer, "void DidCreateNewDocument("),
            ("REFRESH", page, "void Refresh("),
            ("READY", page, "void SiteStylePage::ReadyToCommitNavigation("),
            ("FINISH", page, "void SiteStylePage::DidFinishNavigation("),
        ]:
            fixture = fixture.replace(
                token, method(source, signature).replace(" override", "").replace("SiteStylePage::", "")
            )
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_partial_catalog_read_discards_parseable_prefix(self):
        service = (NATIVE / "site_styles.h").read_text()
        fixture = r"""
#include <cassert>
#include <string>
namespace base {
using FilePath = std::string;
bool ReadFileToStringWithMaxSize(const FilePath& content, std::string* bytes, size_t bound) {
  *bytes = content.substr(0, bound);
  return content.size() <= bound;
}
}
READ
int main() {
  assert(ReadCatalogFile("{}", 2) == "{}");
  assert(ReadCatalogFile("{}x", 2).empty());
}
"""
        read = method(service, "static std::string ReadCatalogFile(")
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("READ", read))

    def test_manual_update_survives_transparency_change_and_opt_out_retires_old_reply(self):
        service = (NATIVE / "site_styles.h").read_text()
        fixture = r"""
#include <cassert>
#include <memory>
struct Request { int value = 1; };
struct Prepared { int value = 1; };
struct Service {
  struct { int published = 0; void Notify() { ++published; } } pages_;
  struct { int statuses = 0; void Run() { ++statuses; } } changed_;
  struct { void reset() {} } loader_;
  struct { auto AsUTF8Unsafe() { return *this; } const char* c_str() const { return ""; } } cache_;
  struct {
    int value = 1;
    struct {
      int failed = 0, cancelled = 0, commits = 0;
      void update_cancel(int, int, bool failure) { ++(failure ? failed : cancelled); }
      int update_commit(int, int, int, const char*) { return ++commits; }
    } core;
  } service, *service_ = &service;
  std::shared_ptr<Request> request_ = std::make_shared<Request>();
  bool Automatic() { return false; }
  bool Check(bool force) { assert(!force); return false; }
  METHODS
};
int main() {
  Service styles;
  auto first = styles.request_;
  auto result = std::make_shared<Prepared>();
  styles.PreferencesChanged();  // Page Actions enabled transparency.
  styles.PreferencesChanged(false);  // General changed transparency.
  assert(styles.request_ == first && styles.pages_.published == 2);
  styles.PreferencesChanged(true);  // Daily checks disabled.
  assert(!styles.request_ && styles.service.core.cancelled == 1);
  auto retry = styles.request_ = std::make_shared<Request>();
  styles.PreparedUpdate(first, result);
  assert(styles.request_ == retry && styles.service.core.commits == 0);
  result->value = 0;
  styles.PreparedUpdate(retry, result);
  assert(!styles.request_ && styles.service.core.failed == 1);
  assert(styles.pages_.published == 2 && styles.changed_.statuses == 4);
  auto last = styles.request_ = std::make_shared<Request>();
  result->value = 1;
  styles.PreparedUpdate(last, result);
  assert(!styles.request_ && styles.service.core.commits == 1 && styles.pages_.published == 3);
}
"""
        names = ("PreferencesChanged", "RulesChanged", "Notify", "Cancel", "FailUpdate", "PreparedUpdate")
        methods = "\n".join(method(service, f"void {name}(") for name in names)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", methods))


if __name__ == "__main__":
    unittest.main()
