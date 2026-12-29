#ifndef AVEN_WINDOWS_WINUI_FOLIO_CONNECTION_INSPECTOR_H_
#define AVEN_WINDOWS_WINUI_FOLIO_CONNECTION_INSPECTOR_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <memory>
#include <utility>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.System.h>

#include "FolioCanvas.h"
#include "FolioColorControls.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Native equivalent of FolioConnections.swift and the connection rows in
// tools/folio-eidos/src/inspector.rs. Canvas owns routes, validation and
// history.
class FolioConnectionInspector {
  using Json = Windows::Data::Json::JsonObject;
  using Value = Windows::Data::Json::JsonValue;
  using Popup = Controls::Primitives::FlyoutBase;

 public:
  FolioConnectionInspector(const SidebarStyle& style, FolioCanvas& canvas)
      : style_(style), canvas_(canvas) {
    prompt_ = Text(L"", 13);
    prompt_.Width(162);
    prompt_.VerticalAlignment(VerticalAlignment::Center);
    prompt_.TextAlignment(TextAlignment::Center);
    Automation::AutomationProperties::SetLiveSetting(
        prompt_, Automation::Peers::AutomationLiveSetting::Polite);
    controls.Children().Append(prompt_);
    elbow_ = Tool(L"Right angles", 28, [this] { Route(false); });
    curve_ = Tool(L"Bézier curve", 28, [this] { Route(true); });
    elbow_.Content(RouteGlyph(false));
    curve_.Content(RouteGlyph(true));
    cancel_ = Tool(L"Cancel connection", 28, [this] {
      if (Armed()) {
        const auto life = Weak();
        canvas_.Tool(FolioSelect);
        if (!life.expired())
          canvas_.Focus();
      }
    });
    cancel_.Content(NamedGlyph(L"xmark", 12));
    path_ = Tool(L"Edit path", 56, [this] { PathMenu(); });
    path_.Content(Disclosure(L"Path"));
    ToolTipService::SetToolTip(
        path_, box_value(L"Drag a circle to reconnect. Double-click the line "
                         L"to add a bend. Alt-click a bend to remove it."));
    color_ = Tool(L"Stroke color and opacity", 28, [this] { ColorPanel(); });
    swatch_.Height(18);
    swatch_.Width(18);
    swatch_.Stroke(style_.divider());
    swatch_.StrokeThickness(1);
    color_.Content(swatch_);
    weight_ = Tool(L"Thickness", 80, [this] { WeightPanel(); });
    pattern_ = Tool(L"Stroke pattern", 80, [this] { PatternMenu(); });
    ends_ = Tool(L"Ends", 45, [this] { EndsPanel(); });
    label_ = Tool(L"Label", 74, [this] { LabelPanel(); });
    for (auto bar : {left_, right_}) {
      bar.Width(9);
      bar.Height(28);
      Border rule;
      rule.Background(style_.divider());
      rule.Width(1);
      rule.Height(18);
      bar.Child(rule);
      controls.Children().Append(bar);
    }
  }

  bool composing() const { return composing_; }

  bool Escape() {
    if (!open_)
      return false;
    if (!composing_)
      ClosePopup(true);
    return true;
  }

  void Dismiss() {
    ClosePopup();
    visible_ = false;
    rows_ = 0;
    line_ = nullptr;
    id_ = 0;
  }

  void Update(const Json& state, bool creating) {
    const bool selected = state.HasKey(L"selection") &&
                          state.GetNamedValue(L"selection").ValueType() ==
                              Windows::Data::Json::JsonValueType::Number;
    const uint32_t id =
        creating ? 0
                 : static_cast<uint32_t>(state.GetNamedNumber(L"selection"));
    if (creating_ != creating || id_ != id)
      Dismiss();
    visible_ = true;
    creating_ = creating;
    id_ = id;
    if (creating) {
      prompt_.Text(selected ? L"Select the second object"
                            : L"Select the first object");
      SelectRoute(canvas_.smoothConnections());
      return;
    }
    const auto link = state.GetNamedObject(L"link");
    bends_ = link.GetNamedArray(L"bends").Size();
    custom_ =
        link.HasKey(L"corners") && link.GetNamedArray(L"corners").Size() > 0;
    auto next = link.GetNamedObject(L"style");
    if (line_ && line_.Stringify() == next.Stringify())
      return;
    line_ = next;
    Present(line_);
  }

