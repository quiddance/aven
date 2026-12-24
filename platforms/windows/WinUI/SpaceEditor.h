#ifndef AVEN_WINDOWS_WINUI_SPACE_EDITOR_H_
#define AVEN_WINDOWS_WINUI_SPACE_EDITOR_H_

#include <algorithm>
#include <array>
#include <chrono>
#include <functional>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Windows.System.h>

#include "BrowserBackground.h"
#include "CommandScrim.h"
#include "IconPicker.h"
#include "../../desktop/chromium/prepared_close.h"
#include "../../desktop/prototype/aven_core_bridge.h"

namespace aven::winui {

class SpaceEditor {
 public:
  using Popup = Microsoft::UI::Xaml::Controls::Primitives::Popup;
  using Commit = std::function<bool(const SpaceStyleDisplay&)>;
  using Preview = std::function<void(const SpaceStyleDisplay&)>;
  using VisibilityChanged = std::function<void(bool, bool)>;
  using FirstIconLength = std::function<size_t(const wchar_t*)>;

  SpaceEditor(const SidebarStyle& style,
              HWND owner,
              Commit commit,
              Preview preview,
              VisibilityChanged visibility_changed)
      : style_(style),
        commit_(std::move(commit)),
        preview_(std::move(preview)),
        visibility_changed_(std::move(visibility_changed)),
        scrim_(owner, this, [](void* context) {
          static_cast<SpaceEditor*>(context)->Close();
        }) {
    using namespace Microsoft::UI::Xaml::Input;
    overlay_.Visibility(Visibility::Collapsed);
    inline_scrim_.Background(Brush({255, 0, 0, 0}, 0.12));
    inline_scrim_.PointerPressed(
        [](auto&&, const PointerRoutedEventArgs& args) { args.Handled(true); });
    inline_scrim_.PointerReleased(
        [this](auto&&, const PointerRoutedEventArgs& args) {
          args.Handled(true);
          Close();
        });
    overlay_.Children().Append(inline_scrim_);
    overlay_.Children().Append(panel_);

    panel_.VerticalAlignment(VerticalAlignment::Bottom);
    panel_.Padding({14, 14, 14, 14});
    panel_.CornerRadius(Radius(16));
    panel_.BorderBrush(style_.divider());
    panel_.BorderThickness({1, 1, 1, 1});
    panel_.TabFocusNavigation(KeyboardNavigationMode::Cycle);
    panel_.SizeChanged([this](auto&&, auto&&) { Place(); });
    panel_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      if (args.Key() == Windows::System::VirtualKey::Escape && !composing_ &&
          !PickerOpen()) {
        Close();
        args.Handled(true);
      }
    });
    Name(panel_, L"Edit Space");
    if (owner) {
      try {
        popup_ = Popup();
        popup_.ShouldConstrainToRootBounds(false);
      } catch (const hresult_error&) {
        popup_ = nullptr;
      }
    }
    Build();
  }

  ~SpaceEditor() {
    timer_lifetime_.reset();
    Close(false);
  }

  Grid Root() const { return overlay_; }
  bool presented() const { return open_; }
  bool PickerOpen() const { return open_ && icon_picker_->EmojiPopupOpen(); }
  bool composing() const { return composing_; }
  bool autosave() const { return save_timer_ != nullptr; }

  void SetFirstIconLength(FirstIconLength first_icon_length) {
    first_icon_length_ = std::move(first_icon_length);
  }

  void SetPinnedOwner(HWND owner, std::function<bool()> owns_focus) {
    if (!owner && pinned_owner_) {
      StopTimer();
      dirty_ = false;
      save_failed_ = false;
      Hide(false);
    }
    if (owner && pinned_owner_ != owner) {
      received_inherited_opacity_ =
          saved_ && !saved_->id.empty() && saved_->values.opacity < 0;
    }
    pinned_owner_ = owner;
    owns_pinned_focus_ = std::move(owns_focus);
  }

  bool SavedSpaceMatches(std::string_view id) const {
    return saved_ && id == saved_->id;
  }

  bool EnableAutosave() {
    if (autosave())
      return true;
    const auto queue = panel_.DispatcherQueue();
    if (!queue || open_)
      return false;
    const auto timer = queue.CreateTimer();
    timer.IsRepeating(false);
    auto tick = timer.Tick(
        auto_revoke,
        [this, lifetime = std::weak_ptr<int>(timer_lifetime_)](auto&&, auto&&) {
          if (lifetime.expired() || !open_ || !dirty_ || composing_ || drag_ ||
              quit_key_)
            return;
          const auto remaining = save_at_ - std::chrono::steady_clock::now();
          if (remaining > std::chrono::steady_clock::duration::zero()) {
            save_timer_.Interval(
                std::chrono::ceil<std::chrono::milliseconds>(remaining));
            save_timer_.Start();
            return;
          }
          Flush();
        });
    manual_actions_.Visibility(Visibility::Collapsed);
    save_timer_ = timer;
    save_tick_ = std::move(tick);
    return true;
  }

  void UpdateSaved(const SpaceStyleDisplay& style) {
    const bool switched =
        (open_ || (pinned_owner_ && dirty_)) && draft_.id != style.id;
    saved_ = Draft(style);
    if (style.opacity < 0) {
      inherited_opacity_ = style.effective_opacity;
      received_inherited_opacity_ = true;
    }
    if (switched) {
      if (autosave()) {
        StopTimer();
        if (pinned_owner_) {
          dirty_ = false;
          save_failed_ = false;
        }
        Hide(false);
      } else {
        Close();
      }
    }
  }

  void Layout(double width, double height, double sidebar, bool left) {
    if (width != width_ || height != height_)
      StopSectionMotion();
    width_ = width;
    height_ = height;
    sidebar_ = sidebar;
    left_ = left;
    panel_.Width(std::min(354.0, std::max(0.0, width_ - 24)));
    scroll_.MaxHeight(std::max(60.0, height_ - 122));
    SizeWheel();
    Place();
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme requested) {
    using Windows::UI::ViewManagement::AccessibilitySettings;
    const bool high_contrast = AccessibilitySettings().HighContrast();
    panel_.RequestedTheme(high_contrast ? ElementTheme::Default : requested);
    panel_.Background(Brush(surface));
    if (high_contrast_ != high_contrast) {
      high_contrast_ = high_contrast;
      if (open_ && theme_.Visibility() == Visibility::Visible)
        EnsureWheelImage();
      DrawWave();
      UpdateSwatches();
    } else if (open_) {
      sample_background_.PreviewSample(draft_.Display());
    }
  }

  void Reposition() { scrim_.Place(); }

  enum class Entry { kName, kIcon, kTheme };

  void Open(const Button& anchor, Entry entry = Entry::kName) {
    if (open_ || !saved_ || !anchor.XamlRoot())
      return;
    const bool retrying = autosave() && dirty_;
    if (retrying && saved_->id != draft_.id)
      return;
    anchor_ = make_weak(anchor);
    if (!retrying) {
      draft_ = *saved_;
      last_gradient_ =
          draft_.values.gradient_count > 1 ? CurrentWheel() : WheelColor{};
    }
    ShowChannels(false);
    updating_ = true;
    name_.Text(draft_.name);
    icon_picker_->Set(draft_.symbol);
    SetSection(entry == Entry::kTheme);
    if (!retrying)
      ShowError(L"");
    Refresh(true);
    open_ = true;
    open_lifetime_ = std::make_shared<int>(0);
    const auto& target = entry == Entry::kTheme  ? tint_
                         : entry == Entry::kIcon ? icon_picker_->emoji
                                                 : name_;
    const auto focus_field =
        [field = make_weak(target), open = std::weak_ptr<int>(open_lifetime_),
         anchor = make_weak(anchor), owns_focus = owns_pinned_focus_] {
          if (open.expired() || (owns_focus && !owns_focus())) {
            return;
          }
          if (const auto input = field.get()) {
            if (owns_focus) {
              const auto origin = anchor.get();
              if (!origin || !origin.XamlRoot() ||
                  input.XamlRoot() != origin.XamlRoot()) {
                return;
              }
              input.UpdateLayout();
            }
            if (input.Focus(FocusState::Programmatic))
              input.SelectAll();
          }
        };
    if (retrying && ValidTint())
      preview_(draft_.Display());
    if (popup_ && scrim_.Open(!autosave())) {
      try {
        if (!popup_.Child()) {
          overlay_.Children().RemoveAtEnd();
          popup_.XamlRoot(anchor.XamlRoot());
          popup_.Child(panel_);
        }
        Place();
        if (pinned_owner_) {
          popup_opened_ = popup_.Opened(
              auto_revoke,
              [focus_field, origin = make_weak(anchor)](auto&&, auto&&) {
                focus_field();
                // WinUI can finish returning menu focus after the first
                // popup opens. Leave any subsequent user focus alone.
                if (const auto button = origin.get()) {
                  button.DispatcherQueue().TryEnqueue(
                      Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                      [focus_field, origin] {
                        const auto source = origin.get();
                        if (source && source.XamlRoot() &&
                            Input::FocusManager::GetFocusedElement(
                                source.XamlRoot()) == source)
                          focus_field();
                      });
                }
              });
        }
        popup_.IsOpen(true);
        if (popup_.IsConstrainedToRootBounds())
          UseInline();
      } catch (const hresult_error&) {
        UseInline();
      }
    }
    if (!Floating()) {
      if (popup_ && popup_.Child())
        UseInline();
      overlay_.Visibility(Visibility::Visible);
    }
    visibility_changed_(true, Floating());
    using Microsoft::UI::Dispatching::DispatcherQueuePriority;
    if (!pinned_owner_ || !Floating())
      panel_.DispatcherQueue().TryEnqueue(DispatcherQueuePriority::Low,
                                          focus_field);
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (quit_key_ && quit_key_ != key) || committing_)
      return false;
    if (pending) {
      if (quit_key_)
        return true;
      if (composing_)
        return false;
      quit_key_ = key;
      StopSectionMotion();
      StopDrag();
      StopTimer();
      quit_overlay_visible_ = overlay_.Visibility();
      quit_popup_visible_ = popup_ && popup_.IsOpen();
      popup_opened_.revoke();
      if (quit_popup_visible_)
        popup_.IsOpen(false);
      scrim_.Close();
      overlay_.Visibility(Visibility::Collapsed);
      return true;
    }
    if (!quit_key_)
      return true;
    quit_key_ = {};
    if (open_) {
      overlay_.Visibility(quit_overlay_visible_);
      if (quit_popup_visible_ && popup_) {
        try {
          if (scrim_.Open(!autosave())) {
            Place();
            popup_.IsOpen(true);
          }
        } catch (const hresult_error&) {
          UseInline();
        }
        if (!popup_.IsOpen()) {
          if (popup_.Child())
            UseInline();
          overlay_.Visibility(Visibility::Visible);
          visibility_changed_(true, false);
        }
      }
      if (dirty_)
        DraftChanged();
    }
    quit_popup_visible_ = false;
    return true;
  }
  bool SnapshotApplicationQuit(PreparedCloseKey key,
                               void* context,
                               void (*visit)(void*,
                                             const SpaceStyleDisplay*,
                                             const SpaceStyleDisplay*)) const {
    if (!visit || !key || quit_key_ != key || composing_ || committing_)
      return false;
    if ((!open_ && !dirty_) || !saved_) {
      visit(context, nullptr, nullptr);
      return true;
    }
    auto next = draft_;
    if (open_) {
      next.name = name_.Text();
      next.symbol = CurrentSymbol();
      const auto tint = std::wstring(tint_.Text());
      if (!tint.empty() && !ParseSpaceTint(tint))
        return false;
      if (tint != next.tint) {
        next.tint = tint;
        next.values.gradient_count = 0;
      }
    }
    const auto base = saved_->Display();
    const auto value = next.Display();
    visit(context, &base, &value);
    return true;
  }

  void Close(bool restore = true) {
    if (restore) {
      Finish(true);
    } else {
      StopTimer();
      Hide(false, false);
    }
  }

  bool Finish(bool restore_focus) {
    if (quit_key_)
      return false;
    StopTimer();
    StopDrag();
    if (autosave() && !Flush())
      return false;
    Hide(restore_focus);
    return true;
  }

  void Deactivate() {
    if (quit_key_)
      return;
    if (!autosave() || !open_)
      return;
    StopTimer();
    StopDrag();
    Flush();
    Hide(false);
  }

 private:
  friend class SpacesManager;
  friend struct SidebarSpacesTest;
  void Hide(bool restore_focus, bool notify = true) {
    if (!open_)
      return;
    open_ = false;
    StopSectionMotion();
    StopDrag();
    open_lifetime_.reset();
    popup_opened_.revoke();
    composing_ = false;
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    scrim_.Close();
    overlay_.Visibility(Visibility::Collapsed);
    if (!notify)
      return;
    if (saved_)
      preview_(saved_->Display());
    const bool can_restore =
        restore_focus && (!owns_pinned_focus_ || owns_pinned_focus_());
    const auto origin = anchor_;
    visibility_changed_(false, false);
    if (can_restore) {
      if (auto anchor = origin.get(); anchor && anchor.IsLoaded())
        anchor.Focus(FocusState::Programmatic);
    }
  }

  struct Draft {
    Draft() = default;
    explicit Draft(const SpaceStyleDisplay& style)
        : values(style),
          id(style.id),
          name(style.name),
          symbol(style.symbol),
          tint(style.tint) {}

    SpaceStyleDisplay Display() const {
      auto display = values;
      display.id = id.c_str();
      display.name = name.c_str();
      display.symbol = symbol.c_str();
      display.tint = tint.c_str();
      // The manager can remember a spread for the next gradient. A solid
      // has zero gradient fields in Core, including its quit comparison.
      if (!display.gradient_count) {
        display.hue = display.spread = display.saturation = 0;
        display.second_hue = display.third_hue = 0;
      }
      return display;
    }

    SpaceStyleDisplay values{};
    std::string id;
    std::wstring name, symbol, tint;
  };

  struct Tint {
    const wchar_t* name;
    const wchar_t* value;
  };

  struct Gradient {
    const wchar_t* name;
    double hue;
    int count;
  };

  static constexpr std::array kTints{
      Tint{L"Default", L""},           Tint{L"Gray", L"#777777"},
      Tint{L"Blue", L"#6276B8"},       Tint{L"Lavender", L"#8970AD"},
      Tint{L"Steel Blue", L"#577C9E"}, Tint{L"Sage", L"#678C78"},
      Tint{L"Rose", L"#B17388"},       Tint{L"Sand", L"#AF906B"},
      Tint{L"Clay", L"#A36E58"},       Tint{L"Ruby", L"#B85D64"},
      Tint{L"Amber", L"#C99151"},      Tint{L"Teal", L"#75A1A0"},
      Tint{L"Olive", L"#687A54"},
  };

  static constexpr std::array kGradients{
      Gradient{L"Dawn", 0.04, 2},    Gradient{L"Coast", 0.54, 2},
      Gradient{L"Dusk", 0.74, 2},    Gradient{L"Forest", 0.30, 2},
      Gradient{L"Aurora", 0.45, 3},  Gradient{L"Prism", 0.62, 3},
      Gradient{L"Orchard", 0.18, 3}, Gradient{L"Ember", 0.98, 3},
  };

  Button Choice(const wchar_t* name) {
    auto button = style_.MakeButton(name);
    button.Height(32);
    button.MinWidth(0);
    button.Padding({4, 0, 4, 0});
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    return button;
  }

  TextBlock Label(const wchar_t* text, double size = 13) const {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.Foreground(style_.secondary());
    return label;
  }

  static void Tile(const Grid& grid,
                   const FrameworkElement& control,
                   size_t index,
                   int columns) {
    Grid::SetColumn(control, static_cast<int>(index % columns));
    Grid::SetRow(control, static_cast<int>(index / columns));
    grid.Children().Append(control);
  }

  static Grid Tiles(int count, int columns) {
    Grid grid;
    grid.ColumnSpacing(4);
    grid.RowSpacing(4);
    for (int column = 0; column < columns; ++column)
      grid.ColumnDefinitions().Append(ColumnDefinition());
    for (int row = 0; row * columns < count; ++row)
      grid.RowDefinitions().Append(RowDefinition());
    return grid;
  }

  static void Select(const Button& button,
                     bool selected,
                     const SidebarStyle& style) {
    button.Background(selected ? style.essential_selected() : style.clear());
    Automation::AutomationProperties::SetItemStatus(
        button, selected ? L"Selected" : L"");
  }

  static TextBox Field(const wchar_t* title) {
    TextBox field;
    Name(field, title);
    field.Header(box_value(title));
    return field;
  }

  static Slider Range(const wchar_t* title, double min, double max) {
    Slider range;
    Name(range, title);
    range.MinHeight(0);
    range.Height(28);
    range.Minimum(min);
    range.Maximum(max);
    range.StepFrequency(1);
    return range;
  }

  void Build() {
    Grid layout;
    layout.RowSpacing(10);
    RowDefinition header_row;
    header_row.Height({1, GridUnitType::Auto});
    layout.RowDefinitions().Append(header_row);
    layout.RowDefinitions().Append(RowDefinition());
    RowDefinition footer_row;
    footer_row.Height({1, GridUnitType::Auto});
    layout.RowDefinitions().Append(footer_row);

    Grid header;
    auto title = Label(L"Edit Space", 15);
    title.Foreground(style_.primary());
    title.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetHeadingLevel(
        title, Automation::Peers::AutomationHeadingLevel::Level1);
    header.Children().Append(title);
    StackPanel sections;
    sections.Orientation(Orientation::Horizontal);
    sections.HorizontalAlignment(HorizontalAlignment::Right);
    sections.Spacing(4);
    identity_button_ = Choice(L"Identity");
    identity_button_.Content(box_value(L"Identity"));
    identity_button_.Width(64);
    identity_button_.Click([this](auto&&, auto&&) { SetSection(false); });
    theme_button_ = Choice(L"Theme");
    theme_button_.Content(box_value(L"Theme"));
    theme_button_.Width(64);
    theme_button_.Click([this](auto&&, auto&&) { SetSection(true); });
    sections.Children().Append(identity_button_);
    sections.Children().Append(theme_button_);
    header.Children().Append(sections);
    layout.Children().Append(header);

    Grid body;
    BuildIdentity();
    BuildTheme();
    body.Children().Append(identity_);
    body.Children().Append(theme_);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    body.RenderTransform(section_offset_);
    scroll_.Content(body);
    Grid::SetRow(scroll_, 1);
    layout.Children().Append(scroll_);

    StackPanel footer;
    footer.Spacing(6);
    message_.TextWrapping(TextWrapping::Wrap);
    message_.Foreground(style_.primary());
    message_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
    footer.Children().Append(message_);
    manual_actions_.Orientation(Orientation::Horizontal);
    manual_actions_.HorizontalAlignment(HorizontalAlignment::Right);
    manual_actions_.Spacing(8);
    Button cancel;
    cancel.Content(box_value(L"Cancel"));
    cancel.Click([this](auto&&, auto&&) { Close(); });
    manual_actions_.Children().Append(cancel);
    Button save;
    save.Content(box_value(L"Save"));
    save.Click([this](auto&&, auto&&) { Save(); });
    manual_actions_.Children().Append(save);
    footer.Children().Append(manual_actions_);
    error_actions_.Orientation(Orientation::Horizontal);
    error_actions_.HorizontalAlignment(HorizontalAlignment::Right);
    error_actions_.Spacing(8);
    error_actions_.Visibility(Visibility::Collapsed);
    Button retry;
    retry.Content(box_value(L"Retry Save"));
    retry.Click([this](auto&&, auto&&) { Finish(true); });
    error_actions_.Children().Append(retry);
    Button discard;
    discard.Content(box_value(L"Discard Changes"));
    discard.Click([this](auto&&, auto&&) {
      StopTimer();
      dirty_ = false;
      save_failed_ = false;
      Hide(true);
    });
    error_actions_.Children().Append(discard);
    footer.Children().Append(error_actions_);
    Grid::SetRow(footer, 2);
    layout.Children().Append(footer);
    panel_.Child(layout);
  }

  void BuildIdentity() {
    identity_.Spacing(10);
    Grid title;
    title.ColumnSpacing(8);
    ColumnDefinition icon_column;
    icon_column.Width({52, GridUnitType::Pixel});
    title.ColumnDefinitions().Append(icon_column);
    title.ColumnDefinitions().Append(ColumnDefinition());
    icon_preview_.Height(52);
    icon_preview_.CornerRadius(Radius(12));
    icon_preview_.Background(style_.row_hover());
    icon_preview_.VerticalAlignment(VerticalAlignment::Bottom);
    title.Children().Append(icon_preview_);
    name_ = Field(L"Name");
    WatchComposition(name_);
    name_.PreviewKeyDown([this](auto&&, const Input::KeyRoutedEventArgs& args) {
      if (args.Key() != Windows::System::VirtualKey::Enter || !open_ ||
          !autosave() || composing_ || PickerOpen() || quit_key_)
        return;
      args.Handled(true);
      Finish(true);
    });
    name_.TextChanged([this](auto&&, auto&&) {
      if (open_ && !updating_ && !composing_ && CollectName())
        DraftChanged();
    });
    Grid::SetColumn(name_, 1);
    title.Children().Append(name_);
    identity_.Children().Append(title);
    auto label = Label(L"Icon");
    label.Foreground(style_.secondary());
    identity_.Children().Append(label);
    icon_picker_ =
        IconPicker::Create(L"circle.fill", L"Use Default", L"circle.fill");
    WatchComposition(icon_picker_->emoji);
    icon_picker_->changed = [this] {
      if (open_ && !updating_ && !composing_ && CollectSymbol()) {
        RefreshIdentity();
        DraftChanged();
      }
    };
    identity_.Children().Append(icon_picker_->view);
  }

  void BuildTheme() {
    const auto life = std::weak_ptr<int>(timer_lifetime_);
    theme_.Spacing(8);
    auto appearance = Tiles(3, 3);
    appearance.Width(180);
    appearance.HorizontalAlignment(HorizontalAlignment::Left);
    appearance.Background(style_.row_hover());
    appearance.CornerRadius(Radius(8));
    constexpr std::array labels{L"Auto", L"Light", L"Dark"};
    for (size_t index = 0; index < labels.size(); ++index) {
      auto button = Choice(labels[index]);
      button.MinHeight(0);
      button.Height(27);
      button.Content(box_value(labels[index]));
      button.Click([this, life, index](auto&&, auto&&) {
        if (life.expired() || !open_ || quit_key_)
          return;
        draft_.values.appearance = static_cast<SpaceAppearance>(index);
        Refresh();
        PreviewTheme();
      });
      Tile(appearance, button, index, 3);
      appearance_buttons_[index] = button;
    }
    Grid modes;
    modes.Children().Append(appearance);
    theme_.Children().Append(modes);

    BuildWheel();
    theme_.Children().Append(Label(L"Solid Colors", 12));
    constexpr int tint_columns = static_cast<int>(kTints.size()) + 1;
    auto tints = Tiles(tint_columns, tint_columns);
    tints.ColumnSpacing(0);
    for (size_t index = 0; index < kTints.size(); ++index) {
      auto button = Choice(kTints[index].name);
      button.Padding({});
      button.MinHeight(0);
      button.Height(24);
      button.Click([this, life, index](auto&&, auto&&) {
        if (life.expired() || !open_ || quit_key_)
          return;
        draft_.tint = kTints[index].value;
        draft_.values.gradient_count = 0;
        Refresh(true);
        PreviewTheme();
      });
      Tile(tints, button, index, tint_columns);
      tint_buttons_[index] = button;
    }
    auto custom = Choice(L"Choose Custom Color");
    custom.Padding({});
    custom.MinHeight(0);
    custom.Height(24);
    custom.Content(NamedGlyph(L"paintpalette", 15));
    custom_color_ = custom;
    // A nested color flyout in a desktop popup can lose its XAML root.
    // Keep channel editing in the same focus and scroll scope as the wheel.
    custom.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !open_ || quit_key_)
        return;
      ShowChannels(channels_.Visibility() != Visibility::Visible);
    });
    Tile(tints, custom, kTints.size(), tint_columns);
    theme_.Children().Append(tints);
    channels_.Padding({10, 6, 10, 6});
    channels_.Background(style_.row_hover());
    channels_.CornerRadius(Radius(10));
    constexpr std::array channel_names{L"Red", L"Green", L"Blue"};
    for (size_t i = 0; i < channel_names.size(); ++i) {
      Grid line;
      line.ColumnSpacing(8);
      for (int width : {45, 0, 30}) {
        ColumnDefinition column;
        if (width)
          column.Width({double(width), GridUnitType::Pixel});
        line.ColumnDefinitions().Append(column);
      }
      auto name = Label(channel_names[i], 12);
      name.VerticalAlignment(VerticalAlignment::Center);
      line.Children().Append(name);
      const auto label = hstring(channel_names[i]) + L" channel";
      auto slider = Range(label.c_str(), 0, 255);
      Grid::SetColumn(slider, 1);
      rgb_[i] = slider;
      line.Children().Append(slider);
      auto value = Label(L"", 12);
      value.VerticalAlignment(VerticalAlignment::Center);
      value.HorizontalAlignment(HorizontalAlignment::Right);
      Grid::SetColumn(value, 2);
      line.Children().Append(value);
      channel_values_[i] = value;
      slider.ValueChanged([this, life](auto&&, auto&&) {
        if (life.expired() || updating_ || !open_ || quit_key_)
          return;
        SetSolid({255, static_cast<uint8_t>(rgb_[0].Value()),
                  static_cast<uint8_t>(rgb_[1].Value()),
                  static_cast<uint8_t>(rgb_[2].Value())});
        Refresh(true);
        PreviewTheme();
      });
      channels_.Children().Append(line);
    }
    theme_.Children().Append(channels_);
    ShowChannels(false);
    tint_ = TextBox();
    Name(tint_, L"Custom Solid Color");
    tint_.MinWidth(0);
    tint_.MinHeight(0);
    tint_.Width(109);
    tint_.Height(28);
    tint_.FontSize(13);
    tint_.Padding({7, 2, 7, 2});
    WatchComposition(tint_);
    tint_.PlaceholderText(L"#RRGGBB");
    tint_.TextChanged([this, life](auto&&, auto&&) {
      if (life.expired() || !open_ || updating_ || composing_ || quit_key_)
        return;
      if (CollectTint())
        PreviewTheme();
      else if (autosave())
        UpdateAutosaveError();
    });
    tint_.HorizontalAlignment(HorizontalAlignment::Right);
    modes.Children().Append(tint_);

    theme_.Children().Append(Label(L"Gradients"));
    auto gradients = Tiles(static_cast<int>(kGradients.size()), 8);
    for (size_t index = 0; index < kGradients.size(); ++index) {
      const auto preset = kGradients[index];
      auto button = Choice(preset.name);
      Automation::AutomationProperties::SetHelpText(
          button,
          preset.count == 2 ? L"Two-color gradient" : L"Three-color gradient");
      button.Click([this, life, preset](auto&&, auto&&) {
        if (life.expired() || !open_ || quit_key_)
          return;
        SelectGradient({preset.hue, .70, .98, 1.0 / 3, preset.count});
      });
      Tile(gradients, button, index, 8);
      gradient_buttons_[index] = button;
    }
    theme_.Children().Append(gradients);
    StackPanel colors;
    colors.Orientation(Orientation::Horizontal);
    colors.Spacing(2);
    remove_color_ = Choice(L"Remove Color");
    remove_color_.Width(32);
    remove_color_.Content(box_value(L"−"));
    remove_color_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && open_ && !quit_key_)
        ChangeColorCount(-1);
    });
    add_color_ = Choice(L"Add Color");
    add_color_.Width(32);
    add_color_.Content(box_value(L"+"));
    add_color_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && open_ && !quit_key_)
        ChangeColorCount(1);
    });
    colors.Children().Append(remove_color_);
    colors.Children().Append(add_color_);
    // Keep commands out of the wheel's entire pointer and focus area.
    colors.HorizontalAlignment(HorizontalAlignment::Right);
    Grid controls;
    controls.Children().Append(gradient_);
    controls.Children().Append(colors);
    theme_.Children().Append(controls);
    opacity_ = Range(L"Background opacity", 0, 100);
    grain_ = Range(L"Grain", 0, 100);
    auto add_slider = [&](const wchar_t* name, const Slider& slider,
                          TextBlock& value, bool wave) {
      Grid line;
      line.ColumnSpacing(8);
      for (int w : {54, 0, 40}) {
        ColumnDefinition column;
        if (w)
          column.Width({double(w), GridUnitType::Pixel});
        line.ColumnDefinitions().Append(column);
      }
      auto label = Label(name);
      label.Foreground(style_.primary());
      label.VerticalAlignment(VerticalAlignment::Center);
      line.Children().Append(label);
      value = Label(L"", 12);
      value.VerticalAlignment(VerticalAlignment::Center);
      value.HorizontalAlignment(HorizontalAlignment::Right);
      Grid::SetColumn(value, 2);
      line.Children().Append(value);
      Grid::SetColumn(slider, 1);
      line.Children().Append(slider);
      if (wave) {
        Grid::SetColumn(wave_, 1);
        wave_.IsHitTestVisible(false);
        const auto paint = [this, life](auto&&, auto&&) {
          if (!life.expired())
            DrawWave();
        };
        wave_.SizeChanged(paint);
        line.Children().Append(wave_);
        slider.GotFocus(paint);
        slider.LostFocus(paint);
      }
      theme_.Children().Append(line);
    };
    custom_opacity_.Content(box_value(L"Custom opacity"));
    custom_opacity_.Checked([this, life](auto&&, auto&&) {
      if (!life.expired())
        ChangeOpacityOverride();
    });
    custom_opacity_.Unchecked([this, life](auto&&, auto&&) {
      if (!life.expired())
        ChangeOpacityOverride();
    });
    theme_.Children().Append(custom_opacity_);
    add_slider(L"Opacity", opacity_, opacity_label_, true);
    add_slider(L"Grain", grain_, grain_label_, false);
    opacity_.ValueChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        ChangeTexture(false);
    });
    grain_.ValueChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        ChangeTexture(true);
    });
    UpdateSwatches();
  }

  void ShowChannels(bool show) {
    channels_.Visibility(show ? Visibility::Visible : Visibility::Collapsed);
    Select(custom_color_, show, style_);
    if (show)
      rgb_[0].Focus(FocusState::Keyboard);
  }

  void StopSectionMotion() {
    if (section_motion_) {
      section_motion_.Stop();
      section_motion_ = nullptr;
    }
  }

  void AnimateSection(const StackPanel& incoming, bool theme, double height) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    if (height <= 0 || scroll_.ActualWidth() <= 0 || high_contrast_ ||
        !SidebarAnimationsEnabled())
      return;
    // Measure the new body at the editor width. Only the viewport height
    // changes, so Place() keeps the popup on its existing bottom edge.
    incoming.Measure({static_cast<float>(scroll_.ActualWidth()),
                      std::numeric_limits<float>::infinity()});
    const double target =
        std::min<double>(scroll_.MaxHeight(), incoming.DesiredSize().Height);
    if (target <= 0)
      return;
    section_motion_ = Storyboard();
    // Restore automatic height when finished. Later color and icon edits
    // can resize their controls without a stale animation overriding them.
    section_motion_.FillBehavior(FillBehavior::Stop);
    const auto animate = [&](const DependencyObject& object,
                             const wchar_t* property, double from, double to,
                             bool layout = false) {
      DoubleAnimationUsingKeyFrames change;
      change.EnableDependentAnimation(layout);
      LinearDoubleKeyFrame start;
      start.Value(from);
      start.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
      SplineDoubleKeyFrame end;
      end.Value(to);
      end.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(240)));
      KeySpline easing;
      easing.ControlPoint1({0.22f, 1});
      easing.ControlPoint2({0.36f, 1});
      end.KeySpline(easing);
      change.KeyFrames().Append(start);
      change.KeyFrames().Append(end);
      Storyboard::SetTarget(change, object);
      Storyboard::SetTargetProperty(change, property);
      section_motion_.Children().Append(change);
    };
    if (std::abs(target - height) > 0.5)
      animate(scroll_, L"Height", height, target, true);
    animate(section_offset_, L"X", theme ? 12 : -12, 0);
    animate(incoming, L"Opacity", 0.55, 1);
    section_motion_.Begin();
  }

  void SetSection(bool theme) {
    if (drag_)
      return;
    if (theme)
      EnsureWheelImage();
    const auto& incoming = theme ? theme_ : identity_;
    const bool switching =
        open_ && incoming.Visibility() == Visibility::Collapsed;
    if (switching && (composing_ || quit_key_))
      return;
    // Sample the displayed height before interrupting an earlier switch.
    const double height = scroll_.ActualHeight();
    StopSectionMotion();
    if (switching) {
      const auto& choice = theme ? theme_button_ : identity_button_;
      if (choice.FocusState() == FocusState::Unfocused)
        choice.Focus(FocusState::Programmatic);
    }
    identity_.Visibility(theme ? Visibility::Collapsed : Visibility::Visible);
    theme_.Visibility(theme ? Visibility::Visible : Visibility::Collapsed);
    Select(identity_button_, !theme, style_);
    Select(theme_button_, theme, style_);
    scroll_.ChangeView(nullptr, 0.0, nullptr, true);
    if (switching) {
      try {
        AnimateSection(incoming, theme, height);
      } catch (const hresult_error&) {
        StopSectionMotion();
      }
    }
  }

  void RefreshIdentity() {
    icon_preview_.Child(SpaceIcon(draft_.symbol, style_.primary(), 23));
  }

  void RefreshSelections() {
    for (size_t index = 0; index < appearance_buttons_.size(); ++index) {
      Select(appearance_buttons_[index],
             static_cast<size_t>(draft_.values.appearance) == index, style_);
    }
    DrawHandles();
    const auto tint = ParseSpaceTint(draft_.tint);
    const auto active = CurrentWheel();
    const auto rgb = tint.value_or(
        SpaceHue(active.hue, active.saturation, active.brightness));
    const std::array values{rgb.R, rgb.G, rgb.B};
    const bool prior = std::exchange(updating_, true);
    for (size_t i = 0; i < values.size(); ++i) {
      rgb_[i].Value(values[i]);
      channel_values_[i].Text(to_hstring(int(values[i])));
    }
    updating_ = prior;
    for (size_t index = 0; index < kTints.size(); ++index) {
      const bool selected =
          draft_.values.gradient_count == 0 &&
          (index == 0 ? draft_.tint.empty()
                      : tint && tint == ParseSpaceTint(kTints[index].value));
      Select(tint_buttons_[index], selected, style_);
    }
    for (size_t index = 0; index < kGradients.size(); ++index) {
      const auto& preset = kGradients[index];
      Select(gradient_buttons_[index],
             draft_.values.gradient_count == preset.count &&
                 draft_.values.hue == preset.hue &&
                 draft_.values.spread == 1.0 / 3 &&
                 draft_.values.saturation == 0.70,
             style_);
    }
    sample_background_.PreviewSample(draft_.Display());
  }

  void Refresh(bool reset_tint = false) {
    updating_ = true;
    if (reset_tint || !autosave() || !InvalidTintInput())
      tint_.Text(draft_.tint);
    const int count = draft_.values.gradient_count;
    remove_color_.IsEnabled(resolve_gradient_ && count > 1);
    add_color_.IsEnabled(resolve_gradient_ && count < 3);
    opacity_.Value(draft_.values.effective_opacity * 100);
    grain_.Value(draft_.values.effective_grain * 100);
    custom_opacity_.IsChecked(draft_.values.opacity >= 0);
    UpdatePercentages();
    updating_ = false;
    RefreshIdentity();
    RefreshSelections();
  }

  static double WrapHue(double hue) { return hue - std::floor(hue); }

  static LinearGradientBrush GradientBrush(double hue,
                                           double second,
                                           double third,
                                           double saturation,
                                           int count) {
    LinearGradientBrush brush;
    brush.StartPoint({0, 0.4f});
    brush.EndPoint({1, 0.6f});
    const std::array hues{hue, second, third};
    for (int index = 0; index < count; ++index) {
      GradientStop stop;
      stop.Offset(static_cast<double>(index) / (count - 1));
      stop.Color(SpaceHue(hues[index], saturation, 0.9));
      brush.GradientStops().Append(stop);
    }
    return brush;
  }

  struct WheelColor {
    double hue = .61;
    double saturation = .7;
    double brightness = .98;
    double spread = 1.0 / 3;
    int count = 2;
    double second = 0, third = 0;
  };

  // The browser owns this module. Do not search for or load a DLL from UI.
  static decltype(&aven_core_space_gradient_resolve) GradientResolver() {
    const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    return core ? reinterpret_cast<decltype(&aven_core_space_gradient_resolve)>(
                      GetProcAddress(core, "aven_core_space_gradient_resolve"))
                : nullptr;
  }

  bool ResolveWheel(WheelColor& color,
                    int handle = -1,
                    double hue = 0,
                    double saturation = 0) const {
    return resolve_gradient_ &&
           resolve_gradient_(color.count, color.hue, color.spread,
                             color.saturation, handle, hue, saturation,
                             &color.hue, &color.second, &color.third,
                             &color.spread, &color.saturation);
  }

  void ApplyGradient(const WheelColor& color) {
    draft_.tint.clear();
    last_gradient_ = color;
    auto& v = draft_.values;
    v.gradient_count = color.count;
    v.hue = color.hue;
    v.spread = color.spread;
    v.saturation = color.saturation;
    v.second_hue = color.second;
    v.third_hue = color.third;
  }

  void SelectGradient(WheelColor color) {
    if (!ResolveWheel(color))
      return;
    ApplyGradient(color);
    Refresh(true);
    PreviewTheme();
  }

  WheelColor CurrentWheel() const {
    const auto& v = draft_.values;
    if (v.gradient_count > 1)
      return {v.hue, v.saturation, .98, v.spread, v.gradient_count};
    const auto color = ParseSpaceTint(draft_.tint)
                           .value_or(Windows::UI::Color{255, 119, 119, 119});
    const double r = color.R, g = color.G, b = color.B;
    const double high = std::max({r, g, b}), delta = high - std::min({r, g, b});
    double hue = last_gradient_.hue;
    if (delta > 0) {
      const double sector = high == r   ? (g - b) / delta
                            : high == g ? 2 + (b - r) / delta
                                        : 4 + (r - g) / delta;
      hue = WrapHue(sector / 6);
    }
    return {hue, high ? delta / high : 0, high / 255, last_gradient_.spread, 1};
  }

  void SetSolid(Windows::UI::Color solid) {
    constexpr wchar_t digits[] = L"0123456789ABCDEF";
    draft_.tint = L"#";
    for (const auto byte : {solid.R, solid.G, solid.B}) {
      draft_.tint += digits[byte >> 4];
      draft_.tint += digits[byte & 15];
    }
    draft_.values.gradient_count = 0;
  }

  void ChangeColorCount(int change) {
    auto wheel = CurrentWheel();
    wheel.count += change;
    wheel.brightness = .98;
    if (!ResolveWheel(wheel))
      return;
    if (wheel.count == 1)
      SetSolid(SpaceHue(wheel.hue, wheel.saturation, wheel.brightness));
    else
      ApplyGradient(wheel);
    Refresh(true);
    PreviewTheme();
  }

  void MoveHandle(size_t index, double hue, double saturation) {
    auto v = CurrentWheel();
    if (!ResolveWheel(v, static_cast<int>(index), hue, saturation))
      return;
    if (v.count == 1) {
      last_gradient_ = {v.hue, v.saturation, .98, v.spread,
                        last_gradient_.count};
      SetSolid(SpaceHue(v.hue, v.saturation, v.brightness));
    } else {
      ApplyGradient(v);
    }
    // A move affects only the wheel, swatches, tint and preview. Avoid
    // rebuilding the identity icons and drawing the wheel twice per sample.
    if (tint_.Text() != draft_.tint) {
      const bool previous = std::exchange(updating_, true);
      tint_.Text(draft_.tint);
      updating_ = previous;
    }
    PreviewTheme();
  }

  static constexpr double kTurn = 6.283185307179586;
  double RadiusForWheel() const { return wheel_size_ / 2 - 19; }
  double InnerRadius() const { return RadiusForWheel() * 25 / 59; }
  double HandleHue(size_t index) const {
    return index == 0   ? CurrentWheel().hue
           : index == 1 ? draft_.values.second_hue
                        : draft_.values.third_hue;
  }

  void StopDrag() {
    const bool captured = drag_.has_value();
    drag_.reset();
    if (captured)
      wheel_input_.ReleasePointerCaptures();
    if (mouse_timer_)
      mouse_timer_.Stop();
  }

  void EndDrag() {
    if (!drag_)
      return;
    StopDrag();
    if (dirty_)
      DraftChanged();
  }

  void DragColor(const Input::PointerRoutedEventArgs& event) {
    if (!drag_ || drag_->pointer != event.Pointer().PointerId())
      return;
    const auto point = event.GetCurrentPoint(wheel_input_).Position();
    MoveDrag(point.X, point.Y);
    event.Handled(true);
  }

  void MoveDrag(double left, double top) {
    // Releasing a stationary handle must not turn Default into explicit gray.
    if (!drag_->moved) {
      if (std::hypot(left - drag_->start_x, top - drag_->start_y) < 1)
        return;
      drag_->moved = true;
    }
    const double x = left + drag_->dx - wheel_size_ / 2;
    const double y = top + drag_->dy - wheel_size_ / 2;
    const double distance = std::hypot(x, y);
    const double hue = distance < InnerRadius()
                           ? HandleHue(drag_->index)
                           : std::atan2(y, x) / kTurn + .25;
    MoveHandle(
        drag_->index, hue,
        (RadiusForWheel() - distance) / (RadiusForWheel() - InnerRadius()));
  }

  // A captured mouse in a separate popup can deliver only press and
  // release. Follow its physical displacement while the same capture is
  // held. Touch and pen continue to use routed pointer coordinates.
  void TrackMouse(double x, double y) {
    POINT origin{};
    const auto root = wheel_input_.XamlRoot();
    if (!root || !GetCursorPos(&origin))
      return;
    if (!mouse_timer_) {
      mouse_timer_ = wheel_input_.DispatcherQueue().CreateTimer();
      mouse_timer_.Interval(std::chrono::milliseconds(16));
      mouse_tick_ = mouse_timer_.Tick(
          auto_revoke,
          [this, life = std::weak_ptr<int>(timer_lifetime_)](auto&&, auto&&) {
            if (!life.expired() && drag_ && drag_->mouse)
              SampleMouse();
          });
    }
    drag_->mouse = MouseTrack{origin, origin, x, y, root.RasterizationScale()};
    mouse_timer_.Start();
  }

  void SampleMouse() {
    bool captured = false;
    if (const auto captures = wheel_input_.PointerCaptures()) {
      for (const auto& pointer : captures)
        captured |= pointer.PointerId() == drag_->pointer;
    }
    if (!captured || !open_ || !wheel_input_.IsLoaded()) {
      EndDrag();
      return;
    }
    auto& mouse = *drag_->mouse;
    if (!(GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON
                                                           : VK_LBUTTON) &
          0x8000)) {
      // Give a queued PointerReleased its final position first.
      if (++mouse.released_ticks >= 2) {
        EndDrag();
      }
      return;
    }
    mouse.released_ticks = 0;
    POINT point{};
    if (!GetCursorPos(&point) ||
        (mouse.last.x == point.x && mouse.last.y == point.y))
      return;
    mouse.last = point;
    MoveDrag(mouse.x + (point.x - mouse.origin.x) / mouse.scale,
             mouse.y + (point.y - mouse.origin.y) / mouse.scale);
  }

  void EnsureWheelImage() {
    if (ring_.Source() || high_contrast_)
      return;
    try {
      DrawWheelImage();
    } catch (const hresult_error&) {
      // The handles, channel sliders and text field work without a ring.
      ring_.Source(nullptr);
    }
  }

  void DrawWheelImage() {
    // Rasterize the two rings once. Only the handles and preview brushes
    // move while dragging, with the same polar coordinates as SpaceGradient.
    constexpr int size = 648;
    Imaging::WriteableBitmap bitmap(size, size);
    auto* out = bitmap.PixelBuffer().data();
    for (int j = 0; j < size; ++j) {
      for (int i = 0; i < size; ++i) {
        const double x = (i + .5) / 2 - 162, y = (j + .5) / 2 - 162;
        const double radius = std::hypot(x, y);
        const double hue = WrapHue(std::atan2(y, x) / kTurn + .25);
        const bool inner = radius < 100;
        const double distance =
            std::abs(radius - (inner ? 143.0 * 25 / 59 : 143.0));
        const double alpha = inner
                                 ? (std::fmod(hue * 54, 1.0) < .31 ? .24 : 0) *
                                       std::clamp(.75 - distance, 0., 1.)
                                 : .78 * std::clamp(1.35 - distance, 0., 1.);
        const auto rgb = SpaceHue(hue, inner ? 0 : .8, inner ? .58 : .94);
        *out++ = static_cast<uint8_t>(rgb.B * alpha);
        *out++ = static_cast<uint8_t>(rgb.G * alpha);
        *out++ = static_cast<uint8_t>(rgb.R * alpha);
        *out++ = Byte(alpha);
      }
    }
    ring_.Source(bitmap);
  }

  void BuildWheel() {
    const auto life = std::weak_ptr<int>(timer_lifetime_);
    ring_.Stretch(Stretch::Fill);
    ring_.HorizontalAlignment(HorizontalAlignment::Center);
    ring_.VerticalAlignment(VerticalAlignment::Center);
    ring_.IsHitTestVisible(false);
    wheel_.Children().Append(ring_);
    wheel_.Children().Append(handles_);
    for (size_t i = 0; i < dots_.size(); ++i) {
      auto button = Choice(i == 0   ? L"Primary Color"
                           : i == 1 ? L"Complementary Color"
                                    : L"Bottom Color");
      button.Width(32);
      button.Padding({});
      auto& dot = dots_[i];
      dot.Width(i == 0 ? 27 : 17);
      dot.Height(dot.Width());
      dot.CornerRadius(Radius(15));
      dot.BorderThickness({2, 2, 2, 2});
      dot.BorderBrush(Brush({255, 255, 255, 255}));
      button.Content(dot);
      button.PreviewKeyDown(
          [this, life, i](auto&&, const Input::KeyRoutedEventArgs& e) {
            using Key = Windows::System::VirtualKey;
            if (life.expired() || !open_ || composing_ || drag_ || quit_key_)
              return;
            auto hue = HandleHue(i), sat = CurrentWheel().saturation;
            if (e.Key() == Key::Right || e.Key() == Key::Left)
              hue += e.Key() == Key::Right ? 1. / 72 : -1. / 72;
            else if (i == 0 && (e.Key() == Key::Up || e.Key() == Key::Down))
              sat += e.Key() == Key::Up ? .05 : -.05;
            else
              return;
            MoveHandle(i, hue, sat);
            e.Handled(true);
          });
      handles_.Children().Append(button);
      handles_buttons_[i] = button;
    }
    wheel_input_.Background(style_.clear());
    wheel_input_.ManipulationMode(Input::ManipulationModes::None);
    wheel_input_.PointerPressed(
        [this, life](auto&&, const Input::PointerRoutedEventArgs& e) {
          if (life.expired() || !open_ || composing_ || committing_ ||
              quit_key_ || drag_)
            return;
          const auto current = e.GetCurrentPoint(wheel_input_);
          if (!current.Properties().IsLeftButtonPressed())
            return;
          const auto p = current.Position();
          for (size_t i = 0; i < dots_.size(); ++i) {
            auto button = handles_buttons_[i];
            if (button.Visibility() != Visibility::Visible ||
                !button.IsTabStop())
              continue;
            const double dx = Canvas::GetLeft(button) + 16 - p.X;
            const double dy = Canvas::GetTop(button) + 16 - p.Y;
            if (std::hypot(dx, dy) <= 17 &&
                wheel_input_.CapturePointer(e.Pointer())) {
              drag_ = Drag{
                  i, e.Pointer().PointerId(), dx, dy, p.X, p.Y, std::nullopt};
              StopTimer();
              if (e.Pointer().PointerDeviceType() ==
                  Microsoft::UI::Input::PointerDeviceType::Mouse)
                TrackMouse(p.X, p.Y);
              e.Handled(true);
              break;
            }
          }
        });
    // Observe the captured stream even when a popup or scroll presenter
    // already handled a routed move. End only the pointer that started it.
    wheel_input_.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(Input::PointerEventHandler(
            [this, life](auto&&, const Input::PointerRoutedEventArgs& e) {
              if (life.expired())
                return;
              if (drag_ && drag_->mouse &&
                  drag_->pointer == e.Pointer().PointerId())
                e.Handled(true);
              else
                DragColor(e);
            })),
        true);
    for (auto event :
         {UIElement::PointerReleasedEvent(), UIElement::PointerCanceledEvent(),
          UIElement::PointerCaptureLostEvent()}) {
      const bool release = event == UIElement::PointerReleasedEvent();
      wheel_input_.AddHandler(
          event,
          box_value(Input::PointerEventHandler(
              [this, life, release](auto&&,
                                    const Input::PointerRoutedEventArgs& e) {
                if (life.expired() || !drag_ ||
                    drag_->pointer != e.Pointer().PointerId())
                  return;
                if (release)
                  DragColor(e);
                EndDrag();
              })),
          true);
    }
    wheel_.Children().Append(wheel_input_);
    gradient_ = Choice(L"Gradient");
    gradient_.Content(box_value(L"Gradient"));
    gradient_.HorizontalAlignment(HorizontalAlignment::Left);
    gradient_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && open_ && !quit_key_)
        SelectGradient(last_gradient_);
    });
    wheel_.CornerRadius(Radius(12));
    wheel_.Background(style_.row_hover());
    wheel_.HorizontalAlignment(HorizontalAlignment::Center);
    sample_.Opacity(.42);
    sample_.IsHitTestVisible(false);
    sample_background_.Attach(sample_);
    wheel_.Children().InsertAt(0, sample_);
    theme_.Children().Append(wheel_);
    SizeWheel();
  }

  void SizeWheel() {
    const double width = std::isfinite(panel_.Width()) ? panel_.Width() : 354.;
    wheel_size_ = std::clamp(std::min(width - 30, height_ - 317), 204., 324.);
    wheel_.Width(wheel_size_);
    wheel_.Height(wheel_size_);
    // The raster has a 143-unit radius in a 324-unit square. Scale only the
    // artwork so both rings keep the fixed 19 DIP handle clearance.
    const double image_size = RadiusForWheel() * 324 / 143;
    ring_.Width(image_size);
    ring_.Height(image_size);
    DrawHandles();
  }

  void DrawHandles() {
    const auto color = CurrentWheel();
    ring_.Opacity(high_contrast_ ? 0 : color.count > 1 ? .83 : .54);
    gradient_.IsEnabled(resolve_gradient_ != nullptr);
    Select(gradient_, color.count > 1, style_);
    for (size_t i = 0; i < dots_.size(); ++i) {
      auto button = handles_buttons_[i];
      button.Visibility(int(i) < color.count ? Visibility::Visible
                                             : Visibility::Collapsed);
      button.IsTabStop(resolve_gradient_ && (i == 0 || color.count == 3));
      const double hue = HandleHue(i);
      const double a = hue * kTurn;
      const double r = RadiusForWheel() -
                       color.saturation * (RadiusForWheel() - InnerRadius());
      Canvas::SetLeft(button, wheel_size_ / 2 + std::sin(a) * r - 16);
      Canvas::SetTop(button, wheel_size_ / 2 - std::cos(a) * r - 16);
      dots_[i].BorderBrush(high_contrast_ ? style_.primary()
                                          : Brush({255, 255, 255, 255}));
      dots_[i].Background(
          Brush(SpaceHue(hue, color.saturation, color.brightness)));
      Automation::AutomationProperties::SetHelpText(
          button,
          i == 0 ? L"Drag around for hue and inward for saturation. Use Left "
                   L"and Right for hue, Up and Down for saturation."
          : color.count == 2
              ? L"Stays opposite the primary color."
              : L"Drag around or use Left and Right to adjust color spacing.");
      Automation::AutomationProperties::SetItemStatus(
          button, to_hstring(int(std::round(hue * 360)) % 360) + L"°, " +
                      Percent(color.saturation));
    }
  }

  static hstring Percent(double v) {
    return to_hstring(int(std::round(100 * v))) + L"%";
  }

  void ChangeOpacityOverride() {
    if (updating_ || !open_ || quit_key_)
      return;
    const auto checked = custom_opacity_.IsChecked();
    if (checked && checked.Value()) {
      ChangeTexture(false);
      return;
    }
    auto& v = draft_.values;
    v.opacity = -1;
    v.effective_opacity = pinned_owner_ && !received_inherited_opacity_
                              ? saved_->values.effective_opacity
                              : inherited_opacity_;
    updating_ = true;
    opacity_.Value(v.effective_opacity * 100);
    updating_ = false;
    UpdatePercentages();
    PreviewTheme();
  }

  void ChangeTexture(bool grain) {
    if (updating_ || !open_ || quit_key_)
      return;
    auto& v = draft_.values;
    if (grain)
      v.effective_grain = v.grain = grain_.Value() / 100;
    else {
      v.effective_opacity = v.opacity = opacity_.Value() / 100;
      updating_ = true;
      custom_opacity_.IsChecked(true);
      updating_ = false;
    }
    UpdatePercentages();
    PreviewTheme();
  }

  void UpdatePercentages() {
    DrawWave();
    opacity_label_.Text(Percent(draft_.values.effective_opacity));
    grain_label_.Text(Percent(draft_.values.effective_grain));
  }

  void DrawWave() {
    if (!opacity_)
      return;
    const bool native =
        high_contrast_ || opacity_.FocusState() == FocusState::Keyboard;
    opacity_.Opacity(native ? 1 : .02);
    wave_.Visibility(native ? Visibility::Collapsed : Visibility::Visible);
    if (native || wave_.ActualWidth() < 28)
      return;
    if (!wave_line_) {
      wave_line_ = Shapes::Polyline();
      wave_line_.Stroke(style_.secondary());
      wave_line_.StrokeThickness(1.6);
      wave_.Children().Append(wave_line_);
      wave_thumb_.Width(8);
      wave_thumb_.Height(18);
      wave_thumb_.CornerRadius(Radius(4));
      wave_thumb_.Background(style_.primary());
      wave_.Children().Append(wave_thumb_);
    }
    const double w = wave_.ActualWidth() - 20;
    const double y = wave_.ActualHeight() / 2;
    const double v = opacity_.Value() / 100;
    PointCollection points;
    for (int i = 0; i <= 80; ++i) {
      const double x = i / 80.;
      points.Append(
          {float(10 + x * w), float(y + std::sin(x * 5 * kTurn) * 6 * v)});
    }
    wave_line_.Points(points);
    Canvas::SetLeft(wave_thumb_, 6 + v * w);
    Canvas::SetTop(wave_thumb_, y - 9);
  }
  void UpdateSwatches() {
    for (size_t index = 0; index < kTints.size(); ++index) {
      const auto color = ParseSpaceTint(kTints[index].value);
      tint_buttons_[index].Content(Swatch(
          kTints[index].name, color ? Brush(*color) : style_.row_hover()));
    }
    for (size_t index = 0; index < kGradients.size(); ++index) {
      const auto preset = kGradients[index];
      WheelColor color{preset.hue, .70, .98, 1.0 / 3, preset.count};
      const bool available = ResolveWheel(color);
      gradient_buttons_[index].IsEnabled(available);
      if (!available) {
        gradient_buttons_[index].Content(box_value(preset.name));
        continue;
      }
      auto swatch = Swatch(preset.name,
                           GradientBrush(color.hue, color.second, color.third,
                                         color.saturation, color.count));
      if (auto border = swatch.try_as<Border>()) {
        border.Width(29);
        border.Height(23);
        border.CornerRadius(Radius(6));
        StackPanel marker;
        marker.Orientation(Orientation::Horizontal);
        marker.Spacing(3);
        marker.Padding({4, 3, 4, 3});
        marker.Background(Brush({255, 0, 0, 0}, .32));
        marker.CornerRadius(Radius(5));
        marker.HorizontalAlignment(HorizontalAlignment::Center);
        marker.VerticalAlignment(VerticalAlignment::Center);
        for (int i = 0; i < preset.count; ++i) {
          Border dot;
          dot.Width(2);
          dot.Height(2);
          dot.CornerRadius(Radius(1));
          dot.Background(Brush({255, 255, 255, 255}));
          marker.Children().Append(dot);
        }
        border.Child(marker);
      }
      gradient_buttons_[index].Padding({});
      gradient_buttons_[index].Content(swatch);
    }
    RefreshSelections();
  }

  FrameworkElement Swatch(const wchar_t* name,
                          const Media::Brush& brush) const {
    if (high_contrast_) {
      auto label = Label(name, 9);
      label.TextTrimming(TextTrimming::CharacterEllipsis);
      return label;
    }
    Border sample;
    sample.Width(18);
    sample.Height(18);
    sample.CornerRadius(Radius(9));
    sample.BorderThickness({1, 1, 1, 1});
    sample.BorderBrush(style_.divider());
    sample.Background(brush);
    return sample;
  }

  void ShowError(const wchar_t* text, bool allow_retry = false) {
    message_.Text(text);
    message_.Visibility(*text ? Visibility::Visible : Visibility::Collapsed);
    error_actions_.Visibility(allow_retry ? Visibility::Visible
                                          : Visibility::Collapsed);
  }

  void UpdateAutosaveError() {
    if (save_failed_) {
      ShowError(L"The Space could not be saved.", true);
    } else if (InvalidTintInput()) {
      ShowError(
          L"Enter a color in #RRGGBB format. The last valid color is kept.");
    } else {
      ShowError(L"");
    }
  }

  void PreviewTheme() {
    DraftChanged();
    if (autosave()) {
      UpdateAutosaveError();
    } else if (!ValidTint()) {
      ShowError(L"Enter a color in #RRGGBB format.");
      return;
    } else {
      ShowError(L"");
    }
    RefreshSelections();
    preview_(draft_.Display());
  }

  bool ValidTint() const {
    return draft_.tint.empty() || ParseSpaceTint(draft_.tint).has_value();
  }

  bool InvalidTintInput() const {
    const auto text = tint_.Text();
    return !text.empty() && !ParseSpaceTint(text);
  }

  bool CollectName() {
    const auto text = name_.Text();
    if (text == draft_.name)
      return false;
    draft_.name = text;
    return true;
  }

  static hstring IconValue(const IconPicker& picker,
                           const FirstIconLength& first_icon_length) {
    auto symbol = std::wstring(picker.Value());
    if (!symbol.empty() && !IconPreset(symbol) && first_icon_length &&
        symbol.find(L'\0') == std::wstring::npos) {
      const auto count = first_icon_length(symbol.c_str());
      if (count && count < symbol.size())
        symbol.resize(count);
    }
    return hstring(symbol);
  }

  std::wstring CurrentSymbol() const {
    // An imported custom symbol can contain more than one character.
    if (icon_picker_->Value() == draft_.symbol)
      return draft_.symbol;
    const auto value = IconValue(*icon_picker_, first_icon_length_);
    return value.empty() ? L"circle.fill" : std::wstring(value);
  }

  bool CollectSymbol() {
    auto symbol = CurrentSymbol();
    if (icon_picker_->Value() != symbol)
      icon_picker_->Set(symbol);
    if (draft_.symbol == symbol)
      return false;
    draft_.symbol = std::move(symbol);
    return true;
  }

  bool CollectTint() {
    const auto text = tint_.Text();
    if (text == draft_.tint ||
        (autosave() && !text.empty() && !ParseSpaceTint(text)))
      return false;
    draft_.tint = text;
    draft_.values.gradient_count = 0;
    remove_color_.IsEnabled(false);
    add_color_.IsEnabled(resolve_gradient_ != nullptr);
    return true;
  }

  bool CollectText() {
    const bool name_changed = CollectName();
    const bool symbol_changed = CollectSymbol();
    const bool tint_changed = CollectTint();
    if (symbol_changed)
      RefreshIdentity();
    return name_changed || symbol_changed || tint_changed;
  }

  void Save() {
    if (composing_)
      return;
    CollectText();
    if (draft_.name.find_first_not_of(L" \t\r\n") == std::wstring::npos)
      draft_.name = saved_->name;
    if (!ValidTint()) {
      ShowError(L"Enter a color in #RRGGBB format.");
      SetSection(true);
      tint_.Focus(FocusState::Programmatic);
      return;
    }
    if (commit_(draft_.Display()))
      Close();
    else
      ShowError(L"The Space could not be saved.");
  }

  void WatchComposition(const TextBox& field) {
    field.TextCompositionStarted([this](auto&&, auto&&) {
      if ((autosave() || first_icon_length_) && open_) {
        composing_ = true;
        StopTimer();
      }
    });
    field.TextCompositionEnded([this](auto&&, auto&&) {
      if (!open_ || !composing_)
        return;
      composing_ = false;
      if (CollectText() || dirty_)
        PreviewTheme();
      else
        UpdateAutosaveError();
    });
  }

  void StopTimer() {
    if (autosave())
      save_timer_.Stop();
  }

  void DraftChanged() {
    if (quit_key_) {
      dirty_ = true;
      StopTimer();
      return;
    }
    if (!autosave() || !open_ || updating_ || committing_)
      return;
    dirty_ = true;
    if (composing_ || drag_)
      return;
    constexpr auto delay = std::chrono::milliseconds(160);
    save_timer_.Stop();
    save_at_ = std::chrono::steady_clock::now() + delay;
    save_timer_.Interval(delay);
    save_timer_.Start();
  }

  bool Flush() {
    if (quit_key_)
      return false;
    if (!open_ && !dirty_)
      return true;
    if (composing_ || committing_)
      return false;
    if (open_ && CollectText())
      dirty_ = true;
    if (!dirty_)
      return true;
    const auto submitted = draft_;
    committing_ = true;
    const bool saved = commit_(submitted.Display());
    committing_ = false;
    save_failed_ = !saved;
    UpdateAutosaveError();
    if (!saved)
      return false;
    dirty_ = false;
    if (open_ && saved_ && saved_->id == draft_.id) {
      if (pinned_owner_ && draft_.values.opacity < 0) {
        draft_.values.effective_opacity = saved_->values.effective_opacity;
        updating_ = true;
        opacity_.Value(draft_.values.effective_opacity * 100);
        updating_ = false;
      }
      if (draft_.values.grain < 0) {
        draft_.values.effective_grain = saved_->values.effective_grain;
        updating_ = true;
        grain_.Value(draft_.values.effective_grain * 100);
        updating_ = false;
      }
      UpdatePercentages();
      sample_background_.PreviewSample(draft_.Display());
      preview_(saved_->Display());
    }
    return true;
  }

  bool Floating() const { return popup_ && scrim_.visible(); }

  void UseInline() {
    popup_opened_.revoke();
    popup_.IsOpen(false);
    popup_.Child(nullptr);
    scrim_.Close();
    if (overlay_.Children().Size() == 1)
      overlay_.Children().Append(panel_);
    Place();
  }

  void Place() {
    constexpr double kBottom = 14;
    const double preferred = sidebar_ > 0 ? sidebar_ + 14 : 12;
    const double inset =
        std::min(preferred, std::max(12.0, width_ - panel_.Width() - 12));
    panel_.HorizontalAlignment(left_ ? HorizontalAlignment::Left
                                     : HorizontalAlignment::Right);
    if (Floating()) {
      panel_.Margin({});
      popup_.HorizontalOffset(left_ ? inset : width_ - inset - panel_.Width());
      popup_.VerticalOffset(
          std::max(0.0, height_ - panel_.ActualHeight() - kBottom));
      scrim_.Place();
    } else {
      panel_.Margin(left_ ? Thickness{inset, 0, 0, kBottom}
                          : Thickness{0, 0, inset, kBottom});
    }
  }

  PreparedCloseKey quit_key_;
  Visibility quit_overlay_visible_ = Visibility::Collapsed;
  bool quit_popup_visible_ = false;
  const SidebarStyle& style_;
  Commit commit_;
  Preview preview_;
  VisibilityChanged visibility_changed_;
  FirstIconLength first_icon_length_;
  CommandScrim scrim_;
  Popup popup_{nullptr};
  Grid overlay_;
  Border inline_scrim_, panel_, icon_preview_;
  Grid sample_;
  BrowserBackground sample_background_;
  ScrollViewer scroll_;
  TranslateTransform section_offset_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard section_motion_{nullptr};
  StackPanel identity_, theme_;
  StackPanel manual_actions_, error_actions_;
  TextBlock message_;
  Button identity_button_{nullptr}, theme_button_{nullptr};
  Button remove_color_{nullptr}, add_color_{nullptr};
  std::shared_ptr<IconPicker> icon_picker_;
  std::array<Button, kTints.size()> tint_buttons_;
  std::array<Button, kGradients.size()> gradient_buttons_;
  std::array<Button, 3> appearance_buttons_;
  TextBox name_{nullptr}, tint_{nullptr};
  Slider opacity_{nullptr}, grain_{nullptr};
  TextBlock opacity_label_, grain_label_;
  Border wheel_input_, wave_thumb_;
  StackPanel channels_;
  Button custom_color_{nullptr};
  std::array<Slider, 3> rgb_;
  std::array<TextBlock, 3> channel_values_;
  Grid wheel_;
  Canvas handles_, wave_;
  Shapes::Polyline wave_line_{nullptr};
  Controls::Image ring_;
  Button gradient_{nullptr};
  std::array<Button, 3> handles_buttons_;
  std::array<Border, 3> dots_;
  struct MouseTrack {
    POINT origin, last;
    double x, y, scale;
    int released_ticks = 0;
  };
  struct Drag {
    size_t index;
    uint32_t pointer;
    double dx, dy, start_x, start_y;
    std::optional<MouseTrack> mouse;
    bool moved = false;
  };
  Microsoft::UI::Dispatching::DispatcherQueueTimer mouse_timer_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer::Tick_revoker mouse_tick_;
  std::optional<Drag> drag_;
  decltype(&aven_core_space_gradient_resolve) resolve_gradient_ =
      GradientResolver();
  WheelColor last_gradient_;
  double wheel_size_ = 324;
  CheckBox custom_opacity_;
  weak_ref<Button> anchor_;
  HWND pinned_owner_ = nullptr;
  std::function<bool()> owns_pinned_focus_;
  Popup::Opened_revoker popup_opened_;
  std::shared_ptr<int> open_lifetime_;
  std::shared_ptr<int> timer_lifetime_ = std::make_shared<int>(0);
  Microsoft::UI::Dispatching::DispatcherQueueTimer save_timer_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer::Tick_revoker save_tick_;
  std::chrono::steady_clock::time_point save_at_;
  std::optional<Draft> saved_;
  Draft draft_;
  double width_ = 0, height_ = 0, sidebar_ = 0;
  double inherited_opacity_ = appearance::kDefaultBackgroundOpacity;
  bool received_inherited_opacity_ = false;
  bool left_ = true;
  bool open_ = false;
  bool dirty_ = false;
  bool save_failed_ = false;
  bool composing_ = false;
  bool committing_ = false;
  bool updating_ = false;
  bool high_contrast_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPACE_EDITOR_H_
