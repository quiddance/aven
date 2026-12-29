#ifndef AVEN_WINDOWS_WINUI_FOLIO_TABS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_TABS_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "FolioPanel.h"

namespace aven::winui {

// The browser supplies geometry, never authority to open a file. Recheck the
// tab/document pair against the regular window on the UI thread. A hidden
// canvas has no HWND. Retain its writer for undo until retirement or a handoff.
class FolioTabs {
 public:
  Canvas root() const { return root_; }

  bool Bind(HWND owner,
            void* context,
            const FolioApi& api,
            FolioOwner resolve,
            FolioTabsChanged changed) {
    if (!owner || !context || !api || !api.tab || !resolve || !changed ||
        changed_)
      return false;
    owner_ = owner;
    context_ = context;
    api_ = api;
    resolve_ = resolve;
    changed_ = changed;
    return true;
  }

  void Connect(FolioPanel& panel) {
    if (!changed_)
      return;
    const auto life = std::weak_ptr<int>(life_);
    panel.tab_command = [this, life](FolioTabAction action,
                                     const std::string& id,
                                     const char* expected) {
      return !life.expired() && Action(action, id, expected);
    };
    panel.tab_change = [this, life] {
      if (!life.expired())
        changed_(context_, false);
    };
  }

  bool Action(FolioTabAction action,
              const std::string& id,
              const char* expected = nullptr,
              bool request_focus = false) {
    if (id.empty() || updating_ || !Resolve())
      return false;
    const auto life = std::weak_ptr<int>(life_);
    if (action != FolioTabAction::kSelect && (!Flush() || life.expired()))
      return false;
    if (!api_.tab(workspace_, child_, static_cast<int32_t>(action), id.c_str(),
                  expected))
      return false;
    const bool promoted =
        action == FolioTabAction::kOpen || action == FolioTabAction::kSplit;
    if (promoted || (request_focus && action == FolioTabAction::kSelect)) {
      focus_id_ = id.substr(0, id.find('.'));
      focus_from_ = GetFocus();
    }
    changed_(context_, promoted);
    return true;
  }

  bool Flush() {
    for (const auto& row : panes_)
      if (!row.panel->CanLeave())
        return false;
    return true;
  }

  bool composing() const {
    return std::ranges::any_of(
        panes_, [](const auto& row) { return row.panel->composing(); });
  }

  void Hide() {
    for (const auto& row : panes_) {
      row.panel->Hide();
      row.panel->root().Visibility(Visibility::Collapsed);
    }
    root_.Visibility(Visibility::Collapsed);
    bounds_.clear();
  }

  // Hand a document back to the Library only after any pending save.
  bool Release() {
    if (updating_ || !Flush())
      return false;
    Hide();
    return Retire(true);
  }

  const std::vector<RECT>& bounds() const { return bounds_; }

