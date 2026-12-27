#ifndef AVEN_WINDOWS_CHROMIUM_PDF_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PDF_BRIDGE_H_

#include <cstdint>

namespace aven {

// Only ephemeral document identity crosses the native UI boundary.
// The PDF URL, stream token and renderer remain in Chromium.
enum class PdfAction {
  kPage,
  kZoom,
  kIn,
  kOut,
  kFit,
  kWidth,
  kRotate,
  kSidebar,
  kDownload,
  kPrint
};

struct PdfDisplay {
  uint64_t document = 0;
  int page = 0;
  int count = 0;
  int zoom = 0;
  bool sidebar = false;
  bool can_download = false;
  bool can_print = false;
  int pane_width = 0;
};

using PdfCommand = void (*)(void*, uint64_t, PdfAction, int);

}  // namespace aven

#endif
