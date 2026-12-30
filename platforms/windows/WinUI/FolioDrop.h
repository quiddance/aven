#ifndef AVEN_WINDOWS_WINUI_FOLIO_DROP_H_
#define AVEN_WINDOWS_WINUI_FOLIO_DROP_H_

#include <windows.h>
#include <commctrl.h>
#include <ole2.h>
#include <shlobj.h>
#include <atomic>
#include <memory>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <functional>
#include <string>
#include <utility>
#include <vector>

#pragma comment(lib, "ole32.lib")

namespace aven::winui {

// Chromium raises its whole child viewport on page activation, including
// the blank tile beneath a native Folio. Keep the viewport below the clipped
// island so OLE, pointer input and painting all see the same sibling order.
// No C++ owner pointer crosses the window procedure.
class FolioPageOrder {
 public:
  FolioPageOrder() = default;
  FolioPageOrder(const FolioPageOrder&) = delete;
  FolioPageOrder& operator=(const FolioPageOrder&) = delete;
  ~FolioPageOrder() { Clear(); }

  void Clear() {
    if (const auto old = std::exchange(page_, nullptr))
      RemoveWindowSubclass(old, Position, reinterpret_cast<UINT_PTR>(this));
  }

  bool Place(HWND page, HWND island) {
    if (!page || !island || page == island || !GetParent(page) ||
        GetParent(page) != GetParent(island) ||
        GetWindowThreadProcessId(page, nullptr) != GetCurrentThreadId() ||
        GetWindowThreadProcessId(island, nullptr) != GetCurrentThreadId())
      return false;
    if (page != page_)
      Clear();
    if (!SetWindowSubclass(page, Position, reinterpret_cast<UINT_PTR>(this),
                           reinterpret_cast<DWORD_PTR>(island)))
      return false;
    page_ = page;
    for (auto above = GetWindow(page, GW_HWNDPREV); above;
         above = GetWindow(above, GW_HWNDPREV)) {
      if (above == island)
        return true;
    }
    return SetWindowPos(page, island, 0, 0, 0, 0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }

 private:
  static LRESULT CALLBACK Position(HWND page,
                                   UINT msg,
                                   WPARAM key,
                                   LPARAM value,
                                   UINT_PTR id,
                                   DWORD_PTR ref) {
    if (msg == WM_WINDOWPOSCHANGING && value) {
      auto* pos = reinterpret_cast<WINDOWPOS*>(value);
      const auto island = reinterpret_cast<HWND>(ref);
      if (!(pos->flags & SWP_NOZORDER) && pos->hwndInsertAfter == HWND_TOP &&
          GetParent(page) && GetParent(page) == GetParent(island))
        pos->hwndInsertAfter = island;
    }
    if (msg == WM_NCDESTROY)
      RemoveWindowSubclass(page, Position, id);
    return DefSubclassProc(page, msg, key, value);
  }

  HWND page_ = nullptr;
};

// OLE targets the native canvas child, not the enclosing XAML or page.
// Snapshot only the supplied drop medium. All URL and file access decisions,
// image decoding and document edits stay with the caller.
class FolioDrop {
 public:
  struct Payload {
    std::vector<uint8_t> image;
    std::wstring path;
    std::wstring url;
    IDataObject* source = nullptr;  // Borrowed only during accept().
  };

 private:
  using Ready = std::function<bool()>;
  using Highlight = std::function<void(bool)>;
  using Accept = std::function<bool(Payload, POINT)>;

  static FORMATETC Format(UINT type, LONG index = -1) {
    return {static_cast<CLIPFORMAT>(type), nullptr, DVASPECT_CONTENT, index,
            TYMED_HGLOBAL};
  }

  static bool Offers(IDataObject* data, UINT type, LONG index = -1) {
    auto format = Format(type, index);
    return type && data->QueryGetData(&format) == S_OK;
  }

  // Do not retain IDataObject, its memory or its release owner for decoding.
  // No streams, paths to virtual files, shell expansion or clipboard reads.
  class Medium {
   public:
    Medium(IDataObject* data, UINT type, size_t limit, LONG index = -1) {
      auto format = Format(type, index);
      if (!type || data->GetData(&format, &storage_) != S_OK) {
        storage_ = {};
        return;
      }
      if (storage_.tymed != TYMED_HGLOBAL || !storage_.hGlobal)
        return;
      size_ = GlobalSize(storage_.hGlobal);
      if (size_ && size_ <= limit)
        bytes_ = static_cast<const uint8_t*>(GlobalLock(storage_.hGlobal));
    }
    Medium(const Medium&) = delete;
    Medium& operator=(const Medium&) = delete;
    ~Medium() {
      if (bytes_)
        GlobalUnlock(storage_.hGlobal);
      if (storage_.tymed)
        ReleaseStgMedium(&storage_);
    }

    std::vector<uint8_t> Image() const {
      return bytes_ ? std::vector<uint8_t>(bytes_, bytes_ + size_)
                    : std::vector<uint8_t>();
    }

