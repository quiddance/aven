#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace base {
template <typename T>
using WeakPtr = std::shared_ptr<T>;
template <typename Signature>
struct RepeatingCallback : std::function<Signature> {
  using std::function<Signature>::function;
  bool Run() const { return (*this)(); }
};
template <typename... Args>
auto BindRepeating(Args&&... args) {
  return std::bind_front(std::forward<Args>(args)...);
}
struct Value {
  std::string title, text;
  std::vector<Value> rows;
  bool heading = false;
  const Value* GetIfDict() const { return this; }
  const std::string* FindString(std::string key) const {
    return key == "title" ? &title : &text;
  }
  const auto* FindList(const char*) const { return &rows; }
  std::optional<bool> FindBool(const char*) const { return heading; }
};
template <typename Signature>
struct OnceCallback : std::function<Signature> {
  using std::function<Signature>::function;
  template <typename T>
  void Run(T&& value) {
    (*this)(std::forward<T>(value));
  }
};
template <typename... Args>
auto BindOnce(Args&&... args) {
  return std::bind_front(std::forward<Args>(args)...);
}
std::u16string UTF8ToUTF16(std::string value) {
  return {value.begin(), value.end()};
}
template <typename T>
std::wstring UTF8ToWide(const T& value) {
  return {value.begin(), value.end()};
}
auto UTF16ToWide(const std::u16string& value) {
  return UTF8ToWide(value);
}
}  // namespace base

constexpr int IDR_WEB_DISTILLER_JS = 1;
constexpr int ISOLATED_WORLD_ID_CHROME_INTERNAL = 2;
namespace ui {
struct ResourceBundle {
  static inline bool installed = true;
  static bool HasSharedInstance() { return true; }
  static ResourceBundle GetSharedInstance() { return {}; }
  bool HasDataResource(int id) const {
    return installed && id == IDR_WEB_DISTILLER_JS;
  }
};
}  // namespace ui
namespace web_distiller {
struct DistillerOptions {};
std::string GetDistillerScript(DistillerOptions) {
  assert(ui::ResourceBundle::installed);
  return "null;";
}
}  // namespace web_distiller

namespace content {
constexpr int PAGE_TYPE_NORMAL = 0;
struct URL {
  bool web = true;
  bool SchemeIsHTTPOrHTTPS() const { return web; }
  std::string host() const { return "example.test"; }
};
struct WebContents;
struct WeakDocumentPtr {
  std::shared_ptr<bool> alive;
  WebContents* frame;
  WebContents* AsRenderFrameHostIfValid() const {
    return *alive ? frame : nullptr;
  }
};
struct WebContents : std::enable_shared_from_this<WebContents> {
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
  int focused = 0;
  void Focus() { ++focused; }
  void FocusThroughTabTraversal(bool) { assert(false); }
  WebContents* GetRenderWidgetHostView() { return this; }
  WebContents* GetNativeView() { return this; }
  std::vector<std::function<void(base::Value)>> jobs;
  WebContents& GetController() { return *this; }
  WebContents* GetLastCommittedEntry() { return this; }
  int GetPageType() const { return PAGE_TYPE_NORMAL; }
  WebContents* GetPrimaryMainFrame() { return this; }
  bool IsRenderFrameLive() const { return *alive; }
  bool IsLoading() const { return false; }
  URL GetLastCommittedURL() const { return {}; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {alive, this}; }
  std::u16string GetTitle() const { return u"Fallback"; }
  void ExecuteJavaScriptInIsolatedWorld(const std::u16string& script,
                                        std::function<void(base::Value)> cb,
                                        int world) {
    assert(!script.empty() && world == ISOLATED_WORLD_ID_CHROME_INTERNAL);
    jobs.push_back(std::move(cb));
  }
};
}  // namespace content

