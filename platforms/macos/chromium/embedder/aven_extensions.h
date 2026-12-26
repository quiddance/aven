#ifndef AVEN_EMBEDDER_AVEN_EXTENSIONS_H_
#define AVEN_EMBEDDER_AVEN_EXTENSIONS_H_

#import "aven_embedder/AvenBridge.h"

namespace content {
class WebContents;
}

NS_ASSUME_NONNULL_BEGIN
@interface AVExtensions : NSObject
- (instancetype)initWithContents:(content::WebContents*)contents
                         changed:(void (^)(void))changed;
@property(nonatomic, readonly) NSArray<NSDictionary<NSString*, id>*>* actions;
- (BOOL)routePanel:(NSString*)identifier
              page:(id<AVPage>)page
            events:(id<AVEngineEvents>)events
            window:(int)window
        windowOnly:(BOOL)windowOnly
              open:(BOOL)open;
- (void)performAction:(NSString*)identifier
           completion:(void (^)(id<AVExtensionPopup> _Nullable,
                                NSString* _Nullable))completion;
@end
NS_ASSUME_NONNULL_END

#ifdef __cplusplus
class Profile;
void AVImportExtension(Profile* _Nonnull profile,
                       NSString* _Nonnull identifier,
                       NSURL* _Nullable local,
                       NSURL* _Nullable sync,
                       bool disabled,
                       void (^_Nonnull completion)(NSInteger,
                                                   NSString* _Nullable));
#endif

#endif
