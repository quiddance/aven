#ifndef AVEN_WINDOWS_CHROMIUM_PRIVATE_SPLIT_BOARD_H_
#define AVEN_WINDOWS_CHROMIUM_PRIVATE_SPLIT_BOARD_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <optional>
#include <span>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/page_loading_badge.h"
#include "aven_desktop/split_resizing.h"
#include "aven_desktop/split_selection_overlay.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/timer/timer.h"
#include "content/public/browser/web_contents.h"
#include "chrome/browser/profiles/profile.h"
#include "ui/compositor/layer.h"
#include "ui/color/color_id.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/geometry/cubic_bezier.h"
#include "ui/views/border.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/controls/label.h"
#include "ui/views/background.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/view.h"

namespace aven {

// Views are stable slots in the existing private widget. WebContents ownership
// always remains in PinnedPrivateTabPages and its one verified OTR context.
class PrivateSplitBoard final : public views::View {
 public:
  PrivateSplitBoard(
      Profile& profile,
      base::RepeatingCallback<void(content::WebContents*)> focused,
      base::RepeatingClosure geometry_changed = {})
      : profile_(profile),
        focused_(std::move(focused)),
        geometry_changed_(std::move(geometry_changed)) {
    for (auto& slot : slots_) {
      slot.frame = AddChildView(std::make_unique<views::View>());
      slot.frame->SetPaintToLayer();
      slot.frame->layer()->SetFillsBoundsOpaquely(false);
      slot.web =
          slot.frame->AddChildView(std::make_unique<views::WebView>(&profile));
      slot.web->SetPaintToLayer();
      slot.web->layer()->SetFillsBoundsOpaquely(false);
      slot.web->layer()->SetRoundedCornerRadius(
          gfx::RoundedCornersF(desktop::appearance::kPageCornerRadius));
      PageLoadingBadge::Install(*slot.web);
      slot.selection =
          slot.frame->AddChildView(std::make_unique<SplitSelectionOverlay>());
      slot.focus = slot.web->AddWebContentsFocusedCallback(base::BindRepeating(
          [](base::WeakPtr<PrivateSplitBoard> board, views::WebView* view) {
            if (board && view->web_contents() && board->focused_)
              board->focused_.Run(view->web_contents());
          },
          weak_.GetWeakPtr()));
      slot.frame->SetVisible(false);
    }
    placeholder_ =
        AddChildView(std::make_unique<views::Label>(u"Drop Tab Here"));
    placeholder_->SetCanProcessEventsWithinSubtree(false);
    placeholder_->GetViewAccessibility().SetIsIgnored(true);
    placeholder_->SetBackground(views::CreateRoundedRectBackground(
        ui::kColorSysSurface, desktop::appearance::kPageCornerRadius, 1));
    placeholder_->SetBorder(views::CreateRoundedRectBorder(
        1, desktop::appearance::kPageCornerRadius, ui::kColorSysPrimary));
    placeholder_->SetVisible(false);
    order_ = {0};  // The legacy/first-tab path gets its own empty initial slot.
    slots_[0].frame->SetVisible(true);
  }

  views::WebView* selected_view() const {
    if (has_selection_) {
      auto* selected = selected_.get();
      if (!selected)
        return nullptr;
      for (const auto& slot : slots_) {
        if (slot.web->web_contents() == selected)
          return slot.web;
      }
      return nullptr;
    }
    return slots_[0].web;
  }

  std::vector<content::WebContents::ScopedIgnoreInputEvents> HoldInput() {
    std::vector<content::WebContents::ScopedIgnoreInputEvents> holds;
    const auto lifetime = weak_.GetWeakPtr();
    for (const auto& slot : slots_) {
      auto* page = slot.web->web_contents();
      if (!page)
        continue;
      if (page->IsBeingDestroyed() || page->GetBrowserContext() != &*profile_)
        return {};
      holds.push_back(page->IgnoreInputEvents(std::nullopt));
      if (!lifetime)
        return {};
    }
    return holds;
  }

  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>
  HoldAccessibility() {
    std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>> holds;
    const auto lifetime = weak_.GetWeakPtr();
    for (const auto& slot : slots_) {
      auto* page = slot.web->web_contents();
      if (!page)
        continue;
      if (page->IsBeingDestroyed() || page->GetBrowserContext() != &*profile_)
        return {};
      auto hold = slot.web->DisconnectWebContentsAccessibility();
      if (!hold || !lifetime)
        return {};
      holds.push_back(std::move(hold));
    }
    return holds;
  }

  void Block(bool blocked) {
    blocked_ = blocked;
    for (auto& slot : slots_) {
      auto* page = slot.web->web_contents();
      if (blocked && page && slot.frame->GetVisible()) {
        if (!slot.input)
          slot.input.emplace(page->IgnoreInputEvents(std::nullopt));
        if (!slot.ax)
          slot.ax = slot.web->DisconnectWebContentsAccessibility();
      } else {
        slot.ax.reset();
        slot.input.reset();
      }
    }
  }
  bool blocked() const { return blocked_; }

