#ifndef AVEN_WINDOWS_WINUI_SPACE_PICKER_H_
#define AVEN_WINDOWS_WINUI_SPACE_PICKER_H_

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "../chromium/space_picker_bridge.h"
#include "CommandScrim.h"
#include "SidebarStyle.h"
#include "SpaceEditor.h"

namespace aven::winui {

class SpacePicker {
 public:
  using SpaceSettings = std::function<
      MenuFlyout(const Button&, const std::string&, std::function<bool()>)>;

  explicit SpacePicker(const SidebarStyle& style, HWND owner = nullptr)
      : style_(style),
        button_(style.MakeButton(L"Switch Space")),
        page_shield_(owner, this, [](void* context) {
          static_cast<SpacePicker*>(context)->RetireSpaceSettingsMenu();
        }) {
    button_.Margin({12, 0, 12, 8});
    button_.Height(36);
    button_.HorizontalAlignment(HorizontalAlignment::Stretch);
    button_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button_.Background(style.result());
    text_.TextTrimming(TextTrimming::CharacterEllipsis);
    text_.VerticalAlignment(VerticalAlignment::Center);
    label_.ColumnSpacing(8);
    ColumnDefinition icon_column;
    icon_column.Width({16, GridUnitType::Pixel});
    label_.ColumnDefinitions().Append(icon_column);
    label_.ColumnDefinitions().Append(ColumnDefinition());
    Grid::SetColumn(text_, 1);
    label_.Children().Append(text_);
    button_.Content(label_);
    button_.Visibility(Visibility::Collapsed);
    space_list_.Orientation(Orientation::Horizontal);
    space_list_.Spacing(8);
    space_list_.VerticalAlignment(VerticalAlignment::Center);
    Grid content;
    space_list_.HorizontalAlignment(HorizontalAlignment::Center);
    content.Children().Append(space_list_);
    strip_.Content(content);
    // Use at least the viewport width so shorter rows can center.
    strip_.SizeChanged([content = make_weak(content)](
                           auto&&, const SizeChangedEventArgs& args) {
      if (auto grid = content.get())
        grid.MinWidth(args.NewSize().Width);
    });
    strip_.HorizontalScrollMode(ScrollMode::Enabled);
    strip_.HorizontalScrollBarVisibility(ScrollBarVisibility::Hidden);
    strip_.VerticalScrollMode(ScrollMode::Disabled);
    strip_.VerticalScrollBarVisibility(ScrollBarVisibility::Disabled);
    strip_.IsTabStop(false);
    Name(strip_, L"Spaces");
    const auto lifetime = std::weak_ptr<int>(strip_lifetime_);
    const auto measure = [this, lifetime](auto&&, auto&&) {
      if (!lifetime.expired()) {
        reveal_pending_ = true;
        animate_reveal_ = false;
      }
    };
    strip_.Loaded([this, lifetime](auto&&, auto&&) {
      if (!lifetime.expired()) {
        reveal_pending_ = true;
        animate_reveal_ = false;
        RefreshStrip(true);
      }
    });
    strip_.SizeChanged(measure);
    space_list_.SizeChanged(measure);
    strip_.LayoutUpdated([this, lifetime](auto&&, auto&&) {
      if (!lifetime.expired() && reveal_pending_)
        RefreshStrip(true);
    });
    // Manual input takes ownership of scrolling. A late ViewChanged from an
    // interrupted shortcut must not retire a newer destination.
    const auto interrupt =
        Input::PointerEventHandler([this, lifetime](auto&&, auto&&) {
          if (lifetime.expired())
            return;
          reveal_pending_ = false;
          animate_reveal_ = false;
          animated_target_.reset();
        });
    strip_.AddHandler(UIElement::PointerPressedEvent(), box_value(interrupt),
                      true);
    strip_.AddHandler(UIElement::PointerWheelChangedEvent(),
                      box_value(interrupt), true);
    const auto refresh = [this, lifetime](auto&&, auto&&) {
      if (!lifetime.expired())
        RefreshStrip(false);
    };
    strip_.ViewChanged(
        [this, lifetime](auto&&, const ScrollViewerViewChangedEventArgs& args) {
          if (lifetime.expired())
            return;
          if (!args.IsIntermediate() && animated_target_ &&
              std::abs(strip_.HorizontalOffset() - *animated_target_) <= 0.5)
            animated_target_.reset();
          RefreshStrip(false);
        });
    strip_.GotFocus(refresh);
    strip_.LostFocus(refresh);
    strip_.Visibility(Visibility::Collapsed);
    settings_unloaded_ = strip_.Unloaded(auto_revoke, [this](auto&&, auto&&) {
      animated_target_.reset();
      RetireSpaceSettingsMenu();
    });
  }

