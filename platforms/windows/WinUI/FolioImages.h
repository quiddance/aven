#ifndef AVEN_WINDOWS_WINUI_FOLIO_IMAGES_H_
#define AVEN_WINDOWS_WINUI_FOLIO_IMAGES_H_

#include <windows.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <winrt/base.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include "../../desktop/prototype/folio_core_bridge.h"

#pragma comment(lib, "windowscodecs.lib")

namespace aven::winui {

// Native input and WIC conversion only. The desktop bridge owns the original,
// the opaque asset reference, document access and the drawing transaction.
class FolioImages {
  using Bytes = std::vector<uint8_t>;
  using View = std::span<const uint8_t>;
  static constexpr size_t kLimit = 32 * 1024 * 1024;
  static constexpr UINT kEdge = 2048;

 public:
  struct Pixels {
    uint32_t source_width = 0, source_height = 0;
    uint32_t width = 0, height = 0;
    Bytes rgba;
  };

  struct Prepared {
    Bytes bytes;
    Pixels pixels;
  };

  // Reuse the worker's preview for the first paint of that same original.
  // The ABI callback borrows it only during this synchronous paint.
  struct Painting {
    explicit Painting(const Prepared* image)
        : previous(std::exchange(prepared_, image)) {}
    ~Painting() { prepared_ = previous; }
    const Prepared* previous;
  };

  // Only the active modal dialog owned by this exact window counts as
  // Library activation. Other dialogs and foreground changes still revoke it.
  static bool OwnsPicker(HWND owner, HWND next) noexcept {
    if (!picker_ || owner != picker_->owner || !next ||
        GetAncestor(next, GA_ROOTOWNER) != owner ||
        GetWindowThreadProcessId(next, nullptr) != GetCurrentThreadId())
      return false;
    HWND actual = nullptr;
    return SUCCEEDED(picker_->window->GetWindow(&actual)) && actual == next;
  }

  // Cancellation is distinct from a dialog failure (an empty path).
  // Show pumps messages. Recheck the owning pane before reading the file.
  static std::optional<std::wstring> Choose(HWND owner) noexcept try {
    winrt::com_ptr<IFileOpenDialog> dialog;
    const COMDLG_FILTERSPEC filter{L"Images", L"*.png;*.jpg;*.jpeg"};
    if (!owner || !IsWindowEnabled(owner) ||
        FAILED(CoCreateInstance(__uuidof(FileOpenDialog), nullptr,
                                CLSCTX_INPROC_SERVER, __uuidof(IFileOpenDialog),
                                dialog.put_void())) ||
        FAILED(dialog->SetOptions(FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
                                  FOS_PATHMUSTEXIST | FOS_DONTADDTORECENT |
                                  FOS_NOCHANGEDIR | FOS_NODEREFERENCELINKS)) ||
        FAILED(dialog->SetTitle(L"Choose image")) ||
        FAILED(dialog->SetFileTypes(1, &filter)))
      return std::wstring();
    winrt::com_ptr<IOleWindow> window;
    if (picker_ ||
        FAILED(dialog->QueryInterface(__uuidof(IOleWindow), window.put_void())))
      return std::wstring();
    const Picker active{owner, window.get()};
    picker_ = &active;
    const auto result = dialog->Show(owner);
    picker_ = nullptr;
    if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
      return std::nullopt;
    winrt::com_ptr<IShellItem> item;
    PWSTR path = nullptr;
    if (FAILED(result) || FAILED(dialog->GetResult(item.put())) ||
        FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) || !path)
      return std::wstring();
    const std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> release(
        path, CoTaskMemFree);
    return std::wstring(path);
  } catch (...) {
    return std::wstring();
  }

  static Bytes Read(const std::wstring& path) noexcept try {
    if (path.size() < 4 || path.size() > 32760 ||
        !((path[0] >= L'A' && path[0] <= L'Z') ||
          (path[0] >= L'a' && path[0] <= L'z')) ||
        path[1] != L':' || path[2] != L'\\' ||
        path.find_first_of(L":/", 2) != std::wstring::npos ||
        path.find(L'\0') != std::wstring::npos)
      return {};
    const auto dot = path.rfind(L'.');
    if (dot == std::wstring::npos)
      return {};
    const auto ext = path.c_str() + dot;
    const bool png = !_wcsicmp(ext, L".png");
    if (!png && _wcsicmp(ext, L".jpg") && _wcsicmp(ext, L".jpeg"))
      return {};
    const auto drive = GetDriveTypeW(path.substr(0, 3).c_str());
    if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE &&
        drive != DRIVE_CDROM && drive != DRIVE_RAMDISK)
      return {};

