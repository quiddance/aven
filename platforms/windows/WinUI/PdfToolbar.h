#ifndef AVEN_WINDOWS_WINUI_PDF_TOOLBAR_H_
#define AVEN_WINDOWS_WINUI_PDF_TOOLBAR_H_

#include <memory>
#include <optional>
#include <utility>
#include <string>
#include <string_view>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Windows.System.h>

#include "../chromium/pdf_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// A TextBox can receive arbitrary paste input. Reject partial parses and
// values beyond the current document before converting back to int.
inline int PdfPageNumber(std::wstring_view text, int count) {
  int64_t page = 0;
  for (wchar_t digit : text) {
    if (digit < L'0' || digit > L'9')
      return 0;
    page = page * 10 + digit - L'0';
    if (page > count)
      return 0;
  }
  return static_cast<int>(page);
}

// One toolbar per presented document. Removing the toolbar invalidates all
// open menus and deferred actions, even if the same PDF is later reselected.
class PdfToolbar : public std::enable_shared_from_this<PdfToolbar> {
 public:
  PdfToolbar(void* owner, PdfCommand command)
      : owner_(owner), command_(command) {}

  uint64_t document() const { return state_.document; }

  // The document owner supplies the file action. Inline documents save a
  // copy. A verified local preview can instead reveal its original file.
  ScrollViewer Build(Symbol file_icon = Symbol::Download,
                     const hstring& file_label = L"Save PDF") {
    row_.Orientation(Orientation::Horizontal);
    row_.Spacing(4);
    row_.HorizontalAlignment(HorizontalAlignment::Center);
    row_.VerticalAlignment(VerticalAlignment::Center);
    Name(row_, L"PDF controls");
    previous_ = Icon(Symbol::Previous, L"Previous page");
    Step(previous_, -1);
    Name(page_, L"Page number");
    page_.Width(68);
    page_.MinWidth(40);
    page_.Padding({5, 4, 5, 4});
    page_.TextAlignment(TextAlignment::Center);
    page_.GotFocus([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->page_.SelectAll();
    });
    page_.TextChanged([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->editing_ = self->page_.Text() != to_hstring(self->state_.page);
    });
    page_.LostFocus([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->ResetPage();
    });
    page_.PreviewKeyDown(
        [weak = weak_from_this()](
            auto&&,
            const Microsoft::UI::Xaml::Input::KeyRoutedEventArgs& args) {
          using Windows::System::VirtualKey;
          if (args.Key() != VirtualKey::Enter &&
              args.Key() != VirtualKey::Escape)
            return;
          if (auto self = weak.lock()) {
            args.Handled(true);
            int value = PdfPageNumber(self->page_.Text(), self->state_.count);
            self->ResetPage();
            self->page_.SelectAll();
            if (value && args.Key() == VirtualKey::Enter)
              self->Post(PdfAction::kPage, value);
          }
        });
    row_.Children().Append(page_);
    count_.VerticalAlignment(VerticalAlignment::Center);
    row_.Children().Append(count_);
    next_ = Icon(Symbol::Next, L"Next page");
    Step(next_, 1);
    out_ = Icon(Symbol::Remove, L"Zoom out");
    out_.Click(Click(PdfAction::kOut));
    zoom_ = Add(L"Zoom and fit");
    MenuFlyout zoom;
    Menu(zoom, L"Zoom in", PdfAction::kIn);
    Menu(zoom, L"Zoom out", PdfAction::kOut);
    Menu(zoom, L"Fit page", PdfAction::kFit);
    Menu(zoom, L"Fit width", PdfAction::kWidth);
    for (int percent : {50, 75, 100, 125, 150, 200, 300, 400})
      Menu(zoom, to_hstring(percent) + L"%", PdfAction::kZoom, percent);
    BindMenu(zoom_, zoom);
    in_ = Icon(Symbol::Add, L"Zoom in");
    in_.Click(Click(PdfAction::kIn));
    save_ = Icon(file_icon, file_label);
    save_.Click(Click(PdfAction::kDownload));
    auto actions = Icon(Symbol::More, L"More PDF actions");
    MenuFlyout more;
    sidebar_ = Menu(more, L"Show thumbnails", PdfAction::kSidebar);
    Menu(more, L"Rotate left", PdfAction::kRotate);
    print_ = Menu(more, L"Print", PdfAction::kPrint);
    BindMenu(actions, more);
    ScrollViewer scroll;
    scroll.HorizontalScrollMode(ScrollMode::Enabled);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Hidden);
    scroll.VerticalScrollMode(ScrollMode::Disabled);
    scroll.HorizontalContentAlignment(HorizontalAlignment::Center);
    scroll.VerticalContentAlignment(VerticalAlignment::Center);
    scroll.Content(row_);
    return scroll;
  }

  bool CancelPageEdit() {
    if (!editing_ ||
        page_.FocusState() == Microsoft::UI::Xaml::FocusState::Unfocused)
      return false;
    ResetPage();
    page_.SelectAll();
    return true;
  }

  void Layout(double width) {
    available_width_ = width;
    if (state_.pane_width > 0 && state_.pane_width < width)
      width = state_.pane_width;
    const auto arrows =
        width < 424 ? Visibility::Collapsed : Visibility::Visible;
    previous_.Visibility(arrows);
    next_.Visibility(arrows);
    const auto steps =
        width < 342 ? Visibility::Collapsed : Visibility::Visible;
    in_.Visibility(steps);
    out_.Visibility(steps);
  }

  void Update(const PdfDisplay& state) {
    state_ = state;
    Layout(available_width_);
    if (!editing_)
      ResetPage();
    previous_.IsEnabled(state.page > 1);
    next_.IsEnabled(state.page < state.count);
    count_.Text(L"/ " + to_hstring(state.count));
    Name(count_, L"of " + to_hstring(state.count) + L" pages");
    zoom_.Content(box_value(to_hstring(state.zoom) + L"%"));
    Name(zoom_, L"Zoom and fit, " + to_hstring(state.zoom) + L" percent");
    sidebar_.Text(state.sidebar ? L"Hide thumbnails" : L"Show thumbnails");
    print_.IsEnabled(state.can_print);
    save_.IsEnabled(state.can_download);
  }

 private:
  void ResetPage() {
    editing_ = false;
    if (page_.Text() != to_hstring(state_.page))
      page_.Text(to_hstring(state_.page));
  }

  void Post(PdfAction action, int value) {
    row_.DispatcherQueue().TryEnqueue([weak = weak_from_this(), action, value] {
      if (auto self = weak.lock())
        self->command_(self->owner_, self->document(), action, value);
    });
  }

  void Step(const Button& button, int step) {
    button.Click([weak = weak_from_this(), step](auto&&, auto&&) {
      if (auto self = weak.lock()) {
        const auto& state = self->state_;
        if ((step == 1 && state.page < state.count) ||
            (step == -1 && state.page > 1))
          self->Post(PdfAction::kPage, state.page + step);
      }
    });
  }

  RoutedEventHandler Click(PdfAction action, int value = 0) {
    return [weak = weak_from_this(), action, value](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Post(action, value);
    };
  }

  // The owner refuses commands while a popup can still consume input.
  // Wait for the actual close event, including when menu motion is enabled.
  void BindMenu(const Button& button, const MenuFlyout& menu) {
    menu.Closed([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock()) {
        if (auto action = std::exchange(self->pending_, std::nullopt))
          self->Post(action->first, action->second);
      }
    });
    button.Flyout(menu);
  }

  MenuFlyoutItem Menu(const MenuFlyout& menu,
                      const hstring& name,
                      PdfAction action,
                      int value = 0) {
    MenuFlyoutItem item;
    item.Text(name);
    item.Click([weak = weak_from_this(), action, value](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->pending_.emplace(action, value);
    });
    menu.Items().Append(item);
    return item;
  }

  Button Add(const hstring& name) {
    Button button;
    Name(button, name);
    ToolTipService::SetToolTip(button, box_value(name));
    button.Padding({7, 4, 7, 4});
    button.MinWidth(32);
    button.MinHeight(32);
    row_.Children().Append(button);
    return button;
  }

  Button Icon(Symbol icon, const hstring& name) {
    auto button = Add(name);
    button.Content(SymbolIcon(icon));
    return button;
  }

  void* owner_;
  PdfCommand command_;
  PdfDisplay state_;
  std::optional<std::pair<PdfAction, int>> pending_;
  StackPanel row_;
  TextBox page_;
  TextBlock count_;
  Button previous_{nullptr}, next_{nullptr}, out_{nullptr}, in_{nullptr},
      zoom_{nullptr}, save_{nullptr};
  MenuFlyoutItem print_{nullptr}, sidebar_{nullptr};
  double available_width_ = 0;
  bool editing_ = false;
};

}  // namespace aven::winui

#endif
