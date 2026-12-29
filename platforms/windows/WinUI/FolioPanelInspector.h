#ifndef AVEN_WINDOWS_WINUI_FOLIO_PANEL_INSPECTOR_H_
#define AVEN_WINDOWS_WINUI_FOLIO_PANEL_INSPECTOR_H_

#include <algorithm>
#include <array>
#include <memory>
#include <string>

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.UI.Text.h>

#include "FolioCanvas.h"
#include "FolioConnectionInspector.h"
#include "FolioColorControls.h"
#include "FolioTypeControls.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Like FolioInspector.swift, present the selected object's style or the
// active placement tool's defaults. Canvas owns validation, undo and text runs.
class FolioPanelInspector {
  using Json = Windows::Data::Json::JsonObject;
  using Value = Windows::Data::Json::JsonValue;
  using Type = Windows::Data::Json::JsonValueType;
  using Array = Windows::Data::Json::JsonArray;

 public:
  FolioPanelInspector(const SidebarStyle& style, FolioCanvas& canvas)
      : style_(style), canvas_(canvas), connections_(style, canvas) {
    card.Visibility(Visibility::Collapsed);
    card.VerticalAlignment(VerticalAlignment::Bottom);
    card.HorizontalAlignment(HorizontalAlignment::Center);
    card.BorderBrush(style_.divider());
    card.BorderThickness({1, 1, 1, 1});
    card.CornerRadius(Radius(14));
    card.Padding({5, 5, 5, 5});
    card.Child(controls_);
    const auto life = std::weak_ptr<int>(life_);
    image_row_.Orientation(Orientation::Horizontal);
    image_row_.Spacing(10);
    image_name_.TextTrimming(TextTrimming::CharacterEllipsis);
    image_name_.VerticalAlignment(VerticalAlignment::Center);
    image_name_.Margin({6, 0, 0, 0});
    image_name_.FontSize(13);
    image_row_.Children().Append(image_name_);
    edit_image_ = style_.MakeButton(L"Edit image");
    edit_image_.Content(box_value(L"Edit image"));
    edit_image_.Height(28);
    edit_image_.Padding({12, 0, 12, 0});
    edit_image_.CornerRadius(Radius(6));
    edit_image_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && image_id_ && canvas_.edit_image)
        canvas_.edit_image();
    });
    image_row_.Children().Append(edit_image_);
    selection_.Orientation(Orientation::Horizontal);
    selection_.Spacing(10);
    count_.Foreground(style_.secondary());
    count_.FontSize(13);
    count_.VerticalAlignment(VerticalAlignment::Center);
    count_.TextAlignment(TextAlignment::Center);
    count_.TextTrimming(TextTrimming::CharacterEllipsis);
    Automation::AutomationProperties::SetLiveSetting(
        count_, Automation::Peers::AutomationLiveSetting::Polite);
    selection_.Children().Append(count_);
    Border divider;
    divider.Background(style_.divider());
    divider.Width(1);
    divider.Height(16);
    selection_.Children().Append(divider);
    group_button_ = style_.MakeButton(L"Group");
    group_button_.Height(28);
    group_button_.Width(84);
    group_button_.CornerRadius(Radius(6));
    group_button_.FontWeight(Windows::UI::Text::FontWeight{600});
    group_button_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Group(grouped_);
    });
    selection_.Children().Append(group_button_);
    for (size_t i = 0; i < kFields.size(); ++i) {
      const auto& field = kFields[i];
      auto button = style_.MakeButton(field.name);
      button.Height(28);
      button.Padding({0, 0, 0, 0});
      button.CornerRadius(Radius(6));
      button.Width(field.width);
      if (i == kSize || i == kPaper || i == kTextColor || i >= kStroke) {
        button.Click([this, life, i](auto&&, auto&&) {
          if (!life.expired() &&
              buttons_[i].Visibility() == Visibility::Visible)
            Open(i);
        });
      } else if (i >= kLeft) {
        button.Content(AlignmentGlyph(i));
        button.Click([this, life, i](auto&&, auto&&) {
          if (!life.expired() &&
              buttons_[i].Visibility() == Visibility::Visible)
            Apply(i, Value::CreateStringValue(kFields[i].choice));
        });
      } else if (field.letter) {
        TextBlock letter;
        letter.Text(field.letter);
        letter.FontSize(14);
        if (i == kBold)
          letter.FontWeight(Windows::UI::Text::FontWeight{700});
        else if (i == kItalic)
          letter.FontStyle(Windows::UI::Text::FontStyle::Italic);
        else
          letter.TextDecorations(
              i == kUnderline
                  ? Windows::UI::Text::TextDecorations::Underline
                  : Windows::UI::Text::TextDecorations::Strikethrough);
        button.Content(letter);
        button.Click([this, life, i](auto&&, auto&&) {
          if (!life.expired())
            Toggle(i);
        });
      } else {
        MenuFlyout menu;
        // Keep choices above the separately composed canvas HWND.
        menu.ShouldConstrainToRootBounds(false);
        menu.Placement(Controls::Primitives::FlyoutPlacementMode::Top);
        menu.Opening([this, life, i](auto&&, auto&&) {
          if (!life.expired() && current_)
            Choices(i);
        });
        menu.Closed([this, life](auto&&, auto&&) {
          if (!life.expired())
            canvas_.RecheckTextFocus();
        });
        button.Flyout(menu);
      }
      buttons_[i] = button;
      controls_.Children().Append(button);
    }
    controls_.LostFocus([this, life](auto&&, auto&&) {
      if (!life.expired())
        canvas_.RecheckTextFocus();
    });
    canvas_.focus_formatting = [this, life](bool reverse) {
      if (life.expired() || !current_ || !text_)
        return false;
      const auto last = vertical_ ? kBottom : kRight;
      return buttons_[reverse ? last : kFamily].Focus(FocusState::Keyboard);
    };
    canvas_.formatting_focused = [this, life] {
      if (life.expired() || !current_)
        return false;
      if (popup_)
        return true;
      for (const auto& button : buttons_) {
        if (button.FocusState() != FocusState::Unfocused ||
            (button.Flyout() && button.Flyout().IsOpen()))
          return true;
      }
      return false;
    };
    canvas_.toggle_style = [this, life](WPARAM key) {
      if (life.expired() || !current_ || !text_ || popup_)
        return false;
      switch (key) {
        case 'B':
          return Toggle(kBold);
        case 'I':
          return Toggle(kItalic);
        case 'U':
          return Toggle(kUnderline);
        case 'X':
          return Toggle(kStrike);
      }
      return false;
    };
  }

  ~FolioPanelInspector() { life_.reset(); }

  bool composing() const { return composing_ || connections_.composing(); }
  bool Escape() {
    if (!popup_)
      return connections_.Escape();
    if (!composing_)
      Finish(false, true);
    return true;
  }

  bool CanGroup(bool ungroup) const {
    return multi_ && grouped_ == ungroup && canvas_.tool() == FolioSelect &&
           canvas_.window() && !canvas_.composing() && !canvas_.manipulating();
  }

  void Group(bool ungroup) {
    if (!CanGroup(ungroup))
      return;
    const auto life = std::weak_ptr<int>(life_);
    canvas_.Invoke(FolioSetGroup, ungroup ? -1 : 1);
    if (!life.expired())
      canvas_.Focus();
  }

  uint32_t image_id() const { return image_id_; }
  hstring image_name() const { return image_name_.Text(); }

  void Dismiss() {
    if (image_id_) {
      image_id_ = 0;
      image_name_.Text(L"");
      card.Child(controls_);
    }
    if (multi_) {
      multi_ = false;
      card.Child(controls_);
    }
    if (connection_) {
      connection_ = false;
      connections_.Dismiss();
      card.Child(controls_);
    }
    Finish(false, false);
    ++generation_;
    current_ = nullptr;
    papers_ = nullptr;
    card.Visibility(Visibility::Collapsed);
    buttons_[kFamily].Flyout().Hide();
  }

  void Layout(double width, double palette_height) {
    card.Margin({8, 0, 8, 18 + palette_height + 10});
    if (image_id_) {
      image_name_.MaxWidth(std::clamp(width - 160., 0., 138.));
      image_name_.Visibility(width < 244 ? Visibility::Collapsed
                                         : Visibility::Visible);
      return;
    }
    if (multi_) {
      // Match the 205-point selection bar, giving the count less room first.
      count_.Width(std::clamp(width - 133., 0., 100.));
      return;
    }
    if (connection_) {
      connections_.Layout(width);
      return;
    }
    // Keep the same button instances and tab order when wrapping. The
    // inspector border, inner padding and side margins consume 28 DIPs.
    const double available = std::max(0., width - 28);
    // Wrap whole groups before splitting either alignment axis. Keep native
    // buttons mounted so changing the panel width preserves keyboard focus.
    std::array<double, kCount> x{}, widths{};
    std::array<size_t, kCount> rows{};
    size_t row = 0;
    const auto group = [&](size_t first, size_t last) {
      double span = 0;
      for (size_t i = first; i <= last; ++i)
        if (buttons_[i].Visibility() == Visibility::Visible)
          span += buttons_[i].Width() + 2;
      if (!span)
        return;
      span -= 2;
      if (widths[row] && widths[row] + 8 + span > available)
        ++row;
      double left = widths[row] ? widths[row] + 8 : 0;
      for (size_t i = first; i <= last; ++i) {
        if (buttons_[i].Visibility() != Visibility::Visible)
          continue;
        x[i] = left;
        rows[i] = row;
        left += buttons_[i].Width() + 2;
      }
      widths[row] = left - 2;
    };
    if (text_) {
      const double extra = papers_ ? 106 : 64;
      const double family = std::clamp(available - extra, 68., 112.);
      buttons_[kFamily].Width(family);
      if (family_label_)
        family_label_.MaxWidth(family - 20);
      group(kFamily, kPaper);
      group(kTextColor, kStrike);
      group(kLeft, kRight);
      group(kTop, kBottom);
    } else {
      for (size_t i = kStroke; i < kCount; ++i)
        group(i, i);
    }
    const auto total = *std::max_element(widths.begin(), widths.end());
    controls_.Width(total);
    controls_.Height(28 + row * 32);
    for (size_t i = 0; i < kCount; ++i) {
      const size_t line = rows[i];
      Canvas::SetLeft(buttons_[i], x[i] + (total - widths[line]) * .5);
      Canvas::SetTop(buttons_[i], 32. * line);
    }
  }

  void Update(const Json& state,
              const hstring& group_key = {},
              const hstring& ungroup_key = {}) {
    const auto active = canvas_.tool();
    const auto multiple = state.GetNamedNumber(L"multiple", 0);
    if (active == FolioSelect && multiple <= 1 && canvas_.edit_image &&
        Has(state, L"selection", Type::Number) &&
        Has(state, L"media", Type::Object)) {
      const auto selected = state.GetNamedNumber(L"selection");
      if (selected > 0 && selected <= UINT32_MAX) {
        const auto id = static_cast<uint32_t>(selected);
        const auto media = state.GetNamedObject(L"media").GetNamedObject(
            to_hstring(id), nullptr);
        if (media && media.GetNamedString(L"kind", L"") == L"image") {
          if (!image_id_) {
            Dismiss();
            Name(card, L"Image");
            card.Child(image_row_);
          }
          image_id_ = id;
          const auto name = media.GetNamedString(L"name", L"Image");
          if (image_name_.Text() != name) {
            image_name_.Text(name);
            ToolTipService::SetToolTip(image_name_, box_value(name));
            Automation::AutomationProperties::SetHelpText(edit_image_, name);
          }
          card.Visibility(Visibility::Visible);
          return;
        }
      }
    }
    if (image_id_)
      Dismiss();
    if (active == FolioSelect && multiple > 1) {
      const bool grouped = state.GetNamedBoolean(L"grouped", false);
      const auto& key = grouped ? ungroup_key : group_key;
      const auto count =
          to_hstring(static_cast<uint32_t>(multiple)) + L" selected";
      if (!multi_) {
        Dismiss();
        Name(card, L"Selection");
        card.Child(selection_);
      }
      if (count != count_.Text()) {
        count_.Text(count);
        Automation::AutomationProperties::SetHelpText(group_button_, count);
      }
      if (!multi_ || grouped != grouped_ || key != group_key_) {
        grouped_ = grouped;
        group_key_ = key;
        const hstring action(grouped ? L"Ungroup" : L"Group");
        Name(group_button_, action);
        group_button_.Content(box_value(action));
        Automation::AutomationProperties::SetAcceleratorKey(group_button_, key);
        ToolTipService::SetToolTip(
            group_button_,
            box_value(key.empty() ? action : action + L" (" + key + L")"));
      }
      multi_ = true;
      card.Visibility(Visibility::Visible);
      return;
    }
    if (multi_)
      Dismiss();
    const bool creating = active == FolioArmConnection;
    if (creating ||
        (active == FolioSelect && Has(state, L"selection", Type::Number) &&
         Has(state, L"link", Type::Object) &&
         state.GetNamedNumber(L"multiple", 0) <= 1)) {
      if (!connection_) {
        Dismiss();
        connection_ = true;
        card.Child(connections_.controls);
      }
      Name(card, creating ? L"Connect objects" : L"Connection");
      connections_.Update(state, creating);
      card.Visibility(Visibility::Visible);
      return;
    }
    if (connection_)
      Dismiss();
    hstring kind;
    switch (active) {
      case FolioPlaceText:
        kind = L"text";
        break;
      case FolioPlaceNote:
        kind = L"note";
        break;
      case FolioPen:
        kind = L"pen";
        break;
      case FolioArrow:
        kind = L"arrow";
        break;
      case FolioRectangle:
        kind = L"rectangle";
        break;
      case FolioEllipse:
        kind = L"ellipse";
        break;
      case FolioDiamond:
        kind = L"diamond";
        break;
      default:
        break;
    }
    const bool is_default = !kind.empty();
    double id = 0;
    Json next{nullptr};
    bool shape_label = false;
    if (is_default && Has(state, L"defaults", Type::Object)) {
      next = state.GetNamedObject(L"defaults").GetNamedObject(kind, nullptr);
    } else if (active == FolioSelect &&
               Has(state, L"selection", Type::Number) &&
               Has(state, L"style", Type::Object) &&
               Has(state, L"kind", Type::String)) {
      kind = state.GetNamedString(L"kind");
      if (kind == L"text" || kind == L"note" || kind == L"pen" ||
          kind == L"arrow" || kind == L"rectangle" || kind == L"ellipse" ||
          kind == L"diamond") {
        id = state.GetNamedNumber(L"selection");
        shape_label = state.GetNamedBoolean(L"editingShape", false);
        next = state.GetNamedObject(L"style");
      }
    }
    const bool note = kind == L"note";
    if (!next) {
      if (current_)
        Dismiss();
      return;
    }
    const bool vertical = note || shape_label;
    if (current_ && (id_ != id || target_ != active || kind_ != kind ||
                     vertical_ != vertical))
      Dismiss();
    // Inline caret updates frequently carry an unchanged style. Keep the
    // mounted controls and their focus instead of replacing them on each key.
    if (current_ && (popup_ || current_.Stringify() == next.Stringify()))
      return;
    current_ = next;
    id_ = id;
    kind_ = kind;
    text_ = kind == L"text" || note || shape_label;
    shape_ = !text_ &&
             (kind == L"rectangle" || kind == L"ellipse" || kind == L"diamond");
    vertical_ = vertical;
    target_ = active;
    papers_ = note && Has(state, L"notePapers", Type::Array)
                  ? state.GetNamedArray(L"notePapers")
                  : nullptr;
    Name(card, is_default ? L"New object style" : L"Selected object style");
    for (size_t i = 0; i < kCount; ++i) {
      bool visible = text_ ? i < kStroke && (i < kTop || vertical_) &&
                                 (i != kPaper || papers_)
                           : i == kStroke || i == kWidth ||
                                 (i == kFill && shape_) ||
                                 (i == kOpacity && !shape_) ||
                                 (i == kRadius && shape_ && kind != L"ellipse");
      buttons_[i].Visibility(visible ? Visibility::Visible
                                     : Visibility::Collapsed);
    }
    Present(current_);
    card.Visibility(Visibility::Visible);
  }

  Border card;

 private:
  friend struct SidebarSpacesTest;

  void Present(const Json& style) {
    if (!text_) {
      PaintButton(kStroke, style);
      if (shape_)
        PaintButton(kFill, style);
      MeasureButton(kWidth, style);
      MeasureButton(shape_ ? kRadius : kOpacity, style);
      return;
    }
    PaintButton(kTextColor, style);
    auto family = style.GetNamedString(L"font");
    for (const auto& choice : kFonts)
      if (family == choice.key) {
        family = choice.name;
        break;
      }
    Disclosure(kFamily, family);
    Disclosure(
        kSize,
        to_hstring(static_cast<int>(style.GetNamedNumber(L"size"))) + L" pt");
    for (size_t i = kBold; i <= kBottom; ++i) {
      const auto& field = kFields[i];
      const bool on = field.choice
                          ? style.GetNamedString(field.key, L"") == field.choice
                          : style.GetNamedBoolean(field.key, false);
      buttons_[i].Background(on ? style_.selected() : style_.clear());
      Automation::AutomationProperties::SetItemStatus(buttons_[i],
                                                      on ? L"Selected" : L"");
    }
    if (papers_) {
      const auto fill = style.GetNamedNumber(L"fill");
      for (auto value : papers_) {
        auto paper = value.GetObject();
        if (paper.GetNamedNumber(L"fill") == fill) {
          Disclosure(kPaper, paper.GetNamedString(L"name"),
                     static_cast<uint32_t>(fill),
                     static_cast<uint32_t>(paper.GetNamedNumber(L"fold")));
          break;
        }
      }
    }
  }

  enum Index {
    kFamily,
    kSize,
    kPaper,
    kTextColor,
    kBold,
    kItalic,
    kUnderline,
    kStrike,
    kLeft,
    kCenter,
    kRight,
    kTop,
    kMiddle,
    kBottom,
    kStroke,
    kFill,
    kWidth,
    kRadius,
    kOpacity,
    kCount
  };
  struct Field {
    const wchar_t *key, *name, *letter;
    double width;
    const wchar_t* choice;
  };
  static constexpr std::array<Field, kCount> kFields{
      {{L"font", L"Font", nullptr, 112, nullptr},
       {L"size", L"Font size", nullptr, 62, nullptr},
       {L"fill", L"Note background", nullptr, 40, nullptr},
       {L"color", L"Text color", nullptr, 46, nullptr},
       {L"bold", L"Bold", L"B", 30, nullptr},
       {L"italic", L"Italic", L"I", 30, nullptr},
       {L"underline", L"Underline", L"U", 30, nullptr},
       {L"strikethrough", L"Strikethrough", L"S", 30, nullptr},
       {L"align", L"Align left", nullptr, 30, L"left"},
       {L"align", L"Align center", nullptr, 30, L"center"},
       {L"align", L"Align right", nullptr, 30, L"right"},
       {L"vertical", L"Align top", nullptr, 30, L"top"},
       {L"vertical", L"Align middle", nullptr, 30, L"middle"},
       {L"vertical", L"Align bottom", nullptr, 30, L"bottom"},
       {L"color", L"Stroke", nullptr, 94, nullptr},
       {L"fill", L"Fill", nullptr, 78, nullptr},
       {L"width", L"Thickness", nullptr, 82, nullptr},
       {L"radius", L"Radius", nullptr, 96, nullptr},
       {L"opacity", L"Opacity", nullptr, 108, nullptr}}};

  // Draw the inspector symbols from Aven's Eidos alignment controls.
  Canvas AlignmentGlyph(size_t i) const {
    Canvas glyph;
    glyph.Width(28);
    glyph.Height(28);
    const auto line = [&](double x, double y, double end_x, double end_y) {
      Shapes::Line stroke;
      stroke.X1(x);
      stroke.Y1(y);
      stroke.X2(end_x);
      stroke.Y2(end_y);
      stroke.Stroke(style_.primary());
      stroke.StrokeThickness(1.6);
      glyph.Children().Append(stroke);
    };
    if (i <= kRight) {
      const double start = i == kLeft ? 6 : i == kRight ? 12 : 9;
      for (double y : {7., 15.}) {
        line(6, y, 22, y);
        line(start, y + 4, start + 10, y + 4);
      }
    } else {
      const double y = i == kTop ? 7 : i == kBottom ? 21 : 14;
      line(6, y, 22, y);
      for (double sign : {-1., 1.}) {
        if ((i == kTop && sign < 0) || (i == kBottom && sign > 0))
          continue;
        const double tip = y + sign * 3;
        line(14, 14 + sign * 8, 14, tip);
        line(11, tip + sign * 3, 14, tip);
        line(17, tip + sign * 3, 14, tip);
      }
    }
    return glyph;
  }

  struct Family {
    const wchar_t *key, *name;
  };
  static constexpr Family kFonts[] = {{L"sans", L"Helvetica Neue"},
                                      {L"serif", L"Georgia"},
                                      {L"mono", L"Menlo"},
                                      {L"rounded", L"Avenir Next"},
                                      {L"arial", L"Arial"},
                                      {L"verdana", L"Verdana"},
                                      {L"trebuchet", L"Trebuchet MS"},
                                      {L"gill", L"Gill Sans"},
                                      {L"optima", L"Optima"},
                                      {L"baskerville", L"Baskerville"},
                                      {L"charter", L"Charter"},
                                      {L"cochin", L"Cochin"},
                                      {L"palatino", L"Palatino"},
                                      {L"times", L"Times New Roman"},
                                      {L"rockwell", L"Rockwell"},
                                      {L"courier", L"Courier New"}};

  static bool Has(const Json& object, const wchar_t* key, Type type) {
    return object.HasKey(key) && object.GetNamedValue(key).ValueType() == type;
  }

  void Disclosure(size_t index,
                  const hstring& value,
                  uint32_t fill = 0,
                  uint32_t fold = 0) {
    auto button = buttons_[index];
    Name(button, hstring(kFields[index].name) + L", " + value);
    StackPanel face;
    face.Orientation(Orientation::Horizontal);
    face.Spacing(5);
    if (index == kPaper) {
      face.Children().Append(
          FolioTypeControls::PaperSwatch(fill, fold, 18, 18));
    } else {
      TextBlock label;
      label.Text(value);
      label.FontSize(12);
      label.TextTrimming(TextTrimming::CharacterEllipsis);
      label.MaxWidth(button.Width() - 20);
      if (index == kFamily)
        family_label_ = label;
      face.Children().Append(label);
    }
    face.Children().Append(NamedGlyph(L"chevron.down", 10));
    button.Content(face);
  }

  void Choices(size_t index) {
    const auto menu = buttons_[index].Flyout().as<MenuFlyout>();
    menu.Items().Clear();
    const auto selected = current_.GetNamedString(L"font");
    for (const auto& choice : kFonts) {
      ToggleMenuFlyoutItem item;
      item.Text(choice.name);
      item.FontFamily(Media::FontFamily(choice.name));
      item.IsChecked(selected == choice.key);
      const auto key = choice.key;
      item.Click([this, life = std::weak_ptr<int>(life_), token = generation_,
                  key](auto&&, auto&&) {
        if (!life.expired() && token == generation_)
          Apply(kFamily, Value::CreateStringValue(key));
      });
      menu.Items().Append(item);
    }
  }

  bool Toggle(size_t index) {
    return current_ &&
           Apply(index, Value::CreateBooleanValue(!current_.GetNamedBoolean(
                            kFields[index].key, false)));
  }

  const wchar_t* Label(size_t i) const {
    if (shape_ && i == kStroke)
      return L"Border";
    if (shape_ && i == kWidth)
      return L"Border width";
    return kFields[i].name;
  }
  const wchar_t* Key(size_t i) const {
    if (i == kTextColor && kind_ != L"note" && kind_ != L"text")
      return L"text_color";
    return kFields[i].key;
  }
  static const wchar_t* Alpha(size_t i) {
    return i == kFill ? L"fill_opacity" : L"opacity";
  }
  static bool IsPaint(size_t i) {
    return i == kTextColor || i == kStroke || i == kFill;
  }
  static TextBlock Caption(const hstring& value) {
    TextBlock label;
    label.Text(value);
    label.FontSize(12);
    label.VerticalAlignment(VerticalAlignment::Center);
    return label;
  }
  static StackPanel Face() {
    StackPanel face;
    face.Orientation(Orientation::Horizontal);
    face.Spacing(5);
    return face;
  }
  void PaintButton(size_t i, const Json& style) {
    const auto rgb = static_cast<uint32_t>(style.GetNamedNumber(Key(i)));
    const int percent = i == kTextColor
                            ? 100
                            : static_cast<int>(style.GetNamedNumber(Alpha(i)));
    auto face = Face();
    Border sample;
    sample.Width(18);
    sample.Height(18);
    sample.CornerRadius(Radius(4));
    sample.BorderThickness({1, 1, 1, 1});
    sample.BorderBrush(style_.divider());
    sample.Background(SolidColorBrush(Windows::UI::Color{
        static_cast<uint8_t>((percent * 255 + 50) / 100),
        static_cast<uint8_t>(rgb >> 16), static_cast<uint8_t>(rgb >> 8),
        static_cast<uint8_t>(rgb)}));
    face.Children().Append(sample);
    if (i != kTextColor)
      face.Children().Append(Caption(Label(i)));
    face.Children().Append(NamedGlyph(L"chevron.down", 10));
    buttons_[i].Content(face);
    wchar_t hex[12]{};
    swprintf_s(hex, L"#%06X", rgb);
    auto title = hstring(Label(i)) + L", " + hex;
    if (i != kTextColor)
      title = title + L", " + to_hstring(percent) + L"%";
    Name(buttons_[i], title);
    ToolTipService::SetToolTip(buttons_[i], box_value(title));
  }
  void MeasureButton(size_t i, const Json& style) {
    const int value = static_cast<int>(style.GetNamedNumber(Key(i)));
    const auto units = to_hstring(value) + (i == kOpacity ? L"%" : L" pt");
    auto face = Face();
    if (i == kWidth) {
      Border line;
      line.Width(18);
      line.Height(std::clamp(value * .5, 1., 16.));
      line.Background(style_.primary());
      line.CornerRadius(Radius(2));
      face.Children().Append(line);
    } else
      face.Children().Append(Caption(Label(i)));
    face.Children().Append(Caption(units));
    face.Children().Append(NamedGlyph(L"chevron.down", 10));
    buttons_[i].Content(face);
    const auto title = hstring(Label(i)) + L", " + units;
    Name(buttons_[i], title);
    ToolTipService::SetToolTip(buttons_[i], box_value(title));
  }

  static std::string Payload(size_t index, const Json& next) {
    if (index != kSize && index != kFamily && index != kTextColor)
      return to_string(next.Stringify());
    Json payload;
    payload.SetNamedValue(L"field",
                          Value::CreateStringValue(kFields[index].key));
    payload.SetNamedValue(L"style", next);
    return to_string(payload.Stringify());
  }

  bool Ready() const {
    return current_ && canvas_.window() && !canvas_.composing() &&
           !canvas_.manipulating() && canvas_.tool() == target_;
  }
  bool Send(size_t index, const Json& next) {
    return Ready() &&
           canvas_.Format(
               target_ == FolioSelect ? 0 : static_cast<double>(target_), id_,
               Payload(index, next));
  }
  bool Apply(size_t index, const Value& value) {
    if (!Ready() || popup_)
      return false;
    auto next = Json::Parse(current_.Stringify());
    next.SetNamedValue(Key(index), value);
    const auto life = std::weak_ptr<int>(life_);
    const bool applied = Send(index, next);
    if (applied && !life.expired())
      canvas_.Focus();
    return applied;
  }

  // A hover can replace the preview without replacing a typed value. Never
  // derive a new draft from the preview returned by Canvas in status().
  void Preview(int value, bool valid, bool hover, int opacity = -1) {
    if (!popup_ || !Ready())
      return;
    const auto index = field_;
    auto next = Json::Parse(current_.Stringify());
    if (valid) {
      next.SetNamedValue(Key(index), Value::CreateNumberValue(value));
      if (opacity >= 0 && index != kTextColor)
        next.SetNamedValue(Alpha(index), Value::CreateNumberValue(opacity));
    }
    // The displayed ink is the first character's color in a mixed range.
    // Restoring the sample must not recolor the remaining characters.
    const bool original = IsPaint(index) && valid &&
                          current_.GetNamedNumber(Key(index)) == value &&
                          (index == kTextColor ||
                           current_.GetNamedNumber(Alpha(index)) == opacity);
    if (id_) {
      if (valid && !original)
        valid = canvas_.PreviewStyle(id_, Payload(index, next));
      if (!valid || original)
        canvas_.PreviewStyle(id_, {});
    }
    if (!hover) {
      valid_ = valid;
      pending_ = valid && !original ? next : nullptr;
      if (done_)
        done_.IsEnabled(valid);
    }
    const auto displayed = valid && !original ? next : current_;
    if (!text_ && !shape_ && (index == kStroke || index == kOpacity)) {
      PaintButton(kStroke, displayed);
      MeasureButton(kOpacity, displayed);
    } else if (IsPaint(index))
      PaintButton(index, displayed);
    else if (index == kSize || index == kPaper)
      Present(displayed);
    else
      MeasureButton(index, displayed);
  }

  void Finish(bool save, bool restore) {
    if (!popup_)
      return;
    const auto life = std::weak_ptr<int>(life_);
    const auto popup = std::exchange(popup_, nullptr);
    const auto next = std::exchange(pending_, nullptr);
    const auto index = std::exchange(field_, kCount);
    request_.reset();
    done_ = nullptr;
    const bool commit =
        save && next && valid_ && !dragging_ && !composing_ && Ready();
    dragging_.reset();
    composing_ = false;
    if (id_ && canvas_.window())
      canvas_.PreviewStyle(id_, {});
    if (current_)
      Present(current_);
    if (commit) {
      const auto rgb =
          IsPaint(index)
              ? static_cast<uint32_t>(next.GetNamedNumber(Key(index)))
              : 0;
      const bool remember =
          IsPaint(index) && current_.GetNamedNumber(Key(index)) != rgb;
      const bool ok = Send(index, next);
      if (life.expired())
        return;
      if (ok && remember) {
        canvas_.RecentColors(rgb);
      }
    }
    const auto window = canvas_.window();
    const auto generation = ++generation_;
    auto button = buttons_[index];
    if (restore && window) {
      popup.Closed([this, life, generation, window, source = make_weak(button)](
                       auto&&, auto&&) {
        if (life.expired())
          return;
        controls_.DispatcherQueue().TryEnqueue(
            [this, life, generation, window, source] {
              if (life.expired() || generation != generation_ || !Ready() ||
                  canvas_.window() != window ||
                  GetForegroundWindow() != GetAncestor(window, GA_ROOT))
                return;
              auto button = source.get();
              if (!button || !button.IsLoaded() || !button.XamlRoot())
                return;
              auto focus =
                  Input::FocusManager::GetFocusedElement(button.XamlRoot());
              if (!focus || focus == button)
                canvas_.Focus();
            });
      });
    }
    popup.Hide();
    if (!life.expired())
      canvas_.RecheckTextFocus();
  }

  FrameworkElement MeasurePanel(size_t i) {
    StackPanel body;
    body.Width(220);
    const auto ticket = std::weak_ptr<int>(request_);
    const auto value = static_cast<int>(current_.GetNamedNumber(Key(i)));
    const auto title = hstring(Label(i)) + L"  ";
    const hstring unit = i == kOpacity ? L"%" : L" pt";
    const auto label = Caption(title + to_hstring(value) + unit);
    body.Children().Append(label);
    Slider slider;
    Name(slider,
         hstring(Label(i)) + (i == kOpacity ? L" in percent" : L" in points"));
    Automation::AutomationProperties::SetAutomationId(slider, L"FolioMeasure");
    slider.Minimum(i == kWidth ? 1 : 0);
    slider.Maximum(i == kWidth ? 32 : 100);
    slider.StepFrequency(1);
    slider.SmallChange(1);
    slider.Value(value);
    slider.ValueChanged(
        [this, ticket, label, title, unit](
            auto&&,
            const Controls::Primitives::RangeBaseValueChangedEventArgs& e) {
          if (ticket.expired())
            return;
          int next = static_cast<int>(std::round(e.NewValue()));
          label.Text(title + to_hstring(next) + unit);
          Preview(next, true, false);
        });
    // Release makes one undoable change. During a drag, dismissal or
    // cancellation discards the preview. Keyboard steps commit individually.
    FolioColorControls::BindSlider(
        slider, ticket, dragging_,
        [this](bool released) { Finish(released, true); });
    slider.PreviewKeyDown(
        [this, ticket, i](const auto& sender,
                          const Input::KeyRoutedEventArgs& args) {
          if (ticket.expired() || dragging_)
            return;
          using KeyCode = Windows::System::VirtualKey;
          const auto key = args.Key();
          const int step = key == KeyCode::Up || key == KeyCode::Right    ? 1
                           : key == KeyCode::Down || key == KeyCode::Left ? -1
                                                                          : 0;
          if (!step)
            return;
          args.Handled(true);
          auto control = sender.template as<Slider>();
          control.Value(std::clamp(control.Value() + step, control.Minimum(),
                                   control.Maximum()));
          if (ticket.expired() || !pending_ || !valid_)
            return;
          const auto next = std::exchange(pending_, nullptr);
          if (Send(i, next) && !ticket.expired())
            current_ = next;
        });
    body.Children().Append(slider);
    return body;
  }

  void Open(size_t index) {
    if (!Ready() || popup_ ||
        buttons_[index].Visibility() != Visibility::Visible)
      return;
    auto button = buttons_[index];
    field_ = index;
    valid_ = true;
    request_ = std::make_shared<int>(0);
    auto ticket = std::weak_ptr<int>(request_);
    const auto accept = [this, ticket] {
      if (!ticket.expired() && valid_ && !composing_)
        Finish(true, true);
    };
    const auto composition = [this, ticket](bool active) {
      if (!ticket.expired())
        composing_ = active;
    };
    popup_ = Flyout();
    StackPanel body;
    body.Spacing(8);
    const int original = static_cast<int>(current_.GetNamedNumber(Key(index)));
    if (IsPaint(index)) {
      const int opacity =
          index == kTextColor
              ? 100
              : static_cast<int>(current_.GetNamedNumber(Alpha(index)));
      auto picker = FolioColorControls::Build(
          style_, Label(index), original, opacity, index == kTextColor,
          canvas_.RecentColors(),
          [this, ticket](uint32_t rgb, int opacity, bool valid) {
            if (!ticket.expired())
              Preview(rgb, valid, false, opacity);
          },
          accept, composition,
          [this, ticket] {
            if (!ticket.expired())
              Finish(false, false);
          });
      ScrollViewer scroll;
      scroll.MaxHeight(456);
      scroll.Content(picker);
      body.Children().Append(scroll);
    } else if (index == kSize || index == kPaper) {
      auto preview = [this, ticket](int value, bool valid, bool hover) {
        if (!ticket.expired())
          Preview(value, valid, hover);
      };
      body.Children().Append(
          index == kSize ? FolioTypeControls::SizePanel(
                               style_, original, preview, accept, composition)
                         : FolioTypeControls::PaperPanel(
                               style_, papers_, original, preview, accept));
    } else
      body.Children().Append(MeasurePanel(index));
    if (index != kSize && index != kPaper) {
      auto actions = Face();
      actions.HorizontalAlignment(HorizontalAlignment::Right);
      Button cancel;
      cancel.Content(box_value(L"Cancel"));
      cancel.Click([this, ticket](auto&&, auto&&) {
        if (!ticket.expired())
          Finish(false, true);
      });
      done_ = Button();
      done_.Content(box_value(L"Done"));
      done_.Click([accept](auto&&, auto&&) { accept(); });
      actions.Children().Append(cancel);
      actions.Children().Append(done_);
      body.Children().Append(actions);
    }
    body.PreviewKeyDown(
        [this, ticket](auto&&, const Input::KeyRoutedEventArgs& e) {
          if (!ticket.expired() && !composing_ &&
              e.Key() == Windows::System::VirtualKey::Escape) {
            e.Handled(true);
            Finish(false, true);
          }
        });
    popup_.ShouldConstrainToRootBounds(false);
    popup_.Placement(Controls::Primitives::FlyoutPlacementMode::Top);
    popup_.Content(body);
    popup_.Closed([this, ticket](auto&&, auto&&) {
      if (!ticket.expired())
        Finish(true, false);
    });
    button.Focus(FocusState::Programmatic);
    if (!ticket.expired())
      popup_.ShowAt(button);
  }

  const SidebarStyle& style_;
  FolioCanvas& canvas_;
  FolioConnectionInspector connections_;
  bool connection_ = false;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  uint64_t generation_ = 0;
  std::array<Button, kCount> buttons_;
  Canvas controls_;
  uint32_t image_id_ = 0;
  StackPanel image_row_;
  TextBlock image_name_;
  Button edit_image_{nullptr};
  StackPanel selection_;
  TextBlock count_;
  Button group_button_{nullptr};
  hstring group_key_;
  bool multi_ = false, grouped_ = false;
  TextBlock family_label_{nullptr};
  Json current_{nullptr};
  Array papers_{nullptr};
  double id_ = 0;
  FolioEvent target_ = FolioSelect;
  bool vertical_ = false, text_ = false, shape_ = false;
  hstring kind_;
  Flyout popup_{nullptr};
  std::shared_ptr<int> request_;
  Json pending_{nullptr};
  Button done_{nullptr};
  size_t field_ = kCount;
  bool valid_ = false, composing_ = false;
  std::optional<uint32_t> dragging_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_INSPECTOR_H_
