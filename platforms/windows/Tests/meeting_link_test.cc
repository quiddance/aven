// Controlled peers for the Windows Document PiP handoff. No real windows.
#include <cassert>
#include <memory>
#include <optional>
#include <utility>

namespace content {
struct Delegate {
  bool resume = false;
  bool ShouldResumeRequestsForCreatedWindow() const { return resume; }
};

struct Frame {
  bool live = true;
  bool IsRenderFrameLive() const { return live; }
  Frame* GetWeakDocumentPtr() { return this; }
};

struct NavigationHandle {
  int id = 1;
  bool primary = true, same_document = false, committed = true, error = false;
  Frame frame;
  bool IsInPrimaryMainFrame() const { return primary; }
  bool IsSameDocument() const { return same_document; }
  bool HasCommitted() const { return committed; }
  bool IsErrorPage() const { return error; }
  int GetNavigationId() const { return id; }
  Frame* GetRenderFrameHost() { return &frame; }
};

struct WebContents {
  struct Weak {
    WebContents* page;
    WebContents* get() const { return page; }
    explicit operator bool() const { return page; }
  };
  Weak GetWeakPtr() { return {this}; }
  Delegate* delegate = nullptr;
  Delegate* GetDelegate() const { return delegate; }
  bool IsBeingDestroyed() const { return false; }
  bool IsCrashed() const { return false; }
  bool GetPictureInPictureOptions() const { return picture; }
  bool HasPictureInPictureDocument() const { return has_child; }
  int GetBrowserContext() const { return profile; }
  Frame* GetPrimaryMainFrame() { return &frame; }
  void* GetUserData(const int*) const { return entry; }
  bool picture = false, has_child = true;
  Frame frame;
  int profile = 1;
  void* entry = nullptr;
};
}  // namespace content

using content::WebContents;
struct DocumentPipHost {
  WebContents* opener = nullptr;
  WebContents* GetOpenerWebContents() const { return opener; }
  bool ShouldResumeRequestsForCreatedWindow();
};
#include "resume.h"

constexpr int kRendererCreatedSourceKey = 0;
struct RendererCreatedSource {
  WebContents::Weak page;
  struct Document {
    content::Frame* frame;
    content::Frame* AsRenderFrameHostIfValid() const { return frame; }
  } primary;
};

struct PictureInPictureWindowManager {
  static PictureInPictureWindowManager* GetInstance() {
    static PictureInPictureWindowManager manager;
    return &manager;
  }
  static bool IsChildWebContents(WebContents* page) {
    return GetInstance()->child == page;
  }
  WebContents* GetWebContents() { return opener; }
  WebContents* child = nullptr;
  WebContents* opener = nullptr;
};

enum class WindowOpenDisposition {
  kNewForegroundTab,
  kNewBackgroundTab,
  kNewPopup
};
namespace ui {
constexpr int PAGE_TRANSITION_LINK = 1;
bool PageTransitionCoreTypeIs(int transition, int kind) {
  return transition == kind;
}
}  // namespace ui

struct Url {
  bool web = true;
  bool SchemeIsHTTPOrHTTPS() const { return web; }
};
struct Request {
  WindowOpenDisposition disposition;
  Url url{};
  bool user_gesture = true, started_from_context_menu = false,
       post_data = false;
  int transition = ui::PAGE_TRANSITION_LINK;
};

