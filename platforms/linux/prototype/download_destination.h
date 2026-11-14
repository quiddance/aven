#ifndef AVEN_LINUX_PROTOTYPE_DOWNLOAD_DESTINATION_H_
#define AVEN_LINUX_PROTOTYPE_DOWNLOAD_DESTINATION_H_

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <string>
#include <string_view>

#include <sys/stat.h>
#include <unistd.h>

namespace aven::linux_ui {

inline std::filesystem::path DownloadDestination(
    const std::filesystem::path& data_root,
    std::string_view suggested_name) {
  const auto root = data_root / "Downloads";
  if (!root.is_absolute())
    return {};
  mkdir(root.c_str(), 0700);
  struct stat status{};
  if (lstat(root.c_str(), &status) != 0 || !S_ISDIR(status.st_mode) ||
      status.st_uid != geteuid() || (status.st_mode & 0077) != 0) {
    return {};
  }

  std::string name;
  size_t length = std::min<size_t>(suggested_name.size(), 180);
  while (length < suggested_name.size() && length > 0 &&
         (static_cast<unsigned char>(suggested_name[length]) & 0xc0) == 0x80) {
    --length;
  }
  for (unsigned char character : suggested_name.substr(0, length)) {
    if ((character >= 'a' && character <= 'z') ||
        (character >= 'A' && character <= 'Z') ||
        (character >= '0' && character <= '9') || character == '-' ||
        character == '_' || character == '.' || character == ' ' ||
        character >= 0x80) {
      name += character;
    } else {
      name += '_';
    }
  }
  while (!name.empty() && (name.back() == '.' || name.back() == ' '))
    name.pop_back();
  if (name.empty())
    name = "Download";
  auto directory = (root / "transfer-XXXXXX").string();
  if (!mkdtemp(directory.data()))
    return {};
  return std::filesystem::path(directory) / name;
}

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_DOWNLOAD_DESTINATION_H_
