#ifndef AVEN_WINDOWS_WINUI_FOLIO_TYPE_CONTROLS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_TYPE_CONTROLS_H_

#include <algorithm>
#include <array>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <memory>
#include <optional>
#include <string_view>

#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.System.h>

#include "SidebarStyle.h"

namespace aven::winui {

// Native presentation of FolioFontControls.swift and FolioNotePaper.swift.
// The inspector owns the draft and applies changes through Canvas. Hover
// changes the preview only, never the value to apply on light dismissal.
struct FolioTypeControls {
 private:
  using Properties = Automation::AutomationProperties;
  using Key = Windows::System::VirtualKey;
  static constexpr std::array<int, 14> kSizes{10, 12, 14, 16, 18, 20, 24,
                                              28, 32, 36, 48, 64, 72, 96};

  static std::optional<int> ParseSize(std::wstring_view input) {
    constexpr auto spaces = L" \t\r\n";
    const auto first = input.find_first_not_of(spaces);
    if (first == input.npos)
      return {};
    input = input.substr(first, input.find_last_not_of(spaces) - first + 1);
    int size = 0;
    for (const auto ch : input) {
      if (ch < L'0' || ch > L'9')
        return {};
      size = size * 10 + (ch - L'0');
      if (size > kSizes.back())
        return {};
    }
    if (size < kSizes.front())
      return {};
    return size;
  }

  template <typename T>
  struct Choice {
    std::optional<T> hovered;
    bool finished = false;
    bool composing = false;
  };

  template <typename T, typename Preview, typename Restore>
  static void Bind(const Button& button,
                   const std::shared_ptr<Choice<T>>& state,
                   T value,
                   Preview preview,
                   Restore restore,
                   const std::function<void()>& accept) {
    button.PointerEntered([state, value, preview](
                              auto&&, const Input::PointerRoutedEventArgs& e) {
      if (state->finished || state->composing ||
          e.Pointer().PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Mouse)
        return;
      state->hovered = value;
      preview(value, true, true);
    });
    const auto leave = [state, value, restore](auto&&, auto&&) {
      if (state->finished || state->hovered != value)
        return;
      state->hovered.reset();
      restore();
    };
    button.PointerExited(leave);
    button.PointerCanceled(leave);
    button.Click([state, value, preview, accept](auto&&, auto&&) {
      if (state->finished || state->composing)
        return;
      state->finished = true;
      preview(value, true, false);
      accept();
    });
  }

