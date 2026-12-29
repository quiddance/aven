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
      if (i >= kLeft) {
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
      if (life.expired() || !current_)
        return false;
      const auto last = vertical_ ? kBottom : kRight;
      return buttons_[reverse ? last : kFamily].Focus(FocusState::Keyboard);
    };
    canvas_.formatting_focused = [this, life] {
      if (life.expired() || !current_)
        return false;
      for (const auto& button : buttons_) {
        if (button.FocusState() != FocusState::Unfocused ||
            (button.Flyout() && button.Flyout().IsOpen()))
          return true;
      }
      return false;
    };
    canvas_.toggle_style = [this, life](WPARAM key) {
      if (life.expired() || !current_)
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

  bool composing() const { return connections_.composing(); }
  bool Escape() { return connections_.Escape(); }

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
    ++generation_;
    current_ = nullptr;
    papers_ = nullptr;
    card.Visibility(Visibility::Collapsed);
    for (auto index : {kFamily, kSize, kPaper})
      buttons_[index].Flyout().Hide();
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
    const double family =
        std::clamp(available - (papers_ ? 106 : 66), 68., 112.);
    buttons_[kFamily].Width(family);
    if (family_label_)
      family_label_.MaxWidth(family - 20);
    const double font = family + 64 + (papers_ ? 42 : 0);
    const double emphasis = 126;
    const bool stack_axes = vertical_ && available < 196;
    const double alignment = vertical_ && !stack_axes ? 196 : 94;
    const double formatting = emphasis + 8 + alignment;
    const double all = font + 8 + formatting;
    const int rows = available >= all ? 1 : available >= formatting ? 2 : 3;
    const double total =
        rows == 1 ? all : std::max(font, rows == 2 ? formatting : alignment);
    controls_.Width(total);
    controls_.Height(32 * (rows + (stack_axes ? 1 : 0)) - 4);
    const auto place = [&](size_t i, double x, int row) {
      Canvas::SetLeft(buttons_[i], x);
      Canvas::SetTop(buttons_[i], row * 32.);
    };
    const double first = (total - (rows == 1 ? all : font)) / 2;
    place(kFamily, first, 0);
    place(kSize, first + family + 2, 0);
    place(kPaper, first + family + 66, 0);
    const double second =
        rows == 1 ? font + 8
                  : (total - (rows == 2 ? formatting : emphasis)) / 2;
    for (size_t i = kBold; i <= kStrike; ++i)
      place(i, second + (i - kBold) * 32, rows == 1 ? 0 : 1);
    const double last =
        rows == 3 ? (total - alignment) / 2 : second + emphasis + 8;
    for (size_t i = kLeft; i <= kRight; ++i)
      place(i, last + (i - kLeft) * 32, rows - 1);
    for (size_t i = kTop; i <= kBottom; ++i)
      place(i, last + (stack_axes ? 0 : 102) + (i - kTop) * 32,
            stack_axes ? rows : rows - 1);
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
    const bool is_default =
        active == FolioPlaceText || active == FolioPlaceNote;
    double id = 0;
    Json next{nullptr};
    bool note = false;
    bool shape_label = false;
    if (is_default && Has(state, L"defaults", Type::Object)) {
      note = active == FolioPlaceNote;
      const auto defaults = state.GetNamedObject(L"defaults");
      const auto kind = note ? L"note" : L"text";
      if (Has(defaults, kind, Type::Object))
        next = defaults.GetNamedObject(kind);
    } else if (active == FolioSelect &&
               Has(state, L"selection", Type::Number) &&
               state.GetNamedNumber(L"multiple", 0) <= 1 &&
               Has(state, L"style", Type::Object) &&
               Has(state, L"kind", Type::String)) {
      const auto kind = state.GetNamedString(L"kind");
      note = kind == L"note";
      shape_label = state.GetNamedBoolean(L"editingShape", false);
      if (note || kind == L"text" || shape_label) {
        id = state.GetNamedNumber(L"selection");
        next = state.GetNamedObject(L"style");
      }
    }
    if (!next) {
      if (current_)
        Dismiss();
      return;
    }
    const bool vertical = note || shape_label;
    if (current_ && (id_ != id || target_ != active || note_ != note ||
                     vertical_ != vertical))
      Dismiss();
    // Inline caret updates frequently carry an unchanged style. Keep the
    // mounted controls and their focus instead of replacing them on each key.
    if (current_ && current_.Stringify() == next.Stringify())
      return;
    current_ = next;
    id_ = id;
    note_ = note;
    vertical_ = vertical;
    target_ = active;
    papers_ = note && Has(state, L"notePapers", Type::Array)
                  ? state.GetNamedArray(L"notePapers")
                  : nullptr;
    Name(card, is_default ? L"New object style" : L"Selected object style");
    auto family = current_.GetNamedString(L"font");
    for (const auto& choice : kFonts)
      if (family == choice.key) {
        family = choice.name;
        break;
      }
    Disclosure(kFamily, family);
    Disclosure(kSize,
               to_hstring(static_cast<int>(current_.GetNamedNumber(L"size"))) +
                   L" pt");
    for (size_t i = kBold; i <= kBottom; ++i) {
      const auto& field = kFields[i];
      if (i >= kTop)
        buttons_[i].Visibility(vertical_ ? Visibility::Visible
                                         : Visibility::Collapsed);
      const bool on =
          field.choice ? current_.GetNamedString(field.key, L"") == field.choice
                       : current_.GetNamedBoolean(field.key, false);
      buttons_[i].Background(on ? style_.selected() : style_.clear());
      Automation::AutomationProperties::SetItemStatus(buttons_[i],
                                                      on ? L"Selected" : L"");
    }
    buttons_[kPaper].Visibility(papers_ ? Visibility::Visible
                                        : Visibility::Collapsed);
    if (papers_) {
      const auto fill = current_.GetNamedNumber(L"fill");
      for (auto value : papers_) {
        auto paper = value.GetObject();
        if (paper.GetNamedNumber(L"fill") == fill) {
          Disclosure(kPaper, paper.GetNamedString(L"name"),
                     static_cast<uint32_t>(fill));
          break;
        }
      }
    }
    card.Visibility(Visibility::Visible);
  }

  Border card;

 private:
  friend struct SidebarSpacesTest;
  enum Index {
    kFamily,
    kSize,
    kPaper,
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
       {L"bold", L"Bold", L"B", 30, nullptr},
       {L"italic", L"Italic", L"I", 30, nullptr},
       {L"underline", L"Underline", L"U", 30, nullptr},
       {L"strikethrough", L"Strikethrough", L"S", 30, nullptr},
       {L"align", L"Align left", nullptr, 30, L"left"},
       {L"align", L"Align center", nullptr, 30, L"center"},
       {L"align", L"Align right", nullptr, 30, L"right"},
       {L"vertical", L"Align top", nullptr, 30, L"top"},
       {L"vertical", L"Align middle", nullptr, 30, L"middle"},
       {L"vertical", L"Align bottom", nullptr, 30, L"bottom"}}};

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

  void Disclosure(size_t index, const hstring& value, uint32_t fill = 0) {
    auto button = buttons_[index];
    Name(button, hstring(kFields[index].name) + L", " + value);
    StackPanel face;
    face.Orientation(Orientation::Horizontal);
    face.Spacing(5);
    if (index == kPaper) {
      Border swatch;
      swatch.Width(18);
      swatch.Height(18);
      swatch.CornerRadius(Radius(3));
      swatch.Background(
          Brush({255, static_cast<uint8_t>(fill >> 16),
                 static_cast<uint8_t>(fill >> 8), static_cast<uint8_t>(fill)}));
      swatch.BorderBrush(style_.divider());
      swatch.BorderThickness({1, 1, 1, 1});
      face.Children().Append(swatch);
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
    const auto key = kFields[index].key;
    const auto add = [&](const hstring& label, const Value& value,
                         bool selected) {
      ToggleMenuFlyoutItem item;
      item.Text(label);
      item.IsChecked(selected);
      item.Click([this, life = std::weak_ptr<int>(life_), token = generation_,
                  index, value](auto&&, auto&&) {
        if (!life.expired() && token == generation_)
          Apply(index, value);
      });
      menu.Items().Append(item);
    };
    if (index == kFamily) {
      const auto selected = current_.GetNamedString(key);
      for (const auto& item : kFonts)
        add(item.name, Value::CreateStringValue(item.key),
            item.key == selected);
    } else if (index == kSize) {
      const auto selected = current_.GetNamedNumber(key);
      for (int size : {10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72, 96})
        add(to_hstring(size) + L" pt", Value::CreateNumberValue(size),
            size == selected);
    } else if (papers_) {
      const auto selected = current_.GetNamedNumber(key);
      for (auto value : papers_) {
        auto paper = value.GetObject();
        auto fill = paper.GetNamedNumber(L"fill");
        add(paper.GetNamedString(L"name"), Value::CreateNumberValue(fill),
            selected == fill);
      }
    }
  }

  bool Toggle(size_t index) {
    return current_ &&
           Apply(index, Value::CreateBooleanValue(!current_.GetNamedBoolean(
                            kFields[index].key, false)));
  }

  bool Apply(size_t index, const Value& value) {
    if (!current_ || !canvas_.window() || canvas_.composing() ||
        canvas_.tool() != target_)
      return false;
    const auto key = kFields[index].key;
    Json next = Json::Parse(current_.Stringify());
    next.SetNamedValue(key, value);
    Json payload = next;
    if (index == kSize || index == kFamily) {
      payload = Json();
      payload.SetNamedValue(L"field", Value::CreateStringValue(key));
      payload.SetNamedValue(L"style", next);
    }
    const auto life = std::weak_ptr<int>(life_);
    const bool applied = canvas_.Format(
        target_ == FolioSelect ? 0 : static_cast<double>(target_), id_,
        to_string(payload.Stringify()));
    if (applied && !life.expired())
      canvas_.Focus();
    return applied;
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
  bool note_ = false, vertical_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_INSPECTOR_H_
