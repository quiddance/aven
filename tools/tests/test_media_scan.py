"""Exercise the shared desktop Media scan budget without visiting any folders."""

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test

ROOT = Path(__file__).resolve().parents[2]


class MediaScanTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("clang") and shutil.which("clang++"), "Clang is unavailable")
    def test_independent_scan_and_retention_boundaries(self):
        headers = ROOT / "core/Sources/AvenMediaScan"
        source = """
#include "media_scan.h"
#include <assert.h>

int main(void) {
  AvenMediaScanBudget budget = {0, false, false};
  for (size_t i = 0; i < 50000; ++i)
    assert(AvenMediaScanVisit(&budget));
  assert(!budget.entries_limited);
  assert(AvenMediaScanRetain(&budget, 2000) == 2000 && !budget.files_limited);
  AvenMediaScanBudget full = budget;
  assert(AvenMediaScanRetain(&full, 2001) == 2000 && full.files_limited);
  assert(!full.entries_limited);
  assert(!AvenMediaScanVisit(&budget) && budget.entries_limited);
  assert(AvenMediaScanRetain(&budget, 0) == 0 && !budget.files_limited);
  assert(AvenMediaScanRetain(&budget, 50000) == 2000 && budget.files_limited);
  assert(budget.entries_limited && budget.visited == 50000);
}
"""
        for compiler, language, standard in (("clang", "c", "c11"), ("clang++", "c++", "c++20")):
            with self.subTest(language=language), tempfile.TemporaryDirectory() as stage:
                binary = Path(stage) / "budget"
                subprocess.run(
                    [
                        compiler,
                        f"-std={standard}",
                        "-Wall",
                        "-Wextra",
                        "-Werror",
                        f"-I{headers}",
                        "-x",
                        language,
                        "-",
                        "-o",
                        str(binary),
                    ],
                    input=source,
                    text=True,
                    check=True,
                )
                subprocess.run([binary], check=True)

    @unittest.skipUnless(shutil.which("clang++"), "Clang is unavailable")
    def test_linux_partial_roots_and_scan_limits(self):
        desktop = (ROOT / "platforms/linux/chromium/window.cc").read_text()
        scanner = desktop[desktop.index("bool IsLibraryMedia(") : desktop.index("enum class LibrarySection")]
        fixture = r"""
#include "core/Sources/AvenMediaScan/media_scan.h"
#include <sys/stat.h>
#include <algorithm>
#include <cassert>
#include <set>
#include <string>
#include <vector>

int mode=0, opened=0;
int FixtureStat(const char* name, struct stat* info) {
  info->st_mode = S_IFDIR;
  return mode == 1 && std::string(name) == "Pictures" ? -1 : 0;
}
#define lstat FixtureStat
namespace base {
using Time=int;
template<class T> using flat_set=std::set<T>;
struct FilePath {
  std::string path;
  const auto& value()const{return path;}
  bool empty()const{return path.empty();}
  auto BaseName()const{return *this;}
  auto operator<=>(const FilePath&)const=default;
};
std::u16string ASCIIToUTF16(std::string text){return {text.begin(),text.end()};}
FilePath GetHomeDir(){return {"home"};}
namespace nix {
FilePath GetXDGUserDirectory(const char*,const char* name) {
  return mode==0 && std::string(name)=="Music" ? GetHomeDir() : FilePath{name};
}
}
struct File {enum Error{FILE_OK,FILE_ERROR_ACCESS_DENIED};};
struct FileEnumerator {
  enum {FILES=1,DIRECTORIES=2,SHOW_SYM_LINKS=4};
  enum class FolderSearchPolicy {MATCH_ONLY};
  enum class ErrorPolicy {STOP_ENUMERATION};
  std::string folder;
  int index=0;
  FileEnumerator(FilePath root,bool recurse,int type,std::string,FolderSearchPolicy,ErrorPolicy)
      :folder(root.path) {
    assert(!recurse && type==7 && root!=GetHomeDir());
    ++opened;
  }
  FilePath Next(){
    if(mode==1 && folder=="Music" && ++index<=2001) return {std::to_string(index)};
    if(mode==2 && folder=="Pictures" && ++index<=50000) return {".hidden"};
    return {};
  }
  struct Info {
    int index;
    bool IsDirectory()const{return false;}
    struct stat stat()const{struct stat s{};s.st_mode=S_IFREG;return s;}
    int GetLastModifiedTime()const{return index;}
  };
  Info GetInfo(){return {index};}
  auto GetError(){return mode==1 && folder=="Videos" ? File::FILE_ERROR_ACCESS_DENIED : File::FILE_OK;}
};
}
namespace net {
bool GetWellKnownMimeTypeFromFile(base::FilePath,std::string* mime){*mime="image/png";return true;}
}
SCANNER
int main() {
  auto empty=ReadLibraryMediaFolders();
  assert(empty.first.empty() && empty.second.empty() && opened==2);
  mode=1; opened=0;
  auto partial=ReadLibraryMediaFolders();
  assert(partial.first.size()==2000 && partial.first.front().modified==2001);
  for(auto text:{u"Pictures",u"Videos",u"2,000"})
    assert(partial.second.find(text)!=partial.second.npos);
  assert(partial.second.find(u"50,000")==partial.second.npos);
  mode=2; opened=0;
  auto limit=ReadLibraryMediaFolders();
  assert(limit.first.empty() && opened==1 && limit.second.find(u"50,000")!=limit.second.npos);
  assert(limit.second.find(u"2,000")==limit.second.npos);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("SCANNER", scanner))
