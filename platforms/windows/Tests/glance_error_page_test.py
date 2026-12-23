"""Exercise error visibility independently of promotion with the native methods."""

from __future__ import annotations

import re
import subprocess
import tempfile
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]


def main() -> None:
    window = (WINDOWS / "chromium/window.cc").read_text()
    private = (WINDOWS / "chromium/pinned_private_quick_view.h").read_text()
    glance = (WINDOWS / "WinUI/GlanceWindow.h").read_text()
    controller = "WindowsWindow::PinnedGlanceController::"

    def method(name: str) -> str:
        start = window.index(controller + name + "(")
        return window[start + len(controller) : window.index("\n}", start) + 2]

    # Compile the real error-document checks, ready gates and relevant parts
    # of Refresh. The viewport and the promotion button use separate flags.
    refresh = method("Refresh")
    status = refresh[refresh.index("const auto* frame = page->") : refresh.index("const auto location_key")]
    if "const bool show_loading_page" not in status:
        status = "const bool show_loading_page=false;\n" + status
    promotion = refresh[refresh.index("const bool live =") : refresh.index("const auto security =")]
    presentation = re.search(r"AVEN_PAGE_SECURITY_DANGEROUS,\s*(.*?),\s*live && page->", refresh, re.S)
    assert presentation and "show_error_page" in presentation[1]
    assert "ready = display->page_ready;" in glance and "promote = display->can_promote;" in glance
    assert "state_.ready && !state_.busy" in glance
    assert "ReadyDocument()" in method("PublishReady") and "ErrorDocument()" not in method("PublishReady")
    assert "ErrorDocument()" in method("FocusPage")
    assert "ReadyForPromotion(page_.get())" in private and "ReadyForPromotion(page)" in private
    assert "PinnedQuickViewStatus(" in window
    methods = ["std::optional<Document> " + method(name) for name in ("ErrorDocument", "ReadyDocument")]
    if controller + "PresentableDocument(" in window:
        methods.append("std::optional<Document> " + method("PresentableDocument"))
    methods.append("static bool " + method("SameDocument"))
    methods.append("bool " + method("MatchesDocument"))
    quick = private[private.index("inline std::u16string PinnedQuickViewStatus") : private.index("// The motion type")]
    ready = private[private.index("  static bool ReadyForPromotion") : private.index("  void Refresh()")]
    peers = r"""
#include <cassert>
#include <memory>
#include <optional>
#include <string>
namespace base { std::u16string UTF16ToWide(std::u16string value){return value;} }
struct URL {
  int id=1;
  bool SchemeIsHTTPOrHTTPS()const{return id>0;}
  bool operator==(const URL&)const=default;
};
struct Frame {
  bool failed=true, live=true, active=true;
  int generation=1;
  bool IsErrorDocument()const{return failed;}
  bool IsActive()const{return active;}
  bool IsRenderFrameLive()const{return live;}
  struct Document {
    Frame* frame;
    int generation;
    Frame* AsRenderFrameHostIfValid()const{return generation==frame->generation?frame:nullptr;}
  };
  Document GetWeakDocumentPtr(){return {this,generation};}
};
namespace content {
struct WebContents : std::enable_shared_from_this<WebContents> {
  Frame frame;
  URL url,entry;
  bool retained_initial=false;
  bool pending=false, reload=false, crashed=false, loading=false, view=true, committed=true, loaded=true;
  int navigation=1;
  auto GetWeakPtr(){return shared_from_this();}
  Frame* GetPrimaryMainFrame(){return &frame;}
  bool IsCrashed()const{return crashed;}
  bool IsLoading()const{return loading;}
  bool GetRenderWidgetHostView()const{return view;}
  bool IsDocumentOnLoadCompletedInPrimaryMainFrame()const{return loaded;}
  auto& GetController(){return *this;}
  auto* GetLastCommittedEntry(){return committed?this:nullptr;}
  const auto& GetLastCommittedURL()const{return url;}
  const auto& GetURL()const{return entry;}
  int GetUniqueID()const{return navigation;}
  bool GetPendingEntry()const{return pending;}
  bool NeedsReload()const{return reload;}
  int GetTitle()const{return 1;}
};
}
// The eligibility matrix is covered in page_loading_badge_test.py.
struct Desktop {
  enum class ReloadAction { kUnavailable, kRetryInitial };
  static ReloadAction PageReloadAction(content::WebContents* page){
    return page->retained_initial ? ReloadAction::kRetryInitial : ReloadAction::kUnavailable;
  }
};
namespace security_interstitials {
struct SecurityInterstitialTabHelper {
  static inline bool blocked=false;
  static auto* FromWebContents(content::WebContents*){static SecurityInterstitialTabHelper helper;return &helper;}
  bool HasPendingOrActiveInterstitial()const{return blocked;}
};
}
QUICK
READY
struct Owner {
  using Page=content::WebContents;
  struct Document{std::shared_ptr<Page> page;Frame::Document document;URL url;int title,navigation;};
  enum class Phase{kLive,kCommitted,kClosing};
  Phase phase_=Phase::kLive;
  bool current=true,accessible=true,access_parked_=false,prompt_=false,dialog_=false,published_ready_=false;
  bool closed=false,allowed=true,attached=true;
  std::u16string error_;
  std::shared_ptr<Page> page_=std::make_shared<Page>(),adopted_page_;
  Owner *widget_=this,*web_=this,*session_=this;
  Owner& permits=*this;
  bool Run(URL)const{return allowed;}
  bool IsClosed()const{return closed;}
  bool Current(bool=false)const{return current;}
  bool Preview()const{return false;}
  bool AccessAllowed()const{return accessible;}
  void UpdateAccess(){}
  Page* web_contents(){return attached?page_.get():nullptr;}
  METHODS
  bool painted=false,can_promote=false;
  std::u16string message;
  void Paint(){
    auto* page=page_.get();
    const auto url=page->GetLastCommittedURL();
    STATUS
    PROMOTION
    painted=PRESENTATION;
    can_promote=promotable;
    message=status;
  }
};
int main(){
  Owner owner;
  auto& page=*owner.page_;
  const auto document=owner.ErrorDocument();
  assert(document && !owner.ReadyDocument() && !owner.MatchesDocument(*document));
  owner.Paint();
  assert(owner.painted && !owner.can_promote && owner.message.empty());
  assert(!ReadyForPromotion(&page) && PinnedQuickViewStatus(&page,{},true).empty());
  assert(!PinnedQuickViewStatus(&page,{},false).empty());
  assert(PinnedQuickViewStatus(&page,u"busy",false)==u"busy");
  page.loading=true;
  owner.Paint();
  assert(owner.painted && !owner.can_promote && owner.message.empty());
  page.loading=false;
  ++page.frame.generation;
  assert(!owner.SameDocument(owner.ErrorDocument(),*document));
  owner.published_ready_=true; // An old publication cannot enable a failed page.
  owner.Paint();
  assert(owner.painted && !owner.can_promote);
  for(int i=0;i<20;++i){
    Owner other;
    auto& stale=*other.page_;
    using security_interstitials::SecurityInterstitialTabHelper;
    switch(i){
      case 0:other.current=false;break;
      case 1:other.accessible=false;break;
      case 2:other.access_parked_=true;break;
      case 3:other.phase_=Owner::Phase::kClosing;break;
      case 4:other.allowed=false;break;
      case 5:other.prompt_=true;break;
      case 6:other.dialog_=true;break;
      case 7:other.closed=true;break;
      case 8:other.attached=false;break;
      case 9:stale.crashed=true;break;
      case 10:stale.frame.live=false;break;
      case 11:stale.frame.active=false;break;
      case 12:stale.pending=true;break;
      case 13:stale.reload=true;break;
      case 14:stale.view=false;break;
      case 15:stale.url.id=stale.entry.id=0;break;
      case 16:stale.entry.id=2;break;
      case 17:stale.committed=false;break;
      case 18:SecurityInterstitialTabHelper::blocked=true;break;
      case 19:other.web_=nullptr;break;
    }
    assert(!other.ErrorDocument());
    other.Paint();
    assert(!other.painted && !other.can_promote);
    if(i>=7)assert(!other.message.empty());
    if(i==9 || i==10 || i==14)assert(!PinnedQuickViewStatus(&stale,{},true).empty());
    SecurityInterstitialTabHelper::blocked=false;
  }
  page.frame.failed=false;
  Owner stopped;
  stopped.page_->frame.failed=false;
  stopped.page_->retained_initial=true;
  stopped.page_->pending=true;
  stopped.Paint();
  assert(!stopped.painted && !stopped.can_promote && stopped.message==u"No page loaded.");
  assert(!owner.ErrorDocument() && owner.ReadyDocument() && ReadyForPromotion(&page));
  owner.Paint();
  assert(owner.painted && owner.can_promote && owner.message.empty());
}
"""
    source = (
        peers.replace("QUICK", quick)
        .replace("READY", ready)
        .replace("METHODS", "\n".join(methods))
        .replace("STATUS", status)
        .replace("PROMOTION", promotion)
        .replace("PRESENTATION", presentation[1])
    )
    with tempfile.TemporaryDirectory(prefix="aven-glance-error-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++23", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Glance and Quick View error visibility, fallback, 20 refusals and promotion checks passed")


if __name__ == "__main__":
    main()