    // Reject junctions and cloud placeholders at each component. Keep the
    // directory handles open without delete sharing while opening descendants.
    using File = std::unique_ptr<void, decltype(&CloseHandle)>;
    std::vector<File> parents;
    for (size_t start = 3;;) {
      const auto end = path.find(L'\\', start);
      const bool directory = end != std::wstring::npos;
      const size_t length = directory ? end : path.size();
      if (length == start || path[length - 1] == L'.' ||
          path[length - 1] == L' ' || parents.size() >= 256)
        return {};
      const auto name = L"\\\\?\\" + path.substr(0, length);
      HANDLE raw = CreateFileW(
          name.c_str(), directory ? FILE_READ_ATTRIBUTES : GENERIC_READ,
          directory ? FILE_SHARE_READ | FILE_SHARE_WRITE : FILE_SHARE_READ,
          nullptr, OPEN_EXISTING,
          FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_OPEN_NO_RECALL |
              (directory ? FILE_FLAG_BACKUP_SEMANTICS
                         : FILE_FLAG_SEQUENTIAL_SCAN),
          nullptr);
      if (raw == INVALID_HANDLE_VALUE)
        return {};
      File file(raw, CloseHandle);
      BY_HANDLE_FILE_INFORMATION info{};
      if (GetFileType(raw) != FILE_TYPE_DISK ||
          !GetFileInformationByHandle(raw, &info) ||
          (info.dwFileAttributes &
           (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE |
            FILE_ATTRIBUTE_RECALL_ON_OPEN |
            FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS)) ||
          bool(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != directory)
        return {};
      if (directory) {
        parents.push_back(std::move(file));
        start = end + 1;
        continue;
      }
      if (info.nFileSizeHigh || !info.nFileSizeLow ||
          info.nFileSizeLow > kLimit)
        return {};
      Bytes bytes(info.nFileSizeLow);
      DWORD read = 0;
      if (!ReadFile(raw, bytes.data(), info.nFileSizeLow, &read, nullptr) ||
          read != bytes.size() || !(png ? Png(bytes) : Jpeg(bytes)))
        return {};
      return bytes;
    }
  } catch (...) {
    return {};
  }

  static bool HasClipboardImage() noexcept {
    const auto png = RegisterClipboardFormatW(L"PNG");
    return (png && IsClipboardFormatAvailable(png)) ||
           IsClipboardFormatAvailable(CF_DIBV5) ||
           IsClipboardFormatAvailable(CF_DIB);
  }

  // The caller checks focus, composition and selection before and after a
  // paste. Snapshot only image bytes and release the clipboard before WIC.
  static Bytes Clipboard(HWND owner, bool& bitmap) noexcept try {
    bitmap = false;
    const auto png = RegisterClipboardFormatW(L"PNG");
    Bytes dib;
    {
      if (!owner || !OpenClipboard(owner))
        return {};
      struct Close {
        ~Close() { CloseClipboard(); }
      } close;
      if (png) {
        auto bytes = Snapshot(png);
        if (const auto length = PngLength(bytes)) {
          bytes.resize(length);  // HGLOBAL may include allocation padding.
          return bytes;
        }
      }
      dib = Snapshot(CF_DIBV5);
      if (dib.empty())
        dib = Snapshot(CF_DIB);
    }
    bitmap = true;
    return dib;
  } catch (...) {
    return {};
  }

  // GlobalSize can include allocation padding beyond the encoded image.
  static void TrimDropPadding(Bytes& bytes) {
    if (Png(bytes)) {
      if (const auto size = PngLength(bytes))
        bytes.resize(size);
    } else if (bytes.size() > 3 && bytes[0] == 0xff && bytes[1] == 0xd8) {
      for (auto n = bytes.size(); n >= 4 && bytes.size() - n <= 16; --n) {
        if (bytes[n - 2] == 0xff && bytes[n - 1] == 0xd9) {
          bytes.resize(n);
          break;
        }
      }
    }
  }

