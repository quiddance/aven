#include "../chromium/vault_files.h"

#include <atomic>
#include <cstdio>
#include <thread>

using namespace aven::windows;

namespace {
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
std::jthread ProbeAlias(std::wstring path,
                        DWORD encrypted_serial,
                        std::atomic<uint64_t>& attempts,
                        std::atomic<bool>& plaintext) {
  return std::jthread([path = std::move(path), encrypted_serial, &attempts,
                       &plaintext](std::stop_token stop) {
    while (!stop.stop_requested()) {
      vault_files::Handle file(
          CreateFileW(path.c_str(), GENERIC_WRITE,
                      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                      nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
      if (file) {
        BY_HANDLE_FILE_INFORMATION info{};
        const bool identified = GetFileInformationByHandle(file.get(), &info);
        constexpr std::string_view bytes = "Disposable alias-write probe";
        DWORD written = 0;
        const bool wrote =
            WriteFile(file.get(), bytes.data(),
                      static_cast<DWORD>(bytes.size()), &written, nullptr) &&
            written == bytes.size();
        if ((identified && info.dwVolumeSerialNumber != encrypted_serial) ||
            (!identified && wrote))
          plaintext = true;
      }
      ++attempts;
      Sleep(1);
    }
  });
}
}  // namespace

int wmain(int count, wchar_t** arguments) {
  using namespace vault_files;
  if (count != 5)
    return 2;
  const auto engine = ParseExpectedSHA(arguments[3]);
  const auto controller = ParseExpectedSHA(arguments[4]);
  if (!engine || !controller)
    return 2;
  space_vault::Provider provider({arguments[1], *engine},
                                 {arguments[2], *controller});
  std::array<wchar_t, 1024> temporary{};
  GUID id{};
  std::array<wchar_t, 39> uuid{};
  if (!GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()) ||
      FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())))
    return 3;
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-crashed-provider-" + uuid.data();
  const auto cipher = root + L"\\cipher", profile = root + L"\\profile";
  StorageKey key;
  std::atomic<uint64_t> attempts{0};
  std::atomic<bool> plaintext{false};
  std::jthread writer;
  const auto stop_writer = [&] {
    if (writer.joinable()) {
      writer.request_stop();
      writer.join();
    }
  };
  const auto failed = [&](const char* stage) {
    const DWORD error = GetLastError();
    stop_writer();
    const auto& observed = provider.last_unmount();
    std::fprintf(stderr,
                 "FAIL %s win32=%lu owned=%d ready=%d accepted=%d crash=%d "
                 "alias_stage=%d volume_error=%lu attempts=%llu plaintext=%d "
                 "fixture=%ls\n",
                 stage, error, provider.OwnsMount(profile), provider.Ready(),
                 observed.command_accepted, observed.alias.crash_withdrawal,
                 static_cast<int>(observed.alias.stage),
                 observed.alias.volume_error,
                 static_cast<unsigned long long>(attempts.load()),
                 plaintext.load(), root.c_str());
    return 1;
  };
  if (!Directory(root) || !Directory(cipher) || !Directory(profile) ||
      BCryptGenRandom(nullptr, key.bytes.data(),
                      static_cast<ULONG>(key.bytes.size()),
                      BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0 ||
      !provider.Initialize(cipher, key.bytes))
    return failed("init");
  if (!provider.isolated_desktop())
    return failed("not-on-owned-non-input-desktop");
  const auto legacy = root + L"\\original-legacy-profile";
  const auto moved_source = root + L"\\reserved-original";
  if (!Directory(legacy) ||
      !WriteNew(legacy + L"\\Cookies", "Preserved original session") ||
      !WriteNew(legacy + L"\\organization",
                "pins,folders,essentials,in-order") ||
      !WriteNew(root + L"\\unknown-preparation", "Preserve unknown bytes"))
    return failed("legacy-interruption-fixture");
  auto original = OpenNode(legacy, FILE_READ_ATTRIBUTES);
  auto container = OpenNode(root, FILE_READ_ATTRIBUTES);
  const auto original_id =
      original ? FileIdentity(original.get()) : std::nullopt;
  const auto container_id =
      container ? FileIdentity(container.get()) : std::nullopt;
  const auto original_tree = Snapshot(legacy);
  if (!original_id || !container_id || !original_tree)
    return failed("record-original-interruption-identities");
  original.reset();
  container.reset();
  auto mounted = provider.Mount(cipher, profile, key.bytes);
  if (!mounted || !PrivateACL(mounted->directory.get()))
    return failed("mount");
  auto alias =
      OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
               FILE_SHARE_READ | FILE_SHARE_WRITE);
  const auto alias_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  PrivateSecurity security;
  if (!alias_id || !security.Apply(alias.get(), true))
    return failed("seal-underlying-stub-before-admission");
  alias.reset();
  if (provider.ConfirmWithdrawn(profile, mounted->nt_path) ||
      !WriteNew(mounted->volume_path + L"private-fixture",
                "Encrypted dummy profile") ||
      !WriteNew(mounted->volume_path + L"private-fixture:Zone.Identifier",
                "[ZoneTransfer]\r\nZoneId=3\r\n"))
    return failed("writable-encrypted-root-with-denied-physical-stub");
  mounted.reset();
  if (!provider.Unmount(profile) || provider.OwnsMount(profile) ||
      !Empty(profile) || provider.last_unmount().alias.crash_withdrawal ||
      !provider.last_unmount().command_accepted ||
      WriteNew(profile + L"\\normal-plaintext-forbidden",
               "Must not be created"))
    return failed("normal-unmount-preserves-stub-denial");
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES);
  const auto closed_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  // Full rights are restored only on the exact closed empty stub for Dokany's
  // documented GENERIC_WRITE mount operation; no consumer is admitted here.
  if (!closed_id || *closed_id != *alias_id || !Ordinary(alias.get(), true) ||
      !Empty(profile) || !security.Apply(alias.get()))
    return failed("closed-stub-remount-preparation");
  alias.reset();
  mounted = provider.Mount(cipher, profile, key.bytes);
  if (!mounted || !PrivateACL(mounted->directory.get()))
    return failed("remount");
  const auto nt = mounted->nt_path, anchored = mounted->volume_path;
  const DWORD encrypted_serial = mounted->serial;
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
                   FILE_SHARE_READ | FILE_SHARE_WRITE);
  const auto remounted_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  if (!remounted_id || *remounted_id != *alias_id ||
      !security.Apply(alias.get(), true) ||
      !Read(anchored + L"private-fixture", 128) ||
      !Read(anchored + L"private-fixture:Zone.Identifier", 128))
    return failed("sealed-stub-and-encrypted-remount-persistence");
  alias.reset();
  if (UnpublishedPreparationIsInert(
          legacy, *original_id, root, *container_id, profile, *alias_id,
          moved_source, L"", nt,
          {PreparationCommandHistory::Phase::kOwnerIntent, provider.pid(),
           provider.birth()}))
    return failed("live-preparation-must-not-be-inert");
  const HANDLE process = provider.process_handle();
  const DWORD pid = provider.pid();
  const uint64_t birth = provider.birth();
  mounted.reset();
  // Deliberate fault injection into this exact hash-admitted dummy child only.
  // Production cleanup never terminates a provider or forces an unmount.
  if (!process || !pid || !birth || GetProcessId(process) != pid ||
      space_vault::Birth(process) != birth ||
      !TerminateProcess(process, ERROR_PROCESS_ABORTED) ||
      WaitForSingleObject(process, 10000) != WAIT_OBJECT_0)
    return failed("crash-exact-owned-child");
  writer = ProbeAlias(profile + L"\\crash-write-probe", encrypted_serial,
                      attempts, plaintext);
  auto deadline = GetTickCount64() + 10000;
  while (!attempts.load()) {
    if (GetTickCount64() >= deadline)
      return failed("immediate-postcrash-alias-probe");
    Sleep(1);
  }
  DWORD volume_error = ERROR_SUCCESS;
  deadline = GetTickCount64() + 20000;
  while (!provider.ConfirmWithdrawn(profile, nt, &volume_error)) {
    if (GetTickCount64() >= deadline)
      return failed("dead-owner-and-recorded-root-withdrawal");
    Sleep(20);
  }
  auto gone = OpenNode(anchored, FILE_READ_ATTRIBUTES,
                       FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  const DWORD inaccessible = gone ? ERROR_SUCCESS : GetLastError();
  if (gone || (inaccessible != ERROR_FILE_NOT_FOUND &&
               inaccessible != ERROR_PATH_NOT_FOUND &&
               inaccessible != ERROR_NO_SUCH_DEVICE &&
               inaccessible != ERROR_DEVICE_NOT_CONNECTED))
    return failed("recorded-root-still-accessible");
  stop_writer();
  if (plaintext.load())
    return failed("postcrash-alias-created-plaintext");
  const auto original_after_exit = Snapshot(legacy);
  if (!UnpublishedPreparationIsInert(
          legacy, *original_id, root, *container_id, profile, *alias_id,
          moved_source, L"", nt,
          {PreparationCommandHistory::Phase::kOwnerIntent, pid, birth}) ||
      !original_after_exit ||
      !SameContents(*original_tree, *original_after_exit, true) ||
      !Read(root + L"\\unknown-preparation", 128))
    return failed("withdrawn-pre-receipt-preparation-is-inert-and-preserved");
  std::puts(
      "OBS live preparation refused; withdrawn pre-receipt preparation "
      "classified inert with original and unknown bytes preserved");

  // Replacement checking is a separate, closed test operation. Grant DELETE
  // only, keeping child creation denied on the exact original physical stub.
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES);
  const auto crashed_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  if (!crashed_id || *crashed_id != *alias_id ||
      !security.AllowClosedStubRemoval(alias.get()))
    return failed("closed-stub-rename-right-only");
  alias.reset();
  const auto saved_alias = root + L"\\original-alias";
  if (!MoveFileExW(profile.c_str(), saved_alias.c_str(),
                   MOVEFILE_WRITE_THROUGH) ||
      !Directory(profile) ||
      !WriteNew(profile + L"\\foreign", "Keep this node"))
    return failed("replacement-fixture");
  const auto replacement = Snapshot(profile);
  if (!replacement || provider.Unmount(profile) || !provider.OwnsMount(profile))
    return failed("replacement-must-be-preserved");
  const auto unchanged = Snapshot(profile);
  if (!unchanged || !SameContents(*replacement, *unchanged, true) ||
      !Retire(profile, *replacement) ||
      !MoveFileExW(saved_alias.c_str(), profile.c_str(),
                   MOVEFILE_WRITE_THROUGH))
    return failed("replacement-must-be-preserved");
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES);
  if (!alias || !security.Apply(alias.get(), true))
    return failed("restored-original-stub-denial");
  alias.reset();
  writer = ProbeAlias(profile + L"\\crash-write-probe", encrypted_serial,
                      attempts, plaintext);
  deadline = GetTickCount64() + 20000;
  while (!provider.Unmount(profile)) {
    if (GetTickCount64() >= deadline)
      return failed("exact-crash-alias-cleanup");
    Sleep(20);
  }
  const auto after_clear = attempts.load();
  deadline = GetTickCount64() + 10000;
  while (attempts.load() == after_clear) {
    if (GetTickCount64() >= deadline)
      return failed("post-tag-retirement-alias-probe");
    Sleep(1);
  }
  stop_writer();
  const auto& observed = provider.last_unmount();
  alias = OpenNode(profile, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
                   FILE_SHARE_READ | FILE_SHARE_WRITE);
  const auto restored_id = alias ? FileIdentity(alias.get()) : std::nullopt;
  if (plaintext.load() || provider.OwnsMount(profile) ||
      !observed.alias.crash_withdrawal || observed.command_accepted ||
      observed.alias.withdrew_device || !restored_id ||
      *restored_id != *alias_id || !Ordinary(alias.get(), true) ||
      !Empty(profile))
    return failed("exact-stub-and-truthful-crash-observation");
  if (!security.AllowClosedStubRemoval(alias.get()))
    return failed("fixture-delete-right-only");
  alias.reset();
  if (!provider.StopWhenUnmounted() ||
      WaitForSingleObject(process, 0) != WAIT_OBJECT_0 ||
      GetProcessId(process) != pid || space_vault::Birth(process) != birth)
    return failed("owned-provider-not-terminal");
  const auto desktop_exists =
      space_vault::PrivateDesktop::Exists(provider.desktop_name());
  if (provider.desktop_handle() || !desktop_exists || *desktop_exists)
    return failed("owned-crash-desktop-not-retired");
  const auto remaining = Snapshot(root);
  if (!remaining || !Retire(root, *remaining))
    return failed("exact-fixture-retirement");
  std::printf(
      "normal sealed unmount/remount passed; crash withdrawal=%lu "
      "alias_stage=%d normal_ack=0 attempts=%llu plaintext=0; "
      "replacement untouched, original stub denied throughout, "
      "owned provider terminal\n",
      observed.alias.volume_error, static_cast<int>(observed.alias.stage),
      static_cast<unsigned long long>(attempts.load()));
  return 0;
}
