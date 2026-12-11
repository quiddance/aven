#include "../chromium/vault_files.h"

#include <cassert>
#include <cstdio>

using namespace aven::windows;

namespace {
std::wstring Dacl(const std::wstring& path) {
  auto file = vault_files::OpenNode(path, READ_CONTROL);
  assert(file);
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  assert(GetSecurityInfo(file.get(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                         nullptr, nullptr, nullptr, nullptr,
                         &descriptor) == ERROR_SUCCESS);
  LPWSTR text = nullptr;
  assert(ConvertSecurityDescriptorToStringSecurityDescriptorW(
      descriptor, SDDL_REVISION_1, DACL_SECURITY_INFORMATION, &text, nullptr));
  const std::wstring result(text);
  LocalFree(text);
  LocalFree(descriptor);
  return result;
}
SECURITY_DESCRIPTOR_CONTROL Control(const std::wstring& path) {
  auto file = vault_files::OpenNode(path, READ_CONTROL);
  assert(file);
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  assert(GetSecurityInfo(file.get(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                         nullptr, nullptr, nullptr, nullptr,
                         &descriptor) == ERROR_SUCCESS);
  SECURITY_DESCRIPTOR_CONTROL control = 0;
  DWORD revision = 0;
  assert(GetSecurityDescriptorControl(descriptor, &control, &revision));
  LocalFree(descriptor);
  return control;
}
void ReplaceBytes(const std::wstring& path, std::string_view bytes) {
  auto file = vault_files::OpenNode(
      path, GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  assert(file);
  DWORD written = 0;
  assert(WriteFile(file.get(), bytes.data(), static_cast<DWORD>(bytes.size()),
                   &written, nullptr) &&
         written == bytes.size());
  assert(SetEndOfFile(file.get()) && FlushFileBuffers(file.get()));
}
void Junction(const std::wstring& path, const std::wstring& target) {
  // Microsoft REPARSE_DATA_BUFFER mount-point layout; both paths are owned.
  struct MountPoint {
    DWORD tag = IO_REPARSE_TAG_MOUNT_POINT;
    WORD length = 0, reserved = 0;
    WORD substitute_offset = 0, substitute_length = 0;
    WORD print_offset = 0, print_length = 0;
    std::array<wchar_t, 1024> names{};
  } point;
  static_assert(offsetof(MountPoint, names) == 16);
  const auto substitute = L"\\??\\" + target;
  assert(substitute.size() + 2 < point.names.size());
  std::ranges::copy(substitute, point.names.begin());
  point.substitute_length = static_cast<WORD>(substitute.size() * 2);
  point.print_offset = point.substitute_length + 2;
  point.length = point.print_offset + 10;
  auto alias = vault_files::OpenNode(path, GENERIC_WRITE);
  DWORD count = 0;
  assert(alias &&
         DeviceIoControl(alias.get(), FSCTL_SET_REPARSE_POINT, &point,
                         point.length + 8, nullptr, 0, &count, nullptr));
}
}  // namespace

int wmain(int count, wchar_t** arguments) {
  using namespace vault_files;
  if (count == 2 && std::wstring_view(arguments[1]) == L"--owner-exit-fixture")
    return 0;
  assert(UnsignedDecimal("18446744073709551615") ==
         std::numeric_limits<uint64_t>::max());
  assert(!UnsignedDecimal("18446744073709551616") && !UnsignedDecimal("") &&
         !UnsignedDecimal("00") && !UnsignedDecimal("-1") &&
         !UnsignedDecimal("1x"));
  using CommandPhase = PreparationCommandHistory::Phase;
  const PreparationCommandHistory no_command{CommandPhase::kNoCommand, 0, 0};
  const DWORD self_pid = GetCurrentProcessId();
  const uint64_t self_birth = space_vault::Birth(GetCurrentProcess());
  assert(self_birth && !RecordedOwnerStopped(self_pid, self_birth));
  assert(RecordedOwnerStopped(self_pid, self_birth + 1));
  assert(!RecordedOwnerStopped(0, self_birth) &&
         !RecordedOwnerStopped(self_pid, 0));
  PSECURITY_DESCRIPTOR original_security = nullptr, denied_security = nullptr;
  assert(GetSecurityInfo(GetCurrentProcess(), SE_KERNEL_OBJECT,
                         DACL_SECURITY_INFORMATION, nullptr, nullptr, nullptr,
                         nullptr, &original_security) == ERROR_SUCCESS);
  SECURITY_DESCRIPTOR_CONTROL process_control = 0;
  DWORD process_revision = 0;
  assert(GetSecurityDescriptorControl(original_security, &process_control,
                                      &process_revision));
  assert(ConvertStringSecurityDescriptorToSecurityDescriptorW(
      L"D:P(D;;0x101000;;;WD)(A;;GA;;;OW)(A;;GA;;;SY)", SDDL_REVISION_1,
      &denied_security, nullptr));
  assert(SetKernelObjectSecurity(
      GetCurrentProcess(),
      DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
      denied_security));
  Handle denied(OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                            FALSE, self_pid));
  const DWORD denied_error = denied ? ERROR_SUCCESS : GetLastError();
  const bool denied_stopped = RecordedOwnerStopped(self_pid, self_birth);
  assert(SetKernelObjectSecurity(
      GetCurrentProcess(),
      DACL_SECURITY_INFORMATION | ((process_control & SE_DACL_PROTECTED)
                                       ? PROTECTED_DACL_SECURITY_INFORMATION
                                       : UNPROTECTED_DACL_SECURITY_INFORMATION),
      original_security));
  LocalFree(denied_security);
  LocalFree(original_security);
  assert(!denied && denied_error == ERROR_ACCESS_DENIED && !denied_stopped);
  std::array<wchar_t, 32768> executable{};
  const DWORD executable_size = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  assert(executable_size && executable_size < executable.size());
  const std::wstring executable_path(executable.data(), executable_size);
  auto child_command =
      space_vault::Quote(executable_path) + L" --owner-exit-fixture";
  STARTUPINFOW child_start{};
  child_start.cb = sizeof(child_start);
  PROCESS_INFORMATION child_info{};
  assert(CreateProcessW(executable_path.c_str(), child_command.data(), nullptr,
                        nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr,
                        &child_start, &child_info));
  Handle child(child_info.hProcess), child_thread(child_info.hThread);
  const uint64_t child_birth = space_vault::Birth(child.get());
  const DWORD child_pid = child_info.dwProcessId;
  assert(child_birth &&
         WaitForSingleObject(child.get(), 10000) == WAIT_OBJECT_0 &&
         RecordedOwnerStopped(child_pid, child_birth));
  child_thread.reset();
  child.reset();
  const auto absent_deadline = GetTickCount64() + 5000;
  for (;;) {
    Handle absent(OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                              FALSE, child_pid));
    if (!absent && GetLastError() == ERROR_INVALID_PARAMETER)
      break;
    assert(GetTickCount64() < absent_deadline);
    Sleep(10);
  }
  assert(RecordedOwnerStopped(child_pid, child_birth));
  const PreparationCommandHistory stopped_owner{CommandPhase::kOwnerIntent,
                                                child_pid, child_birth};
  std::array<wchar_t, 1024> temporary{};
  assert(GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()));
  GUID guid{};
  assert(SUCCEEDED(CoCreateGuid(&guid)));
  std::array<wchar_t, 39> uuid{};
  assert(StringFromGUID2(guid, uuid.data(), static_cast<int>(uuid.size())));
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-vault-files-" + uuid.data();
  assert(Directory(root));
  auto root_node = OpenNode(root, READ_CONTROL);
  assert(root_node && PrivateACL(root_node.get()));
  root_node.reset();
  const auto locked_snapshot = root + L"\\locked-directory-snapshot";
  assert(Directory(locked_snapshot) && Directory(locked_snapshot + L"\\child"));
  assert(WriteNew(locked_snapshot + L"\\child\\payload", "Owned bytes"));
  assert(WriteNew(locked_snapshot + L"\\child\\payload:Zone.Identifier",
                  "Owned ADS"));
  const auto locked_expected = Snapshot(locked_snapshot);
  assert(locked_expected);
  TreeObservation locked_observation;
  std::optional<Tree> locked_actual;
  {
    RetirementBarrier directory, child;
    assert(directory.Lock(locked_snapshot, locked_expected->at(L"")) &&
           child.Lock(locked_snapshot + L"\\child",
                      locked_expected->at(L"child")));
    locked_actual =
        Snapshot(locked_snapshot, FILE_SHARE_READ | FILE_SHARE_DELETE,
                 &locked_observation);
    std::printf(
        "held-directory-snapshot success=%d stage=%.*s error=%lu "
        "ordinal=%zu relative_units=%zu\n",
        locked_actual.has_value(),
        static_cast<int>(locked_observation.stage.size()),
        locked_observation.stage.data(), locked_observation.error,
        locked_observation.ordinal, locked_observation.relative_units);
    std::fflush(stdout);
    assert(child.Restore() && directory.Restore());
  }
  assert(locked_actual && SameContents(*locked_expected, *locked_actual, true));
  assert(Retire(locked_snapshot, *locked_expected));
  const std::wstring global_root =
      L"\\\\?\\GLOBALROOT\\Device\\Volume{01234567-89ab-cdef-0123-456789abcdef}"
      L"\\";
  assert(IoPath(L"C:\\data\\child:Zone.Identifier") ==
         L"\\\\?\\C:\\data\\child:Zone.Identifier");
  assert(IoPath(global_root) == global_root &&
         IoPath(L"\\\\?\\C:\\already") == L"\\\\?\\C:\\already");
  assert(IoPath(L"relative") == L"relative" &&
         IoPath(L"\\\\server\\share") == L"\\\\server\\share");
  const auto long_source = root + L"\\long-source";
  const auto long_target = root + L"\\long-target";
  assert(Directory(long_source) && Directory(long_target));
  std::wstring deep_relative;
  for (unsigned level = 0; Join(long_source, deep_relative).size() < 400;
       ++level) {
    const auto component = std::wstring(48, L'x') + std::to_wstring(level);
    deep_relative =
        deep_relative.empty() ? component : Join(deep_relative, component);
    assert(Directory(Join(long_source, deep_relative)));
  }
  const auto deep = Join(long_source, deep_relative);
  const auto deep_file = Join(deep, L"payload");
  assert(deep_file.size() > MAX_PATH);
  assert(WriteNew(deep_file, "Deep profile bytes"));
  assert(WriteNew(deep_file + L":Zone.Identifier", "Deep ADS"));
  const auto atomic = Join(deep, L"atomic");
  assert(WriteNew(atomic, "before") && Replace(atomic, "after"));
  const auto replaced = Read(atomic, 32);
  assert(replaced &&
         std::string(replaced->begin(), replaced->end()) == "after");
  assert(Hash(deep_file) && Hash(deep_file + L":Zone.Identifier"));
  const auto long_original = Snapshot(long_source);
  assert(long_original && Copy(long_source, long_target, *long_original));
  const auto long_copied = Snapshot(long_target);
  assert(long_copied && SameContents(*long_original, *long_copied));
  const auto copied_deep = Join(long_target, deep_relative);
  const auto copied_file = Join(copied_deep, L"payload");
  assert(Read(copied_file, 64) && Read(copied_file + L":Zone.Identifier", 64));
  ReplaceBytes(copied_file, "Changed deep bytes");
  assert(!Retire(long_target, *long_copied));
  ReplaceBytes(copied_file, "Deep profile bytes");
  const auto unknown = Join(copied_deep, L"unknown");
  assert(WriteNew(unknown, "Unknown deep bytes"));
  assert(!Retire(long_target, *long_copied) && Read(unknown, 64));
  assert(DeleteFileW(IoPath(unknown).c_str()));
  const auto renamed = copied_file + L"-renamed";
  assert(MoveFileExW(IoPath(copied_file).c_str(), IoPath(renamed).c_str(),
                     MOVEFILE_WRITE_THROUGH));
  assert(!Retire(long_target, *long_copied));
  assert(MoveFileExW(IoPath(renamed).c_str(), IoPath(copied_file).c_str(),
                     MOVEFILE_WRITE_THROUGH));
  const auto redirect = Join(copied_deep, L"redirect");
  assert(Directory(redirect));
  Junction(redirect, long_source);
  {
    auto reparse = OpenNode(redirect, READ_CONTROL);
    assert(reparse && !Ordinary(reparse.get(), true) && !Empty(redirect));
  }
  assert(!Snapshot(long_target) && !Retire(long_target, *long_copied));
  const auto untouched_source = Snapshot(long_source);
  assert(untouched_source &&
         SameContents(*long_original, *untouched_source, true));
  {
    auto alias = OpenNode(redirect, GENERIC_WRITE);
    std::array<DWORD, 2> clear{IO_REPARSE_TAG_MOUNT_POINT, 0};
    DWORD count = 0;
    assert(alias && DeviceIoControl(alias.get(), FSCTL_DELETE_REPARSE_POINT,
                                    clear.data(), sizeof(clear), nullptr, 0,
                                    &count, nullptr));
  }
  assert(RemoveDirectoryW(IoPath(redirect).c_str()));
  assert(Retire(long_target, *long_copied));
  assert(Retire(long_source, *long_original));
  std::puts(
      "deep read/ADS/snapshot/copy/replace/rename/retire and refusal passed");
  const auto source = root + L"\\source", target = root + L"\\target";
  assert(Directory(source) && Directory(target));
  assert(Directory(source + L"\\folder"));
  assert(WriteNew(source + L"\\folder\\page", "Profile bytes"));
  assert(WriteNew(source + L"\\folder\\page:Zone.Identifier",
                  "[ZoneTransfer]\r\nZoneId=3\r\n"));
  const auto original = Snapshot(source);
  assert(original && original->at(L"folder\\page").streams.size() == 2);
  CopyObservation copy_observation;
  auto changed_expected = *original;
  changed_expected.at(L"folder\\page").streams.at(L"::$DATA").front() ^= 1;
  SetLastError(ERROR_NO_MORE_FILES);
  assert(!Copy(source, target, changed_expected, {}, &copy_observation));
  assert(copy_observation.stage == "before-contents" &&
         copy_observation.error == ERROR_SUCCESS && Empty(target));
  assert(copy_observation.detail.stage == "streams" &&
         copy_observation.detail.tag ==
             std::hash<std::wstring>{}(L"folder\\page") &&
         copy_observation.detail.relative_units == 11);
  TreeObservation comparison;
  auto missing_expected = *original;
  missing_expected.erase(L"folder\\page");
  assert(!SameContents(*original, missing_expected, true, &comparison));
  assert(comparison.stage == "missing" &&
         comparison.tag == std::hash<std::wstring>{}(L"folder\\page"));
  assert(!SameContents(missing_expected, *original, true, &comparison));
  assert(comparison.stage == "unexpected" &&
         comparison.tag == std::hash<std::wstring>{}(L"folder\\page"));
  assert(Copy(source, target, *original, {}, &copy_observation));
  assert(copy_observation.stage == "complete");
  assert(!Copy(source, target, *original, {}, &copy_observation));
  assert(copy_observation.stage == "destination-empty" &&
         copy_observation.error == ERROR_SUCCESS);
  const auto copied = Snapshot(target);
  assert(copied && SameContents(*original, *copied));
  assert(original->at(L"folder\\page").reference_identity !=
         copied->at(L"folder\\page").reference_identity);
  assert(WriteNew(target + L"\\unknown", "Unrelated extra item"));
  assert(!Retire(target, *copied));
  assert(Read(target + L"\\folder\\page", 128));
  assert(DeleteFileW((target + L"\\unknown").c_str()));
  assert(Retire(target, *copied));
  assert(!Snapshot(target));

