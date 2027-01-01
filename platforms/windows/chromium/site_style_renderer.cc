#include "aven_desktop/site_style_renderer.h"

#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "aven_desktop/site_style.mojom.h"
#include "aven_desktop/lorica_youtube_player.h"
#include "aven_desktop/site_tint.h"
#include "aven_desktop/cosmetic_renderer.h"
#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/values.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/renderer/render_frame.h"
#include "content/public/renderer/render_frame_observer.h"
#include "content/public/renderer/render_frame_observer_tracker.h"
#include "mojo/public/cpp/bindings/associated_receiver_set.h"
#include "third_party/blink/public/common/associated_interfaces/associated_interface_registry.h"
#include "third_party/blink/public/web/web_document.h"
#include "third_party/blink/public/web/web_element.h"
#include "third_party/blink/public/web/web_local_frame.h"
#include "third_party/blink/public/web/web_script_source.h"
#include "url/gurl.h"

namespace aven {
namespace {

constexpr char kYouTubePlayerScript[] =
#include "aven_desktop/lorica_youtube_player_script.inc"
    ;

class SiteStyleObserver final
    : public content::RenderFrameObserver,
      public content::RenderFrameObserverTracker<SiteStyleObserver>,
      public windows::mojom::SiteStyle {
 public:
  explicit SiteStyleObserver(content::RenderFrame* frame)
      : RenderFrameObserver(frame),
        content::RenderFrameObserverTracker<SiteStyleObserver>(frame) {
    frame->GetAssociatedInterfaceRegistry()
        ->AddInterface<windows::mojom::SiteStyle>(base::BindRepeating(
            &SiteStyleObserver::Bind, base::Unretained(this)));
  }

  void RunAtDocumentStart() {
    Apply();
    if (!std::exchange(filter_next_player_ads_, false) || !render_frame()->IsMainFrame())
      return;
    auto* frame = render_frame()->GetWebFrame();
    if (LoricaIsYouTubePlayerPage(GURL(frame->GetDocument().Url())))
      frame->ExecuteScript(blink::WebScriptSource(blink::WebString::FromUtf8(kYouTubePlayerScript)));
  }

  void Apply() {
    if (!render_frame()->IsMainFrame())
      return;
    auto document = render_frame()->GetWebFrame()->GetDocument();
    if (document.IsNull() || document.DocumentElement().IsNull() ||
        !GURL(document.Url()).SchemeIsHTTPOrHTTPS())
      return;
    std::string_view css(css_);
    document.SetAvenSiteTint(aven::TakeSiteTint(css));
    const auto payload = base::WriteJson(base::Value(css));
    if (!payload)
      return;
    // Adopted author sheets preserve normal and !important custom CSS priority.
    const std::string script = "(() => { const css = " + *payload + R"js(;
      const previous = globalThis.avenTransparencySheet;
      if (previous && globalThis.avenTransparencyCSS === css &&
          document.adoptedStyleSheets.includes(previous)) return;
      if (previous) {
        document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== previous);
      }
      globalThis.avenTransparencySheet = null;
      globalThis.avenTransparencyCSS = css;
      if (!css) return;
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(css);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      globalThis.avenTransparencySheet = sheet;
    })())js";
    render_frame()->GetWebFrame()->ExecuteScriptInIsolatedWorld(
        content::ISOLATED_WORLD_ID_CONTENT_END + 9,
        blink::WebScriptSource(blink::WebString::FromUtf8(script)),
        blink::BackForwardCacheAware::kAllow);
  }

 private:
  void Bind(
      mojo::PendingAssociatedReceiver<windows::mojom::SiteStyle> receiver) {
    receivers_.Add(this, std::move(receiver));
  }
  void SetCosmeticStyle(const std::string& token,
                        const std::string& url,
                        const std::string& css) override {
    cosmetic_.Set(render_frame()->GetWebFrame()->GetDocument(), token, url,
                  css);
  }

  void SetStyle(const std::string& css, bool for_next_document) override {
    if (for_next_document) {
      next_css_ = css;
      return;
    }
    // A current-document update also retires any aborted commit.
    next_css_.reset();
    css_ = css;
    Apply();
  }
  void SetPlayerAdFilteringForNextDocument(bool enabled) override {
    filter_next_player_ads_ = enabled;
  }
  void DidCreateDocumentElement() override {
    cosmetic_.Start(render_frame()->GetWebFrame()->GetDocument());
  }
  void DidCreateNewDocument() override {
    // Consume the queued sheet before a post-commit update can arrive.
    // The root element may still be waiting for streamed HTML.
    // A new document never inherits another site's sheet without its own
    // associated navigation-commit message from the browser.
    css_ = std::move(next_css_).value_or("");
    next_css_.reset();
  }
  void OnDestruct() override { delete this; }

  lorica::cosmetic::Renderer cosmetic_;
  bool filter_next_player_ads_ = false;
  std::string css_;
  std::optional<std::string> next_css_;
  mojo::AssociatedReceiverSet<windows::mojom::SiteStyle> receivers_;
};

}  // namespace

void InstallSiteStyleObserver(content::RenderFrame* frame) {
  new SiteStyleObserver(frame);
}

void ApplySiteStyleAtDocumentStart(content::RenderFrame* frame) {
  if (auto* observer = SiteStyleObserver::Get(frame))
    observer->RunAtDocumentStart();
}

}  // namespace aven
