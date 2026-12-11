#define AVEN_SPACE_VAULT_TESTING
#include "../chromium/vault_files.h"

#include <tlhelp32.h>

#include <atomic>
#include <cstdio>
#include <thread>

using namespace aven::windows;

namespace {
class SurfaceWatch {
 public:
  explicit SurfaceWatch(std::wstring image) : image_(std::move(image)) {
    stop_.reset(CreateEventW(nullptr, TRUE, FALSE, nullptr));
    started_.reset(CreateEventW(nullptr, TRUE, FALSE, nullptr));
    if (!stop_ || !started_)
      return;
    thread_ = std::thread([this] {
      current_ = this;
      const HWINEVENTHOOK foreground =
          SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                          nullptr, &Event, 0, 0, WINEVENT_OUTOFCONTEXT);
      const HWINEVENTHOOK shown =
          SetWinEventHook(EVENT_OBJECT_SHOW, EVENT_OBJECT_SHOW, nullptr, &Event,
                          0, 0, WINEVENT_OUTOFCONTEXT);
      valid_ = foreground && shown;
      WNDCLASSW type{};
      type.hInstance = GetModuleHandleW(nullptr);
      type.lpfnWndProc = &Witness;
      type.lpszClassName = L"AvenOwnedProviderFocusWitness";
      const ATOM registered = valid_ ? RegisterClassW(&type) : 0;
      if (registered) {
        witness_ = CreateWindowExW(
            WS_EX_TOOLWINDOW, type.lpszClassName, L"Aven provider focus check",
            WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 240, 120,
            nullptr, nullptr, type.hInstance, nullptr);
      }
      LASTINPUTINFO input{sizeof(input)};
      if (witness_ && GetLastInputInfo(&input)) {
        initial_input_ = input.dwTime;
        // One setup attempt only; never repair foreground during the test.
        baseline_ = SetWindowPos(witness_, nullptr, 0, 0, 0, 0,
                                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                                     SWP_NOACTIVATE | SWP_SHOWWINDOW) &&
                    IsWindowVisible(witness_) &&
                    SetForegroundWindow(witness_) &&
                    GetForegroundWindow() == witness_;
      }
      tracking_ = baseline_;
      phase_ = "no-provider-baseline";
      const ULONGLONG baseline_end = GetTickCount64() + 250;
      while (tracking_ && GetTickCount64() < baseline_end) {
        Pump();
        Sample();
        Sleep(10);
      }
      SetEvent(started_.get());
      while (WaitForSingleObject(stop_.get(), 10) == WAIT_TIMEOUT) {
        Pump();
        Sample();
        Inspect(GetForegroundWindow(), true, 0xF0000001, 0, 0);
        EnumWindows(&Visible, reinterpret_cast<LPARAM>(this));
      }
      tracking_ = false;
      if (witness_)
        DestroyWindow(witness_);
      if (registered)
        UnregisterClassW(type.lpszClassName, type.hInstance);
      if (foreground)
        UnhookWinEvent(foreground);
      if (shown)
        UnhookWinEvent(shown);
      current_ = nullptr;
    });
  }
  ~SurfaceWatch() {
    if (stop_)
      SetEvent(stop_.get());
    if (thread_.joinable())
      thread_.join();
  }
  bool ready() const {
    return started_ &&
           WaitForSingleObject(started_.get(), 5000) == WAIT_OBJECT_0 &&
           valid_ && baseline_ && retained();
  }
  bool clean() const {
    Sleep(30);
    return valid_ && !violation_;
  }
  void Phase(const char* phase) {
    phase_ = phase;
    std::fprintf(stdout,
                 "PHASE %llu %s foreground=%p lost=%d external_input=%d "
                 "properties_valid=%d\n",
                 GetTickCount64(), phase,
                 static_cast<void*>(GetForegroundWindow()), lost_.load(),
                 input_changed_.load(), properties_valid_.load());
    std::fflush(stdout);
  }
  bool retained() const {
    return !lost_ && !input_changed_ && properties_valid_;
  }

