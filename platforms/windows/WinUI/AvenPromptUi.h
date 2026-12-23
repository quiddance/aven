// Companion to ApplicationQuitUi.h. Both use the same owner lookup and
// scrim above hosted Chromium child windows, including secondary windows.
struct PromptSession {
  std::shared_ptr<ApplicationQuitDialog> overlay;
  ShortcutRouteKey source;
  PromptReply reply;
  CheckBox grant{nullptr};
  bool cancelled = false;
  Microsoft::UI::Dispatching::DispatcherQueueTimer consent_delay{nullptr};
  bool local_form = false;
};

std::map<void*, PromptSession> active_prompts;

// A resize can ask for a fresh page layout beneath the modal. Only admit
// this exact panel for paint. History, input and other popups remain blocked.
bool OwnsLocalFormPopup(HWND owner,
                        const XamlRoot& root,
                        const UIElement& child) {
  for (const auto& [token, session] : active_prompts) {
    if (session.local_form && !session.cancelled &&
        session.source.window == owner && session.overlay->root == root &&
        session.overlay->panel == child &&
        ApplicationQuitRoot(session.source) == root)
      return true;
  }
  return false;
}

void FinishPrompt(void* token, bool accepted) noexcept {
  auto item = active_prompts.extract(token);
  if (item.empty())
    return;
  auto& session = item.mapped();
  auto overlay = session.overlay;
  application_quit_dialogs.erase(session.source.context);
  bool grant = false;
  try {
    session.consent_delay.Stop();
    accepted = accepted && !session.cancelled &&
               overlay->dialog.IsPrimaryButtonEnabled() &&
               ApplicationQuitRoot(session.source) == overlay->root;
    if (session.grant && accepted)
      grant = session.grant.IsChecked().Value();
  } catch (...) {
    accepted = false;
  }
  if (!overlay->Close())
    accepted = false;
  session.reply(token, accepted, L"", 0, accepted && grant);
}

bool ShowPrompt(ShortcutRouteKey source,
                PromptKind kind,
                const wchar_t* title,
                const wchar_t* message,
                size_t count,
                const wchar_t* origin,
                const wchar_t* initial,
                size_t length,
                const wchar_t* accept,
                const wchar_t* cancel,
                bool offer_hosts,
                void* token,
                PromptReply reply) noexcept {
  const bool destructive =
      kind == PromptKind::kDestructive && !offer_hosts && !origin;
  const bool local_form = kind == PromptKind::kFormSave && origin && *origin &&
                          !offer_hosts && count;
  if ((!destructive && !local_form && kind != PromptKind::kExtensionConsent) ||
      source.scope != 0 || !cancel || initial || length || !token || !reply ||
      !title || !message || !accept || !*accept || !*cancel ||
      active_prompts.contains(token) ||
      application_quit_dialogs.contains(source.context))
    return false;
  try {
    const auto root = ApplicationQuitRoot(source);
    if (!root || !root.Content())
      return false;
    for (auto const& [key, active] : application_quit_dialogs)
      if (active->root == root || active->owner == source.window)
        return false;
    ContentDialog sheet;
    sheet.XamlRoot(root);
    sheet.Title(box_value(hstring(title)));
    sheet.PrimaryButtonText(accept);
    sheet.CloseButtonText(cancel);
    sheet.DefaultButton(ContentDialogButton::Close);
    StackPanel body;
    body.Spacing(12);
    if (count) {
      ScrollViewer scroll;
      scroll.MaxHeight(local_form ? 248 : 132);
      scroll.HorizontalScrollMode(ScrollMode::Disabled);
      scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
      scroll.Content(
          winui::AvenPrompt::Text(hstring(std::wstring_view(message, count))));
      body.Children().Append(scroll);
    }
    CheckBox grant{nullptr};
    if (offer_hosts) {
      grant = CheckBox();
      grant.Content(box_value(L"Allow access to the listed sites"));
      grant.IsChecked(false);
      body.Children().Append(grant);
    }
    sheet.Content(body);
    winui::AvenPrompt::Apply(sheet, kind, false, origin);
    winui::AvenPrompt::FocusOverlay(sheet, nullptr,
                                    local_form ? source.window : nullptr);
    auto overlay = std::make_shared<ApplicationQuitDialog>(
        PreparedCloseKey{}, sheet, source.window, root);
    // Wait until the sheet is visible before starting the click-through guard.
    sheet.IsPrimaryButtonEnabled(false);
    const auto delay = sheet.DispatcherQueue().CreateTimer();
    delay.Interval(std::chrono::milliseconds(550));
    delay.IsRepeating(false);
    delay.Tick([target = make_weak(sheet)](auto&&, auto&&) {
      if (auto dialog = target.get())
        dialog.IsPrimaryButtonEnabled(true);
    });
    sheet.Opened([delay](auto&&, auto&&) { delay.Start(); });
    active_prompts.emplace(token, PromptSession{overlay, source, reply, grant,
                                                false, delay, local_form});
    application_quit_dialogs.emplace(source.context, overlay);
    auto operation = overlay->Show();
    operation.Completed([token](auto const& done, auto status) {
      auto result = ContentDialogResult::None;
      try {
        if (status == Windows::Foundation::AsyncStatus::Completed)
          result = done.GetResults();
      } catch (...) {
      }
      FinishPrompt(token, result == ContentDialogResult::Primary);
    });
    return true;
  } catch (...) {
    active_prompts.erase(token);
    application_quit_dialogs.erase(source.context);
    return false;
  }
}

// A programmatic close cannot authorize a request.
void EndPrompt(void* token, bool /*approved*/) noexcept {
  auto found = active_prompts.find(token);
  if (found == active_prompts.end())
    return;
  auto overlay = found->second.overlay;
  found->second.cancelled = true;
  try {
    overlay->dialog.Hide();
  } catch (...) {
    FinishPrompt(token, false);
  }
}

// A renderer can still own the native key while focus is crossing into the
// XAML island. Intercept decisions only for that exact foreground window.
// Leave editing, composition and explicit button selection to WinUI.
bool HandlePromptKey(HWND foreground, unsigned key) noexcept {
  if (!foreground)
    return false;
  try {
    for (const auto& [token, session] : active_prompts) {
      const auto& presentation = session.overlay;
      if (presentation->owner != foreground)
        continue;
      if (key == VK_ESCAPE) {
        EndPrompt(token, false);
        return true;
      }
      if (key == VK_RETURN) {
        const auto focused =
            Microsoft::UI::Xaml::Input::FocusManager::GetFocusedElement(
                presentation->root);
        if (focused && focused.try_as<Button>())
          return false;
        EndPrompt(token, false);
        return true;
      }
    }
  } catch (...) {
  }
  return false;
}
