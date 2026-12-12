#define AVEN_SPACE_VAULT_TESTING
#include "../chromium/vault_files.h"

#include <cstdio>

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
class SuspendedUI {
 public:
  ~SuspendedUI() { Resume(); }
  bool Suspend(const space_vault::Provider& provider) {
    const HWND receiver = provider.receiver_window();
    DWORD process = 0;
    const DWORD thread =
        receiver ? GetWindowThreadProcessId(receiver, &process) : 0;
    if (!receiver || !thread || process != provider.pid())
      return false;
    thread_.reset(
        OpenThread(THREAD_SUSPEND_RESUME | THREAD_QUERY_LIMITED_INFORMATION,
                   FALSE, thread));
    if (!thread_ || GetProcessIdOfThread(thread_.get()) != process ||
        SuspendThread(thread_.get()) == DWORD(-1))
      return false;
    suspended_ = true;
    return true;
  }
  bool Resume() {
    if (!suspended_)
      return true;
    if (ResumeThread(thread_.get()) == DWORD(-1))
      return false;
    suspended_ = false;
    return true;
  }

 private:
  space_vault::Handle thread_;
  bool suspended_ = false;
};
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
  SuspendedUI suspended;
  std::array<wchar_t, 1024> temporary{};
  GUID id{};
  std::array<wchar_t, 39> uuid{};
  if (!GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()) ||
      FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())))
    return 3;
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-ambiguous-mount-" + uuid.data();
  const auto cipher = root + L"\\cipher", profile = root + L"\\profile";
  StorageKey key;
  const auto failed = [&](const char* stage) {
    const DWORD error = GetLastError();
    const bool resumed = suspended.Resume();
    std::fprintf(stderr,
                 "FAIL %s error=%lu resumed=%d owned=%d ready=%d fixture=%ls\n",
                 stage, error, resumed, provider.OwnsMount(profile),
                 provider.Ready(), root.c_str());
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
      !WriteNew(legacy + L"\\Cookies", "Preserve original") ||
      !WriteNew(root + L"\\unknown-preparation", "Preserve unfinished state"))
    return failed("interrupted-owner-fixture");
  auto original = OpenNode(legacy, FILE_READ_ATTRIBUTES);
  auto container = OpenNode(root, FILE_READ_ATTRIBUTES);
  auto stub = OpenNode(profile, FILE_READ_ATTRIBUTES);
  const auto original_id =
      original ? FileIdentity(original.get()) : std::nullopt;
  const auto container_id =
      container ? FileIdentity(container.get()) : std::nullopt;
  const auto stub_id = stub ? FileIdentity(stub.get()) : std::nullopt;
  const PreparationCommandHistory prior_owner{
      PreparationCommandHistory::Phase::kOwnerIntent, provider.pid(),
      provider.birth()};
  if (!original_id || !container_id || !stub_id)
    return failed("record-interrupted-owner-identities");
  original.reset();
  container.reset();
  stub.reset();
  if (!suspended.Suspend(provider))
    return failed("suspend-own-ui");
  provider.SetControllerTimeoutForTesting(100);
  auto mount = provider.Mount(cipher, profile, key.bytes);
  if (mount || !provider.OwnsMount(profile) || !provider.Ready())
    return failed("ambiguous-intent-must-remain-owned");
  if (!space_vault::PlainDirectory(profile, true) ||
      UnpublishedPreparationIsInert(legacy, *original_id, root, *container_id,
                                    profile, *stub_id, moved_source, L"", L"",
                                    prior_owner))
    return failed("paused-old-owner-with-plain-stub-must-not-be-inert");
  std::puts(
      "OBS timed-out mount retained and inert classification refused "
      "while exact old engine UI was suspended before tag publication");
  if (!suspended.Resume())
    return failed("resume-own-ui");
  provider.SetControllerTimeoutForTesting(5000);
  const auto deadline = GetTickCount64() + 20000;
  while (provider.OwnsMount(profile)) {
    if (provider.Unmount(profile))
      break;
    if (GetTickCount64() >= deadline)
      return failed("normal-cleanup-pending");
    Sleep(20);
  }
  if (provider.OwnsMount(profile) || !Empty(profile) ||
      !provider.StopWhenUnmounted())
    return failed("terminality-or-exact-alias-cleanup");
  const auto desktop_exists =
      space_vault::PrivateDesktop::Exists(provider.desktop_name());
  if (provider.desktop_handle() || !desktop_exists || *desktop_exists)
    return failed("owned-desktop-not-retired");
  if (!UnpublishedPreparationIsInert(legacy, *original_id, root, *container_id,
                                     profile, *stub_id, moved_source, L"", L"",
                                     prior_owner) ||
      !Read(legacy + L"\\Cookies", 128) ||
      !Read(root + L"\\unknown-preparation", 128))
    return failed("inert-only-after-exact-owner-terminal-and-stub-withdrawn");
  std::puts(
      "OBS exact old owner terminal with retired stub; inert refusal "
      "preserved original and unknown preparation bytes");
  const auto owned = Snapshot(root);
  if (!owned || !Retire(root, *owned))
    return failed("fixture-retirement");
  std::puts(
      "ambiguous intent retained, resumed, and normally retired with owner "
      "terminality proved");
  return 0;
}
