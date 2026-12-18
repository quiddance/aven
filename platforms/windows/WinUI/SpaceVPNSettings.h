#ifndef AVEN_WINDOWS_SPACE_VPN_SETTINGS_H_
#define AVEN_WINDOWS_SPACE_VPN_SETTINGS_H_

#include "AvenPrompt.h"
#include "IntegrationView.h"

namespace aven::winui::integrations {

// One snapshot per visit to Privacy. A dialog edits its own draft and only
// submits it against the profile, Space and connection revision it opened on.
class SpaceVPNSettings : public std::enable_shared_from_this<SpaceVPNSettings> {
 public:
  using Reload = std::function<void(const hstring&)>;

  SpaceVPNSettings(Query query, Object data, Reload reload)
      : query_(std::move(query)), data_(data), reload_(std::move(reload)) {}
  ~SpaceVPNSettings() {
    if (dialog_)
      dialog_.Hide();
  }

  bool presented() const { return dialog_ != nullptr; }
  void OpenSpace(const FrameworkElement& host, const hstring& space) {
    for (const auto& row : Rows(data_, L"spaces")) {
      if (Text(row, L"id") == space) {
        root_ = host;
        Open(row, true);
        return;
      }
    }
  }
  bool Dismiss() {
    if (!dialog_)
      return false;
    if (picker_ && picker_.IsDropDownOpen())
      picker_.IsDropDownOpen(false);
    else
      dialog_.Hide();
    return true;
  }

  void Show(const StackPanel& root, const hstring& focus) {
    root_ = root;
    root.Children().Append(SettingsText(L"Space VPN", 14, true));
    StackPanel card;
    card.Spacing(12);
    card.Children().Append(Detail(
        L"Choose a saved connection for each Space. Browsing uses your normal "
        L"network until VPN routing and traffic blocking are available."));
    const auto connections = Rows(data_, L"connections");
    for (const auto& item : connections) {
      auto edit = Launcher(L"Edit", Text(item, L"name"), item, false, focus);
      auto label = Labels(Text(item, L"name"), Text(item, L"url"));
      card.Children().Append(
          Row(Row(Shield(), label, GridUnitType::Auto), edit));
    }
    card.Children().Append(
        Launcher(L"Add VPN Connection…", {}, Object(), false, focus));
    SettingsDivider(card);
    for (const auto& space : Rows(data_, L"spaces")) {
      auto configure =
          Launcher(L"Configure", Text(space, L"name"), space, true, focus);
      hstring status = L"VPN off";
      for (const auto& connection : connections) {
        if (Text(connection, L"id") == Text(space, L"selected")) {
          status = L"VPN off · " + Text(connection, L"name");
          break;
        }
      }
      auto state = Detail(status);
      state.HorizontalAlignment(HorizontalAlignment::Right);
      state.TextAlignment(TextAlignment::Right);
      auto identity = Row(SettingsText(Text(space, L"name").c_str()), state,
                          GridUnitType::Star, GridUnitType::Star);
      card.Children().Append(Row(identity, configure));
    }
    root.Children().Append(SettingsCard(card, {16, 16, 16, 16}));
    notice_ = Detail(L"");
    notice_.Visibility(Visibility::Collapsed);
    root.Children().Append(notice_);
  }

 private:
  static TextBlock Detail(const hstring& text) {
    return SettingsText(text.c_str(), 13, false, true);
  }
  static FontIcon Shield() {
    auto icon = NamedGlyph(L"lock.shield", 18);
    Automation::AutomationProperties::SetAccessibilityView(
        icon, Automation::Peers::AccessibilityView::Raw);
    return icon;
  }
  static StackPanel Labels(const hstring& name, const hstring& detail) {
    StackPanel labels;
    labels.Spacing(2);
    labels.Children().Append(SettingsText(name.c_str()));
    labels.Children().Append(Detail(detail));
    return labels;
  }
  static Grid Row(const FrameworkElement& left,
                  const FrameworkElement& right,
                  GridUnitType first = GridUnitType::Star,
                  GridUnitType last = GridUnitType::Auto) {
    Grid row;
    row.ColumnSpacing(12);
    for (auto unit : {first, last}) {
      ColumnDefinition column;
      column.Width({1, unit});
      row.ColumnDefinitions().Append(column);
    }
    left.VerticalAlignment(VerticalAlignment::Center);
    right.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(right, 1);
    row.Children().Append(left);
    row.Children().Append(right);
    return row;
  }

