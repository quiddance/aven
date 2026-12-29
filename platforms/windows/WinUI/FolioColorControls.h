#ifndef AVEN_WINDOWS_WINUI_FOLIO_COLOR_CONTROLS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_COLOR_CONTROLS_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cwchar>
#include <functional>
#include <initializer_list>
#include <iterator>
#include <memory>
#include <optional>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.h>

#include "BrowserBackground.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Aven d019a52f, 29 December 2026. Match FolioColorPicker.swift and the
// swatches in tools/folio-eidos/src/color.rs. Use the same WinUI primitives
// and hue mapping as SpaceEditor. The host owns the target and draft lifetime.
struct FolioColorControls {
 private:
  using Properties = Automation::AutomationProperties;
  using Preview = std::function<void(uint32_t, int, bool)>;

  static Windows::UI::Color Ink(uint32_t rgb, int opacity) {
    return {Byte(opacity / 100.), static_cast<uint8_t>(rgb >> 16),
            static_cast<uint8_t>(rgb >> 8), static_cast<uint8_t>(rgb)};
  }

  static hstring Hex(uint32_t rgb) {
    wchar_t text[8]{};
    swprintf_s(text, L"#%06X", rgb);
    return hstring(text);
  }

  static std::optional<uint32_t> ReadHex(std::wstring_view text) {
    const auto first = text.find_first_not_of(L" \r\n\t");
    if (first == text.npos)
      return {};
    text = text.substr(first, text.find_last_not_of(L" \r\n\t") - first + 1);
    if (text.front() == L'#')
      text.remove_prefix(1);
    if (text.size() != 3 && text.size() != 6)
      return {};
    uint32_t value = 0;
    for (auto ch : text) {
      uint32_t digit;
      if (ch >= L'0' && ch <= L'9')
        digit = ch - L'0';
      else if (ch >= L'a' && ch <= L'f')
        digit = 10 + ch - L'a';
      else if (ch >= L'A' && ch <= L'F')
        digit = 10 + ch - L'A';
      else
        return {};
      value = text.size() == 3 ? value * 256 + digit * 17 : value * 16 + digit;
    }
    return value;
  }

  static std::optional<int> ReadOpacity(std::wstring_view text) {
    if (text.empty())
      return {};
    int value = 0;
    for (auto ch : text) {
      if (ch < L'0' || ch > L'9')
        return {};
      value = value * 10 + (ch - L'0');
      if (value > 100)
        return {};
    }
    return value;
  }

  enum Channel { kShade, kHue, kAlpha };
  static constexpr double kInset = 10, kSpan = 236, kHeight = 132;
  struct ControlTrack {
    weak_ref<Grid> area;
    Border thumb{nullptr};
    std::optional<uint32_t> pointer;
  };

  // Keep only weak links to controls with event handlers. Retain passive
  // visuals since WinUI can release their projected peers while mounted.
  struct Panel {
    std::array<ControlTrack, 3> tracks;
    GradientStop shade_hue, transparent, solid;
    double hue = 0, saturation = 0, brightness = 0;
    uint32_t rgb = 0;
    weak_ref<TextBox> hex, percent;
    SolidColorBrush sample;
    std::optional<uint32_t> parsed;
    std::optional<int> amount;
    std::vector<std::pair<uint32_t, weak_ref<Button>>> swatches;
    Preview preview;
    std::function<void()> cancel;
    int opacity = 100;
    bool updating = false, composing = false, valid = true;

    static void Validate(const TextBox& field, bool good) {
      Properties::SetIsDataValidForForm(field, good);
      Properties::SetItemStatus(field, good ? L"" : L"Invalid value");
      if (good)
        field.ClearValue(Control::BorderBrushProperty());
      else
        field.BorderBrush(Brush({255, 215, 54, 61}));
    }

    void Mark(uint32_t rgb) const {
      for (const auto& [choice, ref] : swatches) {
        if (const auto button = ref.get()) {
          const bool selected = choice == rgb;
          button.BorderThickness(selected ? Thickness{2, 2, 2, 2}
                                          : Thickness{});
          Properties::SetItemStatus(button, selected ? L"Selected" : L"");
        }
      }
    }

