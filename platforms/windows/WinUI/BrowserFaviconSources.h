#ifndef AVEN_WINDOWS_WINUI_BROWSER_FAVICON_SOURCES_H_
#define AVEN_WINDOWS_WINUI_BROWSER_FAVICON_SOURCES_H_

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "HistorySources.h"
#include "../../desktop/prototype/favicon_import_core_bridge.h"

namespace aven::winui {

namespace favicon_import {

struct Source {
  ClosedImportDatabase& database;
  const std::atomic_bool& cancelled;
  std::unordered_set<std::string_view> requested;
  std::vector<std::pair<std::string, std::vector<uint8_t>>> images;
  size_t bytes = 0;
};

inline int32_t Query(void* context,
                     const char* sql,
                     const char* key,
                     void* rows,
                     AvenFaviconRow append) noexcept {
  try {
    auto& source = *static_cast<Source*>(context);
    auto statement = source.database.Prepare(sql);
    auto* row = statement.get();
    if (!row || !append || sqlite3_bind_parameter_count(row) != (key ? 1 : 0) ||
        (key &&
         sqlite3_bind_text(row, 1, key, -1, SQLITE_TRANSIENT) != SQLITE_OK))
      return 0;
    while (!source.cancelled.load()) {
      const int step = sqlite3_step(row);
      if (step == SQLITE_DONE)
        return 1;
      if (step != SQLITE_ROW)
        return 0;
      if (!key) {
        if (sqlite3_column_type(row, 0) != SQLITE_INTEGER ||
            sqlite3_column_type(row, 1) != SQLITE_TEXT)
          continue;
        const auto* page = sqlite3_column_text(row, 1);
        const int size = sqlite3_column_bytes(row, 1);
        if (page && size > 0 && size <= 8192 &&
            source.requested.contains(
                std::string_view(reinterpret_cast<const char*>(page),
                                 static_cast<size_t>(size))))
          append(rows, sqlite3_column_int64(row, 0), page, size);
      } else if (sqlite3_column_type(row, 0) == SQLITE_BLOB) {
        const int size = sqlite3_column_bytes(row, 0);
        if (size <= 0 || size > 32768)
          continue;
        const auto* data =
            static_cast<const uint8_t*>(sqlite3_column_blob(row, 0));
        if (!data)
          return 0;
        append(rows, 0, data, size);
      }
    }
  } catch (...) {
    // A native exception must never unwind through the Swift bridge.
  }
  return 0;
}

// Decode just the first raster frame using a specific system codec. Re-encode
// pixels without copying any input metadata, profiles or animation frames.
inline int32_t Normalize(void* context,
                         const uint8_t* raw,
                         int32_t size,
                         uint8_t* png,
                         int32_t capacity) noexcept {
  using namespace winrt::Windows::Graphics::Imaging;
  using namespace winrt::Windows::Storage::Streams;
  const auto& source = *static_cast<Source*>(context);
  if (!raw || size < 8 || size > 32768 || !png || capacity <= 0 ||
      source.cancelled.load())
    return 0;
  try {
    winrt::guid codec{};
    if (!std::memcmp(raw, "\x89PNG\r\n\x1a\n", 8))
      codec = BitmapDecoder::PngDecoderId();
    else if (!std::memcmp(raw, "\xff\xd8\xff", 3))
      codec = BitmapDecoder::JpegDecoderId();
    else if (!std::memcmp(raw, "GIF87a", 6) || !std::memcmp(raw, "GIF89a", 6))
      codec = BitmapDecoder::GifDecoderId();
    else if (!std::memcmp(raw, "\0\0\1\0", 4))
      codec = BitmapDecoder::IcoDecoderId();
    else
      return 0;

    InMemoryRandomAccessStream input;
    DataWriter writer(input.GetOutputStreamAt(0));
    writer.WriteBytes(winrt::array_view<const uint8_t>(raw, raw + size));
    if (writer.StoreAsync().get() != static_cast<uint32_t>(size))
      return 0;
    writer.DetachStream();
    input.Seek(0);
    const auto decoder = BitmapDecoder::CreateAsync(codec, input).get();
    const uint32_t width = decoder.PixelWidth(), height = decoder.PixelHeight();
    if (!width || !height || width > 1024 || height > 1024 ||
        source.cancelled.load())
      return 0;
    const uint32_t edge = std::max({width, height, 32u});
    const auto scaled = [edge](uint32_t value) {
      return std::max(1u, (value * 32u + edge / 2) / edge);
    };
    BitmapTransform transform;
    transform.ScaledWidth(scaled(width));
    transform.ScaledHeight(scaled(height));
    const auto format = BitmapPixelFormat::Bgra8;
    const auto alpha = BitmapAlphaMode::Straight;
    const auto pixels =
        decoder
            .GetPixelDataAsync(format, alpha, transform,
                               ExifOrientationMode::IgnoreExifOrientation,
                               ColorManagementMode::DoNotColorManage)
            .get()
            .DetachPixelData();
    if (pixels.size() != scaled(width) * scaled(height) * 4u ||
        source.cancelled.load())
      return 0;
    InMemoryRandomAccessStream output;
    const auto encoder =
        BitmapEncoder::CreateAsync(BitmapEncoder::PngEncoderId(), output).get();
    encoder.SetPixelData(format, alpha, scaled(width), scaled(height), 96, 96,
                         pixels);
    encoder.FlushAsync().get();
    const auto length = output.Size();
    if (length < 8 || length > static_cast<uint64_t>(capacity))
      return 0;
    DataReader reader(output.GetInputStreamAt(0));
    if (reader.LoadAsync(static_cast<uint32_t>(length)).get() != length)
      return 0;
    reader.ReadBytes(winrt::array_view<uint8_t>(png, png + length));
    return static_cast<int32_t>(length);
  } catch (...) {
    return 0;
  }
}

inline int32_t Collect(void* context,
                       const char* url,
                       const uint8_t* png,
                       int32_t size) noexcept {
  try {
    auto& source = *static_cast<Source*>(context);
    if (source.cancelled.load() || !url || !source.requested.contains(url) ||
        !png || size < 8 || size > 32768 ||
        std::memcmp(png, "\x89PNG\r\n\x1a\n", 8) ||
        source.bytes + static_cast<size_t>(size) > 8 * 1024 * 1024)
      return 0;
    source.images.emplace_back(url, std::vector<uint8_t>(png, png + size));
    source.bytes += static_cast<size_t>(size);
    return 1;
  } catch (...) {
    return 0;
  }
}

}  // namespace favicon_import

// Run on the import worker's MTA. Discard the detached per-profile sink on
// failure. No candidate reaches it before the final closed-store check.
inline bool ReadBrowserFavicons(
    const std::wstring& directory,
    bool gecko,
    const std::shared_ptr<std::atomic_bool>& cancelled,
    const std::vector<std::string>& urls,
    const std::function<bool(const std::string&, const uint8_t*, size_t)>&
        receive,
    decltype(&aven_core_read_browser_favicons) read) {
  if (!read || !receive || !cancelled || cancelled->load() ||
      directory.empty() || urls.empty() || urls.size() > 20000)
    return false;
  try {
    ClosedImportDatabase database(
        directory + (gecko ? L"\\favicons.sqlite" : L"\\Favicons"), cancelled);
    if (database.Open() != 0 ||
        !(gecko ? database.HasTables(
                      {"moz_pages_w_icons", "moz_icons_to_pages", "moz_icons"})
                : database.HasTables({"icon_mapping", "favicon_bitmaps"})))
      return false;
    favicon_import::Source source{database, *cancelled, {}, {}};
    std::vector<const char*> addresses;
    for (const auto& url : urls) {
      if (url.size() <= 8192 && url.find('\0') == std::string::npos &&
          source.requested.insert(url).second)
        addresses.push_back(url.c_str());
    }
    if (addresses.empty() ||
        read(gecko, addresses.data(), static_cast<int32_t>(addresses.size()),
             &source, favicon_import::Query, favicon_import::Normalize,
             favicon_import::Collect) != 1 ||
        !database.Valid())
      return false;
    for (const auto& [url, image] : source.images) {
      if (cancelled->load() || !receive(url, image.data(), image.size()))
        return false;
    }
    return !cancelled->load();
  } catch (...) {
    return false;
  }
}

}  // namespace aven::winui
#endif  // AVEN_WINDOWS_WINUI_BROWSER_FAVICON_SOURCES_H_