  static bool Decoder(const uint8_t* bytes,
                      size_t length,
                      uint32_t max_side,
                      void* context,
                      AvenCoreFolioImageSink sink) noexcept try {
    if (sink && prepared_ && bytes && length == prepared_->bytes.size()) {
      const auto& cached = prepared_->pixels;
      if (cached.width <= max_side && cached.height <= max_side &&
          !std::memcmp(bytes, prepared_->bytes.data(), length))
        return sink(context, cached.width, cached.height, cached.rgba.data(),
                    cached.rgba.size());
    }
    Pixels pixels;
    return sink && Decode(bytes, length, pixels, max_side) &&
           sink(context, pixels.width, pixels.height, pixels.rgba.data(),
                pixels.rgba.size());
  } catch (...) {
    return false;
  }

  static bool Decode(const uint8_t* bytes,
                     size_t length,
                     Pixels& out,
                     UINT max_side = kEdge) noexcept try {
    out = {};
    if (!bytes || !length || length > kLimit || !max_side || max_side > kEdge)
      return false;
    const View data(bytes, length);
    const bool png = Png(data);
    if (!png && !Jpeg(data))
      return false;
    unsigned orientation = 1;
    if (png && PngLength(data, &orientation) != length)
      return false;

    // Bind only the Windows PNG and JPEG decoders. Do not probe installed
    // third-party codecs, open a URI or ask the shell for a thumbnail.
    winrt::com_ptr<IWICImagingFactory> factory;
    winrt::com_ptr<IWICStream> stream;
    winrt::com_ptr<IWICBitmapDecoder> decoder;
    winrt::com_ptr<IWICBitmapFrameDecode> frame;
    UINT w = 0, h = 0;
    if (!Create(CLSID_WICImagingFactory, factory) ||
        FAILED(factory->CreateStream(stream.put())) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(bytes),
                                            static_cast<DWORD>(length))) ||
        !Create(png ? CLSID_WICPngDecoder : CLSID_WICJpegDecoder, decoder) ||
        FAILED(decoder->Initialize(stream.get(),
                                   WICDecodeMetadataCacheOnDemand)) ||
        FAILED(decoder->GetFrame(0, frame.put())) ||
        FAILED(frame->GetSize(&w, &h)) || !ValidSize(w, h))
      return false;
    if (!png)
      orientation = JpegOrientation(frame.get());

    const UINT edge = std::max(w, h);
    const auto scale = [edge, max_side](UINT value) {
      return edge <= max_side
                 ? value
                 : std::max(1u, (value * max_side + edge / 2) / edge);
    };
    const UINT width = scale(w), height = scale(h);
    winrt::com_ptr<IWICFormatConverter> converter;
    if (FAILED(factory->CreateFormatConverter(converter.put())) ||
        FAILED(converter->Initialize(frame.get(), GUID_WICPixelFormat32bppPBGRA,
                                     WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom)))
      return false;
    IWICBitmapSource* source = converter.get();
    winrt::com_ptr<IWICBitmapScaler> scaler;
    if (edge > max_side) {
      if (FAILED(factory->CreateBitmapScaler(scaler.put())) ||
          FAILED(scaler->Initialize(source, width, height,
                                    WICBitmapInterpolationModeFant)))
        return false;
      source = scaler.get();
    }
    Bytes bgra(width * height * 4);
    if (FAILED(source->CopyPixels(nullptr, width * 4,
                                  static_cast<UINT>(bgra.size()), bgra.data())))
      return false;
    // EXIF applies to the full image. Rotate only the bounded thumbnail,
    // while reporting the upright original size for document placement.
    const bool transpose = orientation >= 5;
    Pixels result{transpose ? h : w,
                  transpose ? w : h,
                  transpose ? height : width,
                  transpose ? width : height,
                  {}};
    result.rgba.resize(bgra.size());
    const bool reverse_x = orientation == 2 || orientation == 3 ||
                           orientation == 7 || orientation == 8;
    const bool reverse_y = orientation == 3 || orientation == 4 ||
                           orientation == 6 || orientation == 7;
    for (UINT y = 0; y < height; ++y) {
      for (UINT x = 0; x < width; ++x) {
        const auto u = reverse_x ? width - 1 - x : x;
        const auto v = reverse_y ? height - 1 - y : y;
        const auto* from = bgra.data() + 4 * (y * width + x);
        auto* to = result.rgba.data() +
                   4 * (transpose ? u * height + v : v * width + u);
        to[0] = from[2];
        to[1] = from[1];
        to[2] = from[0];
        to[3] = from[3];
      }
    }
    out = std::move(result);
    return true;
  } catch (...) {
    return false;
  }

  static Bytes EncodeBitmap(const Bytes& dib) noexcept try {
    return DibPng(dib);
  } catch (...) {
    return {};
  }

 private:
  struct Picker {
    HWND owner;
    IOleWindow* window;
  };
  static inline thread_local const Prepared* prepared_ = nullptr;
  static inline thread_local const Picker* picker_ = nullptr;
  template <typename T>
  static bool Create(REFCLSID id, winrt::com_ptr<T>& object) {
    return SUCCEEDED(CoCreateInstance(id, nullptr, CLSCTX_INPROC_SERVER,
                                      __uuidof(T), object.put_void()));
  }

  static bool ValidSize(UINT w, UINT h) {
    return w && h && w <= 65535 && h <= 65535 && w <= 40000000 / h;
  }

  static bool Png(View data) {
    constexpr uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10};
    return data.size() >= 33 &&
           std::memcmp(data.data(), signature, sizeof(signature)) == 0 &&
           std::memcmp(data.data() + 8, "\0\0\0\rIHDR", 8) == 0;
  }

  static bool Jpeg(View data) {
    return data.size() >= 4 && data[0] == 0xff && data[1] == 0xd8 &&
           data[data.size() - 2] == 0xff && data.back() == 0xd9;
  }

  static unsigned JpegOrientation(IWICBitmapFrameDecode* frame) {
    winrt::com_ptr<IWICMetadataQueryReader> metadata;
    PROPVARIANT field{};
    unsigned value = 1;
    if (SUCCEEDED(frame->GetMetadataQueryReader(metadata.put())) &&
        SUCCEEDED(
            metadata->GetMetadataByName(L"/app1/ifd/{ushort=274}", &field)) &&
        field.vt == VT_UI2 && field.uiVal >= 1 && field.uiVal <= 8)
      value = field.uiVal;
    PropVariantClear(&field);
    return value;
  }

  // WIC exposes JPEG IFDs but not all Windows versions expose PNG eXIf.
  // Read only the inline SHORT Orientation in the first TIFF directory.
  static unsigned PngOrientation(View exif) {
    if (exif.size() < 8)
      return 1;
    const bool little = !std::memcmp(exif.data(), "II*\0", 4);
    if (!little && std::memcmp(exif.data(), "MM\0*", 4))
      return 1;
    const auto word = [&](size_t at) -> uint32_t {
      return little ? exif[at] + 256u * exif[at + 1]
                    : 256u * exif[at] + exif[at + 1];
    };
    const size_t offset =
        little ? word(4) + (word(6) << 16) : (word(4) << 16) + word(6);
    if (offset < 8 || offset > exif.size() - 2)
      return 1;
    const auto count = word(offset);
    if (count > (exif.size() - offset - 2) / 12)
      return 1;
    for (size_t i = 0; i < count; ++i) {
      const auto at = offset + 2 + i * 12;
      if (word(at) == 274 && word(at + 2) == 3 &&
          word(at + 4) == (little ? 1u : 0u) &&
          word(at + 6) == (little ? 0u : 1u)) {
        const auto value = word(at + 8);
        return value >= 1 && value <= 8 ? value : 1;
      }
    }
    return 1;
  }

  static size_t PngLength(View data, unsigned* orientation = nullptr) {
    if (!Png(data))
      return 0;
    const auto number = [&](size_t at) {
      return uint32_t(data[at]) << 24 | uint32_t(data[at + 1]) << 16 |
             uint32_t(data[at + 2]) << 8 | uint32_t(data[at + 3]);
    };
    if (!ValidSize(number(16), number(20)))
      return 0;
    bool pixels = false;
    for (size_t at = 33; at + 12 <= data.size();) {
      const size_t n = number(at);
      if (n > data.size() - at - 12)
        return 0;
      const auto* type = data.data() + at + 4;
      if (!std::memcmp(type, "IEND", 4))
        return pixels && !n ? at + 12 : 0;
      if (!std::memcmp(type, "IDAT", 4))
        pixels = true;
      if (orientation && !std::memcmp(type, "eXIf", 4))
        *orientation = PngOrientation(data.subspan(at + 8, n));
      at += n + 12;
    }
    return 0;
  }

  static Bytes Snapshot(UINT format) {
    if (!IsClipboardFormatAvailable(format))
      return {};
    const auto global = static_cast<HGLOBAL>(GetClipboardData(format));
    const auto size = global ? GlobalSize(global) : 0;
    if (!size || size > kLimit)
      return {};
    Bytes copy(size);
    const auto* memory = GlobalLock(global);
    if (!memory)
      return {};
    std::memcpy(copy.data(), memory, size);
    GlobalUnlock(global);
    return copy;
  }

  // Accept the common packed BGR and BGRA clipboard layouts. Do not hand
  // external color profile names or arbitrary bitmap formats to a decoder.
  static Bytes DibPng(View bytes) {
    BITMAPINFOHEADER header{};
    if (bytes.size() < sizeof(header))
      return {};
    std::memcpy(&header, bytes.data(), sizeof(header));
    if ((header.biSize != sizeof(header) &&
         header.biSize != sizeof(BITMAPV4HEADER) &&
         header.biSize != sizeof(BITMAPV5HEADER)) ||
        header.biSize > bytes.size() || header.biWidth <= 0 ||
        !header.biHeight || header.biHeight == LONG_MIN ||
        header.biPlanes != 1 || header.biClrUsed ||
        (header.biBitCount != 24 && header.biBitCount != 32) ||
        (header.biCompression != BI_RGB &&
         header.biCompression != BI_BITFIELDS))
      return {};
    const UINT w = header.biWidth;
    const UINT h = header.biHeight < 0 ? -header.biHeight : header.biHeight;
    if (!ValidSize(w, h))
      return {};
    size_t offset = header.biSize;
    bool alpha = false;
    if (header.biCompression == BI_BITFIELDS) {
      if (header.biBitCount != 32)
        return {};
      DWORD masks[4]{};
      const bool short_header = header.biSize == sizeof(header);
      const size_t mask_bytes = short_header ? 12 : 16;
      if (bytes.size() < sizeof(header) + mask_bytes)
        return {};
      std::memcpy(masks, bytes.data() + sizeof(header), mask_bytes);
      if (masks[0] != 0xff0000 || masks[1] != 0xff00 || masks[2] != 0xff ||
          (masks[3] && masks[3] != 0xff000000))
        return {};
      alpha = masks[3] != 0;
      if (short_header)
        offset += mask_bytes;
    }
    const UINT step = header.biBitCount / 8;
    const UINT stride = (w * step + 3) & ~3u;
    if (stride > (bytes.size() - offset) / h)
      return {};

    winrt::com_ptr<IStream> stream;
    winrt::com_ptr<IWICBitmapEncoder> encoder;
    winrt::com_ptr<IWICBitmapFrameEncode> frame;
    GUID format = GUID_WICPixelFormat32bppBGRA;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, stream.put())) ||
        !Create(CLSID_WICPngEncoder, encoder) ||
        FAILED(encoder->Initialize(stream.get(), WICBitmapEncoderNoCache)) ||
        FAILED(encoder->CreateNewFrame(frame.put(), nullptr)) ||
        FAILED(frame->Initialize(nullptr)) || FAILED(frame->SetSize(w, h)) ||
        FAILED(frame->SetPixelFormat(&format)) ||
        format != GUID_WICPixelFormat32bppBGRA)
      return {};
    Bytes row(w * 4);
    for (UINT y = 0; y < h; ++y) {
      const UINT line = header.biHeight < 0 ? y : h - 1 - y;
      const auto* from = bytes.data() + offset + line * stride;
      for (UINT x = 0; x < w; ++x, from += step) {
        std::memcpy(row.data() + 4 * x, from, 3);
        row[4 * x + 3] = alpha ? from[3] : 255;
      }
      if (FAILED(frame->WritePixels(1, w * 4, w * 4, row.data())))
        return {};
    }
    STATSTG stat{};
    if (FAILED(frame->Commit()) || FAILED(encoder->Commit()) ||
        FAILED(stream->Stat(&stat, STATFLAG_NONAME)) || !stat.cbSize.QuadPart ||
        stat.cbSize.QuadPart > kLimit ||
        FAILED(stream->Seek({}, STREAM_SEEK_SET, nullptr)))
      return {};
    Bytes png(stat.cbSize.LowPart);
    ULONG read = 0;
    if (FAILED(stream->Read(png.data(), stat.cbSize.LowPart, &read)) ||
        read != png.size())
      return {};
    return png;
  }
};

}  // namespace aven::winui
#endif  // AVEN_WINDOWS_WINUI_FOLIO_IMAGES_H_
