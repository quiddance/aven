// Hidden synthetic Find capture. Only Aven's own closed panel is detached.
// Explicit instantiation keeps the product header and access rules unchanged.
#include "host.h"
#include "windows-fixture-watchdog.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <dwrite.h>
#include <fcntl.h>
#include <filesystem>
#include <io.h>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.XamlTypeInfo.h>
#include <winrt/Microsoft.Windows.ApplicationModel.Resources.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.System.Profile.h>
#include <winrt/Windows.UI.ViewManagement.h>
#include <winrt/Windows.UI.Xaml.Interop.h>
#pragma comment(lib, "dwrite.lib")

#include "PageFindBar.h"

namespace {
using Bar = aven::winui::PageFindBar;
struct PanelTag {
  using Ptr = winrt::Microsoft::UI::Xaml::Controls::Border Bar::*;
  friend Ptr PanelMember(PanelTag);
};
template <PanelTag::Ptr P>
struct ReadPanel {
  friend PanelTag::Ptr PanelMember(PanelTag) { return P; }
};
template struct ReadPanel<&Bar::panel_>;
struct PopupTag {
  using Ptr = winrt::Microsoft::UI::Xaml::Controls::Primitives::Popup Bar::*;
  friend Ptr PopupMember(PopupTag);
};
template <PopupTag::Ptr P>
struct ReadPopup {
  friend PopupTag::Ptr PopupMember(PopupTag) { return P; }
};
template struct ReadPopup<&Bar::popup_>;
}  // namespace
extern "C" EidosUi* aven_find_presented_create();

namespace {
namespace xaml = winrt::Microsoft::UI::Xaml;
namespace controls = xaml::Controls;

[[noreturn]] void Fail(const char* message) {
  std::fprintf(stderr, "FAIL: %s\n", message);
  std::fflush(stderr);
  // A native callback may still be running. Avoid reentering WinUI teardown.
  std::_Exit(1);
}

const char* phase = "initialization";
bool completed = false;
std::wstring_view mode;

[[noreturn]] void Error(winrt::hresult hr) {
  std::fprintf(stderr, "WinUI %s: 0x%08x\n", phase,
               static_cast<unsigned>(hr.value));
  Fail("native exception");
}

void Require(bool ok, const char* message) {
  if (!ok)
    Fail(message);
}

void Check(int ok) {
  if (!ok)
    Fail(eidos_windows_host_error());
}

void Find(const xaml::DependencyObject& node,
          const wchar_t* id,
          xaml::DependencyObject& result) {
  if (xaml::Automation::AutomationProperties::GetAutomationId(node) == id) {
    Require(!result, "duplicate Find ID within one root");
    result = node;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Find(Tree::GetChild(node, i), id, result);
}

std::filesystem::path Asset(const wchar_t* name) {
  wchar_t path[MAX_PATH];
  DWORD n = GetModuleFileNameW(nullptr, path, MAX_PATH);
  Require(n && n < MAX_PATH, "invalid probe location");
  return std::filesystem::path(path).parent_path() / name;
}

// Verify glyph coverage of the staged file without installing a font.
// A matching XAML family name alone cannot rule out a missing glyph.
void CheckFontFile() {
  winrt::com_ptr<IDWriteFactory> factory;
  winrt::check_hresult(DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_ISOLATED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(factory.put())));
  winrt::com_ptr<IDWriteFontFile> file;
  winrt::check_hresult(factory->CreateFontFileReference(
      Asset(L"AvenIcons.ttf").c_str(), nullptr, file.put()));
  IDWriteFontFile* files[] = {file.get()};
  winrt::com_ptr<IDWriteFontFace> face;
  winrt::check_hresult(
      factory->CreateFontFace(DWRITE_FONT_FACE_TYPE_TRUETYPE, 1, files, 0,
                              DWRITE_FONT_SIMULATIONS_NONE, face.put()));
  const UINT32 codes[] = {0xE70E, 0xE70D, 0xE711};
  UINT16 indices[3]{};
  winrt::check_hresult(face->GetGlyphIndices(codes, 3, indices));
  Require(indices[0] && indices[1] && indices[2] && indices[0] != indices[1] &&
              indices[0] != indices[2] && indices[1] != indices[2],
          "missing or duplicate icon glyph");
}

struct Probe : xaml::ApplicationT<Probe, xaml::Markup::IXamlMetadataProvider> {
  xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider metadata;
  xaml::Window window{nullptr};
  controls::StackPanel panel{nullptr};
  EidosWindowsHost* host{};
  xaml::FrameworkElement root{nullptr};

