#include "aven_embedder/aven_floating_popup.h"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

#include "ui/base/hit_test.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/widget/widget.h"
#include "ui/views/window/non_client_view.h"

namespace {
constexpr CGFloat kGap = kAvenFloatingPopupGap;
constexpr CGFloat kSnapDistance = 30;
constexpr CGFloat kReveal = 20;
constexpr CGFloat kTuckDistance = 34;
constexpr CGFloat kFlickSpeed = 480;
constexpr CGFloat kMaxSpeed = 2600;
constexpr CGFloat kTrackpadDragGain = 1.6;
constexpr CGFloat kMaxEdgePull = 2 * kGap;
constexpr NSTimeInterval kTossDuration = 0.48;

enum Edge { kNone, kLeft, kRight, kBottom, kTop };

CGFloat Clamp(CGFloat value, CGFloat low, CGFloat high) {
  return std::clamp(value, low, std::max(low, high));
}

NSRect KeepGap(NSRect frame, NSRect area) {
  frame.origin.x = Clamp(NSMinX(frame), NSMinX(area) + kGap,
                         NSMaxX(area) - NSWidth(frame) - kGap);
  frame.origin.y = Clamp(NSMinY(frame), NSMinY(area) + kGap,
                         NSMaxY(area) - NSHeight(frame) - kGap);
  return frame;
}

CGFloat SpringPosition(CGFloat start,
                       CGFloat target,
                       CGFloat velocity,
                       NSTimeInterval time) {
  constexpr CGFloat kDamping = 23;
  CGFloat distance = target - start;
  CGFloat direction = std::copysign(1, distance);
  // Keep release speed that can reach the target without crossing it.
  CGFloat speed = Clamp(velocity * direction, 0, kDamping * std::abs(distance));
  CGFloat remaining =
      std::abs(distance) + (kDamping * std::abs(distance) - speed) * time;
  return target - direction * remaining * std::exp(-kDamping * time);
}

CGFloat Lane(CGFloat origin, CGFloat low, CGFloat high) {
  CGFloat center = (low + high) / 2;
  if (origin < (low + center) / 2)
    return low;
  if (origin > (center + high) / 2)
    return high;
  return center;
}

NSRect EdgeFrame(NSRect frame, NSRect area, Edge edge) {
  CGFloat left = NSMinX(area) + kGap;
  CGFloat right = NSMaxX(area) - frame.size.width - kGap;
  CGFloat bottom = NSMinY(area) + kGap;
  CGFloat top = NSMaxY(area) - frame.size.height - kGap;
  if (edge == kLeft || edge == kRight) {
    frame.origin = NSMakePoint(edge == kLeft ? left : right,
                               Lane(NSMinY(frame), bottom, top));
  } else {
    frame.origin = NSMakePoint(Lane(NSMinX(frame), left, right),
                               edge == kBottom ? bottom : top);
  }
  return KeepGap(frame, area);
}

Edge NearbyEdge(NSRect frame, NSRect area) {
  Edge edge = kNone;
  CGFloat distance = kSnapDistance;
  const std::array<std::pair<Edge, CGFloat>, 4> distances{{
      {kLeft, NSMinX(frame) - NSMinX(area)},
      {kRight, NSMaxX(area) - NSMaxX(frame)},
      {kBottom, NSMinY(frame) - NSMinY(area)},
      {kTop, NSMaxY(area) - NSMaxY(frame)},
  }};
  for (const auto& [candidate, gap] : distances) {
    const CGFloat offset = std::abs(gap - kGap);
    if (offset < distance) {
      edge = candidate;
      distance = offset;
    }
  }
  return edge;
}

Edge Direction(CGFloat dx, CGFloat dy) {
  if (std::abs(dx) >= std::abs(dy))
    return dx > 0 ? kRight : kLeft;
  return dy > 0 ? kTop : kBottom;
}

CGFloat RubberBand(CGFloat value, CGFloat limit) {
  CGFloat distance = value - limit;
  return limit + kGap * distance / (kGap + std::abs(distance));
}

NSRect FlickFrame(NSRect frame, NSRect area, NSPoint velocity, Edge edge) {
  constexpr NSTimeInterval kProjectionTime = 0.22;
  frame.origin.x += velocity.x * kProjectionTime;
  frame.origin.y += velocity.y * kProjectionTime;
  if (std::min(std::abs(velocity.x), std::abs(velocity.y)) >=
      0.5 * std::max(std::abs(velocity.x), std::abs(velocity.y))) {
    frame.origin.x = velocity.x > 0 ? NSMaxX(area) : NSMinX(area);
    frame.origin.y = velocity.y > 0 ? NSMaxY(area) : NSMinY(area);
  }
  return EdgeFrame(frame, area, edge);
}

NSScreen* PopupScreen(NSWindow* window) {
  NSRect frame = window.frame;
  NSScreen* best = window.screen ?: NSScreen.mainScreen;
  CGFloat largest = 0;
  for (NSScreen* screen in NSScreen.screens) {
    NSRect overlap = NSIntersectionRect(screen.frame, frame);
    CGFloat area = overlap.size.width * overlap.size.height;
    if (area > largest) {
      largest = area;
      best = screen;
    }
  }
  return best;
}

char popup_key;
}  // namespace