  void Layout(double width) {
    const double room = width - 28;
    const int layout = creating_ ? (room >= 263 ? 1 : 2)
                                 : (room >= 455   ? 1
                                    : room >= 250 ? 2
                                                  : 3);
    if (rows_ == layout)
      return;
    rows_ = layout;
    for (auto view : controls.Children())
      view.Visibility(Visibility::Collapsed);
    auto row = [&](int index, std::initializer_list<FrameworkElement> views) {
      double total = -2;
      for (auto view : views)
        total += view.Width() + 2;
      double x = (controls.Width() - total) * .5;
      for (auto view : views) {
        view.Visibility(Visibility::Visible);
        Canvas::SetLeft(view, x);
        Canvas::SetTop(view, index * 32.);
        x += view.Width() + 2;
      }
    };
    if (creating_) {
      if (layout == 1) {
        Size(263, 1);
        row(0, {prompt_, left_, elbow_, curve_, cancel_});
      } else {
        Size(162, 2);
        row(0, {prompt_});
        row(1, {elbow_, curve_, cancel_});
      }
    } else if (layout == 1) {
      Size(455, 1);
      row(0, {elbow_, curve_, path_, left_, color_, weight_, pattern_, right_,
              ends_, label_});
    } else if (layout == 2) {
      Size(250, 2);
      row(0, {elbow_, curve_, path_, left_, ends_, label_});
      row(1, {color_, weight_, pattern_});
    } else {
      Size(192, 3);
      row(0, {elbow_, curve_, path_});
      row(1, {color_, weight_, pattern_});
      row(2, {ends_, label_});
    }
  }

  Canvas controls;

 private:
  friend struct SidebarSpacesTest;
  std::weak_ptr<int> Weak() const { return life_; }
  std::weak_ptr<int> Ticket() const { return ticket_; }

  void Size(double width, int rows) {
    controls.Width(width);
    controls.Height(32 * rows - 4);
  }

  bool Armed() const {
    return visible_ && creating_ && canvas_.window() &&
           canvas_.tool() == FolioArmConnection;
  }

  bool Selected() const {
    return visible_ && line_ && !creating_ && canvas_.window() &&
           canvas_.tool() == FolioSelect;
  }

  TextBlock Text(const hstring& value, double size = 12) const {
    TextBlock item;
    item.Text(value);
    item.FontSize(size);
    item.Foreground(style_.primary());
    item.VerticalAlignment(VerticalAlignment::Center);
    return item;
  }

  template <class Callback>
  Button Tool(const hstring& name, double width, Callback action) {
    auto button = style_.MakeButton(name);
    button.Height(28);
    button.Width(width);
    button.FontSize(12);
    button.CornerRadius(Radius(7));
    button.Padding({0, 0, 0, 0});
    button.Content(box_value(name));
    button.Click([this, life = Weak(), action](const auto& sender, auto&&) {
      if (life.expired() || (!Armed() && !Selected()) ||
          sender.template as<Button>().Visibility() != Visibility::Visible)
        return;
      ClosePopup();
      if (life.expired() || (!Armed() && !Selected()) ||
          sender.template as<Button>().Visibility() != Visibility::Visible)
        return;
      ticket_ = std::make_shared<int>(0);
      action();
    });
    controls.Children().Append(button);
    return button;
  }

