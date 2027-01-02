// Inactive, synthetic Library, Profiles, icon presets or sidebar rows.
// Capture only this XAML grid.
#if defined(AVEN_EMPTY_DOWNLOADS_CAPTURE) || defined(AVEN_FOOTER_CAPTURE)
// Native Library and download UI query classic COM identity. Declare it before
// C++/WinRT.
#include <unknwn.h>
#pragma comment(lib, "comctl32.lib")
#endif
#include "WinFixture.h"
#include "../ProfileCapture.h"
#ifdef AVEN_NEW_TAB_CAPTURE
#include "../NewTabCapture.h"
#endif

#include <chrono>
#include <cmath>
#include <cstring>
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
#include "SidebarStyle.h"
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
#include "../../native/DownloadProbe.h"
#include "LibraryView.h"

namespace aven::winui {
struct SidebarSpacesTest {
  SidebarStyle style;
  std::unique_ptr<LibraryView> library;

  Grid Create(bool dark) {
    using Color = winrt::Windows::UI::Color;
    style.Apply(dark ? Color{255, 245, 247, 250} : Color{255, 26, 32, 43},
                false);
    library = std::make_unique<LibraryView>(style);
    library->BindMedia(
        nullptr,
        [](void*, MediaLibraryAction, uint64_t, const wchar_t*) -> bool {
          Finish(1, "unexpected Library action");
        },
        nullptr);
    // Same settled results path as UpdateMedia, without Open, focus, or
    // the sibling rail and preview. Keep the owner alive until unmount.
    library->ApplySection(LibrarySection::kDownloads, L"");
    library->SetDownloadResultsMessage(0, L"No Downloads Yet");
    auto panel = library->panel_;
    uint32_t position{};
    auto children = library->surface_.Children();
    Require(children.IndexOf(panel, position), "missing Library panel");
    children.RemoveAt(position);
    return panel;
  }
};
}  // namespace aven::winui
#elif defined(AVEN_FOOTER_CAPTURE)
#include "../FooterCapture.h"
#pragma comment(lib, "shcore.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "gdi32.lib")
#include "DownloadViews.h"
#include "SidebarSpaces.h"

namespace aven::winui {
struct FooterOwner {
  SidebarStyle style;
  std::unique_ptr<DownloadViews> transfers;
  std::unique_ptr<SidebarSpaces> sidebar;

  Grid Create(bool dark, int state) {
    using Color = winrt::Windows::UI::Color;
    style.Apply(dark ? Color{255, 245, 247, 250} : Color{255, 26, 32, 43},
                false);
    transfers = std::make_unique<DownloadViews>(
        style, nullptr,
        [](auto, auto) { Finish(1, "unexpected download action"); },
        [] { return false; });
    sidebar = std::make_unique<SidebarSpaces>(
        style, [](auto, auto, auto) { Finish(1, "unexpected Space action"); },
        [] { Finish(1, "unexpected New Tab"); }, [] { return false; },
        [](bool) {}, [](const Button&) {}, true, transfers->Control());
    const bool home = (state & 1) != 0;
    const SidebarRowDisplay spaces[] = {
        {SidebarRowKind::kSpace, "work", L"Work", L"briefcase.fill", !home,
         false, false},
        {SidebarRowKind::kSpace, "home", L"Home", L"house.fill", home, false,
         false}};
    sidebar->SetLeft((state & 2) == 0);
    sidebar->Update(spaces);
    return sidebar->Footer();
  }
};
}  // namespace aven::winui
#elif defined(AVEN_REGULAR_TAB_CAPTURE)
#include "../RegularTabCapture.h"
#include "SidebarSpaces.h"

namespace aven::winui {
struct SidebarSpacesTest {
  SidebarStyle style;
  std::unique_ptr<SidebarSpaces> sidebar;
  SidebarSpaces::RowControls visual;

  Grid Create(bool dark, int index) {
    using Color = winrt::Windows::UI::Color;
    style.Apply(dark ? Color{255, 245, 247, 250} : Color{255, 26, 32, 43},
                false);
    sidebar = std::make_unique<SidebarSpaces>(
        style, [](auto, auto, auto) { Finish(1, "unexpected tab action"); },
        [] {}, [] { return false; }, [](bool) {}, [](const Button&) {}, true,
        nullptr);
    SidebarSpaces::Row row{};
    row.kind = SidebarRowKind::kRegular;
    row.id = "example";
    row.title = L"Example";
    row.selected = index == 1;
    if (index == 2)
      sidebar->batch_ids_.insert(row.id);
    auto root = sidebar->TabRow(row, visual, false);
    sidebar->RefreshTabVisual(row, visual, false);
    return root;
  }

