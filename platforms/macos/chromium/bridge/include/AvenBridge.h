#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Chromium types stay on the implementation side of this versioned boundary.
static const NSInteger AVBridgeVersion = 40;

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
  AVPageActionStopDeviceCapture,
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
@optional
// Older engines return only popups. Side panels use the same view lifecycle
// with the browser, rather than the renderer, in control of their size.
@property(nonatomic, readonly) BOOL sidePanel;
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
@protocol AVPDFController <NSObject>
// A zero page count means that this surface has no active PDF toolbar.
@property(nonatomic, readonly) NSInteger pageNumber;
@property(nonatomic, readonly) NSInteger pageCount;
@property(nonatomic, readonly) NSInteger zoomPercent;
@property(nonatomic, readonly) BOOL showsSidebar;
@property(nonatomic, readonly) NSString* documentName;
- (void)sendCommand:(NSString*)command
              value:(NSInteger)value NS_SWIFT_NAME(send(_:value:));
@end

NS_SWIFT_UI_ACTOR
@protocol AVPage <NSObject>
@property(nonatomic) BOOL accessLocked;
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
@property(nonatomic, readonly) BOOL canFloatMeeting;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
@property(nonatomic, readonly, nullable)
    NSDictionary<NSString*, id>* navigationHistory;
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
- (BOOL)insertMediaText:(NSString*)text;
- (BOOL)restoreNavigationURLs:(NSArray<NSString*>*)URLs
                selectedIndex:(NSInteger)selectedIndex
    NS_SWIFT_NAME(restoreNavigation(_:selectedIndex:));
- (void)extractReaderArticle:
    (void (^)(NSDictionary<NSString*, id>* _Nullable article))completion;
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
@optional
@property(nonatomic, readonly) NSUInteger blockedRequests;
@property(nonatomic, readonly)
    NSDictionary<NSString*, NSArray<NSNumber*>*>* blockedDestinations;
@property(nonatomic, readonly)
    NSDictionary<NSString*, NSNumber*>* siteRepairState;
- (nullable NSDictionary<NSString*, id>*)sitePermissions:(NSString*)document
    NS_SWIFT_NAME(sitePermissions(document:));
- (BOOL)setSitePermission:(NSString*)action
                    value:(BOOL)value
                 document:(NSString*)document
    NS_SWIFT_NAME(setSitePermission(_:value:document:));
- (BOOL)revealAutomaticElements:(BOOL)show document:(NSString*)document;
@property(nonatomic, readonly, nullable) NSString* originalLinkHost;
- (BOOL)openOriginalLink:(NSString*)document
    NS_SWIFT_NAME(openOriginalLink(document:));
- (BOOL)clickNavigationFixture;
- (BOOL)reloadAllowingAdsOnce:(NSString*)document
    NS_SWIFT_NAME(reloadAllowingAdsOnce(document:));
- (void)countHiddenElements:(NSString*)document
                 completion:(void (^)(NSInteger))completion
    NS_SWIFT_NAME(countHiddenElements(document:completion:));
@property(nonatomic, readonly, nullable) NSString* siteScriptOrigin;
@property(nonatomic, readonly) NSString* profileDocument;
- (BOOL)canPreviewSiteStyle:(NSString*)document
                      token:(nullable NSString*)token
    NS_SWIFT_NAME(canPreviewSiteStyle(document:token:));
- (BOOL)previewSiteStyle:(nullable NSString*)css
             transparent:(BOOL)transparent
                document:(NSString*)document
                   token:(NSString*)token
    NS_SWIFT_NAME(previewSiteStyle(_:transparent:document:token:));
- (void)siteElementAtPoint:(NSPoint)point
                  document:(NSString*)document
                completion:(void (^)(NSString* _Nullable path))completion
    NS_SWIFT_NAME(siteElement(at:document:completion:));
- (void)fillProfileFields:(NSDictionary<NSString*, NSString*>*)fields
                      url:(NSURL*)url
                 document:(NSString*)document
          automaticSignIn:(BOOL)automaticSignIn
               completion:(void (^)(BOOL filled))completion
    NS_SWIFT_NAME(fillProfileFields(_:url:document:automaticSignIn:completion:));
