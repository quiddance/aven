#ifndef AVEN_WINDOWS_WINUI_QUIT_CONFIRMATION_H_
#define AVEN_WINDOWS_WINUI_QUIT_CONFIRMATION_H_

#include <string>

#include "AvenPrompt.h"
#include "SidebarStyle.h"
#include "../chromium/application_quit_bridge.h"

namespace aven::winui {

struct QuitConfirmation {
  ContentDialog dialog;
  CheckBox ask;

  static std::wstring Message(bool restore_session, bool private_open) {
    std::wstring text =
        private_open ? L"Your regular Spaces and tabs are saved locally. "
                       L"Quitting clears the private session."
                     : L"Your Spaces and tabs are saved locally.";
    if (!restore_session)
      text += L" Browsing windows will not be restored next time.";
    return text;
  }

  QuitConfirmation(const XamlRoot& root,
                   bool restore_session,
                   bool can_close_tab = false,
                   bool private_open = false) {
    dialog.XamlRoot(root);
    dialog.Title(box_value(L"Quit Aven?"));
    winui::AvenPrompt::Decorate(dialog);
    StackPanel content;
    content.Spacing(12);
    TextBlock message;
    message.Text(Message(restore_session, private_open));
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
    dialog.DefaultButton(ContentDialogButton::Close);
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
