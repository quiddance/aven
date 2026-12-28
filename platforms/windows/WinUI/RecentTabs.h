#ifndef AVEN_WINDOWS_WINUI_RECENT_TABS_H_
#define AVEN_WINDOWS_WINUI_RECENT_TABS_H_

#include <algorithm>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "CommandScrim.h"
#include "TabMiddleClick.h"

namespace aven::winui {

class RecentTabs {
 public:
  using Popup = Microsoft::UI::Xaml::Controls::Primitives::Popup;

  RecentTabs(const SidebarStyle& style, HWND owner)
      : style_(style),
        owner_(owner),
        scrim_(
            owner,
            this,
            [](void* context) {
              static_cast<RecentTabs*>(context)->Send(
                  RecentTabsAction::kCancel);
            },
            0.16) {
    using namespace Microsoft::UI::Xaml::Input;
    panel_.CornerRadius(Radius(16));
    panel_.Padding({10, 8, 10, 10});
    panel_.BorderThickness({1, 1, 1, 1});
    panel_.BorderBrush(style_.divider());
    panel_.TabFocusNavigation(KeyboardNavigationMode::Cycle);
    panel_.SizeChanged([this](auto&&, auto&&) { Reposition(); });
    panel_.KeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      using Windows::System::VirtualKey;
      if (!handle_keys_)
        return;
      if ((GetKeyState(VK_CONTROL) & 0x8000) != 0) {
        if (args.Key() == VirtualKey::Tab) {
          Send(GetKeyState(VK_SHIFT) & 0x8000 ? RecentTabsAction::kBackward
                                              : RecentTabsAction::kForward);
        } else if (static_cast<int>(args.Key()) == VK_OEM_3) {
          Send(RecentTabsAction::kBackward);
        } else if (args.Key() == VirtualKey::W) {
          if (!args.KeyStatus().WasKeyDown)
            Send(RecentTabsAction::kClose);
        } else {
          if (args.Key() == VirtualKey::Escape) {
            Send(RecentTabsAction::kCancel);
            args.Handled(true);
          }
          return;
        }
        args.Handled(true);
        return;
      }
      switch (args.Key()) {
        case VirtualKey::Escape:
          Send(RecentTabsAction::kCancel);
          break;
        case VirtualKey::Enter:
          Send(RecentTabsAction::kCommit);
          break;
        default:
          return;
      }
      args.Handled(true);
    });
    Grid header;
    TextBlock title;
    title.Text(L"Recent Tabs");
    title.FontSize(13);
    title.Foreground(style_.primary());
    title.Margin({6, 0, 0, 0});
    title.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetHeadingLevel(
        title, Automation::Peers::AutomationHeadingLevel::Level1);
    header.Children().Append(title);
    auto dismiss = style_.MakeButton(L"Dismiss Recent Tabs", true);
    dismiss.Content(Glyph(L"\uE711", 11));
    dismiss.HorizontalAlignment(HorizontalAlignment::Right);
    dismiss.Click([this](auto&&, auto&&) { Send(RecentTabsAction::kCancel); });
    header.Children().Append(dismiss);
    stack_.Spacing(3);
    stack_.Children().Append(header);
    rows_.Spacing(2);
    list_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    list_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    Name(list_, L"Recent Tabs choices");
    list_.Content(rows_);
    stack_.Children().Append(list_);
    panel_.Child(stack_);
    if (owner) {
      try {
        popup_ = Popup();
        popup_.ShouldConstrainToRootBounds(false);
      } catch (const hresult_error&) {
        popup_ = nullptr;
      }
    }
  }

  ~RecentTabs() { Close(); }

  bool Open(const XamlRoot& root,
            void* context,
            RecentTabsActionCallback action,
            bool handle_keys = true) {
    if (open())
      return true;
    if (!popup_ || !root || !scrim_.Open())
      return false;
    try {
      popup_.XamlRoot(root);
      popup_.Child(panel_);
      Reposition();
      popup_.IsOpen(true);
      if (popup_.IsConstrainedToRootBounds()) {
        Close();
        return false;
      }
    } catch (const hresult_error&) {
      Close();
      return false;
    }
    handle_keys_ = handle_keys;
    context_ = context;
    action_ = action;
    return true;
  }

  void Close() {
    ++generation_;
    context_ = nullptr;
    action_ = nullptr;
    rows_.Children().Clear();
    if (popup_ && popup_.IsOpen())
      popup_.IsOpen(false);
    buttons_.clear();
    titles_.clear();
    spaces_.clear();
    ids_.clear();
    highlighted_.reset();
    scrim_.Close();
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    panel_.Background(Brush(surface));
    panel_.RequestedTheme(theme);
  }

  void Resize(double width, double height) {
    width_ = width;
    height_ = height;
    panel_.Width(std::min(440.0, std::max(0.0, width - 24)));
    list_.MaxHeight(std::min(414.0, std::max(46.0, height - 100)));
    Reposition();
  }

  void Reposition() {
    if (!popup_ || !scrim_.visible())
      return;
    popup_.HorizontalOffset((width_ - panel_.Width()) / 2);
    popup_.VerticalOffset(std::max(0.0, (height_ - panel_.ActualHeight()) / 2));
    scrim_.Place();
  }

  void Update(std::span<const RecentTabDisplay> tabs) {
    const bool same_order = std::ranges::equal(
        tabs, ids_,
        [](const char* id, const std::string& known) { return known == id; },
        &RecentTabDisplay::id);
    if (!same_order) {
      ++generation_;
      rows_.Children().Clear();
      buttons_.clear();
      titles_.clear();
      spaces_.clear();
      ids_.clear();
    }
    Button selected{nullptr};
    size_t highlight = 0;
    for (size_t index = 0; index < tabs.size(); ++index) {
      const auto& tab = tabs[index];
      if (!same_order) {
        buttons_.push_back(BuildRow(tab));
        ids_.emplace_back(tab.id);
      }
      const auto& row = buttons_[index];
      titles_[index].Text(tab.title);
      spaces_[index].Text(tab.space);
      Name(row, hstring(std::wstring(tab.title) + L", " + tab.space));
      row.Background(tab.highlighted ? style_.result() : style_.clear());
      Automation::AutomationProperties::SetItemStatus(
          row, tab.highlighted ? L"Selected" : L"");
      if (tab.highlighted) {
        selected = row;
        highlight = index;
      }
    }
    if (selected) {
      const std::string next = tabs[highlight].id;
      if (!same_order || highlighted_ != next) {
        selected.Focus(FocusState::Programmatic);
        list_.ChangeView(nullptr, std::max(0.0, highlight * 48.0 - 185),
                         nullptr, true);
      }
      highlighted_ = next;
    } else {
      highlighted_.reset();
    }
  }

  UIElement Root() const { return popup_; }
  bool OwnsPopup(const UIElement& child) const {
    return open() && popup_ && popup_.IsOpen() && child == panel_;
  }
  void Cancel() { Send(RecentTabsAction::kCancel); }
  bool OwnsForeground() const {
    const HWND foreground = GetForegroundWindow();
    if (foreground == owner_)
      return true;
    DWORD process = 0;
    wchar_t name[96]{};
    return foreground &&
           GetWindowThreadProcessId(foreground, &process) ==
               GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           GetWindow(foreground, GW_OWNER) == owner_ &&
           GetClassNameW(foreground, name, 96) &&
           std::wstring_view(name) ==
               L"Microsoft.UI.Content.PopupWindowSiteBridge" &&
           IsWindowVisible(foreground) && IsWindowEnabled(foreground);
  }
  bool open() const { return action_ != nullptr; }

 private:
  friend struct SidebarSpacesTest;

  TabMiddleClick MiddleClickFor(std::string id) {
    return TabMiddleClick(
        [this, life = std::weak_ptr<int>(lifetime_),
         generation = generation_]() -> uint64_t {
          return !life.expired() && open() && generation == generation_ ? 1 : 0;
        },
        [this, id = std::move(id)](uint64_t) {
          Send(RecentTabsAction::kCloseLive, id.c_str());
        });
  }

  Button BuildRow(const RecentTabDisplay& tab) {
    auto label = hstring(std::wstring(tab.title) + L", " + tab.space);
    auto row = style_.MakeButton(label);
    row.Height(46);
    row.HorizontalAlignment(HorizontalAlignment::Stretch);
    row.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    auto icon = Glyph(L"\uE774", 16);
    icon.Foreground(style_.secondary());
    icon.VerticalAlignment(VerticalAlignment::Center);
    Grid content;
    ColumnDefinition leading;
    leading.Width({27, GridUnitType::Pixel});
    content.ColumnDefinitions().Append(leading);
    content.ColumnDefinitions().Append(ColumnDefinition());
    content.Children().Append(icon);
    StackPanel text;
    text.VerticalAlignment(VerticalAlignment::Center);
    TextBlock title;
    title.Text(tab.title);
    title.TextTrimming(TextTrimming::CharacterEllipsis);
    title.FontSize(13);
    title.Foreground(style_.primary());
    text.Children().Append(title);
    titles_.push_back(title);
    TextBlock space;
    space.Text(tab.space);
    space.TextTrimming(TextTrimming::CharacterEllipsis);
    space.FontSize(11);
    space.Foreground(style_.secondary());
    text.Children().Append(space);
    spaces_.push_back(space);
    Grid::SetColumn(text, 1);
    content.Children().Append(text);
    row.Content(content);
    MiddleClickFor(tab.id).Attach(row);
    row.Click([this, generation = generation_, id = std::string(tab.id)](
                  auto&&, auto&&) {
      if (generation == generation_)
        Send(RecentTabsAction::kChoose, id.c_str());
    });
    rows_.Children().Append(row);
    return row;
  }
  void Send(RecentTabsAction action, const char* id = "") {
    if (action_)
      action_(context_, action, id);
  }

  const SidebarStyle& style_;
  HWND owner_ = nullptr;
  CommandScrim scrim_;
  Popup popup_{nullptr};
  Border panel_;
  StackPanel stack_, rows_;
  ScrollViewer list_;
  std::vector<Button> buttons_;
  std::vector<std::string> ids_;
  void* context_ = nullptr;
  RecentTabsActionCallback action_ = nullptr;
  uint64_t generation_ = 0;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  bool handle_keys_ = true;
  std::optional<std::string> highlighted_;
  std::vector<TextBlock> titles_, spaces_;
  double width_ = 0, height_ = 0;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_RECENT_TABS_H_
