"""Exercise the real editor adapters with synthetic Settings, page and Core peers."""

import unittest
from pathlib import Path

import links_settings_test
from glance_links_test import method

NATIVE = Path(__file__).resolve().parents[1] / "chromium"
GENERAL = {
    "windows.h": "using HWND = void*;",
    "ui_bridge.h": """
#include <cstdint>
namespace aven {
struct SettingsValues {};
enum class Setting {};
struct SearchProviderSettingsCallbacks {};
struct NativeSearchSettingsCallbacks {};
struct NativeDownloadSettingsCallbacks {};
}
""",
    "application_quit_bridge.h": "namespace aven { enum class QuitAction {}; }",
    "settings_general_bridge.h": (NATIVE / "settings_general_bridge.h").read_text(),
    "settings_site_styles_bridge.h": (NATIVE / "settings_site_styles_bridge.h").read_text(),
    "aven_desktop/site_style_core_bridge.h": (
        NATIVE.parents[1] / "desktop/prototype/site_style_core_bridge.h"
    ).read_text(),
}
PREFIX = r"""
#define AVEN_DESKTOP
#include "settings_general_bridge.h"
#include <cassert>
#include <memory>
#include <optional>
#include <string>
using namespace aven;
"""


class SiteEditorNativeTests(unittest.TestCase):
    def test_legacy_payload_and_new_editor_do_not_share_a_by_value_entry_point(self):
        fixture = r"""
static_assert(kPinnedSettingsGeneralVersion == 2);
static_assert(sizeof(GeneralSettingsCallbacksV2) == 20 * sizeof(void*));
static_assert(sizeof(GeneralSettingsCallbacks) == 23 * sizeof(void*));
int count;
bool Old(HWND, void*, SettingsValues, uint32_t, bool(*)(void*, Setting, bool), void(*)(void*),
         SearchProviderSettingsCallbacks, NativeSearchSettingsCallbacks,
         NativeDownloadSettingsCallbacks, GeneralSettingsCallbacksV2 legacy) {
  const auto upgraded = legacy.WithStyles(SiteStyleSettingsCallbacks{legacy.styles});
  assert(upgraded.styles.preview_active && !upgraded.styles.set_tint &&
         !upgraded.styles.editor && !upgraded.styles.script);
  ++count;
  return true;
}
bool Modern(HWND, void*, SettingsValues, uint32_t, bool(*)(void*, Setting, bool), void(*)(void*),
            SearchProviderSettingsCallbacks, NativeSearchSettingsCallbacks,
            NativeDownloadSettingsCallbacks, GeneralSettingsCallbacks callbacks) {
  assert(callbacks.styles.set_tint && callbacks.styles.preview_active);
  count += 10;
  return false;
}
int main() {
  PinnedSettingsGeneralApi api{};
  api.open = Old;
  GeneralSettingsCallbacks callbacks{};
  callbacks.styles.preview_active = [](void*){return true;};
  callbacks.styles.set_tint = [](void*,double,double){return false;};
  assert(OpenCompatibleGeneralSettings(api, nullptr, nullptr, nullptr, {}, 0, nullptr,
                                       nullptr, {}, {}, {}, callbacks));
  assert(count == 1);
  assert(!OpenCompatibleGeneralSettings(api, Modern, nullptr, nullptr, {}, 0, nullptr,
                                        nullptr, {}, {}, {}, callbacks));
  assert(count == 11);  // A refused editor must not retry through the older API.
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, PREFIX + fixture, GENERAL)

    def test_run_requires_approval_and_exact_original_document_at_dispatch(self):
        source = (NATIVE / "site_editor_native.h").read_text()
        fixture = r"""