  void Verify() const {
    const auto& close = visual.close;
    Require(close && close.IsLoaded() && close.Opacity() == 0 &&
                close.Visibility() == Visibility::Visible &&
                visual.button.Padding().Right == 40 && !visual.quick_view,
            "unexpected native Close slot");
    const auto icon = visual.tab.icon.root.Children().GetAt(0).as<FontIcon>();
    Require(icon.IsLoaded() && icon.Glyph() == L"\uE774" &&
                icon.FontFamily().Source() == SharedIconFont().Source(),
            "unexpected native globe");
  }
};
}  // namespace aven::winui
#endif

namespace {
using Tree = xaml::Media::VisualTreeHelper;
using AX = xaml::Automation::AutomationProperties;
#if (defined(AVEN_NEW_TAB_CAPTURE) + defined(AVEN_PRESET_CAPTURE) + \
     defined(AVEN_REGULAR_TAB_CAPTURE) +                            \
     defined(AVEN_EMPTY_DOWNLOADS_CAPTURE) + defined(AVEN_FOOTER_CAPTURE)) > 1
#error Select only one collector
#endif
#ifdef AVEN_FOOTER_CAPTURE
constexpr bool footer = true;
#else
constexpr bool footer = false;
#endif
#ifdef AVEN_REGULAR_TAB_CAPTURE
constexpr bool regularTab = true;
#else
constexpr bool regularTab = false;
#endif
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
constexpr bool downloads = true;
#else
constexpr bool downloads = false;
#endif
#ifdef AVEN_NEW_TAB_CAPTURE
constexpr bool newTab = true;
constexpr bool presets = false;
constexpr int widths[] = {300, 244};
constexpr auto createRoot = [](uint32_t platform, int width, int) {
  return aven_new_tab_capture_create(platform, static_cast<float>(width));
};
#else
constexpr bool newTab = false;
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
constexpr bool presets = false;
constexpr int widths[] = {420};
constexpr auto createRoot = [](uint32_t platform, int, int) {
  constexpr char window[] = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
  return aven_download_empty_probe_create(
      {reinterpret_cast<const uint8_t*>(window), sizeof(window) - 1}, platform);
};
#elif defined(AVEN_FOOTER_CAPTURE)
constexpr bool presets = false;
constexpr int widths[] = {320};
constexpr auto createRoot = [](uint32_t platform, int, int index) {
  return aven_footer_capture_create(platform, static_cast<uint32_t>(index));
};
#elif defined(AVEN_REGULAR_TAB_CAPTURE)
constexpr bool presets = false;
constexpr int widths[] = {300, 244};
constexpr auto createRoot = [](uint32_t platform, int width, int index) {
  return aven_regular_tab_capture_create(platform, static_cast<float>(width),
                                         static_cast<uint32_t>(index));
};
#elif defined(AVEN_PRESET_CAPTURE)
constexpr bool presets = true;
constexpr auto createRoot = aven_preset_capture_create;
constexpr int widths[] = {412, 360};
#else
constexpr bool presets = false;
constexpr auto createRoot = aven_profile_capture_create;
constexpr int widths[] = {560, 460};
#endif
#endif
constexpr bool fullSurface = footer || regularTab || newTab || downloads;
constexpr int stateCount = footer ? 4 : regularTab ? 3 : fullSurface ? 1 : 2;
constexpr int margin = fullSurface ? 0 : 50;
constexpr int contentHeight =
    footer       ? aven::desktop::appearance::kSidebarFooterReservedHeight
    : downloads  ? 400
    : regularTab ? 37
    : newTab     ? 36
    : presets    ? 190
                 : 176;
constexpr int logicalHeight = footer ? 44 : contentHeight;
constexpr int height = fullSurface ? contentHeight : 216;
constexpr int inset = (height - contentHeight) / 2;
constexpr auto& catalog = aven::winui::kSpaceIcons;
static_assert(std::wstring_view(catalog[0].name) == L"Circle" &&
              std::wstring_view(catalog[32].name) == L"Person");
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
  auto checkGlyph = [&](const wchar_t* glyph) {
    Require(glyph && glyph[0] && !glyph[1], "missing profile icon");
    const UINT32 code = glyph[0];
    UINT16 index{};
    winrt::check_hresult(face->GetGlyphIndices(&code, 1, &index));
    Require(index != 0, "profile glyph unavailable");
  };
  if (downloads) {
    checkGlyph(aven::icons::FontGlyph(L"magnifyingglass"));
    checkGlyph(aven::icons::FontGlyph(L"line.3.horizontal.decrease.circle"));
    checkGlyph(aven::icons::FontGlyph(L"arrow.down.circle"));
  } else if (footer) {
    for (auto symbol :
         {L"briefcase.fill", L"house.fill", L"books.vertical", L"plus"})
      checkGlyph(aven::icons::FontGlyph(symbol));
    checkGlyph(L"\uE710");
  } else if (regularTab) {
    checkGlyph(L"\uE774");
    checkGlyph(aven::icons::FontGlyph(L"globe"));
  } else if (newTab) {
    checkGlyph(L"\uE710");  // SidebarStyle.h, the catalog's plus alias.
    checkGlyph(aven::icons::FontGlyph(L"plus"));
  } else if (presets) {
    for (const auto& icon : catalog)
      checkGlyph(aven::icons::FontGlyph(icon.symbol));
  } else {
    checkGlyph(aven::icons::FontGlyph(L"person.crop.circle.fill"));
  }
}

