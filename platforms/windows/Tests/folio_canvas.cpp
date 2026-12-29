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
bool link_selected, previewing;
bool moving_objects, refuse_copy, transforming, recognize;
unsigned multiple;
unsigned objects = 1, connect_result = 1, info_reads;

aven::FolioApi Callbacks() {
  aven::FolioApi api;
  api.open = [](AvenCoreWorkspaceHandle, AvenCoreRegularWindowHandle,
                const char*, int32_t) -> AvenCoreFolio { return nullptr; };
  api.list = [](AvenCoreWorkspaceHandle, AvenCoreRegularWindowHandle) -> char* {
    return nullptr;
  };
  api.info = [](AvenCoreFolio) {
    ++info_reads;
    const std::string json =
        R"({"status":{"count":)" + std::to_string(objects) + R"(,"multiple":)" +
        std::to_string(multiple) + R"(,"movingObjects":)" +
        (moving_objects ? "true" : "false") + R"(,"link":)" +
        (link_selected ? "{}" : "null") + R"(,"canUndo":true,"text":")" +
        contents +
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
    if (event == FolioSelect && factor != 0)
      return 1;  // Ctrl-click toggles without starting a drag.
    if (event == FolioClearSelection)
      multiple = 0;
    if (event == FolioBeginTransform)
      return transforming ? 3 : 1;
    if (event == FolioBeginCopy)
      return refuse_copy ? 1 : 3;
    if (event == FolioRecognize || event == FolioMorph)
      return recognize ? 3 : 1;
    if (event == FolioConnect) {
      link_selected = connect_result == 2 || connect_result == 4;
      return connect_result;
    }
    if (event == FolioConnectionPreview || event == FolioConnectionStyle) {
      REQUIRE(link_selected && y == 1 && x == 0);
      if (data && std::string_view(reinterpret_cast<const char*>(data),
                                   length) == "invalid")
        return 0;
      previewing = event == FolioConnectionPreview && length != 0;
      return event == FolioConnectionPreview ? 1 : 2;
    }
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

void CopyDrag(aven::winui::FolioCanvas& canvas) {
  const auto child = canvas.window();
  const auto send = [child](UINT event, int x) {
    SendMessageW(child, event, event == WM_LBUTTONUP ? 0 : MK_LBUTTON,
                 MAKELPARAM(x, 80));
  };
  BYTE prior[256]{}, keys[256]{};
  REQUIRE(GetKeyboardState(prior));
  const auto alt_down = [&] {
    keys[VK_MENU] = 0x80;
    REQUIRE(SetKeyboardState(keys));
    send(WM_LBUTTONDOWN, 100);
    keys[VK_MENU] = 0;
    REQUIRE(SetKeyboardState(keys));
  };
  moving_objects = true;
  const int threshold = static_cast<int>(std::ceil(3 * dpi_scale));
  alt_down();
  const auto click = actions.size();
  send(WM_LBUTTONUP, 100 + threshold - 1);
  REQUIRE(actions.size() == click + 1 && actions.back().event == FolioCommit);

  // Releasing Alt before moving must not turn a copy into an ordinary move.
  // Mouse-up can supply the first coordinate across the threshold.
  alt_down();
  const auto copy = actions.size();
  send(WM_MOUSEMOVE, 100 + threshold - 1);
  REQUIRE(actions.size() == copy);
  send(WM_LBUTTONUP, 100 + threshold);
  REQUIRE(actions.size() == copy + 3 && actions[copy].event == FolioBeginCopy &&
          actions[copy].x == 100 / dpi_scale &&
          actions[copy].y == 80 / dpi_scale &&
          actions[copy + 1].event == FolioMove &&
          actions[copy + 1].x == (100 + threshold) / dpi_scale &&
          actions.back().event == FolioCommit && !GetCapture());
  alt_down();
  const auto drag = actions.size();
  send(WM_MOUSEMOVE, 170);
  send(WM_MOUSEMOVE, 210);
  REQUIRE(actions.size() == drag + 3 && actions[drag].event == FolioBeginCopy &&
          actions.back().event == FolioMove);
  REQUIRE(canvas.Escape());
  send(WM_LBUTTONUP, 210);
  REQUIRE(actions.back().event == FolioCancel && !GetCapture());
  refuse_copy = true;
  alt_down();
  send(WM_LBUTTONUP, 200);
  REQUIRE(actions[actions.size() - 2].event == FolioBeginCopy &&
          actions.back().event == FolioCancel && !GetCapture());
  refuse_copy = false;

  transforming = true;
  alt_down();
  send(WM_LBUTTONUP, 200);
  REQUIRE(actions[actions.size() - 2].event == FolioMoveTransform);
  transforming = false;
  moving_objects = false;
  alt_down();  // Empty canvas starts a marquee, even with Alt.
  const auto marquee = actions.size();
  send(WM_LBUTTONUP, 200);
  REQUIRE(actions.size() == marquee + 2 && actions[marquee].event == FolioMove);
  keys[VK_CONTROL] = 0x80;
  REQUIRE(SetKeyboardState(keys));
  send(WM_LBUTTONDOWN, 120);
  send(WM_LBUTTONUP, 120);
  REQUIRE(SetKeyboardState(prior));
  REQUIRE(actions.back().event == FolioSelect && actions.back().factor == 1 &&
          !GetCapture());
  multiple = 2;
  REQUIRE(canvas.Escape() && actions.back().event == FolioClearSelection &&
          !canvas.Escape());
}

// Pull only this canvas's timers. Keep an already queued timer to prove that
// a retired hold cannot change the next stroke or an in-progress pinch.
MSG NextTimer(HWND child) {
  MSG message{};
  const auto start = GetTickCount64();
  while (!PeekMessageW(&message, child, WM_TIMER, WM_TIMER, PM_REMOVE)) {
    REQUIRE(GetTickCount64() - start < 4000);
    MsgWaitForMultipleObjectsEx(0, nullptr, 50, QS_TIMER, MWMO_INPUTAVAILABLE);
  }
  return message;
}

void Pencil(aven::winui::FolioCanvas& canvas) {
  const auto child = canvas.window();
  const auto send = [child](UINT event, int x) {
    SendMessageW(child, event, event == WM_LBUTTONUP ? 0 : MK_LBUTTON,
                 MAKELPARAM(x, 80));
  };
  const auto stroke = [&] {
    canvas.Tool(FolioPen);
    send(WM_LBUTTONDOWN, 100);
    send(WM_MOUSEMOVE, 180);
    REQUIRE(canvas.manipulating() && actions.back().event == FolioMove);
    const auto samples = actions.size();
    SendMessageW(child, WM_MOUSEMOVE, 0, MAKELPARAM(10, 30));
    REQUIRE(actions.size() == samples);
  };
  const auto tick = [child] {
    const auto message = NextTimer(child);
    DispatchMessageW(&message);
  };
  stroke();
  tick();
  REQUIRE(actions.back().event == FolioRecognize);
  send(WM_LBUTTONUP, 180);
  REQUIRE(canvas.tool() == FolioPen && actions.back().event == FolioCommit);

  recognize = true;
  stroke();
  const auto stale = NextTimer(child);
  const int radius = static_cast<int>(std::floor(4 * dpi_scale));
  send(WM_MOUSEMOVE, 180 + radius);
  send(WM_MOUSEMOVE, 181 + radius);
  const auto resumed = actions.size();
  DispatchMessageW(&stale);
  REQUIRE(actions.size() == resumed && actions.back().event == FolioMove);
  tick();
  REQUIRE(actions[resumed].event == FolioRecognize);
  const auto preview = actions.size();
  send(WM_MOUSEMOVE, 182 + radius);
  REQUIRE(actions.size() == preview);  // Ignore jitter over the fitted shape.
  send(WM_MOUSEMOVE, 300);
  REQUIRE(actions.back().event == FolioMove);
  send(WM_LBUTTONUP, 300);
  REQUIRE(actions.back().event == FolioCommit && canvas.tool() == FolioPen);

  stroke();
  tick();
  const auto release = actions.size();
  send(WM_LBUTTONUP, 181);
  REQUIRE(canvas.tool() == FolioSelect && actions.size() == release + 1 &&
          actions.back().event == FolioCommit);
  stroke();
  tick();
  BOOL animate = FALSE;
  if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0) &&
      animate) {
    REQUIRE(actions.back().event == FolioMorph && actions.back().factor == 0);
    const auto start = GetTickCount64();
    while (actions.back().factor < 1) {
      const auto prior = actions.back().factor;
      tick();
      REQUIRE(actions.back().event == FolioMorph &&
              actions.back().factor >= prior && actions.back().factor <= 1 &&
              GetTickCount64() - start < 4000);
    }
  } else {
    REQUIRE(actions.back().event == FolioRecognize);
  }
  REQUIRE(canvas.Escape() && actions.back().event == FolioCancel &&
          canvas.tool() == FolioSelect);
  canvas.Tool(FolioPen);
  SendMessageW(child, WM_POINTERDOWN, 8, MAKELPARAM(100, 80));
  SendMessageW(child, WM_POINTERUPDATE, 8, MAKELPARAM(180, 80));
  const auto interrupted = NextTimer(child);
  SendMessageW(child, WM_POINTERDOWN, 9, MAKELPARAM(240, 80));
  REQUIRE(actions.back().event == FolioCancel);
  const auto pinch = actions.size();
  DispatchMessageW(&interrupted);
  REQUIRE(actions.size() == pinch && canvas.manipulating());
  SendMessageW(child, WM_POINTERUP, 9, MAKELPARAM(240, 80));
  SendMessageW(child, WM_POINTERUP, 8, MAKELPARAM(180, 80));
  REQUIRE(!canvas.manipulating());
  canvas.Tool(FolioSelect);
  recognize = false;
}

