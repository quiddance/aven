#ifndef AVEN_WINDOWS_WINUI_TAB_MIDDLE_CLICK_H_
#define AVEN_WINDOWS_WINUI_TAB_MIDDLE_CLICK_H_

#include <cstdint>
#include <functional>
#include <memory>
#include <utility>

#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>

namespace aven::winui {

using namespace winrt;

// A recycled face may still receive the release of an earlier press. Ask for
// its current nonzero identity twice and consume the gesture before dispatch.
class TabMiddleClick {
 public:
  TabMiddleClick(std::function<uint64_t()> target,
                 std::function<void(uint64_t)> close)
      : target_(std::move(target)), close_(std::move(close)) {}

  bool Press(uint32_t pointer) {
    pointer_ = pointer;
    ticket_ = target_();
    return ticket_ != 0;
  }

  void Cancel(uint32_t pointer) {
    if (pointer_ == pointer)
      ticket_ = 0;
  }

  void Release(uint32_t pointer) {
    if (pointer != pointer_)
      return;
    const auto ticket = std::exchange(ticket_, 0);
    if (ticket && target_() == ticket)
      close_(ticket);
  }

  void Attach(const Microsoft::UI::Xaml::FrameworkElement& face) && {
    using namespace Microsoft::UI::Xaml;
    using namespace Microsoft::UI::Xaml::Input;
    auto click = std::make_shared<TabMiddleClick>(std::move(*this));
    // Listen through the child buttons without synthesizing a Click, moving
    // focus, taking capture, or handling left/right/touch input.
    const PointerEventHandler handle(
        [click](const auto& sender, const PointerRoutedEventArgs& args) {
          const auto pointer = args.Pointer();
          if (pointer.PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Mouse)
            return;
          const auto id = pointer.PointerId();
          const auto element = sender.template as<FrameworkElement>();
          const auto point = args.GetCurrentPoint(element);
          const auto properties = point.Properties();
          const auto kind = properties.PointerUpdateKind();
          using Update = decltype(properties.PointerUpdateKind());
          const auto position = point.Position();
          if (properties.IsLeftButtonPressed() ||
              properties.IsRightButtonPressed() ||
              properties.IsXButton1Pressed() ||
              properties.IsXButton2Pressed() || position.X < 0 ||
              position.Y < 0 || position.X >= element.ActualWidth() ||
              position.Y >= element.ActualHeight()) {
            click->Cancel(id);
          } else if (kind == Update::MiddleButtonPressed) {
            if (click->Press(id))
              args.Handled(true);
          } else if (kind == Update::MiddleButtonReleased && click->ticket_ &&
                     click->pointer_ == id) {
            args.Handled(true);
            click->Release(id);
          } else {
            click->Cancel(id);
          }
        });
    face.AddHandler(UIElement::PointerPressedEvent(), box_value(handle), true);
    face.AddHandler(UIElement::PointerReleasedEvent(), box_value(handle), true);
    const PointerEventHandler cancel(
        [click](auto&&, const PointerRoutedEventArgs& args) {
          click->Cancel(args.Pointer().PointerId());
        });
    face.AddHandler(UIElement::PointerCanceledEvent(), box_value(cancel), true);
    face.AddHandler(UIElement::PointerCaptureLostEvent(), box_value(cancel),
                    true);
    face.PointerExited(cancel);
  }

 private:
  std::function<uint64_t()> target_;
  std::function<void(uint64_t)> close_;
  uint32_t pointer_ = 0;
  uint64_t ticket_ = 0;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_TAB_MIDDLE_CLICK_H_