struct PresetGrid {
  const winrt::hstring family = aven::winui::SharedIconFont().Source();
  controls::ScrollViewer scroll{nullptr};
  controls::Control selected{nullptr};
  size_t count = 0;

  void Inspect(const xaml::DependencyObject& node) {
    if (auto viewer = node.try_as<controls::ScrollViewer>()) {
      Require(!scroll, "multiple preset viewports");
      scroll = viewer;
      Inspect(scroll.Content().as<xaml::DependencyObject>());
      return;
    }
    if (auto tile = node.try_as<controls::Primitives::ButtonBase>()) {
      Require(scroll && count < catalog.size() && tile.IsLoaded() &&
                  tile.IsEnabled() &&
                  tile.FocusState() == xaml::FocusState::Unfocused &&
                  AX::GetName(tile) == catalog[count].name,
              "unexpected preset tile");
      const auto glyph = aven::icons::FontGlyph(catalog[count++].symbol);
      bool marked;
      if (reference) {
        const auto toggle = tile.as<controls::Primitives::ToggleButton>();
        const auto icon = toggle.Content().as<controls::FontIcon>();
        Require(toggle.IsChecked() && icon.Glyph() == glyph &&
                    icon.FontFamily().Source() == family,
                "wrong native glyph");
        marked = toggle.IsChecked().Value();
      } else {
        const auto children = tile.Content().as<controls::Canvas>().Children();
        Require(children.Size() == 1, "missing preset artwork");
        const auto icon = children.GetAt(0).as<controls::TextBlock>();
        Require(icon.Text() == glyph && icon.FontFamily().Source() == family,
                "wrong Eidos glyph");
        const auto toggle = tile.as<controls::Primitives::ToggleButton>();
        Require(toggle.IsChecked() != nullptr, "indeterminate Eidos preset");
        marked = toggle.IsChecked().Value();
      }
      if (marked) {
        Require(!selected, "multiple selected presets");
        selected = tile;
      }
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }

  void Verify(int width, int index, const uint8_t* pixels) const {
    Require(scroll && scroll.IsLoaded() && scroll.ActualWidth() == width &&
                scroll.ViewportHeight() == contentHeight &&
                scroll.ScrollableHeight() > 0 && count == catalog.size() &&
                selected &&
                AX::GetName(selected) == catalog[index ? 32 : 0].name,
            "wrong preset viewport or selection");
    const auto content = scroll.Content().as<xaml::UIElement>();
    const auto point =
        selected.TransformToVisual(content).TransformPoint({0, 0});
    const double x = point.X - scroll.HorizontalOffset();
    const double y = point.Y - scroll.VerticalOffset();
    const double w = selected.ActualWidth(), h = selected.ActualHeight();
    Require(x >= 0 && y >= 0 && w >= 24 && h >= 24 && x + w <= width &&
                y + h <= contentHeight &&
                selected.Visibility() == xaml::Visibility::Visible,
            "selected preset not fully visible");
    if (!reference) {
      Require(AX::GetName(scroll) == L"Icons", "missing Icons viewport");
      if (index)
        Require(std::abs(y + h / 2 - contentHeight / 2.) <= 1,
                "Eidos Person tile not centered");
    }
    if (!pixels)
      return;
    // Reject blank artwork within the selected tile, away from its border.
    // Never modify or crop any pixel sent to the comparator.
    const int left = 25 + static_cast<int>(x + w / 2) - 10;
    const int top = inset + static_cast<int>(y + h / 2) - 10;
    const int stride = 4 * (width + margin);
    const auto start = pixels + top * stride + left * 4;
    for (int row = 0; row < 20; ++row)
      for (int col = 0; col < 20; ++col)
        if (std::memcmp(start, start + row * stride + col * 4, 4))
          return;
    Finish(1, "blank selected preset artwork");
  }
};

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

// Same opaque untinted surface and normal-contrast foreground as
// BrowserBackground::Apply. Both roots render over the same solid brush.
using Rgba = winrt::Windows::UI::Color;
Rgba Background(xaml::ElementTheme theme) {
  return theme == xaml::ElementTheme::Dark
             ? aven::winui::Color(aven::desktop::appearance::kDarkBackground)
             : Rgba{255, 255, 255, 255};
}

struct NewTabRow {
  controls::Button button{nullptr};

