// Inactive, synthetic Profiles header. Only the fixture's own XAML grid is
// read.
#include "WinFixture.h"
#include "../ProfileCapture.h"

#include <chrono>
#include <dwrite.h>
#include <fcntl.h>
#include <io.h>
#include <memory>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.System.Profile.h>
#include <winrt/Windows.UI.ViewManagement.h>
#pragma comment(lib, "dwrite.lib")

#include "ProfileSettings.h"

namespace {
using Tree = xaml::Media::VisualTreeHelper;
using AX = xaml::Automation::AutomationProperties;
// Include the complete native header, including the wrapped row and live
// labels.
constexpr int contentHeight = 176;
constexpr int height = contentHeight + 40;
bool reference = false;
constexpr aven::SettingsProfileDisplay rows[] = {
    {"work", L"Work", L"", 2, true},
    {"personal", L"Personal", L"", 0, true}};

bool Read(void*,
          HWND,
          aven::ProfileSettingsArea area,
          const char* selected,
          void* sink,
          aven::ProfilesSettingsSnapshot visit) {
  Require(area == aven::ProfileSettingsArea::kProfiles && selected && visit,
          "unexpected snapshot request");
  aven::ProfileSettingsDisplay state{};
  state.new_document = "tab";
  state.accessible = state.can_remove = true;
  state.availability = aven::ProfileSettingsAvailability::kReady;
  visit(sink, rows, 2, selected, state, {});
  return true;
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
  const auto glyph = aven::icons::FontGlyph(L"person.crop.circle.fill");
  Require(glyph && glyph[0] && !glyph[1], "missing profile icon");
  const UINT32 code = glyph[0];
  UINT16 index{};
  winrt::check_hresult(face->GetGlyphIndices(&code, 1, &index));
  Require(index != 0, "profile glyph unavailable");
}

struct Header {
  controls::ComboBox picker{nullptr};
  controls::DropDownButton manage{nullptr};
  controls::TextBlock count{nullptr};

  void Inspect(const xaml::DependencyObject& node) {
    if (auto choice = node.try_as<controls::ComboBox>()) {
      Require(!picker, "duplicate picker");
      picker = choice;
      return;
    }
    if (auto button = node.try_as<controls::DropDownButton>()) {
      Require(!manage, "duplicate management menu");
      manage = button;
      return;
    }
    if (auto label = node.try_as<controls::TextBlock>()) {
      if (std::wstring_view(label.Text())
              .starts_with(L"Spaces using this profile:")) {
        Require(!count, "duplicate profile count");
        count = label;
      }
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }
};

struct Probe : HiddenHost<Probe> {
  controls::Grid surface{nullptr};
  std::shared_ptr<int> life = std::make_shared<int>(0);
  std::unique_ptr<aven::winui::ProfileSettings> native;
  controls::ComboBox picker{nullptr};
  FindRoot candidate;

  void Mount() {
    Require(!GetModuleHandleW(L"AvenCoreDesktopBridge.dll"),
            "unexpected browser bridge");
    CheckFontFile();
  }

  void Create(int width, xaml::ElementTheme theme) {
    phase = "mount header";
    panel.RequestedTheme(theme);
    surface = aven::winui::SettingsBackground();
    surface.RequestedTheme(theme);
    surface.HorizontalAlignment(xaml::HorizontalAlignment::Left);
    surface.Width(width + 50);
    surface.Height(height);
    surface.Padding({24, 20, 26, 20});
    controls::StackPanel header;
    header.Spacing(12);
    surface.Children().Append(header);
    if (reference) {
      // SettingsWindow::MakeProfilePicker and Build configure the input
      // to the production ProfileSettings constructor. No mock header.
      picker = controls::ComboBox();
      picker.Width(160);
      aven::winui::Name(picker, L"Settings profile");
      picker.Header(winrt::box_value(L"Profile"));
      picker.HorizontalAlignment(xaml::HorizontalAlignment::Left);
      aven::ProfilesSettingsCallbacks callbacks{};
      callbacks.read = Read;
      native = std::make_unique<aven::winui::ProfileSettings>(
          nullptr, nullptr, callbacks, picker, life,
          [](const std::string&) { return false; },
          [](const std::string&, int32_t) {
            Finish(1, "unexpected profile action");
          });
      header.Children().Append(native->header());
    } else {
      auto* app = aven_profile_capture_create(2, width, contentHeight);
      Require(app != nullptr, "missing ProfilePicker factory");
      controls::StackPanel slot;
      candidate.Attach(slot, app, this, [](void*, EidosBytes) {
        Finish(1, "unexpected ProfilePicker intent");
      });
      candidate.root.RequestedTheme(theme);
      Check(eidos_windows_host_resize(candidate.host, static_cast<float>(width),
                                      contentHeight));
      header.Children().Append(slot);
    }
    panel.Children().Append(surface);
  }

  void Select(int index) {
    phase = "select profile";
    if (native) {
      Require(native->Refresh(rows[index].id), "profile read failed");
      aven::winui::UpdateSettingsProfileOptions(picker, native->profiles());
      picker.SelectedIndex(index);
    } else {
      candidate.Snapshot(index ? "1" : "0");
    }
  }