using UINT = unsigned;
using HWND = int*;
int handles[12];
HWND host = &handles[1], viewport = &handles[2], private_host = &handles[3];
HWND editor = &handles[5], island = &handles[6], other = &handles[7];
struct POINT {
  int x, y;
};
UINT GetDpiForWindow(HWND) {
  return 192;
}
bool ClientToScreen(HWND, POINT* point) {
  *point = {200, 100};
  return true;
}
bool ScreenToClient(HWND, POINT*) {
  return true;
}
HWND foreground = host, focus = editor, capture = nullptr;
std::function<void()> on_focus;
HWND GetForegroundWindow() {
  return foreground;
}
HWND GetFocus() {
  return focus;
}
HWND GetCapture() {
  return capture;
}
void SetFocus(HWND target) {
  focus = target;
  if (on_focus)
    std::exchange(on_focus, {})();
}
bool IsWindowVisible(HWND) {
  return true;
}
bool IsWindowEnabled(HWND) {
  return true;
}
bool IsChild(HWND owner, HWND child) {
  return owner == viewport && child == editor;
}
bool IsPrimarySiteFocus(HWND owner, HWND site) {
  return owner == host && site == island;
}
bool IsHiddenPinnedInputSiteFocus(HWND, HWND) {
  return false;
}
constexpr int GA_ROOT = 1;
HWND GetAncestor(HWND window, int) {
  return window;
}
HWND WindowFromPoint(POINT) {
  return nullptr;
}
namespace views {
struct Widget {
  bool IsClosed() { return false; }
  void ClearNativeFocus() { focus = viewport; }
};
}  // namespace views
enum class PinnedToastSymbol { kPage };
struct PrivateWindowKey {
  HWND window;
  uint64_t generation;
  bool operator==(const PrivateWindowKey&) const = default;
};
#define AVEN_PAGE_TOOLS_BORROWED
#include "reader_bridge.h"
#include "article.h"

