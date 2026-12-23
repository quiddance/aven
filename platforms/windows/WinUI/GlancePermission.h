#ifndef AVEN_WINDOWS_WINUI_GLANCE_PERMISSION_H_
#define AVEN_WINDOWS_WINUI_GLANCE_PERMISSION_H_

#include <memory>
#include <optional>
#include <utility>
#include <vector>

#include "../chromium/application_quit_bridge.h"
#include "../chromium/page_actions_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// The Glance and its Quick View have separate header anchors. A flyout owns
// only copied strings and an immutable route to one request. A late Closed or
// Click from a previous flyout must never target its replacement.
class GlancePermission {
 public:
  explicit GlancePermission(const SidebarStyle& style)
      : anchor_(style.MakeAddressButton(L"Site Permission Request",
                                        L"slider.horizontal.3")) {
    anchor_.Foreground(style.accent());
    anchor_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        anchor_, Automation::Peers::AutomationLiveSetting::Polite);
  }

  const Button& Anchor() const { return anchor_; }

  void Clear() {
    if (const auto previous = std::exchange(request_, nullptr)) {
      previous->reply = nullptr;
      previous->pending.reset();
      anchor_.Flyout(nullptr);
      anchor_.Visibility(Visibility::Collapsed);
      if (previous->panel.IsOpen())
        previous->panel.Hide();
    }
  }

  bool Update(ShortcutRouteKey key,
              const SitePermissionDisplay* display,
              bool auto_open,
              GlancePermissionCallback reply) {
    if (!display) {
      Clear();
      return true;
    }
    if (!reply || !display->token || !display->origin || !display->embedding ||
        !display->message || !display->allow || !display->block)
      return false;
    if (!request_ || request_->token != display->token ||
        request_->key != key) {
      Clear();
      auto request = std::make_shared<Request>();
      request->Build(key, *display, reply);
      request_ = request;
      anchor_.Flyout(request->panel);
      anchor_.Visibility(Visibility::Visible);
    }
    const auto current = request_;
    if (!current || !current->reply)
      return false;
    for (const auto& button : current->choices)
      button.IsEnabled(current->shown && display->can_decide);
    if (auto_open && !current->shown && !current->panel.IsOpen() &&
        anchor_.IsLoaded() && anchor_.ActualWidth() > 0 &&
        GetForegroundWindow() == key.window)
      current->panel.ShowAt(anchor_);
    return true;
  }

 private:
  struct Request : std::enable_shared_from_this<Request> {
    ShortcutRouteKey key{};
    uint64_t token = 0;
    GlancePermissionCallback reply = nullptr;
    Flyout panel;
    std::vector<Button> choices;
    bool shown = false;
    std::optional<SitePermissionDecision> pending;

    void Build(ShortcutRouteKey route,
               const SitePermissionDisplay& display,
               GlancePermissionCallback callback) {
      key = route;
      token = display.token;
      reply = callback;
      StackPanel body;
      body.MaxWidth(336);
      body.Spacing(8);
      const auto text = [&](const wchar_t* label) {
        TextBlock line;
        line.Text(label);
        line.TextWrapping(TextWrapping::Wrap);
        Name(line, label);
        body.Children().Append(line);
      };
      text(display.origin);
      if (*display.embedding)
        text(display.embedding);
      text(display.message);
      const auto weak = weak_from_this();
      const auto add = [&](const wchar_t* label,
                           SitePermissionDecision choice) {
        Button button;
        button.Content(box_value(hstring(label)));
        Name(button, label);
        button.HorizontalAlignment(HorizontalAlignment::Stretch);
        if (choice != SitePermissionDecision::kDismiss) {
          button.IsEnabled(false);
          choices.push_back(button);
        }
        button.Click([weak, choice](auto&&, auto&&) {
          // WinUI restores its own focus as the flyout closes. Keep the
          // choice only on this request until that transition finishes.
          if (const auto self = weak.lock(); self && self->shown &&
                                             self->reply && !self->pending &&
                                             self->panel.IsOpen()) {
            self->pending = choice;
            self->panel.Hide();
          }
        });
        body.Children().Append(button);
      };
      // The initial keyboard target must never grant access.
      add(L"Cancel", SitePermissionDecision::kDismiss);
      add(display.block, SitePermissionDecision::kBlock);
      if (display.allows_once)
        add(L"Allow This Time", SitePermissionDecision::kAllowOnce);
      add(display.allow, SitePermissionDecision::kAllow);
      panel.Content(body);
      panel.ShouldConstrainToRootBounds(false);
      panel.Opened([weak](auto&&, auto&&) {
        if (const auto self = weak.lock()) {
          self->pending.reset();
          self->shown = self->reply &&
                        self->reply(self->key, self->token, nullptr, false);
          if (!self->shown)
            self->panel.Hide();
        }
      });
      panel.Closed([weak](auto&&, auto&&) {
        const auto self = weak.lock();
        if (!self || !self->shown || !self->reply || self->panel.IsOpen())
          return;
        const auto pending = std::exchange(self->pending, std::nullopt);
        const auto choice = pending.value_or(SitePermissionDecision::kDismiss);
        self->shown = false;
        const auto reply = std::exchange(self->reply, nullptr);
        if (!reply(self->key, self->token, &choice, pending.has_value()))
          self->reply = reply;
      });
    }
  };

  Button anchor_;
  std::shared_ptr<Request> request_;
};

}  // namespace aven::winui

#endif