  Grid RouteGlyph(bool smooth) const {
    const auto data = smooth ? L"M4,20 C17,20 11,8 24,8"
                             : L"M4,20 H11 Q14,20 14,17 V11 Q14,8 17,8 H24";
    auto path = Markup::XamlReader::Load(
                    hstring(L"<Path "
                            L"xmlns='http://schemas.microsoft.com/winfx/2006/"
                            L"xaml/presentation' Width='28' Height='28' "
                            L"StrokeThickness='1.6' Data='") +
                    data + L"'/>")
                    .as<Shapes::Path>();
    path.Stroke(style_.primary());
    Grid glyph;
    glyph.Children().Append(path);
    for (bool start : {true, false}) {
      Shapes::Ellipse point;
      point.Width(4);
      point.Height(4);
      point.Fill(style_.primary());
      point.HorizontalAlignment(HorizontalAlignment::Left);
      point.VerticalAlignment(VerticalAlignment::Top);
      point.Margin({start ? 2. : 22., start ? 18. : 6., 0, 0});
      glyph.Children().Append(point);
    }
    return glyph;
  }

  StackPanel Disclosure(const hstring& label, double weight = 0) const {
    StackPanel face;
    face.Orientation(Orientation::Horizontal);
    face.Spacing(5);
    if (weight > 0) {
      Border line;
      line.Width(16);
      line.Height(std::min(12., weight));
      line.CornerRadius(Radius(6));
      line.Background(style_.primary());
      face.Children().Append(line);
    }
    face.Children().Append(Text(label));
    auto arrow = NamedGlyph(L"chevron.down", 10);
    arrow.Foreground(style_.secondary());
    face.Children().Append(arrow);
    return face;
  }

  void Mark(const Button& button, bool selected) const {
    button.Background(selected ? style_.selected() : style_.clear());
    Automation::AutomationProperties::SetItemStatus(
        button, selected ? L"Selected" : L"");
  }

  void SelectRoute(bool smooth) const {
    Mark(elbow_, !smooth);
    Mark(curve_, smooth);
  }

  static Windows::UI::Color Ink(const Json& style) {
    const auto rgb = static_cast<uint32_t>(style.GetNamedNumber(L"color"));
    return {Byte(style.GetNamedNumber(L"opacity") / 100.),
            static_cast<uint8_t>(rgb >> 16), static_cast<uint8_t>(rgb >> 8),
            static_cast<uint8_t>(rgb)};
  }

  void Present(const Json& style) {
    SelectRoute(style.GetNamedBoolean(L"smooth"));
    const auto ink = Ink(style);
    swatch_.Fill(SolidColorBrush(ink));
    wchar_t name[64]{};
    swprintf_s(name, L"Stroke color and opacity, #%02X%02X%02X, %d%%", ink.R,
               ink.G, ink.B,
               static_cast<int>(style.GetNamedNumber(L"opacity")));
    Name(color_, name);
    const int width = static_cast<int>(style.GetNamedNumber(L"width"));
    const auto size = to_hstring(width) + L" pt";
    weight_.Content(Disclosure(size, width));
    Name(weight_, L"Thickness, " + size);
    const auto pattern = style.GetNamedString(L"pattern");
    const hstring title = pattern == L"dashed"   ? L"Dashed"
                          : pattern == L"dotted" ? L"Dotted"
                                                 : L"Solid";
    pattern_.Content(Disclosure(title));
    Name(pattern_, L"Stroke pattern, " + title);
    const auto label =
        style.GetNamedString(L"label").empty() ? L"Label" : L"Edit label";
    label_.Content(box_value(hstring(label)));
    Name(label_, label);
  }

  void Route(bool smooth) {
    const auto life = Weak();
    if (Armed())
      canvas_.Invoke(FolioArmConnection, smooth ? 1 : 0);
    else if (Selected())
      Change(L"smooth", Value::CreateBooleanValue(smooth));
    if (!life.expired())
      canvas_.Focus();
  }

  void Change(const wchar_t* field, const Value& value) {
    if (!Selected())
      return;
    auto next = Json::Parse(line_.Stringify());
    next.SetNamedValue(field, value);
    canvas_.ConnectionStyle(id_, to_string(next.Stringify()), false);
  }