  ~SpacePicker() {
    strip_lifetime_.reset();
    settings_unloaded_.revoke();
    menu_lifetime_.reset();
    RetireSpaceSettingsMenu();
  }

  Button Control() const { return button_; }
  ScrollViewer Strip() const { return strip_; }
  void ApplyTheme() { RefreshStrip(false); }
  void SettleMotion() {
    if (const auto target = std::exchange(animated_target_, std::nullopt))
      strip_.ChangeView(*target, nullptr, nullptr, true);
  }
  void CloseSpaceSettings() { RetireSpaceSettingsMenu(); }

  void SetPageBounds(RECT bounds, bool visible) {
    page_visible_ = visible;
    page_shield_.SetClientBounds(bounds);
    if ((!visible && page_shield_.visible()) ||
        (visible && settings_menu_ && settings_menu_.IsOpen() &&
         !page_shield_.visible()))
      RetireSpaceSettingsMenu();
    RepositionPageShield();
  }

  void RepositionPageShield() {
    if (page_shield_.visible() && !page_shield_.Place())
      RetireSpaceSettingsMenu();
  }

  void BindSpaceSettings(SpaceSettings menu) {
    space_settings_binding_ = std::make_shared<int>(0);
    space_settings_menu_ = std::move(menu);
    RetireSpaceSettingsMenu();
  }

  void SetSpaceProtection(std::vector<std::string> protected_spaces,
                          std::vector<std::string> locked_spaces) {
    protected_spaces_ = std::move(protected_spaces);
    locked_spaces_ = std::move(locked_spaces);
    RefreshLocks();
  }

