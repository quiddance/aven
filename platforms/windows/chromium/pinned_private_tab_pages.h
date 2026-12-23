#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_TAB_PAGES_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_TAB_PAGES_H_

#include <algorithm>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/desktop.h"
#include "aven_desktop/page_tools.h"
#include "aven_desktop/prepared_close.h"
#include "aven_desktop/private_window_bridge.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/profiles/profile.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/views/controls/webview/webview.h"

namespace aven {

// Owns the live pages of one private-window generation. Swift owns tab order,
// selection and metadata. The host owns the shared WebView and native dialogs.
class PinnedPrivateTabPages final {
 public:
  struct Callbacks {
    base::RepeatingCallback<std::optional<std::vector<PinnedPrivateTab>>()>
        read_tabs;
    base::RepeatingCallback<GURL(std::u16string_view)> resolve_new_tab;
    base::RepeatingCallback<GURL(const base::Uuid&, std::u16string_view)>
        resolve_location;
    base::RepeatingCallback<bool(const base::Uuid&, const GURL&)> permits_tab;
    base::RepeatingCallback<base::Uuid(const GURL&, std::u16string_view)>
        add_tab;
    base::RepeatingCallback<
        bool(const base::Uuid&, const GURL&, std::u16string_view)>
        commit_tab;
    base::RepeatingCallback<bool(const base::Uuid&)> select_tab;
    base::RepeatingCallback<bool(const base::Uuid&)> commit_consented_close;
    base::RepeatingCallback<views::WebView*()> ensure_viewport;
    base::RepeatingCallback<bool(PrivateWindowKey)> owns_window;
    base::RepeatingCallback<bool(PrivateWindowKey)> can_accept_input;
    base::RepeatingCallback<bool(PrivateWindowKey)> can_accept_command_input;
    base::RepeatingCallback<void(PrivateWindowKey)> changed;
    base::RepeatingCallback<void(PrivateWindowKey)> close_window;
    base::RepeatingCallback<void(PrivateWindowKey)> close_refused;
    base::RepeatingClosure page_actions_changed;
    base::RepeatingClosure split_document_changed;
    base::RepeatingCallback<std::optional<std::vector<PinnedPrivateSplit>>()>
        read_splits;
    base::RepeatingCallback<bool(PrivateSplitRequest&, bool)> split;
    base::RepeatingCallback<views::WebView*(
        std::span<content::WebContents* const>,
        std::optional<SplitLayout>,
        content::WebContents*,
        SplitSizing,
        bool)>
        mount;
    base::RepeatingCallback<void(content::WebContents*)> detach;
    base::RepeatingCallback<bool(std::span<content::WebContents* const>,
                                 SplitLayout,
                                 content::WebContents*)>
        preview;
    base::RepeatingCallback<std::optional<std::string>()>
        application_quit_stamp;
  };

  enum class Command { kNewTab, kLocation };

  class CommandTarget {
   public:
    CommandTarget(const CommandTarget&);
    CommandTarget& operator=(const CommandTarget&) = default;
    ~CommandTarget();

   private:
    friend class PinnedPrivateTabPages;
    CommandTarget(PrivateWindowKey key,
                  Command command,
                  uint64_t epoch,
                  std::optional<base::Uuid> selection,
                  content::WeakDocumentPtr document);

    PrivateWindowKey key_;
    Command command_;
    uint64_t epoch_;
    std::optional<base::Uuid> selection_;
    content::WeakDocumentPtr document_;
  };

  // The host calls this once after qualifying both Swift and WinUI capabilities
  // on a fresh generation, before accepting any private-window input.
  static std::unique_ptr<PinnedPrivateTabPages> Create(
      PrivateWindowKey key,
      Profile& profile,
      content::WebContentsDelegate& delegate,
      Callbacks callbacks);
  ~PinnedPrivateTabPages();

  const std::vector<PinnedPrivateTab>& rows() const { return rows_; }
  content::WebContents* selected() const;
  std::optional<base::Uuid> selected_id() const { return selected_; }
  bool closing() const { return close_.has_value(); }
  bool projection_failed() const { return projection_failed_; }
  bool busy() const { return closing() || projection_failed(); }
  bool OwnsPage(content::WebContents* page) const;
  std::vector<uint8_t> Favicon(const base::Uuid& id) const {
    const auto* tab = Find(id);
    return tab && OwnsPage(tab->page.get()) ? LivePageFavicon(tab->page.get())
                                            : std::vector<uint8_t>{};
  }
  void DetachAll() {
    const auto detach = callbacks_.detach;
    const auto weak = weak_.GetWeakPtr();
    std::vector<base::WeakPtr<content::WebContents>> pages;
    for (const auto& item : pages_)
      pages.push_back(item.second->page->GetWeakPtr());
    for (const auto& item : retiring_)
      pages.push_back(item.second->page->GetWeakPtr());
    if (detach) {
      for (const auto& page : pages) {
        if (page)
          detach.Run(page.get());
        if (!weak)
          return;
      }
    } else if (view_) {
      view_->SetWebContents(nullptr);
      if (!weak)
        return;
    }
    view_ = nullptr;
  }
  void ViewportDestroyed() {
    view_ = nullptr;
    projection_failed_ = true;
  }
  bool Permits(content::WebContents* page, const GURL& url) const;
  bool CanPresentUnload(content::WebContents* page) const;

