// Hidden WinUI presentation check against WinUI/PageFindBar.h and
// SidebarStyle.h. The probe only inspects controls. The Rust view supplies all
// presentation.
#include "host.h"
#include "windows-fixture-watchdog.h"

#include <cstdio>
#include <cstdlib>
#include <dwrite.h>
#pragma comment(lib, "dwrite.lib")
#include <filesystem>
#include <string>
#include <string_view>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Provider.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.XamlTypeInfo.h>
#include <winrt/Microsoft.Windows.ApplicationModel.Resources.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Xaml.Interop.h>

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

using AX = xaml::Automation::AutomationProperties;
using Tree = xaml::Media::VisualTreeHelper;
namespace peers = xaml::Automation::Peers;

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

bool Clear(const xaml::Media::Brush& brush) {
  auto solid = brush.try_as<xaml::Media::SolidColorBrush>();
  return solid && solid.Color().A == 0;
}

void CheckEditor(const controls::TextBox& box) {
  Require(box.PlaceholderText() == L"Find in page" &&
              AX::GetName(box) == L"Find in page",
          "query identity");
  Require(box.FontSize() == 13 && box.Width() >= 24 && box.Height() >= 28,
          "query metrics");
  Require(box.Padding() == xaml::Thickness{8, 4, 8, 4} &&
              box.BorderThickness() == xaml::Thickness{} &&
              !box.UseSystemFocusVisuals() && Clear(box.Background()),
          "plain field");
  auto frame = Tree::GetParent(box).as<controls::Canvas>();
  auto grid = Tree::GetParent(frame).as<controls::Grid>();
  Require(grid.Children().Size() == 3 && grid.Children().GetAt(1) == frame,
          "expected fill/content/outline");
  auto fill = grid.Children().GetAt(0).as<controls::Border>();
  Require(
      fill.BackgroundSizing() == controls::BackgroundSizing::InnerBorderEdge &&
          fill.BorderThickness() == xaml::Thickness{1, 1, 1, 1} &&
          fill.CornerRadius() == xaml::CornerRadius{6, 6, 6, 6} &&
          Clear(fill.BorderBrush()) && !fill.IsHitTestVisible() &&
          Clear(frame.Background()),
      "inner fill");
  auto outline = grid.Children().GetAt(2).as<controls::Border>();
  Require(
      grid.CornerRadius() == xaml::CornerRadius{6, 6, 6, 6} &&
          outline.BorderThickness() == xaml::Thickness{1, 1, 1, 1} &&
          !outline.IsHitTestVisible() &&
          fill.Background().as<xaml::Media::SolidColorBrush>().Color().A == 23,
      "editor frame");
  for (auto key :
       {L"TextControlBackgroundPointerOver", L"TextControlBackgroundFocused",
        L"TextControlBorderBrush", L"TextControlBorderBrushPointerOver",
        L"TextControlBorderBrushFocused", L"TextControlElevationBorderBrush",
        L"TextControlElevationBorderFocusedBrush"}) {
    auto resource = winrt::box_value(key);
    auto resources = box.Resources();
    Require(resources.HasKey(resource) &&
                Clear(resources.Lookup(resource).as<xaml::Media::Brush>()),
            "plain template resource");
  }
}

