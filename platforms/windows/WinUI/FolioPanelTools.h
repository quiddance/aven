#ifndef AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <initializer_list>
#include <memory>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Data.Json.h>

#include "../chromium/folio_bridge.h"
#include "FolioCanvas.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include "SidebarStyle.h"

namespace aven::winui {

// Native controls follow Aven's FolioGroup order, 36-point measures and
// wrapping from tools/folio-eidos/src/lib.rs. The local host omits media.
class FolioPanelTools {
 public:
  explicit FolioPanelTools(const SidebarStyle& style, FolioCanvas& canvas)
      : style_(style), canvas_(canvas) {
    Frame(palette, L"Folio tools", tools_);
    palette.VerticalAlignment(VerticalAlignment::Bottom);
    palette.CornerRadius(Radius(17));
    palette.Margin({12, 0, 12, 18});
    palette.Padding({6, 6, 6, 6});
    palette.HorizontalAlignment(HorizontalAlignment::Center);
    Frame(zoom, L"Canvas navigation", navigation_);
    zoom.VerticalAlignment(VerticalAlignment::Top);
    zoom.HorizontalAlignment(HorizontalAlignment::Right);
    navigation_.Orientation(Orientation::Horizontal);
    for (size_t index = 0; index < actions_.size(); ++index) {
      auto button = style_.MakeButton(actions_[index].name, true);
      button.Width(32);
      button.Height(32);
      button.CornerRadius(Radius(8));
      button.Click(
          [this, index, life = std::weak_ptr<int>(life_)](auto&&, auto&&) {
            if (!life.expired())
              Press(index);
          });
      buttons_[index] = button;
      tools_.Children().Append(button);
      if (index == kPointer)
        Menu(index, {kSelect, kPan});
      else if (index == kShape)
        Menu(index, {kRectangle, kEllipse, kDiamond});
      else if (index == kLines)
        Menu(index, {kArrow, kConnect});
      Icon(index);
    }
    Zoom(L"Zoom out", L"minus", FolioZoom, 0.8);
    ZoomPresets();
    Zoom(L"Zoom in", L"plus", FolioZoom, 1.25);
    Border separator;
    separator.Background(style_.divider());
    separator.Width(1);
    separator.Height(16);
    separator.Margin({4, 0, 4, 0});
    navigation_.Children().Append(separator);
    Zoom(L"Recenter canvas", L"scope", FolioRecenter, 1);
    zoom.Margin({14, 14, 14, 14});
    Reset();
  }

  ~FolioPanelTools() { life_.reset(); }

  void Reset() {
    actions_[kPointer] = kSelect;
    actions_[kShape] = kRectangle;
    prefer_connect_ = false;
    connect_.IsEnabled(false);
    actions_[kLines] = kArrow;
    Icon(kLines);
    snap_ = false;
    Icon(kPointer);
    Icon(kShape);
    UpdateSelection();
  }

  void ZoomLevel(double scale) {
    const auto value =
        (scale > 0 && scale <= 100)
            ? to_hstring(static_cast<int>(std::lround(scale * 100))) + L"%"
            : hstring(L"Zoom");
    if (value != percent_.Text()) {
      percent_.Text(value);
      Name(presets_, L"Zoom presets, " + value);
    }
  }

  void Dismiss() {
    presets_.Flyout().Hide();
    for (const auto index : {kPointer, kShape, kLines})
      buttons_[index].ContextFlyout().Hide();
  }

  void Update(const Windows::Data::Json::JsonObject& state) {
    using Windows::Data::Json::JsonValueType;
    const bool available = state.GetNamedNumber(L"count", 0) > 1;
    if (connect_.IsEnabled() != available) {
      connect_.IsEnabled(available);
      // Keep the free arrow usable when undo removes the second object.
      const auto primary = available && prefer_connect_ ? kConnect : kArrow;
      if (actions_[kLines].event != primary.event) {
        actions_[kLines] = primary;
        Icon(kLines);
      }
    }
    buttons_[kUndo].IsEnabled(state.GetNamedBoolean(L"canUndo", false));
    buttons_[kRedo].IsEnabled(state.GetNamedBoolean(L"canRedo", false));
    buttons_[kDelete].IsEnabled(
        state.GetNamedNumber(L"multiple", 0) > 1 ||
        (state.HasKey(L"selection") &&
         state.GetNamedValue(L"selection").ValueType() ==
             JsonValueType::Number));
    UpdateSelection();
  }

