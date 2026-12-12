#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_PAGE_FADE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_PAGE_FADE_H_

#include <windows.h>

#include <cstdint>
#include <memory>
#include <utility>

#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/time/time.h"
#include "ui/aura/window.h"
#include "ui/compositor/compositor.h"
#include "ui/compositor/layer.h"
#include "ui/compositor/layer_animator.h"
#include "ui/compositor/scoped_layer_animation_settings.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/animation/linear_animation.h"
#include "ui/gfx/geometry/cubic_bezier.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"

namespace aven {

// Library retirement disables input immediately and keeps the mounted native
// viewport covered. The owner keeps the input and accessibility scope locks.
class PinnedLibraryPageFade {
 public:
  PinnedLibraryPageFade();
  ~PinnedLibraryPageFade();

  bool PrepareBounds(views::Widget& widget,
                     HWND owner,
                     bool visible,
                     bool library,
                     const RECT& desired,
                     base::RepeatingCallback<bool()> owns) {
    if (!visible || (!disabled_ && !waiting_ && !painting_))
      return true;
    const auto lifetime = weak_.GetWeakPtr();
    if (!owns || !owns.Run() || !lifetime)
      return false;
    const HWND viewport = views::HWNDForWidget(&widget);
    RECT current{};
    if (viewport && GetWindowRect(viewport, &current)) {
      SetLastError(ERROR_SUCCESS);
      const bool mapped =
          MapWindowPoints(nullptr, owner, reinterpret_cast<POINT*>(&current),
                          2) ||
          GetLastError() == ERROR_SUCCESS;
      if (mapped && EqualRect(&current, &desired))
        return true;
    }
    // A return at different bounds must be covered before placement.
    return Apply(widget, owner, false, true, std::move(owns), {}, true);
  }

  bool Apply(views::Widget& widget,
             HWND owner,
             bool visible,
             bool library,
             base::RepeatingCallback<bool()> owns,
             base::OnceClosure presented = {},
             bool immediate = false) {
    const auto lifetime = weak_.GetWeakPtr();
    auto* native = widget.GetNativeWindow();
    auto* layer = native ? native->layer() : nullptr;
    const bool rebound = widget_.get() == &widget && owner_ == owner &&
                         viewport_ == views::HWNDForWidget(&widget) &&
                         GetParent(viewport_) == owner && layer_ != layer;
    if (widget_.get() != &widget || owner_ != owner || layer_ != layer) {
      const bool disabled = rebound && disabled_;
      const bool enabled = enabled_;
      const bool waiting = rebound && waiting_;
      Reset();
      widget_ = widget.GetWeakPtr();
      owner_ = owner;
      viewport_ = views::HWNDForWidget(&widget);
      layer_ = layer;
      owns_ = std::move(owns);
      visible_ = widget.IsVisible();
      disabled_ = disabled;
      enabled_ = enabled;
      waiting_ = waiting;
      GetClientRect(owner_, &client_);
    }
    if (!Current())
      return false;
    RECT client{};
    if (!GetClientRect(owner_, &client))
      return Settle(false);
    const bool resized = !EqualRect(&client_, &client);
    client_ = client;
    const bool changed = visible_ != visible || rebound;
    const bool await_frame = visible && presented && (disabled_ || waiting_);
    const bool animate = !immediate && !resized && IsWindowVisible(owner_) &&
                         IsWindowEnabled(owner_) && !IsIconic(owner_) &&
                         views::Widget::IsWindowCompositingSupported() &&
                         gfx::Animation::ShouldRenderRichAnimation();
    visible_ = visible;
    if (!visible && library) {
      painting_ = widget_->IsVisible();
      if (!disabled_) {
        enabled_ = IsWindowEnabled(viewport_) != FALSE;
        disabled_ = true;
        EnableWindow(viewport_, FALSE);
        if (!lifetime || !Current())
          return false;
      }
    }
    if (!visible && !library) {
      const bool pending_frame = disabled_ || waiting_;
      if (!Settle(false) || !lifetime)
        return false;
      const auto generation = generation_;
      if (!RestoreInput() || !lifetime || generation != generation_ ||
          visible_ || disabled_)
        return false;
      waiting_ = pending_frame;
      return true;
    }
    if (!animate)
      return !visible && library
                 ? KeepCovered()
                 : Settle(visible, await_frame ? std::move(presented)
                                               : base::OnceClosure());
    if (visible && waiting_) {
      RECT bounds{};
      if (!ReadBounds(bounds))
        return Settle(false);
      if (completion_) {
        presentation_bounds_ = bounds;
        presented_ = std::move(presented);
      } else if (!EqualRect(&presentation_bounds_, &bounds)) {
        return Settle(true, std::move(presented), opacity_from_);
      }
    }
    if (!changed)
      return lifetime && MatchesVisibility();

    const float from = layer_->opacity();
    CancelCompletion();
    const uint64_t generation = generation_;
    if (visible) {
      return Settle(true,
                    await_frame ? std::move(presented) : base::OnceClosure(),
                    await_frame ? from : 1.f);
    } else if (!painting_) {
      return Settle(false);
    }
    opacity_from_ = from;
    if (from == (visible ? 1.f : 0.f)) {
      Complete(generation);
      return lifetime && MatchesVisibility();
    }
    StartMotion();
    return lifetime && MatchesVisibility();
  }

