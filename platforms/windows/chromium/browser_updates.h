#ifndef AVEN_WINDOWS_BROWSER_UPDATES_H_
#define AVEN_WINDOWS_BROWSER_UPDATES_H_

#include <windows.h>
#include <sddl.h>
#include <algorithm>
#include <atomic>
#include <array>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "aven_desktop/desktop.h"
#include "base/base_paths.h"
#include "base/command_line.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/weak_ptr.h"
#include "base/path_service.h"
#include "base/process/launch.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/thread_pool.h"
#include "base/task/sequenced_task_runner.h"
#include "base/timer/timer.h"
#include "base/win/scoped_handle.h"
#include "base/win/security_descriptor.h"

namespace aven {

// The helper owns feed authentication, download verification and replacement.
// This owner supplies only its bounded process/approval lifecycle.
class WindowsBrowserUpdates {
 public:
  using Parse = base::RepeatingCallback<std::optional<
      Desktop::BrowserUpdateEvent>(const std::string&, const std::string&)>;

  WindowsBrowserUpdates(base::FilePath support,
                        bool automatic,
                        Parse parse,
                        base::RepeatingCallback<void(bool)> changed);
  ~WindowsBrowserUpdates();

  const std::string& installed_version() const { return installed_version_; }
  bool TakeReleasePublication() {
    return std::exchange(release_pending_, false);
  }
  std::string TakeReceipt() { return std::exchange(receipt_, {}); }
  bool available() const { return !!slot_; }
  bool busy() const {
    return launch_pending_ || (phase_ == Phase::kIdle && request_) ||
           phase_ == Phase::kSetup || phase_ == Phase::kLaunching ||
           phase_ == Phase::kChecking || phase_ == Phase::kPreparing;
  }
  bool can_check() const {
    return configured_ && !busy() && phase_ != Phase::kReady && !restarting_;
  }
  bool restarting() const { return restarting_; }
  uint64_t ready_offer() const { return Ready() ? generation_ : 0; }
  bool Ready() const {
    return phase_ == Phase::kReady && request_ &&
           request_->approval.is_valid() &&
           event_.expires > base::Time::Now().InSecondsFSinceUnixEpoch() &&
           WaitForSingleObject(request_->process.Handle(), 0) == WAIT_TIMEOUT;
  }
  std::wstring status() const {
    return last_failure_.empty() ? status_ : last_failure_ + L"\n" + status_;
  }

  void SetAutomatic(bool enabled) {
    automatic_ = enabled;
    polling_.Stop();
    if (!enabled)
      check_after_cancel_ = false;
    if (!enabled && busy() && phase_ != Phase::kSetup) {
      Cancel();
      status_ = L"Automatic downloads are off.";
    }
    if (enabled && available() && !Ready()) {
      if ((phase_ == Phase::kIdle && request_) || launch_pending_)
        check_after_cancel_ = true;
      else
        Check();
    }
    Schedule();
    Notify();
  }

  bool Check() {
    if (busy() || restarting_)
      return false;
    if (!slot_) {
      Setup();
      return true;
    }
    if (Ready())
      return true;
    Cancel();
    if (request_) {
      check_after_cancel_ = true;
      return true;
    }
    Launch(false);
    return true;
  }

  bool BeginRestart() {
    if (restarting_ || !Ready())
      return false;
    restarting_ = true;
    polling_.Stop();
    Notify();
    return true;
  }

  void CancelRestart() {
    if (!restarting_)
      return;
    check_after_cancel_ = false;
    restarting_ = false;
    // A quit veto withdraws restart consent. Keep a valid helper and its
    // still-unapproved offer available for another attempt.
    if (!Ready()) {
      Cancel();
      status_ = L"The prepared update is no longer available. Check for "
                L"updates again.";
    }
    Schedule();
    Notify();
  }

  void OwnerClosed(bool approved_restart) {
    polling_.Stop();
    reading_.Stop();
    changed_.Reset();
    stopping_ = true;
    if (!approved_restart)
      Cancel();
  }