  template <class T>
  T Control(const wchar_t* id) {
    xaml::DependencyObject result{nullptr};
    Find(root, id, result);
    Require(result != nullptr, "missing automation ID");
    return result.as<T>();
  }

  void Snapshot(std::string_view state) {
    Check(eidos_windows_host_snapshot(
        host, {reinterpret_cast<const uint8_t*>(state.data()), state.size()}));
  }

  Probe() {
    phase = "resource registration";
    UnhandledException(
        [](auto const&, const xaml::UnhandledExceptionEventArgs& args) {
          Error(args.Exception());
        });
    ResourceManagerRequested(
        [](auto const&, const xaml::ResourceManagerRequestedEventArgs& args) {
          auto pri = Asset(L"Microsoft.UI.Xaml.Controls.pri");
          args.CustomResourceManager(
              winrt::Microsoft::Windows::ApplicationModel::Resources::
                  ResourceManager(pri.c_str()));
        });
  }

  auto GetXamlType(const winrt::Windows::UI::Xaml::Interop::TypeName& type) {
    return metadata.GetXamlType(type);
  }
  auto GetXamlType(const winrt::hstring& name) {
    return metadata.GetXamlType(name);
  }
  auto GetXmlnsDefinitions() { return metadata.GetXmlnsDefinitions(); }

  void Later(void (Probe::*step)()) {
    Require(panel.DispatcherQueue().TryEnqueue(
                winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [this, step] {
                  try {
                    Require(!window.Visible(), "probe window became visible");
                    (this->*step)();
                  } catch (...) {
                    Error(winrt::to_hresult());
                  }
                }),
            "dispatch failed");
  }