  bool Settle(bool visible,
              base::OnceClosure presented = {},
              float from = 1.f) {
    const auto lifetime = weak_.GetWeakPtr();
    CancelCompletion();
    const uint64_t generation = generation_;
    visible_ = visible;
    painting_ = false;
    waiting_ = visible && presented;
    opacity_from_ = from;
    if (!Current() || generation != generation_ || visible_ != visible)
      return false;
    if (!visible) {
      widget_->Hide();
      if (!lifetime || !Current() || generation != generation_ ||
          visible_ != visible)
        return false;
    }
    if (waiting_) {
      auto* compositor = layer_->GetCompositor();
      if (!compositor || !ReadBounds(presentation_bounds_)) {
        Settle(false);
        return false;
      }
      compositor->RequestSuccessfulPresentationTimeForNextFrame(
          base::BindOnce(&PinnedLibraryPageFade::DidPresent, weak_.GetWeakPtr(),
                         generation_, compositor, std::move(presented)));
      compositor->ScheduleFullRedraw();
    }
    {
      ui::ScopedLayerAnimationSettings settings(layer_->GetAnimator());
      settings.SetTransitionDuration(base::TimeDelta());
      settings.SetPreemptionStrategy(
          ui::LayerAnimator::IMMEDIATELY_SET_NEW_TARGET);
      widget_->SetOpacity(waiting_ ? opacity_from_ : 1.f);
    }
    if (!lifetime || !Current() || generation != generation_ ||
        visible_ != visible)
      return false;
    if (visible) {
      if (!widget_->IsVisible()) {
        if (!widget_->GetFocusManager() || !widget_->widget_delegate())
          return false;
        widget_->ShowInactive();
        if (!lifetime || !Current() || generation != generation_ ||
            visible_ != visible)
          return false;
      }
      if (!RestoreInput() || !lifetime || generation != generation_ ||
          visible_ != visible)
        return false;
    }
    return lifetime && generation == generation_ && visible_ == visible &&
           MatchesVisibility();
  }

  void Reset() {
    CancelCompletion();
    widget_.reset();
    owns_.Reset();
    owner_ = viewport_ = nullptr;
    layer_ = nullptr;
    client_ = {};
    painting_ = disabled_ = false;
  }

  bool covered() {
    return Current() && !visible_ && disabled_ && !completion_ &&
           layer_->opacity() == 0;
  }
  bool painting() { return painting_ && Current(); }
  bool ready() const { return !waiting_; }

  bool InputEnabled(views::Widget& widget) const {
    const auto viewport = views::HWNDForWidget(&widget);
    return disabled_ && widget_.get() == &widget && viewport_ == viewport &&
                   GetParent(viewport) == owner_
               ? enabled_
               : IsWindowEnabled(viewport) != FALSE;
  }

  bool ContinueInputHold(views::Widget& widget, bool enabled) {
    if (!disabled_ || widget_.get() != &widget || !Current())
      return false;
    const auto lifetime = weak_.GetWeakPtr();
    const auto generation = generation_;
    enabled_ = enabled;
    EnableWindow(viewport_, FALSE);
    return lifetime && generation_ == generation && disabled_ && Current();
  }

 private:
  class Completion final : public gfx::LinearAnimation,
                           public std::enable_shared_from_this<Completion> {
   public:
    Completion(base::RepeatingCallback<void(double)> progressed,
               base::RepeatingClosure completed);
    ~Completion() override;
    void Cancel() {
      canceled_ = true;
      Stop();
    }

   private:
    void AnimateToState(double state) override;
    void Step(base::TimeTicks time_now) override;
    const base::RepeatingCallback<void(double)> progressed_;
    const base::RepeatingClosure completed_;
    bool canceled_ = false;
  };

  bool Current() {
    const auto lifetime = weak_.GetWeakPtr();
    const auto owns = owns_;
    if (!owns || !owns.Run() || !lifetime || !widget_ || widget_->IsClosed())
      return false;
    const auto* native = widget_->GetNativeWindow();
    DWORD process = 0;
    return native && native->layer() == layer_ && viewport_ &&
           views::HWNDForWidget(widget_.get()) == viewport_ &&
           GetParent(viewport_) == owner_ &&
           GetWindowThreadProcessId(viewport_, &process) ==
               GetCurrentThreadId() &&
           process == GetCurrentProcessId();
  }