  void Update(std::span<const SidebarRowDisplay> rows,
              void* context,
              SelectSpaceFromPicker select,
              bool show_strip,
              std::function<bool()> can_select = {}) {
    if (select) {
      std::vector<std::string_view> ids;
      bool selected = false;
      for (const auto& row : rows) {
        if (row.kind != SidebarRowKind::kSpace)
          continue;
        if (!row.id || !*row.id || (row.selected && selected))
          throw hresult_invalid_argument();
        selected |= row.selected;
        ids.emplace_back(row.id);
      }
      std::ranges::sort(ids);
      if (std::ranges::adjacent_find(ids) != ids.end())
        throw hresult_invalid_argument();
    }
    // Retire the previous guard on every publish, independently of visuals.
    admission_ = std::make_shared<int>(0);
    const auto admission = std::weak_ptr<int>(admission_);
    can_select_ = std::move(can_select);
    const bool rebound = context_ != context || select_ != select;
    if (rebound) {
      menu_lifetime_ = std::make_shared<int>(0);
      RetireSpaceSettingsMenu();
      if (admission.expired())
        return;
      context_ = context;
      select_ = select;
      controls_.clear();
      const auto old = std::exchange(menu_, nullptr);
      if (select_) {
        menu_ = MenuFlyout();
        menu_.Opening([this, lifetime = std::weak_ptr<int>(menu_lifetime_)](
                          const auto& sender, auto&&) {
          if (!lifetime.expired() && sender == menu_ && menu_dirty_)
            RefreshChoices();
        });
      }
      button_.Flyout(menu_);
      if (old)
        old.Hide();
      if (admission.expired())
        return;
    }
    std::vector<SpaceControl> next;
    std::vector<UIElement> buttons;
    SpaceControl* selected = nullptr;
    for (const auto& row : rows) {
      if (!select_ || row.kind != SidebarRowKind::kSpace || !row.id || !*row.id)
        continue;
      const auto previous =
          std::ranges::find(controls_, row.id, &SpaceControl::id);
      auto& control = next.emplace_back(
          previous == controls_.end() ? SpaceControl{} : *previous);
      const std::wstring title = row.title ? row.title : L"";
      const std::wstring symbol = row.icon ? row.icon : L"";
      const bool created = !control.button;
      const bool title_changed = created || control.title != title;
      const bool icon_changed = created || control.symbol != symbol;
      const bool selection_changed =
          created || control.selected != row.selected;
      menu_dirty_ |=
          created || title_changed || icon_changed || selection_changed;
      control.id = row.id;
      control.title = title;
      control.symbol = symbol;
      control.selected = row.selected;
      if (created) {
        control.button = style_.MakeButton(L"Space", true);
        control.button.CornerRadius(Radius(7));
        control.button.Click(ChooseHandler(control.id));
        control.button.ContextRequested(
            [this, lifetime = std::weak_ptr<int>(menu_lifetime_),
             id = control.id](const auto& sender,
                              const Input::ContextRequestedEventArgs& args) {
              if (lifetime.expired())
                return;
              const auto anchor = sender.template as<Button>();
              Windows::Foundation::Point point;
              const bool pointer = args.TryGetPosition(anchor, point);
              if (OpenSpaceSettings(
                      id, anchor,
                      pointer ? std::optional(point) : std::nullopt))
                args.Handled(true);
            });
        control.button.ContextCanceled(
            [this, lifetime = std::weak_ptr<int>(menu_lifetime_)](
                const auto& sender, auto&&) {
              if (!lifetime.expired() && sender == settings_anchor_)
                RetireSpaceSettingsMenu();
            });
      }
      if (title_changed) {
        Name(control.button, hstring(L"Space " + title));
        ToolTipService::SetToolTip(control.button, box_value(hstring(title)));
      }
      const auto foreground =
          row.selected ? style_.primary() : style_.secondary();
      if (icon_changed && RefreshSymbol(control.icon, symbol, foreground))
        control.button.Content(control.icon);
      else if (selection_changed)
        Tint(control.icon, foreground);
      if (selection_changed) {
        control.button.Background(row.selected ? style_.result()
                                               : style_.clear());
        Automation::AutomationProperties::SetItemStatus(
            control.button, row.selected ? L"Selected" : L"");
      }
      buttons.push_back(control.button);
    }
    const bool order_changed = !std::ranges::equal(
        next, controls_, {}, &SpaceControl::id, &SpaceControl::id);
    menu_dirty_ |= order_changed;
    for (const auto& old : controls_) {
      if (old.item &&
          std::ranges::find(next, old.id, &SpaceControl::id) == next.end())
        old.item.IsEnabled(false);
    }
    controls_ = std::move(next);
    RefreshLocks();
    ReconcileSidebarChildren(space_list_, buttons);
    for (auto& control : controls_)
      if (control.selected)
        selected = &control;
    if (selected) {
      if (displayed_symbol_ != selected->symbol || !selected_icon_) {
        const auto old = selected_icon_;
        if (RefreshSymbol(selected_icon_, selected->symbol, style_.primary())) {
          uint32_t index = 0;
          if (old && label_.Children().IndexOf(old, index))
            label_.Children().SetAt(index, selected_icon_);
          else
            label_.Children().Append(selected_icon_);
          selected_icon_.VerticalAlignment(VerticalAlignment::Center);
        }
        displayed_symbol_ = selected->symbol;
      }
      if (!has_selection_ || displayed_title_ != selected->title) {
        text_.Text(hstring(selected->title));
        Name(button_,
             hstring(L"Switch Space. Current Space: " + selected->title));
        ToolTipService::SetToolTip(button_,
                                   box_value(hstring(selected->title)));
        displayed_title_ = selected->title;
      }
    }
    const auto selected_id = selected ? selected->id : std::string();
    has_selection_ = selected != nullptr;
    button_.Visibility(has_selection_ ? Visibility::Visible
                                      : Visibility::Collapsed);
    UpdateStrip(show_strip && has_selection_, selected_id, order_changed);
    if (admission.expired())
      return;
    if (settings_anchor_ && !CurrentSource(settings_space_, settings_anchor_))
      RetireSpaceSettingsMenu();
    if (!has_selection_ && menu_)
      menu_.Hide();
  }

