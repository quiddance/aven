"""Exercise the shared presentation owner with isolated browser and window peers."""

import json
import re
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from platforms.desktop import build
from platforms.windows.Tests import links_settings_test
from tools import engine, platform_codecs, release_plan

ROOT = Path(__file__).resolve().parents[2]
HEADER = Path("platforms/desktop/chromium/content_fullscreen.h")


class ContentFullscreenTests(unittest.TestCase):
    def test_shared_owner_and_blink_patch_tracked_by_both_builds(self):
        self.assertIn(HEADER, engine.SHARED_EMBEDDER_FILES)
        self.assertIn(HEADER.as_posix(), release_plan.MAC.native)
        revision = json.loads((ROOT / release_plan.MAC.lock).read_text())["commit"]
        with (
            tempfile.TemporaryDirectory() as root,
            patch.object(build.subprocess, "check_output", return_value=revision),
            patch.object(build, "windows_blocker", autospec=True) as blocker,
            patch.dict("sys.modules", {"platform_codecs": platform_codecs}),
            patch.object(platform_codecs, "stage_windows_ffmpeg") as ffmpeg,
            patch.object(build, "apply_patch_series") as apply,
            patch.object(build, "retire_windows_sources", side_effect=InterruptedError),
        ):
            with self.assertRaises(InterruptedError):
                build._stage(Path(root), "windows", "arm64")
            blocker.assert_called_once_with(ROOT, "arm64")
            ffmpeg.assert_called_once_with(Path(root) / "third_party/ffmpeg", ROOT / engine.FFMPEG_ADTS)
            apply.assert_any_call(
                Path(root),
                [ROOT / engine.MAC_CHROMIUM / "patches/native-ui.patch"],
                include=(
                    "chrome/app/chrome_main_delegate.cc",
                    "third_party/blink/renderer/core/frame/fullscreen_controller.cc",
                    "third_party/blink/renderer/core/frame/fullscreen_controller.h",
                    "third_party/blink/renderer/core/fullscreen/fullscreen.cc",
                ),
            )

    def test_document_lifetime_origin_and_reentrant_restore(self):
        headers = {name: "" for name in re.findall(r'^#include "([^"]+)"', (ROOT / HEADER).read_text(), re.MULTILINE)}
        program = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string>
