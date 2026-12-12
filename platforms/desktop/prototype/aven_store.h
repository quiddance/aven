#ifndef AVEN_DESKTOP_PROTOTYPE_AVEN_STORE_H_
#define AVEN_DESKTOP_PROTOTYPE_AVEN_STORE_H_

#include <algorithm>
#include <cmath>
#include <cstddef>

#include "appearance.h"

namespace aven::desktop {

enum class SidebarPosition { kLeft, kRight };

// Browser-window presentation transitions from AvenStore. The engine adapter
// owns page identity, unload approval, and focus.
class AvenStore {
 public:
  bool sidebar_visible() const { return sidebar_visible_; }
  bool sidebar_revealed() const { return sidebar_revealed_; }
  SidebarPosition sidebar_position() const { return sidebar_position_; }
  double sidebar_width() const { return sidebar_width_; }
  bool command_bar_presented() const { return command_bar_presented_; }
  bool command_bar_edits_current_tab() const {
    return command_bar_edits_current_tab_;
  }
  size_t selected_tab_index() const { return selected_tab_index_; }

  void ToggleSidebar() {
    sidebar_revealed_ = false;
    sidebar_visible_ = !sidebar_visible_;
  }

  void SetSidebarPosition(SidebarPosition position) {
    sidebar_revealed_ = false;
    sidebar_position_ = position;
  }

  void SetSidebarWidth(double width) {
    if (std::isfinite(width)) {
      sidebar_width_ =
          std::clamp(width, static_cast<double>(appearance::kSidebarMinWidth),
                     static_cast<double>(appearance::kSidebarMaxWidth));
    }
  }

  void SetSidebarRevealed(bool revealed) {
    sidebar_revealed_ =
        revealed && !sidebar_visible_ && !command_bar_presented_;
  }

  void ShowCommandBar(bool edit_current, bool has_tab) {
    sidebar_revealed_ = false;
    command_bar_edits_current_tab_ = edit_current && has_tab;
    command_bar_presented_ = true;
  }

  void DismissCommandBar() { command_bar_presented_ = false; }

  bool SelectTab(size_t index, size_t tab_count) {
    if (index >= tab_count)
      return false;
    selected_tab_index_ = index;
    return true;
  }

  // Workspace.finishClosing selects the last ordinary tab after closing the
  // active one. Index shifts after a background close keep the same live page.
  void FinishClosingTab(size_t index, size_t previous_tab_count) {
    if (index >= previous_tab_count ||
        selected_tab_index_ >= previous_tab_count)
      return;
    if (selected_tab_index_ == index)
      selected_tab_index_ = previous_tab_count > 1 ? previous_tab_count - 2 : 0;
    else if (index < selected_tab_index_)
      --selected_tab_index_;
  }

 private:
  bool sidebar_visible_ = true;
  bool sidebar_revealed_ = false;
  SidebarPosition sidebar_position_ = SidebarPosition::kLeft;
  double sidebar_width_ = appearance::kSidebarWidth;
  bool command_bar_presented_ = false;
  bool command_bar_edits_current_tab_ = false;
  size_t selected_tab_index_ = 0;
};

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_AVEN_STORE_H_