  void ChooseAdjacent(const std::string& source, std::string target) {
    const auto current =
        std::ranges::find(controls_, source, &SpaceControl::id);
    const auto next = std::ranges::find(controls_, target, &SpaceControl::id);
    if (std::ranges::find(locked_spaces_, target) != locked_spaces_.end() ||
        current == controls_.end() || !current->selected ||
        next == controls_.end() || std::abs(next - current) != 1 ||
        !next->button)
      return;
    const auto button = next->button;
    Choose(target, button, menu_lifetime_);
  }

 private:
  friend struct SidebarSpacesTest;

  struct SpaceControl {
    std::string id;
    std::wstring title, symbol;
    bool selected = false;
    Button button{nullptr};
    FrameworkElement icon{nullptr};
    MenuFlyoutItem item{nullptr};
  };

  void UpdateStrip(bool showing, const std::string& id, bool order_changed) {
    const bool changed = id != selected_space_;
    const bool visible = strip_.Visibility() == Visibility::Visible;
    if (!showing) {
      reveal_pending_ = false;
      animated_target_.reset();
    } else if (!visible || changed || order_changed) {
      animate_reveal_ =
          visible && changed && !order_changed && !reveal_pending_;
      reveal_pending_ = true;
    }
    selected_space_ = id;
    if (showing != visible)
      strip_.Visibility(showing ? Visibility::Visible : Visibility::Collapsed);
    else if (showing && changed && !order_changed)
      RefreshStrip(true);
  }

  static double CenterOffset(double center, double width, double maximum) {
    return std::clamp(center - width / 2, 0.0, maximum);
  }

  static double EdgeOpacity(double center,
                            double width,
                            double offset,
                            double maximum,
                            double pitch) {
    const double distance =
        std::min(offset > 0.5 ? center - offset : pitch,
                 maximum - offset > 0.5 ? width - (center - offset) : pitch);
    return std::clamp(distance / pitch, 0.32, 1.0);
  }

  void RefreshStrip(bool allow_reveal) {
    if (controls_.empty() || !strip_.IsLoaded() ||
        strip_.Visibility() != Visibility::Visible)
      return;
    const double width = strip_.ViewportWidth();
    const double maximum = strip_.ScrollableWidth();
    const double offset = strip_.HorizontalOffset();
    const double content = space_list_.ActualWidth();
    const double button = controls_.front().button.ActualWidth();
    // The new row can arrive before the scroller publishes its extent.
    // Compare measured widths so layout rounding cannot accumulate per icon.
    if (!(width > 0 && content > 0 && button > 0 && maximum >= 0) ||
        !std::isfinite(width + maximum + offset + content + button) ||
        std::abs(std::max(0.0, content - width) - maximum) > 1)
      return;
    const double pitch = controls_.size() > 1
                             ? (content - button) / (controls_.size() - 1)
                             : button + space_list_.Spacing();
    if (pitch <= 0 || std::abs(pitch - button - space_list_.Spacing()) > 1)
      return;
    double center = button / 2;
    std::optional<double> target;
    for (const auto& control : controls_) {
      if (control.selected && allow_reveal && reveal_pending_)
        target = CenterOffset(center, width, maximum);
      const double opacity =
          style_.high_contrast() || control.selected ||
                  control.button.FocusState() != FocusState::Unfocused
              ? 1.0
              : EdgeOpacity(center, width, offset, maximum, pitch);
      if (std::abs(control.button.Opacity() - opacity) > 0.001)
        control.button.Opacity(opacity);
      center += pitch;
    }
    if (!target)
      return;
    reveal_pending_ = false;
    const bool move = std::abs(*target - offset) > 0.5;
    if (!move && !animated_target_ && !animate_reveal_)
      return;
    // A second shortcut can return to the starting offset before the first
    // animation has advanced. Supersede that destination even at zero delta.
    const bool animate = move && animate_reveal_ && SidebarAnimationsEnabled();
    animated_target_ = animate ? target : std::nullopt;
    const auto lifetime = std::weak_ptr<int>(strip_lifetime_);
    if (!strip_.ChangeView(*target, nullptr, nullptr, !animate) &&
        !lifetime.expired() && animated_target_ == target)
      animated_target_.reset();
  }