  std::optional<CommandTarget> BeginCommand(Command command);
  void CancelCommand() {
    ++command_epoch_;
    command_split_.reset();
  }
  bool TargetIsCurrent(const CommandTarget& target) const;
  GURL Resolve(const CommandTarget& target, std::u16string_view text) const;
  bool Submit(const CommandTarget& target,
              const GURL& url,
              base::WeakPtr<content::NavigationHandle>& navigation);
  bool StageAuxiliary(const base::Uuid& id,
                      std::unique_ptr<content::WebContents>& page,
                      content::WebContentsDelegate* expected);
  bool RollbackAuxiliary(const base::Uuid& id,
                         content::WebContentsDelegate* destination,
                         base::RepeatingCallback<bool(const GURL&)> permits,
                         std::unique_ptr<content::WebContents>& page);
  bool CommitAuxiliary(const base::Uuid& id, content::WebContents* page);
  bool Select(PrivateWindowKey key, const base::Uuid& id);
  std::optional<std::vector<PinnedPrivateSplit>> splits() const {
    return callbacks_.read_splits ? callbacks_.read_splits.Run() : std::nullopt;
  }
  content::WebContents* Page(const base::Uuid& id) const {
    const auto* tab = Find(id);
    return tab ? tab->page.get() : nullptr;
  }
  uint64_t PrepareSplit(PrivateSplitRequest request, bool query = false) {
    return PrepareSplitIntent(std::move(request), false, query);
  }
  bool PrepareCommandSplit(PrivateSplitRequest request) {
    if (!PrepareSplitIntent(std::move(request), true))
      return false;
    // Key-up and other messages can cancel a drag while WinUI dismisses
    // the editor. The accepted command owns its original document proofs.
    command_split_ = std::exchange(split_intent_, std::nullopt);
    return true;
  }
  bool CommitCommandSplit() {
    if (!command_split_ || split_intent_)
      return false;
    split_intent_ = std::exchange(command_split_, std::nullopt);
    return CommitSplit(split_intent_->serial);
  }
  bool PrepareResizeSplit(PrivateSplitRequest& request) const {
    if (!request.sizing || !selected_ || !CanInteractWithCommand() ||
        !callbacks_.split)
      return false;
    request.selected = *selected_;
    return callbacks_.split.Run(request, false);
  }
  bool ResizeSplit(uint64_t ticket, SplitSizing sizing) {
    if (!split_intent_ || split_intent_->serial != ticket ||
        !split_intent_->request.sizing || !CanInteractWithCommand() ||
        split_intent_->request.selected != selected_.value_or(base::Uuid()) ||
        !std::ranges::all_of(split_intent_->pages, [&](const auto& page) {
          return CloseTargetMatches(page);
        }))
      return false;
    auto proof = split_intent_->request;
    proof.sizing = sizing;
    const auto revision = proof.revision;
    const auto weak = weak_.GetWeakPtr();
    if (!callbacks_.split.Run(proof, false) || !weak || !split_intent_ ||
        split_intent_->serial != ticket || proof.revision != revision)
      return false;
    split_intent_->request.sizing = sizing;
    return true;
  }
  void CancelResizeSplit(uint64_t ticket) {
    if (split_intent_ && split_intent_->serial == ticket &&
        split_intent_->request.sizing)
      split_intent_.reset();
  }
  bool CommitSplit(uint64_t ticket);
  void CancelSplit() {
    split_intent_.reset();
    split_origin_.reset();
  }
  bool UseSplitOrigin(uint64_t token) {
    if (!split_intent_ || split_intent_->serial != token || !CanInteract())
      return false;
    auto proof = split_intent_->request;
    const auto revision = proof.revision;
    if (proof.selected != selected_.value_or(base::Uuid()) ||
        !std::ranges::all_of(
            split_intent_->pages,
            [&](const auto& page) { return CloseTargetMatches(page); }) ||
        !callbacks_.split.Run(proof, false) || proof.revision != revision)
      return false;
    split_origin_ = split_intent_;
    return true;
  }
  bool CaptureSplitOrigin(const base::Uuid& id) {
    split_origin_.reset();
    PrivateSplitRequest request;
    request.target = id;
    request.operation = 13;
    const auto token = PrepareSplit(std::move(request));
    if (!token)
      return false;
    split_origin_ = split_intent_;
    return true;
  }
  bool PreviewSplit(const PrivateSplitRequest& request);
  bool RestoreSplit() { return RefreshSelection(); }
  bool PrepareClose(PreparedCloseKey key, base::OnceCallback<void(bool)> ready);
  bool HasPreparedClose(PreparedCloseKey key) const {
    return key && close_ && close_->application_key == key &&
           !close_->unloading;
  }
  bool ValidatePreparedClose(PreparedCloseKey key) const;
  bool CancelPreparedClose(PreparedCloseKey key);
  bool CommitPreparedClose(PreparedCloseKey key);

  bool RequestTabClose(PrivateWindowKey key, const base::Uuid& id);
  bool RequestWindowClose(PrivateWindowKey key);

  // The owner passes these exact delegate callbacks to the active generation.
  // BeforeUnloadFired always keeps Chromium in preflight. ClosePage starts only
  // after this transaction revalidates every captured primary document.
  void BeforeUnloadFired(content::WebContents* page,
                         bool proceed,
                         bool* proceed_to_fire_unload);
  void CloseContents(content::WebContents* page);

 private:
  class Tab final : public content::WebContentsObserver {
   public:
    Tab(base::WeakPtr<PinnedPrivateTabPages> owner,
        base::Uuid id,
        std::unique_ptr<content::WebContents> page);
    ~Tab() override;
    void DidFinishNavigation(content::NavigationHandle* navigation) override;
    void TitleWasSet(content::NavigationEntry*) override;
    void DidChangeVisibleSecurityState() override;
    void OnVisibilityChanged(content::Visibility) override;
    void OnAudioStateChanged(bool) override;
    void DidStartLoading() override;
    void DidStopLoading() override;
    void DocumentOnLoadCompletedInPrimaryMainFrame() override;
    const base::Uuid id;
    std::unique_ptr<content::WebContents> page;
    std::unique_ptr<content::WebContents> TakePage() {
      Observe(nullptr);
      return std::move(page);
    }

   private:
    void RefreshPageActions();
    const base::WeakPtr<PinnedPrivateTabPages> owner_;
  };

  struct PageIdentity {
    base::Uuid id;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    bool crashed;
  };

  struct SplitIntent {
    uint64_t serial;
    PrivateSplitRequest request;
    std::vector<PageIdentity> pages;
  };

  struct CloseTransaction {
    uint64_t serial;
    bool whole_window;
    std::vector<PageIdentity> targets;
    size_t next = 0;
    bool waiting = false;
    bool unloading = false;
    PreparedCloseKey application_key;
    std::string application_stamp;
    base::OnceCallback<void(bool)> application_ready;
    bool application_prepared = false;
    bool application_committing = false;
    std::optional<PrivateSplitRequest> split_close = std::nullopt;
    std::map<base::Uuid, content::WebContents::ScopedIgnoreInputEvents> input =
        {};
  };

