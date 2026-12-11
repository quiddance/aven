#include <windows.h>

#include "../../desktop/prototype/aven_core_bridge.h"

#include <cassert>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace {
constexpr char kRegular[] = "11111111-1111-4111-8111-111111111111";
constexpr char kPrivate[] = "22222222-2222-4222-8222-222222222222";
constexpr char kSpace[] = "33333333-3333-4333-8333-333333333333";
constexpr char kLocked[] = "44444444-4444-4444-8444-444444444444";
constexpr char kTab[] = "55555555-5555-4555-8555-555555555555";
constexpr char kCredential[] = "66666666-6666-4666-8666-666666666666";
constexpr char kFixture[] =
    R"({"version":2,"profiles":[{"id":"11111111-1111-4111-8111-111111111111","name":"Owned ordinary"},{"id":"22222222-2222-4222-8222-222222222222","name":"Owned reserved"}],"spaces":[{"id":"33333333-3333-4333-8333-333333333333","name":"Owned ordinary Space","symbol":"circle","profileID":"11111111-1111-4111-8111-111111111111","tabs":[{"id":"55555555-5555-4555-8555-555555555555","url":"https://ordinary.example.test/owned","title":"Owned ordinary tab","pinned":false}]},{"id":"44444444-4444-4444-8444-444444444444","name":"Owned private Space","symbol":"lock","profileID":"22222222-2222-4222-8222-222222222222","protection":{"method":"password","credentialID":"66666666-6666-4666-8666-666666666666"},"tabs":[{"id":"77777777-7777-4777-8777-777777777777","url":"https://private.example.test/owned","title":"Owned hidden tab","pinned":false}]}],"selectedSpaceID":"44444444-4444-4444-8444-444444444444"})";

std::string UTF8(const std::wstring& text) {
  const int count = WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, text.c_str(),
      static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  assert(count > 0);
  std::string result(static_cast<size_t>(count), '\0');
  assert(WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.c_str(),
                             static_cast<int>(text.size()), result.data(),
                             count, nullptr, nullptr) == count);
  return result;
}
std::string Read(const std::filesystem::path& path) {
  std::ifstream stream(path, std::ios::binary);
  return {std::istreambuf_iterator<char>(stream),
          std::istreambuf_iterator<char>()};
}
struct Projection {
  uint64_t revision = 0, rows = 0;
  size_t columns = 0, ordinary_rows = 0, locked_rows = 0;
};
void Column(void* context,
            const char*,
            const char*,
            const char*,
            const char*,
            const char*,
            const char*,
            uint32_t,
            int32_t) {
  ++static_cast<Projection*>(context)->columns;
}
void Row(void* context,
         int32_t,
         const char* space,
         const char*,
         const char*,
         const char*,
         const char*,
         const char*,
         const char*,
         const char*,
         const char*,
         uint32_t,
         int32_t,
         int32_t) {
  auto& state = *static_cast<Projection*>(context);
  if (std::string(space) == kLocked)
    ++state.locked_rows;
  else
    ++state.ordinary_rows;
}
void Profile(void*, const char*, const char*, const char*, const char*) {}
void Split(void*,
           const char*,
           const char*,
           int32_t,
           const char*,
           const char*,
           int32_t) {}
