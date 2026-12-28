#ifndef AVEN_WINDOWS_WINUI_PRIVATE_SPLIT_SURFACE_H_
#define AVEN_WINDOWS_WINUI_PRIVATE_SPLIT_SURFACE_H_

#include "SidebarSpaces.h"
#include "SplitBoard.h"
#include "SplitResizeControls.h"

namespace aven::winui {

// Private presentation is a client of the existing sidebar and pane controls.
// It holds copied display rows and callbacks, never a regular workspace/store.
class PrivateSplitSurface {
 public:
  PrivateSplitSurface(const SidebarStyle& style,
                      HWND owner,
                      uint64_t generation,
                      PrivateSplitCallbacks callbacks,
                      Grid root,
                      std::function<bool()> available,
                      std::function<void()> new_tab,
                      std::function<void()> dismiss)
      : owner_(owner),
        generation_(generation),
        callbacks_(callbacks),
        root_(root),
        available_(std::move(available)),
        board_(style),
        resize_(style),
        sidebar_(
            style,
            [](auto, auto, auto) {},
            std::move(new_tab),
            [] { return false; },
            [](bool) {},
            {},
            false,
            nullptr) {
    sidebar_.SetPrivateMode();
    SplitActions actions;
    actions.query = [this](const auto& id, uint64_t row, auto action,
                           const auto& value) {
      return Available() && !GetCapture() &&
             callbacks_.query(callbacks_.context, owner_, id.c_str(), row,
                              action, value.c_str());
    };
    actions.prepare = [this](const auto& id, uint64_t row, auto action,
                             const auto& value) {
      return Available() && !GetCapture()
                 ? callbacks_.prepare(callbacks_.context, owner_, id.c_str(),
                                      row, action, value.c_str())
                 : 0;
    };
    actions.commit = [this](uint64_t token) {
      return Available() && !GetCapture() &&
             callbacks_.commit(callbacks_.context, owner_, token);
    };
    actions.can_commit = [this] { return Available() && !GetCapture(); };
    actions.dismiss = std::move(dismiss);
    board_.Bind(actions);
    sidebar_.BindPinnedSplit(actions);
    sidebar_.BindPinnedOrdinaryTabReorder(
        {this,
         [](void* context) {
           return static_cast<PrivateSplitSurface*>(context)->generation_;
         },
         [](void*, const OrdinaryTabReorder&) { return false; }},
        [this] { return Available(); },
        [&style] { return style.address().Color(); });
    sidebar_.BindPinnedSidebarPlacement(
        [](const auto&, uint64_t) {
          return std::optional(
              std::vector<std::pair<std::string, std::wstring>>{});
        },
        [this](const auto& id, uint64_t ticket, PinnedTabPlacement placement,
               const auto& anchor) {
          return Available()
                     ? callbacks_.placement(
                           callbacks_.context, owner_, id.c_str(), ticket,
                           static_cast<int32_t>(placement), anchor.c_str())
                     : 0;
        },
        actions.commit, actions.can_commit);
    SplitDropActions drop;
    drop.screen =
        [this](const UIElement& element,
               Windows::Foundation::Point point) -> std::optional<POINT> {
      if (!Available() || !element || element.XamlRoot() != root_.XamlRoot())
        return std::nullopt;
      const auto position =
          element.TransformToVisual(root_).TransformPoint(point);
      const auto dpi = GetDpiForWindow(owner_);
      if (!dpi || !std::isfinite(position.X) || !std::isfinite(position.Y))
        return std::nullopt;
      POINT screen{static_cast<LONG>(std::lround(position.X * dpi / 96)),
                   static_cast<LONG>(std::lround(position.Y * dpi / 96))};
      return ClientToScreen(owner_, &screen) ? std::optional(screen)
                                             : std::nullopt;
    };
    drop.preview = [this](const auto& id, uint64_t row, uint64_t serial,
                          POINT point, bool released) {
      return Available()
                 ? callbacks_.preview(callbacks_.context, owner_, id.c_str(),
                                      row, serial, point, released)
                 : 0;
    };
    drop.commit = [this](uint64_t serial, uint64_t token) {
      return Available() && !GetCapture() &&
             callbacks_.drop(callbacks_.context, owner_, serial, token);
    };
    drop.cancel = [this](uint64_t serial) {
      callbacks_.cancel(callbacks_.context, owner_, serial);
    };
    drop.source = [this](const auto& id, uint64_t serial) {
      std::optional<SplitDragSource> result;
      const bool read =
          Available() &&
          callbacks_.source(
              callbacks_.context, owner_, id.c_str(), serial, &result,
              [](void* opaque, const PinnedSplitDragSourceDisplay* value) {
                if (value && value->key && value->profile && value->ticket)
                  *static_cast<std::optional<SplitDragSource>*>(opaque) =
                      SplitDragSource{value->key, value->profile,
                                      value->ticket};
              });
      return read ? result : std::nullopt;
    };
    drop.sidebar = [this](const auto& id, uint64_t serial, int32_t placement,
                          const auto& anchor, uint64_t row, bool released) {
      return Available() ? callbacks_.sidebar(callbacks_.context, owner_,
                                              id.c_str(), serial, placement,
                                              anchor.c_str(), row, released)
                         : 0;
    };
    drop.finished = [this](uint64_t serial, bool) {
      board_.FinishGrip(serial);
    };
    sidebar_.BindSplitDrop(drop);
    board_.BindDrop(drop);
    board_.BindGrip(
        {[this, source = drop.source](const auto& id, const Button& origin,
                                      const Input::PointerRoutedEventArgs& args,
                                      uint64_t serial) {
           const auto info = source(id, serial);
           return info && Available() &&
                  sidebar_.BeginSplitGrip(id, *info, origin, args, serial);
         },
         [this](const auto& args) { sidebar_.TrackSplitGrip(args); },
         [this](const auto& args) { sidebar_.ReleaseSplitGrip(args); },
         [this] { sidebar_.CancelSplitGrip(); }});
  }