  PinnedPrivateTabPages(PrivateWindowKey key,
                        Profile& profile,
                        content::WebContentsDelegate& delegate,
                        Callbacks callbacks);

  bool OwnsWindow() const { return callbacks_.owns_window.Run(key_); }
  bool CanInteract() const {
    return !busy() && OwnsWindow() && callbacks_.can_accept_input.Run(key_);
  }
  uint64_t PrepareSplitIntent(PrivateSplitRequest request,
                              bool from_command,
                              bool query = false);
  bool CanInteractWithCommand() const {
    return !busy() && OwnsWindow() &&
           callbacks_.can_accept_command_input.Run(key_);
  }
  Tab* Find(const base::Uuid& id) const;
  Tab* Find(content::WebContents* page) const;
  bool Matches(const PageIdentity& identity) const;
  bool CloseTargetMatches(const PageIdentity& identity) const;
  bool RefreshSelection();
  std::unique_ptr<content::WebContents> CreateProtectedPage();
  bool DuplicateSplitPane(SplitIntent& intent);
  bool MaterializeSplitRows();
  void QueueCommit(const Tab& tab);
  void Commit(PageIdentity identity, GURL url);
  bool BeginClose(bool whole_window, std::vector<base::Uuid> ids);
  void CheckNextClose(uint64_t serial);
  void CancelClose(uint64_t serial);
  void Retire(uint64_t serial,
              base::Uuid id,
              base::WeakPtr<content::WebContents> page);
  void FinishRetirement();

  const PrivateWindowKey key_;
  const raw_ref<Profile> profile_;
  raw_ptr<views::WebView> view_ = nullptr;
  const raw_ref<content::WebContentsDelegate> delegate_;
  const Callbacks callbacks_;
  std::map<base::Uuid, std::unique_ptr<Tab>> pages_;
  std::map<base::Uuid, std::unique_ptr<Tab>> retiring_;
  std::vector<PinnedPrivateTab> rows_;
  std::optional<base::Uuid> selected_;
  std::optional<CloseTransaction> close_;
  bool projection_failed_ = false;
  uint64_t close_serial_ = 0;
  uint64_t command_epoch_ = 0;
  uint64_t split_serial_ = 0;
  std::optional<SplitIntent> split_intent_;
  std::optional<SplitIntent> split_origin_;
  std::optional<SplitIntent> command_split_;
  base::WeakPtrFactory<PinnedPrivateTabPages> weak_{this};
};

inline PinnedPrivateTabPages::CommandTarget::CommandTarget(
    const CommandTarget&) = default;

inline PinnedPrivateTabPages::CommandTarget::~CommandTarget() = default;

inline PinnedPrivateTabPages::CommandTarget::CommandTarget(
    PrivateWindowKey key,
    Command command,
    uint64_t epoch,
    std::optional<base::Uuid> selection,
    content::WeakDocumentPtr document)
    : key_(key),
      command_(command),
      epoch_(epoch),
      selection_(std::move(selection)),
      document_(std::move(document)) {}

inline PinnedPrivateTabPages::PinnedPrivateTabPages(
    PrivateWindowKey key,
    Profile& profile,
    content::WebContentsDelegate& delegate,
    Callbacks callbacks)
    : key_(key),
      profile_(profile),
      delegate_(delegate),
      callbacks_(std::move(callbacks)) {}

inline std::unique_ptr<PinnedPrivateTabPages> PinnedPrivateTabPages::Create(
    PrivateWindowKey key,
    Profile& profile,
    content::WebContentsDelegate& delegate,
    Callbacks callbacks) {
  if (!key.window || !key.generation ||
      !IsPinnedPrivateBrowserContext(&profile) || !callbacks.read_tabs ||
      !callbacks.resolve_new_tab || !callbacks.resolve_location ||
      !callbacks.permits_tab || !callbacks.add_tab || !callbacks.commit_tab ||
      !callbacks.select_tab || !callbacks.commit_consented_close ||
      !callbacks.ensure_viewport || !callbacks.owns_window ||
      !callbacks.can_accept_input || !callbacks.can_accept_command_input ||
      !callbacks.changed || !callbacks.close_window ||
      !callbacks.close_refused || !callbacks.owns_window.Run(key)) {
    return nullptr;
  }
  const auto rows = callbacks.read_tabs.Run();
  if (!rows || !rows->empty())
    return nullptr;
  return std::unique_ptr<PinnedPrivateTabPages>(
      new PinnedPrivateTabPages(key, profile, delegate, std::move(callbacks)));
}

inline PinnedPrivateTabPages::~PinnedPrivateTabPages() {
  DetachAll();
  weak_.InvalidateWeakPtrs();
  for (const auto& [id, tab] : pages_)
    tab->page->SetDelegate(nullptr);
  for (const auto& [id, tab] : retiring_)
    tab->page->SetDelegate(nullptr);
}

inline PinnedPrivateTabPages::Tab::Tab(
    base::WeakPtr<PinnedPrivateTabPages> owner,
    base::Uuid id,
    std::unique_ptr<content::WebContents> page)
    : content::WebContentsObserver(page.get()),
      id(id),
      page(std::move(page)),
      owner_(std::move(owner)) {
  // OTR favicon metadata stays on this WebContents; no regular profile service.
  favicon::ContentFaviconDriver::CreateForWebContents(this->page.get(),
                                                      nullptr);
  InitializeLargePageFavicon(this->page.get());
}

inline PinnedPrivateTabPages::Tab::~Tab() {
  Observe(nullptr);
}

inline void PinnedPrivateTabPages::Tab::DidFinishNavigation(
    content::NavigationHandle* navigation) {
  if (!navigation->IsInPrimaryMainFrame())
    return;
  if (owner_ && navigation->HasCommitted() && !navigation->IsErrorPage())
    owner_->QueueCommit(*this);
  // An unselected pane can reload without a row or revision change.
  if (owner_ && navigation->HasCommitted() && !navigation->IsSameDocument() &&
      owner_->callbacks_.split_document_changed) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, owner_->callbacks_.split_document_changed);
  }
  DidChangeVisibleSecurityState();
}

