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
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Windows.System.h>

#include "BrowserBackground.h"
#include "CommandScrim.h"
#include "IconPicker.h"
#include "../../desktop/chromium/prepared_close.h"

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
          if (lifetime.expired() || !open_ || !dirty_ || composing_)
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
    scroll_.MaxHeight(std::max(60.0, height_ - 153));
    Place();
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme requested) {
    using Windows::UI::ViewManagement::AccessibilitySettings;
    const bool high_contrast = AccessibilitySettings().HighContrast();
    panel_.RequestedTheme(high_contrast ? ElementTheme::Default : requested);
    panel_.Background(Brush(surface));
    if (high_contrast_ != high_contrast) {
      high_contrast_ = high_contrast;
      UpdateSwatches();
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
    if (!retrying)
      draft_ = *saved_;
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
    Flush();
    Hide(false);
  }

 private:
  friend class SpacesManager;
  void Hide(bool restore_focus, bool notify = true) {
    if (!open_)
      return;
    open_ = false;
    StopSectionMotion();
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
    range.Header(box_value(title));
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
    theme_.Spacing(8);
    auto appearance = Tiles(3, 3);
    constexpr std::array labels{L"Auto", L"Light", L"Dark"};
    for (size_t index = 0; index < labels.size(); ++index) {
      auto button = Choice(labels[index]);
      button.Content(box_value(labels[index]));
      button.Click([this, index](auto&&, auto&&) {
        draft_.values.appearance = static_cast<SpaceAppearance>(index);
        Refresh();
        PreviewTheme();
      });
      Tile(appearance, button, index, 3);
      appearance_buttons_[index] = button;
    }
    theme_.Children().Append(appearance);

    sample_.Height(58);
    sample_.CornerRadius(Radius(10));
    sample_.BorderBrush(style_.divider());
    sample_.BorderThickness({1, 1, 1, 1});
    theme_.Children().Append(sample_);
    theme_.Children().Append(Label(L"Solid Colors"));
    auto tints = Tiles(static_cast<int>(kTints.size()), 7);
    for (size_t index = 0; index < kTints.size(); ++index) {
      auto button = Choice(kTints[index].name);
      button.Click([this, index](auto&&, auto&&) {
        draft_.tint = kTints[index].value;
        draft_.values.gradient_count = 0;
        Refresh(true);
        PreviewTheme();
      });
      Tile(tints, button, index, 7);
      tint_buttons_[index] = button;
    }
    theme_.Children().Append(tints);
    tint_ = Field(L"Custom Solid Color");
    WatchComposition(tint_);
    tint_.PlaceholderText(L"#RRGGBB");
    tint_.TextChanged([this](auto&&, auto&&) {
      if (!open_ || updating_ || composing_)
        return;
      if (CollectTint())
        PreviewTheme();
      else if (autosave())
        UpdateAutosaveError();
    });
    theme_.Children().Append(tint_);

    theme_.Children().Append(Label(L"Gradients"));
    auto gradients = Tiles(static_cast<int>(kGradients.size()), 8);
    for (size_t index = 0; index < kGradients.size(); ++index) {
      const auto preset = kGradients[index];
      auto button = Choice(preset.name);
      Automation::AutomationProperties::SetHelpText(
          button,
          preset.count == 2 ? L"Two-color gradient" : L"Three-color gradient");
      button.Click([this, preset](auto&&, auto&&) {
        SetGradient(preset.hue, 1.0 / 3, 0.70, preset.count);
        Refresh(true);
        PreviewTheme();
      });
      Tile(gradients, button, index, 8);
      gradient_buttons_[index] = button;
    }
    theme_.Children().Append(gradients);
    StackPanel colors;
    colors.Orientation(Orientation::Horizontal);
    colors.Spacing(8);
    remove_color_ = Choice(L"Remove Color");
    remove_color_.Width(32);
    remove_color_.Content(box_value(L"−"));
    remove_color_.Click([this](auto&&, auto&&) { ChangeColorCount(-1); });
    add_color_ = Choice(L"Add Color");
    add_color_.Width(32);
    add_color_.Content(box_value(L"+"));
    add_color_.Click([this](auto&&, auto&&) { ChangeColorCount(1); });
    colors.Children().Append(remove_color_);
    colors.Children().Append(add_color_);
    theme_.Children().Append(colors);
    hue_ = Range(L"Hue", 0, 359);
    spread_ = Range(L"Color spread", 10, 36);
    saturation_ = Range(L"Saturation", 0, 100);
    auto change_gradient = [this](auto&&, auto&&) {
      if (updating_)
        return;
      SetGradient(hue_.Value() / 360, spread_.Value() / 100,
                  saturation_.Value() / 100, draft_.values.gradient_count);
      RefreshSelections();
      PreviewTheme();
    };
    hue_.ValueChanged(change_gradient);
    spread_.ValueChanged(change_gradient);
    saturation_.ValueChanged(change_gradient);
    theme_.Children().Append(hue_);
    theme_.Children().Append(spread_);
    theme_.Children().Append(saturation_);
    custom_opacity_.Content(box_value(L"Custom opacity"));
    custom_opacity_.Checked([this](auto&&, auto&&) { ChangeOpacity(); });
    custom_opacity_.Unchecked([this](auto&&, auto&&) { ChangeOpacity(); });
    opacity_ = Range(L"Background opacity", 0, 100);
    opacity_.ValueChanged([this](auto&&, auto&&) { ChangeOpacity(); });
    theme_.Children().Append(custom_opacity_);
    theme_.Children().Append(opacity_);
    UpdateSwatches();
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
    const auto tint = ParseSpaceTint(draft_.tint);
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
    if (high_contrast_) {
      sample_.Background(style_.row_hover());
    } else if (draft_.values.gradient_count > 1) {
      sample_.Background(GradientBrush(
          draft_.values.hue, draft_.values.second_hue, draft_.values.third_hue,
          draft_.values.saturation, draft_.values.gradient_count));
    } else {
      sample_.Background(tint ? Brush(*tint) : style_.row_hover());
    }
  }

  void Refresh(bool reset_tint = false) {
    updating_ = true;
    if (reset_tint || !autosave() || !InvalidTintInput())
      tint_.Text(draft_.tint);
    const int count = draft_.values.gradient_count;
    remove_color_.IsEnabled(count > 1);
    add_color_.IsEnabled(count < 3);
    hue_.Visibility(count > 1 ? Visibility::Visible : Visibility::Collapsed);
    saturation_.Visibility(hue_.Visibility());
    spread_.Visibility(count == 3 ? Visibility::Visible
                                  : Visibility::Collapsed);
    if (count > 1) {
      hue_.Value(draft_.values.hue * 360);
      spread_.Value(draft_.values.spread * 100);
      saturation_.Value(draft_.values.saturation * 100);
    }
    custom_opacity_.IsChecked(draft_.values.opacity >= 0);
    opacity_.Value(draft_.values.effective_opacity * 100);
    opacity_.IsEnabled(draft_.values.opacity >= 0);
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

  void SetGradient(double hue, double spread, double saturation, int count) {
    draft_.tint.clear();
    draft_.values.gradient_count = count;
    draft_.values.hue = hue;
    draft_.values.spread = spread;
    draft_.values.saturation = saturation;
    draft_.values.second_hue =
        WrapHue(hue + 0.5 - (count == 3 ? spread / 2 : 0));
    draft_.values.third_hue = count == 3 ? WrapHue(hue + 0.5 + spread / 2) : 0;
  }

  void ChangeColorCount(int change) {
    auto& values = draft_.values;
    if (values.gradient_count == 0) {
      SetGradient(0.61, 1.0 / 3, 0.70, 2);
    } else if (values.gradient_count + change == 1) {
      const auto solid = SpaceHue(values.hue, values.saturation, 0.98);
      constexpr wchar_t digits[] = L"0123456789ABCDEF";
      draft_.tint = L"#";
      for (const auto byte : {solid.R, solid.G, solid.B}) {
        draft_.tint += digits[byte >> 4];
        draft_.tint += digits[byte & 0x0f];
      }
      values.gradient_count = 0;
    } else {
      SetGradient(values.hue, values.spread, values.saturation,
                  values.gradient_count + change);
    }
    Refresh(true);
    PreviewTheme();
  }

  void ChangeOpacity() {
    if (updating_)
      return;
    const auto checked = custom_opacity_.IsChecked();
    const bool custom = checked && checked.Value();
    opacity_.IsEnabled(custom);
    draft_.values.opacity = custom ? opacity_.Value() / 100 : -1;
    const double inherited = pinned_owner_ && !received_inherited_opacity_
                                 ? saved_->values.effective_opacity
                                 : inherited_opacity_;
    draft_.values.effective_opacity =
        custom ? draft_.values.opacity : inherited;
    PreviewTheme();
  }

  void UpdateSwatches() {
    for (size_t index = 0; index < kTints.size(); ++index) {
      const auto color = ParseSpaceTint(kTints[index].value);
      tint_buttons_[index].Content(Swatch(
          kTints[index].name, color ? Brush(*color) : style_.row_hover()));
    }
    for (size_t index = 0; index < kGradients.size(); ++index) {
      const auto preset = kGradients[index];
      const double separation = preset.count == 3 ? 1.0 / 6 : 0;
      gradient_buttons_[index].Content(Swatch(
          preset.name,
          GradientBrush(preset.hue, WrapHue(preset.hue + 0.5 - separation),
                        WrapHue(preset.hue + 0.5 + separation), 0.70,
                        preset.count)));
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
    sample.Width(21);
    sample.Height(18);
    sample.CornerRadius(Radius(5));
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
    if (composing_)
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
  Border inline_scrim_, panel_, icon_preview_, sample_;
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
  Slider hue_{nullptr}, spread_{nullptr}, saturation_{nullptr},
      opacity_{nullptr};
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
