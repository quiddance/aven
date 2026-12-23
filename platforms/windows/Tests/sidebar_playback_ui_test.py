"""Exercise the WinUI strip reconciliation method with a controlled element list."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test


class SidebarPlaybackTests(unittest.TestCase):
    def test_players_keep_their_controls_and_drop_expired_owners(self):
        header = (Path(__file__).resolve().parents[1] / "WinUI/SidebarPlayback.h").read_text()
        update = header[header.index("  void Update(const SidebarStyle& style,") : header.index("\n};")]
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <memory>
#include <span>
#include <vector>
struct SidebarStyle {};
using PlaybackAction = bool (*)(void*);
struct PlaybackRow { uint64_t token; bool playing; };
enum class Visibility { Visible, Collapsed };
struct Scroll {
  bool visible = false;
  void Visibility(enum Visibility v) { visible = v == Visibility::Visible; }
};
struct Stack {
  std::vector<int> cards;
  struct ChildrenList {
    std::vector<int>& list;
    void RemoveAt(uint32_t i) { list.erase(list.begin() + i); }
    void InsertAt(uint32_t i, int card) { list.insert(list.begin() + i, card); }
  };
  ChildrenList Children() { return {cards}; }
};
struct Strip {
  static inline int serial = 0;
  uint64_t token;
  void* owner;
  PlaybackAction send;
  int card = 0;
  bool playing = false;
  Strip(uint64_t key, void* context, PlaybackAction action)
      : token(key), owner(context), send(action) {}
  void Build(const SidebarStyle&) { card = ++serial; }
  void Update(const PlaybackRow& row) { assert(token == row.token); playing = row.playing; }
};
struct List {
  Stack stack_;
  Scroll scroll_;
  std::vector<std::shared_ptr<Strip>> strips_;
  ACTUAL
};
int main() {
  List list;
  int a, b;
  auto send = +[](void*) { return true; };
  PlaybackRow first[] = {{1, false}, {2, false}};
  PlaybackRow prepend[] = {{3, true}, {1, false}, {2, true}};
  PlaybackRow reorder[] = {{2, false}, {3, false}};
  list.Update({}, &a, send, first);
  assert(list.scroll_.visible);
  std::weak_ptr<Strip> removed = list.strips_[0];
  std::weak_ptr<Strip> focused = list.strips_[1];
  list.Update({}, &a, send, prepend);
  assert(list.strips_[2] == focused.lock() && list.strips_[2]->playing);
  assert(list.stack_.cards == std::vector<int>({3, 1, 2}));
  list.Update({}, &a, send, reorder);
  assert(removed.expired() && list.strips_[0] == focused.lock() && !list.strips_[0]->playing);
  assert(list.stack_.cards == std::vector<int>({2, 3}));
  list.Update({}, &b, send, reorder);
  assert(focused.expired() && list.strips_[0]->owner == &b);
  list.Update({}, &b, send, {});
  assert(!list.scroll_.visible && list.stack_.cards.empty() && list.strips_.empty());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", update))
