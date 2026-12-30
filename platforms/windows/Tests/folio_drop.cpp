// Build on macOS with Windows ARM64 clang-cl /std:c++20 /MT /EHsc
// /DNOMINMAX /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00. Link a console
// executable with user32, kernel32, comctl32 and ole32. No clipboard, browser,
// input injection or file reads. Deliver synthetic OLE calls on a private
// desktop.
#include "../WinUI/FolioDrop.h"

#include <wrl/client.h>
#include <cstdlib>
#include <iostream>
#include <map>

namespace {
using aven::winui::FolioDrop;

#define REQUIRE(test)                                              \
  do {                                                             \
    if (!(test)) {                                                 \
      std::cerr << "Folio drop failure " << __LINE__ << ": " #test \
                << " error=" << GetLastError() << std::endl;       \
      std::exit(1);                                                \
    }                                                              \
  } while (false)

// The source exposes the same memory formats as a Chromium 159 image drag.
// Observe which representations the target actually requests.
struct Source final : IDataObject, IDataObjectAsyncCapability {
  std::map<UINT, std::vector<uint8_t>> offered;
  std::vector<UINT> reads;
  std::function<void()> during_read;
  bool async = false;
  ULONG refs = 1;

  template <class T>
  void Add(UINT type, const T& value) {
    auto& bytes = offered[type];
    bytes.resize(sizeof(value));
    std::memcpy(bytes.data(), &value, sizeof(value));
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** object) override {
    *object = nullptr;
    if (id == __uuidof(IUnknown) || id == __uuidof(IDataObject))
      *object = static_cast<IDataObject*>(this);
    if (async && id == __uuidof(IDataObjectAsyncCapability))
      *object = static_cast<IDataObjectAsyncCapability*>(this);
    if (!*object)
      return E_NOINTERFACE;
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
  ULONG STDMETHODCALLTYPE Release() override { return --refs; }
  HRESULT STDMETHODCALLTYPE GetAsyncMode(BOOL* flag) override {
    *flag = async;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE SetAsyncMode(BOOL) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE StartOperation(IBindCtx*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE EndOperation(HRESULT, IBindCtx*, DWORD) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE InOperation(BOOL*) override { return E_NOTIMPL; }

  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC* format) override {
    REQUIRE(format && format->tymed == TYMED_HGLOBAL &&
            format->dwAspect == DVASPECT_CONTENT);
    REQUIRE(format->lindex ==
            (format->cfFormat == RegisterClipboardFormatW(CFSTR_FILECONTENTS)
                 ? 0
                 : -1));
    return offered.contains(format->cfFormat) ? S_OK : DV_E_FORMATETC;
  }
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC* format,
                                    STGMEDIUM* out) override {
    REQUIRE(QueryGetData(format) == S_OK);
    const auto& bytes = offered.at(format->cfFormat);
    reads.push_back(format->cfFormat);
    if (during_read)
      during_read();
    *out = {};
    out->tymed = TYMED_HGLOBAL;
    out->hGlobal = GlobalAlloc(GHND, bytes.size());
    REQUIRE(out->hGlobal);
    auto* memory = GlobalLock(out->hGlobal);
    REQUIRE(memory);
    std::memcpy(memory, bytes.data(), bytes.size());
    GlobalUnlock(out->hGlobal);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC*, STGMEDIUM*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC*,
                                                  FORMATETC*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC*, STGMEDIUM*, BOOL) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD, IEnumFORMATETC**) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*,
                                    DWORD,
                                    IAdviseSink*,
                                    DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
};

void Exercise(HWND child) {
  FolioDrop drop;
  Source data;
  bool highlight = false, ready = true, allow = true;
  int inserted = 0;
  FolioDrop::Payload item;
  auto accept = [&](FolioDrop::Payload payload, POINT at) {
    REQUIRE(ready && !highlight && at.x == 32 && at.y == 16);
    REQUIRE(payload.source == &data);
    if (!allow)
      return false;
    ++inserted;
    payload.source = nullptr;
    item = std::move(payload);
    return true;
  };
  Microsoft::WRL::ComPtr<IDropTarget> target = drop.Attach(
      child, [&] { return ready; }, [&](bool active) { highlight = active; },
      accept);
  REQUIRE(target);
  POINT pt{32, 16};
  REQUIRE(ClientToScreen(child, &pt));
  const POINTL point{pt.x, pt.y};
  const auto enter = [&](DWORD mask = DROPEFFECT_COPY) {
    data.reads.clear();
    REQUIRE(target->DragEnter(&data, 0, point, &mask) == S_OK);
    REQUIRE(data.reads.empty() && highlight == (mask == DROPEFFECT_COPY));
    return mask;
  };
  const auto deliver = [&](bool ok) {
    REQUIRE(enter() == DROPEFFECT_COPY);
    const auto before = inserted;
    DWORD mask = DROPEFFECT_COPY | DROPEFFECT_MOVE;
    REQUIRE(target->Drop(&data, 0, point, &mask) == S_OK);
    REQUIRE(!highlight && mask == (ok ? DROPEFFECT_COPY : DROPEFFECT_NONE) &&
            inserted == before + int(ok) && data.refs == 1);
  };

  REQUIRE(!enter());
  data.Add(CF_UNICODETEXT, L"https://text.example/");
  REQUIRE(!enter(DROPEFFECT_MOVE));
  REQUIRE(enter() == DROPEFFECT_COPY);
  DWORD effect = DROPEFFECT_COPY;
  REQUIRE(target->DragOver(0, {point.x - 64, point.y}, &effect) == S_OK &&
          !effect && !highlight);
  effect = DROPEFFECT_COPY;
  REQUIRE(target->DragOver(0, point, &effect) == S_OK && effect && highlight);
  REQUIRE(target->DragLeave() == S_OK && !highlight && data.reads.empty());
  effect = DROPEFFECT_COPY;
  REQUIRE(target->Drop(&data, 0, point, &effect) == S_OK && !effect &&
          data.reads.empty() && !inserted);
  ready = false;
  REQUIRE(!enter());
  ready = true;
  allow = false;
  deliver(false);
  allow = true;
  deliver(true);
  REQUIRE(item.url == L"https://text.example/");

  const auto url = RegisterClipboardFormatW(L"UniformResourceLocatorW");
  const auto png = RegisterClipboardFormatW(L"PNG");
  const auto descriptor = RegisterClipboardFormatW(CFSTR_FILEDESCRIPTORW);
  const auto contents = RegisterClipboardFormatW(CFSTR_FILECONTENTS);
  const auto renderer = RegisterClipboardFormatW(L"chromium/x-renderer-taint");
  data.Add(url, L"https://original.example/?keep=yes");
  data.Add(png, "raw");
  deliver(true);
  REQUIRE(!item.image.empty() && item.image.front() == 'r' &&
          item.url.empty() && data.reads == std::vector<UINT>{png});
  data.offered.erase(png);
  data.Add(renderer, "web");
  data.Add(contents, "pixels");
  FILEGROUPDESCRIPTORW group{};
  group.cItems = 1;
  group.fgd[0].dwFlags = FD_LINKUI;
  wcscpy_s(group.fgd[0].cFileName, L"image.JPEG");
  data.Add(descriptor, group);
  deliver(true);
  REQUIRE(!item.image.empty() && item.image.front() == 'p' &&
          data.reads == (std::vector<UINT>{descriptor, contents}));
  data.async = true;
  deliver(true);
  REQUIRE(item.url == L"https://original.example/?keep=yes" &&
          data.reads == std::vector<UINT>{url});
  data.async = false;
  wcscpy_s(group.fgd[0].cFileName, L"shortcut.url");
  data.Add(descriptor, group);
  deliver(true);
  REQUIRE(item.image.empty() &&
          data.reads == (std::vector<UINT>{descriptor, url}));

  struct File {
    DROPFILES header{sizeof(DROPFILES), {}, FALSE, TRUE};
    wchar_t path[64] = L"C:\\test.png";
  } file;
  data.offered.clear();
  data.Add(CF_HDROP, file);
  data.Add(renderer, "web");
  REQUIRE(!enter());
  data.offered.erase(renderer);
  data.async = true;
  deliver(false);
  REQUIRE(data.reads.empty());
  data.async = false;
  data.Add(CF_UNICODETEXT, L"file");
  deliver(true);
  REQUIRE(item.path == file.path);
  data.offered.erase(CF_UNICODETEXT);
  file.path[wcslen(file.path) + 1] = L'B';
  data.Add(CF_HDROP, file);
  deliver(false);
  file.header.pFiles = MAXDWORD;
  data.Add(CF_HDROP, file);
  deliver(false);

  data.offered.clear();
  data.offered[CF_UNICODETEXT].assign(64, 'x');
  deliver(false);
  data.offered[CF_UNICODETEXT].assign(65536, 'x');
  deliver(false);
  data.Add(CF_UNICODETEXT, L"https://example.invalid/");
  data.during_read = [&] { ready = false; };
  deliver(false);
  ready = true;
  data.during_read = [&] { drop.Detach(); };
  deliver(false);
  REQUIRE(!enter());
  drop.Detach();
  REQUIRE(drop.Attach(child, [] { return true; }, [](bool) {}, accept));
  drop.Detach();
}
}  // namespace

