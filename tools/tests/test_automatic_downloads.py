"""Run the shared fallback and both native bindings with isolated Chromium peers."""

import json
import re
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from platforms.desktop import build
from platforms.windows.Tests import links_settings_test
from tools import engine, platform_codecs, release_plan

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / "platforms/desktop/chromium/automatic_downloads.h"
MAC = ROOT / "platforms/macos/chromium/embedder/aven_engine.mm"
WINDOWS = ROOT / "platforms/windows/chromium/pinned_downloads.h"
NATIVE_PATCH = ROOT / engine.MAC_CHROMIUM / "patches/native-ui.patch"
PROVIDER = "components/content_settings/core/browser/content_settings_default_provider.cc"
SETTINGS = "chrome/browser/resources/settings/site_settings/"
OPTIONS = SETTINGS + "automatic_downloads_page.html"
SUMMARY = SETTINGS + "site_settings_page.ts"


def patched_hunk(path):
    diff = NATIVE_PATCH.read_text().split("+++ b/" + path + "\n", 1)[1].split("\n--- a/", 1)[0]
    return "\n".join(line[1:] for line in diff.splitlines() if line.startswith(("+", " ")))


class AutomaticDownloadsTests(unittest.TestCase):
    def test_shared_header_is_staged_and_invalidates_native_receipts(self):
        relative = HEADER.relative_to(ROOT)
        self.assertIn(relative, engine.SHARED_EMBEDDER_FILES)
        self.assertIn(relative.as_posix(), release_plan.MAC.native)

    def test_windows_can_add_the_shared_provider_to_an_existing_media_overlay(self):
        revision = json.loads((ROOT / release_plan.MAC.lock).read_text())["commit"]
        with (
            tempfile.TemporaryDirectory() as root,
            patch.object(build.subprocess, "check_output", return_value=revision),
            patch.object(build, "windows_blocker", autospec=True) as blocker,
            patch.dict("sys.modules", {"platform_codecs": platform_codecs}),
            patch.object(platform_codecs, "stage_windows_ffmpeg") as ffmpeg,
            patch.object(build, "apply_patch_series") as apply,
            patch.object(build, "retire_windows_sources", side_effect=InterruptedError),
        ):
            with self.assertRaises(InterruptedError):
                build._stage(Path(root), "windows", "arm64")
            blocker.assert_called_once_with(ROOT, "arm64")
            ffmpeg.assert_called_once_with(Path(root) / "third_party/ffmpeg", ROOT / engine.FFMPEG_ADTS)
            apply.assert_any_call(Path(root), [NATIVE_PATCH], include=(PROVIDER,))
            apply.assert_any_call(Path(root), [NATIVE_PATCH], include=(OPTIONS, SUMMARY))

    def test_settings_show_distinct_localized_defaults_and_matching_summaries(self):
        group = patched_hunk(OPTIONS).split("<settings-category-default-radio-group", 1)[1].split(">", 1)[0]
        self.assertIn("contentSettingsTypesEnum_.AUTOMATIC_DOWNLOADS", group)
        choices = re.findall(r'(\w+)-option-label="\$i18n\{(\w+)\}"', group)
        self.assertEqual(
            choices,
            [
                ("allow", "siteSettingsAllow"),
                ("ask", "siteSettingsAutomaticDownloadsAsk"),
                ("block", "siteSettingsAutomaticDownloadsBlocked"),
            ],
        )
        self.assertEqual(
            re.findall(r'(\w+)-option-icon="([^"]+)"', group),
            [("allow", "cr:download"), ("ask", "cr:help"), ("block", "privacy:file-download-off")],
        )
        summary = patched_hunk(SUMMARY).split("id: Id.AUTOMATIC_DOWNLOADS,", 1)[1].split("}", 1)[0]
        labels = dict(re.findall(r"(\w+)Label: '(\w+)'", summary))
        self.assertEqual([labels[key] for key in ("enabled", "ask", "disabled")], [label for _, label in choices])

    def test_explicit_ask_survives_restart_and_reset_uses_profile_default(self):
        # Compile the actual SetWebsiteSetting critical section from the shared
        # patch. The peers model Chromium's stock Ask and its preference store.
        body = patched_hunk(PROVIDER)
        body = body[body.index("    base::AutoReset") : body.index("\n  }")]
        peers = r"""
#include <cassert>
#include <optional>
#include <utility>

namespace base {
struct Value {
  int number = 0;
  bool operator==(const Value&) const = default;
  bool is_none() const { return !number; }
  Value Clone() const { return *this; }
};
template<class T> struct AutoReset {
  T* ptr;
  T previous;
  AutoReset(T* p, T next) : ptr(p), previous(std::exchange(*p, next)) {}
  ~AutoReset() { *ptr = previous; }
};
struct AutoLock {
  bool& held;
  explicit AutoLock(bool& lock) : held(lock) { assert(!held); held = true; }
  ~AutoLock() { held = false; }
};
}
enum class ContentSettingsType { AUTOMATIC_DOWNLOADS, OTHER };
constexpr base::Value allow{1}, block{2}, ask{3};
base::Value GetDefaultValue(ContentSettingsType) { return ask; }
ContentSettingsType GetPrefName(ContentSettingsType type) { return type; }
struct Prefs {
  bool locked = false;
  base::Value fallback = ask;
  std::optional<base::Value> user;
  const base::Value* GetDefaultPrefValue(ContentSettingsType key) const {
    assert(key == ContentSettingsType::AUTOMATIC_DOWNLOADS && !locked);
    return &fallback;
  }
  void Set(ContentSettingsType, const base::Value& value) {
    assert(!locked);
    user = value;
  }
  void ClearPref(ContentSettingsType) { assert(!locked); user.reset(); }
};
struct Provider {
  Prefs* prefs_;
  bool updating_preferences_ = false;
  bool& lock_ = prefs_->locked;
  base::Value effective = prefs_->user.value_or(prefs_->fallback);
  void ChangeSetting(ContentSettingsType type, base::Value value) {
    assert(lock_);
    effective = value.is_none() ? GetDefaultValue(type) : value;
  }
  void WriteToPref(ContentSettingsType type, const base::Value& value) {
    if (value.is_none() || value == GetDefaultValue(type))
      prefs_->ClearPref(type);
    else
      prefs_->Set(type, value);
  }
  void SetWebsiteSetting(ContentSettingsType content_type, const base::Value& in_value) {
ACTUAL
  }
};
int main() {
  constexpr auto downloads = ContentSettingsType::AUTOMATIC_DOWNLOADS;
  Prefs admitted;
  admitted.fallback = allow;
  Provider first{&admitted};
  first.SetWebsiteSetting(downloads, block);
  assert(admitted.user == block && first.effective == block);
  first.SetWebsiteSetting(downloads, ask);
  assert(admitted.user == ask && first.effective == ask);
  Provider restart{&admitted};
  assert(restart.effective == ask);
  restart.SetWebsiteSetting(downloads, {});
  assert(!admitted.user && restart.effective == allow);
  Provider after_reset{&admitted};
  assert(after_reset.effective == allow);
  after_reset.SetWebsiteSetting(downloads, allow);
  assert(admitted.user == allow);
  Prefs stock;
  Provider original{&stock};
  original.SetWebsiteSetting(downloads, ask);
  assert(!stock.user && original.effective == ask);
  original.SetWebsiteSetting(ContentSettingsType::OTHER, block);
  original.SetWebsiteSetting(ContentSettingsType::OTHER, {});
  assert(!stock.user && original.effective == ask);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, peers.replace("ACTUAL", body))

    def test_profile_defaults(self):
        windows = WINDOWS.read_text()
        start = windows.index("inline bool PinnedDownloads::Allows(")
        methods = windows[start : windows.index("inline bool PinnedDownloads::Includes(", start)]
        mac = MAC.read_text()
        start = mac.index("  AvenDownloads(AVEngineImpl*")
        constructor = mac[start : mac.index("  void Refresh()", start)]
        self.assertNotIn("ContentSettingsType::AUTOMATIC_DOWNLOADS", mac)
        index = (ROOT / "platforms/desktop/chromium/download_index.cc").read_text()
        start = index.index("  void Observe(std::string profile_id, Profile* profile)")
        observe = index[start : index.index("\n  }", start) + 4]
        peers = r"""
