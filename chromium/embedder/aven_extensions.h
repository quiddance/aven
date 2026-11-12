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
- (void)performAction:(NSString*)identifier
           completion:(void (^)(id<AVExtensionPopup> _Nullable,
                                NSString* _Nullable))completion;
@end
NS_ASSUME_NONNULL_END

#endif
