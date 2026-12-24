#ifndef AVEN_WINDOWS_WINUI_ICON_PICKER_H_
#define AVEN_WINDOWS_WINUI_ICON_PICKER_H_

#include <array>
#include <functional>
#include <memory>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Windows.System.h>

#include "../../desktop/icons/space_icons.h"
#include "SidebarStyle.h"

namespace aven::winui {

using SpaceIconOption = icons::WideSpaceIcon;
inline constexpr auto& kSpaceIcons = icons::kWideSpaceIcons;

inline FrameworkElement SpaceIcon(std::wstring_view symbol,
                                  const SolidColorBrush& foreground,
                                  double size) {
  const wchar_t* glyph =
      icons::FontGlyph(symbol.empty() ? L"circle.fill" : symbol);
  if (!glyph) {
    const auto option = std::ranges::find_if(
        kSpaceIcons, [symbol](const SpaceIconOption& candidate) {
          const std::wstring_view name = candidate.symbol;
          return name == symbol || (name.starts_with(symbol) &&
                                    name.substr(symbol.size()) == L".fill");
        });
    if (option != kSpaceIcons.end())
      glyph = icons::FontGlyph(option->symbol);
  }
  if (glyph) {
    auto icon = Glyph(glyph, size);
    if (foreground)
      icon.Foreground(foreground);
    return icon;
  }
  TextBlock custom;
  custom.Text(hstring(symbol));
  custom.FontSize(size);
  if (foreground)
    custom.Foreground(foreground);
  custom.TextTrimming(TextTrimming::CharacterEllipsis);
  return custom;
}

inline const SpaceIconOption* IconPreset(std::wstring_view value) {
  const auto found =
      std::ranges::find(kSpaceIcons, value, &SpaceIconOption::symbol);
  return found == kSpaceIcons.end() ? nullptr : &*found;
}

// Keep catalog keys out of the editable field. Only the owning form commits
// the draft, so a dismissed flyout or dialog never writes to the workspace.
class IconPicker : public std::enable_shared_from_this<IconPicker> {
 public:
  static std::shared_ptr<IconPicker> Create(std::wstring_view value,
                                            const wchar_t* reset_label,
                                            const wchar_t* fallback = L"") {
    auto picker = std::make_shared<IconPicker>();
    picker->Build(reset_label, fallback);
    picker->Set(value);
    return picker;
  }

  StackPanel view;
  TextBox emoji;
  std::function<void()> changed;

  bool EmojiPopupOpen() const {
    return emoji_flyout_ && emoji_flyout_.IsOpen();
  }

  bool DismissEmojiPopup() {
    if (!EmojiPopupOpen())
      return false;
    emoji_flyout_.Hide();
    return true;
  }

  bool OwnsEmojiPopup(const UIElement& child) const {
    if (!child || !EmojiPopupOpen() || !view.IsLoaded() ||
        child.XamlRoot() != view.XamlRoot())
      return false;
    const auto presenter = child.try_as<FlyoutPresenter>();
    return presenter && emoji_panel_ && presenter.Content() == emoji_panel_ &&
           emoji_flyout_.Content() == emoji_panel_;
  }

  hstring Value() const {
    return selected_ ? hstring(selected_->symbol) : emoji.Text();
  }

  void Set(std::wstring_view value, bool reveal = true) {
    updating_ = true;
    Select(IconPreset(value));
    emoji.Text(selected_ ? hstring{} : hstring(value));
    updating_ = false;
    if (reveal && scroll_.IsLoaded())
      Reveal();
  }

 private:
  using Toggle = Microsoft::UI::Xaml::Controls::Primitives::ToggleButton;
  static constexpr int kColumns = 6;
  static constexpr double kTile = 34;
  static constexpr double kGap = 5;
  static constexpr double kHeight = 5 * (kTile + kGap) - kGap;

  static Grid Tiles(int count) {
    Grid grid;
    grid.ColumnSpacing(kGap);
    grid.RowSpacing(kGap);
    for (int i = 0; i < kColumns; ++i)
      grid.ColumnDefinitions().Append(ColumnDefinition());
    for (int i = 0; i < count; i += kColumns)
      grid.RowDefinitions().Append(RowDefinition());
    return grid;
  }

  static void Place(const Grid& grid,
                    const Control& tile,
                    int index,
                    const wchar_t* name) {
    Name(tile, name);
    ToolTipService::SetToolTip(tile, box_value(name));
    tile.Padding({0, 0, 0, 0});
    tile.MinWidth(0);
    tile.Height(kTile);
    tile.HorizontalAlignment(HorizontalAlignment::Stretch);
    Grid::SetColumn(tile, index % kColumns);
    Grid::SetRow(tile, index / kColumns);
    grid.Children().Append(tile);
  }

  void Select(const SpaceIconOption* preset) {
    if (selected_ && selected_ != preset)
      tiles_[selected_ - kSpaceIcons.data()].IsChecked(false);
    selected_ = preset;
    if (selected_)
      tiles_[selected_ - kSpaceIcons.data()].IsChecked(true);
  }

  void Reveal() {
    const auto row =
        selected_ ? (selected_ - kSpaceIcons.data()) / kColumns : 0;
    scroll_.ChangeView(nullptr, std::max(0.0, (row - 2.0) * (kTile + kGap)),
                       nullptr, true);
  }

  void Choose(std::wstring_view value) {
    Set(value, false);
    if (changed)
      changed();
  }

