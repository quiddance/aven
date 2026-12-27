// Synthetic fixtures. No WebContents, user profile, window or network is used.
#include <algorithm>
#include <cassert>
#include <cctype>
#include <climits>
#include <functional>
#include <string>
#include <string_view>

#include "platforms/windows/chromium/pdf_bridge.h"

namespace aven {
namespace {

#include "pdf_number.inc"

namespace pdf {
constexpr char kPDFMimeType[] = "application/pdf";
}

namespace extension_misc {
constexpr char kPdfExtensionId[] = "viewer";
}

namespace base {
enum class CompareCase { INSENSITIVE_ASCII };

bool EndsWith(std::string path, std::string_view suffix, CompareCase) {
  std::ranges::transform(path, path.begin(), [](unsigned char ch) {
    return static_cast<char>(std::tolower(ch));
  });
  return path.ends_with(suffix);
}
}  // namespace base

bool AvenUsePDFViewer(bool available) {
  return available;
}

bool Intercept(const std::string& mime,
               std::string_view path,
               bool embedded = false,
               bool web_contents = true,
               bool nosniff = false,
               bool http = true) {
  struct Headers {
    bool blocked;
    bool HasHeader(std::string_view name) {
      return blocked && name == "X-Content-Type-Options";
    }
  } headers{nosniff};
  struct Response {
    std::string mime_type;
    Headers* headers;
  } response{mime, &headers};
  struct Url {
    std::string resource;
    bool http;
    bool SchemeIsHTTPOrHTTPS() const { return http; }
    std::string path() const { return resource; }
  } response_url{std::string(path), http};
  Response* response_head = &response;
  std::string extension_id;
#include "pdf_response.inc"
  return extension_id == "viewer" && response.mime_type == pdf::kPDFMimeType;
}

namespace windows {
struct PdfDocument {
  PdfDisplay state{17, 2, 12, 100};
  bool online = true;
  std::string command;
  int last = 0;
  int calls = 0;
  bool Available() const { return online; }
  const PdfDisplay& display() const { return state; }
  void Send(std::string action, int value = 0) {
    ++calls;
    command = action;
    last = value;
  }
};

struct Page {
  PdfDocument viewer;
  bool current = true;
  bool IsCrashed() const { return false; }
};

PdfDocument* ActivePdf(Page* page) {
  return page && page->viewer.state.document ? &page->viewer : nullptr;
}

bool IsCurrentOutputDocument(Page& page) {
  return page.current;
}

void PerformShortcutPageAction(Page& page, std::string action) {
  page.viewer.Send(action);
}
}  // namespace windows

namespace javascript_dialogs {
struct AppModalDialogQueue {
  static AppModalDialogQueue* GetInstance() {
    static AppModalDialogQueue queue;
    return &queue;
  }

  bool modal = false;
  bool HasActiveDialog() const { return modal; }
};
}  // namespace javascript_dialogs

struct Window {
  struct Factory {
    bool GetWeakPtr() { return true; }
  } weak_factory_;
  int host_ = 1;
  bool pinned_close_queued_ = false;
  bool command_open_ = false;
  bool pinned_page_actions_bound_ = true;
  bool split_layout_ = true;
  bool split_mounted = true;
  bool unlocked = true;
  std::function<bool(int)> can_use_page_history_ = [](int) { return true; };
  windows::Page left, right;
  windows::Page* selected = &left;
  windows::Page* active() const { return selected; }
  bool IsPinnedRegularOwner() const { return true; }
  bool InActiveSpace(windows::Page*) const { return true; }
  bool RegularPageMounted(windows::Page*) const { return true; }
  bool IsWorkspacePageAccessible(windows::Page*) const { return unlocked; }
  bool SelectedSplitPaneMounted(windows::Page*) const { return split_mounted; }
  bool RegularBrowsingContainerAvailable() const { return true; }
  bool IsWindowEnabled(int) const { return true; }
  int GetForegroundWindow() const { return host_; }
  bool GetCapture() const { return false; }

#include "pdf_controller.inc"
};

void TestActions() {
  Window window;
  auto& left = window.left.viewer;
  auto& right = window.right.viewer;
  right.state.document = 42;
  window.RunPdf(17, PdfAction::kPage, 10);
  assert(left.command == "page" && left.last == 10);
  window.RunPdf(17, PdfAction::kPage, 13);
  window.RunPdf(17, PdfAction::kPage, 0);
  window.RunPdf(17, PdfAction::kZoom, INT_MAX);
  assert(left.calls == 1);
  window.RunPdf(17, PdfAction::kZoom, 150);
  assert(left.command == "zoom" && left.last == 150);
  window.RunPdf(17, PdfAction::kDownload, 0);
  assert(left.calls == 3 && left.command == "savePage");

  // Reentrant menu dismissal can switch panes before a click is dispatched.
  window.can_use_page_history_ = [&](int) {
    window.selected = &window.right;
    return true;
  };
  window.RunPdf(17, PdfAction::kDownload, 0);
  window.RunPdf(42, PdfAction::kPrint, 0);
  assert(left.calls == 3 && right.calls == 1 && right.command == "printPage");
  window.split_mounted = false;
  window.RunPdf(42, PdfAction::kRotate, 0);
  window.split_mounted = true;
  window.unlocked = false;
  window.RunPdf(42, PdfAction::kDownload, 0);
  window.unlocked = true;
  window.right.current = false;
  window.RunPdf(42, PdfAction::kDownload, 0);
  window.right.current = true;
  javascript_dialogs::AppModalDialogQueue::GetInstance()->modal = true;
  window.RunPdf(42, PdfAction::kPrint, 0);
  javascript_dialogs::AppModalDialogQueue::GetInstance()->modal = false;
  right.online = false;
  window.RunPdf(42, PdfAction::kZoom, 100);
  right.online = true;
  right.state.document = 43;
  window.RunPdf(42, PdfAction::kSidebar, 0);
  assert(right.calls == 1);
  window.RunPdf(43, PdfAction::kSidebar, 0);
  assert(right.calls == 2 && right.command == "sidebar");
  window.RunPdf(43, PdfAction::kRotate, 0);
  assert(right.command == "rotate");
  window.RunPdf(43, PdfAction::kFit, 0);
  assert(right.command == "fit");
  window.RunPdf(43, PdfAction::kWidth, 0);
  assert(right.command == "width");
}
}  // namespace
}  // namespace aven

int main() {
  using namespace aven;
  assert(Intercept("application/pdf", "/redirect-target"));
  assert(Intercept("application/x-pdf", "/document"));
  assert(Intercept("application/octet-stream", "/document.PDF"));
  assert(!Intercept("application/pdf", "/document.pdf", true));
  assert(!Intercept("application/pdf", "/document.pdf", false, false));
  assert(!Intercept("application/octet-stream", "/document.pdf", false, true,
                    true));
  assert(!Intercept("application/octet-stream", "/document.pdf", false, true,
                    false, false));
  assert(!Intercept("application/octet-stream", "/document.pdf.txt"));
  assert(!Intercept("text/html", "/document.pdf"));
  assert(PdfPageNumber(L"12", 12) == 12);
  assert(PdfPageNumber(L"2147483647", INT_MAX) == INT_MAX);
  for (auto invalid : {L"", L"0", L"-1", L"13", L"12abc", L"2.5", L" 1",
                       L"9999999999999999999"})
    assert(!PdfPageNumber(invalid, 12));
  TestActions();
}