  void RetireSpaceSettingsMenu() {
    settings_operation_.reset();
    settings_anchor_ = nullptr;
    settings_space_.clear();
    page_shield_.CloseAfterInput();
    const auto menu = std::exchange(settings_menu_, nullptr);
    if (menu) {
      try {
        menu.Hide();
      } catch (const hresult_error&) {
        // The anchor may already be detached during native teardown.
      }
    }
  }

  bool OpenSpaceSettings(
      const std::string& id,
      const Button& anchor,
      std::optional<Windows::Foundation::Point> point = std::nullopt) {
    const auto lifetime = std::weak_ptr<int>(menu_lifetime_);
    const auto binding = std::weak_ptr<int>(space_settings_binding_);
    const auto admission = std::weak_ptr<int>(admission_);
    const auto factory = space_settings_menu_;
    const auto can_select = can_select_;
    const auto available = [&] {
      return !lifetime.expired() && !binding.expired() &&
             !admission.expired() && CurrentSource(id, anchor) &&
             strip_.IsLoaded() && strip_.XamlRoot() && anchor.IsLoaded() &&
             anchor.XamlRoot();
    };
    if (!factory || !available() || (can_select && !can_select()) ||
        !available())
      return false;
    RetireSpaceSettingsMenu();
    if (!available())
      return false;
    settings_operation_ = std::make_shared<int>(0);
    settings_space_ = id;
    settings_anchor_ = anchor;
    const auto operation = std::weak_ptr<int>(settings_operation_);
    const auto current = [this, lifetime, binding, id,
                          anchor = make_weak(anchor), operation] {
      if (lifetime.expired() || binding.expired() || operation.expired() ||
          operation.lock() != settings_operation_)
        return false;
      const auto source = anchor.get();
      return strip_.IsLoaded() && strip_.XamlRoot() && source &&
             source == settings_anchor_ && id == settings_space_ &&
             CurrentSource(id, source) && source.IsLoaded() &&
             source.XamlRoot();
    };
    const auto menu = factory(anchor, id, current);
    if (!current() || !menu)
      return false;
    settings_menu_ = menu;
    menu.Closed([this, lifetime](const auto& sender, auto&&) {
      if (!lifetime.expired() && sender == settings_menu_)
        page_shield_.CloseAfterInput();
    });
    if ((page_visible_ && !page_shield_.Open(false)) || !current()) {
      RetireSpaceSettingsMenu();
      return false;
    }
    try {
      if (point)
        menu.ShowAt(anchor, *point);
      else
        menu.ShowAt(anchor);
    } catch (...) {
      if (!lifetime.expired() && !operation.expired() &&
          operation.lock() == settings_operation_)
        RetireSpaceSettingsMenu();
      throw;
    }
    return true;
  }

  void RefreshLocks() {
    for (auto& control : controls_) {
      if (!control.icon || !control.button)
        continue;
      const bool locked =
          std::ranges::find(locked_spaces_, control.id) != locked_spaces_.end();
      const bool protected_space =
          locked || std::ranges::find(protected_spaces_, control.id) !=
                        protected_spaces_.end();
      control.button.Content(nullptr);
      if (const auto parent = control.icon.Parent().try_as<Panel>()) {
        uint32_t index;
        if (parent.Children().IndexOf(control.icon, index))
          parent.Children().RemoveAt(index);
      }
      if (protected_space) {
        Grid face;
        face.Width(20);
        face.Height(20);
        face.Children().Append(control.icon);
        auto lock = NamedGlyph(locked ? L"lock.fill" : L"lock.open.fill", 7);
        lock.HorizontalAlignment(HorizontalAlignment::Right);
        lock.VerticalAlignment(VerticalAlignment::Bottom);
        face.Children().Append(lock);
        control.button.Content(face);
      } else {
        control.button.Content(control.icon);
      }
      Name(control.button,
           hstring(L"Space " + control.title +
                   (locked            ? L", locked private Space"
                    : protected_space ? L", unlocked private Space"
                                      : L"")));
    }
  }

  static void Tint(const FrameworkElement& icon, const SolidColorBrush& color) {
    if (const auto glyph = icon.try_as<FontIcon>())
      glyph.Foreground(color);
    else if (const auto text = icon.try_as<TextBlock>())
      text.Foreground(color);
  }

