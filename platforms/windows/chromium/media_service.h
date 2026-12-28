#ifndef AVEN_WINDOWS_CHROMIUM_MEDIA_SERVICE_H_
#define AVEN_WINDOWS_CHROMIUM_MEDIA_SERVICE_H_

#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>

// The SDK macro conflicts with Chromium base::StrCat.
#undef StrCat
#include <wincodec.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <atomic>
#include <array>
#include <bit>
#include <span>
#include <chrono>
#include <filesystem>
#include <functional>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "download_file.h"
#include "media_scan.h"

#if defined(UNSAFE_BUFFERS_BUILD)
#include "base/compiler_specific.h"
#endif

namespace aven::windows {

inline double MediaNow() {
  return std::chrono::duration<double>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

inline std::string MediaUTF8(std::wstring_view text) {
  if (text.empty())
    return {};
  const int count = WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()),
      nullptr, 0, nullptr, nullptr);
  if (!count)
    return {};
  std::string result(count, '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(),
                      static_cast<int>(text.size()), result.data(), count,
                      nullptr, nullptr);
  return result;
}

inline bool MediaMatches(std::wstring_view text, std::wstring_view query) {
  if (query.empty())
    return true;
  if (text.empty())
    return false;
  return FindNLSStringEx(LOCALE_NAME_USER_DEFAULT,
                         FIND_FROMSTART | NORM_IGNORECASE | NORM_IGNORENONSPACE,
                         text.data(), static_cast<int>(text.size()),
                         query.data(), static_cast<int>(query.size()), nullptr,
                         nullptr, nullptr, 0) >= 0;
}

inline bool MediaForegroundIsPrivate(HWND foreground,
                                     HWND owner,
                                     HWND root_owner,
                                     HWND private_window) {
  return private_window &&
         (foreground == private_window || owner == private_window ||
          root_owner == private_window);
}

// Fail closed if the optional Core classifier is missing or invalid.
inline constexpr double kUnclassifiedClipboardLifetime = 120;

struct MediaRecord {
  uint64_t token = 0;
  std::wstring title, source, kind;
  std::filesystem::path path;
  std::string identity, profile;
  std::wstring text;
  std::vector<uint8_t> image;
  double created = 0, expires = 0;
  double temporary_lifetime = kUnclassifiedClipboardLifetime;
  bool clipboard = false;

  size_t cost() const {
    return !image.empty()  ? image.size()
           : !text.empty() ? MediaUTF8(text).size()
                           : 1024;
  }
  bool SameContent(const MediaRecord& other) const {
    return profile == other.profile && text == other.text &&
           image == other.image && path == other.path &&
           identity == other.identity;
  }
};

static inline uint64_t NextMediaToken() {
  static std::atomic_uint64_t sequence = 0;
  return ++sequence;
}

inline std::wstring MediaKind(const std::filesystem::path& path) {
  PERCEIVED type = PERCEIVED_TYPE_UNSPECIFIED;
  PERCEIVEDFLAG flags = 0;
  if (FAILED(AssocGetPerceivedType(path.extension().c_str(), &type, &flags,
                                   nullptr)))
    return L"file";
  return type == PERCEIVED_TYPE_IMAGE   ? L"image"
         : type == PERCEIVED_TYPE_VIDEO ? L"video"
         : type == PERCEIVED_TYPE_AUDIO ? L"audio"
                                        : L"file";
}

struct MediaScanResult {
  std::vector<MediaRecord> files;
  std::wstring notice;
};

inline std::vector<std::pair<std::filesystem::path, std::wstring>>
MediaKnownFolders() {
  std::vector<std::pair<std::filesystem::path, std::wstring>> roots;
  const std::pair<const KNOWNFOLDERID*, const wchar_t*> folders[] = {
      {&FOLDERID_Pictures, L"Pictures"},
      {&FOLDERID_Videos, L"Videos"},
      {&FOLDERID_Music, L"Music"}};
  for (const auto& [id, name] : folders) {
    wchar_t* path = nullptr;
    if (SUCCEEDED(
            SHGetKnownFolderPath(*id, KF_FLAG_DONT_VERIFY, nullptr, &path)) &&
        path)
      roots.emplace_back(path, name);
    else
      roots.emplace_back(std::filesystem::path(), name);
    CoTaskMemFree(path);
  }
  return roots;
}