  // Called only from the existing main-loop shutdown hook after every owner and
  // page veto has resolved, never from a restart button or a window-close
  // intent.
  bool CommitForShutdown() {
    if (!restarting_ || !Ready())
      return false;
    DWORD written = 0;
    constexpr char approval[] = "install\n";
    const bool sent = WriteFile(request_->approval.get(), approval,
                                sizeof(approval) - 1, &written, nullptr) &&
                      written == sizeof(approval) - 1;
    request_->approval.Close();
    if (sent && !event_.notes.empty() && event_.notes.size() <= 16384) {
      base::DictValue receipt;
      receipt.Set("version", event_.version);
      receipt.Set("markdown", event_.notes);
      if (const auto bytes = base::WriteJson(receipt))
        SaveReceipt(request_->slot->directory, *bytes);
    }
    request_.reset();
    return sent;
  }

 private:
  enum class Phase { kIdle, kSetup, kLaunching, kChecking, kPreparing, kReady };
  struct Slot {
    base::FilePath root, directory, helper, failure;
    base::win::ScopedHandle directory_hold, guard;
  };
  struct SetupResult {
    std::shared_ptr<Slot> slot;
    bool configured = false, guard_busy = false;
    std::wstring error;
    std::string failure, version, receipt;
  };
  struct Request {
    std::shared_ptr<Slot> slot;
    base::Process process;
    base::win::ScopedHandle approval, output;
    std::string bytes;
  };

