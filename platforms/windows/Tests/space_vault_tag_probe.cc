#include "../chromium/vault_files.h"

#include <cstdio>

using namespace aven::windows;

static_assert(sizeof(wchar_t) == 2 && sizeof(size_t) == 8);
static_assert(_LIBCPP_ABI_VERSION == 2);
#define AVEN_TAG_STRING_INNER(value) #value
#define AVEN_TAG_STRING(value) AVEN_TAG_STRING_INNER(value)
static_assert(std::string_view(AVEN_TAG_STRING(_LIBCPP_ABI_NAMESPACE)) ==
              "__Cr");
static_assert(std::string_view(AVEN_TAG_STRING(CR_LIBCXX_REVISION)) ==
              "9ba7713d3a0f1e179904c984bb626748b15e57d6");

namespace {
constexpr size_t kTarget = 17623171089794386962ull;
constexpr std::wstring_view kFixture =
    L"C:\\Users\\nick\\AppData\\Local\\Temp\\"
    L"aven-drawer-a63072f5d9ad498aa498c80390f6ee98";
constexpr std::wstring_view kStage =
    L"C:\\Users\\nick\\aven-build\\aven-user-sidebar135-ui79-independent-v1";

std::string Numbers(const wchar_t* argument) {
  std::string result;
  for (const wchar_t value : std::wstring(argument)) {
    if ((value < L'0' || value > L'9') && value != L':')
      return {};
    result.push_back(static_cast<char>(value));
  }
  return result;
}
bool Actor(DWORD pid, uint64_t birth, const std::wstring& expected) {
  space_vault::Handle process(
      OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid));
  std::array<wchar_t, 32768> image{};
  DWORD length = static_cast<DWORD>(image.size());
  return process && GetProcessId(process.get()) == pid && birth &&
         space_vault::Birth(process.get()) == birth &&
         WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT &&
         QueryFullProcessImageNameW(process.get(), 0, image.data(), &length) &&
         CompareStringOrdinal(
             image.data(), static_cast<int>(length), expected.data(),
             static_cast<int>(expected.size()), TRUE) == CSTR_EQUAL;
}
struct Mapper {
  std::wstring root, matched;
  DWORD volume = 0;
  size_t nodes = 0, matches = 0;
  ULONGLONG deadline = GetTickCount64() + 20000;
  BY_HANDLE_FILE_INFORMATION match{};

  bool Fail(const char* stage, DWORD error = ERROR_SUCCESS) {
    std::printf("PROBE stage=%s error=%lu nodes=%zu matches=%zu\n", stage,
                error, nodes, matches);
    return false;
  }
  bool Walk(const std::wstring& relative, unsigned depth) {
    using namespace vault_files;
    if (depth > 128 || nodes >= 4096 || GetTickCount64() >= deadline)
      return Fail("bound");
    const auto path = relative.empty() ? root : Join(root, relative);
    auto node =
        OpenNode(path, FILE_READ_ATTRIBUTES,
                 FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE);
    BY_HANDLE_FILE_INFORMATION info{};
    if (!node)
      return Fail("open-metadata", GetLastError());
    if (!GetFileInformationByHandle(node.get(), &info))
      return Fail("metadata", GetLastError());
    const bool directory = info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY;
    if (info.dwVolumeSerialNumber != volume ||
        (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (!directory && info.nNumberOfLinks != 1))
      return Fail("unsafe-node");
    ++nodes;
    if (relative.size() == 32 &&
        std::hash<std::wstring>{}(relative) == kTarget) {
      ++matches;
      matched = relative;
      match = info;
    }
    if (!directory)
      return true;
    auto anchor =
        OpenNode(path, FILE_LIST_DIRECTORY, FILE_SHARE_READ | FILE_SHARE_WRITE);
    BY_HANDLE_FILE_INFORMATION anchored{};
    if (!anchor)
      return Fail("anchor-directory", GetLastError());
    if (!GetFileInformationByHandle(anchor.get(), &anchored))
      return Fail("anchor-information", GetLastError());
    if (!space_vault::SameFile(info, anchored) || !Ordinary(anchor.get(), true))
      return Fail("changed-directory");
    WIN32_FIND_DATAW child{};
    const HANDLE search = FindFirstFileW(Join(path, L"*").c_str(), &child);
    if (search == INVALID_HANDLE_VALUE) {
      const DWORD error = GetLastError();
      return error == ERROR_FILE_NOT_FOUND || Fail("first-child", error);
    }
    bool valid = true;
    do {
      const std::wstring name(child.cFileName);
      if (name == L"." || name == L"..")
        continue;
      if (!Leaf(name) ||
          !Walk(relative.empty() ? name : relative + L"\\" + name, depth + 1)) {
        valid = false;
        break;
      }
    } while (FindNextFileW(search, &child));
    const DWORD error = GetLastError();
    FindClose(search);
    return valid && (error == ERROR_NO_MORE_FILES || Fail("next-child", error));
  }
};
}  // namespace