inline MediaScanResult ScanMediaFolders(
    const std::vector<std::pair<std::filesystem::path, std::wstring>>& roots,
    const std::atomic_bool& canceled) {
  MediaScanResult result;
  const auto report = [&](const std::wstring& message) {
    if (!result.notice.empty())
      result.notice += L" ";
    result.notice += message;
  };
  AvenMediaScanBudget budget{};
  std::set<std::wstring> paths;
  for (const auto& [root, source] : roots) {
    if (canceled || budget.entries_limited)
      break;
    bool unavailable = root.empty();
    bool readable = false;
    std::vector<std::filesystem::path> pending;
    if (!root.empty())
      pending.push_back(root);
    while (!pending.empty() && !budget.entries_limited && !canceled) {
      const auto directory = std::move(pending.back());
      pending.pop_back();
      // Ancestors stay locked while enumerating, preventing junction races.
      const auto checked = InspectDownloadPath(directory, true);
      if (checked.state != DownloadFileState::kPresent) {
        unavailable = true;
        continue;
      }
      WIN32_FIND_DATAW data{};
      const HANDLE search =
          FindFirstFileW((checked.canonical_path / L"*").c_str(), &data);
      if (search == INVALID_HANDLE_VALUE) {
        if (GetLastError() != ERROR_FILE_NOT_FOUND)
          unavailable = true;
        continue;
      }
      readable = true;
      do {
        if (canceled)
          break;
        const std::wstring_view name(data.cFileName);
        if (name == L"." || name == L"..")
          continue;
        if (!AvenMediaScanVisit(&budget))
          break;
        if (data.dwFileAttributes &
            (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM |
             FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE))
          continue;
        const auto path = directory / name;
        if (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
          auto extension = path.extension().native();
          std::transform(extension.begin(), extension.end(), extension.begin(),
                         [](wchar_t ch) { return towlower(ch); });
          if (extension != L".photoslibrary" && extension != L".photolibrary" &&
              extension != L".app" && extension != L".bundle")
            pending.push_back(path);
          continue;
        }
        const auto kind = MediaKind(path);
        if (kind == L"file")
          continue;
        auto file = InspectDownloadPath(path, false);
        if (file.state != DownloadFileState::kPresent) {
          if (file.state == DownloadFileState::kUnverified)
            unavailable = true;
          continue;
        }
        auto key = file.canonical_path.native();
        std::transform(key.begin(), key.end(), key.begin(),
                       [](wchar_t ch) { return towlower(ch); });
        if (!paths.insert(key).second)
          continue;
        FILE_BASIC_INFO basic{};
        if (!GetFileInformationByHandleEx(file.handles.back().get(),
                                          FileBasicInfo, &basic,
                                          sizeof(basic))) {
          unavailable = true;
          continue;
        }
        MediaRecord item;
        item.title = path.filename();
        item.source = source;
        item.kind = kind;
        item.path = file.canonical_path;
        item.identity = std::move(file.identity);
        item.created =
            basic.LastWriteTime.QuadPart / 10000000.0 - 11644473600.0;
        result.files.push_back(std::move(item));
      } while (FindNextFileW(search, &data));
      if (GetLastError() != ERROR_NO_MORE_FILES && !budget.entries_limited &&
          !canceled)
        unavailable = true;
      FindClose(search);
    }
    if (unavailable) {
      report((readable ? L"Couldn’t read some items in " : L"Couldn’t read ") +
             source + L".");
    }
  }
  if (canceled)
    return {};
  if (budget.entries_limited)
    report(L"Folder scan stopped after 50,000 entries.");
  std::ranges::sort(result.files, [](const auto& a, const auto& b) {
    return a.created == b.created ? a.path < b.path : a.created > b.created;
  });
  result.files.resize(AvenMediaScanRetain(&budget, result.files.size()));
  if (budget.files_limited)
    report(L"Showing the 2,000 most recent files found in these folders.");
  return result;
}