struct Desktop {
  struct QuickViewSession {
    enum class Phase { kLive, kClosing };
    Phase phase_ = Phase::kLive;
    bool access_changing_ = false, access_parked_ = false,
         presentation_failed_ = false, prompt_resume_pending_ = false,
         close_page_requested_ = false, checking_source_ = false;
    int source_ = 1;
    WebContents* page() const { return contents; }
    WebContents* contents = nullptr;
  };
  std::unique_ptr<QuickViewSession> quick_view_;
  bool locked = false, synchronizing_quick_views_ = false;
  bool MatchesQuickViewSource(int source, bool require_visible) const {
    return source == 1 && !require_visible;
  }
  bool MatchesQuickViewProfile(int, WebContents* page) const { return page; }
  bool CanParkPreviewForMeetingLink() const;
  bool SupportsRendererTabAdoption() const { return true; }
  bool CanTraversePageFocus() const { return true; }
  bool CanRetainRegularPage(WebContents*) const { return !locked; }
  bool IsWorkspacePageAccessible(WebContents*) const { return false; }
  WebContents* MeetingLinkOpener(WebContents* child) const;
  WebContents* Direct(WebContents* source, const Request& incoming) {
#include "direct.h"
    return picture && CanParkPreviewForMeetingLink() ? source : nullptr;
  }
  WebContents* AdoptRendererTab(WebContents* source,
                                WebContents* page,
                                bool foreground,
                                bool resume) {
    assert(foreground && resume);
    return MeetingLinkOpener(source) && CanParkPreviewForMeetingLink()
               ? page
               : nullptr;
  }
  WebContents* Created(WebContents* source,
                       WebContents* page,
                       Request request,
                       bool* was_blocked) {
    auto [disposition, target_url, user_gesture, context, post, transition] =
        request;
#include "created.h"
    return nullptr;
  }
  virtual bool PrepareMeetingLinkHost() = 0;
  virtual void ActivateMeetingLink(WebContents*) = 0;
};
#include "opener.h"

namespace javascript_dialogs {
struct AppModalDialogQueue {
  static AppModalDialogQueue* GetInstance() {
    static AppModalDialogQueue modal;
    return &modal;
  }
  bool HasActiveDialog() const { return blocked; }
  bool blocked = false;
};
}  // namespace javascript_dialogs

using HWND = int;
constexpr int SW_SHOWNOACTIVATE = 4, FLASHW_TRAY = 2;
struct FLASHWINFO {
  unsigned size;
  HWND owner;
  int flags, count, delay;
};

struct Window : Desktop {
  struct Factory {
    bool GetWeakPtr() const { return true; }
  } weak_factory_;
  struct Spaces {
    bool open = false;
  } native_spaces_;
  struct Library {
    int source = 1;
  } library;
  Library* pinned_library_ = nullptr;
  bool saved = true;
  bool FlushLocalFolios() const { return saved; }
  Window* full_regular_ui_ = this;
  Window* renderer_ = this;
  WebContents* selected = nullptr;
  WebContents* armed = nullptr;
  void ArmMeetingLinkFocus(WebContents* page) { armed = page; }
  struct View {
    WebContents* page = nullptr;
    int requests = 0;
    WebContents* web_contents() const { return page; }
    void RequestFocus() { ++requests; }
  } sibling, mounted;
  struct Pane {
    View* web;
  } panes_[2] = {{&sibling}, {&mounted}};
  bool RegularPageMounted(WebContents* page) const {
    return page == mounted.page && !iconic;
  }
  HWND host_ = 10, foreground = 5;
  struct Surface {
    struct Key {
      HWND window = 3;
    } key;
    bool prompt = false, promotion_staged = false, access_parked = false,
         motion_closing = false;
  } surface;
  Surface* pinned_quick_view_surface_ = nullptr;
  HWND popup = 0;
  bool OwnsPinnedQuickViewSurface(Surface::Key key) const {
    return key.window == 3;
  }
  bool CanReceiveLinkWithPopup(HWND allowed) const { return popup == allowed; }
  struct WebPrompt {
    int current = 0;
    int id() const { return current; }
  } web_prompt_;
  bool web_prompt_opening_ = false;
  bool pending_catalog_action_ = false, pinned_library_closing_ = false,
       command_open_ = false, iconic = true, deny = false,
       lock_on_restore = false;
  int requests = 0, flashes = 0;
  bool CanActivateExternalWindow() const { return true; }
  bool IsWindowEnabled(HWND) const { return true; }
  bool GetCapture() const { return false; }
  bool IsClosed() const { return false; }
  bool CanReceiveExternalLinks() const {
    return !command_open_ && !pinned_library_;
  }
  WebContents* active() const { return selected; }
  bool IsIconic(HWND) const { return iconic; }
  HWND GetForegroundWindow() const { return foreground; }
  int PinnedSettingsContext() const { return 1; }
  bool command(HWND, int, bool open, bool, const wchar_t*) {
    command_open_ = open;
    return true;
  }
  bool NativeSpacesCurrent() const { return true; }
  void CloseNativeSpaces(bool) { native_spaces_.open = false; }
  bool SamePinnedLibrarySource(int source) const { return source == 1; }
  void ClosePinnedLibrary(bool focus) {
    assert(!focus);
    pinned_library_ = nullptr;
  }
  bool FinishPinnedSpaceEdit() const { return true; }
  void ShowWindow(HWND owner, int how) {
    assert(owner == host_ && how == SW_SHOWNOACTIVATE);
    iconic = false;
    locked = lock_on_restore;
  }
  void SetForegroundWindow(HWND owner) {
    ++requests;
    if (!deny)
      foreground = owner;
  }
  void FlashWindowEx(FLASHWINFO* attention) {
    assert(attention->owner == host_ && attention->flags == FLASHW_TRAY);
    ++flashes;
  }
#include "activation.h"
};