  void Verify(int width, xaml::ElementTheme theme, int index) const {
    const auto root = panel.XamlRoot();
    Require(!window.Visible() && root && root.RasterizationScale() == 1 &&
                Tree::GetOpenPopupsForXamlRoot(root).Size() == 0,
            "visible window, popup or unexpected DPI");
    const auto origin = surface.TransformToVisual(panel).TransformPoint({0, 0});
    Require(surface.IsLoaded() && surface.ActualTheme() == theme &&
                origin.X == 0 && origin.Y == 0 &&
                surface.ActualWidth() == width + 50 &&
                surface.ActualHeight() == height,
            "header bounds or theme");
    Require(surface.Children().Size() == 1 &&
                surface.Children()
                        .GetAt(0)
                        .as<xaml::FrameworkElement>()
                        .ActualHeight() <= contentHeight,
            "header exceeds viewport");
    Header found;
    found.Inspect(surface);
    const auto& choice = found.picker;
    Require(choice && choice.IsLoaded() && choice.IsEnabled() &&
                !choice.IsDropDownOpen() &&
                choice.FocusState() == xaml::FocusState::Unfocused &&
                choice.ActualTheme() == theme && choice.ActualWidth() > 0 &&
                choice.Items().Size() == 2 && choice.SelectedIndex() == index &&
                AX::GetName(choice) ==
                    (reference ? L"Settings profile" : L"Browsing profile"),
            "unexpected profile selection");
    for (int i = 0; i < 2; ++i) {
      const auto item = choice.Items().GetAt(i);
      const auto label = reference
                             ? AX::GetName(item.as<controls::ComboBoxItem>())
                             : winrt::unbox_value<winrt::hstring>(item);
      Require(label == rows[i].name, "wrong profile label");
    }
    Require(found.manage && found.manage.IsLoaded() &&
                found.manage.IsEnabled() &&
                found.manage.FocusState() == xaml::FocusState::Unfocused &&
                winrt::unbox_value<winrt::hstring>(found.manage.Content()) ==
                    L"Manage Profiles" &&
                found.count && found.count.IsLoaded() &&
                found.count.ActualHeight() > 0 &&
                found.count.Text() == (index ? L"Spaces using this profile: 0"
                                             : L"Spaces using this profile: 2"),
            "wrong management menu or count");
  }

  void Exercise() { Capture(); }

  winrt::fire_and_forget Capture() {
    try {
      winrt::apartment_context ui;
      auto compositor =
          xaml::Hosting::ElementCompositionPreview::GetElementVisual(panel)
              .Compositor();
      for (bool dark : {false, true}) {
        const auto theme =
            dark ? xaml::ElementTheme::Dark : xaml::ElementTheme::Light;
        for (int width : {560, 460}) {
          panel.Width(width + 50);
          Create(width, theme);
          const int rasterWidth = width + 50;
          for (int index : {0, 1}) {
            Select(index);
            for (int turn = 0; turn < 2; ++turn) {
              surface.UpdateLayout();
              co_await compositor.RequestCommitAsync();
              co_await winrt::resume_after(std::chrono::milliseconds(100));
              co_await ui;
              Require(!window.Visible(), "capture window became visible");
            }
            phase = "render header";
            Verify(width, theme, index);
            xaml::Media::Imaging::RenderTargetBitmap bitmap;
            co_await bitmap.RenderAsync(surface);
            const auto pixels = co_await bitmap.GetPixelsAsync();
            Verify(width, theme, index);
            std::fprintf(stderr, "step=raster %dx%d bytes=%u expected=%dx%d\n",
                         bitmap.PixelWidth(), bitmap.PixelHeight(),
                         pixels.Length(), rasterWidth, height);
            Require(bitmap.PixelWidth() == rasterWidth &&
                        bitmap.PixelHeight() == height &&
                        pixels.Length() == rasterWidth * height * 4u,
                    "unexpected raster dimensions");
            Write(pixels, rasterWidth, dark, index);
          }
          panel.Children().Clear();
          surface.Children().Clear();
          native.reset();
          picker = nullptr;
          if (candidate.host)
            candidate.Dispose();
          surface = nullptr;
        }
      }
      Later(&Probe::Complete);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Write(const winrt::Windows::Storage::Streams::IBuffer& pixels,
             int width,
             bool dark,
             int index) const {
    using namespace winrt::Windows;
    const auto version =
        System::Profile::AnalyticsInfo::VersionInfo().DeviceFamilyVersion();
    const auto language = winrt::to_string(panel.Language());
    Require(!language.empty() &&
                !UI::ViewManagement::AccessibilitySettings().HighContrast(),
            "expected a language and normal contrast");
    Require(std::printf("%s %s normal %s 100 %s %s %d %d %d\n",
                        winrt::to_string(version).c_str(), language.c_str(),
                        UI::ViewManagement::UISettings().AnimationsEnabled()
                            ? "normal"
                            : "reduced",
                        reference ? "main" : "candidate",
                        dark ? "dark" : "light", index, width, height) > 0 &&
                std::fwrite(pixels.data(), 1, pixels.Length(), stdout) ==
                    pixels.Length(),
            "write profile raster");
  }

  void Complete() {
    Require(std::fflush(stdout) == 0 && !std::ferror(stdout), "output");
    Shutdown();
  }
};
}  // namespace

int wmain(int argc, wchar_t** argv) {
  Require(argc == 2 && _setmode(_fileno(stdout), _O_BINARY) != -1,
          "binary capture mode");
  const std::wstring_view mode = argv[1];
  Require(mode == L"--main" || mode == L"--candidate", "invalid capture mode");
  reference = mode == L"--main";
  RunHidden<Probe>();
  std::fputs("PASS: hidden WinUI Profiles capture\n", stderr);
  return 0;
}
