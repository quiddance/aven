// A dedicated Win32 desktop, synthetic document and keyboard messages only.
// No browser, renderer, clipboard, shared profile or desktop activation.
// Build on macOS for Windows ARM64 with the WinUI SDK + C++/WinRT includes,
// clang-cl /std:c++20 /MT /EHsc /DNOMINMAX /DUNICODE /D_UNICODE
// /D_WIN32_WINNT=0x0A00. Link a console executable with user32, kernel32,
// gdi32, comctl32, ole32, runtimeobject, windowsapp and imm32. Run without
// arguments in the Windows VM. This tests IME cancellation via messages,
// not a physical IME or the renderer, which has separate folio_host coverage.
#include "../WinUI/FolioCanvas.h"

#include <cstdlib>
#include <iostream>
#include <vector>

namespace {
#define REQUIRE(test)                                                   \
  do {                                                                  \
    if (!(test)) {                                                      \
      std::cerr << "Folio canvas failure at " << __LINE__ << ": " #test \
                << " error=" << GetLastError() << std::endl;            \
      std::exit(1);                                                     \
    }                                                                   \
  } while (false)
struct Action {
  uint32_t event;
  double x, y, factor;
};
std::vector<Action> actions;
std::string contents;
double dpi_scale;
int edits, compositions, detachments;
bool available = true, typing;

aven::FolioApi Callbacks() {
  aven::FolioApi api;
  api.open = [](AvenCoreWorkspaceHandle, AvenCoreRegularWindowHandle,
                const char*, int32_t) -> AvenCoreFolio { return nullptr; };
  api.list = [](AvenCoreWorkspaceHandle, AvenCoreRegularWindowHandle) -> char* {
    return nullptr;
  };
  api.info = [](AvenCoreFolio) {
    const std::string json =
        R"({"status":{"text":")" + contents +
        R"(","selection":1,"angle":null},"textFrame":[20,20,100,120,1]})";
    return _strdup(json.c_str());
  };
  api.dispose = [](char* v) { free(v); };
  api.flush = api.close = [](AvenCoreFolio) -> int32_t { return 1; };
  api.rename = [](AvenCoreFolio, const char*) -> uint32_t { return 1; };
  api.edit = [](AvenCoreFolio, uint32_t event, double x, double y,
                double factor, const uint8_t* data,
                intptr_t length) -> uint32_t {
    actions.push_back({event, x, y, factor});
    if (event == FolioInline)
      typing = factor != 0;
    if (event == FolioText) {
      REQUIRE(typing);
      contents.assign(reinterpret_cast<const char*>(data), length);
      ++edits;
      return 2;
    }
    if (event == FolioFormat) {
      REQUIRE(typing && x == 0 && y == 1 && data && length > 0);
      return 2;
    }
    if (event == FolioCommit || event == FolioUndo || event == FolioRedo)
      return 2;
    return (event >= FolioPlaceNote && event <= FolioArrow) ||
                   event == FolioSelect
               ? 3
               : 1;
  };
  api.detach = [](AvenCoreFolio) { ++detachments; };
  api.paint_windows = [](AvenCoreFolio, void*, void*, uint16_t, uint16_t,
                         double scale) -> int32_t {
    dpi_scale = scale;
    return available ? 1 : 0;
  };
  api.input = [](AvenCoreFolio, const size_t* range, const uint8_t* marked,
                 size_t, bool, bool) {
    REQUIRE(typing && range[0] <= range[1] && range[2] <= range[3]);
    if (marked)
      ++compositions;
    return true;
  };
  api.caret = [](AvenCoreFolio, double* rect) {
    rect[0] = rect[1] = 0;
    rect[2] = 1;
    rect[3] = 14;
    return typing;
  };
  api.text_hit = [](AvenCoreFolio, double, double, size_t, size_t* hit) {
    hit[0] = hit[1] = hit[2] = 0;
    return typing;
  };
  return api;
}
}  // namespace