struct Observer {
  virtual void RenderViewReady() = 0;
  virtual void DidStartNavigation(content::NavigationHandle*) = 0;
  virtual void DidFinishNavigation(content::NavigationHandle*) = 0;
};

struct MeetingObserver : Observer {
  struct Pending {
    int navigation = 0;
    content::Frame* document = nullptr;
  };
  struct FakePermission {
    bool Current() const { return true; }
  }* pinned_permission_ = nullptr;
  std::optional<Pending> meeting_focus_{Pending{}};
  Window::Factory weak_factory_;
  bool ready = false;
  content::Frame* focused = nullptr;
  bool capturing = true;
  void EndDeveloperCapture() { capturing = false; }
  void InvalidatePinnedPageActions() {}
  void ClosePinnedPageActions(bool) { assert(false); }
  void Update() {}
  void FinishMeetingLinkFocus() {
    if (ready && meeting_focus_ && meeting_focus_->document) {
      assert(!focused);
      focused = meeting_focus_->document;
      meeting_focus_.reset();
    }
  }
#include "navigation.h"
};

void CheckDeferredFocus() {
  for (bool early : {true, false}) {
    content::NavigationHandle navigation;
    MeetingObserver observer;
    observer.DidStartNavigation(&navigation);
    assert(!observer.capturing);
    observer.ready = early;
    observer.RenderViewReady();
    assert(!observer.focused);
    observer.DidFinishNavigation(&navigation);
    observer.ready = true;
    observer.RenderViewReady();
    observer.RenderViewReady();
    assert(observer.focused == &navigation.frame);
  }
  for (int mode = 0; mode < 5; ++mode) {
    content::NavigationHandle navigation;
    MeetingObserver observer;
    navigation.same_document = mode == 0;
    observer.DidStartNavigation(&navigation);
    navigation.committed = mode != 1;
    navigation.error = mode == 2;
    if (mode >= 3)
      ++navigation.id;
    if (mode == 4)
      observer.DidStartNavigation(&navigation);
    observer.DidFinishNavigation(&navigation);
    observer.ready = true;
    observer.RenderViewReady();
    assert(!observer.focused && !observer.meeting_focus_);
  }
}