int main() {
  const auto name = L"AvenFolioDrop-" + std::to_wstring(GetCurrentProcessId());
  const auto desktop = CreateDesktopW(
      name.c_str(), nullptr, nullptr, 0,
      DESKTOP_CREATEWINDOW | DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS,
      nullptr);
  REQUIRE(desktop && SetThreadDesktop(desktop));
  REQUIRE(SUCCEEDED(OleInitialize(nullptr)));
  const auto parent = CreateWindowExW(
      WS_EX_TOOLWINDOW, L"STATIC", L"Synthetic page", WS_POPUP, 0, 0, 640, 480,
      nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  REQUIRE(parent);
  const auto child =
      CreateWindowExW(0, L"STATIC", L"Synthetic Folio", WS_CHILD, 320, 32, 320,
                      448, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
  REQUIRE(child);
  Exercise(child);

  // Chromium activates a page by raising the entire viewport. A native
  // Folio occupies part of that same rectangle, above the clipped island.
  const auto page =
      CreateWindowExW(0, L"STATIC", L"Viewport", WS_CHILD, 0, 0, 640, 480,
                      parent, nullptr, GetModuleHandleW(nullptr), nullptr);
  REQUIRE(page);
  aven::winui::FolioPageOrder order;
  REQUIRE(order.Place(page, child));
  REQUIRE(GetTopWindow(parent) == child);
  const auto raise = [&] {
    REQUIRE(SetWindowPos(page, HWND_TOP, 0, 0, 0, 0,
                         SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE));
  };
  raise();
  REQUIRE(GetTopWindow(parent) == child);
  order.Clear();
  raise();
  REQUIRE(GetTopWindow(parent) == page);
  REQUIRE(order.Place(page, child));
  REQUIRE(DestroyWindow(page));
  order.Clear();
  REQUIRE(DestroyWindow(parent));
  OleUninitialize();
  std::cout << "Folio OLE drop checks passed\n";
}