 private:
  static void Pump() {
    MSG message{};
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessageW(&message);
    }
  }
  static LRESULT CALLBACK Witness(HWND window,
                                  UINT message,
                                  WPARAM wparam,
                                  LPARAM lparam) {
    if (current_ && (message == WM_ACTIVATE || message == WM_SETFOCUS ||
                     message == WM_KILLFOCUS)) {
      current_->Trace(message, window, wparam);
      if (current_->tracking_ &&
          ((message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) ||
           message == WM_KILLFOCUS))
        current_->lost_ = true;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }
  void Trace(DWORD event, HWND window, WPARAM detail = 0) {
    if (timeline_records_++ >= 96)
      return;
    DWORD pid = 0;
    std::array<wchar_t, 128> type{};
    space_vault::Handle process;
    if (window) {
      GetWindowThreadProcessId(window, &pid);
      process.reset(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid));
      if (!pid || !process ||
          !GetClassNameW(window, type.data(), static_cast<int>(type.size())))
        properties_valid_ = false;
    }
    LASTINPUTINFO input{sizeof(input)};
    const bool input_ok = GetLastInputInfo(&input);
    if (!input_ok)
      properties_valid_ = false;
    const auto birth = space_vault::Birth(process.get());
    if (window && !birth)
      properties_valid_ = false;
    std::fprintf(
        stdout,
        "FOCUS tick=%llu phase=%s event=%lu detail=%llu hwnd=%p pid=%lu "
        "birth=%llu "
        "class=%ls foreground=%p witness=%p input_ok=%d input=%lu "
        "initial=%lu\n",
        GetTickCount64(), phase_.load(), event,
        static_cast<unsigned long long>(detail), static_cast<void*>(window),
        pid, static_cast<unsigned long long>(birth), type.data(),
        static_cast<void*>(GetForegroundWindow()), static_cast<void*>(witness_),
        input_ok, input.dwTime, initial_input_);
    std::fflush(stdout);
  }
  void Sample() {
    const HWND foreground = GetForegroundWindow();
    LASTINPUTINFO input{sizeof(input)};
    if (!GetLastInputInfo(&input))
      properties_valid_ = false;
    else if (tracking_ && input.dwTime != initial_input_)
      input_changed_ = true;
    if (tracking_ && foreground != witness_)
      lost_ = true;
    if (!last_foreground_ || *last_foreground_ != foreground) {
      last_foreground_ = foreground;
      Trace(0xF0000003, foreground);
    }
  }
  static void CALLBACK Event(HWINEVENTHOOK,
                             DWORD event,
                             HWND window,
                             LONG object,
                             LONG child,
                             DWORD,
                             DWORD) {
    if (current_ && event == EVENT_SYSTEM_FOREGROUND) {
      current_->Trace(event, window);
      if (current_->tracking_ && window != current_->witness_)
        current_->lost_ = true;
    }
    if (current_ && (event == EVENT_SYSTEM_FOREGROUND ||
                     (object == OBJID_WINDOW && child == CHILDID_SELF &&
                      GetAncestor(window, GA_ROOT) == window)))
      current_->Inspect(window, true, event, object, child);
  }
  static BOOL CALLBACK Visible(HWND window, LPARAM value) {
    if (IsWindowVisible(window))
      reinterpret_cast<SurfaceWatch*>(value)->Inspect(window, true, 0xF0000002,
                                                      0, 0);
    return TRUE;
  }
  void Inspect(HWND window,
               bool relevant,
               DWORD event,
               LONG object,
               LONG child) {
    if (!window || !relevant)
      return;
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    space_vault::Handle process(
        OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid));
    std::array<wchar_t, 32768> path{};
    DWORD size = static_cast<DWORD>(path.size());
    if (process &&
        QueryFullProcessImageNameW(process.get(), 0, path.data(), &size) &&
        size == image_.size() &&
        CompareStringOrdinal(path.data(), static_cast<int>(size), image_.data(),
                             static_cast<int>(image_.size()),
                             TRUE) == CSTR_EQUAL) {
      violation_ = true;
      if (records_.fetch_add(1) < 32) {
        std::array<wchar_t, 128> type{};
        GetClassNameW(window, type.data(), static_cast<int>(type.size()));
        const HWND foreground = GetForegroundWindow();
        DWORD foreground_pid = 0;
        GetWindowThreadProcessId(foreground, &foreground_pid);
        std::fprintf(
            stdout,
            "SURFACE event=%lu hwnd=%p pid=%lu birth=%llu class=%ls object=%ld "
            "child=%ld "
            "visible=%d root=%p style=%llu exstyle=%llu foreground=%p "
            "foreground_pid=%lu\n",
            event, static_cast<void*>(window), pid,
            static_cast<unsigned long long>(space_vault::Birth(process.get())),
            type.data(), object, child, IsWindowVisible(window),
            static_cast<void*>(GetAncestor(window, GA_ROOT)),
            static_cast<unsigned long long>(
                GetWindowLongPtrW(window, GWL_STYLE)),
            static_cast<unsigned long long>(
                GetWindowLongPtrW(window, GWL_EXSTYLE)),
            static_cast<void*>(foreground), foreground_pid);
        std::fflush(stdout);
      }
    }
  }
  inline static SurfaceWatch* current_ = nullptr;
  std::wstring image_;
  space_vault::Handle stop_, started_;
  std::thread thread_;
  std::atomic<bool> valid_{false}, violation_{false};
  std::atomic<unsigned> records_{0};
  HWND witness_ = nullptr;
  DWORD initial_input_ = 0;
  unsigned timeline_records_ = 0;
  bool tracking_ = false;
  std::optional<HWND> last_foreground_;
  std::atomic<const char*> phase_{"witness-setup"};
  std::atomic<bool> baseline_{false}, lost_{false}, input_changed_{false};
  std::atomic<bool> properties_valid_{true};
};