inline void PinnedPrivateTabPages::Tab::TitleWasSet(content::NavigationEntry*) {
  if (owner_)
    owner_->QueueCommit(*this);
}

inline void PinnedPrivateTabPages::Tab::OnVisibilityChanged(
    content::Visibility) {
  RefreshPageActions();
}

inline void PinnedPrivateTabPages::Tab::OnAudioStateChanged(bool) {
  RefreshPageActions();
}

inline void PinnedPrivateTabPages::Tab::DidStartLoading() {
  RefreshPageActions();
}

inline void PinnedPrivateTabPages::Tab::DidStopLoading() {
  RefreshPageActions();
}

inline void
PinnedPrivateTabPages::Tab::DocumentOnLoadCompletedInPrimaryMainFrame() {
  RefreshPageActions();
}

inline void PinnedPrivateTabPages::Tab::RefreshPageActions() {
  if (owner_ && owner_->selected() == page.get() &&
      owner_->callbacks_.page_actions_changed)
    owner_->callbacks_.page_actions_changed.Run();
}

inline void PinnedPrivateTabPages::Tab::DidChangeVisibleSecurityState() {
  if (owner_ && owner_->selected() == page.get())
    owner_->callbacks_.changed.Run(owner_->key_);
}

inline PinnedPrivateTabPages::Tab* PinnedPrivateTabPages::Find(
    const base::Uuid& id) const {
  const auto found = pages_.find(id);
  return found == pages_.end() ? nullptr : found->second.get();
}

inline PinnedPrivateTabPages::Tab* PinnedPrivateTabPages::Find(
    content::WebContents* page) const {
  for (const auto& [id, tab] : pages_) {
    if (tab->page.get() == page)
      return tab.get();
  }
  return nullptr;
}

inline content::WebContents* PinnedPrivateTabPages::selected() const {
  const auto* tab = selected_ ? Find(*selected_) : nullptr;
  return tab ? tab->page.get() : nullptr;
}

inline bool PinnedPrivateTabPages::OwnsPage(content::WebContents* page) const {
  if (!page || page->GetDelegate() != &*delegate_ ||
      page->GetBrowserContext() != &*profile_)
    return false;
  if (Find(page))
    return true;
  return std::ranges::any_of(retiring_, [page](const auto& entry) {
    return entry.second->page.get() == page;
  });
}

inline bool PinnedPrivateTabPages::Permits(content::WebContents* page,
                                           const GURL& url) const {
  const auto* tab = Find(page);
  return tab && !busy() && OwnsWindow() && page->GetDelegate() == &*delegate_ &&
         page->GetBrowserContext() == &*profile_ &&
         callbacks_.permits_tab.Run(tab->id, url);
}

inline bool PinnedPrivateTabPages::CanPresentUnload(
    content::WebContents* page) const {
  if (!OwnsWindow())
    return false;
  if (!close_)
    return page && page == selected();
  return !close_->unloading && close_->waiting &&
         close_->targets[close_->next].page.get() == page &&
         CloseTargetMatches(close_->targets[close_->next]);
}

inline bool PinnedPrivateTabPages::RefreshSelection() {
  auto rows = callbacks_.read_tabs.Run();
  const auto notify = callbacks_.changed;
  const auto fail = [&] {
    projection_failed_ = true;
    notify.Run(key_);
    return false;
  };
  if (!rows || rows->size() != pages_.size() ||
      (!rows->empty() && !view_ && !callbacks_.mount))
    return fail();
  std::optional<base::Uuid> selected;
  for (const auto& row : *rows) {
    if (!Find(row.id) || (row.selected && selected))
      return fail();
    if (row.selected)
      selected = row.id;
  }
  if (!rows->empty() && !selected)
    return fail();
  if (selected != selected_)
    CancelCommand();
  rows_ = std::move(*rows);
  selected_ = std::move(selected);
  projection_failed_ = false;
  const auto weak = weak_.GetWeakPtr();
  if (callbacks_.mount) {
    const auto groups = splits();
    if (!groups)
      return fail();
    std::vector<content::WebContents*> visible;
    std::optional<SplitLayout> layout;
    const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
      return selected_ &&
             std::ranges::find(item.panes, *selected_) != item.panes.end();
    });
    if (group != groups->end()) {
      layout = group->layout;
      for (const auto& id : group->panes)
        visible.push_back(Page(id));
    } else if (this->selected()) {
      visible.push_back(this->selected());
    }
    const auto sizing = group != groups->end() ? group->sizing : SplitSizing{};
    view_ =
        callbacks_.mount.Run(visible, layout, this->selected(), sizing, true);
    if (!weak)
      return false;
    if (this->selected() &&
        (!view_ || view_->web_contents() != this->selected()))
      return fail();
  } else if (view_) {
    view_->SetWebContents(this->selected());
  }
  if (!weak)
    return false;
  notify.Run(key_);
  return !!weak;
}

inline std::optional<PinnedPrivateTabPages::CommandTarget>
PinnedPrivateTabPages::BeginCommand(Command command) {
  if (!CanInteract())
    return std::nullopt;
  content::WeakDocumentPtr document;
  if (command == Command::kLocation) {
    auto* page = selected();
    if (!page || page->IsBeingDestroyed() || page->IsCrashed() ||
        !page->GetPrimaryMainFrame())
      return std::nullopt;
    document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  }
  return CommandTarget(key_, command, ++command_epoch_, selected_,
                       std::move(document));
}

inline bool PinnedPrivateTabPages::TargetIsCurrent(
    const CommandTarget& target) const {
  if (target.key_ != key_ || !CanInteractWithCommand() ||
      target.epoch_ != command_epoch_ || target.selection_ != selected_)
    return false;
  if (target.command_ == Command::kNewTab)
    return true;
  auto* page = selected();
  const auto* frame = target.document_.AsRenderFrameHostIfValid();
  return frame && page && !page->IsBeingDestroyed() && !page->IsCrashed() &&
         page->GetPrimaryMainFrame() == frame;
}

inline GURL PinnedPrivateTabPages::Resolve(const CommandTarget& target,
                                           std::u16string_view text) const {
  if (!TargetIsCurrent(target))
    return {};
  return target.command_ == Command::kNewTab
             ? callbacks_.resolve_new_tab.Run(text)
             : callbacks_.resolve_location.Run(*target.selection_, text);
}

