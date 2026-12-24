// Included in window.cpp after the existing exact owner registries.
struct ApplicationQuitDialog
    : std::enable_shared_from_this<ApplicationQuitDialog> {
  ApplicationQuitDialog(PreparedCloseKey key,
                        ContentDialog content,
                        HWND window,
                        XamlRoot xaml_root)
      : ticket(key),
        dialog(content),
        owner(window),
        root(xaml_root),
        scrim(window, nullptr, [](void*) {}, 0.42) {}
  ~ApplicationQuitDialog() { Close(); }

  void Place() {
    const auto size = root.Size();
    panel.MaxWidth(size.Width);
    panel.MaxHeight(size.Height);
    popup.HorizontalOffset(
        std::max(0.0, (size.Width - panel.ActualWidth()) / 2));
    popup.VerticalOffset(
        std::max(0.0, (size.Height - panel.ActualHeight()) / 2));
    if (!scrim.Place())
      throw_hresult(E_FAIL);
  }

  auto Show() {
    popup.ShouldConstrainToRootBounds(false);
    popup.IsLightDismissEnabled(false);
    popup.XamlRoot(root);
    if (auto content = root.Content().try_as<FrameworkElement>())
      panel.RequestedTheme(content.ActualTheme());
    // Leave transparent room for ContentDialog's larger shadow to fade.
    panel.Padding({16, 16, 16, 16});
    panel.Children().Append(dialog);
    popup.Child(panel);
    const auto weak = weak_from_this();
    const auto place = [weak](auto&&, auto&&) {
      if (const auto current = weak.lock()) {
        try {
          current->Place();
        } catch (...) {
          current->dialog.Hide();
        }
      }
    };
    resized = panel.SizeChanged(auto_revoke, place);
    root_changed = root.Changed(auto_revoke, place);
    if (!scrim.Open())
      throw_hresult(E_FAIL);
    Place();
    popup.IsOpen(true);
    if (popup.IsConstrainedToRootBounds())
      throw_hresult(E_FAIL);
    return dialog.ShowAsync(ContentDialogPlacement::InPlace);
  }

  bool Close() noexcept {
    try {
      resized.revoke();
      root_changed.revoke();
      popup.IsOpen(false);
      popup.Child(nullptr);
      panel.Children().Clear();
      scrim.Close();
      return true;
    } catch (...) {
      scrim.Close();
      return false;
    }
  }

  PreparedCloseKey ticket;
  ContentDialog dialog;
  HWND owner;
  XamlRoot root;
  Popup popup;
  Grid panel;
  winui::CommandScrim scrim;
  FrameworkElement::SizeChanged_revoker resized;
  XamlRoot::Changed_revoker root_changed;
};
std::map<void*, std::shared_ptr<ApplicationQuitDialog>>
    application_quit_dialogs;

void RepositionApplicationQuitDialogs(HWND owner) {
  for (const auto& [context, dialog] : application_quit_dialogs) {
    if (dialog->owner != owner)
      continue;
    const auto retained = dialog;
    try {
      retained->Place();
    } catch (...) {
      retained->dialog.Hide();
    }
    return;
  }
}
Microsoft::UI::Xaml::XamlRoot ApplicationQuitRoot(ShortcutRouteKey source) {
  if (!source.context || !source.window || !IsWindow(source.window))
    return nullptr;
  if (source.scope == 0 || source.scope == 4 || source.scope == 7) {
    const auto owner = FindPinnedRegularOwner(
        source.scope == 0 ? source.window : source.parent, source.context);
    return owner ? owner->ApplicationQuitRoot(source) : nullptr;
  }
  if (source.scope == 1) {
    const auto owner = FindPrivateWindow({source.window, source.generation});
    return owner && source.parent == GetWindow(source.window, GW_OWNER) &&
                   owner->OwnsRecentOwner(source.window, source.context)
               ? owner->ApplicationQuitRoot()
               : nullptr;
  }
  if (source.scope == 2) {
    const auto owner = FindPinnedGlance(
        source.context, {source.parent, source.window, source.generation});
    return owner ? owner->QuickViewRoot() : nullptr;
  }
  if (source.scope == 5)
    return PinnedGlanceQuickViewQuitRoot(source);
  if (source.scope == 6 && private_window)
    return private_window->ApplicationQuitPreviewRoot(
        source.context, {source.parent, source.window, source.generation});
  return nullptr;
}