struct ReceiverState {
  DWORD pid = 0;
  unsigned count = 0;
  static BOOL CALLBACK Inspect(HWND window, LPARAM value) {
    auto& state = *reinterpret_cast<ReceiverState*>(value);
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    std::array<wchar_t, 128> type{};
    if (pid == state.pid &&
        GetClassNameW(window, type.data(), static_cast<int>(type.size())) &&
        space_vault::TextEquals(type, L"#32770"))
      ++state.count;
    return TRUE;
  }
};
bool ReceiverIsNoninteractive(const space_vault::Provider& provider) {
  const HWND receiver = provider.receiver_window();
  ReceiverState state{provider.pid()};
  if (!receiver || !provider.isolated_desktop() ||
      !EnumWindows(&ReceiverState::Inspect, reinterpret_cast<LPARAM>(&state)))
    return false;
  const HDESK forbidden = OpenDesktopW(provider.desktop_name().c_str(), 0,
                                       FALSE, DESKTOP_SWITCHDESKTOP);
  const DWORD access_error = GetLastError();
  if (forbidden) {
    CloseDesktop(forbidden);
    return false;
  }
  std::fprintf(
      stdout,
      "OBS isolated desktop=%ls receiver=%p pid=%lu style=%llu "
      "input_receiver_dialogs=%u no_switch_error=%lu "
      "UOI_IO=0 inherit=0 policy=exact own_desktop_enumeration=1\n",
      provider.desktop_name().c_str(), static_cast<void*>(receiver),
      provider.pid(),
      static_cast<unsigned long long>(GetWindowLongPtrW(receiver, GWL_STYLE)),
      state.count, access_error);
  return state.count == 0 && !IsWindowVisible(receiver) &&
         !IsWindowEnabled(receiver) &&
         (GetWindowLongPtrW(receiver, GWL_STYLE) & WS_DISABLED) &&
         (GetWindowLongPtrW(receiver, GWL_EXSTYLE) & WS_EX_NOACTIVATE) &&
         access_error == ERROR_ACCESS_DENIED;
}
bool DesktopRetired(const space_vault::Provider& provider) {
  if (provider.desktop_handle())
    return false;
  const auto deadline = GetTickCount64() + 3000;
  do {
    const auto exists =
        space_vault::PrivateDesktop::Exists(provider.desktop_name());
    if (!exists)
      return false;
    if (!*exists)
      return true;
    Sleep(10);
  } while (GetTickCount64() < deadline);
  return false;
}

