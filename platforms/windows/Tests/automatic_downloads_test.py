"""Exercise Windows profile binding and download defaults with inert peers."""

import unittest
from pathlib import Path

import links_settings_test


class AutomaticDownloadsTests(unittest.TestCase):
    def test_default_only_for_bound_profiles(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/pinned_downloads.h").read_text()
        begin = source.index("inline bool PinnedDownloads::Allows(")
        methods = source[begin : source.index("inline bool PinnedDownloads::Includes(", begin)]
        fixture = r"""
#include <cassert>
#include <optional>
#include <string_view>
#include <vector>

namespace base {
struct Value { int number; };
}
enum class ContentSettingsType { AUTOMATIC_DOWNLOADS };
enum { CONTENT_SETTING_ALLOW = 1, CONTENT_SETTING_ASK = 3 };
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
  int fallback = CONTENT_SETTING_ASK;
  int writes = 0;
  void SetDefaultPrefValue(std::string_view key, base::Value value) {
    assert(key == "downloads");
    ++writes;
    fallback = value.number;
  }
};
struct Profile;
namespace content {
struct DownloadManager {
  Profile* owner;
  Profile* GetBrowserContext() { return owner; }
};
}
struct Profile {
  bool regular = true, enrolled = false;
  Prefs prefs;
  content::DownloadManager manager{this};
  bool IsRegularProfile() { return regular; }
  bool IsOffTheRecord() { return !regular; }
  Prefs* GetPrefs() { return &prefs; }
  auto* GetDownloadManager() { return &manager; }
};
bool IsPinnedPrivateBrowserContext(Profile* p) { return p && !p->regular && p->enrolled; }
namespace download {
struct AllDownloadItemNotifier {
  struct Observer {};
  content::DownloadManager* manager;
  AllDownloadItemNotifier(content::DownloadManager* m, Observer*) : manager(m) {}
};
}
struct PinnedDownloads : download::AllDownloadItemNotifier::Observer {
  enum class Scope { kRegular, kPrivate };
  Scope scope_ = Scope::kRegular;
  struct Timer { void Stop() {} } publish_timer_;
  std::vector<int> visible_tokens_;
  std::optional<download::AllDownloadItemNotifier> notifier_;
  auto* Manager() { return notifier_ ? notifier_->manager : nullptr; }
  bool Allows(Profile*) const;
  bool SetProfile(Profile*);
};
ACTUAL
int main() {
  Profile normal, other, session;
  session.regular = false;
  PinnedDownloads downloads;
  assert(!downloads.SetProfile(nullptr));
  assert(!downloads.SetProfile(&session));
  assert(downloads.SetProfile(&normal));
  assert(normal.prefs.fallback == CONTENT_SETTING_ALLOW);
  assert(!downloads.SetProfile(&normal) && normal.prefs.writes == 1);
  other.manager.owner = &normal;
  assert(downloads.SetProfile(&other));
  assert(other.prefs.writes == 0 && !downloads.Manager());
  downloads.scope_ = PinnedDownloads::Scope::kPrivate;
  assert(!downloads.SetProfile(&normal));
  assert(!downloads.SetProfile(&session) && session.prefs.writes == 0);
  session.enrolled = true;
  assert(downloads.SetProfile(&session));
  assert(session.prefs.fallback == CONTENT_SETTING_ALLOW);
  assert(downloads.SetProfile(nullptr));
  assert(normal.prefs.writes == 1 && session.prefs.writes == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", methods))