bool ApplicationQuitUi(ShortcutRouteKey source,
                       const PreparedCloseKey& ticket,
                       int32_t raw) {
  if (!ticket || raw < int32_t(ApplicationQuitUiAction::kBusy) ||
      raw > int32_t(ApplicationQuitUiAction::kActivate))
    return false;
  const auto action = static_cast<ApplicationQuitUiAction>(raw);
  try {
    if (action == ApplicationQuitUiAction::kRestore) {
      const auto found = application_quit_dialogs.find(source.context);
      if (found != application_quit_dialogs.end() &&
          found->second->ticket == ticket)
        found->second->dialog.Hide();
    }
    if (source.scope == 0 || source.scope == 4 || source.scope == 7) {
      const auto owner = FindPinnedRegularOwner(
          source.scope == 0 ? source.window : source.parent, source.context);
      return owner && owner->ApplicationQuitUi(source, ticket, action);
    }
    if (source.scope == 1) {
      const auto owner = FindPrivateWindow({source.window, source.generation});
      if (!owner || source.parent != GetWindow(source.window, GW_OWNER) ||
          !owner->OwnsRecentOwner(source.window, source.context))
        return false;
      if (action == ApplicationQuitUiAction::kActivate) {
        owner->ActivateApplicationQuit();
        return true;
      }
      return owner->SetApplicationQuit(
          ticket, action == ApplicationQuitUiAction::kBusy);
    }
    if (source.scope == 2) {
      const auto owner = FindPinnedGlance(
          source.context, {source.parent, source.window, source.generation});
      if (!owner)
        return false;
      if (action == ApplicationQuitUiAction::kActivate) {
        owner->ActivateApplicationQuit();
        return true;
      }
      return owner->SetApplicationQuit(
          ticket, action == ApplicationQuitUiAction::kBusy);
    }
    // Real preview holds and popup suspension belong to their Native owner;
    // this only verifies the exact source or activates its real modal host.
    if (source.scope == 5 || source.scope == 6) {
      if (!ApplicationQuitRoot(source))
        return false;
      if (action == ApplicationQuitUiAction::kActivate) {
        if (source.scope == 5)
          return SuspendPinnedGlanceQuickViewForQuit(source, true);
        if (private_window)
          private_window->ActivateApplicationQuit();
      }
      return true;
    }
  } catch (...) {
  }
  return false;
}

bool ApplicationQuitDraft(ShortcutRouteKey source,
                          const PreparedCloseKey& ticket,
                          void* context,
                          void (*visit)(void*,
                                        const SpaceStyleDisplay*,
                                        const SpaceStyleDisplay*)) {
  try {
    if (!ticket || !visit || source.scope != 0)
      return false;
    const auto owner = FindPinnedRegularOwner(source.window, source.context);
    return owner && owner->ApplicationQuitDraft(source, ticket, context, visit);
  } catch (...) {
    return false;
  }
}

bool ConfirmApplicationQuit(ShortcutRouteKey source,
                            const PreparedCloseKey& ticket,
                            bool restore,
                            bool can_close,
                            void* context,
                            void (*resolved)(void*, QuitAction, bool)) {
  if (!ticket || !resolved || application_quit_dialogs.contains(source.context))
    return false;
  try {
    const auto root = ApplicationQuitRoot(source);
    if (!root ||
        !ApplicationQuitUi(source, ticket,
                           int32_t(ApplicationQuitUiAction::kActivate)))
      return false;
    winui::QuitConfirmation prompt(root, restore, can_close, !!private_window);
    auto presentation = std::make_shared<ApplicationQuitDialog>(
        ticket, prompt.dialog, source.scope == 7 ? source.parent : source.window,
        root);
    application_quit_dialogs.emplace(source.context, presentation);
    auto operation = presentation->Show();
    operation.Completed([source, ticket, context, resolved, can_close,
                         ask = prompt.ask](const auto& done,
                                           const auto status) {
      QuitAction action = QuitAction::kCancel;
      bool again = true;
      try {
        if (status == winrt::Windows::Foundation::AsyncStatus::Completed &&
            ApplicationQuitRoot(source))
          action =
              winui::QuitConfirmation::Resolve(done.GetResults(), can_close);
        again = ask.IsChecked() && ask.IsChecked().Value();
      } catch (...) {
      }
      const auto found = application_quit_dialogs.find(source.context);
      if (found == application_quit_dialogs.end() ||
          found->second->ticket != ticket)
        return;
      const auto presentation = found->second;
      application_quit_dialogs.erase(found);
      if (!presentation->Close())
        action = QuitAction::kCancel;
      resolved(context, action, again);
    });
    return true;
  } catch (...) {
    application_quit_dialogs.erase(source.context);
    return false;
  }
}
