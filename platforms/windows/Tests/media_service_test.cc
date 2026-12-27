#include "../chromium/media_drag.h"
#include "../chromium/media_panel_bridge.h"

#include <cassert>
#include <fstream>
#include <iostream>
#include <iterator>

namespace aven::windows {

std::vector<PrivateMediaExportRecord>& PrivateMediaExportRecords() {
  static auto* const records = new std::vector<PrivateMediaExportRecord>;
  return *records;
}

std::mutex& PrivateMediaExportRecordsMutex() {
  static auto* const mutex = new std::mutex;
  return *mutex;
}

}  // namespace aven::windows

using namespace aven::windows;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;

namespace {

// Real-browser fixture receiver: hold the copied medium after Drop and after
// the source IDataObject dies. No file bytes or private paths leave the medium.
class RetainedMediaDrop final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IDropTarget> {
 public:
  ~RetainedMediaDrop();
  STGMEDIUM medium{};
  void ReleaseMedium() {
    if (medium.tymed)
      ReleaseStgMedium(&medium);
    medium = {};
  }
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data,
                                      DWORD,
                                      POINTL,
                                      DWORD* effect) override {
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    *effect = !medium.tymed && data && SUCCEEDED(data->QueryGetData(&format))
                  ? DROPEFFECT_COPY
                  : DROPEFFECT_NONE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = medium.tymed ? DROPEFFECT_NONE : DROPEFFECT_COPY;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override { return S_OK; }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data,
                                 DWORD,
                                 POINTL,
                                 DWORD* effect) override {
    *effect = DROPEFFECT_NONE;
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    if (!medium.tymed && data && SUCCEEDED(data->GetData(&format, &medium))) {
      if (medium.tymed == TYMED_HGLOBAL && medium.pUnkForRelease &&
          DragQueryFileW(static_cast<HDROP>(medium.hGlobal), 0xffffffff,
                         nullptr, 0) == 1)
        *effect = DROPEFFECT_COPY;
      else
        ReleaseMedium();
    }
    return S_OK;
  }
};

RetainedMediaDrop::~RetainedMediaDrop() {
  ReleaseMedium();
}

