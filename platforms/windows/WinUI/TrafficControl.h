#ifndef AVEN_WINDOWS_WINUI_TRAFFIC_CONTROL_H_
#define AVEN_WINDOWS_WINUI_TRAFFIC_CONTROL_H_

#include <algorithm>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "AvenPrompt.h"
#include "../chromium/traffic_control_bridge.h"
#include "SettingsStyle.h"

namespace aven::winui {

class TrafficControl {
  friend struct TrafficControlTest;

 public:
  ~TrafficControl() { Close(); }

  static bool Available(const TrafficControlCallbacks& callbacks) {
    return callbacks.open && callbacks.admit && callbacks.close &&
           callbacks.visit && callbacks.edit && callbacks.save &&
           callbacks.dispose_string;
  }

  bool Open(const XamlRoot& xaml_root,
            HWND settings,
            void* context,
            TrafficControlCallbacks callbacks,
            std::weak_ptr<int> owner,
            std::function<void(bool)> closed) {
    if (dialog_ || !xaml_root || owner.expired() || !Available(callbacks))
      return false;
    callbacks_ = callbacks;
    settings_ = settings;
    context_ = context;
    owner_ = std::move(owner);
    closed_ = std::move(closed);
    lifetime_ = std::make_shared<int>(0);
    const auto weak = std::weak_ptr<int>(lifetime_);
    const auto draft = callbacks.admit(context, settings, true)
                           ? callbacks.open(context, settings)
                           : nullptr;
    if (weak.expired()) {
      if (draft)
        callbacks.close(draft);
      return false;
    }
    draft_ = draft;
    if (!draft_ || owner_.expired() || !Read()) {
      if (weak.expired())
        return false;
      Dispose();
      return false;
    }
    saved_ = false;
    try {
      dialog_ = ContentDialog();
      dialog_.XamlRoot(xaml_root);
      dialog_.Title(box_value(L"Traffic Control"));
      winui::AvenPrompt::Decorate(dialog_, PromptKind::kNormal, true);
      dialog_.PrimaryButtonText(L"Save");
      dialog_.CloseButtonText(L"Cancel");
      dialog_.DefaultButton(ContentDialogButton::Primary);
      dialog_.Resources().Insert(box_value(L"ContentDialogMaxWidth"),
                                 box_value(850.0));
      Build();
      FitToWindow();
      root_changed_ =
          xaml_root.Changed(auto_revoke, [this, weak](auto&&, auto&&) {
            if (!weak.expired())
              FitToWindow();
          });
      dialog_.PrimaryButtonClick([this, weak](auto&&, const auto& event) {
        if (weak.expired())
          return;
        event.Cancel(!Save());
      });
      closed_token_ = dialog_.Closed([this, weak](auto&&, auto&&) {
        if (weak.expired())
          return;
        const bool saved = saved_;
        auto closed = std::move(closed_);
        Dispose();
        if (closed)
          closed(saved);
      });
      dialog_.Opened([this, weak](auto&&, auto&&) {
        if (!weak.expired() && add_)
          add_.Focus(FocusState::Programmatic);
      });
      dialog_.ShowAsync();
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Dismiss() {
    if (dialog_ && !composing_)
      dialog_.Hide();
  }

  void Close() {
    auto dialog = dialog_;
    Dispose();
    if (dialog)
      dialog.Hide();
  }

  void Refresh() {
    const auto weak = std::weak_ptr<int>(lifetime_);
    if (!dialog_)
      return;
    const bool read = !owner_.expired() && Read();
    if (weak.expired())
      return;
    if (!read) {
      Suspend();
      return;
    }
    reset_controls_ = suspended_;
    Render();
    Resume();
  }

 private:
  struct Space {
    std::string id;
    hstring name;
    bool operator==(const Space&) const = default;
  };
  struct Rule {
    std::string id;
    int32_t match;
    hstring pattern;
    std::string space;
    bool enabled;
  };
  struct Snapshot {
    std::string fallback;
    hstring unavailable;
    bool valid = false;
    int state_count = 0;
    std::vector<Space> spaces;
    std::vector<Rule> rules;
  };

  static TextBlock Label(const hstring& text, double size = 14) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    return label;
  }

  bool Read() {
    if (!draft_ || calling_ || owner_.expired())
      return false;
    Snapshot next;
    calling_ = true;
    const auto owner = owner_;
    const auto weak = std::weak_ptr<int>(lifetime_);
    const bool admitted = callbacks_.admit(context_, settings_, false);
    if (weak.expired())
      return false;
    if (!admitted) {
      calling_ = false;
      return false;
    }
    const bool read = callbacks_.visit(
        draft_, &next,
        [](void* sink, const char* fallback, const char*, const char*,
           const char* unavailable, int32_t valid) {
          auto& value = *static_cast<Snapshot*>(sink);
          ++value.state_count;
          value.fallback = fallback;
          value.unavailable = to_hstring(unavailable);
          value.valid = valid != 0;
        },
        [](void* sink, const char* id, const char* name, const char*,
           int32_t available) {
          if (!available)
            return;
          static_cast<Snapshot*>(sink)->spaces.push_back(
              {id, to_hstring(name)});
        },
        [](void* sink, const char* id, int32_t match, const char* pattern,
           const char* space, int32_t enabled) {
          static_cast<Snapshot*>(sink)->rules.push_back(
              {id, match, to_hstring(pattern), space, enabled != 0});
        });
    if (weak.expired())
      return false;
    calling_ = false;
    if (owner.expired() || !read || next.state_count != 1)
      return false;
    snapshot_ = std::move(next);
    return true;
  }

  bool Edit(int32_t action,
            const std::string& id = {},
            const std::string& value = {},
            bool rebuild = false) {
    if (updating_ || calling_ || suspended_ || !draft_ || owner_.expired())
      return false;
    const auto weak = std::weak_ptr<int>(lifetime_);
    const bool admitted = callbacks_.admit(context_, settings_, true);
    if (weak.expired())
      return false;
    if (!admitted) {
      Suspend();
      return false;
    }
    const auto old = std::ranges::find(snapshot_.rules, id, &Rule::id);
    const size_t old_index =
        old == snapshot_.rules.end()
            ? 0
            : static_cast<size_t>(old - snapshot_.rules.begin());
    const bool edited =
        callbacks_.edit(draft_, action, id.c_str(), value.c_str());
    if (weak.expired())
      return false;
    const bool read = Read();
    if (weak.expired())
      return false;
    if (!read) {
      Suspend();
      return false;
    }
    if (!snapshot_.unavailable.empty()) {
      Render();
      Resume();
      return false;
    }
    if (!edited) {
      // A destination can lock or disappear between opening the picker and
      // choosing it. Restore the accepted selection before enabling Save.
      reset_controls_ = true;
      Render(id);
      ShowError(
          L"That destination is no longer available. Choose a current Space.");
      return false;
    }
    ShowError(L"");
    if (rebuild || rendered_spaces_ != snapshot_.spaces) {
      Render(id);
      if (action == AVEN_TRAFFIC_ADD && !snapshot_.rules.empty())
        FocusPattern(snapshot_.rules.back().id);
      else if (action == AVEN_TRAFFIC_REMOVE) {
        if (snapshot_.rules.empty())
          add_.Focus(FocusState::Programmatic);
        else
          FocusPattern(
              snapshot_.rules[std::min(old_index, snapshot_.rules.size() - 1)]
                  .id);
      }
    } else {
      Validate();
    }
    return true;
  }

  ComboBox Destination(const hstring& name,
                       const std::string& selected,
                       bool fallback) {
    ComboBox picker;
    Name(picker, name);
    picker.MinWidth(0);
    picker.HorizontalAlignment(HorizontalAlignment::Stretch);
    FillDestination(picker, selected, fallback);
    return picker;
  }

  void FillDestination(const ComboBox& picker,
                       const std::string& selected,
                       bool fallback) {
    picker.Items().Clear();
    const auto add = [&](const std::string& id, const hstring& title) {
      ComboBoxItem item;
      item.Content(box_value(title));
      item.Tag(box_value(to_hstring(id)));
      picker.Items().Append(item);
      if (id == selected)
        picker.SelectedItem(item);
    };
    if (fallback) {
      add("glance", L"Glance");
      add("current", L"Current Space");
    }
    for (const auto& space : snapshot_.spaces)
      add(space.id, space.name);
    if (picker.SelectedIndex() < 0) {
      add(selected, L"Space no longer available");
    }
  }

  static std::string Choice(const ComboBox& picker) {
    const auto item = picker.SelectedItem().try_as<ComboBoxItem>();
    return item ? to_string(unbox_value<hstring>(item.Tag())) : std::string();
  }

  Button IconButton(const hstring& name,
                    std::wstring_view symbol,
                    const std::string& id,
                    int32_t action) {
    Button button;
    Name(button, name);
    ToolTipService::SetToolTip(button, box_value(name));
    button.Content(NamedGlyph(symbol, 13));
    button.Width(30);
    button.Height(30);
    button.Padding({0, 0, 0, 0});
    const auto clear = Brush({0, 0, 0, 0}, 0);
    button.Background(clear);
    button.BorderBrush(clear);
    button.Resources().Insert(box_value(L"ButtonBackgroundDisabled"), clear);
    button.Resources().Insert(box_value(L"ButtonBorderBrushDisabled"), clear);
    button.Click([this, weak = std::weak_ptr<int>(lifetime_), id, action](
                     auto&&, auto&&) {
      if (!weak.expired())
        Edit(action, id, {}, true);
    });
    return button;
  }

  // Keep the same controls and tab order when a narrow window needs two
  // lines. The condition stays together and the destination moves below it.
  static void ArrangeRule(const Grid& row, bool narrow) {
    const auto children = row.Children();
    const auto pattern = children.GetAt(2).as<FrameworkElement>();
    const auto arrow = children.GetAt(3).as<FrameworkElement>();
    const auto destination = children.GetAt(4).as<FrameworkElement>();
    row.ColumnDefinitions().GetAt(4).Width(
        {narrow ? 0.0 : 148.0, GridUnitType::Pixel});
    row.RowSpacing(narrow ? 8 : 0);
    Grid::SetColumnSpan(pattern, narrow ? 5 : 1);
    Grid::SetColumn(arrow, narrow ? 0 : 3);
    Grid::SetColumn(destination, narrow ? 1 : 4);
    Grid::SetColumnSpan(destination, narrow ? 4 : 1);
    for (uint32_t i = 3; i < children.Size(); ++i)
      Grid::SetRow(children.GetAt(i).as<FrameworkElement>(), narrow ? 1 : 0);
  }

  Grid MakeRule(const Rule& rule, size_t index) {
    const auto weak = std::weak_ptr<int>(lifetime_);
    auto row =
        Markup::XamlReader::Load(
            LR"(<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource CardBackgroundFillColorDefaultBrush}" BorderBrush="{ThemeResource CardStrokeColorDefaultBrush}" BorderThickness="1" CornerRadius="8"/>)")
            .as<Grid>();
    row.ColumnSpacing(6);
    row.Padding({10, 10, 10, 10});
    for (int i = 0; i < 2; ++i) {
      RowDefinition line;
      line.Height({0, GridUnitType::Auto});
      row.RowDefinitions().Append(line);
    }
    const GridLength widths[] = {
        {0, GridUnitType::Auto},    {144, GridUnitType::Pixel},
        {1, GridUnitType::Star},    {0, GridUnitType::Auto},
        {148, GridUnitType::Pixel}, {0, GridUnitType::Auto},
        {0, GridUnitType::Auto}};
    for (const auto width : widths) {
      ColumnDefinition column;
      column.Width(width);
      row.ColumnDefinitions().Append(column);
    }
    const auto append = [&](const FrameworkElement& control, int column) {
      control.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(control, column);
      row.Children().Append(control);
    };
    CheckBox enabled;
    Name(enabled, L"Enabled");
    enabled.MinWidth(0);
    enabled.IsChecked(rule.enabled);
    enabled.Click([this, weak, id = rule.id](const auto& sender, auto&&) {
      if (!weak.expired())
        Edit(AVEN_TRAFFIC_ENABLED, id,
             sender.template as<CheckBox>().IsChecked().Value() ? "1" : "0");
    });
    append(enabled, 0);
    ComboBox match;
    Name(match, L"Match");
    match.HorizontalAlignment(HorizontalAlignment::Stretch);
    for (const auto* title :
         {L"Host", L"URL contains", L"URL starts with", L"URL equals"})
      match.Items().Append(box_value(title));
    match.SelectedIndex(rule.match);
    append(match, 1);
    TextBox pattern;
    pattern.MinWidth(0);
    pattern.Text(rule.pattern);
    pattern.PlaceholderText(rule.match == AVEN_TRAFFIC_HOST ? L"example.com"
                                                            : L"URL text");
    Name(pattern, L"Pattern");
    BindPattern(pattern, rule.id);
    match.SelectionChanged([this, weak, id = rule.id,
                            field = make_weak(pattern)](const auto& sender,
                                                        auto&&) {
      if (weak.expired())
        return;
      const int32_t selected = sender.template as<ComboBox>().SelectedIndex();
      if (const auto pattern = field.get())
        pattern.PlaceholderText(selected == AVEN_TRAFFIC_HOST ? L"example.com"
                                                              : L"URL text");
      Edit(AVEN_TRAFFIC_MATCH, id, std::to_string(selected));
    });
    append(pattern, 2);
    append(NamedGlyph(L"arrow.right", 13), 3);
    auto space = Destination(L"Space", rule.space, false);
    space.SelectionChanged([this, weak, id = rule.id](const auto& sender,
                                                      auto&&) {
      if (!weak.expired())
        Edit(AVEN_TRAFFIC_SPACE, id, Choice(sender.template as<ComboBox>()));
    });
    append(space, 4);
    StackPanel order;
    order.Orientation(Orientation::Horizontal);
    order.Spacing(2);
    auto up =
        IconButton(L"Move Rule Up", L"arrow.up", rule.id, AVEN_TRAFFIC_UP);
    up.IsEnabled(index > 0);
    auto down = IconButton(L"Move Rule Down", L"arrow.down", rule.id,
                           AVEN_TRAFFIC_DOWN);
    down.IsEnabled(index + 1 < snapshot_.rules.size());
    order.Children().Append(up);
    order.Children().Append(down);
    append(order, 5);
    append(IconButton(L"Remove Rule", L"xmark", rule.id, AVEN_TRAFFIC_REMOVE),
           6);
    row.SizeChanged([](const auto& sender, const SizeChangedEventArgs& event) {
      const auto width = event.NewSize().Width;
      const auto previous = event.PreviousSize().Width;
      if (previous == 0 || (width < 620) != (previous < 620))
        ArrangeRule(sender.template as<Grid>(), width < 620);
    });
    return row;
  }

  void BindPattern(const TextBox& text, const std::string& id) {
    const auto weak = std::weak_ptr<int>(lifetime_);
    text.VerticalContentAlignment(VerticalAlignment::Center);
    text.Padding({10, 5, 10, 5});
    // A uniform stroke keeps a focused field aligned with the adjacent pickers.
    using namespace Windows::UI::ViewManagement;
    if (!AccessibilitySettings().HighContrast()) {
      const auto outline = Brush({255, 127, 127, 127}, .22);
      const auto focus =
          Brush(UISettings().GetColorValue(UIColorType::Foreground), .58);
      text.BorderThickness({1, 1, 1, 1});
      text.BorderBrush(outline);
      auto resources = text.Resources();
      resources.Insert(box_value(L"TextControlElevationBorderBrush"), outline);
      resources.Insert(box_value(L"TextControlElevationBorderFocusedBrush"),
                       focus);
      resources.Insert(box_value(L"TextControlBorderBrushFocused"), focus);
      resources.Insert(box_value(L"TextControlBorderThemeThicknessFocused"),
                       box_value(Thickness{1, 1, 1, 1}));
    }
    text.TextChanged([this, weak, id](const auto& sender, auto&&) {
      if (!weak.expired())
        Edit(AVEN_TRAFFIC_PATTERN, id,
             to_string(sender.template as<TextBox>().Text()));
    });
    text.TextCompositionStarted([this, weak](auto&&, auto&&) {
      if (!weak.expired()) {
        composing_ = true;
        Validate();
      }
    });
    text.TextCompositionEnded([this, weak](auto&&, auto&&) {
      if (!weak.expired()) {
        composing_ = false;
        if (pending_render_)
          Render();
        else
          Validate();
      }
    });
  }

  void FitToWindow() {
    // Leave room for dialog padding and a margin inside the Settings window.
    content_.Width(
        std::clamp(dialog_.XamlRoot().Size().Width - 96.0, 0.0, 672.0));
  }

  static Grid Option(const wchar_t* label, const FrameworkElement& field) {
    Grid row;
    row.ColumnSpacing(16);
    ColumnDefinition title;
    title.Width({148, GridUnitType::Pixel});
    row.ColumnDefinitions().Append(title);
    row.ColumnDefinitions().Append(ColumnDefinition());
    auto text = SettingsText(label);
    text.VerticalAlignment(VerticalAlignment::Center);
    row.Children().Append(text);
    Grid::SetColumn(field, 1);
    row.Children().Append(field);
    return row;
  }

  void Build() {
    content_ = StackPanel();
    content_.Spacing(12);
    if (!snapshot_.unavailable.empty()) {
      content_.Children().Append(Label(snapshot_.unavailable));
      dialog_.Content(content_);
      dialog_.IsPrimaryButtonEnabled(false);
      return;
    }
    Grid header;
    header.ColumnSpacing(16);
    header.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition action;
    action.Width({0, GridUnitType::Auto});
    header.ColumnDefinitions().Append(action);
    auto hint = SettingsText(
        L"Links from other apps use the first matching rule.", 13, false, true);
    hint.VerticalAlignment(VerticalAlignment::Center);
    header.Children().Append(hint);
    add_ = Button();
    Grid::SetColumn(add_, 1);
    StackPanel add_content;
    add_content.Orientation(Orientation::Horizontal);
    add_content.Spacing(8);
    add_content.Children().Append(NamedGlyph(L"plus", 12));
    add_content.Children().Append(SettingsText(L"Add Rule"));
    add_.Content(add_content);
    Name(add_, L"Add Rule");
    add_.Click([this, weak = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (!weak.expired())
        Edit(AVEN_TRAFFIC_ADD, {}, {}, true);
    });
    header.Children().Append(add_);
    content_.Children().Append(header);
    list_ = StackPanel();
    list_.Spacing(8);
    ScrollViewer scroll;
    scroll.MaxHeight(240);
    scroll.HorizontalScrollMode(ScrollMode::Disabled);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll.Content(list_);
    content_.Children().Append(scroll);
    SettingsDivider(content_);
    fallback_host_ = StackPanel();
    content_.Children().Append(Option(L"For all other links", fallback_host_));
    error_ = Label(L"");
    error_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    content_.Children().Append(error_);
    dialog_.Content(content_);
    Render();
  }

  void Render(const std::string& fallback_rule = {}) {
    if (!snapshot_.unavailable.empty()) {
      content_.Children().Clear();
      content_.Children().Append(Label(snapshot_.unavailable));
      rows_.clear();
      rendered_spaces_.clear();
      list_ = nullptr;
      fallback_host_ = nullptr;
      fallback_ = nullptr;
      add_ = nullptr;
      error_ = nullptr;
      empty_ = nullptr;
      composing_ = false;
      pending_render_ = false;
      dialog_.IsPrimaryButtonEnabled(false);
      return;
    }
    if (composing_) {
      pending_render_ = true;
      Validate();
      return;
    }
    pending_render_ = false;
    const auto focused =
        Input::FocusManager::GetFocusedElement(dialog_.XamlRoot())
            .try_as<Control>();
    updating_ = true;
    for (auto it = rows_.begin(); it != rows_.end();) {
      if (std::ranges::find(snapshot_.rules, it->first, &Rule::id) !=
          snapshot_.rules.end()) {
        ++it;
        continue;
      }
      uint32_t position = 0;
      if (list_.Children().IndexOf(it->second, position))
        list_.Children().RemoveAt(position);
      it = rows_.erase(it);
    }
    if (empty_) {
      uint32_t position = 0;
      if (list_.Children().IndexOf(empty_, position))
        list_.Children().RemoveAt(position);
      empty_ = nullptr;
    }
    if (snapshot_.rules.empty()) {
      empty_ = SettingsText(
          L"No rules yet. Links use the default destination below.", 13, false,
          true);
      empty_.HorizontalAlignment(HorizontalAlignment::Center);
      empty_.Margin({8, 16, 8, 16});
      list_.Children().Append(empty_);
    }
    const bool spaces_changed = rendered_spaces_ != snapshot_.spaces;
    for (size_t index = 0; index < snapshot_.rules.size(); ++index) {
      const auto& rule = snapshot_.rules[index];
      auto found = rows_.find(rule.id);
      const bool created = found == rows_.end();
      if (created)
        found = rows_.emplace(rule.id, MakeRule(rule, index)).first;
      const auto& row = found->second;
      uint32_t position = 0;
      const bool mounted = list_.Children().IndexOf(row, position);
      if (!mounted || position != index) {
        if (mounted)
          list_.Children().RemoveAt(position);
        list_.Children().InsertAt(static_cast<uint32_t>(index), row);
      }
      if (spaces_changed && !created)
        FillDestination(row.Children().GetAt(4).as<ComboBox>(), rule.space,
                        false);
      if (reset_controls_ && !created) {
        row.Children().GetAt(0).as<CheckBox>().IsChecked(rule.enabled);
        row.Children().GetAt(1).as<ComboBox>().SelectedIndex(rule.match);
        row.Children().GetAt(2).as<TextBox>().Text(rule.pattern);
        FillDestination(row.Children().GetAt(4).as<ComboBox>(), rule.space,
                        false);
      }
      const auto order = row.Children().GetAt(5).as<StackPanel>();
      order.Visibility(snapshot_.rules.size() > 1 ? Visibility::Visible
                                                  : Visibility::Collapsed);
      order.Children().GetAt(0).as<Button>().IsEnabled(index > 0);
      order.Children().GetAt(1).as<Button>().IsEnabled(index + 1 <
                                                       snapshot_.rules.size());
    }
    if (!fallback_) {
      fallback_ = Destination(L"Default destination", snapshot_.fallback, true);
      fallback_.SelectionChanged([this, weak = std::weak_ptr<int>(lifetime_)](
                                     const auto& sender, auto&&) {
        if (!weak.expired())
          Edit(AVEN_TRAFFIC_FALLBACK, {},
               Choice(sender.template as<ComboBox>()));
      });
      fallback_host_.Children().Append(fallback_);
    } else if (spaces_changed || reset_controls_) {
      FillDestination(fallback_, snapshot_.fallback, true);
    }
    reset_controls_ = false;
    rendered_spaces_ = snapshot_.spaces;
    updating_ = false;
    Validate();
    if (focused && focused.IsLoaded() && focused.IsEnabled())
      focused.Focus(FocusState::Programmatic);
    else if (focused && !snapshot_.rules.empty())
      FocusPattern(rows_.contains(fallback_rule) ? fallback_rule
                                                 : snapshot_.rules.front().id);
  }

  void FocusPattern(const std::string& id) {
    const auto row = rows_.find(id);
    if (row != rows_.end())
      row->second.Children().GetAt(2).as<TextBox>().Focus(
          FocusState::Programmatic);
  }

  void Validate() {
    if (!dialog_)
      return;
    dialog_.IsPrimaryButtonEnabled(snapshot_.unavailable.empty() &&
                                   snapshot_.valid && !composing_ &&
                                   !suspended_ && !owner_.expired());
  }

  void ShowError(const hstring& message) {
    error_.Text(message);
    error_.Visibility(message.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
  }

  bool Save() {
    if (!snapshot_.unavailable.empty())
      return false;
    const auto weak = std::weak_ptr<int>(lifetime_);
    const bool read = !composing_ && Read();
    if (weak.expired())
      return false;
    if (!read) {
      Suspend();
      return false;
    }
    if (!snapshot_.unavailable.empty()) {
      Render();
      Resume();
      return false;
    }
    if (suspended_) {
      reset_controls_ = true;
      Render();
      Resume();
    }
    if (!snapshot_.valid) {
      ShowError(
          L"Every rule needs a pattern and a current Space, including disabled "
          L"rules. Choose a current default destination.");
      Validate();
      return false;
    }
    char* error = nullptr;
    const auto callbacks = callbacks_;
    const bool admitted = callbacks.admit(context_, settings_, true);
    if (weak.expired())
      return false;
    if (!admitted) {
      Suspend();
      return false;
    }
    const auto result = callbacks.save(draft_, &error);
    const auto message = error ? to_hstring(error) : hstring();
    if (error)
      callbacks.dispose_string(error);
    if (weak.expired())
      return false;
    if (result != 0) {
      const bool read = Read();
      if (weak.expired())
        return false;
      if (!read) {
        Suspend();
        return false;
      }
      Render();
      if (!snapshot_.unavailable.empty()) {
        Resume();
        return false;
      }
      ShowError(
          message.empty()
              ? L"Could not save routing settings. Your draft is still open."
              : message);
      return false;
    }
    saved_ = true;
    return true;
  }

  void Suspend() {
    if (!dialog_)
      return;
    suspended_ = true;
    composing_ = false;
    dialog_.IsPrimaryButtonEnabled(false);
    auto status = Label(
        L"Routing settings are temporarily unavailable. Your draft is "
        L"retained.");
    Automation::AutomationProperties::SetLiveSetting(
        status, Automation::Peers::AutomationLiveSetting::Polite);
    dialog_.Content(status);
  }

  void Resume() {
    if (!suspended_ || !dialog_)
      return;
    suspended_ = false;
    dialog_.Content(content_);
    Validate();
  }

  void Dispose() {
    root_changed_.revoke();
    lifetime_.reset();
    if (dialog_ && closed_token_.value)
      dialog_.Closed(closed_token_);
    closed_token_ = {};
    dialog_ = nullptr;
    content_ = nullptr;
    list_ = nullptr;
    fallback_host_ = nullptr;
    add_ = nullptr;
    error_ = nullptr;
    empty_ = nullptr;
    fallback_ = nullptr;
    rows_.clear();
    rendered_spaces_.clear();
    auto draft = std::exchange(draft_, nullptr);
    auto close = callbacks_.close;
    closed_ = {};
    callbacks_ = {};
    owner_.reset();
    context_ = nullptr;
    settings_ = nullptr;
    snapshot_ = {};
    composing_ = false;
    pending_render_ = false;
    calling_ = false;
    updating_ = false;
    saved_ = false;
    suspended_ = false;
    reset_controls_ = false;
    if (draft && close)
      close(draft);
  }

  TrafficControlCallbacks callbacks_;
  void* context_ = nullptr;
  HWND settings_ = nullptr;
  void* draft_ = nullptr;
  std::weak_ptr<int> owner_;
  std::shared_ptr<int> lifetime_;
  std::function<void(bool)> closed_;
  ContentDialog dialog_{nullptr};
  event_token closed_token_{};
  XamlRoot::Changed_revoker root_changed_;
  StackPanel content_{nullptr};
  StackPanel list_{nullptr};
  StackPanel fallback_host_{nullptr};
  Button add_{nullptr};
  TextBlock error_{nullptr};
  TextBlock empty_{nullptr};
  ComboBox fallback_{nullptr};
  std::map<std::string, Grid> rows_;
  std::vector<Space> rendered_spaces_;
  Snapshot snapshot_;
  bool calling_ = false;
  bool updating_ = false;
  bool composing_ = false;
  bool pending_render_ = false;
  bool saved_ = false;
  bool suspended_ = false;
  bool reset_controls_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_TRAFFIC_CONTROL_H_
