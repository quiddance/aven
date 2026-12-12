#ifndef AVEN_LINUX_CHROMIUM_SPACES_MANAGER_H_
#define AVEN_LINUX_CHROMIUM_SPACES_MANAGER_H_

#include <map>

#include "aven_desktop/desktop.h"
#include "aven_desktop/library_colors.h"
#include "ui/views/controls/focus_ring.h"
#include "aven_desktop/private_space_dialog.h"
#include "aven_desktop/shared_icons.h"
#include "aven_desktop/space_action_dialog.h"
#include "aven_desktop/space_icon_paths.h"
#include "base/strings/utf_string_conversions.h"
#include "ui/views/border.h"
#include "ui/views/context_menu_controller.h"
#include "ui/views/controls/image_view.h"
#include "ui/views/focus/focus_manager.h"
#include "ui/views/controls/scrollbar/scroll_bar.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "ui/accessibility/ax_enums.mojom.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/color/color_id.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/background.h"
#include "ui/views/controls/button/md_text_button.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/scroll_view.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/view.h"

namespace aven {

class SpaceManagerButton : public views::MdTextButton {
  METADATA_HEADER(SpaceManagerButton, views::MdTextButton)
 public:
  SpaceManagerButton(base::RepeatingClosure action, std::u16string text);
  void OnFocus() override;
};

SpaceManagerButton::SpaceManagerButton(base::RepeatingClosure action,
                                       std::u16string text)
    : views::MdTextButton(std::move(action), text) {}

void SpaceManagerButton::OnFocus() {
  views::MdTextButton::OnFocus();
  ScrollViewToVisible();
}

BEGIN_METADATA(SpaceManagerButton)
END_METADATA

class SpacesManager : public views::View, public views::ContextMenuController {
  METADATA_HEADER(SpacesManager, views::View)
 public:
  using Edit = base::RepeatingCallback<void(SpaceEditorDraft)>;
  using Menu = base::RepeatingCallback<void(views::View*,
                                            const std::string&,
                                            const gfx::Point&,
                                            ui::mojom::MenuSourceType)>;
  using Favicon = base::RepeatingCallback<
      ui::ImageModel(const std::string&, const std::string&, int)>;
  SpacesManager(Desktop& window,
                Edit edit,
                Menu menu,
                Favicon favicon,
                base::RepeatingClosure close);
  ~SpacesManager() override;