  // Popovers belong to a single selection and attachment. A delayed Closed
  // or Click from a retired popover can never change a different connection.
  void Show(const Popup& popup, const Button& button) {
    popup.ShouldConstrainToRootBounds(false);
    popup.Placement(Controls::Primitives::FlyoutPlacementMode::Top);
    popup.Closed([this, ticket = Ticket()](auto&&, auto&&) {
      if (!ticket.expired())
        ClosePopup();
    });
    // An automation or keyboard invocation may leave the island's logical
    // focus on the title while the canvas HWND has physical focus. Give
    // WinUI a local focus target to restore after closing its flyout.
    const auto ticket = Ticket();
    const auto window = canvas_.window();
    if (window && GetForegroundWindow() == GetAncestor(window, GA_ROOT))
      button.Focus(FocusState::Programmatic);
    if (ticket.expired())
      return;
    source_ = button;
    open_ = popup;
    popup.ShowAt(button);
  }

  // Only explicit completion returns to the canvas. Light dismissal leaves
  // focus where the user clicked. Retire the request on selection changes,
  // other popovers, hiding the panel or losing the original canvas.
  void ClosePopup(bool restore = false) {
    ticket_.reset();
    ++focus_generation_;
    const auto source = std::exchange(source_, nullptr);
    composing_ = false;
    dragging_.reset();
    const auto popup = std::exchange(open_, nullptr);
    const bool cancel = std::exchange(preview_, false);
    draft_ = nullptr;
    label_field_ = nullptr;
    horizontal_ = follow_ = remove_ = done_ = nullptr;
    hint_ = nullptr;
    if (cancel && Selected()) {
      Present(line_);
      canvas_.ConnectionStyle(id_, {}, true);
    }
    if (!popup || !popup.IsOpen())
      return;
    if (restore && source && Selected()) {
      const auto window = canvas_.window();
      const auto generation = focus_generation_;
      const auto queue = controls.DispatcherQueue();
      popup.Closed([this, life = Weak(), origin = make_weak(source), window,
                    generation, queue](auto&&, auto&&) {
        if (life.expired() || generation != focus_generation_)
          return;
        // WinUI can reset focus *after* raising Closed. Wait one dispatcher
        // turn and do not replace focus moved elsewhere in the meantime.
        queue.TryEnqueue([this, life, origin, window, generation] {
          if (life.expired() || generation != focus_generation_ ||
              !Selected() || canvas_.window() != window ||
              !IsWindowVisible(window) ||
              GetForegroundWindow() != GetAncestor(window, GA_ROOT))
            return;
          const auto button = origin.get();
          if (!button || !button.IsLoaded() ||
              button.Visibility() != Visibility::Visible)
            return;
          const auto root = button.XamlRoot();
          if (!root)
            return;
          const auto focus = Input::FocusManager::GetFocusedElement(root);
          if (focus && focus != button)
            return;
          canvas_.Focus();
        });
      });
    }
    popup.Hide();
  }

  void PathMenu() {
    MenuFlyout menu;
    auto add = [&](const wchar_t* title, double factor, bool enabled) {
      MenuFlyoutItem item;
      item.Text(title);
      item.IsEnabled(enabled);
      item.Click([this, ticket = Ticket(), factor](auto&&, auto&&) {
        if (!ticket.expired() && Selected())
          canvas_.Invoke(FolioBend, factor);
      });
      menu.Items().Append(item);
    };
    add(L"Add bend", 1, bends_ < 64);
    add(L"Remove last bend", -1, bends_ > 0);
    add(L"Reset path", 0, bends_ > 0 || custom_);
    menu.Items().Append(MenuFlyoutSeparator());
    for (const auto tip :
         {line_.GetNamedBoolean(L"smooth") ? L"Drag a point to move it."
                                           : L"Drag a segment to move it.",
          L"Double-click to add a bend.", L"Alt-click a bend to remove it."}) {
      MenuFlyoutItem item;
      item.Text(tip);
      item.IsEnabled(false);
      menu.Items().Append(item);
    }
    Show(menu, path_);
  }