namespace base {
std::string WideToUTF8(const std::wstring& value) { return {value.begin(), value.end()}; }
std::wstring UTF8ToWide(const std::string& value) { return {value.begin(), value.end()}; }
std::u16string UTF8ToUTF16(const std::string& value) { return {value.begin(), value.end()}; }
}
namespace site_script {
int runs = 0;
std::string origin = "https://example.test";
std::string Origin(int) {return origin;}
bool Run(int page, int doc, std::string scope, std::u16string code, bool repeatable) {
  assert(page == 5 && doc == 6 && scope == origin && code == u"sample" && repeatable);
  ++runs;
  return true;
}
}
struct Target {int* page; int document;};
bool allowed = true, navigate = false;
int requests;
int32_t Change(void*, int32_t action, const char* code, int32_t confirm, char**) {
  assert(action == 4 && std::string(code) == "sample");
  ++requests;
  if (!allowed) return 0;
  if (!confirm) return 1;
  if (navigate) site_script::origin = "https://changed.test";
  return 2;
}
void Dispose(char*) {}
struct Service {
  struct {
    decltype(&Change) script_change = Change;
    decltype(&Dispose) dispose = Dispose;
  } core;
};
struct Owner {
  struct SiteStyleDraft {
    Service* service;
    Owner* owner;
    int settings = 2;
    void* value = nullptr;
    std::optional<Target> target;
    std::string script_origin;
  };
  bool current = true, foreground = true;
  bool AppearanceCurrent(const Target& t) const {return current && t.document == 6;}
  bool AdmitSiteStyleDraft(int settings, SiteStyleDraft*) {return foreground && settings == 2;}
  CURRENT
  ACTION
};
int main() {
  Owner owner;
  Service service;
  int page = 5;
  Owner::SiteStyleDraft d{&service, &owner, 2, nullptr, Target{&page, 6}, site_script::origin};
  auto run = [&](bool confirm) {
    return owner.ChangeSiteScript(&d, SiteScriptAction::kRun, L"sample", confirm, nullptr, nullptr);
  };
  assert(run(false) == SiteScriptResult::kNeedsConfirmation);
  assert(site_script::runs == 0);
  owner.foreground = false;
  assert(run(true) == SiteScriptResult::kRefused);
  owner.foreground = true;
  owner.current = false;
  assert(run(true) == SiteScriptResult::kRefused);
  owner.current = true;
  d.target->document = 7;
  assert(run(true) == SiteScriptResult::kRefused);
  assert(requests == 1 && site_script::runs == 0);
  d.target->document = 6;
  allowed = false;
  assert(run(true) == SiteScriptResult::kRefused && site_script::runs == 0);
  allowed = true;
  assert(run(true) == SiteScriptResult::kAccepted && site_script::runs == 1);
  navigate = true;
  assert(run(true) == SiteScriptResult::kRefused && site_script::runs == 1);
  assert(run(false) == SiteScriptResult::kRefused && requests == 4);
}
"""
        fixture = fixture.replace("CURRENT", method(source, "bool ScriptCurrent(")).replace(
            "ACTION", method(source, "static SiteScriptResult ChangeSiteScript(")
        )
        links_settings_test.LinksSettingsTests.compile_run(self, PREFIX + fixture, GENERAL)

    def test_script_load_excludes_background_and_disconnected_clients(self):
        source = (NATIVE / "site_editor_native.h").read_text()
        fixture = r"""
