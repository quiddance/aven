#ifndef AVEN_WINDOWS_WINUI_READER_VIEW_H_
#define AVEN_WINDOWS_WINUI_READER_VIEW_H_

#include <memory>
#include <utility>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include "../chromium/page_actions_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// A windowed surface covers just the Chromium pane. The source page remains
// mounted, including its scroll position and any in-progress edits.
class ReaderView {
 public:
  ~ReaderView() { Close(); }

  bool OwnsPopup(const UIElement& child) const {
    return body_ && body_ == child;
  }

  void Close() {
    lifetime_.reset();
    if (auto popup = std::exchange(popup_, nullptr)) {
      popup.IsOpen(false);
      popup.Child(nullptr);
    }
    body_ = nullptr;
  }

  void Theme(ElementTheme theme, bool contrast) {
    if (!body_)
      return;
    using Windows::UI::ViewManagement::UIColorType;
    using Windows::UI::ViewManagement::UISettings;
    body_.RequestedTheme(contrast ? ElementTheme::Default : theme);
    body_.Background(
        contrast ? Brush(UISettings().GetColorValue(UIColorType::Background))
        : theme == ElementTheme::Dark ? Brush({255, 30, 30, 30})
                                      : Brush({255, 252, 251, 248}));
  }

  bool Layout(const ReaderDisplay& data) {
    if (!popup_ || !body_)
      return false;
    popup_.HorizontalOffset(data.x);
    popup_.VerticalOffset(data.y);
    body_.Width(data.width);
    body_.Height(data.height);
    return true;
  }

  bool Show(const ReaderDisplay& data,
            const ReaderBlockDisplay* blocks,
            const Button& anchor,
            void* context,
            PageActionCallback action,
            bool contrast) {
    Close();
    if (!action || !anchor.XamlRoot() || !data.title || !data.host || !blocks ||
        !data.count || data.count > 400)
      return false;
    lifetime_ = std::make_shared<int>(0);
    const auto exit = [weak = std::weak_ptr(lifetime_), action, context]() {
      if (!weak.expired())
        action(context, PageAction::kExitReader);
    };
    body_ = Grid();
    Name(body_, L"Reader Mode");
    Theme(anchor.ActualTheme(), contrast);
    RowDefinition header;
    header.Height({1, GridUnitType::Auto});
    body_.RowDefinitions().Append(header);
    body_.RowDefinitions().Append(RowDefinition());

    Grid bar;
    bar.Padding({18, 8, 12, 8});
    bar.ColumnSpacing(8);
    bar.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition trailing;
    trailing.Width({1, GridUnitType::Auto});
    bar.ColumnDefinitions().Append(trailing);
    TextBlock source;
    source.Text(data.host);
    source.TextTrimming(TextTrimming::CharacterEllipsis);
    source.VerticalAlignment(VerticalAlignment::Center);
    bar.Children().Append(source);
    Button close;
    Name(close, L"Exit Reader");
    close.Content(Glyph(L"\uE711", 13));
    ToolTipService::SetToolTip(close, box_value(L"Exit Reader"));
    close.Click([exit](auto&&, auto&&) { exit(); });
    Grid::SetColumn(close, 1);
    bar.Children().Append(close);
    body_.Children().Append(bar);

    StackPanel column;
    column.MaxWidth(736);
    column.Padding({28, 24, 28, 52});
    column.Spacing(19);
    const auto append = [&](const wchar_t* text, double size, uint16_t weight) {
      TextBlock block;
      block.FontFamily(FontFamily(L"Georgia"));
      block.FontSize(size);
      block.FontWeight(Windows::UI::Text::FontWeight{weight});
      block.TextWrapping(TextWrapping::Wrap);
      block.IsTextSelectionEnabled(true);
      block.LineHeight(size * 1.45);
      block.Text(text);
      column.Children().Append(block);
    };
    if (*data.title)
      append(data.title, 38, 700);
    for (size_t i = 0; i < data.count; ++i) {
      const auto& row = blocks[i];
      append(row.text, row.heading ? 23 : 19, row.heading ? 600 : 400);
    }
    ScrollViewer scroll;
    Name(scroll, L"Article");
    scroll.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    scroll.Content(column);
    Grid::SetRow(scroll, 1);
    body_.Children().Append(scroll);
    body_.PreviewKeyDown([exit](auto&&, const Input::KeyRoutedEventArgs& e) {
      if (e.Key() == Windows::System::VirtualKey::Escape) {
        e.Handled(true);
        exit();
      }
    });

    Controls::Primitives::Popup popup;
    popup.XamlRoot(anchor.XamlRoot());
    popup.ShouldConstrainToRootBounds(false);
    popup.IsLightDismissEnabled(false);
    popup.Child(body_);
    popup.Closed([exit](auto&&, auto&&) { exit(); });
    popup_ = popup;
    Layout(data);
    popup.IsOpen(true);
    if (!scroll.Focus(FocusState::Programmatic))
      close.Focus(FocusState::Programmatic);
    return popup.IsOpen() && !popup.IsConstrainedToRootBounds();
  }

 private:
  std::shared_ptr<int> lifetime_;
  Controls::Primitives::Popup popup_{nullptr};
  Grid body_{nullptr};
};

}  // namespace aven::winui
#endif