  assert(CreateHardLinkW((source + L"\\linked").c_str(),
                         (source + L"\\folder\\page").c_str(), nullptr));
  assert(!Snapshot(source));
  assert(!Retire(source, *original));
  assert(DeleteFileW((source + L"\\linked").c_str()));
  const auto unchanged = Snapshot(source);
  assert(unchanged && SameContents(*original, *unchanged, true));
  assert(Retire(source, *unchanged));

  const auto copy_api = root + L"\\copy-api";
  const auto copy_source = copy_api + L"\\source";
  const auto copy_target = copy_api + L"\\target";
  assert(Directory(copy_api) && Directory(copy_source) &&
         Directory(copy_target));
  assert(WriteNew(copy_source + L"\\payload", "Source remains authoritative"));
  const auto copy_expected = Snapshot(copy_source);
  assert(copy_expected);
  {
    auto snapshot_writer =
        OpenNode(copy_source + L"\\payload", GENERIC_WRITE,
                 FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
    TreeObservation blocked;
    assert(snapshot_writer &&
           !Snapshot(copy_source, FILE_SHARE_READ, &blocked));
    assert(blocked.stage == "open-node" &&
           blocked.error == ERROR_SHARING_VIOLATION &&
           blocked.tag == std::hash<std::wstring>{}(L"payload") &&
           blocked.relative_units == 7);
  }
  {
    auto copy_directory = OpenNode(copy_target, READ_CONTROL | WRITE_DAC);
    PrivateSecurity copy_policy;
    assert(copy_directory && copy_policy.Apply(copy_directory.get(), true));
    assert(
        !Copy(copy_source, copy_target, *copy_expected, {}, &copy_observation));
    assert(copy_observation.stage == "copy-file" &&
           copy_observation.ordinal == 1 &&
           copy_observation.error == ERROR_ACCESS_DENIED && Empty(copy_target));
    assert(copy_policy.Apply(copy_directory.get()));
  }
  assert(Copy(copy_source, copy_target, *copy_expected, {}, &copy_observation));
  assert(copy_observation.stage == "complete");
  const auto copy_api_owned = Snapshot(copy_api);
  assert(copy_api_owned && Retire(copy_api, *copy_api_owned));

  const auto partial = root + L"\\partial-retirement";
  assert(Directory(partial));
  assert(WriteNew(partial + L"\\a-busy", "Retain until its reader closes"));
  assert(WriteNew(partial + L"\\z-first", "Known entry retires first"));
  const auto partial_receipt = Snapshot(partial);
  assert(partial_receipt);
  auto partial_reader = OpenNode(partial + L"\\a-busy", GENERIC_READ,
                                 FILE_SHARE_READ | FILE_SHARE_WRITE);
  assert(partial_reader && !Retire(partial, *partial_receipt));
  assert(GetFileAttributesW(IoPath(partial + L"\\z-first").c_str()) ==
             INVALID_FILE_ATTRIBUTES &&
         GetLastError() == ERROR_FILE_NOT_FOUND);
  partial_reader.reset();
  assert(WriteNew(partial + L"\\unknown", "Must survive refusal"));
  assert(!Retire(partial, *partial_receipt) &&
         Read(partial + L"\\unknown", 64));
  assert(DeleteFileW(IoPath(partial + L"\\unknown").c_str()));
  assert(Retire(partial, *partial_receipt));

  const auto races = root + L"\\retirement";
  const auto data = races + L"\\data";
  const auto ads = data + L":Zone.Identifier";
  assert(Directory(races));
  assert(WriteNew(data, "Stable bytes"));
  assert(WriteNew(ads, "Stable attachment marking"));
  const auto receipt = Snapshot(races);
  assert(receipt);
  const auto original_acl = Dacl(data);
  const auto original_control = Control(data);
  for (const auto& path : {data, ads}) {
    auto writer =
        OpenNode(path, GENERIC_WRITE,
                 FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
    assert(writer);
    assert(!Retire(races, *receipt));
    writer.reset();
    assert(Dacl(data) == original_acl);
    assert(Read(data, 128) && Read(ads, 128));
  }
  ReplaceBytes(data, "Changed bytes");
  assert(!Retire(races, *receipt));
  assert(Read(data, 128));
  ReplaceBytes(data, "Stable bytes");
  ReplaceBytes(ads, "Changed attachment marking");
  assert(!Retire(races, *receipt));
  ReplaceBytes(ads, "Stable attachment marking");
  assert(WriteNew(data + L":unexpected", "Unknown ADS"));
  assert(!Retire(races, *receipt));
  assert(DeleteFileW((data + L":unexpected").c_str()));
  {
    RetirementBarrier barrier;
    assert(barrier.Lock(data, receipt->at(L"data")));
    assert(!OpenNode(data, GENERIC_WRITE,
                     FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE));
    assert(!OpenNode(ads, GENERIC_WRITE,
                     FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE));
    assert(!WriteNew(data + L":new-after-lock", "must be refused"));
    assert(!MoveFileExW(data.c_str(), (data + L"-renamed").c_str(), 0));
    const auto streams = StreamNames(barrier.get());
    assert(streams && streams->size() == 2);
    assert(HashHandle(barrier.get()) ==
           receipt->at(L"data").streams.at(L"::$DATA"));
    assert(barrier.Restore());
  }
  assert(Dacl(data) == original_acl && Control(data) == original_control);
  ReplaceBytes(data, "Stable bytes");
  ReplaceBytes(ads, "Stable attachment marking");
  assert(WriteNew(data + L":after-restore", "restored ADS write"));
  assert(DeleteFileW((data + L":after-restore").c_str()));
  RetirementObservation retirement;
  assert(Retire(races, *receipt, &retirement));
  assert(retirement.restore_error == 0);

  const auto inherited = root + L"\\restore-inherited";
  assert(Directory(inherited));
  const auto inherited_file = inherited + L"\\file";
  {
    space_vault::Handle file(
        CreateFileW(inherited_file.c_str(), GENERIC_READ | GENERIC_WRITE,
                    FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                    nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
    assert(file);
  }
  const auto inherited_receipt = Snapshot(inherited);
  assert(inherited_receipt);
  const auto inherited_acl = Dacl(inherited_file);
  const auto inherited_control = Control(inherited_file);
  assert(inherited_acl.find(L"D:P") != 0);
  {
    RetirementBarrier barrier;
    assert(barrier.Lock(inherited_file, inherited_receipt->at(L"file")));
    assert(!WriteNew(inherited_file + L":new", "must be refused"));
    assert(barrier.Restore());
  }
  assert(Dacl(inherited_file) == inherited_acl &&
         Control(inherited_file) == inherited_control);
  assert(WriteNew(inherited_file + L":after-restore",
                  "restored inherited ADS write"));
  assert(DeleteFileW((inherited_file + L":after-restore").c_str()));
  assert(Retire(inherited, *inherited_receipt));

  const auto nonempty = root + L"\\restore-readonly";
  assert(Directory(nonempty));
  assert(WriteNew(nonempty + L"\\child", "preserve child"));
  assert(SetFileAttributesW(
      nonempty.c_str(), FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_READONLY));
  const auto nonempty_receipt = Snapshot(nonempty);
  assert(nonempty_receipt);
  const auto folder_acl = Dacl(nonempty);
  const auto folder_control = Control(nonempty);
  {
    RetirementBarrier barrier;
    assert(barrier.Lock(nonempty, nonempty_receipt->at(L"")));
    assert(!WriteNew(nonempty + L"\\new-child", "must be refused"));
    assert(!barrier.Dispose());
    assert(barrier.Restore());
  }
  assert(GetFileAttributesW(nonempty.c_str()) & FILE_ATTRIBUTE_READONLY);
  assert(Dacl(nonempty) == folder_acl && Control(nonempty) == folder_control);
  assert(Read(nonempty + L"\\child", 128));
  assert(Retire(nonempty, *nonempty_receipt));
  std::puts(
      "held writers, changed/default/ADS, new ADS, rename and ACL/readonly "
      "restoration passed");

  const auto sealed = root + L"\\sealed";
  assert(Directory(sealed));
  auto alias = OpenNode(sealed, READ_CONTROL | WRITE_DAC);
  PrivateSecurity security;
  assert(alias && security.Apply(alias.get(), true));
  const auto sealed_id = FileIdentity(alias.get());
  assert(sealed_id && sealed_id->volume && Ordinary(alias.get(), true) &&
         PrivateACL(alias.get()) && Empty(sealed));
  assert(RecordedOwnerStopped(child_pid, child_birth) &&
         !RecordedOwnerStopped(self_pid, self_birth));
  PSECURITY_DESCRIPTOR unsafe_acl = nullptr;
  assert(ConvertStringSecurityDescriptorToSecurityDescriptorW(
      L"D:P(A;;GA;;;OW)(A;;GR;;;WD)", SDDL_REVISION_1, &unsafe_acl, nullptr));
  assert(SetKernelObjectSecurity(
      alias.get(),
      DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
      unsafe_acl));
  LocalFree(unsafe_acl);
  assert(!PrivateACL(alias.get()));
  assert(security.Apply(alias.get(), true) && PrivateACL(alias.get()));
  assert(!WriteNew(sealed + L"\\must-not-exist", "plaintext refused"));
  assert(security.Apply(alias.get()));
  const auto blocker = sealed + L"\\unexpected";
  assert(WriteNew(blocker, "Unknown ordinary stub data") && !Empty(sealed));
  assert(DeleteFileW(blocker.c_str()) && Empty(sealed));
  alias.reset();
  assert(RemoveDirectoryW(sealed.c_str()));
  const auto interrupted = root + L"\\interrupted-preparation";
  const auto legacy = interrupted + L"\\original-profile";
  const auto container = interrupted + L"\\credential-container";
  const auto temporary_stub = container + L"\\mount";
  const auto moved_source = interrupted + L"\\reserved-original";
  assert(Directory(interrupted) && Directory(legacy) && Directory(container) &&
         Directory(temporary_stub));
  assert(WriteNew(legacy + L"\\Cookies", "Original legacy session bytes"));
  assert(
      WriteNew(legacy + L"\\organization", "pins,folders,essentials,in-order"));
  assert(WriteNew(container + L"\\state",
                  "schema3 upgrade-no-command before-key fixture"));
  assert(WriteNew(container + L"\\unknown", "Preserve unknown partial state"));
  auto source_handle = OpenNode(legacy, FILE_READ_ATTRIBUTES);
  auto container_handle = OpenNode(container, FILE_READ_ATTRIBUTES);
  auto stub_handle = OpenNode(temporary_stub, FILE_READ_ATTRIBUTES);
  const auto legacy_id =
      source_handle ? FileIdentity(source_handle.get()) : std::nullopt;
  const auto container_id =
      container_handle ? FileIdentity(container_handle.get()) : std::nullopt;
  const auto stub_id =
      stub_handle ? FileIdentity(stub_handle.get()) : std::nullopt;
  assert(legacy_id && container_id && stub_id);
  source_handle.reset();
  container_handle.reset();
  stub_handle.reset();
  const auto before_key = Snapshot(interrupted);
  assert(before_key &&
         UnpublishedPreparationIsInert(legacy, *legacy_id, container,
                                       *container_id, temporary_stub, *stub_id,
                                       moved_source, L"", L"", no_command));
  assert(!UnpublishedPreparationIsInert(legacy, *legacy_id, container,
                                        *container_id, temporary_stub, *stub_id,
                                        moved_source, L"", L"", {}));
  assert(!UnpublishedPreparationIsInert(
      legacy, *legacy_id, container, *container_id, temporary_stub, *stub_id,
      moved_source, L"", L"",
      {CommandPhase::kOwnerIntent, self_pid, self_birth}));
  const auto still_before_key = Snapshot(interrupted);
  assert(still_before_key &&
         SameContents(*before_key, *still_before_key, true));
  assert(!Read(container + L"\\key", 4096));
  assert(WriteNew(container + L"\\key", "Dummy interrupted wrapped key bytes"));
  assert(Replace(container + L"\\state",
                 "schema3 upgrade-preparing owner intent fixture"));
  assert(Directory(container + L"\\cipher"));
  assert(WriteNew(container + L"\\cipher\\opaque-partial-file",
                  "Partial cipher fixture"));
  const auto before_receipt = Snapshot(interrupted);
  assert(before_receipt &&
         UnpublishedPreparationIsInert(legacy, *legacy_id, container,
                                       *container_id, temporary_stub, *stub_id,
                                       moved_source, L"", L"", stopped_owner));
  assert(!Read(container + L"\\retirement", 4096));
  const auto still_before_receipt = Snapshot(interrupted);
  assert(still_before_receipt &&
         SameContents(*before_receipt, *still_before_receipt, true));
  auto wrong = *legacy_id;
  wrong.low ^= 1;
  assert(!UnpublishedPreparationIsInert(legacy, wrong, container, *container_id,
                                        temporary_stub, *stub_id, moved_source,
                                        L"", L"", no_command));
  wrong = *container_id;
  wrong.low ^= 1;
  assert(!UnpublishedPreparationIsInert(legacy, *legacy_id, container, wrong,
                                        temporary_stub, *stub_id, moved_source,
                                        L"", L"", no_command));
  wrong = *stub_id;
  wrong.low ^= 1;
  assert(!UnpublishedPreparationIsInert(legacy, *legacy_id, container,
                                        *container_id, temporary_stub, wrong,
                                        moved_source, L"", L"", no_command));
  assert(!UnpublishedPreparationIsInert(
      legacy, *legacy_id, container, *container_id, temporary_stub, *stub_id,
      moved_source, L"\\Device\\HarddiskVolume4\\", L"", stopped_owner));
  assert(Directory(moved_source));
  assert(!UnpublishedPreparationIsInert(legacy, *legacy_id, container,
                                        *container_id, temporary_stub, *stub_id,
                                        moved_source, L"", L"", no_command));
  assert(RemoveDirectoryW(moved_source.c_str()));
  const auto preserved = Snapshot(interrupted);
  assert(preserved && SameContents(*before_receipt, *preserved, true));
  assert(Retire(interrupted, *preserved));
  std::puts(
      "before-key and before-private-receipt inert classification preserved "
      "original and unknown state; changed IDs/moved source refused");
  const auto final = Snapshot(root);
  assert(final && final->size() == 1 && Retire(root, *final));
  assert(!space_vault::VirtualRoot(L"\\Device\\HarddiskVolume4\\"));
  assert(!space_vault::VirtualRoot(
      L"\\Device\\Volume{01234567-89ab-cdef-0123-456789abcdef}\\child"));
  assert(space_vault::VirtualRoot(
      L"\\Device\\Volume{01234567-89ab-cdef-0123-456789abcdef}\\"));
  std::puts("vault file/ADS/copy/retirement/sealed-write checks passed");
}
