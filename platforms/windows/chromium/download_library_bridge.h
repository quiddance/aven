#ifndef AVEN_WINDOWS_CHROMIUM_DOWNLOAD_LIBRARY_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_DOWNLOAD_LIBRARY_BRIDGE_H_

#include <cstddef>
#include <cstdint>

namespace aven {

enum class DownloadLibraryAction {
  kPrepare,
  kOpen,
  kClose,
  kSearch,
  kMore,
  kReveal,
};
using DownloadLibraryCallback = bool (*)(void*,
                                         DownloadLibraryAction,
                                         const wchar_t*);

struct CompletedDownloadDisplay {
  const wchar_t* name;
  const wchar_t* host;
  const wchar_t* date;
};

struct DownloadLibraryApi {
  void (*bind)(void*, DownloadLibraryCallback);
  void (*available)(bool);
  bool (*open)();
  void (*close)(bool focus_empty);
  void (*update)(const CompletedDownloadDisplay*, size_t, const wchar_t*, bool);
};

using GetDownloadLibraryApi = const DownloadLibraryApi* (*)();
inline constexpr char kGetDownloadLibraryApiSymbol[] =
    "AvenGetDownloadLibraryApi1";

// Optional extension. Each nonzero action token belongs to the current rows.
using UpdateDownloadLibraryReveal = void (*)(const CompletedDownloadDisplay*,
                                             const uint64_t*,
                                             size_t,
                                             const wchar_t*,
                                             bool);
inline constexpr char kUpdateDownloadLibraryRevealSymbol[] =
    "AvenUpdateDownloadLibraryReveal1";

// Optional grouping update. All three arrays share the same row order and
// are borrowed for the call. Start times are Unix seconds.
using UpdateDownloadLibraryGrouped = void (*)(const CompletedDownloadDisplay*,
                                              const uint64_t*,
                                              const double*,
                                              size_t,
                                              const wchar_t*,
                                              bool);
inline constexpr char kUpdateDownloadLibraryGroupedSymbol[] =
    "AvenUpdateDownloadLibraryGrouped1";

enum class LibrarySection { kDownloads, kArchive, kMedia, kSpaces, kFolios };
using LibrarySectionCallback = void (*)(void*, LibrarySection);

struct LibraryRailApi {
  void (*bind)(void*, LibrarySectionCallback);
  // Only called synchronously from a bound, open Library's section action.
  // The query string is borrowed for the call.
  void (*select)(LibrarySection, const wchar_t* query);
  void (*close)(bool focus_empty);
};
using GetLibraryRailApi = const LibraryRailApi* (*)();
inline constexpr char kGetLibraryRailApiSymbol[] = "AvenGetLibraryRailApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DOWNLOAD_LIBRARY_BRIDGE_H_
