// Included by PageTools.h inside PageActions. The strip and its flyout share
// only the toolbar binding, never an open Page Actions panel's capabilities.
StackPanel extension_strip_, extension_list_;
Button launcher_{nullptr}, manage_extensions_{nullptr}, add_extension_{nullptr};
Flyout extension_menu_;
TextBlock extension_scope_, extension_hint_, extension_error_;
ToolModel extension_snapshot_;
uint64_t extension_owner_ = 0;
bool hovered_extensions_ = false;
uint64_t menu_owner_ = 0;
size_t extension_capacity_ = 3;
std::function<void()> pending_extension_;
std::wstring popup_key_;
bool popup_from_pin_ = false;
bool popup_from_page_actions_ = false;
Microsoft::UI::Dispatching::DispatcherQueueTimer popup_timer_{nullptr};
struct LauncherRow {
  std::wstring key;
  Button action, pin;
  TextBlock title;
};
std::vector<LauncherRow> launcher_rows_;

static void ActionLabel(const Button& button, const ToolChoice& item) {
  const auto label =
      item.detail.empty() ? item.title : item.title + L", " + item.detail;
  Name(button, hstring(label));
  ToolTipService::SetToolTip(button, box_value(hstring(label)));
}

void RevealLauncher() {
  bool focused = launcher_.FocusState() != FocusState::Unfocused;
  for (const auto& pin : extension_pins_)
    focused |= pin.FocusState() != FocusState::Unfocused;
  const bool show = ExtensionToolbarLayout::ShowLauncher(
      extension_capacity_ && !pin_keys_[0].empty(), hovered_extensions_,
      focused, menu_owner_ || !popup_key_.empty());
  launcher_.IsHitTestVisible(show);
  if (launcher_.Opacity() != (show ? 1 : 0))
    SidebarOpacity(launcher_, show ? 1 : 0);
}

void FitPins() {
  for (size_t i = 0; i < extension_pins_.size(); ++i) {
    auto button = extension_pins_[i];
    const bool visible = i < extension_capacity_ && !pin_keys_[i].empty();
    if (!visible && extension_owner_ &&
        button.FocusState() != FocusState::Unfocused)
      launcher_.Focus(FocusState::Programmatic);
    Visible(button, visible);
  }
  RevealLauncher();
}

void ForgetPopup() {
  popup_key_.clear();
  if (popup_timer_)
    popup_timer_.Stop();
  RevealLauncher();
}

void FollowPopup() {
  if (popup_key_.empty())
    return;
  auto source = popup_from_page_actions_ ? anchor_ : launcher_;
  if (popup_from_pin_) {
    source = nullptr;
    for (size_t i = 0; i < extension_capacity_; ++i)
      if (pin_keys_[i] == popup_key_)
        source = extension_pins_[i];
  }
  ExtensionAnchor anchor{};
  bool fits = source && source.IsLoaded() &&
              source.Visibility() == Visibility::Visible &&
              source.ActualWidth() > 0;
  if (fits) {
    const auto point = source.TransformToVisual(nullptr).TransformPoint(
        {static_cast<float>(source.ActualWidth() / 2),
         static_cast<float>(source.ActualHeight())});
    anchor.center = {static_cast<LONG>(std::lround(point.X)),
                     static_cast<LONG>(std::lround(point.Y))};
  }
  const auto binding = toolbar_tools_;
  const auto key = popup_key_;
  auto life = std::weak_ptr<int>(tool_life_);
  const bool active = binding.perform &&
                      binding.perform(binding.owner, binding.generation,
                                      PageTool::kExtensionAnchor, key.c_str(),
                                      true, fits ? &anchor : nullptr, nullptr);
  if (life.expired() || binding.generation != extension_owner_ ||
      popup_key_ != key || active)
    return;
  if (anchor.restore_focus && fits && !open_ && !menu_owner_ &&
      !permission_token_ && !password_token_ &&
      (!can_use_extensions || can_use_extensions()) && !life.expired() &&
      binding.generation == extension_owner_ && popup_key_ == key &&
      GetForegroundWindow() == owner_ && source.IsEnabled())
    source.Focus(FocusState::Keyboard);
  if (!life.expired() && binding.generation == extension_owner_ &&
      popup_key_ == key)
    ForgetPopup();
}

