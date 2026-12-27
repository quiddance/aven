// Synthetic UI, Chromium and protocol peers. No native window or network.
#include <algorithm>
#include <array>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#define FROM_HERE 0
using HWND = void*;
template <class T>
struct raw_ptr {
  T* value;
  raw_ptr(T* pointer) : value(pointer) {}
  T* get() const { return value; }
  bool operator==(T* pointer) const { return value == pointer; }
};

bool IsWindowEnabled(HWND window) {
  return window != nullptr;
}
bool GetCapture() {
  return false;
}

namespace base {
template <class T>
struct WeakPtr {
  T* value;
  std::weak_ptr<int> life;
  WeakPtr(std::nullptr_t = nullptr) : value(nullptr) {}
  WeakPtr(T* ptr, std::weak_ptr<int> token) : value(ptr), life(token) {}
  T* get() const { return life.expired() ? nullptr : value; }
  T* operator->() const { return get(); }
  T& operator*() const { return *get(); }
  explicit operator bool() const { return get() != nullptr; }
};
template <class T>
struct WeakPtrFactory {
  T* value;
  std::shared_ptr<int> life = std::make_shared<int>(0);
  WeakPtr<T> GetWeakPtr() { return {value, life}; }
  void InvalidateWeakPtrs() { life.reset(); }
};
template <class T>
struct OnceCallback;
template <class... Args>
struct OnceCallback<void(Args...)> : std::function<void(Args...)> {
  using std::function<void(Args...)>::function;
  void Run(Args... args) && {
    auto callback = std::exchange(*this, {});
    callback(args...);
  }
  void Reset() { *this = {}; }
};
using OnceClosure = OnceCallback<void()>;
template <class T>
struct RepeatingCallback : std::function<T> {
  using std::function<T>::function;
  template <class... Args>
  auto Run(Args... args) const {
    return (*this)(args...);
  }
};
template <class Method, class T, class... Args>
auto BindOnce(Method method, WeakPtr<T> owner, Args... bound) {
  return [=](auto... args) {
    if (owner)
      ((*owner).*method)(bound..., args...);
  };
}
template <class F, class... Args>
auto BindOnce(F callback, Args... args) {
  return std::bind_front(callback, args...);
}
template <class Method, class T>
auto BindRepeating(Method method, WeakPtr<T> owner) {
  return BindOnce(method, owner);
}
struct RepeatingTimer {
  bool active = false;
  void Start(int, int, OnceClosure) { active = true; }
  void Stop() { active = false; }
};
int Milliseconds(int value) {
  return value;
}
struct SupportsUserData {
  struct Data {
    virtual ~Data() = default;
  };
};
std::u16string UTF8ToUTF16(std::string value) {
  return {value.begin(), value.end()};
}
std::wstring UTF16ToWide(std::u16string value) {
  return {value.begin(), value.end()};
}
std::u16string WideToUTF16(std::wstring_view value) {
  return {value.begin(), value.end()};
}
}  // namespace base

namespace gfx {
void ElideString(const std::u16string& text, int limit, std::u16string* out) {
  *out = text.substr(0, limit);
}
void ElideRectangleString(const std::u16string& text,
                          int rows,
                          int columns,
                          bool,
                          std::u16string* out) {
  assert(rows >= 0 && columns >= 0);
  *out = text.substr(
      0, static_cast<std::size_t>(rows) * static_cast<std::size_t>(columns));
}
}  // namespace gfx
namespace url {
struct Origin {
  std::string name = "https://fixture.invalid";
  bool opaque() const { return name.empty(); }
  std::string Serialize() const { return name; }
  bool operator==(const Origin&) const = default;
};
}  // namespace url