  bool MatchesVisibility() {
    if (!Current())
      return false;
    const bool expected = visible_ || painting_;
    return widget_->GetNativeWindow()->TargetVisibility() == expected &&
           ((GetWindowLongPtrW(viewport_, GWL_STYLE) & WS_VISIBLE) != 0) ==
               expected;
  }

  void CancelCompletion() {
    ++generation_;
    waiting_ = false;
    if (completion_)
      completion_->Cancel();
    completion_.reset();
    presented_.Reset();
  }

  bool ReadBounds(RECT& bounds) {
    if (!GetWindowRect(viewport_, &bounds))
      return false;
    SetLastError(ERROR_SUCCESS);
    return MapWindowPoints(nullptr, owner_, reinterpret_cast<POINT*>(&bounds),
                           2) ||
           GetLastError() == ERROR_SUCCESS;
  }

  void DidPresent(uint64_t generation,
                  ui::Compositor* compositor,
                  base::OnceClosure presented,
                  const viz::FrameTimingDetails&) {
    if (generation != generation_ || !waiting_ || !visible_ || !Current() ||
        layer_->GetCompositor() != compositor)
      return;
    RECT bounds{}, client{};
    if (!ReadBounds(bounds) || !EqualRect(&presentation_bounds_, &bounds) ||
        !GetClientRect(owner_, &client) || !EqualRect(&client_, &client))
      return;
    if (opacity_from_ < 1) {
      if (gfx::Animation::ShouldRenderRichAnimation() &&
          IsWindowVisible(owner_) && IsWindowEnabled(owner_) &&
          !IsIconic(owner_)) {
        presented_ = std::move(presented);
        StartMotion();
      } else {
        Settle(true, std::move(presented));
      }
      return;
    }
    waiting_ = false;
    std::move(presented).Run();
  }

  bool KeepCovered() {
    const auto lifetime = weak_.GetWeakPtr();
    CancelCompletion();
    visible_ = false;
    if (!Current())
      return false;
    painting_ = widget_->IsVisible();
    if (!painting_)
      return Settle(false);
    {
      ui::ScopedLayerAnimationSettings settings(layer_->GetAnimator());
      settings.SetTransitionDuration(base::TimeDelta());
      settings.SetPreemptionStrategy(
          ui::LayerAnimator::IMMEDIATELY_SET_NEW_TARGET);
      widget_->SetOpacity(0.f);
    }
    return lifetime && MatchesVisibility();
  }

  bool RestoreInput() {
    if (!Current())
      return false;
    const auto lifetime = weak_.GetWeakPtr();
    if (std::exchange(disabled_, false))
      EnableWindow(viewport_, enabled_);
    return lifetime && Current();
  }

  void StartMotion() {
    auto completion = std::make_shared<Completion>(
        base::BindRepeating(&PinnedLibraryPageFade::Progress,
                            weak_.GetWeakPtr(), generation_),
        base::BindRepeating(&PinnedLibraryPageFade::Complete,
                            weak_.GetWeakPtr(), generation_));
    completion_ = completion;
    completion->Start();
  }

  void Progress(uint64_t generation, double state) {
    if (generation != generation_ || !Current())
      return;
    if (!gfx::Animation::ShouldRenderRichAnimation()) {
      Complete(generation);
      return;
    }
    const float target = visible_ ? 1.f : 0.f;
    const float opacity =
        opacity_from_ + (target - opacity_from_) * curve_.Solve(state);
    ui::ScopedLayerAnimationSettings settings(layer_->GetAnimator());
    settings.SetTransitionDuration(base::TimeDelta());
    settings.SetPreemptionStrategy(
        ui::LayerAnimator::IMMEDIATELY_SET_NEW_TARGET);
    widget_->SetOpacity(opacity);
  }

  void Complete(uint64_t generation) {
    if (generation != generation_ || !Current())
      return;
    if (visible_) {
      auto presented = std::move(presented_);
      Settle(true, std::move(presented));
    } else if (painting_) {
      // Keep the HWND/compositor alive; return must not expose a cold Show.
      KeepCovered();
    }
  }

  base::WeakPtr<views::Widget> widget_;
  base::RepeatingCallback<bool()> owns_;
  HWND owner_ = nullptr, viewport_ = nullptr;
  raw_ptr<ui::Layer> layer_ = nullptr;
  RECT client_{}, presentation_bounds_{};
  bool visible_ = false, painting_ = false, waiting_ = false;
  bool disabled_ = false, enabled_ = false;
  uint64_t generation_ = 0;
  float opacity_from_ = 1.f;
  const gfx::CubicBezier curve_{0.32, 0.72, 0, 1};
  std::shared_ptr<Completion> completion_;
  base::OnceClosure presented_;
  base::WeakPtrFactory<PinnedLibraryPageFade> weak_{this};
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_PAGE_FADE_H_