void TrackPopup(const std::wstring& key, bool pin, bool page_actions) {
  popup_key_ = key;
  popup_from_pin_ = pin;
  popup_from_page_actions_ = page_actions;
  RevealLauncher();
  popup_timer_.Start();
  FollowPopup();
}

void InvokeExtension(uint64_t token,
                     PageTool command,
                     const std::wstring& key) {
  auto life = std::weak_ptr<int>(tool_life_);
  if (!token || token != extension_owner_ || !toolbar_tools_.perform || open_ ||
      permission_token_ || password_token_ ||
      (can_use_extensions && !can_use_extensions()) || life.expired() ||
      token != toolbar_tools_.generation)
    return;
  const auto binding = toolbar_tools_;
  const bool ok = binding.perform(binding.owner, token, command, key.c_str(),
                                  false, nullptr, nullptr);
  if (life.expired() || extension_owner_ != token)
    return;
  if (!ok) {
    extension_error_.Text(
        command == PageTool::kPin
            ? L"Couldn’t change this pin. Check the three-pin limit."
            : L"Couldn’t open this extension action.");
    Visible(extension_error_, true);
    if (launcher_.IsLoaded())
      extension_menu_.ShowAt(launcher_);
    return;
  }
  if (command == PageTool::kToolbarExtension ||
      command == PageTool::kRunExtension) {
    TrackPopup(key, command == PageTool::kToolbarExtension, false);
  }
}

void LauncherCommand(const Button& button,
                     PageTool command,
                     std::wstring key = {}) {
  const auto owner = key.empty() ? 0 : extension_owner_;
  button.Click([this, command, owner, key = std::move(key),
                life = std::weak_ptr<int>(tool_life_)](auto&&, auto&&) {
    // Manage and Add are reused across openings. Their owner is the one
    // captured when the flyout opened, never a replacement during dismissal.
    if (life.expired() || !menu_owner_ || menu_owner_ != extension_owner_ ||
        pending_extension_ || (owner && owner != menu_owner_))
      return;
    pending_extension_ = [this, life, token = menu_owner_, command, key] {
      if (!life.expired())
        InvokeExtension(token, command, key);
    };
    extension_menu_.Hide();
  });
}

void RefreshLauncher() {
  const auto& state = extension_snapshot_;
  const auto scope = state.priv
                         ? std::wstring(L"Private window")
                         : state.host + L" · " + state.profile + L" profile";
  extension_scope_.Text(hstring(scope));
  Visible(manage_extensions_, !state.priv);
  Visible(add_extension_, !state.priv);
  extension_hint_.Text(state.status.empty()
                           ? hstring(L"No extension buttons yet")
                           : hstring(state.status));
  Visible(extension_hint_, state.extensions.empty());
  // Keep every button and its current keyboard focus during badge updates.
  const bool rebuild = !std::equal(
      state.extensions.begin(), state.extensions.end(), launcher_rows_.begin(),
      launcher_rows_.end(), [](const ToolChoice& item, const LauncherRow& row) {
        return item.key == row.key;
      });
  if (rebuild) {
    launcher_rows_.clear();
    extension_list_.Children().Clear();
    for (const auto& item : state.extensions) {
      auto action = Link(item.title.c_str());
      action.HorizontalAlignment(HorizontalAlignment::Stretch);
      action.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      LauncherCommand(action, PageTool::kRunExtension, item.key);
      auto pin = Link(L"Pin");
      LauncherCommand(pin, PageTool::kPin, item.key);
      extension_list_.Children().Append(Pair(action, pin));
      launcher_rows_.push_back({item.key, action, pin, Caption(L"")});
    }
  }
  const auto pins =
      std::count_if(state.extensions.begin(), state.extensions.end(),
                    [](const ToolChoice& item) { return item.selected; });
  for (size_t i = 0; i < launcher_rows_.size(); ++i) {
    auto& row = launcher_rows_[i];
    const auto& item = state.extensions[i];
    row.title.Text(hstring(item.title));
    // A fresh icon can replace the previous one without replacing its button.
    if (auto old = row.action.Content().try_as<Grid>())
      old.Children().Clear();
    row.action.Content(Pair(row.title, ActionIcon(item, false)));
    row.action.IsEnabled(item.enabled);
    ActionLabel(row.action, item);
    const auto label = std::wstring(item.selected ? L"Unpin " : L"Pin ") +
                       item.title + (item.selected ? L" from " : L" to ") +
                       scope;
    Name(row.pin, hstring(label));
    ToolTipService::SetToolTip(row.pin, box_value(hstring(label)));
    row.pin.Content(NamedGlyph(item.selected ? L"pin.fill" : L"pin", 14));
    row.pin.IsEnabled(item.selected || pins < 3);
    Automation::AutomationProperties::SetHelpText(
        row.pin, L"Up to three available actions can be pinned.");
  }
}

