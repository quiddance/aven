#ifndef AVEN_WINDOWS_WINUI_QUICK_VIEW_H_
#define AVEN_WINDOWS_WINUI_QUICK_VIEW_H_

#include <algorithm>
#include <optional>
#include <utility>

#include <winrt/Microsoft.UI.Interop.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Text.h>

#include "CommandScrim.h"
#include "../chromium/ui_bridge.h"

namespace aven::winui {

class QuickView {
 public:
  using RequestClose = void (*)(void*);

  QuickView(const SidebarStyle& style, HWND owner)
      : owner_(owner),
        scrim_(
            owner,
            this,
            [](void* context) { static_cast<QuickView*>(context)->Dismiss(); },
            0.40) {
    using namespace Microsoft::UI::Xaml::Input;
    surface_.HorizontalAlignment(HorizontalAlignment::Left);
    surface_.VerticalAlignment(VerticalAlignment::Top);
    surface_.CornerRadius(Radius(appearance::kPageCornerRadius));
    surface_.Visibility(Visibility::Collapsed);
    scene_.Children().Append(surface_);
    header_.Height(kHeaderHeight);
    header_.HorizontalAlignment(HorizontalAlignment::Left);
    header_.VerticalAlignment(VerticalAlignment::Top);
    scene_.Children().Append(header_);
    rail_.Visibility(Visibility::Collapsed);
    rail_.HorizontalAlignment(HorizontalAlignment::Left);
    rail_.VerticalAlignment(VerticalAlignment::Top);
    rail_.CornerRadius(Radius(kRailRadius));
    rail_.Padding({kActionInset, kActionInset, kActionInset, kActionInset});
    actions_.Spacing(kActionInset);
    rail_.Child(actions_);
    scene_.Children().Append(rail_);
    origin_.VerticalAlignment(VerticalAlignment::Center);
    origin_.Margin({10, 0, 42, 0});
    origin_.FontSize(11);
    origin_.FontWeight(Windows::UI::Text::FontWeights::Medium());
    origin_.Foreground(style.primary());
    origin_.TextTrimming(TextTrimming::CharacterEllipsis);
    header_.Children().Append(origin_);
    close_ = style.MakeButton(L"Close Quick View", true);
    close_.Height(kHeaderHeight);
    close_.HorizontalAlignment(HorizontalAlignment::Right);
    close_.Content(Glyph(L"\uE711", 12));
    close_.Click([this](auto&&, auto&&) { Dismiss(); });
    header_.Children().Append(close_);
    maximize_ = style.MakeButton(L"Maximize Quick View", true);
    maximize_.Height(kHeaderHeight);
    maximize_.HorizontalAlignment(HorizontalAlignment::Right);
    maximize_.Margin({0, 0, 28, 0});
    maximize_.Content(Glyph(L"\uE8A7", 12));
    ToolTipService::SetToolTip(maximize_,
                               box_value(L"Maximize into a New Tab"));
    maximize_.Visibility(Visibility::Collapsed);
    maximize_.Click([this](auto&&, auto&&) {
      if (promote_)
        promote_(promote_context_);
    });
    header_.Children().Append(maximize_);
    Automation::AutomationProperties::SetLiveSetting(
        origin_, Automation::Peers::AutomationLiveSetting::Polite);
    scene_.KeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      if (args.Key() == Windows::System::VirtualKey::Escape) {
        args.Handled(true);
        Dismiss();
      }
    });
  }

  ~QuickView() { Close(); }

  HWND Open(void* context,
            RequestClose request,
            const RECT& source,
            bool external_actions = false,
            bool motion = false,
            const POINT* motion_origin = nullptr) {
    if (!owner_ || window_)
      return nullptr;
    external_actions_ = external_actions;
    motion_ = motion;
    motion_origin_ =
        motion_origin ? std::optional(*motion_origin) : std::nullopt;
    frame_ = {motion ? 0.0 : 1.0, true, !motion, !motion};
    if (motion)
      scene_.RenderTransform(scale_);
    else
      scene_.RenderTransform(nullptr);
    context_ = context;
    request_ = request;
    const auto module = GetModuleHandleW(nullptr);
    constexpr wchar_t kClass[] = L"AvenQuickView";
    WNDCLASSW type{};
    type.hInstance = module;
    type.lpfnWndProc = Procedure;
    type.lpszClassName = kClass;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      return nullptr;
    scrim_.SetClientBounds(source);
    if (!scrim_.Open(!motion_))
      return nullptr;
    window_ = CreateWindowExW(
        WS_EX_TOOLWINDOW | (motion_ ? WS_EX_NOREDIRECTIONBITMAP : 0), kClass,
        L"Quick View", WS_POPUP | WS_CLIPCHILDREN, 0, 0, 0, 0, owner_, nullptr,
        module, this);
    if (!window_) {
      Close();
      return nullptr;
    }
    try {
      island_ = Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource();
      island_.Initialize(Microsoft::UI::GetWindowIdFromWindow(window_));
      bridge_ = island_.SiteBridge();
      island_.Content(scene_);
      Position(source);
      if (motion_ && !Frame(frame_)) {
        Close();
        return nullptr;
      }
      bridge_.Show();
      SetOrigin(L"Quick View");
      UpdatePromotion(false, L"");
      ShowWindow(window_, SW_SHOW);
      return window_;
    } catch (const hresult_error&) {
      Close();
      return nullptr;
    }
  }

  void Close() {
    if (bridge_) {
      bridge_.Hide();
      island_.Content(nullptr);
      bridge_ = nullptr;
    }
    if (island_) {
      island_.Close();
      island_ = nullptr;
    }
    if (const auto window = std::exchange(window_, nullptr))
      DestroyWindow(window);
    scrim_.Close();
    request_ = nullptr;
    context_ = nullptr;
    viewport_ = {};
    geometry_.reset();
    external_actions_ = false;
    prompt_hidden_ = false;
    motion_ = false;
    motion_origin_.reset();
    surface_.Visibility(Visibility::Collapsed);
    scene_.RenderTransform(nullptr);
    scene_.Opacity(1);
    scene_.IsHitTestVisible(true);
    close_.IsEnabled(true);
    for (const auto& control :
         {DependencyObject(close_), DependencyObject(maximize_),
          DependencyObject(origin_)})
      Automation::AutomationProperties::SetAccessibilityView(
          control, Automation::Peers::AccessibilityView::Content);
  }

  void ClosePinned() {
    request_ = nullptr;
    context_ = nullptr;
    promote_ = nullptr;
    promote_context_ = nullptr;
    Close();
  }

  // The native owner controls prompt focus; background updates never activate.
  bool SetPromptPresentedWithoutActivation(bool presented) {
    if (!window_)
      return false;
    if (presented) {
      ShowWindow(window_, SW_HIDE);
      scrim_.Close();
      prompt_hidden_ = !IsWindowVisible(window_);
      return prompt_hidden_;
    }
    if (!scrim_.Open(!motion_))
      return false;
    if (!SetWindowPos(
            window_, HWND_TOP, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW)) {
      scrim_.Close();
      return false;
    }
    prompt_hidden_ = false;
    return true;
  }

  void Position(const RECT& source) {
    source_ = source;
    scrim_.SetClientBounds(source);
    Reposition();
  }

  void Reposition() {
    if (!window_)
      return;
    POINT origin{};
    if (!ClientToScreen(owner_, &origin))
      return;
    const int full_width = source_.right - source_.left;
    const int full_height = source_.bottom - source_.top;
    if (full_width <= 0 || full_height <= 0 || !bridge_)
      return;
    const int width = MulDiv(full_width, 75, 100);
    const int height = MulDiv(full_height, 95, 100);
    const int center_x = source_.left + (full_width - width) / 2;
    const int top = source_.top + (full_height - height) / 2;
    const auto dpi = GetDpiForWindow(owner_);
    if (!dpi)
      return;
    const auto px = [dpi](int dips) { return MulDiv(dips, dpi, 96); };
    const auto dip = [dpi](double pixels) { return pixels * 96.0 / dpi; };
    const int rail_width = px(kActionSize + 2 * kActionInset);
    const int rail_height = px(promote_ ? 2 * kActionSize + 3 * kActionInset
                                        : kActionSize + 2 * kActionInset);
    const int gap = px(kRailGap);
    const auto site =
        external_actions_
            ? Microsoft::UI::GetWindowFromWindowId(bridge_.WindowId())
            : nullptr;
    RECT owner{};
    const bool identity_fits =
        full_height - height >= px(kMinimumIdentityHeight);
    const bool can_shape =
        external_actions_ && site && GetParent(site) == window_ &&
        GetClientRect(owner_, &owner) && identity_fits && height >= rail_height;
    const bool right =
        can_shape && center_x + width + gap + rail_width <= owner.right;
    const bool left = !right && can_shape && center_x - gap - rail_width >= 0;
    const int header = std::min(px(kHeaderHeight), full_height - height);
    const Geometry candidate{width,
                             height,
                             header,
                             rail_width,
                             rail_height,
                             gap,
                             dpi,
                             left    ? RailSide::kLeft
                             : right ? RailSide::kRight
                                     : RailSide::kCompact};
    const bool layout_changed = !geometry_ || *geometry_ != candidate;
    if (layout_changed) {
      geometry_ = candidate;
      effective_side_ = candidate.side;
      if (candidate.side != RailSide::kCompact && !SetShape(site, candidate))
        effective_side_ = RailSide::kCompact;
      if (effective_side_ == RailSide::kCompact && external_actions_ && site &&
          GetParent(site) == window_) {
        SetWindowRgn(site, nullptr, TRUE);
        SetWindowRgn(window_, nullptr, TRUE);
      }
    }
    const bool vertical = effective_side_ != RailSide::kCompact;
    const int card_x =
        effective_side_ == RailSide::kLeft ? gap + rail_width : 0;
    const int rail_x = effective_side_ == RailSide::kLeft ? 0 : width + gap;
    const int header_height =
        vertical ? header : std::min(px(kHeaderHeight), height);
    const int card_height = height + (vertical ? header : 0);
    const int outer_width = width + (vertical ? gap + rail_width : 0);
    const int outer_x = origin.x + center_x - card_x;
    const int outer_y =
        origin.y +
        (vertical ? source_.top + (full_height - card_height) / 2 : top);
    viewport_ = {card_x, header_height, card_x + width, card_height};
    if (motion_) {
      surface_.Margin({dip(card_x), 0, 0, 0});
      surface_.Width(dip(width));
      surface_.Height(dip(card_height));
      scale_.CenterX(dip(card_x + width / 2.0));
      scale_.CenterY(dip(card_height / 2.0));
    }
    if (layout_changed) {
      ArrangeActions(vertical);
      header_.Margin({dip(card_x), 0, 0, 0});
      header_.Width(dip(width));
      header_.Height(dip(header_height));
      if (vertical) {
        rail_.Margin({dip(rail_x), dip(header), 0, 0});
        rail_.Width(dip(rail_width));
        rail_.Height(dip(rail_height));
      }
    }
    int move_x = 0, move_y = 0;
    if (motion_ && frame_.spatial) {
      const auto point = motion_origin_.value_or(
          POINT{source_.left + full_width / 2, source_.top + full_height / 2});
      move_x = static_cast<int>(
          std::lround((std::clamp(point.x, source_.left, source_.right) -
                       (outer_x - origin.x + card_x + width / 2.0)) *
                      (1 - frame_.progress)));
      move_y = static_cast<int>(
          std::lround((std::clamp(point.y, source_.top, source_.bottom) -
                       (outer_y - origin.y + card_height / 2.0)) *
                      (1 - frame_.progress)));
    }
    const RECT outer{outer_x + move_x, outer_y + move_y,
                     outer_x + move_x + outer_width,
                     outer_y + move_y + card_height};
    RECT actual{};
    bool positioned = true;
    if (GetWindowRect(window_, &actual) && !EqualRect(&outer, &actual)) {
      positioned =
          SetWindowPos(window_, nullptr, outer.left, outer.top, outer_width,
                       card_height, SWP_NOACTIVATE | SWP_NOZORDER) != FALSE;
    }
    scrim_.Place();
    if (layout_changed) {
      bridge_.MoveAndResize(
          {0, 0, outer_width,
           vertical || motion_ ? card_height : header_height});
      if (vertical)
        bridge_.MoveInZOrderAtTop();
    }
    if (motion_) {
      const double scale = frame_.spatial ? 0.08 + 0.92 * frame_.progress : 1;
      scale_.ScaleX(scale);
      scale_.ScaleY(scale);
      motion_valid_ =
          positioned &&
          SetMotionEnvelope(
              Microsoft::UI::GetWindowFromWindowId(bridge_.WindowId()),
              candidate, outer_width, card_height, header_height);
    }
  }

  bool Frame(PinnedQuickViewMotionFrame frame) {
    if (!window_ || !motion_ || !std::isfinite(frame.progress) ||
        frame.progress < 0 || frame.progress > 1 ||
        (frame.interactive && (!frame.revealed || frame.progress != 1)))
      return false;
    frame_ = frame;
    motion_valid_ = false;
    // Opacity and scale share XAML's render commit, without an opaque HWND
    // surface racing ahead of the transformed card.
    scene_.Opacity(frame.progress);
    surface_.Visibility(frame.revealed ? Visibility::Collapsed
                                       : Visibility::Visible);
    scene_.IsHitTestVisible(frame.interactive);
    close_.IsEnabled(frame.interactive);
    maximize_.IsEnabled(frame.interactive && promotion_ready_);
    const auto access = frame.interactive
                            ? Automation::Peers::AccessibilityView::Content
                            : Automation::Peers::AccessibilityView::Raw;
    Automation::AutomationProperties::SetAccessibilityView(close_, access);
    Automation::AutomationProperties::SetAccessibilityView(maximize_, access);
    Automation::AutomationProperties::SetAccessibilityView(origin_, access);
    if (frame.interactive)
      bridge_.Enable();
    else
      bridge_.Disable();
    Reposition();
    return motion_valid_;
  }

  bool SettleMotion() {
    if (!window_ || !motion_)
      return false;
    // Recover the immediate presentation in the same transparent island/page.
    if (!Frame({1, false, true, true}))
      return false;
    motion_ = false;
    scene_.RenderTransform(nullptr);
    geometry_.reset();
    Reposition();
    scrim_.SetOpacity(1);
    return true;
  }

  bool Viewport(HWND window, RECT& viewport) const {
    if (window != window_ || viewport_.right <= viewport_.left ||
        viewport_.bottom <= viewport_.top)
      return false;
    viewport = viewport_;
    return true;
  }

  bool OwnsInputSite(HWND target) const {
    if (!window_ || !bridge_ || !target)
      return false;
    const HWND site = Microsoft::UI::GetWindowFromWindowId(bridge_.WindowId());
    DWORD site_process = 0;
    DWORD target_process = 0;
    return site && GetParent(site) == window_ &&
           GetWindowThreadProcessId(site, &site_process) ==
               GetCurrentThreadId() &&
           site_process == GetCurrentProcessId() &&
           GetWindowThreadProcessId(target, &target_process) ==
               GetCurrentThreadId() &&
           target_process == GetCurrentProcessId() &&
           (target == site || IsChild(site, target));
  }

  void BindGlancePermission(const Button& anchor) {
    permission_ = anchor;
    permission_.HorizontalAlignment(HorizontalAlignment::Left);
    permission_.Height(kHeaderHeight);
    header_.Children().InsertAt(0, permission_);
  }

  void UpdatePermissionInset() {
    const bool pending =
        permission_ && permission_.Visibility() == Visibility::Visible;
    origin_.Margin({pending ? 34.0 : 10.0, 0,
                    vertical_ ? 10.0 : (promote_ ? 70.0 : 42.0), 0});
  }

  void SetOrigin(const wchar_t* origin) {
    origin_text_ = origin;
    RefreshHeader();
  }

  void BindPromotion(void* context, void (*promote)(void*)) {
    promote_context_ = context;
    promote_ = promote;
    maximize_.Visibility(promote ? Visibility::Visible : Visibility::Collapsed);
    if (window_) {
      geometry_.reset();
      Reposition();
    }
  }

  void UpdatePromotion(bool ready, const wchar_t* error) {
    promotion_ready_ = ready;
    maximize_.IsEnabled(ready && (!motion_ || frame_.interactive));
    promotion_error_ = error;
    RefreshHeader();
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    scene_.RequestedTheme(theme);
    header_.Background(Brush(surface));
    rail_.Background(Brush(surface));
    surface_.Background(Brush(surface));
  }

  void SetPromptPresented(bool presented) {
    if (!window_)
      return;
    if (presented) {
      prompt_hidden_ = true;
      ShowWindow(window_, SW_HIDE);
      scrim_.Close();
      SetActiveWindow(owner_);
    } else {
      prompt_hidden_ = false;
      scrim_.Open(!motion_);
      SetWindowPos(window_, HWND_TOP, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    }
  }

  bool open() const { return window_ != nullptr; }
  bool presented() const { return open() && !prompt_hidden_; }

 private:
  friend struct SidebarSpacesTest;
  static constexpr int kHeaderHeight = 24;
  static constexpr int kMinimumIdentityHeight = 18;

  static constexpr int kRailRadius = 9;
  static constexpr int kRailGap = 8;
  static constexpr int kActionSize = 28;
  static constexpr int kActionInset = 4;
  enum class RailSide { kCompact, kLeft, kRight };

  struct Geometry {
    int width, height, header, rail_width, rail_height, gap;
    UINT dpi;
    RailSide side;
    bool operator==(const Geometry&) const = default;
  };

  bool SetShape(HWND site, const Geometry& geometry) {
    const auto& [width, height, header, rail_width, rail_height, gap, dpi,
                 side] = geometry;
    const int card_x = side == RailSide::kLeft ? gap + rail_width : 0;
    const int rail_x = side == RailSide::kLeft ? 0 : width + gap;
    const RECT card{card_x, 0, card_x + width, height + header};
    const RECT identity{card_x, 0, card_x + width, header};
    const RECT rail{rail_x, header, rail_x + rail_width, header + rail_height};
    const int rail_radius = MulDiv(kRailRadius, dpi, 96);
    // Keep the one rectangular XAML site above Chromium, but clip it to its
    // two control surfaces so the exposed page still owns native hit testing.
    const bool parent_clipped = ApplyRegion(
        window_,
        MakeRegion(card, rail, MulDiv(appearance::kPageCornerRadius, dpi, 96),
                   rail_radius));
    const bool site_clipped =
        ApplyRegion(site, MakeRegion(identity, rail, 0, rail_radius));
    return parent_clipped && site_clipped;
  }

  bool SetMotionEnvelope(HWND site,
                         const Geometry& geometry,
                         int width,
                         int height,
                         int header) {
    if (!site || GetParent(site) != window_)
      return false;
    if (frame_.interactive && effective_side_ != RailSide::kCompact)
      return SetShape(site, geometry);
    // The host contributes no pixels. Keep transforms unclipped while inert;
    // the XAML card/rail and translucent native page own their visible bounds.
    return ApplyRegion(window_, CreateRectRgn(0, 0, width, height)) &&
           ApplyRegion(site,
                       CreateRectRgn(0, 0, width,
                                     frame_.interactive ? header : height));
  }

  static HRGN MakeRegion(RECT first,
                         RECT second,
                         int first_radius,
                         int second_radius) {
    const auto add = [](RECT rect, int radius) {
      return radius
                 ? CreateRoundRectRgn(rect.left, rect.top, rect.right + 1,
                                      rect.bottom + 1, radius * 2, radius * 2)
                 : CreateRectRgn(rect.left, rect.top, rect.right, rect.bottom);
    };
    const auto shape = add(first, first_radius);
    const auto extra = add(second, second_radius);
    const bool combined =
        shape && extra && CombineRgn(shape, shape, extra, RGN_OR) != ERROR;
    if (extra)
      DeleteObject(extra);
    if (!combined && shape)
      DeleteObject(shape);
    return combined ? shape : nullptr;
  }

  static bool ApplyRegion(HWND target, HRGN region) {
    if (region && SetWindowRgn(target, region, TRUE))
      return true;
    if (region)
      DeleteObject(region);
    return false;
  }

  void ArrangeActions(bool vertical) {
    if (vertical != vertical_) {
      if (vertical) {
        const unsigned offset = permission_ ? 1 : 0;
        header_.Children().RemoveAt(offset + 2);
        header_.Children().RemoveAt(offset + 1);
        actions_.Children().Append(close_);
        actions_.Children().Append(maximize_);
      } else {
        actions_.Children().Clear();
        header_.Children().Append(close_);
        header_.Children().Append(maximize_);
      }
      vertical_ = vertical;
      rail_.Visibility(vertical ? Visibility::Visible : Visibility::Collapsed);
    }
    close_.Height(vertical ? kActionSize : kHeaderHeight);
    maximize_.Height(vertical ? kActionSize : kHeaderHeight);
    maximize_.Margin({0, 0, vertical ? 0.0 : 28.0, 0});
    origin_.TextAlignment(vertical ? TextAlignment::Center
                                   : TextAlignment::Left);
    UpdatePermissionInset();
  }

  void RefreshHeader() {
    auto label = std::wstring(origin_text_);
    if (!promotion_error_.empty())
      label += L"  ·  " + std::wstring(promotion_error_);
    origin_.Text(label);
    Name(origin_, hstring(label));
    Controls::ToolTipService::SetToolTip(origin_, box_value(hstring(label)));
  }

  void Dismiss() {
    if (request_)
      request_(context_);
  }

  static LRESULT CALLBACK Procedure(HWND window,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
    if (message == WM_NCCREATE) {
      const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    auto* self =
        reinterpret_cast<QuickView*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self && self->motion_ && !self->frame_.interactive) {
      // Disabled child sites leave the existing scrim as the mouse target.
      if (message == WM_NCHITTEST)
        return HTTRANSPARENT;
      if (message == WM_KEYDOWN && !(GetKeyState(VK_MENU) & 0x8000) &&
          !(GetKeyState(VK_SHIFT) & 0x8000) &&
          !(GetKeyState(VK_LWIN) & 0x8000) &&
          !(GetKeyState(VK_RWIN) & 0x8000) &&
          ((wparam == VK_ESCAPE && !(GetKeyState(VK_CONTROL) & 0x8000)) ||
           (wparam == 'W' && (GetKeyState(VK_CONTROL) & 0x8000)))) {
        self->Dismiss();
        return 0;
      }
    }
    if (message == WM_CLOSE && self) {
      self->Dismiss();
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  HWND owner_;
  CommandScrim scrim_;
  HWND window_ = nullptr;
  Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource island_{nullptr};
  Microsoft::UI::Content::DesktopChildSiteBridge bridge_{nullptr};
  Grid scene_, header_;
  Border surface_, rail_;
  ScaleTransform scale_;
  StackPanel actions_;
  RECT viewport_{};
  std::optional<Geometry> geometry_;
  RailSide effective_side_ = RailSide::kCompact;
  bool prompt_hidden_ = false;
  bool external_actions_ = false;
  bool vertical_ = false;
  bool motion_ = false, motion_valid_ = true, promotion_ready_ = false;
  PinnedQuickViewMotionFrame frame_{1, false, true, true};
  std::optional<POINT> motion_origin_;
  TextBlock origin_;
  Button close_{nullptr};
  Button maximize_{nullptr};
  Button permission_{nullptr};
  hstring origin_text_, promotion_error_;
  RECT source_{};
  void* context_ = nullptr;
  RequestClose request_ = nullptr;
  void* promote_context_ = nullptr;
  void (*promote_)(void*) = nullptr;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_QUICK_VIEW_H_