    void ReadColor(uint32_t color) {
      rgb = color;
      const auto ink = Ink(color, 100);
      const double r = ink.R, g = ink.G, b = ink.B;
      const double top = std::max({r, g, b});
      const double range = top - std::min({r, g, b});
      brightness = top / 255.;
      saturation = top ? range / top : 0.;
      // A gray sample has no hue. Retain the user's last hue for the next
      // move back into the saturated region.
      if (range > 0) {
        const double sector = top == r   ? (g - b) / range
                              : top == g ? 2 + (b - r) / range
                                         : 4 + (r - g) / range;
        hue = sector / 6;
        hue -= std::floor(hue);
      }
    }

    void Position(Channel channel) const {
      const auto& track = tracks[channel];
      const auto area = track.area.get();
      const auto& thumb = track.thumb;
      if (!thumb)
        return;
      const double x = channel == kShade ? saturation
                       : channel == kHue ? hue
                                         : opacity / 100.;
      const double y = channel == kShade ? (1 - brightness) * kHeight : 6;
      const double radius =
          area && area.FocusState() == FocusState::Keyboard ? 10 : 8;
      thumb.Width(radius * 2);
      thumb.Height(radius * 2);
      Canvas::SetLeft(thumb, kInset + x * kSpan - radius);
      Canvas::SetTop(thumb, kInset + y - radius);
      thumb.Child().as<Border>().Background(SolidColorBrush(
          channel == kHue ? SpaceHue(hue, 1, 1) : Ink(rgb, 100)));
      if (!area)
        return;
      const auto percent_text = [](double value) {
        return to_hstring(static_cast<int>(std::round(value * 100))) + L"%";
      };
      Properties::SetItemStatus(
          area, channel == kShade ? percent_text(saturation) + L", " +
                                        percent_text(brightness)
                : channel == kHue
                    ? to_hstring(static_cast<int>(std::round(hue * 360))) + L"°"
                    : percent_text(x));
    }

    void Paint() const {
      shade_hue.Color(SpaceHue(hue, 1, 1));
      transparent.Color(Ink(rgb, 0));
      solid.Color(Ink(rgb, 100));
      sample.Color(Ink(rgb, opacity));
      for (auto channel : {kShade, kHue, kAlpha})
        Position(channel);
      Mark(rgb);
    }

    void ReadField(const TextBox& field, bool alpha) {
      if (updating || composing)
        return;
      if (alpha)
        amount = ReadOpacity(field.Text());
      else
        parsed = ReadHex(field.Text());
      Validate(field, alpha ? amount.has_value() : parsed.has_value());
      valid = parsed && amount;
      if (valid) {
        if (rgb != *parsed)
          ReadColor(*parsed);
        opacity = *amount;
        Paint();
      }
      preview(rgb, opacity, valid);
    }

    void SyncFields() {
      updating = true;
      parsed = rgb;
      amount = opacity;
      valid = true;
      if (const auto code = hex.get()) {
        code.Text(Hex(rgb));
        Validate(code, true);
      }
      if (const auto alpha = percent.get()) {
        alpha.Text(to_hstring(opacity));
        Validate(alpha, true);
      }
      updating = false;
      Paint();
      preview(rgb, opacity, true);
    }

    void Select(uint32_t color, int amount) {
      if (!composing) {
        ReadColor(color);
        opacity = amount;
        SyncFields();
      }
    }

    void Adjust(Channel channel, double x, double y) {
      if (composing)
        return;
      x = std::clamp(x, 0., 1.);
      if (channel == kAlpha) {
        opacity = static_cast<int>(std::lround(x * 100));
      } else {
        if (channel == kHue)
          hue = x;
        else {
          saturation = x;
          brightness = std::clamp(y, 0., 1.);
        }
        const auto ink = SpaceHue(hue, saturation, brightness);
        rgb = (ink.R << 16) | (ink.G << 8) | ink.B;
      }
      SyncFields();
    }
  };