inline std::unique_ptr<content::WebContents>
PinnedPrivateTabPages::CreateProtectedPage() {
  if (!IsPinnedPrivateBrowserContext(&*profile_))
    return nullptr;
  const auto weak = weak_.GetWeakPtr();
  auto page = content::WebContents::Create(
      content::WebContents::CreateParams(&*profile_));
  if (!weak || !page ||
      !ProtectPinnedPrivatePage(
          *page, base::BindRepeating(
                     [](base::WeakPtr<PinnedPrivateTabPages> owner,
                        base::WeakPtr<content::WebContents> page,
                        const GURL& address) {
                       return owner && page &&
                              owner->Permits(page.get(), address);
                     },
                     weak, page->GetWeakPtr())))
    return nullptr;
  return page;
}

inline bool PinnedPrivateTabPages::Submit(
    const CommandTarget& target,
    const GURL& url,
    base::WeakPtr<content::NavigationHandle>& navigation) {
  if (!TargetIsCurrent(target) || !url.is_valid())
    return false;
  CancelCommand();
  auto* page = selected();
  if (target.command_ == Command::kNewTab) {
    if (!IsPinnedPrivateBrowserContext(&*profile_))
      return false;
    const auto weak = weak_.GetWeakPtr();
    if (!view_) {
      const auto ensure = callbacks_.ensure_viewport;
      auto* view = ensure.Run();
      if (!weak || !view || !CanInteractWithCommand() || view->web_contents() ||
          view->GetBrowserContext() != &*profile_)
        return false;
      view_ = view;
    }
    auto fresh = CreateProtectedPage();
    if (!weak || !fresh)
      return false;
    const auto weak_page = fresh->GetWeakPtr();
    const auto id = callbacks_.add_tab.Run(url, u"");
    if (!id.is_valid() || Find(id))
      return false;
    tools::PreparePage(fresh.get());
    fresh->SetDelegate(&*delegate_);
    pages_.emplace(id, std::make_unique<Tab>(weak, id, std::move(fresh)));
    if (!RefreshSelection() || !weak || selected_ != id ||
        selected() != weak_page.get())
      return false;
    page = weak_page.get();
  }
  if (!Permits(page, url))
    return false;
  content::NavigationController::LoadURLParams load(url);
  load.transition_type = ui::PAGE_TRANSITION_TYPED;
  navigation = page->GetController().LoadURLWithParams(load);
  return true;
}

inline bool PinnedPrivateTabPages::StageAuxiliary(
    const base::Uuid& id,
    std::unique_ptr<content::WebContents>& page,
    content::WebContentsDelegate* expected) {
  if (!id.is_valid() || Find(id) || !page || !OwnsWindow() || busy() ||
      !view_ || page->GetBrowserContext() != &*profile_ ||
      page->IsBeingDestroyed() || !selected() ||
      view_->web_contents() != selected())
    return false;
  const auto weak = weak_.GetWeakPtr();
  const auto source = selected()->GetWeakPtr();
  const auto source_id = selected_;
  const auto live = page->GetWeakPtr();
  if (!RebindPinnedPrivatePageForAdoption(
          *page, expected, &*delegate_,
          base::BindRepeating(
              [](base::WeakPtr<PinnedPrivateTabPages> owner,
                 base::WeakPtr<content::WebContents> page, const GURL& url) {
                return owner && page && owner->Permits(page.get(), url);
              },
              weak, live)))
    return false;
  pages_.emplace(id, std::make_unique<Tab>(weak, id, std::move(page)));
  // Prove native attachment before Core changes the selection. Both pages are
  // input/AX-held by the presentation owner throughout this synchronous stage.
  view_->SetWebContents(live.get());
  if (!weak)
    return false;
  const bool attached = view_ && view_->web_contents() == live.get();
  if (view_)
    view_->SetWebContents(source.get());
  return weak && attached && selected_ == source_id &&
         selected() == source.get() && view_ &&
         view_->web_contents() == source.get();
}

inline bool PinnedPrivateTabPages::RollbackAuxiliary(
    const base::Uuid& id,
    content::WebContentsDelegate* destination,
    base::RepeatingCallback<bool(const GURL&)> permits,
    std::unique_ptr<content::WebContents>& page) {
  auto found = pages_.find(id);
  if (found == pages_.end() || selected_ == id || page || !OwnsWindow() ||
      !RebindPinnedPrivatePageForAdoption(*found->second->page, &*delegate_,
                                          destination, std::move(permits)))
    return false;
  page = found->second->TakePage();
  pages_.erase(found);
  return true;
}

inline bool PinnedPrivateTabPages::CommitAuxiliary(const base::Uuid& id,
                                                   content::WebContents* page) {
  const auto* tab = Find(id);
  if (!tab || tab->page.get() != page || !OwnsWindow() || busy() || !view_)
    return false;
  const auto weak = weak_.GetWeakPtr();
  const bool refreshed = RefreshSelection();
  return weak && refreshed && selected_ == id && selected() == page && view_ &&
         view_->web_contents() == page;
}

inline bool PinnedPrivateTabPages::Select(PrivateWindowKey key,
                                          const base::Uuid& id) {
  return key == key_ && CanInteract() && Find(id) &&
         callbacks_.select_tab.Run(id) && RefreshSelection();
}

