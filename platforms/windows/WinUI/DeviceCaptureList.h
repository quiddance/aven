#ifndef AVEN_WINDOWS_WINUI_DEVICE_CAPTURE_LIST_H_
#define AVEN_WINDOWS_WINUI_DEVICE_CAPTURE_LIST_H_

#include <algorithm>
#include <span>
#include <vector>

#include "../chromium/device_capture_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class DeviceCaptureList {
 public:
  DeviceCaptureList() {
    Name(scroll_, L"Camera and microphone activity");
    scroll_.Visibility(Visibility::Collapsed);
    scroll_.Margin({8, 2, 8, 2});
    scroll_.HorizontalScrollMode(ScrollMode::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    scroll_.IsTabStop(false);
    scroll_.Content(list_);
  }

  ScrollViewer Root() const { return scroll_; }

  void Update(const SidebarStyle& style,
              void* context,
              DeviceCaptureCallback action,
              std::span<const DeviceCaptureDisplay> sources) {
    // Keep surviving buttons and their keyboard focus during unrelated
    // updates. Removed buttons can only send their old, expired ticket.
    auto children = list_.Children();
    const auto remove = [&](size_t i) {
      children.RemoveAt(static_cast<uint32_t>(i));
      rows_.erase(rows_.begin() + i);
    };
    for (size_t i = rows_.size(); i > 0; --i) {
      if (std::ranges::find(sources, rows_[i - 1].ticket,
                            &DeviceCaptureDisplay::ticket) == sources.end())
        remove(i - 1);
    }
    for (size_t i = 0; i < sources.size(); ++i) {
      const auto& source = sources[i];
      if (i == rows_.size() || rows_[i].ticket != source.ticket) {
        const auto old = std::ranges::find(rows_, source.ticket, &Row::ticket);
        if (old != rows_.end())
          remove(static_cast<size_t>(old - rows_.begin()));
        Row row(style, source, context, action);
        row.root.SizeChanged([viewport = make_weak(scroll_),
                              panel = make_weak(list_)](auto&&, auto&&) {
          const auto scroll = viewport.get();
          const auto list = panel.get();
          if (scroll && list)
            Fit(scroll, list);
        });
        children.InsertAt(static_cast<uint32_t>(i), row.root);
        rows_.insert(rows_.begin() + i, std::move(row));
      }
      rows_[i].Describe(source);
    }
    scroll_.Visibility(rows_.empty() ? Visibility::Collapsed
                                     : Visibility::Visible);
    Fit(scroll_, list_);
  }

 private:
  static void Fit(const ScrollViewer& scroll, const StackPanel& list) {
    const auto children = list.Children();
    double height = 0;
    for (uint32_t i = 0; i < std::min(2u, children.Size()); ++i)
      height += std::max(44.0, children.GetAt(i).as<Grid>().ActualHeight());
    scroll.MaxHeight(height);
  }

  struct Row {
    uint64_t ticket;
    Grid root;
    Button select, stop;
    TextBlock title, host;

    Row(const SidebarStyle& style,
        const DeviceCaptureDisplay& source,
        void* context,
        DeviceCaptureCallback action)
        : ticket(source.ticket),
          select(style.MakeButton(L"Switch to tab")),
          stop(style.MakeButton(L"Stop capture")) {
      root.MinHeight(44);
      root.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({1, GridUnitType::Auto});
      root.ColumnDefinitions().Append(trailing);
      select.HorizontalAlignment(HorizontalAlignment::Stretch);
      select.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      select.Padding({4, 2, 4, 2});
      StackPanel symbols;
      symbols.Orientation(Orientation::Horizontal);
      symbols.Spacing(2);
      if (source.bits & 1)
        symbols.Children().Append(NamedGlyph(L"camera", 14));
      if (source.bits & 2)
        symbols.Children().Append(NamedGlyph(L"microphone", 14));
      symbols.VerticalAlignment(VerticalAlignment::Center);
      Grid label;
      ColumnDefinition leading;
      leading.Width({1, GridUnitType::Auto});
      label.ColumnDefinitions().Append(leading);
      label.ColumnDefinitions().Append(ColumnDefinition());
      label.ColumnSpacing(6);
      label.Children().Append(symbols);
      StackPanel text;
      title.TextTrimming(TextTrimming::CharacterEllipsis);
      host.TextTrimming(TextTrimming::CharacterEllipsis);
      title.FontSize(13);
      host.FontSize(11);
      host.Foreground(style.secondary());
      text.Children().Append(title);
      text.Children().Append(host);
      Grid::SetColumn(text, 1);
      label.Children().Append(text);
      select.Content(label);
      stop.Content(box_value(L"Stop"));
      stop.Padding({6, 2, 6, 2});
      Grid::SetColumn(stop, 1);
      root.Children().Append(select);
      root.Children().Append(stop);
      select.Click([context, action, token = ticket](auto&&, auto&&) {
        action(context, token, DeviceCaptureAction::kSelect);
      });
      stop.Click([context, action, token = ticket](auto&&, auto&&) {
        action(context, token, DeviceCaptureAction::kStop);
      });
    }

    void Describe(const DeviceCaptureDisplay& source) {
      title.Text(source.title);
      host.Text(source.host);
      host.Visibility(*source.host ? Visibility::Visible
                                   : Visibility::Collapsed);
      std::wstring name(source.devices);
      name += L" · ";
      name += source.title;
      if (*source.host)
        name += std::wstring(L" · ") + source.host;
      const hstring show_label(L"Switch to tab · " + name);
      const hstring stop_label(L"Stop " + name);
      Name(select, show_label);
      Name(stop, stop_label);
      ToolTipService::SetToolTip(select, box_value(show_label));
      ToolTipService::SetToolTip(stop, box_value(stop_label));
    }
  };

  ScrollViewer scroll_;
  StackPanel list_;
  std::vector<Row> rows_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DEVICE_CAPTURE_LIST_H_
