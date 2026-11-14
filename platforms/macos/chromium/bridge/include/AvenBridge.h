#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Chromium types stay on the implementation side of this versioned boundary.
static const NSInteger AVBridgeVersion = 33;

typedef NS_ENUM(NSInteger, AVMediaKind) {
  AVMediaKindNone,
  AVMediaKindAudio,
  AVMediaKindVideo,
};

typedef NS_ENUM(NSInteger, AVConnectionSecurity) {
  AVConnectionSecurityUnknown,
  AVConnectionSecuritySecure,
  AVConnectionSecurityWarning,
  AVConnectionSecurityDangerous,
};

typedef NS_ENUM(NSInteger, AVPageAction) {
  AVPageActionReloadBypassingCache,
  AVPageActionZoomIn,
  AVPageActionZoomOut,
  AVPageActionResetZoom,
  AVPageActionPrint,
  AVPageActionSavePage,
  AVPageActionDeveloperTools,
  AVPageActionJavaScriptConsole,
  AVPageActionInspectElements,
  AVPageActionPictureInPicture,
  AVPageActionExitPictureInPicture,
  AVPageActionTogglePlayback,
  AVPageActionPreviousTrack,
  AVPageActionNextTrack,
  AVPageActionShowCertificate,
  AVPageActionViewSource,
  AVPageActionNetworkInspector,
  AVPageActionPerformancePanel,
  AVPageActionSourcesPanel,
};

NS_SWIFT_UI_ACTOR
@protocol AVExtensionPopup <NSObject>
@property(nonatomic, readonly) NSView* nativeView;
@property(nonatomic, readonly) NSSize preferredSize;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) BOOL closed;
@property(nonatomic, copy, nullable) void (^stateChanged)(void);
- (void)setVisible:(BOOL)visible;
- (void)close;
@end

typedef NS_ENUM(NSInteger, AVPermissionDecision) {
  AVPermissionDecisionAllow,
  AVPermissionDecisionAllowOnce,
  AVPermissionDecisionBlock,
  AVPermissionDecisionDismiss,
};

NS_SWIFT_UI_ACTOR
@protocol AVPermissionRequest <NSObject>
@property(nonatomic, readonly, copy) NSString* origin;
@property(nonatomic, readonly, copy, nullable) NSString* embeddingOrigin;
@property(nonatomic, readonly, copy) NSString* message;
@property(nonatomic, readonly, copy) NSString* allowTitle;
@property(nonatomic, readonly, copy) NSString* blockTitle;
@property(nonatomic, readonly) BOOL allowsOnce;
@property(nonatomic, readonly) BOOL quiet;
- (void)markShown;
- (void)respond:(AVPermissionDecision)decision;
@end

NS_SWIFT_UI_ACTOR
@protocol AVPage <NSObject>
@property(nonatomic, readonly) NSString* identifier;
@property(nonatomic, readonly, nullable) id<AVPermissionRequest>
    permissionRequest;
@property(nonatomic, readonly, nullable) NSURL* openingURL;
@property(nonatomic, readonly) NSUInteger openingModifiers;
@property(nonatomic, readonly, nullable) NSValue* openingScreenPoint;
@property(nonatomic, readonly) BOOL openedFromContextMenu;
@property(nonatomic, readonly) NSView* nativeView;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly, nullable) NSImage* favicon;
@property(nonatomic, readonly, nullable) NSURL* URL;
@property(nonatomic, readonly, nullable) NSURL* committedURL;
@property(nonatomic, readonly) BOOL loading;
@property(nonatomic, readonly) BOOL requiresCloseConfirmation;
@property(nonatomic, readonly) double loadingProgress;
@property(nonatomic, readonly) AVConnectionSecurity connectionSecurity;
@property(nonatomic, readonly) BOOL hasCertificate;
@property(nonatomic, readonly) NSUInteger blockedAds;
@property(nonatomic, readonly) NSUInteger blockedTrackers;
@property(nonatomic) BOOL audioMuted;
@property(nonatomic) BOOL ignoresSiteStyles;
@property(nonatomic, readonly) BOOL audible;
@property(nonatomic, readonly) AVMediaKind mediaKind;
@property(nonatomic, readonly) BOOL mediaPlaying;
@property(nonatomic, readonly) BOOL canTogglePlayback;
@property(nonatomic, readonly) BOOL canGoToPreviousTrack;
@property(nonatomic, readonly) BOOL canGoToNextTrack;
@property(nonatomic, readonly) BOOL pictureInPicture;
@property(nonatomic, readonly) BOOL meeting;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
@property(nonatomic, readonly, nullable) NSDictionary<NSString*, id>* navigationHistory;
@property(nonatomic, readonly) double zoomFactor;
@property(nonatomic, readonly) NSInteger findMatchCount;
@property(nonatomic, readonly) NSInteger findActiveMatch;
@property(nonatomic, readonly, nullable) NSString* failure;
@property(nonatomic, readonly)
    NSArray<NSDictionary<NSString*, id>*>* extensionActions;
