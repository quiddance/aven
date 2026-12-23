"""Exercise Aven's desktop visit submission with a recording history service."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class DesktopHistoryTest(unittest.TestCase):
    def test_http_errors_are_hidden_and_only_404_has_the_404_category(self):
        source = (Path(__file__).resolve().parents[2] / "desktop/chromium/desktop.cc").read_text()
        start = source.rindex("    const auto* entry =", 0, source.index("    service->AddPage("))
        submit = source[start : source.index("    history_url_ = url;", start)]
        harness = r"""
#include <cassert>
#include <optional>
namespace ui {
bool PageTransitionIsMainFrame(bool transition) { return transition; }
}
namespace history {
enum VisitResponseCodeCategory { kNot404, k404 };
constexpr int SOURCE_BROWSED = 8;
int ContextIDForWebContents(void*) { return 1; }
struct HistoryAddPageArgs {
  int url, time, context, entry;
  std::optional<int> navigation;
  int referrer, redirects;
  bool transition, hidden;
  int source;
  VisitResponseCodeCategory category;
  bool replace, most_visited;
};
}
struct Visit {
  int code;
  bool main;
  int url = 42;
  Visit* web_contents() { return this; }
  Visit& GetController() { return *this; }
  Visit* GetLastCommittedEntry() { return this; }
  int GetTimestamp() const { return 2; }
  int GetUniqueID() const { return 3; }
  Visit* GetResponseHeaders() { return code ? this : nullptr; }
  int response_code() const { return code; }
  bool GetPageTransition() const { return main; }
  Visit& GetReferrer() { return *this; }
  int GetRedirectChain() { return 4; }
  bool DidReplaceEntry() { return true; }
  int calls = 0;
  void AddPage(history::HistoryAddPageArgs args) {
    ++calls;
    assert(args.hidden == (!main || (code >= 400 && code <= 599)));
    assert((args.category == history::k404) == (code == 404));
    assert(args.replace && args.transition == main && args.source == history::SOURCE_BROWSED);
  }
  void Record() {
    auto* service = this;
    auto* handle = this;
    // SUBMIT
  }
};
int main() {
  for (int code : {0, 200, 301, 399, 400, 403, 404, 410, 500, 503, 599, 600}) {
    for (bool main : {true, false}) {
      Visit visit{code, main};
      visit.Record();
      assert(visit.calls == 1);
    }
  }
}
"""
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory() as folder:
            exe = str(Path(folder) / "history")
            subprocess.run(
                [compiler, "-std=c++20", "-Wall", "-Werror", "-x", "c++", "-", "-o", exe],
                input=harness.replace("// SUBMIT", submit),
                text=True,
                check=True,
            )
            subprocess.run([exe], check=True)
