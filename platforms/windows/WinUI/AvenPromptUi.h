// Companion to ApplicationQuitUi.h. Both use the same owner lookup and
// scrim above hosted Chromium child windows, including secondary windows.
struct PromptSession {
  std::shared_ptr<ApplicationQuitDialog> overlay;
  ShortcutRouteKey source;
  PromptReply reply;
  TextBox field{nullptr};
  CheckBox suppress{nullptr};
  std::optional<bool> forced;
};

std::map<void*, PromptSession> active_prompts;

void FinishPrompt(void* token, bool accepted) noexcept {
  auto item = active_prompts.extract(token);
  if (item.empty())
    return;
  auto& session = item.mapped();
  auto overlay = session.overlay;
  application_quit_dialogs.erase(session.source.context);
  bool suppress = false;
  hstring answer;
  try {
    accepted = session.forced.value_or(accepted) &&
               ApplicationQuitRoot(session.source) == overlay->root;
    if (session.field && accepted)
      answer = session.field.Text();
    if (session.suppress)
      suppress = session.suppress.IsChecked().Value();
  } catch (...) {
    accepted = false;
  }
  if (!overlay->Close())
    accepted = false;
  session.reply(token, accepted, answer.c_str(), answer.size(), suppress);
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
                bool offer_suppression,
                void* token,
                PromptReply reply) noexcept {
  if (!token || !reply || !title || !message || !accept ||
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
    if (cancel)
      sheet.CloseButtonText(cancel);
    sheet.DefaultButton(kind == PromptKind::kNormal
                            ? ContentDialogButton::Primary
                            : ContentDialogButton::Close);
    StackPanel body;
    body.Spacing(12);
    if (count) {
      ScrollViewer scroll;
      scroll.MaxHeight(132);
      scroll.HorizontalScrollMode(ScrollMode::Disabled);
      scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
      scroll.Content(
          winui::AvenPrompt::Text(hstring(std::wstring_view(message, count))));
      body.Children().Append(scroll);
    }
    TextBox field{nullptr};
    CheckBox suppress{nullptr};
    if (initial) {
      field = TextBox();
      field.Text(hstring(std::wstring_view(initial, length)));
      field.PlaceholderText(L"Response");
      winui::Name(field, L"Response");
      body.Children().Append(field);
    }
    if (offer_suppression) {
      suppress = CheckBox();
      suppress.Content(
          box_value(L"Prevent this page from showing more dialogs"));
      body.Children().Append(suppress);
    }
    sheet.Content(body);
    winui::AvenPrompt::Apply(sheet, kind, false, origin);
    winui::AvenPrompt::FocusOverlay(sheet, field);
    auto overlay = std::make_shared<ApplicationQuitDialog>(
        PreparedCloseKey{}, sheet, source.window, root);
    active_prompts.emplace(
        token, PromptSession{overlay, source, reply, field, suppress, {}});
    application_quit_dialogs.emplace(source.context, overlay);
    auto operation = overlay->Show();
    operation.Completed([token](auto const& done, auto status) {
      bool approved = false;
      try {
        approved = status == Windows::Foundation::AsyncStatus::Completed &&
                   done.GetResults() == ContentDialogResult::Primary;
      } catch (...) {
      }
      FinishPrompt(token, approved);
    });
    return true;
  } catch (...) {
    active_prompts.erase(token);
    application_quit_dialogs.erase(source.context);
    return false;
  }
}

void EndPrompt(void* token, bool approved) noexcept {
  auto found = active_prompts.find(token);
  if (found == active_prompts.end())
    return;
  auto overlay = found->second.overlay;
  found->second.forced = approved;
  try {
    overlay->dialog.Hide();
  } catch (...) {
    found->second.forced = false;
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
      if (session.field)
        return false;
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
        const bool allow = presentation->dialog.DefaultButton() ==
                               ContentDialogButton::Primary &&
                           presentation->dialog.IsPrimaryButtonEnabled();
        EndPrompt(token, allow);
        return true;
      }
    }
  } catch (...) {
  }
  return false;
}
