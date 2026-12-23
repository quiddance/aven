#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace base {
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
struct WeakDocumentPtr {
  std::shared_ptr<bool> alive;
  bool AsRenderFrameHostIfValid() const { return *alive; }
};
struct WebContents {
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
  std::vector<std::function<void(base::Value)>> jobs;
  WebContents& GetController() { return *this; }
  WebContents* GetLastCommittedEntry() { return this; }
  int GetPageType() const { return PAGE_TYPE_NORMAL; }
  WebContents* GetPrimaryMainFrame() { return this; }
  bool IsRenderFrameLive() const { return *alive; }
  bool IsLoading() const { return false; }
  URL GetLastCommittedURL() const { return {}; }
  WeakDocumentPtr GetWeakDocumentPtr() const { return {alive}; }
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
using HWND = int;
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
HWND GetForegroundWindow() {
  return 1;
}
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
  HWND host_ = 1;
  bool pinned_library_ = false, pinned_quick_view_surface_ = false;
  bool pinned_page_action_target_ = false, pinned_permission_ = false,
       pinned_password_ = false;
  struct Factory {
    WindowsWindow* owner;
    WindowsWindow* GetWeakPtr() { return owner; }
  } weak_factory_{this};
  std::optional<PinnedPageActionTarget> current;
  auto CurrentPinnedPanelTarget() const { return current; }
  bool SamePinnedPageActionTarget(const PinnedPageActionTarget& a,
                                  const PinnedPageActionTarget& b) const {
    return a.page == b.page && a.document == b.document;
  }
  int focused = 0;
  void RestorePageToolFocus(const PinnedPageActionTarget&, std::nullopt_t) {
    ++focused;
  }
  void* PresentationContext() { return this; }
  std::vector<ReaderEvent> events;
  bool invalidate_on_show = false;
#include "platforms/windows/chromium/reader_native.h"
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
  owner.current = {page, 1, {}, 2};
  owner.set_pinned_reader_ = [](HWND, void* context, const ReaderDisplay* data,
                                const ReaderBlockDisplay* blocks) {
    auto& window = *static_cast<WindowsWindow*>(context);
    window.events.push_back(data->event);
    if (data->event == ReaderEvent::kShow) {
      if (window.invalidate_on_show)
        window.ResetReader();
      assert(data->x == 580 && data->y == 50 && data->width == 480);
      assert(std::wstring(data->title) == L"Fallback");
      assert(data->count == 1 && blocks->heading &&
             std::wstring(blocks->text) == L"Body");
    }
    return true;
  };
  const auto detect = [&]() { owner.RequestReader(*owner.current, false); };
  const auto show = [&]() { owner.RequestReader(*owner.current, true); };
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
  assert(owner.events.back() == ReaderEvent::kAvailable && !owner.focused);
  show();
  assert(owner.reader_->showing);
  owner.LayoutReader();
  assert(owner.events.back() == ReaderEvent::kLayout);
  owner.ExitReader(false);
  assert(owner.focused == 0 && !owner.reader_->showing);
  show();
  owner.ExitReader();
  assert(owner.focused == 1 && owner.events.back() == ReaderEvent::kAvailable);
  show();
  ++owner.current->document;
  owner.ExitReader();
  assert(owner.focused == 1 && !owner.reader_);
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
}
