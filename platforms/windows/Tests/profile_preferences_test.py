#!/usr/bin/env python3
"""Check Windows profile page access and the preference adapter on the host.

This host check reads no browser data and is not a Windows/Chromium build.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class ProfilePreferencesTest(unittest.TestCase):
    def test_chromium_settings_is_only_available_from_advanced(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        checks = r"""
#include "settings_profiles_bridge.h"
#include <cassert>
#include <initializer_list>
using namespace aven;
int main() {
  using Area = ProfileSettingsArea;
  static_assert(AVEN_PROFILE_PAGE_SETTINGS == 9);
  for (int page = -1; page <= AVEN_PROFILE_PAGE_SETTINGS + 1; ++page) {
    assert(AllowsProfilePage(Area::kAdvanced, page) == (page == AVEN_PROFILE_PAGE_SETTINGS));
    assert(!AllowsProfilePage(Area::kCount, page));
  }
  for (auto area : {Area::kAutofill, Area::kProfiles}) {
    assert(!AllowsProfilePage(area, AVEN_PROFILE_PAGE_SETTINGS));
    assert(!AllowsProfilePage(area, AVEN_PROFILE_PAGE_NEW_DOCUMENT));
    assert(AllowsProfilePage(area, AVEN_PROFILE_PAGE_PASSWORDS));
  }
  assert(AllowsProfilePage(Area::kProfiles, AVEN_PROFILE_PAGE_CLEAR_DATA));
  assert(!AllowsProfilePage(Area::kAutofill, AVEN_PROFILE_PAGE_CLEAR_DATA));
  assert(AllowsProfilePage(Area::kAutofill, AVEN_PROFILE_PAGE_ADDRESSES));
  assert(!AllowsProfilePage(Area::kProfiles, AVEN_PROFILE_PAGE_ADDRESSES));
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-profile-pages-") as temporary:
            folder = Path(temporary)
            (folder / "windows.h").write_text("using HWND = void*;\n")
            fixture = folder / "check.cc"
            fixture.write_text(checks)
            executable = folder / "check"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    f"-I{folder}",
                    f"-I{ROOT}/platforms/windows/chromium",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)

    def test_effective_managed_stale_missing_and_destroyed_profiles(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler, "A C++ compiler is required for this focused check")
        headers = {
            "aven_desktop/password_preferences.h": (
                f'#include "{ROOT}/platforms/windows/chromium/password_preferences.h"\n'
            ),
            "base/values.h": "#pragma once\nnamespace base { struct Value { bool value; explicit Value(bool v):value(v) {} }; }\n",
            "windows.h": "#pragma once\nusing HWND = void*;\n",
            "aven_desktop/settings_profiles_bridge.h": (
                f'#include "{ROOT}/platforms/windows/chromium/settings_profiles_bridge.h"\n'
            ),
            "base/functional/callback.h": r"""
#pragma once
#include <functional>
#include <utility>
namespace base {
class RepeatingClosure {
 public:
  RepeatingClosure() = default;
  template<class F> RepeatingClosure(F f) : call_(std::move(f)) {}
  void Run() const { if (call_) call_(); }
 private: std::function<void()> call_;
};
}
""",
            "base/functional/bind.h": r"""
#pragma once
#include "base/functional/callback.h"
namespace base {
template<class T> T* Unretained(T* value) { return value; }
template<class T> RepeatingClosure BindRepeating(void (T::*method)(), T* owner) {
  return [=] { (owner->*method)(); };
}
}
""",
            "base/functional/callback_helpers.h": "#pragma once\n",
            "base/memory/raw_ptr.h": "#pragma once\ntemplate<class T> using raw_ptr = T*;\n",
            "chrome/browser/profiles/profile_observer.h": r"""
#pragma once
class Profile;
class ProfileObserver {
 public: virtual ~ProfileObserver() = default;
  virtual void OnProfileWillBeDestroyed(Profile*) {}
};
""",
            "components/prefs/pref_service.h": r"""
#pragma once
#include <functional>
#include <map>
#include <string>
#include "base/values.h"
class PrefService {
 public:
  struct Value { bool boolean = true; bool is_bool() const { return boolean; } };
  struct Preference {
    Value type; bool value = false, modifiable = true, user = false;
    const Value* GetValue() const { return &type; }
    bool IsUserModifiable() const { return modifiable; }
  };
  std::map<std::string, Preference> flags;
  std::map<std::string, std::function<void()>> callbacks;
  unsigned writes = 0, commits = 0;
  bool refuse = false;
  const Preference* FindPreference(const char* key) const {
    auto found = flags.find(key); return found == flags.end() ? nullptr : &found->second;
  }
  bool GetBoolean(const char* key) const { return flags.at(key).value; }
  void SetDefaultPrefValue(const char* key, base::Value value) {
    if (!flags[key].user) flags[key].value = value.value;
  }
  void SetBoolean(const char* key, bool value) {
    flags.at(key).user = true;
    ++writes;
    if (!refuse && flags.at(key).value != value) { flags.at(key).value = value; Notify(key); }
  }
  void CommitPendingWrite() { ++commits; }
  void Notify(const std::string& key) { auto f = callbacks.find(key); if (f != callbacks.end()) f->second(); }
};
""",
            "components/prefs/pref_change_registrar.h": r"""
#pragma once
#include "components/prefs/pref_service.h"
#include "base/functional/callback.h"
class PrefChangeRegistrar {
 public:
  void Init(PrefService* prefs) { prefs_ = prefs; }
  void Add(const char* key, base::RepeatingClosure changed) { prefs_->callbacks[key] = [changed] { changed.Run(); }; }
  void RemoveAll() { if (prefs_) prefs_->callbacks.clear(); }
 private: PrefService* prefs_ = nullptr;
};
""",
            "chrome/browser/profiles/profile.h": r"""
#pragma once
#include <algorithm>
#include <vector>
#include "chrome/browser/profiles/profile_observer.h"
#include "components/prefs/pref_service.h"
class Profile {
 public:
  PrefService prefs; bool regular = true, off_record = false, shutdown = false;
  std::vector<ProfileObserver*> observers;
  PrefService* GetPrefs() { return &prefs; }
  bool IsRegularProfile() const { return regular; }
  bool IsOffTheRecord() const { return off_record; }
  bool ShutdownStarted() const { return shutdown; }
  void AddObserver(ProfileObserver* observer) { observers.push_back(observer); }
  void RemoveObserver(ProfileObserver* observer) { std::erase(observers, observer); }
  void Destroy() {
    shutdown = true;
    const auto copy = observers;
    for (auto* observer : copy) observer->OnProfileWillBeDestroyed(this);
  }
};
""",
            "components/password_manager/core/common/password_manager_pref_names.h": r"""
#pragma once
namespace password_manager::prefs {
inline constexpr char kCredentialsEnableService[] = "passwords";
inline constexpr char kCredentialsEnableAutosignin[] = "sign-in";
inline constexpr char kPasswordLeakDetectionEnabled[] = "leak";
}
""",
            "components/autofill/core/common/autofill_prefs.h": r"""
#pragma once
#include "components/prefs/pref_service.h"
namespace autofill::prefs {
inline constexpr char kAutofillProfileEnabled[] = "addresses";
inline constexpr char kAutofillCreditCardEnabled[] = "payments";
inline bool IsAutofillProfileEnabled(PrefService* prefs) { return prefs->GetBoolean(kAutofillProfileEnabled); }
inline bool IsAutofillPaymentMethodsEnabled(PrefService* prefs) { return prefs->GetBoolean(kAutofillCreditCardEnabled); }
inline void SetAutofillProfileEnabled(PrefService* prefs, bool value) { prefs->SetBoolean(kAutofillProfileEnabled, value); }
inline void SetAutofillPaymentMethodsEnabled(PrefService* prefs, bool value) { prefs->SetBoolean(kAutofillCreditCardEnabled, value); }
}
""",
        }
        source = r"""
#include "platforms/windows/chromium/profile_preferences.h"
#include <cassert>
using namespace aven;
int main() {
  Profile profile;
  for (const auto* key : {"passwords", "sign-in", "addresses", "payments", kPasswordSuggestionsEnabled}) profile.prefs.flags[key] = {};
  profile.prefs.flags["passwords"].value = true;
  profile.prefs.flags["addresses"].value = true;
  unsigned notifications = 0;
  WindowsProfilePreferences prefs(&profile, [&] { ++notifications; });
  auto read = prefs.Read();
  assert(read.available == 31 && read.controlled == 0 && read.values == 5);
  assert(!prefs.Set(read.revision + 1, AutofillPreference::kSavePasswords, false));
  assert(profile.prefs.writes == 0);
  profile.prefs.flags["passwords"].modifiable = false;
  profile.prefs.Notify("passwords");
  assert(notifications == 1 && prefs.Read().revision > read.revision);
  read = prefs.Read();
  assert(read.controlled == 1 && read.values == 5);
  assert(!prefs.Set(read.revision, AutofillPreference::kSavePasswords, false));
  assert(profile.prefs.writes == 0);
  assert(prefs.Set(read.revision, AutofillPreference::kAutomaticSignIn, true));
  assert(prefs.Read().values == 7 && profile.prefs.commits == 1);
  ApplyCredentialDefaults(&profile.prefs);
  assert(prefs.Read().values == 7);
  assert(!prefs.Set(read.revision, AutofillPreference::kPayments, true));
  read = prefs.Read();
  assert(prefs.Set(read.revision, AutofillPreference::kAddresses, false));
  assert(prefs.Read().values == 3);
  read = prefs.Read();
  profile.prefs.refuse = true;
  assert(!prefs.Set(read.revision, AutofillPreference::kPayments, true));
  assert(prefs.Read().values == 3);
  profile.prefs.refuse = false;
  profile.prefs.flags.erase("payments"); profile.prefs.Notify("payments");
  read = prefs.Read();
  assert(read.available == 23 && !prefs.Set(read.revision, AutofillPreference::kPayments, true));
  assert(!prefs.Set(read.revision, static_cast<AutofillPreference>(99), true));
  assert(prefs.Set(prefs.Read().revision, AutofillPreference::kPasswordSuggestions, true));
  assert(prefs.Read().values == 19);
  assert(profile.prefs.GetBoolean("passwords"));
  assert(prefs.Set(prefs.Read().revision, AutofillPreference::kPasswordSuggestions, false));
  assert(prefs.Read().values == 3);
  for (bool owned : {false, true})
    for (bool password : {false, true})
      for (bool enabled : {false, true})
        assert(SuppressPasswordSuggestions(owned, password, enabled) == (owned && password && !enabled));
  Profile other;
  other.prefs.flags[kPasswordSuggestionsEnabled].value = true;
  WindowsProfilePreferences isolated(&other, [] {});
  assert(isolated.Read().values == 16 && prefs.Read().values == 3);
  profile.off_record = true;
  assert(prefs.Read().available == 0);
  assert(!prefs.Set(prefs.Read().revision, AutofillPreference::kAddresses, true));
  profile.off_record = false;
  const auto writes = profile.prefs.writes;
  profile.Destroy();
  assert(!prefs.Matches(&profile) && prefs.Read().available == 0);
  assert(profile.prefs.callbacks.empty() && profile.observers.empty());
  assert(!prefs.Set(prefs.Read().revision, AutofillPreference::kSavePasswords, false));
  assert(profile.prefs.writes == writes);
  Profile replacement; replacement.prefs.flags["passwords"] = {};
  WindowsProfilePreferences next(&replacement, [] {}, prefs.Read().revision + 1);
  assert(!next.Set(read.revision, AutofillPreference::kSavePasswords, true));
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-profile-prefs-") as temporary:
            stage = Path(temporary)
            for name, text in headers.items():
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(text)
            fixture = stage / "fixture.cc"
            fixture.write_text(source)
            executable = stage / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    f"-I{stage}",
                    f"-I{ROOT}",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)

    def test_actual_profile_loader_keeps_id_and_rejects_stale_completion(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = source.index("  void PreparePinnedProfileSettings(")
        end = source.index("  bool ReadPinnedProfiles(", start)
        owning_method = source[start:end]
        peers = r"""
