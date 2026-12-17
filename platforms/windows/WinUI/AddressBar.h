#ifndef AVEN_WINDOWS_WINUI_ADDRESS_BAR_H_
#define AVEN_WINDOWS_WINUI_ADDRESS_BAR_H_

#include <string>

#include "SidebarStyle.h"

namespace aven::winui {

class AddressBar {
 public:
  explicit AddressBar(const SidebarStyle& style) {
    root_.Background(style.address());
    root_.CornerRadius(Radius(appearance::kAddressCornerRadius));
    button_ = style.MakeButton(L"Address bar");
    button_.Height(appearance::kAddressHeight);
    button_.HorizontalAlignment(HorizontalAlignment::Stretch);
    button_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button_.Padding({13, 0, 5, 0});
    ColumnDefinition icon_column, text_column;
    icon_column.Width({1, GridUnitType::Auto});
    label_.ColumnDefinitions().Append(icon_column);
    label_.ColumnDefinitions().Append(text_column);
    lock_ = Glyph(L"\uE785", 13);
    lock_.Margin({0, 0, 7, 0});
    lock_.Foreground(Brush({255, 215, 67, 70}));
    Automation::AutomationProperties::SetAccessibilityView(
        lock_, Automation::Peers::AccessibilityView::Raw);
    label_.Children().Append(lock_);
    address_.FontSize(13);
    address_.FontWeight(Windows::UI::Text::FontWeight{500});
    address_.Foreground(style.secondary());
    address_.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(address_, 1);
    label_.Children().Append(address_);
    button_.Content(label_);
    root_.Child(button_);
  }

  void ConfigureForTitleBar() const {
    button_.Height(appearance::kSidebarHeaderButtonSize);
    button_.Padding({5, 0, 5, 0});
    // Center the visible URL, leaving the security glyph on its own axis.
    address_.VerticalAlignment(VerticalAlignment::Center);
    address_.Margin({0, 0, 0, 2});
  }

  void Update(const hstring& address, bool insecure) {
    address_.Text(address);
    lock_.Visibility(insecure ? Visibility::Visible : Visibility::Collapsed);
    Name(button_, insecure
                      ? hstring(std::wstring(L"Not secure, ") + address.c_str())
                      : address);
    Automation::AutomationProperties::SetHelpText(
        button_,
        insecure ? L"Connection is not secure" : L"Open Location (Ctrl+L)");
    ToolTipService::SetToolTip(button_, box_value(address));
  }

  Border Root() const { return root_; }
  Button Control() const { return button_; }

 private:
  Border root_;
  Button button_{nullptr};
  Grid label_;
  TextBlock address_;
  FontIcon lock_{nullptr};
};

}  // namespace aven::winui

#endif