@interface AVFloatingPopup : NSObject
- (instancetype)initWithWindow:(NSWindow*)window
               dragOverContent:(BOOL)dragOverContent;
- (BOOL)restoreIfTuckedAnimated:(BOOL)animated;
- (void)toggleSize;
@end

@implementation AVFloatingPopup {
  __weak NSWindow* _window;
  id _monitor;
  NSTimer* _dragTimer;
  NSTimer* _motionTimer;
  NSPoint _tossOrigin;
  NSPoint _tossDestination;
  NSPoint _tossVelocity;
  NSTimeInterval _tossStarted;
  Edge _tuckedEdge;
  NSRect _restoreFrame;
  NSSize _previousSize;
  NSScreen* _scrollScreen;
  NSRect _scrollStartFrame;
  NSPoint _scrollAim;
  NSPoint _scrollTravel;
  NSPoint _scrollVelocity;
  NSTimeInterval _scrollTimestamp;
  CADisplayLink* _frameLink API_AVAILABLE(macos(14.0));
  NSPoint _pendingScrollOrigin;
  BOOL _scrollFramePending;
  BOOL _ownsScroll;
  BOOL _dragOverContent;
  BOOL _settingFrame;
}

- (instancetype)initWithWindow:(NSWindow*)window
               dragOverContent:(BOOL)dragOverContent {
  if ((self = [super init])) {
    _window = window;
    _dragOverContent = dragOverContent;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowMoved:)
                                               name:NSWindowDidMoveNotification
                                             object:window];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(windowClosing:)
               name:NSWindowWillCloseNotification
             object:window];
    __weak AVFloatingPopup* weakSelf = self;
    _monitor = [NSEvent
        addLocalMonitorForEventsMatchingMask:NSEventMaskMagnify |
                                             NSEventMaskSwipe |
                                             NSEventMaskScrollWheel |
                                             NSEventMaskLeftMouseDown |
                                             NSEventMaskLeftMouseUp
                                     handler:^NSEvent*(NSEvent* event) {
                                       AVFloatingPopup* popup = weakSelf;
                                       return popup ? [popup handleEvent:event]
                                                    : event;
                                     }];
  }
  return self;
}

