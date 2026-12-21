#import "aven_embedder/aven_pdf.h"

#include "base/apple/foundation_util.h"
#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "base/supports_user_data.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/blob_handle.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "extensions/browser/event_router.h"
#include "extensions/browser/extension_event_histogram_value.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/common/constants.h"
#include "pdf/pdf_features.h"
#include "services/network/public/cpp/wrapper_shared_url_loader_factory.h"
#include "storage/browser/blob/blob_url_loader_factory.h"

bool AvenOwnsWebContents(content::WebContents* contents);

namespace {
// This capability belongs to one non-tab WebContents. Neither a URL parameter
// nor a filename supplied by a PDF can confer permission to reveal a file.
const char kPreviewKey = 0;
struct Preview : base::SupportsUserData::Data {
  NSString* name;
  void (^reveal)(void);
};

Preview* GetPreview(content::WebContents* contents) {
  return contents ? static_cast<Preview*>(contents->GetUserData(&kPreviewKey))
                  : nullptr;
}

class PreviewDelegate final : public content::WebContentsDelegate,
                              public content::WebContentsObserver {
 public:
  PreviewDelegate(content::WebContents* contents, void (^failed)(void))
      : WebContentsObserver(contents), failed_(failed) {}

  void CanDownload(const GURL&,
                   const std::string&,
                   base::OnceCallback<void(bool)> callback) override {
    std::move(callback).Run(false);
  }

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (handle->IsInPrimaryMainFrame() &&
        (!handle->HasCommitted() || handle->IsErrorPage())) {
      failed_();
    }
  }

 private:
  void (^failed_)(void);
};

bool HasViewer(Profile* profile) {
  return extensions::ExtensionRegistry::Get(profile)
      ->enabled_extensions()
      .Contains(extension_misc::kPdfExtensionId);
}
}  // namespace

bool AvenUsePDFViewer(content::WebContents* contents) {
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  return (GetPreview(contents) ||
          (AvenOwnsWebContents(contents) &&
           !profile->GetPrefs()->GetBoolean(
               prefs::kPluginsAlwaysOpenPdfExternally))) &&
         HasViewer(profile);
}

std::string AvenPDFDownloadName(content::WebContents* contents) {
  auto* preview = GetPreview(contents);
  return preview ? base::SysNSStringToUTF8(preview->name) : std::string();
}

@interface AVPDFControllerImpl : NSObject <AVPDFController> {
 @public
  base::WeakPtr<content::WebContents> contents;
  std::string stream;
}
@property(nonatomic) NSInteger pageNumber;
@property(nonatomic) NSInteger pageCount;
@property(nonatomic) NSInteger zoomPercent;
@property(nonatomic) BOOL showsSidebar;
@property(nonatomic) NSString* documentName;
@end

@implementation AVPDFControllerImpl
@synthesize pageNumber = _pageNumber;
@synthesize pageCount = _pageCount;
@synthesize zoomPercent = _zoomPercent;
@synthesize showsSidebar = _showsSidebar;
@synthesize documentName = _documentName;

- (void)sendCommand:(NSString*)command value:(NSInteger)value {
  if (!contents || stream.empty())
    return;
  if ([command isEqual:@"reveal"]) {
    if (auto* preview = GetPreview(contents.get()))
      preview->reveal();
    return;
  }
  if ([command isEqual:@"print"]) {
    if (Profile::FromBrowserContext(contents->GetBrowserContext())
            ->GetPrefs()
            ->GetBoolean(prefs::kPrintingEnabled) &&
        !contents->IsCrashed() &&
        !contents->GetNativeView().GetNativeNSView().window.attachedSheet)
      printing::StartBasicPrint(contents.get());
    return;
  }

  // The component extension receives events for the entire profile. Its
  // listener filters by the unique, browser-issued stream URL before acting.
  const bool save = [command isEqual:@"download"];
  if (save && GetPreview(contents.get()))
    return;
  auto* context = contents->GetBrowserContext();
  auto args = base::MakeRefCounted<extensions::EventArgs>();
  args->data.Append(stream);
  if (!save) {
    args->data.Append("");
    args->data.Append(base::SysNSStringToUTF8(command));
    args->data.Append(static_cast<int>(value));
  }
  auto event = std::make_unique<extensions::Event>(
      save ? extensions::events::PDF_VIEWER_PRIVATE_ON_SAVE
           : extensions::events::PDF_VIEWER_PRIVATE_ON_SHOULD_UPDATE_VIEWPORT,
      save ? "pdfViewerPrivate.onSave"
           : "pdfViewerPrivate.onShouldUpdateViewport",
      std::move(args), context);
  if (save)
    event->user_gesture = extensions::EventRouter::UserGestureState::kEnabled;
  extensions::EventRouter::Get(context)->DispatchEventToExtension(
      extension_misc::kPdfExtensionId, std::move(event));
}
@end