- (void)performExtensionAction:(NSString*)identifier
                    completion:(void (^)(id<AVExtensionPopup> _Nullable popup,
                                         NSString* _Nullable error))completion;
- (void)loadURL:(NSURL*)URL;
- (void)loadWebLink:(NSURL*)URL NS_SWIFT_NAME(loadWebLink(_:));
- (void)loadLinkPreview:(NSURL*)URL NS_SWIFT_NAME(loadLinkPreview(_:));
- (void)promoteLinkPreview;
- (BOOL)restoreNavigationURLs:(NSArray<NSString*>*)URLs
                selectedIndex:(NSInteger)selectedIndex
    NS_SWIFT_NAME(restoreNavigation(_:selectedIndex:));
- (void)extractReaderArticle:(void (^)(NSDictionary<NSString*, id>* _Nullable article))completion;
@property(nonatomic, readonly) NSRect screenshotViewport;
- (void)captureScreenshotInRegion:(NSRect)region
                       completion:(void (^)(NSImage* _Nullable image))completion
    NS_SWIFT_NAME(captureScreenshot(in:completion:));
- (void)screenshotElementAtPoint:(NSPoint)point
                      completion:(void (^)(NSValue* _Nullable rect))completion
    NS_SWIFT_NAME(screenshotElement(at:completion:));
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stop;
- (void)performAction:(AVPageAction)action NS_SWIFT_NAME(perform(_:));
- (void)findText:(NSString*)text forward:(BOOL)forward next:(BOOL)next;
- (void)stopFinding;
- (void)setVisible:(BOOL)visible;
- (void)resizeTo:(NSSize)size NS_SWIFT_NAME(resize(to:));
- (void)focus;
- (void)requestClose:(void (^)(BOOL allowed))completion;
@end

NS_SWIFT_UI_ACTOR
@protocol AVEngineEvents <NSObject>
- (void)pageDidChange:(NSString*)identifier;
- (void)pageHoveredLink:(NSString*)identifier URL:(nullable NSURL*)URL
    NS_SWIFT_NAME(pageHoveredLink(_:url:));
- (void)pageDidFocus:(NSString*)identifier;
- (void)pageRequestedActivation:(NSString*)identifier;
- (void)pageRequestedClose:(NSString*)identifier;
- (void)didCreatePage:(id<AVPage>)page
              profile:(NSString*)profileID
               opener:(NSString*)openerIdentifier
           foreground:(BOOL)foreground;
- (BOOL)openLink:(NSURL*)URL
          opener:(NSString*)identifier
       modifiers:(NSUInteger)modifiers
     screenPoint:(NSPoint)point;
- (BOOL)routeWebsiteNavigation:(NSURL*)URL
                           page:(NSString*)identifier
                        profile:(NSString*)profileID
                     canReopen:(BOOL)canReopen
    NS_SWIFT_NAME(routeWebsiteNavigation(_:page:profile:canReopen:));