- (void)captureTabPreview:(void (^)(NSImage* _Nullable image))completion;
- (void)captureFullPageWithProgress:(NSProgress*)progress
                         completion:
                             (void (^)(NSData* _Nullable png,
                                       NSString* _Nullable error))completion
    NS_SWIFT_NAME(captureFullPage(progress:completion:));
@property(nonatomic, readonly) BOOL capturingCamera;
@property(nonatomic, readonly) BOOL capturingMicrophone;
@property(nonatomic, readonly, nullable) id<AVPDFController> pdfController;
@property(nonatomic, readonly) BOOL openedFromPictureInPicture;
@property(nonatomic, readonly) BOOL hasDisplayFrame;
@property(nonatomic, readonly, nullable) NSString* cachedDisplayFrameID;
- (void)openEssentialItem:(NSURL*)item
                onPageURL:(NSURL*)pageURL
               completion:(void (^)(BOOL handled))completion
    NS_SWIFT_NAME(openEssentialItem(_:on:completion:));
- (void)extractEssentialPreview:
    (void (^)(NSString* _Nullable snapshot))completion;
@end

NS_SWIFT_UI_ACTOR
@protocol AVEngineEvents <NSObject>
- (void)pageDidChange:(NSString*)identifier;
- (void)pageHoveredLink:(NSString*)identifier
                    URL:(nullable NSURL*)URL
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
- (void)downloadDidStart:(NSString*)identifier
                    page:(NSString*)pageID
             screenPoint:(NSPoint)point;
- (void)debuggingDidChange;
@optional
- (BOOL)canRepairNavigation:(id<AVPage>)page
    NS_SWIFT_NAME(canRepairNavigation(_:));
- (nullable NSString*)approvedSiteScript:(id<AVPage>)page
                                  origin:(NSString*)origin
                                 profile:(NSString*)profile
    NS_SWIFT_NAME(approvedSiteScript(_:origin:profile:));
- (BOOL)routeExtensionPanel:(id<AVExtensionPopup>)view
                 identifier:(NSString*)identifier
                       name:(NSString*)name
                       page:(id<AVPage>)page
                       open:(BOOL)open
    NS_SWIFT_NAME(routeExtensionPanel(_:id:name:page:open:));
- (BOOL)canSaveProfileEntry:(NSURL*)url
                       page:(id<AVPage>)page
                    profile:(NSString*)profile
    NS_SWIFT_NAME(canSaveProfileEntry(_:page:profile:));
- (void)saveProfileFields:(NSDictionary<NSString*, NSString*>*)fields
                      url:(NSURL*)url
                     page:(id<AVPage>)page
                  profile:(NSString*)profile
    NS_SWIFT_NAME(saveProfileFields(_:url:page:profile:));
// Called only for a previously selected, authenticated item in the same Aven
// profile.
- (void)acceptProfileItem:(NSDictionary<NSString*, NSString*>*)fields
                      key:(NSString*)key
                  profile:(NSString*)profile
                     page:(id<AVPage>)page
               completion:(void (^)(BOOL))completion
    NS_SWIFT_NAME(acceptProfileItem(_:key:profile:page:completion:));
- (void)profileItemRemoved:(NSString*)key
                  revision:(NSString*)revision
                   profile:(NSString*)profile
    NS_SWIFT_NAME(profileItemRemoved(_:revision:profile:));
- (BOOL)recordProfileVisit:(NSURL*)url
                     title:(NSString*)title
                   visited:(double)visited
                      page:(id<AVPage>)page
                   profile:(NSString*)profile
    NS_SWIFT_NAME(recordProfileVisit(_:title:visited:page:profile:));
- (BOOL)shouldReuseQuickView:(id<AVPage>)page
                  forNewLink:(NSURL*)URL
                   modifiers:(NSUInteger)modifiers
    NS_SWIFT_NAME(shouldReuseQuickView(_:for:modifiers:));
- (void)openNetworkFlowForSpace:(NSString*)space
                     generation:(uint64_t)generation
                      operation:(NSString*)operation
                       endpoint:(NSString*)endpoint
                     completion:
                         (void (^)(NSFileHandle* _Nullable stream))completion
    NS_SWIFT_NAME(openNetworkFlow(space:generation:operation:endpoint:completion:));