#include <cassert>
#include <functional>
#include <string>
#include <utility>
#include <cstdint>
using HWND = int;
enum class ProfileSettingsArea { kAutofill };
namespace base {
template<class T> using WeakPtr = T*;
template<class F, class... A> auto BindRepeating(F f, A... args) {
  return std::bind_front(std::move(f), std::move(args)...);
}
template<class F, class... A> auto BindOnce(F f, A... args) {
  return std::bind_front(std::move(f), std::move(args)...);
}
std::wstring UTF16ToWide(const std::u16string& s) { return {s.begin(), s.end()}; }
}
struct WindowsWindow {
  struct State {
    bool loading = true, failed = false;
    std::wstring status;
  } state;
  struct Factory {
    WindowsWindow* owner;
    WindowsWindow* GetWeakPtr() { return owner; }
  } weak_factory_{this};
  struct Api { void (*refresh)(int, void*); } api{
    [](int, void* context) { ++static_cast<WindowsWindow*>(context)->refreshes; }
  };
  Api* pinned_settings_profiles_ = &api;
  int host_ = 1, refreshes = 0;
  uint64_t ticket_ = 7;
  bool admitted = true;
  std::string loaded;
  std::function<bool()> may_read;
  std::function<void(std::u16string)> ready;
  void* PinnedSettingsContext() { return this; }
  bool SameProfileSettings(ProfileSettingsArea, uint64_t epoch, uint64_t ticket,
                           const std::string& id) const {
    return epoch == 4 && ticket == ticket_ && id == "unopened-profile";
  }
  bool AdmitProfileSettings(HWND settings, ProfileSettingsArea,
                            const char* id, bool editing) {
    return admitted && settings == 9 && std::string(id) == "unopened-profile" && !editing;
  }
  State& ProfileSettingsState(ProfileSettingsArea) { return state; }
  void PrepareSettingsProfile(std::string id, std::function<bool()> allow,
                              std::function<void(std::u16string)> completion) {
    loaded = std::move(id); may_read = std::move(allow); ready = std::move(completion);
  }
METHOD
};
int main() {
  const auto area = ProfileSettingsArea::kAutofill;
  WindowsWindow window;
  window.PreparePinnedProfileSettings(9, area, "unopened-profile", 4, 7);
  assert(window.loaded == "unopened-profile" && window.may_read());
  window.ready({});
  assert(!window.state.loading && !window.state.failed && window.refreshes == 1);
  window.state.loading = true;
  window.PreparePinnedProfileSettings(9, area, "unopened-profile", 4, 7);
  ++window.ticket_;
  assert(!window.may_read());
  window.ready(u"stale");
  assert(window.state.loading && window.state.status.empty() && window.refreshes == 1);
  window.PreparePinnedProfileSettings(9, area, "unopened-profile", 4, 8);
  window.ready(u"refused");
  assert(!window.state.loading && window.state.failed && window.state.status == L"refused");
  window.admitted = false;
  assert(!window.may_read());
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-profile-loading-") as temporary:
            stage = Path(temporary)
            fixture = stage / "fixture.cc"
            fixture.write_text(peers.replace("METHOD", owning_method))
            binary = stage / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    str(fixture),
                    "-o",
                    str(binary),
                ],
                check=True,
            )
            subprocess.run([binary], check=True)

    def test_actual_private_document_adapter_uses_normal_new_tab_admission(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
        begin = source.index("inline bool PinnedPrivatePage::OpenNewDocument(")
        end = source.index("inline void PinnedPrivatePage::ReturnFromCommand()", begin)
        owning_method = source[begin:end]
        peers = r"""
#include <cassert>
#include <functional>
#include <optional>
#include <string>
#include <utility>
struct GURL {
  std::string value;
  GURL(std::string value = {}) : value(std::move(value)) {}
  bool SchemeIs(const char* scheme) const { return value.starts_with(std::string(scheme) + "://"); }
  const std::string& spec() const { return value; }
  bool operator==(const GURL&) const = default;
};
namespace content { struct NavigationHandle {}; }
namespace base {
using Uuid = int;
template<class> struct WeakPtr {};
template<class> class RepeatingCallback;
template<class R, class... A> class RepeatingCallback<R(A...)> {
 public:
  RepeatingCallback() = default;
  template<class F> RepeatingCallback(F callback) : callback_(std::move(callback)) {}
  explicit operator bool() const { return bool(callback_); }
  R Run(A... args) const { return callback_(args...); }
 private: std::function<R(A...)> callback_;
};
std::u16string UTF8ToUTF16(const std::string& value) { return {value.begin(), value.end()}; }
}
namespace aven {
class PinnedPrivateTabPages {
 public:
  enum class Command { kNewTab, kLocation };
  struct Target { std::optional<int> selection; };
  bool begin = true, resolve = true, submit = true;
  unsigned begins = 0, cancels = 0, submissions = 0;
  std::optional<int> selected = 1;
  std::optional<int> selected_id() const { return selected; }
  std::optional<Target> BeginCommand(Command command) {
    assert(command == Command::kNewTab); ++begins;
    return begin ? std::make_optional(Target{selected}) : std::nullopt;
  }
  GURL Resolve(const Target& target, const std::u16string& text) const {
    return resolve && target.selection == selected ? GURL({text.begin(), text.end()}) : GURL();
  }
  void CancelCommand() { ++cancels; }
  bool Submit(const Target& target, const GURL& url, base::WeakPtr<content::NavigationHandle>&) {
    assert(target.selection == selected && url.SchemeIs("https")); ++submissions;
    if (!submit) return false;
    selected = 2; return true;
  }
};
class PinnedPrivatePage {
 public:
  struct Weak { PinnedPrivatePage* owner; explicit operator bool() const { return owner->alive; } };
  struct Factory { PinnedPrivatePage* owner; Weak GetWeakPtr() { return {owner}; } };
  PinnedPrivateTabPages pages;
  PinnedPrivateTabPages* tabs_ = &pages;
  bool alive = true, input = true, command_open_ = false;
  std::optional<int> tab_command_;
  unsigned focuses = 0, canceled_focus = 0;
  Factory weak_{this};
  bool CanAcceptTabInput() const { return input; }
  void CancelPageFocus() { ++canceled_focus; }
  void Focus() { ++focuses; }
  bool OpenNewDocument(base::RepeatingCallback<GURL(std::optional<base::Uuid>)>);
};
"""
        checks = r"""
}
int main() {
  using namespace aven;
  const auto url = [](std::optional<int> source) { assert(source == 1); return GURL("https://notion.new"); };
  PinnedPrivatePage good;
  assert(good.OpenNewDocument(url));
  assert(good.pages.begins == 1 && good.pages.submissions == 1 && good.focuses == 1);
  PinnedPrivatePage blocked; blocked.command_open_ = true;
  assert(!blocked.OpenNewDocument(url) && blocked.pages.begins == 0);
  blocked.command_open_ = false; blocked.tab_command_ = 1;
  assert(!blocked.OpenNewDocument(url) && blocked.pages.begins == 0);
  blocked.tab_command_.reset(); blocked.input = false;
  assert(!blocked.OpenNewDocument(url));
  PinnedPrivatePage insecure;
  assert(!insecure.OpenNewDocument([](auto) { return GURL("http://insecure.test"); }));
  assert(insecure.pages.begins == 0);
  PinnedPrivatePage stale;
  assert(!stale.OpenNewDocument([&](auto) { stale.pages.selected = 9; return GURL("https://notion.new"); }));
  assert(stale.pages.begins == 0);
  PinnedPrivatePage begin; begin.pages.begin = false;
  assert(!begin.OpenNewDocument(url) && begin.pages.submissions == 0);
  PinnedPrivatePage resolve; resolve.pages.resolve = false;
  assert(!resolve.OpenNewDocument(url) && resolve.pages.cancels == 1 && resolve.pages.submissions == 0);
  PinnedPrivatePage submit; submit.pages.submit = false;
  assert(!submit.OpenNewDocument(url) && submit.pages.selected == 1 && submit.focuses == 0);
  PinnedPrivatePage retired;
  assert(!retired.OpenNewDocument([&](auto) { retired.alive = false; return GURL("https://notion.new"); }));
  assert(retired.pages.begins == 0);
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-private-document-") as temporary:
            fixture = Path(temporary) / "fixture.cc"
            fixture.write_text(peers + owning_method + checks)
            executable = Path(temporary) / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)


if __name__ == "__main__":
    unittest.main()