 public:
  static FrameworkElement SizePanel(
      const SidebarStyle& style,
      int initial,
      std::function<void(int, bool, bool)> preview,
      std::function<void()> accept,
      std::function<void(bool)> composition) {
    StackPanel panel;
    panel.Width(140);
    panel.Spacing(4);
    StackPanel entry;
    entry.Orientation(Orientation::Horizontal);
    entry.Spacing(6);
    TextBox field;
    Name(field, L"Custom font size in points");
    Properties::SetAutomationId(field, L"FolioCustomSize");
    Properties::SetHelpText(field,
                            L"10–96 points. Up and Down change by one point.");
    const auto original = std::find(kSizes.begin(), kSizes.end(), initial);
    field.PlaceholderText(original == kSizes.end() ? to_hstring(initial)
                                                   : hstring(L"Custom"));
    field.Width(110);
    field.FontSize(13);
    entry.Children().Append(field);
    TextBlock unit;
    unit.Text(L"pt");
    unit.Foreground(style.secondary());
    unit.VerticalAlignment(VerticalAlignment::Center);
    entry.Children().Append(unit);
    panel.Children().Append(entry);
    TextBlock hint;
    hint.Text(L"10–96 pt");
    hint.FontSize(12);
    hint.Foreground(style.secondary());
    hint.Margin({6, 0, 0, 0});
    panel.Children().Append(hint);

    ScrollViewer scroll;
    scroll.Height(224);
    scroll.HorizontalScrollMode(ScrollMode::Disabled);
    scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    StackPanel list;
    scroll.Content(list);
    panel.Children().Append(scroll);

    auto state = std::make_shared<Choice<int>>();
    const auto refresh = [state, preview, initial, rows = make_weak(list),
                          caption = make_weak(hint), normal = style.secondary(),
                          active = style.primary(), selected = style.selected(),
                          clear = style.clear()](const TextBox& input) {
      if (state->finished || state->composing)
        return;
      state->hovered.reset();
      const auto typed = ParseSize(input.Text());
      const bool invalid = !input.Text().empty() && !typed;
      if (auto label = caption.get())
        label.Foreground(invalid ? active : normal);
      Properties::SetItemStatus(input, invalid ? L"Enter 10–96 points" : L"");
      if (auto stack = rows.get()) {
        uint32_t i = 0;
        for (const auto& row : stack.Children()) {
          const bool on = kSizes[i++] == typed.value_or(initial);
          const auto button = row.as<Button>();
          button.Background(on ? selected : clear);
          Properties::SetItemStatus(button, on ? L"Selected" : L"");
          button.Content().as<Grid>().Children().GetAt(1).Visibility(
              on ? Visibility::Visible : Visibility::Collapsed);
        }
      }
      preview(typed.value_or(initial), typed.has_value(), false);
    };
    field.TextChanging(
        [refresh](const TextBox& input, auto&&) { refresh(input); });
    field.TextCompositionStarted(
        [state, preview, initial, composition](auto&&, auto&&) {
          state->composing = true;
          composition(true);
          state->hovered.reset();
          if (!state->finished)
            preview(initial, false, false);
        });
    field.TextCompositionEnded(
        [state, refresh, composition](const auto& sender, auto&&) {
          state->composing = false;
          composition(false);
          refresh(sender.template as<TextBox>());
        });
    field.PreviewKeyDown(
        [state, initial, preview, accept](const auto& sender,
                                          const Input::KeyRoutedEventArgs& e) {
          if (state->finished || state->composing)
            return;
          const auto key = e.Key();
          if (key != Key::Up && key != Key::Down && key != Key::Enter)
            return;
          e.Handled(true);
          const auto input = sender.template as<TextBox>();
          const auto typed = ParseSize(input.Text());
          if (key == Key::Enter) {
            if (typed) {
              state->finished = true;
              preview(*typed, true, false);
              accept();
            }
            return;
          }
          const int next =
              std::clamp(typed.value_or(initial) + (key == Key::Up ? 1 : -1),
                         kSizes.front(), kSizes.back());
          input.Text(to_hstring(next));
          input.SelectAll();
        });
    field.Loaded([](const auto& sender, auto&&) {
      sender.template as<TextBox>().Focus(FocusState::Programmatic);
    });
    for (const int size : kSizes) {
      const bool on = initial == size;
      auto row = style.MakeButton(to_hstring(size) + L" points");
      Properties::SetAutomationId(row,
                                  hstring(L"FolioSize") + to_hstring(size));
      Properties::SetItemStatus(row, on ? L"Selected" : L"");
      row.HorizontalAlignment(HorizontalAlignment::Stretch);
      row.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      row.Height(32);
      row.Background(on ? style.selected() : style.clear());
      Grid face;
      TextBlock label;
      label.Text(to_hstring(size));
      face.Children().Append(label);
      auto check = NamedGlyph(L"checkmark", 13, true);
      check.HorizontalAlignment(HorizontalAlignment::Right);
      check.Visibility(on ? Visibility::Visible : Visibility::Collapsed);
      face.Children().Append(check);
      row.Content(face);
      Bind(
          row, state, size, preview,
          [refresh, input = make_weak(field)] {
            if (const auto box = input.get())
              refresh(box);
          },
          accept);
      list.Children().Append(row);
    }
    if (original != kSizes.end()) {
      const double offset = std::max(0., (original - kSizes.begin() - 3) * 32.);
      scroll.Loaded([offset](const auto& sender, auto&&) {
        sender.template as<ScrollViewer>().ChangeView(nullptr, offset, nullptr,
                                                      true);
      });
    }
    return panel;
  }