#include <utility>
template<class T> using raw_ptr = T*;
namespace base {
template<class F> struct Callback : std::function<F> {
  using std::function<F>::function;
  void Reset() { *this = {}; }
  template<class... Args> void Run(Args... args) { (*this)(args...); }
};
template<class F> using RepeatingCallback = Callback<F>;
using OnceClosure = Callback<void()>;
template<class T> struct WeakPtr {
  std::weak_ptr<int> value;
  explicit operator bool() const {return !value.expired();}
};
template<class T> struct WeakPtrFactory {
  std::shared_ptr<int> lifetime = std::make_shared<int>(0);
  explicit WeakPtrFactory(T*) {}
  WeakPtr<T> GetWeakPtr() { return {lifetime}; }
  void InvalidateWeakPtrs() { lifetime = std::make_shared<int>(0); }
};
enum TerminationStatus { kCrash };
}
namespace content {
struct RenderFrameHost;
struct WebContents;
struct Page {};
enum class Visibility {VISIBLE, HIDDEN, OCCLUDED};
struct WeakDocumentPtr {
  RenderFrameHost* frame = nullptr;
  std::weak_ptr<int> document;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return document.expired() ? nullptr : frame; }
};
struct RenderWidgetHost {
  std::function<bool()> on_sync;
  bool SynchronizeVisualProperties() { return on_sync && on_sync(); }
};
struct RenderFrameHost {
  WebContents* owner;
  RenderFrameHost* main = this;
  std::string origin = "top";
  bool active=true, live=true, error=false;
  std::shared_ptr<int> document = std::make_shared<int>(0);
  RenderWidgetHost widget{};
  RenderWidgetHost* GetRenderWidgetHost() {return &widget;}
  WeakDocumentPtr GetWeakDocumentPtr() {return {this,document};}
  bool IsActive() {return active;}
  bool IsRenderFrameLive() {return live;}
  bool IsErrorDocument() {return error;}
  RenderFrameHost* GetMainFrame() {return main;}
  RenderFrameHost& GetLastCommittedOrigin() {return *this;}
  std::string Serialize() {return origin;}
};
struct WebContentsDelegate {};
struct WebContentsObserver {
  virtual ~WebContentsObserver() {Observe(nullptr);}
  WebContents* source=nullptr;
  WebContents* web_contents() const {return source;}
  void Observe(WebContents*);
  virtual void DidAcquireFullscreen(RenderFrameHost*) {}
  virtual void OnVisibilityChanged(Visibility) {}
  virtual void PrimaryPageChanged(Page&) {}
  virtual void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) {}
  virtual void WebContentsDestroyed() {}
};
struct WebContents {
  explicit WebContents(WebContentsDelegate* d) : delegate(d) {}
  WebContentsDelegate* delegate;
  WebContentsObserver* observer=nullptr;
  RenderFrameHost frame{this};
  Visibility visibility=Visibility::VISIBLE;
  bool closing=false, crashed=false, focused=true;
  int exits=0;
  std::function<void()> on_exit;
  static WebContents* FromRenderFrameHost(RenderFrameHost* f) {return f->owner;}
  RenderFrameHost* GetPrimaryMainFrame() const {return frame.main;}
  WebContentsDelegate* GetDelegate() {return delegate;}
  bool IsBeingDestroyed() {return closing;}
  bool IsCrashed() {return crashed;}
  bool ContainsOrIsFocusedWebContents() {return focused;}
  Visibility GetVisibility() {return visibility;}
  void ExitFullscreen(bool resize) {
    assert(!resize);
    ++exits;
    on_exit();
    frame.GetRenderWidgetHost()->SynchronizeVisualProperties();
  }
};
void WebContentsObserver::Observe(WebContents* p) {
  if(source) source->observer=nullptr;
  source=p;
  if(p) p->observer=this;
}
}
struct PictureInPictureWindowManager {
  content::WebContents* page=nullptr;
  int exits=0;
  std::function<void()> on_exit;
  static PictureInPictureWindowManager* GetInstance() {
    static PictureInPictureWindowManager manager;
    return &manager;
  }
  content::WebContents* GetWebContents() {return page;}
  void ExitPictureInPicture() {++exits;page=nullptr;if(on_exit)on_exit();}
};
#include "platforms/desktop/chromium/content_fullscreen.h"
int main() {
  using namespace content;
  WebContentsDelegate d, replacement;
  WebContents a(&d), b(&d);
  aven::ContentFullscreen owner;
  a.on_exit=[&]{owner.End(&a);};
  int closes=0;
  std::string label;
  auto restore=[&]{
    assert(!owner.active() && !owner.Owns(&a) && owner.origin().empty());
    ++closes;
  };
  auto update=[&](const std::string& origin){label=origin;};
  auto begin=[&]{return owner.Begin(&a.frame,&d,true,update,restore);};
  assert(!owner.Exit() && !owner.CanEnter(&a.frame,&d,false));
  assert(!owner.CanEnter(&a.frame,&replacement,true));
  auto eligible=[&]{return owner.CanEnter(&a.frame,&d,true);};
  a.frame.error=true;assert(!eligible());a.frame.error=false;
  a.frame.live=false;assert(!eligible());a.frame.live=true;
  a.frame.active=false;assert(!eligible());a.frame.active=true;
  a.focused=false;assert(!eligible());a.focused=true;
  a.closing=true;assert(!eligible());a.closing=false;
  a.visibility=Visibility::HIDDEN;assert(!eligible());a.visibility=Visibility::VISIBLE;
  auto* pip=PictureInPictureWindowManager::GetInstance();
  pip->page=&b;
  assert(begin() && owner.Owns(&a) && owner.origin()=="top");
  assert(pip->page==&b && pip->exits==0);
  assert(!owner.CanEnter(&b.frame,&d,true));
  owner.End(&b);
  assert(owner.active() && !owner.Owns(&b));
  RenderFrameHost inner{&a,&a.frame,"child"};
  assert(owner.CanEnter(&inner,&d,true));
  a.observer->DidAcquireFullscreen(&inner);
  assert(label=="child" && owner.origin()=="child");
  a.observer->DidAcquireFullscreen(&b.frame);
  assert(label=="child");
  a.observer->DidAcquireFullscreen(&a.frame);
  assert(label=="top" && closes==0);
  a.observer->OnVisibilityChanged(Visibility::OCCLUDED);
  assert(owner.active());
  a.observer->OnVisibilityChanged(Visibility::HIDDEN);
  assert(!owner.active() && closes==1 && a.exits==1);
  owner.End(&a);assert(closes==1);

  pip->page=&a;
  assert(begin() && pip->exits==1 && !pip->page);
  a.frame.document=std::make_shared<int>(1);
  assert(!owner.Owns(&a));
  Page next;
  a.observer->PrimaryPageChanged(next);
  assert(closes==2 && !owner.active() && a.exits==1);
  assert(begin());
  a.delegate=&replacement;
  assert(!owner.Owns(&a));
  assert(owner.Exit() && closes==3 && a.exits==1);
  a.delegate=&d;
  assert(begin());
  a.observer->PrimaryMainFrameRenderProcessGone(base::kCrash);
  assert(closes==4 && !owner.active());
  assert(begin());
  a.observer->WebContentsDestroyed();
  assert(closes==5 && !owner.active());

  pip->page=&a;
  pip->on_exit=[&]{a.frame.document=std::make_shared<int>(2);};
  assert(!begin() && !owner.active() && closes==6);
  pip->page=&a;
  pip->on_exit=[&]{owner.End(&a);};
  assert(!begin() && !owner.active() && closes==7);
  assert(owner.Begin(&a.frame,&d,true,update,[&]{
    restore();
    assert(owner.Begin(&b.frame,&d,true,update,restore));
  }));
  assert(owner.Exit() && owner.Owns(&b) && closes==8);
  owner.End(&a);
  assert(owner.Owns(&b));
  owner.End(&b);
  assert(closes==9 && !owner.active());

  // Simulate Chromium 159 recording grants even while an older resize
  // awaits acknowledgment. A rejected first presentation must be observable
  // as a coalesced grant, then retry must issue a fresh transition.
  bool granted=false, waiting=true;
  int grants=0, updates=0;
  a.frame.widget.on_sync=[&]{
    const bool now=owner.Owns(&a);
    if (!granted && now) ++grants;
    granted=now;
    if (waiting) return false;
    ++updates;
    return true;
  };
  assert(owner.Begin(&inner,&d,true,update,restore));
  assert(granted && grants==1 && updates==0);
  assert(owner.Exit() && !granted && !owner.active() && grants==1 && updates==0);
  waiting=false;
  assert(a.frame.widget.SynchronizeVisualProperties() && !granted && grants==1);
  assert(begin() && granted && grants==2 && updates==2);
  assert(begin() && grants==2 && updates==2);
  assert(owner.Exit() && !granted && updates==3 && closes==11);

  // Synchronization can itself synchronously dismiss the presentation.
  a.frame.widget.on_sync=[&]{
    if (owner.active()) owner.Exit();
    return true;
  };
  assert(!begin() && !owner.active() && closes==12);
  a.frame.widget.on_sync={};
  assert(begin() && owner.Exit() && closes==13);

  // Losing eligibility during Chromium activation happens before Begin.
  // Settle the existing grant without publishing native UI or closing PiP.
  const int exits=a.exits;
  const auto rejected=owner.session();
  const auto document=a.frame.GetWeakDocumentPtr();
  pip->page=&a;
  a.focused=false;
  int transitions=0;
  a.frame.widget.on_sync=[&]{
    ++transitions;
    assert(owner.Owns(&a)==(transitions==1));
    assert(!owner.CanEnter(&a.frame,&d,true));
    return true;
  };
  owner.RejectGranted(document,&d);
  assert(!rejected && !owner.active() && a.exits==exits+1 && closes==13);
  assert(pip->page==&a && transitions==2);
  a.focused=true;
  pip->page=nullptr;
  a.frame.widget.on_sync={};
  a.frame.document=std::make_shared<int>(3);
  owner.RejectGranted(document,&d);
  owner.RejectGranted(a.frame.GetWeakDocumentPtr(),&replacement);
  assert(a.exits==exits+1 && !owner.active());

  // A synchronous exit and replacement during rejection must survive.
  bool reentered=false;
  const auto old=owner.session();
  a.frame.widget.on_sync=[&]{
    if (!reentered) {
      reentered=true;
      assert(!owner.CanEnter(&a.frame,&d,true));
      assert(owner.Exit());
      assert(begin());
    }
    return true;
  };
  owner.RejectGranted(a.frame.GetWeakDocumentPtr(),&d);
  assert(!old && owner.Owns(&a) && a.exits==exits+2 && closes==13);
  owner.RejectGranted(a.frame.GetWeakDocumentPtr(),&d);
  assert(owner.Owns(&a) && a.exits==exits+2);
  assert(owner.Exit() && closes==14);
  a.frame.widget.on_sync={};
  pip->page=&a;
  pip->on_exit=[&]{a.focused=false;};
  assert(!begin() && !owner.active() && a.exits==exits+4 && closes==15);
  a.focused=true;
  assert(begin() && owner.Exit() && closes==16);
  a.focused=false;
  assert(!begin() && !owner.active() && a.exits==exits+6 && closes==16);
  a.focused=true;
  assert(begin() && owner.Exit() && closes==17);

  // AppKit reports no window synchronously while moving the live view.
  auto detach=[&] {
    a.visibility=Visibility::HIDDEN;
    a.observer->OnVisibilityChanged(a.visibility);
    assert(owner.Owns(&a));
  };
  assert(begin());
  owner.MoveToFullscreen([&] {
    detach();
    a.visibility=Visibility::VISIBLE;
    a.observer->OnVisibilityChanged(a.visibility);
    return true;
  });
  assert(owner.Owns(&a) && closes==17);
  a.observer->OnVisibilityChanged(Visibility::HIDDEN);
  assert(!owner.active() && closes==18);

  // A failed move or a permanently detached page must still restore.
  assert(begin());
  owner.MoveToFullscreen([&] {detach();return true;});
  assert(!owner.active() && closes==19);
  a.visibility=Visibility::VISIBLE;
  assert(begin());
  owner.MoveToFullscreen([] {return false;});
  assert(!owner.active() && closes==20);

  // Explicit exits stay synchronous. A stale move cannot exit a replacement.
  assert(begin());
  owner.MoveToFullscreen([&] {
    detach();
    assert(owner.Exit() && closes==21);
    a.visibility=Visibility::VISIBLE;
    assert(begin());
    return false;
  });
  assert(owner.Owns(&a) && closes==21);
  a.observer->OnVisibilityChanged(Visibility::HIDDEN);
  assert(!owner.active() && closes==22);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, program, headers)