  void Inspect(const xaml::DependencyObject& node) {
    if (auto found = node.try_as<controls::Button>()) {
      Require(!button, "duplicate New Tab button");
      button = found;
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }

  void Verify(const controls::Grid& surface,
              int width,
              xaml::ElementTheme theme,
              const uint8_t* pixels) const {
    Require(button && button.IsLoaded() && button.IsEnabled() &&
                button.FocusState() == xaml::FocusState::Unfocused &&
                button.ActualTheme() == theme &&
                AX::GetName(button) == L"New Tab" &&
                button.ActualWidth() == width && button.ActualHeight() == 36,
            "unexpected New Tab button");
    const auto point = button.TransformToVisual(surface).TransformPoint({0, 0});
    Require(point.X == 0 && point.Y == 0, "New Tab row offset");
    const auto children = button.Content().as<controls::Panel>().Children();
    Require(children.Size() == 2, "unexpected New Tab contents");
    const auto title = children.GetAt(1).as<controls::TextBlock>();
    Require(title.IsLoaded() && title.Text() == L"New Tab" &&
                title.FontSize() == 13 && title.ActualWidth() > 0,
            "wrong New Tab label");
    const auto family = aven::winui::SharedIconFont().Source();
    if (reference) {
      const auto icon = children.GetAt(0).as<controls::FontIcon>();
      Require(icon.IsLoaded() && icon.Glyph() == L"\uE710" &&
                  icon.FontSize() == 15 && icon.FontFamily().Source() == family,
              "wrong native plus");
    } else {
      const auto icon = children.GetAt(0).as<controls::TextBlock>();
      Require(icon.IsLoaded() &&
                  icon.Text() == aven::icons::FontGlyph(L"plus") &&
                  icon.FontSize() == 15 && icon.FontFamily().Source() == family,
              "wrong Eidos plus");
    }
    if (!pixels)
      return;
    const auto bg = Background(theme);
    const uint8_t expected[] = {bg.B, bg.G, bg.R, 255};
    Require(!std::memcmp(pixels, expected, 4), "unexpected New Tab background");
    bool plus = false, text = false;
    for (int y = 0; y < height; ++y)
      for (int x = 0; x < width; ++x) {
        const auto pixel = pixels + 4 * (y * width + x);
        Require(pixel[3] == 255, "nonopaque New Tab capture");
        if (std::memcmp(pixel, expected, 4)) {
          plus |= x >= 8 && x < 33;
          text |= x >= 37 && x < 125;
        }
      }
    Require(plus && text, "blank New Tab artwork or title");
  }
};

#ifdef AVEN_REGULAR_TAB_CAPTURE
struct RegularTabRow {
  controls::Button button{nullptr};
  controls::TextBlock title{nullptr}, globe{nullptr};

  void Inspect(const xaml::DependencyObject& node) {
    if (const auto found = node.try_as<controls::Button>()) {
      if (found.Opacity() == 0 && reference)
        return;
      Require(!button, "extra regular tab button");
      button = found;
    }
    if (const auto label = node.try_as<controls::TextBlock>()) {
      if (label.Text() == L"Example")
        title = label;
      else if (label.Text() == aven::icons::FontGlyph(L"globe"))
        globe = label;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }

  void Verify(const controls::Grid& surface,
              int width,
              xaml::ElementTheme theme,
              int index,
              const uint8_t* pixels) const {
    constexpr const wchar_t* names[] = {L"Example", L"Example, Active",
                                        L"Example, In tab selection"};
    Require(button && button.IsLoaded() && button.IsEnabled() &&
                button.FocusState() == xaml::FocusState::Unfocused &&
                button.ActualTheme() == theme &&
                button.ActualWidth() == width &&
                button.ActualHeight() == height &&
                AX::GetName(button) == names[reference ? 0 : index],
            "wrong regular tab button");
    const auto point = button.TransformToVisual(surface).TransformPoint({0, 0});
    Require(point.X == 0 && point.Y == 0 && title && title.IsLoaded() &&
                title.FontSize() == 13 && title.ActualWidth() > 0 &&
                title.FontWeight().Weight == (index == 1 ? 500 : 400),
            "wrong regular tab title or bounds");
    if (!reference)
      Require(globe && globe.IsLoaded() &&
                  globe.FontFamily().Source() ==
                      aven::winui::SharedIconFont().Source(),
              "missing Eidos globe");
    if (!pixels)
      return;
    const auto bg = Background(theme);
    const uint8_t expected[] = {bg.B, bg.G, bg.R, 255};
    Require(!std::memcmp(pixels, expected, 4), "unexpected sidebar background");
    const auto center = pixels + 4 * ((height / 2) * width + width / 2);
    Require((std::memcmp(center, expected, 4) != 0) == (index != 0),
            "unexpected regular tab selection background");
    bool iconInk = false, titleInk = false;
    for (int y = 0; y < height; ++y) {
      const auto line = pixels + 4 * y * width;
      const auto fill = line + 4 * (width / 2);
      for (int x = 0; x < width; ++x) {
        const auto pixel = line + 4 * x;
        Require(pixel[3] == 255, "nonopaque regular tab");
        if (std::memcmp(pixel, fill, 4)) {
          iconInk |= x >= 12 && x < 30;
          titleInk |= x >= 37 && x < 110;
        }
      }
    }
    Require(iconInk && titleInk, "blank regular tab artwork or title");
  }
};
#endif

#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
struct DownloadsPanel {
  controls::TextBox search{nullptr};
  controls::Button filter{nullptr};
  controls::TextBlock title{nullptr}, detail{nullptr};
  xaml::FrameworkElement lens{nullptr}, funnel{nullptr}, arrow{nullptr};