  static Grid Track(const std::shared_ptr<Panel>& state, Channel channel) {
    const bool shade = channel == kShade;
    const double height = shade ? kHeight : 12;
    Grid area;
    area.Width(kSpan + 2 * kInset);
    area.Height(height + 2 * kInset);
    area.FlowDirection(FlowDirection::LeftToRight);
    area.Background(Brush({0, 0, 0, 0}, 0));
    area.IsTabStop(true);
    area.UseSystemFocusVisuals(false);
    area.ManipulationMode(Input::ManipulationModes::None);
    Name(area, shade             ? L"Saturation and brightness"
               : channel == kHue ? L"Hue"
                                 : L"Opacity");
    Properties::SetAutomationId(area, shade             ? L"FolioColorPicker"
                                      : channel == kHue ? L"FolioColorHue"
                                                        : L"FolioColorAlpha");
    Properties::SetHelpText(area, shade ? L"Left and right adjust saturation. "
                                          L"Up and down adjust brightness."
                                        : L"Use the arrow keys to adjust.");
    state->tracks[channel].area = make_weak(area);

    const auto gradient = [&](bool vertical) {
      LinearGradientBrush brush;
      brush.StartPoint({0, 0});
      brush.EndPoint(vertical ? Windows::Foundation::Point{0, 1}
                              : Windows::Foundation::Point{1, 0});
      Border layer;
      layer.Width(kSpan);
      layer.Height(height);
      layer.CornerRadius(Radius(shade ? 8 : 6));
      layer.Background(brush);
      layer.IsHitTestVisible(false);
      area.Children().Append(layer);
      return brush;
    };
    const auto stop = [](const LinearGradientBrush& brush, double x,
                         Windows::UI::Color color) {
      GradientStop point;
      point.Offset(x);
      point.Color(color);
      brush.GradientStops().Append(point);
    };
    if (shade) {
      const auto base = gradient(false);
      stop(base, 0, Ink(0xffffff, 100));
      state->shade_hue.Offset(1);
      base.GradientStops().Append(state->shade_hue);
      const auto shadow = gradient(true);
      stop(shadow, 0, Ink(0, 0));
      stop(shadow, 1, Ink(0, 100));
    } else if (channel == kHue) {
      const auto spectrum = gradient(false);
      for (int i = 0; i <= 6; ++i)
        stop(spectrum, i / 6., SpaceHue(i / 6., 1, 1));
    } else {
      Canvas checker;
      checker.Width(kSpan);
      checker.Height(height);
      checker.IsHitTestVisible(false);
      checker.Background(Brush(Ink(0xffffff, 100)));
      const auto gray = Brush(Ink(0xbfc4ca, 100));
      for (int i = 0; i < 40; ++i) {
        Border square;
        square.Background(gray);
        square.Width(kSpan / 40);
        square.Height(height / 2);
        Canvas::SetLeft(square, i * kSpan / 40);
        Canvas::SetTop(square, (i % 2) * height / 2);
        checker.Children().Append(square);
      }
      area.Children().Append(checker);
      const auto alpha = gradient(false);
      state->solid.Offset(1);
      alpha.GradientStops().Append(state->transparent);
      alpha.GradientStops().Append(state->solid);
    }

    Canvas overlay;
    overlay.IsHitTestVisible(false);
    Border edge, center;
    edge.CornerRadius(Radius(10));
    edge.BorderThickness({1, 1, 1, 1});
    edge.BorderBrush(Brush(Ink(0, 100), .65));
    center.CornerRadius(Radius(10));
    center.BorderThickness({2, 2, 2, 2});
    center.BorderBrush(Brush(Ink(0xffffff, 100)));
    edge.Child(center);
    state->tracks[channel].thumb = edge;
    overlay.Children().Append(edge);
    area.Children().Append(overlay);

    const auto focus = [state, channel](auto&&, auto&&) {
      state->Position(channel);
    };
    area.GotFocus(focus);
    area.LostFocus(focus);
    area.PreviewKeyDown([state, channel](auto&&,
                                         const Input::KeyRoutedEventArgs& e) {
      using Key = Windows::System::VirtualKey;
      const int x = e.Key() == Key::Right ? 1 : e.Key() == Key::Left ? -1 : 0;
      const int y = e.Key() == Key::Up ? 1 : e.Key() == Key::Down ? -1 : 0;
      if ((!x && !y) || state->composing)
        return;
      e.Handled(true);
      if (channel == kShade)
        state->Adjust(channel, state->saturation + .01 * x,
                      state->brightness + .01 * y);
      else
        state->Adjust(channel,
                      channel == kHue ? state->hue + (x + y) / 360.
                                      : (state->opacity + x + y) / 100.,
                      0);
    });
    using Event = Input::PointerRoutedEventArgs;
    const auto drag = [state, channel](const Grid& target, const Event& e) {
      const auto p = e.GetCurrentPoint(target).Position();
      e.Handled(true);
      state->Adjust(channel, (p.X - kInset) / kSpan,
                    1 - (p.Y - kInset) / kHeight);
    };
    area.PointerPressed(
        [state, channel, drag](const auto& sender, const Event& e) {
          auto& track = state->tracks[channel];
          const auto target = sender.template as<Grid>();
          if (!target || track.pointer || state->composing ||
              !e.GetCurrentPoint(target).Properties().IsPrimary() ||
              !e.GetCurrentPoint(target).Properties().IsLeftButtonPressed() ||
              !target.CapturePointer(e.Pointer()))
            return;
          track.pointer = e.Pointer().PointerId();
          target.Focus(FocusState::Pointer);
          drag(target, e);
        });
    area.PointerMoved(
        [state, channel, drag](const auto& sender, const Event& e) {
          auto& track = state->tracks[channel];
          if (const auto target = sender.template as<Grid>();
              target && track.pointer == e.Pointer().PointerId())
            drag(target, e);
        });
    area.PointerReleased(
        [state, channel, drag](const auto& sender, const Event& e) {
          auto& track = state->tracks[channel];
          if (const auto target = sender.template as<Grid>();
              target && track.pointer == e.Pointer().PointerId()) {
            track.pointer.reset();
            target.ReleasePointerCapture(e.Pointer());
            drag(target, e);
          }
        });
    const auto cancel = [state, channel](auto&&, const Event& e) {
      auto& pointer = state->tracks[channel].pointer;
      if (pointer == e.Pointer().PointerId()) {
        pointer.reset();
        state->cancel();
      }
    };
    area.PointerCaptureLost(cancel);
    area.PointerCanceled(cancel);
    return area;
  }

