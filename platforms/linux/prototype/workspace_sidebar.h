#ifndef AVEN_LINUX_PROTOTYPE_WORKSPACE_SIDEBAR_H_
#define AVEN_LINUX_PROTOTYPE_WORKSPACE_SIDEBAR_H_

#include <algorithm>
#include <string>
#include <vector>

#include "appearance.h"
#include "include/views/cef_label_button.h"
#include "include/views/cef_panel.h"
#include "workspace.h"

namespace aven::linux_ui {

// AvenView's Space controls render a projection, while the Swift Workspace
// owns ordering, stable identity, pin state, and persistence.
struct WorkspaceSidebar {
  using Row = desktop::WorkspaceRow;
  using Kind = desktop::WorkspaceRowKind;

  const Row* Find(Kind kind, const std::string& id) const {
    const auto found = std::ranges::find_if(
        rows, [&](const Row& row) { return row.kind == kind && row.id == id; });
    return found == rows.end() ? nullptr : &*found;
  }

  const Row* selected_space() const {
    const auto found = std::ranges::find_if(rows, [](const Row& row) {
      return row.kind == Kind::kSpace && row.selected();
    });
    return found == rows.end() ? nullptr : &*found;
  }

  const Row* selected_tab() const {
    const auto* space = selected_space();
    if (!space)
      return nullptr;
    const auto found = std::ranges::find_if(rows, [&](const Row& row) {
      return row.kind == Kind::kTab && row.container_id == space->id &&
             row.selected();
    });
    return found == rows.end() ? nullptr : &*found;
  }

  const desktop::SplitGroup* split_containing(const std::string& id) const {
    const auto found = std::ranges::find_if(splits, [&](const auto& group) {
      return std::ranges::find(group.pane_ids, id) != group.pane_ids.end();
    });
    return found == splits.end() ? nullptr : &*found;
  }

  CefRefPtr<CefPanel> essentials;
  CefRefPtr<CefPanel> footer;
  CefRefPtr<CefPanel> footer_spaces;
  CefRefPtr<CefLabelButton> create;
  std::vector<Row> rows;
  std::vector<desktop::SplitGroup> splits;
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_WORKSPACE_SIDEBAR_H_
