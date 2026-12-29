#ifndef AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <initializer_list>
#include <memory>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Data.Json.h>

#include "../chromium/folio_bridge.h"
#include "../chromium/shortcut_keys.h"
#include "FolioCanvas.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include "SidebarStyle.h"

namespace aven::winui {

// Native controls follow Aven's FolioGroup order, 36-point measures and
// wrapping from tools/folio-eidos/src/lib.rs.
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
    Zoom(kZoomOut);
    ZoomPresets();
    Zoom(kZoomIn);
    Border separator;
    separator.Background(style_.divider());
    separator.Width(1);
    separator.Height(16);
    separator.Margin({4, 0, 4, 0});
    navigation_.Children().Append(separator);
    Zoom(kRecenter);
    zoom.Margin({14, 14, 14, 14});
    Reset();
  }

  ~FolioPanelTools() { life_.reset(); }

  void Reset() {
    // Versions are scoped to a pane.
    shortcuts_version_ = -1;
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

  // The bridge supplies effective bindings in command precedence order.
  // Keep aliases for dispatch but show just the primary label in each hint.
  void Shortcuts(const Windows::Data::Json::JsonObject& info) {
    const bool configured = info.HasKey(L"shortcuts");
    const double version = info.GetNamedNumber(L"shortcutsVersion", -1);
    if (configured == configured_ &&
        (!configured || (version >= 0 && version == shortcuts_version_)))
      return;
    std::vector<Binding> bindings;
    if (configured) {
      for (const auto& value : info.GetNamedArray(L"shortcuts")) {
        auto item = value.GetObject();
        auto key = item.GetNamedString(L"key");
        bindings.push_back(
            {item.GetNamedString(L"action"),
             std::u16string(key.begin(), key.end()),
             static_cast<uint64_t>(item.GetNamedNumber(L"modifiers")),
             item.GetNamedString(L"display")});
      }
    }
    configured_ = configured;
    shortcuts_version_ = version;
    bindings_ = std::move(bindings);
    for (size_t i = 0; i < buttons_.size(); ++i)
      Icon(i);
    for (const auto& choice : choices_) {
      const auto key = Label(choice.action.id);
      choice.item.KeyboardAcceleratorTextOverride(key);
      Automation::AutomationProperties::SetAcceleratorKey(choice.item, key);
    }
    for (const auto& [action, button] : navigation_buttons_) {
      Automation::AutomationProperties::SetAcceleratorKey(button,
                                                          Label(action.id));
      ToolTipService::SetToolTip(button, box_value(Hint(action)));
    }
    for (const auto& [id, item] : preset_items_) {
      const auto key = Label(id);
      item.KeyboardAcceleratorTextOverride(key);
      Automation::AutomationProperties::SetAcceleratorKey(item, key);
    }
  }

  hstring Label(const wchar_t* id) const {
    for (const auto& binding : bindings_)
      if (binding.action == id)
        return binding.display;
    if (!configured_ && std::wstring_view(id) == L"connect")
      return L"C";
    return {};
  }

  hstring Match(WPARAM key) const {
    const auto modifiers = windows::ShortcutModifiers();
    if ((modifiers & windows::kShortcutControl) &&
        (GetKeyState(VK_RMENU) & 0x8000))
      return {};  // AltGr
    for (const auto& binding : bindings_)
      if (binding.modifiers == modifiers &&
          windows::ShortcutKeyMatches(binding.key, modifiers,
                                      static_cast<UINT>(key)))
        return binding.action;
    return {};
  }

  // A remap or disable must not fall through to the standalone HWND defaults.
  // This only suppresses fallback after the browser has had its chance.
  bool SuppressFallback(WPARAM key) const {
    if (!configured_)
      return false;
    const auto modifiers = windows::ShortcutModifiers();
    if (modifiers & (windows::kShortcutAlt | windows::kShortcutWin))
      return false;
    if (modifiers & windows::kShortcutControl)
      return key == 'V' || key == 'Z' || key == 'Y' || key == '0' ||
             key == VK_NUMPAD0 || key == VK_OEM_PLUS || key == VK_ADD ||
             key == VK_OEM_MINUS || key == VK_SUBTRACT;
    return key == VK_DELETE || key == VK_BACK ||
           (!modifiers && (key == 'C' || key == 'V'));
  }

  void Perform(const hstring& id) {
    if (id == L"paste") {
      canvas_.Paste();
      return;
    }
    for (const auto& choice : choices_) {
      if (id == choice.action.id) {
        Choose(choice.index, choice.action);
        return;
      }
    }
    for (size_t i = 0; i < actions_.size(); ++i) {
      if (id == actions_[i].id) {
        Press(i);
        return;
      }
    }
    for (const auto action : {kZoomOut, kZoomIn, kRecenter, kActualSize}) {
      if (id == action.id) {
        Navigate(action.event, action.factor);
        return;
      }
    }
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

  std::function<void()> choose_image;

  void Images(bool enabled) {
    image_enabled_ = enabled;
    buttons_[kImage].Visibility(enabled ? Visibility::Visible
                                        : Visibility::Collapsed);
    columns_ = 0;
  }

  void Layout(double width) {
    const size_t count = buttons_.size() - !image_enabled_;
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
      auto& button = buttons_[i + (!image_enabled_ && i >= kImage)];
      const size_t in_row = std::min(columns, count - (i / columns) * columns);
      Canvas::SetLeft(
          button, (columns - in_row) * kSize * 0.5 + i % columns * kSize + 2);
      Canvas::SetTop(button, i / columns * kSize + 2);
    }
  }

  Border palette;
  Border zoom;

 private:
  friend struct SidebarSpacesTest;
  enum Index {
    kPointer = 0,
    kImage = 3,
    kShape = 4,
    kLines = 6,
    kSnap = 7,
    kUndo = 9,
    kRedo = 10,
    kDelete = 11,
    kCount
  };
  struct Action {
    FolioEvent event;
    const wchar_t* name;
    const wchar_t* symbol;
    const wchar_t* id;
    double factor = 1;
  };
  struct Choice {
    size_t index;
    Action action;
    ToggleMenuFlyoutItem item;
  };
  struct Binding {
    hstring action;
    std::u16string key;
    uint64_t modifiers;
    hstring display;
  };
  static constexpr double kSize = 36;
  static constexpr Action kSelect{FolioSelect, L"Select", L"", L"select", 1};
  static constexpr Action kPan{FolioPan, L"Pan", L"hand.raised", L"hand", 1};
  static constexpr Action kRectangle{FolioRectangle, L"Rectangle", L"",
                                     L"rectangle", 1};
  static constexpr Action kEllipse{FolioEllipse, L"Ellipse", L"circle", L"oval",
                                   1};
  static constexpr Action kDiamond{FolioDiamond, L"Diamond", L"", L"diamond",
                                   1};
  static constexpr Action kArrow{FolioArrow, L"Arrow", L"arrow.up.right",
                                 L"arrow", 1};
  static constexpr Action kConnect{FolioArmConnection, L"Connect objects",
                                   L"arrow.triangle.branch", L"connect", 1};
  static constexpr Action kZoomOut{FolioZoom, L"Zoom out", L"minus", L"zoomOut",
                                   .8};
  static constexpr Action kZoomIn{FolioZoom, L"Zoom in", L"plus", L"zoomIn",
                                  1.25};
  static constexpr Action kRecenter{FolioRecenter, L"Recenter canvas", L"scope",
                                    L"recenter", 1};
  static constexpr Action kActualSize{FolioSetZoom, L"Actual size · 100%", L"",
                                      L"actualSize", 1};
  std::array<Action, kCount> actions_{{
      kSelect,
      {FolioPlaceText, L"Text", L"textformat.size", L"text"},
      {FolioPlaceNote, L"Sticky note", L"", L"note"},
      {FolioMediaChange, L"Choose Image…", L"photo", L"addFile"},
      kRectangle,
      {FolioPen, L"Freehand", L"pencil", L"pen"},
      kArrow,
      {FolioGrid, L"Snap to grid", L"", L"snap"},
      {FolioFit, L"Fit all", L"arrow.up.left.and.arrow.down.right", L"fit"},
      {FolioUndo, L"Undo", L"arrow.counterclockwise", L"undo"},
      {FolioRedo, L"Redo", L"arrow.clockwise", L"redo"},
      {FolioDelete, L"Delete", L"trash", L"delete"},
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

  void Navigate(FolioEvent event, double factor) {
    const auto life = std::weak_ptr<int>(life_);
    if (canvas_.window()) {
      canvas_.Invoke(event, factor);
      if (!life.expired())
        canvas_.Focus();
    }
  }

  void Zoom(Action action) {
    auto button = style_.MakeButton(action.name, true);
    button.Width(28);
    button.Height(28);
    button.Content(NamedGlyph(action.symbol));
    button.Click(
        [this, life = std::weak_ptr<int>(life_), action](auto&&, auto&&) {
          if (!life.expired())
            Navigate(action.event, action.factor);
        });
    navigation_buttons_.emplace_back(action, button);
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
    const auto add = [&](const hstring& label, FolioEvent event, double scale,
                         const wchar_t* id = nullptr) {
      MenuFlyoutItem item;
      item.Text(label);
      item.Click([this, life = std::weak_ptr<int>(life_), event, scale](
                     auto&&, auto&&) {
        if (!life.expired())
          Navigate(event, scale);
      });
      if (id)
        preset_items_.emplace_back(id, item);
      menu.Items().Append(item);
    };
    add(L"Fit all", FolioFit, 1, L"fit");
    add(kActualSize.name, kActualSize.event, kActualSize.factor,
        kActualSize.id);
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
      choices_.push_back({index, action, item});
      if (action.event == FolioArmConnection) {
        connect_ = item;
        constexpr auto hint =
            L"Connect two objects. Add at least two objects first.";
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

  hstring Hint(Action action) const {
    const auto key = Label(action.id);
    return key.empty() ? hstring(action.name)
                       : hstring(action.name) + L" (" + key + L")";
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
    auto hint = Hint(action);
    Automation::AutomationProperties::SetAcceleratorKey(button,
                                                        Label(action.id));
    if (index == kPointer || index == kShape || index == kLines) {
      auto caret = NamedGlyph(L"chevron.down", 7);
      caret.Foreground(inks_[index]);
      caret.HorizontalAlignment(HorizontalAlignment::Right);
      caret.VerticalAlignment(VerticalAlignment::Bottom);
      caret.Margin({0, 0, 2, 2});
      face.Children().Append(caret);
      hint = hint + (index == kLines && action.event == FolioArrow
                         ? L"\nHold or right-click for " + Hint(kConnect)
                         : L"\nHold or right-click for more");
      Automation::AutomationProperties::SetHelpText(
          button, index == kLines
                      ? L"Press Down or Shift+F10 for arrows and connectors."
                      : L"Press Down or Shift+F10 for more tools.");
    }
    if (action.event == FolioPen) {
      const hstring help = L"Hold at the end of a stroke to fit a shape.";
      hint = hint + L"\n" + help;
      Automation::AutomationProperties::SetHelpText(button, help);
    } else if (action.event == FolioSelect) {
      hint = hint + L"\nCtrl-click to toggle objects. Alt-drag to copy.";
      Automation::AutomationProperties::SetHelpText(
          button,
          L"Ctrl-click to toggle objects. Alt-drag to copy. "
          L"Press Down or Shift+F10 for more tools.");
    }
    ToolTipService::SetToolTip(button, box_value(hint));
    button.Content(face);
  }

  void Press(size_t index) {
    if (!canvas_.window() || !buttons_[index].IsEnabled())
      return;
    const auto life = std::weak_ptr<int>(life_);
    if (index == kImage) {
      // Show() can run a nested message loop and destroy this panel.
      const auto choose = choose_image;
      if (image_enabled_ && choose)
        choose();
      return;
    }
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
      const bool snap = i == kSnap && snap_;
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
  std::vector<Choice> choices_;
  std::vector<std::pair<Action, Button>> navigation_buttons_;
  std::vector<std::pair<const wchar_t*, MenuFlyoutItem>> preset_items_;
  std::vector<Binding> bindings_;
  bool configured_ = false;
  double shortcuts_version_ = -1;
  std::array<Button, kCount> buttons_;
  std::array<bool, kCount> highlighted_{};
  std::array<SolidColorBrush, kCount> inks_;
  Canvas tools_;
  StackPanel navigation_;
  Button presets_{nullptr};
  TextBlock percent_;
  size_t columns_ = 0;
  ToggleMenuFlyoutItem connect_{nullptr};
  bool prefer_connect_ = false;
  bool image_enabled_ = false;
  bool snap_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_TOOLS_H_