int main() {
  auto name = L"AvenFolioCanvasTest-" + std::to_wstring(GetCurrentProcessId());
  const auto desktop = CreateDesktopW(
      name.c_str(), nullptr, nullptr, 0,
      DESKTOP_CREATEWINDOW | DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS,
      nullptr);
  REQUIRE(desktop && SetThreadDesktop(desktop));
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  const auto parent = CreateWindowExW(
      WS_EX_TOOLWINDOW, L"STATIC", L"Synthetic Folio", WS_POPUP | WS_VISIBLE, 0,
      0, 760, 520, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  REQUIRE(parent);
  aven::winui::FolioCanvas canvas;
  const auto pane = reinterpret_cast<AvenCoreFolio>(&actions);
  bool tab = false;
  unsigned notifications = 0;
  canvas.tab = [&](bool reverse) { tab = !reverse; };
  WPARAM style = 0;
  canvas.toggle_style = [&](WPARAM key) {
    style = key;
    return canvas.Format(0, 1, R"({"bold":true})");
  };
  REQUIRE(!canvas.Attach(parent, {}, pane, {}, {}));
  REQUIRE(canvas.Attach(
      parent, Callbacks(), pane, [&](uint32_t) { ++notifications; },
      [&] { canvas.Detach(); }));
  RECT frame{0, 0, 620, 420};
  REQUIRE(canvas.Place(frame));
  auto child = canvas.window();
  REQUIRE(GetPropW(child, L"Aven.FolioCanvas") == child);
  const auto down = [&] {
    SendMessageW(child, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(120, 80));
  };
  const auto up = [&] {
    SendMessageW(child, WM_LBUTTONUP, 0, MAKELPARAM(154, 125));
  };
  canvas.Tool(FolioPen);
  down();
  REQUIRE(actions.back().event == FolioPen &&
          actions.back().x == 120 / dpi_scale);
  SendMessageW(child, WM_MOUSEMOVE, MK_LBUTTON, MAKELPARAM(130, 100));
  REQUIRE(actions.back().event == FolioMove);
  SendMessageW(child, WM_CANCELMODE, 0, 0);
  up();
  REQUIRE(actions.back().event == FolioCancel && !GetCapture());
  down();
  up();
  REQUIRE(actions.back().event == FolioCommit && canvas.tool() == FolioPen);
  canvas.Tool(FolioEllipse);
  down();
  up();
  REQUIRE(canvas.tool() == FolioSelect);
  REQUIRE(canvas.Invoke(FolioZoom, 1.25));
  REQUIRE(actions.back().event == FolioZoom &&
          actions.back().x == 310 / dpi_scale &&
          actions.back().y == 210 / dpi_scale && actions.back().factor == 1.25);
  const auto before_zoom = notifications;
  SendMessageW(child, WM_MOUSEWHEEL, MAKEWPARAM(0, WHEEL_DELTA),
               MAKELPARAM(150, 90));
  REQUIRE(notifications == before_zoom + 1 &&
          actions.back().event == FolioZoom);
  SendMessageW(child, WM_POINTERDOWN, 1, MAKELPARAM(90, 90));
  SendMessageW(child, WM_POINTERDOWN, 2, MAKELPARAM(140, 90));
  SendMessageW(child, WM_POINTERUPDATE, 2, MAKELPARAM(190, 90));
  REQUIRE(actions.back().event == FolioZoom && actions.back().factor == 2);
  const auto before_release = notifications;
  SendMessageW(child, WM_POINTERUP, 2, MAKELPARAM(190, 90));
  REQUIRE(notifications == before_release + 1);
  canvas.Tool(FolioPlaceText);
  down();
  up();
  const auto editor = FindWindowExW(child, nullptr, L"EDIT", nullptr);
  REQUIRE(editor && GetFocus() == editor && typing);
  SendMessageW(editor, WM_CHAR, 'A', 0);
  REQUIRE(contents == "A" && edits == 1);
  SendMessageW(editor, WM_CHAR, 0xd83c, 0);
  SendMessageW(editor, WM_CHAR, 0xdf75, 0);
  REQUIRE(contents == "A\xF0\x9F\x8D\xB5" && edits == 2 && canvas.Paint());
  SendMessageW(editor, WM_IME_STARTCOMPOSITION, 0, 0);
  REQUIRE(canvas.composing() && canvas.Escape() && typing);
  REQUIRE(!canvas.Format(0, 1, "{}"));
  SendMessageW(editor, EM_REPLACESEL, FALSE,
               reinterpret_cast<LPARAM>(L"transient"));
  SendMessageW(editor, WM_IME_ENDCOMPOSITION, 0, 0);
  REQUIRE(!canvas.composing());
  REQUIRE(contents == "A\xF0\x9F\x8D\xB5" && edits == 2 &&
          GetWindowTextLengthW(editor) == 3);
  // Keep a partial Unicode selection through toolbar focus and style changes.
  SendMessageW(editor, EM_SETSEL, 1, 3);
  SendMessageW(editor, WM_KEYDOWN, VK_SHIFT, 0);
  SetFocus(parent);
  MSG message{};
  while (PeekMessageW(&message, child, WM_APP, 0xbfff, PM_REMOVE))
    DispatchMessageW(&message);
  REQUIRE(canvas.Format(0, 1, R"({"italic":true})"));
  canvas.Focus();
  REQUIRE(GetFocus() == editor && typing);
  REQUIRE(SendMessageW(editor, EM_GETSEL, 0, 0) == MAKELONG(1, 3));
  // This queue belongs to the isolated test thread. Never send OS keystrokes.
  BYTE prior[256]{}, keys[256]{};
  REQUIRE(GetKeyboardState(prior));
  keys[VK_CONTROL] = 0x80;
  REQUIRE(SetKeyboardState(keys));
  SendMessageW(editor, WM_KEYDOWN, VK_OEM_PLUS, 0);
  REQUIRE(actions.back().event == FolioZoom && actions.back().factor == 1.25);
  SendMessageW(editor, WM_KEYDOWN, VK_SUBTRACT, 0);
  REQUIRE(actions.back().event == FolioZoom && actions.back().factor == .8);
  SendMessageW(editor, WM_KEYDOWN, '0', 0);
  REQUIRE(actions.back().event == FolioSetZoom && actions.back().factor == 1);
  SendMessageW(editor, WM_KEYDOWN, 'B', 0);
  REQUIRE(style == 'B');
  keys[VK_SHIFT] = 0x80;
  REQUIRE(SetKeyboardState(keys));
  SendMessageW(editor, WM_KEYDOWN, 'X', 0);
  keys[VK_SHIFT] = 0;
  REQUIRE(SetKeyboardState(keys));
  SendMessageW(editor, WM_KEYDOWN, 'Z', 0);
  REQUIRE(SendMessageW(editor, EM_GETSEL, 0, 0) == MAKELONG(1, 3));
  SendMessageW(editor, WM_KEYDOWN, 'Y', 0);
  REQUIRE(SetKeyboardState(prior));
  REQUIRE(style == 'X' && GetWindowTextLengthW(editor) == 3);
  REQUIRE(SendMessageW(editor, EM_GETSEL, 0, 0) == MAKELONG(1, 3));
  SendMessageW(editor, WM_KEYDOWN, VK_ESCAPE, 0);
  REQUIRE(!typing && !IsWindow(editor) && GetFocus() == child);
  SendMessageW(child, WM_KEYDOWN, VK_TAB, 0);
  REQUIRE(tab);
  canvas.Hide();
  REQUIRE(detachments && !IsWindowVisible(child) && !canvas.Paint());
  available = false;
  REQUIRE(!canvas.Place(frame));
  available = true;
  REQUIRE(canvas.Place(frame));
  canvas.Focus();
  SendMessageW(child, WM_KEYDOWN, VK_ESCAPE, 0);
  REQUIRE(!canvas.window() && !IsWindow(child));
  REQUIRE(DestroyWindow(parent));
  winrt::uninit_apartment();
  std::cout << "Folio canvas drag, cancel, input, Unicode, IME cancel, "
               "styling, retry, "
               "focus and retirement passed"
            << std::endl;
}
