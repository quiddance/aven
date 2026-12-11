#ifndef AVEN_WINDOWS_VAULT_PROVIDER_IDENTITY_H_
#define AVEN_WINDOWS_VAULT_PROVIDER_IDENTITY_H_

#include <windows.h>

#include <array>
#include <cstdlib>
#include <string>

inline const std::wstring& AvenProviderOwner() {
  static const auto owner = [] {
    std::array<wchar_t, 33> buffer{};
    if (GetEnvironmentVariableW(L"AVEN_VAULT_OWNER", buffer.data(),
                                static_cast<DWORD>(buffer.size())) != 32)
      std::abort();
    std::wstring result(buffer.data(), 32);
    for (const auto character : result) {
      if (!((character >= L'0' && character <= L'9') ||
            (character >= L'A' && character <= L'F')))
        std::abort();
    }
    return result;
  }();
  return owner;
}

inline const std::wstring& AvenProviderWindowName() {
  static const auto name = L"Aven Private Storage " + AvenProviderOwner();
  return name;
}

inline const std::wstring& AvenProviderMutexName() {
  static const auto name = L"AvenPrivateStorage_" + AvenProviderOwner();
  return name;
}

inline const std::wstring& AvenProviderPipeName() {
  static const auto name =
      L"\\\\.\\pipe\\aven_private_storage_" + AvenProviderOwner();
  return name;
}

inline bool AvenProviderPeer(DWORD actual_pid) {
  const auto number = [](const wchar_t* name) -> unsigned long long {
    std::array<wchar_t, 24> buffer{};
    const auto size = GetEnvironmentVariableW(
        name, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (!size || size > 20)
      return 0;
    for (DWORD index = 0; index < size; ++index) {
      if (buffer[index] < L'0' || buffer[index] > L'9')
        return 0;
    }
    wchar_t* end = nullptr;
    const auto value = _wcstoui64(buffer.data(), &end, 10);
    return end == buffer.data() + size ? value : 0;
  };
  const auto expected_pid = number(L"AVEN_VAULT_PROVIDER_PID");
  const auto expected_birth = number(L"AVEN_VAULT_PROVIDER_BIRTH");
  if (!expected_pid || expected_pid != actual_pid || !expected_birth)
    return false;
  const auto process = OpenProcess(
      PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, actual_pid);
  if (!process)
    return false;
  FILETIME created{}, exited{}, kernel{}, user{};
  const bool accepted =
      WaitForSingleObject(process, 0) == WAIT_TIMEOUT &&
      GetProcessTimes(process, &created, &exited, &kernel, &user) &&
      ((static_cast<unsigned long long>(created.dwHighDateTime) << 32) |
       created.dwLowDateTime) == expected_birth;
  CloseHandle(process);
  return accepted;
}

#endif  // AVEN_WINDOWS_VAULT_PROVIDER_IDENTITY_H_