  static bool RefreshSymbol(FrameworkElement& icon,
                            std::wstring_view symbol,
                            const SolidColorBrush& color) {
    const auto next = SpaceIcon(symbol, color, 13);
    if (const auto glyph = icon.try_as<FontIcon>()) {
      if (const auto replacement = next.try_as<FontIcon>()) {
        glyph.Glyph(replacement.Glyph());
        glyph.Foreground(color);
        return false;
      }
    } else if (const auto text = icon.try_as<TextBlock>()) {
      if (const auto replacement = next.try_as<TextBlock>()) {
        text.Text(replacement.Text());
        text.Foreground(color);
        return false;
      }
    }
    icon = next;
    return true;
  }

  bool CurrentSource(const std::string& id,
                     const Windows::Foundation::IInspectable& sender) const {
    if (!select_ || !has_selection_)
      return false;
    const auto current = std::ranges::find(controls_, id, &SpaceControl::id);
    if (current == controls_.end())
      return false;
    if (const auto button = sender.try_as<Button>())
      return button == current->button && button.IsEnabled() &&
             strip_.Visibility() == Visibility::Visible;
    const auto item = sender.try_as<MenuFlyoutItem>();
    return item && item == current->item && item.IsEnabled() && menu_ &&
           menu_.IsOpen();
  }

  RoutedEventHandler ChooseHandler(std::string id) {
    return
        [this, id = std::move(id),
         lifetime = std::weak_ptr<int>(menu_lifetime_)](auto&& sender, auto&&) {
          if (!lifetime.expired())
            Choose(id, sender, lifetime);
        };
  }

  void Choose(const std::string& id,
              const Windows::Foundation::IInspectable& sender,
              const std::weak_ptr<int>& lifetime) {
    if (lifetime.expired() || !CurrentSource(id, sender))
      return;
    const auto admission = std::weak_ptr<int>(admission_);
    const auto can_select = can_select_;
    const auto select = select_;
    void* const context = context_;
    if (can_select && !can_select())
      return;
    if (lifetime.expired() || admission.expired() || select_ != select ||
        context_ != context || !CurrentSource(id, sender))
      return;
    select(context, id.c_str());
  }

  void RefreshChoices() {
    menu_.Items().Clear();
    for (auto& control : controls_) {
      if (!control.item) {
        control.item = MenuFlyoutItem();
        control.item.Click(ChooseHandler(control.id));
      }
      control.item.Text(hstring(control.title));
      control.item.IsEnabled(true);
      control.item.Icon(control.selected ? Glyph(L"\uE73E", 12) : nullptr);
      Automation::AutomationProperties::SetItemStatus(
          control.item, control.selected ? L"Selected" : L"");
      menu_.Items().Append(control.item);
    }
    menu_dirty_ = false;
  }

  const SidebarStyle& style_;
  Button button_;
  ScrollViewer strip_;
  std::shared_ptr<int> strip_lifetime_ = std::make_shared<int>(0);
  std::string selected_space_;
  bool reveal_pending_ = false, animate_reveal_ = false;
  std::optional<double> animated_target_;
  StackPanel space_list_;
  Grid label_;
  TextBlock text_;
  FrameworkElement selected_icon_{nullptr};
  std::wstring displayed_title_, displayed_symbol_;
  std::vector<SpaceControl> controls_;
  std::vector<std::string> locked_spaces_, protected_spaces_;
  MenuFlyout menu_{nullptr};
  void* context_ = nullptr;
  SelectSpaceFromPicker select_ = nullptr;
  std::function<bool()> can_select_;
  SpaceSettings space_settings_menu_;
  MenuFlyout settings_menu_{nullptr};
  Button settings_anchor_{nullptr};
  std::string settings_space_;
  std::shared_ptr<int> space_settings_binding_, settings_operation_;
  CommandScrim page_shield_;
  bool page_visible_ = false;
  FrameworkElement::Unloaded_revoker settings_unloaded_;
  bool has_selection_ = false, menu_dirty_ = true;
  std::shared_ptr<int> admission_;
  // Declared last so all captured weak bindings expire before other members.
  std::shared_ptr<int> menu_lifetime_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPACE_PICKER_H_