struct Authentication {
  uint64_t token = 0;
  std::string space, profile, credential;
  int32_t method = 0;
};
void Auth(void* context,
          uint64_t token,
          const char* space,
          const char* profile,
          const char* credential,
          int32_t method) {
  *static_cast<Authentication*>(context) = {token, space, profile, credential,
                                            method};
}
void Change(void* context,
            uint64_t token,
            const char* space,
            const char* profile,
            const char* credential,
            int32_t method,
            const char*,
            const char*,
            const char*,
            const char*) {
  Auth(context, token, space, profile, credential, method);
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  assert(argc == 4);
  const std::filesystem::path dll(argv[1]), providers(argv[2]), root(argv[3]);
  assert(dll.is_absolute() && providers.is_absolute() && root.is_absolute());
  assert(std::filesystem::create_directory(root));
  const auto cookie = AddDllDirectory(providers.c_str());
  assert(cookie);
  const auto core = LoadLibraryExW(
      dll.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  assert(core);
#define CORE(name)                                                 \
  const auto name = reinterpret_cast<decltype(&aven_core_##name)>( \
      GetProcAddress(core, "aven_core_" #name));                   \
  assert(name)
  CORE(workspace_open);
  CORE(workspace_open_with_protection);
  CORE(workspace_close);
  CORE(dispose_string);
  CORE(workspace_protection_ready);
  CORE(workspace_profile_accessible);
  CORE(workspace_visit_spaces_manager);
  CORE(workspace_apply_spaces_manager);
  CORE(workspace_begin_space_authentication);
  CORE(workspace_finish_space_authentication);
  CORE(workspace_lock_spaces);
  CORE(workspace_change_space);
  CORE(workspace_can_clear_manager_tab);
#undef CORE
  const auto path = root / L"Workspace.json";
  {
    std::ofstream stream(path, std::ios::binary);
    stream << kFixture;
  }
  const auto bytes = Read(path);
  const auto file = UTF8(path.native());
  int32_t status = -1;
  char* error = nullptr;
  assert(!workspace_open(file.c_str(), &status, &error));
  assert(status == AVEN_WORKSPACE_UNSUPPORTED);
  dispose_string(error);
  error = nullptr;
  assert(Read(path) == bytes);
  auto* workspace =
      workspace_open_with_protection(file.c_str(), &status, &error);
  assert(workspace && status == AVEN_WORKSPACE_OK && !error);
  assert(workspace_profile_accessible(workspace, kRegular) == 1);
  assert(workspace_profile_accessible(workspace, kPrivate) == 0);
  assert(workspace_profile_accessible(workspace, kCredential) == 0);
  Projection projection;
  assert(workspace_visit_spaces_manager(
             workspace, nullptr, &projection, Column, Row, Profile, Split,
             &projection.revision, &projection.rows) == AVEN_WORKSPACE_OK);
  assert(projection.columns == 2 && projection.ordinary_rows > 0 &&
         projection.locked_rows == 0);
  Authentication auth;
  assert(workspace_begin_space_authentication(
             workspace, nullptr, kLocked, 0, &auth, Auth) != AVEN_WORKSPACE_OK);
  assert(Read(path) == bytes);
  assert(workspace_protection_ready(workspace) == AVEN_WORKSPACE_OK);
  int32_t eligible = -1;
  assert(workspace_can_clear_manager_tab(workspace, nullptr, kSpace, kTab,
                                         kRegular, 0, &eligible,
                                         &error) == AVEN_WORKSPACE_OK &&
         eligible == 1 && !error);
  for (uint32_t media : {1u, 2u, 4u}) {
    assert(workspace_can_clear_manager_tab(workspace, nullptr, kSpace, kTab,
                                           kRegular, media, &eligible,
                                           &error) == AVEN_WORKSPACE_OK &&
           eligible == 0 && !error);
  }
  assert(workspace_begin_space_authentication(
             workspace, nullptr, kLocked, 0, &auth, Auth) == AVEN_WORKSPACE_OK);
  assert(auth.token && auth.space == kLocked && auth.profile == kPrivate &&
         auth.credential == kCredential && auth.method == 2);
  assert(workspace_finish_space_authentication(
             workspace, nullptr, auth.token + 1, 1) != AVEN_WORKSPACE_OK);
  assert(workspace_lock_spaces(workspace, "", auth.token) == AVEN_WORKSPACE_OK);
  assert(workspace_finish_space_authentication(workspace, nullptr, auth.token,
                                               1) == AVEN_WORKSPACE_OK);
  assert(workspace_profile_accessible(workspace, kPrivate) == 1);
  assert(workspace_lock_spaces(workspace, kLocked, 0) == AVEN_WORKSPACE_OK);
  assert(workspace_profile_accessible(workspace, kPrivate) == 0);
  assert(Read(path) == bytes);  // Access grants never rewrite the Workspace.
  projection = {};
  assert(workspace_visit_spaces_manager(
             workspace, nullptr, &projection, Column, Row, Profile, Split,
             &projection.revision, &projection.rows) == AVEN_WORKSPACE_OK);
  const std::string folder = "Owned inactive folder";
  auto* id = workspace_apply_spaces_manager(
      workspace, nullptr, projection.revision, projection.rows,
      AVEN_SPACES_CREATE_FOLDER, kSpace, "", "", folder.data(), folder.size(),
      &status, &error);
  assert(id && status == AVEN_WORKSPACE_OK && !error);
  dispose_string(id);
  const auto saved = Read(path);
  assert(saved.find("Owned hidden tab") != std::string::npos &&
         saved.find(folder) != std::string::npos);
  Authentication draft;
  uint64_t ticket = 0;
  const std::string name = "Owned cancelled private draft";
  assert(workspace_change_space(
             workspace, nullptr, 0, AVEN_SPACE_CHANGE_CREATE_PRIVATE, "",
             name.data(), name.size(), 2, "", "", "", "", 0, &ticket, 0, &draft,
             Change, &error) == AVEN_WORKSPACE_OK &&
         ticket && !error);
  assert(workspace_profile_accessible(workspace, draft.profile.c_str()) == 0);
  assert(Read(path) == saved);
  assert(workspace_change_space(
             workspace, nullptr, 2, AVEN_SPACE_CHANGE_CREATE_PRIVATE,
             draft.space.c_str(), "", 0, 2, "", "", "", "", 0, &ticket, 0,
             nullptr, nullptr, &error) == AVEN_WORKSPACE_OK &&
         !ticket && !error);
  assert(Read(path) == saved);
  workspace_close(workspace);
  RemoveDllDirectory(cookie);
  // Swift metadata stays loaded through normal process exit; no FreeLibrary.
  std::filesystem::remove_all(root);
  std::cout << "Protected Workspace ABI and inactive manager checks passed\n";
  return 0;
}
