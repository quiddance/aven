import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "platforms/macos/chromium/embedder/aven_floating_popup.mm"


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("c++"), "Requires macOS Objective-C++")
class FloatingPopupTests(unittest.TestCase):
    def run_native(self, program):
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "floating-popup-test"
            compiled = subprocess.run(
                [
                    "c++",
                    "-std=c++20",
                    "-fobjc-arc",
                    "-x",
                    "objective-c++",
                    "-framework",
                    "AppKit",
                    "-o",
                    str(executable),
                    "-",
                ],
                input=program,
                text=True,
                capture_output=True,
                timeout=60,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], text=True, capture_output=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_window_policy_before_first_install_and_after_reuse(self):
        source = SOURCE.read_text()
        start = source.index("void AvenInstallFloatingPopup(")
        end = source.index("  NSView* content", start)
        # Execute the production admission/policy prefix against a window peer;
        # no NSWindow or NSApplication is created on the user's desktop.
        policy = source[start:end] + "  ++installs;\n}\n"
        self.run_native(
            r"""
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <cassert>
#include <initializer_list>
@interface WindowPeer : NSObject
@property NSWindowLevel level;
@property NSWindowCollectionBehavior collectionBehavior;
@property(copy) NSString* accessibilitySubrole;
@end
@implementation WindowPeer
@end
namespace gfx {
struct NativeWindow {
  NSWindow* window;
  NSWindow* GetNativeNSWindow() { return window; }
};
}
char popup_key;
int installs = 0;
"""
            + policy
            + r"""
int main() { @autoreleasepool {
  AvenInstallFloatingPopup({nil}, false);
  assert(installs == 0);
  WindowPeer* peer = [WindowPeer new];
  peer.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
      NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorIgnoresCycle;
  gfx::NativeWindow native{(NSWindow*)peer};
  for (bool video : {false, true}) {
    peer.accessibilitySubrole = NSAccessibilityStandardWindowSubrole;
    peer.level = NSNormalWindowLevel;
    AvenInstallFloatingPopup(native, video);
    assert(installs == 1);
    assert([peer.accessibilitySubrole isEqual:NSAccessibilitySystemFloatingWindowSubrole]);
    assert(peer.level == NSFloatingWindowLevel);
    assert(peer.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllSpaces);
    assert(peer.collectionBehavior & NSWindowCollectionBehaviorFullScreenAuxiliary);
    assert(peer.collectionBehavior & NSWindowCollectionBehaviorIgnoresCycle);
    assert(!(peer.collectionBehavior & NSWindowCollectionBehaviorMoveToActiveSpace));
    assert(!(peer.collectionBehavior & NSWindowCollectionBehaviorFullScreenPrimary));
    objc_setAssociatedObject(peer, &popup_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
} }
"""
        )

    def test_document_gestures_use_caption_hit_testing(self):
        source = SOURCE.read_text()
        method = re.search(r"^- \(BOOL\)isWindowDragEvent:.*?^\}", source, re.MULTILINE | re.DOTALL).group()
        self.run_native(
            r"""
#import <AppKit/AppKit.h>
#include <cassert>
@interface WindowPeer : NSObject
- (NSPoint)convertPointToScreen:(NSPoint)point;
@end
@implementation WindowPeer
- (NSPoint)convertPointToScreen:(NSPoint)point { return point; }
@end
@interface EventPeer : NSObject
@property NSWindow* window;
@property NSPoint locationInWindow;
@end
@implementation EventPeer
@end
constexpr int HTCLIENT = 1, HTCAPTION = 2, HTLEFT = 10;
namespace gfx {
struct NativeWindow { explicit NativeWindow(NSWindow*) {} };
using Point = NSPoint;
Point ScreenPointFromNSPoint(NSPoint point) { return point; }
}
namespace views {
struct NonClientView {
 int NonClientHitTest(gfx::Point point) {
   if (point.x < 10) return HTLEFT;
   if (point.x > 200 || point.y >= 34) return HTCLIENT;
   return HTCAPTION;
 }
};
struct View { static void ConvertPointFromScreen(NonClientView*, gfx::Point*) {} };
struct Widget {
 bool attached = true;
 NonClientView frame;
 NonClientView* non_client_view() { return attached ? &frame : nullptr; }
 static Widget* GetWidgetForNativeWindow(gfx::NativeWindow) { static Widget widget; return &widget; }
};
}
@interface PopupPeer : NSObject {
 @public NSWindow* _window; BOOL _dragOverContent;
}
- (BOOL)isWindowDragEvent:(NSEvent*)event;
@end
@implementation PopupPeer
"""
            + method
            + r"""
@end
int main() { @autoreleasepool {
 PopupPeer* popup = [PopupPeer new]; popup->_window = (NSWindow*)[WindowPeer new];
 EventPeer* event = [EventPeer new]; event.window = popup->_window;
 event.locationInWindow = NSMakePoint(50, 20);
 assert([popup isWindowDragEvent:(NSEvent*)event]);
 for (NSValue* value in @[[NSValue valueWithPoint:NSMakePoint(50,34)],
                          [NSValue valueWithPoint:NSMakePoint(50,38)],
                          [NSValue valueWithPoint:NSMakePoint(50,300)],
                          [NSValue valueWithPoint:NSMakePoint(220,20)],
                          [NSValue valueWithPoint:NSMakePoint(5,20)]]) {
   event.locationInWindow = value.pointValue;
   assert(![popup isWindowDragEvent:(NSEvent*)event]);
   popup->_dragOverContent = YES;
   assert([popup isWindowDragEvent:(NSEvent*)event]);
   popup->_dragOverContent = NO;
 }
 event.window = nil; popup->_dragOverContent = YES;
 assert(![popup isWindowDragEvent:(NSEvent*)event]);
 event.window = popup->_window; popup->_dragOverContent = NO;
 views::Widget::GetWidgetForNativeWindow(gfx::NativeWindow(popup->_window))->attached = false;
 assert(![popup isWindowDragEvent:(NSEvent*)event]);
} }
"""
        )

    def test_resize_and_restore_stay_inside_native_and_screen_limits(self):
        source = SOURCE.read_text()
        names = ("Clamp", "KeepGap", "Lane", "EdgeFrame", "NearbyEdge")
        functions = [
            re.search(r"^(?:CGFloat|NSRect|Edge) " + name + r"\(.*?^\}", source, re.MULTILINE | re.DOTALL).group()
            for name in names
        ]
        methods = [
            re.search(r"^- \(void\)" + name + r"[^\n]* \{.*?^\}", source, re.MULTILINE | re.DOTALL).group()
            for name in ("resize:", "toggleSize")
        ]
        self.run_native(
            r"""
#import <AppKit/AppKit.h>
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
constexpr CGFloat kGap = 20, kSnapDistance = 30;
enum Edge { kNone, kLeft, kRight, kBottom, kTop };
"""
            + "\n".join(functions)
            + r"""
@interface WindowPeer : NSObject
@property NSRect frame;
@property NSSize minSize;
@property NSSize maxSize;
@end
@implementation WindowPeer
@end
@interface ScreenPeer : NSObject
@property NSRect visibleFrame;
@end
@implementation ScreenPeer
@end
ScreenPeer* screen;
NSScreen* PopupScreen(NSWindow*) { return (NSScreen*)screen; }
@interface PopupPeer : NSObject {
 @public NSWindow* _window; Edge _tuckedEdge; NSSize _previousSize;
}
- (void)resize:(NSSize)requested restoring:(BOOL)restoring;
- (void)toggleSize;
@end
@implementation PopupPeer
- (void)stopMotion {}
- (void)setFrame:(NSRect)frame { ((WindowPeer*)_window).frame = frame; }
"""
            + "\n".join(methods)
            + r"""
@end
int main() { @autoreleasepool {
 screen = [ScreenPeer new]; screen.visibleFrame = NSMakeRect(-1200,30,1200,800);
 WindowPeer* window = [WindowPeer new];
 window.minSize = NSMakeSize(240,214); window.maxSize = NSMakeSize(960,640);
 PopupPeer* popup = [PopupPeer new]; popup->_window = (NSWindow*)window;
 NSRect initial = NSMakeRect(-700,200,420,480); window.frame = initial;
 [popup toggleSize];
 assert(window.frame.size.width > initial.size.width && window.frame.size.height <= 640);
 [popup toggleSize]; assert(NSEqualSizes(window.frame.size, initial.size));
 for (NSValue* value in @[[NSValue valueWithSize:NSMakeSize(1,1)],
                          [NSValue valueWithSize:NSMakeSize(10000,10000)],
                          [NSValue valueWithSize:NSMakeSize(500,400)]]) {
   [popup resize:value.sizeValue restoring:NO];
   assert(window.frame.size.width >= 240 && window.frame.size.height >= 214);
   assert(window.frame.size.width <= 960 && window.frame.size.height <= 640);
   assert(NSContainsRect(NSInsetRect(screen.visibleFrame,20,20),window.frame));
 }
 NSRect previous = window.frame;
 [popup resize:NSMakeSize(100,100) restoring:YES]; assert(NSEqualRects(window.frame,previous));
 [popup resize:NSMakeSize(-1,100) restoring:NO]; assert(NSEqualRects(window.frame,previous));
 popup->_tuckedEdge = kLeft;
 [popup resize:NSMakeSize(500,500) restoring:NO]; assert(NSEqualRects(window.frame,previous));
} }
"""
        )

    def test_flick_math_without_external_window_movement(self):
        source = SOURCE.read_text()
        functions = []
        for name in ("Clamp", "SpringPosition"):
            match = re.search(r"^CGFloat " + name + r"\(.*?^\}", source, re.MULTILINE | re.DOTALL)
            self.assertIsNotNone(match)
            functions.append(match.group())
        self.run_native(
            r"""
#import <AppKit/AppKit.h>
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
"""
            + "\n".join(functions)
            + r"""
int main() {
  for (double start : {-800., 0., 1400.}) {
    for (double distance : {-1000., -1., 0., 1., 1000.}) {
      for (double velocity : {-2600., -480., 0., 480., 2600.}) {
        for (double rate : {60., 120.}) {
          double target = start + distance, previous = start;
          assert(std::abs(SpringPosition(start, target, velocity, 0) - start) < 1e-9);
          for (int tick = 1; tick <= std::ceil(.48 * rate); ++tick) {
            double value = SpringPosition(start, target, velocity, tick / rate);
            assert(std::isfinite(value));
            assert(value >= std::min(start, target) - 1e-9);
            assert(value <= std::max(start, target) + 1e-9);
            assert(distance >= 0 ? value >= previous - 1e-9 : value <= previous + 1e-9);
            previous = value;
          }
          assert(std::abs(target - previous) < .25);
        }
      }
    }
  }
}
"""
        )


if __name__ == "__main__":
    unittest.main()