  // Only an explicit mouse drag out of the sampler reads a single pixel.
  // Never sweep the screen, capture a frame or use the clipboard.
  static Border Sampler(const std::shared_ptr<Panel>& state,
                        const SidebarStyle& style) {
    Border drag;
    drag.Background(style.selected());
    drag.CornerRadius(Radius(6));
    drag.Padding({8, 5, 8, 5});
    TextBlock caption;
    caption.Text(L"Drag to pick");
    caption.Foreground(style.primary());
    caption.FontSize(12);
    drag.Child(caption);
    Name(drag, L"Drag to pick a screen color");
    Properties::SetAutomationId(drag, L"FolioColorSampler");
    ToolTipService::SetToolTip(
        drag, box_value(L"Drag onto a screen color and release to preview it"));
    using Event = Input::PointerRoutedEventArgs;
    auto pointer = std::make_shared<std::optional<uint32_t>>();
    drag.PointerPressed([pointer](const auto& sender, const Event& e) {
      const auto target = sender.template as<Border>();
      if (e.Pointer().PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Mouse ||
          !e.GetCurrentPoint(target).Properties().IsLeftButtonPressed() ||
          !target.CapturePointer(e.Pointer()))
        return;
      *pointer = e.Pointer().PointerId();
      e.Handled(true);
    });
    const auto cancel = [pointer](auto&&, auto&&) { pointer->reset(); };
    drag.PointerCanceled(cancel);
    drag.PointerCaptureLost(cancel);
    drag.Unloaded(cancel);
    drag.PointerReleased([state, pointer](const auto& sender, const Event& e) {
      const auto target = sender.template as<Border>();
      if (*pointer != e.Pointer().PointerId())
        return;
      pointer->reset();
      const auto pos = e.GetCurrentPoint(target).Position();
      target.ReleasePointerCapture(e.Pointer());
      e.Handled(true);
      if (!target.IsLoaded() || (pos.X >= 0 && pos.X < target.ActualWidth() &&
                                 pos.Y >= 0 && pos.Y < target.ActualHeight()))
        return;
      POINT cursor{};
      if (!GetCursorPos(&cursor))
        return;
      auto dc = GetDC(nullptr);
      if (!dc)
        return;
      const auto sample = GetPixel(dc, cursor.x, cursor.y);
      ReleaseDC(nullptr, dc);
      if (sample != CLR_INVALID)
        state->Select((GetRValue(sample) << 16) | (GetGValue(sample) << 8) |
                          GetBValue(sample),
                      state->opacity);
    });
    return drag;
  }