  ~PrivateSplitSurface() {
    Cancel();
    lifetime_.reset();
  }
  void BindGhost(SidebarSpaces::DragOverlay present,
                 std::function<void()> hide) {
    sidebar_.BindDragOverlay(std::move(present), std::move(hide));
  }
  void SetNewTabShortcut(const hstring& label) {
    sidebar_.SetNewTabShortcut(label);
  }
  Grid Sidebar() const { return sidebar_.Root(); }
  Canvas Board() const { return board_.Root(); }
  void InterruptSelectedTabReveal() { sidebar_.InterruptReveal(); }
  void Cancel() {
    const auto life = std::weak_ptr<int>(lifetime_);
    InterruptSelectedTabReveal();
    sidebar_.CancelSplitGrip();
    if (life.expired())
      return;
    sidebar_.CancelDrag();
    if (life.expired())
      return;
    board_.ClearControls();
    if (!life.expired())
      resize_.Hide();
  }
  void Block(bool blocked) {
    blocked_ = blocked;
    const auto life = std::weak_ptr<int>(lifetime_);
    if (blocked)
      Cancel();
    if (life.expired())
      return;
    sidebar_.Root().IsHitTestVisible(!blocked);
    resize_.Refresh();
    if (!life.expired())
      callbacks_.blocked(callbacks_.context, owner_, blocked);
  }
  void Theme(Windows::UI::Color color, ElementTheme theme, bool high_contrast) {
    sidebar_.ApplyTheme(color);
    board_.ApplyTheme(color, theme, high_contrast);
  }
  bool Update(std::span<const SidebarRowDisplay> rows,
              std::span<const PinnedSidebarTarget> targets,
              std::span<const PinnedSplitPaneDisplay> panes) {
    tickets_.clear();
    for (const auto& target : targets)
      tickets_.emplace_back(target.id, target.ticket);
    sidebar_.Update(
        rows, targets,
        [this](PinnedSidebarAction action, uint64_t ticket) {
          if (Available() && (action == PinnedSidebarAction::kSelect ||
                              action == PinnedSidebarAction::kClose ||
                              action == PinnedSidebarAction::kCloseLive))
            callbacks_.row(callbacks_.context, owner_, "", ticket,
                           action != PinnedSidebarAction::kSelect);
        },
        owner_);
    // A new private window publishes its empty sidebar before XAML attaches
    // the root. There are no pane controls to position until the first split.
    const auto xaml = root_.XamlRoot();
    if (!xaml && panes.empty()) {
      board_.ClearControls();
      return true;
    }
    return board_.UpdateControls(xaml, owner_, panes);
  }
  bool Hover(const char* id) {
    if (!Available()) {
      board_.Hide();
      return false;
    }
    if (board_.GestureActive())
      return true;
    return board_.Hover(id ? id : "");
  }
  bool Captured(uint64_t serial, HWND capture, bool released) const {
    if (!Available())
      return false;
    const auto gesture = serial ? serial : board_.GestureSerial();
    return board_.DelegatedGesture(gesture) || !(serial & (uint64_t{1} << 63))
               ? sidebar_.OwnsSplitDropCapture(gesture, capture, released)
               : board_.OwnsDropCapture(serial, capture, released);
  }
  bool ResizeForeground() const {
    const HWND foreground = GetForegroundWindow();
    return foreground == owner_ || resize_.OwnsFocusedPopup(foreground);
  }
  void BindResize(SplitResizeCallbacks callbacks) {
    const auto life = std::weak_ptr<int>(lifetime_);
    resize_.Bind(owner_, callbacks, [this, life] {
      if (life.expired() || !Available() || !ResizeForeground() ||
          sidebar_.DragActive() || board_.GestureActive() ||
          board_.MenuOpen() || (GetCapture() && !resize_.Active()))
        return false;
      for (const auto& popup :
           Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(
               root_.XamlRoot())) {
        const auto child = popup.Child();
        if (!resize_.OwnsPopup(child) && !board_.OwnsPopup(child) &&
            (!child || !child.try_as<ToolTip>()))
          return false;
      }
      return true;
    });
  }
  bool UpdateResize(uint64_t generation,
                    std::span<const SplitResizeDisplay> records) {
    return resize_.Update(root_.XamlRoot(), generation, records);
  }
  bool CaptureResize(uint64_t serial, HWND capture, bool released) const {
    return ResizeForeground() && resize_.Captured(serial, capture, released);
  }
  bool InvalidateResize(uint64_t serial) { return resize_.Invalidate(serial); }

