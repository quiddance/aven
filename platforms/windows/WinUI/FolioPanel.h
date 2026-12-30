#ifndef AVEN_WINDOWS_WINUI_FOLIO_PANEL_H_
#define AVEN_WINDOWS_WINUI_FOLIO_PANEL_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <ctime>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.DateTimeFormatting.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.System.h>

#include "../chromium/folio_bridge.h"
#include "../chromium/pinned_library_bridge.h"
#include "FolioImageEditor.h"
#include "FolioPanelArt.h"
#include "FolioPanelInspector.h"
#include "FolioPanelTools.h"
#include "LibrarySearchField.h"

namespace aven::winui {

// The owner binds one regular workspace while the Library is presented. A
// pane survives failed saves. The editor and its HWND never outlive that pane.
class FolioPanel {
 public:
  explicit FolioPanel(const SidebarStyle& style)
      : style_(style), tools_(style, canvas_), inspector_(style, canvas_) {
    Name(root_, L"Folios");
    body_.Visibility(Visibility::Collapsed);
    body_.ColumnDefinitions().Append(list_column_);
    body_.ColumnDefinitions().Append(ColumnDefinition());
    root_.Children().Append(body_);
    body_.Children().Append(list_);
    Grid::SetColumn(page_, 1);
    page_.Margin({0, 0, 10, 10});
    page_.CornerRadius(Radius(12));
    body_.Children().Append(page_);
    BuildList();
    BuildEmpty();
    BuildEditor();
    const auto life = Weak();
    root_.ActualThemeChanged([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_)
        Theme();
    });
    root_.SizeChanged([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_)
        Layout();
    });
    root_.LayoutUpdated([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_ && pane_)
        Position();
    });
    root_.Unloaded([this, life](auto&&, auto&&) {
      if (!life.expired())
        Hide();
    });
    panels_.push_back({this, life});
  }

  ~FolioPanel() {
    life_.reset();
    std::erase_if(panels_,
                  [this](const auto& ref) { return ref.panel == this; });
    canvas_.Detach();
    if (pane_)
      api_.close(pane_);
  }

  Grid root() const { return root_; }
  bool editing() const { return pane_ != nullptr; }
  bool composing() const {
    return search_ime_ || title_ime_ || image_editor_.composing() ||
           inspector_.composing() || canvas_.composing();
  }

  using TabCommand =
      std::function<bool(FolioTabAction, const std::string&, const char*)>;
  TabCommand tab_command;
  std::function<void()> tab_change;

  void LinkActions(void* context, FolioLinkActions actions) {
    canvas_.link_context = context;
    canvas_.links = actions;
  }
  void CancelLink(uint64_t id) { canvas_.CancelLink(id); }
  bool FinishLink(uint64_t id, const uint8_t* data, size_t length) {
    return canvas_.FinishLink(id, data, length);
  }

  bool CanLeave() {
    return !draft_ && !image_ && !composing() && !canvas_.manipulating() &&
           Flush();
  }

  bool OpenTab(const std::string& tab,
               const std::string& document,
               HWND owner,
               const FolioApi& api,
               AvenCoreWorkspaceHandle workspace,
               AvenCoreRegularWindowHandle child) {
    if (tab.empty() || document.empty() || !api.tab)
      return false;
    tab_id_ = tab;
    const auto activate = [this, life = Weak()] {
      if (life.expired() || !visible_ || selected_tab_ || !pane_)
        return;
      root_.DispatcherQueue().TryEnqueue([this, life, token = generation_] {
        if (!life.expired() && visible_ && token == generation_ && pane_ &&
            !selected_tab_ && tab_command)
          tab_command(FolioTabAction::kSelect, tab_id_, nullptr);
      });
    };
    canvas_.activate_pane = activate;
    root_.GotFocus([activate](auto&&, auto&&) { activate(); });
    if (!Open(owner, api, workspace, child))
      return false;
    Select(document, false);
    return pane_ && id_ == document;
  }

  void TabState(bool selected, bool split) {
    selected_tab_ = selected;
    split_tab_ = split;
    if (!selected)
      focus_canvas_ = false;
    Layout();
  }

  bool Open(HWND parent,
            const FolioApi& api,
            AvenCoreWorkspaceHandle workspace,
            AvenCoreRegularWindowHandle child) {
    if (!parent || !workspace || !api)
      return false;
    if (workspace_ && !Close())
      return false;
    parent_ = parent;
    api_ = api;
    tools_.Images(api_.images());
    canvas_.edit_image = {};
    if (api_.image_editor()) {
      canvas_.edit_image = [this, life = Weak()] {
        return !life.expired() && EditImage();
      };
    }
    workspace_ = workspace;
    child_ = child;
    return Refresh();
  }

  // Hiding revokes all interactions, including delayed row and menu actions.
  // Do not close an unsaved document merely because its window lost focus.
  void Hide() {
    if (!visible_)
      return;
    const auto life = Weak();
    visible_ = false;
    placed_ = false;
    focus_canvas_ = false;
    ++generation_;
    DiscardDraft();
    ResetImage();
    // Retire formatting before hiding XAML can light-dismiss its popup.
    inspector_.Dismiss();
    if (life.expired())
      return;
    body_.Visibility(Visibility::Collapsed);
    DismissActions();
    if (life.expired())
      return;
    canvas_.Detach();
    if (life.expired())
      return;
    if (title_ime_)
      title_.Text(saved_title_);
    tools_.Dismiss();
    search_ime_ = title_ime_ = false;
  }

  bool Refresh() {
    if (!workspace_)
      return false;
    const auto life = Weak();
    const auto generation = generation_;
    const bool ready =
        (!pane_ || ReadInfo(false)) && (!tab_id_.empty() || ReadList());
    if (life.expired() || generation != generation_)
      return false;
    if (!ready) {
      Hide();
      return false;
    }
    visible_ = true;
    Theme();
    Layout();
    body_.Visibility(draft_ ? Visibility::Collapsed : Visibility::Visible);
    if (pane_)
      Position();
    return true;
  }

  void Focus() {
    if (!visible_)
      return;
    if (draft_) {
      image_editor_.Focus();
      return;
    }
    if (!pane_)
      search_.Focus(FocusState::Programmatic);
    else if (failed_)
      retry_canvas_.Focus(FocusState::Programmatic);
    else if (placed_)
      canvas_.Focus();
    else
      focus_canvas_ = true;
  }

  bool Flush() {
    if (!pane_)
      return true;
    if (visible_ && !Rename())
      return false;
    const bool ok = api_.flush(pane_) == 1;
    SaveStatus(!ok);
    return ok;
  }

  bool Close() {
    if (!ReleasePane())
      return false;
    Hide();
    workspace_ = nullptr;
    child_ = nullptr;
    parent_ = nullptr;
    api_ = {};
    rows_.Children().Clear();
    entries_.clear();
    trash_rows_.Children().Clear();
    trash_.clear();
    trash_expanded_ = false;
    search_.Text(L"");
    Message(L"");
    return true;
  }

  bool Escape() {
    if (!visible_)
      return false;
    if (composing())
      return true;
    if (draft_) {
      if (image_editor_.root().Visibility() == Visibility::Visible)
        image_editor_.Escape();
      else
        EndDraft(nullptr);
      return true;
    }
    if (confirmation_) {
      CancelConfirmation();
      return true;
    }
    if (actions_menu_ && actions_menu_.IsOpen()) {
      actions_menu_.Hide();
      return true;
    }
    if (pane_ && inspector_.Escape())
      return true;
    // WinUI can retain logical title focus while the native canvas or its
    // inline text child owns the keyboard.
    const auto focus = GetFocus();
    const auto canvas = canvas_.window();
    if (pane_ && title_.FocusState() != FocusState::Unfocused &&
        !(canvas && (focus == canvas || IsChild(canvas, focus)))) {
      title_.Text(saved_title_);
      Focus();
      return true;
    }
    if (pane_) {
      if (!canvas_.Escape())
        Back();
      return true;
    }
    if (search_.Text().empty())
      return false;
    search_.Text(L"");
    Focus();
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  using Json = Windows::Data::Json::JsonObject;
  struct Entry {
    std::string id;
    hstring name;
    bool recovery;
    Button button{nullptr};
    TextBlock label;
    TextBlock unsaved;
    FrameworkElement host{nullptr};
    Button more{nullptr};
    MenuFlyout menu{nullptr};
    std::string generation;
  };

  enum class Action : int32_t {
    Duplicate = 1,
    Trash = 2,
    Restore = 3,
    Delete = 4,
    OpenTab,
    Split
  };
  struct Request {
    Action action;
    std::string id;
    std::string generation;
    uint64_t listing;
  };

  // Window controls and their bridge calls all run on the owning UI thread.
  // Copy weak registrations before an operation that can reenter XAML.
  struct PanelRef {
    FolioPanel* panel;
    std::weak_ptr<int> life;
  };

  std::weak_ptr<int> Weak() const { return life_; }

  Json Take(char* data) const {
    if (!data)
      return nullptr;
    const std::unique_ptr<char, decltype(api_.dispose)> owned(data,
                                                              api_.dispose);
    return Json::Parse(to_hstring(data));
  }

  static void Row(const Grid& grid, GridUnitType unit, double size = 1) {
    RowDefinition row;
    row.Height({size, unit});
    grid.RowDefinitions().Append(row);
  }

  Button NewButton(bool row) {
    auto button = style_.MakeButton(L"New Folio");
    button.Click([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired() && visible_)
        Select({}, false);
    });
    if (row) {
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.CornerRadius(Radius(10));
      button.Background(style_.address());
      button.Padding({10, 10, 10, 10});
      button.Content(style_.RowLabel(NamedGlyph(L"plus"), L"New Folio"));
    } else {
      button.HorizontalAlignment(HorizontalAlignment::Center);
      button.Foreground(style_.secondary());
      button.Content(box_value(L"New Folio"));
    }
    return button;
  }

  void BuildList() {
    const auto life = Weak();
    list_.Padding({12, 12, 12, 12});
    list_.RowSpacing(12);
    Row(list_, GridUnitType::Auto);
    Row(list_, GridUnitType::Auto);
    Row(list_, GridUnitType::Star);
    search_field_.Prompt(L"Search Folios");
    search_.TextCompositionStarted([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_)
        search_ime_ = true;
    });
    search_.TextCompositionEnded([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        search_ime_ = false;
        Filter();
      }
    });
    search_.TextChanged([this, life](auto&&, auto&&) {
      if (!life.expired() && !search_ime_)
        Filter();
    });
    list_.Children().Append(search_field_.root);
    auto create = NewButton(true);
    Grid::SetRow(create, 1);
    list_.Children().Append(create);
    Grid::SetRow(scroll_, 2);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    StackPanel content;
    content.Spacing(12);
    notice_.Foreground(style_.secondary());
    notice_.TextWrapping(TextWrapping::Wrap);
    notice_.FontSize(13);
    notice_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        notice_, Automation::Peers::AutomationLiveSetting::Polite);
    content.Children().Append(notice_);
    no_results_.Text(L"No matching Folios");
    no_results_.TextWrapping(TextWrapping::Wrap);
    no_results_.Foreground(style_.secondary());
    no_results_.Visibility(Visibility::Collapsed);
    content.Children().Append(no_results_);
    rows_.Spacing(3);
    content.Children().Append(rows_);
    trash_toggle_ = style_.MakeButton(L"Trash");
    trash_toggle_.HorizontalAlignment(HorizontalAlignment::Stretch);
    trash_toggle_.HorizontalContentAlignment(HorizontalAlignment::Left);
    trash_toggle_.Visibility(Visibility::Collapsed);
    trash_toggle_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !visible_ || !api_.manage || trash_.empty() ||
          composing())
        return;
      trash_expanded_ = !trash_expanded_;
      Filter();
    });
    trash_rows_.Spacing(3);
    content.Children().Append(trash_toggle_);
    content.Children().Append(trash_rows_);
    scroll_.Content(content);
    list_.Children().Append(scroll_);
  }

  void BuildEmpty() {
    empty_.VerticalAlignment(VerticalAlignment::Center);
    empty_.HorizontalAlignment(HorizontalAlignment::Stretch);
    empty_.Spacing(16);
    empty_.Padding({12, 0, 12, 0});
    empty_.Children().Append(illustration_);
    heading_.FontSize(17);
    heading_.FontWeight(Windows::UI::Text::FontWeight{500});
    heading_.Foreground(style_.primary());
    heading_.TextWrapping(TextWrapping::Wrap);
    heading_.TextAlignment(TextAlignment::Center);
    Automation::AutomationProperties::SetHeadingLevel(
        heading_, Automation::Peers::AutomationHeadingLevel::Level2);
    empty_.Children().Append(heading_);
    empty_create_ = NewButton(false);
    empty_.Children().Append(empty_create_);
    page_.Children().Append(empty_);
  }

  void Theme() {
    const bool dark = root_.ActualTheme() == ElementTheme::Dark;
    const auto paper = dark ? Windows::UI::Color{255, 34, 34, 34}
                            : Windows::UI::Color{255, 245, 245, 245};
    const auto base =
        style_.high_contrast()
            ? Windows::UI::ViewManagement::UISettings().GetColorValue(
                  Windows::UI::ViewManagement::UIColorType::Background)
            : paper;
    page_.Background(Brush(base));
    image_editor_.root().Background(page_.Background());
    tools_.palette.Background(Brush(base));
    tools_.zoom.Background(Brush(base));
    inspector_.card.Background(Brush(base));
    tools_.UpdateSelection();
    if (!illustration_.Child() || dark_ != dark) {
      dark_ = dark;
      illustration_.Child(FolioEmptyArt(dark));
    }
  }

  void Message(const hstring& text) {
    notice_.Text(text);
    notice_.Visibility(text.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
    CompactEmpty();
    if (!text.empty())
      scroll_.ChangeView(nullptr, 0.0, nullptr, true);
  }

  bool ReadList() {
    try {
      auto data = Take(api_.list(workspace_, child_));
      if (!data)
        return false;
      auto items = data.GetNamedArray(L"rows");
      const auto life = Weak();
      const auto listing = list_generation_;
      DismissActions();
      if (life.expired() || listing + 1 != list_generation_)
        return false;
      entries_.clear();
      rows_.Children().Clear();
      trash_.clear();
      trash_rows_.Children().Clear();
      for (auto value : items) {
        auto row = value.GetObject();
        Entry entry{to_string(row.GetNamedString(L"id")),
                    row.GetNamedString(L"name"),
                    row.GetNamedBoolean(L"recovery")};
        if (!ValidToken(entry.id))
          return false;
        Append(entry, row);
        entries_.push_back(std::move(entry));
      }
      if (api_.manage && data.HasKey(L"trash")) {
        for (auto value : data.GetNamedArray(L"trash")) {
          const auto row = value.GetObject();
          Entry entry{to_string(row.GetNamedString(L"id")),
                      row.GetNamedString(L"name"), false};
          if (!ValidToken(entry.id))
            return false;
          AppendTrash(entry, row);
          trash_.push_back(std::move(entry));
        }
      }
      heading_.Text(entries_.empty() && trash_.empty()
                        ? L"A little room to create."
                        : L"Choose a Folio or start fresh.");
      Message(data.GetNamedString(L"failure", L""));
      Filter();
      return true;
    } catch (const hresult_error&) {
      return false;
    }
  }

  static hstring BackupDate(double seconds) {
    if (!(seconds > 0 && seconds <= 253402300799.0))
      return {};
    try {
      using Windows::Globalization::DateTimeFormatting::DateTimeFormatter;
      const auto timestamp =
          clock::from_time_t(static_cast<std::time_t>(seconds));
      const auto zone = Windows::Globalization::Calendar().GetTimeZone();
      return L" · " + DateTimeFormatter(L"shortdate").Format(timestamp, zone) +
             L" " + DateTimeFormatter(L"shorttime").Format(timestamp, zone);
    } catch (const hresult_error&) {
      return {};
    }
  }

  void Append(Entry& entry, const Json& row) {
    const auto& name = entry.name;
    auto& label = entry.label;
    label.Text(name);
    label.Foreground(style_.primary());
    label.FontSize(13);
    label.FontWeight(Windows::UI::Text::FontWeight{500});
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    auto& button = entry.button;
    button =
        style_.MakeButton((entry.recovery ? hstring(L"Open Recovered Copy of ")
                                          : hstring(L"Open ")) +
                          name);
    button.Click([this, life = Weak(), id = entry.id, recovery = entry.recovery,
                  token = list_generation_](auto&&, auto&&) {
      if (!life.expired() && visible_ && token == list_generation_)
        Select(id, recovery);
    });
    if (entry.recovery) {
      StackPanel card;
      card.Background(style_.address());
      card.CornerRadius(Radius(9));
      card.Spacing(6);
      card.Padding({10, 10, 10, 10});
      label.TextWrapping(TextWrapping::Wrap);
      label.MaxLines(2);
      card.Children().Append(label);
      const auto reason = row.GetNamedString(L"recoveryReason", L"");
      if (!reason.empty()) {
        TextBlock explanation;
        explanation.Text(reason == L"missingMedia"
                             ? L"Some media is missing from the original."
                         : reason == L"incompatible"
                             ? L"This version of Aven can’t read the original."
                             : L"The original couldn’t open.");
        explanation.TextWrapping(TextWrapping::Wrap);
        explanation.FontSize(13);
        explanation.Foreground(style_.primary());
        card.Children().Append(explanation);
      }
      TextBlock detail;
      detail.Text(L"Local backup" +
                  BackupDate(row.GetNamedNumber(L"recoveryDate", 0)));
      detail.TextWrapping(TextWrapping::Wrap);
      detail.FontSize(12);
      detail.Foreground(style_.secondary());
      card.Children().Append(detail);
      button.Content(box_value(L"Open Recovered Copy"));
      button.Background(style_.selected());
      ToolTipService::SetToolTip(
          button,
          box_value(L"Create a private copy. The original stays unchanged."));
      card.Children().Append(button);
      entry.host = card;
    } else {
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.Padding({10, 10, 10, 10});
      button.CornerRadius(Radius(9));
      Grid content;
      ColumnDefinition leading;
      leading.Width({27, GridUnitType::Pixel});
      content.ColumnDefinitions().Append(leading);
      content.ColumnDefinitions().Append(ColumnDefinition());
      content.Children().Append(NamedGlyph(L"doc.text"));
      StackPanel captions;
      captions.Spacing(3);
      captions.Children().Append(label);
      entry.unsaved.Text(L"Not saved");
      entry.unsaved.FontSize(12);
      entry.unsaved.Foreground(style_.primary());
      entry.unsaved.Visibility(Visibility::Collapsed);
      captions.Children().Append(entry.unsaved);
      Grid::SetColumn(captions, 1);
      content.Children().Append(captions);
      button.Content(content);
      entry.host = button;
      if (api_.manage && row.HasKey(L"generation"))
        AddActions(entry, row, false);
    }
    rows_.Children().Append(entry.host);
  }

  void Filter() {
    const auto query = search_.Text();
    bool any = false;
    for (auto& entry : entries_) {
      const bool selected = !entry.recovery && id_ == entry.id;
      const bool match = Matches(entry.name, query);
      entry.host.Visibility(match ? Visibility::Visible
                                  : Visibility::Collapsed);
      any |= match;
      if (entry.recovery)
        continue;
      const auto background = selected ? style_.result() : style_.clear();
      if (entry.more)
        entry.host.as<Grid>().Background(background);
      else
        entry.button.Background(background);
      entry.unsaved.Visibility(selected && unsaved_ ? Visibility::Visible
                                                    : Visibility::Collapsed);
      Automation::AutomationProperties::SetItemStatus(
          entry.button,
          selected ? (unsaved_ ? L"Selected, not saved" : L"Selected") : L"");
    }
    const auto trash_count = FilterTrash(query);
    no_results_.Visibility(!any && !trash_count && !query.empty()
                               ? Visibility::Visible
                               : Visibility::Collapsed);
    CompactEmpty();
  }

  static bool ValidToken(const std::string& token) {
    return !token.empty() && token.find('\0') == std::string::npos;
  }

  static bool Matches(const hstring& name, const hstring& query) {
    return query.empty() ||
           FindNLSStringEx(LOCALE_NAME_USER_DEFAULT,
                           FIND_FROMSTART | NORM_IGNORECASE, name.c_str(),
                           static_cast<int>(name.size()), query.c_str(),
                           static_cast<int>(query.size()), nullptr, nullptr,
                           nullptr, 0) >= 0;
  }

  size_t FilterTrash(const hstring& query) {
    size_t count = 0;
    for (auto& entry : trash_) {
      const bool match = Matches(entry.name, query);
      count += match;
      entry.host.Visibility(match ? Visibility::Visible
                                  : Visibility::Collapsed);
    }
    trash_toggle_.Visibility(count ? Visibility::Visible
                                   : Visibility::Collapsed);
    trash_rows_.Visibility(count && trash_expanded_ ? Visibility::Visible
                                                    : Visibility::Collapsed);
    if (count) {
      const auto title =
          L"Trash (" + to_hstring(static_cast<uint32_t>(count)) + L")";
      Name(trash_toggle_, title);
      ToolTipService::SetToolTip(
          trash_toggle_, box_value(trash_expanded_ ? hstring(L"Collapse Trash")
                                                   : hstring(L"Expand Trash")));
      Automation::AutomationProperties::SetItemStatus(
          trash_toggle_, trash_expanded_ ? L"Expanded" : L"Collapsed");
      trash_toggle_.Content(style_.RowLabel(
          NamedGlyph(trash_expanded_ ? L"chevron.down" : L"chevron.right", 12),
          title));
    }
    return count;
  }

  void CancelConfirmation() {
    ++confirmation_generation_;
    const auto popup = std::exchange(confirmation_, nullptr);
    confirm_ = cancel_ = nullptr;
    if (popup && popup.IsOpen())
      popup.Hide();
  }

  void DismissActions() {
    ++list_generation_;
    const auto menu = std::exchange(actions_menu_, nullptr);
    CancelConfirmation();
    if (menu)
      menu.Hide();
  }

  const Entry* Current(const Request& request) const {
    if (!visible_ || !api_.manage || !workspace_ ||
        request.listing != list_generation_ ||
        root_.Visibility() != Visibility::Visible ||
        list_.Visibility() != Visibility::Visible)
      return nullptr;
    const bool trash =
        request.action == Action::Restore || request.action == Action::Delete;
    if (trash && !trash_expanded_)
      return nullptr;
    for (const auto& entry : trash ? trash_ : entries_) {
      if (entry.id == request.id && entry.generation == request.generation &&
          entry.more && entry.host.Visibility() == Visibility::Visible)
        return &entry;
    }
    return nullptr;
  }

  void AppendTrash(Entry& entry, const Json& row) {
    entry.label.Text(entry.name);
    entry.label.FontSize(13);
    entry.label.Foreground(style_.primary());
    entry.label.TextTrimming(TextTrimming::CharacterEllipsis);
    entry.label.VerticalAlignment(VerticalAlignment::Center);
    ToolTipService::SetToolTip(entry.label, box_value(entry.name));
    entry.button = style_.MakeButton(L"Restore " + entry.name);
    entry.button.Content(box_value(L"Restore"));
    entry.button.Padding({6, 0, 6, 0});
    AddActions(entry, row, true);
    trash_rows_.Children().Append(entry.host);
  }

  void AddActions(Entry& entry, const Json& row, bool trash) {
    entry.generation = to_string(row.GetNamedString(L"generation"));
    if (!ValidToken(entry.generation))
      throw hresult_invalid_argument();
    Grid line;
    line.CornerRadius(Radius(9));
    line.Background(style_.clear());
    line.ColumnSpacing(2);
    line.ColumnDefinitions().Append(ColumnDefinition());
    const auto extra = [&](const FrameworkElement& child) {
      ColumnDefinition column;
      column.Width({1, GridUnitType::Auto});
      Grid::SetColumn(child,
                      static_cast<int32_t>(line.ColumnDefinitions().Size()));
      line.ColumnDefinitions().Append(column);
      line.Children().Append(child);
    };
    const auto action = [this, life = Weak(), id = entry.id,
                         generation = entry.generation,
                         listing = list_generation_](Action kind) {
      if (life.expired())
        return;
      Request request{kind, id, generation, listing};
      if (!Current(request))
        return;
      // Let the native menu finish dispatching before replacing a row or
      // presenting a second flyout on its button.
      root_.DispatcherQueue().TryEnqueue([this, life, request] {
        if (life.expired() || !Current(request) || composing())
          return;
        if (request.action == Action::OpenTab ||
            request.action == Action::Split) {
          Promote(request.id, request.generation,
                  request.action == Action::Split);
          return;
        }
        if (request.action == Action::Trash || request.action == Action::Delete)
          Ask(request);
        else
          Manage(request);
      });
    };
    if (trash) {
      line.Padding({10, 5, 0, 5});
      line.Children().Append(entry.label);
      entry.button.Click([action](auto&&, auto&&) { action(Action::Restore); });
      extra(entry.button);
    } else {
      line.Children().Append(entry.button);
    }

    MenuFlyout menu;
    menu.ShouldConstrainToRootBounds(false);
    menu.Opening([this, life = Weak(), token = list_generation_](
                     const auto& sender, auto&&) {
      const auto flyout = sender.template as<MenuFlyout>();
      if (life.expired() || !visible_ || list_generation_ != token ||
          composing()) {
        flyout.Hide();
        return;
      }
      actions_menu_ = flyout;
    });
    const auto add = [&](const wchar_t* label, Action kind) {
      MenuFlyoutItem item;
      item.Text(label);
      item.Click([action, kind](auto&&, auto&&) { action(kind); });
      menu.Items().Append(item);
    };
    if (trash) {
      add(L"Restore", Action::Restore);
      add(L"Delete Permanently…", Action::Delete);
    } else {
      if (tab_command && api_.tab) {
        add(L"Open in Tab", Action::OpenTab);
        add(L"Add to Split View", Action::Split);
        menu.Opening([this, life = Weak(), id = entry.id,
                      generation = entry.generation,
                      token = list_generation_](const auto& sender, auto&&) {
          if (life.expired() || !visible_ || token != list_generation_ ||
              !api_.tab)
            return;
          const auto items = sender.template as<MenuFlyout>().Items();
          items.GetAt(0).IsEnabled(
              api_.tab(workspace_, child_, 7, id.c_str(), generation.c_str()));
          items.GetAt(1).Visibility(
              api_.tab(workspace_, child_, 8, id.c_str(), generation.c_str())
                  ? Visibility::Visible
                  : Visibility::Collapsed);
        });
      }
      add(L"Duplicate", Action::Duplicate);
      add(L"Move to Trash…", Action::Trash);
    }
    entry.menu = menu;
    entry.button.ContextFlyout(menu);
    entry.more = style_.MakeButton(L"Actions for " + entry.name, true);
    ToolTipService::SetToolTip(entry.more, box_value(L"Folio actions"));
    entry.more.Content(NamedGlyph(L"ellipsis", 16));
    entry.more.Width(28);
    entry.more.Height(28);
    entry.more.VerticalAlignment(VerticalAlignment::Center);
    entry.more.Flyout(menu);
    extra(entry.more);
    line.ContextFlyout(menu);
    entry.host = line;
  }

  void Promote(const std::string& id,
               const std::string& generation,
               bool split) {
    const auto life = Weak();
    const auto action = split ? FolioTabAction::kSplit : FolioTabAction::kOpen;
    if (!visible_ || !tab_command || !CanLeave() || life.expired())
      return;
    if (!tab_command(action, id, generation.c_str())) {
      if (!life.expired() && visible_)
        Message(
            L"Couldn’t open that Folio. Finish editing or retry the save and "
            L"try again.");
      return;
    }
    if (!life.expired())
      ReleasePane();
  }

  void Ask(const Request& request) {
    const auto life = Weak();
    CancelConfirmation();
    if (life.expired())
      return;
    const auto* entry = Current(request);
    if (!entry)
      return;
    const auto anchor = entry->more;
    const bool permanent = request.action == Action::Delete;
    const auto title = permanent ? L"Delete “" + entry->name + L"” permanently?"
                                 : L"Move “" + entry->name + L"” to Trash?";
    const hstring explanation =
        permanent
            ? L"This removes the drawing, its local media and its recovery "
              L"copy from this PC. You can’t undo this."
            : L"This closes the Folio in every window. You can restore it from "
              L"Trash. Shared links stay active. To revoke access, choose Stop "
              L"Sharing in a sharing-enabled version of Aven first.";
    StackPanel body;
    body.Width(294);
    body.Spacing(12);
    TextBlock heading;
    heading.Text(title);
    heading.FontSize(16);
    heading.FontWeight(Windows::UI::Text::FontWeight{600});
    heading.TextWrapping(TextWrapping::Wrap);
    heading.TextTrimming(TextTrimming::CharacterEllipsis);
    heading.MaxLines(3);
    body.Children().Append(heading);
    TextBlock detail;
    detail.Text(explanation);
    detail.TextWrapping(TextWrapping::Wrap);
    body.Children().Append(detail);
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.HorizontalAlignment(HorizontalAlignment::Right);
    actions.Spacing(8);
    const auto token = confirmation_generation_;
    cancel_ = Button();
    cancel_.Content(box_value(L"Cancel"));
    cancel_.Click([this, life, token](auto&&, auto&&) {
      if (!life.expired() && token == confirmation_generation_)
        CancelConfirmation();
    });
    actions.Children().Append(cancel_);
    confirm_ = Button();
    confirm_.Content(box_value(permanent ? hstring(L"Delete Permanently")
                                         : hstring(L"Move to Trash")));
    confirm_.Click([this, life, token, request](auto&&, auto&&) {
      if (life.expired() || token != confirmation_generation_ ||
          !confirmation_ || !confirmation_.IsOpen())
        return;
      CancelConfirmation();
      if (!life.expired() && Current(request) && !composing())
        Manage(request);
    });
    actions.Children().Append(confirm_);
    body.Children().Append(actions);
    body.KeyDown(
        [this, life, token](auto&&, const Input::KeyRoutedEventArgs& args) {
          if (life.expired() || token != confirmation_generation_ ||
              args.Key() != Windows::System::VirtualKey::Escape)
            return;
          args.Handled(true);
          CancelConfirmation();
        });
    Flyout popup;
    popup.ShouldConstrainToRootBounds(false);
    Name(body, title);
    popup.Content(body);
    popup.Opened([this, life, token](auto&&, auto&&) {
      if (!life.expired() && token == confirmation_generation_ && visible_)
        cancel_.Focus(FocusState::Programmatic);
    });
    popup.Closed([this, life, token](auto&&, auto&&) {
      if (!life.expired() && token == confirmation_generation_)
        CancelConfirmation();
    });
    confirmation_ = popup;
    popup.ShowAt(anchor);
  }

  void Problem(Action action, const hstring& error) {
    if (error == L"stale") {
      if ((pane_ && !ReadInfo(false)) || !ReadList()) {
        Hide();
        return;
      }
      Message(L"This Folio changed. Choose it again to continue.");
    } else if (error == L"busy") {
      Message(
          L"Finish editing or retry the save in the open Folio, then try "
          L"again.");
    } else if (error == L"shared") {
      Message(
          L"Sharing status is unavailable. Use a sharing-enabled version of "
          L"Aven to check access.");
    } else if (action == Action::Duplicate) {
      Message(
          L"Couldn’t copy this Folio. Check its media and the free space on "
          L"this PC.");
    } else if (action == Action::Restore) {
      Message(L"Couldn’t restore this Folio. Check file access and try again.");
    } else if (action == Action::Delete) {
      Message(L"Couldn’t delete this Folio. Check sharing and file access.");
    } else {
      Message(
          L"Couldn’t save this Folio or move it to Trash. Your edits are still "
          L"open.");
    }
  }

  void Manage(const Request& request) {
    const auto life = Weak();
    const auto workspace = workspace_;
    const auto peers = panels_;
    const auto action = request.action;
    const bool opens = action == Action::Duplicate || action == Action::Restore;
    // The inline editor sends committed input directly to Canvas. Never
    // finalize preedit text or interrupt a pointer gesture for a file action.
    // Keep every pane attached until the bridge confirms the file change.
    for (const auto& ref : peers) {
      auto* panel = ref.panel;
      if (ref.life.expired() || panel->workspace_ != workspace || !panel->pane_)
        continue;
      const bool source =
          (action == Action::Trash || action == Action::Duplicate) &&
          panel->id_ == request.id;
      if (!source && !(panel == this && opens))
        continue;
      if (panel->draft_ || panel->composing() ||
          panel->canvas_.manipulating() || !panel->Flush()) {
        if (!life.expired() && Current(request))
          Problem(action, L"busy");
        return;
      }
      if (life.expired() || !Current(request))
        return;
    }
    if (!Current(request) || composing())
      return;
    std::string result;
    try {
      const auto data =
          Take(api_.manage(workspace, child_, static_cast<int32_t>(action),
                           request.id.c_str(), request.generation.c_str()));
      if (!data) {
        Hide();
        return;
      }
      if (data.HasKey(L"error")) {
        Problem(action, data.GetNamedString(L"error"));
        return;
      }
      result = to_string(data.GetNamedString(L"id"));
      if (!ValidToken(result) ||
          (action != Action::Duplicate && result != request.id)) {
        Hide();
        return;
      }
    } catch (const hresult_error&) {
      Hide();
      return;
    }

    // A confirmed trash operation retires the writer in the shared store.
    // Close that handle even if its window is hidden. Never re-present a
    // concealed panel to synchronize its list: reactivation reloads it.
    if (action == Action::Trash) {
      for (const auto& ref : peers) {
        auto* panel = ref.panel;
        if (ref.life.expired() || panel->workspace_ != workspace ||
            !panel->pane_ || panel->id_ != request.id)
          continue;
        if (!panel->RetirePane() && !ref.life.expired())
          panel->Hide();
      }
    }
    for (const auto& ref : peers) {
      auto* panel = ref.panel;
      if (ref.life.expired() || panel == this ||
          panel->workspace_ != workspace || !panel->visible_ ||
          panel->composing())
        continue;
      panel->Refresh();
    }
    if (life.expired() || !visible_ || workspace_ != workspace ||
        request.listing != list_generation_)
      return;
    if (opens) {
      search_.Text(L"");
      Select(result, false);
      return;
    }
    if (action == Action::Trash) {
      trash_expanded_ = true;
      if (tab_change)
        tab_change();
    }
    if (Refresh() && !life.expired()) {
      if (trash_toggle_.Visibility() == Visibility::Visible)
        trash_toggle_.Focus(FocusState::Programmatic);
      else
        search_.Focus(FocusState::Programmatic);
    }
  }

  struct ImageRequest : FolioImages::Prepared {
    std::optional<FolioCanvas::WorldPoint> at;
    bool paste = false, bitmap = false, dropped_bytes = false;
    std::wstring path;
  };

  struct ImageDraft {
    uint32_t id;
    hstring name;
    AvenFolioImage frame{};
    FolioImages::Prepared preview;
  };

  void DiscardDraft() {
    if (draft_)
      api_.finish_image(pane_, draft_->id, nullptr);
    ClearDraft();
  }

  void ClearDraft() {
    if (!draft_)
      return;
    draft_.reset();
    image_editor_.Hide();
    image_editor_.root().Visibility(Visibility::Collapsed);
    loading_.Visibility(Visibility::Collapsed);
  }

  void EndDraft(const AvenFolioImage* frame, bool failed = false) {
    if (!draft_)
      return;
    const auto life = Weak();
    const auto token = generation_;
    const auto result = api_.finish_image(pane_, draft_->id, frame);
    ClearDraft();
    if (life.expired() || token != generation_ || !visible_)
      return;
    if (!ReadInfo(false)) {
      Hide();
      return;
    }
    if (failed || (frame && !result)) {
      image_notice_.Text(
          failed
              ? L"Couldn’t open this image. Try adding the file again."
              : L"Couldn’t apply the edits. Select the image and try again.");
      image_notice_.Visibility(Visibility::Visible);
    }
    focus_canvas_ = true;
    body_.Visibility(Visibility::Visible);
  }

  static bool CopyOriginal(void* context,
                           const uint8_t* bytes,
                           size_t length) noexcept try {
    if (!bytes || !length || length > 32 * 1024 * 1024)
      return false;
    static_cast<ImageDraft*>(context)->preview.bytes.assign(bytes,
                                                            bytes + length);
    return true;
  } catch (...) {
    return false;
  }

  bool EditImage() {
    const auto id = inspector_.image_id();
    if (!id || draft_ || image_ || !visible_ || !pane_ || failed_ ||
        composing() || !canvas_.CanImport() || !api_.image_editor())
      return false;
    const auto life = Weak();
    auto draft = std::make_shared<ImageDraft>();
    draft->id = id;
    draft->name = inspector_.image_name();
    draft_ = draft;
    ResetImage();
    // Hide the HWND and drop its textures before opening a draft. Detach
    // invalidates older drafts. Keep layout from reattaching until Done.
    placed_ = false;
    canvas_.Hide();
    if (life.expired() || draft_ != draft)
      return true;
    body_.Visibility(Visibility::Collapsed);
    loading_.Visibility(Visibility::Visible);
    if (!api_.begin_image(pane_, id, draft.get(), CopyOriginal,
                          &draft->frame)) {
      EndDraft(nullptr, true);
      return true;
    }
    LoadDraft(root_.DispatcherQueue(), this, life, draft);
    return true;
  }

  static winrt::fire_and_forget LoadDraft(
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      FolioPanel* panel,
      std::weak_ptr<int> life,
      std::shared_ptr<ImageDraft> draft) {
    try {
      co_await winrt::resume_background();
      auto& image = draft->preview;
      const bool ok = FolioImages::Decode(image.bytes.data(),
                                          image.bytes.size(), image.pixels);
      std::vector<uint8_t>().swap(image.bytes);
      queue.TryEnqueue([panel, life, draft, ok] {
        if (life.expired() || panel->draft_ != draft)
          return;
        if (!ok) {
          panel->EndDraft(nullptr, true);
          return;
        }
        try {
          panel->image_editor_.Show(std::move(draft->preview.pixels),
                                    draft->frame, draft->name, panel->api_);
          panel->loading_.Visibility(Visibility::Collapsed);
          panel->image_editor_.root().Visibility(Visibility::Visible);
          panel->image_editor_.Focus();
        } catch (...) {
          if (!life.expired() && panel->draft_ == draft)
            panel->EndDraft(nullptr, true);
        }
      });
    } catch (...) {
      // The dispatcher may already be shutting down.
    }
  }

  void ResetImage() {
    image_.reset();
    image_notice_.Visibility(Visibility::Collapsed);
  }

  std::shared_ptr<ImageRequest> BeginImage() {
    if (!pane_ || !visible_ || failed_ || composing() || image_ ||
        !canvas_.CanImport())
      return {};
    return image_ = std::make_shared<ImageRequest>();
  }

  void FinishImage(const std::shared_ptr<ImageRequest>& request,
                   UINT width,
                   UINT height) {
    if (image_ != request)
      return;
    const auto life = Weak();
    if (request->at &&
        canvas_.DeferImageDrop([this, life, request, width, height] {
          if (!life.expired())
            FinishImage(request, width, height);
        }))
      return;
    image_.reset();
    if (!canvas_.CanImport() || composing() ||
        (request->paste && !canvas_.CanPasteImage()))
      return;
    const auto token = generation_;
    const bool added = width && height && canvas_.Insert(request, request->at);
    if (life.expired() || token != generation_)
      return;
    image_notice_.Text(
        L"Couldn’t add the image. Try a local PNG or JPEG up to 32 MB and 40 "
        L"megapixels.");
    image_notice_.Visibility(added ? Visibility::Collapsed
                                   : Visibility::Visible);
    if (added && !life.expired() && token == generation_)
      canvas_.Focus();
  }

  // Keep file reads and initial validation off the UI thread. The worker
  // owns only the input. All pane access stays on its dispatcher.
  static winrt::fire_and_forget LoadImage(
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      FolioPanel* panel,
      std::weak_ptr<int> life,
      std::shared_ptr<ImageRequest> request) {
    try {
      co_await winrt::resume_background();
      if (!request->path.empty())
        request->bytes = FolioImages::Read(request->path);
      if (request->bitmap)
        request->bytes = FolioImages::EncodeBitmap(request->bytes);
      auto& pixels = request->pixels;
      if (request->dropped_bytes)
        FolioImages::TrimDropPadding(request->bytes);
      const bool ok = FolioImages::Decode(request->bytes.data(),
                                          request->bytes.size(), pixels);
      queue.TryEnqueue([panel, life, request, w = ok ? pixels.source_width : 0,
                        h = ok ? pixels.source_height : 0] {
        if (!life.expired())
          panel->FinishImage(request, w, h);
      });
    } catch (...) {
      // The dispatcher may already be shutting down.
    }
  }

  void BuildEditor() {
    const auto life = Weak();
    Row(editor_, GridUnitType::Pixel, 44);
    Row(editor_, GridUnitType::Auto);
    Row(editor_, GridUnitType::Star);
    page_.Children().Append(editor_);
    Grid header;
    header.Margin({14, 0, 14, 0});
    header.ColumnSpacing(8);
    ColumnDefinition auto_column;
    auto_column.Width({1, GridUnitType::Auto});
    header.ColumnDefinitions().Append(auto_column);
    header.ColumnDefinitions().Append(ColumnDefinition());
    auto trailing = trailing_;
    trailing.Width({1, GridUnitType::Auto});
    ColumnDefinition actions;
    actions.Width({1, GridUnitType::Auto});
    header.ColumnDefinitions().Append(actions);
    header.ColumnDefinitions().Append(trailing);
    tab_actions_ = style_.MakeButton(L"Folio tab actions", true);
    tab_actions_.Visibility(Visibility::Collapsed);
    tab_actions_.Width(32);
    tab_actions_.Content(NamedGlyph(L"ellipsis", 16));
    ToolTipService::SetToolTip(tab_actions_, box_value(L"Folio tab actions"));
    // Reserve the center of a split header, as in FolioPane.swift.
    // Reuse the SplitBoard grip, detach and close glyphs. Narrow panes
    // collapse the strip into the keyboard-accessible action menu.
    Grid::SetColumn(tab_strip_, 2);
    tab_strip_.Orientation(Orientation::Horizontal);
    tab_strip_.Spacing(2);
    tab_strip_.VerticalAlignment(VerticalAlignment::Center);
    tab_strip_.Children().Append(tab_actions_);
    header.Children().Append(tab_strip_);
    const auto button = [&](const wchar_t* label, const wchar_t* glyph,
                            FolioTabAction action) {
      auto control = style_.MakeButton(label, true);
      control.Width(24);
      control.Height(24);
      control.MinWidth(0);
      control.MinHeight(0);
      control.Padding({});
      control.Content(NamedGlyph(glyph, 10, true));
      ToolTipService::SetToolTip(control, box_value(hstring(label)));
      control.Click([this, life, action](auto&&, auto&&) {
        if (life.expired() || !visible_ || !split_tab_ || !pane_)
          return;
        root_.DispatcherQueue().TryEnqueue(
            [this, life, action, token = generation_] {
              if (!life.expired() && visible_ && token == generation_ &&
                  pane_ && split_tab_ && tab_command)
                tab_command(action, tab_id_, nullptr);
            });
      });
      control.Visibility(Visibility::Collapsed);
      tab_strip_.Children().Append(control);
      return control;
    };
    detach_tab_ = button(L"Unsplit Tile", L"rectangle.on.rectangle",
                         FolioTabAction::kUnsplit);
    close_tab_ = button(L"Close Tile", L"xmark", FolioTabAction::kClose);
    tab_actions_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !visible_ || !pane_ || !tab_command)
        return;
      MenuFlyout menu;
      menu.ShouldConstrainToRootBounds(false);
      const auto add = [&](const wchar_t* label, FolioTabAction action) {
        MenuFlyoutItem item;
        item.Text(label);
        item.Click([this, life, action, token = generation_](auto&&, auto&&) {
          if (life.expired() || !visible_ || token != generation_ || !pane_)
            return;
          root_.DispatcherQueue().TryEnqueue([this, life, action, token] {
            if (life.expired() || !visible_ || token != generation_ || !pane_ ||
                !tab_command)
              return;
            if (tab_id_.empty()) {
              for (const auto& row : entries_) {
                if (!row.recovery && row.id == id_) {
                  Promote(row.id, row.generation,
                          action == FolioTabAction::kSplit);
                  break;
                }
              }
            } else {
              tab_command(action, tab_id_, nullptr);
            }
          });
        });
        menu.Items().Append(item);
      };
      if (tab_id_.empty()) {
        add(L"Open in Tab", FolioTabAction::kOpen);
        if (api_.tab(workspace_, child_, 8, id_.c_str(), nullptr))
          add(L"Add to Split View", FolioTabAction::kSplit);
      } else {
        if (split_tab_) {
          if (api_.tab(workspace_, child_, 13, tab_id_.c_str(), nullptr))
            add(L"Next Layout", FolioTabAction::kNextLayout);
          add(L"Rotate Panes", FolioTabAction::kRotate);
          add(L"Remove from Split", FolioTabAction::kUnsplit);
        }
        add(L"Close Tab", FolioTabAction::kClose);
      }
      actions_menu_ = menu;
      menu.ShowAt(tab_actions_);
    });
    back_ = style_.MakeButton(L"Back to Folios", true);
    back_.Content(NamedGlyph(L"chevron.left"));
    back_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_)
        Back();
    });
    header.Children().Append(back_);
    title_ = style_.InlineTitle(L"", Windows::UI::Text::FontWeight{600});
    title_.PlaceholderText(L"Untitled Folio");
    title_.FontSize(15);
    title_.MinHeight(20);
    placeholder_.Text(L"Untitled Folio");
    placeholder_.TextTrimming(TextTrimming::CharacterEllipsis);
    placeholder_.FontSize(15);
    placeholder_.FontWeight(Windows::UI::Text::FontWeight{600});
    placeholder_.Foreground(style_.secondary());
    placeholder_.VerticalAlignment(VerticalAlignment::Center);
    placeholder_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        placeholder_, Automation::Peers::AccessibilityView::Raw);
    Grid::SetColumn(placeholder_, 1);
    header.Children().Append(placeholder_);
    title_.UseSystemFocusVisuals(true);
    Name(title_, L"Folio title");
    ToolTipService::SetToolTip(title_, box_value(L"Rename Folio"));
    Grid::SetColumn(title_, 1);
    title_.TextCompositionStarted([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_)
        title_ime_ = true;
    });
    title_.TextCompositionEnded([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_) {
        title_ime_ = false;
        Rename();
      }
    });
    title_.TextChanged([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      placeholder_.Visibility(title_.Text().empty() ? Visibility::Visible
                                                    : Visibility::Collapsed);
      if (visible_ && pane_ && !title_ime_)
        Rename();
    });
    title_.KeyDown([this, life](auto&&, const Input::KeyRoutedEventArgs& args) {
      if (!life.expired() && visible_ && !title_ime_ &&
          args.Key() == Windows::System::VirtualKey::Enter) {
        args.Handled(true);
        if (Rename())
          Focus();
      }
    });
    header.Children().Append(title_);
    saved_.FontSize(12);
    saved_.Foreground(style_.secondary());
    saved_.VerticalAlignment(VerticalAlignment::Center);
    Name(saved_, L"Saved on this PC");
    saved_.HorizontalAlignment(HorizontalAlignment::Right);
    Grid::SetColumn(saved_, 3);
    header.Children().Append(saved_);
    retry_ = style_.MakeButton(L"Not saved · Retry");
    retry_.Background(style_.address());
    Automation::AutomationProperties::SetLiveSetting(
        retry_, Automation::Peers::AutomationLiveSetting::Polite);
    retry_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && visible_ && Flush())
        Focus();
    });
    retry_.HorizontalAlignment(HorizontalAlignment::Right);
    Grid::SetColumn(retry_, 3);
    header.Children().Append(retry_);
    editor_.Children().Append(header);
    image_notice_.Margin({14, 2, 14, 8});
    image_notice_.TextWrapping(TextWrapping::Wrap);
    loading_.Text(L"Opening image…");
    loading_.HorizontalAlignment(HorizontalAlignment::Center);
    loading_.VerticalAlignment(VerticalAlignment::Center);
    loading_.Visibility(Visibility::Collapsed);
    root_.Children().Append(loading_);
    image_editor_.root().Visibility(Visibility::Collapsed);
    root_.Children().Append(image_editor_.root());
    image_editor_.finish = [this, life](const AvenFolioImage* frame) {
      if (!life.expired())
        EndDraft(frame);
    };
    image_notice_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        image_notice_, Automation::Peers::AutomationLiveSetting::Polite);
    Grid::SetRow(image_notice_, 1);
    editor_.Children().Append(image_notice_);
    Grid::SetRow(stage_, 2);
    stage_.BorderBrush(style_.divider());
    stage_.BorderThickness({0, 1, 0, 0});
    stage_.SizeChanged([this, life](auto&&, const SizeChangedEventArgs& args) {
      if (!life.expired()) {
        tools_.Layout(args.NewSize().Width);
        inspector_.Layout(args.NewSize().Width, tools_.Height());
      }
    });
    stage_.Children().Append(inspector_.card);
    stage_.Children().Append(tools_.palette);
    stage_.Children().Append(tools_.zoom);
    error_.HorizontalAlignment(HorizontalAlignment::Center);
    error_.VerticalAlignment(VerticalAlignment::Center);
    error_.Spacing(12);
    error_.Visibility(Visibility::Collapsed);
    TextBlock problem;
    problem.Text(L"Can’t display the canvas. Your Folio is still open.");
    problem.TextWrapping(TextWrapping::Wrap);
    problem.TextAlignment(TextAlignment::Center);
    problem.Foreground(style_.primary());
    error_.Children().Append(problem);
    retry_canvas_ = style_.MakeButton(L"Retry Canvas");
    retry_canvas_.Background(style_.selected());
    retry_canvas_.Content(box_value(L"Retry Canvas"));
    retry_canvas_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && pane_ && visible_) {
        if (!ReadInfo(false)) {
          Hide();
          return;
        }
        RenderingFailed(false);
        focus_canvas_ = true;
        stage_.UpdateLayout();
        Position();
      }
    });
    error_.Children().Append(retry_canvas_);
    stage_.Children().Append(error_);
    editor_.Children().Append(stage_);
    const auto match = [this, life](WPARAM key) -> hstring {
      if (life.expired() || !pane_ || !visible_ || failed_ || composing() ||
          !canvas_.window() || GetFocus() != canvas_.window())
        return {};
      const auto id = tools_.Match(key);
      // Keep both chords local for the duration of a multi-selection. A
      // held Group key must not fall through to browser Find Next as soon
      // as the selection becomes grouped. Group() checks the direction.
      if ((id == L"group" || id == L"ungroup") && !inspector_.CanGroup(false) &&
          !inspector_.CanGroup(true))
        return {};
      return id;
    };
    tools_.choose_image = [this, life] {
      if (life.expired())
        return;
      const auto request = BeginImage();
      if (!request)
        return;
      auto path = FolioImages::Choose(parent_);
      if (life.expired() || image_ != request)
        return;
      if (!path) {
        image_.reset();
        canvas_.Focus();
        return;
      }
      request->path = std::move(*path);
      LoadImage(root_.DispatcherQueue(), this, life, request);
    };
    canvas_.drop_image = [this, life](std::wstring path,
                                      FolioCanvas::WorldPoint at) {
      if (life.expired())
        return;
      if (auto request = BeginImage()) {
        request->path = std::move(path);
        request->at = at;
        LoadImage(root_.DispatcherQueue(), this, life, request);
      }
    };
    canvas_.accepts_drop = [this, life] {
      return !life.expired() && pane_ && visible_ && !failed_ && !draft_ &&
             !image_ && !composing();
    };
    canvas_.drop_bytes = [this, life](FolioDrop::Payload payload,
                                      FolioCanvas::WorldPoint at) {
      if (life.expired())
        return false;
      auto request = BeginImage();
      if (!request)
        return false;
      request->bytes = std::move(payload.image);
      request->dropped_bytes = !request->bytes.empty();
      request->path = std::move(payload.path);
      request->at = at;
      LoadImage(root_.DispatcherQueue(), this, life, request);
      return true;
    };
    canvas_.paste_image = [this, life] {
      if (life.expired() || !FolioImages::HasClipboardImage())
        return false;
      if (auto request = BeginImage()) {
        request->paste = true;
        request->bytes =
            FolioImages::Clipboard(canvas_.window(), request->bitmap);
        if (!life.expired() && image_ == request)
          LoadImage(root_.DispatcherQueue(), this, life, request);
      }
      return true;
    };
    canvas_.claims_shortcut = [match](WPARAM key) {
      return !match(key).empty();
    };
    canvas_.shortcut = [this, life, match](WPARAM key, bool repeat) {
      if (life.expired())
        return false;
      const auto id = match(key);
      if (id.empty())
        return tools_.SuppressFallback(key);
      if (repeat && id != L"zoomIn" && id != L"zoomOut")
        return true;
      if (id == L"group" || id == L"ungroup")
        inspector_.Group(id == L"ungroup");
      else
        tools_.Perform(id);
      return true;
    };
    canvas_.tab = [this, life](bool reverse) {
      if (life.expired() || !visible_ || !pane_)
        return;
      if (reverse)
        title_.Focus(FocusState::Keyboard);
      else
        tools_.Focus();
    };
  }

  void SaveStatus(bool unsaved) {
    retry_.Visibility(unsaved ? Visibility::Visible : Visibility::Collapsed);
    saved_.Visibility(unsaved ? Visibility::Collapsed : Visibility::Visible);
    if (unsaved_ != unsaved) {
      unsaved_ = unsaved;
      Filter();
    }
  }

  bool Rename() {
    if (!pane_)
      return true;
    if (title_ime_)
      return false;
    auto text = title_.Text();
    if (text == saved_title_)
      return true;
    if (std::wstring_view(text).find(L'\0') != std::wstring_view::npos) {
      title_.Text(saved_title_);
      return false;
    }
    const auto result = api_.rename(pane_, to_string(text).c_str());
    if (!result) {
      Hide();
      return false;
    }
    saved_title_ = text;
    SaveStatus(result == 4);
    if (tab_change)
      tab_change();
    // Preserve the mounted list, keyboard focus and scroll anchor while typing.
    if (!ReadInfo(false, true)) {
      Hide();
      return false;
    }
    return true;
  }

  bool ReadInfo(bool initial, bool renamed = false) {
    try {
      auto info = Take(api_.info(pane_));
      if (!info)
        return false;
      if (initial) {
        id_ = to_string(info.GetNamedString(L"id"));
        saved_title_ = info.GetNamedString(L"title");
        title_.Text(saved_title_);
      }
      if (renamed) {
        if (!info.HasKey(L"name"))
          return ReadList();  // Earlier desktop bridge.
        const auto name = info.GetNamedString(L"name");
        for (auto& entry : entries_) {
          if (entry.recovery || entry.id != id_)
            continue;
          entry.name = name;
          entry.label.Text(name);
          Name(entry.button, L"Open " + name);
          if (entry.more)
            Name(entry.more, L"Actions for " + name);
          ToolTipService::SetToolTip(entry.button, box_value(L"Open " + name));
          Filter();
          break;
        }
      }
      SaveStatus(info.GetNamedBoolean(L"unsaved"));
      const auto state = info.GetNamedObject(L"status");
      tools_.Shortcuts(info);
      tools_.Update(state);
      // Setting the title can synchronously lay out and fit the drawing.
      // Position owns the initial readback. Never replace it with the
      // pre-layout camera from the opening snapshot.
      if (!initial)
        tools_.ZoomLevel(info.GetNamedNumber(L"zoom", 0));
      inspector_.Update(state, tools_.Label(L"group"),
                        tools_.Label(L"ungroup"));
      inspector_.Layout(stage_.ActualWidth(), tools_.Height());
      return true;
    } catch (const hresult_error&) {
      return false;
    }
  }

  bool ReleasePane() {
    if (!pane_)
      return true;
    const auto life = Weak();
    const auto pane = pane_;
    if (!Flush() || life.expired() || pane_ != pane)
      return false;
    return RetirePane();
  }

  bool RetirePane() {
    const auto life = Weak();
    DiscardDraft();
    const auto close = api_.close;
    const auto token = ++generation_;
    placed_ = false;
    focus_canvas_ = false;
    // A native child losing focus can synchronously trigger LayoutUpdated.
    // Prevent a new surface from attaching to the pane being retired.
    const auto pane = std::exchange(pane_, nullptr);
    ResetImage();
    canvas_.Detach();
    const bool closed = close(pane) == 1;
    if (life.expired() || token != generation_)
      return false;
    inspector_.Dismiss();
    if (life.expired() || token != generation_)
      return false;
    tools_.Dismiss();
    if (life.expired() || token != generation_)
      return false;
    if (!closed) {
      pane_ = pane;
      SaveStatus(true);
      return false;
    }
    saved_title_ = L"";
    title_.Text(L"");
    id_.clear();
    return true;
  }

  void Back() {
    if (!tab_id_.empty())
      return;
    if (ReleasePane() && Refresh())
      Focus();
  }

  void Select(std::string id, bool recovery) {
    if (pane_ && !recovery && !id.empty() && id == id_) {
      Focus();
      return;
    }
    if (!ReleasePane())
      return;
    pane_ = api_.open(workspace_, child_, id.empty() ? nullptr : id.c_str(),
                      recovery ? 1 : 0);
    if (!pane_) {
      if (Refresh())
        Message(
            recovery ? L"Couldn’t save the copy. Check free space and file "
                       L"access, then try again."
            : id.empty()
                ? L"Couldn’t create a Folio. Check free space and file access."
                : L"Can’t open this Folio. It may be open in another window or "
                  L"require sharing support.");
      return;
    }
    if (id.empty() || recovery)
      search_.Text(L"");
    tools_.Reset();
    RenderingFailed(false);
    if (!ReadInfo(true) || (tab_id_.empty() && !ReadList())) {
      Hide();
      return;
    }
    focus_canvas_ = tab_id_.empty() || selected_tab_;
    Layout();
    root_.UpdateLayout();
    Position();
  }

  bool Attach() {
    const auto life = Weak();
    const auto token = ++generation_;
    return canvas_.Attach(
        parent_, api_, pane_,
        [this, life, token](uint32_t result) {
          if (life.expired() || token != generation_ || !visible_ || !pane_)
            return;
          image_notice_.Visibility(Visibility::Collapsed);
          if (!ReadInfo(false)) {
            Hide();
            return;
          }
          if (!result && !IsWindowVisible(canvas_.window()))
            RenderingFailed(true);
        },
        [this, life, token] {
          if (life.expired() || token != generation_ || !visible_)
            return;
          // Retire only after the native key handler has returned.
          root_.DispatcherQueue().TryEnqueue([this, life, token] {
            if (!life.expired() && token == generation_ && visible_)
              Back();
          });
        },
        [this, life, token] {
          if (life.expired() || token != generation_ || !image_)
            return false;
          image_.reset();
          return true;
        });
  }

  void RenderingFailed(bool failed) {
    failed_ = failed;
    if (failed) {
      placed_ = false;
      focus_canvas_ = false;
      canvas_.Hide();
      inspector_.Dismiss();
    }
    error_.Visibility(failed ? Visibility::Visible : Visibility::Collapsed);
    tools_.palette.Visibility(failed ? Visibility::Collapsed
                                     : Visibility::Visible);
    tools_.zoom.Visibility(tools_.palette.Visibility());
  }

  void CompactEmpty() {
    // The compact Library has one column. Use the vacant list area below New
    // Folio for the same illustration, without obscuring errors or results.
    const bool show = compact_ && !pane_ && entries_.empty() &&
                      trash_.empty() && notice_.Text().empty() &&
                      search_.Text().empty();
    if (show != compact_empty_) {
      compact_empty_ = show;
      empty_create_.Visibility(show ? Visibility::Collapsed
                                    : Visibility::Visible);
      if (show) {
        page_.Children().RemoveAt(0);
        Grid::SetRow(empty_, 2);
        list_.Children().Append(empty_);
      } else {
        list_.Children().RemoveAtEnd();
        Grid::SetRow(empty_, 0);
        page_.Children().InsertAt(0, empty_);
      }
    }
    illustration_.MaxHeight(
        std::max(0., root_.ActualHeight() - (show ? 188. : 144.)));
  }

  void Layout() {
    const bool tab = !tab_id_.empty();
    const bool compact = tab || root_.ActualWidth() < 550;
    compact_ = compact;
    const bool show_list = !tab && (!compact || !pane_);
    const bool show_page = tab || !compact || pane_;
    list_column_.Width(
        {compact ? 1. : std::clamp(root_.ActualWidth() * 0.31, 238., 320.),
         compact ? GridUnitType::Star : GridUnitType::Pixel});
    Grid::SetColumnSpan(list_, compact ? 2 : 1);
    Grid::SetColumn(page_, compact ? 0 : 1);
    Grid::SetColumnSpan(page_, compact ? 2 : 1);
    list_.Visibility(show_list ? Visibility::Visible : Visibility::Collapsed);
    page_.Visibility(show_page ? Visibility::Visible : Visibility::Collapsed);
    page_.Margin(tab ? Thickness{} : Thickness{compact ? 10. : 0., 0, 10, 10});
    empty_.Visibility(pane_ ? Visibility::Collapsed : Visibility::Visible);
    CompactEmpty();
    editor_.Visibility(pane_ ? Visibility::Visible : Visibility::Collapsed);
    back_.Visibility(!tab && compact ? Visibility::Visible
                                     : Visibility::Collapsed);
    tab_actions_.Visibility(tab_command && api_.tab ? Visibility::Visible
                                                    : Visibility::Collapsed);
    const bool strip = tab && split_tab_ && root_.ActualWidth() >= 330;
    if (strip != wide_strip_) {
      wide_strip_ = strip;
      trailing_.Width({1, strip ? GridUnitType::Star : GridUnitType::Auto});
      detach_tab_.Visibility(strip ? Visibility::Visible
                                   : Visibility::Collapsed);
      close_tab_.Visibility(detach_tab_.Visibility());
      tab_actions_.Content(NamedGlyph(
          strip ? L"line.3.horizontal" : L"ellipsis", strip ? 12 : 16));
    }
    const bool narrow = root_.ActualWidth() < (strip ? 480 : 380);
    saved_.Text(narrow ? L"Saved" : L"Saved on this PC");
    retry_.Content(
        box_value(narrow ? hstring(L"Retry") : hstring(L"Not saved · Retry")));
  }

  struct Frame {
    RECT stage, palette, zoom, inspector;
    double scale;
    bool operator==(const Frame& rhs) const {
      return scale == rhs.scale && EqualRect(&stage, &rhs.stage) &&
             EqualRect(&palette, &rhs.palette) && EqualRect(&zoom, &rhs.zoom) &&
             EqualRect(&inspector, &rhs.inspector);
    }
  };

  static RECT Physical(const FrameworkElement& view, double scale) {
    const auto bounds = view.TransformToVisual(nullptr).TransformBounds(
        {0, 0, float(view.ActualWidth()), float(view.ActualHeight())});
    return {std::lround(bounds.X * scale), std::lround(bounds.Y * scale),
            std::lround((bounds.X + bounds.Width) * scale),
            std::lround((bounds.Y + bounds.Height) * scale)};
  }

  // The island and the canvas share a client origin. A child HWND would
  // otherwise obscure the floating XAML controls and eat their pointer input.
  static bool Clip(HWND target, const Frame& frame) {
    const auto& r = frame.stage;
    HRGN region = CreateRectRgn(0, 0, r.right - r.left, r.bottom - r.top);
    if (!region)
      return false;
    for (auto cut : {frame.palette, frame.zoom, frame.inspector}) {
      if (IsRectEmpty(&cut))
        continue;
      const int diameter = static_cast<int>(std::lround(
          (EqualRect(&cut, &frame.palette) ? 34 : 28) * frame.scale));
      OffsetRect(&cut, -r.left, -r.top);
      HRGN hole = CreateRoundRectRgn(cut.left, cut.top, cut.right + 1,
                                     cut.bottom + 1, diameter, diameter);
      const bool ok =
          hole && CombineRgn(region, region, hole, RGN_DIFF) != ERROR;
      if (hole)
        DeleteObject(hole);
      if (!ok) {
        DeleteObject(region);
        return false;
      }
    }
    if (SetWindowRgn(target, region, TRUE))
      return true;  // User32 owns the region.
    DeleteObject(region);
    return false;
  }

  void Position() {
    if (draft_ || positioning_ || !visible_ || !pane_ || failed_ ||
        !stage_.IsLoaded())
      return;
    positioning_ = true;
    struct Reset {
      std::weak_ptr<int> life;
      bool& flag;
      ~Reset() {
        if (!life.expired())
          flag = false;
      }
    } reset{Weak(), positioning_};
    const auto xaml = stage_.XamlRoot();
    if (!xaml)
      return;
    const double scale = xaml.RasterizationScale();
    Frame frame{Physical(stage_, scale), Physical(tools_.palette, scale),
                Physical(tools_.zoom, scale),
                inspector_.card.Visibility() == Visibility::Visible
                    ? Physical(inspector_.card, scale)
                    : RECT{},
                scale};
    RECT client{};
    if (!GetClientRect(parent_, &client) || !IsWindowVisible(parent_) ||
        IsIconic(parent_) || root_.Visibility() != Visibility::Visible ||
        frame.stage.right > client.right ||
        frame.stage.bottom > client.bottom || frame.stage.left < 0 ||
        frame.stage.top < 0 || frame.stage.right - frame.stage.left < 2 ||
        frame.stage.bottom - frame.stage.top < 2 ||
        IsRectEmpty(&frame.palette) || IsRectEmpty(&frame.zoom)) {
      canvas_.Hide();
      placed_ = false;
      return;
    }
    if (placed_ && frame == last_frame_)
      return;
    // Changes to the floating controls only need new hit-test cutouts.
    // SetWindowRgn requests a paint for exposed pixels. Avoid drawing a
    // second full frame synchronously when the canvas bounds are unchanged.
    const bool same_stage = placed_ && canvas_.window() &&
                            frame.scale == last_frame_.scale &&
                            EqualRect(&frame.stage, &last_frame_.stage);
    const bool ready = canvas_.window() || Attach();
    if (reset.life.expired() || !visible_ || !pane_)
      return;
    const auto token = generation_;
    const bool painted = ready && (same_stage || canvas_.Place(frame.stage));
    if (reset.life.expired() || token != generation_)
      return;
    const bool clipped = painted && Clip(canvas_.window(), frame);
    if (reset.life.expired() || token != generation_)
      return;
    if (!clipped) {
      RenderingFailed(true);
      return;
    }
    // The first successful paint fits the entire saved drawing. Read back
    // the resulting camera, including any scale chosen by Canvas.
    if (!placed_ && !ReadInfo(false)) {
      Hide();
      return;
    }
    last_frame_ = frame;
    placed_ = true;
    if (std::exchange(focus_canvas_, false))
      canvas_.Focus();
  }

  const SidebarStyle& style_;
  FolioCanvas canvas_;
  FolioPanelTools tools_;
  FolioPanelInspector inspector_;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  FolioApi api_;
  HWND parent_ = nullptr;
  AvenCoreWorkspaceHandle workspace_ = nullptr;
  AvenCoreRegularWindowHandle child_ = nullptr;
  AvenCoreFolio pane_ = nullptr;
  uint64_t generation_ = 0, list_generation_ = 0;
  bool visible_ = false, search_ime_ = false, title_ime_ = false, dark_ = false;
  bool failed_ = false, unsaved_ = false, focus_canvas_ = false;
  bool placed_ = false, positioning_ = false;
  bool compact_ = false, compact_empty_ = false;
  Frame last_frame_{};
  FolioImageEditor image_editor_{style_};
  std::shared_ptr<ImageDraft> draft_;
  TextBlock loading_;
  TextBlock image_notice_;
  std::shared_ptr<ImageRequest> image_;
  Grid root_, body_, list_, page_, editor_, stage_;
  ColumnDefinition list_column_;
  StackPanel empty_, rows_, error_;
  Border illustration_;
  ScrollViewer scroll_;
  LibrarySearchField search_field_{style_};
  const TextBox search_ = search_field_.input;
  ColumnDefinition trailing_;
  StackPanel tab_strip_;
  bool wide_strip_ = false;
  Button tab_actions_{nullptr}, detach_tab_{nullptr}, close_tab_{nullptr};
  std::string tab_id_;
  bool selected_tab_ = false, split_tab_ = false;
  TextBox title_;
  TextBlock heading_, notice_, no_results_, saved_, placeholder_;
  Button back_, retry_, retry_canvas_, empty_create_;
  inline static thread_local std::vector<PanelRef> panels_;
  std::vector<Entry> entries_, trash_;
  StackPanel trash_rows_;
  Button trash_toggle_{nullptr}, confirm_{nullptr}, cancel_{nullptr};
  Flyout confirmation_{nullptr};
  MenuFlyout actions_menu_{nullptr};
  uint64_t confirmation_generation_ = 0;
  bool trash_expanded_ = false;
  std::string id_;
  hstring saved_title_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_H_