  Button Launcher(const hstring& label,
                  const hstring& target,
                  const Object& item,
                  bool space,
                  const hstring& focus) {
    const auto id = Text(item, L"id");
    auto button = Click(label, [weak = weak_from_this(), item, space] {
      if (auto self = weak.lock())
        self->Open(item, space);
    });
    if (!target.empty())
      Name(button, label + L" " + target);
    if ((!id.empty() && focus == id) || (id.empty() && focus == L"add")) {
      button.Loaded([](auto&& sender, auto&&) {
        sender.template as<Button>().Focus(FocusState::Programmatic);
      });
    }
    return button;
  }

  static Expander Disclosure(const wchar_t* title, const UIElement& content) {
    Expander expander;
    expander.HorizontalAlignment(HorizontalAlignment::Stretch);
    expander.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    expander.Header(box_value(title));
    expander.Content(content);
    Name(expander, title);
    return expander;
  }
  static ToggleSwitch Switch(const wchar_t* label, bool on) {
    ToggleSwitch toggle;
    toggle.MinWidth(0);
    toggle.OffContent(box_value(L""));
    toggle.OnContent(box_value(L""));
    toggle.IsOn(on);
    Name(toggle, label);
    return toggle;
  }
  static TextBox Field(const wchar_t* label,
                       const wchar_t* hint,
                       const hstring& value) {
    TextBox field;
    field.Header(box_value(label));
    Name(field, label);
    field.PlaceholderText(hint);
    field.Text(value);
    field.IsSpellCheckEnabled(false);
    field.IsTextPredictionEnabled(false);
    return field;
  }
  ComboBox Select(const wchar_t* title,
                  const Items& items,
                  const hstring& selected,
                  const wchar_t* key) {
    ComboBox box;
    picker_ = box;
    Name(box, title);
    box.HorizontalAlignment(HorizontalAlignment::Stretch);
    box.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    int index = 0;
    for (const auto& choice : items) {
      if (Text(choice, L"id") == selected)
        index = static_cast<int>(box.Items().Size());
      box.Items().Append(box_value(Text(choice, L"name")));
    }
    if (!items.empty())
      box.SelectedIndex(index);
    form_.values.push_back([box, items, key](const Object& input) {
      auto i = static_cast<size_t>(box.SelectedIndex());
      if (i < items.size())
        Put(input, key, Text(items[i], L"id"));
    });
    return box;
  }

  static void Reveal(const UIElement& target) {
    BringIntoViewOptions options;
    options.AnimationDesired(false);
    target.StartBringIntoView(options);
  }

  static void KeepEditorFocusVisible(
      const Windows::Foundation::IInspectable& sender,
      const SizeChangedEventArgs& event) {
    if (event.NewSize().Height >= event.PreviousSize().Height)
      return;
    const auto fields = sender.as<ScrollViewer>();
    const auto root = fields.XamlRoot();
    if (!root)
      return;
    auto target =
        Input::FocusManager::GetFocusedElement(root).try_as<UIElement>();
    for (DependencyObject node = target; node;
         node = VisualTreeHelper::GetParent(node)) {
      if (node == fields) {
        Reveal(target);
        return;
      }
      // Keep the whole section visible if it fits, otherwise follow focus.
      if (auto section = node.try_as<Expander>();
          section && section.ActualHeight() <= event.NewSize().Height)
        target = section;
    }
  }