  void Refresh() {
    auto snapshot = window_->ReadSpacesManager();
    if (!snapshot) {
      controls_.clear();
      menus_.clear();
      lists_.clear();
      columns_->RemoveAllChildViews();
      snapshot_.reset();
      SetStatus(u"Spaces are unavailable.");
      return;
    }
    if (snapshot_ && snapshot_->revision == snapshot->revision &&
        snapshot_->rows_revision == snapshot->rows_revision &&
        busy_ == window_->PrivateSpaceBusy())
      return;
    std::string focused;
    for (const auto& [key, view] : controls_) {
      if (view->HasFocus())
        focused = key;
    }
    std::map<std::string, int> offsets;
    for (const auto& [id, list] : lists_)
      offsets[id] = list->vertical_scroll_bar()->GetPosition();
    const int horizontal = scroll_->horizontal_scroll_bar()->GetPosition();
    busy_ = window_->PrivateSpaceBusy();
    snapshot_ = std::move(snapshot);
    controls_.clear();
    menus_.clear();
    lists_.clear();
    columns_->RemoveAllChildViews();
    for (const auto& column : snapshot_->columns)
      AddColumn(column);
    auto* trailing = columns_->AddChildView(std::make_unique<views::View>());
    trailing->SetPreferredSize(gfx::Size(64, CardHeight()));
    auto* layout =
        trailing->SetLayoutManager(std::make_unique<views::BoxLayout>(
            views::BoxLayout::Orientation::kVertical));
    layout->set_main_axis_alignment(
        views::BoxLayout::MainAxisAlignment::kCenter);
    layout->set_cross_axis_alignment(
        views::BoxLayout::CrossAxisAlignment::kCenter);
    auto* add = IconButton(trailing, u"New Space", "plus", 40,
                           Deferred(base::BindRepeating(&SpacesManager::Create,
                                                        weak_.GetWeakPtr())));
    add->SetCornerRadius(20);
    add->SetBgColorIdOverride(kColorLibraryControl);
    controls_["add"] = add;
    columns_->SetSize(columns_->GetPreferredSize({}));
    InvalidateLayout();
    // Restore after the new scroll extents exist, and never steal focus from a
    // dialog.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&SpacesManager::RestorePosition, weak_.GetWeakPtr(),
                       snapshot_->revision, snapshot_->rows_revision,
                       horizontal, std::move(offsets), std::move(focused)));
  }

  void Focus() {
    if (snapshot_) {
      for (const auto& column : snapshot_->columns) {
        const auto key = column.id + (column.flags & 16 ? "/unlock" : "/edit");
        if ((column.flags & 1) && controls_.contains(key)) {
          controls_[key]->RequestFocus();
          return;
        }
      }
    }
    if (controls_.contains("add"))
      controls_["add"]->RequestFocus();
  }

  void ShowContextMenuForViewImpl(views::View* source,
                                  const gfx::Point& point,
                                  ui::mojom::MenuSourceType type) override;

  void OnBoundsChanged(const gfx::Rect& previous) override;

 private:
  int CardHeight() const { return std::max(200, height() - 32); }

  static views::BoxLayout* Stack(views::View* view,
                                 bool horizontal,
                                 gfx::Insets insets = {},
                                 int gap = 0) {
    return view->SetLayoutManager(std::make_unique<views::BoxLayout>(
        horizontal ? views::BoxLayout::Orientation::kHorizontal
                   : views::BoxLayout::Orientation::kVertical,
        insets, gap));
  }
  static views::Label* Label(views::View* parent,
                             std::u16string text,
                             int size = 12,
                             bool secondary = false) {
    auto* label = parent->AddChildView(std::make_unique<views::Label>(text));
    label->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    label->SetElideBehavior(gfx::ELIDE_TAIL);
    label->SetFontList(label->font_list().DeriveWithSizeDelta(
        size - label->font_list().GetFontSize()));
    label->SetEnabledColor(secondary ? kColorLibrarySecondary
                                     : kColorLibraryText);
    return label;
  }
  static SpaceManagerButton* Button(views::View* parent,
                                    std::u16string text,
                                    base::RepeatingClosure action) {
    auto* button = parent->AddChildView(
        std::make_unique<SpaceManagerButton>(std::move(action), text));
    button->GetViewAccessibility().SetName(text);
    button->SetTooltipText(text);
    button->SetElideBehavior(gfx::ELIDE_TAIL);
    button->SetStyle(ui::ButtonStyle::kText);
    button->SetEnabledTextColors(kColorLibraryText);
    button->SetBgColorIdOverride(kColorLibraryButton);
    views::FocusRing::Get(button)->SetColorId(kColorLibraryFocus);
    button->SetCornerRadius(12);
    button->SetCustomPadding(gfx::Insets::VH(6, 10));
    button->SetFocusBehavior(FocusBehavior::ALWAYS);
    return button;
  }
  static SpaceManagerButton* IconButton(views::View* parent,
                                        std::u16string name,
                                        std::string_view icon,
                                        int size,
                                        base::RepeatingClosure action) {
    auto* button = Button(parent, name, std::move(action));
    SetSharedButtonIcon(button, u"", icon, size == 40 ? 20 : 14);
    button->SetImageModel(
        views::Button::STATE_NORMAL,
        ui::ImageModel::FromVectorIcon(
            icons::Vector(icon), kColorLibrarySecondary, size == 40 ? 20 : 14));
    button->SetCustomPadding(gfx::Insets());
    button->SetPreferredSize(gfx::Size(size, size));
    return button;
  }
  void RestorePosition(uint64_t revision,
                       uint64_t rows_revision,
                       int horizontal,
                       std::map<std::string, int> offsets,
                       std::string focused) {
    if (!snapshot_ || snapshot_->revision != revision ||
        snapshot_->rows_revision != rows_revision || !IsDrawn())
      return;
    scroll_->ScrollToPosition(scroll_->horizontal_scroll_bar(), horizontal);
    for (const auto& [id, offset] : offsets) {
      if (lists_.contains(id))
        lists_[id]->ScrollToPosition(lists_[id]->vertical_scroll_bar(), offset);
    }
    if (!focused.empty() && controls_.contains(focused) &&
        GetWidget()->IsActive() && !GetFocusManager()->GetFocusedView())
      controls_[focused]->RequestFocus();
  }
  void AddColumn(const Desktop::SpacesManagerSnapshot::Column& column) {
    auto* card = columns_->AddChildView(std::make_unique<views::View>());
    card->SetPreferredSize(gfx::Size(268, CardHeight()));
    card->SetBackground(
        views::CreateRoundedRectBackground(kColorLibraryCard, 16));
    card->SetBorder(views::CreateRoundedRectBorder(
        1, 16, column.flags & 1 ? kColorLibrarySelection : kColorLibraryCard));
    auto* layout = Stack(card, false, {}, 8);
    card->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
    card->GetViewAccessibility().SetName(column.name + u" Space");
    card->set_context_menu_controller(this);
    menus_[card] = column.id;

    auto* header = card->AddChildView(std::make_unique<views::View>());
    header->SetPreferredSize(gfx::Size(268, 50));
    auto* header_layout =
        Stack(header, true, gfx::Insets::TLBR(12, 14, 0, 14), 8);
    header_layout->set_cross_axis_alignment(
        views::BoxLayout::CrossAxisAlignment::kCenter);
    const auto symbol = base::UTF16ToUTF8(column.symbol);
    if ((column.flags & 16) || symbol.empty() ||
        linux_ui::FindSpaceIcon(symbol)) {
      auto* icon = header->AddChildView(std::make_unique<views::ImageView>());
      icon->SetImage(ui::ImageModel::FromVectorIcon(
          icons::Vector(column.flags & 16 ? "lock.fill"
                        : symbol.empty()  ? "circle.fill"
                                          : symbol),
          kColorLibraryText, 13));
    } else {
      Label(header, column.symbol, 14);
    }
    auto* identity = header->AddChildView(std::make_unique<views::View>());
    Stack(identity, false, {}, 2);
    header_layout->SetFlexForView(identity, 1);
    auto* name = Label(identity, column.name);
    name->SetFontList(
        name->font_list().DeriveWithWeight(gfx::Font::Weight::SEMIBOLD));
    Label(identity, column.profile_name, 10, true);
    auto* edit = IconButton(
        header, u"Edit " + column.name, "pencil", 28,
        column.style ? Deferred(base::BindRepeating(edit_, *column.style))
                     : base::RepeatingClosure());
    edit->SetEnabled(column.style.has_value() && !(column.flags & 16));
    controls_[column.id + "/edit"] = edit;

    views::View* rows;
    if (column.flags & 16) {
      rows = card->AddChildView(std::make_unique<views::View>());
      layout->SetFlexForView(rows, 1);
    } else {
      auto* list = card->AddChildView(std::make_unique<views::ScrollView>(
          views::ScrollView::ScrollWithLayers::kEnabled));
      list->SetBackgroundColor(std::nullopt);
      list->ClipHeightTo(0, 1000000);
      list->SetHorizontalScrollBarMode(
          views::ScrollView::ScrollBarMode::kDisabled);
      layout->SetFlexForView(list, 1);
      lists_[column.id] = list;
      rows = list->SetContents(std::make_unique<views::View>());
    }
    auto* rows_layout = Stack(rows, false, gfx::Insets::VH(0, 8), 3);
    if (column.flags & 16) {
      rows_layout->set_main_axis_alignment(
          views::BoxLayout::MainAxisAlignment::kCenter);
      rows_layout->set_cross_axis_alignment(
          views::BoxLayout::CrossAxisAlignment::kCenter);
      auto* lock = rows->AddChildView(std::make_unique<views::ImageView>());
      lock->SetImage(ui::ImageModel::FromVectorIcon(
          icons::Vector("lock.fill"), kColorLibrarySecondary, 20));
      Label(rows, u"Private Space Locked");
      const auto status = window_->PrivateSpaceStatus(column.id);
      if (!status.empty())
        Label(rows, status, 10, true)->SetMultiLine(true);
      auto* unlock = Button(
          rows, u"Open to Unlock",
          Deferred(base::BindRepeating(&SpacesManager::Private,
                                       weak_.GetWeakPtr(), column.id, false)));
      unlock->SetEnabled(window_->SupportsEncryptedSpaces() && !busy_);
      controls_[column.id + "/unlock"] = unlock;
    } else {
      AddEssentials(rows, column);
      for (const auto& row : column.rows) {
        if (row.kind == 3 || row.kind == 4)
          continue;
        if (row.kind == 8) {
          auto* divider = rows->AddChildView(std::make_unique<views::View>());
          divider->SetPreferredSize(gfx::Size(248, 20));
          auto* line = divider->AddChildView(std::make_unique<views::View>());
          line->SetBounds(10, 9, 228, 1);
          line->SetBackground(
              views::CreateSolidBackground(kColorLibraryControl));
          continue;
        }
        AddRow(rows, column, row, false);
      }
      if (std::ranges::none_of(column.rows, [](const auto& row) {
            return row.kind != 3 && row.kind != 4 && row.kind != 8;
          })) {
        auto* empty = Label(rows, u"No tabs or pins", 12, true);
        empty->SetHorizontalAlignment(gfx::ALIGN_CENTER);
        empty->SetPreferredSize(gfx::Size(248, 46));
      }
    }
    auto* footer = card->AddChildView(std::make_unique<views::View>());
    auto* footer_layout =
        Stack(footer, true, gfx::Insets::TLBR(0, 10, 10, 10), 8);
    for (int direction = 0; direction < 2; ++direction) {
      auto* move = IconButton(
          footer, (direction ? u"Move right: " : u"Move left: ") + column.name,
          direction ? "arrow.right" : "arrow.left", 24,
          Mutation(direction, column.id));
      move->SetEnabled(column.flags & (direction ? 4 : 2));
      controls_[column.id + (direction ? "/right" : "/left")] = move;
    }
    auto* spacer = footer->AddChildView(std::make_unique<views::View>());
    footer_layout->SetFlexForView(spacer, 1);
    auto* more = IconButton(footer, u"Space options: " + column.name,
                            "ellipsis", 28, {});
    more->SetCallback(base::BindRepeating(
        [](Menu menu, views::View* source, std::string id,
           const ui::Event& event) {
          menu.Run(source, id, source->GetBoundsInScreen().bottom_left(),
                   event.IsKeyEvent() ? ui::mojom::MenuSourceType::kKeyboard
                                      : ui::mojom::MenuSourceType::kMouse);
        },
        menu_, base::Unretained(more), column.id));
    more->set_context_menu_controller(this);
    menus_[more] = column.id;
    controls_[column.id + "/menu"] = more;
  }
  void AddEssentials(views::View* parent,
                     const Desktop::SpacesManagerSnapshot::Column& column) {
    std::vector<const Desktop::SpacesManagerSnapshot::Row*> essentials;
    for (const auto& row : column.rows) {
      if (row.kind == 4)
        essentials.push_back(&row);
    }
    auto* grid = parent->AddChildView(std::make_unique<views::View>());
    grid->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
    grid->GetViewAccessibility().SetName(u"Essentials in " + column.name);
    Stack(grid, false, gfx::Insets::TLBR(0, 0, 8, 0), 8);
    if (essentials.empty()) {
      auto* empty = Label(grid, u"No Essentials", 11, true);
      empty->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      empty->SetPreferredSize(gfx::Size(248, 52));
      empty->SetBackground(
          views::CreateRoundedRectBackground(kColorLibraryControl, 12));
      return;
    }
    const size_t count = std::min<size_t>(4, essentials.size());
    for (size_t i = 0; i < essentials.size(); i += count) {
      auto* strip = grid->AddChildView(std::make_unique<views::View>());
      Stack(strip, true, {}, 8);
      for (size_t j = i; j < std::min(i + count, essentials.size()); ++j) {
        auto* tile = AddRow(strip, column, *essentials[j], true);
        tile->SetPreferredSize(gfx::Size((248 - 8 * (count - 1)) / count, 52));
      }
    }
  }
  SpaceManagerButton* AddRow(
      views::View* parent,
      const Desktop::SpacesManagerSnapshot::Column& column,
      const Desktop::SpacesManagerSnapshot::Row& row,
      bool essential) {
    const bool folder = row.kind == 6;
    const auto title = row.title.empty() ? u"New Tab" : row.title;
    auto* button = Button(parent, title,
                          folder ? Mutation(3, column.id, row.id)
                                 : Deferred(base::BindRepeating(
                                       &SpacesManager::Select,
                                       weak_.GetWeakPtr(), column.id, row.id)));
    button->SetPreferredSize(gfx::Size(248, 37));
    button->SetHorizontalAlignment(essential ? gfx::ALIGN_CENTER
                                             : gfx::ALIGN_LEFT);
    button->SetImageLabelSpacing(10);
    button->SetCustomPadding(
        gfx::Insets::TLBR(6, row.kind == 7 ? 28 : 10, 6, 10));
    if (essential || (row.flags & 1)) {
      button->SetBgColorIdOverride(row.flags & 1 ? kColorLibrarySelection
                                                 : kColorLibraryControl);
    }
    if (folder) {
      const auto symbol = base::UTF16ToUTF8(row.icon);
      SetSharedButtonIcon(button, title,
                          linux_ui::FindSpaceIcon(symbol) ? symbol : "folder",
                          20);
      if (row.flags & 2)
        button->GetViewAccessibility().SetIsCollapsed();
      else
        button->GetViewAccessibility().SetIsExpanded();
    } else {
      button->GetViewAccessibility().SetIsSelected(row.flags & 1);
      if (!row.icon.empty()) {
        const auto symbol = base::UTF16ToUTF8(row.icon);
        if (linux_ui::FindSpaceIcon(symbol))
          SetSharedButtonIcon(button, essential ? u"" : title, symbol,
                              essential ? 24 : 16);
        else
          button->SetText(essential ? row.icon : row.icon + u"  " + title);
      } else {
        button->SetText(essential ? u"" : title);
        button->SetImageModel(
            views::Button::STATE_NORMAL,
            favicon_.Run(column.id, row.id, essential ? 24 : 16));
      }
    }
    button->SetTooltipText(row.url.empty() ? title : title + u"\n" + row.url);
    button->GetViewAccessibility().SetName(title);
    controls_[column.id + "/" + row.id] = button;
    return button;
  }
  base::RepeatingClosure Deferred(base::RepeatingClosure action) {
    return base::BindRepeating(
        [](base::WeakPtr<SpacesManager> manager,
           base::RepeatingClosure action) {
          base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
              FROM_HERE, base::BindOnce(
                             [](base::WeakPtr<SpacesManager> manager,
                                base::RepeatingClosure action) {
                               if (manager && manager->IsDrawn())
                                 action.Run();
                             },
                             manager, std::move(action)));
        },
        weak_.GetWeakPtr(), std::move(action));
  }
  base::RepeatingClosure Mutation(int operation,
                                  std::string space,
                                  std::string row = {}) {
    Desktop::SpacesManagerSnapshot expected;
    expected.revision = snapshot_->revision;
    expected.rows_revision = snapshot_->rows_revision;
    return Deferred(
        base::BindRepeating(&SpacesManager::Apply, weak_.GetWeakPtr(),
                            std::move(expected), operation, std::move(space),
                            std::move(row), std::string(), std::u16string()));
  }
  void Apply(Desktop::SpacesManagerSnapshot expected,
             int operation,
             std::string space,
             std::string row,
             std::string target,
             std::u16string text) {
    auto result = window_->ApplySpacesManager(expected, operation, space, row,
                                              target, text);
    SetStatus(result.second);
    Refresh();
  }
  void Private(std::string space, bool protect) {
    if (!window_->SupportsEncryptedSpaces() || window_->PrivateSpaceBusy())
      return;
    if (!space.empty() && !protect)
      window_->SelectSpace(space, false);
    private_dialog_ = std::make_unique<PrivateSpaceWindow>(
        *window_, GetWidget(), std::move(space), protect);
  }
  void Create() {
    if (!snapshot_ || snapshot_->columns.empty())
      return;
    const auto selected = std::ranges::find_if(
        snapshot_->columns,
        [](const auto& column) { return column.flags & 1; });
    const auto& source = selected == snapshot_->columns.end()
                             ? snapshot_->columns.front()
                             : *selected;
    std::vector<Desktop::PinnedCreateProfile> profiles;
    for (const auto& profile : snapshot_->profiles)
      profiles.push_back(
          {profile.id, profile.name, profile.id == source.profile});
    create_dialog_ = std::make_unique<SpaceActionDialog>(
        GetWidget(), u"New Space", u"Create",
        u"Choose the profile for cookies and logins.", true,
        std::move(profiles),
        base::BindRepeating(
            [](base::WeakPtr<SpacesManager> manager,
               Desktop::SpacesManagerSnapshot expected, std::string source,
               const std::u16string& name,
               const std::string& profile) -> std::u16string {
              if (!manager)
                return u"The window closed.";
              if (!manager->window_->ValidateSpaceName(name))
                return u"Enter a name.";
              const auto result = manager->window_->ApplySpacesManager(
                  expected, 13, source, {}, profile, name);
              if (result.second.empty())
                manager->window_->RestoreTabs(false);
              manager->Refresh();
              if (result.second.empty())
                manager
                    ->Deferred(
                        base::BindRepeating(&SpacesManager::Focus, manager))
                    .Run();
              return result.second;
            },
            weak_.GetWeakPtr(), *snapshot_, source.id));
  }
  void Select(std::string space, std::string id) {
    if (!snapshot_)
      return;
    window_->SelectManagerTab(
        *snapshot_, std::move(space), std::move(id),
        base::BindOnce(
            [](base::WeakPtr<SpacesManager> manager, bool selected) {
              if (!manager)
                return;
              if (selected)
                manager->close_.Run();
              else
                manager->SetStatus(u"This tab could not be opened.");
            },
            weak_.GetWeakPtr()));
  }
  void SetStatus(std::u16string text) {
    status_->SetText(text);
    status_->SetVisible(!text.empty());
    if (!text.empty())
      status_->GetViewAccessibility().AnnouncePolitely(text);
  }
  raw_ref<Desktop> window_;
  Edit edit_;
  Menu menu_;
  Favicon favicon_;
  std::unique_ptr<SpaceActionDialog> create_dialog_;
  std::unique_ptr<PrivateSpaceWindow> private_dialog_;
  base::RepeatingClosure close_;
  raw_ptr<views::ScrollView> scroll_;
  std::map<std::string, raw_ptr<views::View>> controls_;
  std::map<views::View*, std::string> menus_;
  std::map<std::string, raw_ptr<views::ScrollView>> lists_;
  bool busy_ = false;
  raw_ptr<views::Label> status_;
  raw_ptr<views::View> columns_;
  std::optional<Desktop::SpacesManagerSnapshot> snapshot_;
  base::WeakPtrFactory<SpacesManager> weak_{this};
};