inline uint64_t PinnedPrivateTabPages::PrepareSplitIntent(
    PrivateSplitRequest request,
    bool from_command,
    bool query) {
  // The command bar and focused divider can each own a WinUI popup.
  // Keep the main foreground requirement for other pane actions.
  const bool resize = request.sizing.has_value();
  const auto available = [&] {
    return from_command || resize ? CanInteractWithCommand() : CanInteract();
  };
  if (!available() || !callbacks_.split || !callbacks_.mount ||
      !request.target.is_valid() || split_serial_ >= (uint64_t{1} << 62) - 1)
    return 0;
  const auto resize_revision =
      request.sizing ? std::optional(request.revision) : std::nullopt;
  request.selected = selected_.value_or(base::Uuid());
  if (split_origin_) {
    auto proof = split_origin_->request;
    const auto revision = proof.revision;
    if (proof.selected != request.selected ||
        !std::ranges::all_of(
            split_origin_->pages,
            [&](const auto& item) { return CloseTargetMatches(item); }) ||
        !callbacks_.split.Run(proof, false) || proof.revision != revision)
      return 0;
  }
  const auto groups = splits();
  if (!groups)
    return 0;
  std::set<base::Uuid> affected(request.order.begin(), request.order.end());
  if (Find(request.target))
    affected.insert(request.target);
  if (selected_)
    affected.insert(*selected_);
  for (const auto& group : *groups) {
    if (group.id == request.target ||
        std::ranges::any_of(
            group.panes, [&](const auto& id) { return affected.contains(id); }))
      affected.insert(group.panes.begin(), group.panes.end());
  }
  SplitIntent intent{split_serial_ + 1, std::move(request), {}};
  for (const auto& id : affected) {
    auto* page = Page(id);
    if (!page || !OwnsPage(page) || page->IsBeingDestroyed() ||
        page->IsCrashed() || !page->GetPrimaryMainFrame() ||
        page->GetController().GetPendingEntry())
      return 0;
    intent.pages.push_back({id, page->GetWeakPtr(),
                            page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                            false});
  }
  const auto weak = weak_.GetWeakPtr();
  if (!callbacks_.split.Run(intent.request, false) || !weak || !available() ||
      (resize_revision && intent.request.revision != *resize_revision))
    return 0;
  // Hover and menu availability must not replace a pending user action.
  if (query)
    return intent.serial;
  const auto serial = ++split_serial_;
  intent.serial = serial;
  split_intent_ = std::move(intent);
  return serial;
}

inline bool PinnedPrivateTabPages::DuplicateSplitPane(SplitIntent& intent) {
  const auto weak = weak_.GetWeakPtr();
  auto& request = intent.request;
  const auto source =
      std::ranges::find(rows_, request.target, &PinnedPrivateTab::id);
  if (source == rows_.end())
    return false;
  const auto url = source->url;
  const auto* original = Page(request.target);
  if (!original || original->GetLastCommittedURL() != url ||
      !callbacks_.permits_tab.Run(request.target, url) || !weak)
    return false;
  // Stage the protected renderer before Swift selects a new private tab.
  auto fresh = CreateProtectedPage();
  if (!weak || !fresh)
    return false;
  tools::PreparePage(fresh.get());
  if (!weak || !CanInteract() || split_serial_ != intent.serial ||
      request.selected != selected_.value_or(base::Uuid()) ||
      !std::ranges::all_of(
          intent.pages,
          [&](const auto& item) { return CloseTargetMatches(item); }) ||
      !callbacks_.split.Run(request, true) || !weak)
    return false;
  const auto id = request.duplicate;
  if (!id.is_valid() || Find(id))
    return false;
  CancelCommand();
  const auto page = fresh->GetWeakPtr();
  fresh->SetDelegate(&*delegate_);
  pages_.emplace(id, std::make_unique<Tab>(weak, id, std::move(fresh)));
  if (!RefreshSelection() || !weak || !page || selected_ != id ||
      selected() != page.get() || !Permits(page.get(), url))
    return false;
  content::NavigationController::LoadURLParams load(url);
  load.transition_type = ui::PAGE_TRANSITION_TYPED;
  page->GetController().LoadURLWithParams(load);
  return true;
}

inline bool PinnedPrivateTabPages::MaterializeSplitRows() {
  const auto rows = callbacks_.read_tabs.Run();
  if (!rows)
    return false;
  const auto weak = weak_.GetWeakPtr();
  for (const auto& row : *rows) {
    if (Find(row.id))
      continue;
    if (!callbacks_.permits_tab.Run(row.id, row.url))
      return false;
    auto page = CreateProtectedPage();
    if (!weak || !page)
      return false;
    const auto live = page->GetWeakPtr();
    tools::PreparePage(page.get());
    page->SetDelegate(&*delegate_);
    pages_.emplace(row.id,
                   std::make_unique<Tab>(weak, row.id, std::move(page)));
    content::NavigationController::LoadURLParams load(row.url);
    load.transition_type = ui::PAGE_TRANSITION_TYPED;
    live->GetController().LoadURLWithParams(load);
    if (!weak)
      return false;
  }
  return true;
}

inline bool PinnedPrivateTabPages::CommitSplit(uint64_t ticket) {
  if (!split_intent_ || split_intent_->serial != ticket ||
      !(split_intent_->request.sizing ? CanInteractWithCommand()
                                      : CanInteract()))
    return false;
  auto intent = std::exchange(split_intent_, std::nullopt);
  split_origin_.reset();
  if (intent->request.selected != selected_.value_or(base::Uuid()) ||
      !std::ranges::all_of(intent->pages, [&](const auto& item) {
        return CloseTargetMatches(item);
      }))
    return false;
  const auto weak = weak_.GetWeakPtr();
  if (intent->request.operation == PrivateSplitRequest::kDuplicatePane)
    return DuplicateSplitPane(*intent);
  if (intent->request.operation == PrivateSplitRequest::kCloseGroup ||
      intent->request.operation == PrivateSplitRequest::kClosePane) {
    auto proof = intent->request;
    const auto targets = proof.operation == PrivateSplitRequest::kClosePane
                             ? std::vector<base::Uuid>{proof.target}
                             : proof.order;
    if (!callbacks_.split.Run(proof, false) || !weak ||
        proof.revision != intent->request.revision || !CanInteract() ||
        !BeginClose(false, targets))
      return false;
    close_->split_close = std::move(intent->request);
    return true;
  }
  if (!callbacks_.split.Run(intent->request, true) || !weak)
    return false;
  CancelCommand();
  if (!MaterializeSplitRows()) {
    if (weak) {
      projection_failed_ = true;
      callbacks_.changed.Run(key_);
    }
    return false;
  }
  return weak && RefreshSelection();
}