namespace aven {
struct WebView {
  content::WebContents* page;
  int offset;
  content::WebContents* web_contents() const { return page; }
  bool IsDrawn() const { return true; }
  int GetLocalBounds() const { return 0; }
  WebView ConvertRectToWidget(int) const { return *this; }
  int x() const { return offset; }
  int y() const { return 0; }
  int width() const { return 480; }
  int height() const { return 760; }
};
struct WindowsWindow {
  struct PinnedPageActionTarget {
    std::shared_ptr<content::WebContents> page;
    int document;
    content::URL url;
    HWND viewport;
  };
  struct Pane {
    WebView* web;
  };
  std::vector<Pane> panes_;
  HWND host_ = host;
  uint64_t pinned_split_input_ = 0;
  bool pinned_library_ = false, pinned_quick_view_surface_ = false;
  bool pinned_page_action_target_ = false, pinned_permission_ = false,
       pinned_password_ = false;
  struct Factory {
    WindowsWindow* owner;
    base::WeakPtr<WindowsWindow> GetWeakPtr() {
      return {owner, [](void*) {}};
    }
  } weak_factory_{this};
  std::optional<PinnedPageActionTarget> current;
  auto CurrentPinnedPanelTarget() const { return current; }
  struct PrivatePage {
    WebView* web = nullptr;
    auto ReaderPageView() const { return web; }
    uint64_t activation = 0;
    std::optional<uint64_t> LibraryActivationEpoch() const {
      return activation;
    }
    bool FindOpen() const { return find_open; }
    bool find_open = false;
    void DismissFind(bool restore) {
      assert(!restore);
      find_open = false;
    }
  } child;
  PrivatePage* private_page_ = &child;
  PrivateWindowKey private_key_{private_host, 50};
  std::shared_ptr<void> private_tab_context_{this, [](void*) {}};
  bool private_page_action_target_ = false;
  void ClosePrivatePageActions(bool restore) {
    assert(!restore);
    private_page_action_target_ = false;
  }
  void ClosePinnedPageActions(bool restore) {
    assert(!restore);
    pinned_page_action_target_ = false;
  }
  std::optional<PinnedPageActionTarget> priv;
  auto CurrentPrivatePageActionTarget() const { return priv; }
  int private_focused = 0;
  int private_reader_x = 0;
  void RestorePrivatePageActionFocus(PrivateWindowKey,
                                     const PinnedPageActionTarget&) {
    ++private_focused;
  }
  bool find_open = false;
  std::function<bool(HWND)> can_use_page_history_ = [this](HWND) {
    return !find_open;
  };
  int find_dismissals = 0;
  std::function<void()> on_find_dismiss;
  bool DismissFind(bool restore) {
    assert(!restore);
    ++find_dismissals;
    const bool closed = std::exchange(find_open, false);
    if (on_find_dismiss)
      std::exchange(on_find_dismiss, {})();
    return closed;
  }
  struct Route {
    int scope;
  };
  std::optional<Route> CurrentShortcutRoute() const {
    return Route{foreground == private_host ? 1 : 0};
  }
  bool allow = true;
  std::function<void()> on_route;
  bool can_route(Route route, const char* command) {
    assert(route.scope == (foreground == private_host ? 1 : 0));
    assert(std::string(command) == "reader");
    if (on_route)
      std::exchange(on_route, {})();
    return allow;
  }
  WindowsWindow* pinned_settings_shortcut_icon_ = this;
  int notices = 0;
  void (*show_pinned_toast_)(HWND, void*, const wchar_t*, PinnedToastSymbol) =
      [](HWND, void* ctx, const wchar_t*, PinnedToastSymbol) {
        ++static_cast<WindowsWindow*>(ctx)->notices;
      };
  bool SamePinnedPageActionTarget(const PinnedPageActionTarget& a,
                                  const PinnedPageActionTarget& b) const {
    return a.page == b.page && a.document == b.document;
  }
  using Page = content::WebContents;
  std::shared_ptr<views::Widget> renderer_ = std::make_shared<views::Widget>();
  bool split_layout_ = false, secondary = false, full_regular_ui_ = true;
  bool regular_child_ = false, parked_ = false;
  bool IsPrimaryOwner(HWND h) { return h == host && !secondary; }
  bool IsRegularChild() { return secondary; }
  bool RegisteredRegularSecondary() { return secondary; }
  bool IsPinnedRegularChildCommandOwner() { return secondary; }
  WindowsWindow* VisibleRegularChildForPointerFocus() { return nullptr; }
  HWND PinnedFocusableViewport(Page* page) {
    return current && current->page.get() == page ? current->viewport : nullptr;
  }
  HWND PinnedLivePageViewport(Page* page) {
    return PinnedFocusableViewport(page);
  }
  HWND PinnedRegularChildPointerViewport(Page*) { return nullptr; }
  struct PinnedPointerFocus {
    struct Origin {
      HWND site;
      POINT release_point;
    };
    std::optional<Origin> child_origin;
    std::optional<POINT> primary_site_release;
    HWND primary_origin;
    base::WeakPtr<WindowsWindow> regular_child;
  };
  struct PinnedTabTraversal {
    HWND origin;
    base::WeakPtr<Page> render_view;
    bool reverse;
  };
  int routing = 1;
  HWND endpoint = editor;
  struct PinnedRendererFocusTarget {
    HWND hwnd;
    int routing;
  };
  HWND UniquePinnedRendererFocusChild(Page& page, HWND view) {
    return !split_layout_ && PinnedFocusableViewport(&page) == view ? endpoint
                                                                    : nullptr;
  }
  std::optional<PinnedRendererFocusTarget>
  CapturePinnedRendererFocusTarget(Page& page, HWND view, HWND child) {
    if (!child || child != UniquePinnedRendererFocusChild(page, view))
      return std::nullopt;
    return PinnedRendererFocusTarget{child, routing};
  }
  bool MatchesPinnedRendererFocusTarget(const PinnedRendererFocusTarget& saved,
                                        Page& page,
                                        HWND view) {
    return saved.routing == routing &&
           UniquePinnedRendererFocusChild(page, view) == saved.hwnd;
  }
  int split_returns = 0;
  void FocusPinnedSplitAfterCommand() { ++split_returns; }
  struct Handoff {
    std::function<void()> task;
    void Cancel() { task = {}; }
    void Run() { std::exchange(task, {})(); }
  } page_focus_handoff_;
  void QueuePinnedPageFocus(Page& page,
                            std::optional<PinnedRendererFocusTarget> target,
                            std::nullopt_t,
                            std::nullopt_t,
                            bool closing,
                            bool returning,
                            base::RepeatingCallback<bool()> current) {
    assert(!closing && returning == secondary);
    page_focus_handoff_.task = std::bind_front(
        &WindowsWindow::RestorePinnedPageFocus, this, page.shared_from_this(),
        page.GetWeakDocumentPtr(), renderer_, host_, viewport, target,
        std::nullopt, std::nullopt, closing, returning, std::move(current));
  }
#include "reader_focus.h"
  void* PresentationContext() { return this; }
  std::vector<ReaderEvent> events;
  bool invalidate_on_show = false;
  std::optional<bool> reconciled;
  bool full_page_visible = true;
  void RefreshFullPageVisibility() {
    full_page_visible = !reader_ || !reader_->showing;
  }
  void ReconcileDock(bool priv) {
    assert(priv ? private_reader_->showing : reader_->showing);
    reconciled = priv;
  }
  std::function<void()> on_close;
#include "platforms/windows/chromium/reader_native.h"
#include "reader_panel.h"
};
}  // namespace aven