  static bool Regular(HANDLE file, bool directory = false) {
    FILE_ATTRIBUTE_TAG_INFO info{};
    return file && file != INVALID_HANDLE_VALUE &&
           GetFileInformationByHandleEx(file, FileAttributeTagInfo, &info,
                                        sizeof(info)) &&
           !(info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
           !!(info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) == directory;
  }

  // The helper lock and private directory are held across shutdown. This
  // advisory record is never installation authority. On the next launch the
  // installed version must match, and any failure takes precedence.
  static void SaveReceipt(const base::FilePath& directory,
                          const std::string& bytes) {
    base::win::ScopedHandle file(CreateFileW(
        directory.AppendASCII("Release.json").value().c_str(),
        GENERIC_WRITE | DELETE, 0, nullptr, CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    if (!Regular(file.get()))
      return;
    DWORD written = 0;
    if (!WriteFile(file.get(), bytes.data(), static_cast<DWORD>(bytes.size()),
                   &written, nullptr) ||
        written != bytes.size() || !FlushFileBuffers(file.get())) {
      FILE_DISPOSITION_INFO dispose{TRUE};
      SetFileInformationByHandle(file.get(), FileDispositionInfo, &dispose,
                                 sizeof(dispose));
    }
  }

  static std::string ConsumeReceipt(const base::FilePath& directory) {
    // One exclusive handle owns both the bounded read and the deletion.
    base::win::ScopedHandle file(
        CreateFileW(directory.AppendASCII("Release.json").value().c_str(),
                    GENERIC_READ | DELETE, 0, nullptr, OPEN_EXISTING,
                    FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    FILE_DISPOSITION_INFO dispose{TRUE};
    if (!Regular(file.get()) ||
        !SetFileInformationByHandle(file.get(), FileDispositionInfo, &dispose,
                                    sizeof(dispose)))
      return {};
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file.get(), &size) || size.QuadPart <= 0 ||
        size.QuadPart > 131072)
      return {};
    std::string bytes(static_cast<size_t>(size.QuadPart), '\0');
    DWORD read = 0;
    if (!ReadFile(file.get(), bytes.data(), static_cast<DWORD>(bytes.size()),
                  &read, nullptr) ||
        read != bytes.size())
      return {};
    return bytes;
  }

  static SetupResult PrepareSlot(const base::FilePath& support) {
    SetupResult result;
    base::FilePath executable;
    if (!base::PathService::Get(base::FILE_EXE, &executable) ||
        !base::EqualsCaseInsensitiveASCII(executable.BaseName().MaybeAsASCII(),
                                          "Aven.exe")) {
      result.error = L"Updates are unavailable in this development build.";
      return result;
    }
    const auto root = executable.DirName();
    const auto bundled = root.AppendASCII("aven-updater.exe");
    if (!base::PathExists(bundled) ||
        !base::PathExists(root.AppendASCII("AvenUpdate.json"))) {
      result.error = L"This Aven release has no update configuration.";
      return result;
    }
    std::string config;
    if (base::ReadFileToStringWithMaxSize(root.AppendASCII("AvenUpdate.json"),
                                          &config, 8192)) {
      const auto metadata =
          base::JSONReader::ReadDict(config, base::JSON_PARSE_RFC);
      const auto* version =
          metadata ? metadata->FindString("version") : nullptr;
      if (version && !version->empty() && version->size() <= 32 &&
          version->find_first_not_of("0123456789.") == std::string::npos)
        result.version = *version;
    }
    result.configured = true;
    result.error = L"Could not prepare the private updater folder. Try again.";
    if (!support.IsAbsolute() || root == support || root.IsParent(support))
      return result;
    auto slot = std::make_shared<Slot>();
    slot->root = root;
    slot->directory = support.AppendASCII("AvenUpdates");
    slot->helper = slot->directory.AppendASCII("aven-updater.exe");
    slot->failure = slot->directory.AppendASCII("LastFailure.json");
    auto descriptor = base::win::SecurityDescriptor::FromSddl(
        L"D:P(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)");
    if (!descriptor)
      return result;
    auto absolute = descriptor->ToAbsolute();
    SECURITY_ATTRIBUTES attributes{sizeof(attributes), &absolute, FALSE};
    if (!CreateDirectoryW(slot->directory.value().c_str(), &attributes) &&
        GetLastError() != ERROR_ALREADY_EXISTS)
      return result;
    slot->directory_hold.Set(CreateFileW(
        slot->directory.value().c_str(),
        FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES | READ_CONTROL,
        FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    const auto saved = base::win::SecurityDescriptor::FromFile(
        slot->directory, DACL_SECURITY_INFORMATION);
    if (!Regular(slot->directory_hold.get(), true) || !saved ||
        saved->ToSddl(DACL_SECURITY_INFORMATION) !=
            descriptor->ToSddl(DACL_SECURITY_INFORMATION))
      return result;
    attributes.bInheritHandle = FALSE;
    const auto lock_path = slot->directory.AppendASCII("helper.lock");
    HANDLE guard = CreateFileW(
        lock_path.value().c_str(), GENERIC_READ | GENERIC_WRITE, 0, &attributes,
        OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (guard == INVALID_HANDLE_VALUE) {
      const auto error = GetLastError();
      result.guard_busy =
          error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION;
    }
    slot->guard.Set(guard);
    if (!Regular(slot->guard.get())) {
      result.error = L"An update may still be finishing. Try again shortly.";
      return result;
    }
    // A still-running predecessor retains this exact guard across browser exit.
    base::win::ScopedHandle source(CreateFileW(
        bundled.value().c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
        OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    LARGE_INTEGER size{};
    if (!Regular(source.get()) || !GetFileSizeEx(source.get(), &size) ||
        size.QuadPart <= 0 || size.QuadPart > 64 * 1024 * 1024)
      return result;
    const auto old = GetFileAttributesW(slot->helper.value().c_str());
    if (old != INVALID_FILE_ATTRIBUTES &&
        ((old & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
         !DeleteFileW(slot->helper.value().c_str())))
      return result;
    attributes.bInheritHandle = FALSE;
    base::win::ScopedHandle target(CreateFileW(
        slot->helper.value().c_str(), GENERIC_WRITE | FILE_READ_ATTRIBUTES, 0,
        &attributes, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
    if (!Regular(target.get()))
      return result;
    std::array<char, 65536> buffer;
    LONGLONG copied = 0;
    while (copied < size.QuadPart) {
      DWORD read = 0, written = 0;
      if (!ReadFile(source.get(), buffer.data(),
                    static_cast<DWORD>(buffer.size()), &read, nullptr) ||
          !read ||
          !WriteFile(target.get(), buffer.data(), read, &written, nullptr) ||
          written != read)
        return result;
      copied += read;
    }
    if (copied != size.QuadPart || !FlushFileBuffers(target.get()))
      return result;
    if (base::ReadFileToStringWithMaxSize(slot->failure, &result.failure,
                                          32768))
      base::DeleteFile(slot->failure);
    result.receipt = ConsumeReceipt(slot->directory);
    result.slot = std::move(slot);
    result.error.clear();
    return result;
  }

  static std::unique_ptr<Request> Start(
      std::shared_ptr<Slot> slot,
      const std::string& version,
      DWORD browser_pid,
      std::shared_ptr<std::atomic_bool> cancelled) {
    if (cancelled->load())
      return {};
    SECURITY_ATTRIBUTES attributes{sizeof(attributes), nullptr, TRUE};
    HANDLE input_read = nullptr, input_write = nullptr, output_read = nullptr,
           output_write = nullptr;
    if (!CreatePipe(&input_read, &input_write, &attributes, 0))
      return {};
    base::win::ScopedHandle child_input(input_read), approval(input_write);
    if (!CreatePipe(&output_read, &output_write, &attributes, 0))
      return {};
    base::win::ScopedHandle output(output_read), child_output(output_write);
    base::win::ScopedHandle errors(
        CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    &attributes, OPEN_EXISTING, 0, nullptr));
    if (!errors.is_valid() ||
        !SetHandleInformation(approval.get(), HANDLE_FLAG_INHERIT, 0) ||
        !SetHandleInformation(output.get(), HANDLE_FLAG_INHERIT, 0))
      return {};
    base::CommandLine command(slot->helper);
    command.AppendArg(version.empty() ? "check" : "prepare");
    command.AppendArg("--root");
    command.AppendArgPath(slot->root);
    if (!version.empty()) {
      command.AppendArg("--version");
      command.AppendArg(version);
      command.AppendArg("--pid");
      command.AppendArg(std::to_string(browser_pid));
      command.AppendArg("--result");
      command.AppendArgPath(slot->failure);
    }
    base::win::ScopedHandle child_guard, child_directory;
    HANDLE duplicated = nullptr;
    if (!DuplicateHandle(GetCurrentProcess(), slot->guard.get(),
                         GetCurrentProcess(), &duplicated, 0, TRUE,
                         DUPLICATE_SAME_ACCESS))
      return {};
    child_guard.Set(duplicated);
    if (!DuplicateHandle(GetCurrentProcess(), slot->directory_hold.get(),
                         GetCurrentProcess(), &duplicated, 0, TRUE,
                         DUPLICATE_SAME_ACCESS))
      return {};
    child_directory.Set(duplicated);
    if (cancelled->load())
      return {};
    base::LaunchOptions options;
    options.start_hidden = true;
    options.current_directory = slot->directory;
    options.stdin_handle = child_input.get();
    options.stdout_handle = child_output.get();
    options.stderr_handle = errors.get();
    options.handles_to_inherit = {child_input.get(), child_output.get(),
                                  errors.get(), child_guard.get(),
                                  child_directory.get()};
    auto process = base::LaunchProcess(command, options);
    if (!process.IsValid())
      return {};
    auto request = std::make_unique<Request>();
    request->slot = std::move(slot);
    request->process = std::move(process);
    if (cancelled->load())
      approval.Close();
    request->approval = std::move(approval);
    request->output = std::move(output);
    return request;
  }

  void Setup() {
    phase_ = Phase::kSetup;
    const auto generation = ++generation_;
    worker_->PostTaskAndReplyWithResult(
        FROM_HERE, base::BindOnce(&PrepareSlot, support_),
        base::BindOnce(&WindowsBrowserUpdates::SetupFinished,
                       weak_.GetWeakPtr(), generation));
  }
  void SetupFinished(uint64_t generation, SetupResult result) {
    if (generation != generation_ || stopping_)
      return;
    // The installer may relaunch Aven before releasing its inherited guard.
    // Retry the complete setup on its worker without opening a second helper
    // or letting another check intervene. Only startup has a retry budget.
    if (result.guard_busy && handoff_retries_) {
      --handoff_retries_;
      setup_retry_.Start(FROM_HERE, base::Milliseconds(250), this,
                         &WindowsBrowserUpdates::Setup);
      return;
    }
    handoff_retries_ = 0;
    phase_ = Phase::kIdle;
    release_pending_ = true;
    installed_version_ = std::move(result.version);
    if (result.failure.empty())
      receipt_ = std::move(result.receipt);
    configured_ = result.configured;
    slot_ = std::move(result.slot);
    status_ = std::move(result.error);
    if (!result.failure.empty()) {
      const auto failure = parse_.Run(result.failure, "");
      if (failure && !failure->error.empty())
        last_failure_ = L"Aven could not install the update. " +
                        base::UTF8ToWide(failure->error);
    }
    if (slot_ && automatic_)
      Check();
    Schedule();
    Notify();
  }
  void Launch(bool prepare) {
    phase_ = Phase::kLaunching;
    launch_pending_ = true;
    launch_cancelled_ = std::make_shared<std::atomic_bool>(false);
    status_ =
        prepare ? L"Downloading update\u2026" : L"Checking for updates\u2026";
    const auto generation = ++generation_;
    worker_->PostTaskAndReplyWithResult(
        FROM_HERE,
        base::BindOnce(&Start, slot_, prepare ? event_.version : "",
                       GetCurrentProcessId(), launch_cancelled_),
        base::BindOnce(&WindowsBrowserUpdates::Started, weak_.GetWeakPtr(),
                       generation, prepare));
    Notify();
  }
  void Started(uint64_t generation,
               bool prepare,
               std::unique_ptr<Request> request) {
    launch_pending_ = false;
    if (generation != generation_ || stopping_) {
      request_ = std::move(request);
      Cancel();
      if (!request_ && check_after_cancel_ && !stopping_) {
        check_after_cancel_ = false;
        Check();
      }
      Notify();
      return;
    }
    if (!request) {
      Fail(L"Could not start the updater. Try again.");
      return;
    }
    request_ = std::move(request);
    phase_ = prepare ? Phase::kPreparing : Phase::kChecking;
    deadline_ = base::TimeTicks::Now() +
                (prepare ? base::Minutes(21) : base::Seconds(30));
    reading_.Start(FROM_HERE, base::Milliseconds(100), this,
                   &WindowsBrowserUpdates::Read);
  }
  void Read() {
    if (phase_ == Phase::kIdle && request_) {
      // Drain cancelled output so a helper can report its cancellation and
      // exit.
      DWORD available = 0, read = 0;
      std::array<char, 4096> discarded;
      if (PeekNamedPipe(request_->output.get(), nullptr, 0, nullptr, &available,
                        nullptr) &&
          available)
        ReadFile(request_->output.get(), discarded.data(),
                 std::min<DWORD>(available, discarded.size()), &read, nullptr);
      if (WaitForSingleObject(request_->process.Handle(), 0) == WAIT_OBJECT_0) {
        request_.reset();
        reading_.Stop();
        if (check_after_cancel_ && !stopping_) {
          check_after_cancel_ = false;
          Check();
        }
        Notify();
      }
      return;
    }
    if ((phase_ == Phase::kReady && !Ready()) ||
        (phase_ != Phase::kReady && base::TimeTicks::Now() >= deadline_)) {
      Fail(
          L"The prepared update is no longer available. Check for updates "
          L"again.");
      return;
    }
    DWORD available = 0;
    if (!request_ || !PeekNamedPipe(request_->output.get(), nullptr, 0, nullptr,
                                    &available, nullptr)) {
      Fail(L"The updater stopped before returning a result.");
      return;
    }
    if (available) {
      std::array<char, 4096> bytes;
      DWORD read = 0;
      if (!ReadFile(request_->output.get(), bytes.data(),
                    std::min<DWORD>(available, bytes.size()), &read, nullptr)) {
        Fail(L"Could not read the updater result.");
        return;
      }
      request_->bytes.append(bytes.data(), read);
      if (request_->bytes.size() > 131072) {
        Fail(L"The updater returned an oversized result.");
        return;
      }
      const auto newline = request_->bytes.find('\n');
      if (newline != std::string::npos) {
        const bool prepare = phase_ != Phase::kChecking;
        const auto parsed = parse_.Run(request_->bytes.substr(0, newline),
                                       prepare ? event_.version : "");
        reading_.Stop();
        if (!parsed || parsed->kind == 0) {
          Fail(parsed && !parsed->error.empty()
                   ? base::UTF8ToWide(parsed->error)
                   : L"Could not validate the updater result.");
          return;
        }
        if (prepare && parsed->kind == 3) {
          event_ = *parsed;
          phase_ = Phase::kReady;
          status_ = L"Aven " + base::UTF8ToWide(event_.version) +
                    L" is ready. Restart to update.";
          reading_.Start(FROM_HERE, base::Seconds(1), this,
                         &WindowsBrowserUpdates::Read);
          Notify();
          return;
        }
        if (!prepare && parsed->kind == 2) {
          event_ = *parsed;
          request_.reset();
          Launch(true);
          return;
        }
        if (!prepare && parsed->kind == 1) {
          Cancel();
          status_ = L"Aven is up to date.";
          Notify();
          return;
        }
        Fail(L"The updater returned an unexpected result.");
        return;
      }
    }
    if (!available &&
        WaitForSingleObject(request_->process.Handle(), 0) != WAIT_TIMEOUT) {
      Fail(L"The updater stopped before returning a result.");
      return;
    }
    // A transient non-Aven window or lease can change restart eligibility
    // without a workspace event. Reuse the live offer's one-second watch.
    if (phase_ == Phase::kReady)
      Notify(false);
  }
  void Notify(bool state_changed = true) {
    if (changed_)
      changed_.Run(state_changed);
  }

  void Schedule() {
    if (automatic_ && configured_ && !polling_.IsRunning())
      polling_.Start(FROM_HERE, base::Hours(4),
                     base::BindRepeating(
                         [](base::WeakPtr<WindowsBrowserUpdates> owner) {
                           if (owner)
                             owner->Check();
                         },
                         weak_.GetWeakPtr()));
  }
  void Fail(std::wstring message) {
    Cancel();
    status_ = std::move(message);
    Schedule();
    Notify();
  }
  void Cancel() {
    ++generation_;
    setup_retry_.Stop();
    if (launch_cancelled_)
      launch_cancelled_->store(true);
    reading_.Stop();
    if (request_)
      request_->approval.Close();
    phase_ = Phase::kIdle;
    if (stopping_)
      request_.reset();
    else if (request_)
      reading_.Start(FROM_HERE, base::Milliseconds(100), this,
                     &WindowsBrowserUpdates::Read);
  }

  base::FilePath support_;
  bool automatic_ = true, configured_ = false, restarting_ = false,
       launch_pending_ = false, check_after_cancel_ = false, stopping_ = false;
  std::shared_ptr<std::atomic_bool> launch_cancelled_;
  Phase phase_ = Phase::kIdle;
  uint64_t generation_ = 0;
  Parse parse_;
  base::RepeatingCallback<void(bool)> changed_;
  scoped_refptr<base::SequencedTaskRunner> worker_;
  std::shared_ptr<Slot> slot_;
  std::unique_ptr<Request> request_;
  Desktop::BrowserUpdateEvent event_;
  std::wstring status_, last_failure_;
  bool release_pending_ = false;
  std::string installed_version_, receipt_;
  base::TimeTicks deadline_;
  unsigned handoff_retries_ = 20;
  base::OneShotTimer setup_retry_;
  base::RepeatingTimer reading_, polling_;
  base::WeakPtrFactory<WindowsBrowserUpdates> weak_{this};
};

}  // namespace aven

#endif  // AVEN_WINDOWS_BROWSER_UPDATES_H_