- (BOOL)pageEscapePressed:(NSString*)identifier;
- (BOOL)pageEscapeUnhandled:(NSString*)identifier;
- (void)downloadDidChange:(NSDictionary<NSString*, id>*)snapshot;
- (void)downloadWasRemoved:(NSString*)identifier;
- (void)downloadDidStart:(NSString*)identifier screenPoint:(NSPoint)point;
- (void)debuggingDidChange;
@end

NS_SWIFT_UI_ACTOR
@protocol AVEngine <NSObject>
@property(nonatomic, readonly) NSInteger bridgeVersion;
@property(nonatomic, readonly) NSString* chromiumVersion;
@property(nonatomic, readonly) NSArray<NSMenuItem*>* applicationMenuItems;
@property(nonatomic, weak, nullable) id<AVEngineEvents> eventSink;
@property(nonatomic) BOOL remoteDebuggingEnabled;
@property(nonatomic, readonly) BOOL remoteDebuggingAllowed;
@property(nonatomic, readonly) NSString* remoteDebuggingAddress;
- (void)createPrivateSessionForProfile:(NSString*)profileID
                            completion:(void (^)(id<AVEngine> _Nullable engine,
                                                 NSString* _Nullable error))completion
    NS_SWIFT_NAME(createPrivateSession(profile:completion:));
- (void)endPrivateSession;
- (void)createPage:(NSString*)identifier
           profile:(NSString*)profileID
        completion:(void (^)(id<AVPage> _Nullable page,
                             NSString* _Nullable error))completion;
- (void)profileSettings:(NSString*)profileID
                changes:(NSDictionary<NSString*, id>*)changes
             completion:
                 (void (^)(NSDictionary<NSString*, id>* _Nullable settings,
                           NSString* _Nullable error))completion;
- (nullable NSURL*)searchURLForQuery:(NSString*)query
                             profile:(NSString*)profileID
    NS_SWIFT_NAME(searchURL(for:profile:));
- (nullable NSURL*)suggestionURLForQuery:(NSString*)query
                                 profile:(NSString*)profileID
    NS_SWIFT_NAME(suggestionURL(for:profile:));
- (void)
    historyForQuery:(NSString*)query
            profile:(NSString*)profileID
         completion:
             (void (^)(NSArray<NSDictionary<NSString*, id>*>* _Nullable results,
                       NSString* _Nullable error))completion
    NS_SWIFT_NAME(history(matching:profile:completion:));
- (void)importHistory:(NSArray<NSDictionary<NSString*, id>*>*)rows
              profile:(NSString*)profileID
           completion:(void (^)(NSInteger imported,
                                NSString* _Nullable error))completion
    NS_SWIFT_NAME(importHistory(_:profile:completion:));
- (void)importPasswords:(NSURL*)file
                profile:(NSString*)profileID
             completion:(void (^)(NSInteger imported,
                                  NSInteger skipped,
                                  NSString* _Nullable error))completion
    NS_SWIFT_NAME(importPasswords(_:profile:completion:));
- (void)importCookies:(NSArray<NSDictionary<NSString*, id>*>*)rows
              profile:(NSString*)profileID
           completion:(void (^)(NSInteger imported,
                                NSString* _Nullable error))completion
    NS_SWIFT_NAME(importCookies(_:profile:completion:));
- (void)faviconForURL:(NSURL*)URL
              profile:(NSString*)profileID
           completion:(void (^)(NSImage* _Nullable image))completion
    NS_SWIFT_NAME(favicon(for:profile:completion:));
- (void)closePage:(NSString*)identifier;
- (void)setTransparencyStyles:(NSDictionary<NSString*, NSString*>*)styles
                    overrides:(NSDictionary<NSString*, NSString*>*)overrides
                  opaqueHosts:(NSArray<NSString*>*)opaqueHosts;
- (void)setContentBlockingAds:(BOOL)ads
                     trackers:(BOOL)trackers
                   exceptions:(NSDictionary<NSString*, NSNumber*>*)exceptions;
- (void)observeDownloadsForProfiles:(NSArray<NSString*>*)profileIDs;
- (void)performDownloadAction:(NSString*)action
                   identifier:(NSString*)identifier
                 resolvedPath:(NSString*)path;
@end

NS_ASSUME_NONNULL_END
