// Windows scanner only. The caller supplies a disposable absolute directory.
#include "../chromium/media_service.h"

#include <fstream>
#include <iostream>

namespace {
namespace fs = std::filesystem;
using namespace aven::windows;

int Exercise(const fs::path& root) {
  const auto pictures = root / L"Pictures";
  const auto music = root / L"Music";
  const auto videos = root / L"Videos";
  for (const auto& path : {pictures, music, videos}) {
    if (!fs::create_directory(path))
      return 3;
  }
  std::atomic_bool canceled = false;
  const auto scan = [&] {
    return ScanMediaFolders(
        {{pictures, L"Pictures"}, {videos, L"Videos"}, {music, L"Music"}},
        canceled);
  };
  const auto empty = scan();
  if (!empty.files.empty() || !empty.notice.empty())
    return 4;
  if (!fs::remove(videos))
    return 5;
  const auto missing = scan();
  if (!missing.files.empty() ||
      missing.notice.find(L"Videos") == std::wstring::npos)
    return 6;
  // Exercise the independent traversal budget without creating 50,001 files.
  for (int i = 0; i < 501; ++i) {
    std::ofstream file(music / (std::to_wstring(i) + L".txt"));
    if (!file.put('x'))
      return 11;
  }
  std::vector<std::pair<fs::path, std::wstring>> repeated{{videos, L"Videos"}};
  repeated.insert(repeated.end(), 100, {music, L"Music"});
  repeated.emplace_back(videos, L"Unvisited");
  const auto limited = ScanMediaFolders(repeated, canceled);
  if (!limited.files.empty() ||
      limited.notice.find(L"Videos") == std::wstring::npos ||
      limited.notice.find(L"50,000") == std::wstring::npos ||
      limited.notice.find(L"2,000") != std::wstring::npos ||
      limited.notice.find(L"Unvisited") != std::wstring::npos)
    return 12;
  // An exclusive writer denies the scanner access to one recognized file.
  // The scanner checks metadata and file identity, never decodes these bytes.
  const auto handle = CreateFileW((music / L"busy.mp3").c_str(), GENERIC_WRITE,
                                  0, nullptr, CREATE_NEW, 0, nullptr);
  if (handle == INVALID_HANDLE_VALUE)
    return 7;
  DownloadFileHandle held(handle);
  for (int i = 0; i < 2001; ++i) {
    std::ofstream file(pictures / (std::to_wstring(i) + L".png"),
                       std::ios::binary);
    if (!file.put('x'))
      return 8;
  }
  const auto partial = scan();
  if (partial.files.size() != 2000 ||
      partial.notice.find(L"Videos") == std::wstring::npos ||
      partial.notice.find(L"Music") == std::wstring::npos ||
      partial.notice.find(L"2,000") == std::wstring::npos ||
      partial.notice.find(L"50,000") != std::wstring::npos)
    return 9;
  canceled = true;
  const auto stopped = scan();
  if (!stopped.files.empty() || !stopped.notice.empty())
    return 10;
  return 0;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc != 2)
    return 1;
  const fs::path parent(argv[1]);
  if (!parent.is_absolute())
    return 1;
  const auto checked = InspectDownloadPath(parent, true);
  const auto root = parent / L"aven-media-scan-test";
  if (checked.state != DownloadFileState::kPresent ||
      !fs::create_directory(root))
    return 2;
  const int result = Exercise(root);
  fs::remove_all(root);
  std::cout << "Synthetic media scanner result " << result << '\n';
  return result;
}
