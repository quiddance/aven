#ifndef AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_BRIDGE_H_

#include "pinned_library_bridge.h"

#include <limits>
#include <optional>
#include <string_view>

namespace aven {

enum class MediaPanelAction {
  kPreview,
  kThumbnail,
  kInsertText,
  kRemoveClipboard,
  kPauseClipboard,
  kClearClipboard,
  kRefresh,
  kOpen,
  kReveal,
  kDrag,
  kClosePreview,
  kQuery,
  kPreviewRetired,
  kPageCloseBegin,
  kPageCloseEnd,
  kPrepareDrag,
  kDragReady,
  kCancelDrag,
};

// The keyed drag handshake keeps its opaque press ticket in the existing text
// argument. It is never a row authority or a file path.
inline std::optional<uint64_t> ParseMediaDragTicket(std::wstring_view text) {
  if (text.empty() || text.size() > 20 || text.front() == L'0')
    return std::nullopt;
  uint64_t value = 0;
  for (const wchar_t character : text) {
    if (character < L'0' || character > L'9')
      return std::nullopt;
    const auto digit = static_cast<uint64_t>(character - L'0');
    if (value > (std::numeric_limits<uint64_t>::max() - digit) / 10)
      return std::nullopt;
    value = value * 10 + digit;
  }
  return value;
}
using MediaPanelCallback = bool (*)(void*,
                                    MediaPanelAction,
                                    uint64_t token,
                                    const wchar_t* text);

struct MediaPanelRow {
  uint64_t token;
  const wchar_t* title;
  const wchar_t* source;
  const wchar_t* kind;
  double created;
  double expires;
  bool clipboard;
  bool file;
};

// Optional keyed extension. All strings, rows and streams are borrowed for
// the call; a retained stream requires AddRef. Paths and clipboard bodies
// remain native. Pause uses token 0/1; Query supplies the complete query.
struct MediaPanelApi {
  bool (*bind)(HWND, void*, MediaPanelCallback);
  bool (*update)(HWND,
                 void*,
                 const MediaPanelRow*,
                 size_t,
                 bool loading,
                 bool paused,
                 bool has_clipboard_entries,
                 bool private_window,
                 const wchar_t* notice);
  bool (*preview)(HWND,
                  void*,
                  uint64_t token,
                  MediaPreviewState,
                  const wchar_t* name,
                  const wchar_t* detail,
                  const wchar_t* mime,
                  IStream*,
                  bool thumbnail,
                  bool immediate);
};
using GetMediaPanelApi = const MediaPanelApi* (*)();
inline constexpr char kGetMediaPanelApiSymbol[] = "AvenGetMediaPanelApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_BRIDGE_H_