std::optional<std::array<uint8_t, 32>> ParseExpectedSHA(std::wstring_view hex) {
  if (hex.size() != 64)
    return std::nullopt;
  std::array<uint8_t, 32> result{};
  const auto digit = [](wchar_t value) {
    if (value >= L'0' && value <= L'9')
      return value - L'0';
    if (value >= L'a' && value <= L'f')
      return value - L'a' + 10;
    if (value >= L'A' && value <= L'F')
      return value - L'A' + 10;
    return -1;
  };
  for (size_t index = 0; index < result.size(); ++index) {
    const int high = digit(hex[index * 2]), low = digit(hex[index * 2 + 1]);
    if (high < 0 || low < 0)
      return std::nullopt;
    result[index] = static_cast<uint8_t>(high * 16 + low);
  }
  return result;
}

bool NormalNickToken() {
  std::array<wchar_t, 256> name{};
  DWORD length = static_cast<DWORD>(name.size()), session = 0;
  return GetUserNameW(name.data(), &length) &&
         CompareStringOrdinal(name.data(), -1, L"nick", -1, TRUE) ==
             CSTR_EQUAL &&
         ProcessIdToSessionId(GetCurrentProcessId(), &session) && session == 1;
}

std::optional<std::wstring> SealedPolicy(HANDLE alias) {
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (GetSecurityInfo(alias, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr,
                      nullptr, nullptr, nullptr, &descriptor) != ERROR_SUCCESS)
    return std::nullopt;
  SECURITY_DESCRIPTOR_CONTROL control = 0;
  DWORD revision = 0;
  LPWSTR text = nullptr;
  const bool valid =
      GetSecurityDescriptorControl(descriptor, &control, &revision) &&
      (control & (SE_DACL_PRESENT | SE_DACL_PROTECTED)) ==
          (SE_DACL_PRESENT | SE_DACL_PROTECTED) &&
      ConvertSecurityDescriptorToStringSecurityDescriptorW(
          descriptor, SDDL_REVISION_1, DACL_SECURITY_INFORMATION, &text,
          nullptr);
  const std::optional<std::wstring> result =
      valid ? std::optional<std::wstring>(text) : std::nullopt;
  LocalFree(text);
  LocalFree(descriptor);
  return result;
}

bool SealedAlias(const std::wstring& profile,
                 vault_files::Identity identity,
                 const std::wstring& policy,
                 const char* phase,
                 int expected_tag,
                 bool* tagged = nullptr) {
  using namespace vault_files;
  constexpr DWORD share =
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
  auto alias = OpenNode(profile, READ_CONTROL | FILE_READ_ATTRIBUTES, share);
  BY_HANDLE_FILE_INFORMATION info{};
  const auto actual = alias ? FileIdentity(alias.get()) : std::nullopt;
  const auto acl = alias ? SealedPolicy(alias.get()) : std::nullopt;
  if (!actual || *actual != identity || !acl || *acl != policy ||
      !PrivateACL(alias.get()) ||
      !GetFileInformationByHandle(alias.get(), &info) ||
      !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY))
    return false;
  const bool reparse = info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT;
  if (tagged)
    *tagged = reparse;
  if (expected_tag >= 0 && reparse != (expected_tag != 0))
    return false;
  for (const DWORD access : {FILE_ADD_FILE, FILE_ADD_SUBDIRECTORY}) {
    auto denied = OpenNode(profile, access, share);
    const DWORD error = GetLastError();
    if (denied || error != ERROR_ACCESS_DENIED)
      return false;
  }
  if (phase) {
    std::printf(
        "ALIAS phase=%s id=%s reparse=%d add_file=5 add_subdir=5 "
        "protected=1 acl=%ls\n",
        phase, EncodeIdentity(identity).c_str(), reparse, policy.c_str());
    std::fflush(stdout);
  }
  return true;
}