inline std::vector<MediaRecord> MergeMediaFiles(
    const std::vector<MediaRecord>& downloads,
    const std::vector<MediaRecord>& files) {
  std::vector<MediaRecord> result;
  std::set<std::wstring> paths;
  for (const auto* source : {&downloads, &files}) {
    for (const auto& item : *source) {
      auto key = item.path.native();
      std::transform(key.begin(), key.end(), key.begin(),
                     [](wchar_t ch) { return towlower(ch); });
      if (paths.insert(key).second)
        result.push_back(item);
    }
  }
  std::ranges::sort(result, [](const auto& a, const auto& b) {
    return a.created == b.created ? a.path < b.path : a.created > b.created;
  });
  return result;
}

class MediaMedium {
 public:
  ~MediaMedium() {
    if (value.tymed)
      ReleaseStgMedium(&value);
  }
  STGMEDIUM value{};
};

inline bool ReadMediaFormat(IDataObject& object,
                            CLIPFORMAT format,
                            DWORD medium,
                            MediaMedium& output) {
  FORMATETC request{format, nullptr, DVASPECT_CONTENT, -1, medium};
  return SUCCEEDED(object.GetData(&request, &output.value)) &&
         output.value.tymed == medium &&
         (output.value.tymed != TYMED_HGLOBAL || output.value.hGlobal) &&
         (output.value.tymed != TYMED_GDI || output.value.hBitmap);
}

inline std::vector<uint8_t> MediaGlobalBytes(HGLOBAL data, size_t limit) {
  const auto size = GlobalSize(data);
  if (!size || size > limit)
    return {};
  const auto* bytes = static_cast<const uint8_t*>(GlobalLock(data));
  if (!bytes)
    return {};
  // SAFETY: GlobalSize bounds the locked allocation; the same bounded size
  // was checked against limit before constructing this read-only view.
#if defined(UNSAFE_BUFFERS_BUILD)
  const auto memory = UNSAFE_BUFFERS(std::span(bytes, size));
#else
  const auto memory = std::span(bytes, size);
#endif
  std::vector<uint8_t> result(memory.begin(), memory.end());
  GlobalUnlock(data);
  return result;
}