inline bool PinnedPrivateTabPages::PreviewSplit(
    const PrivateSplitRequest& request) {
  if (!CanInteract() || !callbacks_.preview || request.operation != 9 ||
      request.order.size() < 2)
    return false;
  std::vector<content::WebContents*> pages;
  for (const auto& id : request.order) {
    auto* page = Page(id);
    if (!page || !OwnsPage(page))
      return false;
    pages.push_back(page);
  }
  const auto layout = SplitLayoutFromName(request.value);
  if (!layout ||
      SplitFrames(gfx::Rect(100, 100), *layout).size() != pages.size())
    return false;
  const auto weak = weak_.GetWeakPtr();
  const bool shown =
      callbacks_.preview.Run(pages, *layout, Page(request.target));
  return weak && shown && view_ && view_->web_contents() == selected();
}

inline bool PinnedPrivateTabPages::Matches(const PageIdentity& identity) const {
  const auto* tab = Find(identity.id);
  if (!identity.page || !tab || tab->page.get() != identity.page.get() ||
      tab->page->IsBeingDestroyed() ||
      tab->page->IsCrashed() != identity.crashed ||
      tab->page->GetDelegate() != &*delegate_) {
    return false;
  }
  const auto* frame = identity.document.AsRenderFrameHostIfValid();
  return identity.crashed ||
         (frame && tab->page->GetPrimaryMainFrame() == frame);
}

inline bool PinnedPrivateTabPages::CloseTargetMatches(
    const PageIdentity& identity) const {
  return Matches(identity) &&
         (identity.crashed ||
          !identity.page->GetController().GetPendingEntry());
}

inline void PinnedPrivateTabPages::QueueCommit(const Tab& tab) {
  if (Find(tab.id) != &tab || tab.page->IsBeingDestroyed() ||
      tab.page->IsCrashed())
    return;
  auto* frame = tab.page->GetPrimaryMainFrame();
  if (!frame)
    return;
  auto identity = PageIdentity{tab.id, tab.page->GetWeakPtr(),
                               frame->GetWeakDocumentPtr(), false};
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&PinnedPrivateTabPages::Commit, weak_.GetWeakPtr(),
                     std::move(identity), tab.page->GetLastCommittedURL()));
}

inline void PinnedPrivateTabPages::Commit(PageIdentity identity, GURL url) {
  if (!Matches(identity) || url != identity.page->GetLastCommittedURL())
    return;
  const auto* entry = identity.page->GetController().GetLastCommittedEntry();
  if (!entry || entry->IsInitialEntry() || !Permits(identity.page.get(), url))
    return;
  const std::u16string title = identity.page->GetTitle();
  const auto row = std::ranges::find(rows_, identity.id, &PinnedPrivateTab::id);
  if (row != rows_.end() && row->url == url && row->title == title)
    return;
  if (callbacks_.commit_tab.Run(identity.id, url, title)) {
    RefreshSelection();
  }
}

inline bool PinnedPrivateTabPages::PrepareClose(
    PreparedCloseKey key,
    base::OnceCallback<void(bool)> ready) {
  if (!key || !ready || close_ || !OwnsWindow() ||
      !callbacks_.application_quit_stamp)
    return false;
  const auto weak = weak_.GetWeakPtr();
  const auto stamp = callbacks_.application_quit_stamp.Run();
  if (!weak || !stamp || !OwnsWindow() || close_)
    return false;
  CloseTransaction request{++close_serial_, true, {}};
  request.application_key = key;
  request.application_stamp = *stamp;
  request.application_ready = std::move(ready);
  for (const auto& [id, tab] : pages_) {
    auto* page = tab->page.get();
    auto* frame = page->GetPrimaryMainFrame();
    if (!frame || page->IsBeingDestroyed() ||
        (!page->IsCrashed() && page->GetController().GetPendingEntry()))
      return false;
    request.targets.push_back({id, page->GetWeakPtr(),
                               frame->GetWeakDocumentPtr(), page->IsCrashed()});
  }
  // Keep the existing command epoch/draft and every mounted page unchanged.
  close_ = std::move(request);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&PinnedPrivateTabPages::CheckNextClose,
                                weak_.GetWeakPtr(), close_serial_));
  return true;
}

inline bool PinnedPrivateTabPages::ValidatePreparedClose(
    PreparedCloseKey key) const {
  if (!close_ || close_->application_key != key ||
      !close_->application_prepared || close_->unloading || !OwnsWindow() ||
      close_->targets.size() != pages_.size() ||
      !callbacks_.application_quit_stamp)
    return false;
  const auto weak =
      const_cast<PinnedPrivateTabPages*>(this)->weak_.GetWeakPtr();
  const auto stamp = callbacks_.application_quit_stamp.Run();
  return weak && close_ && close_->application_key == key && stamp &&
         *stamp == close_->application_stamp &&
         std::ranges::all_of(close_->targets, [this](const auto& target) {
           return CloseTargetMatches(target);
         });
}

inline bool PinnedPrivateTabPages::CancelPreparedClose(PreparedCloseKey key) {
  if (!close_ || close_->application_key != key || close_->unloading)
    return false;
  const auto serial = close_->serial;
  auto ready = std::move(close_->application_ready);
  CancelClose(serial);
  if (ready)
    std::move(ready).Run(false);
  return true;
}

inline bool PinnedPrivateTabPages::CommitPreparedClose(PreparedCloseKey key) {
  if (!ValidatePreparedClose(key) || close_->application_committing)
    return false;
  close_->application_committing = true;
  CheckNextClose(close_->serial);
  return true;
}

inline bool PinnedPrivateTabPages::RequestTabClose(PrivateWindowKey key,
                                                   const base::Uuid& id) {
  return key == key_ && CanInteract() && Find(id) && BeginClose(false, {id});
}

inline bool PinnedPrivateTabPages::RequestWindowClose(PrivateWindowKey key) {
  if (key != key_ || close_ || !OwnsWindow())
    return false;
  std::vector<base::Uuid> ids;
  if (selected_ && Find(*selected_))
    ids.push_back(*selected_);
  for (const auto& [id, tab] : pages_) {
    if (selected_ != id)
      ids.push_back(id);
  }
  return BeginClose(true, std::move(ids));
}

