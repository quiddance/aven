#ifndef AVEN_DESKTOP_CHROMIUM_READER_ARTICLE_H_
#define AVEN_DESKTOP_CHROMIUM_READER_ARTICLE_H_

#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/strings/utf_string_conversions.h"
#include "base/values.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "components/grit/components_resources.h"
#include "components/web_distiller/core/distiller_options.h"
#include "components/web_distiller/core/extraction_utils.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/page_type.h"
#include "ui/base/resource/resource_bundle.h"

namespace aven {

struct ReaderSnapshot {
  struct Block {
    std::string text;
    bool heading;
  };

  std::string title;
  std::vector<Block> blocks;
};

// Bound the renderer response again before crossing either native UI bridge.
// AvenCore validates the same limits for snapshots from other sources.
inline std::optional<ReaderSnapshot> ParseReaderSnapshot(
    const base::Value& value) {
  const auto* result = value.GetIfDict();
  const auto* title = result ? result->FindString("title") : nullptr;
  const auto* blocks = result ? result->FindList("blocks") : nullptr;
  if (!title || title->size() > 2048 || !blocks || blocks->empty() ||
      blocks->size() > 400)
    return std::nullopt;
  ReaderSnapshot snapshot;
  snapshot.title = *title;
  snapshot.blocks.reserve(blocks->size());
  size_t bytes = 0;
  for (const auto& block : *blocks) {
    const auto* row = block.GetIfDict();
    const auto* text = row ? row->FindString("text") : nullptr;
    if (!text || text->empty() || text->size() > 16000 ||
        (bytes += text->size()) > 640000)
      return std::nullopt;
    snapshot.blocks.push_back(
        {*text, row->FindBool("heading").value_or(false)});
  }
  return snapshot;
}

using ReaderCompletion =
    base::OnceCallback<void(std::optional<ReaderSnapshot>)>;

inline void ExtractReaderArticle(content::WebContents* page,
                                 ReaderCompletion completion) {
  const auto* entry =
      page ? page->GetController().GetLastCommittedEntry() : nullptr;
  auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
  // Chromium 159 CHECKs that the distiller script is present. An incomplete
  // resource pack must only make Reader unavailable.
  if (!entry || entry->GetPageType() != content::PAGE_TYPE_NORMAL || !frame ||
      !frame->IsRenderFrameLive() || page->IsLoading() ||
      !page->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      !ui::ResourceBundle::HasSharedInstance() ||
      !ui::ResourceBundle::GetSharedInstance().HasDataResource(
          IDR_WEB_DISTILLER_JS)) {
    std::move(completion).Run(std::nullopt);
    return;
  }
  const std::string script =
      "(() => { const article = " +
      web_distiller::GetDistillerScript(web_distiller::DistillerOptions{}) +
      R"JS(
    if (!article?.content || article.content.length > 2000000) return null;
    const fragment = document.createElement('template');
    fragment.innerHTML = article.content;
    const blocks = [];
    let remaining = 160000;
    const selector = 'p,h1,h2,h3,h4,h5,h6,li,pre,blockquote';
    for (const node of fragment.content.querySelectorAll(selector)) {
      if (node.querySelector(selector)) continue;
      const text = node.textContent.trim().slice(0, Math.min(remaining, 4000));
      if (!text || (node.tagName === 'H1' && text === article.title)) continue;
      blocks.push({text, heading: /^H[1-6]$/.test(node.tagName)});
      remaining -= text.length;
      if (!remaining || blocks.length >= 400) break;
    }
    if (!blocks.length && article.textContent?.trim()) {
      blocks.push({text: article.textContent.trim().slice(0, 4000), heading: false});
    }
    return {title: article.title?.trim().slice(0, 512) ?? '', blocks};
  })()
  )JS";
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script),
      base::BindOnce(
          [](content::WeakDocumentPtr document, ReaderCompletion done,
             base::Value value) {
            std::move(done).Run(document.AsRenderFrameHostIfValid()
                                    ? ParseReaderSnapshot(value)
                                    : std::nullopt);
          },
          frame->GetWeakDocumentPtr(), std::move(completion)),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_READER_ARTICLE_H_
