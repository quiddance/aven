#ifndef AVEN_WINDOWS_CHROMIUM_VAULT_H_
#define AVEN_WINDOWS_CHROMIUM_VAULT_H_

#include "download_file.h"
#include "vault_files.h"
#include "space_protection_routes.h"

#include "custos_windows_client.h"
#include "custos_windows_hardware.h"
#include "custos_windows_storage.h"

#include <atomic>

#include "base/base_paths.h"
#include "base/files/file_path.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/path_service.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"

namespace aven {

struct WindowsVaultAvailability {
  enum class State { kReady, kInstallRequired, kRestartRequired, kUnavailable };
  State state = State::kUnavailable;
  bool custos_available = false;
  uint8_t hardware_capabilities = 0;
  base::FilePath installer;
  std::string installer_sha256;
  std::u16string detail;
};
struct WindowsVaultAuthentication {
  HWND owner = nullptr;
  uint32_t credential = 1;
  uint32_t mode = 3;
};
struct WindowsVaultAuthenticationOptions {
  uint32_t result = CUSTOS_STATE_ERROR;
  bool hardware = false;
  CustosHardwareAvailability availability{};
};
struct WindowsVaultFileRebinding {
  std::string source_path, source_identity;
  std::string destination_path, destination_identity;
};

// SDK ownership and mutations stay on the serialized storage worker. Browser
// consumers retain their existing file-operation leases through all handles.
// Scalar UI snapshots are atomic; handle/reference reads retain the existing
// admission/drain or worker-reply exclusion. Stop process watchers before
// mutation.
class WindowsVault {
 public:
  static WindowsVaultAvailability Probe();
  static std::u16string FailureMessage(uint32_t result, uint32_t credential);
  static bool Available() {
    return Probe().state == WindowsVaultAvailability::State::kReady;
  }
  static std::unique_ptr<WindowsVault> Open(
      base::FilePath root,
      std::string space,
      std::string profile,
      std::string credential,
      bool create,
      std::unique_ptr<windows::SpaceSecret> secret,
      WindowsVaultAuthentication authentication,
      base::FilePath recovery_destination,
      std::vector<std::wstring> forbidden_roots,
      uint32_t* crypto_result);
  static WindowsVaultAuthenticationOptions ReadAuthenticationOptions(
      base::FilePath root,
      std::string space,
      std::string profile,
      std::string credential);
  WindowsVaultAuthenticationOptions AuthenticationOptions();
  // Caller holds and rechecks Core's ordinary ownership/revision lease; zero is
  // valid.
  static std::unique_ptr<WindowsVault> RecoverOrdinary(
      base::FilePath root,
      std::string space,
      std::string profile,
      uint64_t current_workspace_revision);
  WindowsVault(const WindowsVault&) = delete;
  WindowsVault& operator=(const WindowsVault&) = delete;
  ~WindowsVault();

  const std::string& credential_id() const { return credential_; }
  uintptr_t descriptor() const {
    return ready_ ? reinterpret_cast<uintptr_t>(directory_.get()) : 0;
  }
  uintptr_t ordinary_descriptor() const {
    return reinterpret_cast<uintptr_t>(ordinary_.get());
  }
  void ReleaseDirectory() { directory_.reset(); }
  bool ready() const { return ready_; }
  HANDLE process_handle() const { return process_; }
  bool HasActiveMounts() const { return active_mount_; }
  bool cleanup_only() const { return cleanup_only_; }
  bool pending_cleanup() const { return pending_; }
  bool ordinary_usable() const { return ordinary_usable_; }
  const std::u16string& error() const { return error_; }
  const base::FilePath& profile_path() const { return profile_path_; }
  bool OwnsProfilePath(const base::FilePath& path) const {
    return path == profile_path_;
  }
  const std::vector<WindowsVaultFileRebinding>& rebindings() const {
    return rebindings_;
  }
  bool ValidateProfileRoot() const;
  bool ValidateRemovalSource() const;
  bool ConfirmWithdrawn() const;
  windows::InspectedDownloadPath InspectFile(std::filesystem::path path,
                                             bool directory) const;
  bool Unlock(std::unique_ptr<windows::SpaceSecret> secret,
              WindowsVaultAuthentication authentication,
              uint32_t* crypto_result);
  bool Authenticate(std::unique_ptr<windows::SpaceSecret> secret,
                    WindowsVaultAuthentication authentication,
                    uint32_t* crypto_result);
  bool BeginLock();
  bool Seal();
  bool CommitEnrollment();
  bool PrepareRemoval(uint64_t token);
  base::FilePath removal_copy_path() const { return base::FilePath(removal_); }
  bool AcceptRemovalIndexCopy();
  bool PublishRemoval();
  bool PreserveRemovalPublication();
  bool CommitRemoval();
  bool CompleteRemovalCleanup();
  bool RollbackRemoval(bool discard_live_index_changes = false);

 private:
  WindowsVault();
  struct Package {
    windows::space_vault::Binary engine, controller;
    WindowsVaultAvailability availability;
  };
  static std::optional<Package> ReadPackage();
  bool Start(base::FilePath root,
             std::string space,
             std::string profile,
             std::string credential,
             bool create,
             windows::SpaceSecret& secret,
             WindowsVaultAuthentication authentication,
             const base::FilePath& recovery,
             std::vector<std::wstring> forbidden_roots,
             uint32_t& result,
             bool inspect_only = false);
  static CustosHardwareRequest HardwareRequest(
      uint32_t operation,
      WindowsVaultAuthentication authentication);
  bool AdmitMount();
  bool ValidateRetainedMount() const;
  void CacheBackend();
  bool RecordAuthentication(uint32_t result);
  bool CheckAuthentication(uint32_t& result);
  void CustosError(uint32_t result, uint32_t credential = 1);
  bool Fail(std::u16string error) {
    error_ = std::move(error);
    pending_ = true;
    return false;
  }
  static std::optional<std::string> EncodeTree(
      const windows::vault_files::Tree& tree);
  static std::optional<windows::vault_files::Tree> DecodeTree(
      std::string_view text);
  bool SavePrivateTree(const wchar_t* leaf,
                       const windows::vault_files::Tree& tree);
  bool SaveRemovalReceipt(const std::wstring& root, std::string_view phase);
  bool ReadRemovalReceipt(const std::wstring& root);
  bool SaveTerminalReceipt();
  bool SameOwnedDirectory(const std::wstring& path,
                          windows::vault_files::Identity expected) const;
  static std::optional<windows::vault_files::Tree> ProfileSnapshot(
      const std::wstring& root,
      windows::vault_files::TreeObservation* observation = nullptr) {
    auto tree =
        windows::vault_files::Snapshot(root, FILE_SHARE_READ, observation);
    if (tree)
      for (const auto& receipt : CopyOmissions())
        tree->erase(receipt);
    return tree;
  }
  static std::set<std::wstring> CopyOmissions() {
    return {L".aven-private\\RemovalSource.json",
            L".aven-private\\Removal.json"};
  }
  bool VerifyRemovalCopy(const windows::vault_files::Tree& actual) const;
  bool RetireCopy(const std::wstring& root);
  void BuildRebindings(const windows::vault_files::Tree& from,
                       const windows::vault_files::Tree& to);

