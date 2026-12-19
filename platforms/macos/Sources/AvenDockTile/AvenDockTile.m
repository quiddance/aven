#import <AppKit/AppKit.h>

// The Dock hosts this bundle independently of the browser. Read only the
// cosmetic preference, never the browser workspace or notification payload.
@interface AvenDockTile : NSObject <NSDockTilePlugIn>
@end

@implementation AvenDockTile {
  NSDockTile* _tile;
}

- (void)setDockTile:(NSDockTile*)tile {
  NSDistributedNotificationCenter* center =
      NSDistributedNotificationCenter.defaultCenter;
  [center removeObserver:self];
  _tile = tile;
  if (!tile)
    return;

  [center addObserver:self
                selector:@selector(refresh:)
                    name:[[NSBundle bundleForClass:self.class].bundleIdentifier
                             stringByAppendingString:@".changed"]
                  object:nil
      suspensionBehavior:NSNotificationSuspensionBehaviorCoalesce];
  [self refresh:nil];
}

- (void)refresh:(NSNotification*)notification {
  if (!_tile)
    return;
  NSBundle* plugin = [NSBundle bundleForClass:self.class];
  CFStringRef domain = (__bridge CFStringRef)plugin.bundleIdentifier;
  CFPreferencesAppSynchronize(domain);
  id name =
      CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("variant"), domain));
  NSImage* image = nil;
  if ([name isKindOfClass:NSString.class] &&
      [@[ @"cobalt", @"midnight", @"ember" ] containsObject:name]) {
    // Reuse the containing app's signed artwork. NSBundle.mainBundle belongs
    // to the Dock host here.
    NSURL* contents = plugin.bundleURL.URLByDeletingLastPathComponent
                          .URLByDeletingLastPathComponent;
    NSURL* icons =
        [contents URLByAppendingPathComponent:@"Resources/AvenIcons"];
    image = [[NSImage alloc]
        initWithContentsOfURL:[icons
                                  URLByAppendingPathComponent:
                                      [name stringByAppendingString:@".png"]]];
  }
  NSImageView* view = nil;
  if (image) {
    view =
        [[NSImageView alloc] initWithFrame:(NSRect){NSZeroPoint, _tile.size}];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.image = image;
  }
  // Ivory and missing artwork fall back to the signed application icon.
  _tile.contentView = view;
  [_tile display];
}

- (void)dealloc {
  [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
}

@end
