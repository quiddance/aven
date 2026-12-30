#ifndef AVEN_WINDOWS_WINUI_FOLIO_LINK_POSTER_H_
#define AVEN_WINDOWS_WINUI_FOLIO_LINK_POSTER_H_

#include <cmath>
#include "FolioImages.h"

#pragma comment(lib, "gdi32.lib")

namespace aven::winui {

// Render inert saved pixels, never a WebView. Crop to fill the current
// proportions above the caption, keeping both axes at the same scale.
inline bool FolioLinkPoster(const char* url,
                            const char* title,
                            const char* summary,
                            const uint8_t* bytes,
                            size_t length,
                            uint32_t width,
                            uint32_t height,
                            uint32_t limit,
                            void* context,
                            AvenCoreFolioImageSink sink) noexcept try {
  if (!width || !height || !url || !title || !summary || !limit || !sink)
    return false;
  FolioImages::Pixels image;
  const bool preview = bytes && FolioImages::Decode(bytes, length, image, 1024);
  const double aspect = double(width) / height;
  const int label = *summary ? 114 : 76;
  const double logical = std::max(368., (label + (preview ? 206 : 0)) * aspect);
  const double scale = std::min(
      2., std::min(1024u, limit) / std::max(logical, logical / aspect));
  const int w = std::max(1, int(logical * scale));
  const int h = std::max(1, int(logical * scale / aspect));
  const int top = preview ? std::max(0, h - int(label * scale)) : 0;
  const auto name = winrt::to_hstring(title);
  const auto address = winrt::to_hstring(url);
  const auto detail = winrt::to_hstring(summary);
  std::vector<uint8_t> result(size_t(w) * h * 4);
  BITMAPINFO info{};
  info.bmiHeader = {sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB};
  void* data = nullptr;
  const auto dc = CreateCompatibleDC(nullptr);
  if (!dc)
    return false;
  const auto bitmap =
      CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
  if (!bitmap || !data) {
    if (bitmap)
      DeleteObject(bitmap);
    DeleteDC(dc);
    return false;
  }
  const auto original = SelectObject(dc, bitmap);
  PatBlt(dc, 0, 0, w, h, WHITENESS);
  SetBkMode(dc, TRANSPARENT);
  const auto line = [&](const wchar_t* value, int y, int size, int weight,
                        int lines) {
    auto font = CreateFontW(-std::max(1, int(size * scale)), 0, 0, 0, weight,
                            FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                            ANTIALIASED_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    if (!font)
      return;
    const auto saved = SelectObject(dc, font);
    SetTextColor(dc, weight > 400 ? RGB(35, 35, 35) : RGB(87, 87, 87));
    RECT rect{LONG(17 * scale), top + LONG(y * scale), w - LONG(38 * scale),
              top + LONG((y + (size + 6) * lines) * scale)};
    DrawTextW(dc, value, -1, &rect,
              DT_NOPREFIX | DT_END_ELLIPSIS |
                  (lines == 1 ? DT_SINGLELINE : DT_WORDBREAK));
    SelectObject(dc, saved);
    DeleteObject(font);
  };
  line(name.c_str(), 13, 15, 600, 1);
  if (*summary)
    line(detail.c_str(), 34, 13, 400, 2);
  line(address.c_str(), label - 32, 12, 400, 1);
  RECT arrow{w - LONG(35 * scale), top, w, h};
  DrawTextW(dc, L"\u2197", 1, &arrow, DT_SINGLELINE | DT_VCENTER | DT_CENTER);
  GdiFlush();
  const auto* bgra = static_cast<const uint8_t*>(data);
  for (int y = 0; y < h; ++y)
    for (int x = 0; x < w; ++x) {
      const size_t index = 4 * (size_t(y) * w + x);
      auto* pixel = result.data() + index;
      if (y < top) {
        const double fit =
            std::max(double(w) / image.width, double(top) / image.height);
        const auto u =
            std::clamp(int(image.width * .5 + (x + .5 - w * .5) / fit), 0,
                       int(image.width) - 1);
        const auto v =
            std::clamp(int(image.height * .5 + (y + .5 - top * .5) / fit), 0,
                       int(image.height) - 1);
        std::memcpy(pixel, image.rgba.data() + 4 * (v * image.width + u), 4);
      } else {
        pixel[0] = bgra[index + 2];
        pixel[1] = bgra[index + 1];
        pixel[2] = bgra[index];
        pixel[3] = 255;
      }
      const double radius = std::min({14 * scale, w * .5, h * .5});
      const auto dx = std::max(0., radius - std::min(x + .5, w - x - .5));
      const auto dy = std::max(0., radius - std::min(y + .5, h - y - .5));
      if (dx * dx + dy * dy > radius * radius)
        std::memset(pixel, 0, 4);
    }
  SelectObject(dc, original);
  DeleteObject(bitmap);
  DeleteDC(dc);
  return sink(context, w, h, result.data(), result.size());
} catch (...) {
  return false;
}

}  // namespace aven::winui
#endif