  void Focus() { buttons_[kPointer].Focus(FocusState::Programmatic); }

  double Height() const { return columns_ ? tools_.Height() + 14 : 50; }

  void Layout(double width) {
    const size_t count = buttons_.size();
    const auto capacity = static_cast<size_t>(
        std::clamp(std::floor((width - 38) / kSize), 1., double(count)));
    const auto rows = (count + capacity - 1) / capacity;
    const auto columns = (count + rows - 1) / rows;
    if (columns == columns_)
      return;
    columns_ = columns;
    tools_.Width(kSize * columns);
    tools_.Height(kSize * ((count + columns - 1) / columns));
    for (size_t i = 0; i < count; ++i) {
      const size_t in_row = std::min(columns, count - (i / columns) * columns);
      Canvas::SetLeft(buttons_[i], (columns - in_row) * kSize * 0.5 +
                                       i % columns * kSize + 2);
      Canvas::SetTop(buttons_[i], i / columns * kSize + 2);
    }
  }

  Border palette;
  Border zoom;

 private:
  friend struct SidebarSpacesTest;
  enum Index {
    kPointer = 0,
    kShape = 3,
    kLines = 5,
    kUndo = 8,
    kRedo = 9,
    kDelete = 10
  };
  struct Action {
    FolioEvent event;
    const wchar_t* name;
    const wchar_t* symbol;
  };
  static constexpr double kSize = 36;
  static constexpr Action kSelect{FolioSelect, L"Select", L""};
  static constexpr Action kPan{FolioPan, L"Pan", L"hand.raised"};
  static constexpr Action kRectangle{FolioRectangle, L"Rectangle", L""};
  static constexpr Action kEllipse{FolioEllipse, L"Ellipse", L"circle"};
  static constexpr Action kDiamond{FolioDiamond, L"Diamond", L""};
  static constexpr Action kArrow{FolioArrow, L"Arrow", L"arrow.up.right"};
  static constexpr Action kConnect{FolioArmConnection, L"Connect objects",
                                   L"arrow.triangle.branch"};
  std::array<Action, 11> actions_{{
      kSelect,
      {FolioPlaceText, L"Text", L"textformat.size"},
      {FolioPlaceNote, L"Sticky note", L""},
      kRectangle,
      {FolioPen, L"Freehand", L"pencil"},
      kArrow,
      {FolioGrid, L"Snap to grid", L""},
      {FolioFit, L"Fit all", L"arrow.up.left.and.arrow.down.right"},
      {FolioUndo, L"Undo", L"arrow.counterclockwise"},
      {FolioRedo, L"Redo", L"arrow.clockwise"},
      {FolioDelete, L"Delete", L"trash"},
  }};

  void Frame(const Border& frame,
             const hstring& label,
             const UIElement& child) {
    Name(frame, label);
    frame.BorderBrush(style_.divider());
    frame.BorderThickness({1, 1, 1, 1});
    frame.CornerRadius(Radius(13));
    frame.Padding({5, 5, 5, 5});
    frame.Margin({12, 12, 12, 12});
    frame.Child(child);
  }

  void Zoom(const wchar_t* name,
            const wchar_t* symbol,
            FolioEvent event,
            double factor) {
    auto button = style_.MakeButton(name, true);
    button.Width(28);
    button.Height(28);
    button.Content(NamedGlyph(symbol));
    button.Click([this, life = std::weak_ptr<int>(life_), event, factor](
                     auto&&, auto&&) {
      if (!life.expired() && canvas_.window()) {
        canvas_.Invoke(event, factor);
        if (!life.expired())
          canvas_.Focus();
      }
    });
    navigation_.Children().Append(button);
  }