- (void)resolveNetworkHostForSpace:(NSString*)space
                        generation:(uint64_t)generation
                              host:(NSString*)host
                        completion:
                            (void (^)(NSArray<NSString*>* addresses))completion
    NS_SWIFT_NAME(resolveNetworkHost(space:generation:host:completion:));
- (void)resolveNetworkHostForSpace:(NSString*)space
                        generation:(uint64_t)generation
                              host:(NSString*)host
                  includingAliases:(BOOL)includingAliases
                        completion:
                            (void (^)(NSArray<NSString*>* addresses,
                                      NSArray<NSString*>* aliases))completion
    NS_SWIFT_NAME(resolveNetworkHost(space:generation:host:includingAliases:completion:));
@end

NS_SWIFT_UI_ACTOR
@protocol AVPDFPreview <NSObject>
@property(nonatomic, readonly) id<AVPDFController> pdfController;
@property(nonatomic, readonly) NSView* nativeView;
- (void)close;
@end

@class WKWebsiteDataStore;

// Endpoints expose only opaque versions and compatibility metadata. The
// browser process enforces scope and revision for each transfer or deletion.
typedef void (^AVReplicaSnapshot)(NSUInteger revision,
                                  NSDictionary<NSString*, NSString*>* versions,
                                  NSDictionary<NSString*, NSString*>* policies,
                                  NSArray<NSString*>* excluded);
NS_SWIFT_UI_ACTOR
@protocol AVProfileCookieReplica <NSObject>
- (void)scan:(AVReplicaSnapshot)reply;
- (void)applyKey:(NSString*)key
          revision:(NSUInteger)revision
            source:(nullable id<AVProfileCookieReplica>)source
    sourceRevision:(NSUInteger)sourceRevision
             reply:(void (^)(BOOL))reply
    NS_SWIFT_NAME(apply(key:revision:source:sourceRevision:reply:));
- (void)discardSnapshot;
- (void)invalidate;
@end

// Short-lived, origin-bound choice. No password getter or arbitrary
// destination.
NS_SWIFT_UI_ACTOR
@protocol AVProfileLogin <NSObject>
@property(nonatomic, readonly, copy) NSString* username;
@property(nonatomic, readonly) BOOL allowsAutomaticSignIn;
- (void)fillAutomatically:(BOOL)automatic
                    valid:(BOOL (^)(void))valid
               completion:(void (^)(BOOL))completion
    NS_SWIFT_NAME(fill(automatic:valid:completion:));
@optional
@property(nonatomic, readonly, copy) NSString* sourceKey;
@property(nonatomic, readonly, copy) NSString* sourceRevision;
@property(nonatomic, readonly) BOOL payment;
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
                            completion:
                                (void (^)(id<AVEngine> _Nullable engine,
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
@optional
@property(nonatomic, readonly) BOOL supportsAvenProfileData;
// A new, individually authorized entry from Settings, never an import or a
// vault scan.
- (void)createLinkedItem:(NSString*)profile
                    site:(nullable NSString*)site
                  fields:(NSDictionary<NSString*, NSString*>*)fields
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(NSString* _Nullable key,
                                   NSString* _Nullable revision))reply
    NS_SWIFT_NAME(createLinkedItem(_:site:fields:valid:reply:));
- (void)removeLinkedItem:(NSString*)key
                revision:(NSString*)revision
                 profile:(NSString*)profile
                    site:(nullable NSString*)site
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(BOOL, BOOL conflict))reply
    NS_SWIFT_NAME(removeLinkedItem(_:revision:profile:site:valid:reply:));
- (void)updateLinkedItem:(NSString*)key
                revision:(NSString*)revision
                 profile:(NSString*)profile
                    site:(nullable NSString*)site
                  fields:(NSDictionary<NSString*, NSString*>*)fields
                   valid:(BOOL (^)(void))valid
                   reply:(void (^)(NSString* _Nullable revision))reply
    NS_SWIFT_NAME(updateLinkedItem(_:revision:profile:site:fields:valid:reply:));
- (void)profileItems:(NSString*)profile
           passwords:(BOOL)passwords
               cards:(BOOL)cards
                page:(id<AVPage>)page
            document:(NSString*)document
               reply:(void (^)(NSArray<id<AVProfileLogin>>* _Nullable,
                               BOOL partial))reply
    NS_SWIFT_NAME(profileItems(_:passwords:cards:page:document:reply:));