  base::FilePath profile_path_;
  std::wstring root_, control_, data_, removal_, temporary_;
  std::string space_, profile_, credential_, identity_, phase_;
  // Storage's callback context and lease outlive Client, its vault and SQLite.
  std::unique_ptr<custos::windows::Storage> backend_;
  std::unique_ptr<custos::windows::HardwareKeys> hardware_;
  std::unique_ptr<custos::windows::Client> client_;
  windows::space_vault::Handle directory_, ordinary_;
  windows::vault_files::Identity alias_id_{}, removal_id_{}, control_id_{};
  BY_HANDLE_FILE_INFORMATION mounted_file_{};
  std::wstring nt_, mounted_root_;
  windows::vault_files::Tree removal_tree_, removal_source_tree_, retired_tree_;
  std::vector<WindowsVaultFileRebinding> rebindings_;
  std::atomic<HANDLE> process_{nullptr};
  uint64_t removal_token_ = 0;
  std::optional<uint64_t> ordinary_revision_;
  std::atomic<bool> ready_{false}, active_mount_{false}, pending_{false};
  std::atomic<bool> ordinary_usable_{false}, cleanup_only_{false};
  bool enrollment_ = false;
  bool creation_attempted_ = false;
  bool removal_published_ = false, publication_attempted_ = false;
  bool removal_committed_ = false, retired_ = false;
  bool removal_discard_only_ = false;
  std::u16string error_;
};

inline WindowsVault::WindowsVault() = default;
inline WindowsVault::~WindowsVault() = default;

inline std::optional<WindowsVault::Package> WindowsVault::ReadPackage() {
  using namespace windows::space_vault;
  base::FilePath executable;
  if (!base::PathService::Get(base::DIR_EXE, &executable))
    return std::nullopt;
  const auto path = executable.AppendASCII("PrivateStorage");
  if (!PlainDirectory(path.value(), false))
    return std::nullopt;
  const auto bytes = windows::vault_files::Read(
      path.AppendASCII("manifest.json").value(), 1024 * 1024);
  if (!bytes)
    return std::nullopt;
  const auto manifest = base::JSONReader::Read(
      std::string_view(reinterpret_cast<const char*>(bytes->data()),
                       bytes->size()),
      base::JSON_PARSE_RFC);
  if (!manifest || !manifest->is_dict())
    return std::nullopt;
  const auto& dictionary = manifest->GetDict();
  const auto* files = dictionary.FindDict("files");
  const auto* architecture = dictionary.FindString("architecture");
#if defined(_M_ARM64)
  constexpr char arch[] = "arm64";
  constexpr char installer[] = "Dokan_ARM64.msi";
  constexpr char driver_hash[] =
      "f812a5bf11c15bc3910a1f0f53830ff771ceb3c80458f10686b0f45b0db91d2e";
#elif defined(_M_X64)
  constexpr char arch[] = "x64";
  constexpr char installer[] = "Dokan_x64.msi";
  constexpr char driver_hash[] =
      "69ff8cb37bfec3a75921c85ffd1c6370b50a9ec4ecef2cf3a009d488dcbf5465";
#else
#error Unsupported Windows vault architecture
#endif
  if (dictionary.FindInt("schema") != 1 || !files || !architecture ||
      *architecture != arch || !dictionary.FindString("cppcryptfs") ||
      *dictionary.FindString("cppcryptfs") != "1.4.5.2" ||
      !dictionary.FindString("dokan") ||
      *dictionary.FindString("dokan") != "2.3.1.1000")
    return std::nullopt;
  const auto binary = [&](std::string_view leaf) -> std::optional<Binary> {
    const auto* hash = files->FindString(leaf);
    if (!hash || hash->size() != 64)
      return std::nullopt;
    Binary result{path.AppendASCII(leaf).value(), {}};
    for (size_t index = 0; index < result.sha256.size(); ++index) {
      const auto nibble = [](char value) {
        return value >= '0' && value <= '9'   ? value - '0'
               : value >= 'a' && value <= 'f' ? value - 'a' + 10
                                              : -1;
      };
      const int high = nibble((*hash)[index * 2]);
      const int low = nibble((*hash)[index * 2 + 1]);
      if (high < 0 || low < 0)
        return std::nullopt;
      result.sha256[index] = static_cast<uint8_t>(high * 16 + low);
    }
    if (!AdmitBinary(result))
      return std::nullopt;
    return result;
  };
  const auto engine = binary("AvenVaultProvider.exe");
  const auto controller = binary("AvenVaultControl.exe");
  const auto library = binary("dokan2.dll");
  const auto driver = binary(installer);
  const auto* expected_driver = files->FindString(installer);
  if (!engine || !controller || !library || !driver || !expected_driver ||
      *expected_driver != driver_hash)
    return std::nullopt;
  Package package;
  package.engine = *engine;
  package.controller = *controller;
  auto& result = package.availability;
  result.installer = path.AppendASCII(installer);
  result.installer_sha256 = driver_hash;
  result.state = WindowsVaultAvailability::State::kInstallRequired;
  result.detail = u"Install Private Spaces storage support to continue.";
  const HMODULE dokan = LoadLibraryExW(
      library->path.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!dokan)
    return package;
  using Version = ULONG(WINAPI*)();
  const Version version =
      reinterpret_cast<Version>(GetProcAddress(dokan, "DokanVersion"));
  const Version driver_version =
      reinterpret_cast<Version>(GetProcAddress(dokan, "DokanDriverVersion"));
  if (version && driver_version && version() == 231) {
    if (driver_version() == 0x190) {
      result.state = WindowsVaultAvailability::State::kReady;
      result.detail.clear();
    } else {
      result.state = WindowsVaultAvailability::State::kRestartRequired;
      result.detail = u"Restart Windows to finish storage setup.";
    }
  } else {
    result.state = WindowsVaultAvailability::State::kUnavailable;
    result.detail = u"The installed storage provider is not supported.";
  }
  FreeLibrary(dokan);
  return package;
}
inline WindowsVaultAvailability WindowsVault::Probe() {
  if (custos::windows::Client::Available() != CUSTOS_OK) {
    WindowsVaultAvailability result;
    result.detail =
        u"Aven's bundled encryption is unavailable. Repair or reinstall Aven.";
    return result;
  }
  const auto package = ReadPackage();
  if (package) {
    auto result = package->availability;
    result.custos_available = true;
    result.hardware_capabilities =
        custos::windows::HardwareKeys::Capabilities();
    return result;
  }
  WindowsVaultAvailability result;
  result.custos_available = true;
  result.detail =
      u"Private Spaces storage support is missing or damaged. "
      u"Reinstall Aven to repair it.";
  return result;
}

inline void WindowsVault::CacheBackend() {
  active_mount_ = backend_ && backend_->owns_mount();
  process_ = backend_ ? backend_->process_handle() : nullptr;
}
inline std::u16string WindowsVault::FailureMessage(uint32_t result,
                                                   uint32_t credential) {
  return result == CUSTOS_AUTHENTICATION
             ? credential == 2
                   ? u"Windows Hello could not verify you. Try again."
                   : u"The password or passcode is incorrect."
         : result == CUSTOS_BUSY      ? u"Private storage is busy. Try again."
         : result == CUSTOS_CANCELLED ? u"Authentication was cancelled."
         : result == CUSTOS_RATE_LIMITED
             ? u"Wait before trying authentication again."
         : result == CUSTOS_FALLBACK_REQUIRED
             ? u"Use this Space's Aven password or passcode to continue."
         : result == CUSTOS_HARDWARE_LOCKOUT
             ? credential == 2
                   ? u"Windows Hello is locked. Unlock it in Windows, or use "
                     u"this Space's password if one is configured."
                   : u"The TPM is locked. Wait before trying again."
         : result == CUSTOS_RETRY_STATE_UNAVAILABLE
             ? u"Authentication retry information is unavailable. The Space "
               u"remains protected; its recovery key is required."
         : result == CUSTOS_UNAVAILABLE
             ? credential == 2
                   ? u"Windows Hello is unavailable. Check Windows sign-in "
                     u"options and restart Aven."
                   : u"Device protection is unavailable. Check Windows "
                     u"Security "
                     u"and restart Aven. Existing Spaces stay protected."
         : result == CUSTOS_UNSUPPORTED_VERSION
             ? u"This private storage format is not supported."
         : result == CUSTOS_IDENTITY_ERROR
             ? u"The private storage identity changed. Its files were "
               u"preserved."
             : u"Private storage could not finish. Its data and recovery "
               u"information were preserved.";
}
inline void WindowsVault::CustosError(uint32_t result, uint32_t credential) {
  error_ = FailureMessage(result, credential);
}
inline bool WindowsVault::CheckAuthentication(uint32_t& result) {
  uint32_t wait = 0;
  result = backend_->CheckAttempt(base::Time::Now().InSecondsFSinceUnixEpoch(),
                                  &wait);
  if (result == CUSTOS_OK)
    return true;
  if (wait)
    error_ = u"Too many attempts. Wait before trying again.";
  else
    CustosError(result);
  return false;
}
inline bool WindowsVault::RecordAuthentication(uint32_t result) {
  using Retry = uint32_t (*)(uint32_t);
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  const auto retry = reinterpret_cast<Retry>(
      core ? GetProcAddress(core, "aven_core_space_retry_seconds") : nullptr);
  return retry &&
         backend_->RecordAttempt(base::Time::Now().InSecondsFSinceUnixEpoch(),
                                 retry, result);
}
inline std::unique_ptr<WindowsVault> WindowsVault::Open(
    base::FilePath root,
    std::string space,
    std::string profile,
    std::string credential,
    bool create,
    std::unique_ptr<windows::SpaceSecret> secret,
    WindowsVaultAuthentication authentication,
    base::FilePath recovery_destination,
    std::vector<std::wstring> forbidden_roots,
    uint32_t* crypto_result) {
  if (!crypto_result || !secret)
    return nullptr;
  *crypto_result = CUSTOS_INVALID;
  auto vault = std::unique_ptr<WindowsVault>(new WindowsVault);
  if (vault->Start(std::move(root), std::move(space), std::move(profile),
                   std::move(credential), create, *secret, authentication,
                   recovery_destination, std::move(forbidden_roots),
                   *crypto_result))
    return vault;
  vault->CacheBackend();
  vault->ready_ = false;
  DWORD exit = 0;
  const bool custody =
      vault->process_ &&
      (!GetExitCodeProcess(vault->process_, &exit) || exit == STILL_ACTIVE);
  // Never destroy a partially mounted adapter as if it had sealed successfully.
  if (custody || vault->active_mount_ ||
      (vault->backend_ && vault->backend_->mounted())) {
    vault->pending_ = true;
    return vault;
  }
  return nullptr;
}
inline CustosHardwareRequest WindowsVault::HardwareRequest(
    uint32_t operation,
    WindowsVaultAuthentication authentication) {
  return {operation,
          authentication.credential,
          authentication.mode,
          3,
          3,
          1,
          300,
          static_cast<uint64_t>(base::Time::Now().InSecondsFSinceUnixEpoch())};
}
inline WindowsVaultAuthenticationOptions
WindowsVault::ReadAuthenticationOptions(base::FilePath root,
                                        std::string space,
                                        std::string profile,
                                        std::string credential) {
  WindowsVault vault;
  windows::SpaceSecret secret;
  uint32_t result = CUSTOS_STATE_ERROR;
  if (!vault.Start(std::move(root), std::move(space), std::move(profile),
                   std::move(credential), false, secret, {}, {}, {}, result,
                   true))
    return {result};
  return vault.AuthenticationOptions();
}
inline WindowsVaultAuthenticationOptions WindowsVault::AuthenticationOptions() {
  WindowsVaultAuthenticationOptions result;
  if (!client_)
    return result;
  const auto hardware = client_->UsesHardwareAuthentication();
  if (hardware > 1) {
    result.result = CUSTOS_UNSUPPORTED_VERSION;
    return result;
  }
  result.hardware = hardware == 1;
  if (!result.hardware) {
    result.result = CUSTOS_OK;
    result.availability.mode = 3;
    result.availability.password_enabled = 1;
    return result;
  }
  result.result = client_->HardwareAvailability(
      static_cast<uint64_t>(base::Time::Now().InSecondsFSinceUnixEpoch()),
      result.availability);
  return result;
}
inline bool WindowsVault::Start(base::FilePath root,
                                std::string space,
                                std::string profile,
                                std::string credential,
                                bool create,
                                windows::SpaceSecret& secret,
                                WindowsVaultAuthentication authentication,
                                const base::FilePath& recovery,
                                std::vector<std::wstring> forbidden_roots,
                                uint32_t& result,
                                bool inspect_only) {
  using namespace windows::vault_files;
  std::array<uint8_t, 16> id{}, check{};
  if (!custos::windows::ParseVaultId(space, check) ||
      !custos::windows::ParseVaultId(profile, check) ||
      !custos::windows::ParseVaultId(credential, id) ||
      !windows::space_vault::PlainDirectory(root.value(), false))
    return false;
  const auto package = ReadPackage();
  if (!package ||
      package->availability.state != WindowsVaultAvailability::State::kReady ||
      custos::windows::Client::Available() != CUSTOS_OK) {
    result = CUSTOS_UNAVAILABLE;
    CustosError(result, authentication.credential);
    return false;
  }
  // The form's capability snapshot may be stale by the time this worker
  // runs. Refuse enrollment before creating any storage or journal.
  if (create &&
      !WindowsSpaceEnrollment(custos::windows::HardwareKeys::Capabilities(),
                              authentication.credential, authentication.mode)) {
    result = CUSTOS_UNAVAILABLE;
    CustosError(result, authentication.credential);
    return false;
  }
  root_ = root.value();
  space_ = base::ToUpperASCII(space);
  profile_ = base::ToUpperASCII(profile);
  credential_ = base::ToUpperASCII(credential);
  profile_path_ = root.AppendASCII("Profile " + profile_);
  const auto containers = root.AppendASCII("Aven Vaults");
  control_ = containers.AppendASCII(credential_).value();
  data_ = Join(control_, L"data");
  removal_ = Join(control_, L"ordinary");
  temporary_ = Join(control_, L"mount");
  identity_ = "Aven Windows vault 2\n" + space_ + "\n" + profile_ + "\n" +
              credential_ + "\n";
  if (create) {
    auto parent = OpenNode(containers.value(), READ_CONTROL);
    if (!parent) {
      if (!Directory(containers.value()))
        return false;
      parent = OpenNode(containers.value(), READ_CONTROL);
    }
    if (!parent || !Ordinary(parent.get(), true) || !PrivateACL(parent.get()) ||
        !Directory(control_) ||
        !WriteNew(Join(control_, L"binding"), identity_))
      return false;
  }
  auto control = OpenNode(control_, READ_CONTROL);
  const auto control_id = control ? FileIdentity(control.get()) : std::nullopt;
  const auto binding = Read(Join(control_, L"binding"), 256);
  if (!control_id || !Ordinary(control.get(), true) ||
      !PrivateACL(control.get()) || !binding ||
      std::string(binding->begin(), binding->end()) != identity_)
    return false;
  control_id_ = *control_id;
  custos::windows::StorageConfiguration configuration{
      id,
      control_,
      data_,
      profile_path_.value(),
      identity_,
      package->engine,
      package->controller,
      {L"Aven Private Space", L"Aven Private Storage", L"aven_private_storage",
       L"AVEN_VAULT"}};
  backend_ =
      std::make_unique<custos::windows::Storage>(std::move(configuration));
  hardware_ =
      std::make_unique<custos::windows::HardwareKeys>(id, authentication.owner);
  client_ = std::make_unique<custos::windows::Client>(backend_->callbacks(),
                                                      hardware_->callbacks());
  result = client_->OpenHardwareJournal(
      id, base::WideToUTF8(Join(control_, L"journal.sqlite")));
  if (result != CUSTOS_OK) {
    CustosError(result, authentication.credential);
    return false;
  }
  if (create) {
    enrollment_ = true;
    const auto request = HardwareRequest(0, authentication);
    result = client_->PrepareHardware(id, request, secret.utf8);
    if (result != CUSTOS_OK) {
      CustosError(result, authentication.credential);
      return false;
    }
    custos::windows::Buffer kit, exported_id;
    result = client_->ExportPrepared(kit, exported_id);
    if (result != CUSTOS_OK || exported_id.bytes().size() != id.size() ||
        !std::equal(id.begin(), id.end(), exported_id.bytes().begin())) {
      if (result == CUSTOS_OK)
        result = CUSTOS_IDENTITY_ERROR;
      CustosError(result, authentication.credential);
      return false;
    }
    forbidden_roots.push_back(root_);
    forbidden_roots.push_back(control_);
    std::vector<uint8_t> readback;
    const bool saved =
        !recovery.empty() &&
        custos::windows::Storage::SaveRecoveryKit(
            recovery.value(), forbidden_roots, kit.bytes(), readback);
    if (!saved) {
      if (!readback.empty())
        SecureZeroMemory(readback.data(), readback.size());
      result = CUSTOS_CONFIRM_RECOVERY;
      error_ =
          u"The recovery key could not be saved and verified. Choose a "
          u"new file outside Aven's data.";
      return false;
    }
    creation_attempted_ = true;
    result = client_->Create(readback);
    SecureZeroMemory(readback.data(), readback.size());
    client_->DiscardPrepared();
    if (result != CUSTOS_OK && creation_attempted_) {
      const auto creation_error = result;
      // Keep the Client that owns prepared admission through reconciliation.
      auto recovered = client_->Load(id);
      if (recovered == CUSTOS_OK) {
        custos::windows::Buffer output;
        const auto recovery_request = HardwareRequest(1, authentication);
        recovered = client_->HardwareCommand(
            recovery_request,
            authentication.credential == 2 ? std::string_view{} : secret.utf8,
            {}, output);
      }
      CacheBackend();
      // Recovery is custody cleanup, never successful browser enrollment.
      result = creation_error;
    }
  } else {
    result = client_->Load(id);
  }
  if (result != CUSTOS_OK) {
    CustosError(result, authentication.credential);
    return false;
  }
  if (inspect_only)
    return true;
  auto password = std::make_unique<windows::SpaceSecret>();
  if (authentication.credential == 1)
    password->utf8.swap(secret.utf8);
  return Unlock(std::move(password), authentication, &result);
}
inline bool WindowsVault::Unlock(std::unique_ptr<windows::SpaceSecret> secret,
                                 WindowsVaultAuthentication authentication,
                                 uint32_t* result) {
  if (!result || !secret || !client_ || !backend_ || publication_attempted_)
    return false;
  ready_ = false;
  error_.clear();
  directory_.reset();
  if (client_->status() == UINT32_MAX) {
    std::array<uint8_t, 16> id{};
    if (!custos::windows::ParseVaultId(credential_, id))
      return false;
    *result = client_->Load(id);
    if (*result != CUSTOS_OK) {
      CustosError(*result, authentication.credential);
      return false;
    }
  }
  custos::windows::Buffer output;
  const auto hardware = client_->UsesHardwareAuthentication();
  if (hardware == 1) {
    hardware_->SetWindow(authentication.owner);
    const auto request = HardwareRequest(9, authentication);
    *result = client_->HardwareCommand(request, secret->utf8, {}, output);
  } else if (hardware == 0 && authentication.credential == 1) {
    if (!CheckAuthentication(*result))
      return false;
    *result = CUSTOS_OK;
    const auto status = client_->status();
    if (status == CUSTOS_UNLOCKED) {
      *result = CUSTOS_STATE_ERROR;
    } else if (status != CUSTOS_LOCKED) {
      *result = client_->Command(CUSTOS_RECOVER, secret->utf8, {}, output);
    }
    if (*result == CUSTOS_OK)
      *result = client_->Command(CUSTOS_UNLOCK, secret->utf8, {}, output);
    if (!RecordAuthentication(*result))
      *result = CUSTOS_ADAPTER_ERROR;
  } else {
    *result = hardware == 0 ? CUSTOS_UNAVAILABLE : CUSTOS_UNSUPPORTED_VERSION;
  }
  CacheBackend();
  if (*result != CUSTOS_OK) {
    CustosError(*result, authentication.credential);
    pending_ = active_mount_.load();
    return false;
  }
  if (!AdmitMount()) {
    *result = CUSTOS_IDENTITY_ERROR;
    CustosError(*result, authentication.credential);
    pending_ = true;
    return false;
  }
  pending_ = false;
  ready_ = true;
  return true;
}
inline bool WindowsVault::Authenticate(
    std::unique_ptr<windows::SpaceSecret> secret,
    WindowsVaultAuthentication authentication,
    uint32_t* result) {
  if (!result || !secret || !client_ || !backend_ || !ready_)
    return false;
  error_.clear();
  custos::windows::Buffer output;
  const auto hardware = client_->UsesHardwareAuthentication();
  if (hardware == 1) {
    hardware_->SetWindow(authentication.owner);
    const auto request = HardwareRequest(3, authentication);
    *result = client_->HardwareCommand(request, secret->utf8, {}, output);
  } else if (hardware == 0 && authentication.credential == 1) {
    if (!CheckAuthentication(*result))
      return false;
    *result = client_->Command(CUSTOS_AUTHENTICATE, secret->utf8, {}, output);
    if (!RecordAuthentication(*result))
      *result = CUSTOS_ADAPTER_ERROR;
  } else {
    *result = hardware == 0 ? CUSTOS_UNAVAILABLE : CUSTOS_UNSUPPORTED_VERSION;
  }
  if (*result != CUSTOS_OK) {
    CustosError(*result, authentication.credential);
    return false;
  }
  return true;
}
inline bool WindowsVault::AdmitMount() {
  using namespace windows::vault_files;
  const auto* mounted = backend_->mounted();
  const auto* provider = backend_->provider();
  if (!mounted || !provider || !provider->Ready())
    return false;
  auto observed = provider->Inspect(profile_path_.value());
  auto alias =
      OpenNode(profile_path_.value(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ);
  const auto id = alias ? FileIdentity(alias.get()) : std::nullopt;
  const auto volume = windows::space_vault::VirtualRoot(mounted->nt_path);
  const auto marker =
      Read(Join(mounted->volume_path, L".aven-private\\Identity"), 256);
  HANDLE copy = nullptr;
  if (!observed || observed->nt_path != mounted->nt_path ||
      !windows::space_vault::SameFile(observed->file, mounted->file) || !id ||
      !volume || *volume != mounted->volume_path || !marker ||
      std::string(marker->begin(), marker->end()) != identity_ ||
      !PrivateACL(mounted->directory.get()) ||
      !DuplicateHandle(GetCurrentProcess(), mounted->directory.get(),
                       GetCurrentProcess(), &copy, 0, false,
                       DUPLICATE_SAME_ACCESS))
    return false;
  directory_.reset(copy);
  alias_id_ = *id;
  mounted_file_ = mounted->file;
  nt_ = mounted->nt_path;
  mounted_root_ = mounted->volume_path;
  return true;
}
inline bool WindowsVault::BeginLock() {
  ready_ = false;
  directory_.reset();
  if (!client_)
    return Fail(u"Private storage still needs recovery.");
  if (client_->status() == CUSTOS_LOCKED)
    return true;
  custos::windows::Buffer output;
  const auto result = client_->Command(CUSTOS_BEGIN_LOCK, {}, {}, output);
  CacheBackend();
  if (result != CUSTOS_OK) {
    CustosError(result);
    pending_ = true;
    return false;
  }
  error_.clear();
  return true;
}
inline bool WindowsVault::Seal() {
  ready_ = false;
  directory_.reset();
  ordinary_.reset();
  if (publication_attempted_ && !removal_committed_)
    return Fail(
        u"Remove Protection may have completed. Its readable and encrypted "
        u"copies were preserved.");
  if (!client_)
    return Fail(u"Private storage still needs recovery.");
  if (client_->status() == CUSTOS_UNLOCKED && !BeginLock())
    return false;
  uint32_t result = CUSTOS_OK;
  if (client_->status() == CUSTOS_SEALING) {
    custos::windows::Buffer output;
    result = client_->Command(CUSTOS_FINISH_LOCK, {}, {}, output);
  }
  CacheBackend();
  if (result != CUSTOS_OK || client_->status() != CUSTOS_LOCKED || active_mount_) {
    CustosError(result == CUSTOS_OK ? CUSTOS_STATE_ERROR : result);
    pending_ = true;
    return false;
  }
  pending_ = false;
  error_.clear();
  return true;
}
inline bool WindowsVault::CommitEnrollment() {
  if (!enrollment_ || !ready_ || pending_)
    return false;
  return true;
}
inline bool WindowsVault::SameOwnedDirectory(
    const std::wstring& path,
    windows::vault_files::Identity expected) const {
  using namespace windows::vault_files;
  auto directory = OpenNode(path, READ_CONTROL);
  return directory && FileIdentity(directory.get()) == expected &&
         Ordinary(directory.get(), true) && PrivateACL(directory.get());
}
inline std::optional<std::string> WindowsVault::EncodeTree(
    const windows::vault_files::Tree& tree) {
  base::DictValue rows;
  constexpr std::string_view hex = "0123456789abcdef";
  for (const auto& [name, entry] : tree) {
    base::DictValue row;
    row.Set("id", windows::vault_files::EncodeIdentity(entry.identity));
    row.Set("reference", entry.reference_identity);
    row.Set("attributes", static_cast<int>(entry.attributes));
    base::DictValue streams;
    for (const auto& [stream, hash] : entry.streams) {
      std::string digest;
      for (const auto byte : hash) {
        digest.push_back(hex[byte >> 4]);
        digest.push_back(hex[byte & 15]);
      }
      streams.Set(base::WideToUTF8(stream), digest);
    }
    row.Set("streams", std::move(streams));
    rows.Set(base::WideToUTF8(name), std::move(row));
  }
  std::string text;
  if (!base::JSONWriter::Write(rows, &text) || text.size() > 64 * 1024 * 1024)
    return std::nullopt;
  return text;
}
inline bool WindowsVault::SavePrivateTree(
    const wchar_t* leaf,
    const windows::vault_files::Tree& tree) {
  const auto text = EncodeTree(tree);
  return text && windows::vault_files::Replace(
                     mounted_root_ + L".aven-private\\" + leaf, *text);
}
inline std::optional<windows::vault_files::Tree> WindowsVault::DecodeTree(
    std::string_view text) {
  using namespace windows::vault_files;
  const auto value = base::JSONReader::Read(text, base::JSON_PARSE_RFC);
  if (!value || !value->is_dict() || value->GetDict().size() > 1000000)
    return std::nullopt;
  Tree tree;
  for (const auto row : value->GetDict()) {
    const auto name = base::UTF8ToWide(row.first);
    if (base::WideToUTF8(name) != row.first || !row.second.is_dict())
      return std::nullopt;
    if (!name.empty()) {
      std::wstring_view remainder(name);
      unsigned depth = 0;
      for (;;) {
        const auto end = remainder.find(L'\\');
        if (++depth > 128 || !Leaf(remainder.substr(0, end)))
          return std::nullopt;
        if (end == remainder.npos)
          break;
        remainder.remove_prefix(end + 1);
      }
    }
    const auto& fields = row.second.GetDict();
    const auto* encoded = fields.FindString("id");
    const auto id = encoded ? DecodeIdentity(*encoded) : std::nullopt;
    const auto* reference = fields.FindString("reference");
    const auto attributes = fields.FindInt("attributes");
    const auto* streams = fields.FindDict("streams");
    if (!id || !reference || !attributes || !streams || streams->size() > 64 ||
        (*attributes & FILE_ATTRIBUTE_REPARSE_POINT))
      return std::nullopt;
    Entry entry;
    entry.identity = *id;
    entry.reference_identity = *reference;
    entry.attributes = *attributes;
    for (const auto stream : *streams) {
      if (!stream.second.is_string() || stream.second.GetString().size() != 64)
        return std::nullopt;
      const auto& digest_text = stream.second.GetString();
      Digest digest{};
      for (size_t index = 0; index < digest.size(); ++index) {
        const auto digit = [](char value) {
          return value >= '0' && value <= '9'   ? value - '0'
                 : value >= 'a' && value <= 'f' ? value - 'a' + 10
                                                : -1;
        };
        const int high = digit(digest_text[index * 2]),
                  low = digit(digest_text[index * 2 + 1]);
        if (high < 0 || low < 0)
          return std::nullopt;
        digest[index] = static_cast<uint8_t>(high * 16 + low);
      }
      entry.streams.emplace(base::UTF8ToWide(stream.first), digest);
    }
    if (!tree.emplace(name, std::move(entry)).second)
      return std::nullopt;
  }
  return tree.contains(L"") ? std::optional(std::move(tree)) : std::nullopt;
}

inline void WindowsVault::BuildRebindings(
    const windows::vault_files::Tree& from,
    const windows::vault_files::Tree& to) {
  rebindings_.clear();
  for (const auto& [name, item] : from) {
    if (name.empty() || (item.attributes & FILE_ATTRIBUTE_DIRECTORY))
      continue;
    const auto found = to.find(name);
    if (found == to.end() || item.streams != found->second.streams)
      continue;
    const auto path = base::WideToUTF8(profile_path_.value() + L"\\" + name);
    rebindings_.push_back({path, item.reference_identity, path,
                           found->second.reference_identity});
  }
}

inline bool WindowsVault::ValidateProfileRoot() const {
  return ready_ && ValidateRetainedMount();
}
inline bool WindowsVault::ValidateRemovalSource() const {
  // Index rebinding retains the verified copy after browsing access is revoked.
  return !ready_ && removal_token_ && phase_ == "copy" &&
         !publication_attempted_ && !removal_published_ &&
         !removal_tree_.empty() && SameOwnedDirectory(control_, control_id_) &&
         SameOwnedDirectory(removal_, removal_id_) && ValidateRetainedMount();
}
inline bool WindowsVault::ValidateRetainedMount() const {
  if (!backend_ || !backend_->provider() || pending_ || removal_published_)
    return false;
  auto observed = backend_->provider()->Inspect(profile_path_.value());
  if (!observed || observed->nt_path != nt_ ||
      !windows::space_vault::SameFile(observed->file, mounted_file_) ||
      !windows::vault_files::PrivateACL(observed->directory.get()))
    return false;
  const auto bytes = windows::vault_files::Read(
      mounted_root_ + L".aven-private\\Identity", 256);
  return bytes && std::string(bytes->begin(), bytes->end()) == identity_;
}
inline bool WindowsVault::ConfirmWithdrawn() const {
  using namespace windows;
  if (!backend_ || !backend_->provider() || !mounted_file_.dwVolumeSerialNumber)
    return false;
  const auto volume = space_vault::VirtualRoot(nt_);
  return volume && *volume == mounted_root_ &&
         backend_->provider()->ConfirmWithdrawn(profile_path_.value(), nt_);
}
inline windows::InspectedDownloadPath WindowsVault::InspectFile(
    std::filesystem::path path,
    bool directory) const {
  using namespace windows;
  InspectedDownloadPath result;
  path.make_preferred();
  const auto& candidate = path.native();
  const auto& root = profile_path_.value();
  const auto same = [](std::wstring_view left, std::wstring_view right) {
    return left.size() <= 32768 && right.size() <= 32768 &&
           CompareStringOrdinal(left.data(), static_cast<int>(left.size()),
                                right.data(), static_cast<int>(right.size()),
                                TRUE) == CSTR_EQUAL;
  };
  if (!path.is_absolute() || candidate.size() > 32760 ||
      candidate.size() < root.size() ||
      !same(std::wstring_view(candidate).substr(0, root.size()), root) ||
      (candidate.size() > root.size() && candidate[root.size()] != L'\\') ||
      candidate.find(wchar_t(0)) != candidate.npos) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  const auto relative =
      candidate.size() == root.size()
          ? std::wstring_view()
          : std::wstring_view(candidate).substr(root.size() + 1);
  if ((!directory && relative.empty()) ||
      (candidate.size() > root.size() && relative.empty())) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  std::vector<std::wstring> components;
  std::wstring_view remaining = relative;
  while (!remaining.empty()) {
    const auto end = remaining.find(L'\\');
    const auto name = remaining.substr(0, end);
    if (!vault_files::Leaf(name) || name.back() == L'.' ||
        name.back() == L' ' || name.find_first_of(L"<>\"|?*") != name.npos ||
        std::ranges::any_of(name, [](wchar_t value) { return value < 32; })) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
    components.emplace_back(name);
    if (components.size() > 128) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
    if (end == remaining.npos)
      break;
    remaining.remove_prefix(end + 1);
    if (remaining.empty()) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
  }
  if (!ValidateProfileRoot())
    return result;
  // This physical alias stays immutable while any consumer uses the returned
  // handles; actual child IO is anchored to the independently admitted volume.
  auto alias =
      vault_files::OpenNode(root, FILE_READ_ATTRIBUTES, FILE_SHARE_READ);
  const auto alias_id =
      alias ? vault_files::FileIdentity(alias.get()) : std::nullopt;
  if (!alias_id || *alias_id != alias_id_ || !backend_->provider())
    return result;
  auto mounted = backend_->provider()->Inspect(root);
  if (!mounted || mounted->nt_path != nt_ ||
      !space_vault::SameFile(mounted->file, mounted_file_))
    return result;
  result.handles.emplace_back(alias.release());
  result.handles.emplace_back(mounted->directory.release());
  std::wstring anchored = mounted_root_;
  std::wstring suffix;
  for (size_t index = 0; index < components.size(); ++index) {
    anchored = vault_files::Join(anchored, components[index]);
    suffix =
        suffix.empty() ? components[index] : suffix + L"\\" + components[index];
    const bool folder = directory || index + 1 < components.size();
    auto node = vault_files::OpenNode(
        anchored,
        FILE_READ_ATTRIBUTES | READ_CONTROL |
            (folder ? FILE_LIST_DIRECTORY : FILE_READ_DATA),
        FILE_SHARE_READ | (folder ? FILE_SHARE_WRITE : 0));
    if (!node) {
      const DWORD error = GetLastError();
      result.state =
          error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND
              ? DownloadFileState::kMissing
              : DownloadFileState::kUnverified;
      return result;
    }
    BY_HANDLE_FILE_INFORMATION info{};
    if (!vault_files::Ordinary(node.get(), folder) ||
        !GetFileInformationByHandle(node.get(), &info) ||
        info.dwVolumeSerialNumber != mounted_file_.dwVolumeSerialNumber ||
        !vault_files::PrivateACL(node.get())) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
    std::array<wchar_t, 32768> final{};
    const DWORD count = GetFinalPathNameByHandleW(
        node.get(), final.data(), static_cast<DWORD>(final.size()),
        FILE_NAME_NORMALIZED | VOLUME_NAME_NT);
    if (!count || count >= final.size() ||
        !same(std::wstring_view(final.data(), count), nt_ + suffix))
      return result;
    result.handles.emplace_back(node.release());
  }
  if (!directory) {
    const auto identity =
        vault_files::ReferenceIdentity(result.handles.back().get());
    if (!identity)
      return result;
    result.identity = *identity;
  }
  result.canonical_path = profile_path_.value();
  for (const auto& component : components)
    result.canonical_path /= component;
  result.state = DownloadFileState::kPresent;
  return result;
}

inline bool WindowsVault::SaveRemovalReceipt(const std::wstring& root,
                                             std::string_view phase) {
  const auto copy = EncodeTree(removal_tree_);
  const auto retired = retired_tree_.empty() ? std::optional(std::string())
                                             : EncodeTree(retired_tree_);
  if (!copy || !retired)
    return false;
  base::DictValue record;
  record.Set("schema", 2);
  record.Set("space", space_);
  record.Set("profile", profile_);
  record.Set("credential", credential_);
  record.Set("control", windows::vault_files::EncodeIdentity(control_id_));
  record.Set("alias", windows::vault_files::EncodeIdentity(alias_id_));
  record.Set("ordinary", windows::vault_files::EncodeIdentity(removal_id_));
  record.Set("phase", std::string(phase));
  record.Set("copy", *copy);
  record.Set("retired", *retired);
  std::string text;
  if (!base::JSONWriter::Write(record, &text) ||
      !windows::vault_files::Replace(
          windows::vault_files::Join(root, L".aven-private\\Removal.json"),
          text))
    return false;
  phase_ = phase;
  return true;
}
inline bool WindowsVault::ReadRemovalReceipt(const std::wstring& root) {
  const auto bytes = windows::vault_files::Read(
      windows::vault_files::Join(root, L".aven-private\\Removal.json"),
      64 * 1024 * 1024);
  const auto value =
      bytes ? base::JSONReader::Read(
                  std::string_view(reinterpret_cast<const char*>(bytes->data()),
                                   bytes->size()),
                  base::JSON_PARSE_RFC)
            : std::nullopt;
  if (!value || !value->is_dict())
    return false;
  const auto& record = value->GetDict();
  if (record.size() != 10 || record.FindInt("schema") != 2 ||
      !record.FindString("space") || *record.FindString("space") != space_ ||
      !record.FindString("profile") ||
      *record.FindString("profile") != profile_ ||
      !record.FindString("credential") ||
      *record.FindString("credential") != credential_ ||
      !record.FindString("phase") || !record.FindString("copy") ||
      !record.FindString("retired"))
    return false;
  const auto parse = [&](const char* field,
                         windows::vault_files::Identity& out) {
    const auto* text = record.FindString(field);
    const auto id =
        text ? windows::vault_files::DecodeIdentity(*text) : std::nullopt;
    if (!id || (out.volume && out != *id))
      return false;
    out = *id;
    return true;
  };
  const auto copy = DecodeTree(*record.FindString("copy"));
  const auto retired = record.FindString("retired")->empty()
                           ? std::optional(windows::vault_files::Tree())
                           : DecodeTree(*record.FindString("retired"));
  if (!parse("control", control_id_) || !parse("alias", alias_id_) ||
      !parse("ordinary", removal_id_) || !copy || !retired)
    return false;
  if (copy->at(L"").identity != removal_id_)
    return false;
  phase_ = *record.FindString("phase");
  if (phase_ != "copy" && phase_ != "copy-ready" &&
      phase_ != "alias-publishing" && phase_ != "published" &&
      phase_ != "workspace-publishing" && phase_ != "committed")
    return false;
  removal_tree_ = *copy;
  retired_tree_ = *retired;
  return true;
}
inline bool WindowsVault::PrepareRemoval(uint64_t token) {
  using namespace windows::vault_files;
  if (!token || removal_token_ || publication_attempted_ || !client_ ||
      client_->status() != CUSTOS_SEALING || !ValidateRetainedMount())
    return false;
  const auto tree = ProfileSnapshot(mounted_root_);
  if (!tree || !SavePrivateTree(L"RemovalSource.json", *tree))
    return false;
  removal_source_tree_ = *tree;
  if (!Directory(removal_))
    return false;
  auto copied = OpenNode(removal_, READ_CONTROL);
  const auto id = copied ? FileIdentity(copied.get()) : std::nullopt;
  if (!id || !PrivateACL(copied.get()))
    return false;
  removal_id_ = *id;
  removal_token_ = token;
  if (!Copy(mounted_root_, removal_, *tree, CopyOmissions()))
    return Fail(
        u"The readable profile copy is incomplete. Both copies were "
        u"preserved.");
  const auto verified = ProfileSnapshot(removal_);
  if (!verified || !SameContents(*tree, *verified))
    return Fail(u"The readable profile copy could not be verified.");
  BuildRebindings(*tree, *verified);
  removal_tree_ = *verified;
  return SaveRemovalReceipt(removal_, "copy");
}
inline bool WindowsVault::AcceptRemovalIndexCopy() {
  using namespace windows::vault_files;
  if (phase_ != "copy" || !removal_token_ || removal_published_ ||
      removal_discard_only_ || removal_tree_.empty() ||
      !SameOwnedDirectory(removal_, removal_id_))
    return false;
  const auto actual = ProfileSnapshot(removal_);
  if (!actual)
    return false;
  const auto index = [](std::wstring_view name) {
    return name == L"AvenDownloads.sqlite" ||
           name == L"AvenDownloads.sqlite-wal" ||
           name == L"AvenDownloads.sqlite-shm";
  };
  for (const auto& [name, entry] : removal_tree_) {
    if (index(name))
      continue;
    const auto found = actual->find(name);
    if (found == actual->end() || found->second.identity != entry.identity ||
        found->second.streams != entry.streams ||
        !!(found->second.attributes & FILE_ATTRIBUTE_DIRECTORY) !=
            !!(entry.attributes & FILE_ATTRIBUTE_DIRECTORY))
      return false;
  }
  for (const auto& [name, entry] : *actual) {
    if (!index(name)) {
      if (!removal_tree_.contains(name))
        return false;
      continue;
    }
    const auto path = Join(removal_, name);
    auto file = OpenNode(path, GENERIC_READ | READ_CONTROL);
    if (!file || !Ordinary(file.get(), false) || !PrivateACL(file.get()))
      return false;
  }
  if (!actual->contains(L"AvenDownloads.sqlite"))
    return false;
  removal_tree_ = *actual;
  return SaveRemovalReceipt(removal_, "copy-ready");
}

inline bool WindowsVault::VerifyRemovalCopy(
    const windows::vault_files::Tree& actual) const {
  const auto root = actual.find(L"");
  if (root == actual.end() || root->second.identity != removal_id_)
    return false;
  if (!removal_tree_.empty()) {
    // Retirement may already have removed known entries before a busy item.
    for (const auto& [name, entry] : actual) {
      const auto known = removal_tree_.find(name);
      if (known == removal_tree_.end() ||
          known->second.identity != entry.identity ||
          known->second.streams != entry.streams ||
          !!(known->second.attributes & FILE_ATTRIBUTE_DIRECTORY) !=
              !!(entry.attributes & FILE_ATTRIBUTE_DIRECTORY))
        return false;
    }
    return true;
  }
  if (removal_source_tree_.empty())
    return false;
  for (const auto& [name, entry] : actual) {
    const auto source = removal_source_tree_.find(name);
    if (source == removal_source_tree_.end() ||
        source->second.streams != entry.streams ||
        !!(source->second.attributes & FILE_ATTRIBUTE_DIRECTORY) !=
            !!(entry.attributes & FILE_ATTRIBUTE_DIRECTORY))
      return false;
  }
  return true;
}
inline bool WindowsVault::PublishRemoval() {
  using namespace windows::vault_files;
  if (phase_ != "copy-ready" || !removal_token_ || publication_attempted_ ||
      removal_discard_only_ || removal_tree_.empty() ||
      !SameOwnedDirectory(removal_, removal_id_))
    return false;
  {
    const auto actual = ProfileSnapshot(removal_);
    if (!actual || !SameContents(removal_tree_, *actual, true))
      return false;
  }
  if (!Seal())
    return false;
  auto sealed = Snapshot(data_);
  if (!sealed || sealed->empty() || !client_ ||
      client_->status() != CUSTOS_LOCKED || backend_->owns_mount())
    return false;
  retired_tree_ = std::move(*sealed);
  if (!SaveRemovalReceipt(removal_, "alias-publishing"))
    return false;
  auto alias = OpenNode(profile_path_.value(), READ_CONTROL | WRITE_DAC,
                        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  PrivateSecurity security;
  if (!alias || FileIdentity(alias.get()) != alias_id_ ||
      !security.AllowClosedStubRemoval(alias.get()))
    return false;
  alias.reset();
  if (!MoveFileExW(windows::space_vault::IoPath(profile_path_.value()).c_str(),
                   windows::space_vault::IoPath(temporary_).c_str(),
                   MOVEFILE_WRITE_THROUGH) ||
      !backend_->RelocateClosedAlias(temporary_) ||
      !MoveFileExW(windows::space_vault::IoPath(removal_).c_str(),
                   windows::space_vault::IoPath(profile_path_.value()).c_str(),
                   MOVEFILE_WRITE_THROUGH))
    return Fail(
        u"Profile publication is incomplete. Both copies were preserved.");
  removal_published_ = true;
  ordinary_ =
      OpenNode(profile_path_.value(), FILE_LIST_DIRECTORY | READ_CONTROL,
               FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  if (!ordinary_ || FileIdentity(ordinary_.get()) != removal_id_ ||
      !PrivateACL(ordinary_.get()))
    return Fail(u"The ordinary profile publication could not be verified.");
  // Sealing and moving the alias separate the staging check from the path
  // that Core will use. Require a complete readable tree at that path.
  const auto published = ProfileSnapshot(profile_path_.value());
  if (!published || !SameContents(removal_tree_, *published, true) ||
      !SaveRemovalReceipt(profile_path_.value(), "published"))
    return Fail(u"The ordinary profile publication could not be verified.");
  // Physical copy witness only; the caller must also prove current ordinary
  // Core ownership.
  ordinary_usable_ = true;
  return true;
}
inline bool WindowsVault::PreserveRemovalPublication() {
  if (!ordinary_usable_ || phase_ != "published" || !removal_published_ ||
      !removal_token_ || publication_attempted_ || removal_committed_ ||
      !SameOwnedDirectory(profile_path_.value(), removal_id_))
    return false;
  // A failed receipt write may itself have committed. No rollback afterward.
  publication_attempted_ = true;
  return SaveRemovalReceipt(profile_path_.value(), "workspace-publishing");
}
inline bool WindowsVault::CommitRemoval() {
  using namespace windows::vault_files;
  if (!publication_attempted_ || !removal_published_ || !removal_token_ ||
      !client_ || !backend_ || client_->status() != CUSTOS_LOCKED ||
      backend_->owns_mount() || retired_tree_.empty() ||
      !SameOwnedDirectory(control_, control_id_) ||
      !SameOwnedDirectory(profile_path_.value(), removal_id_))
    return false;
  if (!removal_committed_) {
    if (!SaveRemovalReceipt(profile_path_.value(), "committed"))
      return Fail(
          u"Ordinary publication is uncertain. Both copies were preserved.");
    removal_committed_ = true;
    ordinary_usable_ = true;
  }
  // Client and its backend lease remain alive until exact data retirement ends.
  const DWORD attributes =
      GetFileAttributesW(windows::space_vault::IoPath(data_).c_str());
  const DWORD absent = GetLastError();
  if (attributes != INVALID_FILE_ATTRIBUTES) {
    if (!Retire(data_, retired_tree_))
      return Fail(
          u"Protection was removed. Old encrypted storage cleanup is "
          u"pending; the ordinary profile remains usable.");
  } else if (absent != ERROR_FILE_NOT_FOUND && absent != ERROR_PATH_NOT_FOUND) {
    return Fail(
        u"Protection was removed, but encrypted storage cleanup could "
        u"not be verified.");
  }
  retired_ = true;
  pending_ = !SaveTerminalReceipt();
  ordinary_.reset();
  cleanup_only_ = !active_mount_;
  return !pending_;
}
inline bool WindowsVault::SaveTerminalReceipt() {
  base::DictValue record;
  record.Set("schema", 2);
  record.Set("space", space_);
  record.Set("profile", profile_);
  record.Set("credential", credential_);
  record.Set("ordinary", windows::vault_files::EncodeIdentity(removal_id_));
  record.Set("phase", "retired");
  std::string text;
  return base::JSONWriter::Write(record, &text) &&
         windows::vault_files::Replace(
             windows::vault_files::Join(control_, L"retired"), text);
}
inline bool WindowsVault::CompleteRemovalCleanup() {
  using namespace windows::vault_files;
  if (!retired_ || !removal_committed_ || active_mount_ ||
      !SameOwnedDirectory(profile_path_.value(), removal_id_))
    return false;
  const auto path = Join(profile_path_.value(), L".aven-private\\Removal.json");
  Tree own;
  if (!SnapshotInto(profile_path_.value(), L".aven-private\\Removal.json", own,
                    0))
    return false;
  const auto entry = own.find(L".aven-private\\Removal.json");
  if (entry == own.end() || !ReadRemovalReceipt(profile_path_.value()) ||
      phase_ != "committed" || !Retire(path, Tree{{L"", entry->second}}))
    return false;
  ordinary_.reset();
  pending_ = false;
  return true;
}
inline bool WindowsVault::RetireCopy(const std::wstring& root) {
  using namespace windows::vault_files;
  const auto actual = ProfileSnapshot(root);
  if (!actual || !VerifyRemovalCopy(*actual))
    return false;
  auto expected = removal_tree_;
  Tree own;
  if (!SnapshotInto(root, L".aven-private\\Removal.json", own, 0))
    return false;
  const auto marker = own.find(L".aven-private\\Removal.json");
  if (marker == own.end() || !ReadRemovalReceipt(root))
    return false;
  expected[L".aven-private\\Removal.json"] = marker->second;
  return Retire(root, expected);
}
inline bool WindowsVault::RollbackRemoval(bool discard_live_index_changes) {
  using namespace windows::vault_files;
  ordinary_.reset();
  if (publication_attempted_ || removal_committed_)
    return Fail(
        u"Workspace publication may have completed. Both copies and "
        u"recovery information were preserved.");
  if (!removal_token_ || removal_tree_.empty())
    return Seal();
  if (!removal_published_ && phase_ == "alias-publishing" &&
      (!SameOwnedDirectory(profile_path_.value(), alias_id_) ||
       !Empty(profile_path_.value())))
    return Fail(
        u"The profile alias may have moved. Both copies were preserved.");
  if (removal_published_) {
    if (!SameOwnedDirectory(profile_path_.value(), removal_id_) ||
        !SameOwnedDirectory(temporary_, alias_id_) || !Empty(temporary_) ||
        !RetireCopy(profile_path_.value()) ||
        !MoveFileExW(
            windows::space_vault::IoPath(temporary_).c_str(),
            windows::space_vault::IoPath(profile_path_.value()).c_str(),
            MOVEFILE_WRITE_THROUGH) ||
        !backend_->RelocateClosedAlias(profile_path_.value()))
      return Fail(
          u"Cancelled removal could not safely restore its private alias.");
    removal_published_ = false;
  } else {
    if (!SameOwnedDirectory(removal_, removal_id_))
      return false;
    const auto actual = ProfileSnapshot(removal_);
    if (!actual)
      return false;
    if (discard_live_index_changes) {
      // Only the existing coordinator's checked-close cancellation grants this.
      const auto index = [](std::wstring_view name) {
        return name == L"AvenDownloads.sqlite" ||
               name == L"AvenDownloads.sqlite-wal" ||
               name == L"AvenDownloads.sqlite-shm";
      };
      for (const auto& [name, entry] : removal_tree_) {
        const auto found = actual->find(name);
        if (index(name)) {
          if (found == actual->end()) {
            if (name == L"AvenDownloads.sqlite")
              return false;
            continue;
          }
          if (found->second.identity != entry.identity)
            return false;
          auto old_ads = entry.streams, new_ads = found->second.streams;
          old_ads.erase(L"::$DATA");
          new_ads.erase(L"::$DATA");
          if (old_ads != new_ads)
            return false;
        } else if (found == actual->end() ||
                   found->second.identity != entry.identity ||
                   found->second.streams != entry.streams ||
                   !!(found->second.attributes & FILE_ATTRIBUTE_DIRECTORY) !=
                       !!(entry.attributes & FILE_ATTRIBUTE_DIRECTORY)) {
          return false;
        }
      }
      for (const auto& [name, entry] : *actual) {
        if (!index(name)) {
          if (!removal_tree_.contains(name))
            return false;
          continue;
        }
        if (!removal_tree_.contains(name) &&
            (name == L"AvenDownloads.sqlite" || entry.streams.size() != 1 ||
             !entry.streams.contains(L"::$DATA")))
          return false;
        auto file = OpenNode(Join(removal_, name), GENERIC_READ | READ_CONTROL);
        if (!file || !Ordinary(file.get(), false) || !PrivateACL(file.get()) ||
            entry.identity.volume != removal_id_.volume)
          return false;
      }
      removal_tree_ = *actual;
      removal_discard_only_ = true;
      if (!SaveRemovalReceipt(removal_, "copy"))
        return false;
    }
    if (!RetireCopy(removal_))
      return Fail(
          u"The cancelled ordinary copy has unknown or busy files and "
          u"was preserved.");
  }
  removal_token_ = 0;
  removal_id_ = {};
  removal_tree_.clear();
  removal_source_tree_.clear();
  return Seal();
}
inline std::unique_ptr<WindowsVault> WindowsVault::RecoverOrdinary(
    base::FilePath root,
    std::string space,
    std::string profile,
    uint64_t current_workspace_revision) {
  using namespace windows::vault_files;
  std::array<uint8_t, 16> checked{};
  if (!custos::windows::ParseVaultId(space, checked) ||
      !custos::windows::ParseVaultId(profile, checked))
    return nullptr;
  auto result = std::unique_ptr<WindowsVault>(new WindowsVault);
  result->root_ = root.value();
  result->space_ = base::ToUpperASCII(space);
  result->profile_ = base::ToUpperASCII(profile);
  result->profile_path_ = root.AppendASCII("Profile " + result->profile_);
  const auto path =
      Join(result->profile_path_.value(), L".aven-private\\Removal.json");
  const DWORD present =
      GetFileAttributesW(windows::space_vault::IoPath(path).c_str());
  const DWORD absent = GetLastError();
  if (present == INVALID_FILE_ATTRIBUTES &&
      (absent == ERROR_FILE_NOT_FOUND || absent == ERROR_PATH_NOT_FOUND))
    return nullptr;
  result->pending_ = true;
  result->ordinary_revision_ = current_workspace_revision;
  const auto bytes = Read(path, 64 * 1024 * 1024);
  const auto record =
      bytes ? base::JSONReader::Read(
                  std::string_view(reinterpret_cast<const char*>(bytes->data()),
                                   bytes->size()),
                  base::JSON_PARSE_RFC)
            : std::nullopt;
  const auto* credential = record && record->is_dict()
                               ? record->GetDict().FindString("credential")
                               : nullptr;
  if (!credential || !custos::windows::ParseVaultId(*credential, checked)) {
    result->Fail(
        u"The ordinary profile cleanup receipt could not be verified.");
    return result;
  }
  result->credential_ = base::ToUpperASCII(*credential);
  result->control_ =
      root.AppendASCII("Aven Vaults").AppendASCII(result->credential_).value();
  result->data_ = Join(result->control_, L"data");
  result->identity_ = "Aven Windows vault 2\n" + result->space_ + "\n" +
                      result->profile_ + "\n" + result->credential_ + "\n";
  if (!result->ReadRemovalReceipt(result->profile_path_.value()) ||
      (result->phase_ != "workspace-publishing" &&
       result->phase_ != "committed") ||
      !result->SameOwnedDirectory(result->control_, result->control_id_) ||
      !result->SameOwnedDirectory(result->profile_path_.value(),
                                  result->removal_id_)) {
    result->Fail(
        u"The ordinary profile publication identity is uncertain. "
        u"Both copies were preserved.");
    return result;
  }
  // The caller's current ordinary Core ownership/revision lease and exact root
  // admit ordinary use. Its files may legitimately have changed since removal.
  result->ordinary_usable_ = true;
  result->removal_committed_ = true;
  result->removal_published_ = true;
  result->publication_attempted_ = true;
  result->error_ =
      u"The ordinary profile is available. Old encrypted storage is retained "
      u"after the interrupted cleanup.";
  // shortcut: no passwordless postrestart SDK retirement admission exists;
  // retain ciphertext until that SDK contract is explicitly implemented/tested.
  return result;
}

}  // namespace aven
#endif  // AVEN_WINDOWS_CHROMIUM_VAULT_H_