inline bool PinnedPrivateTabPages::BeginClose(bool whole_window,
                                              std::vector<base::Uuid> ids) {
  CloseTransaction request{++close_serial_, whole_window, {}};
  for (const auto& id : ids) {
    const auto* tab = Find(id);
    if (!tab || tab->page->IsBeingDestroyed() ||
        (!tab->page->IsCrashed() &&
         tab->page->GetController().GetPendingEntry()))
      return false;
    auto* frame = tab->page->GetPrimaryMainFrame();
    if (!frame)
      return false;
    request.targets.push_back({id, tab->page->GetWeakPtr(),
                               frame->GetWeakDocumentPtr(),
                               tab->page->IsCrashed()});
  }
  CancelCommand();
  close_ = std::move(request);
  if (!whole_window && ids.size() > 1) {
    // A pane that already consented must stay read-only while another waits.
    for (const auto& target : close_->targets)
      close_->input.emplace(target.id,
                            target.page->IgnoreInputEvents(std::nullopt));
  }
  if (!base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&PinnedPrivateTabPages::CheckNextClose,
                                    weak_.GetWeakPtr(), close_serial_))) {
    close_.reset();
    return false;
  }
  return true;
}

inline void PinnedPrivateTabPages::CancelClose(uint64_t serial) {
  if (!close_ || close_->serial != serial || close_->unloading || !OwnsWindow())
    return;
  auto ready = std::move(close_->application_ready);
  close_.reset();
  const auto notify = callbacks_.close_refused;
  const auto key = key_;
  if (ready)
    std::move(ready).Run(false);
  notify.Run(key);
}

inline void PinnedPrivateTabPages::CheckNextClose(uint64_t serial) {
  if (!close_ || close_->serial != serial || close_->waiting ||
      close_->unloading || !OwnsWindow())
    return;
  if (close_->application_key) {
    const auto weak = weak_.GetWeakPtr();
    const auto stamp = callbacks_.application_quit_stamp.Run();
    if (!weak || !close_ || close_->serial != serial)
      return;
    if (!stamp || *stamp != close_->application_stamp) {
      CancelClose(serial);
      return;
    }
  }
  for (const auto& target : close_->targets) {
    if (!CloseTargetMatches(target)) {
      CancelClose(serial);
      return;
    }
  }
  while (close_->next < close_->targets.size()) {
    const auto& target = close_->targets[close_->next];
    if (!target.crashed &&
        target.page->NeedToFireBeforeUnloadOrUnloadEvents()) {
      close_->waiting = true;
      target.page->DispatchBeforeUnload(false);
      return;
    }
    ++close_->next;
  }
  if (close_->application_key && !close_->application_committing) {
    close_->application_prepared = true;
    auto ready = std::move(close_->application_ready);
    if (ready)
      std::move(ready).Run(true);
    return;
  }
  if (!close_->whole_window) {
    const auto weak = weak_.GetWeakPtr();
    const bool saved =
        close_->split_close
            ? callbacks_.split.Run(*close_->split_close, true)
            : callbacks_.commit_consented_close.Run(close_->targets.front().id);
    if (!weak || !close_ || close_->serial != serial)
      return;
    if (!saved) {
      CancelClose(serial);
      return;
    }
  }
  close_->unloading = true;
  const bool whole_window = close_->whole_window;
  const auto targets = close_->targets;
  for (const auto& target : targets)
    retiring_.insert(pages_.extract(target.id));
  const auto weak = weak_.GetWeakPtr();
  if (!whole_window)
    RefreshSelection();
  if (!weak)
    return;
  if (retiring_.empty()) {
    FinishRetirement();
    return;
  }
  // CloseContents posts actual destruction so the delegate does not destroy its
  // caller.
  for (const auto& target : targets) {
    if (!weak || !close_ || close_->serial != serial || !OwnsWindow())
      return;
    const auto found = retiring_.find(target.id);
    if (!target.page || found == retiring_.end() ||
        found->second->page.get() != target.page.get())
      continue;
    if (target.page->IsCrashed())
      CloseContents(target.page.get());
    else
      target.page->ClosePage();
  }
}

inline void PinnedPrivateTabPages::BeforeUnloadFired(
    content::WebContents* page,
    bool proceed,
    bool* proceed_to_fire_unload) {
  *proceed_to_fire_unload = false;
  if (!close_ || !close_->waiting || close_->unloading ||
      close_->targets[close_->next].page.get() != page || !OwnsWindow()) {
    return;
  }
  close_->waiting = false;
  if (!proceed || !CloseTargetMatches(close_->targets[close_->next])) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&PinnedPrivateTabPages::CancelClose,
                                  weak_.GetWeakPtr(), close_->serial));
    return;
  }
  ++close_->next;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&PinnedPrivateTabPages::CheckNextClose,
                                weak_.GetWeakPtr(), close_->serial));
}

inline void PinnedPrivateTabPages::CloseContents(content::WebContents* page) {
  if (!close_ || !close_->unloading || !OwnsWindow())
    return;
  for (const auto& [id, tab] : retiring_) {
    if (tab->page.get() == page) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&PinnedPrivateTabPages::Retire, weak_.GetWeakPtr(),
                         close_->serial, id, page->GetWeakPtr()));
      return;
    }
  }
}

inline void PinnedPrivateTabPages::Retire(
    uint64_t serial,
    base::Uuid id,
    base::WeakPtr<content::WebContents> page) {
  if (!close_ || close_->serial != serial || !close_->unloading ||
      !OwnsWindow())
    return;
  auto item = retiring_.find(id);
  if (!page || item == retiring_.end() ||
      item->second->page.get() != page.get())
    return;
  const auto weak = weak_.GetWeakPtr();
  if (callbacks_.detach)
    callbacks_.detach.Run(page.get());
  else if (view_ && view_->web_contents() == page.get())
    view_->SetWebContents(nullptr);
  if (!weak || !page || !close_ || close_->serial != serial || !OwnsWindow())
    return;
  item = retiring_.find(id);
  if (item == retiring_.end() || item->second->page.get() != page.get())
    return;
  page->SetDelegate(nullptr);
  close_->input.erase(id);
  retiring_.erase(item);
  if (retiring_.empty())
    FinishRetirement();
}

inline void PinnedPrivateTabPages::FinishRetirement() {
  const bool whole_window = close_->whole_window;
  close_.reset();
  const auto notify =
      whole_window ? callbacks_.close_window : callbacks_.changed;
  notify.Run(key_);
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_TAB_PAGES_H_