inline bool MediaClipboardExcluded(IDataObject& object) {
  std::set<CLIPFORMAT> present;
  Microsoft::WRL::ComPtr<IEnumFORMATETC> formats;
  if (FAILED(object.EnumFormatEtc(DATADIR_GET, &formats)) || !formats)
    return true;
  size_t count = 0;
  while (true) {
    FORMATETC format{};
    ULONG fetched = 0;
    const HRESULT status = formats->Next(1, &format, &fetched);
    if (status == S_FALSE && fetched == 0)
      break;
    if (status != S_OK || fetched != 1) {
      CoTaskMemFree(format.ptd);
      return true;
    }
    present.insert(format.cfFormat);
    CoTaskMemFree(format.ptd);
    if (++count > 256)
      return true;
  }
  for (const auto* name :
       {L"ExcludeClipboardContentFromMonitorProcessing",
        L"org.nspasteboard.ConcealedType", L"org.nspasteboard.TransientType",
        L"org.nspasteboard.AutoGeneratedType", L"com.agilebits.onepassword"}) {
    if (present.contains(
            static_cast<CLIPFORMAT>(RegisterClipboardFormatW(name))))
      return true;
  }
  const auto history = static_cast<CLIPFORMAT>(
      RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"));
  if (present.contains(history)) {
    MediaMedium excluded;
    if (!ReadMediaFormat(object, history, TYMED_HGLOBAL, excluded))
      return true;
    const auto bytes = MediaGlobalBytes(excluded.value.hGlobal, sizeof(DWORD));
    std::array<uint8_t, sizeof(DWORD)> value{};
    if (bytes.size() != value.size())
      return true;
    std::ranges::copy(bytes, value.begin());
    const auto allowed = std::bit_cast<DWORD>(value);
    if (allowed != 1)
      return true;
  }
  return false;
}

inline std::vector<std::filesystem::path> MediaDropPaths(
    const std::vector<uint8_t>& bytes) {
  std::vector<std::filesystem::path> paths;
  std::array<uint8_t, sizeof(DROPFILES)> header_bytes{};
  if (bytes.size() < header_bytes.size())
    return paths;
  std::copy_n(bytes.begin(), header_bytes.size(), header_bytes.begin());
  const auto header = std::bit_cast<DROPFILES>(header_bytes);
  if (header.pFiles < sizeof(header) || header.pFiles >= bytes.size() ||
      (header.fWide && (header.pFiles % sizeof(wchar_t) ||
                        (bytes.size() - header.pFiles) % sizeof(wchar_t))))
    return paths;
  const auto append = [&](auto chars) {
    size_t start = 0;
    while (start < chars.size()) {
      const auto remaining = chars.subspan(start);
      const auto end = std::ranges::find(remaining, 0);
      if (end == remaining.end())
        return false;
      const size_t length = std::distance(remaining.begin(), end);
      if (!length)
        return start > 0 || (chars.size() > 1 && chars[1] == 0);
      if (length >= 32768)
        return false;
      if (paths.size() < 20) {
        std::wstring path;
        if constexpr (sizeof(typename decltype(chars)::value_type) ==
                      sizeof(wchar_t)) {
          path.assign(remaining.begin(), end);
        } else {
          const std::string value(remaining.begin(), end);
          const int required =
              MultiByteToWideChar(CP_ACP, 0, value.data(),
                                  static_cast<int>(value.size()), nullptr, 0);
          if (!required)
            return false;
          path.resize(required);
          MultiByteToWideChar(CP_ACP, 0, value.data(),
                              static_cast<int>(value.size()), path.data(),
                              required);
        }
        if (MediaUTF8(path).empty())
          return false;
        paths.emplace_back(std::move(path));
      }
      start += length + 1;
    }
    return false;
  };
  const auto names = std::span(bytes).subspan(header.pFiles);
  bool valid = false;
  if (header.fWide) {
    std::wstring wide(names.size() / sizeof(wchar_t), L'\0');
    std::ranges::transform(
        names, std::as_writable_bytes(std::span(wide)).begin(),
        [](uint8_t value) { return static_cast<std::byte>(value); });
    valid = append(std::span(wide));
  } else {
    valid = append(names);
  }
  if (!valid)
    paths.clear();
  return paths;
}

inline bool MediaImageSize(IWICBitmapSource& image) {
  UINT width = 0, height = 0;
  return SUCCEEDED(image.GetSize(&width, &height)) && width && height &&
         width <= 16000000 / height;
}

inline std::vector<uint8_t> EncodeMediaPNG(IWICImagingFactory& factory,
                                           IWICBitmapSource& image) {
  Microsoft::WRL::ComPtr<IStream> stream;
  Microsoft::WRL::ComPtr<IWICBitmapEncoder> encoder;
  Microsoft::WRL::ComPtr<IWICBitmapFrameEncode> frame;
  UINT width = 0, height = 0;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (!MediaImageSize(image) || FAILED(image.GetSize(&width, &height)) ||
      FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(
          factory.CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(width, height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(frame->WriteSource(&image, nullptr)) || FAILED(frame->Commit()) ||
      FAILED(encoder->Commit()))
    return {};
  HGLOBAL global = nullptr;
  if (FAILED(GetHGlobalFromStream(stream.Get(), &global)))
    return {};
  return MediaGlobalBytes(global, 16 * 1024 * 1024);
}

inline std::vector<uint8_t> DecodeMediaImage(IWICImagingFactory& factory,
                                             std::vector<uint8_t> bytes,
                                             bool preserve_png) {
  Microsoft::WRL::ComPtr<IWICStream> stream;
  Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
  Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
  GUID container{};
  if (bytes.empty() || FAILED(factory.CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(bytes.data(),
                                          static_cast<DWORD>(bytes.size()))) ||
      FAILED(factory.CreateDecoderFromStream(
          stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) ||
      FAILED(decoder->GetFrame(0, &frame)) || !MediaImageSize(*frame.Get()))
    return {};
  if (preserve_png && SUCCEEDED(decoder->GetContainerFormat(&container)) &&
      container == GUID_ContainerFormatPng)
    return bytes;
  return EncodeMediaPNG(factory, *frame.Get());
}

inline std::vector<uint8_t> MediaDIBBitmap(std::vector<uint8_t> dib) {
  std::array<uint8_t, sizeof(BITMAPINFOHEADER)> info_bytes{};
  if (dib.size() < info_bytes.size())
    return {};
  std::copy_n(dib.begin(), info_bytes.size(), info_bytes.begin());
  const auto info = std::bit_cast<BITMAPINFOHEADER>(info_bytes);
  if (info.biSize < sizeof(info) || info.biSize > dib.size() ||
      info.biWidth <= 0 || !info.biHeight || info.biHeight == LONG_MIN ||
      info.biPlanes != 1 ||
      (info.biBitCount != 1 && info.biBitCount != 4 && info.biBitCount != 8 &&
       info.biBitCount != 16 && info.biBitCount != 24 &&
       info.biBitCount != 32) ||
      (info.biCompression != BI_RGB && info.biCompression != BI_BITFIELDS))
    return {};
  const uint64_t height = info.biHeight < 0 ? -info.biHeight : info.biHeight;
  if (static_cast<uint64_t>(info.biWidth) > 16000000 / height)
    return {};
  uint64_t colors = info.biClrUsed;
  if (info.biBitCount <= 8) {
    if (colors > (1u << info.biBitCount))
      return {};
    if (!colors)
      colors = 1u << info.biBitCount;
  } else if (colors > 256) {
    return {};
  }
  const uint64_t masks =
      info.biSize == sizeof(info) && info.biCompression == BI_BITFIELDS ? 12
                                                                        : 0;
  const uint64_t offset = info.biSize + colors * sizeof(RGBQUAD) + masks;
  const uint64_t stride =
      ((static_cast<uint64_t>(info.biWidth) * info.biBitCount + 31) / 32) * 4;
  if (offset > dib.size() || stride * height > dib.size() - offset)
    return {};
  BITMAPFILEHEADER header{};
  header.bfType = 0x4d42;
  header.bfSize = static_cast<DWORD>(sizeof(header) + dib.size());
  header.bfOffBits = static_cast<DWORD>(sizeof(header) + offset);
  std::vector<uint8_t> bitmap(sizeof(header) + dib.size());
  const auto header_bytes =
      std::bit_cast<std::array<uint8_t, sizeof(header)>>(header);
  std::ranges::copy(header_bytes, bitmap.begin());
  std::ranges::copy(dib, bitmap.begin() + sizeof(header));
  return bitmap;
}

inline std::vector<uint8_t> ReadMediaImage(IDataObject& object) {
  Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))))
    return {};
  MediaMedium png;
  if (ReadMediaFormat(object,
                      static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"PNG")),
                      TYMED_HGLOBAL, png)) {
    auto bytes = DecodeMediaImage(
        *factory.Get(), MediaGlobalBytes(png.value.hGlobal, 16 * 1024 * 1024),
        true);
    if (!bytes.empty())
      return bytes;
  }
  for (const auto format : {CF_DIBV5, CF_DIB}) {
    MediaMedium dib;
    if (!ReadMediaFormat(object, static_cast<CLIPFORMAT>(format), TYMED_HGLOBAL,
                         dib))
      continue;
    auto bytes =
        MediaDIBBitmap(MediaGlobalBytes(dib.value.hGlobal, 16 * 1024 * 1024));
    auto image = DecodeMediaImage(*factory.Get(), std::move(bytes), false);
    if (!image.empty())
      return image;
  }
  MediaMedium bitmap;
  if (!ReadMediaFormat(object, CF_BITMAP, TYMED_GDI, bitmap))
    return {};
  BITMAP info{};
  if (!GetObjectW(bitmap.value.hBitmap, sizeof(info), &info) ||
      info.bmWidth <= 0 || info.bmHeight <= 0 ||
      info.bmWidth > 16000000 / info.bmHeight || info.bmWidthBytes <= 0 ||
      static_cast<uint64_t>(info.bmWidthBytes) * info.bmHeight >
          16 * 1024 * 1024)
    return {};
  Microsoft::WRL::ComPtr<IWICBitmap> image;
  if (FAILED(factory->CreateBitmapFromHBITMAP(bitmap.value.hBitmap, nullptr,
                                              WICBitmapIgnoreAlpha, &image)))
    return {};
  return EncodeMediaPNG(*factory.Get(), *image.Get());
}