  static Canvas PaperSwatch(uint32_t fill,
                            uint32_t fold,
                            double width,
                            double height) {
    Canvas swatch;
    swatch.Width(width);
    swatch.Height(height);
    const auto draw =
        [&](uint32_t rgb,
            std::initializer_list<Windows::Foundation::Point> vertices) {
          Shapes::Polygon shape;
          PointCollection points;
          for (const auto& point : vertices)
            points.Append(point);
          shape.Points(points);
          shape.Fill(Brush({255, static_cast<uint8_t>(rgb >> 16),
                            static_cast<uint8_t>(rgb >> 8),
                            static_cast<uint8_t>(rgb)}));
          swatch.Children().Append(shape);
        };
    const float w = static_cast<float>(width);
    const float h = static_cast<float>(height);
    const float corner = h * .28f;
    draw(fill, {{0, 0}, {w, 0}, {w, h - corner}, {w - corner, h}, {0, h}});
    draw(fold, {{w - corner, h - corner}, {w, h - corner}, {w - corner, h}});
    return swatch;
  }

  static FrameworkElement PaperPanel(
      const SidebarStyle& style,
      const Windows::Data::Json::JsonArray& papers,
      uint32_t initial,
      std::function<void(uint32_t, bool, bool)> preview,
      std::function<void()> accept) {
    StackPanel panel;
    panel.Width(207);
    panel.Spacing(5);
    Grid header;
    header.Margin({4, 0, 4, 4});
    TextBlock title;
    title.Text(L"Note background");
    title.FontSize(12);
    title.Foreground(style.primary());
    header.Children().Append(title);
    TextBlock current;
    current.FontSize(12);
    current.Foreground(style.secondary());
    current.HorizontalAlignment(HorizontalAlignment::Right);
    header.Children().Append(current);
    panel.Children().Append(header);
    auto state = std::make_shared<Choice<uint32_t>>();
    StackPanel row{nullptr};
    for (uint32_t i = 0; i < papers.Size(); ++i) {
      if (i % 4 == 0) {
        row = StackPanel();
        row.Orientation(Orientation::Horizontal);
        row.Spacing(5);
        panel.Children().Append(row);
      }
      const auto paper = papers.GetObjectAt(i);
      const auto name = paper.GetNamedString(L"name");
      const auto fill = static_cast<uint32_t>(paper.GetNamedNumber(L"fill"));
      const auto fold = static_cast<uint32_t>(paper.GetNamedNumber(L"fold"));
      const bool on = fill == initial;
      auto button = style.MakeButton(name);
      Properties::SetAutomationId(button, hstring(L"FolioPaper") + name);
      button.Width(48);
      button.Height(44);
      button.Padding({0, 0, 0, 0});
      button.CornerRadius(Radius(9));
      Grid face;
      face.Children().Append(PaperSwatch(fill, fold, 40, 36));
      if (on) {
        current.Text(name);
        button.BorderThickness({2, 2, 2, 2});
        button.BorderBrush(style.primary());
        auto mark = NamedGlyph(L"checkmark", 16, true);
        mark.Foreground(Brush({255, 38, 38, 38}));
        face.Children().Append(mark);
        Properties::SetItemStatus(button, L"Selected");
      }
      button.Content(face);
      const auto display = [caption = make_weak(current), papers, preview](
                               uint32_t value, bool valid, bool hover) {
        if (auto label = caption.get()) {
          for (const auto& option : papers) {
            const auto item = option.GetObject();
            if (item.GetNamedNumber(L"fill") == value) {
              label.Text(item.GetNamedString(L"name"));
              break;
            }
          }
        }
        preview(value, valid, hover);
      };
      Bind(
          button, state, fill, display,
          [display, initial] { display(initial, true, false); }, accept);
      row.Children().Append(button);
    }
    return panel;
  }
};

}  // namespace aven::winui
#endif
