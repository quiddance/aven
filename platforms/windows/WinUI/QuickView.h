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
            bool external_actions = false) {
    if (!owner_ || window_)
      return nullptr;
    external_actions_ = external_actions;
    context_ = context;
    request_ = request;
    const auto module = GetModuleHandleW(nullptr);
    constexpr wchar_t kClass[] = L"AvenQuickView";
    WNDCLASSW type{};
    type.hInstance = module;
    type.lpfnWndProc = Procedure;
    type.lpszClassName = kClass;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.hbrBackground = static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH));
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      return nullptr;
    if (!scrim_.Open())
      return nullptr;
    window_ = CreateWindowExW(WS_EX_TOOLWINDOW, kClass, L"Quick View",
                              WS_POPUP | WS_CLIPCHILDREN, 0, 0, 0, 0, owner_,
                              nullptr, module, this);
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
  }

  void Position(const RECT& source) {
    source_ = source;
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
    const auto dip = [dpi](int pixels) { return pixels * 96.0 / dpi; };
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
    const RECT outer{outer_x, outer_y, outer_x + outer_width,
                     outer_y + card_height};
    RECT actual{};
    if (GetWindowRect(window_, &actual) && !EqualRect(&outer, &actual)) {
      SetWindowPos(window_, nullptr, outer_x, outer_y, outer_width, card_height,
                   SWP_NOACTIVATE | SWP_NOZORDER);
    }
    scrim_.Place();
    if (layout_changed) {
      bridge_.MoveAndResize(
          {0, 0, outer_width, vertical ? card_height : header_height});
      if (vertical)
        bridge_.MoveInZOrderAtTop();
    }
  }

  bool Viewport(HWND window, RECT& viewport) const {
    if (window != window_ || viewport_.right <= viewport_.left ||
        viewport_.bottom <= viewport_.top)
      return false;
    viewport = viewport_;
    return true;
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
    maximize_.IsEnabled(ready);
    promotion_error_ = error;
    RefreshHeader();
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    scene_.RequestedTheme(theme);
    header_.Background(Brush(surface));
    rail_.Background(Brush(surface));
  }

  void SetPromptPresented(bool presented) {
    if (!window_)
      return;
    if (presented) {
      ShowWindow(window_, SW_HIDE);
      scrim_.Close();
      SetActiveWindow(owner_);
    } else {
      scrim_.Open();
      SetWindowPos(window_, HWND_TOP, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    }
  }

  bool open() const { return window_ != nullptr; }

 private:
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
        header_.Children().RemoveAt(2);
        header_.Children().RemoveAt(1);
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
    origin_.Margin({10, 0, vertical ? 10.0 : (promote_ ? 70.0 : 42.0), 0});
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
  Border rail_;
  StackPanel actions_;
  RECT viewport_{};
  std::optional<Geometry> geometry_;
  RailSide effective_side_ = RailSide::kCompact;
  bool external_actions_ = false;
  bool vertical_ = false;
  TextBlock origin_;
  Button close_{nullptr};
  Button maximize_{nullptr};
  hstring origin_text_, promotion_error_;
  RECT source_{};
  void* context_ = nullptr;
  RequestClose request_ = nullptr;
  void* promote_context_ = nullptr;
  void (*promote_)(void*) = nullptr;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_QUICK_VIEW_H_
