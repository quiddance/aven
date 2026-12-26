#ifndef AVEN_LINUX_CHROMIUM_VAULT_H_
#define AVEN_LINUX_CHROMIUM_VAULT_H_

#include <fcntl.h>
#include <poll.h>
#include <sys/statfs.h>
#include <linux/magic.h>
#include <unistd.h>

#include "base/base_paths.h"
#include "base/command_line.h"
#include "base/files/file_util.h"
#include "base/files/scoped_file.h"
#include "base/functional/bind.h"
#include "base/path_service.h"
#include "base/power_monitor/power_monitor.h"
#include "base/power_monitor/power_observer.h"
#include "base/process/kill.h"
#include "base/process/launch.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "ui/base/idle/idle.h"

namespace aven {

class LinuxVaultEvents : public base::PowerSuspendObserver {
 public:
  explicit LinuxVaultEvents(base::RepeatingClosure lock);
  ~LinuxVaultEvents() override;
  void OnSuspend() override;
  void OnResume() override;

 private:
  base::RepeatingClosure lock_;
  base::CallbackListSubscription screen_lock_;
};

LinuxVaultEvents::LinuxVaultEvents(base::RepeatingClosure lock)
    : lock_(std::move(lock)),
      screen_lock_(ui::AddScreenLockCallback(base::BindRepeating(
          [](base::RepeatingClosure lock, bool locked) {
            if (locked)
              lock.Run();
          },
          lock_))) {
  base::PowerMonitor::GetInstance()->AddPowerSuspendObserver(this);
}
LinuxVaultEvents::~LinuxVaultEvents() {
  base::PowerMonitor::GetInstance()->RemovePowerSuspendObserver(this);
}
void LinuxVaultEvents::OnSuspend() {
  lock_.Run();
}
void LinuxVaultEvents::OnResume() {
  lock_.Run();
}

// A browser-owned pipe keeps the guardian alive; passwords never reach argv.
class LinuxVault {
 public:
  static bool Available() {
    base::FilePath directory;
    return base::PathService::Get(base::DIR_EXE, &directory) &&
           access(directory.AppendASCII("custos-owner").value().c_str(),
                  X_OK) == 0 &&
           access(directory.AppendASCII("gocryptfs").value().c_str(), X_OK) ==
               0 &&
           access("/usr/bin/fusermount3", X_OK) == 0 &&
           access("/dev/fuse", R_OK | W_OK) == 0 &&
           access("/dev/tpmrm0", R_OK | W_OK) == 0;
  }

  static std::unique_ptr<LinuxVault> Open(base::FilePath root,
                                          std::string space,
                                          std::string profile,
                                          std::string credential,
                                          bool create,
                                          std::string password,
                                          base::FilePath recovery,
                                          bool reset) {
    auto vault = std::unique_ptr<LinuxVault>(new LinuxVault);
    const bool opened = vault->Start(root, space, profile, credential, create,
                                     password, recovery, reset);
    explicit_bzero(password.data(), password.size());
    if (!opened)
      vault->directory_.reset();
    return vault;
  }

  ~LinuxVault();

  const std::u16string& error() const { return error_; }
  void BeginLock() { base::WriteFileDescriptor(control_.get(), "B"); }

  int descriptor() const { return directory_.get(); }
  void ReleaseDirectory() { directory_.reset(); }

  // Called only after Core and Chromium have released their profile handles.
  bool Seal() {
    if (!sealing_) {
      sealing_ = true;
      if (!base::WriteFileDescriptor(control_.get(), "S"))
        return false;
    }
    const auto answer = Line(base::Seconds(2));
    if (answer != "SEALED")
      return false;
    control_.reset();
    return true;
  }

 private:
  LinuxVault();

