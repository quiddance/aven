#ifndef AVEN_WINDOWS_WINUI_FOLIO_IMAGE_EDITOR_H_
#define AVEN_WINDOWS_WINUI_FOLIO_IMAGE_EDITOR_H_

#include <algorithm>
#include <array>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <utility>

#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.System.h>

#include "../chromium/folio_bridge.h"
#include "FolioImages.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Mirrors FolioImageEditor.swift. Only the view owns this draft. Canvas
// receives one complete edit on Done and never sees intermediate changes.
class FolioImageEditor {
  using Key = Windows::System::VirtualKey;
  using Point = Windows::Foundation::Point;
  using PointerArgs = Input::PointerRoutedEventArgs;
  using Toggle = Controls::Primitives::ToggleButton;
  using Properties = Automation::AutomationProperties;

 public:
  explicit FolioImageEditor(const SidebarStyle& style) : style_(style) {
    Name(root_, L"Edit image");
    root_.TabFocusNavigation(Input::KeyboardNavigationMode::Cycle);
    RowDefinition header;
    header.Height({1, GridUnitType::Auto});
    root_.RowDefinitions().Append(header);
    root_.RowDefinitions().Append(RowDefinition());
    BuildHeader();
    Grid::SetRow(body_, 1);
    body_.RowDefinitions().Append(RowDefinition());
    body_.RowDefinitions().Append(bottom_);
    body_.ColumnDefinitions().Append(ColumnDefinition());
    body_.ColumnDefinitions().Append(right_);
    root_.Children().Append(body_);
    BuildPreview();
    BuildControls();
    root_.SizeChanged([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired())
        Layout();
    });
    root_.KeyDown(
        [this, life = Weak()](auto&&, const Input::KeyRoutedEventArgs& args) {
          if (life.expired() || !step_ || composing_)
            return;
          if (args.Key() == Key::Escape) {
            args.Handled(true);
            Escape();
          } else if (args.Key() == Key::Enter) {
            args.Handled(true);
            Commit();
          }
        });
  }

  Grid root() const { return root_; }
  void Focus() { grips_[4].Focus(FocusState::Programmatic); }
  bool composing() const { return composing_; }
  std::function<void(const AvenFolioImage*)> finish;

  void Show(FolioImages::Pixels pixels,
            AvenFolioImage frame,
            const hstring& name,
            const FolioApi& api) {
    Hide();
    Imaging::WriteableBitmap bitmap(pixels.width, pixels.height);
    // WIC supplies premultiplied RGBA. XAML expects premultiplied BGRA.
    auto buffer = bitmap.PixelBuffer();
    if (buffer.Length() != pixels.rgba.size() || !pixels.source_width ||
        !pixels.source_height || !api.image_step)
      throw hresult_invalid_argument();
    auto* dest = buffer.data();
    for (size_t i = 0; i < pixels.rgba.size(); i += 4) {
      dest[i] = pixels.rgba[i + 2];
      dest[i + 1] = pixels.rgba[i + 1];
      dest[i + 2] = pixels.rgba[i];
      dest[i + 3] = pixels.rgba[i + 3];
    }
    bitmap.Invalidate();
    width_ = pixels.source_width;
    height_ = pixels.source_height;
    frame_ = frame;
    locked_ = true;
    step_ = api.image_step;
    image_.Source(bitmap);
    filename_.Text(name);
    ToolTipService::SetToolTip(filename_, box_value(name));
    scroll_.ChangeView(nullptr, 0., nullptr, true);
    Layout();
    Sync();
  }

  void Hide() {
    step_ = nullptr;
    composing_ = false;
    if (pointer_) {
      pointer_.reset();
      stage_.ReleasePointerCaptures();
    }
    image_.Source(nullptr);
    filename_.Text(L"");
    ToolTipService::SetToolTip(filename_, nullptr);
  }

  bool Escape() {
    if (!step_)
      return false;
    if (!composing_ && finish)
      finish(nullptr);
    return true;
  }

  void Commit() {
    if (step_ && !composing_ && !pointer_ && done_.IsEnabled() && finish) {
      const auto draft = frame_;
      finish(&draft);
    }
  }

 private:
  std::weak_ptr<int> Weak() const { return life_; }

  void Layout() {
    const double width = root_.ActualWidth();
    const double scale =
        Windows::UI::ViewManagement::UISettings().TextScaleFactor();
    const double controls = 226 + 80 * (scale - 1);
    const bool narrow = width < 310 + controls;
    right_.Width({narrow ? 0. : controls, GridUnitType::Pixel});
    bottom_.Height({narrow ? 0.9 : 0., GridUnitType::Star});
    Grid::SetColumn(scroll_, narrow ? 0 : 1);
    Grid::SetRow(scroll_, narrow ? 1 : 0);
    filename_.Visibility(width < 425 * scale ? Visibility::Collapsed
                                             : Visibility::Visible);
  }

  TextBlock Heading(const hstring& title) const {
    TextBlock label;
    label.Text(title);
    label.FontWeight(Windows::UI::Text::FontWeight{600});
    label.Foreground(style_.primary());
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    label.VerticalAlignment(VerticalAlignment::Center);
    return label;
  }

  void BuildHeader() {
    Grid bar;
    bar.Padding({14, 9, 12, 9});
    bar.ColumnSpacing(8);
    bar.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition buttons;
    buttons.Width({1, GridUnitType::Auto});
    bar.ColumnDefinitions().Append(buttons);
    Grid labels;
    ColumnDefinition caption;
    caption.Width({1, GridUnitType::Auto});
    labels.ColumnDefinitions().Append(caption);
    labels.ColumnDefinitions().Append(ColumnDefinition());
    labels.ColumnSpacing(12);
    labels.Children().Append(Heading(L"Edit image"));
    filename_.Foreground(style_.secondary());
    filename_.TextTrimming(TextTrimming::CharacterEllipsis);
    filename_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(filename_, 1);
    labels.Children().Append(filename_);
    bar.Children().Append(labels);
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.Spacing(8);
    cancel_.Content(box_value(L"Cancel"));
    done_.Content(box_value(L"Done"));
    const auto resources = Application::Current().Resources();
    const auto accent = box_value(L"AccentButtonStyle");
    if (resources.HasKey(accent))
      done_.Style(resources.Lookup(accent).as<Style>());
    cancel_.Click([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired())
        Escape();
    });
    done_.Click([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired())
        Commit();
    });
    actions.Children().Append(cancel_);
    actions.Children().Append(done_);
    Grid::SetColumn(actions, 1);
    bar.Children().Append(actions);
    root_.Children().Append(bar);
  }

  void BuildControls() {
    StackPanel section;
    scroll_.MaxWidth(330);
    section.Padding({14, 14, 14, 16});
    section.Spacing(9);
    section.Children().Append(Heading(L"Crop"));
    Grid tools;
    tools.RowSpacing(6);
    tools.ColumnSpacing(6);
    for (int i = 0; i < 3; ++i) {
      tools.ColumnDefinitions().Append(ColumnDefinition());
      RowDefinition row;
      row.Height({1, GridUnitType::Auto});
      tools.RowDefinitions().Append(row);
    }
    static constexpr const wchar_t* labels[] = {
        L"Full",        L"1:1",          L"4:3",
        L"16:9",        L"4:5",          L"9:16",
        L"Rotate left", L"Rotate right", L"Flip horizontally"};
    static constexpr double ratios[] = {0, 1, 4. / 3, 16. / 9, 4. / 5, 9. / 16};
    for (uint32_t i = 0; i < 9; ++i) {
      Controls::Primitives::ButtonBase button{nullptr};
      hstring title(labels[i]);
      if (i < 6) {
        button = preset_[i];
        StackPanel content;
        content.Spacing(3);
        Grid mark;
        mark.Height(18);
        auto& icon = marks_[i];
        icon.BorderBrush(style_.primary());
        icon.BorderThickness({1.5, 1.5, 1.5, 1.5});
        icon.CornerRadius(Radius(2));
        if (i)
          Mark(icon, ratios[i]);
        mark.Children().Append(icon);
        content.Children().Append(mark);
        TextBlock label;
        label.Text(title);
        label.FontSize(12);
        label.TextAlignment(TextAlignment::Center);
        content.Children().Append(label);
        button.Content(content);
        title = i ? L"Crop to " + title : hstring(L"Show full image");
      } else {
        button = Button();
        if (i == 8)
          button.Content(box_value(L"Flip"));
        else
          button.Content(NamedGlyph(
              i == 6 ? L"arrow.counterclockwise" : L"arrow.clockwise", 15));
      }
      Name(button, title);
      ToolTipService::SetToolTip(button, box_value(title));
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.Padding({1, 5, 1, 5});
      button.Click([this, life = Weak(), i](auto&&, auto&&) {
        if (!life.expired())
          Action(i);
      });
      Grid::SetColumn(button, i % 3);
      Grid::SetRow(button, i / 3);
      tools.Children().Append(button);
    }
    transforms_ = tools;
    section.Children().Append(tools);
    Border rule;
    rule.Height(1);
    rule.Background(style_.divider());
    rule.Margin({0, 4, 0, 2});
    section.Children().Append(rule);
    section.Children().Append(Heading(L"Size on canvas"));
    Grid sizes;
    sizes.ColumnSpacing(8);
    for (uint32_t i = 0; i < 2; ++i) {
      sizes.ColumnDefinitions().Append(ColumnDefinition());
      auto& field = fields_[i];
      field.Header(box_value(i ? L"Height" : L"Width"));
      field.MinWidth(0);
      Name(field, i ? L"Canvas height" : L"Canvas width");
      field.IsSpellCheckEnabled(false);
      field.IsTextPredictionEnabled(false);
      field.TextCompositionStarted([this, life = Weak()](auto&&, auto&&) {
        if (!life.expired() && step_)
          composing_ = true;
      });
      field.TextCompositionEnded([this, life = Weak(), i](auto&&, auto&&) {
        if (!life.expired() && step_) {
          composing_ = false;
          InputSize(i);
        }
      });
      field.TextChanging([this, life = Weak(), i](auto&&, auto&&) {
        if (!life.expired() && step_ && !writing_ && !composing_)
          InputSize(i);
      });
      Grid::SetColumn(field, i);
      sizes.Children().Append(field);
    }
    section.Children().Append(sizes);
    proportions_.Content(box_value(L"Keep proportions"));
    proportions_.Click([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired())
        Action(10);
    });
    section.Children().Append(proportions_);
    error_.TextWrapping(TextWrapping::Wrap);
    error_.FontSize(13);
    Properties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    section.Children().Append(error_);
    Button reset;
    reset.Content(box_value(L"Reset all edits"));
    reset.HorizontalAlignment(HorizontalAlignment::Stretch);
    reset.Click([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired())
        Action(9);
    });
    section.Children().Append(reset);
    scroll_.Content(section);
    scroll_.IsTabStop(false);
    scroll_.HorizontalScrollMode(ScrollMode::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    body_.Children().Append(scroll_);
  }

  static void Mark(const Border& icon, double ratio) {
    icon.Width(std::clamp(18 * ratio, 5., 24.));
    icon.Height(std::clamp(24 / ratio, 5., 18.));
  }

  void BuildPreview() {
    stage_.Background(Brush({255, 19, 19, 19}));
    Name(stage_, L"Image crop frame");
    image_.IsHitTestVisible(false);
    image_.Stretch(Stretch::Fill);
    image_.RenderTransformOrigin({.5f, .5f});
    TransformGroup orientation;
    orientation.Children().Append(rotation_);
    orientation.Children().Append(mirror_);
    image_.RenderTransform(orientation);
    stage_.Children().Append(image_);
    GeometryGroup mask;
    mask.FillRule(FillRule::EvenOdd);
    mask.Children().Append(full_);
    mask.Children().Append(hole_);
    Shapes::Path shade;
    shade.Data(mask);
    shade.Fill(Brush({255, 0, 0, 0}, .56));
    shade.IsHitTestVisible(false);
    stage_.Children().Append(shade);
    const auto white = Brush({255, 255, 255, 255});
    outline_.BorderBrush(white);
    outline_.BorderThickness({1.5, 1.5, 1.5, 1.5});
    outline_.IsHitTestVisible(false);
    stage_.Children().Append(outline_);
    for (auto& line : thirds_) {
      line.Background(Brush({255, 255, 255, 255}, .62));
      line.IsHitTestVisible(false);
      stage_.Children().Append(line);
    }
    static constexpr const wchar_t* names[] = {
        L"Crop top left",    L"Crop top",    L"Crop top right",
        L"Crop left",        L"Move crop",   L"Crop right",
        L"Crop bottom left", L"Crop bottom", L"Crop bottom right"};
    // The interior sits below the edge hit targets. Each grip can also
    // receive keyboard focus independently of the size of the crop.
    for (uint32_t i : {4u, 0u, 1u, 2u, 3u, 5u, 6u, 7u, 8u}) {
      auto& grip = grips_[i];
      grip.Background(style_.clear());
      grip.IsTabStop(true);
      grip.UseSystemFocusVisuals(true);
      Name(grip, names[i]);
      Properties::SetHelpText(grip,
                              L"Drag or use arrow keys to adjust the crop.");
      if (i != 4) {
        Border handle;
        handle.Background(white);
        handle.CornerRadius(Radius(2));
        handle.BorderThickness({1, 1, 1, 1});
        handle.BorderBrush(Brush({255, 0, 0, 0}, .6));
        handle.Width(i % 3 == 1 ? 20 : i / 3 == 1 ? 6 : 10);
        handle.Height(i / 3 == 1 ? 20 : i % 3 == 1 ? 6 : 10);
        grip.Children().Append(handle);
      }
      grip.KeyDown([this, life = Weak(), i](
                       auto&&, const Input::KeyRoutedEventArgs& e) {
        if (life.expired() || !step_ || pointer_)
          return;
        const auto key = e.Key();
        const double dx = key == Key::Right  ? .01
                          : key == Key::Left ? -.01
                                             : 0.;
        const double dy = key == Key::Down ? .01 : key == Key::Up ? -.01 : 0.;
        if (dx || dy) {
          e.Handled(true);
          Drag(frame_, i, dx, dy);
        }
      });
      grip.PointerPressed([this, life = Weak(), i](auto&&,
                                                   const PointerArgs& e) {
        if (life.expired() || !step_ || pointer_ || composing_ || InvalidSize())
          return;
        const auto point = e.GetCurrentPoint(stage_);
        if (!point.Properties().IsLeftButtonPressed() ||
            !stage_.CapturePointer(e.Pointer()))
          return;
        e.Handled(true);
        pointer_ = e.Pointer().PointerId();
        grip_ = i;
        origin_ = point.Position();
        start_ = frame_;
        Paint();
      });
      stage_.Children().Append(grip);
    }
    stage_.PointerMoved([this, life = Weak()](auto&&, const PointerArgs& e) {
      if (!life.expired())
        Motion(e, false);
    });
    stage_.PointerReleased([this, life = Weak()](auto&&, const PointerArgs& e) {
      if (!life.expired())
        Motion(e, true);
    });
    stage_.PointerCaptureLost(
        [this, life = Weak()](auto&&, const PointerArgs& e) {
          if (!life.expired() && pointer_ == e.Pointer().PointerId()) {
            pointer_.reset();
            frame_ = start_;
            Sync();
          }
        });
    stage_.SizeChanged([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired() && step_)
        Paint();
    });
    body_.Children().Append(stage_);
  }

  void Motion(const PointerArgs& e, bool release) {
    if (!step_ || pointer_ != e.Pointer().PointerId())
      return;
    e.Handled(true);
    const auto p = e.GetCurrentPoint(stage_).Position();
    const auto size = full_.Rect();
    if (size.Width && size.Height)
      Drag(start_, grip_, (p.X - origin_.X) / size.Width,
           (p.Y - origin_.Y) / size.Height);
    if (release) {
      pointer_.reset();
      stage_.ReleasePointerCapture(e.Pointer());
      Paint();
    }
  }

  static void Place(const FrameworkElement& view,
                    double x,
                    double y,
                    double w,
                    double h) {
    Canvas::SetLeft(view, x);
    Canvas::SetTop(view, y);
    view.Width(w);
    view.Height(h);
  }

  void Paint() {
    const bool turned = frame_.turns % 2;
    const double aspect =
        turned ? double(height_) / width_ : double(width_) / height_;
    Mark(marks_[0], aspect);
    const double w =
        std::max(0., std::min(stage_.ActualWidth() - 44,
                              (stage_.ActualHeight() - 44) * aspect));
    const double h = w / aspect;
    const double left = (stage_.ActualWidth() - w) / 2;
    const double top = (stage_.ActualHeight() - h) / 2;
    const double iw = turned ? h : w;
    const double ih = turned ? w : h;
    Place(image_, left + (w - iw) / 2, top + (h - ih) / 2, iw, ih);
    rotation_.Angle(frame_.turns * 90);
    mirror_.ScaleX(frame_.flipped ? -1 : 1);
    const auto& crop = frame_.crop;
    const double x = left + crop.x * w;
    const double y = top + crop.y * h;
    const double cw = crop.width * w;
    const double ch = crop.height * h;
    full_.Rect({float(left), float(top), float(w), float(h)});
    hole_.Rect({float(x), float(y), float(cw), float(ch)});
    Place(outline_, x, y, cw, ch);
    for (int i = 0; i < 2; ++i) {
      Place(thirds_[i], x + (i + 1) * cw / 3, y, 1, ch);
      Place(thirds_[i + 2], x, y + (i + 1) * ch / 3, cw, 1);
    }
    for (const auto& line : thirds_)
      line.Visibility(pointer_ ? Visibility::Visible : Visibility::Collapsed);
    Place(grips_[4], x, y, cw, ch);
    for (size_t i = 0; i < grips_.size(); ++i) {
      if (i != 4)
        Place(grips_[i], x + (i % 3) * cw / 2 - 11, y + (i / 3) * ch / 2 - 11,
              22, 22);
    }
  }

  void Action(uint32_t command) {
    if (!step_ || composing_ || (command != 9 && InvalidSize()))
      return;
    if (pointer_)
      stage_.ReleasePointerCaptures();
    if (step_(&frame_, width_, height_, &locked_, command, 0, 0))
      Sync();
  }

  bool Drag(AvenFolioImage base, uint32_t grip, double dx, double dy) {
    if (!step_ || InvalidSize() || grip > 8 ||
        !step_(&base, width_, height_, &locked_, 20 + grip, dx, dy))
      return false;
    frame_ = base;
    Sync();
    return true;
  }

  void InputSize(uint32_t axis) {
    const auto text = fields_[axis].Text();
    double value = 0;
    for (wchar_t c : text) {
      if (c < L'0' || c > L'9' || value > UINT32_MAX) {
        value = 0;
        break;
      }
      value = value * 10 + c - L'0';
    }
    invalid_[axis] =
        !step_(&frame_, width_, height_, &locked_, 11 + axis, value, 0);
    if (locked_ && !invalid_[axis])
      Sync();
    else
      Validate();
  }

  bool InvalidSize() const { return invalid_[0] || invalid_[1]; }

  void Validate() {
    // Never replace an incomplete field with the last valid dimensions as
    // a side effect of cropping or changing orientation. Reset stays available.
    const bool invalid = InvalidSize();
    if (proportions_.IsEnabled() == invalid) {
      for (auto&& child : transforms_.Children())
        child.as<Control>().IsEnabled(!invalid);
      proportions_.IsEnabled(!invalid);
    }
    const bool valid =
        !invalid && step_(&frame_, width_, height_, &locked_, 40, 0, 0);
    done_.IsEnabled(valid);
    error_.Visibility(valid ? Visibility::Collapsed : Visibility::Visible);
    if (!valid)
      error_.Text(invalid ? L"Enter whole numbers from 1 to 8,192."
                          : L"Choose a larger crop.");
  }

  void Sync() {
    writing_ = true;
    for (size_t i = 0; i < 2; ++i) {
      const auto text = to_hstring(i ? frame_.height : frame_.width);
      if (fields_[i].Text() != text)
        fields_[i].Text(text);
      invalid_[i] = false;
    }
    writing_ = false;
    proportions_.IsChecked(locked_);
    for (uint32_t i = 0; i < preset_.size(); ++i)
      preset_[i].IsChecked(
          step_(&frame_, width_, height_, &locked_, 30 + i, 0, 0));
    Validate();
    Paint();
  }

  friend struct SidebarSpacesTest;
  const SidebarStyle& style_;
  Grid root_, body_;
  Grid transforms_{nullptr};
  RowDefinition bottom_;
  ColumnDefinition right_;
  ScrollViewer scroll_;
  TextBlock filename_, error_;
  Button cancel_, done_;
  std::array<Toggle, 6> preset_;
  std::array<Border, 6> marks_;
  std::array<TextBox, 2> fields_;
  std::array<bool, 2> invalid_{};
  CheckBox proportions_;
  Canvas stage_;
  Image image_;
  RotateTransform rotation_;
  ScaleTransform mirror_;
  RectangleGeometry full_, hole_;
  Border outline_;
  std::array<Border, 4> thirds_;
  std::array<Grid, 9> grips_;
  decltype(FolioApi::image_step) step_ = nullptr;
  AvenFolioImage frame_{}, start_{};
  uint32_t width_ = 0, height_ = 0, grip_ = 0;
  bool locked_ = true, writing_ = false, composing_ = false;
  std::optional<uint32_t> pointer_;
  Point origin_{};
  std::shared_ptr<int> life_ = std::make_shared<int>();
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_IMAGE_EDITOR_H_
