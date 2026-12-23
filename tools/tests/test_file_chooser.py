"""Exercise the macOS page delegate without showing a native picker."""

import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "darwin", "Requires macOS Foundation")
class FileChooserTests(unittest.TestCase):
    def test_upload_request_ownership_and_cancellation(self):
        source = (ROOT / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
        method = re.search(r"^  void RunFileChooser\(.*?^  \}", source, re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(method)
        shared = (ROOT / "platforms/desktop/chromium/web_file_input.h").read_text()
        program = (
            r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <memory>
#include <utility>
@interface NSWindow : NSObject
@property BOOL isVisible;
@property NSWindow* attachedSheet;
@end
@implementation NSWindow
@end
@interface NSView : NSObject
@property NSWindow* window;
@property BOOL isHiddenOrHasHiddenAncestor;
@end
@implementation NSView
@end
struct AVPageImpl {
  bool _closing = false, _accessLocked = false, _linkPreview = false, _visible = true;
};
namespace blink::mojom {
struct FileChooserParams {
  enum class Mode { kOpen, kOpenMultiple, kUploadFolder, kOpenDirectory, kSave };
  Mode mode = Mode::kOpen;
  const char* accept = "image/*";
};
}
template <class T> using scoped_refptr = std::shared_ptr<T>;
namespace content {
struct FileSelectListener {
  int cancelled = 0;
  void FileSelectionCanceled() { ++cancelled; }
};
struct WebContents;
struct RenderFrameHost {
  WebContents* owner;
  bool active = true;
  bool IsActive() { return active; }
};
struct WebContents {
  NSView* view = [NSView new];
  WebContents& GetNativeView() { return *this; }
  NSView* GetNativeNSView() { return view; }
  static WebContents* FromRenderFrameHost(RenderFrameHost* frame) { return frame->owner; }
};
}
"""
            + re.sub(r"^#include .*?$", "", shared, flags=re.MULTILINE)
            + r"""
using Params = blink::mojom::FileChooserParams;
struct FileSelectHelper {
  static inline content::RenderFrameHost* requester;
  static inline const Params* request;
  static inline scoped_refptr<content::FileSelectListener> pending;
  static void RunFileChooser(content::RenderFrameHost* frame,
                             scoped_refptr<content::FileSelectListener> listener,
                             const Params& params) {
    assert(!pending);
    requester = frame;
    request = &params;
    pending = std::move(listener);
  }
};
struct Delegate {
  AVPageImpl* page_;
  content::WebContents contents;
  content::WebContents* web_contents() { return &contents; }
"""
            + method.group().replace(" override", "")
            + r"""
};
int main() {
  @autoreleasepool {
    AVPageImpl page;
    Delegate delegate{&page, {}};
    auto* view = delegate.contents.view;
    auto* window = [NSWindow new];
    view.window = window;
    window.isVisible = YES;
    content::RenderFrameHost frame{&delegate.contents};
    content::WebContents other;
    Params params;
    using Mode = Params::Mode;
    auto check = [&](bool opens, content::RenderFrameHost* source) {
      auto listener = std::make_shared<content::FileSelectListener>();
      delegate.RunFileChooser(source, listener, params);
      assert(listener->cancelled == (opens ? 0 : 1));
      assert(bool(FileSelectHelper::pending) == opens);
      if (!opens) return;
      assert(FileSelectHelper::requester == source && FileSelectHelper::request == &params);
      assert(FileSelectHelper::pending == listener);
      FileSelectHelper::pending->FileSelectionCanceled();
      FileSelectHelper::pending.reset();
      assert(listener->cancelled == 1);
    };
    check(true, &frame); // Single image, then retry after cancellation.
    check(true, &frame);
    params.mode = Mode::kOpenMultiple;
    check(true, &frame);
    for (Mode mode : {Mode::kUploadFolder, Mode::kOpenDirectory, Mode::kSave}) {
      params.mode = mode;
      check(false, &frame);
    }
    params.mode = Mode::kOpen;
    check(false, nullptr);
    frame.owner = &other;
    check(false, &frame);
    frame.owner = &delegate.contents;
    for (auto* flag : {&frame.active, &page._visible, &page._closing, &page._accessLocked, &page._linkPreview}) {
      *flag = !*flag;
      check(false, &frame);
      *flag = !*flag;
    }
    view.window = nil;
    check(false, &frame);
    view.window = window;
    window.isVisible = NO;
    check(false, &frame);
    window.isVisible = YES;
    window.attachedSheet = [NSWindow new];
    check(false, &frame);
    window.attachedSheet = nil;
    view.isHiddenOrHasHiddenAncestor = YES;
    check(false, &frame);
    view.isHiddenOrHasHiddenAncestor = NO;
    check(true, &frame);
  }
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "chooser"
            subprocess.run(
                [
                    "c++",
                    "-std=c++20",
                    "-fobjc-arc",
                    "-framework",
                    "Foundation",
                    "-x",
                    "objective-c++",
                    "-",
                    "-o",
                    executable,
                ],
                input=program,
                text=True,
                check=True,
                timeout=60,
            )
            subprocess.run([executable], check=True, timeout=15)