  void OnLaunched(const xaml::LaunchActivatedEventArgs&) {
    try {
      DispatcherShutdownMode(xaml::DispatcherShutdownMode::OnExplicitShutdown);
      phase = "controls resources";
      Resources().MergedDictionaries().Append(
          controls::XamlControlsResources{});
      // Attach real XAML controls without showing or activating a window.
      phase = "window creation";
      window = xaml::Window();
      Require(!window.Visible(), "window unexpectedly visible");
      window.Activated(
          [](auto const&, const xaml::WindowActivatedEventArgs& args) {
            Require(args.WindowActivationState() ==
                        xaml::WindowActivationState::Deactivated,
                    "unexpected window activation");
          });
      phase = "content attachment";
      panel = controls::StackPanel();
      window.Content(panel);
      Later(&Probe::Mount);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }
  controls::Border surface{nullptr};
  controls::Canvas slot{nullptr};
  aven::winui::SidebarStyle style;
  std::unique_ptr<Bar> bar;
  controls::TextBox editor{nullptr};
  controls::TextBlock label{nullptr};

  void Describe() {
    auto scale = panel.XamlRoot().RasterizationScale();
    using namespace winrt::Windows;
    auto version =
        System::Profile::AnalyticsInfo::VersionInfo().DeviceFamilyVersion();
    auto language = winrt::to_string(panel.Language());
    Require(scale == 1 && !language.empty(),
            "requires 100 percent scale and XAML language");
    std::printf(
        "%s %s %s %s 100", winrt::to_string(version).c_str(), language.c_str(),
        UI::ViewManagement::AccessibilitySettings().HighContrast() ? "high"
                                                                   : "normal",
        UI::ViewManagement::UISettings().AnimationsEnabled() ? "normal"
                                                             : "reduced");
  }

  void Mount() {
    phase = "mount";
    Require(panel.XamlRoot() != nullptr, "no XAML root");
    if (mode == L"--environment") {
      Describe();
      std::puts("");
      Later(&Probe::Complete);
      return;
    }
    CheckFontFile();
    if (!Fresh()) {
      CreateSurface();
      if (!Retained())
        panel.Children().Append(surface);
    }
    Later(&Probe::Exercise);
  }

  bool Retained() const {
    return mode == L"--retained-main" || mode == L"--retained-candidate";
  }

  bool Initial() const {
    return mode == L"--initial-main" || mode == L"--initial-candidate";
  }

  bool Absent() const {
    return mode == L"--absent-main" || mode == L"--absent-candidate";
  }

  bool PrivatePalette() const {
    return mode == L"--private-main" || mode == L"--private-candidate";
  }

  bool Fresh() const {
    return PrivatePalette() || Initial() || Absent() ||
           mode == L"--fresh-main" || mode == L"--fresh-candidate";
  }

  void CreateSurface() {
    if (mode == L"--main" || mode == L"--fresh-main" ||
        mode == L"--initial-main" || mode == L"--retained-main" ||
        mode == L"--absent-main" || mode == L"--private-main") {
      bar = std::make_unique<Bar>(
          style, [](const wchar_t*, bool, bool) {}, [] {});
      auto popup = (*bar).*PopupMember(PopupTag{});
      surface = (*bar).*PanelMember(PanelTag{});
      Require(!popup.IsOpen() && popup.Child() == surface, "closed Find popup");
      popup.Child(nullptr);
      auto nodes = surface.Child().as<controls::Grid>().Children();
      editor =
          nodes.GetAt(1).as<controls::Border>().Child().as<controls::TextBox>();
      label = nodes.GetAt(2).as<controls::TextBlock>();
    } else {
      auto* app = aven_find_presented_create();
      Require(app != nullptr, "presentation factory");
      host = eidos_windows_host_create(nullptr, app, nullptr);
      Check(host != nullptr);
      root = eidos_windows_root(host);
      Check(eidos_windows_host_callbacks(
          host, nullptr, nullptr,
          [](void*, EidosBytes) { Fail("unexpected intent"); }));
      Check(eidos_windows_host_lifecycle(host, EIDOS_LAUNCH));
      Check(eidos_windows_host_resize(host, 360, 46));
      editor = Control<controls::TextBox>(L"find.query");
      label = Control<controls::TextBlock>(L"find.count");
      surface = controls::Border();
      surface.BorderThickness({.5, .5, .5, .5});
      surface.CornerRadius(aven::winui::Radius(12));
      surface.BorderBrush(style.address());
      surface.Shadow(xaml::Media::ThemeShadow());
      surface.Translation({0, 0, 16});
      slot = controls::Canvas();
      slot.Height(46);
      slot.Children().Append(root);
      surface.Child(slot);
    }
  }

  void VerifyControls(bool empty) {
    using AX = xaml::Automation::AutomationProperties;
    Require(editor.Visibility() == xaml::Visibility::Visible &&
                editor.IsEnabled() && AX::GetName(editor) == L"Find in page",
            "query name or availability");
    // The collapsed count reserves no text bounds. Always keep the buttons
    // clear of the editor, even if its text runs past the available width.
    auto edge = [&](const xaml::FrameworkElement& item) {
      return item.TransformToVisual(surface).TransformPoint({0, 0}).X +
             item.ActualWidth();
    };
    double right = edge(editor);
    if (!empty)
      right = (std::max)(right, edge(label));
    auto check = [&](uint32_t index, const wchar_t* id, const wchar_t* name,
                     bool enabled) {
      const auto button = bar ? surface.Child()
                                    .as<controls::Grid>()
                                    .Children()
                                    .GetAt(index)
                                    .as<controls::Button>()
                              : Control<controls::Button>(id);
      Require(button.IsLoaded() &&
                  button.Visibility() == xaml::Visibility::Visible &&
                  AX::GetName(button) == name,
              "button identity or visibility");
      Require(button.IsEnabled() == enabled, "button availability");
      const auto pt = button.TransformToVisual(surface).TransformPoint({0, 0});
      Require(button.ActualWidth() == 24 && button.ActualHeight() == 24,
              "button target size");
      Require(pt.X >= 0 && pt.Y >= 0 && pt.X + 24 <= surface.ActualWidth() &&
                  pt.Y + 24 <= surface.ActualHeight(),
              "button outside panel");
      Require(pt.X >= right, "button overlap or order");
      right = pt.X + 24;
    };
    check(3, L"find.previous", L"Find Previous", !empty);
    check(4, L"find.next", L"Find Next", !empty);
    check(5, L"find.close", L"Close Find", true);
  }

  void Exercise() { Capture(); }
  winrt::fire_and_forget Capture() {
    try {
      winrt::apartment_context ui;
      auto compositor =
          xaml::Hosting::ElementCompositionPreview::GetElementVisual(panel)
              .Compositor();
      const bool retained = Retained();
      controls::TextBox::TextChanged_revoker watch;
      std::shared_ptr<int> events;
      if (retained) {
        Require(editor.Text().empty(), "expected an empty editor");
        events = std::make_shared<int>(0);
        watch = editor.TextChanged(winrt::auto_revoke,
                                   [events](auto&&, auto&&) { ++*events; });
      }
      const bool privatePalette = PrivatePalette();
      // The normal-contrast private window uses only the dark pass.
      for (int pass = privatePalette ? 1 : 0; pass < (retained ? 3 : 2);
           ++pass) {
        const bool dark = pass == 1;
        if (retained && pass)
          Require(editor.Text() == L"alpha" && *events == 1,
                  "query changed before theme switch");
        if (Fresh()) {
          style = aven::winui::SidebarStyle();
          CreateSurface();
        }
        using Color = winrt::Windows::UI::Color;
        const auto theme =
            dark ? xaml::ElementTheme::Dark : xaml::ElementTheme::Light;
        panel.RequestedTheme(theme);
        if (root)
          root.RequestedTheme(theme);
        const Color bg = privatePalette ? Color{255, 26, 30, 38}
                         : dark         ? Color{255, 35, 39, 46}
                                        : Color{255, 248, 249, 252};
        style.Apply(dark ? Color{255, 245, 247, 250} : Color{255, 26, 32, 43},
                    false);
        if (bar)
          bar->ApplyTheme(bg);
        else
          surface.Background(aven::winui::Brush(bg));
        if (Fresh() || (retained && pass == 0))
          panel.Children().Append(surface);
        constexpr int kRegularWidths[] = {360, 240, 249, 250};
        constexpr int kInitialWidths[] = {250, 249, 240, 360};
        std::span<const int> widths =
            (Initial() || Absent()) ? kInitialWidths : kRegularWidths;
        static constexpr std::string_view kPrivate[] = {"empty", "short",
                                                        "long", "no-match"};
        static constexpr std::string_view kAbsent[] = {"no-match"};
        static constexpr std::string_view kStandard[] = {"short", "long",
                                                         "empty"};
        static constexpr std::string_view kSeed[] = {"seed"};
        static constexpr std::string_view kDark[] = {"retain", "wait"};
        static constexpr std::string_view kReturn[] = {"retain", "wait",
                                                       "clear", "restore"};
        static constexpr std::span<const std::string_view> kJourney[] = {
            kSeed, kDark, kReturn};
        std::span<const std::string_view> states = kStandard;
        if (privatePalette)
          states = kPrivate;
        if (Absent())
          states = kAbsent;
        if (retained) {
          widths = widths.first(1);
          states = kJourney[pass];
        }
        for (std::string_view state : states) {
          const bool hold = state == "retain" || state == "wait";
          const bool empty = state == "empty" || state == "clear";
          const int expectedEvents = empty ? 2 : state == "restore" ? 3 : 1;
          if (Initial() && !empty)
            continue;
          const bool large = state == "long";
          const bool absent = state == "no-match";
          const winrt::hstring query(empty    ? L""
                                     : absent ? L"absent"
                                              : L"alpha");
          for (int width : widths) {
            phase = "layout";
            if (!hold)
              panel.Width(width);
            controls::TextBox::TextChanged_revoker observer;
            std::shared_ptr<bool> changed;
            if (hold) {
              // Retain the same editor contents and count without a snapshot.
              Require(editor.Text() == L"alpha" && *events == 1,
                      "query changed during theme switch");
            } else if (bar) {
              bar->Layout(0, width + 24, 720);
              if (editor.Text() != query) {
                // PageFindBar resets the count on TextChanged. Observe on the
                // UI thread without retaining the editor or coroutine frame.
                changed = std::make_shared<bool>(false);
                observer = editor.TextChanged(
                    winrt::auto_revoke,
                    [changed](auto&&, auto&&) { *changed = true; });
              }
              editor.Text(query);
            } else {
              surface.Width(width);
              surface.UpdateLayout();
              Check(eidos_windows_host_resize(host, float(slot.ActualWidth()),
                                              46));
              std::string payload =
                  "{\"outer_width\":" + std::to_string(width) + ",";
              if (empty)
                payload +=
                    R"("count":"","replace_query":"","previous":false,"next":false,"close":true})";
              else if (absent)
                payload +=
                    R"("count":"0 of 0","replace_query":"absent","previous":true,"next":true,"close":true})";
              else if (large)
                payload +=
                    R"("count":"123456789 of 987654321","replace_query":"alpha","previous":true,"next":true,"close":true})";
              else
                payload +=
                    R"("count":"1 of 2","replace_query":"alpha","previous":true,"next":true,"close":true})";
              Snapshot(payload);
            }
            // Keep the first dispatch for both sides. Only a changed native
            // query needs to wait for the event before supplying its result.
            constexpr int kMaxDispatches = 50;
            for (int turn = 0; turn < kMaxDispatches; ++turn) {
              co_await winrt::resume_after(std::chrono::milliseconds(10));
              co_await ui;
              if (!changed || *changed)
                break;
            }
            if (changed) {
              observer.revoke();
              Require(*changed, "native TextChanged timeout");
              Require(editor.Text() == query, "native query after TextChanged");
            }
            if (bar && absent)
              bar->UpdateCount(0, 0);
            else if (bar && !hold)
              bar->UpdateCount(large ? 987654321 : 2, large ? 123456789 : 1);
            for (int i = 0; i < 2; ++i) {
              surface.UpdateLayout();
              co_await compositor.RequestCommitAsync();
              co_await winrt::resume_after(std::chrono::milliseconds(100));
              co_await ui;
            }
            phase = "render";
            std::fprintf(stderr, "sample %s %d %d\n", state.data(), width,
                         dark);
            auto verify = [&] {
              auto origin =
                  surface.TransformToVisual(panel).TransformPoint({0, 0});
              Require(!window.Visible() && surface.IsLoaded() &&
                          surface.ActualTheme() == theme && origin.X == 0 &&
                          origin.Y == 0 && surface.ActualWidth() == width &&
                          surface.ActualHeight() == 48,
                      "native surface");
              Require(editor.IsLoaded() &&
                          editor.FocusState() == xaml::FocusState::Unfocused &&
                          !editor.SelectionLength() && editor.Text() == query,
                      "editor state");
              if (privatePalette) {
                using Solid = xaml::Media::SolidColorBrush;
                const auto popup = surface.Background().as<Solid>().Color();
                const auto ink = editor.Foreground().as<Solid>().Color();
                Require(popup.A == 255 && popup.R == 26 && popup.G == 30 &&
                            popup.B == 38,
                        "private popup background");
                Require(ink.A == 255 && ink.R == 245 && ink.G == 247 &&
                            ink.B == 250,
                        "private query foreground");
              }
              if (retained || absent || privatePalette)
                Require(editor.ActualTheme() == theme, "editor theme");
              if (retained) {
                Require(*events == expectedEvents,
                        "unexpected TextChanged count");
                if (host)
                  Require(Control<controls::TextBox>(L"find.query") == editor,
                          "query editor replaced");
              }
              Require(label.Visibility() == (empty ? xaml::Visibility::Collapsed
                                                   : xaml::Visibility::Visible),
                      "count visibility");
              VerifyControls(empty);
              if (absent)
                Require(label.IsLoaded() && label.ActualWidth() > 0 &&
                            label.ActualHeight() > 0,
                        "no-match count bounds");
              if (!empty) {
                Require(label.Text() == (absent  ? L"0 of 0"
                                         : large ? L"123456789 of 987654321"
                                                 : L"1 of 2"),
                        "count text");
                Require(label.IsTextTrimmed() == large, "count trimming");
              }
            };
            verify();
            xaml::Media::Imaging::RenderTargetBitmap bitmap;
            co_await bitmap.RenderAsync(surface);
            auto raw = co_await bitmap.GetPixelsAsync();
            verify();
            Require(bitmap.PixelWidth() == width &&
                        bitmap.PixelHeight() == 48 &&
                        raw.Length() == width * 48u * 4u,
                    "pixel dimensions");
            // Read only after capture. A native brush update need not have
            // reached the text rasterizer when the bitmap was committed.
            if (state == "short" && width == 360 && !privatePalette) {
              using Solid = xaml::Media::SolidColorBrush;
              const auto brush = editor.Foreground().try_as<Solid>();
              if (brush) {
                const auto ink = brush.Color();
                std::fprintf(stderr,
                             "Find theme dark=%d actual=%d argb=%d,%d,%d,%d\n",
                             dark, static_cast<int>(editor.ActualTheme()),
                             ink.A, ink.R, ink.G, ink.B);
              } else {
                std::fprintf(stderr, "Find theme dark=%d nonsolid\n", dark);
              }
            }
            Describe();
            std::printf(" %s %s %s %d %d\n",
                        winrt::to_string(mode.substr(2)).c_str(),
                        dark ? "dark" : "light", state.data(),
                        bitmap.PixelWidth(), bitmap.PixelHeight());
            Require(std::fwrite(raw.data(), 1, raw.Length(), stdout) ==
                        raw.Length(),
                    "write pixels");
          }
        }
        if (Fresh())
          Unmount();
      }
      Later(&Probe::Complete);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Complete() {
    Require(std::fflush(stdout) == 0 && !std::ferror(stdout), "output");
    if (surface)
      Unmount();
    phase = "dispatcher shutdown";
    window.Content(nullptr);
    panel = nullptr;
    window.Close();
    window = nullptr;
    completed = true;
    xaml::Application::Current().Exit();
  }
  void Unmount() {
    panel.Children().Clear();
    editor = nullptr;
    label = nullptr;
    bar.reset();
    if (slot)
      slot.Children().Clear();
    slot = nullptr;
    surface = nullptr;
    if (host)
      eidos_windows_host_dispose(host);
    host = nullptr;
    root = nullptr;
  }
};
}  // namespace

int wmain(int argc, wchar_t** argv) {
  Require(argc == 2 && _setmode(_fileno(stdout), _O_BINARY) != -1,
          "binary capture mode");
  mode = argv[1];
  Require(mode == L"--environment" || mode == L"--main" ||
              mode == L"--candidate" || mode == L"--fresh-main" ||
              mode == L"--fresh-candidate" || mode == L"--initial-main" ||
              mode == L"--initial-candidate" || mode == L"--retained-main" ||
              mode == L"--retained-candidate" || mode == L"--absent-main" ||
              mode == L"--absent-candidate" || mode == L"--private-main" ||
              mode == L"--private-candidate",
          "invalid mode");
  OwnedFixtureWatchdog watchdog;
  try {
    winrt::init_apartment(winrt::apartment_type::single_threaded);
    phase = "application start";
    std::fputs("WinUI STA ready\n", stderr);
    xaml::Application::Start([](auto const&) {
      phase = "probe construction";
      try {
        winrt::make<Probe>();
      } catch (...) {
        Error(winrt::to_hresult());
      }
    });
  } catch (...) {
    Error(winrt::to_hresult());
  }
  Require(completed, "application exited early");
  std::fputs("PASS: hidden WinUI capture\n", stderr);
  return 0;
}