void CheckIcon(const controls::Button& button,
               const wchar_t* label,
               const wchar_t* glyph) {
  Require(peers::ButtonAutomationPeer(button).GetName() == label,
          "button accessible name");
  if (button.Width() != 24 || button.Height() != 24) {
    std::fprintf(stderr, "%ls: %.2f x %.2f DIPs\n", label, button.Width(),
                 button.Height());
    Fail("button dimensions");
  }
  auto canvas = button.Content().as<controls::Canvas>();
  Require(canvas.Children().Size() == 1, "expected one icon");
  auto icon = canvas.Children().GetAt(0).as<controls::TextBlock>();
  Require(icon.Text() == glyph && icon.FontSize() == 12 &&
              icon.FontFamily().Source() ==
                  L"ms-appx:///AvenIcons.ttf#Aven Interface Icons" &&
              AX::GetAccessibilityView(icon) == peers::AccessibilityView::Raw,
          "button icon");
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
      phase = "presentation factory";
      auto* app = aven_find_presented_create();
      Require(app != nullptr, "missing presentation");
      host = eidos_windows_host_create(nullptr, app, nullptr);
      Check(host != nullptr);
      root = eidos_windows_root(host);
      Require(root != nullptr, "missing root");
      Check(eidos_windows_host_callbacks(
          host, nullptr, nullptr,
          [](void*, EidosBytes) { Fail("snapshot produced a user intent"); }));
      Check(eidos_windows_host_lifecycle(host, EIDOS_LAUNCH));
      Check(eidos_windows_host_resize(host, 360, 46));
      panel.Children().Append(root);
      Later(&Probe::Exercise);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Exercise() {
    phase = "native field";
    CheckFontFile();
    auto editor = Control<controls::TextBox>(L"find.query");
    auto count = Control<controls::TextBlock>(L"find.count");
    CheckEditor(editor);
    Require(count.Visibility() == xaml::Visibility::Collapsed,
            "initial count visible");
    peers::TextBlockAutomationPeer peer(count);
    auto verify = [&](const wchar_t* text, const wchar_t* spoken) {
      Require(Control<controls::TextBlock>(L"find.count") == count &&
                  count.Visibility() == xaml::Visibility::Visible &&
                  count.Text() == text,
              "visible count");
      Require(
          count.FontSize() == 11 && count.FontFamily().Source() == L"Consolas",
          "result font");
      Require(count.Foreground().as<xaml::Media::SolidColorBrush>().Color().A ==
                  184,
              "result color");
      Require(peer.GetName() == spoken, "spoken count");
      Require(Control<controls::TextBox>(L"find.query") == editor &&
                  editor.Text() == L"東京",
              "query replaced by count");
    };
    phase = "count";
    Snapshot(
        R"({"count":"1 of 2","spoken_count":"Match 1 of 2","previous":true,"next":true,"close":true,"replace_query":"東京"})");
    verify(L"1 of 2", L"Match 1 of 2");
    phase = "button icons";
    CheckIcon(Control<controls::Button>(L"find.previous"), L"Find Previous",
              L"\uE70E");
    CheckIcon(Control<controls::Button>(L"find.next"), L"Find Next", L"\uE70D");
    CheckIcon(Control<controls::Button>(L"find.close"), L"Close Find",
              L"\uE711");
    phase = "compact layout";
    Check(eidos_windows_host_resize(host, 240, 46));
    CheckEditor(editor);
    Require(count.Width() > 0 && count.Width() <= 40, "compact count width");
    Check(eidos_windows_host_resize(host, 360, 46));
    phase = "count updates";
    Snapshot(
        R"({"count":"2 of 2","spoken_count":"Match 2 of 2","previous":true,"next":true,"close":true})");
    verify(L"2 of 2", L"Match 2 of 2");
    Snapshot(
        R"({"count":"2 of 2","spoken_count":"Second match","previous":true,"next":true,"close":true})");
    verify(L"2 of 2", L"Second match");
    Snapshot(R"({"count":"0 of 0","previous":true,"next":true,"close":true})");
    verify(L"0 of 0", L"0 of 0");
    Snapshot(
        R"({"count":"","previous":false,"next":false,"close":true,"replace_query":""})");
    Require(count.Visibility() == xaml::Visibility::Collapsed &&
                editor.Text().empty() &&
                Control<controls::TextBox>(L"find.query") == editor,
            "clear");
    CheckEditor(editor);
    Later(&Probe::Complete);
  }

  void Complete() {
    panel.Children().Clear();
    eidos_windows_host_dispose(host);
    host = nullptr;
    root = nullptr;
    phase = "dispatcher shutdown";
    window.Content(nullptr);
    panel = nullptr;
    window.Close();
    window = nullptr;
    completed = true;
    xaml::Application::Current().Exit();
  }
};
}  // namespace

int wmain() {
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
  std::fputs("PASS: hidden WinUI plain Find editor, count names and icons\n",
             stderr);
  return 0;
}
