#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_ARTWORK_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_ARTWORK_H_

#include <shellapi.h>
#include <shcore.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <functional>
#include <memory>
#include <string>

#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "SidebarStyle.h"

namespace aven::winui {

// One presentation of one transfer. Its row owns the only durable reference.
// Retiring a row or closing the panel revokes both asynchronous completions.
struct DownloadArtwork {
  using Bitmap = Microsoft::UI::Xaml::Media::Imaging::WriteableBitmap;
  uint64_t ticket;
  Image image;
  FontIcon fallback;
  std::string identity;
  Bitmap pending{nullptr};
  bool installed = false;

  DownloadArtwork(uint64_t ticket, Image image, FontIcon fallback)
      : ticket(ticket), image(image), fallback(fallback) {}

  void Set(const Bitmap& bitmap) {
    image.Source(bitmap);
    fallback.Visibility(Visibility::Collapsed);
  }

  bool Verify(const char* checked) {
    if (!pending || !checked || identity.empty() || identity != checked)
      return false;
    installed = true;
    Set(pending);
    pending = nullptr;
    return true;
  }

  static constexpr int kSize = 32;
  using IconPixels = std::array<uint32_t, kSize * kSize>;

  static bool ReadTypeIcon(const std::wstring& suffix, IconPixels& pixels) {
    // Ask for an association only. Never look up a path or load an icon
    // embedded in a downloaded executable.
    SHFILEINFOW info{};
    if (!SHGetFileInfoW(
            (L"file" + suffix).c_str(), FILE_ATTRIBUTE_NORMAL, &info,
            sizeof(info),
            SHGFI_ICON | SHGFI_LARGEICON | SHGFI_USEFILEATTRIBUTES) ||
        !info.hIcon)
      return false;
    BITMAPINFO format{};
    format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    format.bmiHeader.biWidth = kSize;
    format.bmiHeader.biHeight = -kSize;
    format.bmiHeader.biPlanes = 1;
    format.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    const auto dc = CreateCompatibleDC(nullptr);
    const auto bitmap =
        dc ? CreateDIBSection(dc, &format, DIB_RGB_COLORS, &bits, nullptr, 0)
           : nullptr;
    bool drawn = false;
    if (bitmap) {
      const auto old = SelectObject(dc, bitmap);
      std::memset(bits, 0, sizeof(pixels));
      if (DrawIconEx(dc, 0, 0, info.hIcon, kSize, kSize, 0, nullptr,
                     DI_NORMAL)) {
        GdiFlush();
        std::memcpy(pixels.data(), bits, sizeof(pixels));
        drawn = std::ranges::any_of(pixels, [](uint32_t p) { return p >> 24; });
      }
      SelectObject(dc, old);
      DeleteObject(bitmap);
    }
    if (dc)
      DeleteDC(dc);
    DestroyIcon(info.hIcon);
    return drawn;
  }

  static fire_and_forget TypeIcon(std::weak_ptr<DownloadArtwork> target,
                                  std::wstring name) {
    try {
      const auto dot = name.rfind(L'.');
      if (dot == name.npos || name.size() - dot > 16 ||
          name.find_first_not_of(
              L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",
              dot + 1) != name.npos)
        co_return;
      const auto suffix = name.substr(dot);
      apartment_context ui;
      co_await resume_background();
      IconPixels pixels;
      if (target.expired() || !ReadTypeIcon(suffix, pixels))
        co_return;
      co_await ui;
      if (auto row = target.lock(); row && !row->installed) {
        Bitmap icon(kSize, kSize);
        std::memcpy(icon.PixelBuffer().data(), pixels.data(), sizeof(pixels));
        icon.Invalidate();
        row->Set(icon);
      }
    } catch (...) {
      // Keep the bundled document glyph.
    }
  }

  static fire_and_forget Decode(std::weak_ptr<DownloadArtwork> target,
                                IStream* checked,
                                std::function<void()> verify) {
    using namespace Windows::Graphics::Imaging;
    using namespace Windows::Storage::Streams;
    try {
      IRandomAccessStream stream{nullptr};
      check_hresult(CreateRandomAccessStreamOverStream(
          checked, BSOS_DEFAULT, guid_of<IRandomAccessStream>(),
          put_abi(stream)));
      if (stream.Size() > 32 * 1024 * 1024 || target.expired())
        co_return;
      const auto decoder = co_await BitmapDecoder::CreateAsync(stream);
      const auto width = decoder.PixelWidth(), height = decoder.PixelHeight();
      if (target.expired() || !width || !height ||
          uint64_t(width) * height > 36'000'000)
        co_return;
      const auto edge = std::max({width, height, 76u});
      BitmapTransform transform;
      transform.ScaledWidth(std::max(1u, width * 76u / edge));
      transform.ScaledHeight(std::max(1u, height * 76u / edge));
      const auto provider = co_await decoder.GetPixelDataAsync(
          BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied, transform,
          ExifOrientationMode::IgnoreExifOrientation,
          ColorManagementMode::DoNotColorManage);
      auto row = target.lock();
      if (!row)
        co_return;
      const auto pixels = provider.DetachPixelData();
      if (pixels.size() !=
          transform.ScaledWidth() * transform.ScaledHeight() * 4)
        co_return;
      Bitmap preview(transform.ScaledWidth(), transform.ScaledHeight());
      std::memcpy(preview.PixelBuffer().data(), pixels.data(), pixels.size());
      preview.Invalidate();
      row->pending = preview;
      verify();
    } catch (...) {
      // Unsupported, corrupt and unavailable files keep their type icon.
    }
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DOWNLOAD_ARTWORK_H_
