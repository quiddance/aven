#ifndef AVEN_WINDOWS_ESSENTIAL_PREVIEW_H_
#define AVEN_WINDOWS_ESSENTIAL_PREVIEW_H_

#include "IntegrationView.h"

namespace aven::winui {
struct SidebarSpacesTest;
}

namespace aven::winui::integrations {
class Preview : public std::enable_shared_from_this<Preview> {
 public:
  Preview(const SidebarStyle& style, Windows::UI::Color surface)
      : style_(style), surface_(Brush(surface)) {}

  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    surface_.Color(surface);
    body_.RequestedTheme(theme);
  }

  ~Preview() {
    delay_.Stop();
    refresh_.Stop();
    if (flyout_.IsOpen())
      flyout_.Hide();
  }

  void Attach(const Button& anchor,
              const Grid& cell,
              const hstring& id,
              Query query,
              std::function<void(const Button&)> select) {
    select_ = std::move(select);
    query_ = std::move(query);
    id_ = id;
    const auto self = weak_from_this();
    anchor_ = make_weak(anchor);
    // Chromium occupies a separate child HWND. As in Downloads, let WinUI
    // host the flyout outside the clipped XAML island.
    flyout_.ShouldConstrainToRootBounds(false);
    Style presenter{xaml_typename<FlyoutPresenter>()};
    auto setters = presenter.Setters();
    setters.Append(Setter(Control::BackgroundProperty(), surface_));
    setters.Append(Setter(Control::BorderBrushProperty(), style_.divider()));
    setters.Append(Setter(Control::PaddingProperty(), box_value(Thickness{})));
    setters.Append(
        Setter(Control::CornerRadiusProperty(), box_value(Radius(16))));
    flyout_.FlyoutPresenterStyle(presenter);
    body_.Background(style_.clear());
    flyout_.Content(body_);
    flyout_.Closed([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->delay_.Stop();
        item->refresh_.Stop();
        item->age_ = nullptr;
        item->last_.clear();
        item->editing_ = false;
        item->inside_ = false;
        item->body_.Children().Clear();
      }
    });
    delay_.Tick([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->delay_.Stop();
        auto button = item->anchor_.get();
        if (!button || item->editing_)
          return;
        if (item->over_ && !item->flyout_.IsOpen() && !button.IsPressed() &&
            button.IsLoaded())
          item->Show(false);
        else if (!item->over_ && !item->inside_)
          item->flyout_.Hide();
      }
    });
    anchor.PointerEntered(
        [self](auto&&, const Input::PointerRoutedEventArgs& event) {
          if (auto item = self.lock()) {
            if (event.Pointer().IsInContact())
              return;
            item->Enter();
          }
        });
    anchor.PointerExited([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->over_ = false;
        item->Schedule();
      }
    });
    anchor.Unloaded([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->over_ = false;
        item->delay_.Stop();
        item->refresh_.Stop();
        item->flyout_.Hide();
      }
    });
    body_.PointerEntered([self](auto&&, auto&&) {
      if (auto item = self.lock())
        item->inside_ = true;
    });
    body_.PointerExited([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->inside_ = false;
        item->Schedule();
      }
    });
    refresh_.Interval(std::chrono::seconds(1));
    refresh_.Tick([self](auto&&, auto&&) {
      if (auto item = self.lock();
          item && item->flyout_.IsOpen() && !item->editing_)
        item->Render(false);
    });
    if (cell) {
      badge_.IsHitTestVisible(false);
      badge_.HorizontalAlignment(HorizontalAlignment::Left);
      badge_.VerticalAlignment(VerticalAlignment::Top);
      badge_.Margin({3, 3, 0, 0});
      badge_.CornerRadius(Radius(8));
      badge_.Padding({5, 0, 5, 1});
      badge_.Background(Brush({255, 32, 101, 177}));
      badge_.Visibility(Visibility::Collapsed);
      cell.Children().Append(badge_);
    }
  }

  void Badge(const hstring& tooltip) {
    tooltip_ = tooltip;
    auto data = query_(Action(L"badge", id_));
    // Even an enabled service with hidden badges returns a count.
    const bool available = data.HasKey(L"count");
    if (auto anchor = anchor_.get())
      ToolTipService::SetToolTip(anchor,
                                 available ? nullptr : box_value(tooltip_));
    if (!available && !editing_ && flyout_.IsOpen())
      flyout_.Hide();
    const auto n = Number(data, L"count");
    if (n > 0) {
      auto count = SettingsText(to_hstring(n).c_str(), 11);
      count.Foreground(Brush({255, 255, 255, 255}));
      badge_.Child(count);
    }
    badge_.Visibility(n > 0 ? Visibility::Visible : Visibility::Collapsed);
  }

  bool DismissHover() {
    if (editing_ || !flyout_.IsOpen())
      return false;
    delay_.Stop();
    flyout_.Hide();
    return true;
  }

  void Menu(const MenuFlyout& menu) {
    MenuFlyoutItem action;
    action.Text(L"Customize Preview…");
    action.Click([self = weak_from_this()](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->body_.DispatcherQueue().TryEnqueue([self] {
          if (auto item = self.lock())
            item->Show(true);
        });
      }
    });
    menu.Items().Append(action);
  }

 private:
  friend struct aven::winui::SidebarSpacesTest;

  void Enter() {
    // A settings change need not publish new sidebar rows.
    Badge(tooltip_);
    over_ = true;
    Schedule();
  }

  void Schedule() {
    delay_.Stop();
    delay_.Interval(std::chrono::milliseconds(over_ ? 320 : 220));
    delay_.Start();
  }

  void Show(bool edit) {
    auto button = anchor_.get();
    if (!button || !button.IsLoaded())
      return;
    const auto root = button.XamlRoot();
    if (!root || !root.Content() || !Render(edit))
      return;
    const auto origin = button.TransformToVisual(root.Content().as<UIElement>())
                            .TransformPoint({});
    const auto size = root.Size();
    body_.Width(std::clamp<double>(size.Width - 24, 1, 340));
    body_.RequestedTheme(button.ActualTheme());
    flyout_.Placement(origin.X + button.ActualWidth() / 2 < size.Width / 2
                          ? Primitives::FlyoutPlacementMode::Right
                          : Primitives::FlyoutPlacementMode::Left);
    flyout_.AreOpenCloseAnimationsEnabled(SidebarAnimationsEnabled());
    flyout_.ShowMode(edit ? Primitives::FlyoutShowMode::Standard
                          : Primitives::FlyoutShowMode::Transient);
    flyout_.ShowAt(button);
    if (!edit)
      refresh_.Start();
  }

  bool Render(bool edit) {
    auto data = query_(Action(edit ? L"options" : L"preview", id_));
    if (Text(data, L"title").empty()) {
      flyout_.Hide();
      return false;
    }
    const auto signature = data.Stringify();
    if (flyout_.IsOpen() && signature == last_ && editing_ == edit) {
      UpdateAge(data);
      return true;
    }
    last_ = signature;
    editing_ = edit;
    auto children = body_.Children();
    children.Clear();
    age_ = nullptr;
    body_.Padding(edit ? Thickness{14, 14, 14, 14} : Thickness{});
    body_.Spacing(edit ? 8 : 0);
    const auto self = weak_from_this();
    if (edit) {
      refresh_.Stop();
      Name(body_, L"Customize Preview");
      children.Append(SettingsText(Text(data, L"title").c_str(), 15, true));
      Form form;
      form.Customize(data, Rows(data, L"filters"));
      children.Append(form.rows);
      auto error = SettingsText(L"", 12, false, true);
      children.Append(error);
      auto buttons = Bar();
      buttons.Children().Append(Click(L"Save", [self, form, data, error] {
        if (auto item = self.lock()) {
          auto request = Scoped(data, L"customize", data);
          form.Read(request);
          auto result = item->query_(request);
          if (result.HasKey(L"error"))
            error.Text(Text(result, L"error"));
          else
            item->flyout_.Hide();
        }
      }));
      buttons.Children().Append(Click(L"Cancel", [self] {
        if (auto item = self.lock())
          item->flyout_.Hide();
      }));
      children.Append(buttons);
      return true;
    }
    const auto service = Text(data, L"title");
    Name(body_, service + L" Preview");
    StackPanel heading;
    heading.Spacing(2);
    heading.Children().Append(SettingsText(service.c_str(), 14, true));
    heading.Children().Append(
        SettingsText(Text(data, L"heading").c_str(), 12, false, true));
    auto actions = Bar();
    auto refresh = style_.MakeButton(L"Refresh Preview", true);
    refresh.Content(NamedGlyph(L"arrow.clockwise", 14));
    refresh.IsEnabled(!Flag(data, L"refreshing"));
    refresh.Click([self](auto&&, auto&&) {
      if (auto item = self.lock())
        item->query_(Action(L"retry", item->id_));
    });
    if (!refresh.IsEnabled()) {
      auto status = SettingsText(L"Updating…", 11, false, true);
      status.VerticalAlignment(VerticalAlignment::Center);
      actions.Children().Append(status);
    }
    actions.Children().Append(refresh);
    auto customize = style_.MakeButton(L"Customize Preview", true);
    customize.Content(NamedGlyph(L"ellipsis", 14));
    customize.Click([self](auto&&, auto&&) {
      if (auto item = self.lock())
        item->Render(true);
    });
    actions.Children().Append(customize);
    auto header = Line(heading, actions);
    header.Padding({14, 12, 12, 12});
    children.Append(header);
    Divider();

    ScrollViewer scroll;
    const auto anchor = anchor_.get();
    const auto root = anchor ? anchor.XamlRoot() : nullptr;
    scroll.MaxHeight(
        root ? std::clamp<double>(root.Size().Height - 150, 80, 340) : 340);
    StackPanel items;
    items.Padding({4, 4, 4, 4});
    items.Spacing(2);
    for (const auto& row : Rows(data, L"items")) {
      const auto label = Text(row, L"name");
      auto link = style_.MakeButton(L"Open " + label);
      ToolTipService::SetToolTip(link, nullptr);
      link.Click([self, url = Text(row, L"url")](auto&&, auto&&) {
        if (auto item = self.lock()) {
          auto request = Action(L"open", item->id_);
          Put(request, L"url", url);
          item->query_(request);
          item->flyout_.Hide();
        }
      });
      link.HorizontalAlignment(HorizontalAlignment::Stretch);
      link.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      link.Padding({10, 9, 10, 9});
      StackPanel copy;
      copy.Spacing(3);
      auto title = SettingsText(label.c_str(), 13);
      title.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
      title.MaxLines(2);
      title.TextTrimming(TextTrimming::CharacterEllipsis);
      copy.Children().Append(title);
      if (!Text(row, L"subtitle").empty()) {
        auto subtitle =
            SettingsText(Text(row, L"subtitle").c_str(), 12, false, true);
        subtitle.MaxLines(2);
        subtitle.TextTrimming(TextTrimming::CharacterEllipsis);
        copy.Children().Append(subtitle);
      }
      auto arrow = NamedGlyph(L"arrow.up.right", 12);
      arrow.Foreground(style_.secondary());
      link.Content(Line(copy, arrow));
      items.Children().Append(link);
    }
    for (const auto key : {L"message", L"artist"}) {
      const auto value = Text(data, key);
      if (!value.empty()) {
        auto message = SettingsText(value.c_str(), 12, false, true);
        message.Margin({10, 9, 10, 9});
        items.Children().Append(message);
      }
    }
    scroll.Content(items);
    children.Append(scroll);
    Divider();

    const auto label = L"Open " + service;
    auto open = style_.MakeButton(label);
    ToolTipService::SetToolTip(open, nullptr);
    open.Content(box_value(label));
    open.Padding({6, 4, 6, 4});
    open.HorizontalAlignment(HorizontalAlignment::Left);
    open.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    open.Click([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->flyout_.Hide();
        if (auto anchor = item->anchor_.get(); anchor && anchor.IsLoaded())
          item->select_(anchor);
      }
    });
    age_ = SettingsText(L"", 11, false, true);
    UpdateAge(data);
    auto footer = Line(open, age_);
    footer.Padding({8, 5, 14, 5});
    children.Append(footer);
    return true;
  }

  static Grid Line(const FrameworkElement& content,
                   const FrameworkElement& trailing) {
    Grid line;
    line.ColumnSpacing(8);
    line.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition end;
    end.Width({1, GridUnitType::Auto});
    line.ColumnDefinitions().Append(end);
    trailing.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(trailing, 1);
    line.Children().Append(content);
    line.Children().Append(trailing);
    return line;
  }

  void Divider() {
    Border line;
    line.Height(1);
    line.Background(style_.divider());
    body_.Children().Append(line);
  }

  void UpdateAge(const Object& data) {
    const auto checked = data.GetNamedNumber(L"checked", 0);
    if (!age_ || checked <= 0)
      return;
    const auto now = std::chrono::duration<double>(
                         std::chrono::system_clock::now().time_since_epoch())
                         .count();
    const auto seconds = static_cast<int64_t>(std::max(0.0, now - checked));
    const auto age = seconds < 60      ? to_hstring(seconds) + L" sec"
                     : seconds < 3600  ? to_hstring(seconds / 60) + L" min"
                     : seconds < 86400 ? to_hstring(seconds / 3600) + L" hr"
                                       : to_hstring(seconds / 86400) + L" d";
    age_.Text(age);
    Name(age_,
         (Flag(data, L"stale") ? L"Saved preview updated " : L"Updated ") +
             age + L" ago");
  }

  SidebarStyle style_;
  SolidColorBrush surface_;
  std::function<void(const Button&)> select_;
  TextBlock age_{nullptr};
  hstring tooltip_;
  Query query_;
  weak_ref<Button> anchor_;
  hstring id_, last_;
  Border badge_;
  DispatcherTimer delay_, refresh_;
  Flyout flyout_;
  StackPanel body_;
  bool over_ = false, inside_ = false, editing_ = false;
};
}  // namespace aven::winui::integrations
#endif