// Check native dispatch and lifetime only. The fake bridge supplies hits
// and validation results. Route geometry and label limits belong to Canvas.
void Connections(aven::winui::FolioCanvas& canvas, unsigned& notifications) {
  auto child = canvas.window();
  const auto message = [child](UINT event, WPARAM key = 0) {
    SendMessageW(child, event, key, MAKELPARAM(136, 92));
  };
  canvas.Focus();
  REQUIRE(!canvas.smoothConnections());
  REQUIRE(!canvas.Invoke(FolioArmConnection, 0));
  message(WM_KEYDOWN, 'C');
  REQUIRE(canvas.tool() == FolioSelect);
  objects = 2;
  message(WM_KEYDOWN, 'C');
  REQUIRE(canvas.tool() == FolioArmConnection &&
          actions.back().event == FolioArmConnection &&
          actions.back().factor == 0);
  const auto reads = info_reads, updates = notifications;
  message(WM_MOUSEMOVE);
  REQUIRE(actions.back().event == FolioConnectionHover &&
          actions.back().x == 136 / dpi_scale &&
          actions.back().y == 92 / dpi_scale && actions.back().factor == 1);
  const auto hovered = actions.size();
  message(WM_MOUSEMOVE);
  REQUIRE(actions.size() == hovered);
  message(WM_KEYDOWN, VK_LEFT);
  REQUIRE(actions.size() == hovered + 2 && actions[hovered].event == FolioPan &&
          actions.back().event == FolioConnectionHover &&
          actions.back().x == 136 / dpi_scale &&
          actions.back().y == 92 / dpi_scale && actions.back().factor == 1);
  message(WM_MOUSELEAVE);
  REQUIRE(actions.back().event == FolioConnectionHover &&
          actions.back().factor == 0 && info_reads == reads &&
          notifications == updates);
  // Source and miss both return transient. Neither initiates a drag.
  for (int i = 0; i < 2; ++i) {
    message(WM_LBUTTONDOWN, MK_LBUTTON);
    message(WM_LBUTTONUP);
    REQUIRE(actions.back().event == FolioConnect && !GetCapture() &&
            canvas.tool() == FolioArmConnection);
  }
  const auto before = actions.size();
  REQUIRE(canvas.Invoke(FolioArmConnection, 1));
  REQUIRE(actions.size() == before + 1 && actions.back().factor == 1 &&
          canvas.smoothConnections());
  // Simulate an existing source. Any endpoint sent here would save a
  // connector, including an erroneous dispatch at the start of a pinch.
  connect_result = 2;
  const auto pending = actions.size();
  message(WM_POINTERDOWN, 3);
  message(WM_POINTERUPDATE, 3);
  message(WM_POINTERUP, MAKEWPARAM(3, POINTER_MESSAGE_FLAG_CANCELED));
  message(WM_POINTERDOWN, 4);
  message(WM_POINTERCAPTURECHANGED, 4);
  message(WM_POINTERUP, 4);
  message(WM_POINTERDOWN, 5);
  message(WM_CANCELMODE);
  message(WM_POINTERUP, 5);
  REQUIRE(actions.size() == pending && canvas.tool() == FolioArmConnection);
  message(WM_POINTERDOWN, 6);
  SendMessageW(child, WM_POINTERDOWN, 7, MAKELPARAM(186, 92));
  REQUIRE(actions.size() == pending);
  SendMessageW(child, WM_POINTERUPDATE, 7, MAKELPARAM(236, 92));
  REQUIRE(actions.size() == pending + 2 && actions[pending].event == FolioPan &&
          actions.back().event == FolioZoom && actions.back().factor == 2);
  message(WM_POINTERUP, 7);
  message(WM_POINTERUP, 6);
  message(WM_POINTERDOWN, 8);
  REQUIRE(actions.size() == pending + 2 && canvas.tool() == FolioArmConnection);
  SendMessageW(child, WM_POINTERUP, 8, MAKELPARAM(140, 94));
  REQUIRE(actions.size() == pending + 3 &&
          actions.back().event == FolioConnect &&
          actions.back().x == 140 / dpi_scale &&
          actions.back().y == 94 / dpi_scale && canvas.tool() == FolioSelect);
  REQUIRE(canvas.Invoke(FolioArmConnection, 1));
  message(WM_LBUTTONDOWN, MK_LBUTTON);
  REQUIRE(canvas.tool() == FolioSelect && actions.back().event == FolioConnect);
  const auto prior = notifications;
  REQUIRE(canvas.ConnectionStyle(1, "style", true) && previewing);
  REQUIRE(!canvas.ConnectionStyle(2, "style", false));
  REQUIRE(canvas.ConnectionStyle(2, "", true) && previewing);
  REQUIRE(!canvas.ConnectionStyle(1, "invalid", true) && !previewing);
  REQUIRE(canvas.ConnectionStyle(1, "style", true));
  REQUIRE(canvas.ConnectionStyle(1, "", true) && !previewing);
  REQUIRE(notifications == prior);
  REQUIRE(canvas.ConnectionStyle(1, "style", true));
  REQUIRE(canvas.ConnectionStyle(1, "style", false) && !previewing);
  REQUIRE(notifications == prior + 1 &&
          actions.back().event == FolioConnectionStyle);
  // A line, label, segment and endpoint share the same tentative drag.
  message(WM_LBUTTONDOWN, MK_LBUTTON);
  REQUIRE(GetCapture() == child && actions.back().event == FolioSelect);
  REQUIRE(!canvas.ConnectionStyle(1, "style", false));
  SendMessageW(child, WM_MOUSEMOVE, MK_LBUTTON, MAKELPARAM(156, 100));
  REQUIRE(actions.back().event == FolioMove);
  message(WM_KEYDOWN, VK_ESCAPE);
  message(WM_LBUTTONUP);
  REQUIRE(!GetCapture() && actions.back().event == FolioCancel);
  message(WM_LBUTTONDOWN, MK_LBUTTON);
  SendMessageW(child, WM_LBUTTONUP, 0, MAKELPARAM(156, 100));
  REQUIRE(actions.back().event == FolioCommit);
  message(WM_LBUTTONDBLCLK, MK_LBUTTON);
  REQUIRE(!GetCapture() && actions.back().event == FolioBend &&
          actions.back().factor == 3 && actions.back().x == 136 / dpi_scale &&
          actions[actions.size() - 2].event == FolioCancel);
  BYTE saved[256]{}, keys[256]{};
  REQUIRE(GetKeyboardState(saved));
  keys[VK_MENU] = 0x80;
  REQUIRE(SetKeyboardState(keys));
  message(WM_LBUTTONDOWN, MK_LBUTTON);
  REQUIRE(SetKeyboardState(saved));
  REQUIRE(!GetCapture() && actions.back().event == FolioBend &&
          actions.back().factor == 2);
  for (int op : {1, -1, 0}) {
    REQUIRE(canvas.Invoke(FolioBend, op));
    REQUIRE(actions.back().event == FolioBend && actions.back().factor == op);
  }
  message(WM_KEYDOWN, 'C');
  REQUIRE(actions.back().factor == 1 && canvas.tool() == FolioArmConnection);
  message(WM_KEYDOWN, VK_ESCAPE);
  REQUIRE(canvas.tool() == FolioSelect && actions.back().event == FolioCancel);
  message(WM_KEYDOWN, 'C');
  message(WM_KEYDOWN, 'V');
  REQUIRE(canvas.tool() == FolioSelect && actions.back().event == FolioCancel);
  REQUIRE(canvas.Invoke(FolioArmConnection, 1));
  canvas.Tool(FolioPen);
  REQUIRE(canvas.tool() == FolioPen && actions.back().event == FolioCancel);
  REQUIRE(canvas.Invoke(FolioArmConnection, 1));
  connect_result = 4;
  message(WM_LBUTTONDOWN, MK_LBUTTON);
  REQUIRE(canvas.tool() == FolioSelect && actions.back().event == FolioConnect);
  REQUIRE(canvas.ConnectionStyle(1, "style", true));
  canvas.Hide();
  REQUIRE(!previewing && canvas.Place({0, 0, 620, 420}));
  REQUIRE(canvas.Invoke(FolioArmConnection, 0));
  canvas.Hide();
  REQUIRE(canvas.tool() == FolioSelect && actions.back().event == FolioCancel);
  REQUIRE(canvas.Place({0, 0, 620, 420}));
  link_selected = false;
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
  REQUIRE(!canvas.CanImport());  // Older bridges keep their text-only path.
  auto child = canvas.window();
  REQUIRE(GetPropW(child, L"Aven.FolioCanvas") == child);
  const auto down = [&] {
    SendMessageW(child, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(120, 80));
  };
  const auto up = [&] {
    SendMessageW(child, WM_LBUTTONUP, 0, MAKELPARAM(154, 125));
  };
  canvas.Focus();
  SendMessageW(child, WM_KEYDOWN, VK_SPACE, 0);
  // Releasing Space while Alt is held delivers a system key-up.
  SendMessageW(child, WM_SYSKEYUP, VK_SPACE, 1L << 29);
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
  CopyDrag(canvas);
  Pencil(canvas);
  Connections(canvas, notifications);
  canvas.Tool(FolioPlaceText);
  down();
  up();
  const auto editor = FindWindowExW(child, nullptr, L"EDIT", nullptr);
  REQUIRE(editor && GetFocus() == editor && typing);
  SendMessageW(editor, WM_KEYDOWN, 'C', 0);
  REQUIRE(canvas.tool() == FolioSelect && GetFocus() == editor && typing);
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
  // Exercise the native clipboard conversion with a private, padded,
  // bottom-up 24-bit bitmap. No interaction with the system clipboard.
  using aven::winui::FolioImages;
  BITMAPINFOHEADER bitmap{};
  bitmap.biSize = sizeof(bitmap);
  bitmap.biPlanes = bitmap.biWidth = 1;
  bitmap.biHeight = 2;
  bitmap.biBitCount = 24;
  std::vector<uint8_t> dib(sizeof(bitmap));
  std::memcpy(dib.data(), &bitmap, sizeof(bitmap));
  dib.insert(dib.end(), {255, 0, 0, 0, 0, 0, 255, 0});
  const auto png = FolioImages::EncodeBitmap(dib);
  FolioImages::Pixels converted;
  REQUIRE(FolioImages::Decode(png.data(), png.size(), converted));
  REQUIRE(converted.width == 1 && converted.height == 2 &&
          converted.rgba ==
              std::vector<uint8_t>({255, 0, 0, 255, 0, 0, 255, 255}));
  dib.pop_back();
  REQUIRE(FolioImages::EncodeBitmap(dib).empty());

  // Probe paste eligibility without opening or replacing the system clipboard.
  auto images = Callbacks();
  images.set_image_decoder = [](AvenCoreFolio, AvenCoreFolioImageDecoder fn) {
    return fn != nullptr;
  };
  images.images_pending = [](AvenCoreFolio) { return false; };
  images.drop_point = [](AvenCoreFolio, double*) { return true; };
  images.insert_image = [](AvenCoreFolio, const uint8_t*, size_t, uint32_t,
                           uint32_t, bool, double,
                           double) -> uint32_t { return 2; };
  unsigned pastes = 0;
  canvas.paste_image = [&] {
    ++pastes;
    return true;
  };
  REQUIRE(canvas.Attach(parent, images, pane, {}, {}) && canvas.Place(frame));
  canvas.Focus();
  REQUIRE(canvas.CanImport() && !canvas.CanPasteImage());
  canvas.Detach();
  images.info = [](AvenCoreFolio) {
    return _strdup(R"({"status":{"selection":null,"multiple":0,"count":2}})");
  };
  REQUIRE(canvas.Attach(parent, images, pane, {}, {}) && canvas.Place(frame));
  canvas.Focus();
  REQUIRE(canvas.CanPasteImage());
  SendMessageW(canvas.window(), WM_KEYDOWN, VK_SPACE, 0);
  REQUIRE(!canvas.CanPasteImage());
  SendMessageW(canvas.window(), WM_KEYUP, VK_SPACE, 0);
  REQUIRE(canvas.CanPasteImage());
  SendMessageW(canvas.window(), WM_PASTE, 0, 0);
  REQUIRE(pastes == 1);
  REQUIRE(canvas.Invoke(FolioArmConnection, 0));
  REQUIRE(!canvas.CanPasteImage());
  canvas.Hide();
  REQUIRE(!canvas.CanImport() && !canvas.CanPasteImage());
  canvas.Detach();
  REQUIRE(DestroyWindow(parent));
  winrt::uninit_apartment();
  std::cout
      << "Folio canvas copies, held strokes, connections, drag, cancel, input, "
         "Unicode, IME cancel, "
         "styling, retry, "
         "focus and retirement passed"
      << std::endl;
}