  void Inspect(const xaml::DependencyObject& node) {
    if (auto element = node.try_as<xaml::UIElement>();
        element && element.Visibility() != xaml::Visibility::Visible)
      return;
    if (auto input = node.try_as<controls::TextBox>()) {
      Require(!search && input.Text().empty() && !input.IsReadOnly() &&
                  input.IsEnabled() &&
                  AX::GetName(input) == L"Search Downloads" &&
                  input.PlaceholderText() == L"Search Downloads…" &&
                  input.FocusState() == xaml::FocusState::Unfocused,
              "unexpected Library search state");
      search = input;
      return;
    }
    if (auto button = node.try_as<controls::Button>()) {
      const auto name = AX::GetName(button);
      Require(name != L"Clear Search", "visible clear action");
      if (name == L"Filter Downloads") {
        Require(!filter && button.IsEnabled() &&
                    button.FocusState() == xaml::FocusState::Unfocused,
                "unexpected Library filter state");
        filter = button;
      }
    }
    if (auto label = node.try_as<controls::TextBlock>()) {
      if (label.Text() == L"No Downloads Yet") {
        Require(!title &&
                    AX::GetLiveSetting(label) ==
                        xaml::Automation::Peers::AutomationLiveSetting::Polite,
                "unexpected empty heading");
        title = label;
      } else if (label.Text() == L"Your downloaded files will appear here.") {
        Require(!detail, "duplicate empty description");
        detail = label;
      } else if (!reference) {
        Glyph(label, label.Text());
      }
      return;
    }
    if (auto icon = node.try_as<controls::FontIcon>()) {
      if (reference)
        Glyph(icon, icon.Glyph());
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }

  template <typename T>
  void Glyph(const T& icon, const winrt::hstring& glyph) {
    auto* slot = glyph == L"\uF132"   ? &lens
                 : glyph == L"\uF0DB" ? &funnel
                 : glyph == L"\uF009" ? &arrow
                                      : nullptr;
    if (slot) {
      Require(!*slot && icon.FontFamily().Source() ==
                            aven::winui::SharedIconFont().Source(),
              "duplicate or incorrect Library glyph");
      *slot = icon;
    }
  }

  void Verify(const controls::Grid& surface,
              xaml::ElementTheme theme,
              const uint8_t* pixels) const {
    Require(search && filter && lens && funnel && arrow && title && detail,
            "incomplete Downloads panel");
    auto origin = [&](const xaml::FrameworkElement& element) {
      Require(element.IsLoaded() && element.ActualTheme() == theme &&
                  element.ActualWidth() > 0 && element.ActualHeight() > 0,
              "missing Library content");
      auto p = element.TransformToVisual(surface).TransformPoint({0, 0});
      Require(p.X >= 0 && p.Y >= 0 &&
                  p.X + element.ActualWidth() <= surface.ActualWidth() &&
                  p.Y + element.ActualHeight() <= surface.ActualHeight(),
              "Library content exceeds viewport");
      return p;
    };
    origin(lens);
    origin(funnel);
    Require(origin(search).X + search.ActualWidth() <= origin(filter).X &&
                origin(filter).Y + filter.ActualHeight() <= origin(arrow).Y &&
                origin(arrow).Y + arrow.ActualHeight() <= origin(title).Y &&
                origin(title).Y + title.ActualHeight() <= origin(detail).Y,
            "unexpected Library layout");
    if (!pixels)
      return;
    const auto bg = Background(theme);
    const uint8_t color[] = {bg.B, bg.G, bg.R, 255};
    constexpr int width = widths[0];
    Require(!std::memcmp(pixels, color, 4), "unexpected Library background");
    for (int n = 0; n < width * height; ++n)
      Require(pixels[4 * n + 3] == 255, "nonopaque Downloads capture");
    auto ink = [&](const xaml::FrameworkElement& element) {
      const auto p = origin(element);
      for (int y = static_cast<int>(p.Y); y < p.Y + element.ActualHeight(); ++y)
        for (int x = static_cast<int>(p.X); x < p.X + element.ActualWidth();
             ++x)
          if (std::memcmp(pixels + 4 * (y * width + x), color, 4))
            return true;
      return false;
    };
    Require(ink(funnel) && ink(arrow) && ink(title) && ink(detail),
            "blank Library artwork or text");
  }
};
#endif

#ifdef AVEN_FOOTER_CAPTURE
struct FooterButtons {
  controls::Button found[4]{nullptr, nullptr, nullptr, nullptr};
  static constexpr const wchar_t* labels[] = {L"Downloads", L"Space Work",
                                              L"Space Home", L"Create New"};