  void SetSizing(SplitSizing sizing) {
    if (sizing_ == sizing)
      return;
    sizing_ = sizing;
    Arrange(false);
  }

  bool Present(std::span<content::WebContents* const> pages,
               std::optional<SplitLayout> layout,
               content::WebContents* selected,
               bool animate) {
    if (pages.size() > kSplitLimit ||
        (pages.empty() ? selected != nullptr : !selected) ||
        (layout
             ? SplitFrames(gfx::Rect(100, 100), *layout).size() != pages.size()
             : pages.size() > 1))
      return false;
    std::vector<size_t> order;
    std::array<bool, kSplitLimit> taken{};
    for (auto* page : pages) {
      if (!page || page->GetBrowserContext() != &*profile_ ||
          page->IsBeingDestroyed() || std::ranges::count(pages, page) != 1)
        return false;
      auto slot = std::ranges::find_if(slots_, [page](const Slot& item) {
        return item.web->web_contents() == page;
      });
      if (slot == slots_.end()) {
        slot = std::ranges::find_if(slots_, [&](const Slot& item) {
          const auto index = static_cast<size_t>(&item - slots_.data());
          return !taken[index] &&
                 std::ranges::find(pages, item.web->web_contents()) ==
                     pages.end();
        });
      }
      if (slot == slots_.end())
        return false;
      const auto index = static_cast<size_t>(slot - slots_.begin());
      taken[index] = true;
      order.push_back(index);
    }
    if (selected && std::ranges::find(pages, selected) == pages.end())
      return false;
    const auto lifetime = weak_.GetWeakPtr();
    for (size_t index = 0; index < slots_.size(); ++index) {
      if (!taken[index] && slots_[index].web->web_contents()) {
        slots_[index].ax.reset();
        slots_[index].input.reset();
        slots_[index].web->SetWebContents(nullptr);
      }
      if (!lifetime)
        return false;
    }
    for (size_t index = 0; index < order.size(); ++index) {
      auto& slot = slots_[order[index]];
      if (slot.web->web_contents() != pages[index]) {
        slot.ax.reset();
        slot.input.reset();
        slot.web->SetWebContents(pages[index]);
      }
      if (!lifetime)
        return false;
    }
    placeholder_->SetVisible(false);
    adding_ = false;
    order_ = std::move(order);
    layout_ = layout;
    selected_ = selected ? selected->GetWeakPtr() : nullptr;
    has_selection_ = selected != nullptr;
    for (size_t index = 0; index < slots_.size(); ++index) {
      auto& slot = slots_[index];
      slot.frame->SetVisible(taken[index]);
      slot.web->SetVisible(taken[index]);
      slot.selection->SetVisible(layout &&
                                 slot.web->web_contents() == selected);
    }
    Block(blocked_);
    Arrange(animate);
    return !!lifetime;
  }

  bool Preview(std::span<content::WebContents* const> pages,
               SplitLayout layout,
               content::WebContents* moving) {
    const auto frames = SplitFrames(GetLocalBounds(), layout);
    if (pages.size() != frames.size() || pages.size() < 2 ||
        pages.size() > kSplitLimit || !moving)
      return false;
    std::array<gfx::Rect, kSplitLimit> target{};
    bool incoming = true;
    size_t visible = 0;
    for (size_t slot = 0; slot < slots_.size(); ++slot) {
      if (!slots_[slot].frame->GetVisible())
        continue;
      auto* page = slots_[slot].web->web_contents();
      const auto member = std::ranges::find(pages, page);
      if (!page || member == pages.end())
        return false;
      target[slot] = frames[member - pages.begin()];
      incoming &= page != moving;
      ++visible;
    }
    if (pages.size() != visible + incoming)
      return false;
    const auto destination = std::ranges::find(pages, moving);
    if (destination == pages.end())
      return false;
    adding_ = false;
    placeholder_->SetText(u"Drop Tab Here");
    placeholder_->SetVisible(incoming);
    if (incoming)
      placeholder_->SetBoundsRect(frames[destination - pages.begin()]);
    Animate(target, true);
    return true;
  }

  bool PreviewAdd(bool animate = true) {
    const auto count = order_.size();
    if (count < 1 || count >= kSplitLimit)
      return false;
    // Matches shared SplitLayout.automatic(tileCount:) without a viewport,
    // which is also the desktop Core add-pane commit policy.
    const auto layout = count == 1   ? SplitLayout::kSideBySide
                        : count == 2 ? SplitLayout::kColumns
                                     : SplitLayout::kGrid;
    bounds_ = GetLocalBounds();
    adding_ = true;
    const auto frames = SplitFrames(bounds_, layout);
    std::array<gfx::Rect, kSplitLimit> target{};
    for (size_t index = 0; index < count; ++index)
      target[order_[index]] = frames[index];
    placeholder_->SetText(u"Add a Tab");
    placeholder_->SetBoundsRect(frames.back());
    placeholder_->SetVisible(true);
    Animate(target, animate);
    return true;
  }