LRESULT CALLBACK RetainedMediaWindow(HWND window,
                                     UINT message,
                                     WPARAM wparam,
                                     LPARAM lparam) {
  auto* receiver = reinterpret_cast<RetainedMediaDrop*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  if (message == WM_NCCREATE) {
    receiver = static_cast<RetainedMediaDrop*>(
        reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(receiver));
  }
  if (message == WM_APP)
    return receiver && receiver->medium.tymed &&
           receiver->medium.pUnkForRelease;
  if (message == WM_APP + 1) {
    if (receiver)
      receiver->ReleaseMedium();
    return 1;
  }
  if (message == WM_CLOSE) {
    RevokeDragDrop(window);
    if (receiver)
      receiver->ReleaseMedium();
    DestroyWindow(window);
    return 0;
  }
  if (message == WM_DESTROY) {
    PostQuitMessage(0);
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

int RetainBrowserDrop(std::wstring_view nonce) {
  assert(nonce.size() == 32 &&
         nonce.find_first_not_of(L"0123456789abcdef") == std::wstring::npos);
  assert(SUCCEEDED(OleInitialize(nullptr)));
  const auto receiver = Make<RetainedMediaDrop>();
  WNDCLASSW type{};
  type.hInstance = GetModuleHandleW(nullptr);
  type.lpfnWndProc = RetainedMediaWindow;
  type.lpszClassName = L"AvenOwnedPrivateMediaDrop";
  type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  type.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
  assert(RegisterClassW(&type));
  const auto title = L"Aven retained Media fixture " + std::wstring(nonce);
  const HWND window = CreateWindowExW(
      WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, type.lpszClassName, title.c_str(),
      WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 240, 160, nullptr,
      nullptr, type.hInstance, receiver.Get());
  assert(window && SUCCEEDED(RegisterDragDrop(window, receiver.Get())));
  ShowWindow(window, SW_SHOWNOACTIVATE);
  MSG message{};
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  receiver->ReleaseMedium();
  OleUninitialize();
  return 0;
}

ComPtr<MediaDataObject> Text(std::wstring text) {
  auto object = Make<MediaDataObject>();
  assert(object->Add(CF_UNICODETEXT, text.c_str(),
                     (text.size() + 1) * sizeof(wchar_t)));
  return object;
}

std::vector<uint8_t> DIB(bool v5 = false) {
  BITMAPV5HEADER header{};
  header.bV5Size = v5 ? sizeof(header) : sizeof(BITMAPINFOHEADER);
  header.bV5Width = 2;
  header.bV5Height = 2;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = v5 ? BI_BITFIELDS : BI_RGB;
  header.bV5RedMask = 0x00ff0000;
  header.bV5GreenMask = 0x0000ff00;
  header.bV5BlueMask = 0x000000ff;
  header.bV5AlphaMask = 0xff000000;
  header.bV5CSType = LCS_sRGB;
  std::vector<uint8_t> bytes(header.bV5Size + 16, 255);
  memcpy(bytes.data(), &header, header.bV5Size);
  return bytes;
}

class FailingFormats final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IEnumFORMATETC> {
 public:
  bool first = true;
  HRESULT STDMETHODCALLTYPE Next(ULONG,
                                 FORMATETC* output,
                                 ULONG* count) override {
    *count = 0;
    if (!first)
      return E_FAIL;
    first = false;
    *output = {CF_UNICODETEXT, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    *count = 1;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Skip(ULONG) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE Reset() override {
    first = true;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Clone(IEnumFORMATETC**) override {
    return E_NOTIMPL;
  }
};

// Deliberately returns a valid stream when HGLOBAL was requested.
class WrongMedium final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IDataObject> {
 public:
  CLIPFORMAT format = CF_UNICODETEXT;
  bool failing_enumerator = false;
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC*, STGMEDIUM* output) override {
    *output = {};
    output->tymed = TYMED_ISTREAM;
    return CreateStreamOnHGlobal(nullptr, TRUE, &output->pstm);
  }
  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC*) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD,
                                          IEnumFORMATETC** output) override {
    if (failing_enumerator) {
      *output = Make<FailingFormats>().Detach();
      return S_OK;
    }
    FORMATETC value{format, nullptr, DVASPECT_CONTENT, -1, TYMED_ISTREAM};
    return SHCreateStdEnumFmtEtc(1, &value, output);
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
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*,
                                    DWORD,
                                    IAdviseSink*,
                                    DWORD*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override {
    return E_NOTIMPL;
  }
};

void Write(const std::filesystem::path& path,
           const std::vector<uint8_t>& bytes) {
  std::ofstream output(path, std::ios::binary | std::ios::trunc);
  output.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
  assert(output.good());
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc == 3 && std::wstring_view(argv[1]) == L"--retain-browser-drop")
    return RetainBrowserDrop(argv[2]);
  assert(argc == 4 || argc == 5);
  assert(SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)));
  assert(aven::ParseMediaDragTicket(L"1") == 1);
  assert(aven::ParseMediaDragTicket(L"18446744073709551615") == UINT64_MAX);
  for (const auto ticket : {L"", L"0", L"01", L"-1", L"+1", L" 1", L"1 ", L"1x",
                            L"18446744073709551616", L"184467440737095516150"})
    assert(!aven::ParseMediaDragTicket(ticket));
  {
    // Registry admission compares shared vault identity only; these opaque
    // alias tokens are never dereferenced or treated as mounted-vault proof.
    const auto first_owner = std::make_shared<BYTE>();
    const auto second_owner = std::make_shared<BYTE>();
    const std::shared_ptr<aven::WindowsVault> first(
        first_owner, reinterpret_cast<aven::WindowsVault*>(first_owner.get()));
    const std::shared_ptr<aven::WindowsVault> second(
        second_owner,
        reinterpret_cast<aven::WindowsVault*>(second_owner.get()));
    auto evicted = std::make_shared<PrivateMediaExportSignal>();
    auto foreign = std::make_shared<PrivateMediaExportSignal>();
    RegisterPrivateMediaExport("dummy-private", first, evicted);
    RegisterPrivateMediaExport("dummy-foreign", first, foreign);
    WithdrawPrivateMediaExportRecords("dummy-private", second);
    assert(!evicted->withdrawn && !foreign->withdrawn);
    WithdrawPrivateMediaExportRecords("dummy-private", first);
    assert(evicted->withdrawn && !foreign->withdrawn);
    evicted.reset();
    foreign.reset();
    auto surviving = std::make_shared<PrivateMediaExportSignal>();
    RegisterPrivateMediaExport("dummy-new-session", second, surviving);
    assert(PrivateMediaExportRecords().size() == 1);
    assert(!surviving->withdrawn);
  }
  const auto root = std::filesystem::path(argv[1]);
  assert(root.is_absolute() && !std::filesystem::exists(root));
  std::filesystem::create_directories(root / L"Pictures" / L"Nested");
  const auto provider_directory = AddDllDirectory(argv[3]);
  assert(provider_directory);
  const auto core = LoadLibraryExW(
      argv[2], nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  assert(core);
  const auto policy = reinterpret_cast<MediaClipboardHistory::Policy>(
      GetProcAddress(core, "aven_core_clipboard_temporary_lifetime"));
  assert(policy);

  auto text = Text(L"Ordinary copied paragraph");
  assert(MediaMatches(L"R\u00e9sum\u00e9.PNG", L"resume"));
  assert(MediaMatches(L"\u0424\u041e\u0422\u041e.PNG",
                      L"\u0444\u043e\u0442\u043e"));
  assert(!MediaMatches(L"Notes.PNG", L"video"));
  auto items = ReadMediaClipboard(*text.Get());
  assert(items.size() == 1 && items[0].text == L"Ordinary copied paragraph");
  MediaClipboardHistory history;
  const auto accept = [&](MediaClipboardSnapshot snapshot,
                          const std::string& profile,
                          MediaClipboardPolicy policy, double now) {
    ClassifyMediaClipboard(snapshot, policy);
    history.Accept(std::move(snapshot), profile, now);
  };
  accept({1, items}, "profile-a", policy, 100);
  assert(history.entries.size() == 1 && !history.entries[0].expires);
  const auto first = history.entries[0].token;
  accept({2, items}, "profile-a", policy, 101);
  assert(history.entries.size() == 1 && history.entries[0].token != first);
  auto personal = ReadMediaClipboard(*Text(L"person@example.test").Get());
  accept({3, personal}, "profile-a", policy, 102);
  assert(history.entries[0].title == L"Temporary text" &&
         history.entries[0].expires == 222);
  history.Expire(222);
  assert(history.entries.size() == 1);
  accept({3, personal}, "profile-a", policy, 223);
  assert(history.entries.size() == 1);
  history.Pause(true, 3);
  accept({4, personal}, "profile-a", policy, 224);
  history.Pause(false, 4);
  accept({4, personal}, "profile-a", policy, 225);
  assert(history.entries.size() == 1);
  history.Clear(4);
  accept({4, personal}, "profile-a", policy, 226);
  assert(history.entries.empty());
  accept({5, personal}, "profile-a", nullptr, 227);
  assert(history.entries.size() == 1 && history.entries[0].expires == 347);
  history.Prune({"profile-b"});
  assert(history.entries.empty());
  const auto regular_generation = history.capture_generation;
  history.EnterPrivate(6);
  accept({7, personal}, "profile-a", policy, 228);
  assert(history.entries.empty());
  history.ActivateRegular(nullptr, "profile-a", 8);
  assert(!history.private_active && history.seen == 8 &&
         history.capture_generation > regular_generation);
  // A private copy arriving after its last poll is consumed on return.
  accept({8, personal}, "profile-a", policy, 229);
  assert(history.entries.empty());
  accept({9, personal}, "profile-a", policy, 230);
  assert(history.entries.size() == 1);
  history.Clear(9);
  const auto regular_one = reinterpret_cast<HWND>(uintptr_t{1});
  const auto regular_two = reinterpret_cast<HWND>(uintptr_t{2});
  const auto unmonitored_private = reinterpret_cast<HWND>(uintptr_t{3});
  // The low 32 bits alone cannot distinguish these two window identities.
  const auto second_private = reinterpret_cast<HWND>((uintptr_t{1} << 32) | 3);
  history.AddPrivateBarrier(second_private, 10);
  history.AddPrivateBarrier(unmonitored_private, 10);
  history.ActivateRegular(regular_two, "profile-b", 11);
  assert(history.HasPrivateBarrier() && history.private_active);
  accept({12, personal}, "profile-b", policy, 231);
  assert(history.entries.empty());
  history.ActivateRegular(regular_one, "profile-a", 13);
  assert(history.HasPrivateBarrier() && history.private_active);
  history.RemovePrivateBarrier(unmonitored_private, 14);
  history.ActivateRegular(regular_two, "profile-b", 14);
  assert(history.HasPrivateBarrier() && history.private_active);
  const auto generation = history.capture_generation;
  history.RemovePrivateBarrier(unmonitored_private, 14);
  assert(history.capture_generation == generation);
  accept({15, personal}, "profile-b", policy, 232);
  assert(history.entries.empty());
  history.RemovePrivateBarrier(second_private, 16);
  history.ActivateRegular(regular_two, "profile-b", 16);
  assert(!history.HasPrivateBarrier() && !history.private_active);
  accept({16, personal}, "profile-b", policy, 232);
  assert(history.entries.empty());
  accept({17, personal}, "profile-b", policy, 233);
  assert(history.entries.size() == 1);
  history.Clear(9);
  {
    const auto popup = reinterpret_cast<HWND>(uintptr_t{4});
    assert(MediaForegroundIsPrivate(unmonitored_private, regular_one,
                                    regular_one, unmonitored_private));
    // Popup -> private -> regular: GA_ROOTOWNER alone identifies regular.
    assert(MediaForegroundIsPrivate(popup, unmonitored_private, regular_one,
                                    unmonitored_private));
    history.EnterPrivate(16);
    if (MediaForegroundIsPrivate(popup, unmonitored_private, regular_one,
                                 unmonitored_private))
      history.EnterPrivate(17);
    else
      history.ActivateRegular(regular_one, "profile-a", 17);
    accept({18, personal}, "profile-a", policy, 234);
    assert(history.private_active && history.entries.empty());
    assert(!MediaForegroundIsPrivate(regular_one, nullptr, regular_one,
                                     unmonitored_private));
    history.ActivateRegular(regular_one, "profile-a", 19);
    accept({19, personal}, "profile-a", policy, 235);
    assert(!history.private_active && history.entries.empty());
    accept({20, personal}, "profile-a", policy, 236);
    assert(history.entries.size() == 1);
    history.Clear(20);
  }
  const auto before_relock = history.capture_generation;
  history.ActivateRegular(regular_one, "", 21);
  assert(history.seen == 21 && history.capture_generation > before_relock);
  history.ActivateRegular(regular_one, "profile-a", 23);
  accept({23, personal}, "profile-a", policy, 237);
  assert(history.entries.empty());
  accept({24, personal}, "profile-a", policy, 238);
  assert(history.entries.size() == 1);
  history.Clear(24);
  for (DWORD i = 10; i < 70; ++i) {
    auto entry = items;
    entry[0].text += std::to_wstring(i);
    accept({i, entry}, "profile-a", policy, 300 + i);
  }
  assert(history.entries.size() == 50);
  history.Remove(history.entries[0].token);
  assert(history.entries.size() == 49);

  auto excluded = Text(L"Excluded synthetic text");
  const char marker = 1;
  excluded->Add(static_cast<CLIPFORMAT>(RegisterClipboardFormatW(
                    L"ExcludeClipboardContentFromMonitorProcessing")),
                &marker, 1);
  assert(ReadMediaClipboard(*excluded.Get()).empty());
  auto denied = Text(L"Excluded synthetic text");
  const DWORD no_history = 0;
  denied->Add(static_cast<CLIPFORMAT>(
                  RegisterClipboardFormatW(L"CanIncludeInClipboardHistory")),
              &no_history, sizeof(no_history));
  assert(ReadMediaClipboard(*denied.Get()).empty());
  auto wrong = Make<WrongMedium>();
  assert(ReadMediaClipboard(*wrong.Get()).empty());
  wrong->format = static_cast<CLIPFORMAT>(RegisterClipboardFormatW(
      L"ExcludeClipboardContentFromMonitorProcessing"));
  assert(MediaClipboardExcluded(*wrong.Get()));
  wrong->failing_enumerator = true;
  assert(MediaClipboardExcluded(*wrong.Get()));

  std::vector<uint8_t> png;
  for (const bool v5 : {false, true}) {
    auto object = Make<MediaDataObject>();
    auto dib = DIB(v5);
    object->Add(v5 ? CF_DIBV5 : CF_DIB, dib.data(), dib.size());
    auto images = ReadMediaClipboard(*object.Get());
    assert(images.size() == 1 && !images[0].image.empty());
    png = images[0].image;
    auto* header = reinterpret_cast<BITMAPINFOHEADER*>(dib.data());
    header->biWidth = LONG_MAX;
    assert(MediaDIBBitmap(dib).empty());
    header->biWidth = 2;
    header->biHeight = LONG_MIN;
    assert(MediaDIBBitmap(dib).empty());
    header->biHeight = 2;
    dib.resize(sizeof(BITMAPINFOHEADER));
    assert(MediaDIBBitmap(dib).empty());
  }
  auto oversized_text = Text(std::wstring(262145, L'x'));
  assert(ReadMediaClipboard(*oversized_text.Get()).empty());

  Write(root / L"Pictures" / L"photo.png", png);
  Write(root / L"Pictures" / L"Nested" / L"nested.png", png);
  Write(root / L"Pictures" / L"hidden.png", png);
  assert(SetFileAttributesW((root / L"Pictures" / L"hidden.png").c_str(),
                            FILE_ATTRIBUTE_HIDDEN));
  std::filesystem::create_directory(root / L"Pictures" /
                                    L"Private.photoslibrary");
  Write(root / L"Pictures" / L"Private.photoslibrary" / L"inside.png", png);
  std::atomic_bool canceled = false;
  auto scan = ScanMediaFolders({{root / L"Pictures", L"Pictures"}}, canceled);
  assert(scan.files.size() == 2);
  canceled = true;
  assert(ScanMediaFolders({{root / L"Pictures", L"Pictures"}}, canceled)
             .files.empty());
  auto first_file = scan.files[0];
  auto second_file = scan.files[1];
  first_file.created = 100;
  second_file.created = 200;
  auto merged = MergeMediaFiles({first_file}, {first_file, second_file});
  assert(merged.size() == 2 && merged[0].path == second_file.path &&
         merged[1].path == first_file.path);
  auto file = scan.files[0];
  file.token = NextMediaToken();
  auto exports = std::make_shared<MediaExports>();
  MediaRecord paragraph;
  paragraph.text = L"Copied paragraph";
  auto text_drag = CreateMediaDrag(paragraph, [] { return true; }, exports);
  assert(text_drag);
  const auto pasted_text = ReadMediaClipboard(*text_drag.Get());
  assert(pasted_text.size() == 1 && pasted_text.front().text == paragraph.text);

  auto drag = CreateMediaDrag(file, [] { return true; }, exports);
  assert(drag);
  auto pasted_files = ReadMediaClipboard(*drag.Get());
  assert(pasted_files.size() == 1 && pasted_files[0].identity == file.identity);
  assert(!DeleteFileW(file.path.c_str()));
  drag.Reset();
  const auto old_identity = file.identity;
  assert(DeleteFileW(file.path.c_str()));
  Write(file.path, png);
  auto replacement = InspectDownloadPath(file.path, false);
  assert(replacement.identity != old_identity);
  assert(!CreateMediaDrag(file, [] { return true; }, exports));
  replacement = {};

  std::vector<uint8_t> invalid_drop(sizeof(DROPFILES) + 4);
  auto* drop = reinterpret_cast<DROPFILES*>(invalid_drop.data());
  drop->fWide = TRUE;
  drop->pFiles = sizeof(DROPFILES) + 1;
  assert(MediaDropPaths(invalid_drop).empty());
  drop->pFiles = sizeof(DROPFILES);
  invalid_drop.back() = 1;
  assert(MediaDropPaths(invalid_drop).empty());
  drop->pFiles = MAXDWORD;
  assert(MediaDropPaths(invalid_drop).empty());

  MediaRecord image;
  image.token = NextMediaToken();
  image.image = png;
  image.clipboard = true;
  image.expires = MediaNow() + 120;
  const auto path = exports->Image(image, MediaNow());
  assert(!path.empty() && std::filesystem::exists(path));
  assert(!DeleteFileW(path.c_str()));
  auto image_drag = CreateMediaDrag(image, [] { return true; }, exports);
  assert(image_drag);
  const auto pasted_image = ReadMediaClipboard(*image_drag.Get());
  assert(pasted_image.size() == 1 && pasted_image.front().path == path);
  {
    std::ifstream file_in(path, std::ios::binary);
    const std::vector<uint8_t> received(std::istreambuf_iterator<char>(file_in),
                                        {});
    assert(received == png);
  }
  auto drop_source = Make<MediaDropSource>();
  assert(drop_source->QueryContinueDrag(TRUE, MK_LBUTTON) == DRAGDROP_S_CANCEL);
  drop_source->available = [] { return false; };
  assert(drop_source->QueryContinueDrag(FALSE, 0) == DRAGDROP_S_CANCEL);
  image_drag.Reset();
  exports->Finish(image.token, false);
  assert(!std::filesystem::exists(path));

  assert(exports->Image(image, MediaNow()) == path);
  exports->Finish(image.token, true);
  exports->Finish(image.token, false);
  assert(std::filesystem::exists(path));
  exports->Cleanup({image}, image.expires);
  assert(!std::filesystem::exists(path));

  // Delay cleanup with a real receiver handle. Never reuse or remove a
  // replacement that appeared under the old name before the next sweep.
  assert(exports->Image(image, MediaNow()) == path);
  auto held = InspectDownloadPath(path, false);
  assert(held.state == DownloadFileState::kPresent);
  exports->Finish(image.token, false);
  assert(exports->Image(image, MediaNow()).empty());
  held = {};
  assert(DeleteFileW(path.c_str()));
  Write(path, png);
  exports->Cleanup({}, MediaNow());
  assert(std::filesystem::exists(path));
  assert(DeleteFileW(path.c_str()));
  image.expires = MediaNow() - 1;
  assert(exports->Image(image, MediaNow()).empty());

  const bool mounted_private_fixture = argc == 5;
  const auto private_profile = mounted_private_fixture
                                   ? std::filesystem::path(argv[4])
                                   : root / L"PrivateProfile";
  if (!mounted_private_fixture)
    std::filesystem::create_directory(private_profile);
  const auto private_entries = [&] {
    std::set<std::filesystem::path> names;
    for (const auto& entry :
         std::filesystem::directory_iterator(private_profile))
      names.insert(entry.path());
    return names;
  };
  const auto baseline_private_entries = private_entries();
  const auto admitted_root = [&] {
    InspectedDownloadPath checked;
    const auto raw = CreateFileW(
        private_profile.c_str(), FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
    if (raw != INVALID_HANDLE_VALUE) {
      checked.handles.emplace_back(raw);
      checked.canonical_path = private_profile;
      checked.state = DownloadFileState::kPresent;
    }
    return checked;
  };
  image.expires = MediaNow() + 120;
  {
    PrivateMediaImage denied;
    std::atomic_bool canceled = false;
    assert(!denied.Prepare(
        private_profile, admitted_root(), image, [] { return false; },
        canceled));
    assert(denied.path().empty() && denied.Retire());
    canceled = true;
    assert(!denied.Prepare(
        private_profile, admitted_root(), image, [] { return true; },
        canceled));
    assert(denied.path().empty() && denied.Retire());
    assert(private_entries() == baseline_private_entries);
  }
  if (!mounted_private_fixture) {
    PrivateMediaImage physical;
    std::atomic_bool canceled = false;
    assert(!physical.Prepare(
        private_profile, admitted_root(), image, [] { return true; },
        canceled));
    assert(physical.path().empty() && physical.Retire());
    assert(private_entries() == baseline_private_entries);
  }
  if (mounted_private_fixture) {
    PrivateMediaImage invalidated;
    std::atomic_bool canceled = false;
    unsigned validations = 0;
    assert(!invalidated.Prepare(
        private_profile, admitted_root(), image,
        [&] { return ++validations < 3; }, canceled));
    assert(invalidated.path().empty());
    assert(private_entries() != baseline_private_entries);
    assert(invalidated.Retire());
    assert(private_entries() == baseline_private_entries);
  }
  if (mounted_private_fixture) {
    PrivateMediaImage staging;
    std::atomic_bool canceled = false;
    assert(staging.Prepare(
        private_profile, admitted_root(), image, [] { return true; },
        canceled));
    const auto staged = staging.path();
    assert(staged.parent_path().parent_path() == private_profile);
    assert(std::filesystem::exists(staged));
    auto signal = std::make_shared<PrivateMediaExportSignal>();
    auto prepared = std::make_shared<PreparedPrivateMediaFile>();
    prepared->path = staged;
    prepared->signal = signal;
    auto object = CreateMediaDrag(
        image, [signal] { return !signal->canceled; }, nullptr, prepared);
    assert(object);
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    assert(SUCCEEDED(object->GetData(&format, &medium)) &&
           medium.pUnkForRelease);
    signal->Cancel();
    assert(!signal->CanRetire());
    assert(object->QueryGetData(&format) == E_ACCESSDENIED);
    assert(!CreateMediaDrag(image, [] { return true; }, nullptr, prepared));
    object.Reset();
    prepared.reset();
    assert(!signal->CanRetire());
    ReleaseStgMedium(&medium);
    assert(signal->CanRetire());
    assert(staging.Retire());
    assert(!std::filesystem::exists(staged));
    assert(private_entries() == baseline_private_entries);
  }
  {
    // The prepared original-file route retains consumers without staging or
    // rewriting the original path, including an explicitly external file.
    auto original = second_file;
    original.token = NextMediaToken();
    auto inspected = InspectDownloadPath(original.path, false);
    assert(inspected.state == DownloadFileState::kPresent);
    auto signal = std::make_shared<PrivateMediaExportSignal>();
    auto prepared = std::make_shared<PreparedPrivateMediaFile>();
    prepared->path = inspected.canonical_path;
    prepared->signal = signal;
    auto object = CreateMediaDrag(
        original, [signal] { return !signal->canceled; }, nullptr, prepared);
    assert(object);
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    assert(SUCCEEDED(object->GetData(&format, &medium)) &&
           medium.pUnkForRelease);
    signal->Cancel();
    assert(!signal->CanRetire());
    object.Reset();
    prepared.reset();
    assert(!signal->CanRetire());
    ReleaseStgMedium(&medium);
    assert(signal->CanRetire());
    assert(std::filesystem::exists(original.path));
  }
  {
    // Canceled cached/pending UI views cannot delay shutdown or revive a drag.
    auto signal = std::make_shared<PrivateMediaExportSignal>();
    auto pending_ui = std::make_shared<PreparedPrivateMediaFile>();
    pending_ui->signal = signal;
    pending_ui->path = private_profile / L"never-staged.png";
    signal->Cancel();
    assert(signal->CanRetire());
    assert(!CreateMediaDrag(image, [] { return true; }, nullptr, pending_ui));
  }
  {
    // Ordinary cancellation still waits for the actual copied medium. Only
    // confirmed volume withdrawal allows closing stale handles with it held.
    auto signal = std::make_shared<PrivateMediaExportSignal>();
    auto prepared = std::make_shared<PreparedPrivateMediaFile>();
    prepared->signal = signal;
    prepared->path = second_file.path;
    auto object = CreateMediaDrag(
        second_file, [signal] { return !signal->canceled; }, nullptr, prepared);
    assert(object);
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    assert(SUCCEEDED(object->GetData(&format, &medium)) &&
           medium.pUnkForRelease);
    signal->Cancel();
    assert(!signal->CanRetire());
    signal->ConfirmWithdrawal();
    assert(signal->CanRetire() && signal->withdrawn);
    assert(!PrivateMediaConsumer::Acquire(prepared));
    STGMEDIUM denied{};
    assert(object->GetData(&format, &denied) == E_ACCESSDENIED);
    object.Reset();
    prepared.reset();
    ReleaseStgMedium(&medium);
    assert(signal->CanRetire());
    assert(std::filesystem::exists(second_file.path));
  }
  if (mounted_private_fixture) {
    PrivateMediaImage staging;
    std::atomic_bool canceled = false;
    assert(staging.Prepare(
        private_profile, admitted_root(), image, [] { return true; },
        canceled));
    const auto staged = staging.path();
    DownloadFileHandle reader(
        CreateFileW(staged.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
    assert(reader.get() != INVALID_HANDLE_VALUE);
    assert(!staging.Retire());
    reader.reset();
    const auto moved = staged.parent_path() / L"original-moved.png";
    assert(MoveFileW(staged.c_str(), moved.c_str()));
    Write(staged, png);
    assert(!staging.Retire());
    assert(!staging.Retire());
    assert(std::filesystem::exists(staged) && std::filesystem::exists(moved));
    assert(DeleteFileW(staged.c_str()));
    assert(MoveFileW(moved.c_str(), staged.c_str()));
    const auto unknown = staged.parent_path() / L"unknown.txt";
    Write(unknown, png);
    assert(!staging.Retire());
    assert(std::filesystem::exists(unknown));
    assert(DeleteFileW(unknown.c_str()));
    assert(staging.Retire());
    assert(private_entries() == baseline_private_entries);
  }

  history.Clear(100);
  MediaRecord large;
  large.image.resize(16 * 1024 * 1024, 1);
  for (DWORD i = 101; i < 106; ++i) {
    large.image[0] = static_cast<uint8_t>(i);
    accept({i, {large}}, "profile-a", policy, 500);
  }
  assert(history.entries.size() == 3);

  exports.reset();
  std::filesystem::remove_all(root);
  // Swift/Foundation modules remain loaded for the owning process lifetime.
  assert(RemoveDllDirectory(provider_directory));
  CoUninitialize();
  std::cout << "Protected mounted-profile staging: "
            << (mounted_private_fixture ? "executed"
                                        : "skipped (mount argument required)")
            << "\n";
  std::cout << "Media parser/history/scan/identity/export checks passed\n";
}