    // One terminated UTF-16 string, with a second terminator for DROPFILES.
    std::wstring Text(bool file = false) const {
      if (!bytes_)
        return {};
      size_t offset = 0;
      if (file) {
        DROPFILES header{};
        if (size_ < sizeof(header))
          return {};
        std::memcpy(&header, bytes_, sizeof(header));
        offset = header.pFiles;
        if (!header.fWide || offset < sizeof(header) || offset >= size_ ||
            offset % sizeof(wchar_t))
          return {};
      }
      const auto* begin = reinterpret_cast<const wchar_t*>(bytes_ + offset);
      const auto* end = begin + (size_ - offset) / sizeof(wchar_t);
      const auto* stop = std::find(begin, end, L'\0');
      if (stop == end || stop == begin ||
          (file && (stop + 1 == end || stop[1])))
        return {};
      return {begin, stop};
    }

    bool SingleImage() const {
      FILEGROUPDESCRIPTORW group{};
      if (!bytes_ || size_ < sizeof(group))
        return false;
      std::memcpy(&group, bytes_, sizeof(group));
      const auto& file = group.fgd[0];
      if (group.cItems != 1 || file.dwFlags != FD_LINKUI ||
          !std::wmemchr(file.cFileName, 0, MAX_PATH))
        return false;
      const auto* suffix = std::wcsrchr(file.cFileName, L'.');
      return suffix &&
             (!_wcsicmp(suffix, L".png") || !_wcsicmp(suffix, L".jpg") ||
              !_wcsicmp(suffix, L".jpeg"));
    }

   private:
    STGMEDIUM storage_{};
    const uint8_t* bytes_ = nullptr;
    size_t size_ = 0;
  };

  struct Formats {
    bool links;
    const UINT png = RegisterClipboardFormatW(L"PNG");
    const UINT url = RegisterClipboardFormatW(L"UniformResourceLocatorW");
    const UINT renderer =
        RegisterClipboardFormatW(L"chromium/x-renderer-taint");
    const UINT descriptor = RegisterClipboardFormatW(CFSTR_FILEDESCRIPTORW);
    const UINT contents = RegisterClipboardFormatW(CFSTR_FILECONTENTS);

    bool Supported(IDataObject* data) const {
      return Offers(data, png) ||
             (links && (Offers(data, url) || Offers(data, CF_UNICODETEXT))) ||
             (Offers(data, renderer)
                  ? Offers(data, descriptor) && Offers(data, contents, 0)
                  : Offers(data, CF_HDROP));
    }

    static bool Immediate(IDataObject* data) {
      IDataObjectAsyncCapability* async = nullptr;
      BOOL pending = TRUE;
      // Chromium exposes this interface only for asynchronous transfers.
      const auto status = data->QueryInterface(IID_PPV_ARGS(&async));
      if (status != S_OK || !async)
        return status == E_NOINTERFACE;
      const bool immediate = async->GetAsyncMode(&pending) == S_OK && !pending;
      async->Release();
      return immediate;
    }

    Payload Read(IDataObject* data) const {
      constexpr size_t image_limit = 32 * 1024 * 1024;
      constexpr size_t text_limit = 4112 * sizeof(wchar_t);
      Payload item;
      item.source = data;
      if (Offers(data, png))
        item.image = Medium(data, png, image_limit).Image();
      if (!item.image.empty())
        return item;

      // Chromium 159 OSExchangeDataProviderWin offers an in-memory image
      // and also synthesizes .url shortcuts. Never ask for a shortcut,
      // asynchronous download, renderer path or generic file promise.
      // The renderer format is a hint, never proof of the source pane.
      const bool web = Offers(data, renderer);
      if (web && Offers(data, descriptor) && Offers(data, contents, 0)) {
        if (Immediate(data) &&
            Medium(data, descriptor, sizeof(FILEGROUPDESCRIPTORW) + 16)
                .SingleImage())
          item.image = Medium(data, contents, image_limit, 0).Image();
      }
      if (!item.image.empty())
        return item;
      if (links && Offers(data, url))
        item.url = Medium(data, url, text_limit).Text();
      if (!web && item.url.empty() && Offers(data, CF_HDROP) && Immediate(data))
        item.path =
            Medium(data, CF_HDROP, 65536 + sizeof(DROPFILES) + 16).Text(true);
      if (links && item.path.empty() && item.url.empty() &&
          Offers(data, CF_UNICODETEXT))
        item.url = Medium(data, CF_UNICODETEXT, text_limit).Text();
      return item;
    }
  };

  struct ReleaseTarget {
    void operator()(IDropTarget* value) const { value->Release(); }
  };
  class Target final : public IDropTarget {
   public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
      if (!out)
        return E_POINTER;
      *out = nullptr;
      if (id != __uuidof(IDropTarget) && id != __uuidof(IUnknown))
        return E_NOINTERFACE;
      *out = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
    ULONG STDMETHODCALLTYPE Release() override {
      auto refs = --refs_;
      if (!refs)
        delete this;
      return refs;
    }

