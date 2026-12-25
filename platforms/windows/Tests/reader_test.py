"""Exercise Aven's Reader code on the host with inert Chromium, HWND and DOM peers."""

import subprocess
import unittest
from pathlib import Path

import links_settings_test
from glance_links_test import method

ROOT = Path(__file__).resolve().parents[3]
ARTICLE = (ROOT / "platforms/desktop/chromium/reader_article.h").read_text()


class ReaderTests(unittest.TestCase):
    def test_overlay_dismissal_keeps_focus_off_the_covered_page(self):
        native = ROOT / "platforms/windows/chromium"
        page = (native / "pinned_private_page.h").read_text()
        window = (native / "window.cc").read_text()
        reader = (native / "reader_native.h").read_text()
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
using HWND = int;
int GetFocus(){return 1;}
bool GetCapture(){return false;}
bool IsChild(int,int){return false;}
namespace views {int HWNDForWidget(void*){return 2;}}
namespace base {template<class T> using WeakPtr=std::shared_ptr<T>;}
namespace content {
struct WebContents;
struct WeakDocumentPtr {
  WebContents* frame;
  WebContents* AsRenderFrameHostIfValid()const{return frame;}
};
struct WebContents {
  int focus=0;
  bool IsCrashed(){return false;}
  bool IsBeingDestroyed(){return false;}
  WebContents* GetPrimaryMainFrame(){return this;}
  WebContents& GetController(){return *this;}
  bool GetPendingEntry(){return false;}
  WeakDocumentPtr GetWeakDocumentPtr(){return {this};}
  void Focus(){++focus;}
};
}
using Page=content::WebContents;
struct PinnedPrivatePage {
  struct Widget {
    bool IsVisible(){return true;}
    bool HasFocus(){return true;}
    void RequestFocus(){assert(false);}
  };
  std::shared_ptr<Widget> widget_=std::make_shared<Widget>(), web_=widget_;
  std::shared_ptr<Page> page_=std::make_shared<Page>();
  std::optional<int> find_;
  struct {bool GetWeakPtr(){return true;}} weak_;
  struct Find {void hide(int,int){}} find;
  Find* find_api_=&find;
  struct Coverage {
    std::function<bool(Page*)> check;
    explicit operator bool()const{return !!check;}
    bool Run(Page* source)const{return check(source);}
  } reader_covers_;
  int key_=1, page_presentation_context_=0, queued=0;
  bool tabs_=true, command_open_=false;
  bool CanAcceptTabInput(){return true;}
  bool CanAcceptInput(){return true;}
  bool IsOwnWindowClass(int,const wchar_t*){return false;}
  bool IsPrivateRowSite(int){return true;}
  bool PrivateRowCanTransferFocus(){return true;}
  bool CapturePageFocus(int,Page&,content::WeakDocumentPtr,std::nullopt_t){return true;}
  void PostPageFocus(){++queued;}
  Page* CurrentPage(){return page_.get();}
  bool DismissFind(bool);
  PRIVATE_FOCUS
};
DISMISS_FIND
using PrivateWindowKey=int;
struct PinnedPageActionTarget {std::shared_ptr<Page> page; content::WeakDocumentPtr document;};
using PinnedRendererFocusTarget=int;
struct WindowsWindow {
  PinnedPrivatePage child;
  PinnedPrivatePage* private_page_=&child;
  int private_key_=1;
  std::shared_ptr<Page> regular=std::make_shared<Page>();
  struct Reader {PinnedPageActionTarget source; int owner; bool showing=true;};
  Reader ordinary{{regular,{regular.get()}},0}, priv{{child.page_,{child.page_.get()}},1};
  Reader *reader_=&ordinary,*private_reader_=&priv;
  bool split_layout_=false;
  Page* active(){return regular.get();}
  bool IsRegularChild(){return false;}
  void DismissFind(bool focus){if(focus)regular->Focus();}
  void FocusPinnedSplitAfterCommand(){regular->Focus();}
  void QueuePinnedPageFocus(Page& p,std::optional<int>,std::nullopt_t,std::nullopt_t,bool,bool){p.Focus();}
  std::optional<PinnedPageActionTarget> CurrentPrivatePageActionTarget(){return priv.source;}
  static bool SamePinnedPageActionTarget(const PinnedPageActionTarget& a,const PinnedPageActionTarget& b){
    return a.page==b.page && a.document.frame==b.document.frame;
  }
  NATIVE_FOCUS
};
using Context=WindowsWindow;
template<class T>T* CallbackWindow(void* context){return static_cast<T*>(context);}
int main(){
  WindowsWindow owner;
  auto& child=owner.child;
  child.reader_covers_.check=[&](Page* page){return owner.ReaderCoversPage(page,true);};
  const auto dismiss=REGULAR_DISMISS;
  for(bool showing:{true,false}){
    owner.ordinary.showing=owner.priv.showing=showing;
    child.find_=1;
    assert(child.DismissFind(true) && !child.find_);
    owner.RestorePrivatePageActionFocus(owner.private_key_,owner.priv.source);
    assert(child.page_->focus==(showing?0:2) && child.queued==(showing?0:2));
    dismiss(&owner);
    for(bool split:{false,true}){
      owner.split_layout_=split;
      owner.RestorePageToolFocus(owner.ordinary.source,std::nullopt);
    }
    assert(owner.regular->focus==(showing?0:3));
  }
}
"""
        private_focus = "\n".join(
            method(page, signature)
            for signature in (
                "bool ReaderCoversPage(",
                "void FocusAfterRecentTabs(",
                "void Focus()",
                "void QueuePrivateRowFocus(",
            )
        )
        native_focus = "\n".join(
            [
                method(reader, "bool ReaderCoversPage("),
                method(window, "void RestorePrivatePageActionFocus("),
                method(window, "void RestorePageToolFocus("),
            ]
        )
        callback = method(window[window.index(".dismiss_find =") :], "[](void* self)")
        fixture = fixture.replace("PRIVATE_FOCUS", private_focus).replace("NATIVE_FOCUS", native_focus)
        fixture = fixture.replace("DISMISS_FIND", method(page, "inline bool PinnedPrivatePage::DismissFind("))
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("REGULAR_DISMISS", callback))

    def test_article_and_document_ownership(self):
        bridge = (ROOT / "platforms/windows/chromium/page_actions_bridge.h").read_text()
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        headers = {
            "article.h": "".join(line for line in ARTICLE.splitlines(True) if not line.startswith('#include "')),
            "reader_focus.h": links_settings_test.method(native, "  void RestorePinnedPageFocus("),
            "reader_panel.h": method(native, "void TogglePanelReader("),
            "reader_bridge.h": bridge[
                bridge.index("struct ReaderBlockDisplay") : bridge.index("struct PageActionDisplay")
            ],
        }
        links_settings_test.LinksSettingsTests.compile_run(self, Path(__file__).with_suffix(".cc").read_text(), headers)

    def test_distilled_markup_is_bounded_plain_text(self):
        script = ARTICLE.split('R"JS(', 1)[1].split(')JS"', 1)[0]
        fixture = """