int wmain(int count, wchar_t** arguments) {
  using namespace vault_files;
  if (count == 1) {
    for (const std::wstring relative : {L"Network\\Network Persistent State",
                                        L"Segmentation Platform\\ukm_db\\LOG"})
      std::printf("SMOKE units=%zu tag=%zu\n", relative.size(),
                  std::hash<std::wstring>{}(relative));
    return 0;
  }
  if (count != 8)
    return 2;
  const auto global = space_vault::VirtualRoot(arguments[1]);
  const auto expected = DecodeIdentity(Numbers(arguments[2]));
  const auto marker_id = DecodeIdentity(Numbers(arguments[3]));
  const auto browser_pid = UnsignedDecimal(Numbers(arguments[4]));
  const auto browser_birth = UnsignedDecimal(Numbers(arguments[5]));
  const auto provider_pid = UnsignedDecimal(Numbers(arguments[6]));
  const auto provider_birth = UnsignedDecimal(Numbers(arguments[7]));
  if (!global || !expected || !marker_id || !browser_pid || !browser_birth ||
      !provider_pid || !provider_birth || !*browser_pid || !*provider_pid ||
      *browser_pid > MAXDWORD || *provider_pid > MAXDWORD)
    return 2;
  const std::wstring fixture(kFixture), stage(kStage);
  const auto actors = [&] {
    return Actor(static_cast<DWORD>(*browser_pid), *browser_birth,
                 stage + L"\\chrome.exe") &&
           Actor(static_cast<DWORD>(*provider_pid), *provider_birth,
                 stage + L"\\PrivateStorage\\AvenVaultProvider.exe");
  };
  if (!actors() || !space_vault::PlainDirectory(fixture + L"\\profile", false))
    return 2;
  auto marker =
      OpenNode(fixture + L"\\.aven-media-fixture", FILE_READ_ATTRIBUTES);
  if (!marker || !Ordinary(marker.get(), false) ||
      FileIdentity(marker.get()) != marker_id)
    return 2;
  const auto container = fixture +
                         L"\\profile\\Aven Vaults\\"
                         L"0B3A6B02-D395-4013-8AF8-B4DCCB9105C2";
  if (!space_vault::PlainDirectory(container, false))
    return 2;
  auto backing = OpenNode(container, FILE_READ_ATTRIBUTES);
  if (!backing ||
      FileIdentity(backing.get()) != Identity{2464813346, 589824, 1789207})
    return 2;
  const auto profile =
      fixture + L"\\profile\\Profile C04485EA-8C1C-4735-B5C1-19D71B0CCB97";
  space_vault::Handle admitted(CreateFileW(
      profile.c_str(), FILE_LIST_DIRECTORY, FILE_SHARE_READ | FILE_SHARE_WRITE,
      nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr));
  std::array<wchar_t, 1024> resolved{};
  if (!admitted || !Ordinary(admitted.get(), true) ||
      FileIdentity(admitted.get()) != expected ||
      expected->volume == marker_id->volume)
    return 2;
  const DWORD length = GetFinalPathNameByHandleW(
      admitted.get(), resolved.data(), static_cast<DWORD>(resolved.size()),
      FILE_NAME_NORMALIZED | VOLUME_NAME_NT);
  if (!length || length >= resolved.size() ||
      CompareStringOrdinal(resolved.data(), static_cast<int>(length),
                           arguments[1], -1, TRUE) != CSTR_EQUAL)
    return 2;
  Mapper probe{*global, {}, expected->volume};
  if (!probe.Walk(L"", 0) || !actors() ||
      FileIdentity(admitted.get()) != expected ||
      FileIdentity(marker.get()) != marker_id)
    return 1;
  if (probe.matches != 1) {
    std::printf("UNSUPPORTED nodes=%zu matches=%zu\n", probe.nodes,
                probe.matches);
    return 3;
  }
  std::vector<space_vault::Handle> anchors;
  std::wstring current_path = *global;
  std::wstring_view remaining(probe.matched);
  while (!remaining.empty()) {
    const auto separator = remaining.find(L'\\');
    const bool directory =
        separator != remaining.npos ||
        (probe.match.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY);
    const auto leaf = remaining.substr(0, separator);
    if (!Leaf(leaf))
      return 1;
    current_path = Join(current_path, leaf);
    anchors.push_back(OpenNode(
        current_path, directory ? FILE_LIST_DIRECTORY : FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE));
    if (!anchors.back() || !Ordinary(anchors.back().get(), directory))
      return 1;
    const auto id = FileIdentity(anchors.back().get());
    if (!id || id->volume != expected->volume)
      return 1;
    if (separator == remaining.npos)
      break;
    remaining.remove_prefix(separator + 1);
  }
  BY_HANDLE_FILE_INFORMATION current{};
  if (anchors.empty() ||
      !GetFileInformationByHandle(anchors.back().get(), &current) ||
      !space_vault::SameFile(current, probe.match) || !actors())
    return 1;
  std::printf(
      "MATCH tag=%zu units=32 directory=%d serial=%lu high=%lu low=%lu "
      "relative_utf16=",
      kTarget, !!(current.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY),
      current.dwVolumeSerialNumber, current.nFileIndexHigh,
      current.nFileIndexLow);
  for (const wchar_t value : probe.matched)
    std::printf("%04x", static_cast<unsigned>(value));
  std::printf(" nodes=%zu matches=1\n", probe.nodes);
  return 0;
}