  void FitToWindow() {
    if (!dialog_)
      return;
    const auto xaml = dialog_.XamlRoot();
    if (!xaml)
      return;
    const auto size = xaml.Size();
    form_.rows.Width(std::clamp(size.Width - 96.0, 0.0, 392.0));
    if (auto fields = dialog_.Content().try_as<ScrollViewer>()) {
      // Reserve space for the native title, footer and window margins.
      fields.MaxHeight(std::max(48.0, size.Height - 232.0));
    }
  }

  void Open(const Object& item, bool space) {
    if (dialog_ || !root_.XamlRoot())
      return;
    dialog_ = ContentDialog();
    dialog_.XamlRoot(root_.XamlRoot());
    dialog_.RequestedTheme(root_.ActualTheme());
    dialog_.CloseButtonText(L"Cancel");
    dialog_.DefaultButton(ContentDialogButton::Primary);
    form_ = Form();
    form_.rows.Spacing(12);
    resize_ = dialog_.XamlRoot().Changed(
        auto_revoke, [weak = weak_from_this()](auto&&, auto&&) {
          if (auto self = weak.lock())
            self->FitToWindow();
        });
    saved_ = false;
    focus_ = Text(item, L"id");
    if (focus_.empty())
      focus_ = L"add";
    error_ = Detail(L"");
    error_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    if (space)
      Configure(item);
    else
      Edit(item);
    form_.rows.Children().Append(error_);
    if (space) {
      dialog_.Content(form_.rows);
    } else {
      ScrollViewer fields;
      fields.HorizontalScrollMode(ScrollMode::Disabled);
      fields.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
      fields.VerticalScrollMode(ScrollMode::Enabled);
      fields.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
      // Leave space for focus outlines and the overlay scrollbar.
      form_.rows.Padding({4, 4, 12, 4});
      fields.SizeChanged(KeepEditorFocusVisible);
      // Automation can move focus without WinUI's keyboard scroll request.
      form_.rows.GotFocus([](auto&&, const RoutedEventArgs& event) {
        if (auto field = event.OriginalSource().try_as<Control>();
            field && field.FocusState() != FocusState::Pointer)
          Reveal(field);
      });
      fields.Content(form_.rows);
      dialog_.Content(fields);
    }
    FitToWindow();
    dialog_.PrimaryButtonClick(
        [weak = weak_from_this()](auto&&, const auto& event) {
          if (auto self = weak.lock())
            event.Cancel(!self->Commit());
        });
    dialog_.Closed([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock()) {
        self->resize_.revoke();
        self->dialog_ = nullptr;
        self->picker_ = nullptr;
        self->form_ = Form();
        if (self->saved_)
          self->reload_(self->focus_);
      }
    });
    try {
      dialog_.ShowAsync();
    } catch (const hresult_error&) {
      resize_.revoke();
      dialog_ = nullptr;
      picker_ = nullptr;
      form_ = Form();
      notice_.Text(
          L"Couldn’t open VPN settings. Close any other dialog and try again.");
      notice_.Visibility(Visibility::Visible);
    }
  }

  bool Commit() {
    form_.Read(request_);
    if (Text(request_, L"op") == L"assign" &&
        Text(request_, L"id") == Text(initial_, L"selected") &&
        Flag(request_, L"direct") == Flag(initial_, L"direct"))
      return true;
    const auto result = query_(request_);
    const auto error = Text(result, L"error");
    if (!error.empty()) {
      error_.Text(error);
      error_.Visibility(Visibility::Visible);
      Reveal(error_);
      return false;
    }
    saved_ = true;
    return true;
  }

