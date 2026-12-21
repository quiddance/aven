#ifndef AVEN_EMBEDDER_AVEN_PDF_H_
#define AVEN_EMBEDDER_AVEN_PDF_H_

#include <string>

namespace content {
class WebContents;
}

bool AvenUsePDFViewer(content::WebContents* contents);
std::string AvenPDFDownloadName(content::WebContents* contents);
void AvenUpdatePDFController(content::WebContents* contents,
                             const std::string& stream,
                             int page,
                             int count,
                             int zoom,
                             bool sidebar,
                             const std::string& title);
void AvenClearPDFController(content::WebContents* contents);

#ifdef __OBJC__
#import "aven_embedder/AvenBridge.h"
class Profile;
id<AVPDFController> AvenPDFControllerFor(content::WebContents* contents);

@interface AVPDFPreviewImpl : NSObject <AVPDFPreview>
@property(nonatomic, readonly) NSString* profileID;
- (instancetype)initWithProfile:(Profile*)profile
                     identifier:(NSString*)identifier
                           data:(NSData*)data
                           name:(NSString*)name
                         reveal:(void (^)(void))reveal
                         failed:(void (^)(void))failed;
@end
#endif

#endif