  bool Start(const base::FilePath& root,
             const std::string& space,
             const std::string& profile,
             const std::string& credential,
             bool create,
             const std::string& password,
             const base::FilePath& recovery,
             bool reset) {
    if (password.empty() || password.size() > 1024 ||
        password.find_first_of("\r\n\0", 0, 3) != password.npos)
      return false;
    base::FilePath runtime;
    if (!base::PathService::Get(base::DIR_EXE, &runtime))
      return false;
    const auto vaults = root.AppendASCII("Aven Vaults");
    const auto control = vaults.AppendASCII(credential);
    if (create) {
      if ((mkdir(vaults.value().c_str(), 0700) != 0 && errno != EEXIST) ||
          mkdir(control.value().c_str(), 0700) != 0)
        return false;
    }
    int input[2], output[2];
    if (pipe2(input, O_CLOEXEC) != 0)
      return false;
    base::ScopedFD read_input(input[0]);
    control_.reset(input[1]);
    if (pipe2(output, O_CLOEXEC) != 0)
      return false;
    status_.reset(output[0]);
    base::ScopedFD write_output(output[1]);
    base::ScopedFD null(open("/dev/null", O_WRONLY | O_CLOEXEC));
    if (!null.is_valid())
      return false;
    base::CommandLine command(runtime.AppendASCII("custos-owner"));
    for (const auto& argument :
         {std::string(create  ? "create"
                      : reset ? "recover"
                              : "open"),
          control.value(), root.AppendASCII("Profile " + profile).value(),
          credential,
          "Aven Linux vault 2\n" + space + "\n" + profile + "\n" + credential +
              "\n",
          recovery.empty() ? std::string("-") : recovery.value(), root.value()})
      command.AppendArg(argument);
    base::LaunchOptions options;
    options.environment["CUSTOS_MOUNT_NAMESPACE"] = "aven-crypto";
    // The trusted guardian invokes the system's setuid fusermount3 helper.
    options.allow_new_privs = true;
    options.fds_to_remap = {{read_input.get(), STDIN_FILENO},
                            {write_output.get(), STDOUT_FILENO},
                            {null.get(), STDERR_FILENO}};
    process_ = base::LaunchProcess(command, options);
    read_input.reset();
    write_output.reset();
    if (!process_.IsValid())
      return false;
    const char length[] = {static_cast<char>(password.size() >> 8),
                           static_cast<char>(password.size())};
    if (!base::WriteFileDescriptor(control_.get(),
                                   std::string_view(length, 2)) ||
        !base::WriteFileDescriptor(control_.get(), password))
      return false;
    const auto answer = Line(base::Seconds(125));
    if (answer != "READY") {
      if (answer == "ERROR 17")
        error_ =
            u"Choose a new recovery-key file outside Aven’s data. It must be "
            u"saved and verified before this Space can be created.";
      else if (answer == "ERROR 5" || answer == "ERROR 22")
        error_ =
            u"The device security hardware is unavailable or locked. Try again "
            u"when your TPM is available.";
      else if (answer == "ERROR 20")
        error_ = u"Too many attempts. Wait before trying again.";
      else if (answer == "ERROR 23")
        error_ =
            u"Authentication state needs recovery. Use your saved recovery "
            u"key.";
      return false;
    }
    directory_.reset(
        open(root.AppendASCII("Profile " + profile).value().c_str(),
             O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
    struct statfs info{};
    return directory_.is_valid() && fstatfs(directory_.get(), &info) == 0 &&
           info.f_type == FUSE_SUPER_MAGIC;
  }

  std::string Line(base::TimeDelta timeout) {
    const auto deadline = base::TimeTicks::Now() + timeout;
    std::string result;
    while (result.size() < 32) {
      const auto remaining = deadline - base::TimeTicks::Now();
      if (!remaining.is_positive())
        break;
      struct pollfd input{status_.get(), POLLIN | POLLHUP, 0};
      const int ready = poll(&input, 1, remaining.InMillisecondsRoundedUp());
      if (ready < 0 && errno == EINTR)
        continue;
      char byte;
      if (ready <= 0 || read(status_.get(), &byte, 1) != 1)
        break;
      if (byte == '\n')
        return result;
      result += byte;
    }
    return {};
  }

  base::Process process_;
  base::ScopedFD control_, status_, directory_;
  bool sealing_ = false;
  std::u16string error_ =
      u"Could not open the private Space. Check your password or use your "
      u"recovery key.";
};

LinuxVault::LinuxVault() = default;

LinuxVault::~LinuxVault() {
  directory_.reset();
  control_.reset();
  if (process_.IsValid()) {
    base::ThreadPool::PostTask(
        FROM_HERE,
        {base::MayBlock(), base::WithBaseSyncPrimitives(),
         base::TaskShutdownBehavior::CONTINUE_ON_SHUTDOWN},
        base::BindOnce(
            [](base::Process process) {
              int status;
              if (process.WaitForExit(&status) && status != 0)
                LOG(ERROR) << "Private Space helper exited with status "
                           << status;
            },
            std::move(process_)));
  }
}

}  // namespace aven
#endif  // AVEN_LINUX_CHROMIUM_VAULT_H_
