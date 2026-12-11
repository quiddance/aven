"""Exercise Aven's actual Glance commit/access callbacks with windowless peers.

AVEN_GLANCE_DESKTOP_SOURCE selects the qualified cross-build source for the same
check. This does not replace the Windows live-page promotion runtime test.
"""

import importlib.util
import os
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("glance_peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def callback(source, field):
    start = source.index("session->" + field + " = base::BindRepeating(")
    first = source.index("[](", start)
    _, end = PEERS.braces(source, first)
    return source[first:end]


class GlancePromotionAccessTests(unittest.TestCase):
    def test_commit_preserves_access_until_adoption_but_never_bypasses_profile_lock(self):
        path = Path(os.environ.get("AVEN_GLANCE_DESKTOP_SOURCE", ROOT / "platforms/desktop/chromium/desktop.cc"))
        source = path.read_text()
        state = source.index("struct State {", source.index("Desktop::OpenPinnedGlanceSessionFor("))
        flags = source[
            source.index("bool retired =", state) : source.index(";", source.index("bool retired =", state)) + 1
        ]
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
namespace base { std::u16string UTF8ToUTF16(const char*) { return u"error"; } }
constexpr int AVEN_WORKSPACE_INVALID = 0, AVEN_WORKSPACE_OK = 1;
struct Workspace {
  bool accessible = true, save = true;
  mutable unsigned commits = 0;
  void* workspace_ = this;
  void (*dispose_)(char*) = [](char* value) { free(value); };
  bool ProfileAccessible(const std::string&) const { return accessible; }
  char* commit_glance_(void*, void*, const char* id, const char*, const char*,
                      const char*, const char*, uint64_t, uint64_t, uint64_t,
                      int32_t* status, char**) const {
    ++commits; *status = save ? AVEN_WORKSPACE_OK : AVEN_WORKSPACE_INVALID;
    return save ? strdup(id) : nullptr;
  }
};
struct Owner {
  struct Window { std::shared_ptr<int> handle; };
  std::shared_ptr<Workspace> swift_workspace_;
  std::shared_ptr<Window> regular_window_;
  bool available = true;
  bool CanTraversePageFocus() const { return available; }
  bool RegularBrowsingContainerAvailable() const { return available; }
};
struct Parts {
  std::shared_ptr<Owner> owner;
  std::shared_ptr<Owner> RetainRegisteredWindow(Owner* value) {
    return value == owner.get() ? owner : nullptr;
  }
};
struct State {
  std::shared_ptr<Workspace> workspace;
  std::shared_ptr<Parts> parts;
  std::string id = "glance", instance = "page", profile_id = "profile";
  FLAGS
};
struct PinnedGlancePromotion {
  std::shared_ptr<Owner> destination;
  std::string space = "space", url = "https://aven.test/";
  uint64_t workspace_revision = 1, rows_revision = 1, navigation_revision = 1;
};
int main() {
  auto state = std::make_shared<State>();
  state->workspace = std::make_shared<Workspace>();
  auto owner = std::make_shared<Owner>(); owner->swift_workspace_ = state->workspace;
  state->parts = std::make_shared<Parts>(); state->parts->owner = owner;
  PinnedGlancePromotion intent{owner};
  auto accessible = ACCESS;
  auto commit = COMMIT;
  assert(accessible(state));
  state->workspace->accessible = false; assert(!accessible(state));
  state->workspace->accessible = true;
  state->workspace->save = false;
  assert(commit(state, intent).first.empty());
  assert(!state->retired && accessible(state));
  state->workspace->save = true;
  assert(commit(state, intent).first == state->id);
  assert(state->retired && accessible(state)); // Adoption must still be permitted.
  assert(commit(state, intent).first.empty()); // Never save the same Glance twice.
  assert(state->workspace->commits == 2);
  state->workspace->accessible = false; assert(!accessible(state));
  state->workspace->accessible = true; assert(accessible(state));
  auto closed = std::make_shared<State>(); closed->workspace = state->workspace;
  closed->retired = true; assert(!accessible(closed));
}
"""
        fixture = (
            fixture.replace("FLAGS", flags)
            .replace("ACCESS", callback(source, "accessible"))
            .replace("COMMIT", callback(source, "commit"))
        )
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()