namespace {
const char kControlsKey = 0;
struct Controls : base::SupportsUserData::Data {
  AVPDFControllerImpl* controller = [[AVPDFControllerImpl alloc] init];
};

AVPDFControllerImpl* Controller(content::WebContents* contents) {
  if (!contents)
    return nil;
  auto* controls = static_cast<Controls*>(contents->GetUserData(&kControlsKey));
  if (!controls) {
    auto data = std::make_unique<Controls>();
    controls = data.get();
    controls->controller->contents = contents->GetWeakPtr();
    controls->controller.documentName = @"";
    contents->SetUserData(&kControlsKey, std::move(data));
  }
  return controls->controller;
}
}  // namespace

id<AVPDFController> AvenPDFControllerFor(content::WebContents* contents) {
  return Controller(contents);
}

void AvenUpdatePDFController(content::WebContents* contents,
                             const std::string& stream,
                             int page,
                             int count,
                             int zoom,
                             bool sidebar,
                             const std::string& title) {
  AVPDFControllerImpl* controller = Controller(contents);
  controller->stream = stream;
  controller.pageNumber = page;
  controller.pageCount = count;
  controller.zoomPercent = zoom;
  controller.showsSidebar = sidebar;
  controller.documentName = base::SysUTF8ToNSString(title);
  [NSNotificationCenter.defaultCenter
      postNotificationName:@"AvenPDFStateChanged"
                    object:controller];
}

void AvenClearPDFController(content::WebContents* contents) {
  if (contents->GetUserData(&kControlsKey) && Controller(contents).pageCount)
    AvenUpdatePDFController(contents, "", 0, 0, 0, false, "");
}

@implementation AVPDFPreviewImpl {
  std::unique_ptr<content::WebContents> _contents;
  std::unique_ptr<PreviewDelegate> _delegate;
  NSView* _nativeView;
}
@synthesize profileID = _profileID;
@synthesize nativeView = _nativeView;

- (instancetype)initWithProfile:(Profile*)profile
                     identifier:(NSString*)identifier
                           data:(NSData*)data
                           name:(NSString*)name
                         reveal:(void (^)(void))reveal
                         failed:(void (^)(void))failed {
  if (!(self = [super init]) || !HasViewer(profile) ||
      !chrome_pdf::features::IsOopifPdfEnabled())
    return nil;
  _profileID = [identifier copy];
  _contents =
      content::WebContents::Create(content::WebContents::CreateParams(profile));
  auto preview = std::make_unique<Preview>();
  preview->name = [name copy];
  preview->reveal = [reveal copy];
  _contents->SetUserData(&kPreviewKey, std::move(preview));
  _delegate = std::make_unique<PreviewDelegate>(_contents.get(), failed);
  _contents->SetDelegate(_delegate.get());
  extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(
      _contents.get());
  zoom::ZoomController::CreateForWebContents(_contents.get())
      ->SetShowsNotificationBubble(false);
  printing::InitializePrintingForWebContents(_contents.get());
  _nativeView = _contents->GetNativeView().GetNativeNSView();

  // Keep the snapshot alive through the IO-thread copy. The one-URL loader
  // gives PDFium the verified bytes without granting access to file:// URLs.
  auto weak = _contents->GetWeakPtr();
  profile->CreateMemoryBackedBlob(
      base::apple::NSDataToSpan(data), "application/pdf",
      base::BindOnce(^(std::unique_ptr<content::BlobHandle> blob) {
        (void)data;
        if (!weak)
          return;
        if (!blob) {
          failed();
          return;
        }
        GURL url("blob:null/" + blob->GetUUID());
        mojo::PendingRemote<network::mojom::URLLoaderFactory> factory;
        storage::BlobURLLoaderFactory::Create(
            blob->PassBlob(), url, factory.InitWithNewPipeAndPassReceiver());
        content::NavigationController::LoadURLParams params(url);
        params.blob_url_loader_factory =
            base::MakeRefCounted<network::WrapperSharedURLLoaderFactory>(
                std::move(factory));
        weak->GetController().LoadURLWithParams(params);
      }));
  return self;
}

- (id<AVPDFController>)pdfController {
  return AvenPDFControllerFor(_contents.get());
}

- (void)close {
  if (!_contents)
    return;
  [_nativeView removeFromSuperview];
  _contents->SetDelegate(nullptr);
  _delegate.reset();
  _contents.reset();
  _nativeView = nil;
}
- (void)dealloc {
  [self close];
}
@end
