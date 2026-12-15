#ifndef AVEN_WINDOWS_ESSENTIAL_PREVIEW_H_
#define AVEN_WINDOWS_ESSENTIAL_PREVIEW_H_

#include "IntegrationView.h"

namespace aven::winui::integrations {
class Preview : public std::enable_shared_from_this<Preview> {
 public:
  ~Preview() {
    delay_.Stop();
    refresh_.Stop();
    if (flyout_.IsOpen())
      flyout_.Hide();
  }

  void Attach(const Button& anchor,
              const Grid& cell,
              const hstring& id,
              Query query) {
    query_ = std::move(query);
    id_ = id;
    const auto self = weak_from_this();
    anchor_ = make_weak(anchor);
    body_.Width(340);
    body_.Spacing(8);
    flyout_.Content(body_);
    flyout_.Placement(Primitives::FlyoutPlacementMode::Bottom);
    flyout_.Closed([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->refresh_.Stop();
        item->editing_ = false;
        item->inside_ = false;
        item->body_.Children().Clear();
      }
    });
    delay_.Interval(std::chrono::milliseconds(380));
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
            item->over_ = true;
            item->delay_.Start();
          }
        });
    anchor.PointerExited([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
        item->over_ = false;
        item->delay_.Start();
      }
    });
    anchor.Unloaded([self](auto&&, auto&&) {
      if (auto item = self.lock()) {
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
        item->delay_.Start();
      }
    });
    refresh_.Interval(std::chrono::seconds(1));
    refresh_.Tick([self](auto&&, auto&&) {
      if (auto item = self.lock(); item && !item->editing_)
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
    Badge();
  }

  void Badge() {
    auto data = query_(Action(L"badge", id_));
    const auto n = Number(data, L"count");
    if (n > 0) {
      auto count = SettingsText(to_hstring(n).c_str(), 11);
      count.Foreground(Brush({255, 255, 255, 255}));
      badge_.Child(count);
    }
    badge_.Visibility(n > 0 ? Visibility::Visible : Visibility::Collapsed);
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
  void Show(bool edit) {
    auto button = anchor_.get();
    if (!button || !button.IsLoaded() || !Render(edit))
      return;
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
    if (flyout_.IsOpen() && signature == last_ && editing_ == edit)
      return true;
    last_ = signature;
    editing_ = edit;
    auto children = body_.Children();
    children.Clear();
    children.Append(SettingsText(Text(data, L"title").c_str(), 15, true));
    const auto self = weak_from_this();
    if (edit) {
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
    for (const auto key : {L"message", L"artist"}) {
      const auto value = Text(data, key);
      if (!value.empty())
        children.Append(SettingsText(value.c_str(), 13, false, true));
    }
    ScrollViewer scroll;
    scroll.MaxHeight(320);
    StackPanel items;
    items.Spacing(4);
    for (const auto& row : Rows(data, L"items")) {
      auto link = Click(Text(row, L"name"), [self, url = Text(row, L"url")] {
        if (auto item = self.lock()) {
          auto request = Action(L"open", item->id_);
          Put(request, L"url", url);
          item->query_(request);
          item->flyout_.Hide();
        }
      });
      link.HorizontalAlignment(HorizontalAlignment::Stretch);
      link.HorizontalContentAlignment(HorizontalAlignment::Left);
      StackPanel copy;
      auto title = SettingsText(Text(row, L"name").c_str());
      title.MaxLines(2);
      copy.Children().Append(title);
      if (!Text(row, L"subtitle").empty()) {
        auto subtitle =
            SettingsText(Text(row, L"subtitle").c_str(), 12, false, true);
        subtitle.MaxLines(1);
        copy.Children().Append(subtitle);
      }
      link.Content(copy);
      items.Children().Append(link);
    }
    scroll.Content(items);
    children.Append(scroll);
    auto buttons = Bar();
    buttons.Children().Append(Click(L"Refresh", [self] {
      if (auto item = self.lock())
        item->query_(Action(L"retry", item->id_));
    }));
    buttons.Children().Append(Click(L"Customize Preview", [self] {
      if (auto item = self.lock())
        item->Render(true);
    }));
    children.Append(buttons);
    return true;
  }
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