#include <cassert>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <vector>

namespace base {
struct Uuid {
  bool valid;
  static Uuid ParseCaseInsensitive(std::string_view id) { return {!id.empty()}; }
  bool is_valid() const { return valid; }
};
struct Value {
  int number;
  bool integer = true;
  std::optional<int> GetIfInt() const {
    if (integer) return number;
    return std::nullopt;
  }
};
}
enum class ContentSettingsType { AUTOMATIC_DOWNLOADS };
enum { CONTENT_SETTING_ALLOW = 1, CONTENT_SETTING_BLOCK = 2, CONTENT_SETTING_ASK = 3 };
namespace content_settings {
struct WebsiteSettingsRegistry {
  static WebsiteSettingsRegistry* GetInstance() {
    static WebsiteSettingsRegistry registry;
    return &registry;
  }
  const auto* Get(ContentSettingsType) { return this; }
  std::string_view default_value_pref_name() const { return "downloads"; }
};
}
struct Prefs {
  base::Value fallback{CONTENT_SETTING_ASK};
  int writes = 0;
  bool registered = true, present = true;
  const Prefs* FindPreference(std::string_view key) const {
    return key == "downloads" && registered ? this : nullptr;
  }
  const base::Value* GetDefaultPrefValue(std::string_view key) const {
    assert(registered && key == "downloads");
    return present ? &fallback : nullptr;
  }
  void SetDefaultPrefValue(std::string_view key, base::Value value) {
    assert(key == "downloads");
    ++writes;
    fallback = value;
  }
};
using PrefService = Prefs;
struct Profile;
namespace content {
struct DownloadManager {
  Profile* owner;
  Profile* GetBrowserContext() { return owner; }
};
}
struct Profile {
  bool regular = true, enrolled = false;
  bool history = true, service = true;
  int manager_lookups = 0;
  Prefs defaults;
  Prefs* prefs = &defaults;
  content::DownloadManager manager{this};
  bool IsRegularProfile() { return regular; }
  bool IsOffTheRecord() { return !regular; }
  Prefs* GetPrefs() { return prefs; }
  auto* GetDownloadManager() { ++manager_lookups; return &manager; }