void SetupPins() {
  auto life = std::weak_ptr<int>(tool_life_);
  extension_strip_.Orientation(Orientation::Horizontal);
  extension_strip_.Background(style_.clear());
  Visible(extension_strip_, false);
  extension_strip_.PointerEntered([this, life](auto&&, auto&&) {
    if (!life.expired()) {
      hovered_extensions_ = true;
      RevealLauncher();
    }
  });
  extension_strip_.PointerExited([this, life](auto&&, auto&&) {
    if (!life.expired()) {
      hovered_extensions_ = false;
      RevealLauncher();
    }
  });
  auto focus = [this, life](auto&&, auto&&) {
    if (!life.expired())
      RevealLauncher();
  };
  extension_strip_.GotFocus(focus);
  extension_strip_.LostFocus(focus);
  for (size_t i = 0; i < extension_pins_.size(); ++i) {
    auto button =
        style_.MakeAddressButton(L"Extension", L"puzzlepiece.extension");
    button.Padding({2, 0, 2, 0});
    Visible(button, false);
    button.Click([this, i, life](auto&&, auto&&) {
      if (life.expired() || i >= extension_capacity_ || pin_keys_[i].empty())
        return;
      const auto key = pin_keys_[i];
      InvokeExtension(extension_owner_, PageTool::kToolbarExtension, key);
    });
    extension_pins_[i] = button;
    extension_strip_.Children().Append(button);
  }
  launcher_ = style_.MakeAddressButton(L"Extensions", L"puzzlepiece.extension");
  extension_strip_.Children().Append(launcher_);
  launcher_.Click([this, life](auto&&, auto&&) {
    if (life.expired() || !extension_owner_ || open_ ||
        (can_use_extensions && !can_use_extensions()))
      return;
    const auto token = extension_owner_;
    RefreshPins();
    if (life.expired() || !token || extension_owner_ != token)
      return;
    Visible(extension_error_, false);
    extension_menu_.ShowAt(launcher_);
  });
  StackPanel body;
  body.Spacing(8);
  body.Width(280);
  body.Children().Append(Caption(L"Extensions", 14, true));
  extension_scope_.TextWrapping(TextWrapping::Wrap);
  body.Children().Append(extension_scope_);
  manage_extensions_ = Link(L"Manage");
  Name(manage_extensions_, L"Manage Extensions");
  LauncherCommand(manage_extensions_, PageTool::kExtensions);
  add_extension_ = Link(L"Add Extension");
  LauncherCommand(add_extension_, PageTool::kAdd);
  body.Children().Append(Pair(manage_extensions_, add_extension_));
  extension_error_.TextWrapping(TextWrapping::Wrap);
  Automation::AutomationProperties::SetLiveSetting(
      extension_error_, Automation::Peers::AutomationLiveSetting::Polite);
  Visible(extension_error_, false);
  body.Children().Append(extension_error_);
  body.Children().Append(extension_hint_);
  extension_list_.Spacing(4);
  body.Children().Append(extension_list_);
  ScrollViewer scroll;
  scroll.MaxHeight(360);
  scroll.Content(body);
  extension_menu_.Content(scroll);
  extension_menu_.Placement(
      Primitives::FlyoutPlacementMode::BottomEdgeAlignedRight);
  extension_menu_.Opening([this, life](auto&&, auto&&) {
    if (life.expired())
      return;
    menu_owner_ = extension_owner_;
    RefreshLauncher();
    RevealLauncher();
  });
  extension_menu_.Closed([this, life](auto&&, auto&&) {
    if (life.expired())
      return;
    menu_owner_ = 0;
    RevealLauncher();
    if (auto action = std::exchange(pending_extension_, {}))
      launcher_.DispatcherQueue().TryEnqueue(
          [action = std::move(action)] { action(); });
  });
  popup_timer_ = launcher_.DispatcherQueue().CreateTimer();
  popup_timer_.Interval(std::chrono::milliseconds(100));
  popup_timer_.Tick([this, life](auto&&, auto&&) {
    if (!life.expired())
      FollowPopup();
  });
}