- (void)
    connectProfileReplicas:(NSString*)profileID
                      host:(NSString*)host
                     store:(WKWebsiteDataStore*)store
                   changed:(void (^)(NSString* engine,
                                     NSString* _Nullable deletedKey))changed
                     reply:(void (^)(NSDictionary<NSString*,
                                                  id<AVProfileCookieReplica>>*))
                               reply
    NS_SWIFT_NAME(connectReplicas(profile:host:store:changed:reply:));
- (void)importExtension:(NSString*)identifier
                  local:(nullable NSURL*)local
                   sync:(nullable NSURL*)sync
               disabled:(BOOL)disabled
                profile:(NSString*)profileID
             completion:(void (^)(NSInteger settings,
                                  NSString* _Nullable error))completion
    NS_SWIFT_NAME(importExtension(_:local:sync:disabled:profile:completion:));
- (void)fetchNetworkRequest:(NSString*)identifier request:(NSURLRequest*)request profile:(NSString*)profileID
                     space:(nullable NSString*)spaceID
                completion:(void (^)(NSData* _Nullable data, NSInteger status, NSDictionary<NSString*, NSString*>* headers, NSURL* _Nullable url, NSString* _Nullable error))completion;
- (void)fetchNetworkRequest:(NSString*)identifier
                    request:(NSURLRequest*)request
                    profile:(NSString*)profileID
                      space:(nullable NSString*)spaceID
             allowRedirects:(BOOL)allowRedirects
                 completion:
                     (void (^)(NSData* _Nullable data,
                               NSInteger status,
                               NSDictionary<NSString*, NSString*>* headers,
                               NSURL* _Nullable url,
                               NSString* _Nullable error))completion;
- (void)cancelNetworkRequest:(NSString*)identifier;
@property(nonatomic, readonly) NSUInteger pageCountForTesting;
@property(nonatomic, readonly) NSUInteger spaceNetworkCapabilities;
- (void)setNetworkSpace:(NSString*)space forPage:(NSString*)identifier NS_SWIFT_NAME(setNetworkSpace(_:forPage:));
- (void)configureNetworks:(NSDictionary<NSString*, id>*)snapshot
               completion:(void (^)(BOOL applied,
                                    NSString* _Nullable error))completion;
- (void)createPage:(NSString*)identifier
           profile:(NSString*)profileID
             space:(NSString*)spaceID
        completion:(void (^)(id<AVPage> _Nullable page,
                             NSString* _Nullable error))completion;
@required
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
@optional
@property(nonatomic, readonly)
    NSDictionary<NSString*, NSNumber*>* filterListStatus;
- (nullable NSDictionary<NSString*, id>*)profilePermissions:(NSString*)profile
    NS_SWIFT_NAME(profilePermissions(_:));
- (BOOL)setProfilePermission:(NSString*)action
                       value:(BOOL)value
                     profile:(NSString*)profile
    NS_SWIFT_NAME(setProfilePermission(_:value:profile:));
- (BOOL)checkFilterLists;
- (void)applyProtection:(BOOL)ads
               trackers:(BOOL)trackers
             exceptions:(NSDictionary<NSString*, NSNumber*>*)exceptions
                  packs:(uint8_t)packs;
- (void)setAutomaticHiding:(BOOL)enabled;
- (nullable id<AVPDFPreview>)previewPDF:(NSData*)data
                                   name:(NSString*)name
                                profile:(NSString*)profile
                                 reveal:(void (^)(void))reveal
                                 failed:(void (^)(void))failed
    NS_SWIFT_NAME(previewPDF(_:name:profile:reveal:failed:));
@property(nonatomic, readonly) BOOL supportsEncryptedProfileStorage;
@property(nonatomic, readonly, nullable) NSURL* profileStorageRoot;
@property(nonatomic, readonly, nullable) NSURL* profileCacheStorageRoot;
- (void)registerEncryptedProfiles:(NSArray<NSString*>*)identifiers;
- (BOOL)openEncryptedProfile:(NSString*)identifier
                  filesystem:(uint64_t)filesystem;
- (void)sealEncryptedProfile:(NSString*)identifier
                  completion:(void (^)(NSString* _Nullable error))completion;
- (BOOL)forgetEncryptedProfile:(NSString*)identifier;
@end

NS_ASSUME_NONNULL_END