  void ZoomPresets() {
    presets_ = style_.MakeButton(L"Zoom presets", true);
    presets_.Height(28);
    presets_.Width(48);
    percent_.FontSize(12);
    percent_.FontWeight(Windows::UI::Text::FontWeight{600});
    percent_.Foreground(style_.primary());
    presets_.Content(percent_);
    ZoomLevel(0);
    MenuFlyout menu;
    menu.ShouldConstrainToRootBounds(false);
    const auto add = [&](const hstring& label, FolioEvent event, double scale) {
      MenuFlyoutItem item;
      item.Text(label);
      item.Click([this, life = std::weak_ptr<int>(life_), event, scale](
                     auto&&, auto&&) {
        if (!life.expired() && canvas_.window()) {
          canvas_.Invoke(event, scale);
          if (!life.expired())
            canvas_.Focus();
        }
      });
      menu.Items().Append(item);
    };
    add(L"Fit all", FolioFit, 1);
    add(L"Actual size · 100%", FolioSetZoom, 1);
    menu.Items().Append(MenuFlyoutSeparator());
    for (int level : {25, 50, 75, 125, 150, 200, 400})
      add(to_hstring(level) + L"%", FolioSetZoom, level / 100.);
    presets_.Flyout(menu);
    navigation_.Children().Append(presets_);
  }

  void Choose(size_t index, Action action) {
    if (!canvas_.window())
      return;
    if (index == kLines) {
      if (action.event == FolioArmConnection && !connect_.IsEnabled())
        return;
      prefer_connect_ = action.event == FolioArmConnection;
    }
    actions_[index] = action;
    Icon(index);
    Press(index);
  }

  void Menu(size_t index, std::initializer_list<Action> choices) {
    MenuFlyout menu;
    menu.ShouldConstrainToRootBounds(false);
    for (const auto& action : choices) {
      ToggleMenuFlyoutItem item;
      item.Text(action.name);
      if (action.event == FolioArmConnection) {
        connect_ = item;
        constexpr auto hint =
            L"Connect two objects (C). Add at least two objects first.";
        Automation::AutomationProperties::SetHelpText(item, hint);
        ToolTipService::SetToolTip(item, box_value(hint));
      }
      item.Click([this, life = std::weak_ptr<int>(life_), index, action](
                     auto&&, auto&&) {
        if (!life.expired())
          Choose(index, action);
      });
      menu.Items().Append(item);
    }
    menu.Opening([this, life = std::weak_ptr<int>(life_), index](
                     const auto& sender, auto&&) {
      if (life.expired())
        return;
      for (const auto& entry : sender.template as<MenuFlyout>().Items()) {
        const auto item = entry.template as<ToggleMenuFlyoutItem>();
        item.IsChecked(item.Text() == actions_[index].name);
      }
    });
    buttons_[index].ContextFlyout(menu);
    buttons_[index].KeyDown(
        [](const auto& sender, const Input::KeyRoutedEventArgs& args) {
          if (args.Key() == Windows::System::VirtualKey::Down) {
            args.Handled(true);
            auto button = sender.template as<Button>();
            button.ContextFlyout().ShowAt(button);
          }
        });
  }

  // The five glyphs drawn by FolioToolButton.glyph on macOS are not in
  // AvenIcons.ttf. Keep their native 20-point paths with the y-axis flipped.
  static UIElement ToolGlyph(Action action, const SolidColorBrush& ink) {
    if (*action.symbol) {
      auto glyph = NamedGlyph(action.symbol, 19);
      glyph.Foreground(ink);
      return glyph;
    }
    if (action.event == FolioGrid) {
      Canvas dots;
      dots.Width(20);
      dots.Height(20);
      for (double x : {4., 10., 16.})
        for (double y : {4., 10., 16.}) {
          Shapes::Ellipse dot;
          dot.Width(2.8);
          dot.Height(2.8);
          dot.Fill(ink);
          Canvas::SetLeft(dot, x - 1.4);
          Canvas::SetTop(dot, y - 1.4);
          dots.Children().Append(dot);
        }
      return dots;
    }
    const auto data =
        action.event == FolioPlaceNote
            ? L"M3,3 H17 V11 L11,17 H3 Z M11,17 V11 H17"
        : action.event == FolioRectangle
            ? L"M5,3 H15 Q18,3 18,6 V14 Q18,17 15,17 H5 Q2,17 2,14 V6 Q2,3 5,3Z"
        : action.event == FolioDiamond ? L"M10,1 L19,10 10,19 1,10Z"
                                       : L"M3,2 L17,9 11,11 8,18Z";
    auto shape =
        Markup::XamlReader::Load(
            hstring(L"<Path "
                    L"xmlns='http://schemas.microsoft.com/winfx/2006/xaml/"
                    L"presentation' Width='20' Height='20' "
                    L"StrokeThickness='1.65' StrokeLineJoin='Round' Data='") +
            data + L"'/>")
            .as<Shapes::Path>();
    shape.Stroke(ink);
    if (action.event == FolioSelect)
      shape.Fill(ink);
    return shape;
  }