  void MoveFocus(int index, const Input::KeyRoutedEventArgs& args) {
    using Key = Windows::System::VirtualKey;
    int next = index;
    switch (args.Key()) {
      case Key::Left:
        --next;
        break;
      case Key::Right:
        ++next;
        break;
      case Key::Up:
        next -= kColumns;
        break;
      case Key::Down:
        next += kColumns;
        break;
      case Key::Home:
        next = 0;
        break;
      case Key::End:
        next = static_cast<int>(tiles_.size()) - 1;
        break;
      default:
        return;
    }
    args.Handled(true);
    if (next >= 0 && next < static_cast<int>(tiles_.size()))
      tiles_[next].Focus(FocusState::Keyboard);
  }

  void Build(const wchar_t* reset_label, const wchar_t* fallback) {
    const auto weak = weak_from_this();
    view.Spacing(10);
    auto grid = Tiles(static_cast<int>(kSpaceIcons.size()));
    // The catalog is one stop in a form, with arrow navigation inside it.
    grid.TabFocusNavigation(Input::KeyboardNavigationMode::Once);
    grid.Margin({0, 0, 10, 0});
    for (int i = 0; i < static_cast<int>(kSpaceIcons.size()); ++i) {
      const auto& option = kSpaceIcons[i];
      auto& button = tiles_[i];
      button.Content(NamedGlyph(option.symbol, 17));
      button.KeyDown([weak, i](auto&&, const Input::KeyRoutedEventArgs& args) {
        if (auto picker = weak.lock())
          picker->MoveFocus(i, args);
      });
      button.Click([weak, i](auto&&, auto&&) {
        if (auto picker = weak.lock())
          picker->Choose(kSpaceIcons[i].symbol);
      });
      Place(grid, button, i, option.name);
    }
    Name(scroll_, L"Icons");
    scroll_.Height(kHeight);
    scroll_.Content(grid);
    scroll_.Loaded([weak](auto&&, auto&&) {
      if (auto picker = weak.lock())
        picker->Reveal();
    });
    view.Children().Append(scroll_);

    Grid footer;
    footer.ColumnSpacing(6);
    for (int width : {0, 68, 36}) {
      ColumnDefinition column;
      if (width)
        column.Width({static_cast<double>(width), GridUnitType::Pixel});
      footer.ColumnDefinitions().Append(column);
    }
    Button reset;
    reset.Content(box_value(reset_label));
    reset.HorizontalAlignment(HorizontalAlignment::Left);
    reset.Click([weak, value = hstring(fallback)](auto&&, auto&&) {
      if (auto picker = weak.lock())
        picker->Choose(value);
    });
    footer.Children().Append(reset);
    Name(emoji, L"Emoji");
    emoji.PlaceholderText(L"Emoji");
    emoji.TextAlignment(TextAlignment::Center);
    emoji.MinWidth(0);
    emoji.Padding({4, 4, 4, 4});
    emoji.GotFocus([](const auto& sender, auto&&) {
      sender.template as<TextBox>().SelectAll();
    });
    emoji.TextChanged([weak](auto&&, auto&&) {
      if (auto picker = weak.lock(); picker && !picker->updating_) {
        if (!picker->emoji.Text().empty())
          picker->Select(nullptr);
        if (picker->changed)
          picker->changed();
      }
    });
    Grid::SetColumn(emoji, 1);
    footer.Children().Append(emoji);
    Button choose;
    Name(choose, L"Choose Emoji");
    ToolTipService::SetToolTip(choose, box_value(L"Choose Emoji"));
    choose.Content(NamedGlyph(L"face.smiling", 17));
    choose.Padding({0, 0, 0, 0});
    choose.Width(36);
    choose.Height(32);
    emoji_flyout_ = EmojiFlyout();
    choose.Flyout(emoji_flyout_);
    Grid::SetColumn(choose, 2);
    footer.Children().Append(choose);
    view.Children().Append(footer);
  }

  Flyout EmojiFlyout() {
    static constexpr const wchar_t* choices[] = {
        L"😀", L"🥳", L"👋", L"❤️",  L"✨", L"🌈", L"🌿", L"🍿",
        L"🎨", L"🎮", L"🎵", L"✈️",  L"💻", L"🛠️",  L"📚", L"🏠",
        L"💼", L"⭐️", L"🔖", L"🧪", L"💬", L"📰", L"🛒", L"📁"};
    Flyout flyout;
    StackPanel panel;
    panel.Spacing(10);
    panel.Width(246);
    auto grid = Tiles(static_cast<int>(std::size(choices)));
    for (int i = 0; i < static_cast<int>(std::size(choices)); ++i) {
      Button button;
      button.Content(box_value(choices[i]));
      button.FontSize(19);
      button.Click([weak = weak_from_this(), popup = make_weak(flyout), i](
                       auto&&, auto&&) {
        if (auto menu = popup.get())
          menu.Hide();
        if (auto picker = weak.lock())
          picker->Choose(choices[i]);
      });
      Place(grid, button, i, choices[i]);
    }
    panel.Children().Append(grid);
    TextBlock hint;
    hint.Text(
        L"For more emoji, focus the emoji field and press Windows + period.");
    hint.TextWrapping(TextWrapping::Wrap);
    hint.FontSize(12);
    panel.Children().Append(hint);
    emoji_panel_ = panel;
    flyout.Content(panel);
    return flyout;
  }

  Flyout emoji_flyout_{nullptr};
  StackPanel emoji_panel_{nullptr};
  ScrollViewer scroll_;
  std::array<Toggle, kSpaceIcons.size()> tiles_;
  const SpaceIconOption* selected_ = nullptr;
  bool updating_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_ICON_PICKER_H_