int main() {
  using namespace aven;
  base::Value article;
  base::Value row;
  row.text = "Body";
  row.heading = true;
  article.rows = {row};
  auto oversized = article;
  oversized.rows.resize(401, row);
  assert(!ParseReaderSnapshot(oversized));
  oversized.rows.resize(1);
  oversized.rows.front().text.assign(16001, 'a');
  assert(!ParseReaderSnapshot(oversized));
  oversized.rows.front().text.resize(16000);
  oversized.rows = std::vector<base::Value>(41, oversized.rows.front());
  assert(!ParseReaderSnapshot(oversized));
  oversized.rows.pop_back();
  assert(ParseReaderSnapshot(oversized));
  oversized.title.assign(2049, 't');
  assert(!ParseReaderSnapshot(oversized));

  WindowsWindow owner;
  auto page = std::make_shared<content::WebContents>();
  WebView left{nullptr, 0}, right{page.get(), 480};
  owner.panes_ = {{&left}, {&right}};
  owner.current = {page, 1, {}, viewport};
  owner.set_pinned_reader_ = [](HWND, void* context, const ReaderDisplay* data,
                                const ReaderBlockDisplay* blocks) {
    auto& window = *static_cast<WindowsWindow*>(context);
    window.events.push_back(data->event);
    if (data->event == ReaderEvent::kAvailable && window.on_close)
      std::exchange(window.on_close, {})();
    if (data->event == ReaderEvent::kShow) {
      focus = island;
      if (window.invalidate_on_show)
        window.ResetReader();
      assert(data->x == 580 && data->y == 50 && data->width == 480);
      assert(std::wstring(data->title) == L"Fallback");
      assert(data->count == 1 && blocks->heading &&
             std::wstring(blocks->text) == L"Body");
    }
    return true;
  };
  using Trigger = WindowsWindow::ReaderTrigger;
  const auto detect = [&]() {
    owner.RequestReader(*owner.current, Trigger::kProbe);
  };
  const auto show = [&]() { owner.ToggleReader(*owner.current, false, false); };
  ui::ResourceBundle::installed = false;
  detect();
  detect();
  assert(page->jobs.empty() && owner.events.size() == 1);
  ui::ResourceBundle::installed = true;
  ++owner.current->document;
  detect();
  detect();
  assert(page->jobs.size() == 1);
  ++owner.current->document;
  detect();
  page->jobs[0](article);
  assert(owner.reader_->blocks.empty());
  page->jobs[1](article);
  assert(owner.events.back() == ReaderEvent::kAvailable && !page->focused);
  // An accessibility invocation can reach either button during a drag.
  capture = other;
  show();
  assert(!owner.reader_->showing && focus == editor);
  owner.pinned_page_action_target_ = true;
  owner.TogglePanelReader(*owner.current, false);
  assert(owner.pinned_page_action_target_ && !owner.reader_->showing &&
         focus == editor);
  owner.pinned_page_action_target_ = false;
  capture = nullptr;
  owner.find_open = true;
  owner.allow = false;
  show();
  assert(owner.find_open && !owner.reader_->showing);
  owner.allow = true;
  show();
  assert(!owner.find_open && owner.reader_->showing);
  assert(owner.reconciled == false && !owner.full_page_visible);
  owner.find_open = true;
  owner.allow = false;
  show();
  assert(owner.reader_->showing && !owner.page_focus_handoff_.task);
  owner.find_open = false;
  owner.allow = true;
  assert(owner.ReaderCoversPage(page.get()) &&
         !owner.ReaderCoversPage(page.get(), true));
  owner.LayoutReader();
  assert(owner.events.back() == ReaderEvent::kLayout);
  owner.ExitReader(false);
  assert(!owner.page_focus_handoff_.task && !owner.reader_->showing);
  assert(owner.full_page_visible);
  focus = editor;
  show();
  assert(focus == island);
  owner.ExitReader();
  assert(!page->focused && focus == island);
  owner.page_focus_handoff_.Run();
  assert(page->focused == 1 && focus == editor &&
         owner.events.back() == ReaderEvent::kAvailable);
  // A button can already have moved native focus. The selected document
  // still supplies the renderer, including in a secondary regular window.
  owner.secondary = true;
  focus = island;
  show();
  owner.ExitReader();
  focus = viewport;
  owner.page_focus_handoff_.Run();
  assert(page->focused == 2 && focus == editor);
  owner.secondary = false;

  // Never substitute a renderer that appeared while Reader was open.
  show();
  ++owner.routing;
  owner.ExitReader();
  owner.page_focus_handoff_.Run();
  assert(focus == island && page->focused == 2);
  show();
  owner.on_close = [&] { ++owner.pinned_split_input_; };
  owner.ExitReader();
  assert(!owner.page_focus_handoff_.task);
  const auto interrupted = [&](auto interrupt) {
    const auto source = owner.current;
    show();
    owner.ExitReader();
    interrupt();
    const auto before = focus;
    owner.page_focus_handoff_.Run();
    assert(focus == before && page->focused == 2);
    owner.current = source;
    foreground = host;
    focus = island;
    capture = nullptr;
    owner.endpoint = editor;
    owner.pinned_page_action_target_ = false;
  };
  interrupted([&] { ++owner.regular_activation_epoch_; });
  interrupted([&] { ++owner.pinned_split_input_; });
  interrupted([&] { ++owner.current->document; });
  interrupted([&] { owner.endpoint = other; });
  interrupted([&] { owner.pinned_page_action_target_ = true; });
  interrupted([] { foreground = private_host; });
  interrupted([] { capture = island; });
  interrupted([] { focus = host; });
  // SetFocus can synchronously dispatch fresh input to another control.
  show();
  owner.ExitReader();
  on_focus = [&] {
    ++owner.pinned_split_input_;
    focus = island;
  };
  owner.page_focus_handoff_.Run();
  assert(!on_focus && focus == island && page->focused == 2);
  show();
  owner.ExitReader();
  assert(owner.page_focus_handoff_.task);
  show();
  assert(!owner.page_focus_handoff_.task && owner.reader_->showing);
  owner.ExitReader(false);
  owner.split_layout_ = true;
  show();
  owner.find_open = true;
  owner.ExitReader();
  assert(!owner.reader_->showing && owner.split_returns == 0);
  owner.find_open = false;
  show();
  owner.ExitReader();
  assert(owner.split_returns == 1 && !owner.page_focus_handoff_.task);
  owner.split_layout_ = false;
  show();
  ++owner.current->document;
  owner.ExitReader();
  assert(page->focused == 2 && !owner.reader_ &&
         !owner.page_focus_handoff_.task);
  detect();
  *page->alive = false;
  page->jobs[2](article);
  assert(owner.events.back() == ReaderEvent::kUnavailable);
  detect();
  assert(page->jobs.size() == 3);
  *page->alive = true;
  ++owner.current->document;
  detect();
  page->jobs[3](article);
  owner.invalidate_on_show = true;
  show();
  assert(!owner.reader_);

  owner.invalidate_on_show = false;
  const auto shortcut = [&]() {
    return owner.ToggleReader(*owner.current, false, true);
  };
  detect();
  page->jobs[4]({});
  detect();
  assert(page->jobs.size() == 5 && !owner.notices);
  owner.RequestReader(*owner.current, Trigger::kPanel);
  owner.RequestReader(*owner.current, Trigger::kPanel);
  assert(page->jobs.size() == 6);
  page->jobs[5]({});
  assert(!owner.notices && !owner.reader_->showing);
  assert(shortcut() && shortcut());
  assert(page->jobs.size() == 7);
  const int prior = owner.find_dismissals;
  page->jobs[6]({});
  assert(owner.find_dismissals == prior);
  assert(owner.notices == 1 && !owner.reader_->showing);
  assert(shortcut());
  page->jobs[7](article);
  assert(owner.find_dismissals == prior + 1);
  assert(owner.reader_->showing && shortcut() && !owner.reader_->showing);
  owner.RequestReader(*owner.current, Trigger::kPanel);
  assert(page->jobs.size() == 8);
  ++owner.current->document;
  detect();
  assert(shortcut() && page->jobs.size() == 9);
  ++focus;
  page->jobs[8](article);
  assert(!owner.reader_->showing && !owner.reader_->blocks.empty());
  ++owner.current->document;
  assert(shortcut());
  owner.allow = false;
  page->jobs[9](article);
  assert(!owner.reader_->showing);
  owner.allow = true;
  ++owner.current->document;
  assert(shortcut());
  ++owner.current->document;
  page->jobs[10](article);
  assert(!owner.reader_ && owner.notices == 1);
  assert(shortcut());
  page->jobs[11](article);
  assert(owner.reader_->showing);
  const auto regular = owner.reader_;
  auto child = std::make_shared<content::WebContents>();
  WebView pane{child.get(), 20};
  owner.child.web = &pane;
  owner.priv = {child, 1, {}, &handles[4]};
  foreground = private_host;
  owner.set_private_reader_ = [](HWND hwnd, uint64_t generation, void* context,
                                 const ReaderDisplay* data,
                                 const ReaderBlockDisplay* blocks) {
    auto& window = *static_cast<WindowsWindow*>(context);
    assert(hwnd == private_host &&
           generation == window.private_key_.generation);
    if (data->event == ReaderEvent::kShow ||
        data->event == ReaderEvent::kLayout)
      window.private_reader_x = data->x;
    if (data->event == ReaderEvent::kLayout)
      assert(data->width == 480);
    if (data->event == ReaderEvent::kShow)
      assert(data->count == 1 && std::wstring(blocks->text) == L"Body");
    if (data->event == ReaderEvent::kUnavailable && data->title)
      ++window.notices;
    return true;
  };
  const auto private_shortcut = [&]() {
    return owner.ToggleReader(*owner.priv, true, true);
  };
  owner.pinned_library_ = true;
  owner.RequestReader(*owner.priv, Trigger::kProbe, true);
  assert(private_shortcut() && child->jobs.size() == 1);
  child->jobs[0](article);
  assert(owner.private_reader_->showing);
  assert(owner.reconciled == true);
  assert(owner.ReaderCoversPage(child.get(), true) &&
         !owner.ReaderCoversPage(child.get()) &&
         owner.ReaderCoversPage(page.get()));
  assert(owner.private_reader_x == 120);
  pane.offset = 260;
  owner.LayoutReader(true);
  assert(owner.private_reader_x == 360);
  pane.offset = 500;
  owner.LayoutReader(true);
  assert(owner.private_reader_x == 600 && child->jobs.size() == 1);
  assert(private_shortcut() && owner.private_focused == 1);
  owner.child.find_open = true;
  owner.allow = false;
  assert(!owner.ToggleReader(*owner.priv, true, false));
  assert(owner.child.find_open && !owner.private_reader_->showing);
  owner.allow = true;
  owner.on_route = [] { capture = other; };
  assert(!owner.ToggleReader(*owner.priv, true, false));
  assert(!owner.on_route && owner.child.find_open &&
         !owner.private_reader_->showing);
  capture = nullptr;
  assert(owner.ToggleReader(*owner.priv, true, false));
  assert(!owner.child.find_open && owner.private_reader_->showing);
  // Find can be opened over the article. Its IME must keep focus even
  // when an accessibility command invokes the book or Exit Reader.
  owner.child.find_open = true;
  owner.allow = false;
  assert(!owner.ToggleReader(*owner.priv, true, false));
  assert(owner.private_reader_->showing && owner.private_focused == 1);
  owner.allow = true;
  assert(owner.ToggleReader(*owner.priv, true, false));
  assert(owner.child.find_open && !owner.private_reader_->showing &&
         owner.private_focused == 1);
  assert(owner.ToggleReader(*owner.priv, true, false));
  owner.child.find_open = true;
  owner.ExitReader(true, true);
  assert(owner.child.find_open && !owner.private_reader_->showing &&
         owner.private_focused == 1);
  assert(owner.ToggleReader(*owner.priv, true, false));
  ++owner.priv->document;
  owner.LayoutReader(true);
  assert(!owner.private_reader_ && owner.private_focused == 1);
  assert(private_shortcut());
  child->jobs[1]({});
  assert(owner.notices == 2);
  assert(private_shortcut());
  ++owner.private_key_.generation;
  child->jobs[2](article);
  assert(!owner.private_reader_ && owner.reader_ == regular &&
         regular->showing);
  assert(private_shortcut());
  owner.child.web = nullptr;
  child->jobs[3](article);
  assert(!owner.private_reader_);

  // A fast round trip can leave both the foreground and focus HWND unchanged.
  owner.child.web = &pane;
  assert(private_shortcut());
  ++owner.child.activation;
  child->jobs.back()(article);
  assert(!owner.private_reader_->showing &&
         owner.private_reader_->blocks.size() == 1);
  foreground = host;
  owner.pinned_library_ = false;
  for (auto* epoch :
       {&owner.regular_activation_epoch_, &owner.pinned_split_input_}) {
    ++owner.current->document;
    assert(shortcut());
    ++*epoch;
    page->jobs.back()(article);
    assert(!owner.reader_->showing && owner.reader_->blocks.size() == 1);
  }
  // Repeating the shortcut after fresh input renews the same pending job.
  ++owner.current->document;
  assert(shortcut());
  const auto jobs = page->jobs.size();
  ++owner.pinned_split_input_;
  assert(shortcut() && page->jobs.size() == jobs);
  page->jobs.back()(article);
  assert(owner.reader_->showing);
  owner.ExitReader(false);
  owner.find_open = true;
  owner.on_find_dismiss = [&]() { ++owner.current->document; };
  show();
  assert(!owner.find_open && !owner.reader_);
}