  void PatternMenu() {
    MenuFlyout menu;
    const auto current = line_.GetNamedString(L"pattern");
    for (const auto& [label, value] : kPatterns) {
      ToggleMenuFlyoutItem item;
      item.Text(label);
      item.IsChecked(current == value);
      item.Click([this, ticket = Ticket(), value = value](auto&&, auto&&) {
        if (!ticket.expired())
          Change(L"pattern", Value::CreateStringValue(value));
      });
      menu.Items().Append(item);
    }
    Show(menu, pattern_);
  }

  void EndsPanel() {
    StackPanel row;
    row.Orientation(Orientation::Horizontal);
    row.Spacing(6);
    for (auto start : {true, false}) {
      const auto key = start ? L"start" : L"end";
      const hstring title = start ? L"Start" : L"End";
      const auto current = line_.GetNamedString(key);
      StackPanel column;
      column.Width(106);
      auto heading = Text(title);
      heading.FontWeight(Windows::UI::Text::FontWeight{600});
      column.Children().Append(heading);
      for (const auto& [label, value] : kTips) {
        RadioButton option;
        option.Content(box_value(hstring(label)));
        option.MinHeight(28);
        Name(option, title + L" " + label);
        option.IsChecked(current == value);
        option.Checked(
            [this, ticket = Ticket(), key, value = value](auto&&, auto&&) {
              if (!ticket.expired())
                Change(key, Value::CreateStringValue(value));
            });
        column.Children().Append(option);
      }
      row.Children().Append(column);
    }
    Flyout panel;
    panel.Content(row);
    Show(panel, ends_);
  }

  // The draft lives only until its flyout closes. Changes go through the
  // transient Canvas ABI while typing or dragging. Done is a single edit.
  StackPanel Draft() {
    draft_ = Json::Parse(line_.Stringify());
    StackPanel body;
    body.Spacing(10);
    body.Width(256);
    return body;
  }

  bool Preview() {
    if (!draft_ || !Selected() || composing_)
      return false;
    preview_ =
        canvas_.ConnectionStyle(id_, to_string(draft_.Stringify()), true);
    return preview_;
  }

  void Commit() {
    if (!draft_ || !Selected() || composing_)
      return;
    if (dragging_)
      return;
    // TextChanged is asynchronous. Enter or Done can arrive before the
    // final notification, including for a paste.
    if (label_field_)
      draft_.SetNamedValue(L"label",
                           Value::CreateStringValue(label_field_.Text()));
    if (source_ == color_ && done_ && !done_.IsEnabled())
      return;
    const bool color_change =
        source_ == color_ &&
        draft_.GetNamedNumber(L"color") != line_.GetNamedNumber(L"color");
    const auto rgb = static_cast<uint32_t>(draft_.GetNamedNumber(L"color"));
    const auto ticket = Ticket();
    if (canvas_.ConnectionStyle(id_, to_string(draft_.Stringify()), false) &&
        !ticket.expired()) {
      if (color_change)
        canvas_.RecentColors(rgb);
      preview_ = false;
      ClosePopup(true);
    }
  }

  void ShowDraft(const StackPanel& body,
                 const Button& source,
                 bool editing_label = false) {
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.Spacing(8);
    actions.HorizontalAlignment(HorizontalAlignment::Right);
    auto action = [&](const wchar_t* title, auto callback) {
      Button button;
      button.Width(80);
      button.Content(box_value(hstring(title)));
      Name(button, title);
      button.Click([ticket = Ticket(), callback](auto&&, auto&&) {
        if (!ticket.expired())
          callback();
      });
      actions.Children().Append(button);
      return button;
    };
    if (editing_label) {
      remove_ = action(L"Remove", [this] {
        if (composing_)
          return;
        label_field_.Text(L"");
        Commit();
      });
      remove_.IsEnabled(!draft_.GetNamedString(L"label").empty());
    }
    action(L"Cancel", [this] { ClosePopup(true); });
    done_ = action(L"Done", [this] { Commit(); });
    body.Children().Append(actions);
    body.KeyDown([this, ticket = Ticket()](
                     auto&&, const Input::KeyRoutedEventArgs& args) {
      if (ticket.expired() || composing_ ||
          args.Key() != Windows::System::VirtualKey::Escape)
        return;
      args.Handled(true);
      ClosePopup(true);
    });
    Flyout panel;
    panel.Content(body);
    Show(panel, source);
  }