int main() {
  CheckDeferredFocus();
  Window window;
  WebContents call, destination, picture;
  DocumentPipHost host;
  assert(!host.ShouldResumeRequestsForCreatedWindow());
  host.opener = &call;
  assert(!host.ShouldResumeRequestsForCreatedWindow());
  content::Delegate delegate;
  call.delegate = &delegate;
  assert(!host.ShouldResumeRequestsForCreatedWindow());
  delegate.resume = true;
  assert(host.ShouldResumeRequestsForCreatedWindow());
  picture.picture = true;
  RendererCreatedSource entry{call.GetWeakPtr(), {&call.frame}};
  picture.entry = &entry;
  auto* manager = PictureInPictureWindowManager::GetInstance();
  manager->opener = &call;
  manager->child = &picture;
  for (auto disposition : {WindowOpenDisposition::kNewForegroundTab,
                           WindowOpenDisposition::kNewBackgroundTab}) {
    Request request{disposition};
    bool blocked = true;
    assert(window.Direct(&picture, request));
    assert(window.Created(&picture, &destination, request, &blocked) ==
               &destination &&
           !blocked);
    request.post_data = true;
    assert(!window.Direct(&picture, request));
    request.post_data = false;
    const auto reject = [&] {
      assert(!window.Direct(&picture, request));
      assert(!window.Created(&picture, &destination, request, &blocked) &&
             blocked);
    };
    request.user_gesture = false;
    reject();
    request.user_gesture = true;
    request.url.web = false;
    reject();
    request.url.web = true;
    manager->child = nullptr;
    reject();
    manager->child = &picture;
    manager->opener = &destination;
    reject();
    manager->opener = &call;
    entry.primary.frame = nullptr;
    reject();
    entry.primary.frame = &call.frame;
    ++call.profile;
    reject();
    --call.profile;
    window.locked = true;
    reject();
    window.locked = false;
    window.quick_view_ = std::make_unique<Desktop::QuickViewSession>();
    window.quick_view_->contents = &call;
    assert(window.Direct(&picture, request));
    window.quick_view_->access_changing_ = true;
    reject();
    window.quick_view_->access_changing_ = false;
    window.quick_view_->source_ = 0;
    reject();
    window.quick_view_->source_ = 1;
    window.quick_view_->prompt_resume_pending_ = true;
    reject();
    window.quick_view_ = nullptr;
    request.disposition = WindowOpenDisposition::kNewPopup;
    reject();
  }
  window.web_prompt_opening_ = true;
  assert(!window.PrepareMeetingLinkHost());
  window.web_prompt_opening_ = false;
  window.web_prompt_.current = 1;
  assert(!window.PrepareMeetingLinkHost());
  window.web_prompt_.current = 0;
  window.pinned_quick_view_surface_ = &window.surface;
  window.popup = 4;
  assert(!window.PrepareMeetingLinkHost());
  window.popup = 3;
  assert(window.PrepareMeetingLinkHost());
  window.surface.prompt = true;
  assert(!window.PrepareMeetingLinkHost());
  window.pinned_quick_view_surface_ = nullptr;
  window.popup = 0;
  window.command_open_ = true;
  assert(window.PrepareMeetingLinkHost() && !window.command_open_ &&
         window.iconic);
  window.pinned_library_ = &window.library;
  window.library.source = 0;
  assert(!window.PrepareMeetingLinkHost() && window.pinned_library_);
  window.library.source = 1;
  window.saved = false;
  assert(!window.PrepareMeetingLinkHost() && window.pinned_library_);
  window.saved = true;
  assert(window.PrepareMeetingLinkHost() && !window.pinned_library_ &&
         window.iconic);
  window.selected = &destination;
  window.sibling.page = &call;
  window.mounted.page = &destination;
  window.ActivateMeetingLink(&call);
  assert(window.iconic && !window.requests);
  window.lock_on_restore = true;
  window.ActivateMeetingLink(&destination);
  assert(!window.iconic && !window.requests && !window.flashes);
  window.locked = window.lock_on_restore = false;
  window.iconic = window.deny = true;
  window.ActivateMeetingLink(&destination);
  assert(!window.iconic && window.requests == 1 && window.flashes == 1);
  assert(!window.mounted.requests && !window.sibling.requests);
  assert(!window.armed);
  window.deny = false;
  window.ActivateMeetingLink(&destination);
  assert(window.foreground == window.host_ && window.requests == 2 &&
         window.flashes == 1);
  assert(window.mounted.requests == 1 && !window.sibling.requests);
  assert(window.armed == &destination);
  window.mounted.page = nullptr;
  window.ActivateMeetingLink(&destination);
  assert(window.mounted.requests == 1 && !window.sibling.requests);
}
