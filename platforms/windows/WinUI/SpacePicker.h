#ifndef AVEN_WINDOWS_WINUI_SPACE_PICKER_H_
#define AVEN_WINDOWS_WINUI_SPACE_PICKER_H_

#include <memory>
#include <span>
#include <string>

#include "../chromium/space_picker_bridge.h"
#include "SidebarStyle.h"
#include "SpaceEditor.h"

namespace aven::winui {

class SpacePicker {
 public:
  explicit SpacePicker(const SidebarStyle& style)
      : style_(style), button_(style.MakeButton(L"Switch Space")) {
    button_.Margin({12, 0, 12, 8});
    button_.Height(36);
    button_.HorizontalAlignment(HorizontalAlignment::Stretch);
    button_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button_.Background(style.result());
    text_.TextTrimming(TextTrimming::CharacterEllipsis);
    text_.VerticalAlignment(VerticalAlignment::Center);
    label_.ColumnSpacing(8);
    ColumnDefinition icon_column;
    icon_column.Width({16, GridUnitType::Pixel});
    label_.ColumnDefinitions().Append(icon_column);
    label_.ColumnDefinitions().Append(ColumnDefinition());
    Grid::SetColumn(text_, 1);
    label_.Children().Append(text_);
    button_.Content(label_);
    button_.Visibility(Visibility::Collapsed);
  }

  Button Control() const { return button_; }

  void Update(std::span<const SidebarRowDisplay> rows,
              void* context,
              SelectSpaceFromPicker select) {
    menu_lifetime_.reset();
    button_.Flyout(nullptr);
    if (!select) {
      button_.Visibility(Visibility::Collapsed);
      return;
    }
    menu_lifetime_ = std::make_shared<int>(0);
    MenuFlyout menu;
    bool has_selection = false;
    for (const auto& row : rows) {
      if (row.kind != SidebarRowKind::kSpace)
        continue;
      MenuFlyoutItem item;
      item.Text(row.title);
      if (row.selected) {
        item.Icon(Glyph(L"\uE73E", 12));
        Automation::AutomationProperties::SetItemStatus(item, L"Selected");
      }
      item.Click(
          [context, select, id = std::string(row.id),
           lifetime = std::weak_ptr<int>(menu_lifetime_)](auto&&, auto&&) {
            if (!lifetime.expired())
              select(context, id.c_str());
          });
      menu.Items().Append(item);
      if (row.selected) {
        if (label_.Children().Size() > 1)
          label_.Children().RemoveAt(1);
        auto symbol = SpaceIcon(row.icon, style_.primary(), 13);
        symbol.VerticalAlignment(VerticalAlignment::Center);
        label_.Children().Append(symbol);
        text_.Text(row.title);
        Name(button_, hstring(std::wstring(L"Switch Space. Current Space: ") +
                              row.title));
        ToolTipService::SetToolTip(button_, box_value(hstring(row.title)));
        has_selection = true;
      }
    }
    button_.Flyout(menu);
    button_.Visibility(has_selection ? Visibility::Visible
                                     : Visibility::Collapsed);
  }

 private:
  const SidebarStyle& style_;
  Button button_;
  Grid label_;
  TextBlock text_;
  std::shared_ptr<int> menu_lifetime_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPACE_PICKER_H_