bool LoadedDokan(const space_vault::Provider& provider,
                 const space_vault::Binary& dll,
                 HANDLE pinned,
                 const char* phase) {
  using namespace vault_files;
  if (!provider.Ready() ||
      GetProcessId(provider.process_handle()) != provider.pid())
    return false;
  space_vault::Handle snapshot(CreateToolhelp32Snapshot(
      TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, provider.pid()));
  MODULEENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  if (!snapshot || !Module32FirstW(snapshot.get(), &entry))
    return false;
  unsigned matches = 0;
  bool exact = false;
  const auto expected_id = FileIdentity(pinned);
  do {
    if (CompareStringOrdinal(entry.szModule, -1, L"dokan2.dll", -1, TRUE) !=
        CSTR_EQUAL)
      continue;
    ++matches;
    auto loaded = space_vault::AdmitBinary({entry.szExePath, dll.sha256});
    const auto actual_id = loaded ? FileIdentity(loaded.get()) : std::nullopt;
    exact = expected_id && actual_id && *actual_id == *expected_id &&
            CompareStringOrdinal(entry.szExePath, -1, dll.path.c_str(), -1,
                                 TRUE) == CSTR_EQUAL;
  } while (Module32NextW(snapshot.get(), &entry));
  if (GetLastError() != ERROR_NO_MORE_FILES || matches != 1 || !exact ||
      !provider.Ready() ||
      GetProcessId(provider.process_handle()) != provider.pid())
    return false;
  std::printf("DLL phase=%s pid=%lu birth=%llu path=%ls id=%s sha256=", phase,
              provider.pid(), static_cast<unsigned long long>(provider.birth()),
              dll.path.c_str(), EncodeIdentity(*expected_id).c_str());
  for (const auto byte : dll.sha256)
    std::printf("%02x", static_cast<unsigned>(byte));
  std::puts("");
  std::fflush(stdout);
  return true;
}

