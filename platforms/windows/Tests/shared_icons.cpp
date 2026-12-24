// Run beside the shared font and WinUI resources, with the runtime on PATH.
#include <windows.h>
#undef GetCurrentTime
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Xaml.Interop.h>
#include "../WinUI/DownloadViews.h"
#include "../WinUI/SidebarStyle.h"
#include "../WinUI/SpaceEditor.h"

#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

using namespace aven::winui;
using Microsoft::UI::Xaml::Media::Imaging::RenderTargetBitmap;

namespace {
Window window{nullptr};
Grid root{nullptr};
DispatcherTimer timer{nullptr};
event_token timer_tick{}, unhandled_exception{};
bool passed = false;

struct RuntimeScope {
  ~RuntimeScope() {
    if (cookie)
      DeactivateActCtx(0, cookie);
    if (activation != INVALID_HANDLE_VALUE)
      ReleaseActCtx(activation);
  }
  HANDLE activation = INVALID_HANDLE_VALUE;
  ULONG_PTR cookie = 0;
};

winrt::fire_and_forget Capture() {
  try {
    RenderTargetBitmap bitmap;
    co_await bitmap.RenderAsync(root);
    const auto buffer = co_await bitmap.GetPixelsAsync();
    const auto bytes = buffer.data();
    const int width = bitmap.PixelWidth(), height = bitmap.PixelHeight();
    if (width < 200 || height < 100)
      throw std::runtime_error("Icon fixture did not lay out");
    const auto foreground = aven::winui::Brush({255, 240, 240, 240});
    const auto empty = SpaceIcon(L"", foreground, 16).try_as<FontIcon>();
    const auto regular =
        SpaceIcon(L"circle", foreground, 16).try_as<FontIcon>();
    const auto filled =
        SpaceIcon(L"circle.fill", foreground, 16).try_as<FontIcon>();
    const auto legacy = SpaceIcon(L"house", foreground, 16).try_as<FontIcon>();
    const auto emoji = SpaceIcon(L"🦊", foreground, 16).try_as<TextBlock>();
    const auto unknown =
        SpaceIcon(L"unknown.aven.icon", foreground, 16).try_as<TextBlock>();
    if (!empty || empty.Glyph() != aven::icons::FontGlyph(L"circle.fill") ||
        !regular || regular.Glyph() != aven::icons::FontGlyph(L"circle") ||
        !filled || filled.Glyph() != aven::icons::FontGlyph(L"circle.fill") ||
        regular.Glyph() == filled.Glyph() || !legacy ||
        legacy.Glyph() != aven::icons::FontGlyph(L"house.fill") || !emoji ||
        emoji.Text() != L"🦊" ||
        !unknown || unknown.Text() != L"unknown.aven.icon")
      throw std::runtime_error("Named Space icon compatibility changed");
    SidebarStyle style;
    style.Apply({255, 240, 240, 240}, false);
    DownloadViews downloads(style, nullptr,
                            [](aven::DownloadAction, uint64_t) {});
    const auto indicator = downloads.Control().Content().as<Grid>();
    const auto children = indicator.Children();
    if (children.Size() != 4)
      throw std::runtime_error("Unexpected Downloads indicator content");
    const auto books = children.GetAt(0).as<FontIcon>();
    const auto sparkle = children.GetAt(1).as<FontIcon>();
    const auto arrow = children.GetAt(2).as<FontIcon>();
    const auto ring = children.GetAt(3).as<ProgressRing>();
    const auto check_download = [&](size_t active, double progress,
                                    bool paused) {
      downloads.Update({}, active, progress);
      aven::RecentDownloads snapshot;
      snapshot.all_paused = paused;
      downloads.Recent(snapshot);
      const auto idle = active ? Visibility::Collapsed : Visibility::Visible;
      const auto running = active ? Visibility::Visible : Visibility::Collapsed;
      if (books.Glyph() != aven::icons::FontGlyph(L"books.vertical") ||
          sparkle.Glyph() != aven::icons::FontGlyph(L"sparkle", true) ||
          books.Visibility() != idle || sparkle.Visibility() != idle ||
          sparkle.Opacity() != 0 ||
          arrow.Glyph() !=
              aven::icons::FontGlyph(paused ? L"pause.fill" : L"arrow.down") ||
          arrow.Visibility() != running || ring.Visibility() != running ||
          ring.IsActive() != (active != 0) || ring.IsIndeterminate() ||
          (active && ring.Value() != (progress < 0 ? 28 : progress * 100)))
        throw std::runtime_error("Downloads icon/progress state changed");
    };
    check_download(0, -1, false);
    check_download(3, 0.5, false);
    check_download(3, 0.5, true);
    check_download(3, -1, true);
    check_download(0, -1, false);
    // The left cell uses the real font URI, the right a deliberately missing
    // file with the same family. Equal crops would mean silent font fallback.
    size_t differences = 0, painted = 0;
    for (int y = 0; y < height / 2; ++y) {
      for (int x = 0; x < width / 2; ++x) {
        const auto a = 4 * (y * width + x);
        const auto b = a + 4 * (width / 2);
        differences += bytes[a] != bytes[b];
        painted += bytes[a] > 32;
      }
    }
    if (differences < 100 || painted < 100)
      throw std::runtime_error("Shared font failed to render distinct artwork");
    BITMAPFILEHEADER header{};
    header.bfType = 0x4d42;
    header.bfOffBits = sizeof(header) + sizeof(BITMAPINFOHEADER);
    header.bfSize = header.bfOffBits + buffer.Length();
    BITMAPINFOHEADER info{};
    info.biSize = sizeof(info);
    info.biWidth = width;
    info.biHeight = -height;
    info.biPlanes = 1;
    info.biBitCount = 32;
    std::ofstream output("shared-icons.bmp", std::ios::binary);
    output.write(reinterpret_cast<const char*>(&header), sizeof(header));
    output.write(reinterpret_cast<const char*>(&info), sizeof(info));
    output.write(reinterpret_cast<const char*>(bytes), buffer.Length());
    if (!output)
      throw std::runtime_error("Could not save icon evidence");
    passed = true;
    std::printf(
        "Shared WinUI font rendered; %zu pixels differ from fallback.\n",
        differences);
  } catch (const winrt::hresult_error& error) {
    std::fprintf(stderr, "WinUI icon render failed: %08x\n",
                 error.code().value);
  } catch (const std::exception& error) {
    std::fprintf(stderr, "%s\n", error.what());
  }
  timer.Stop();
  timer.Tick(timer_tick);
  timer = nullptr;
  const auto application = Application::Current();
  application.UnhandledException(unhandled_exception);
  window.Content(nullptr);
  root.Children().Clear();
  root = nullptr;
  window.Close();
  window = nullptr;
  application.Exit();
}

void Start(void*) {
  std::puts("Creating the WinUI icon fixture.");
  unhandled_exception = Application::Current().UnhandledException(
      [](auto&&, const UnhandledExceptionEventArgs& error) {
        std::fprintf(stderr, "Unhandled WinUI error: %08x %ls\n",
                     error.Exception().value, error.Message().c_str());
      });
  window = Window();
  root = Grid();
  root.Width(240);
  root.Height(240);
  root.Background(aven::winui::Brush({255, 20, 20, 20}));
  for (int column = 0; column < 2; ++column) {
    ColumnDefinition definition;
    definition.Width({120, GridUnitType::Pixel});
    root.ColumnDefinitions().Append(definition);
  }
  for (int row = 0; row < 2; ++row) {
    RowDefinition definition;
    definition.Height({120, GridUnitType::Pixel});
    root.RowDefinitions().Append(definition);
    for (int column = 0; column < 2; ++column) {
      auto icon = Glyph(row ? L"\uE8A5" : L"\uE774", 80);
      if (column)
        icon.FontFamily(FontFamily(
            L"ms-appx:///Missing-AvenIcons.ttf#Aven Interface Icons"));
      icon.Foreground(aven::winui::Brush({255, 240, 240, 240}));
      Grid::SetColumn(icon, column);
      Grid::SetRow(icon, row);
      root.Children().Append(icon);
    }
  }
  window.Content(root);
  timer = DispatcherTimer();
  timer.Interval(std::chrono::seconds(1));
  timer_tick = timer.Tick([](auto&&, auto&&) {
    timer.Stop();
    Capture();
  });
  window.Activate();
  std::puts("Icon fixture activated.");
  timer.Start();
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  std::puts("Loading the existing WinUI host.");
  if (argc != 2)
    return 1;
  const auto module =
      LoadLibraryExW(argv[1], nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
  if (!module)
    return 1;
  RuntimeScope runtime;
  ACTCTXW context{};
  context.cbSize = sizeof(context);
  context.dwFlags = ACTCTX_FLAG_HMODULE_VALID | ACTCTX_FLAG_RESOURCE_NAME_VALID;
  context.hModule = module;
  context.lpResourceName = MAKEINTRESOURCEW(2);
  runtime.activation = CreateActCtxW(&context);
  if (runtime.activation == INVALID_HANDLE_VALUE ||
      !ActivateActCtx(runtime.activation, &runtime.cookie)) {
    std::fprintf(stderr, "WinUI activation context failed: %lu\n",
                 GetLastError());
    return 1;
  }
  using Run = int (*)(void (*)(void*), void*);
  const auto run =
      reinterpret_cast<Run>(GetProcAddress(module, "AvenRunApplication"));
  if (!run || run(Start, nullptr) || !passed)
    return 2;
  return 0;
}