  void ColorPanel() {
    if (!Selected())
      return;
    auto body = Draft();
    const auto ticket = Ticket();
    ScrollViewer scroll;
    scroll.MaxHeight(456);
    scroll.Content(FolioColorControls::Build(
        style_, L"Stroke color",
        static_cast<uint32_t>(line_.GetNamedNumber(L"color")),
        static_cast<int>(line_.GetNamedNumber(L"opacity")), false,
        canvas_.RecentColors(),
        [this, ticket](uint32_t rgb, int opacity, bool valid) {
          if (ticket.expired() || !Selected())
            return;
          if (valid) {
            draft_.SetNamedValue(L"color", Value::CreateNumberValue(rgb));
            draft_.SetNamedValue(L"opacity", Value::CreateNumberValue(opacity));
            valid = Preview();
          }
          if (!valid) {
            canvas_.ConnectionStyle(id_, {}, true);
            preview_ = false;
          }
          swatch_.Fill(SolidColorBrush(Ink(valid ? draft_ : line_)));
          if (done_)
            done_.IsEnabled(valid);
        },
        [this, ticket] {
          if (!ticket.expired())
            Commit();
        },
        [this, ticket](bool active) {
          if (!ticket.expired())
            composing_ = active;
        },
        [this, ticket] {
          if (!ticket.expired())
            ClosePopup();
        }));
    body.Children().Append(scroll);
    ShowDraft(body, color_);
  }

  void WeightPanel() {
    if (!Selected())
      return;
    auto body = Draft();
    body.Children().Append(Text(L"Thickness", 13));
    Slider slider;
    Name(slider, L"Thickness in points");
    slider.Minimum(1);
    slider.Maximum(32);
    slider.StepFrequency(1);
    slider.Value(line_.GetNamedNumber(L"width"));
    slider.ValueChanged([this, ticket = Ticket()](auto&&, const auto& args) {
      if (ticket.expired())
        return;
      const int width = static_cast<int>(std::round(args.NewValue()));
      if (width == draft_.GetNamedNumber(L"width"))
        return;
      draft_.SetNamedValue(L"width", Value::CreateNumberValue(width));
      if (Preview())
        weight_.Content(Disclosure(to_hstring(width) + L" pt", width));
    });
    FolioColorControls::BindSlider(slider, Ticket(), dragging_,
                                   [this](bool released) {
                                     if (!released)
                                       ClosePopup();
                                     else if (preview_)
                                       Commit();
                                   });
    body.Children().Append(slider);
    ShowDraft(body, weight_);
  }

  void LabelPreview() {
    if (composing_ || !draft_)
      return;
    const bool valid = Preview();
    hint_.Text(valid ? L"Drag the label along the line to move it."
                     : L"Use one line of up to 160 characters.");
    done_.IsEnabled(valid);
    remove_.IsEnabled(!draft_.GetNamedString(L"label").empty());
    const bool follow = draft_.GetNamedBoolean(L"follow");
    Mark(horizontal_, !follow);
    Mark(follow_, follow);
  }