  void Inspect(const xaml::DependencyObject& node) {
    if (const auto button = node.try_as<controls::Button>()) {
      for (int i = 0; i < 4; ++i) {
        if (AX::GetName(button) == labels[i]) {
          Require(!found[i], "duplicate footer control");
          found[i] = button;
          return;
        }
      }
      Finish(1, "unexpected footer button");
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Inspect(Tree::GetChild(node, i));
  }

  static bool Glyph(const xaml::DependencyObject& node,
                    const wchar_t* glyph,
                    double size,
                    bool books) {
    const auto family = aven::winui::SharedIconFont().Source();
    if (reference || books) {
      if (auto icon = node.try_as<controls::FontIcon>())
        return (reference || (!icon.IsHitTestVisible() && !icon.IsTabStop() &&
                              !icon.IsTextScaleFactorEnabled())) &&
               icon.IsLoaded() &&
               icon.Visibility() == xaml::Visibility::Visible &&
               icon.Glyph() == glyph && icon.FontSize() == size &&
               icon.FontFamily().Source() == family;
    } else if (auto text = node.try_as<controls::TextBlock>()) {
      return text.IsLoaded() &&
             text.Visibility() == xaml::Visibility::Visible &&
             text.Text() == glyph && text.FontSize() == size &&
             text.FontFamily().Source() == family;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      if (Glyph(Tree::GetChild(node, i), glyph, size, books))
        return true;
    return false;
  }

  void Verify(const controls::Grid& surface,
              xaml::ElementTheme theme,
              int index,
              const uint8_t* pixels) const {
    const bool right = (index & 2) != 0;
    const int selected = 1 + (index & 1);
    const int left[] = {right ? 280 : 12, 128, 164, right ? 12 : 280};
    const wchar_t* glyphs[] = {
        aven::icons::FontGlyph(L"books.vertical"),
        aven::icons::FontGlyph(L"briefcase.fill"),
        aven::icons::FontGlyph(L"house.fill"),
        reference ? L"\uE710" : aven::icons::FontGlyph(L"plus")};
    const double sizes[] = {19., 13., 13., 15.};
    const auto bg = Background(theme);
    const uint8_t expected[] = {bg.B, bg.G, bg.R, 255};
    for (int i = 0; i < 4; ++i) {
      const auto& button = found[i];
      Require(button && button.IsEnabled() && button.IsLoaded() &&
                  button.FocusState() == xaml::FocusState::Unfocused &&
                  button.ActualTheme() == theme && button.ActualWidth() == 28 &&
                  button.ActualHeight() == 28,
              "wrong footer control state");
      const auto point =
          button.TransformToVisual(surface).TransformPoint({0, 0});
      Require(point.X == left[i] && point.Y == 8, "wrong footer placement");
      Require(Glyph(button, glyphs[i], sizes[i], i == 0),
              "missing footer artwork");
      if (!reference && (i == 1 || i == 2))
        Require(
            AX::GetItemStatus(button) == (i == selected ? L"Selected" : L""),
            "wrong footer selection");
      if (pixels) {
        const auto fill = pixels + 4 * (22 * 320 + left[i] + 3);
        Require((std::memcmp(fill, expected, 4) != 0) == (i == selected),
                "wrong footer fill");
        bool ink = false;
        for (int y = 12; y < 32; ++y)
          for (int x = left[i] + 4; x < left[i] + 24; ++x)
            ink |= std::memcmp(pixels + 4 * (y * 320 + x), fill, 4) != 0;
        Require(ink, "blank footer artwork");
      }
    }
    if (pixels) {
      Require(!std::memcmp(pixels, expected, 4),
              "unexpected footer background");
      for (int i = 0; i < 320 * height; ++i)
        Require(pixels[4 * i + 3] == 255, "nonopaque footer");
    }
  }
};
#endif

struct Probe : HiddenHost<Probe> {
#ifdef AVEN_FOOTER_CAPTURE
  std::unique_ptr<aven::winui::FooterOwner> owner;
#endif
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
  std::unique_ptr<aven::winui::SidebarSpacesTest> library;
#endif
#ifdef AVEN_REGULAR_TAB_CAPTURE
  std::unique_ptr<aven::winui::SidebarSpacesTest> tab;
#endif
  controls::Grid surface{nullptr};
  std::shared_ptr<int> life = std::make_shared<int>(0);
  std::unique_ptr<aven::winui::ProfileSettings> native;
  std::shared_ptr<aven::winui::IconPicker> icons;
  controls::ComboBox picker{nullptr};
  FindRoot candidate;

  void Mount() {
    Require(!GetModuleHandleW(L"AvenCoreDesktopBridge.dll"),
            "unexpected browser bridge");
    CheckFontFile();
  }

  void Create(int width, xaml::ElementTheme theme, int index) {
    phase = footer       ? "footer"
            : downloads  ? "empty Downloads"
            : regularTab ? "regular tab"
            : newTab     ? "mount New Tab"
            : presets    ? "mount presets"
                         : "mount header";
    panel.RequestedTheme(theme);
    if (fullSurface) {
      surface = controls::Grid();
      surface.Background(aven::winui::Brush(Background(theme)));
    } else {
      surface = aven::winui::SettingsBackground();
    }
    surface.RequestedTheme(theme);
    surface.HorizontalAlignment(xaml::HorizontalAlignment::Left);
    surface.Width(width + margin);
    surface.Height(height);
    if (!fullSurface)
      surface.Padding({presets ? 25. : 24., inset, presets ? 25. : 26., inset});
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
    if (reference) {
      library = std::make_unique<aven::winui::SidebarSpacesTest>();
      surface.Children().Append(
          library->Create(theme == xaml::ElementTheme::Dark));
      panel.Children().Append(surface);
      return;
    }
#endif
    controls::StackPanel header;
    header.Spacing(12);
#ifdef AVEN_FOOTER_CAPTURE
    // AvenView reserves this whole row around SidebarSpaces::Footer().
    controls::Border reserved;
    reserved.MinHeight(aven::desktop::appearance::kSidebarFooterReservedHeight);
    surface.Children().Append(reserved);
    if (reference) {
      owner = std::make_unique<aven::winui::FooterOwner>();
      reserved.Child(owner->Create(theme == xaml::ElementTheme::Dark, index));
      panel.Children().Append(surface);
      return;
    }
    header.Height(logicalHeight);
    header.VerticalAlignment(xaml::VerticalAlignment::Center);
    reserved.Child(header);
#else
    surface.Children().Append(header);
#endif
#ifdef AVEN_REGULAR_TAB_CAPTURE
    if (reference) {
      tab = std::make_unique<aven::winui::SidebarSpacesTest>();
      header.Children().Append(
          tab->Create(theme == xaml::ElementTheme::Dark, index));
      panel.Children().Append(surface);
      return;
    }
#endif
    if (reference && newTab) {
      aven::winui::SidebarStyle style;
      style.Apply(theme == xaml::ElementTheme::Dark ? Rgba{255, 245, 247, 250}
                                                    : Rgba{255, 26, 32, 43},
                  false);
      header.Children().Append(style.NewTabButton());
    } else if (reference && presets) {
      icons = aven::winui::IconPicker::Create(catalog[index ? 32 : 0].symbol,
                                              L"Use Default");
      // Keep the original scroll, loaded handler, tiles and selected state.
      // Only the sibling emoji/reset footer is outside this comparison.
      const auto children = icons->view.Children();
      Require(children.Size() == 2 &&
                  children.GetAt(0).try_as<controls::ScrollViewer>() &&
                  children.GetAt(1).try_as<controls::Grid>(),
              "unexpected IconPicker structure");
      children.RemoveAt(1);
      header.Children().Append(icons->view);
    } else if (reference) {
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
      auto* app =
          createRoot(2, width, regularTab || footer ? index : contentHeight);
      Require(app != nullptr, "missing capture factory");
      controls::StackPanel slot;
      candidate.Attach(slot, app, this, [](void*, EidosBytes) {
        Finish(1, "unexpected capture intent");
      });
      candidate.root.RequestedTheme(theme);
      Check(eidos_windows_host_resize(candidate.host, static_cast<float>(width),
                                      logicalHeight));
      if (downloads)
        candidate.Snapshot("empty");
      header.Children().Append(slot);
    }
    panel.Children().Append(surface);
  }

  void Select(int index) {
    phase = presets ? "select preset" : "select profile";
    if (native) {
      Require(native->Refresh(rows[index].id), "profile read failed");
      aven::winui::UpdateSettingsProfileOptions(picker, native->profiles());
      picker.SelectedIndex(index);
    } else if (!reference) {
      candidate.Snapshot(index ? "1" : "0");
    }
  }

  void Verify(int width,
              xaml::ElementTheme theme,
              int index,
              const uint8_t* pixels = nullptr) const {
    const auto root = panel.XamlRoot();
    Require(!window.Visible() && root && root.RasterizationScale() == 1 &&
                Tree::GetOpenPopupsForXamlRoot(root).Size() == 0,
            "visible window, popup or unexpected DPI");
    const auto origin = surface.TransformToVisual(panel).TransformPoint({0, 0});
    Require(surface.IsLoaded() && surface.ActualTheme() == theme &&
                origin.X == 0 && origin.Y == 0 &&
                surface.ActualWidth() == width + margin &&
                surface.ActualHeight() == height,
            "capture bounds or theme");
    Require(surface.Children().Size() == 1 &&
                surface.Children()
                        .GetAt(0)
                        .as<xaml::FrameworkElement>()
                        .ActualHeight() <= contentHeight,
            "content exceeds viewport");
#ifdef AVEN_FOOTER_CAPTURE
    const auto reserved = surface.Children().GetAt(0).as<controls::Border>();
    const auto row = reserved.Child().as<xaml::FrameworkElement>();
    Require(reserved.ActualHeight() == height &&
                row.ActualHeight() == (reference ? 36 : logicalHeight) &&
                row.TransformToVisual(surface).TransformPoint({0, 0}).Y == 4,
            "wrong reserved footer row");
    FooterButtons buttons;
    buttons.Inspect(surface);
    buttons.Verify(surface, theme, index, pixels);
    return;
#endif
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
    DownloadsPanel content;
    content.Inspect(surface);
    content.Verify(surface, theme, pixels);
    return;
#endif
#ifdef AVEN_REGULAR_TAB_CAPTURE
    if (tab)
      tab->Verify();
    RegularTabRow regular;
    regular.Inspect(surface);
    regular.Verify(surface, width, theme, index, pixels);
    return;
#endif
    if (newTab) {
      NewTabRow row;
      row.Inspect(surface);
      row.Verify(surface, width, theme, pixels);
      return;
    }
    if (presets) {
      PresetGrid grid;
      grid.Inspect(surface);
      grid.Verify(width, index, pixels);
      const auto offset =
          grid.scroll.TransformToVisual(surface).TransformPoint({0, 0});
      Require(offset.X == 25 && offset.Y == inset &&
                  grid.scroll.ActualTheme() == theme,
              "unexpected preset margins or theme");
      return;
    }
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
        for (int width : widths) {
          panel.Width(width + margin);
          const int rasterWidth = width + margin;
          for (int index = 0; index < stateCount; ++index) {
            // Only Profiles exercise an update on the existing mount.
            if (footer || regularTab || presets || index == 0)
              Create(width, theme, index);
            if (!fullSurface)
              Select(index);
            for (int turn = 0; turn < 2; ++turn) {
              surface.UpdateLayout();
              co_await compositor.RequestCommitAsync();
              co_await winrt::resume_after(std::chrono::milliseconds(100));
              co_await ui;
              Require(!window.Visible(), "capture window became visible");
            }
            phase = footer       ? "render footer"
                    : downloads  ? "empty Downloads"
                    : regularTab ? "regular tab"
                    : newTab     ? "render New Tab"
                    : presets    ? "render presets"
                                 : "render header";
            Verify(width, theme, index);
            xaml::Media::Imaging::RenderTargetBitmap bitmap;
            co_await bitmap.RenderAsync(surface);
            const auto pixels = co_await bitmap.GetPixelsAsync();
            std::fprintf(stderr, "step=raster %dx%d bytes=%u expected=%dx%d\n",
                         bitmap.PixelWidth(), bitmap.PixelHeight(),
                         pixels.Length(), rasterWidth, height);
            Require(bitmap.PixelWidth() == rasterWidth &&
                        bitmap.PixelHeight() == height &&
                        pixels.Length() == rasterWidth * height * 4u,
                    "unexpected raster dimensions");
            Verify(width, theme, index, pixels.data());
            Write(pixels, rasterWidth, dark, index);
            if (fullSurface || presets || index == 1) {
              panel.Children().Clear();
              surface.Children().Clear();
#ifdef AVEN_REGULAR_TAB_CAPTURE
              tab.reset();
#endif
#ifdef AVEN_FOOTER_CAPTURE
              owner.reset();
#endif
#ifdef AVEN_EMPTY_DOWNLOADS_CAPTURE
              library.reset();
#endif
              native.reset();
              icons.reset();
              picker = nullptr;
              if (candidate.host)
                candidate.Dispose();
              surface = nullptr;
            }
          }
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
  std::fputs(footer       ? "PASS: hidden WinUI footer capture\n"
             : downloads  ? "PASS: hidden WinUI empty Downloads capture\n"
             : regularTab ? "PASS: hidden WinUI regular tab capture\n"
             : newTab     ? "PASS: hidden WinUI New Tab capture\n"
             : presets    ? "PASS: hidden WinUI preset capture\n"
                          : "PASS: hidden WinUI Profiles capture\n",
             stderr);
  return 0;
}
