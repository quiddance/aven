#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_DRAG_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_DRAG_H_

#include <cmath>
#include <functional>
#include <memory>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// The button owns the gesture. A delayed native reply must still own this
// exact press and row. Release XAML capture only when handing off to OLE.
class DownloadDrag {
 public:
  using Event = RecentDownloads::Event;

  static std::shared_ptr<DownloadDrag> Attach(
      const Button& button,
      HWND owner,
      uint64_t token,
      std::function<uint64_t()> revision,
      std::function<void()> request) {
    auto drag = std::make_shared<DownloadDrag>();
    drag->owner_ = owner;
    drag->token_ = token;
    drag->source_ = make_weak(button);
    drag->revision_ = std::move(revision);
    button.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(Input::PointerEventHandler(
            [drag](auto&& sender, const Input::PointerRoutedEventArgs& args) {
              drag->Reset();
              ++drag->epoch_;
              drag->consumed_ = false;
              if (args.Pointer().PointerDeviceType() !=
                      Microsoft::UI::Input::PointerDeviceType::Mouse ||
                  args.KeyModifiers() !=
                      Windows::System::VirtualKeyModifiers::None)
                return;
              const auto button = sender.template as<Button>();
              const auto point = args.GetCurrentPoint(button);
              if (!point.Properties().IsLeftButtonPressed() ||
                  !(drag->version_ = drag->revision_()))
                return;
              drag->pointer_ = args.Pointer();
              drag->time_ = point.Timestamp();
              drag->start_ = point.Position();
              if (!drag->Captured(button) &&
                  !button.CapturePointer(args.Pointer()))
                drag->Reset();
            })),
        true);
    button.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(Input::PointerEventHandler(
            [drag, request = std::move(request)](
                auto&& sender, const Input::PointerRoutedEventArgs& args) {
              if (!drag->Matches(args) || drag->consumed_)
                return;
              const auto button = sender.template as<Button>();
              const auto point = args.GetCurrentPoint(button);
              if (point.Timestamp() < drag->time_ ||
                  !point.Properties().IsLeftButtonPressed() ||
                  !drag->Captured(button))
                return;
              const auto dpi = GetDpiForWindow(drag->owner_);
              const auto delta = point.Position();
              if (dpi &&
                  std::abs(delta.X - drag->start_.X) * dpi / 96 <
                      GetSystemMetricsForDpi(SM_CXDRAG, dpi) &&
                  std::abs(delta.Y - drag->start_.Y) * dpi / 96 <
                      GetSystemMetricsForDpi(SM_CYDRAG, dpi))
                return;
              args.Handled(true);
              drag->consumed_ = true;
              if (!dpi || drag->revision_() != drag->version_)
                return;
              active_ = drag;
              drag->ticket_ = ++next_;
              request();
            })),
        true);
    for (const auto& event : {UIElement::PointerReleasedEvent(),
                              UIElement::PointerCaptureLostEvent(),
                              UIElement::PointerCanceledEvent()}) {
      button.AddHandler(
          event,
          box_value(Input::PointerEventHandler(
              [drag](auto&&, const Input::PointerRoutedEventArgs& args) {
                if (drag->Matches(args) && !drag->handed_off_) {
                  drag->Reset();
                  // Button may raise Click later in this release dispatch.
                  drag->ClearAfterRelease(drag);
                }
              })),
          true);
    }
    button.Unloaded([drag](auto&&, auto&&) {
      drag->Reset();
      drag->consumed_ = false;
    });
    return drag;
  }

  bool consumed() const { return consumed_; }

  static bool Active(HWND owner) {
    const auto drag = active_.lock();
    return drag && drag->owner_ == owner && drag->ticket_ &&
           (drag->handed_off_ || (GetAsyncKeyState(VK_LBUTTON) & 0x8000));
  }

  static uint64_t Check(HWND owner, const RecentDownloads& query) {
    const auto drag = active_.lock();
    if (!drag || drag->owner_ != owner || drag->token_ != query.token ||
        !drag->ticket_ || (query.ticket && drag->ticket_ != query.ticket))
      return 0;
    if (query.event == Event::kEndDrag) {
      if (drag->handed_off_) {
        drag->Reset();
        drag->ClearAfterRelease(drag);
      }
      return 0;
    }
    const auto button = drag->source_.get();
    if (!button || !button.IsLoaded() || !button.IsEnabled() ||
        !drag->version_ || drag->revision_() != drag->version_)
      return 0;
    if (query.event == Event::kDragging)
      return drag->handed_off_ ? drag->ticket_ : 0;
    if (drag->handed_off_ || !drag->Captured(button) ||
        !(GetAsyncKeyState(VK_LBUTTON) & 0x8000))
      return 0;
    if (query.event == Event::kStartDrag) {
      drag->handed_off_ = true;
      button.ReleasePointerCapture(drag->pointer_);
      return drag->ticket_ == query.ticket && drag->handed_off_ ? query.ticket
                                                                : 0;
    }
    return drag->ticket_;
  }

 private:
  bool Matches(const Input::PointerRoutedEventArgs& args) const {
    return pointer_ && pointer_.PointerId() == args.Pointer().PointerId();
  }

  bool Captured(const Button& button) const {
    if (const auto captures = button.PointerCaptures())
      for (const auto& pointer : captures)
        if (pointer_ && pointer.PointerId() == pointer_.PointerId())
          return true;
    return false;
  }

  void ClearAfterRelease(const std::shared_ptr<DownloadDrag>& self) {
    if (!consumed_)
      return;
    const auto source = source_.get();
    if (!source || !source.DispatcherQueue().TryEnqueue([self, epoch = epoch_] {
          if (self->epoch_ == epoch)
            self->consumed_ = false;
        }))
      consumed_ = false;
  }

  void Reset() {
    ticket_ = 0;
    pointer_ = nullptr;
    handed_off_ = false;
  }

  inline static thread_local std::weak_ptr<DownloadDrag> active_;
  inline static thread_local uint64_t next_ = 0;
  weak_ref<Button> source_;
  std::function<uint64_t()> revision_;
  HWND owner_ = nullptr;
  uint64_t epoch_ = 0, token_ = 0, version_ = 0, ticket_ = 0, time_ = 0;
  Input::Pointer pointer_{nullptr};
  Windows::Foundation::Point start_{};
  bool consumed_ = false, handed_off_ = false;
};

}  // namespace aven::winui

#endif