namespace content {
enum class Visibility { VISIBLE, HIDDEN };
struct WebContents;
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame = nullptr;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame; }
};
struct RenderFrameHost {
  WebContents* owner;
  bool live = true, active = true;
  url::Origin origin{};
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
  bool IsActive() const { return active; }
  bool IsRenderFrameLive() const { return live; }
  const url::Origin& GetLastCommittedOrigin() { return origin; }
};
struct NavigationEntry {
  int id;
  int GetUniqueID() const { return id; }
};
struct WebContents {
  base::WeakPtrFactory<WebContents> weak{this};
  RenderFrameHost frame{this};
  RenderFrameHost* main = &frame;
  NavigationEntry* pending = nullptr;
  std::unique_ptr<base::SupportsUserData::Data> data;
  bool destroyed = false, crashed = false;
  auto GetWeakPtr() { return weak.GetWeakPtr(); }
  auto GetUserData(const void*) { return data.get(); }
  void SetUserData(const void*,
                   std::unique_ptr<base::SupportsUserData::Data> next) {
    data = std::move(next);
  }
  auto GetPrimaryMainFrame() { return main; }
  auto GetPendingEntry() { return pending; }
  auto& GetController() { return *this; }
  bool IsBeingDestroyed() { return destroyed; }
  bool IsCrashed() { return crashed; }
  bool IsShowingContextMenu() { return false; }
  Visibility visibility = Visibility::VISIBLE;
  auto GetVisibility() { return visibility; }
  static WebContents* FromRenderFrameHost(RenderFrameHost* f) {
    return f->owner;
  }
};
enum JavaScriptDialogType {
  JAVASCRIPT_DIALOG_TYPE_ALERT,
  JAVASCRIPT_DIALOG_TYPE_CONFIRM,
  JAVASCRIPT_DIALOG_TYPE_PROMPT
};
struct JavaScriptDialogManager {
  using DialogClosedCallback =
      base::OnceCallback<void(bool, const std::u16string&)>;
  virtual JavaScriptDialogManager* GetJavaScriptDialogManager(WebContents*) {
    return this;
  }
  virtual void RunJavaScriptDialog(WebContents*,
                                   RenderFrameHost*,
                                   JavaScriptDialogType,
                                   const std::u16string&,
                                   const std::u16string&,
                                   DialogClosedCallback,
                                   bool*) = 0;
  virtual void RunBeforeUnloadDialog(WebContents*,
                                     RenderFrameHost*,
                                     bool,
                                     DialogClosedCallback) = 0;
  virtual bool HandleJavaScriptDialog(WebContents*,
                                      bool,
                                      const std::u16string*) {
    return true;
  }
  virtual void CancelDialogs(WebContents*, bool) = 0;
  virtual ~JavaScriptDialogManager() = default;
};
struct LoginDelegate {
  using LoginAuthRequiredCallback = base::OnceCallback<void(bool)>;
};
}  // namespace content
namespace net {
struct AuthChallengeInfo {
  bool is_proxy;
};
}  // namespace net
struct LoginHandler {
  using LoginModelData = int;
  content::WebContents* page;
  content::LoginDelegate::LoginAuthRequiredCallback reply;
  LoginHandler(const net::AuthChallengeInfo&,
               content::WebContents* source,
               content::LoginDelegate::LoginAuthRequiredCallback callback)
      : page(source), reply(std::move(callback)) {}
  virtual ~LoginHandler() = default;
  virtual void NotifyAuthSupplied(std::u16string_view, std::u16string_view) {
    assert(false);
  }
  virtual bool BuildViewImpl(const std::u16string&,
                             const std::u16string&,
                             LoginModelData*) = 0;
  virtual void CloseDialog() = 0;
  auto web_contents() { return page; }
  void PrepareForDestruction() { reply.Reset(); }
  void SetAuth(std::u16string_view name, std::u16string_view value) {
    assert(name == u"synthetic" && value == u"fixture");
    NotifyAuthSupplied(name, value);
    CloseDialog();
    std::move(reply).Run(true);
  }
  void CancelAuth(bool others) {
    assert(!others);
    CloseDialog();
    std::move(reply).Run(false);
  }
};
using GURL = int;
struct ExternalProtocolHandler {
  static inline int approvals = 0;
  static void LaunchUrlWithoutSecurityCheck(GURL url,
                                            content::WebContents* owner,
                                            content::WeakDocumentPtr document) {
    assert(url == 42 && document.frame->owner == owner);
    ++approvals;
  }
};
namespace views {
struct Widget {
  base::WeakPtrFactory<Widget> weak{this};
  auto GetWeakPtr() { return weak.GetWeakPtr(); }
};
HWND HWNDForWidget(Widget* widget) {
  return widget;
}
}  // namespace views
namespace javascript_dialogs {
struct AppModalDialogQueue : content::JavaScriptDialogManager {
  void RunJavaScriptDialog(content::WebContents*,
                           content::RenderFrameHost*,
                           content::JavaScriptDialogType,
                           const std::u16string&,
                           const std::u16string&,
                           DialogClosedCallback,
                           bool*) override {
    assert(false);
  }
  bool busy = false;
  static AppModalDialogQueue* GetInstance() {
    static AppModalDialogQueue queue;
    return &queue;
  }
  bool HasActiveDialog() { return busy; }
  void CancelDialogs(content::WebContents*, bool) override {}
  void RunBeforeUnloadDialog(
      content::WebContents*,
      content::RenderFrameHost*,
      bool,
      content::JavaScriptDialogManager::DialogClosedCallback) override {
    assert(false);
  }
};
using AppModalDialogManager = AppModalDialogQueue;
}  // namespace javascript_dialogs