int SealedAliasRuntime(space_vault::Binary engine,
                       space_vault::Binary control,
                       std::array<uint8_t, 32> expected_dll) {
  using namespace vault_files;
  if (!NormalNickToken())
    return 2;
  const auto separator = engine.path.rfind(L'\\');
  if (separator == engine.path.npos)
    return 2;
  const space_vault::Binary dll{
      engine.path.substr(0, separator) + L"\\dokan2.dll", expected_dll};
  auto pinned_dll = space_vault::AdmitBinary(dll);
  if (!pinned_dll)
    return 2;
  space_vault::Provider provider(std::move(engine), std::move(control));
  std::array<wchar_t, 1024> temporary{};
  GUID id{};
  std::array<wchar_t, 39> uuid{};
  if (!GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()) ||
      FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())))
    return 3;
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-owned-provider-" + uuid.data();
  const auto cipher = root + L"\\cipher", profile = root + L"\\profile";
  const auto fail = [&](const char* stage) {
    const DWORD error = GetLastError();
    const bool unmounted =
        !provider.OwnsMount(profile) || provider.Unmount(profile);
    const bool stopped = unmounted && provider.StopWhenUnmounted();
    DWORD status = STILL_ACTIVE;
    const bool terminal =
        stopped && (!provider.process_handle() ||
                    (GetExitCodeProcess(provider.process_handle(), &status) &&
                     status == 0));
    std::fprintf(stderr,
                 "FAIL sealed-alias stage=%s win32=%lu unmounted=%d "
                 "stopped=%d provider=%lu birth=%llu actual_exit=%lu "
                 "terminal=%d owner=%lu fixture=%ls\n",
                 stage, error, unmounted, stopped, provider.pid(),
                 static_cast<unsigned long long>(provider.birth()), status,
                 terminal, GetCurrentProcessId(), root.c_str());
    std::fflush(stderr);
    // Keep the owned job alive if normal cleanup failed; the existing runner
    // retains a timed-out reproduction for reviewed cleanup instead of killing.
    while (!terminal)
      Sleep(1000);
    return 1;
  };
  StorageKey key;
  if (!Directory(root) || !Directory(cipher) || !Directory(profile) ||
      BCryptGenRandom(nullptr, key.bytes.data(),
                      static_cast<ULONG>(key.bytes.size()),
                      BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0)
    return fail("fixture");
  auto alias =
      OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
               FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  const auto alias_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  PrivateSecurity security;
  if (!alias_id || !Ordinary(alias.get(), true) || !Empty(profile) ||
      !security.Apply(alias.get(), true))
    return fail("seal-before-initialize");
  const auto policy = SealedPolicy(alias.get());
  alias.reset();
  if (!policy ||
      !SealedAlias(profile, *alias_id, *policy, "before-initialize", 0) ||
      !provider.Initialize(cipher, key.bytes) || !provider.isolated_desktop() ||
      !LoadedDokan(provider, dll, pinned_dll.get(), "before-first-mount") ||
      !SealedAlias(profile, *alias_id, *policy, "before-mount", 0))
    return fail("initialize-with-sealed-placeholder");
  const DWORD owner_pid = provider.pid();
  const uint64_t owner_birth = provider.birth();
  const auto mount = [&] {
    std::atomic<bool> clean{true};
    std::atomic<unsigned> pretag{0}, samples{0};
    std::jthread observe([&](std::stop_token stop) {
      while (!stop.stop_requested()) {
        bool tagged = false;
        if (!SealedAlias(profile, *alias_id, *policy, nullptr, -1, &tagged))
          clean = false;
        else if (!tagged)
          ++pretag;
        ++samples;
        Sleep(10);
      }
    });
    auto mounted = provider.Mount(cipher, profile, key.bytes);
    observe.request_stop();
    observe.join();
    std::printf("MOUNT samples=%u pretag_samples=%u sealed=%d mounted=%d\n",
                samples.load(), pretag.load(), clean.load(),
                mounted.has_value());
    std::fflush(stdout);
    if (!clean)
      mounted.reset();
    return mounted;
  };
  auto first = mount();
  if (!first || first->serial == alias_id->volume ||
      !PrivateACL(first->directory.get()) ||
      !SealedAlias(profile, *alias_id, *policy, "mounted", 1)) {
    first.reset();
    return fail("real-sealed-mount");
  }
  const DWORD serial = first->serial;
  if (!WriteNew(first->volume_path + L"cookie-fixture",
                "persistent private bytes") ||
      !WriteNew(first->volume_path + L"cookie-fixture:Zone.Identifier",
                "[ZoneTransfer]\r\nZoneId=3\r\n")) {
    first.reset();
    return fail("encrypted-write-and-ads");
  }
  const auto before = Snapshot(first->volume_path);
  first.reset();
  if (!before || !before->contains(L"cookie-fixture") ||
      before->at(L"cookie-fixture").streams.size() != 2 ||
      !provider.Unmount(profile) || provider.OwnsMount(profile) ||
      !Empty(profile) ||
      !SealedAlias(profile, *alias_id, *policy, "after-unmount", 0))
    return fail("normal-unmount-still-sealed");
  auto second = mount();
  if (!second || second->serial != serial || provider.pid() != owner_pid ||
      provider.birth() != owner_birth ||
      !LoadedDokan(provider, dll, pinned_dll.get(), "after-remount") ||
      !SealedAlias(profile, *alias_id, *policy, "remounted", 1)) {
    second.reset();
    return fail("real-sealed-remount");
  }
  const auto restored = Snapshot(second->volume_path);
  second.reset();
  if (!restored || !SameContents(*before, *restored) ||
      before->at(L"cookie-fixture").reference_identity !=
          restored->at(L"cookie-fixture").reference_identity ||
      !provider.Unmount(profile) || provider.OwnsMount(profile) ||
      !Empty(profile) ||
      !SealedAlias(profile, *alias_id, *policy, "after-final-unmount", 0) ||
      !provider.StopWhenUnmounted())
    return fail("sealed-remount-persistence-and-normal-stop");
  DWORD status = STILL_ACTIVE;
  if (!provider.process_handle() ||
      !GetExitCodeProcess(provider.process_handle(), &status) || status != 0 ||
      !DesktopRetired(provider) ||
      !SealedAlias(profile, *alias_id, *policy, "after-provider-exit0", 0))
    return fail("actual-normal-provider-exit0");
  // All mount/ACL proofs are complete. Restore only this exact closed empty
  // test-owned placeholder to retire the successful disposable fixture.
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
                   FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  if (!alias || FileIdentity(alias.get()) != alias_id ||
      !Ordinary(alias.get(), true) || !Empty(profile) ||
      !security.Apply(alias.get()))
    return fail("successful-fixture-cleanup-authority");
  alias.reset();
  const auto remaining = Snapshot(root);
  if (!remaining || !Retire(root, *remaining))
    return fail("successful-fixture-retirement");
  std::puts(
      "PASS headless sealed-alias initialize/mount/write/ADS/unmount/"
      "remount/physical-denial/normal-provider-exit0");
  return 0;
}
}  // namespace

