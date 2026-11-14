#include "../aven_store.h"

#include <cstdlib>
#include <limits>

namespace {

using aven::desktop::AvenStore;
using aven::desktop::SidebarPosition;
namespace appearance = aven::desktop::appearance;

void Check(bool condition) {
  if (!condition)
    std::abort();
}

void CheckSidebarAndCommandBar() {
  AvenStore store;
  Check(store.sidebar_visible());
  Check(store.sidebar_position() == SidebarPosition::kLeft);
  Check(store.sidebar_width() == appearance::kSidebarWidth);
  store.SetSidebarRevealed(true);
  Check(!store.sidebar_revealed());
  store.ToggleSidebar();
  store.SetSidebarRevealed(true);
  Check(store.sidebar_revealed());
  store.SetSidebarPosition(SidebarPosition::kRight);
  Check(store.sidebar_position() == SidebarPosition::kRight);
  Check(!store.sidebar_revealed());
  store.SetSidebarWidth(50);
  Check(store.sidebar_width() == appearance::kSidebarMinWidth);
  store.SetSidebarWidth(500);
  Check(store.sidebar_width() == appearance::kSidebarMaxWidth);
  store.SetSidebarWidth(std::numeric_limits<double>::infinity());
  Check(store.sidebar_width() == appearance::kSidebarMaxWidth);

  store.SetSidebarRevealed(true);
  store.ShowCommandBar(true, false);
  Check(store.command_bar_presented());
  Check(!store.command_bar_edits_current_tab());
  Check(!store.sidebar_revealed());
  store.SetSidebarRevealed(true);
  Check(!store.sidebar_revealed());
  store.ShowCommandBar(true, true);
  Check(store.command_bar_edits_current_tab());
  store.DismissCommandBar();
  Check(!store.command_bar_presented());
  store.SetSidebarRevealed(true);
  Check(store.sidebar_revealed());
  store.ToggleSidebar();
  Check(store.sidebar_visible());
  Check(!store.sidebar_revealed());
}

void CheckSelection() {
  AvenStore store;
  Check(!store.SelectTab(0, 0));
  Check(store.SelectTab(2, 5));
  Check(!store.SelectTab(5, 5));
  store.FinishClosingTab(5, 5);
  Check(store.selected_tab_index() == 2);
  // Closing the first background tab shifts the active index one place left.
  store.FinishClosingTab(0, 5);
  Check(store.selected_tab_index() == 1);
  // Closing a background tab on the right preserves the active index.
  store.FinishClosingTab(2, 4);
  Check(store.selected_tab_index() == 1);
  // Closing the first active tab chooses the last remaining ordinary tab.
  Check(store.SelectTab(0, 3));
  store.FinishClosingTab(0, 3);
  Check(store.selected_tab_index() == 1);
  store.FinishClosingTab(1, 2);
  Check(store.selected_tab_index() == 0);
  store.FinishClosingTab(0, 1);
  Check(store.selected_tab_index() == 0);
}

static_assert(appearance::CommandBarWidth(0) == 0);
static_assert(appearance::CommandBarWidth(560) == 528);
static_assert(appearance::CommandBarWidth(900) == 600);
static_assert(appearance::CommandBarWidth(1000) == 640);
static_assert(appearance::CommandBarWidth(1240) == 740);
static_assert(appearance::CommandBarTopInset(100) == 32);
static_assert(appearance::CommandBarTopInset(500) == 120);
static_assert(appearance::CommandBarResultsHeight(520, 0) == 59);
static_assert(appearance::CommandBarResultsHeight(520, 2) == 105);
static_assert(appearance::CommandBarResultsHeight(2000, 30) == 384);
static_assert(appearance::CommandBarResultsHeight(100, 2) == 54);

}  // namespace

int main() {
  CheckSidebarAndCommandBar();
  CheckSelection();
}
