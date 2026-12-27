#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_LAYOUT_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_LAYOUT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace aven::winui {

// Page dimensions are in DIPs. Keep even a malformed crop box out of
// XAML layout and bound bitmap allocation independently of gesture scale.
struct DownloadPdfLayout {
  enum class Fit { kPage, kWidth, kManual };
  double width;
  double height;

  bool valid() const {
    return width >= 1 && height >= 1 && width <= 100000 && height <= 100000;
  }

  DownloadPdfLayout Turned(int turns) const {
    return turns % 2 ? DownloadPdfLayout{height, width} : *this;
  }

  double Scale(double available_width,
               double available_height,
               Fit fit,
               double manual) const {
    double value = manual;
    if (fit != Fit::kManual) {
      value = available_width / width;
      if (fit == Fit::kPage)
        value = std::min(value, available_height / height);
    }
    return std::clamp(value, 0.01, 5.0);
  }

  DownloadPdfLayout Raster(double edge) const {
    const double scale = edge / std::max(width, height);
    return {std::max(1., std::round(width * scale)),
            std::max(1., std::round(height * scale))};
  }
};

// A thumbnail rail never allocates a control or bitmap per document page.
inline int FirstDownloadThumbnail(int page, int count) {
  return std::clamp(page - 2, 1, std::max(1, count - 4));
}

inline bool DownloadPdfCurrent(uint64_t token,
                               uint64_t selected,
                               uint64_t preview,
                               uint64_t revision,
                               uint64_t current_revision) {
  return token && selected == token && preview == token &&
         revision == current_revision;
}

}  // namespace aven::winui

#endif