  void Detach(content::WebContents* page) {
    for (auto& slot : slots_) {
      if (slot.web->web_contents() == page) {
        slot.ax.reset();
        slot.input.reset();
        slot.web->SetWebContents(nullptr);
        slot.frame->SetVisible(false);
      }
    }
    if (selected_.get() == page)
      selected_.reset();
  }

  gfx::Rect WebFrame(content::WebContents* page) const {
    for (const auto& slot : slots_) {
      if (slot.web->web_contents() == page && slot.frame->GetVisible()) {
        auto bounds = slot.web->bounds();
        bounds.Offset(slot.frame->x(), slot.frame->y());
        return bounds;
      }
    }
    return {};
  }

  gfx::Rect Frame(content::WebContents* page) const {
    for (const auto& slot : slots_) {
      if (slot.web->web_contents() == page && slot.frame->GetVisible())
        return slot.frame->bounds();
    }
    return {};
  }

  void Layout(PassKey) override {
    if (bounds_ != GetLocalBounds()) {
      if (adding_)
        PreviewAdd(false);
      else
        Arrange(false);  // User resize tracks actual client bounds immediately.
    }
    LayoutSuperclass<views::View>(this);
    if (geometry_changed_)
      geometry_changed_.Run();
  }

 private:
  struct Slot {
    raw_ptr<views::View> frame;
    raw_ptr<views::WebView> web;
    raw_ptr<SplitSelectionOverlay> selection;
    base::CallbackListSubscription focus;
    std::optional<content::WebContents::ScopedIgnoreInputEvents> input;
    std::unique_ptr<views::WebView::ScopedAxDisconnectLock> ax;
  };

  void Apply(const std::array<gfx::Rect, kSplitLimit>& frames) {
    const auto lifetime = weak_.GetWeakPtr();
    for (size_t index = 0; index < slots_.size(); ++index) {
      auto& slot = slots_[index];
      if (!slot.frame->GetVisible())
        continue;
      slot.frame->SetBoundsRect(frames[index]);
      if (!lifetime)
        return;
      auto page = slot.frame->GetLocalBounds();
      slot.web->SetBoundsRect(page);
      if (!lifetime)
        return;
      slot.selection->SetBoundsRect(page);
      if (!lifetime)
        return;
    }
  }

  void Arrange(bool animate) {
    bounds_ = GetLocalBounds();
    const auto frames = layout_ ? ResizedSplitFrames(bounds_, *layout_, sizing_)
                                : std::vector<gfx::Rect>{bounds_};
    std::array<gfx::Rect, kSplitLimit> target{};
    for (size_t index = 0; index < order_.size() && index < frames.size();
         ++index)
      target[order_[index]] = frames[index];
    Animate(target, animate);
  }

  void Animate(const std::array<gfx::Rect, kSplitLimit>& target, bool animate) {
    if (motion_.IsRunning() && target == to_)
      return;
    motion_.Stop();
    to_ = target;
    for (size_t index = 0; index < slots_.size(); ++index)
      from_[index] = slots_[index].frame->bounds();
    if (!animate || from_ == to_ ||
        !gfx::Animation::ShouldRenderRichAnimation()) {
      Apply(to_);
      return;
    }
    started_ = base::TimeTicks::Now();
    motion_.Start(
        FROM_HERE, base::Milliseconds(16),
        base::BindRepeating(&PrivateSplitBoard::Tick, weak_.GetWeakPtr()));
  }

  void Tick() {
    const double progress =
        gfx::Animation::ShouldRenderRichAnimation()
            ? std::clamp(
                  (base::TimeTicks::Now() - started_).InMillisecondsF() / 160.0,
                  0.0, 1.0)
            : 1;
    const double eased = gfx::CubicBezier(0, 0, 0.58, 1).Solve(progress);
    std::array<gfx::Rect, kSplitLimit> frames;
    for (size_t index = 0; index < slots_.size(); ++index) {
      const auto& a = from_[index];
      const auto& b = to_[index];
      const auto mix = [eased](int x, int y) {
        return static_cast<int>(std::lround(x + (y - x) * eased));
      };
      frames[index] =
          gfx::Rect(mix(a.x(), b.x()), mix(a.y(), b.y()),
                    mix(a.width(), b.width()), mix(a.height(), b.height()));
    }
    const auto lifetime = weak_.GetWeakPtr();
    Apply(frames);
    if (lifetime && progress == 1)
      motion_.Stop();
  }

  const raw_ref<Profile> profile_;
  base::RepeatingCallback<void(content::WebContents*)> focused_;
  base::RepeatingClosure geometry_changed_;
  SplitSizing sizing_;
  std::array<Slot, kSplitLimit> slots_;
  raw_ptr<views::Label> placeholder_ = nullptr;
  std::vector<size_t> order_;
  std::optional<SplitLayout> layout_;
  base::WeakPtr<content::WebContents> selected_;
  bool has_selection_ = false, blocked_ = false, adding_ = false;
  gfx::Rect bounds_;
  std::array<gfx::Rect, kSplitLimit> from_{}, to_{};
  base::TimeTicks started_;
  base::RepeatingTimer motion_;
  base::WeakPtrFactory<PrivateSplitBoard> weak_{this};
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PRIVATE_SPLIT_BOARD_H_
