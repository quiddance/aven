// Included in window.cpp beside the native-window dialog presentation.
bool DebuggingPromptCurrent(ShortcutRouteKey source,
                            const ApplicationQuitDialog& overlay) {
  if (!pinned_browser_application || regular_window_application_quitting ||
      !application_quit_dialogs.empty() ||
      ApplicationQuitRoot(source) != overlay.root ||
      !IsWindowVisible(source.window) || !IsWindowEnabled(source.window) ||
      IsIconic(source.window) || !overlay.popup.IsOpen())
    return false;
  for (const auto& popup :
       VisualTreeHelper::GetOpenPopupsForXamlRoot(overlay.root)) {
    if (popup != overlay.popup)
      return false;
  }
  return true;
}

bool ShowDebuggingApproval(ShortcutRouteKey source, DebuggingRequest request) {
  using Clock = std::chrono::steady_clock;
  if (!request.token || !request.pending || !request.answer ||
      !request.pending(request.token) || !application_quit_dialogs.empty() ||
      !IsWindowVisible(source.window) || !IsWindowEnabled(source.window) ||
      IsIconic(source.window))
    return false;
  try {
    const auto root = ApplicationQuitRoot(source);
    if (!root || VisualTreeHelper::GetOpenPopupsForXamlRoot(root).Size())
      return false;
    SetForegroundWindow(source.window);
    if (GetForegroundWindow() != source.window ||
        !request.pending(request.token))
      return false;
    ContentDialog dialog;
    dialog.XamlRoot(root);
    dialog.Title(box_value(L"Allow a debugging connection to Aven?"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kPermission);
    dialog.Content(winui::SettingsText(
        L"A local tool wants to read and control your tabs, including "
        L"signed-in pages. "
        L"Only allow a connection you started. Turn off remote debugging in "
        L"Settings → Advanced to disconnect."));
    dialog.PrimaryButtonText(L"Allow");
    dialog.IsPrimaryButtonEnabled(false);
    dialog.CloseButtonText(L"Deny");
    dialog.DefaultButton(ContentDialogButton::Close);
    winui::AvenPrompt::FocusOverlay(dialog, nullptr, source.window);
    const auto shown = std::make_shared<Clock::time_point>();
    dialog.Opened([shown](auto&&, auto&&) { *shown = Clock::now(); });
    dialog.PreviewKeyDown(
        [](const auto& sender, const KeyRoutedEventArgs& args) {
          using Key = winrt::Windows::System::VirtualKey;
          if (args.Key() == Key::Escape || args.Key() == Key::Enter) {
            args.Handled(true);
            sender.template as<ContentDialog>().Hide();
          }
        });

    // Use the same airspace-safe popup and scrim as the quit confirmation.
    // This prompt never participates in a prepared close.
    auto overlay = std::make_shared<ApplicationQuitDialog>(
        PreparedCloseKey{}, dialog, source.window, root);
    auto operation = overlay->Show();
    DispatcherTimer timer;
    timer.Interval(std::chrono::milliseconds(100));
    timer.Tick([request, source, shown, weak = std::weak_ptr(overlay)](
                   const auto& sender, auto&&) {
      const auto popup = weak.lock();
      try {
        if (!popup || !request.pending(request.token) ||
            !DebuggingPromptCurrent(source, *popup)) {
          sender.template as<DispatcherTimer>().Stop();
          if (popup)
            popup->dialog.Hide();
          request.answer(request.token, false);
        } else if (*shown != Clock::time_point{} &&
                   Clock::now() - *shown >= std::chrono::milliseconds(600) &&
                   !popup->dialog.IsPrimaryButtonEnabled()) {
          popup->dialog.IsPrimaryButtonEnabled(true);
        }
      } catch (...) {
        sender.template as<DispatcherTimer>().Stop();
        request.answer(request.token, false);
        if (popup)
          popup->Close();
      }
    });
    operation.Completed([request, source, overlay, timer](const auto& done,
                                                          const auto status) {
      timer.Stop();
      bool allow = false;
      try {
        allow = status == winrt::Windows::Foundation::AsyncStatus::Completed &&
                done.GetResults() == ContentDialogResult::Primary &&
                overlay->dialog.IsPrimaryButtonEnabled() &&
                GetForegroundWindow() == source.window &&
                DebuggingPromptCurrent(source, *overlay) &&
                request.pending(request.token);
      } catch (...) {
      }
      const bool closed = overlay->Close();
      request.answer(request.token, closed && allow);
    });
    if (operation.Status() == winrt::Windows::Foundation::AsyncStatus::Started)
      timer.Start();
    return true;
  } catch (...) {
    return false;
  }
}

const DebuggingSettingsApi debugging_settings_api = {
    sizeof(DebuggingSettingsApi),
    [](HWND owner, void* context, DebuggingControl control) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->BindDebugging(owner, context, control);
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->AdmitDebugging(owner, context, settings, editing);
    },
    [](HWND owner, void* context, DebuggingRequest request) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!target || !pinned_browser_application ||
          regular_window_application_quitting)
        return false;
      ShortcutRouteKey source{owner, nullptr, context};
      if (const auto settings = target->DebuggingSettingsOwner())
        source = {settings, owner, context, 0, 4};
      return ShowDebuggingApproval(source, request);
    }};
