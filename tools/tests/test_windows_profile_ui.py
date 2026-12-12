import json
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class WindowsProfileUITests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_manager_account_status_is_read_only_and_sync_disabled(self):
        patch = Path(__file__).resolve().parents[2] / "platforms/windows/chromium/protected_profiles.patch"
        added = "\n".join(
            line[1:] for line in patch.read_text().splitlines() if line.startswith("+") and not line.startswith("+++")
        )
        handler = re.search(r"class AvenAccountStatusHandler final.*?^};", added, re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(handler)
        program = (
            r"""
#include <cassert>
#include <functional>
#include <map>
#include <string>
#include <variant>
#include <vector>
namespace base {
struct Value {
  std::variant<std::string, bool, int> value;
  Value(const char* input) : value(std::string(input)) {}
  Value(bool input) : value(input) {}
  Value(int input) : value(input) {}
  bool is_string() const { return std::holds_alternative<std::string>(value); }
};
using ListValue = std::vector<Value>;
struct DictValue {
  std::map<std::string, Value> values;
  template <typename T> DictValue& Set(const char* name, T value) {
    values.insert_or_assign(name, Value(value));
    return *this;
  }
};
template <typename T> T* Unretained(T* value) { return value; }
template <typename T> auto BindRepeating(void (T::*method)(bool, const ListValue&), T* owner, bool flag) {
  return [=](const ListValue& args) { (owner->*method)(flag, args); };
}
}
struct WebUI {
  std::map<std::string, std::function<void(const base::ListValue&)>> callbacks;
  void RegisterMessageCallback(const char* name, std::function<void(const base::ListValue&)> callback) {
    assert(callbacks.emplace(name, std::move(callback)).second);
  }
};
struct SettingsPageUIHandler {
  WebUI ui;
  int replies = 0;
  bool allowed = false;
  std::variant<base::DictValue, base::ListValue> reply;
  virtual void RegisterMessages() = 0;
  virtual void OnJavascriptAllowed() = 0;
  virtual void OnJavascriptDisallowed() = 0;
  WebUI* web_ui() { return &ui; }
  void AllowJavascript() { allowed = true; }
  template <typename T> void ResolveJavascriptCallback(const base::Value& id, const T& result) {
    assert(allowed && std::get<std::string>(id.value) == "request");
    ++replies;
    reply = result;
  }
};
"""
            + handler.group()
            + r"""
int main() {
  AvenAccountStatusHandler handler;
  handler.RegisterMessages();
  assert(handler.ui.callbacks.size() == 2);
  for (const auto* name : {"SyncSetupGetSyncStatus", "SyncSetupGetStoredAccounts"}) {
    auto& callback = handler.ui.callbacks.at(name);
    callback({});
    callback({base::Value(1)});
    callback({base::Value("request"), base::Value("extra")});
  }
  assert(handler.replies == 0 && !handler.allowed);
  handler.ui.callbacks.at("SyncSetupGetSyncStatus")({base::Value("request")});
  const auto& status = std::get<base::DictValue>(handler.reply).values;
  assert(!std::get<bool>(status.at("syncSystemEnabled").value));
  assert(std::get<bool>(status.at("disabled").value));
  assert(std::get<int>(status.at("signedInState").value) == 0);
  assert(std::get<std::string>(status.at("statusAction").value) == "noAction");
  handler.ui.callbacks.at("SyncSetupGetStoredAccounts")({base::Value("request")});
  assert(std::get<base::ListValue>(handler.reply).empty());
  assert(handler.replies == 2);
}
"""
        )
        with tempfile.TemporaryDirectory(prefix="aven-settings-account-status-") as directory:
            executable = Path(directory) / "account-status"
            compiled = subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                timeout=30,
                check=False,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=10, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_profile_settings_handlers_are_not_constructed_in_windows_aven_mode(self):
        patch = Path(__file__).resolve().parents[2] / "platforms/windows/chromium/protected_profiles.patch"
        settings_patch = patch.read_text().split("diff --git a/chrome/browser/ui/webui/settings/settings_ui.cc", 1)[1]
        settings_patch = settings_patch.split("diff --git ", 1)[0]
        added = "\n".join(
            line[1:] for line in settings_patch.splitlines() if line.startswith("+") and not line.startswith("+++")
        )
        setup = re.search(r"  bool aven_manages_profiles.*?AddBoolean\(.*?;", added, re.DOTALL)
        self.assertIsNotNone(setup)
        guarded = re.findall(r"  if \(!aven_manages_profiles\) \{.*?^  \}", added, re.MULTILINE | re.DOTALL)
        self.assertEqual(len(guarded), 3)
        program = (
            """
#include <cassert>
#include <cstring>
#include <memory>
#define BUILDFLAG(value) value
bool native_mode = false;
int constructions = 0;
int registrations = 0;
namespace base {
struct CommandLine {
  static CommandLine* ForCurrentProcess() { static CommandLine result; return &result; }
  bool HasSwitch(const char* name) { assert(std::strcmp(name,"aven-desktop") == 0); return native_mode; }
};
}
struct Source {
  bool managed = false;
  void AddBoolean(const char* name, bool value) {
    assert(std::strcmp(name,"avenManagesProfiles") == 0);
    managed = value;
  }
};
struct ImportDataHandler { ImportDataHandler() { ++constructions; } };
struct PeopleHandler { explicit PeopleHandler(int*) { ++constructions; } };
struct ProfileInfoHandler { explicit ProfileInfoHandler(int*) { ++constructions; } };
struct ManageProfileHandler { explicit ManageProfileHandler(int*) { ++constructions; } };
template <typename T> void AddSettingsPageUIHandler(std::unique_ptr<T>) { ++registrations; }
void Configure(Source* html_source, int* profile) {
"""
            + setup.group()
            + "\n"
            + "\n".join(guarded)
            + """
}
int main() {
  for (bool native : {false, true}) {
    native_mode = native;
    constructions = registrations = 0;
    Source source;
    Configure(&source, nullptr);
    const bool managed = IS_WIN && native;
    assert(source.managed == managed);
    assert(constructions == (managed ? 0 : 4));
    assert(registrations == constructions);
  }
}
"""
        )
        with tempfile.TemporaryDirectory(prefix="aven-windows-profile-handlers-") as directory:
            for windows in (0, 1):
                executable = Path(directory) / f"profile-handlers-{windows}"
                subprocess.run(
                    ["c++", "-std=c++20", f"-DIS_WIN={windows}", "-x", "c++", "-o", str(executable), "-"],
                    input=program,
                    text=True,
                    capture_output=True,
                    timeout=30,
                    check=True,
                )
                result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=10, check=False)
                self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("node"), "Node is required for the Settings route expression")
    def test_settings_root_uses_people_only_when_registered(self):
        patch = Path(__file__).resolve().parents[2] / "platforms/windows/chromium/protected_profiles.patch"
        route_patch = patch.read_text().split("diff --git a/chrome/browser/resources/settings/route.ts", 1)[1]
        target = "\n".join(
            line[1:] for line in route_patch.splitlines() if line.startswith((" ", "+")) and not line.startswith("+++")
        )
        condition = re.search(r"if \((.*?)\) \{", target, re.DOTALL)
        self.assertIsNotNone(condition)
        script = (
            "const assert = require('node:assert/strict');\n"
            "const expression = " + json.dumps(condition[1]) + ";\n"
            "const evaluate = new Function('loadTimeData','pageVisibility','return ('+expression+');');\n"
            "for (const [guest, visibility, expected] of [[false,undefined,true],"
            "[false,{people:true},true],[false,{people:false},false],"
            "[true,undefined,false],[true,{people:false},false]]) {\n"
            "  const data = {getBoolean(name) {assert.equal(name,'isGuest');return guest;}};\n"
            "  assert.equal(evaluate(data,visibility),expected);\n"
            "}\n"
        )
        result = subprocess.run(["node", "-e", script], capture_output=True, text=True, timeout=10, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_profile_ui_policy_preserves_other_settings(self):
        """Compile the owning predicate against canonical URL components."""
        header = Path(__file__).resolve().parents[2] / "platforms/windows/chromium/protected_profile_ui.h"
        policy = re.search(r"^inline bool IsChromiumProfileURL\(.*?^\}", header.read_text(), re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(policy)
        program = (
            """
#include <cassert>
#include <string>
#include <string_view>
struct GURL {
  std::string scheme, hostname, pathname;
  bool SchemeIs(const char* value) const { return scheme == value; }
  const auto& host() const { return hostname; }
  const auto& path() const { return pathname; }
};
"""
            + policy.group()
            + """
int main() {
  for (const char* host : {"profile-picker", "profile-internals",
                           "profile-customization", "profile-future"}) {
    for (const char* scheme : {"chrome", "chrome-untrusted"}) {
      assert(IsChromiumProfileURL({scheme, host, "/"}));
      assert(IsChromiumProfileURL({scheme, host, "/nested"}));
    }
    assert(!IsChromiumProfileURL({"https", host, "/"}));
  }
  for (const char* path : {"/people", "/manageProfile", "/account",
                           "/googleServices", "/syncSetup", "/signOut",
                           "/importData"}) {
    for (const char* scheme : {"chrome", "chrome-untrusted"}) {
      assert(IsChromiumProfileURL({scheme, "settings", path}));
      assert(IsChromiumProfileURL({scheme, "settings", std::string(path) + "/"}));
      assert(IsChromiumProfileURL({scheme, "settings", std::string(path) + "/advanced"}));
      assert(!IsChromiumProfileURL({scheme, "settings", std::string(path) + "Other"}));
    }
    assert(!IsChromiumProfileURL({"https", "settings", path}));
    assert(!IsChromiumProfileURL({"chrome", "downloads", path}));
  }
  for (const char* path : {"/", "/privacy", "/privacySandbox", "/payments",
                           "/paymentMethods", "/search", "/searchEngines",
                           "/content", "/content/siteDetails", "/security"}) {
    assert(!IsChromiumProfileURL({"chrome", "settings", path}));
  }
  assert(!IsChromiumProfileURL({"chrome", "history", "/people"}));
  assert(!IsChromiumProfileURL({"devtools", "profile-picker", "/"}));
}
"""
        )
        with tempfile.TemporaryDirectory(prefix="aven-windows-profile-ui-") as directory:
            executable = Path(directory) / "profile-ui-test"
            subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                timeout=30,
                check=True,
            )
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=10, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_factories_refuse_before_controllers_in_windows_aven_mode(self):
        patch = Path(__file__).resolve().parents[2] / "platforms/windows/chromium/protected_profiles.patch"
        added = "\n".join(
            line[1:] for line in patch.read_text().splitlines() if line.startswith("+") and not line.startswith("+++")
        )
        definitions = []
        for name in ["ProfilePickerUIConfig", "ProfileInternalsUIConfig"]:
            method = re.search(rf"^bool {name}::IsWebUIEnabled\(.*?^\}}", added, re.MULTILINE | re.DOTALL)
            self.assertIsNotNone(method)
            definitions.append(method.group())
        program = (
            """
#include <cassert>
#include <cstring>
#define BUILDFLAG(value) value
bool native_mode = false;
bool fallback_enabled = true;
int fallback_calls = 0;
namespace base {
struct CommandLine {
  static CommandLine* ForCurrentProcess() { static CommandLine result; return &result; }
  bool HasSwitch(const char* name) { assert(std::strcmp(name,"aven-desktop") == 0); return native_mode; }
};
}
namespace content {
struct BrowserContext {};
template <typename T> struct DefaultWebUIConfig {
  virtual bool IsWebUIEnabled(BrowserContext*) { ++fallback_calls; return fallback_enabled; }
};
template <typename T> using DefaultInternalWebUIConfig = DefaultWebUIConfig<T>;
}
struct ProfilePickerUI {};
struct ProfileInternalsUI {};
struct ProfilePickerUIConfig : content::DefaultWebUIConfig<ProfilePickerUI> {
  bool IsWebUIEnabled(content::BrowserContext*) override;
};
struct ProfileInternalsUIConfig : content::DefaultInternalWebUIConfig<ProfileInternalsUI> {
  bool IsWebUIEnabled(content::BrowserContext*) override;
};
"""
            + "\n".join(definitions)
            + """
int main() {
  content::BrowserContext context;
  ProfilePickerUIConfig picker;
  ProfileInternalsUIConfig internals;
  assert(picker.IsWebUIEnabled(&context));
  assert(internals.IsWebUIEnabled(&context));
  assert(fallback_calls == 2);
  fallback_enabled = false;
  assert(!picker.IsWebUIEnabled(&context));
  assert(!internals.IsWebUIEnabled(&context));
  assert(fallback_calls == 4);
  fallback_enabled = true;
  native_mode = true;
#if IS_WIN
  assert(!picker.IsWebUIEnabled(&context));
  assert(!internals.IsWebUIEnabled(&context));
  assert(fallback_calls == 4);
#else
  assert(picker.IsWebUIEnabled(&context));
  assert(internals.IsWebUIEnabled(&context));
  assert(fallback_calls == 6);
#endif
}
"""
        )
        with tempfile.TemporaryDirectory(prefix="aven-windows-profile-config-") as directory:
            for windows in (0, 1):
                executable = Path(directory) / f"profile-config-{windows}"
                subprocess.run(
                    ["c++", "-std=c++20", f"-DIS_WIN={windows}", "-x", "c++", "-o", str(executable), "-"],
                    input=program,
                    text=True,
                    capture_output=True,
                    timeout=30,
                    check=True,
                )
                result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=10, check=False)
                self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
