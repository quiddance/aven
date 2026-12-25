#ifndef AVEN_WINDOWS_CHROMIUM_WEBSITE_FULLSCREEN_H_
#define AVEN_WINDOWS_CHROMIUM_WEBSITE_FULLSCREEN_H_

#include <string_view>
#include <utility>

#include "aven_desktop/content_fullscreen.h"
#include "aven_desktop/website_fullscreen_bridge.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/render_widget_host_view.h"

namespace aven {

// WinUI owns the presenter and trusted exit affordance. Chromium owns the
// document and fullscreen lifecycle. One foreground presentation is possible
// on the shared UI thread, including private and secondary windows.
class WebsiteFullscreen {
 public:
  using Event = WebsiteFullscreenEvent;
  WebsiteFullscreen();
  ~WebsiteFullscreen();

  // Bind from the same absolute-path, process-lifetime UI module as the
  // other native capabilities. Older shells fail closed at admission.
  static void Bind(PublishWebsiteFullscreen publisher) {
    publisher_ = publisher;
  }

  uint64_t serial() const { return serial_; }
  bool active() const { return content_.active(); }
  content::WebContents* page() const { return content_.page(); }
  bool Owns(const content::WebContents* page) const {
    return content_.Owns(page);
  }
  void End(content::WebContents* page) { content_.End(page); }
  bool Exit() { return content_.Exit(); }

  // Revoke the UI while the owning HWND identity is still registered. Avoid
  // calling back into layout on a partially destroyed host.
  void Retire() {
    layout_.Reset();
    if (active())
      End(page());
  }

  bool CanEnter(content::RenderFrameHost* frame,
                content::WebContentsDelegate* delegate,
                content::WebContents* mounted,
                ShortcutRouteKey key) {
    if (!frame || !mounted || !key.window || !key.context ||
        content::WebContents::FromRenderFrameHost(frame) != mounted ||
        GetForegroundWindow() != key.window || !IsWindowEnabled(key.window) ||
        !IsWindowVisible(key.window) || IsIconic(key.window) ||
        GetWindowThreadProcessId(key.window, nullptr) != GetCurrentThreadId() ||
        !content_.CanEnter(frame, delegate, true))
      return false;
    if (active())
      return key == key_ && Owns(mounted);
    if (Current() || GetCapture())
      return false;
    return publisher_ && publisher_(key, {Event::kCheck, 0, nullptr, nullptr});
  }

  void Enter(content::RenderFrameHost* frame,
             content::WebContentsDelegate* delegate,
             content::WebContents* mounted,
             ShortcutRouteKey key,
             base::RepeatingClosure layout) {
    auto* requested =
        frame ? content::WebContents::FromRenderFrameHost(frame) : nullptr;
    if (!requested)
      return;
    const auto page = requested->GetWeakPtr();
    const auto document = frame->GetWeakDocumentPtr();
    const auto self = weak_.GetWeakPtr();
    const auto prior = serial_;
    if (!CanEnter(frame, delegate, mounted, key) || !self || !page ||
        document.AsRenderFrameHostIfValid() != frame ||
        (Current() && Current().get() != this)) {
      if (self && serial_ == prior && page && page->GetDelegate() == delegate)
        content_.RejectGranted(document, delegate);
      return;
    }
    // Nested frames reuse the current presenter. DidAcquireFullscreen
    // supplies the approved origin, including the return to an ancestor.
    if (active())
      return;
    Current() = self;
    key_ = key;
    const auto serial = serial_ = ++next_serial_;
    if (!content_.Begin(frame, delegate, true,
                        base::BindRepeating(&WebsiteFullscreen::Update, self),
                        base::BindOnce(&WebsiteFullscreen::Restore, self))) {
      if (self && serial_ == serial) {
        Current().reset();
        serial_ = 0;
      }
      return;
    }
    if (!self || !page || serial_ != serial || !Owns(page.get()))
      return;
    layout_ = std::move(layout);
    if (!Publish(Event::kEnter, content_.origin())) {
      if (self && serial_ == serial)
        Exit();
      return;
    }
    if (!self || !page || serial_ != serial || !Owns(page.get()))
      return;
    auto present = layout_;
    if (present)
      present.Run();
    if (self && page && serial_ == serial && Owns(page.get()))
      Synchronize(*page);
  }

  static bool IsCurrent(ShortcutRouteKey key,
                        const content::WebContents* page = nullptr) {
    const auto current = Current();
    return current && current->active() && current->key_ == key &&
           (!page || current->Owns(page));
  }

  static bool ExitCommand(ShortcutRouteKey key, std::string_view command) {
    const auto current = Current();
    return command == "fullscreen" && current && current->key_ == key &&
           current->Exit();
  }

  // A renderer can receive its native key directly when no window
  // pretranslator is installed (for example, a standalone Glance).
  bool HandleEscape(content::WebContents* source,
                    const input::NativeWebKeyboardEvent& event) {
    return Owns(source) && event.windows_key_code == VK_ESCAPE &&
           event.GetType() == blink::WebInputEvent::Type::kRawKeyDown &&
           GetForegroundWindow() == key_.window && Exit();
  }

  static bool Escape(const MSG& message) {
    const auto current = Current();
    if (!current || !current->active() || message.message != WM_KEYDOWN ||
        message.wParam != VK_ESCAPE)
      return false;
    const auto host = current->key_.window;
    if (GetForegroundWindow() != host || !IsWindowEnabled(host) ||
        (message.hwnd != host && !IsChild(host, message.hwnd) &&
         GetWindow(GetAncestor(message.hwnd, GA_ROOT), GW_OWNER) != host))
      return false;
    return current->Exit();
  }

 private:
  static void Synchronize(content::WebContents& page) {
    if (auto* view = page.GetRenderWidgetHostView())
      view->GetRenderWidgetHost()->SynchronizeVisualProperties();
  }

  static base::WeakPtr<WebsiteFullscreen>& Current();
  static uint64_t next_serial_;
  static PublishWebsiteFullscreen publisher_;

  static void ExitFromWindow(ShortcutRouteKey key, uint64_t serial) {
    const auto current = Current();
    if (current && current->serial_ == serial && current->key_ == key)
      current->Exit();
  }

  bool Publish(Event event, const std::string& origin) {
    const auto text = base::UTF8ToWide(origin);
    return publisher_ &&
           publisher_(key_, {event, serial_, text.c_str(), &ExitFromWindow});
  }

  void Update(const std::string& origin) {
    const auto self = weak_.GetWeakPtr();
    const auto serial = serial_;
    if (!Publish(Event::kUpdate, origin) && self && serial == serial_)
      Exit();
  }

  void Restore() {
    const auto self = weak_.GetWeakPtr();
    const auto serial = std::exchange(serial_, 0);
    auto layout = std::move(layout_);
    if (publisher_)
      publisher_(key_, {Event::kExit, serial, nullptr, nullptr});
    if (!self)
      return;
    Current().reset();
    if (layout)
      layout.Run();
  }

  ContentFullscreen content_;
  ShortcutRouteKey key_;
  uint64_t serial_ = 0;
  base::RepeatingClosure layout_;
  base::WeakPtrFactory<WebsiteFullscreen> weak_{this};
};
}  // namespace aven
#endif