#include "web_prompt_kind.h"
#include "web_prompt.h"
#include "web_prompt_text.h"
#include "web_prompt_bridge.h"
#include "web_prompt_hooks.h"

namespace aven {
struct WindowsWindow : content::JavaScriptDialogManager {
  base::WeakPtrFactory<WindowsWindow> weak_factory_{this};
  std::unique_ptr<views::Widget> renderer_ = std::make_unique<views::Widget>();
  struct Pane {
    content::WebContents* source;
    Pane* web = this;
    auto web_contents() { return source; }
  };
  content::WebContents source, sibling;
  content::WebContents* selected = &source;
  std::array<Pane, 1> panes_{{Pane{&source}}};
  void* host_ = this;
  void* presentation = this;
  bool command_open_ = false, pinned_library_ = false,
       pinned_quick_view_surface_ = false, split_layout_ = false;
  bool accessible = true, foreground = true, ready = true, show = true,
       cancel_on_show = false;
  struct {
    void Cancel() {}
  } page_focus_handoff_;
  int focus = 0, dismissals = 0;
  uint64_t next = 0, shown = 0;
  WebPromptReply reply = nullptr;
  WebPromptKind kind{};
  std::wstring origin, message, initial;
  auto active() const { return selected; }
  bool IsRegularChild() { return false; }
  bool IsPinnedRegularOwner() { return ready; }
  bool IsWorkspacePageAccessible(content::WebContents*) { return accessible; }
  bool RegularWindowHasForeground() { return foreground; }
  bool RegularPageMounted(content::WebContents* page) {
    return page == selected;
  }
  void* PresentationContext() { return presentation; }
  static auto FindPresentation(void* token) {
    return static_cast<WindowsWindow*>(token);
  }
  static auto PresentationWindow(WindowsWindow* window) { return window; }
  void* NextPresentationToken() { return reinterpret_cast<void*>(++next); }
  bool (*can_use_page_history_)(HWND) = [](HWND) { return true; };
  void FocusPinnedSplitAfterCommand() { ++focus; }
  HWND UniquePinnedRendererFocusChild(content::WebContents& page, HWND) {
    return &page;
  }
  HWND CapturePinnedRendererFocusTarget(content::WebContents& page,
                                        HWND,
                                        HWND target) {
    assert(target == &page);
    return target;
  }
  void QueuePinnedPageFocus(content::WebContents& page,
                            HWND target,
                            std::nullopt_t,
                            std::nullopt_t,
                            bool,
                            bool) {
    assert(&page == selected && target == selected);
    ++focus;
  }

#include "web_prompt_native.h"

  WindowsWindow() {
    set_web_prompt_ = [](HWND, void* token, uint64_t id,
                         const WebPromptDisplay* display,
                         WebPromptReply callback) {
      auto& window = *FindPresentation(token);
      if (!display) {
        assert(window.shown == id);
        ++window.dismissals;
        // Hide can complete synchronously. Even a delayed approval must lose.
        window.reply(token, id, true, L"late", 4, L"late", 4);
        return true;
      }
      if (!window.show)
        return false;
      window.shown = id;
      window.reply = callback;
      window.kind = display->kind;
      window.origin = display->origin;
      window.message.assign(display->message, display->message_length);
      window.initial.assign(display->initial, display->initial_length);
      if (window.cancel_on_show)
        window.CancelWebPrompt(id);
      return true;
    };
    WebPromptPage::Configure(
        &source, [this](auto* page, auto* frame, const WebPrompt& request,
                        WebPromptAnswer answer) {
          return ShowWebPrompt(page, frame, request, std::move(answer));
        });
  }
};
}  // namespace aven