const assert = require('node:assert/strict');
const node = (tagName, textContent, nested = false) => ({tagName, textContent, querySelector: () => nested});
const read = (nodes, source = {}) => {
  const document = {createElement(tag) {
    assert.equal(tag, 'template');
    return {content: {querySelectorAll: () => nodes}};
  }};
  return (() => { const article = {title: 'News', content: '<article/>', ...source};
  ARTICLE
};
assert.deepEqual(read([node('H1','News'), node('P',' '), node('LI','parent',true), node('H2','Title'),
                       node('P','  text  ')]), {title:'News', blocks:[{text:'Title', heading:true},
                                                                    {text:'text', heading:false}]});
assert.equal(read([], {content:'x'.repeat(2000001)}), null);
assert.equal(read([], {textContent:'  words  '}).blocks[0].text, 'words');
assert.equal(read([], {title:'x'.repeat(2000)}).title.length, 512);
assert.equal(read(Array(500).fill(node('P','row'))).blocks.length, 400);
const large = read(Array(41).fill(node('P','x'.repeat(4096)))).blocks;
assert.equal(large.length, 40);
assert.equal(large[0].text.length, 4000);
"""
        subprocess.run(["node", "-"], input=fixture.replace("ARTICLE", script), text=True, check=True)


if __name__ == "__main__":
    unittest.main()
