#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_

#include <algorithm>
#include <chrono>
#include <functional>
#include <limits>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "CommandScrim.h"
#include "DownloadFlight.h"
#include "SidebarStyle.h"

namespace aven::winui {

class DownloadViews {
 public:
  using Act = std::function<void(DownloadAction, uint64_t)>;

  DownloadViews(const SidebarStyle& style,
                HWND owner,
                Act act,
                std::function<bool()> can_toggle = {})
      : owner_(owner),
        style_(style),
        act_(std::move(act)),
        can_toggle_(std::move(can_toggle)),
        button_(style.MakeButton(L"Downloads", true)),
        page_shield_(owner, this, [](void* context) {
          static_cast<DownloadViews*>(context)->Close(true);
        }) {
    const auto life = std::weak_ptr<int>(lifetime_);
    ToolTipService::SetToolTip(button_, nullptr);
    indicator_icon_ = NamedGlyph(L"arrow.down.circle", 15);
    indicator_icon_.Foreground(style_.secondary());
    indicator_.Children().Append(indicator_icon_);
    progress_ring_.Width(23);
    progress_ring_.Height(23);
    progress_ring_.Foreground(style_.primary());
    progress_ring_.Visibility(Visibility::Collapsed);
    progress_ring_.IsHitTestVisible(false);
    indicator_.Children().Append(progress_ring_);
    button_.Content(indicator_);

    content_.Spacing(6);
    header_.Margin({10, 6, 10, 0});
    title_.Text(L"Downloads");
    title_.FontSize(13);
    title_.Foreground(style_.primary());
    title_.VerticalAlignment(VerticalAlignment::Center);
    header_.Children().Append(title_);
    close_ = style_.MakeButton(L"Close Downloads", true);
    close_.Content(Glyph(L"\uE711", 12));
    close_.HorizontalAlignment(HorizontalAlignment::Right);
    close_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Close(true);
    });
    header_.Children().Append(close_);
    content_.Children().Append(header_);
    rows_.Spacing(4);
    rows_.Margin({8, 0, 8, 8});
    scroll_.MaxHeight(320);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.Content(rows_);
    content_.Children().Append(scroll_);
    library_ = style_.MakeButton(L"Open Downloads Library");
    library_.Content(box_value(L"Open Downloads Library"));
    library_.Margin({8, 0, 8, 8});
    library_.HorizontalAlignment(HorizontalAlignment::Stretch);
    library_.Visibility(Visibility::Collapsed);
    library_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && IsOpen())
        Toggle();
    });
    content_.Children().Append(library_);
    panel_.Width(300);
    panel_.CornerRadius(Radius(16));
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.BorderBrush(style_.address());
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 16});
    panel_.Child(content_);
    content_.KeyDown(
        [this, life](
            auto&&,
            const Microsoft::UI::Xaml::Input::KeyRoutedEventArgs& args) {
          if (!life.expired() && IsOpen() &&
              args.Key() == Windows::System::VirtualKey::Escape) {
            Close(true);
            args.Handled(true);
          }
        });
    Style presenter_style{xaml_typename<FlyoutPresenter>()};
    const auto setters = presenter_style.Setters();
    setters.Append(Setter(Control::PaddingProperty(), box_value(Thickness{})));
    setters.Append(
        Setter(Control::BorderThicknessProperty(), box_value(Thickness{})));
    setters.Append(Setter(Control::BackgroundProperty(), style_.clear()));
    setters.Append(Setter(FlyoutPresenter::IsDefaultShadowEnabledProperty(),
                          box_value(false)));
    flyout_.FlyoutPresenterStyle(presenter_style);
    flyout_.ShouldConstrainToRootBounds(false);
    flyout_.ShowMode(
        Microsoft::UI::Xaml::Controls::Primitives::FlyoutShowMode::Standard);
    flyout_.Placement(Microsoft::UI::Xaml::Controls::Primitives::
                          FlyoutPlacementMode::TopEdgeAlignedLeft);
    flyout_.Content(panel_);
    InitializeHover();
    hover_timer_ = button_.DispatcherQueue().CreateTimer();
    hover_timer_.IsRepeating(false);
    hover_tick_ = hover_timer_.Tick([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      if (over_button_ || over_panel_) {
        if (!IsOpen() && !open_library_requested_)
          ShowHover();
      } else if (hover_open_) {
        Close();
      }
    });
    button_.PointerEntered([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      over_button_ = true;
      ScheduleHover();
    });
    button_.PointerExited([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      over_button_ = false;
      ScheduleHover();
    });
    content_.PointerEntered([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      over_panel_ = true;
      hover_timer_.Stop();
    });
    content_.PointerExited([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      over_panel_ = false;
      ScheduleHover();
    });
    flyout_opening_ =
        flyout_.Opening(auto_revoke, [this, life](auto&&, auto&&) {
          if (life.expired())
            return;
          const bool prepared = PrepareFlyout();
          if (life.expired())
            return;
          const bool ready =
              prepared && (!page_visible_ || page_shield_.Open(false));
          if (life.expired())
            return;
          if (!ready) {
            Close();
            if (!life.expired())
              flyout_.Hide();
            return;
          }
          presentation_ = std::make_shared<int>(0);
          reopen_after_explicit_close_ = false;
        });
    flyout_opened_ = flyout_.Opened(auto_revoke, [this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      const bool can_toggle = CanToggle();
      if (life.expired())
        return;
      if (can_toggle && (!page_visible_ || page_shield_.visible()))
        close_.Focus(FocusState::Programmatic);
      else
        Close();
    });
    flyout_closed_ = flyout_.Closed(auto_revoke, [this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      if (!hover_content_.Child()) {
        presentation_.reset();
        hover_timer_.Stop();
        over_panel_ = false;
      }
      page_shield_.Close();
      const auto open = open_library_;
      if (std::exchange(open_library_requested_, false) && open)
        open();
    });
    button_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Toggle();
    });
    Update({}, 0, -1);
  }

  ~DownloadViews() {
    flight_.Stop();
    lifetime_.reset();
    hover_host_size_.revoke();
    hover_footer_size_.revoke();
    hover_timer_.Stop();
    hover_timer_.Tick(hover_tick_);
    flyout_opening_.revoke();
    flyout_opened_.revoke();
    flyout_closed_.revoke();
    Close();
    StopHoverMotion();
    FinishHover();
    if (const auto host = hover_host_.get()) {
      uint32_t index = 0;
      if (host.Children().IndexOf(hover_root_, index))
        host.Children().RemoveAt(index);
    }
    button_.Flyout(nullptr);
    flyout_.OverlayInputPassThroughElement(nullptr);
    flyout_.Content(nullptr);
  }

  Button Control() const { return button_; }

  void DownloadStarted(POINT origin) {
    flight_.Stop();
    if (page_visible_ && CanToggle())
      flight_.Start(owner_, button_, indicator_, origin);
  }

  void SetOpenable(std::span<const uint64_t> tokens) {
    for (size_t i = 0; i < controls_.size(); ++i) {
      const bool available = std::ranges::find(tokens, ids_[i]) != tokens.end();
      const auto& row = controls_[i];
      row.open.IsEnabled(available);
      row.open.IsTabStop(available);
      UpdateOpenLabel(row, available);
    }
    MaskRetiringHover(content_);
  }
  void MountHover(const Grid& host, const FrameworkElement& footer) {
    hover_host_ = make_weak(host);
    hover_footer_ = make_weak(footer);
    Grid::SetRowSpan(hover_root_, std::max(1u, host.RowDefinitions().Size()));
    uint32_t index = 0;
    if (!host.Children().IndexOf(footer, index))
      throw hresult_invalid_argument();
    host.Children().InsertAt(index, hover_root_);
    const auto resized = [this, life = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                      auto&&) {
      if (!life.expired() && hover_open_ && !LayoutHover())
        Close();
    };
    hover_host_size_ = host.SizeChanged(auto_revoke, resized);
    hover_footer_size_ = footer.SizeChanged(auto_revoke, resized);
  }
  void BindAvailability(std::function<bool()> available) {
    available_ = std::move(available);
  }
  bool OwnsPopup(const UIElement& child) const {
    const auto presenter = child.try_as<FlyoutPresenter>();
    return flyout_.IsOpen() && presenter && presenter.Content() == panel_;
  }
  bool IsOpen() const { return hover_open_ || flyout_.IsOpen(); }
  void BindLibrary(std::function<bool()> prepare, std::function<void()> open) {
    const bool was_available = LibraryAvailable();
    prepare_library_ = std::move(prepare);
    open_library_ = std::move(open);
    if (was_available != LibraryAvailable())
      Close();
    RefreshPresentation();
  }

  void SetLibraryAvailable(bool available) {
    const bool was_available = LibraryAvailable();
    library_available_ = available;
    if (was_available != LibraryAvailable())
      Close();
    RefreshPresentation();
  }

  void ApplyTheme(Windows::UI::Color color, Windows::UI::Color hover_color) {
    panel_.Background(Brush(color));
    for (const auto& stop : hover_gradient_.GradientStops()) {
      auto shade = hover_color;
      shade.A = stop.Color().A;
      stop.Color(shade);
    }
    hover_high_contrast_ =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    hover_backdrop_.Background(hover_high_contrast_ ? panel_.Background()
                                                    : hover_gradient_);
    RefreshColors();
  }
  void SetLeft(bool left) {
    using Microsoft::UI::Xaml::Controls::Primitives::FlyoutPlacementMode;
    flyout_.Placement(left ? FlyoutPlacementMode::TopEdgeAlignedLeft
                           : FlyoutPlacementMode::TopEdgeAlignedRight);
  }

  bool CanSwipeToLibrary() const {
    return LibraryAvailable() && !flyout_.IsOpen() && !open_library_requested_;
  }

  void Toggle() {
    hover_timer_.Stop();
    if (LibraryAvailable()) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto prepare = prepare_library_;
      const auto open = open_library_;
      if (!CanToggle() || life.expired() || !prepare() || life.expired())
        return;
      if (flyout_.IsOpen()) {
        open_library_requested_ = true;
        flyout_.Hide();
      } else {
        HideHover(false);
        if (!life.expired())
          open();
      }
      return;
    }
    HideHover(false);
    flyout_.ShowMode(
        Microsoft::UI::Xaml::Controls::Primitives::FlyoutShowMode::Standard);
    if (flyout_.IsOpen()) {
      Close(true);
    } else if (PrepareFlyout()) {
      flyout_.ShowAt(button_);
    }
  }

  void Close(bool focus = false) {
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool open = IsOpen();
    hover_timer_.Stop();
    presentation_.reset();
    page_shield_.Close();
    open_library_requested_ = false;
    reopen_after_explicit_close_ = focus && open;
    if (!open)
      return;
    const bool return_focus = focus && CanToggle();
    if (focus && life.expired())
      return;
    HideHover(true);
    if (flyout_.IsOpen())
      flyout_.Hide();
    if (return_focus && !life.expired() && CanToggle() && !life.expired())
      button_.Focus(FocusState::Programmatic);
  }

  void SetPageBounds(RECT bounds, bool visible) {
    if (!visible)
      flight_.Stop();
    page_visible_ = visible;
    page_shield_.SetClientBounds(bounds);
    if (!visible)
      page_shield_.Close();
    else if (flyout_.IsOpen() && !hover_open_ && !page_shield_.visible())
      Close();
    else
      RepositionPageShield();
  }

  void RepositionPageShield() {
    if (page_shield_.visible() && !page_shield_.Place())
      Close();
  }

  void OnOwnerDeactivated() {
    hover_timer_.Stop();
    if (!presentation_)
      return;
    const auto presentation = std::weak_ptr<int>(presentation_);
    const HWND owner = owner_;
    const auto check = [this, presentation, owner,
                        life = std::weak_ptr<int>(lifetime_)] {
      if (life.expired() || presentation.expired() || !IsOpen())
        return;
      const auto foreground = GetForegroundWindow();
      DWORD process = 0;
      const DWORD thread = GetWindowThreadProcessId(foreground, &process);
      const bool owned =
          foreground == owner ||
          (process == GetCurrentProcessId() && thread == GetCurrentThreadId() &&
           (GetWindow(foreground, GW_OWNER) == owner ||
            GetAncestor(foreground, GA_ROOTOWNER) == owner));
      if (!owned || !IsWindowVisible(owner) || !IsWindowEnabled(owner))
        Close();
    };
    if (!button_.DispatcherQueue().TryEnqueue(check))
      Close();
  }

  void Update(std::span<const DownloadDisplay> rows,
              size_t active,
              double overall_progress) {
    const auto label = active
                           ? hstring(L"Downloads, " + std::to_wstring(active) +
                                     L" in progress")
                           : hstring(L"Downloads");
    Name(button_, label);
    const auto glyph =
        icons::FontGlyph(active ? L"arrow.down" : L"arrow.down.circle");
    if (indicator_icon_.Glyph() != glyph)
      indicator_icon_.Glyph(glyph);
    const bool indeterminate = active && overall_progress < 0;
    progress_ring_.Visibility(active ? Visibility::Visible
                                     : Visibility::Collapsed);
    progress_ring_.IsIndeterminate(indeterminate);
    progress_ring_.IsActive(active != 0);
    if (active && !indeterminate)
      progress_ring_.Value(overall_progress * 100);

    std::vector<uint64_t> ids;
    for (const auto& row : rows)
      ids.push_back(row.transfer_id);
    if (ids != ids_ || (ids.empty() && rows_.Children().Size() == 0)) {
      rows_.Children().Clear();
      controls_.clear();
      ids_ = std::move(ids);
      if (rows.empty()) {
        empty_.Text(L"No recent downloads");
        MaskRetiringHover(empty_);
        rows_.Children().Append(empty_);
      }
      for (const auto& row : rows) {
        controls_.emplace_back();
        Append(controls_.back(), row.transfer_id);
      }
    }
    for (size_t index = 0; index < rows.size(); ++index)
      Refresh(controls_[index], rows[index]);
    RefreshPresentation();
    RefreshColors();
    MaskRetiringHover(content_);
  }

 private:
  friend struct SidebarSpacesTest;

  bool LibraryAvailable() const {
    return library_available_ && prepare_library_ && open_library_;
  }

  void InitializeHover() {
    hover_root_.VerticalAlignment(VerticalAlignment::Bottom);
    hover_root_.Visibility(Visibility::Collapsed);
    hover_root_.IsHitTestVisible(false);
    hover_root_.Opacity(0);
    hover_root_.RenderTransform(hover_offset_);
    Name(hover_root_, L"Recent downloads");
    Automation::AutomationProperties::SetAccessibilityView(
        hover_root_, Automation::Peers::AccessibilityView::Raw);
    hover_gradient_.StartPoint({0, 0});
    hover_gradient_.EndPoint({0, 1});
    for (const auto [position, alpha] :
         {std::pair{0.0, uint8_t{0}}, std::pair{0.5, Byte(0.88)},
          std::pair{1.0, Byte(0.96)}}) {
      GradientStop stop;
      stop.Offset(position);
      stop.Color({alpha, 0, 0, 0});
      hover_gradient_.GradientStops().Append(stop);
    }
    hover_backdrop_.Background(hover_gradient_);
    hover_backdrop_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        hover_backdrop_, Automation::Peers::AccessibilityView::Raw);
    hover_root_.Children().Append(hover_backdrop_);
    hover_root_.Children().Append(hover_content_);
    hover_root_.Clip(hover_clip_);
    hover_root_.SizeChanged(
        [root = make_weak(hover_root_), clip = hover_clip_](auto&&, auto&&) {
          if (const auto current = root.get())
            clip.Rect({0, 0, static_cast<float>(current.ActualWidth()),
                       static_cast<float>(current.ActualHeight())});
        });
    hover_root_.Unloaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired()) {
            Close();
            if (life.expired())
              return;
            StopHoverMotion();
            FinishHover();
          }
        });
    content_.LayoutUpdated(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            MaskRetiringHover(content_);
        });
  }

  bool LayoutHover() {
    const auto host = hover_host_.get();
    const auto footer = hover_footer_.get();
    if (!host || !footer || host.ActualWidth() <= 0 || host.ActualHeight() <= 0)
      return false;
    const auto margin = footer.Margin();
    const double reserved =
        std::max(0.0, footer.ActualHeight() + margin.Top + margin.Bottom);
    hover_root_.MaxHeight(host.ActualHeight());
    hover_content_.Margin({0, 30, 0, reserved});
    scroll_.MaxHeight(320);
    content_.Measure({static_cast<float>(host.ActualWidth()),
                      std::numeric_limits<float>::infinity()});
    const double chrome =
        content_.DesiredSize().Height - scroll_.DesiredSize().Height + 30;
    scroll_.MaxHeight(
        std::clamp(host.ActualHeight() - reserved - chrome, 0.0, 320.0));
    return true;
  }

  void ShowHover() {
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto host = hover_host_.get();
    const auto footer = hover_footer_.get();
    if (!LibraryAvailable() || flyout_.IsOpen() || open_library_requested_ ||
        !PrepareFlyout() || life.expired() || !host || !footer ||
        !host.IsLoaded() || !footer.IsLoaded() ||
        host.XamlRoot() != button_.XamlRoot() ||
        hover_root_.XamlRoot() != button_.XamlRoot())
      return;
    const double opacity = hover_root_.Opacity();
    const double offset = hover_offset_.Y();
    StopHoverMotion();
    hover_root_.Opacity(opacity);
    hover_offset_.Y(offset);
    RestoreHoverInput();
    if (!hover_content_.Child()) {
      panel_.Child(nullptr);
      hover_content_.Child(content_);
    }
    if (hover_root_.Visibility() != Visibility::Visible) {
      hover_root_.Opacity(0);
      hover_offset_.Y(10);
      hover_root_.Visibility(Visibility::Visible);
    }
    hover_open_ = true;
    presentation_ = std::make_shared<int>(0);
    content_.Background(style_.clear());
    RefreshPresentation();
    RefreshColors();
    if (!LayoutHover()) {
      HideHover(false);
      return;
    }
    hover_root_.IsHitTestVisible(true);
    Automation::AutomationProperties::SetAccessibilityView(
        hover_root_, Automation::Peers::AccessibilityView::Content);
    AnimateHover(true);
  }

  void StopHoverMotion() {
    ++hover_motion_generation_;
    if (hover_motion_) {
      hover_motion_.Completed(hover_completed_);
      hover_motion_.Stop();
      hover_motion_ = nullptr;
    }
  }

  void FinishHover() {
    hover_root_.Visibility(Visibility::Collapsed);
    hover_root_.IsHitTestVisible(false);
    hover_root_.Opacity(0);
    hover_offset_.Y(10);
    RestoreHoverInput();
    if (hover_content_.Child()) {
      hover_content_.Child(nullptr);
      panel_.Child(content_);
    }
    content_.Background(nullptr);
    scroll_.MaxHeight(320);
    RefreshPresentation();
    RefreshColors();
  }

  void AnimateHover(bool showing, bool animate = true) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const bool visible = hover_root_.Visibility() == Visibility::Visible;
    const double opacity = visible ? hover_root_.Opacity() : 0;
    const double offset = visible ? hover_offset_.Y() : 10;
    StopHoverMotion();
    hover_root_.Opacity(showing ? 1 : 0);
    hover_offset_.Y(showing ? 0 : 10);
    if (showing)
      hover_root_.Visibility(Visibility::Visible);
    if (!animate || !SidebarAnimationsEnabled() || !hover_root_.IsLoaded()) {
      if (!showing)
        FinishHover();
      return;
    }
    try {
      hover_motion_ = Storyboard();
      hover_motion_.FillBehavior(FillBehavior::Stop);
      const auto append = [&](const DependencyObject& target,
                              const wchar_t* property, double from, double to) {
        DoubleAnimationUsingKeyFrames animation;
        LinearDoubleKeyFrame start;
        start.KeyTime(
            KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
        start.Value(from);
        SplineDoubleKeyFrame end;
        end.KeyTime(
            KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(180)));
        end.Value(to);
        KeySpline ease;
        ease.ControlPoint1({0, 0});
        ease.ControlPoint2({0.58f, 1});
        end.KeySpline(ease);
        animation.KeyFrames().Append(start);
        animation.KeyFrames().Append(end);
        Storyboard::SetTarget(animation, target);
        Storyboard::SetTargetProperty(animation, property);
        hover_motion_.Children().Append(animation);
      };
      append(hover_root_, L"Opacity", opacity, showing ? 1 : 0);
      append(hover_offset_, L"Y", offset, showing ? 0 : 10);
      const auto generation = hover_motion_generation_;
      hover_completed_ = hover_motion_.Completed(
          [this, generation, showing, life = std::weak_ptr<int>(lifetime_)](
              auto&&, auto&&) {
            if (!life.expired() && generation == hover_motion_generation_ &&
                !showing)
              FinishHover();
          });
      hover_motion_.Begin();
    } catch (const hresult_error&) {
      StopHoverMotion();
      if (!showing)
        FinishHover();
    }
  }

  void HideHover(bool animate) {
    if (!hover_content_.Child())
      return;
    const bool was_open = std::exchange(hover_open_, false);
    over_panel_ = false;
    hover_root_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        hover_root_, Automation::Peers::AccessibilityView::Raw);
    if (animate) {
      hover_retiring_ = true;
      MaskRetiringHover(content_);
    }
    if (hover_content_.Child() && (was_open || !animate))
      AnimateHover(false, animate);
  }

  struct HoverAccessibility {
    weak_ref<UIElement> element;
    Automation::Peers::AccessibilityView view;
    std::optional<bool> tab_stop;
  };

  void MaskRetiringHover(const DependencyObject& root) {
    if (!hover_retiring_ || hover_masking_)
      return;
    hover_masking_ = true;
    size_t visited = 0;
    const auto mask = [&](auto&& self, const DependencyObject& current,
                          unsigned depth) -> bool {
      if (depth > 32 || ++visited > 1024)
        return false;
      if (const auto element = current.try_as<UIElement>()) {
        const auto control =
            element.try_as<winrt::Microsoft::UI::Xaml::Controls::Control>();
        if (std::ranges::none_of(hover_accessibility_,
                                 [&](const HoverAccessibility& state) {
                                   return state.element.get() == element;
                                 })) {
          if (hover_accessibility_.size() >= 1024)
            return false;
          hover_accessibility_.push_back(
              {make_weak(element),
               Automation::AutomationProperties::GetAccessibilityView(element),
               control ? std::optional<bool>(control.IsTabStop())
                       : std::nullopt});
        }
        Automation::AutomationProperties::SetAccessibilityView(
            element, Automation::Peers::AccessibilityView::Raw);
        if (control)
          control.IsTabStop(false);
      }
      for (int i = 0; i < VisualTreeHelper::GetChildrenCount(current); ++i) {
        if (!self(self, VisualTreeHelper::GetChild(current, i), depth + 1))
          return false;
      }
      return true;
    };
    bool complete = false;
    try {
      complete = mask(mask, root, 0);
    } catch (const hresult_error&) {
    }
    hover_masking_ = false;
    if (!complete) {
      StopHoverMotion();
      FinishHover();
    }
  }

  void RestoreHoverInput() noexcept {
    hover_retiring_ = false;
    for (const auto& state : hover_accessibility_) {
      try {
        if (const auto element = state.element.get()) {
          Automation::AutomationProperties::SetAccessibilityView(element,
                                                                 state.view);
          if (state.tab_stop)
            element.as<winrt::Microsoft::UI::Xaml::Controls::Control>()
                .IsTabStop(*state.tab_stop);
        }
      } catch (const hresult_error&) {
        // A retired child must not prevent restoration of surviving controls.
      }
    }
    hover_accessibility_.clear();
  }

  void RefreshPresentation() {
    const bool hover = hover_content_.Child() != nullptr;
    header_.Visibility(hover ? Visibility::Collapsed : Visibility::Visible);
    library_.Visibility(!hover && LibraryAvailable() ? Visibility::Visible
                                                     : Visibility::Collapsed);
    rows_.Margin({8, 0, 8, hover ? 0.0 : 8.0});
    empty_.Margin(hover ? Thickness{18, 18, 18, 18}
                        : Thickness{10, 12, 10, 12});
    empty_.HorizontalAlignment(hover ? HorizontalAlignment::Center
                                     : HorizontalAlignment::Stretch);
  }

  void RefreshColors() {
    const bool gradient = hover_content_.Child() && !hover_high_contrast_;
    const auto primary = style_.primary();
    const auto secondary = style_.secondary();
    title_.Foreground(primary);
    close_.Foreground(secondary);
    library_.Foreground(primary);
    empty_.Foreground(secondary);
    for (const auto& row : controls_) {
      row.icon.Foreground(secondary);
      row.title.Foreground(primary);
      row.status.Foreground(secondary);
      for (const auto& button : {row.pause, row.resume, row.cancel})
        button.Foreground(secondary);
      if (gradient)
        row.progress.Foreground(primary);
      else
        row.progress.ClearValue(Control::ForegroundProperty());
    }
  }

  void ScheduleHover() {
    hover_timer_.Stop();
    if (!LibraryAvailable())
      return;
    const bool inside = over_button_ || over_panel_;
    hover_timer_.Interval(std::chrono::milliseconds(inside ? 240 : 180));
    hover_timer_.Start();
  }

  bool CanToggle() const {
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto available = available_;
    const auto can_toggle = can_toggle_;
    return (!available || available()) && !life.expired() &&
           (!can_toggle || can_toggle()) && !life.expired();
  }

  bool PrepareFlyout() {
    const auto footer = button_.Parent().try_as<Grid>();
    const auto root = button_.XamlRoot();
    if (!CanToggle() || !footer || !root || footer.XamlRoot() != root ||
        !button_.IsLoaded() || !button_.IsEnabled() ||
        button_.Visibility() != Visibility::Visible) {
      return false;
    }
    if (flyout_.XamlRoot() != root)
      flyout_.XamlRoot(root);
    if (flyout_.OverlayInputPassThroughElement() != footer)
      flyout_.OverlayInputPassThroughElement(footer);
    return true;
  }

  struct Row {
    FontIcon icon;
    TextBlock title, status;
    ProgressBar progress;
    Button open{nullptr}, pause{nullptr}, resume{nullptr}, cancel{nullptr};
  };

  void Invoke(DownloadAction action, uint64_t id) {
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto act = act_;
    if (IsOpen() && CanToggle() && !life.expired())
      act(action, id);
  }

  void Append(Row& row, uint64_t id) {
    const auto life = std::weak_ptr<int>(lifetime_);
    Grid grid;
    grid.MinHeight(55);
    grid.Padding({9, 6, 9, 6});
    grid.ColumnSpacing(8);
    ColumnDefinition icon_column;
    icon_column.Width({27, GridUnitType::Pixel});
    grid.ColumnDefinitions().Append(icon_column);
    grid.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      grid.ColumnDefinitions().Append(column);
    }
    row.icon.FontFamily(SharedIconFont());
    row.icon.Glyph(L"\uE8A5");
    row.icon.FontSize(24);
    row.icon.Foreground(style_.secondary());
    Grid body;
    body.ColumnSpacing(8);
    ColumnDefinition body_icon;
    body_icon.Width({27, GridUnitType::Pixel});
    body.ColumnDefinitions().Append(body_icon);
    body.ColumnDefinitions().Append(ColumnDefinition());
    body.Children().Append(row.icon);
    StackPanel labels;
    labels.Spacing(3);
    labels.VerticalAlignment(VerticalAlignment::Center);
    row.title.FontSize(12);
    row.title.Foreground(style_.primary());
    row.title.TextTrimming(TextTrimming::CharacterEllipsis);
    row.status.FontSize(11);
    row.status.Foreground(style_.secondary());
    row.status.TextTrimming(TextTrimming::CharacterEllipsis);
    labels.Children().Append(row.title);
    labels.Children().Append(row.status);
    labels.Children().Append(row.progress);
    Grid::SetColumn(labels, 1);
    body.Children().Append(labels);
    row.open = style_.MakeButton(L"Open Download");
    row.open.Padding({0, 0, 0, 0});
    row.open.HorizontalAlignment(HorizontalAlignment::Stretch);
    row.open.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    row.open.Content(body);
    row.open.IsEnabled(false);
    row.open.IsTabStop(false);
    Grid::SetColumnSpan(row.open, 2);
    row.open.Click([this, id, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(DownloadAction::kOpen, id);
    });
    grid.Children().Append(row.open);
    row.pause = style_.MakeButton(L"Pause", true);
    row.pause.Content(Glyph(L"\uE769", 12));
    row.pause.Click([this, id, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(DownloadAction::kPause, id);
    });
    row.resume = style_.MakeButton(L"Resume", true);
    row.resume.Content(Glyph(L"\uE768", 12));
    row.resume.Click([this, id, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(DownloadAction::kResume, id);
    });
    row.cancel = style_.MakeButton(L"Cancel Download", true);
    row.cancel.Content(Glyph(L"\uE711", 12));
    row.cancel.Click([this, id, life](auto&&, auto&&) {
      if (!life.expired())
        Invoke(DownloadAction::kCancel, id);
    });
    Grid::SetColumn(row.pause, 2);
    Grid::SetColumn(row.resume, 2);
    Grid::SetColumn(row.cancel, 3);
    grid.Children().Append(row.pause);
    grid.Children().Append(row.resume);
    grid.Children().Append(row.cancel);
    MaskRetiringHover(grid);
    rows_.Children().Append(grid);
  }

  static void UpdateOpenLabel(const Row& row, bool available) {
    SetActionName(row.open, available ? L"Open " : L"",
                  row.title.Text().c_str());
  }

  void Refresh(const Row& row, const DownloadDisplay& item) {
    row.title.Text(item.name);
    row.status.Text(item.status);
    UpdateOpenLabel(row, row.open.IsEnabled());
    Automation::AutomationProperties::SetItemStatus(row.open, item.status);
    row.progress.Visibility(item.running ? Visibility::Visible
                                         : Visibility::Collapsed);
    row.progress.IsIndeterminate(item.progress < 0);
    if (item.progress >= 0)
      row.progress.Value(item.progress * 100);
    row.pause.Visibility(item.can_pause ? Visibility::Visible
                                        : Visibility::Collapsed);
    row.resume.Visibility(item.can_resume ? Visibility::Visible
                                          : Visibility::Collapsed);
    SetActionName(row.pause, L"Pause ", item.name);
    SetActionName(row.resume, L"Resume ", item.name);
    row.cancel.Visibility(item.can_cancel ? Visibility::Visible
                                          : Visibility::Collapsed);
    SetActionName(row.cancel, L"Cancel ", item.name);
  }

  static void SetActionName(const Button& button,
                            const wchar_t* verb,
                            const wchar_t* name) {
    const auto label = hstring(std::wstring(verb) + name);
    Name(button, label);
    ToolTipService::SetToolTip(button, box_value(label));
  }

  const HWND owner_;
  const SidebarStyle& style_;
  Act act_;
  std::function<bool()> available_;
  std::function<bool()> can_toggle_;
  Button button_;
  CommandScrim page_shield_;
  Button close_{nullptr}, library_{nullptr};
  std::function<bool()> prepare_library_;
  std::function<void()> open_library_;
  bool library_available_ = false;
  bool hover_open_ = false;
  bool over_button_ = false, over_panel_ = false;
  Microsoft::UI::Dispatching::DispatcherQueueTimer hover_timer_{nullptr};
  winrt::event_token hover_tick_{};
  bool open_library_requested_ = false;
  bool reopen_after_explicit_close_ = false;
  bool page_visible_ = false;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  std::shared_ptr<int> presentation_;
  Grid indicator_, header_;
  DownloadFlight flight_;
  FontIcon indicator_icon_{nullptr};
  ProgressRing progress_ring_;
  Border panel_;
  StackPanel content_, rows_;
  TextBlock title_, empty_;
  ScrollViewer scroll_;
  Grid hover_root_;
  Border hover_backdrop_, hover_content_;
  LinearGradientBrush hover_gradient_;
  bool hover_high_contrast_ = false;
  bool hover_retiring_ = false, hover_masking_ = false;
  std::vector<HoverAccessibility> hover_accessibility_;
  TranslateTransform hover_offset_;
  RectangleGeometry hover_clip_;
  weak_ref<Grid> hover_host_;
  weak_ref<FrameworkElement> hover_footer_;
  FrameworkElement::SizeChanged_revoker hover_host_size_, hover_footer_size_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard hover_motion_{nullptr};
  winrt::event_token hover_completed_{};
  uint64_t hover_motion_generation_ = 0;
  Flyout flyout_;
  Microsoft::UI::Xaml::Controls::Primitives::FlyoutBase::Opening_revoker
      flyout_opening_;
  Microsoft::UI::Xaml::Controls::Primitives::FlyoutBase::Opened_revoker
      flyout_opened_;
  Microsoft::UI::Xaml::Controls::Primitives::FlyoutBase::Closed_revoker
      flyout_closed_;
  std::vector<uint64_t> ids_;
  std::vector<Row> controls_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_