  void LabelPanel() {
    if (!Selected())
      return;
    auto body = Draft();
    TextBox field;
    label_field_ = field;
    Name(field, L"Connection label");
    field.PlaceholderText(L"Connection label");
    field.Text(draft_.GetNamedString(L"label"));
    field.Loaded([ticket = Ticket()](const auto& sender, auto&&) {
      if (!ticket.expired())
        sender.template as<TextBox>().Focus(FocusState::Programmatic);
    });
    field.TextCompositionStarted([this, ticket = Ticket()](auto&&, auto&&) {
      if (!ticket.expired())
        composing_ = true;
    });
    field.TextCompositionEnded([this, ticket = Ticket()](const auto& sender,
                                                         auto&&) {
      if (ticket.expired())
        return;
      composing_ = false;
      draft_.SetNamedValue(L"label", Value::CreateStringValue(
                                         sender.template as<TextBox>().Text()));
      LabelPreview();
    });
    field.TextChanged([this, ticket = Ticket()](auto&& sender, auto&&) {
      if (ticket.expired() || composing_)
        return;
      draft_.SetNamedValue(L"label", Value::CreateStringValue(
                                         sender.template as<TextBox>().Text()));
      LabelPreview();
    });
    field.KeyDown([this, ticket = Ticket()](
                      auto&&, const Input::KeyRoutedEventArgs& args) {
      if (ticket.expired() || composing_ ||
          args.Key() != Windows::System::VirtualKey::Enter)
        return;
      args.Handled(true);
      if (done_.IsEnabled())
        Commit();
    });
    body.Children().Append(field);
    StackPanel modes;
    modes.Orientation(Orientation::Horizontal);
    modes.Spacing(4);
    for (bool follow : {false, true}) {
      const hstring label = follow ? L"Follow path" : L"Horizontal";
      auto button = style_.MakeButton(label);
      button.Content(box_value(label));
      button.Width(126);
      button.Height(28);
      Mark(button, follow == draft_.GetNamedBoolean(L"follow"));
      button.Click([this, ticket = Ticket(), follow](auto&&, auto&&) {
        if (ticket.expired() || composing_)
          return;
        draft_.SetNamedValue(L"follow", Value::CreateBooleanValue(follow));
        LabelPreview();
      });
      (follow ? follow_ : horizontal_) = button;
      modes.Children().Append(button);
    }
    body.Children().Append(modes);
    hint_ = Text(L"Drag the label along the line to move it.");
    hint_.Foreground(style_.secondary());
    hint_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        hint_, Automation::Peers::AutomationLiveSetting::Polite);
    body.Children().Append(hint_);
    ShowDraft(body, label_, true);
  }

  struct Choice {
    const wchar_t *label, *value;
  };
  static constexpr Choice kTips[] = {{L"None", L"none"},
                                     {L"Arrow", L"arrow"},
                                     {L"Dot", L"dot"},
                                     {L"Diamond", L"diamond"},
                                     {L"Bar", L"bar"}};
  static constexpr Choice kPatterns[] = {{L"Solid", L"solid"},
                                         {L"Dashed", L"dashed"},
                                         {L"Dotted", L"dotted"}};
  const SidebarStyle& style_;
  FolioCanvas& canvas_;
  Button elbow_{nullptr}, curve_{nullptr}, cancel_{nullptr}, path_{nullptr},
      color_{nullptr}, weight_{nullptr}, pattern_{nullptr}, ends_{nullptr},
      label_{nullptr};
  Button horizontal_{nullptr}, follow_{nullptr}, remove_{nullptr},
      done_{nullptr};
  TextBlock prompt_{nullptr}, hint_{nullptr};
  TextBox label_field_{nullptr};
  Shapes::Ellipse swatch_;
  Border left_, right_;
  uint32_t id_ = 0, bends_ = 0;
  bool visible_ = false, creating_ = false, custom_ = false, preview_ = false,
       composing_ = false;
  int rows_ = 0;
  std::optional<uint32_t> dragging_;
  Json line_{nullptr}, draft_{nullptr};
  Popup open_{nullptr};
  Button source_{nullptr};
  uint64_t focus_generation_ = 0;
  std::shared_ptr<int> life_ = std::make_shared<int>(0), ticket_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_CONNECTION_INSPECTOR_H_