int wmain(int count, wchar_t** arguments) {
  using namespace vault_files;
  const bool sealed_alias =
      count == 7 && std::wstring_view(arguments[5]) == L"--sealed-alias";
  if (count != 5 && !sealed_alias)
    return 2;
  const auto engine = ParseExpectedSHA(arguments[3]),
             control = ParseExpectedSHA(arguments[4]);
  if (!engine || !control)
    return 2;
  if (sealed_alias) {
    const auto dll = ParseExpectedSHA(arguments[6]);
    if (!dll)
      return 2;
    return SealedAliasRuntime({arguments[1], *engine}, {arguments[2], *control},
                              *dll);
  }
  SurfaceWatch surfaces(arguments[1]);
  if (!surfaces.ready()) {
    surfaces.Phase("baseline-inconclusive");
    std::fputs("INCONCLUSIVE owned foreground baseline/input/properties\n",
               stderr);
    return 3;
  }
  const HDESK caller_desktop = GetThreadDesktop(GetCurrentThreadId());
  const auto caller_desktop_name = space_vault::UserObjectName(caller_desktop);
  if (!caller_desktop_name)
    return 3;
  const auto caller_unchanged = [&] {
    return GetThreadDesktop(GetCurrentThreadId()) == caller_desktop &&
           space_vault::UserObjectName(caller_desktop) == caller_desktop_name;
  };
  space_vault::Provider provider({arguments[1], *engine},
                                 {arguments[2], *control});
  std::array<wchar_t, 1024> temporary{};
  GUID id{};
  std::array<wchar_t, 39> uuid{};
  if (!GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()) ||
      FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())))
    return 3;
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-owned-provider-" + uuid.data();
  const auto cipher = root + L"\\cipher", profile = root + L"\\profile";
  StorageKey key;
  const auto witness = [&](const char* stage) {
    const auto& value = provider.last_unmount();
    std::fprintf(stdout,
                 "OBS %s accepted=%d alias_stage=%d volume_error=%lu error=%lu "
                 "withdrawn433=%d plain_error=%lu\n",
                 stage, value.command_accepted,
                 static_cast<int>(value.alias.stage), value.alias.volume_error,
                 value.alias.error, value.alias.withdrew_device,
                 value.plain_error);
    std::fflush(stdout);
  };
  const auto fail = [&](const char* stage) {
    const DWORD error = GetLastError();
    witness(stage);
    SetLastError(error);
    std::fprintf(stderr, "FAIL %s win32=%lu\n", stage, GetLastError());
    std::fwprintf(stderr, L"Retained dummy fixture: %ls\n", root.c_str());
    return 1;
  };
  if (!Directory(root) || !Directory(cipher) || !Directory(profile) ||
      BCryptGenRandom(nullptr, key.bytes.data(),
                      static_cast<ULONG>(key.bytes.size()),
                      BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0)
    return fail("fixture");
  surfaces.Phase("before-initialize");
  if (!provider.Initialize(cipher, key.bytes))
    return fail("own-nonce-init");
  surfaces.Phase("after-initialize");
  if (!ReceiverIsNoninteractive(provider) || !caller_unchanged())
    return fail("receiver-not-isolated-or-caller-desktop-changed");
  std::printf("OBS caller desktop preserved name=%ls\n",
              caller_desktop_name->c_str());
  surfaces.Phase("before-mount");
  auto first = provider.Mount(cipher, profile, key.bytes);
  surfaces.Phase("after-mount");
  if (!first || !PrivateACL(first->directory.get()) ||
      !ReceiverIsNoninteractive(provider))
    return fail("own-nonce-mount");
  const auto anchored = first->volume_path;
  const auto serial = first->serial;
  if (!WriteNew(anchored + L"cookie-fixture", "persistent private bytes") ||
      !WriteNew(anchored + L"cookie-fixture:Zone.Identifier",
                "[ZoneTransfer]\r\nZoneId=3\r\n"))
    return fail("mounted-default-and-ads-write");
  const auto before = Snapshot(anchored);
  if (!before || before->at(L"cookie-fixture").streams.size() != 2)
    return fail("mounted-default-and-ads-hash");
  first.reset();
  auto busy = OpenNode(anchored + L"cookie-fixture");
  surfaces.Phase("before-busy-refusal");
  if (!busy || provider.Unmount(profile) || !provider.OwnsMount(profile))
    return fail("busy-exact-seal-must-refuse");
  witness("busy-refusal");
  surfaces.Phase("after-busy-refusal");
  if (!ReceiverIsNoninteractive(provider))
    return fail("busy-receiver-left-isolated-desktop");
  busy.reset();
  surfaces.Phase("before-normal-seal");
  if (!provider.Unmount(profile) || provider.OwnsMount(profile) ||
      !Empty(profile))
    return fail("normal-exact-seal");
  witness("normal-exact-seal");
  surfaces.Phase("before-remount");
  auto second = provider.Mount(cipher, profile, key.bytes);
  surfaces.Phase("after-remount");
  if (!second || second->serial != serial ||
      !ReceiverIsNoninteractive(provider))
    return fail("own-nonce-remount");
  const auto restored = Snapshot(second->volume_path);
  if (!restored || !SameContents(*before, *restored))
    return fail("remount-byte-and-ads-persistence");
  if (before->at(L"cookie-fixture").reference_identity !=
      restored->at(L"cookie-fixture").reference_identity)
    return fail("remount-stable-file-reference-identity");
  std::puts("OBS remount file ReferenceIdentity unchanged");
  second.reset();
  surfaces.Phase("before-final-seal");
  if (!provider.Unmount(profile))
    return fail("final-exact-seal");
  witness("final-exact-seal");
  surfaces.Phase("before-normal-owner-exit");
  if (!provider.StopWhenUnmounted())
    return fail("normal-owner-exit");
  DWORD normal_status = 1;
  if (!GetExitCodeProcess(provider.process_handle(), &normal_status) ||
      normal_status != 0)
    return fail("normal-owner-exit-status");
  if (!DesktopRetired(provider))
    return fail("normal-owner-desktop-retirement");
  surfaces.Phase("after-normal-owner-exit");
  {
    space_vault::Provider error_owner({arguments[1], *engine},
                                      {arguments[2], *control});
    surfaces.Phase("before-error-owner-start");
    if (!error_owner.StartOwner() || !ReceiverIsNoninteractive(error_owner))
      return fail("error-receiver-not-isolated");
    auto wrong_key = key.bytes;
    wrong_key.front() ^= 1;
    surfaces.Phase("before-wrong-key-mount");
    const auto rejected = error_owner.Mount(cipher, profile, wrong_key);
    SecureZeroMemory(wrong_key.data(), wrong_key.size());
    if (rejected || error_owner.OwnsMount(profile) ||
        !error_owner.StopWhenUnmounted())
      return fail("wrong-key-ipc-error-and-normal-exit");
    DWORD error_status = 1;
    if (!GetExitCodeProcess(error_owner.process_handle(), &error_status) ||
        error_status != 0)
      return fail("error-owner-exit-status");
    if (!DesktopRetired(error_owner))
      return fail("error-owner-desktop-retirement");
  }
  surfaces.Phase("after-error-owner-exit");
  if (!caller_unchanged())
    return fail("caller-desktop-changed-after-provider-exit");
  if (!surfaces.clean())
    return fail("backend-window-visible-or-foreground");
  surfaces.Phase("focus-proof-complete");
  if (!surfaces.retained())
    return fail("owned-prior-foreground-not-retained-or-input-confounded");
  std::puts(
      "OBS owned prior foreground retained; no external input/property "
      "failure");
  std::puts(
      "OBS isolated backend absent from input desktop across "
      "init/mount/busy/error/seal; "
      "normal exit0");
  const auto remaining = Snapshot(root);
  if (!remaining || !Retire(root, *remaining))
    return fail("fixture-exact-retirement");
  std::puts(
      "owned namespaced provider init/mount/busy-seal/remount/ADS passed");
}
