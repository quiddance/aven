// Included only by the digest-checked, synthetic attached-popup diagnostic.
#pragma once

namespace {
using Popup = controls::Primitives::Popup;

// Avoid WinUI teardown and blocking log writes on a visibility violation.
[[noreturn]] void VisibilityFailure() {
  OwnedFixtureWatchdog::fail(126);
}

void RequireHiddenWindows() {
  Require(EnumWindows(
              [](HWND hwnd, LPARAM) -> BOOL {
                DWORD pid{};
                GetWindowThreadProcessId(hwnd, &pid);
                if (pid == GetCurrentProcessId()) {
                  if (IsWindowVisible(hwnd) || hwnd == GetForegroundWindow())
                    VisibilityFailure();
                }
                return TRUE;
              },
              0),
          "window enumeration");
}

// Observe only this fixture's process, including transient top-level windows.
struct HiddenWindows {
  static void CALLBACK Observe(HWINEVENTHOOK,
                               DWORD event,
                               HWND hwnd,
                               LONG object,
                               LONG,
                               DWORD,
                               DWORD) {
    if (event == EVENT_SYSTEM_FOREGROUND)
      VisibilityFailure();
    if (hwnd && object == OBJID_WINDOW && GetAncestor(hwnd, GA_ROOT) == hwnd)
      VisibilityFailure();
  }

  static HWINEVENTHOOK Watch(DWORD event) {
    auto hook =
        SetWinEventHook(event, event, nullptr, Observe, GetCurrentProcessId(),
                        0, WINEVENT_OUTOFCONTEXT);
    Require(hook != nullptr, "fixture window hook");
    return hook;
  }

  HWINEVENTHOOK show = Watch(EVENT_OBJECT_SHOW);
  HWINEVENTHOOK activate = Watch(EVENT_SYSTEM_FOREGROUND);

  ~HiddenWindows() {
    RequireHiddenWindows();
    Require(UnhookWinEvent(show) && UnhookWinEvent(activate),
            "remove window hooks");
  }
};

void OpenAttached(Popup& popup,
                  Bar* bar,
                  const controls::Border& surface,
                  const xaml::XamlRoot& owner) {
  RequireHiddenWindows();
  if (bar) {
    bar->Layout(0, 384, 720);
    popup = (*bar).*PopupMember(PopupTag{});
    Require(bar->Show(owner, false), "Find popup failed to open");
  } else {
    surface.Width(360);
    popup = Popup();
    popup.ShouldConstrainToRootBounds(false);
    popup.IsLightDismissEnabled(false);
    popup.HorizontalOffset(12);
    popup.VerticalOffset(52);
    popup.Child(surface);
    popup.XamlRoot(owner);
    popup.IsOpen(true);
  }
  RequireHiddenWindows();
  Require(popup.IsOpen() && !popup.IsConstrainedToRootBounds(),
          "popup attachment");
}

void CheckAttached(const Popup& popup,
                   const xaml::XamlRoot& owner,
                   const controls::Border& surface,
                   const controls::TextBox& editor,
                   xaml::ElementTheme requested,
                   int commits) {
  RequireHiddenWindows();
  const auto brush =
      editor.Foreground().as<xaml::Media::SolidColorBrush>().Color();
  std::fprintf(
      stderr,
      "popup requested=%d surface=%d editor=%d argb=%d,%d,%d,%d commits=%d\n",
      int(requested), int(surface.ActualTheme()), int(editor.ActualTheme()),
      brush.A, brush.R, brush.G, brush.B, commits);
  Require(popup.IsOpen() && !popup.IsConstrainedToRootBounds() &&
              popup.XamlRoot() == owner && popup.Child() == surface &&
              popup.HorizontalOffset() == 12 && popup.VerticalOffset() == 52,
          "popup changed during capture");
}
}  // namespace