  void Icon(size_t index) {
    auto action = actions_[index];
    auto button = buttons_[index];
    Name(button, action.name);
    Grid face;
    face.Width(30);
    face.Height(30);
    auto glyph = ToolGlyph(action, inks_[index]);
    face.Children().Append(glyph);
    hstring hint(action.name);
    if (action.event == FolioArmConnection)
      hint = hint + L" (C)";
    if (index == kPointer || index == kShape || index == kLines) {
      auto caret = NamedGlyph(L"chevron.down", 7);
      caret.Foreground(inks_[index]);
      caret.HorizontalAlignment(HorizontalAlignment::Right);
      caret.VerticalAlignment(VerticalAlignment::Bottom);
      caret.Margin({0, 0, 2, 2});
      face.Children().Append(caret);
      hint = hint + (index == kLines && action.event == FolioArrow
                         ? L"\nHold or right-click for Connect objects (C)"
                         : L"\nHold or right-click for more");
      Automation::AutomationProperties::SetHelpText(
          button, index == kLines
                      ? L"Press Down or Shift+F10 for arrows and connectors."
                      : L"Press Down or Shift+F10 for more tools.");
    }
    ToolTipService::SetToolTip(button, box_value(hint));
    button.Content(face);
  }

  void Press(size_t index) {
    if (!canvas_.window() || !buttons_[index].IsEnabled())
      return;
    const auto life = std::weak_ptr<int>(life_);
    const auto event = actions_[index].event;
    if (event == FolioArmConnection) {
      if (connect_.IsEnabled())
        canvas_.Invoke(event, canvas_.smoothConnections() ? 1 : 0);
    } else if (event == FolioGrid) {
      const bool next = !snap_;
      if (canvas_.Invoke(event, next ? 1 : 0) && !life.expired())
        snap_ = next;
    } else if (event == FolioFit || event == FolioUndo || event == FolioRedo ||
               event == FolioDelete) {
      canvas_.Invoke(event);
    } else {
      canvas_.Tool(event);
    }
    if (!life.expired()) {
      UpdateSelection();
      canvas_.Focus();
    }
  }

 public:
  void UpdateSelection() {
    const auto active = canvas_.tool();
    if (active == FolioArmConnection && actions_[kLines].event != active) {
      prefer_connect_ = true;
      actions_[kLines] = kConnect;
      Icon(kLines);
    }
    if ((active == FolioSelect || active == FolioPan) &&
        actions_[kPointer].event != active) {
      actions_[kPointer] = active == FolioSelect ? kSelect : kPan;
      Icon(kPointer);
    }
    const auto accent = style_.accent().Color();
    const bool light =
        accent.R * 299 + accent.G * 587 + accent.B * 114 > 148000;
    const auto ink = light ? Windows::UI::Color{255, 0, 0, 0}
                           : Windows::UI::Color{255, 255, 255, 255};
    for (size_t i = 0; i < buttons_.size(); ++i) {
      auto button = buttons_[i];
      const bool snap = i == 6 && snap_;
      const bool selected = actions_[i].event == active;
      button.Background(selected ? style_.accent()
                        : snap   ? style_.selected()
                                 : style_.clear());
      if (selected != highlighted_[i]) {
        highlighted_[i] = selected;
        button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                                  selected ? style_.accent() : style_.hover());
        button.Resources().Insert(
            box_value(L"ButtonBackgroundPressed"),
            selected ? style_.accent() : style_.pressed());
      }
      button.Opacity(button.IsEnabled() ? 1. : 0.45);
      inks_[i].Color(selected ? ink : style_.primary().Color());
      Automation::AutomationProperties::SetItemStatus(
          button, selected || snap ? L"Selected" : L"");
    }
  }

 private:
  const SidebarStyle& style_;
  FolioCanvas& canvas_;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  std::array<Button, 11> buttons_;
  std::array<bool, 11> highlighted_{};
  std::array<SolidColorBrush, 11> inks_;
  Canvas tools_;
  StackPanel navigation_;
  Button presets_{nullptr};
  TextBlock percent_;
  size_t columns_ = 0;
  ToggleMenuFlyoutItem connect_{nullptr};
  bool prefer_connect_ = false;
  bool snap_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_