  void Edit(const Object& item) {
    const bool editing = !Text(item, L"id").empty();
    request_ = Scoped(data_, L"vpnSave", item);
    auto title = Bar();
    title.Children().Append(Shield());
    title.Children().Append(SettingsText(
        editing ? L"Edit VPN connection" : L"New VPN connection", 20, true));
    dialog_.Title(title);
    winui::AvenPrompt::Apply(dialog_, PromptKind::kNormal, true);
    dialog_.PrimaryButtonText(L"Save");
    if (editing) {
      dialog_.SecondaryButtonText(L"Remove");
      dialog_.SecondaryButtonClick(
          [weak = weak_from_this(), item](auto&&, const auto& event) {
            event.Cancel(true);
            if (auto self = weak.lock())
              self->ConfirmRemoval(item);
          });
    }

    auto name = Field(L"Name", L"Work VPN", Text(item, L"name"));
    auto server = Field(L"Server address", L"https://vpn.example.com",
                        Text(item, L"url"));
    auto protocol = Select(L"VPN protocol", Rows(data_, L"protocols"),
                           Text(item, L"service"), L"service");
    protocol.Header(box_value(L"VPN protocol"));
    form_.rows.Children().Append(name);
    StackPanel address;
    address.Spacing(4);
    address.Children().Append(server);
    guidance_ = Detail(L"");
    Automation::AutomationProperties::SetLiveSetting(
        guidance_, Automation::Peers::AutomationLiveSetting::Polite);
    address.Children().Append(guidance_);
    form_.rows.Children().Append(address);
    form_.rows.Children().Append(protocol);
    form_.values.push_back([name, server](const Object& input) {
      Put(input, L"name", name.Text());
      Put(input, L"url", server.Text());
    });

    auto login = Switch(L"Save login", false);
    login.IsEnabled(false);
    form_.rows.Children().Append(
        SettingsCard(Row(Labels(L"Save login",
                                L"VPN sign-in isn’t available on Windows yet."),
                         login),
                     {12, 10, 12, 10}));

    StackPanel advanced;
    advanced.Spacing(12);
    auto keep = Switch(L"Keep connection alive", Flag(item, L"keepAlive"));
    auto tls = Switch(L"Use TLS only", Flag(item, L"disableUDP"));
    advanced.Children().Append(Row(
        Labels(L"Keep connection alive",
               L"Send a ping every 30 seconds to prevent idle disconnects."),
        keep));
    advanced.Children().Append(
        Row(Labels(L"Use TLS only", L"Disable UDP on networks that block it."),
            tls));
    auto disclosure = Disclosure(L"Advanced", advanced);
    disclosure.SizeChanged(
        [](const auto& sender, const SizeChangedEventArgs& event) {
          const auto expander = sender.template as<Expander>();
          if (expander.IsExpanded() &&
              event.NewSize().Height > event.PreviousSize().Height)
            Reveal(expander);
        });
    form_.rows.Children().Append(disclosure);
    form_.values.push_back([keep, tls](const Object& input) {
      input.SetNamedValue(L"keepAlive", Value::CreateBooleanValue(keep.IsOn()));
      input.SetNamedValue(L"disableUDP", Value::CreateBooleanValue(tls.IsOn()));
    });
    const auto validate = [weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Validate();
    };
    name.TextChanged(validate);
    server.TextChanged(validate);
    protocol.SelectionChanged(validate);
    dialog_.Opened([name](auto&&, auto&&) {
      name.Focus(FocusState::Programmatic);
      name.SelectAll();
    });
    Validate();
  }