 public:
  // Slider's thumb can release capture before the release event bubbles.
  // Defer capture loss for one dispatch so only the initiating release commits.
  static void BindSlider(const Slider& slider,
                         std::weak_ptr<int> ticket,
                         std::optional<uint32_t>& pointer,
                         std::function<void(bool)> finish) {
    using Event = Input::PointerRoutedEventArgs;
    const auto bind = [&](auto event, Input::PointerEventHandler handler) {
      slider.AddHandler(event, box_value(handler), true);
    };
    bind(UIElement::PointerPressedEvent(),
         [ticket, &pointer](auto&&, const Event& e) {
           if (ticket.expired() || pointer)
             return;
           const auto props = e.GetCurrentPoint(nullptr).Properties();
           if (props.IsPrimary() && props.IsLeftButtonPressed())
             pointer = e.Pointer().PointerId();
         });
    const auto end = [ticket, &pointer, finish](uint32_t id, bool released) {
      if (!ticket.expired() && pointer == id) {
        pointer.reset();
        finish(released);
      }
    };
    bind(UIElement::PointerReleasedEvent(),
         [end](auto&&, const Event& e) { end(e.Pointer().PointerId(), true); });
    bind(UIElement::PointerCanceledEvent(), [end](auto&&, const Event& e) {
      end(e.Pointer().PointerId(), false);
    });
    bind(UIElement::PointerCaptureLostEvent(),
         [ticket, &pointer, end](const auto& sender, const Event& e) {
           const auto id = e.Pointer().PointerId();
           if (!ticket.expired() && pointer == id &&
               !sender.template as<Slider>().DispatcherQueue().TryEnqueue(
                   [end, id] { end(id, false); }))
             end(id, false);
         });
  }

