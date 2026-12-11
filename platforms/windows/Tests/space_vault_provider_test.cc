#include "../chromium/space_vault_provider.h"
#include "../vault/AvenProviderIdentity.h"

#include <shellapi.h>

#include <cassert>
#include <cstdio>

using namespace aven::windows;

int wmain() {
  for (const std::wstring value :
       {L"", L"plain", L"a b", L"ends\\", L"a\\\"b", L"C:\\Aven Vault\\"}) {
    const auto command = L"fixture " + space_vault::Quote(value);
    int count = 0;
    auto parsed = CommandLineToArgvW(command.c_str(), &count);
    assert(parsed && count == 2 && parsed[1] == value);
    LocalFree(parsed);
  }
  assert(!space_vault::AbsolutePath(L"relative\\profile"));
  assert(!space_vault::AbsolutePath(L"\\\\host\\profile"));
  assert(!space_vault::AbsolutePath(L"C:\\one\\..\\two"));
  assert(!space_vault::AbsolutePath(L"C:\\bad\"name"));
  assert(space_vault::AbsolutePath(L"C:\\Aven Profile"));

  SetEnvironmentVariableW(L"AVEN_FIXTURE_SECRET", L"must-not-propagate");
  const auto environment =
      space_vault::Environment(L"0123456789ABCDEF0123456789ABCDEF", 123, 456);
  std::wstring flattened(environment.begin(), environment.end());
  assert(flattened.find(L"AVEN_FIXTURE_SECRET") == flattened.npos);
  assert(flattened.find(L"must-not-propagate") == flattened.npos);
  assert(flattened.find(L"AVEN_VAULT_PROVIDER_PID=123") != flattened.npos);
  assert(flattened.find(L"AVEN_VAULT_PROVIDER_BIRTH=456") != flattened.npos);
  assert(environment.size() > 2 && environment.back() == 0 &&
         environment[environment.size() - 2] == 0);
  SetEnvironmentVariableW(L"AVEN_FIXTURE_SECRET", nullptr);

  const auto pid = GetCurrentProcessId();
  const auto birth = space_vault::Birth(GetCurrentProcess());
  SetEnvironmentVariableW(L"AVEN_VAULT_PROVIDER_PID",
                          std::to_wstring(pid).c_str());
  SetEnvironmentVariableW(L"AVEN_VAULT_PROVIDER_BIRTH",
                          std::to_wstring(birth).c_str());
  assert(AvenProviderPeer(pid));
  assert(!AvenProviderPeer(pid + 1));
  SetEnvironmentVariableW(L"AVEN_VAULT_PROVIDER_BIRTH",
                          std::to_wstring(birth + 1).c_str());
  assert(!AvenProviderPeer(pid));
  SetEnvironmentVariableW(L"AVEN_VAULT_PROVIDER_PID", nullptr);
  SetEnvironmentVariableW(L"AVEN_VAULT_PROVIDER_BIRTH", nullptr);

  space_vault::Provider unavailable({}, {});
  assert(!unavailable.Ready());
  assert(!unavailable.Inspect(L"C:\\Windows"));
  assert(!unavailable.Unmount(L"C:\\Windows"));
  assert(!unavailable.OwnsMount(L"C:\\Windows"));
  std::puts("space vault provider value/identity checks passed");
}