  bool OwnsIdlePopup(HWND owner,
                     const Controls::Primitives::Popup& popup) const {
    return owner == owner_ && Available() && !sidebar_.DragActive() &&
           !board_.GestureActive() && !board_.MenuOpen() && !resize_.Active() &&
           (resize_.OwnsIdlePopup(owner, popup) ||
            board_.OwnsIdlePopup(owner, popup));
  }

  bool Favicons(std::span<const SidebarFaviconDisplay> rows) {
    std::vector<SidebarFaviconDisplay> copied(rows.begin(), rows.end());
    for (auto& row : copied) {
      const auto target = std::ranges::find(
          tickets_, row.id, [](const auto& item) { return item.first; });
      if (target == tickets_.end() || row.tab_token || row.ticket ||
          row.saved_size)
        return false;
      row.ticket = target->second;
    }
    return sidebar_.SetFavicons(copied);
  }

 private:
  bool Available() const { return !blocked_ && available_ && available_(); }
  HWND owner_;
  uint64_t generation_;
  PrivateSplitCallbacks callbacks_;
  Grid root_;
  std::function<bool()> available_;
  bool blocked_ = false;
  std::vector<std::pair<std::string, uint64_t>> tickets_;
  SplitBoard board_;
  SplitResizeControls resize_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  SidebarSpaces sidebar_;
};

}  // namespace aven::winui
#endif