  static FrameworkElement Build(const SidebarStyle& style,
                                const hstring& label,
                                uint32_t rgb,
                                int opacity,
                                bool opaque,
                                const std::vector<uint32_t>& recent,
                                Preview preview,
                                std::function<void()> accept,
                                std::function<void(bool)> composition,
                                std::function<void()> cancel) {
    const auto state = std::make_shared<Panel>();
    state->preview = std::move(preview);
    state->cancel = std::move(cancel);
    state->opacity = opaque ? 100 : opacity;
    state->ReadColor(rgb);
    state->parsed = rgb;
    state->amount = state->opacity;
    StackPanel body;
    body.Width(256);
    body.Spacing(6);
    const auto row = [] {
      StackPanel line;
      line.Orientation(Orientation::Horizontal);
      return line;
    };
    const auto caption = [&](const hstring& text) {
      TextBlock title;
      title.Text(text);
      title.FontSize(13);
      title.Foreground(style.primary());
      title.VerticalAlignment(VerticalAlignment::Center);
      return title;
    };
    auto header = row();
    header.Spacing(8);
    auto restore = style.MakeButton(L"Restore original color");
    Properties::SetAutomationId(restore, L"FolioColorRestore");
    restore.Padding({0, 0, 0, 0});
    restore.Width(36);
    restore.Height(28);
    auto halves = row();
    for (bool current : {false, true}) {
      Border half;
      half.Width(16);
      half.Height(22);
      half.CornerRadius(current ? CornerRadius{0, 6, 6, 0}
                                : CornerRadius{6, 0, 0, 6});
      half.Background(current ? state->sample
                              : SolidColorBrush(Ink(rgb, state->opacity)));
      half.BorderThickness(current ? Thickness{0, 1, 1, 1}
                                   : Thickness{1, 1, 0, 1});
      half.BorderBrush(style.divider());
      halves.Children().Append(half);
    }
    restore.Content(halves);
    restore.Click([state, rgb, original = state->opacity](auto&&, auto&&) {
      state->Select(rgb, original);
    });
    header.Children().Append(restore);
    header.Children().Append(caption(label));
    header.Children().Append(Sampler(state, style));
    body.Children().Append(header);

    StackPanel spectrum;
    spectrum.Children().Append(Track(state, kShade));
    spectrum.Children().Append(Track(state, kHue));
    if (!opaque)
      spectrum.Children().Append(Track(state, kAlpha));
    body.Children().Append(spectrum);

    auto fields = row();
    fields.Spacing(6);
    const auto input = [&](bool alpha) {
      TextBox field;
      field.MinWidth(0);
      field.Width(alpha ? 76 : opaque ? 256 : 152);
      field.IsSpellCheckEnabled(false);
      field.IsTextPredictionEnabled(false);
      field.Text(alpha ? to_hstring(state->opacity) : Hex(rgb));
      Name(field, alpha ? L"Opacity percent" : L"Hex color");
      Properties::SetAutomationId(
          field, alpha ? L"FolioColorOpacity" : L"FolioColorHex");
      const auto hint = alpha ? L"Enter a whole number from 0 to 100"
                              : L"Enter three or six hex digits";
      Properties::SetHelpText(field, hint);
      field.TextCompositionStarted([state, composition](auto&&, auto&&) {
        state->composing = true;
        composition(true);
        state->preview(state->rgb, state->opacity, false);
      });
      field.TextCompositionEnded(
          [state, alpha, composition](const auto& sender, auto&&) {
            state->composing = false;
            composition(false);
            state->ReadField(sender.template as<TextBox>(), alpha);
          });
      field.TextChanging([state, alpha](const TextBox& sender, auto&&) {
        state->ReadField(sender, alpha);
      });
      field.PreviewKeyDown(
          [state, alpha, accept](const auto& sender,
                                 const Input::KeyRoutedEventArgs& args) {
            if (!state->composing &&
                args.Key() == Windows::System::VirtualKey::Enter) {
              args.Handled(true);
              state->ReadField(sender.template as<TextBox>(), alpha);
              if (state->valid)
                accept();
            }
          });
      fields.Children().Append(field);
      return make_weak(field);
    };
    state->hex = input(false);
    if (!opaque) {
      state->percent = input(true);
      fields.Children().Append(caption(L"%"));
    }
    body.Children().Append(fields);

    // The neutral ring indicates the current color on both rows.
    constexpr uint32_t palette[] = {0x000000, 0x253149, 0xd24f53, 0xe68627,
                                    0xf4c343, 0x188268, 0x226acf, 0x865aca,
                                    0xffffff, 0xd7dbe3, 0xf6b7be, 0xffd5c1,
                                    0xffe597, 0xbfebd9, 0xcde2ff, 0xe3d2ff};
    const auto choices = [&](const uint32_t* colors, size_t count,
                             bool history) {
      auto line = row();
      for (size_t i = 0; i < count; ++i) {
        if (i == 8) {
          body.Children().Append(line);
          line = row();
        }
        const auto value = colors[i];
        auto button = style.MakeButton(Hex(value));
        Properties::SetAutomationId(
            button, (history ? L"FolioColorRecent" : L"FolioColorSwatch") +
                        to_hstring(i));
        button.Width(32);
        button.Height(30);
        button.Padding({0, 0, 0, 0});
        button.CornerRadius(Radius(15));
        button.BorderBrush(style.primary());
        Border dot;
        dot.Width(22);
        dot.Height(22);
        dot.CornerRadius(Radius(11));
        dot.Background(SolidColorBrush(Ink(value, 100)));
        dot.BorderThickness({1, 1, 1, 1});
        dot.BorderBrush(style.divider());
        button.Content(dot);
        button.Click([state, value](auto&&, auto&&) {
          state->Select(value, state->opacity);
        });
        state->swatches.emplace_back(value, make_weak(button));
        line.Children().Append(button);
      }
      body.Children().Append(line);
    };
    choices(palette, std::size(palette), false);
    if (!recent.empty()) {
      body.Children().Append(caption(L"Recent"));
      choices(recent.data(), std::min<size_t>(8, recent.size()), true);
    }
    state->Paint();
    return body;
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_COLOR_CONTROLS_H_