  void Validate() {
    if (!dialog_ || Text(request_, L"op") != L"vpnSave")
      return;
    auto check = Action(L"vpnValidate");
    Put(check, L"space", Text(request_, L"space"));
    Put(check, L"profile", Text(request_, L"profile"));
    form_.Read(check);
    const auto result = query_(check);
    const bool valid = Flag(result, L"valid");
    dialog_.IsPrimaryButtonEnabled(valid);
    const auto error = Text(result, L"error");
    const bool incomplete =
        Text(check, L"url").empty() || Text(check, L"name").empty();
    guidance_.Text(
        valid || incomplete
            ? L"Use HTTPS without a login, query or fragment."
            : L"Check the HTTPS address and name (1–80 characters).");
    error_.Text(error);
    error_.Visibility(error.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
  }

  void ConfirmRemoval(const Object& item) {
    request_ = Scoped(data_, L"vpnRemove", item);
    form_ = Form();
    dialog_.Title(box_value(L"Remove VPN connection?"));
    winui::AvenPrompt::Apply(dialog_, PromptKind::kDestructive);
    dialog_.PrimaryButtonText(L"Remove");
    dialog_.IsPrimaryButtonEnabled(true);
    dialog_.SecondaryButtonText(L"");
    dialog_.DefaultButton(ContentDialogButton::Close);
    auto confirmation = form_.rows;
    FitToWindow();
    confirmation.Spacing(12);
    confirmation.Children().Append(
        Labels(Text(item, L"name"), Text(item, L"url")));
    confirmation.Children().Append(SettingsText(
        L"Spaces using this connection will lose their saved selection."));
    error_ = Detail(L"");
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    confirmation.Children().Append(error_);
    dialog_.Content(confirmation);
    focus_ = L"add";
  }

  void Configure(const Object& space) {
    initial_ = space;
    request_ = Action(L"assign");
    Put(request_, L"space", Text(space, L"id"));
    Put(request_, L"profile", Text(space, L"profile"));
    dialog_.PrimaryButtonText(L"Done");

    // The Windows provider has no route acknowledgement. Never infer
    // protection from a stored connection or disconnected-traffic preference.
    auto enabled = Switch(L"Use VPN in this Space", false);
    enabled.IsEnabled(false);
    StackPanel heading;
    heading.Children().Append(SettingsText(L"VPN", 20, true));
    heading.Children().Append(Detail(Text(space, L"name")));
    Name(dialog_, L"VPN · " + Text(space, L"name"));
    form_.rows.Children().Append(Row(heading, enabled));

    auto items = Rows(data_, L"connections");
    auto selected = Text(space, L"selected");
    items.insert(items.begin(), Choice(L"", L"No connection"));
    auto picker = Select(L"Connection", items, selected, L"id");
    picker.PlaceholderText(L"Choose a connection");
    if (selected.empty())
      picker.SelectedIndex(-1);
    picker.IsEnabled(items.size() > 1);
    form_.rows.Children().Append(picker);
    if (items.size() == 1)
      form_.rows.Children().Append(
          Detail(L"Add a VPN connection in Privacy to choose one here."));
    Button connect;
    connect.Content(box_value(L"Connect"));
    connect.IsEnabled(false);
    form_.rows.Children().Append(
        Row(Labels(L"VPN off · Normal internet",
                   L"This build can’t connect or block traffic."),
            connect));

    auto direct = Switch(L"Allow direct traffic when disconnected",
                         Flag(space, L"direct"));
    auto summary = Detail(L"");
    auto update = [summary](const ToggleSwitch& toggle) {
      summary.Text(toggle.IsOn() ? L"Allow traffic while disconnected"
                                 : L"Block traffic while disconnected");
    };
    update(direct);
    direct.Toggled([update](auto&& sender, auto&&) {
      update(sender.template as<ToggleSwitch>());
    });
    StackPanel label;
    label.Spacing(2);
    label.Children().Append(SettingsText(L"Connection settings"));
    label.Children().Append(summary);
    auto settings = Disclosure(
        L"Connection settings",
        Row(SettingsText(L"Allow direct traffic when disconnected"), direct));
    settings.Header(label);
    form_.rows.Children().Append(settings);
    form_.values.push_back([direct](const Object& input) {
      input.SetNamedValue(L"direct", Value::CreateBooleanValue(direct.IsOn()));
    });
  }

  Query query_;
  Object data_;
  Reload reload_;
  FrameworkElement root_{nullptr};
  TextBlock notice_;
  XamlRoot::Changed_revoker resize_;
  ContentDialog dialog_{nullptr};
  TextBlock guidance_{nullptr};
  ComboBox picker_{nullptr};
  TextBlock error_{nullptr};
  Form form_;
  Object request_;
  Object initial_;
  hstring focus_;
  bool saved_ = false;
};

}  // namespace aven::winui::integrations
#endif
