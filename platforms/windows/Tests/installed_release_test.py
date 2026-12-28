"""Exercise the Windows receipt owner with synthetic, in-memory handles."""

import unittest

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.application_quit_test import body


class InstalledReleaseTests(unittest.TestCase):
    def test_approval_consumption_and_failed_reads(self):
        source = (links_settings_test.ROOT / "platforms/windows/chromium/browser_updates.h").read_text()
        methods = "\n".join(
            body(source, name)
            for name in (
                "bool CommitForShutdown()",
                "static void SaveReceipt(",
                "static std::string ConsumeReceipt(",
                "bool TakeReleasePublication()",
                "std::string TakeReceipt()",
            )
        )
        program = r"""
#include <cassert>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <string>
#include <utility>
using DWORD = unsigned;
struct LARGE_INTEGER { int64_t QuadPart; };
struct FILE_DISPOSITION_INFO { bool dispose; };
enum { TRUE = 1, GENERIC_READ = 2, GENERIC_WRITE = 4, DELETE = 8,
       CREATE_NEW, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL = 16,
       FILE_FLAG_OPEN_REPARSE_POINT = 32, FileDispositionInfo = 64 };
struct Storage {
  std::string bytes;
  bool exists = false, consent = true, regular = true, dispose = true, write = true;
} disk;
int CreateFileW(const char*, int, int, void*, int operation, int flags, void*) {
  assert(flags & FILE_FLAG_OPEN_REPARSE_POINT);
  if (operation == CREATE_NEW && disk.exists) return 0;
  if (operation == OPEN_EXISTING && !disk.exists) return 0;
  disk.exists = true;
  return 2;
}
bool SetFileInformationByHandle(int handle, int, FILE_DISPOSITION_INFO* info, int) {
  assert(handle == 2 && info->dispose);
  if (!disk.dispose) return false;
  disk.exists = false;
  return true;
}
bool WriteFile(int handle, const char* bytes, DWORD count, DWORD* written, void*) {
  *written = count;
  if (handle == 1) return disk.consent;
  if (!disk.write) return false;
  disk.bytes.assign(bytes, count);
  return true;
}
bool ReadFile(int, char* bytes, DWORD count, DWORD* read, void*) {
  assert(count <= 131072 && count == disk.bytes.size());
  std::memcpy(bytes, disk.bytes.data(), count);
  *read = count;
  return true;
}
bool FlushFileBuffers(int) { return true; }
bool GetFileSizeEx(int, LARGE_INTEGER* size) {
  size->QuadPart = disk.bytes.size();
  return true;
}
namespace base {
struct FilePath {
  FilePath AppendASCII(const char*) const { return {}; }
  std::string value() const { return "fixture"; }
};
struct DictValue {
  std::string payload;
  void Set(const char*, const std::string& value) { payload += value; }
};
std::optional<std::string> WriteJson(DictValue d) { return d.payload; }
namespace win {
struct ScopedHandle {
  int file;
  int get() const { return file; }
  void Close() { file = 0; }
};
}
}
struct Slot { base::FilePath directory; };
struct Request { base::win::ScopedHandle approval{1}; Slot current; Slot* slot = &current; };
struct State {
  bool restarting_ = false, ready = true, release_pending_ = true;
  std::string receipt_;
  bool Ready() const { return ready; }
  static bool Regular(int file) { return file == 2 && disk.regular; }
  std::unique_ptr<Request> request_ = std::make_unique<Request>();
  struct Event { std::string version = "1.2.3", notes = "Good"; } event_;
  METHODS
};
int main() {
  State veto;
  assert(!veto.CommitForShutdown() && !disk.exists);
  veto.restarting_ = true;
  veto.ready = false;
  assert(!veto.CommitForShutdown() && !disk.exists);
  veto.ready = true;
  disk.consent = false;
  assert(!veto.CommitForShutdown() && !disk.exists);
  disk.consent = true;
  State shutdown;
  shutdown.restarting_ = true;
  assert(shutdown.CommitForShutdown() && disk.exists);
  State::SaveReceipt({}, "replacement");
  assert(disk.bytes == "1.2.3Good");
  disk.dispose = false;
  assert(State::ConsumeReceipt({}).empty() && disk.exists);
  disk.dispose = true;
  disk.regular = false;
  assert(State::ConsumeReceipt({}).empty() && disk.exists);
  disk.regular = true;
  State launch;
  launch.receipt_ = State::ConsumeReceipt({});
  assert(launch.TakeReleasePublication() && !launch.TakeReleasePublication());
  assert(launch.TakeReceipt() == "1.2.3Good" && launch.TakeReceipt().empty());
  assert(State::ConsumeReceipt({}).empty() && !disk.exists);
  disk.bytes.assign(131073, 'X');
  disk.exists = true;
  assert(State::ConsumeReceipt({}).empty() && !disk.exists);
  disk.write = false;
  State::SaveReceipt({}, "incomplete");
  assert(!disk.exists);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, program.replace("METHODS", methods))

    def test_busy_installer_handoff_retries_without_early_publication(self):
        source = (links_settings_test.ROOT / "platforms/windows/chromium/browser_updates.h").read_text()
        finish = body(source, "void SetupFinished(")
        program = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <string>
#include <utility>
#define FROM_HERE 0
namespace base {
int Milliseconds(int n) { return n; }
std::wstring UTF8ToWide(const std::string& s) { return {s.begin(), s.end()}; }
}
struct WindowsBrowserUpdates {
  struct SetupResult {
    bool guard_busy = true, configured = true, slot = false;
    std::string version, failure, receipt;
    std::wstring error;
  };
  enum class Phase { kSetup, kIdle };
  Phase phase_ = Phase::kSetup;
  uint64_t generation_ = 1;
  int checks = 0, publications = 0;
  unsigned handoff_retries_ = 2;
  bool stopping_ = false, automatic_ = true, release_pending_ = false;
  bool configured_ = false, slot_ = false;
  std::wstring status_, last_failure_;
  std::string installed_version_, receipt_;
  struct Parse {
    struct Result { std::string error; };
    Result* Run(std::string, std::string) { return nullptr; }
  } parse_;
  struct Timer {
    std::function<void()> pending;
    void Start(int, int delay, WindowsBrowserUpdates* target,
               void (WindowsBrowserUpdates::*action)()) {
      assert(!pending && delay == 250);
      pending = [=] { (target->*action)(); };
    }
    void Tick() { std::exchange(pending, {})(); }
  } setup_retry_;
  void Setup() { assert(phase_ == Phase::kSetup); ++generation_; }
  void Notify() { ++publications; }
  void Check() { ++checks; }
  void Schedule() {}
  FINISH
};
int main() {
  WindowsBrowserUpdates updates;
  WindowsBrowserUpdates::SetupResult free;
  free.guard_busy = false;
  free.version = "1.2.3";
  free.slot = true;
  free.receipt = "matched";
  updates.SetupFinished(1, {});
  assert(!updates.publications && !updates.checks && !updates.release_pending_);
  updates.setup_retry_.Tick();
  updates.SetupFinished(1, free);
  assert(!updates.publications);  // Stale completion.
  updates.SetupFinished(2, free);
  assert(updates.publications == 1 && updates.release_pending_ && updates.checks == 1);
  assert(updates.receipt_ == "matched" && !updates.setup_retry_.pending);
  WindowsBrowserUpdates exhausted;
  for (int i = 1; i <= 2; ++i) {
    exhausted.SetupFinished(i, {});
    assert(!exhausted.publications && !exhausted.checks);
    exhausted.setup_retry_.Tick();
  }
  exhausted.SetupFinished(3, {});
  assert(!exhausted.setup_retry_.pending && exhausted.publications == 1 && !exhausted.slot_);
  WindowsBrowserUpdates stopped;
  stopped.stopping_ = true;
  stopped.SetupFinished(1, {});
  assert(!stopped.setup_retry_.pending && !stopped.publications);
  WindowsBrowserUpdates failed;
  free.failure = "failure";
  failed.SetupFinished(1, free);
  assert(!failed.setup_retry_.pending && failed.receipt_.empty());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, program.replace("FINISH", finish))

    def test_replacement_primary_receives_cached_content_only_once(self):
        source = (links_settings_test.ROOT / "platforms/windows/chromium/window.cc").read_text()
        publish = body(source, "void PublishInstalledRelease()")
        snapshot = body(source, "struct ReleaseSnapshot {")
        program = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>
namespace base {
std::wstring UTF8ToWide(const std::string& s) { return {s.begin(), s.end()}; }
std::string WideToUTF8(const wchar_t*) { return "https://example.invalid"; }
}
namespace version_info { std::string GetVersionNumber() { return "155"; } }
struct GURL {
  explicit GURL(std::string) {}
  bool is_valid() const { return true; }
  bool SchemeIs(const char*) const { return true; }
  bool has_username() const { return false; }
  bool has_password() const { return false; }
};
int GetForegroundWindow() { return 1; }
bool IsWindowEnabled(int) { return true; }
struct ReleaseBlockDisplay { int32_t kind; const wchar_t* text; const wchar_t* url; };
struct Desktop { struct ReleaseBlock { int32_t kind; std::string text, url; }; };
struct Updates {
  bool pending = true;
  bool TakeReleasePublication() { return std::exchange(pending, false); }
  std::string installed_version() { return "1.2.3"; }
  std::string TakeReceipt() { return "receipt"; }
};
using Open = bool (*)(void*, const wchar_t*);
struct Context { bool closed = false, retiring = false; uint64_t release_revision = 0; };
struct WindowsWindow {
  SNAPSHOT;
  std::shared_ptr<const ReleaseSnapshot> release_snapshot_;
  int reads = 0, links = 0, host_ = 0;
  bool release_delivered_ = false;
  uint64_t release_revision_ = 0;
  Updates storage;
  Updates* browser_updates_ = &storage;
  Context* primary_context_ = nullptr;
  static inline WindowsWindow* active = nullptr;
  template<typename T> static T* CallbackWindow(void*) { return active; }
  bool IsPinnedRegularOwner() const { return true; }
  struct Weak { bool GetWeakPtr() const { return true; } } weak_factory_;
  void* PresentationContext() { return primary_context_; }
  bool Submit(GURL, bool) { ++links; return true; }
  std::function<bool(int,void*,const wchar_t*,const wchar_t*,const ReleaseBlockDisplay*,
                     size_t,bool,Open)> set_installed_release_;
  std::vector<Desktop::ReleaseBlock> InstalledRelease(std::string receipt, std::string version) {
    assert(receipt == "receipt" && version == "1.2.3");
    ++reads;
    return {{0,"Title",""}};
  }
  PUBLISH
};
int main() {
  WindowsWindow window;
  WindowsWindow::active = &window;
  Context original, replacement;
  int calls = 0;
  Open link = nullptr;
  window.set_installed_release_ = [&](int,void* context,const wchar_t* version,
                                     const wchar_t*,const ReleaseBlockDisplay* rows,
                                     size_t count,bool first,Open action) {
    assert(std::wstring(version) == L"1.2.3" && count == 1 && std::wstring(rows[0].text) == L"Title");
    assert(first == (context == &original));
    link = action;
    ++calls;
    window.PublishInstalledRelease();  // Reentrant layout must not re-bind.
    return calls != 1;
  };
  window.PublishInstalledRelease(); // Prepared before any presentation.
  assert(window.reads == 1 && calls == 0);
  window.host_ = 1;
  window.primary_context_ = &original;
  window.PublishInstalledRelease();
  assert(calls == 1 && !window.release_delivered_); // Refusal is retryable.
  window.PublishInstalledRelease();
  window.PublishInstalledRelease();
  assert(calls == 2 && window.release_delivered_);
  original.retiring = true;
  window.primary_context_ = &replacement;
  window.PublishInstalledRelease();
  window.PublishInstalledRelease();
  assert(calls == 3 && window.reads == 1);
  assert(!link(&original,L"https://example.invalid") && !window.links);
  assert(link(&replacement,L"https://example.invalid") && window.links == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, program.replace("SNAPSHOT", snapshot).replace("PUBLISH", publish)
        )
