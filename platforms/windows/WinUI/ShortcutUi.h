#ifndef AVEN_WINDOWS_WINUI_SHORTCUT_UI_H_
#define AVEN_WINDOWS_WINUI_SHORTCUT_UI_H_

#include <string_view>
#include <winrt/Microsoft.UI.Text.h>
#include "AppIcon.h"
#include "SidebarStyle.h"

namespace aven::winui {
inline bool IsShortcutEditing(std::string_view command) {
  return command == "undo" || command == "redo" || command == "cut" ||
         command == "copy" || command == "paste" ||
         command == "pasteMatchingStyle" || command == "selectAll";
}
inline DependencyObject ShortcutFocusedElement(const FrameworkElement& root) {
  if (!root || !root.IsLoaded() || !root.XamlRoot())
    return nullptr;
  const auto focus = Input::FocusManager::GetFocusedElement(root.XamlRoot())
                         .try_as<DependencyObject>();
  for (auto current = focus; current;
       current = VisualTreeHelper::GetParent(current)) {
    if (const auto element = current.try_as<FrameworkElement>();
        element &&
        (!element.IsLoaded() || element.Visibility() != Visibility::Visible))
      return nullptr;
    if (const auto control = current.try_as<Control>();
        control && !control.IsEnabled())
      return nullptr;
    if (current == root)
      return focus;
  }
  return nullptr;
}
inline bool ShortcutMenuOpen(const FrameworkElement& root) {
  if (!root || !root.XamlRoot())
    return false;
  for (const auto& popup :
       VisualTreeHelper::GetOpenPopupsForXamlRoot(root.XamlRoot())) {
    if (popup.Child().try_as<MenuFlyoutPresenter>())
      return true;
  }
  return false;
}
inline bool ShortcutHasTextFocus(const FrameworkElement& root) {
  const auto focus = ShortcutFocusedElement(root);
  return focus && (focus.try_as<TextBox>() || focus.try_as<PasswordBox>() ||
                   focus.try_as<RichEditBox>());
}
inline bool PerformShortcutEditing(const FrameworkElement& root,
                                   std::string_view command) {
  if (!IsShortcutEditing(command) || !root || !root.IsLoaded() ||
      !root.XamlRoot())
    return false;
  const auto focus = ShortcutFocusedElement(root);
  if (!focus)
    return false;
  if (const auto text = focus.try_as<TextBox>()) {
    if (command == "copy")
      text.CopySelectionToClipboard();
    else if (command == "selectAll")
      text.SelectAll();
    else if (!text.IsReadOnly()) {
      if (command == "cut")
        text.CutSelectionToClipboard();
      else if (command == "paste" || command == "pasteMatchingStyle")
        text.PasteFromClipboard();
      else if (command == "undo" && text.CanUndo())
        text.Undo();
      else if (command == "redo" && text.CanRedo())
        text.Redo();
    }
    return true;
  }
  if (const auto text = focus.try_as<RichEditBox>()) {
    const auto document = text.Document();
    const auto selection = document.Selection();
    if (command == "copy")
      selection.Copy();
    else if (command == "selectAll")
      selection.Expand(Microsoft::UI::Text::TextRangeUnit::Story);
    else if (!text.IsReadOnly()) {
      if (command == "cut")
        selection.Cut();
      else if (command == "paste")
        selection.Paste(0);
      else if (command == "pasteMatchingStyle")
        selection.Paste(CF_UNICODETEXT);
      else if (command == "undo" && document.CanUndo())
        document.Undo();
      else if (command == "redo" && document.CanRedo())
        document.Redo();
    }
    return true;
  }
  if (const auto password = focus.try_as<PasswordBox>()) {
    if (command == "paste" || command == "pasteMatchingStyle")
      password.PasteFromClipboard();
    else if (command == "selectAll")
      password.SelectAll();
    return true;
  }
  if (const auto text = focus.try_as<TextBlock>(); text && command == "copy") {
    text.CopySelectionToClipboard();
    return true;
  }
  return false;
}
inline void DisableLegacyBrowserAccelerators(const FrameworkElement& root) {
  for (const auto& key : root.KeyboardAccelerators())
    key.IsEnabled(false);
}
inline bool PerformShortcutWindow(
    const winrt::Microsoft::UI::Windowing::AppWindow& window,
    std::string_view command) {
  using namespace winrt::Microsoft::UI::Windowing;
  if (!window)
    return false;
  if (command == "fullscreen") {
    window.SetPresenter(window.Presenter().Kind() ==
                                AppWindowPresenterKind::FullScreen
                            ? AppWindowPresenterKind::Overlapped
                            : AppWindowPresenterKind::FullScreen);
    return true;
  }
  if (command == "minimize") {
    const auto presenter = window.Presenter().try_as<OverlappedPresenter>();
    if (!presenter)
      return false;
    presenter.Minimize();
    return true;
  }
  return false;
}
}  // namespace aven::winui
#endif