  bool Update(const SidebarStyle& style,
              const FolioTabDisplay* rows,
              size_t count) {
    if (updating_)
      return false;
    updating_ = true;
    struct Reset {
      bool& busy;
      ~Reset() { busy = false; }
    } reset{updating_};
    if (!count) {
      Hide();
      if (Resolve())
        Retire(false);
      return true;
    }
    const auto xaml = root_.XamlRoot();
    if (!rows || count > 4 || !xaml || !Resolve()) {
      Hide();
      return false;
    }
    RECT client{};
    if (!GetClientRect(owner_, &client)) {
      Hide();
      return false;
    }
    std::vector<RECT> next;
    for (size_t i = 0; i < count; ++i) {
      const auto& row = rows[i];
      RECT clipped{};
      if (!row.tab || !row.document ||
          !IntersectRect(&clipped, &client, &row.bounds) ||
          !EqualRect(&clipped, &row.bounds) ||
          !api_.tab(workspace_, child_, row.selected ? 6 : 5, row.tab,
                    row.document)) {
        Hide();
        return false;
      }
      for (size_t j = 0; j < i; ++j) {
        if (std::string_view(rows[j].tab) == row.tab ||
            std::string_view(rows[j].document) == row.document ||
            IntersectRect(&clipped, &rows[j].bounds, &row.bounds)) {
          Hide();
          return false;
        }
      }
      next.push_back(row.bounds);
    }
    if (!Retire(false)) {
      Hide();
      return false;
    }
    for (auto& pane : panes_) {
      if (std::none_of(rows, rows + count,
                       [&](const auto& row) { return pane.tab == row.tab; })) {
        pane.panel->Hide();
        pane.panel->root().Visibility(Visibility::Collapsed);
      }
    }
    root_.Visibility(Visibility::Visible);
    const auto scale = xaml.RasterizationScale();
    for (size_t i = 0; i < count; ++i) {
      const auto& row = rows[i];
      auto found =
          std::ranges::find(panes_, std::string_view(row.tab), &Pane::tab);
      const bool create = found == panes_.end();
      if (create) {
        panes_.push_back(
            {row.tab, row.document, std::make_unique<FolioPanel>(style)});
        found = std::prev(panes_.end());
        Connect(*found->panel);
        root_.Children().Append(found->panel->root());
      }
      auto& panel = *found->panel;
      auto surface = panel.root();
      const auto& r = row.bounds;
      Canvas::SetLeft(surface, r.left / scale);
      Canvas::SetTop(surface, r.top / scale);
      surface.Width((r.right - r.left) / scale);
      surface.Height((r.bottom - r.top) / scale);
      const bool hidden = surface.Visibility() != Visibility::Visible;
      surface.Visibility(Visibility::Visible);
      panel.TabState(row.selected, row.split);
      if ((create && !panel.OpenTab(row.tab, row.document, owner_, api_,
                                    workspace_, child_)) ||
          (!create && hidden && !panel.Refresh())) {
        Hide();
        Retire(false);
        return false;
      }
    }
    bounds_ = std::move(next);
    root_.UpdateLayout();
    if (!focus_id_.empty()) {
      const auto requested = std::exchange(focus_id_, {});
      const auto focus = GetFocus();
      if (GetForegroundWindow() == owner_ &&
          (!focus || focus == focus_from_ || !IsWindow(focus_from_))) {
        for (const auto& pane : panes_) {
          if ((pane.tab == requested || pane.document == requested) &&
              api_.tab(workspace_, child_, 6, pane.tab.c_str(),
                       pane.document.c_str())) {
            pane.panel->Focus();
            break;
          }
        }
      }
    }
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Pane {
    std::string tab, document;
    std::unique_ptr<FolioPanel> panel;
  };
  bool Resolve() {
    void* workspace = nullptr;
    void* child = nullptr;
    if (!resolve_ || !resolve_(context_, &workspace, &child) || !workspace ||
        (workspace_ && (workspace_ != workspace || child_ != child)))
      return false;
    workspace_ = static_cast<AvenCoreWorkspaceHandle>(workspace);
    child_ = static_cast<AvenCoreRegularWindowHandle>(child);
    return true;
  }

  bool Retire(bool all) {
    for (auto it = panes_.begin(); it != panes_.end();) {
      if (!all && it->panel->editing() &&
          api_.tab(workspace_, child_, 12, it->tab.c_str(),
                   it->document.c_str())) {
        ++it;
        continue;
      }
      if (!it->panel->Close())
        return false;
      uint32_t index = 0;
      if (root_.Children().IndexOf(it->panel->root(), index))
        root_.Children().RemoveAt(index);
      it = panes_.erase(it);
    }
    return true;
  }
  Canvas root_;
  FolioApi api_;
  FolioOwner resolve_ = nullptr;
  FolioTabsChanged changed_ = nullptr;
  HWND owner_ = nullptr, focus_from_ = nullptr;
  std::string focus_id_;
  void* context_ = nullptr;
  AvenCoreWorkspaceHandle workspace_ = nullptr;
  AvenCoreRegularWindowHandle child_ = nullptr;
  std::vector<Pane> panes_;
  std::vector<RECT> bounds_;
  bool updating_ = false;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_TABS_H_