  // Simulate overrides outside the fallback store. The implementation has
  // no write API here for site rules, user choices or managed restrictions.
  std::optional<int> site, user, managed;
  int Effective() const {
    return managed.value_or(site.value_or(user.value_or(prefs->fallback.number)));
  }
};
#include "platforms/desktop/chromium/automatic_downloads.h"

bool IsPinnedPrivateBrowserContext(Profile* p) { return p && !p->regular && p->enrolled; }
namespace download {
struct AllDownloadItemNotifier {
  struct Observer {};
  content::DownloadManager* manager;
  AllDownloadItemNotifier(content::DownloadManager* m, Observer*) : manager(m) {}
  auto* GetManager() { return manager; }
};
}
namespace aven {
struct PinnedDownloads : download::AllDownloadItemNotifier::Observer {
  enum class Scope { kRegular, kPrivate };
  Scope scope_ = Scope::kRegular;
  struct Timer { void Stop() {} } publish_timer_;
  std::vector<int> visible_tokens_;
  std::map<std::string, std::pair<std::wstring, int>> completed_files_;
  std::optional<download::AllDownloadItemNotifier> notifier_;
  auto* Manager() { return notifier_ ? notifier_->GetManager() : nullptr; }
  bool Allows(Profile*) const;
  bool SetProfile(Profile*);
};
WINDOWS_BINDING
}
struct DownloadCoreService {
  enum class DownloadHistoryLoadTrigger { kDownloadsPage };
  void InitializeHistory(DownloadHistoryLoadTrigger) {}
};
struct DownloadCoreServiceFactory {
  static DownloadCoreService* GetForBrowserContext(Profile* profile) {
    static DownloadCoreService service;
    return profile->service ? &service : nullptr;
  }
};
enum class ServiceAccessType { EXPLICIT_ACCESS };
struct HistoryServiceFactory {
  static bool GetForProfile(Profile* profile, ServiceAccessType) { return profile->history; }
};
namespace aven {
#define BUILDFLAG(name) 1
struct Index {
  struct Observer {
    Observer(Index&, std::string, content::DownloadManager*) {}
    void Start() {}
  };
  std::optional<bool> backend_ready_;
  std::set<std::string> closing_private_;
  struct Factory {
    Index* owner;
    Index* GetWeakPtr() { return owner; }
  } weak_{this};
  std::map<std::string, Profile*> waiting_profiles_;
  std::map<std::string, std::unique_ptr<Observer>> observers_;
  BACKGROUND_BINDING
};
#undef BUILDFLAG
}
struct AVEngineImpl {};
struct NSString {};
struct AvenDownloads : download::AllDownloadItemNotifier::Observer {
  AVEngineImpl* engine_;
  NSString* profile_id_;
  download::AllDownloadItemNotifier notifier_;
  void PublishAll() {}
  MAC_BINDING
};
int main() {
  Profile normal, other, session;
  session.regular = false;
  Profile background;
  aven::Index index;
  index.Observe("background", &background);
  assert(background.Effective() == CONTENT_SETTING_ALLOW && !background.manager_lookups);
  assert(index.waiting_profiles_.at("background") == &background && index.observers_.empty());
  Profile mismatch;
  index.Observe("background", &mismatch);
  index.Observe("", &mismatch);
  index.closing_private_.insert("closing");
  index.Observe("closing", &mismatch);
  assert(!mismatch.defaults.writes && !mismatch.manager_lookups);
  index.backend_ready_ = false;
  Profile unavailable;
  index.Observe("unavailable", &unavailable);
  assert(unavailable.Effective() == CONTENT_SETTING_ALLOW && !unavailable.manager_lookups);
  index.backend_ready_ = true;
  Profile no_history, no_service;
  no_history.history = false;
  no_service.service = false;
  index.Observe("no-history", &no_history);
  index.Observe("no-service", &no_service);
  assert(no_history.Effective() == CONTENT_SETTING_ALLOW && !no_history.manager_lookups);
  assert(no_service.Effective() == CONTENT_SETTING_ALLOW && !no_service.manager_lookups);
  assert(index.observers_.empty());
  index.Observe("session", &session);
  assert(!session.defaults.writes);
  index.Observe("background", &background);
  assert(background.manager_lookups == 1 && index.observers_.contains("background"));
  assert(background.Effective() == CONTENT_SETTING_ALLOW && background.defaults.writes == 1);
  aven::PinnedDownloads downloads;
  assert(downloads.SetProfile(&background));
  downloads.completed_files_["saved"] = {L"test.png", 1};
  assert(background.defaults.writes == 1 && downloads.SetProfile(nullptr));
  assert(downloads.completed_files_.empty());
  assert(!downloads.SetProfile(nullptr));
  assert(!downloads.SetProfile(&session));
  assert(downloads.SetProfile(&normal));
  assert(normal.Effective() == CONTENT_SETTING_ALLOW);
  assert(!downloads.SetProfile(&normal) && normal.defaults.writes == 1);
  other.manager.owner = &normal;
  assert(downloads.SetProfile(&other));
  assert(other.defaults.writes == 0 && !downloads.Manager());
  AvenDownloads mismatched(nullptr, &other, nullptr);
  assert(other.defaults.writes == 0);
  other.manager.owner = &other;
  other.user = CONTENT_SETTING_BLOCK;
  assert(downloads.SetProfile(&other));
  assert(other.Effective() == CONTENT_SETTING_BLOCK);
  other.user = CONTENT_SETTING_ASK;
  assert(downloads.SetProfile(nullptr));
  assert(downloads.SetProfile(&other));
  assert(other.Effective() == CONTENT_SETTING_ASK);
  other.user.reset();
  assert(other.Effective() == CONTENT_SETTING_ALLOW && other.defaults.writes == 1);

  aven::PinnedDownloads private_downloads;
  private_downloads.scope_ = aven::PinnedDownloads::Scope::kPrivate;
  assert(!private_downloads.SetProfile(&normal));
  assert(!private_downloads.SetProfile(&session) && session.defaults.writes == 0);
  session.enrolled = true;
  Profile parent;
  session.prefs = parent.GetPrefs();
  session.site = CONTENT_SETTING_BLOCK;
  assert(private_downloads.SetProfile(&session));
  assert(session.Effective() == CONTENT_SETTING_BLOCK && !parent.site && !parent.user);
  session.site.reset();
  assert(session.Effective() == CONTENT_SETTING_ALLOW);
  session.user = CONTENT_SETTING_BLOCK;
  assert(private_downloads.SetProfile(nullptr));
  assert(!private_downloads.Manager() && parent.Effective() == CONTENT_SETTING_ALLOW);

  Profile mac;
  mac.site = CONTENT_SETTING_ALLOW;
  mac.managed = CONTENT_SETTING_BLOCK;
  AvenDownloads watch(nullptr, &mac, nullptr);
  assert(mac.Effective() == CONTENT_SETTING_BLOCK);
  mac.managed.reset();
  assert(mac.Effective() == CONTENT_SETTING_ALLOW);
  mac.site.reset();
  assert(mac.Effective() == CONTENT_SETTING_ALLOW);
  mac.user = CONTENT_SETTING_BLOCK;
  AvenDownloads rewatch(nullptr, &mac, nullptr);
  assert(mac.Effective() == CONTENT_SETTING_BLOCK && mac.defaults.writes == 1);
  Profile restart;
  restart.user = mac.user;
  AvenDownloads restored(nullptr, &restart, nullptr);
  assert(restart.Effective() == CONTENT_SETTING_BLOCK);
  restart.user.reset();
  assert(restart.Effective() == CONTENT_SETTING_ALLOW);
  Profile restricted;
  restricted.defaults.fallback.number = CONTENT_SETTING_BLOCK;
  assert(downloads.SetProfile(&restricted));
  assert(restricted.Effective() == CONTENT_SETTING_BLOCK && restricted.defaults.writes == 0);
  Profile malformed;
  malformed.defaults.registered = false;
  aven::ApplyAutomaticDownloadDefault(&malformed, &malformed.manager);
  malformed.defaults.registered = true;
  malformed.defaults.present = false;
  aven::ApplyAutomaticDownloadDefault(&malformed, &malformed.manager);
  malformed.defaults.present = true;
  malformed.defaults.fallback.integer = false;
  aven::ApplyAutomaticDownloadDefault(&malformed, &malformed.manager);
  assert(malformed.defaults.writes == 0);
  Profile legacy;
  legacy.user = CONTENT_SETTING_ALLOW;
  AvenDownloads upgraded(nullptr, &legacy, nullptr);
  assert(legacy.user == CONTENT_SETTING_ALLOW && legacy.defaults.writes == 1);
}
"""
        includes = re.findall(r'^#include "([^"]+)"', HEADER.read_text(), re.MULTILINE)
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            peers.replace("WINDOWS_BINDING", methods)
            .replace("BACKGROUND_BINDING", observe)
            .replace("MAC_BINDING", constructor),
            {name: "" for name in includes},
        )