// The same intake boundary accepts synthetic IDataObjects in isolated tests.
inline std::vector<MediaRecord> ReadMediaClipboard(IDataObject& object) {
  std::vector<MediaRecord> result;
  if (MediaClipboardExcluded(object))
    return result;
  MediaMedium files;
  if (ReadMediaFormat(object, CF_HDROP, TYMED_HGLOBAL, files)) {
    const auto paths = MediaDropPaths(MediaGlobalBytes(
        files.value.hGlobal, 20 * 32768 * sizeof(wchar_t) + sizeof(DROPFILES)));
    for (const auto& path : paths) {
      auto file = InspectDownloadPath(path, false);
      if (file.state != DownloadFileState::kPresent)
        continue;
      MediaRecord item;
      item.path = file.canonical_path;
      item.identity = std::move(file.identity);
      item.title = item.path.filename();
      item.kind = MediaKind(item.path);
      result.push_back(std::move(item));
    }
    return result;
  }
  auto image = ReadMediaImage(object);
  if (!image.empty()) {
    MediaRecord item;
    item.title = L"Copied image";
    item.kind = L"image";
    item.image = std::move(image);
    result.push_back(std::move(item));
    return result;
  }
  MediaMedium text;
  if (!ReadMediaFormat(object, CF_UNICODETEXT, TYMED_HGLOBAL, text))
    return result;
  const auto bytes = MediaGlobalBytes(text.value.hGlobal, 524290);
  if (bytes.empty() || bytes.size() % sizeof(wchar_t))
    return result;
  std::wstring chars(bytes.size() / sizeof(wchar_t), L'\0');
  std::ranges::transform(
      bytes, std::as_writable_bytes(std::span(chars)).begin(),
      [](uint8_t value) { return static_cast<std::byte>(value); });
  const auto end = std::ranges::find(chars, L'\0');
  if (end == chars.begin() || end == chars.end())
    return result;
  MediaRecord item;
  item.text.assign(chars.begin(), end);
  const auto utf8 = MediaUTF8(item.text);
  if (utf8.empty() || utf8.size() > 262144)
    return result;
  item.kind = L"text";
  result.push_back(std::move(item));
  return result;
}