using namespace aven;
using namespace content;

int main() {
  {
    WindowsWindow window;
    bool suppressed = false;
    int answers = 0;
    const std::u16string initial(u"a\0b", 3);
    window.RunJavaScriptDialog(
        &window.source, &window.source.frame, JAVASCRIPT_DIALOG_TYPE_PROMPT,
        u"Literal response", initial,
        [&](bool accepted, const std::u16string& value) {
          assert(accepted && value == std::u16string(u"x\0y", 3));
          ++answers;
        },
        &suppressed);
    assert(!suppressed && window.initial == std::wstring(L"a\0b", 3));
    // Only the supplied span belongs to the reply, even with a NUL inside it.
    window.reply(&window, window.shown, true, L"x\0y!", 3, L"", 0);
    assert(answers == 1);
  }
  for (int scenario = 0; scenario < 17; ++scenario) {
    WindowsWindow window;
    auto& page = window.source;
    RenderFrameHost subframe{&page};
    subframe.origin.name = "https://frame.invalid";
    bool suppressed = false;
    int answers = 0;
    auto reply = [&](bool accepted, const std::u16string& text) {
      ++answers;
      assert(accepted == (scenario == 0));
      assert(text == (accepted ? u"synthetic" : u""));
    };
    window.RunJavaScriptDialog(&page, &subframe, JAVASCRIPT_DIALOG_TYPE_PROMPT,
                               u"<b>&literal", std::u16string(3000, u'x'),
                               reply, &suppressed);
    assert(!suppressed && window.kind == WebPromptKind::kText &&
           window.origin == L"https://frame.invalid" &&
           window.message == L"<b>&literal" && window.initial.size() == 2000);
    window.RunJavaScriptDialog(&page, &page.frame, JAVASCRIPT_DIALOG_TYPE_ALERT,
                               {}, {}, reply, &suppressed);
    assert(suppressed && answers == 0);
    window.CancelDialogs(&window.sibling, true);
    assert(answers == 0);
    window.RunBeforeUnloadDialog(
        &window.sibling, &window.sibling.frame, true,
        [](bool accepted, auto) { assert(!accepted); });
    NavigationEntry pending{1};
    switch (scenario) {
      case 0:
        window.split_layout_ = true;
        break;
      case 1:
        window.accessible = false;
        break;
      case 2:
        window.selected = &window.sibling;
        break;
      case 3:
        page.main = &subframe;
        break;
      case 4:
        subframe.live = false;
        break;
      case 5:
        subframe.active = false;
        break;
      case 6:
        window.foreground = false;
        break;
      case 7:
        window.ready = false;
        break;
      case 8:
        window.renderer_ = std::make_unique<views::Widget>();
        break;
      case 9:
        window.pinned_quick_view_surface_ = true;
        break;
      case 10:
        page.pending = &pending;
        break;
      case 11:
        page.weak.InvalidateWeakPtrs();
        break;
      case 12:
        page.crashed = true;
        break;
      case 13:
        window.CancelDialogs(&page, true);
        break;
      case 14:
        window.command_open_ = true;
        break;
      case 15:
        page.visibility = Visibility::HIDDEN;
        break;
      case 16:
        // A surviving window cannot approve after its binding retires.
        window.presentation = nullptr;
        break;
    }
    if (scenario % 2 == 1)
      window.ValidateWebPrompt();
    window.reply(&window, window.shown, true, L"synthetic", 9, L"", 0);
    window.reply(&window, window.shown, true, L"late", 4, L"", 0);
    assert(answers == 1 && !window.web_prompt_watch_.active);
    assert(window.focus == (scenario == 0));
  }
  for (auto type :
       {JAVASCRIPT_DIALOG_TYPE_ALERT, JAVASCRIPT_DIALOG_TYPE_CONFIRM}) {
    WindowsWindow window;
    bool suppressed = false;
    int answers = 0;
    auto run = [&] {
      window.RunJavaScriptDialog(
          &window.source, &window.source.frame, type,
          std::u16string(u"a\0b", 3), {},
          [&](bool accepted, auto) {
            assert(accepted);
            ++answers;
            window.selected = &window.sibling;
          },
          &suppressed);
    };
    window.cancel_on_show = true;
    run();
    assert(suppressed && !answers && window.dismissals == 1);
    window.cancel_on_show = false;
    run();
    assert(!suppressed && window.message.size() == 3);
    assert(!window.HandleJavaScriptDialog(&window.source, true, nullptr));
    window.reply(&window, window.shown, true, L"", 0, L"", 0);
    assert(answers == 1 && !window.focus);
    assert(window.HandleJavaScriptDialog(&window.source, false, nullptr));
  }
  for (bool proxy : {true, false}) {
    for (int scenario = 0; scenario < 4; ++scenario) {
      WindowsWindow window;
      NavigationEntry pending{1}, replaced{2};
      window.source.pending = &pending;
      int answers = 0;
      std::unique_ptr<LoginHandler> login = std::make_unique<WebLoginHandler>(
          net::AuthChallengeInfo{proxy}, &window.source, [&](bool accepted) {
            ++answers;
            assert(accepted == (scenario == 0));
          });
      assert(login->BuildViewImpl(u"fixture.invalid", u"explanation", nullptr));
      assert(window.kind ==
             (proxy ? WebPromptKind::kProxy : WebPromptKind::kServer));
      assert(window.origin == L"fixture.invalid" && window.initial.empty());
      if (scenario == 1)
        window.source.pending = &replaced;
      if (scenario == 2)
        login.reset();
      window.reply(&window, window.shown, scenario != 3, L"synthetic", 9,
                   L"fixture", 7);
      assert(answers == (scenario == 2 ? 0 : 1));
      assert(!window.web_prompt_.id());
      assert(window.focus == (scenario == 0 || scenario == 3));
    }
  }
  WindowsWindow window;
  auto& page = window.source;
  auto native = std::exchange(window.set_web_prompt_, nullptr);
  assert(window.GetJavaScriptDialogManager(&page) ==
         javascript_dialogs::AppModalDialogManager::GetInstance());
  window.set_web_prompt_ = native;
  assert(window.GetJavaScriptDialogManager(&page) == &window);
  assert(window.GetJavaScriptDialogManager(&window.sibling) ==
         javascript_dialogs::AppModalDialogManager::GetInstance());
  assert(ShowExternalAppPrompt(42, &page, url::Origin{},
                               page.frame.GetWeakDocumentPtr(), u"Fixture App",
                               false, false));
  assert(ShowExternalAppPrompt(42, &page, url::Origin{},
                               page.frame.GetWeakDocumentPtr(), u"Fixture App",
                               true, true));
  assert(!window.shown);
  auto request = [&] {
    assert(ShowExternalAppPrompt(42, &page, url::Origin{},
                                 page.frame.GetWeakDocumentPtr(),
                                 u"Fixture App", true, false));
  };
  page.frame.origin.name = "https://different.invalid";
  request();
  assert(!window.shown);
  page.frame.origin = {};
  window.show = false;
  request();
  assert(!window.web_prompt_.id() && !window.web_prompt_watch_.active);
  window.show = true;
  request();
  window.accessible = false;
  window.ValidateWebPrompt();
  window.reply(&window, window.shown, true, L"", 0, L"", 0);
  assert(!ExternalProtocolHandler::approvals && !window.web_prompt_.id());
  window.accessible = true;
  request();
  const auto first = window.shown;
  assert(window.kind == WebPromptKind::kExternal &&
         window.message == L"Fixture App");
  window.reply(&window, first, false, L"", 0, L"", 0);
  request();
  window.reply(&window, first, true, L"", 0, L"", 0);
  assert(window.shown != first && !ExternalProtocolHandler::approvals);
  window.reply(&window, window.shown, true, L"", 0, L"", 0);
  window.reply(&window, window.shown, true, L"", 0, L"", 0);
  assert(ExternalProtocolHandler::approvals == 1);
}
