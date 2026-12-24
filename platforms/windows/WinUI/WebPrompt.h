#ifndef AVEN_WINDOWS_WINUI_WEB_PROMPT_H_
#define AVEN_WINDOWS_WINUI_WEB_PROMPT_H_

#include "AvenPrompt.h"
#include "SidebarStyle.h"
#include "../chromium/web_prompt_bridge.h"

namespace aven::winui {

struct WebPromptCard {
  ContentDialog dialog;
  TextBox input{nullptr};
  PasswordBox password{nullptr};

  WebPromptCard(const XamlRoot& root, const WebPromptDisplay& request) {
    const bool login = request.kind == WebPromptKind::kServer ||
                       request.kind == WebPromptKind::kProxy;
    const bool external = request.kind == WebPromptKind::kExternal;
    const bool editor = login || request.kind == WebPromptKind::kText;
    const auto title = request.kind == WebPromptKind::kProxy
                           ? L"Sign in to this proxy"
                       : login    ? L"Sign in to this server"
                       : external ? L"Open another app?"
                                  : L"Website message";
    dialog.XamlRoot(root);
    dialog.Title(box_value(hstring(title)));
    Name(dialog, title);
    StackPanel content;
    content.Spacing(12);
    TextBlock origin;
    origin.Text(request.origin);
    origin.TextWrapping(TextWrapping::Wrap);
    content.Children().Append(origin);
    if (request.message_length) {
      TextBlock message;
      message.Text(hstring(request.message, request.message_length));
      message.TextWrapping(TextWrapping::Wrap);
      if (external) {
        std::wstring label = L"Application: ";
        label.append(request.message, request.message_length);
        Name(message, hstring(label));
      }
      content.Children().Append(message);
    }
    if (editor) {
      input = TextBox();
      const auto label = login ? L"Username" : L"Response";
      if (login) {
        input.IsSpellCheckEnabled(false);
        input.IsTextPredictionEnabled(false);
      }
      input.Header(box_value(hstring(label)));
      Name(input, label);
      input.Text(hstring(request.initial, request.initial_length));
      content.Children().Append(input);
      dialog.Opened([weak = make_weak(input)](auto&&, auto&&) {
        if (auto field = weak.get()) {
          field.Focus(FocusState::Programmatic);
          field.SelectAll();
        }
      });
    }
    if (login) {
      password = PasswordBox();
      password.Header(box_value(L"Password"));
      Name(password, L"Password");
      password.PasswordRevealMode(PasswordRevealMode::Hidden);
      content.Children().Append(password);
    }
    if (external) {
      // A key repeat or the click that opened the dialog must not launch an
      // app.
      dialog.PreviewKeyDown([](const auto& sender, const auto& event) {
        using Key = winrt::Windows::System::VirtualKey;
        if (event.Key() == Key::Enter || event.Key() == Key::Escape) {
          event.Handled(true);
          sender.template as<ContentDialog>().Hide();
        }
      });
      dialog.Opened([](const ContentDialog& opened, auto&&) {
        opened.PrimaryButtonClick([start = std::chrono::steady_clock::now()](
                                      auto&&, const auto& args) {
          if (std::chrono::steady_clock::now() - start <
              std::chrono::milliseconds(500))
            args.Cancel(true);
        });
      });
    }
    ScrollViewer scroll;
    scroll.MaxHeight(320);
    scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    scroll.Content(content);
    dialog.Content(scroll);
    dialog.PrimaryButtonText(login      ? L"Sign In"
                             : external ? L"Open App"
                                        : L"OK");
    if (request.kind != WebPromptKind::kAlert)
      dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(external ? ContentDialogButton::Close
                                  : ContentDialogButton::Primary);
    AvenPrompt::Decorate(
        dialog, external ? PromptKind::kPermission : PromptKind::kNormal,
        editor);
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_WEB_PROMPT_H_