using MediaClipboardPolicy = double (*)(const char*, uint64_t);

struct MediaClipboardSnapshot {
  DWORD sequence = 0;
  std::vector<MediaRecord> items;
  double captured_at = 0;
};

inline void ClassifyMediaClipboard(MediaClipboardSnapshot& snapshot,
                                   MediaClipboardPolicy policy) {
  for (auto& item : snapshot.items) {
    const auto text = MediaUTF8(item.text.empty() ? item.title : item.text);
    // shortcut: unpackaged Windows cannot use supported Windows.Media.Ocr;
    // images retain the shared conservative expiry until packaging changes.
    const double lifetime =
        policy ? policy(item.image.empty() ? text.c_str() : nullptr,
                        item.image.empty() ? text.size() : 0)
               : kUnclassifiedClipboardLifetime;
    const bool classified =
        lifetime == 0 && item.image.empty() && !text.empty();
    const bool temporary =
        lifetime > 0 && lifetime <= kUnclassifiedClipboardLifetime;
    item.temporary_lifetime =
        classified || temporary ? lifetime : kUnclassifiedClipboardLifetime;
  }
}

inline MediaClipboardSnapshot CaptureMediaClipboard(DWORD expected) {
  MediaClipboardSnapshot result;
  result.sequence = GetClipboardSequenceNumber();
  result.captured_at = MediaNow();
  Microsoft::WRL::ComPtr<IDataObject> object;
  if (result.sequence && result.sequence == expected &&
      SUCCEEDED(OleGetClipboard(&object)) && object &&
      GetClipboardSequenceNumber() == expected)
    result.items = ReadMediaClipboard(*object.Get());
  if (GetClipboardSequenceNumber() != result.sequence)
    result.items.clear();
  return result;
}

class MediaClipboardHistory {
 public:
  using Policy = MediaClipboardPolicy;
  std::vector<MediaRecord> entries;
  bool paused = false;
  DWORD seen = 0;
  uint64_t revision = 0;
  HWND active_owner = nullptr;
  std::string active_profile;
  bool private_active = false, reading = false;
  uint64_t capture_generation = 0;
  // Use the full opaque window handle as the identity.
  std::set<UINT_PTR> private_barriers;

