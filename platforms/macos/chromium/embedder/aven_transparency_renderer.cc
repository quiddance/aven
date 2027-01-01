#include "aven_embedder/aven_transparency_renderer.h"

#include <optional>
#include <string>
#include <utility>

#include "aven_embedder/aven_transparency.mojom.h"
#include "aven_embedder/lorica_youtube_player.h"
#include "aven_embedder/cosmetic_matches.h"
#include "aven_embedder/cosmetic_renderer.h"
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

namespace {

constexpr char kYouTubePlayerScript[] =
#include "aven_embedder/lorica_youtube_player_script.inc"
    ;

class TransparencyObserver
    : public content::RenderFrameObserver,
      public content::RenderFrameObserverTracker<TransparencyObserver>,
      public aven::mojom::Transparency {
 public:
  explicit TransparencyObserver(content::RenderFrame* frame)
      : RenderFrameObserver(frame),
        content::RenderFrameObserverTracker<TransparencyObserver>(frame) {
    frame->GetAssociatedInterfaceRegistry()
        ->AddInterface<aven::mojom::Transparency>(base::BindRepeating(
            &TransparencyObserver::Bind, base::Unretained(this)));
  }

  void RunAtDocumentStart() {
    Apply();
    if (!std::exchange(filter_next_player_ads_, false) ||
        !render_frame()->IsMainFrame())
      return;
    auto* frame = render_frame()->GetWebFrame();
    if (LoricaIsYouTubePlayerPage(GURL(frame->GetDocument().Url()))) {
      // The player reads these values from its own JavaScript world.
      frame->ExecuteScript(blink::WebScriptSource(
          blink::WebString::FromUtf8(kYouTubePlayerScript)));
    }
  }

 private:
  void Bind(
      mojo::PendingAssociatedReceiver<aven::mojom::Transparency> receiver) {
    receivers_.Add(this, std::move(receiver));
  }

  void SetCosmeticStyle(const std::string& token,
                        const std::string& url,
                        const std::string& css) override {
    cosmetic_.Set(render_frame()->GetWebFrame()->GetDocument(), token, url,
                  css);
  }

  void CountCosmeticMatches(const std::string& token,
                            CountCosmeticMatchesCallback reply) override {
    std::move(reply).Run(
        cosmetic_.Count(render_frame()->GetWebFrame()->GetDocument(), token));
  }

  void SetStyle(const std::string& css, bool for_next_document) override {
    if (for_next_document) {
      next_css_ = css;
    } else {
      css_ = css;
      auto document = render_frame()->GetWebFrame()->GetDocument();
      if (next_css_ && !document.IsNull() &&
          document.DocumentElement().IsNull())
        next_css_ = css;
      Apply();
    }
  }

  void SetPlayerAdFilteringForNextDocument(bool enabled) override {
    filter_next_player_ads_ = enabled;
  }

  void DidCreateDocumentElement() override {
    cosmetic_.Start(render_frame()->GetWebFrame()->GetDocument());
    if (next_css_)
      css_ = std::move(*next_css_);
    next_css_.reset();
  }

  void Apply() {
    if (!render_frame()->IsMainFrame())
      return;
    auto document = render_frame()->GetWebFrame()->GetDocument();
    if (document.IsNull() || document.DocumentElement().IsNull() ||
        !GURL(document.Url()).SchemeIsHTTPOrHTTPS())
      return;
    const auto payload = base::WriteJson(base::Value(css_));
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

  void OnDestruct() override { delete this; }

  std::string css_;
  std::optional<std::string> next_css_;
  lorica::cosmetic::Renderer cosmetic_{lorica::cosmetic::CountMatches};
  bool filter_next_player_ads_ = false;
  mojo::AssociatedReceiverSet<aven::mojom::Transparency> receivers_;
};

}  // namespace

void AvenInstallTransparencyObserver(content::RenderFrame* frame) {
  new TransparencyObserver(frame);
}

void AvenRunTransparencyAtDocumentStart(content::RenderFrame* frame) {
  if (auto* observer = TransparencyObserver::Get(frame))
    observer->RunAtDocumentStart();
}
