"""Exercise the actual private owner adoption methods with controlled peers.

This verifies refusal/custody and ordering, not Chromium or Windows rendering.
"""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "platforms/windows/chromium/pinned_private_tab_pages.h"
CONTROLLER = ROOT / "platforms/windows/chromium/pinned_private_quick_view.h"


def method(source: str, name: str, following: str) -> str:
    start = source.index(f"inline bool PinnedPrivateTabPages::{name}(")
    end = source.index(f"inline bool PinnedPrivateTabPages::{following}(", start)
    return source[start:end].replace("inline bool ", "bool ", 1)


def main() -> None:
    source = SOURCE.read_text()
    bodies = "\n".join(
        method(source, name, following)
        for name, following in (
            ("StageAuxiliary", "RollbackAuxiliary"),
            ("RollbackAuxiliary", "CommitAuxiliary"),
            ("CommitAuxiliary", "Select"),
            ("RequestWindowClose", "BeginClose"),
        )
    )
    controller = CONTROLLER.read_text()
    promotion = controller[controller.index("  void Promote() {") : controller.index("  void Validate() {")]
    assert promotion.index("owner->StageHoverPage") < promotion.index("callbacks_.action.Run(5")
    assert promotion.index("callbacks_.action.Run(5") < promotion.index("adopting_page_ = live")
    assert "owner->RollbackHoverPage" in promotion
    assert "web_->SetWebContents(page_.get())" in promotion
    assert "widget_->LayoutRootViewIfNecessary()" in promotion
    assert "page_->GetController().LoadURL" not in promotion
    # Retire invalidates the observer's weak pointers before restoring focus.
    close = controller[controller.index("  void CloseContents(") : controller.index("  bool HandleKeyboardEvent(")]
    before, after = close.split("self->Retire(false);")
    assert "const auto owner_getter = self->callbacks_.owner;" in before
    assert "self->" not in after
    assert "owner_getter.Run()" in after
    page_source = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    affinity_start = page_source.index("  bool OwnsHoverSource(")
    affinity_body = page_source.index("{", affinity_start)
    depth = 1
    affinity_end = affinity_body + 1
    while depth:
        depth += (page_source[affinity_end] == "{") - (page_source[affinity_end] == "}")
        affinity_end += 1
    affinity = page_source[affinity_start:affinity_end]
    failure_start = page_source.index("  void ShowHoverPublicationFailure()")
    failure_end = page_source.index("  void SetHoverCloseHandler", failure_start)
    failure_method = page_source[failure_start:failure_end]

    validate = controller[controller.index("  void Validate() {") : controller.index(" private:")]
    failure = controller[controller.index("  void FinishPromotion() {") : controller.index("  bool OwnsPreview()")]
    failed_publication = failure[failure.index("    if (!committed)") : failure.index("    const auto selected")]
    assert failed_publication.index("Retire(false)") < failed_publication.index("ShowHoverPublicationFailure")
    assert "action.Run(5" not in failed_publication
    check_close = source[
        source.index("inline void PinnedPrivateTabPages::CheckNextClose(") : source.index(
            "inline void PinnedPrivateTabPages::",
            source.index("inline void PinnedPrivateTabPages::CheckNextClose(") + 1,
        )
    ]
    assert "target.page->NeedToFireBeforeUnloadOrUnloadEvents()" in check_close
    assert "target.page->DispatchBeforeUnload(false)" in check_close
    assert "document_ =" not in validate
    assert "source_retirement_requested_" in validate
    prefix = r"""
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>
#include <utility>
struct GURL {};
namespace base {
struct Uuid { int value; bool is_valid() const { return value > 0; }
  auto operator<=>(const Uuid&) const = default; };
template<class T> struct WeakPtr { T* value = nullptr; T* get() const { return value; }
  T* operator->() const { return value; } operator bool() const { return value; } };
template<class T> using RepeatingCallback = std::function<T>;
template<class F, class... A> auto BindRepeating(F f, A... a) {
  return [=](const GURL& url) { return f(a..., url); };
}
}
namespace content {
struct WebContentsDelegate {};
struct RenderFrameHost {};
struct WeakDocumentPtr {
  RenderFrameHost* frame = nullptr;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame; }
};
struct WebContents {
  int identity;
  void* profile;
  WebContentsDelegate* delegate;
  bool destroyed = false, can_rebind = true;
  RenderFrameHost* frame = nullptr;
  RenderFrameHost* GetPrimaryMainFrame() const { return frame; }
  WebContentsDelegate* GetDelegate() const { return delegate; }
  void* GetBrowserContext() const { return profile; }
  bool IsBeingDestroyed() const { return destroyed; }
  base::WeakPtr<WebContents> GetWeakPtr() { return {this}; }
};
}
bool RebindPinnedPrivatePageForAdoption(content::WebContents& page,
    content::WebContentsDelegate* expected, content::WebContentsDelegate* destination,
    base::RepeatingCallback<bool(const GURL&)>) {
  if (!page.can_rebind || page.delegate != expected || !destination) return false;
  page.delegate = destination;
  return true;
}
struct Profile {};
struct View {
  content::WebContents* page = nullptr;
  bool refuse_target = false;
  content::WebContents* web_contents() const { return page; }
  void SetWebContents(content::WebContents* value) {
    if (refuse_target && value && value->identity == 2) return;
    page = value;
  }
};
struct PrivateWindowKey { int value; auto operator<=>(const PrivateWindowKey&) const = default; };
struct PinnedPrivateTabPages {
  PrivateWindowKey key_{1};
  bool close_ = false;
  std::vector<base::Uuid> close_targets;
  bool BeginClose(bool whole, std::vector<base::Uuid> ids) {
    assert(whole); close_targets = std::move(ids); return true;
  }
  bool RequestWindowClose(PrivateWindowKey);
  struct Tab {
    base::Uuid id;
    std::unique_ptr<content::WebContents> page;
    Tab(base::WeakPtr<PinnedPrivateTabPages>, base::Uuid id,
        std::unique_ptr<content::WebContents> page):id(id),page(std::move(page)) {}
    std::unique_ptr<content::WebContents> TakePage() { return std::move(page); }
  };
  struct Factory { PinnedPrivateTabPages* owner; auto GetWeakPtr() { return base::WeakPtr{owner}; } };
  Profile* profile_;
  content::WebContentsDelegate* delegate_;
  View* view_;
  PinnedPrivateTabPages(Profile* profile, content::WebContentsDelegate* delegate, View* view)
      : profile_(profile), delegate_(delegate), view_(view) {}
  Factory weak_{this};
  std::map<base::Uuid, std::unique_ptr<Tab>> pages_;
  std::optional<base::Uuid> selected_{base::Uuid{1}};
  int core_selected = 1;
  bool owned = true, busy_value = false, refuse_publish = false;
  bool OwnsWindow() const { return owned; }
  bool busy() const { return busy_value; }
  bool Permits(content::WebContents*, const GURL&) { return true; }
  Tab* Find(base::Uuid id) const {
    auto found = pages_.find(id); return found == pages_.end() ? nullptr : found->second.get();
  }
  content::WebContents* selected() const {
    auto* tab = selected_ ? Find(*selected_) : nullptr; return tab ? tab->page.get() : nullptr;
  }
  bool RefreshSelection() {
    if (refuse_publish) return false;
    selected_ = base::Uuid{core_selected}; view_->SetWebContents(selected()); return true;
  }
  bool StageAuxiliary(const base::Uuid&, std::unique_ptr<content::WebContents>&,
                      content::WebContentsDelegate*);
  bool RollbackAuxiliary(const base::Uuid&, content::WebContentsDelegate*,
      base::RepeatingCallback<bool(const GURL&)>, std::unique_ptr<content::WebContents>&);
  bool CommitAuxiliary(const base::Uuid&, content::WebContents*);
};
""".replace("#include <map>", "#include <map>\n#include <optional>")
    prefix += (
        r"""
struct SourceTabs { bool busy_value = false; bool busy() const { return busy_value; } };
struct SourceWidget { bool closed = false; bool IsClosed() const { return closed; } };
struct PinnedPrivatePage : content::WebContentsDelegate {
  Profile* profile_;
  content::WebContents* current_;
  SourceTabs* tabs_;
  SourceWidget* widget_;
  View* web_;
  bool tabs_presentation_failed_ = false, tabs_close_dispatched_ = false;
  bool close_requested_ = false, close_pending_ = false, command_open_ = false;
  bool page_library_ = false, page_visible_ = true, owned = true;
  bool IsOwnedWindow() const { return owned; }
  std::wstring failure_status;
  void Refresh(const wchar_t* status) { failure_status = status; }
  content::WebContents* CurrentPage() const { return current_; }
"""
        + affinity
        + "\n"
        + failure_method
        + "\n};\n"
    )
    checks = r"""
int main() {
  Profile profile, wrong_profile;
  content::WebContentsDelegate native, preview;
  View view;
  PinnedPrivateTabPages owner{&profile, &native, &view};
  owner.pages_.emplace(base::Uuid{1}, std::make_unique<PinnedPrivateTabPages::Tab>(
      base::WeakPtr{&owner}, base::Uuid{1}, std::make_unique<content::WebContents>(
          content::WebContents{1, &profile, &native})));
  view.page = owner.selected();
  auto* source = owner.selected();
  int commits = 0;
  const auto fresh = [&] { return std::make_unique<content::WebContents>(
      content::WebContents{2, &profile, &preview}); };
  auto page = fresh();
  auto* live = page.get();
  const auto rollback = [&] {
    assert(owner.RollbackAuxiliary({2}, &preview,
        [](const GURL&) { return true; }, page));
    assert(page.get() == live && page->delegate == &preview);
    assert(owner.selected() == source && view.page == source && !owner.Find({2}));
    assert(owner.core_selected == 1 && commits == 0);
  };
  // Attachment refusal precedes any Core mutation; the exact page is recovered.
  view.refuse_target = true;
  assert(!owner.StageAuxiliary({2}, page, &preview));
  assert(!page && owner.Find({2})->page.get() == live);
  rollback();
  view.refuse_target = false;
  // A successful native stage followed by a Core refusal restores exact custody.
  assert(owner.StageAuxiliary({2}, page, &preview));
  assert(!page && view.page == source && owner.selected() == source);
  rollback();
  // Wrong profile, stale delegate, duplicate id and busy owner never consume.
  page->profile = &wrong_profile;
  assert(!owner.StageAuxiliary({2}, page, &preview) && page.get() == live);
  page->profile = &profile;
  page->delegate = &native;
  assert(!owner.StageAuxiliary({2}, page, &preview) && page.get() == live);
  page->delegate = &preview;
  assert(!owner.StageAuxiliary({1}, page, &preview) && page.get() == live);
  owner.busy_value = true;
  assert(!owner.StageAuxiliary({2}, page, &preview) && page.get() == live);
  owner.busy_value = false;
  // Commit exactly once only after actual stage. A publication refusal retains
  // the same native-owned page and retries publication without another commit.
  assert(owner.StageAuxiliary({2}, page, &preview));
  ++commits;
  owner.core_selected = 2;
  owner.refuse_publish = true;
  assert(!owner.CommitAuxiliary({2}, live));
  assert(owner.Find({2})->page.get() == live && !page && commits == 1);
  assert(owner.RequestWindowClose({1}));
  assert(owner.close_targets.size() == 2);
  assert((owner.close_targets[0] == base::Uuid{1} && owner.close_targets[1] == base::Uuid{2}));
  owner.refuse_publish = false;
  assert(owner.CommitAuxiliary({2}, live));
  assert(owner.selected() == live && view.page == live && commits == 1);
  assert(!owner.RollbackAuxiliary({2}, &preview,
      [](const GURL&) { return true; }, page));
  assert(owner.Find({2})->page.get() == live && !page);
  // The same WebContents is never a fresh authority for a replaced document.
  SourceTabs source_tabs;
  SourceWidget source_widget;
  PinnedPrivatePage affinity_owner;
  content::RenderFrameHost first_document, replacement_document;
  content::WebContents affinity_page{3, &profile, &affinity_owner};
  affinity_page.frame = &first_document;
  View affinity_view{&affinity_page};
  affinity_owner.profile_ = &profile;
  affinity_owner.current_ = &affinity_page;
  affinity_owner.tabs_ = &source_tabs;
  affinity_owner.widget_ = &source_widget;
  affinity_owner.web_ = &affinity_view;
  assert(affinity_owner.OwnsHoverSource(&affinity_page, {&first_document}));
  affinity_page.frame = &replacement_document;
  assert(!affinity_owner.OwnsHoverSource(&affinity_page, {&first_document}));
  affinity_page.frame = nullptr;
  assert(!affinity_owner.OwnsHoverSource(&affinity_page, {&first_document}));
  affinity_page.frame = &first_document;
  affinity_page.delegate = &preview;
  assert(!affinity_owner.OwnsHoverSource(&affinity_page, {&first_document}));
  affinity_owner.ShowHoverPublicationFailure();
  assert(affinity_owner.tabs_presentation_failed_);
  assert(affinity_owner.failure_status == L"Could not update private tabs.");
}
"""
    with tempfile.TemporaryDirectory(prefix="aven-hover-adoption-") as directory:
        path = Path(directory)
        source_path = path / "test.cpp"
        source_path.write_text(prefix + bodies + checks)
        binary = path / "test"
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-fsanitize=address,undefined",
                "-fno-omit-frame-pointer",
                str(source_path),
                "-o",
                str(binary),
            ],
            check=True,
        )
        subprocess.run([str(binary)], check=True)
    print(
        "Actual private owner stage/rollback/commit, source-affinity, failure-status and close-collector checks passed"
    )


if __name__ == "__main__":
    main()