  bool HasPrivateBarrier() const { return !private_barriers.empty(); }
  void AddPrivateBarrier(HWND owner, DWORD sequence) {
    private_barriers.insert(reinterpret_cast<UINT_PTR>(owner));
    EnterPrivate(sequence);
  }
  void RemovePrivateBarrier(HWND owner, DWORD sequence) {
    if (private_barriers.erase(reinterpret_cast<UINT_PTR>(owner))) {
      seen = sequence;
      ++capture_generation;
    }
  }

  void EnterPrivate(DWORD sequence) {
    seen = sequence;
    ++capture_generation;
    private_active = true;
  }
  void ActivateRegular(HWND owner, std::string profile, DWORD sequence) {
    if (!seen || private_active || HasPrivateBarrier() ||
        active_owner != owner || active_profile != profile) {
      seen = sequence;
      ++capture_generation;
    }
    active_owner = owner;
    active_profile = std::move(profile);
    private_active = HasPrivateBarrier();
  }

  bool CanRead(HWND owner, DWORD sequence) const {
    return owner && active_owner == owner && !active_profile.empty() &&
           !paused && !private_active && !HasPrivateBarrier() && seen &&
           sequence && sequence != seen;
  }

  double NextExpiry() const {
    double next = 0;
    for (const auto& item : entries) {
      if (item.expires && (!next || item.expires < next))
        next = item.expires;
    }
    return next;
  }

  bool Expire(double now) {
    const auto count = entries.size();
    std::erase_if(entries, [now](const auto& item) {
      return item.expires && item.expires <= now;
    });
    if (entries.size() != count)
      ++revision;
    return entries.size() != count;
  }
  void Pause(bool value, DWORD sequence) {
    if (paused == value)
      return;
    paused = value;
    seen = sequence;
    ++capture_generation;
    ++revision;
  }
  void Clear(DWORD sequence) {
    entries.clear();
    seen = sequence;
    ++capture_generation;
    ++revision;
  }
  void Remove(uint64_t token) {
    std::erase_if(entries,
                  [token](const auto& item) { return item.token == token; });
    ++capture_generation;
    ++revision;
  }
  void Prune(const std::set<std::string>& accessible) {
    // Observe revocation even if this owner had no rows. Reacquiring the
    // profile must establish a fresh sequence before a read can start.
    if (!active_profile.empty() && !accessible.contains(active_profile)) {
      active_profile.clear();
      ++capture_generation;
    }
    const auto count = entries.size();
    std::erase_if(entries, [&](const auto& item) {
      return !accessible.contains(item.profile);
    });
    if (entries.size() != count)
      ++revision;
  }
  void Accept(MediaClipboardSnapshot snapshot,
              const std::string& profile,
              double now) {
    Expire(now);
    if (!snapshot.sequence || snapshot.sequence == seen)
      return;
    seen = snapshot.sequence;
    if (paused || private_active || HasPrivateBarrier() || profile.empty())
      return;
    for (auto& item : snapshot.items) {
      item.profile = profile;
      item.clipboard = true;
      item.source = L"Clipboard";
      const double captured_at =
          snapshot.captured_at > 0 && snapshot.captured_at <= now
              ? snapshot.captured_at
              : now;
      item.created = captured_at;
      item.expires = item.temporary_lifetime == 0
                         ? 0
                         : captured_at + item.temporary_lifetime;
      if (item.expires && item.expires <= now)
        continue;
      if (!item.text.empty())
        item.title =
            item.expires ? L"Temporary text" : item.text.substr(0, 160);
      item.token = NextMediaToken();
      std::erase_if(entries,
                    [&](const auto& old) { return old.SameContent(item); });
      entries.insert(entries.begin(), std::move(item));
    }
    size_t bytes = 0, count = 0;
    for (const auto& item : entries) {
      bytes += item.cost();
      if (++count > 50 || bytes > 48 * 1024 * 1024) {
        entries.resize(count - 1);
        break;
      }
    }
    ++revision;
  }
};

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_CHROMIUM_MEDIA_SERVICE_H_