namespace content {
enum class Visibility { VISIBLE, HIDDEN };
struct WebContents {
  Visibility visible = Visibility::VISIBLE;
  auto GetVisibility() const { return visible; }
  auto* GetBrowserContext() {return this;}
};
}
struct Profile {
  bool regular = true;
  static Profile* FromBrowserContext(content::WebContents*) {
    static Profile profile;
    return &profile;
  }
  bool IsRegularProfile() const {return regular;}
};
struct Owner {
  struct Core {
    bool tint_get = true, tint_set = true, script_attach = true, script_bind = true;
    bool script_read = true, script_change = true, script_approved = true;
  } core;
  std::optional<Core> GetSiteStylesCore() const {return core;}
  OpenSettingsWithEditor open_settings_with_editor_ = nullptr;
  bool pinned_settings_general_ = true, primary_ready_ = false, regular_child_ready_ = false;
  bool pinned_close_queued_ = false, pinned_retire_failed_ = false;
  bool pinned_quick_view_surface_ = false, pinned_library_ = false;
  bool native_space_locked_ = false, split_layout_ = true, secondary = false, excluded = false;
  struct Reader {bool showing;};
  Reader* reader_ = nullptr;
  content::WebContents* current;
  content::WebContents* active() const {return current;}
  bool IsPinnedRegularOwner() const {return true;}
  bool ApplicationQuitPending() const {return false;}
  bool InActiveSpace(content::WebContents*) const {return true;}
  bool IsWorkspacePageAccessible(content::WebContents*) const {return !excluded;}
  bool RegularPageMounted(content::WebContents*) const {return true;}
  bool SelectedSplitPaneMounted(content::WebContents*) const {return !secondary;}
  CAPABILITY
  SELECTED
};
int main() {
  content::WebContents first, second;
  Owner owner;
  owner.current = &first;
  assert(!owner.ScriptPageSelected(&first));
  owner.open_settings_with_editor_ =
    [](HWND,void*,SettingsValues,uint32_t,bool(*)(void*,Setting,bool),void(*)(void*),
       SearchProviderSettingsCallbacks,NativeSearchSettingsCallbacks,
       NativeDownloadSettingsCallbacks,GeneralSettingsCallbacks) {return true;};
  assert(owner.ScriptPageSelected(&first));
  assert(!owner.ScriptPageSelected(&second));
  for (auto* denied : {&owner.pinned_quick_view_surface_, &owner.secondary, &owner.pinned_library_,
                       &owner.native_space_locked_, &owner.excluded}) {
    *denied = true;
    assert(!owner.ScriptPageSelected(&first));
    *denied = false;
  }
  first.visible = content::Visibility::HIDDEN;
  assert(!owner.ScriptPageSelected(&first));
  first.visible = content::Visibility::VISIBLE;
  Profile::FromBrowserContext(&first)->regular = false;
  assert(!owner.ScriptPageSelected(&first));
  Profile::FromBrowserContext(&first)->regular = true;
  owner.core.script_bind = false;
  assert(!owner.ScriptPageSelected(&first));
}
"""
        fixture = fixture.replace("CAPABILITY", method(source, "OpenSettingsWithEditor SupportedSiteEditor(")).replace(
            "SELECTED", method(source, "bool ScriptPageSelected(")
        )
        links_settings_test.LinksSettingsTests.compile_run(self, PREFIX + fixture, GENERAL)

    def test_load_action_runs_once_even_when_the_catalog_finishes_late(self):
        page = (NATIVE / "site_style_page.h").read_text()
        fixture = r"""
#include <cassert>
#include <functional>
#include <utility>
struct Service {bool ready = false; bool available() const {return ready;}};
struct Action {
  int* count = nullptr;
  explicit operator bool() const {return count;}
  void Run() && { ++*std::exchange(count, nullptr); }
};
struct Watcher {
  Service service, *styles_ = &service;
  bool admitted = true;
  int count = 0;
  struct {
    Watcher* watcher;
    explicit operator bool() const {return true;}
    bool Run() {return watcher->admitted;}
  } accessible_{this};
  struct {
    Watcher* watcher;
    explicit operator bool() const {return true;}
    Action Run() {return {&watcher->count};}
  } script_on_load_{this};
  Action pending_script_;
  struct Weak { Watcher* watcher; Watcher* GetWeakPtr(){return watcher;} } weak_{this};
  void Refresh() {}
  LOADED
  DISPATCH
  READY
};
int main() {
  Watcher w;
  w.DocumentOnLoadCompletedInPrimaryMainFrame();
  assert(!w.count);
  w.service.ready = true;
  w.StylesReady();
  w.StylesReady();
  assert(w.count == 1);
  w.admitted = false;
  w.DocumentOnLoadCompletedInPrimaryMainFrame();
  assert(w.count == 1);
  w.admitted = true;
  w.DocumentOnLoadCompletedInPrimaryMainFrame();
  assert(w.count == 2);
}
"""
        for marker, callback in [
            ("LOADED", "void SiteStylePage::DocumentOnLoadCompletedInPrimaryMainFrame("),
            ("DISPATCH", "void DispatchWhenReady("),
            ("READY", "void StylesReady("),
        ]:
            fixture = fixture.replace(marker, method(page, callback).replace("SiteStylePage::", ""))
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()
