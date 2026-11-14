#ifndef AVEN_DESKTOP_DOWNLOAD_INDEX_H_
#define AVEN_DESKTOP_DOWNLOAD_INDEX_H_

#include <memory>
#include <string>

class Profile;

namespace base {
class FilePath;
}

namespace aven {

class DesktopDownloadIndex {
 public:
  DesktopDownloadIndex(const base::FilePath& executable_directory,
                       const base::FilePath& profile_directory);
  ~DesktopDownloadIndex();

  DesktopDownloadIndex(const DesktopDownloadIndex&) = delete;
  DesktopDownloadIndex& operator=(const DesktopDownloadIndex&) = delete;

  // The caller has registered this exact regular profile in the Swift
  // Workspace and validated its native path.
  void Observe(std::string profile_id, Profile* profile);

 private:
  class State;
  std::unique_ptr<State> state_;
};

}  // namespace aven

#endif  // AVEN_DESKTOP_DOWNLOAD_INDEX_H_