- (void)dealloc {
  if (_monitor)
    [NSEvent removeMonitor:_monitor];
  [_dragTimer invalidate];
  [_motionTimer invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)setFrame:(NSRect)frame {
  NSRect current = _window.frame;
  if (NSEqualRects(frame, current))
    return;
  _settingFrame = YES;
  if (NSEqualSizes(current.size, frame.size))
    [_window setFrameOrigin:frame.origin];
  else {
    auto* widget =
        views::Widget::GetWidgetForNativeWindow(gfx::NativeWindow(_window));
    if (widget) {
      // Chromium discards pending live-resize frames when it sets the bounds.
      widget->SetBounds(gfx::ScreenRectFromNSRect(frame));
    } else {
      [_window setFrame:frame display:YES];
    }
  }
  _settingFrame = NO;
}

- (void)stopFrameLink {
  _scrollFramePending = NO;
  if (@available(macOS 14.0, *)) {
    [_frameLink invalidate];
    _frameLink = nil;
  }
}

- (void)windowClosing:(NSNotification*)notification {
  [self stopMotion];
  [self stopFrameLink];
  _scrollScreen = nil;
  _ownsScroll = NO;
}

- (void)flushScrollFrame {
  if (!_scrollFramePending)
    return;
  _scrollFramePending = NO;
  NSRect frame = _window.frame;
  frame.origin = _pendingScrollOrigin;
  [self setFrame:frame];
}

- (void)updateFrame:(CADisplayLink*)link API_AVAILABLE(macos(14.0)) {
  if (_tossStarted)
    [self updateTossAt:link.targetTimestamp];
  else if (_scrollFramePending && _window.visible)
    [self flushScrollFrame];
  else
    [self stopFrameLink];
}

- (BOOL)startFrameLinkOnScreen:(NSScreen*)screen {
  if (@available(macOS 14.0, *)) {
    if (_frameLink)
      return YES;
    _frameLink = [screen displayLinkWithTarget:self
                                      selector:@selector(updateFrame:)];
    [_frameLink addToRunLoop:NSRunLoop.mainRunLoop
                     forMode:NSRunLoopCommonModes];
    return _frameLink != nil;
  }
  return NO;
}

- (void)moveDuringScrollTo:(NSRect)frame {
  if (@available(macOS 14.0, *)) {
    if (_frameLink) {
      _pendingScrollOrigin = frame.origin;
      _scrollFramePending = YES;
      return;
    }
    // Show the first movement immediately, then use the latest frame each tick.
    [self startFrameLinkOnScreen:_scrollScreen];
  }
  [self setFrame:frame];
}

- (void)stopMotion {
  if (!_tossStarted)
    return;
  _tossStarted = 0;
  [self stopFrameLink];
  [_motionTimer invalidate];
  _motionTimer = nil;
}

- (void)updateTossAt:(NSTimeInterval)timestamp {
  if (!_window.visible) {
    [self stopMotion];
    return;
  }
  NSTimeInterval elapsed = std::max(0.0, timestamp - _tossStarted);
  NSRect frame = _window.frame;
  if (elapsed >= kTossDuration) {
    frame.origin = _tossDestination;
    [self setFrame:frame];
    [self stopMotion];
    return;
  }
  frame.origin.x = SpringPosition(_tossOrigin.x, _tossDestination.x,
                                  _tossVelocity.x, elapsed);
  frame.origin.y = SpringPosition(_tossOrigin.y, _tossDestination.y,
                                  _tossVelocity.y, elapsed);
  [self setFrame:frame];
}

- (void)tossTo:(NSPoint)target velocity:(NSPoint)velocity {
  [self stopMotion];
  NSRect frame = _window.frame;
  if (NSEqualPoints(frame.origin, target) ||
      NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    frame.origin = target;
    [self setFrame:frame];
    return;
  }
  _tossOrigin = frame.origin;
  _tossDestination = target;
  _tossVelocity = velocity;
  _tossStarted = CACurrentMediaTime();
  if ([self startFrameLinkOnScreen:PopupScreen(_window)])
    return;
  __weak AVFloatingPopup* weakSelf = self;
  _motionTimer =
      [NSTimer timerWithTimeInterval:1.0 / 60.0
                             repeats:YES
                               block:^(NSTimer* timer) {
                                 [weakSelf updateTossAt:CACurrentMediaTime()];
                               }];
  [NSRunLoop.mainRunLoop addTimer:_motionTimer forMode:NSRunLoopCommonModes];
}

- (void)windowMoved:(NSNotification*)notification {
  if (_settingFrame || _tuckedEdge != kNone ||
      !(NSEvent.pressedMouseButtons & 1) || _dragTimer)
    return;
  // AppKit can consume mouse-up inside its native drag tracking loop.
  __weak AVFloatingPopup* weakSelf = self;
  _dragTimer =
      [NSTimer timerWithTimeInterval:0.04
                             repeats:YES
                               block:^(NSTimer* timer) {
                                 if (!(NSEvent.pressedMouseButtons & 1))
                                   [weakSelf finishDrag];
                               }];
  [NSRunLoop.mainRunLoop addTimer:_dragTimer forMode:NSRunLoopCommonModes];
}

- (void)finishDrag {
  if (!_dragTimer)
    return;
  [_dragTimer invalidate];
  _dragTimer = nil;
  NSWindow* window = _window;
  NSScreen* screen = PopupScreen(window);
  if (!window || !screen)
    return;
  NSRect frame = window.frame;
  NSRect area = screen.visibleFrame;
  Edge edge = NearbyEdge(frame, area);
  [self setFrame:edge == kNone ? KeepGap(frame, area)
                               : EdgeFrame(frame, area, edge)];
}

- (void)resize:(NSSize)requested restoring:(BOOL)restoring {
  NSWindow* window = _window;
  NSScreen* screen = PopupScreen(window);
  if (!window || !screen || _tuckedEdge != kNone || requested.width <= 0 ||
      requested.height <= 0)
    return;
  [self stopMotion];
  NSRect area = screen.visibleFrame;
  NSRect frame = window.frame;
  Edge edge = NearbyEdge(frame, area);
  NSSize minimum = window.minSize;
  NSSize maximum = window.maxSize;
  NSSize limit = NSMakeSize(MIN(maximum.width, area.size.width - 2 * kGap),
                            MIN(maximum.height, area.size.height - 2 * kGap));
  CGFloat minimumScale =
      MAX(minimum.width / requested.width, minimum.height / requested.height);
  CGFloat maximumScale =
      MIN(limit.width / requested.width, limit.height / requested.height);
  CGFloat scale = Clamp(1, MIN(minimumScale, maximumScale), maximumScale);
  NSSize size = NSMakeSize(requested.width * scale, requested.height * scale);
  if (restoring &&
      (size.width > requested.width + 1 || size.height > requested.height + 1))
    return;
  frame.origin.x = Clamp(NSMidX(frame) - size.width / 2, NSMinX(area) + kGap,
                         NSMaxX(area) - size.width - kGap);
  frame.origin.y = Clamp(NSMidY(frame) - size.height / 2, NSMinY(area) + kGap,
                         NSMaxY(area) - size.height - kGap);
  frame.size = size;
  [self setFrame:edge == kNone ? frame : EdgeFrame(frame, area, edge)];
}

- (void)toggleSize {
  if (_tuckedEdge != kNone)
    return;
  NSSize size = _window.frame.size;
  if (_previousSize.width > 0) {
    [self resize:_previousSize restoring:YES];
    NSSize restored = _window.frame.size;
    if (restored.width <= _previousSize.width + 1 &&
        restored.height <= _previousSize.height + 1)
      _previousSize = NSZeroSize;
  } else {
    _previousSize = size;
    [self resize:NSMakeSize(size.width * 1.5, size.height * 1.5) restoring:NO];
    if (NSEqualSizes(_window.frame.size, size))
      _previousSize = NSZeroSize;
  }
}

- (void)settleDragFrom:(NSRect)start
                travel:(NSPoint)travel
              velocity:(NSPoint)velocity
                screen:(NSScreen*)screen {
  NSWindow* window = _window;
  if (!window || !screen || _tuckedEdge != kNone)
    return;
  NSRect area = screen.visibleFrame;
  NSRect frame = window.frame;
  bool flick = std::hypot(velocity.x, velocity.y) >= kFlickSpeed;
  NSPoint intent = flick ? velocity : travel;
  Edge direction = Direction(intent.x, intent.y);
  NSRect startAnchor = EdgeFrame(start, area, direction);
  bool horizontal = direction == kLeft || direction == kRight;
  CGFloat startGap = horizontal ? start.origin.x - startAnchor.origin.x
                                : start.origin.y - startAnchor.origin.y;
  CGFloat endGap = horizontal ? frame.origin.x - startAnchor.origin.x
                              : frame.origin.y - startAnchor.origin.y;
  CGFloat sign = direction == kLeft || direction == kBottom ? -1 : 1;
  CGFloat outward = sign * (horizontal ? travel.x : travel.y);
  if (std::abs(startGap) <= 2 && outward >= kTuckDistance &&
      sign * endGap >= 0) {
    _tuckedEdge = direction;
    _restoreFrame = startAnchor;
    NSRect anchor = startAnchor;
    switch (direction) {
      case kLeft:
        anchor.origin.x = NSMinX(screen.frame) - frame.size.width + kReveal;
        break;
      case kRight:
        anchor.origin.x = NSMaxX(screen.frame) - kReveal;
        break;
      case kBottom:
        anchor.origin.y = NSMinY(area) - frame.size.height + kReveal;
        break;
      case kTop:
        anchor.origin.y = NSMaxY(area) - kReveal;
        break;
      case kNone:
        return;
    }
    [self tossTo:anchor.origin velocity:velocity];
    return;
  }
  Edge nearby = NearbyEdge(frame, area);
  NSRect target = KeepGap(frame, area);
  if (flick)
    target = FlickFrame(frame, area, velocity, direction);
  else if (nearby != kNone)
    target = EdgeFrame(frame, area, nearby);
  [self tossTo:target.origin velocity:velocity];
}

- (void)finishScrollAt:(NSTimeInterval)timestamp cancelled:(BOOL)cancelled {
  if (!_scrollScreen)
    return;
  [self flushScrollFrame];
  [self stopFrameLink];
  NSScreen* screen = _scrollScreen;
  _scrollScreen = nil;
  CGFloat decay =
      std::exp(-std::max(0.0, timestamp - _scrollTimestamp - 0.025) / 0.045);
  NSPoint velocity = cancelled ? NSZeroPoint
                               : NSMakePoint(_scrollVelocity.x * decay,
                                             _scrollVelocity.y * decay);
  [self settleDragFrom:_scrollStartFrame
                travel:cancelled ? NSZeroPoint : _scrollTravel
              velocity:velocity
                screen:screen];
}

- (BOOL)isWindowDragEvent:(NSEvent*)event {
  if (event.window != _window)
    return NO;
  if (_dragOverContent)
    return YES;
  auto* widget =
      views::Widget::GetWidgetForNativeWindow(gfx::NativeWindow(_window));
  if (!widget || !widget->non_client_view())
    return NO;
  gfx::Point point = gfx::ScreenPointFromNSPoint(
      [_window convertPointToScreen:event.locationInWindow]);
  views::View::ConvertPointFromScreen(widget->non_client_view(), &point);
  return widget->non_client_view()->NonClientHitTest(point) == HTCAPTION;
}

- (NSEvent*)handleScroll:(NSEvent*)event {
  if (!event.hasPreciseScrollingDeltas)
    return event;
  if (event.momentumPhase != NSEventPhaseNone) {
    BOOL owned = _ownsScroll;
    if (event.momentumPhase == NSEventPhaseEnded)
      _ownsScroll = NO;
    return owned ? nil : event;
  }
  if (event.phase == NSEventPhaseBegan) {
    [self finishScrollAt:event.timestamp cancelled:YES];
    _ownsScroll = NO;
    if (_tuckedEdge != kNone || ![self isWindowDragEvent:event]) {
      return event;
    }
    _scrollScreen = PopupScreen(_window);
    if (!_scrollScreen)
      return event;
    [self stopMotion];
    _scrollStartFrame = _window.frame;
    _scrollAim = _scrollStartFrame.origin;
    _scrollTravel = _scrollVelocity = NSZeroPoint;
    _scrollTimestamp = event.timestamp - 1.0 / 60.0;
    _ownsScroll = YES;
  }
  if (!_scrollScreen)
    return event;
  if (event.phase == NSEventPhaseEnded ||
      event.phase == NSEventPhaseCancelled) {
    [self finishScrollAt:event.timestamp
               cancelled:event.phase == NSEventPhaseCancelled];
    return nil;
  }
  if (event.phase != NSEventPhaseBegan && event.phase != NSEventPhaseChanged)
    return nil;

  CGFloat direction = event.isDirectionInvertedFromDevice ? -1 : 1;
  NSPoint delta = NSMakePoint(-direction * event.scrollingDeltaX,
                              direction * event.scrollingDeltaY);
  if (!std::isfinite(delta.x) || !std::isfinite(delta.y) ||
      (delta.x == 0 && delta.y == 0))
    return nil;
  NSTimeInterval elapsed = std::max(event.timestamp - _scrollTimestamp, 0.004);
  CGFloat weight = 1 - std::exp(-elapsed / 0.025);
  _scrollVelocity.x +=
      weight *
      (Clamp(delta.x / elapsed, -kMaxSpeed, kMaxSpeed) - _scrollVelocity.x);
  _scrollVelocity.y +=
      weight *
      (Clamp(delta.y / elapsed, -kMaxSpeed, kMaxSpeed) - _scrollVelocity.y);
  _scrollTimestamp = event.timestamp;
  _scrollTravel.x += delta.x;
  _scrollTravel.y += delta.y;

  NSRect frame = _window.frame;
  frame.origin.x = _scrollAim.x + delta.x * kTrackpadDragGain;
  frame.origin.y = _scrollAim.y + delta.y * kTrackpadDragGain;
  NSRect limits = KeepGap(frame, _scrollScreen.visibleFrame);
  _scrollAim.x = Clamp(frame.origin.x, limits.origin.x - kMaxEdgePull,
                       limits.origin.x + kMaxEdgePull);
  _scrollAim.y = Clamp(frame.origin.y, limits.origin.y - kMaxEdgePull,
                       limits.origin.y + kMaxEdgePull);
  frame.origin.x = RubberBand(_scrollAim.x, limits.origin.x);
  frame.origin.y = RubberBand(_scrollAim.y, limits.origin.y);
  [self moveDuringScrollTo:frame];
  return nil;
}

- (BOOL)restoreIfTuckedAnimated:(BOOL)animated {
  [self stopMotion];
  if (_tuckedEdge == kNone)
    return NO;
  _tuckedEdge = kNone;
  if (animated)
    [self tossTo:_restoreFrame.origin velocity:NSZeroPoint];
  else
    [self setFrame:_restoreFrame];
  return YES;
}

- (NSEvent*)handleEvent:(NSEvent*)event {
  if (!_window.visible)
    return event;
  // Keep the sequence when moving the window changes what's under the pointer.
  if (event.type == NSEventTypeScrollWheel)
    return [self handleScroll:event];
  if (event.window != _window)
    return event;
  switch (event.type) {
    case NSEventTypeLeftMouseDown:
      return [self restoreIfTuckedAnimated:YES] ? nil : event;
    case NSEventTypeLeftMouseUp:
      [self finishDrag];
      break;
    case NSEventTypeMagnify: {
      if (event.magnification != 0 && std::isfinite(event.magnification)) {
        NSSize size = _window.frame.size;
        [self resize:NSMakeSize(size.width * (1 + event.magnification),
                                size.height * (1 + event.magnification))
            restoring:NO];
      }
      return nil;
    }
    case NSEventTypeSwipe:
      if (![self isWindowDragEvent:event])
        return event;
      if (_scrollScreen)
        return nil;
      if (event.deltaX != 0 || event.deltaY != 0) {
        [self
            settleDragFrom:_window.frame
                    travel:NSMakePoint(-event.deltaX * kTuckDistance,
                                       event.deltaY * kTuckDistance)
                  velocity:NSMakePoint(-event.deltaX * 900, event.deltaY * 900)
                    screen:PopupScreen(_window)];
        return nil;
      }
      break;
    default:
      break;
  }
  return event;
}
@end

void AvenInstallFloatingPopup(gfx::NativeWindow native,
                              bool drag_over_content) {
  NSWindow* window = native.GetNativeNSWindow();
  if (!window)
    return;
  // PiP is an app-independent panel, not a floating workspace member.
  window.accessibilitySubrole = NSAccessibilitySystemFloatingWindowSubrole;
  window.level = NSFloatingWindowLevel;
  window.collectionBehavior = (window.collectionBehavior &
                               ~(NSWindowCollectionBehaviorMoveToActiveSpace |
                                 NSWindowCollectionBehaviorFullScreenPrimary)) |
                              NSWindowCollectionBehaviorCanJoinAllSpaces |
                              NSWindowCollectionBehaviorFullScreenAuxiliary;
  if (objc_getAssociatedObject(window, &popup_key))
    return;
  NSView* content = window.contentView;
  content.wantsLayer = YES;
  content.layer.backgroundColor = window.backgroundColor.CGColor;
  content.layer.cornerRadius = 12;
  content.layer.cornerCurve = kCACornerCurveContinuous;
  content.layer.masksToBounds = YES;
  window.opaque = NO;
  window.backgroundColor = NSColor.clearColor;
  [window invalidateShadow];
  if (NSScreen* screen = PopupScreen(window))
    [window setFrameOrigin:KeepGap(window.frame, screen.visibleFrame).origin];
  objc_setAssociatedObject(
      window, &popup_key,
      [[AVFloatingPopup alloc] initWithWindow:window
                              dragOverContent:drag_over_content],
      OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void AvenToggleFloatingPopupSize(gfx::NativeWindow native) {
  AvenInstallFloatingPopup(native);
  AVFloatingPopup* popup =
      objc_getAssociatedObject(native.GetNativeNSWindow(), &popup_key);
  [popup toggleSize];
}

void AvenRestoreFloatingPopup(gfx::NativeWindow native) {
  AVFloatingPopup* popup =
      objc_getAssociatedObject(native.GetNativeNSWindow(), &popup_key);
  [popup restoreIfTuckedAnimated:NO];
}

bool AvenCanVideoPopupTakeKeyboardFocus() {
  return NSApp.active;
}