SpacesManager::SpacesManager(Desktop& window,
                             Edit edit,
                             Menu menu,
                             Favicon favicon,
                             base::RepeatingClosure close)
    : window_(window),
      edit_(std::move(edit)),
      menu_(std::move(menu)),
      favicon_(std::move(favicon)),
      close_(std::move(close)) {
  GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  GetViewAccessibility().SetName(u"Manage Spaces");
  auto* layout = Stack(this, false, gfx::Insets::TLBR(12, 12, 20, 12), 8);
  status_ = Label(this, {});
  status_->SetMultiLine(true);
  status_->SetVisible(false);
  scroll_ = AddChildView(std::make_unique<views::ScrollView>(
      views::ScrollView::ScrollWithLayers::kEnabled));
  scroll_->SetUseContentsPreferredSize(true);
  scroll_->SetBackgroundColor(std::nullopt);
  scroll_->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kEnabled);
  scroll_->SetVerticalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  layout->SetFlexForView(scroll_, 1);
  columns_ = scroll_->SetContents(std::make_unique<views::View>());
  Stack(columns_, true, {}, 16);
}

SpacesManager::~SpacesManager() = default;

void SpacesManager::OnBoundsChanged(const gfx::Rect& previous) {
  views::View::OnBoundsChanged(previous);
  for (const auto& card : columns_->children())
    card->SetPreferredSize(gfx::Size(
        card == columns_->children().back() ? 64 : 268, CardHeight()));
  columns_->SetSize(columns_->GetPreferredSize({}));
}

void SpacesManager::ShowContextMenuForViewImpl(views::View* source,
                                               const gfx::Point& point,
                                               ui::mojom::MenuSourceType type) {
  const auto found = menus_.find(source);
  if (found != menus_.end())
    menu_.Run(source, found->second, point, type);
}

BEGIN_METADATA(SpacesManager)
END_METADATA

}  // namespace aven

#endif  // AVEN_LINUX_CHROMIUM_SPACES_MANAGER_H_
