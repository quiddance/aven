#include "../chromium/vault_files.h"

#include <cassert>
#include <cstdio>

using namespace aven::windows;

namespace {
struct Security {
  ~Security() { LocalFree(descriptor); }
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  SECURITY_DESCRIPTOR_CONTROL control = 0;
  std::wstring sddl;
};
void ReadSecurity(const std::wstring& path, Security& result) {
  auto file = vault_files::OpenNode(
      path, READ_CONTROL,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  assert(file);
  assert(GetSecurityInfo(file.get(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                         nullptr, nullptr, nullptr, nullptr,
                         &result.descriptor) == ERROR_SUCCESS);
  DWORD revision = 0;
  assert(GetSecurityDescriptorControl(result.descriptor, &result.control,
                                      &revision));
  LPWSTR text = nullptr;
  assert(ConvertSecurityDescriptorToStringSecurityDescriptorW(
      result.descriptor, SDDL_REVISION_1, DACL_SECURITY_INFORMATION, &text,
      nullptr));
  result.sddl = text;
  LocalFree(text);
}
void Dump(const char* stage, const Security& state) {
  std::printf("%s control=%04X P=%d AI=%d AR=%d\n", stage, state.control,
              !!(state.control & SE_DACL_PROTECTED),
              !!(state.control & SE_DACL_AUTO_INHERITED),
              !!(state.control & SE_DACL_AUTO_INHERIT_REQ));
  std::printf("SDDL %ls\n", state.sddl.c_str());
  PACL acl = nullptr;
  BOOL present = FALSE, defaulted = FALSE;
  assert(
      GetSecurityDescriptorDacl(state.descriptor, &present, &acl, &defaulted));
  assert(present && acl);
  for (DWORD index = 0; index < acl->AceCount; ++index) {
    void* raw = nullptr;
    assert(GetAce(acl, index, &raw));
    const auto header = static_cast<ACE_HEADER*>(raw);
    DWORD mask = 0;
    if (header->AceSize >= sizeof(ACE_HEADER) + sizeof(DWORD))
      std::memcpy(&mask, static_cast<uint8_t*>(raw) + sizeof(ACE_HEADER),
                  sizeof(mask));
    std::printf("ACE %lu type=%u flags=%02X bytes=%u mask=%08lX\n", index,
                header->AceType, header->AceFlags, header->AceSize, mask);
  }
  std::fflush(stdout);
}
bool Diagnose(const char* label,
              const std::wstring& path,
              const vault_files::Entry& entry) {
  Security before, after;
  ReadSecurity(path, before);
  std::printf("CASE %s\n", label);
  Dump("before", before);
  {
    vault_files::RetirementBarrier barrier;
    assert(barrier.Lock(path, entry));
    Security locked;
    ReadSecurity(path, locked);
    Dump("locked", locked);
    assert(barrier.Restore());
  }
  ReadSecurity(path, after);
  Dump("after-current-restore", after);
  const bool equal =
      before.sddl == after.sddl && before.control == after.control;
  std::printf("original_restore_equal=%d\n", equal);
  auto file = vault_files::OpenNode(
      path, READ_CONTROL | WRITE_DAC,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
  assert(file);
  SetLastError(ERROR_SUCCESS);
  const BOOL set = SetKernelObjectSecurity(
      file.get(),
      DACL_SECURITY_INFORMATION | (before.control & SE_DACL_PROTECTED
                                       ? PROTECTED_DACL_SECURITY_INFORMATION
                                       : UNPROTECTED_DACL_SECURITY_INFORMATION),
      before.descriptor);
  const DWORD error = set ? ERROR_SUCCESS : GetLastError();
  file.reset();
  Security kernel;
  ReadSecurity(path, kernel);
  Dump("after-kernel-restore-probe", kernel);
  const bool kernel_equal =
      before.sddl == kernel.sddl && before.control == kernel.control;
  std::printf("kernel_set=%d error=%lu kernel_restore_equal=%d\n", set, error,
              kernel_equal);
  std::fflush(stdout);
  return set && kernel_equal;
}
}  // namespace

int wmain() {
  using namespace vault_files;
  std::array<wchar_t, 1024> temporary{};
  GUID id{};
  std::array<wchar_t, 39> uuid{};
  assert(GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data()));
  assert(SUCCEEDED(CoCreateGuid(&id)));
  assert(StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())));
  const std::wstring root =
      std::wstring(temporary.data()) + L"aven-acl-diagnostic-" + uuid.data();
  assert(Directory(root));
  std::printf("OWNED FIXTURE %ls\n", root.c_str());
  const auto protected_file = root + L"\\protected";
  const auto inherited_file = root + L"\\inherited";
  const auto folder = root + L"\\folder";
  assert(WriteNew(protected_file, "Disposable ACL fixture"));
  assert(Directory(folder));
  {
    space_vault::Handle file(
        CreateFileW(inherited_file.c_str(), GENERIC_READ | GENERIC_WRITE,
                    FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                    nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
    assert(file);
  }
  const auto tree = Snapshot(root);
  assert(tree);
  const bool p = Diagnose("protected", protected_file, tree->at(L"protected"));
  const bool i = Diagnose("inherited", inherited_file, tree->at(L"inherited"));
  const bool d = Diagnose("directory", folder, tree->at(L"folder"));
  std::printf(
      "DIAGNOSTIC ONLY kernel_probe_exact=%d; foundation-not-qualified\n",
      p && i && d);
  // Keep this bounded dummy fixture and its descriptors for the operator's
  // evidence capture. It contains no Aven profile or real credentials.
  return 0;
}