    std::unique_ptr<Target, ReleaseTarget> Retain() {
      AddRef();
      return std::unique_ptr<Target, ReleaseTarget>(this);
    }

    Target(HWND window,
           Ready ready,
           Highlight highlight,
           Accept accept,
           bool links)
        : window_(window),
          ready_(std::move(ready)),
          highlight_(std::move(highlight)),
          accept_(std::move(accept)),
          formats_{links} {}

    void Retire() {
      const auto window = std::exchange(window_, nullptr);
      ++serial_;
      offered_ = false;
      RevokeDragDrop(window);
      Show(false);
    }

    HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data,
                                        DWORD,
                                        POINTL point,
                                        DWORD* effect) override {
      if (!effect)
        return E_POINTER;
      const auto keep = Retain();
      const auto serial = ++serial_;
      offered_ = false;
      const bool supported = window_ && data && formats_.Supported(data);
      if (serial != serial_) {
        *effect = DROPEFFECT_NONE;
        return S_OK;
      }
      offered_ = supported;
      return DragOver(0, point, effect);
    }

    HRESULT STDMETHODCALLTYPE DragOver(DWORD,
                                       POINTL point,
                                       DWORD* effect) override try {
      if (!effect)
        return E_POINTER;
      const auto keep = Retain();
      const auto serial = serial_;
      POINT at{};
      const bool copy =
          std::exchange(*effect, DROPEFFECT_NONE) & DROPEFFECT_COPY;
      const bool on = copy && offered_ && ReadyAt(point, at);
      if (serial == serial_)
        Show(on);
      if (on && serial == serial_)
        *effect = DROPEFFECT_COPY;
      return S_OK;
    } catch (...) {
      return E_FAIL;
    }

    HRESULT STDMETHODCALLTYPE DragLeave() override {
      const auto keep = Retain();
      ++serial_;
      offered_ = false;
      Show(false);
      return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Drop(IDataObject* data,
                                   DWORD,
                                   POINTL point,
                                   DWORD* effect) override try {
      if (!effect)
        return E_POINTER;
      const auto keep = Retain();
      const auto serial = ++serial_;
      const bool offered = std::exchange(offered_, false);
      const bool copy =
          std::exchange(*effect, DROPEFFECT_NONE) & DROPEFFECT_COPY;
      Show(false);
      POINT at{};
      if (!copy || !data || !offered || serial != serial_ ||
          !ReadyAt(point, at) || serial != serial_)
        return S_OK;
      auto payload = formats_.Read(data);
      // GetData and medium release may pump a detach, a lock or a new drag.
      POINT current{};
      if ((!payload.image.empty() || !payload.url.empty() ||
           !payload.path.empty()) &&
          serial == serial_ && ReadyAt(point, current) && serial == serial_ &&
          current.x == at.x && current.y == at.y &&
          accept_(std::move(payload), at))
        *effect = DROPEFFECT_COPY;
      return S_OK;
    } catch (...) {
      return E_FAIL;
    }

   private:
    bool ReadyAt(POINTL point, POINT& at) const {
      at = {point.x, point.y};
      RECT bounds{};
      return window_ && ready_() && window_ && ScreenToClient(window_, &at) &&
             GetClientRect(window_, &bounds) && PtInRect(&bounds, at);
    }

    void Show(bool on) noexcept try {
      if (std::exchange(highlighted_, on) != on)
        highlight_(on);
    } catch (...) {
      highlighted_ = false;
    }

    std::atomic<ULONG> refs_{1};
    HWND window_;
    const Ready ready_;
    const Highlight highlight_;
    const Accept accept_;
    const Formats formats_;
    uint64_t serial_ = 0;
    bool offered_ = false;
    bool highlighted_ = false;
  };

 public:
  FolioDrop() = default;
  FolioDrop(const FolioDrop&) = delete;
  FolioDrop& operator=(const FolioDrop&) = delete;
  ~FolioDrop() { Detach(); }

  // Borrowed interface. OLE and the canvas each hold a registration reference.
  IDropTarget* Attach(HWND window,
                      Ready ready,
                      Highlight highlight,
                      Accept accept,
                      bool links = true) {
    if (target_ || !window || !ready || !highlight || !accept ||
        GetWindowThreadProcessId(window, nullptr) != GetCurrentThreadId())
      return nullptr;
    std::unique_ptr<Target, ReleaseTarget> target(
        new Target(window, std::move(ready), std::move(highlight),
                   std::move(accept), links));
    if (!target || FAILED(OleInitialize(nullptr)))
      return nullptr;
    if (FAILED(RegisterDragDrop(window, target.get()))) {
      OleUninitialize();
      return nullptr;
    }
    target_ = std::move(target);
    return target_.get();
  }

  void Detach() {
    if (auto target = std::move(target_)) {
      target->Retire();
      OleUninitialize();
    }
  }

 private:
  std::unique_ptr<Target, ReleaseTarget> target_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_DROP_H_
