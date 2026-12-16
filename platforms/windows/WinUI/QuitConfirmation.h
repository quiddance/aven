#ifndef AVEN_WINDOWS_WINUI_QUIT_CONFIRMATION_H_
#define AVEN_WINDOWS_WINUI_QUIT_CONFIRMATION_H_

#include "AvenPrompt.h"
#include "SidebarStyle.h"
#include "../chromium/application_quit_bridge.h"

namespace aven::winui {

struct QuitConfirmation {
  ContentDialog dialog;
  CheckBox ask;

  QuitConfirmation(const XamlRoot& root,
                   bool restore_session,
                   bool can_close_tab = false) {
    dialog.XamlRoot(root);
    dialog.Title(box_value(L"Quit Aven?"));
    winui::AvenPrompt::Apply(dialog);
    StackPanel content;
    content.Spacing(12);
    TextBlock message;
    message.Text(restore_session
                     ? L"Your Spaces and tabs are saved locally."
                     : L"Your Spaces and tabs stay saved locally. Browsing "
                       L"windows will not be restored next time.");
    message.TextWrapping(TextWrapping::Wrap);
    content.Children().Append(message);
    ask.Content(box_value(L"Ask before quitting"));
    Name(ask, L"Ask before quitting");
    ask.IsChecked(true);
    content.Children().Append(ask);
    dialog.Content(content);
    dialog.PrimaryButtonText(L"Quit Aven");
    if (can_close_tab)
      dialog.SecondaryButtonText(L"Close Current Tab");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Primary);
    AvenPrompt::FocusOverlay(dialog);
  }

  static QuitAction Resolve(ContentDialogResult result, bool can_close_tab) {
    if (result == ContentDialogResult::Primary)
      return QuitAction::kQuit;
    if (result == ContentDialogResult::Secondary && can_close_tab)
      return QuitAction::kCloseCurrentTab;
    return QuitAction::kCancel;
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_QUIT_CONFIRMATION_H_
