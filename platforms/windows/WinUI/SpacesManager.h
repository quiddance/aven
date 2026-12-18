#ifndef AVEN_WINDOWS_WINUI_SPACES_MANAGER_H_
#define AVEN_WINDOWS_WINUI_SPACES_MANAGER_H_

#include "AvenPrompt.h"
#include <map>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include <winrt/Microsoft.UI.Input.h>

#include "../chromium/spaces_manager_bridge.h"
#include "IconPicker.h"
#include "IntegrationSettings.h"
#include "SidebarSpaces.h"

namespace aven::winui {

class SpacesManager {
 public:
  explicit SpacesManager(const SidebarStyle& style) : style_(style) {
    scroll_.HorizontalScrollMode(ScrollMode::Enabled);
    scroll_.VerticalScrollMode(ScrollMode::Disabled);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Hidden);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalContentAlignment(VerticalAlignment::Stretch);
    Name(root_, L"Spaces Manager");
    columns_.Orientation(Orientation::Horizontal);
    columns_.Spacing(16);
    columns_.Padding({12, 0, 12, 20});
    scroll_.Content(columns_);
    root_.Children().Append(scroll_);
    scroll_.SizeChanged([this, life = std::weak_ptr<int>(lifetime_)](
                            auto&&, const SizeChangedEventArgs& args) {
      if (!life.expired())
        columns_.Height(std::max(0.0f, args.NewSize().Height));
    });
    create_ = style_.MakeButton(L"New Space", true);
    create_.Width(40);
    create_.Height(40);
    create_.CornerRadius(Radius(20));
    create_.Background(Brush(style_.primary().Color(), 0.08));
    create_.Content(NamedGlyph(L"plus", 18));
    create_.Click([this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (!life.expired() && !SelectedSpace().empty())
        CreateForm(SpacesManagerAction::kCreateSpace, SelectedSpace());
    });
    create_column_.Width(64);
    create_column_.Children().Append(create_);
    columns_.Children().Append(create_column_);
    BuildLockedSurface();
    BindDragEvents();
    root_.Unloaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            DismissForms();
        });
    const auto refresh_theme = [this, life = std::weak_ptr<int>(lifetime_)](
                                   auto&&, auto&&) {
      if (!life.expired())
        RefreshBrushes();
    };
    root_.ActualThemeChanged(refresh_theme);
    locked_root_.ActualThemeChanged(refresh_theme);
  }

  ~SpacesManager() {
    lifetime_.reset();
    if (authentication_retry_timer_)
      authentication_retry_timer_.Stop();
    action_ = nullptr;
    context_ = nullptr;
    Clear();
  }

  // Keep preview data and access checks current while the Library is
  // closed. Only its visible columns need interactive menus and drag hooks.
  void SetMenusVisible(bool visible) {
    if (std::exchange(menus_visible_, visible) != visible && visible)
      PublishColumns();
  }

  Grid Root() const { return root_; }
  Grid LockedRoot() const { return locked_root_; }
  bool CanRestoreLockedSpaceFocus() const {
    const auto root = locked_root_.XamlRoot();
    if (!root || locked_root_.Visibility() != Visibility::Visible)
      return false;
    const auto focused = Input::FocusManager::GetFocusedElement(root);
    return !focused ||
           Within(focused.try_as<DependencyObject>(), lock_secret_) ||
           Within(focused.try_as<DependencyObject>(), lock_unlock_);
  }
  void FocusLockedSpace() {
    const auto selected = entries_.find(lock_space_);
    if (selected == entries_.end() || !selected->second->authentication.known)
      return;
    const Control target = lock_secret_.Visibility() == Visibility::Visible
                               ? lock_secret_.as<Control>()
                               : lock_unlock_.as<Control>();
    if (!bound() || dialog_ || (editor_ && editor_->presented()) ||
        lock_space_.empty() || GetForegroundWindow() != owner_ ||
        !IsWindowVisible(owner_) || !IsWindowEnabled(owner_) || GetCapture() ||
        !locked_root_.IsLoaded() ||
        locked_root_.Visibility() != Visibility::Visible ||
        !target.IsLoaded() || !target.IsEnabled() ||
        target.Visibility() != Visibility::Visible)
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto root = locked_root_.XamlRoot();
    const auto island = root ? root.ContentIsland() : nullptr;
    if (!island)
      return;
    const auto focus =
        Microsoft::UI::Input::InputFocusController::GetForIsland(island);
    // A PasswordBox can have logical focus before its Island accepts input.
    if (!focus || !focus.TrySetFocus() || life.expired())
      return;
    if (target.Focus(FocusState::Programmatic) && !life.expired())
      lock_auto_started_ = true;
  }
  void DismissForms() {
    vpn_.reset();
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto dialog = dialog_;
    const auto generation = form_generation_;
    FinishDrag(false);
    ResetFormState();
    if (life.expired() || generation != form_generation_ || dialog != dialog_)
      return;
    if (dialog)
      dialog.Hide();
    if (editor_)
      editor_->Close(false);
  }

  void SetEditorDock(double sidebar, bool left) {
    editor_sidebar_ = sidebar;
    editor_left_ = left;
  }
  void BindSpaceIntegrations(integrations::Query query) {
    integrations_ = std::move(query);
  }
  void Layout(double width, double height) {
    if (!editor_)
      return;
    // The sidebar can open this editor before the Library has ever been
    // measured. Use the invoking window while its Library is collapsed.
    if (const auto source = sidebar_editor_anchor_.get();
        source && source.XamlRoot()) {
      const auto size = source.XamlRoot().Size();
      width = size.Width;
      height = size.Height;
    }
    editor_->Layout(width, height, editor_sidebar_, editor_left_);
  }

  void Focus() {
    if (!SelectedSpace().empty()) {
      const auto found = entries_.find(SelectedSpace());
      if (found != entries_.end())
        found->second->edit.Focus(FocusState::Programmatic);
    }
  }
  MenuFlyout SettingsMenu(const std::string& space,
                          const Button& anchor,
                          std::function<bool()> current) {
    return SpaceMenu(space, anchor, std::move(current));
  }
  void NewSpace(const std::string& space) {
    CreateForm(SpacesManagerAction::kCreateSpace, space);
  }
  void EditSidebarFolderIcon(const std::string& space, const std::string& id) {
    if (!bound() || space != SelectedSpace())
      return;
    const auto entry = entries_.find(space);
    if (entry == entries_.end())
      return;
    const auto row = FindRow(*entry->second, id);
    if (row && row->kind == SidebarRowKind::kFolder)
      IconForm(space, id, true);
  }

  bool SidebarEditorPresented() const {
    return editor_ && editor_->presented() && sidebar_editor_anchor_.get();
  }

  bool OwnsSpaceEditorPopup(const UIElement& child) const {
    return editor_ && editor_->presented() && editor_->Floating() &&
           editor_->popup_.IsOpen() && child == editor_->panel_;
  }
  bool FormPresented() const { return dialog_ || (vpn_ && vpn_->presented()); }

  // Sidebar split panes have presentation IDs. Resolve the real tab in the
  // current column when the menu opens and validate it again on activation.
  void AppendTabEditMenu(const MenuFlyout& menu,
                         const FrameworkElement& source,
                         const std::string& id,
                         std::optional<size_t> pane,
                         const std::string& column = {}) {
    const auto resolve = [this, life = std::weak_ptr<int>(lifetime_),
                          binding = std::weak_ptr<int>(menu_binding_), column,
                          id, pane]() -> const Row* {
      if (life.expired() || binding.expired() || !bound() || dialog_ || busy_)
        return nullptr;
      const auto entry =
          entries_.find(column.empty() ? SelectedSpace() : column);
      if (entry == entries_.end() || entry->second->locked)
        return nullptr;
      const auto& rows = entry->second->rows;
      auto row = std::ranges::find(rows, id, &Row::id);
      if (pane && row != rows.end()) {
        if (*pane >= row->panes.size())
          return nullptr;
        row = std::ranges::find(rows, row->panes[*pane].id, &Row::id);
      }
      return row != rows.end() ? &*row : nullptr;
    };
    auto ticket = std::make_shared<uint64_t>(0);
    const auto choose =
        [this, resolve, ticket, column, flyout = make_weak(menu),
         anchor = make_weak(source)](SpacesManagerAction action,
                                     const std::string& destination = {}) {
          const auto row = resolve();
          const auto menu = flyout.get();
          const auto source = anchor.get();
          if (!row || !menu || !source || source.ContextFlyout() != menu ||
              row->ticket != *ticket || !Allowed(*row, action))
            return;
          const auto space = column.empty() ? SelectedSpace() : column;
          const auto target = row->id;
          MenuChoice(menu, source, [&] {
            if (action == SpacesManagerAction::kChangeTabIcon)
              IconForm(space, target, false);
            else if (action == SpacesManagerAction::kEditPinnedURL)
              TextForm(space, target, action, L"Edit Pinned Page");
            else if (action == SpacesManagerAction::kMoveTab &&
                     destination.empty())
              CreateForm(SpacesManagerAction::kCreateSpace, space, target,
                         *ticket);
            else
              Send(space, action, target, destination, {}, {},
                   SpacesManagerProtectionMethod::kNone, *ticket);
          });
        };
    const auto share = MenuItem(
        L"Share…", false, [choose] { choose(SpacesManagerAction::kShare); });
    menu.Items().Append(share);
    menu.Items().Append(MenuFlyoutSeparator());
    const auto icon = MenuItem(L"Change Icon…", false, [choose] {
      choose(SpacesManagerAction::kChangeTabIcon);
    });
    menu.Items().Append(icon);
    const auto reset = MenuItem(L"Reset to Original URL", false, [choose] {
      choose(SpacesManagerAction::kReturnPinnedURL);
    });
    menu.Items().Append(reset);
    MenuFlyoutSubItem pinned;
    pinned.Text(L"Edit Pinned Page");
    const auto replace =
        MenuItem(L"Replace Pinned URL with Current", false,
                 [choose] { choose(SpacesManagerAction::kReplacePinnedURL); });
    pinned.Items().Append(replace);
    pinned.Items().Append(MenuItem(L"Edit…", true, [choose] {
      choose(SpacesManagerAction::kEditPinnedURL);
    }));
    menu.Items().Append(pinned);
    MenuFlyoutSubItem profiles;
    profiles.Text(L"Website Profile");
    menu.Items().Append(profiles);
    MenuFlyoutSubItem move;
    move.Text(L"Move to");
    menu.Items().Append(move);
    menu.Opening([this, resolve, ticket, share, icon, pinned, replace, profiles,
                  reset, move, choose, column](auto&&, auto&&) {
      const auto row = resolve();
      *ticket = row ? row->ticket : 0;
      share.IsEnabled(row && Allowed(*row, SpacesManagerAction::kShare));
      const bool can_change_icon =
          row && Allowed(*row, SpacesManagerAction::kChangeTabIcon);
      const bool can_edit =
          row && Allowed(*row, SpacesManagerAction::kEditPinnedURL);
      const bool can_replace =
          row && Allowed(*row, SpacesManagerAction::kReplacePinnedURL);
      icon.IsEnabled(can_change_icon);
      const bool essential = row && row->kind == SidebarRowKind::kEssential;
      reset.Visibility(essential ? Visibility::Visible : Visibility::Collapsed);
      reset.IsEnabled(essential && row->away &&
                      Allowed(*row, SpacesManagerAction::kReturnPinnedURL));
      pinned.Visibility(can_edit ? Visibility::Visible : Visibility::Collapsed);
      replace.IsEnabled(can_replace);

      // A sidebar button can outlive a navigation or an edit in Settings.
      // Build the checked choices from the same snapshot as the row ticket.
      profiles.Items().Clear();
      const bool assignable =
          row && Allowed(*row, SpacesManagerAction::kSetWebsiteProfile);
      profiles.Visibility(assignable ? Visibility::Visible
                                     : Visibility::Collapsed);
      move.Items().Clear();
      const bool movable = row && Allowed(*row, SpacesManagerAction::kMoveTab);
      move.Visibility(movable ? Visibility::Visible : Visibility::Collapsed);
      if (!row)
        return;
      const auto space = column.empty() ? SelectedSpace() : column;
      if (movable) {
        const auto move_to = [choose, ticket, expected = row->ticket](
                                 const std::string& destination) {
          if (*ticket == expected)
            choose(SpacesManagerAction::kMoveTab, destination);
        };
        for (const auto& target : ordered_) {
          const auto& destination = *entries_.at(target);
          if (target == space) {
            ToggleMenuFlyoutItem current;
            current.Text(destination.name);
            current.IsChecked(true);
            current.IsEnabled(false);
            move.Items().Append(current);
            continue;
          }
          const bool accepts =
              !destination.locked &&
              (row->kind != SidebarRowKind::kEssential ||
               Allowed(destination, SpacesManagerAction::kMakeEssential));
          move.Items().Append(MenuItem(destination.name.c_str(), accepts,
                                       [move_to, target] { move_to(target); }));
        }
        move.Items().Append(MenuFlyoutSeparator());
        move.Items().Append(
            MenuItem(L"New Space…", true, [move_to] { move_to({}); }));
      }
      if (!assignable)
        return;
      const auto add = [&](const std::wstring& name, const std::string& id) {
        ToggleMenuFlyoutItem item;
        item.Text(name);
        item.IsChecked(row->website_profile == id);
        item.Click(
            [choose, ticket, expected = row->ticket, id](auto&&, auto&&) {
              if (*ticket == expected)
                choose(SpacesManagerAction::kSetWebsiteProfile, id);
            });
        profiles.Items().Append(item);
      };
      add(L"No Website Rule", "");
      for (const auto& profile : entries_.at(space)->profiles)
        add(profile.name, profile.id);
    });
  }

  bool CancelDrag() {
    if (!drag_ || !drag_->started || finishing_drag_)
      return false;
    FinishDrag(false);
    return true;
  }

  bool DismissModal() {
    if (vpn_ && vpn_->Dismiss())
      return true;
    if (CancelDrag())
      return true;
    if (dialog_) {
      DismissForms();
      return true;
    }
    if (editor_ && editor_->presented()) {
      if (!editor_->composing())
        editor_->Close();
      return true;
    }
    return false;
  }

  bool HandleLockEscape() {
    if (locked_root_.Visibility() != Visibility::Visible)
      return false;
    const bool pending = lock_request_ || lock_result_busy_ ||
                         (busy_ && pending_space_ == lock_space_);
    lock_secret_.Password(L"");
    if (pending)
      CancelLockRequest();
    return pending;
  }

  bool CanInvoke(uint64_t request) const {
    if (!bound() || !owner_ || !IsWindowVisible(owner_) ||
        !IsWindowEnabled(owner_))
      return false;
    const auto front = GetForegroundWindow();
    if (front != owner_ && GetWindow(front, GW_OWNER) != owner_)
      return false;
    if (request && request == active_request_ && dialog_ && dialog_.IsLoaded())
      return FocusWithin(dialog_);
    if (request && request == lock_request_ && locked_root_.IsLoaded() &&
        locked_root_.Visibility() == Visibility::Visible) {
      const auto xaml = locked_root_.XamlRoot();
      return FocusWithin(locked_root_) ||
             (front == owner_ && xaml &&
              VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml).Size() == 0);
    }
    if (!request && editor_ && editor_->presented())
      return FocusWithin(editor_->panel_);
    const auto dispatch = dispatch_scope_.lock();
    if (!dispatch || *dispatch != request)
      return false;
    if (chosen_menu_scope_)
      return true;
    return !dialog_ && (!editor_ || !editor_->presented()) &&
           root_.IsLoaded() && root_.Visibility() == Visibility::Visible &&
           FocusWithin(root_);
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    return !editor_ || editor_->SetApplicationQuit(key, pending);
  }
  bool SnapshotApplicationQuit(PreparedCloseKey key,
                               void* context,
                               void (*visit)(void*,
                                             const SpaceStyleDisplay*,
                                             const SpaceStyleDisplay*)) const {
    if (!editor_) {
      visit(context, nullptr, nullptr);
      return true;
    }
    return editor_->SnapshotApplicationQuit(key, context, visit);
  }
  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    // The editor can bind after the first palette update. Its floating
    // panel has a separate XAML root and needs its own opaque surface.
    editor_surface_ = surface;
    editor_theme_ = theme;
    if (editor_)
      editor_->ApplyTheme(surface, theme);
  }

  void SetFirstIconLength(const SpaceEditor::FirstIconLength& length) {
    first_icon_length_ = length;
    if (editor_)
      editor_->SetFirstIconLength(length);
  }

  bool bound() const { return owner_ && context_ && action_; }
  bool HasEligiblePrivateProfile() const { return !profiles_.empty(); }
  void SetPreview(std::function<void(const SpaceStyleDisplay&)> preview) {
    preview_ = std::move(preview);
  }
  void SetManageSpaces(std::function<void()> open) {
    manage_spaces_ = std::move(open);
  }
  std::vector<std::string> ProtectedSpaces() const {
    std::vector<std::string> result;
    for (const auto& [id, column] : entries_)
      if (column->protected_space)
        result.push_back(id);
    return result;
  }
  const SpaceStyleDisplay* SwipeTheme(const std::string& id) const {
    const auto found = entries_.find(id);
    if (found == entries_.end() || found->second->locked ||
        !found->second->has_style)
      return nullptr;
    return &found->second->style;
  }

  UIElement PreviewSpace(const std::string& id, const SidebarSpaces& source) {
    const auto found = entries_.find(id);
    if (found == entries_.end())
      return nullptr;
    const auto& column = *found->second;
    if (!column.locked)
      return column.sidebar->BuildSpaceSnapshot(source);
    TextBlock locked;
    locked.Text(L"Locked Space");
    locked.Margin({16, 16, 16, 16});
    locked.VerticalAlignment(VerticalAlignment::Top);
    locked.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        locked, Automation::Peers::AccessibilityView::Raw);
    return locked;
  }

  std::vector<std::string> LockedSpaces() const {
    std::vector<std::string> result;
    for (const auto& [id, column] : entries_)
      if (column->locked)
        result.push_back(id);
    return result;
  }

  void Bind(HWND owner,
            void* context,
            SpacesManagerCallback action,
            SpacesManagerCommitStyle save,
            std::function<void()> layout = {}) {
    Clear();
    owner_ = owner;
    context_ = context;
    action_ = action;
    save_ = save;
    editor_layout_ = std::move(layout);
    if (editor_) {
      const auto root = editor_->Root();
      uint32_t index;
      if (root_.Children().IndexOf(root, index))
        root_.Children().RemoveAt(index);
    }
    editor_.reset();
    if (owner && action && save) {
      editor_ = std::make_unique<SpaceEditor>(
          style_, owner,
          [this](const SpaceStyleDisplay& style) {
            const auto found = entries_.find(style.id);
            return found != entries_.end() && save_ &&
                   save_(context_, found->second->ticket, style);
          },
          [this](const SpaceStyleDisplay& style) {
            const auto found = entries_.find(style.id);
            if (found != entries_.end() && found->second->selected && preview_)
              preview_(style);
          },
          [this, life = std::weak_ptr<int>(lifetime_)](bool presented, bool) {
            if (life.expired())
              return;
            if (!presented)
              sidebar_editor_anchor_ = {};
            if (editor_layout_ && (!presented || SidebarEditorPresented()))
              editor_layout_();
          });
      editor_->ApplyTheme(editor_surface_, editor_theme_);
      editor_->SetFirstIconLength(first_icon_length_);
      editor_->EnableAutosave();
      editor_->SetPinnedOwner(owner, [this] {
        if (!bound() || GetForegroundWindow() != owner_)
          return false;
        if (const auto source = sidebar_editor_anchor_.get())
          return source.IsLoaded() && source.IsEnabled() &&
                 source.Visibility() == Visibility::Visible;
        return root_.IsLoaded() && root_.Visibility() == Visibility::Visible;
      });
      root_.Children().Append(editor_->Root());
    }
  }

  void Clear() {
    vpn_.reset();
    menu_binding_ = std::make_shared<int>(0);
    const bool live_at_entry = static_cast<bool>(lifetime_);
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto dialog = dialog_;
    const auto generation = form_generation_;
    FinishDrag(false);
    ResetFormState();
    if ((live_at_entry && life.expired()) || generation != form_generation_ ||
        dialog != dialog_)
      return;
    CancelLockRequest();
    lock_secret_.Password(L"");
    lock_space_.clear();
    locked_root_.Visibility(Visibility::Collapsed);
    if (editor_) {
      editor_->Close(false);
      uint32_t index;
      if (root_.Children().IndexOf(editor_->Root(), index))
        root_.Children().RemoveAt(index);
    }
    if (dialog_)
      dialog_.Hide();
    dialog_ = nullptr;
    columns_.Children().Clear();
    columns_.Children().Append(create_column_);
    entries_.clear();
    ordered_.clear();
    profiles_.clear();
  }

  bool Update(std::span<const SpacesManagerColumn> columns,
              std::span<const SpacesManagerProfile> profiles,
              const SpacesManagerProtectionState& protection,
              const SpacesManagerResult& result,
              const wchar_t* status) {
    if (!lifetime_ || !bound())
      return false;
    profiles_.clear();
    for (const auto& profile : profiles)
      profiles_.push_back({profile.id, profile.name, profile.icon});
    busy_ = protection.busy;
    supports_device_auth_ = protection.supports_device_auth;
    supports_hardware_auth_ = protection.supports_hardware_auth;
    pending_space_ = protection.pending_space ? protection.pending_space : "";
    error_ = protection.error ? protection.error : L"";
    status_ = status ? status : L"";
    std::vector<UIElement> children;
    std::vector<std::string> order;
    for (const auto& value : columns) {
      if (!value.id || !*value.id)
        continue;
      const std::string id = value.id;
      auto& entry = entries_[id];
      if (!entry)
        entry = MakeColumn(id);
      auto& column = *entry;
      column.ticket = value.ticket;
      column.profile_id = value.profile_id;
      column.name = value.name;
      column.symbol = value.symbol;
      column.profile_name = value.profile_name;
      column.tint = value.tint ? value.tint : L"";
      column.selected = value.selected;
      column.protected_space = value.protected_space;
      column.locked = value.locked;
      column.method = value.method;
      column.capabilities = value.capabilities;
      column.authentication = value.authentication;
      column.authentication_error =
          value.authentication.error ? value.authentication.error : L"";
      column.authentication.error = column.authentication_error.c_str();
      column.has_style = value.style.id && id == value.style.id;
      column.style = value.style;
      // Retarget borrowed bridge strings to the column's own storage.
      column.style.id = column.id.c_str();
      column.style.name = column.name.c_str();
      column.style.symbol = column.symbol.c_str();
      column.style.tint = column.tint.c_str();
      if (editor_ && editor_->SavedSpaceMatches(id))
        editor_->UpdateSaved(column.style);
      const auto& callbacks = value.folder_callbacks;
      const auto& old = column.folder_callbacks;
      const bool folder_changed =
          old.context != callbacks.context || old.query != callbacks.query ||
          old.validate != callbacks.validate ||
          old.prepare_select != callbacks.prepare_select ||
          old.commit_select != callbacks.commit_select ||
          old.edit != callbacks.edit || old.cancel != callbacks.cancel;
      if (folder_changed || !column.folder_bound) {
        column.folder_callbacks = callbacks;
        column.folder_bound = column.sidebar->BindFolder(
            owner_, callbacks,
            [this, life = std::weak_ptr<int>(lifetime_)](bool interactive) {
              return !life.expired() && bound() && root_.IsLoaded() &&
                     root_.Visibility() == Visibility::Visible && !dialog_ &&
                     (!editor_ || !editor_->presented()) &&
                     (!interactive || !drag_);
            });
      }
      if (column.locked)
        column.sidebar->FolderDismiss();
      column.profiles.clear();
      for (size_t index = 0; index < value.profile_count; ++index) {
        const auto& profile = value.profiles[index];
        column.profiles.push_back({profile.id, profile.name, profile.icon});
      }
      column.rows.clear();
      // Locked columns never retain even a stale tab/folder publication.
      if (!column.locked) {
        for (size_t index = 0; index < value.row_count; ++index)
          column.rows.emplace_back(value.rows[index]);
      }
      column.title.Text(column.name);
      column.profile.Text(column.profile_name);
      column.icon.Content(SpaceIcon(column.symbol, style_.primary(), 13));
      Name(column.root, hstring(L"Space " + column.name));
      Name(column.edit, hstring(L"Edit " + column.name));
      column.edit.IsEnabled(Allowed(column, SpacesManagerAction::kEditSpace));
      column.can_move_left = value.can_move_left;
      column.can_move_right = value.can_move_right;
      column.left.IsEnabled(column.can_move_left);
      column.right.IsEnabled(column.can_move_right);
      Name(column.left, hstring(L"Move " + column.name + L" Left"));
      Name(column.right, hstring(L"Move " + column.name + L" Right"));
      column.locked_view.Visibility(column.locked ? Visibility::Visible
                                                  : Visibility::Collapsed);
      children.push_back(column.root);
      order.push_back(id);
    }
    children.push_back(create_column_);
    ReconcileSidebarChildren(columns_, children);
    std::erase_if(entries_, [&order](const auto& entry) {
      return std::ranges::find(order, entry.first) == order.end();
    });
    ordered_ = std::move(order);
    PublishColumns();
    for (const auto& value : columns) {
      const auto found = value.id ? entries_.find(value.id) : entries_.end();
      if (found != entries_.end() && !found->second->locked)
        found->second->sidebar->SetFavicons(
            {value.favicons, value.favicon_count});
    }
    create_.IsEnabled(!busy_ && !ordered_.empty());
    RefreshBrushes();
    RefreshStorageFields();
    UpdateLockedSurface();
    if (lock_request_ && result.request == lock_request_) {
      SetStatus(lock_error_, result.message ? result.message : L"");
      lock_result_busy_ = result.busy;
      RefreshLockedValidity();
      lock_cancel_.Visibility(result.busy ? Visibility::Visible
                                          : Visibility::Collapsed);
      if (!result.busy)
        lock_request_ = 0;
    }
    if (active_request_ && result.request == active_request_) {
      form_result_busy_ = result.busy;
      RefreshFormInputState();
      SetStatus(form_error_, result.message ? result.message : L"");
      if (!result.busy && result.succeeded) {
        active_request_ = 0;
        if (dialog_)
          dialog_.Hide();
      }
    }
    RefreshFormInputState();
    if (form_auth_fields_)
      form_auth_fields_();
    RefreshAuthenticationRetry();
    RefreshStorageFields();
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Profile {
    std::string id;
    std::wstring name, icon;
  };

  struct Row {
    explicit Row(const SpacesManagerRow& row)
        : kind(row.display.kind),
          id(row.display.id),
          profile_id(row.display.profile_id ? row.display.profile_id : ""),
          title(row.display.title),
          icon(row.display.icon),
          selected(row.display.selected),
          collapsed(row.display.collapsed),
          pinned(row.display.pinned),
          can_split(row.display.can_add_to_split),
          split_id(row.display.split_id ? row.display.split_id : ""),
          ticket(row.ticket),
          folder(row.folder_id ? row.folder_id : ""),
          url(row.url ? row.url : L""),
          pinned_url(row.pinned_url ? row.pinned_url : L""),
          website_profile(row.website_profile ? row.website_profile : ""),
          muted(row.muted),
          away(row.pin_away),
          remove_pin(row.pin_close_removes),
          capabilities(row.capabilities) {
      for (size_t index = 0; index < row.display.split_pane_count; ++index) {
        const auto& pane = row.display.split_panes[index];
        panes.push_back({pane.id, pane.title, pane.selected});
      }
    }
    struct Pane {
      std::string id;
      std::wstring title;
      bool selected;
    };
    SidebarRowKind kind;
    std::string id, profile_id;
    std::wstring title, icon;
    bool selected, collapsed, pinned, can_split;
    std::string split_id;
    uint64_t ticket;
    std::string folder;
    std::wstring url, pinned_url;
    std::string website_profile;
    bool muted, away, remove_pin;
    uint64_t capabilities;
    std::vector<Pane> panes;
  };

  struct Column {
    std::shared_ptr<int> menu_lifetime = std::make_shared<int>(0);
    SpacesManager* manager = nullptr;
    std::string id, profile_id;
    std::wstring name, symbol, profile_name, tint;
    uint64_t ticket = 0, capabilities = 0;
    bool selected = false, protected_space = false, locked = false;
    bool can_move_left = false, can_move_right = false;
    SpacesManagerProtectionMethod method = SpacesManagerProtectionMethod::kNone;
    SpacesManagerAuthentication authentication;
    std::wstring authentication_error;
    bool has_style = false;
    SpaceStyleDisplay style{};
    PinnedFolderCallbacks folder_callbacks{};
    bool folder_bound = false;
    std::vector<Row> rows;
    std::vector<Profile> profiles;
    Grid root, header, footer, locked_view;
    Border tint_wash;
    ContentControl icon;
    TextBlock title, profile;
    Button edit{nullptr}, left{nullptr}, right{nullptr}, more{nullptr};
    std::unique_ptr<SidebarSpaces> sidebar;
    std::map<std::string, weak_ref<Button>> drag_buttons;
  };

  std::string SelectedSpace() const {
    const auto selected = std::ranges::find_if(
        entries_, [](const auto& entry) { return entry.second->selected; });
    return selected == entries_.end() ? std::string() : selected->first;
  }

  static bool Allowed(const Column& column, SpacesManagerAction action) {
    return column.ticket &&
           (column.capabilities & SpacesManagerCapability(action));
  }

  bool StorageRequired(const std::string& space) const {
    const auto column = entries_.find(space);
    return column != entries_.end() &&
           (column->second->capabilities & kSpacesStorageRequired);
  }
  bool StorageReady(const std::string& space) const {
    const auto column = entries_.find(space);
    return column != entries_.end() &&
           (column->second->capabilities & kSpacesStorageReady);
  }

  void SetStatus(const TextBlock& status, const hstring& message) {
    if (status == form_error_)
      status.Visibility(message.empty() ? Visibility::Collapsed
                                        : Visibility::Visible);
    if (status.Text() == message)
      return;
    Automation::AutomationProperties::SetLiveSetting(
        status, Automation::Peers::AutomationLiveSetting::Off);
    status.Text(message);
    if (message.empty() || !status.IsLoaded())
      return;
    for (DependencyObject node = status; node;
         node = VisualTreeHelper::GetParent(node)) {
      if (const auto element = node.try_as<UIElement>();
          element && (element.Visibility() != Visibility::Visible ||
                      element.Opacity() <= 0))
        return;
    }
    auto peer =
        Automation::Peers::FrameworkElementAutomationPeer::FromElement(status);
    if (!peer)
      peer = Automation::Peers::FrameworkElementAutomationPeer::
          CreatePeerForElement(status);
    if (peer)
      peer.RaiseNotificationEvent(
          Automation::Peers::AutomationNotificationKind::Other,
          Automation::Peers::AutomationNotificationProcessing::
              CurrentThenMostRecent,
          message, L"Aven.PrivateSpaceStatus");
  }

  void RefreshStorageFields() {
    const auto column = entries_.find(form_space_);
    if (column == entries_.end())
      return;
    const bool ready = StorageReady(form_space_);
    if (const auto button = storage_install_.get()) {
      button.Visibility(
          !ready && Allowed(*column->second,
                            SpacesManagerAction::kInstallStorageSupport)
              ? Visibility::Visible
              : Visibility::Collapsed);
      button.IsEnabled(!busy_ && !form_result_busy_);
    }
    if (const auto notice = storage_notice_.get()) {
      const bool installable =
          Allowed(*column->second, SpacesManagerAction::kInstallStorageSupport);
      notice.Visibility(ready ? Visibility::Collapsed : Visibility::Visible);
      SetStatus(
          notice,
          hstring(ready             ? L""
                  : !error_.empty() ? error_
                  : installable ? L"Private Spaces need storage support. "
                                  L"Install it here, then continue."
                                : L"Private Space storage support is "
                                  L"unavailable. Setup cannot continue yet."));
    }
    RefreshFormValidity();
  }

  void StorageFields(const StackPanel& form) {
    if (!StorageRequired(form_space_))
      return;
    auto notice = Caption(L"");
    Automation::AutomationProperties::SetLiveSetting(
        notice, Automation::Peers::AutomationLiveSetting::Off);
    storage_notice_ = make_weak(notice);
    form.Children().Append(notice);
    auto install = style_.MakeButton(L"Install storage support");
    install.Content(box_value(L"Install storage support"));
    storage_install_ = make_weak(install);
    install.Click([this, life = std::weak_ptr<int>(lifetime_),
                   button = make_weak(install)](auto&&, auto&&) {
      if (life.expired() || storage_install_.get() != button.get() ||
          !dialog_ || !dialog_.IsLoaded() || busy_ || form_result_busy_)
        return;
      form_result_busy_ = true;
      submitting_form_ = true;
      const bool accepted =
          Send(form_space_, SpacesManagerAction::kInstallStorageSupport);
      if (life.expired())
        return;
      submitting_form_ = false;
      if (!accepted)
        form_result_busy_ = false;
      RefreshFormInputState();
      RefreshStorageFields();
    });
    form.Children().Append(install);
    // The form body becomes current only in ShowForm.
    RefreshStorageFields();
  }

  static bool Allowed(const Row& row, SpacesManagerAction action) {
    return row.ticket && (row.capabilities & SpacesManagerCapability(action)) &&
           (action != SpacesManagerAction::kShare || !row.url.empty());
  }

  std::unique_ptr<Column> MakeColumn(const std::string& id) {
    auto result = std::make_unique<Column>();
    auto& column = *result;
    column.id = id;
    column.manager = this;
    column.root.Width(268);
    column.root.CornerRadius(Radius(16));
    column.root.BorderThickness({1, 1, 1, 1});
    for (int index = 0; index < 3; ++index) {
      RowDefinition row;
      row.Height(index == 1 ? GridLength{1, GridUnitType::Star}
                            : GridLength{1, GridUnitType::Auto});
      column.root.RowDefinitions().Append(row);
    }
    column.root.RowSpacing(8);
    column.tint_wash.IsHitTestVisible(false);
    column.tint_wash.CornerRadius(Radius(16));
    Grid::SetRowSpan(column.tint_wash, 3);
    column.root.Children().Append(column.tint_wash);
    column.header.Height(50);
    column.header.Padding({14, 12, 14, 0});
    column.header.ColumnSpacing(8);
    column.header.ColumnDefinitions().Append(ColumnDefinition());
    column.header.ColumnDefinitions().GetAt(0).Width({13, GridUnitType::Pixel});
    column.header.ColumnDefinitions().Append(ColumnDefinition());
    column.header.ColumnDefinitions().Append(ColumnDefinition());
    column.header.ColumnDefinitions().GetAt(2).Width({28, GridUnitType::Pixel});
    column.icon.VerticalAlignment(VerticalAlignment::Center);
    column.header.Children().Append(column.icon);
    StackPanel texts;
    texts.Spacing(2);
    texts.VerticalAlignment(VerticalAlignment::Center);
    column.title.FontSize(12);
    column.title.FontWeight(Windows::UI::Text::FontWeight{600});
    column.title.TextTrimming(TextTrimming::CharacterEllipsis);
    column.profile.FontSize(10);
    column.profile.TextTrimming(TextTrimming::CharacterEllipsis);
    texts.Children().Append(column.title);
    texts.Children().Append(column.profile);
    Grid::SetColumn(texts, 1);
    column.header.Children().Append(texts);
    column.edit =
        IconButton(L"Edit Space", L"pencil", 28, [this, id] { EditSpace(id); });
    Grid::SetColumn(column.edit, 2);
    column.header.Children().Append(column.edit);
    column.root.Children().Append(column.header);
    column.sidebar = std::make_unique<SidebarSpaces>(
        style_,
        [this, id](WorkspaceCommand action, const char* row,
                   const wchar_t* value) { Workspace(id, action, row, value); },
        [] {}, [] { return false; }, [](bool) {},
        SidebarSpaces::OpenSpaceEditor{}, false, Button{nullptr});
    column.sidebar->SetManagerScope(
        id,
        [this, id](const std::string& row, const Button& button) {
          return menus_visible_ ? RowMenu(id, row, button)
                                : MenuFlyout{nullptr};
        },
        [this, id](std::string_view row) {
          return (drag_ && drag_->space == id && drag_->row == row &&
                  drag_->started) ||
                 (suppressed_space_ == id && suppressed_row_ == row);
        },
        [this, id](const std::string& row, uint64_t ticket,
                   const wchar_t* title) {
          return Send(id, SpacesManagerAction::kRenameTab, row, {}, title, {},
                      SpacesManagerProtectionMethod::kNone, ticket);
        },
        [this, id](PinnedSidebarAction action, std::string_view row,
                   uint64_t ticket) {
          if (action == PinnedSidebarAction::kClear) {
            Send(id, SpacesManagerAction::kClearTabs, {}, {}, {}, {},
                 SpacesManagerProtectionMethod::kNone, ticket);
          } else {
            Send(id,
                 action == PinnedSidebarAction::kSelect
                     ? SpacesManagerAction::kSelectTab
                 : action == PinnedSidebarAction::kToggleFolder
                     ? SpacesManagerAction::kToggleFolder
                     : SpacesManagerAction::kCloseTab,
                 std::string(row), {}, {}, {},
                 SpacesManagerProtectionMethod::kNone, ticket);
          }
        });
    const auto sidebar = column.sidebar->Root();
    Grid::SetRow(sidebar, 1);
    column.root.Children().Append(sidebar);
    column.locked_view.Visibility(Visibility::Collapsed);
    StackPanel lock;
    lock.Spacing(12);
    lock.HorizontalAlignment(HorizontalAlignment::Center);
    lock.VerticalAlignment(VerticalAlignment::Center);
    lock.Children().Append(NamedGlyph(L"lock.fill", 16));
    TextBlock label;
    label.Text(L"Private Space Locked");
    label.FontSize(13);
    lock.Children().Append(label);
    auto unlock = style_.MakeButton(L"Open to Unlock");
    unlock.Content(box_value(L"Open to Unlock"));
    unlock.Click([this, id](auto&&, auto&&) { OpenLockedSpace(id); });
    lock.Children().Append(unlock);
    column.locked_view.Children().Append(lock);
    Grid::SetRow(column.locked_view, 1);
    column.root.Children().Append(column.locked_view);
    column.footer.ColumnDefinitions().Append(ColumnDefinition());
    column.footer.ColumnDefinitions().Append(ColumnDefinition());
    column.footer.ColumnDefinitions().GetAt(1).Width({28, GridUnitType::Pixel});
    column.footer.Padding({10, 0, 10, 10});
    StackPanel arrows;
    arrows.Orientation(Orientation::Horizontal);
    arrows.Spacing(8);
    column.left = IconButton(L"Move Space Left", L"arrow.left", 24, [this, id] {
      Send(id, SpacesManagerAction::kMoveSpaceLeft);
    });
    column.right = IconButton(
        L"Move Space Right", L"arrow.right", 24,
        [this, id] { Send(id, SpacesManagerAction::kMoveSpaceRight); });
    arrows.Children().Append(column.left);
    arrows.Children().Append(column.right);
    column.footer.Children().Append(arrows);
    column.more = IconButton(L"Space Settings", L"ellipsis", 28, {});
    column.more.Click([weak = make_weak(column.more)](auto&&, auto&&) {
      if (const auto button = weak.get(); button && button.ContextFlyout())
        button.ContextFlyout().ShowAt(button);
    });
    Grid::SetColumn(column.more, 1);
    column.footer.Children().Append(column.more);
    Grid::SetRow(column.footer, 2);
    column.root.Children().Append(column.footer);
    return result;
  }

  Button IconButton(const wchar_t* name,
                    const wchar_t* symbol,
                    double size,
                    std::function<void()> action) const {
    auto button = style_.MakeButton(name, true);
    button.Width(size);
    button.Height(size);
    button.Content(NamedGlyph(symbol, 13));
    if (action)
      button.Click([action = std::move(action)](auto&&, auto&&) { action(); });
    return button;
  }

  void PublishColumns() {
    for (const auto& id : ordered_) {
      auto& column = *entries_.at(id);
      if (menus_visible_) {
        column.header.ContextFlyout(SpaceMenu(id));
        column.more.ContextFlyout(SpaceMenu(id));
      }
      PublishRows(column);
    }
    if (menus_visible_)
      for (const auto& id : ordered_)
        BindColumnDrag(*entries_.at(id));
  }

  void PublishRows(Column& column) {
    std::vector<SidebarRowDisplay> rows;
    std::vector<PinnedSidebarTarget> targets;
    if (!column.locked) {
      rows.push_back({SidebarRowKind::kSpace, column.id.c_str(),
                      column.name.c_str(), column.symbol.c_str(),
                      column.selected, false, false,
                      column.profile_id.c_str()});
      targets.push_back({column.id.c_str(), column.ticket});
    } else {
      column.sidebar->icons_.Clear();
    }
    std::vector<std::vector<SplitPaneDisplay>> panes(column.rows.size());
    rows.reserve(column.rows.size());
    targets.reserve(column.rows.size() * 3 + 1);
    owned_target_ids_.clear();
    owned_target_ids_.reserve(column.rows.size() * 2);
    for (size_t index = 0; index < column.rows.size(); ++index) {
      const auto& row = column.rows[index];
      for (const auto& pane : row.panes)
        panes[index].push_back(
            {pane.id.c_str(), pane.title.c_str(), pane.selected});
      rows.push_back({row.kind, row.id.c_str(), row.title.c_str(),
                      row.icon.c_str(), row.selected, row.collapsed, row.pinned,
                      row.profile_id.c_str(), row.split_id.c_str(),
                      panes[index].data(), panes[index].size(), row.can_split});
      targets.push_back({row.id.c_str(), row.ticket});
      if (row.away)
        owned_target_ids_.push_back(PinnedSidebarPinAwayID(row.id));
      if (row.kind == SidebarRowKind::kPin ||
          row.kind == SidebarRowKind::kFolderTab)
        owned_target_ids_.push_back(
            PinnedSidebarPinCloseID(row.id, row.remove_pin));
      for (const auto& pane : row.panes)
        targets.push_back({pane.id.c_str(), row.ticket});
    }
    for (const auto& id : owned_target_ids_) {
      for (const auto& row : column.rows) {
        if (id.ends_with(row.id)) {
          targets.push_back({id.c_str(), row.ticket});
          break;
        }
      }
    }
    std::vector<PinnedReturnDisplay> returns;
    for (const auto& row : column.rows)
      if (row.away && Allowed(row, SpacesManagerAction::kReturnPinnedURL))
        returns.push_back({row.id.c_str(), row.ticket});
    column.sidebar->UpdatePinnedReturns(
        returns, &column,
        [](void* context, const char* id, uint64_t ticket) {
          const auto& column = *static_cast<Column*>(context);
          column.manager->Send(column.id, SpacesManagerAction::kReturnPinnedURL,
                               id, {}, {}, {},
                               SpacesManagerProtectionMethod::kNone, ticket);
        },
        [this, life = std::weak_ptr<int>(lifetime_)] {
          return !life.expired() && bound() && (!drag_ || !drag_->started);
        });
    const auto clear_id = PinnedSidebarClearID(column.id);
    if (Allowed(column, SpacesManagerAction::kClearTabs))
      targets.push_back({clear_id.c_str(), column.ticket});
    column.sidebar->BindClearAvailability([this, id = column.id] {
      const auto found = entries_.find(id);
      return found != entries_.end() &&
             Allowed(*found->second, SpacesManagerAction::kClearTabs);
    });
    column.sidebar->Update(
        rows, targets,
        [this, id = column.id](PinnedSidebarAction action, uint64_t ticket) {
          const auto found = entries_.find(id);
          if (found == entries_.end())
            return;
          const auto row =
              std::ranges::find(found->second->rows, ticket, &Row::ticket);
          if (action == PinnedSidebarAction::kClear)
            Send(id, SpacesManagerAction::kClearTabs);
          else if (row != found->second->rows.end())
            Send(id,
                 action == PinnedSidebarAction::kSelect
                     ? SpacesManagerAction::kSelectTab
                 : action == PinnedSidebarAction::kToggleFolder
                     ? SpacesManagerAction::kToggleFolder
                     : SpacesManagerAction::kCloseTab,
                 row->id);
        },
        owner_);
  }

  bool Send(const std::string& space,
            SpacesManagerAction action,
            const std::string& row = {},
            const std::string& destination = {},
            std::wstring_view text = {},
            std::wstring_view argument = {},
            SpacesManagerProtectionMethod method =
                SpacesManagerProtectionMethod::kNone,
            uint64_t expected_ticket = 0,
            uint32_t credential = 1,
            uint32_t protection_mode = 3) {
    const auto column = entries_.find(space);
    if (!bound() || column == entries_.end())
      return false;
    const auto found = std::ranges::find(column->second->rows, row, &Row::id);
    const uint64_t ticket = row.empty() ? column->second->ticket
                            : found == column->second->rows.end()
                                ? 0
                                : found->ticket;
    if (!ticket || (expected_ticket && expected_ticket != ticket))
      return false;
    SpacesManagerRequest request{};
    request.ticket = ticket;
    request.request = ++request_serial_;
    if (submitting_form_ && action != SpacesManagerAction::kValidateSecret &&
        action != SpacesManagerAction::kCheckMoveTab) {
      active_request_ = request.request;
      form_space_ = space;
    }
    request.action = action;
    request.source_space = space.c_str();
    request.row = row.c_str();
    request.destination_space = destination.c_str();
    request.folder = "";
    request.anchor = "";
    request.placement = SpacesManagerPlacement::kUnchanged;
    request.text = text.data();
    request.text_count = text.size();
    request.argument = argument.data();
    request.argument_count = argument.size();
    request.method = method;
    request.credential = credential;
    request.protection_mode = protection_mode;
    if (submitting_lock_)
      lock_request_ = request.request;
    const auto scope = std::make_shared<uint64_t>(request.request);
    dispatch_scope_ = scope;
    return action_(context_, request);
  }

  void RefreshBrushes() {
    if (dialog_) {
      const auto xaml = dialog_.XamlRoot();
      if (xaml)
        if (const auto owner = xaml.Content().try_as<FrameworkElement>())
          dialog_.RequestedTheme(owner.ActualTheme());
    }
    create_.Background(Brush(style_.primary().Color(), 0.08));
    for (auto& [id, column] : entries_) {
      column->root.Background(Brush(style_.primary().Color(), 0.035));
      const auto tint = ParseSpaceTint(column->tint.c_str());
      column->tint_wash.Background(tint ? Brush(*tint, 0.23) : style_.clear());
      column->root.BorderBrush(
          Brush(style_.primary().Color(), column->selected ? 0.12 : 0.035));
      column->title.Foreground(style_.primary());
      column->profile.Foreground(style_.secondary());
    }
  }

  void Workspace(const std::string& space,
                 WorkspaceCommand command,
                 const char* row,
                 const wchar_t* value) {
    std::optional<SpacesManagerAction> action;
    switch (command) {
      case WorkspaceCommand::kSelectTab:
        action = SpacesManagerAction::kSelectTab;
        break;
      case WorkspaceCommand::kCloseTab:
        action = SpacesManagerAction::kCloseTab;
        break;
      case WorkspaceCommand::kToggleFolder:
        action = SpacesManagerAction::kToggleFolder;
        break;
      case WorkspaceCommand::kPinTab:
        action = SpacesManagerAction::kPinTab;
        break;
      case WorkspaceCommand::kUnpinTab:
        action = SpacesManagerAction::kUnpinTab;
        break;
      case WorkspaceCommand::kMakeEssential:
        action = SpacesManagerAction::kMakeEssential;
        break;
      case WorkspaceCommand::kRenameTab:
        action = SpacesManagerAction::kRenameTab;
        break;
      case WorkspaceCommand::kAddTabToSplit:
        action = SpacesManagerAction::kOpenSplit;
        break;
      case WorkspaceCommand::kShowTabInWindow:
        action = SpacesManagerAction::kShowTabInWindow;
        break;
      default:
        break;
    }
    if (action)
      Send(space, *action, row ? row : "", {}, value ? value : L"");
  }

  static bool Within(DependencyObject node, const DependencyObject& ancestor) {
    while (node) {
      if (node == ancestor)
        return true;
      node = VisualTreeHelper::GetParent(node);
    }
    return false;
  }
  bool FocusWithin(const FrameworkElement& root) const {
    const auto xaml = root.XamlRoot();
    return xaml && Within(Input::FocusManager::GetFocusedElement(xaml)
                              .try_as<DependencyObject>(),
                          root);
  }
  bool MenuCurrent(const MenuFlyout& menu,
                   const FrameworkElement& anchor) const {
    if (!menu || !menu.IsOpen() || !anchor || !anchor.IsLoaded() ||
        !anchor.XamlRoot() || anchor.Visibility() != Visibility::Visible)
      return false;
    const auto focused =
        Input::FocusManager::GetFocusedElement(anchor.XamlRoot())
            .try_as<DependencyObject>();
    const auto contains = [&](auto&& self, const auto& items) -> bool {
      for (const auto& item : items) {
        if (Within(focused, item))
          return true;
        if (const auto submenu = item.template try_as<MenuFlyoutSubItem>();
            submenu && self(self, submenu.Items()))
          return true;
      }
      return false;
    };
    return contains(contains, menu.Items());
  }
  void MenuChoice(const MenuFlyout& menu,
                  const FrameworkElement& anchor,
                  const std::function<void()>& invoke) {
    if (!MenuCurrent(menu, anchor))
      return;
    InvokeMenuChoice(invoke);
  }

  void InvokeMenuChoice(const std::function<void()>& invoke) {
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool previous = std::exchange(chosen_menu_scope_, true);
    invoke();
    if (!life.expired())
      chosen_menu_scope_ = previous;
  }

  MenuFlyoutItem MenuItem(const wchar_t* title,
                          bool enabled,
                          std::function<void()> invoke) const {
    MenuFlyoutItem item;
    item.Text(title);
    item.IsEnabled(enabled);
    item.Click([invoke = std::move(invoke)](auto&&, auto&&) { invoke(); });
    return item;
  }

  integrations::Object SpaceIntegration(const std::string& id,
                                        const wchar_t* section) {
    auto request = integrations::Action(L"settings");
    integrations::Put(request, L"space", to_hstring(id));
    integrations::Put(request, L"section", section);
    return integrations_(request);
  }

  MenuFlyout SpaceMenu(const std::string& id,
                       const Button& anchor = nullptr,
                       std::function<bool()> current = {}) {
    MenuFlyout menu;
    const auto found = entries_.find(id);
    if (found == entries_.end())
      return menu;
    const auto& column = *found->second;
    const auto eligible =
        [this, life = std::weak_ptr<int>(lifetime_), id,
         binding = std::weak_ptr<int>(menu_binding_),
         column_lifetime = std::weak_ptr<int>(column.menu_lifetime),
         capabilities = column.capabilities,
         protected_space = column.protected_space, locked = column.locked,
         profile = column.profile_id, current = std::move(current)] {
          if (life.expired() || binding.expired() ||
              column_lifetime.expired() || (current && !current()))
            return false;
          const auto found = entries_.find(id);
          return found != entries_.end() &&
                 found->second->capabilities == capabilities &&
                 found->second->protected_space == protected_space &&
                 found->second->locked == locked &&
                 found->second->profile_id == profile;
        };
    const FrameworkElement source =
        anchor ? anchor.as<FrameworkElement>() : column.header;
    const auto weak_menu = make_weak(menu);
    // Native profile assignment and Library entry require the regular
    // window to own focus again. A menu popup can still own it at Click.
    const auto pending = std::make_shared<std::function<void()>>();
    menu.Closed([this, pending, eligible, weak_menu, origin = make_weak(source),
                 id, ticket = column.ticket](auto&&, auto&&) {
      auto invoke = std::exchange(*pending, nullptr);
      if (!invoke || !eligible())
        return;
      root_.DispatcherQueue().TryEnqueue(
          Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
          [this, eligible, weak_menu, origin, id, ticket,
           invoke = std::move(invoke)] {
            if (!eligible() || entries_.at(id)->ticket != ticket ||
                GetForegroundWindow() != owner_ || dialog_ || busy_)
              return;
            const auto anchor = origin.get();
            const auto menu = weak_menu.get();
            if (anchor && anchor.IsLoaded() && anchor.XamlRoot() &&
                (!menu || !menu.IsOpen()))
              InvokeMenuChoice(invoke);
          });
    });
    const auto make_item = [this, weak_menu, source, eligible](
                               const wchar_t* title, bool enabled,
                               std::function<void()> invoke) {
      return MenuItem(
          title, enabled,
          [this, weak_menu, source, eligible, invoke = std::move(invoke)] {
            const auto menu = weak_menu.get();
            if (menu && eligible())
              MenuChoice(menu, source, invoke);
          });
    };
    const auto append = [&](const wchar_t* title, SpacesManagerAction action,
                            std::function<void()> invoke = {}) {
      menu.Items().Append(
          make_item(title, Allowed(column, action),
                    invoke ? std::move(invoke)
                           : std::function<void()>(
                                 [this, id, action] { Send(id, action); })));
    };
    const auto edit = [&](const wchar_t* title, SpaceEditor::Entry entry) {
      append(title, SpacesManagerAction::kEditSpace,
             [this, id, anchor, entry, pending] {
               // Return focus to the owner before opening a second popup.
               // The menu's Closed handler revalidates the anchor and ticket.
               *pending = [this, id, anchor, entry] {
                 EditSpace(id, anchor, entry);
               };
             });
    };
    edit(L"Change Space Icon…", SpaceEditor::Entry::kIcon);
    edit(L"Rename Space…", SpaceEditor::Entry::kName);
    edit(L"Edit Theme Color…", SpaceEditor::Entry::kTheme);
    MenuFlyoutSubItem profiles;
    profiles.Text(L"Set Profile");
    profiles.IsEnabled(!column.protected_space);
    for (const auto& profile : column.profiles) {
      ToggleMenuFlyoutItem item;
      item.Text(profile.name);
      item.IsChecked(profile.id == column.profile_id);
      item.Click([this, id, profile = profile.id, weak_menu, source, eligible,
                  pending](auto&&, auto&&) {
        const auto menu = weak_menu.get();
        if (menu && eligible() && MenuCurrent(menu, source))
          *pending = [this, id, profile] {
            if (entries_.at(id)->profile_id != profile)
              Send(id, SpacesManagerAction::kAssignProfile, {}, profile);
          };
      });
      profiles.Items().Append(item);
    }
    profiles.Items().Append(MenuFlyoutSeparator());
    profiles.Items().Append(make_item(
        L"New Profile…", !column.protected_space,
        [this, id] { CreateForm(SpacesManagerAction::kCreateProfile, id); }));
    menu.Items().Append(profiles);
    const bool available = !column.locked && !busy_ && integrations_;
    menu.Items().Append(
        make_item(L"Space VPN…", available, [this, id, pending, source] {
          *pending = [this, id, source] {
            if (!integrations_ || entries_.at(id)->locked || FormPresented())
              return;
            const auto data = SpaceIntegration(id, L"vpn");
            vpn_ = std::make_shared<integrations::SpaceVPNSettings>(
                integrations_, data, [](const hstring&) {});
            vpn_->OpenSpace(source, to_hstring(id));
          };
        }));
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"New Folder…", SpacesManagerAction::kCreateFolder,
           [this, id] { CreateForm(SpacesManagerAction::kCreateFolder, id); });
    MenuFlyoutSubItem live;
    live.Text(L"Live Folders");
    live.IsEnabled(available);
    menu.Opening([this, eligible, live, id, available, pending, make_item,
                  source](auto&&, auto&&) {
      if (!eligible())
        return;
      live.Items().Clear();
      if (available) {
        const auto data = SpaceIntegration(id, L"live");
        for (const auto& row : integrations::Rows(data, L"connections")) {
          const bool attached = integrations::Flag(row, L"attached");
          const auto request = integrations::Scoped(data, L"addExisting", row);
          auto item = make_item(integrations::Text(row, L"service").c_str(),
                                !attached, [this, request, pending] {
                                  *pending = [this, request] {
                                    if (integrations_)
                                      integrations_(request);
                                  };
                                });
          if (attached)
            item.Icon(SymbolIcon(Symbol::Accept));
          live.Items().Append(item);
        }
        if (live.Items().Size())
          live.Items().Append(MenuFlyoutSeparator());
      }
      live.Items().Append(make_item(
          L"Live Folder Settings…", available, [this, id, pending, source] {
            *pending = [this, id, source] {
              const auto xaml = source.XamlRoot();
              if (!xaml)
                return;
              if (!integrations_ || entries_.at(id)->locked || FormPresented())
                return;
              live_settings_ =
                  std::make_unique<integrations::Panel>(integrations_);
              live_settings_->ShowSpace(to_hstring(id));
              ScrollViewer scroller;
              scroller.Content(live_settings_->root());
              scroller.MaxHeight(std::max(140.0, xaml.Size().Height - 200.0));
              ShowForm(L"Live Folders", scroller, L"", [] { return true; });
              if (dialog_) {
                dialog_.CloseButtonText(L"Done");
                dialog_.DefaultButton(ContentDialogButton::Close);
              }
            };
          }));
    });
    menu.Items().Append(live);
    menu.Items().Append(MenuFlyoutSeparator());
    MenuFlyoutSubItem share;
    share.Text(L"Share Space");
    const bool can_share =
        !column.protected_space && !column.locked &&
        Allowed(column, SpacesManagerAction::kCopySpaceLinks);
    share.IsEnabled(can_share);
    share.Items().Append(
        make_item(L"Copy Web Links", can_share, [this, id, pending] {
          *pending = [this, id] {
            Send(id, SpacesManagerAction::kCopySpaceLinks);
          };
        }));
    menu.Items().Append(share);
    MenuFlyoutSubItem export_menu;
    export_menu.Text(L"Export “" + column.name + L"” into Folder");
    export_menu.IsEnabled(Allowed(column, SpacesManagerAction::kExportSpace));
    for (const auto& target : ordered_) {
      if (target == id)
        continue;
      const auto& destination = *entries_.at(target);
      export_menu.Items().Append(make_item(
          destination.name.c_str(), !destination.locked, [this, id, target] {
            Send(id, SpacesManagerAction::kExportSpace, {}, target);
          }));
    }
    menu.Items().Append(export_menu);
    menu.Items().Append(MenuFlyoutSeparator());
    if (manage_spaces_) {
      menu.Items().Append(make_item(L"Manage Spaces…", true, [this, pending] {
        *pending = manage_spaces_;
      }));
      menu.Items().Append(MenuFlyoutSeparator());
    }
    if (!column.protected_space)
      append(L"Make Space Private…", SpacesManagerAction::kProtectSpace,
             [this, id] { ProtectionForm(id, false); });
    else {
      if (column.locked)
        append(L"Unlock Private Space…", SpacesManagerAction::kUnlockSpace,
               [this, id] { OpenLockedSpace(id); });
      else
        append(L"Lock Private Space", SpacesManagerAction::kLockSpace);
      append(L"Protection Settings…", SpacesManagerAction::kRemoveProtection,
             [this, id] { ProtectionForm(id, false); });
    }
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"Delete Space", SpacesManagerAction::kDeleteSpace);
    return menu;
  }

  MenuFlyout RowMenu(const std::string& space,
                     const std::string& id,
                     const FrameworkElement& source = nullptr) {
    MenuFlyout menu;
    const auto column = entries_.find(space);
    if (column == entries_.end())
      return menu;
    const auto found = std::ranges::find(column->second->rows, id, &Row::id);
    if (found == column->second->rows.end())
      return menu;
    const auto& row = *found;
    const auto make_item = [this, menu, source](const wchar_t* title,
                                                bool enabled,
                                                std::function<void()> invoke) {
      return MenuItem(title, enabled,
                      [this, menu, source, invoke = std::move(invoke)] {
                        MenuChoice(menu, source, invoke);
                      });
    };
    const auto append = [&](const wchar_t* title, SpacesManagerAction action,
                            std::function<void()> invoke = {}) {
      menu.Items().Append(
          make_item(title, Allowed(row, action),
                    invoke ? std::move(invoke)
                           : std::function<void()>([this, space, id, action] {
                               Send(space, action, id);
                             })));
    };
    if (row.kind == SidebarRowKind::kSplit) {
      append(L"Unsplit Tabs", SpacesManagerAction::kDissolveSplit);
      append(L"Close Split View", SpacesManagerAction::kCloseSplit);
      return menu;
    }
    if (row.kind == SidebarRowKind::kFolder) {
      append(L"Rename…", SpacesManagerAction::kRenameFolder, [this, space, id] {
        TextForm(space, id, SpacesManagerAction::kRenameFolder,
                 L"Rename Folder");
      });
      append(L"Change Icon…", SpacesManagerAction::kChangeFolderIcon,
             [this, space, id] { IconForm(space, id, true); });
      menu.Items().Append(MenuFlyoutSeparator());
      append(L"Remove Folder, Keep Pins", SpacesManagerAction::kRemoveFolder);
      return menu;
    }
    append(L"Copy Link", SpacesManagerAction::kCopyLink);
    AppendTabEditMenu(menu, source, id, std::nullopt, space);
    const auto rename_chosen = std::make_shared<bool>(false);
    append(L"Rename…", SpacesManagerAction::kRenameTab,
           [rename_chosen] { *rename_chosen = true; });
    menu.Closed([this, life = std::weak_ptr<int>(lifetime_), space, id,
                 ticket = row.ticket, rename_chosen](auto&&, auto&&) {
      if (life.expired() || !std::exchange(*rename_chosen, false))
        return;
      root_.DispatcherQueue().TryEnqueue([this, life, space, id, ticket] {
        if (life.expired())
          return;
        const auto column = entries_.find(space);
        if (column == entries_.end())
          return;
        auto& sidebar = *column->second->sidebar;
        const auto current =
            std::ranges::find(sidebar.last_, id, &SidebarSpaces::Row::id);
        if (current != sidebar.last_.end() && current->ticket == ticket)
          sidebar.BeginInlineRename(
              id, sidebar.controls_[current - sidebar.last_.begin()].button);
      });
    });
    // Playback may start or stop without changing the saved row or its ticket.
    const auto audio =
        make_item(L"Mute", false, [this, space, id, ticket = row.ticket] {
          Send(space, SpacesManagerAction::kToggleMute, id, {}, {}, {},
               SpacesManagerProtectionMethod::kNone, ticket);
        });
    menu.Opening([this, life = std::weak_ptr<int>(lifetime_), space, id,
                  ticket = row.ticket,
                  control = make_weak(audio)](auto&&, auto&&) {
      const auto item = control.get();
      if (life.expired() || !item)
        return;
      const auto entry = entries_.find(space);
      const auto* current =
          entry == entries_.end() ? nullptr : FindRow(*entry->second, id);
      item.Text(current && current->muted ? L"Unmute" : L"Mute");
      item.IsEnabled(current && current->id == id &&
                     current->ticket == ticket &&
                     Allowed(*current, SpacesManagerAction::kToggleMute));
    });
    menu.Items().Append(audio);
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"Open in Split View", SpacesManagerAction::kOpenSplit);
    append(L"Duplicate", SpacesManagerAction::kDuplicateTab);
    if (Allowed(row, SpacesManagerAction::kShowTabInWindow))
      append(L"Show in New Window", SpacesManagerAction::kShowTabInWindow);
    menu.Items().Append(MenuFlyoutSeparator());
    append(row.pinned ? L"Remove Pin" : L"Pin",
           row.pinned ? SpacesManagerAction::kUnpinTab
                      : SpacesManagerAction::kPinTab);
    return menu;
  }

  void EditSpace(const std::string& id,
                 const Button& anchor = nullptr,
                 SpaceEditor::Entry entry = SpaceEditor::Entry::kName) {
    const auto found = entries_.find(id);
    if (!editor_ || found == entries_.end() ||
        !Allowed(*found->second, SpacesManagerAction::kEditSpace) ||
        !Send(id, SpacesManagerAction::kEditSpace))
      return;
    auto& column = *found->second;
    sidebar_editor_anchor_ = anchor ? make_weak(anchor) : weak_ref<Button>{};
    Layout(root_.ActualWidth(), root_.ActualHeight());
    editor_->UpdateSaved(column.style);
    editor_->Open(anchor ? anchor : column.edit, entry);
  }

  void TextForm(const std::string& space,
                const std::string& id,
                SpacesManagerAction action,
                const wchar_t* title) {
    const auto column = entries_.find(space);
    if (dialog_ || column == entries_.end())
      return;
    const auto row = std::ranges::find(column->second->rows, id, &Row::id);
    if (row == column->second->rows.end())
      return;
    form_space_ = space;
    const bool pin = action == SpacesManagerAction::kEditPinnedURL;
    const auto ticket = pin ? row->ticket : 0;
    TextBox input;
    Name(input, pin ? L"Pinned URL" : L"Name");
    input.Text(pin ? (row->pinned_url.empty() ? row->url : row->pinned_url)
                   : row->title);
    if (pin)
      input.Header(box_value(L"Pinned URL"));
    ShowForm(
        title, input, L"Save",
        [this, space, id, action, input, ticket] {
          const auto text = input.Text();
          return Send(space, action, id, {}, {text.c_str(), text.size()}, {},
                      SpacesManagerProtectionMethod::kNone, ticket);
        },
        pin ? input : nullptr);
  }

  void IconForm(const std::string& space, const std::string& id, bool folder) {
    const auto entry = entries_.find(space);
    if (dialog_ || entry == entries_.end())
      return;
    const auto row = FindRow(*entry->second, id);
    const auto action = folder ? SpacesManagerAction::kChangeFolderIcon
                               : SpacesManagerAction::kChangeTabIcon;
    if (!row || row->id != id || !Allowed(*row, action))
      return;
    const auto ticket = row->ticket;
    form_space_ = space;
    auto picker = IconPicker::Create(
        row->icon, folder ? L"Use Default" : L"Use Website Icon",
        folder ? L"folder" : L"");
    picker->emoji.TabIndex(0);
    ShowForm(
        L"Change Icon", picker->view, L"Save",
        [this, space, id, action, ticket, picker] {
          const auto text = picker->Value();
          return Send(space, action, id, {}, {text.c_str(), text.size()}, {},
                      SpacesManagerProtectionMethod::kNone, ticket);
        },
        picker->emoji);
  }

  void SetFormWidth(double width) {
    if (!dialog_)
      return;
    form_width_ = width;
    dialog_.Resources().Insert(box_value(L"ContentDialogMinWidth"),
                               box_value(width));
    dialog_.Resources().Insert(box_value(L"ContentDialogMaxWidth"),
                               box_value(width));
    const auto resize = [&](auto&& self, const DependencyObject& node) -> bool {
      if (const auto card = node.try_as<Border>();
          card && card.Name() == L"BackgroundElement") {
        card.MinWidth(width);
        card.MaxWidth(width);
        return true;
      }
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        if (self(self, VisualTreeHelper::GetChild(node, index)))
          return true;
      return false;
    };
    resize(resize, dialog_);
  }

  void ShowForm(const wchar_t* title,
                const FrameworkElement& body,
                const wchar_t* primary,
                std::function<bool()> submit,
                const TextBox& initial_focus = nullptr) {
    const auto xaml =
        root_.XamlRoot() ? root_.XamlRoot() : locked_root_.XamlRoot();
    if (dialog_ || !xaml)
      return;
    dialog_ = ContentDialog();
    dialog_.XamlRoot(xaml);
    SetFormWidth(350);
    RefreshBrushes();
    dialog_.Title(box_value(title));
    winui::AvenPrompt::Apply(dialog_, PromptKind::kNormal, true);
    StackPanel content;
    content.Spacing(12);
    content.Children().Append(body);
    form_error_ = TextBlock();
    Automation::AutomationProperties::SetLiveSetting(
        form_error_, Automation::Peers::AutomationLiveSetting::Off);
    form_error_.TextWrapping(TextWrapping::Wrap);
    form_error_.Visibility(Visibility::Collapsed);
    form_error_.Foreground(style_.secondary());
    content.Children().Append(form_error_);
    dialog_.Content(content);
    form_body_ = make_weak(body);
    dialog_.CloseButtonText(L"Cancel");
    dialog_.PrimaryButtonText(primary);
    dialog_.DefaultButton(ContentDialogButton::Primary);
    RefreshFormValidity();
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto request = ++form_generation_;
    const auto focus_field =
        initial_focus ? make_weak(initial_focus) : weak_ref<TextBox>{};
    dialog_.Opened([this, life, request, focus_field, body = make_weak(body),
                    dialog = make_weak(dialog_)](auto&&, auto&&) {
      if (life.expired() || request != form_generation_ ||
          dialog.get() != dialog_ || form_body_.get() != body.get())
        return;
      SetFormWidth(form_width_);
      const auto current = body.get();
      if (!current || !current.XamlRoot())
        return;
      const auto foreground = GetForegroundWindow();
      if (foreground != owner_ && GetWindow(foreground, GW_OWNER) != owner_)
        return;
      if (focus_field.get()) {
        const auto focus_input = [this, life, request, focus_field, dialog] {
          if (life.expired() || request != form_generation_ || !dialog_ ||
              dialog.get() != dialog_ || GetForegroundWindow() != owner_ ||
              !IsWindowEnabled(owner_) || IsIconic(owner_) || GetCapture())
            return;
          const auto field = focus_field.get();
          if (!field || !field.IsLoaded() || !field.IsEnabled() ||
              !field.XamlRoot())
            return;
          const auto island = field.XamlRoot().ContentIsland();
          if (!island)
            return;
          const auto focus =
              Microsoft::UI::Input::InputFocusController::GetForIsland(island);
          if (focus && focus.TrySetFocus() && !life.expired() &&
              dialog.get() == dialog_ && field.Focus(FocusState::Programmatic))
            field.SelectAll();
        };
        const auto queue = current.DispatcherQueue();
        queue.TryEnqueue(
            Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
            focus_input);
        return;
      }
      const auto focused =
          Input::FocusManager::GetFocusedElement(current.XamlRoot());
      if (focused &&
          (focused.try_as<TextBox>() || focused.try_as<PasswordBox>()))
        return;
      const auto first = [&](auto&& self,
                             const DependencyObject& node) -> Control {
        if (const auto field = node.try_as<Control>();
            field && (field.try_as<TextBox>() || field.try_as<PasswordBox>()) &&
            field.Visibility() == Visibility::Visible && field.IsEnabled())
          return field;
        for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
             ++index)
          if (const auto field =
                  self(self, VisualTreeHelper::GetChild(node, index)))
            return field;
        return nullptr;
      };
      if (const auto field = first(first, current))
        field.Focus(FocusState::Programmatic);
    });
    dialog_.PrimaryButtonClick(
        [this, life, request, body = make_weak(body),
         dialog = make_weak(dialog_), submit = std::move(submit)](
            auto&&, const ContentDialogButtonClickEventArgs& args) {
          args.Cancel(true);
          if (life.expired() || request != form_generation_ ||
              dialog.get() != dialog_ || !body.get() ||
              form_body_.get() != body.get() || busy_ || form_result_busy_)
            return;
          form_result_busy_ = true;
          RefreshFormInputState();
          if (life.expired() || request != form_generation_ ||
              dialog.get() != dialog_ || !body.get() ||
              form_body_.get() != body.get())
            return;
          submitting_form_ = true;
          const bool accepted = submit();
          if (life.expired() || request != form_generation_ ||
              dialog.get() != dialog_ || !body.get() ||
              form_body_.get() != body.get())
            return;
          submitting_form_ = false;
          if (!accepted) {
            active_request_ = 0;
            form_result_busy_ = false;
            RefreshFormInputState();
            if (life.expired() || request != form_generation_ ||
                dialog.get() != dialog_ || !body.get() ||
                form_body_.get() != body.get())
              return;
            SetStatus(
                form_error_,
                hstring(error_.empty()
                            ? L"The change was not applied. Please try again."
                            : error_));
          }
        });
    dialog_.Closed(
        [this, life, request, dialog = make_weak(dialog_)](auto&&, auto&&) {
          if (life.expired() || request != form_generation_ ||
              dialog.get() != dialog_)
            return;
          ResetFormState();
          if (!life.expired() && request == form_generation_ &&
              dialog.get() == dialog_) {
            dialog_ = nullptr;
            live_settings_.reset();
            if (editor_layout_)
              editor_layout_();
          }
        });
    dialog_.ShowAsync();
    if (!life.expired() && editor_layout_)
      editor_layout_();
  }

  void CreateForm(SpacesManagerAction action,
                  const std::string& space,
                  const std::string& row = {},
                  uint64_t expected_ticket = 0) {
    form_space_ = space;
    const auto found = entries_.find(space);
    if (dialog_ || found == entries_.end())
      return;
    StackPanel form;
    form.Spacing(20);
    TextBox name;
    Name(name, L"Name");
    name.PlaceholderText(L"Name");
    form.Children().Append(name);
    ComboBox profile;
    Name(profile, L"Profile");
    profile.Header(box_value(L"Profile"));
    std::vector<std::string> ids;
    for (const auto& value : profiles_) {
      ids.push_back(value.id);
      profile.Items().Append(box_value(hstring(value.name)));
    }
    const auto source_profile =
        std::ranges::find(ids, found->second->profile_id);
    profile.SelectedIndex(ids.empty() ? -1
                          : source_profile == ids.end()
                              ? 0
                              : static_cast<int>(source_profile - ids.begin()));
    std::shared_ptr<IconPicker> icon;
    CheckBox private_space;
    Name(private_space, L"Private Space");
    private_space.Content(box_value(L"Private Space"));
    StackPanel protection;
    protection.Spacing(12);
    ComboBox method;
    CheckBox fallback;
    PasswordBox secret, confirmation;
    protection.Children().Append(
        Caption(L"A new profile will be created exclusively for this Space, "
                L"with separate cookies and logins."));
    ProtectionFields(protection, method, fallback, secret, confirmation);
    protection.Visibility(Visibility::Collapsed);
    if (action == SpacesManagerAction::kCreateSpace) {
      form.Children().Append(private_space);
      if (ids.empty())
        form.Children().Append(
            Caption(L"A new profile will be created because the existing "
                    L"profiles belong to private Spaces."));
      else
        form.Children().Append(profile);
      form.Children().Append(protection);
      private_space.Checked([this, life = std::weak_ptr<int>(lifetime_),
                             profile, protection, method, secret, private_space,
                             body = make_weak(form)](auto&&, auto&&) {
        if (life.expired() || form_body_.get() != body.get())
          return;
        profile.Visibility(Visibility::Collapsed);
        protection.Visibility(Visibility::Visible);
        if (dialog_) {
          SetFormWidth(410);
          dialog_.PrimaryButtonText(L"Create Private Space");
        }
        RefreshFormValidity();
        if (!life.expired())
          QueuePasswordFocus(method, secret, private_space);
      });
      private_space.Unchecked([this, life = std::weak_ptr<int>(lifetime_),
                               profile, protection, secret, confirmation, name,
                               private_space,
                               body = make_weak(form)](auto&&, auto&&) {
        if (life.expired() || form_body_.get() != body.get())
          return;
        secret.Password(L"");
        confirmation.Password(L"");
        protection.Visibility(Visibility::Collapsed);
        profile.Visibility(Visibility::Visible);
        if (dialog_) {
          SetFormWidth(350);
          dialog_.PrimaryButtonText(L"Create");
        }
        RefreshFormValidity();
        if (life.expired() || form_body_.get() != body.get() || !dialog_ ||
            !dialog_.IsLoaded() || busy_ || form_result_busy_)
          return;
        const auto generation = form_generation_;
        const auto focused =
            Input::FocusManager::GetFocusedElement(name.XamlRoot());
        name.DispatcherQueue().TryEnqueue(
            [this, life, generation, body, field = make_weak(name),
             source = make_weak(private_space), dialog = make_weak(dialog_),
             previous = make_weak(focused)] {
              if (life.expired() || generation != form_generation_ ||
                  dialog.get() != dialog_ || form_body_.get() != body.get() ||
                  busy_ || form_result_busy_)
                return;
              const auto name = field.get();
              const auto toggle = source.get();
              if (!name || !toggle || !name.IsLoaded() || !name.IsEnabled() ||
                  !name.XamlRoot() ||
                  (toggle.IsChecked() && toggle.IsChecked().Value()))
                return;
              const auto front = GetForegroundWindow();
              if (front != owner_ && GetWindow(front, GW_OWNER) != owner_)
                return;
              const auto current =
                  Input::FocusManager::GetFocusedElement(name.XamlRoot());
              if (current == previous.get() ||
                  Within(current.try_as<DependencyObject>(), toggle))
                name.Focus(FocusState::Programmatic);
            });
      });
    } else if (action == SpacesManagerAction::kCreateProfile) {
      icon = IconPicker::Create(L"", L"Use Default");
      form.Children().Append(icon->view);
      form.Children().Append(
          Caption(L"This space’s tabs will reopen in the new profile, with "
                  L"separate cookies and logins."));
    }
    const auto title = action == SpacesManagerAction::kCreateSpace
                           ? (row.empty() ? L"New Space" : L"Move to New Space")
                       : action == SpacesManagerAction::kCreateFolder
                           ? L"New Folder"
                           : L"New Profile";
    form_valid_ = [this, space, action, name, private_space, method, fallback,
                   secret, confirmation] {
      const auto title = name.Text();
      if (!Send(space, SpacesManagerAction::kValidateName, {}, {},
                {title.c_str(), title.size()}))
        return false;
      const bool protect = action == SpacesManagerAction::kCreateSpace &&
                           private_space.IsChecked() &&
                           private_space.IsChecked().Value();
      if (!protect)
        return true;
      if (!StorageReady(space))
        return false;
      if (!CanEnroll(method))
        return false;
      if (ProtectionMode(method, fallback) == 2)
        return true;
      const auto value = secret.Password();
      const auto confirm = confirmation.Password();
      return Send(space, SpacesManagerAction::kValidateSecret, {}, {},
                  {value.c_str(), value.size()},
                  {confirm.c_str(), confirm.size()}, SelectedMethod(method));
    };
    name.TextChanged([this, life = std::weak_ptr<int>(lifetime_),
                      body = make_weak(form)](auto&&, auto&&) {
      if (!life.expired() && form_body_.get() == body.get())
        RefreshFormValidity();
    });
    ShowForm(
        title, form, L"Create",
        [this, space, row, action, name, profile, ids, private_space, method,
         fallback, secret, confirmation, icon, expected_ticket] {
          const auto text = name.Text();
          if (!Send(space, SpacesManagerAction::kValidateName, {}, {},
                    {text.c_str(), text.size()}))
            return false;
          const bool protect = action == SpacesManagerAction::kCreateSpace &&
                               private_space.IsChecked() &&
                               private_space.IsChecked().Value();
          if (protect && !CanEnroll(method))
            return false;
          auto value = protect ? secret.Password()
                       : icon  ? icon->Value()
                               : hstring{};
          if (protect && ProtectionMode(method, fallback) != 2) {
            const auto confirm = confirmation.Password();
            if (!Send(space, SpacesManagerAction::kValidateSecret, {}, {},
                      {value.c_str(), value.size()},
                      {confirm.c_str(), confirm.size()}))
              return false;
          }
          secret.Password(L"");
          confirmation.Password(L"");
          const auto selected = profile.SelectedIndex();
          const auto destination =
              !protect && selected >= 0 &&
                      static_cast<size_t>(selected) < ids.size()
                  ? ids[selected]
                  : "";
          const auto protection_method =
              !protect ? SpacesManagerProtectionMethod::kNone
                       : SelectedMethod(method);
          const bool accepted = Send(
              space, action, row, destination, {text.c_str(), text.size()},
              {value.c_str(), value.size()}, protection_method, expected_ticket,
              protection_method == SpacesManagerProtectionMethod::kDeviceOwner
                  ? 2
                  : 1,
              protect ? ProtectionMode(method, fallback) : 3);
          value.clear();
          return accepted;
        },
        row.empty() ? TextBox{nullptr} : name);
  }

  TextBlock Caption(const wchar_t* text) const {
    TextBlock label;
    label.Text(text);
    label.FontSize(12);
    label.Foreground(style_.secondary());
    label.TextWrapping(TextWrapping::Wrap);
    return label;
  }

  static SpacesManagerProtectionMethod SelectedMethod(const ComboBox& method) {
    const auto item = method.SelectedItem().try_as<ComboBoxItem>();
    const auto identity =
        item ? item.Tag().try_as<Windows::Foundation::IReference<uint32_t>>()
             : nullptr;
    if (!identity)
      return SpacesManagerProtectionMethod::kNone;
    const auto value =
        static_cast<SpacesManagerProtectionMethod>(identity.Value());
    return value == SpacesManagerProtectionMethod::kPassword ||
                   value == SpacesManagerProtectionMethod::kDeviceOwner
               ? value
               : SpacesManagerProtectionMethod::kNone;
  }

  static uint32_t ProtectionMode(const ComboBox& method,
                                 const CheckBox& fallback) {
    return SelectedMethod(method) == SpacesManagerProtectionMethod::kPassword
               ? 3
           : fallback.IsChecked() && fallback.IsChecked().Value() ? 1
                                                                  : 2;
  }

  bool CanEnroll(const ComboBox& method) const {
    return supports_hardware_auth_ &&
           (SelectedMethod(method) ==
                SpacesManagerProtectionMethod::kPassword ||
            supports_device_auth_);
  }

  void QueuePasswordFocus(const ComboBox& method,
                          const PasswordBox& field,
                          const FrameworkElement& source) {
    if (!dialog_ || !dialog_.IsLoaded() || busy_ || form_result_busy_ ||
        form_method_.get() != method ||
        field.Visibility() != Visibility::Visible || !field.IsLoaded() ||
        !field.XamlRoot())
      return;
    const auto generation = form_generation_;
    const auto focused =
        Input::FocusManager::GetFocusedElement(field.XamlRoot());
    field.DispatcherQueue().TryEnqueue(
        [this, life = std::weak_ptr<int>(lifetime_), generation,
         method = make_weak(method), field = make_weak(field),
         source = make_weak(source), dialog = make_weak(dialog_),
         previous = focused ? make_weak(focused)
                            : weak_ref<Windows::Foundation::IInspectable>{}] {
          if (life.expired() || generation != form_generation_ ||
              dialog.get() != dialog_ || busy_ || form_result_busy_)
            return;
          const auto choice = method.get();
          const auto password = field.get();
          const auto origin = source.get();
          if (!choice || !password || !origin || !origin.IsLoaded() ||
              form_method_.get() != choice || !password.IsLoaded() ||
              !password.IsEnabled() ||
              password.Visibility() != Visibility::Visible ||
              !password.XamlRoot())
            return;
          const auto front = GetForegroundWindow();
          if (front != owner_ && GetWindow(front, GW_OWNER) != owner_)
            return;
          const auto current =
              Input::FocusManager::GetFocusedElement(password.XamlRoot());
          if (current == previous.get() ||
              Within(current.try_as<DependencyObject>(), origin))
            password.Focus(FocusState::Programmatic);
        });
  }

  void ProtectionFields(const StackPanel& form,
                        const ComboBox& method,
                        const CheckBox& fallback,
                        const PasswordBox& secret,
                        const PasswordBox& confirmation) {
    form_secrets_.push_back(secret);
    form_secrets_.push_back(confirmation);
    form_method_ = make_weak(method);
    Name(method, L"Protection");
    method.Header(box_value(L"Protection"));
    ComboBoxItem hello, password;
    hello.Content(box_value(L"Windows Hello"));
    hello.Tag(box_value(
        static_cast<uint32_t>(SpacesManagerProtectionMethod::kDeviceOwner)));
    password.Content(box_value(L"Aven password or passcode"));
    password.Tag(box_value(
        static_cast<uint32_t>(SpacesManagerProtectionMethod::kPassword)));
    method.Items().Append(hello);
    method.Items().Append(password);
    method.SelectedItem(supports_device_auth_ ? hello : password);
    Name(fallback, L"Allow password fallback");
    fallback.Content(box_value(L"Allow password fallback"));
    fallback.IsChecked(
        box_value(true).as<Windows::Foundation::IReference<bool>>());
    Name(secret, L"New password or passcode");
    secret.PlaceholderText(L"New password or passcode");
    Name(confirmation, L"Confirm password or passcode");
    confirmation.PlaceholderText(L"Confirm password or passcode");
    auto length =
        Caption(L"Use at least 8 characters, or a passcode of 6 to 12 digits.");
    auto detail = Caption(L"");
    const auto life = std::weak_ptr<int>(lifetime_);
    form_auth_fields_ = [this, life, method, fallback, secret, confirmation,
                         hello, password, length, detail] {
      if (life.expired() || form_method_.get() != method)
        return;
      hello.IsEnabled(supports_hardware_auth_ && supports_device_auth_);
      password.IsEnabled(supports_hardware_auth_);
      const bool device =
          SelectedMethod(method) == SpacesManagerProtectionMethod::kDeviceOwner;
      const bool needs_secret = ProtectionMode(method, fallback) != 2;
      fallback.Visibility(device ? Visibility::Visible : Visibility::Collapsed);
      for (const auto& field : {secret, confirmation}) {
        field.Visibility(needs_secret ? Visibility::Visible
                                      : Visibility::Collapsed);
        if (!needs_secret && !field.Password().empty())
          field.Password(L"");
      }
      length.Visibility(needs_secret ? Visibility::Visible
                                     : Visibility::Collapsed);
      detail.Text(
          !supports_hardware_auth_
              ? L"Device-backed protection is unavailable. No weaker "
                L"protection is used."
          : device && !supports_device_auth_
              ? L"Required hardware-backed Windows Hello support is "
                L"unavailable."
          : device && needs_secret
              ? L"Windows Hello or this Aven password can unlock the Space. "
                L"Both stay bound to this device."
          : device ? L"Keep your recovery key: there is no password fallback."
                   : L"This password stays bound to this device's hardware.");
      RefreshFormValidity();
    };
    const auto changed = [this, life, method, secret](auto&&, auto&&) {
      if (life.expired() || form_method_.get() != method)
        return;
      form_auth_fields_();
      QueuePasswordFocus(method, secret, method);
    };
    method.SelectionChanged(changed);
    fallback.Checked(changed);
    fallback.Unchecked(changed);
    const auto secret_changed = [this, life, method](auto&&, auto&&) {
      if (!life.expired() && form_method_.get() == method)
        RefreshFormValidity();
    };
    secret.PasswordChanged(secret_changed);
    confirmation.PasswordChanged(secret_changed);
    form.Children().Append(method);
    form.Children().Append(fallback);
    form.Children().Append(detail);
    form.Children().Append(secret);
    form.Children().Append(confirmation);
    form.Children().Append(length);
    form.Children().Append(Caption(
        L"Encrypts this Space's profile and its internal files. Locking this "
        L"Space, locking or sleeping Windows, and quitting Aven close its "
        L"pages "
        L"and seal storage. Pages reload after unlock; unsaved input may be "
        L"lost. "
        L"Files saved or copied outside the Space are outside its "
        L"encryption."));
    form.Children().Append(Caption(
        L"Save your recovery key next. Keep it separate from Aven and back up "
        L"the encrypted profile; recovery needs both."));
    StorageFields(form);
    form_auth_fields_();
  }

  void OpenLockedSpace(const std::string& id) {
    const auto found = entries_.find(id);
    if (!bound() || found == entries_.end() || !found->second->locked)
      return;
    SpacesManagerRequest request{};
    request.ticket = found->second->ticket;
    request.action = SpacesManagerAction::kUnlockSpace;
    request.source_space = id.c_str();
    request.row = request.destination_space = request.folder = request.anchor =
        "";
    const auto scope = std::make_shared<uint64_t>(0);
    dispatch_scope_ = scope;
    action_(context_, request);
  }

  uint32_t AuthenticationCredential(const Column& column, bool password) const {
    const auto& options = column.authentication;
    return options.presence_enabled && !options.fallback_required &&
                   supports_device_auth_ && !password
               ? 2
               : 1;
  }

  bool CanAuthenticate(const Column& column,
                       uint32_t credential,
                       const PasswordBox& secret) const {
    const auto& options = column.authentication;
    return options.known && !AuthenticationRetrySeconds(column, credential) &&
           (credential == 2
                ? options.presence_enabled && supports_device_auth_ &&
                      !options.fallback_required
                : options.password_enabled && !secret.Password().empty());
  }

  static uint64_t AuthenticationNow() {
    FILETIME time;
    GetSystemTimeAsFileTime(&time);
    ULARGE_INTEGER value;
    value.LowPart = time.dwLowDateTime;
    value.HighPart = time.dwHighDateTime;
    return value.QuadPart / 10000000 - 11644473600;
  }

  static uint64_t AuthenticationRetrySeconds(const Column& column,
                                             uint32_t credential) {
    const auto until = credential == 2
                           ? column.authentication.presence_retry_until
                           : column.authentication.password_retry_until;
    const auto now = AuthenticationNow();
    return until > now ? until - now : 0;
  }

  void RefreshAuthenticationRetry(bool expired = false) {
    bool waiting = false;
    std::vector<std::string> refresh;
    for (const auto& id :
         {lock_space_, dialog_ ? form_space_ : std::string()}) {
      const auto found = entries_.find(id);
      if (found == entries_.end())
        continue;
      auto& options = found->second->authentication;
      bool changed = false;
      for (auto* until :
           {&options.password_retry_until, &options.presence_retry_until}) {
        if (!*until)
          continue;
        if (expired && *until <= AuthenticationNow()) {
          *until = 0;
          changed = true;
        } else {
          waiting = true;
        }
      }
      if (changed && std::ranges::find(refresh, id) == refresh.end())
        refresh.push_back(id);
    }
    if (waiting) {
      if (!authentication_retry_timer_) {
        authentication_retry_timer_ = root_.DispatcherQueue().CreateTimer();
        authentication_retry_timer_.IsRepeating(true);
        authentication_retry_timer_.Interval(std::chrono::seconds(1));
        authentication_retry_timer_.Tick(
            [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
              if (life.expired())
                return;
              RefreshAuthenticationRetry(true);
              RefreshLockedValidity();
              if (form_auth_fields_)
                form_auth_fields_();
            });
      }
      authentication_retry_timer_.Start();
    } else if (authentication_retry_timer_) {
      authentication_retry_timer_.Stop();
    }
    for (const auto& id : refresh)
      Send(id, SpacesManagerAction::kReadAuthentication);
  }

  void AuthenticationFields(const StackPanel& form,
                            const std::string& space,
                            const CheckBox& password,
                            const PasswordBox& secret) {
    form_secrets_.push_back(secret);
    Name(password, L"Use Aven password instead");
    password.Content(box_value(L"Use Aven password instead"));
    Name(secret, L"Password or passcode");
    secret.PlaceholderText(L"Password or passcode");
    auto detail = Caption(L"Loading authentication options…");
    form.Children().Append(detail);
    form.Children().Append(password);
    form.Children().Append(secret);
    const auto life = std::weak_ptr<int>(lifetime_);
    form_auth_fields_ = [this, life, space, password, secret, detail] {
      if (life.expired())
        return;
      const auto found = entries_.find(space);
      if (found == entries_.end())
        return;
      const auto& options = found->second->authentication;
      const auto credential = AuthenticationCredential(
          *found->second, password.IsChecked() && password.IsChecked().Value());
      password.Visibility(options.known && options.presence_enabled &&
                                  options.password_enabled &&
                                  !options.fallback_required &&
                                  supports_device_auth_
                              ? Visibility::Visible
                              : Visibility::Collapsed);
      secret.Visibility(options.known && credential == 1 &&
                                options.password_enabled
                            ? Visibility::Visible
                            : Visibility::Collapsed);
      if (secret.Visibility() != Visibility::Visible &&
          !secret.Password().empty())
        secret.Password(L"");
      const auto wait = AuthenticationRetrySeconds(*found->second, credential);
      detail.Text(wait ? L"Authentication is temporarily delayed. Wait before "
                         L"trying again."
                  : !options.known ? options.error && *options.error
                                         ? options.error
                                         : L"Loading authentication options…"
                  : options.fallback_required
                      ? L"Use this Space's Aven password to continue."
                  : credential == 2
                      ? L"Windows Hello opens when you confirm this action."
                  : !options.password_enabled
                      ? L"Windows Hello is unavailable. This Space has no "
                        L"password fallback."
                      : L"Enter this Space's Aven password or passcode.");
      RefreshFormValidity();
    };
    const auto changed = [this, life, body = make_weak(form)](auto&&, auto&&) {
      if (!life.expired() && form_body_.get() == body.get() &&
          form_auth_fields_)
        form_auth_fields_();
    };
    password.Checked(changed);
    password.Unchecked(changed);
    secret.PasswordChanged(
        [this, life, body = make_weak(form)](auto&&, auto&&) {
          if (!life.expired() && form_body_.get() == body.get())
            RefreshFormValidity();
        });
    form_auth_fields_();
  }

  void ProtectionForm(const std::string& space, bool unlock) {
    form_space_ = space;
    const auto found = entries_.find(space);
    if (dialog_ || found == entries_.end())
      return;
    const auto& column = *found->second;
    const bool protected_space = column.protected_space;
    const bool remove = column.protected_space && !unlock;
    const auto action = unlock   ? SpacesManagerAction::kUnlockSpace
                        : remove ? SpacesManagerAction::kRemoveProtection
                                 : SpacesManagerAction::kProtectSpace;
    StackPanel form;
    form.Spacing(18);
    form.Children().Append(Caption(column.name.c_str()));
    if (remove) {
      form.Children().Append(
          Caption(L"Anyone using Aven will be able to open this Space. Its "
                  L"profile will become available to other Spaces."));
      if (column.capabilities & kSpacesStorageEncrypted)
        form.Children().Append(
            Caption(L"This makes a readable copy of its profile. Keep Aven "
                    L"open until the change finishes."));
    } else if (!unlock) {
      TextBlock warning;
      warning.Text(L"You’ll need to sign in everywhere again");
      warning.FontSize(14);
      warning.FontWeight(Windows::UI::Text::FontWeight{600});
      warning.TextWrapping(TextWrapping::Wrap);
      form.Children().Append(warning);
      form.Children().Append(
          Caption(L"This Space will move to a new, empty protected profile. "
                  L"Its tabs will reopen without the logins, cookies or site "
                  L"data from its current profile."));
      form.Children().Append(
          Caption(L"Your original profile will keep all of its logins, cookies "
                  L"and data. Nothing is deleted from it."));
    }
    ComboBox method;
    CheckBox fallback, password;
    PasswordBox secret, confirmation;
    if (!column.protected_space)
      ProtectionFields(form, method, fallback, secret, confirmation);
    else {
      AuthenticationFields(form, space, password, secret);
      StorageFields(form);
    }
    const auto title = unlock   ? L"Unlock Space"
                       : remove ? L"Remove Space Protection"
                                : L"Make Space Private";
    form_valid_ = [this, space, unlock, remove, method, fallback, password,
                   secret, confirmation] {
      if (!StorageReady(space))
        return false;
      if (unlock || remove) {
        const auto found = entries_.find(space);
        return found != entries_.end() &&
               CanAuthenticate(
                   *found->second,
                   AuthenticationCredential(
                       *found->second,
                       password.IsChecked() && password.IsChecked().Value()),
                   secret);
      }
      if (!CanEnroll(method))
        return false;
      if (ProtectionMode(method, fallback) == 2)
        return true;
      const auto value = secret.Password();
      const auto confirm = confirmation.Password();
      return Send(space, SpacesManagerAction::kValidateSecret, {}, {},
                  {value.c_str(), value.size()},
                  {confirm.c_str(), confirm.size()}, SelectedMethod(method));
    };
    ShowForm(title, form,
             unlock   ? L"Unlock Space"
             : remove ? L"Remove Protection"
                      : L"Protect Space",
             [this, space, action, method, fallback, password, secret,
              confirmation, remove, unlock] {
               if (!form_valid_ || !form_valid_())
                 return false;
               const auto found = entries_.find(space);
               if (found == entries_.end())
                 return false;
               const auto chosen = unlock || remove ? found->second->method
                                                    : SelectedMethod(method);
               const auto credential =
                   unlock || remove
                       ? AuthenticationCredential(
                             *found->second, password.IsChecked() &&
                                                 password.IsChecked().Value())
                   : chosen == SpacesManagerProtectionMethod::kDeviceOwner ? 2
                                                                           : 1;
               auto value = secret.Password();
               secret.Password(L"");
               confirmation.Password(L"");
               const bool accepted =
                   Send(space, action, {}, {}, {value.c_str(), value.size()},
                        {}, chosen, 0, credential,
                        unlock || remove ? found->second->authentication.mode
                                         : ProtectionMode(method, fallback));
               value.clear();
               return accepted;
             });
    SetFormWidth(410);
    if (protected_space)
      Send(space, SpacesManagerAction::kReadAuthentication);
  }

  struct ScrollEdge {
    ScrollViewer view{nullptr};
    bool horizontal = false;
    double step = 0;
  };

  struct Drag {
    std::string space, row;
    uint64_t ticket, serial = 0;
    uint32_t pointer;
    Windows::Foundation::Point origin;
    weak_ref<Button> button;
    weak_ref<FrameworkElement> source;
    bool started = false, split = false;
    std::optional<SidebarSpaces::DragFace> face;
    Windows::Foundation::Point point{};
    ScrollEdge edge;
    Microsoft::UI::Dispatching::DispatcherQueueTimer timer{nullptr};
  };
  struct Drop {
    std::string space, folder, anchor;
    SpacesManagerPlacement placement;
    Windows::Foundation::Rect bounds;
    bool group = false;
  };

  Windows::Foundation::Rect Bounds(const FrameworkElement& element) const {
    return element.TransformToVisual(root_).TransformBounds(
        {0, 0, static_cast<float>(element.ActualWidth()),
         static_cast<float>(element.ActualHeight())});
  }
  static bool Contains(Windows::Foundation::Rect rect,
                       Windows::Foundation::Point point) {
    return rect.Width > 0 && rect.Height > 0 && point.X >= rect.X &&
           point.Y >= rect.Y && point.X < rect.X + rect.Width &&
           point.Y < rect.Y + rect.Height;
  }

  void BindColumnDrag(Column& column) {
    auto& sidebar = *column.sidebar;
    for (size_t index = 0; index < sidebar.last_.size(); ++index) {
      const auto& row = sidebar.last_[index];
      auto& control = sidebar.controls_[index];
      const auto bind = [&](const std::string& id, const Button& button,
                            const FrameworkElement& source) {
        if (!button || !source || !row.ticket)
          return;
        const auto key =
            id + ":" +
            std::to_string(reinterpret_cast<uintptr_t>(get_abi(button)));
        const auto old = column.drag_buttons.find(key);
        if (old != column.drag_buttons.end() && old->second.get() == button)
          return;
        column.drag_buttons[key] = make_weak(button);
        button.AddHandler(
            UIElement::PointerPressedEvent(),
            box_value(Input::PointerEventHandler(
                [this, life = std::weak_ptr<int>(lifetime_), space = column.id,
                 id, source = make_weak(source)](const auto& sender,
                                                 const auto& args) {
                  if (life.expired())
                    return;
                  suppressed_space_.clear();
                  suppressed_row_.clear();
                  const auto pointer = args.Pointer();
                  if (drag_ ||
                      pointer.PointerDeviceType() !=
                          Microsoft::UI::Input::PointerDeviceType::Mouse ||
                      args.KeyModifiers() !=
                          Windows::System::VirtualKeyModifiers::None ||
                      !args.GetCurrentPoint(root_)
                           .Properties()
                           .IsLeftButtonPressed())
                    return;
                  const auto column = entries_.find(space);
                  if (column == entries_.end() || column->second->locked)
                    return;
                  const auto row = FindRow(*column->second, id);
                  if (!row ||
                      !Allowed(*row, SpacesManagerAction::kCheckMoveTab))
                    return;
                  const auto button = sender.template as<Button>();
                  const auto current = source.get();
                  if (!current || (!SidebarSpaces::HasDragPointerCapture(
                                       button, pointer.PointerId()) &&
                                   !button.CapturePointer(pointer)))
                    return;
                  drag_ = Drag{space,
                               id,
                               row->ticket,
                               ++request_serial_,
                               pointer.PointerId(),
                               args.GetCurrentPoint(root_).Position(),
                               make_weak(button),
                               source};
                })),
            true);
      };
      if (row.kind == SidebarRowKind::kSplit) {
        control.root.ContextFlyout(RowMenu(column.id, row.id, control.root));
        for (size_t pane = 0; pane < row.panes.size(); ++pane)
          bind(row.id, control.pane_buttons[pane], control.root);
      } else if (sidebar.Draggable(row)) {
        bind(row.id, control.button, control.root);
        bind(row.id, control.pin_return, control.root);
      }
    }
  }

  const Row* FindRow(const Column& column, std::string_view id) const {
    const auto exact = std::ranges::find(column.rows, id, &Row::id);
    if (exact != column.rows.end())
      return &*exact;
    for (const auto& row : column.rows)
      for (const auto& pane : row.panes)
        if (pane.id == id)
          return &row;
    return nullptr;
  }

  void QueueUnreleasedDragCancellation() {
    if (!drag_ || finishing_drag_)
      return;
    const auto serial = drag_->serial;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto cancel = [this, serial, life] {
      if (!life.expired() && drag_ && !finishing_drag_ &&
          drag_->serial == serial)
        FinishDrag(false);
    };
    if (!root_.DispatcherQueue().TryEnqueue(cancel))
      cancel();
  }

  void BindDragEvents() {
    drag_layer_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        drag_layer_, Automation::Peers::AccessibilityView::Raw);
    root_.Children().Append(drag_layer_);
    drop_outline_.IsHitTestVisible(false);
    drop_outline_.CornerRadius(Radius(12));
    drop_outline_.BorderThickness({2, 2, 2, 2});
    drop_outline_.BorderBrush(style_.drop_border());
    drop_outline_.Background(style_.drop_fill());
    drop_outline_.Visibility(Visibility::Collapsed);
    drag_layer_.Children().Append(drop_outline_);
    const auto life = std::weak_ptr<int>(lifetime_);
    root_.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(Input::PointerEventHandler([this, life](auto&&,
                                                          const auto& args) {
          if (life.expired() || !drag_ ||
              drag_->pointer != args.Pointer().PointerId())
            return;
          if (!args.GetCurrentPoint(root_).Properties().IsLeftButtonPressed()) {
            QueueUnreleasedDragCancellation();
            return;
          }
          MoveDrag(args.GetCurrentPoint(root_).Position());
          if (drag_ && drag_->started)
            args.Handled(true);
        })),
        true);
    root_.AddHandler(
        UIElement::PointerReleasedEvent(),
        box_value(
            Input::PointerEventHandler([this, life](auto&&, const auto& args) {
              if (!life.expired() && drag_ &&
                  drag_->pointer == args.Pointer().PointerId()) {
                const auto point = args.GetCurrentPoint(root_);
                if (point.Properties().IsLeftButtonPressed())
                  return;
                const auto serial = drag_->serial;
                const bool started = drag_->started;
                if (started) {
                  args.Handled(true);
                  MoveDrag(point.Position());
                }
                if (!life.expired() && drag_ && drag_->serial == serial)
                  FinishDrag(started);
              }
            })),
        true);
    root_.AddHandler(UIElement::PointerCanceledEvent(),
                     box_value(Input::PointerEventHandler(
                         [this, life](auto&&, const auto& args) {
                           if (!life.expired() && drag_ &&
                               drag_->pointer == args.Pointer().PointerId())
                             FinishDrag(false);
                         })),
                     true);
    root_.AddHandler(UIElement::PointerCaptureLostEvent(),
                     box_value(Input::PointerEventHandler(
                         [this, life](auto&&, const auto& args) {
                           if (!life.expired() && drag_ && !finishing_drag_ &&
                               drag_->pointer == args.Pointer().PointerId())
                             QueueUnreleasedDragCancellation();
                         })),
                     true);
  }

  std::optional<Drop> ResolveDrop(Windows::Foundation::Point point) const {
    if (!Contains(Bounds(scroll_), point))
      return {};
    if (!drag_ || !Contains({0, 0, static_cast<float>(root_.ActualWidth()),
                             static_cast<float>(root_.ActualHeight())},
                            point))
      return {};
    // Only the layout-reserving placeholder holds a target through its reflow.
    if (drop_ && preview_space_ == drop_->space && drop_placeholder_.Parent() &&
        Contains(Bounds(drop_placeholder_), point))
      return drop_;
    for (const auto& id : ordered_) {
      const auto& column = *entries_.at(id);
      auto& sidebar = *column.sidebar;
      if (column.locked || !Contains(Bounds(column.root), point))
        continue;
      const auto essential = Bounds(sidebar.essentials_);
      if (Contains(essential, point)) {
        std::vector<std::string> ids;
        for (const auto& row : column.rows)
          if (row.kind == SidebarRowKind::kEssential && row.id != drag_->row)
            ids.push_back(row.id);
        if (ids.size() >= 12)
          return {};
        const size_t count =
            std::min(size_t{4}, std::max(size_t{1}, ids.size() + 1));
        const float width = (essential.Width - 8 * (count - 1)) / count;
        const size_t slot = std::min(
            ids.size(),
            static_cast<size_t>(std::max(0.0f, point.Y - essential.Y) / 60) *
                    count +
                std::min(count - 1, static_cast<size_t>(
                                        std::max(0.0f, point.X - essential.X) /
                                        (width + 8))));
        return Drop{
            id,
            "",
            slot < ids.size() ? ids[slot] : "",
            SpacesManagerPlacement::kEssentials,
            {essential.X + static_cast<float>(slot % count) * (width + 8),
             essential.Y + static_cast<float>(slot / count) * 60, width, 52}};
      }
      const auto viewport = Bounds(sidebar.scroll_);
      if (!Contains(viewport, point))
        return {};
      float divider = viewport.Y;
      if (sidebar.pins_end_) {
        const auto pins = Bounds(sidebar.pins_end_);
        divider = std::clamp(
            pins.Y + pins.Height + static_cast<float>(sidebar.rows_.Spacing()),
            viewport.Y, viewport.Y + viewport.Height);
      }
      for (size_t index = 0; index < sidebar.last_.size(); ++index) {
        const auto& row = sidebar.last_[index];
        const auto& controls = sidebar.controls_[index];
        const auto element =
            controls.root          ? controls.root.as<FrameworkElement>()
            : controls.drop_target ? controls.drop_target
                                   : controls.button.as<FrameworkElement>();
        if (!element || row.kind == SidebarRowKind::kSpace ||
            row.kind == SidebarRowKind::kEssential ||
            row.kind == SidebarRowKind::kSidebar)
          continue;
        auto bounds = Bounds(element);
        if (row.kind == SidebarRowKind::kDivider) {
          divider = bounds.Y + bounds.Height;
          continue;
        }
        const auto kind = row.kind;
        const bool header = kind == SidebarRowKind::kFolder;
        const bool child = kind == SidebarRowKind::kFolderTab;
        const bool last_child = child && (index + 1 == sidebar.last_.size() ||
                                          sidebar.last_[index + 1].kind !=
                                              SidebarRowKind::kFolderTab);
        const float bottom = bounds.Y + bounds.Height;
        const float edge = std::min(7.0f, bounds.Height / 4);
        // The outer boundary follows the last visible child. The inner
        // halves of a child order siblings without detaching the pin.
        const bool below = last_child && point.Y >= bottom - edge &&
                           point.Y < bottom + sidebar.rows_.Spacing() &&
                           point.X >= bounds.X &&
                           point.X < bounds.X + bounds.Width;
        if (!below && !Contains(bounds, point))
          continue;
        const bool after = point.Y >= bounds.Y + bounds.Height / 2;
        const float line = (after ? bottom : bounds.Y) - 1;
        if (header || below || kind == SidebarRowKind::kPin) {
          if (header) {
            const bool children =
                index + 1 < sidebar.last_.size() &&
                sidebar.last_[index + 1].kind == SidebarRowKind::kFolderTab;
            if (point.Y >= bounds.Y + edge &&
                (children || point.Y <= bottom - edge))
              return Drop{id, row.id, row.id, SpacesManagerPlacement::kFolder,
                          bounds};
          } else if (!below) {
            if (row.id == drag_->row)
              return {};
            if (!drag_->split && point.Y > bounds.Y + edge &&
                point.Y < bottom - edge)
              return Drop{id,     "",  row.id, SpacesManagerPlacement::kPins,
                          bounds, true};
          }
          // A root anchor can be either a loose pin or a folder. Skip
          // displayed children and the retained drag source.
          std::string anchor;
          for (size_t i = index + (after ? 1 : 0); i < sidebar.last_.size();
               ++i) {
            const auto& next = sidebar.last_[i];
            if ((next.kind == SidebarRowKind::kFolder ||
                 next.kind == SidebarRowKind::kPin) &&
                next.id != drag_->row) {
              anchor = next.id;
              break;
            }
          }
          if (below) {
            size_t parent = index;
            while (parent &&
                   sidebar.last_[parent].kind == SidebarRowKind::kFolderTab)
              --parent;
            if (sidebar.last_[parent].kind != SidebarRowKind::kFolder)
              return {};
            const auto& button = sidebar.controls_[parent].button;
            if (!button)
              return {};
            bounds = Bounds(button);
          }
          return Drop{id,
                      "",
                      anchor,
                      SpacesManagerPlacement::kPins,
                      {bounds.X, line, bounds.Width, 2}};
        }
        if (row.id == drag_->row)
          return {};
        std::string folder;
        if (child) {
          const auto member = FindRow(column, row.id);
          if (!member || member->folder.empty())
            return {};
          folder = member->folder;
        }
        std::string before = row.id;
        if (after) {
          before.clear();
          for (size_t next = index + 1; next < sidebar.last_.size(); ++next) {
            const auto& candidate = sidebar.last_[next];
            if (child && candidate.kind != SidebarRowKind::kFolderTab)
              break;
            if (candidate.kind == kind && candidate.id != drag_->row) {
              before = candidate.id;
              break;
            }
          }
        }
        return Drop{id,
                    folder,
                    before,
                    child ? SpacesManagerPlacement::kFolder
                          : SpacesManagerPlacement::kTabs,
                    {bounds.X, line, bounds.Width, 2}};
      }
      if (sidebar.pins_end_ && Contains(Bounds(sidebar.pins_end_), point))
        return Drop{id, "", "", SpacesManagerPlacement::kPins,
                    Bounds(sidebar.pins_end_)};
      divider = std::clamp(divider, viewport.Y, viewport.Y + viewport.Height);
      const bool pins = point.Y < divider;
      const float start = pins ? viewport.Y : divider;
      const float end = pins ? divider : viewport.Y + viewport.Height;
      return Drop{
          id,
          "",
          "",
          pins ? SpacesManagerPlacement::kPins : SpacesManagerPlacement::kTabs,
          {viewport.X, start, viewport.Width, std::max(0.0f, end - start)}};
    }
    return {};
  }

  bool DispatchDrop(const Drop& drop, SpacesManagerAction action) {
    if (!drag_ || !bound())
      return false;
    SpacesManagerRequest request{};
    request.ticket = drag_->ticket;
    request.request = ++request_serial_;
    request.action = action;
    request.source_space = drag_->space.c_str();
    request.row = drag_->row.c_str();
    request.destination_space = drop.space.c_str();
    request.folder = drop.folder.c_str();
    request.anchor = drop.anchor.c_str();
    request.placement = drop.placement;
    const auto scope = std::make_shared<uint64_t>(request.request);
    dispatch_scope_ = scope;
    return action_(context_, request);
  }

  ScrollEdge DragScrollEdge(Windows::Foundation::Point point) const {
    const auto clip = Bounds(scroll_);
    if (!Contains(clip, point))
      return {};
    // Prefer crossing Spaces at a corner. Only scroll the list under the
    // pointer when the outer strip cannot travel in that direction.
    const auto edge = [&](const ScrollViewer& view, auto bounds,
                          bool horizontal) {
      const double step =
          SidebarSpaces::DragScrollStep(point, bounds, horizontal);
      const double offset =
          horizontal ? view.HorizontalOffset() : view.VerticalOffset();
      const double limit =
          horizontal ? view.ScrollableWidth() : view.ScrollableHeight();
      const double delta = std::clamp(offset + step, 0.0, limit) - offset;
      return ScrollEdge{view, horizontal, delta};
    };
    const auto outer = edge(scroll_, clip, true);
    if (outer.step)
      return outer;
    for (const auto& id : ordered_) {
      const auto& column = *entries_.at(id);
      if (column.locked || !Contains(Bounds(column.root), point))
        continue;
      const auto& list = column.sidebar->scroll_;
      return edge(list, Bounds(list), false);
    }
    return {};
  }

  void StopDragScroll() {
    if (drag_->timer) {
      drag_->timer.Stop();
      drag_->timer = nullptr;
    }
    drag_->edge = {};
  }

  void UpdateDragScroll(Windows::Foundation::Point point) {
    const auto edge = DragScrollEdge(point);
    drag_->point = point;
    if (drag_->timer && edge.step && edge.view == drag_->edge.view &&
        (edge.step < 0) == (drag_->edge.step < 0))
      return;
    StopDragScroll();
    if (!edge.step)
      return;
    drag_->edge = edge;
    drag_->timer = root_.DispatcherQueue().CreateTimer();
    drag_->timer.Interval(std::chrono::milliseconds(200));
    drag_->timer.Tick([this, life = std::weak_ptr<int>(lifetime_),
                       serial = drag_->serial](const auto& timer, auto&&) {
      if (life.expired() || !drag_ || finishing_drag_ ||
          drag_->serial != serial || timer != drag_->timer)
        return;
      const auto column = entries_.find(drag_->space);
      const auto row = column == entries_.end() || column->second->locked
                           ? nullptr
                           : FindRow(*column->second, drag_->row);
      if (!bound() || GetForegroundWindow() != owner_ || !root_.IsLoaded() ||
          root_.Visibility() != Visibility::Visible || busy_ || dialog_ ||
          (editor_ && editor_->presented()) || !row ||
          row->ticket != drag_->ticket ||
          !Allowed(*row, SpacesManagerAction::kCheckMoveTab) ||
          !SidebarSpaces::HasDragPointerCapture(drag_->button.get(),
                                                drag_->pointer)) {
        FinishDrag(false);
        return;
      }
      const auto point = drag_->point;
      const auto next = DragScrollEdge(point);
      if (!next.step || next.view != drag_->edge.view ||
          (next.step < 0) != (drag_->edge.step < 0)) {
        StopDragScroll();
        MoveDrag(point);
        return;
      }
      // A placeholder changes the list extent and belongs to the old offset.
      // Re-hit-test on movement, at the limit, and on release.
      if (drop_) {
        drop_.reset();
        RestoreDropLayout();
        drop_outline_.Visibility(Visibility::Collapsed);
      }
      timer.Interval(std::chrono::milliseconds(24));
      const bool changed =
          next.horizontal
              ? next.view.ChangeView(next.view.HorizontalOffset() + next.step,
                                     nullptr, nullptr, true)
              : next.view.ChangeView(nullptr,
                                     next.view.VerticalOffset() + next.step,
                                     nullptr, true);
      if (!changed && !life.expired() && drag_ && drag_->timer == timer)
        StopDragScroll();
    });
    drag_->timer.Start();
  }

  void MoveDrag(Windows::Foundation::Point point) {
    if (!drag_)
      return;
    const auto source_column = entries_.find(drag_->space);
    const auto source = drag_->source.get();
    if (source_column == entries_.end() || !source) {
      FinishDrag(false);
      return;
    }
    if (!drag_->started &&
        std::hypot(point.X - drag_->origin.X, point.Y - drag_->origin.Y) < 5)
      return;
    if (!drag_->started) {
      const auto& rows = source_column->second->sidebar->last_;
      const auto row =
          std::ranges::find(rows, drag_->row, &SidebarSpaces::Row::id);
      if (row == rows.end()) {
        FinishDrag(false);
        return;
      }
      if (row->kind == SidebarRowKind::kSplit) {
        SidebarSpaces::RowControls controls;
        drag_->face = SidebarSpaces::DragFace{};
        drag_->face->root =
            source_column->second->sidebar->SplitRow(*row, controls, false);
        drag_->split = true;
      } else {
        drag_->face = source_column->second->sidebar->DragVisual(
            *row, row->kind == SidebarRowKind::kEssential);
      }
      source.Opacity(0.35);
      drag_->started = true;
      drag_layer_.Children().Append(drag_->face->root);
    }
    drop_ = ResolveDrop(point);
    if (drop_ && drag_->split &&
        (drop_->space != drag_->space ||
         drop_->placement != SpacesManagerPlacement::kTabs))
      drop_.reset();
    if (drop_) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto serial = drag_->serial;
      const bool allowed =
          DispatchDrop(*drop_, SpacesManagerAction::kCheckMoveTab);
      if (life.expired() || !drag_ || drag_->serial != serial)
        return;
      if (!allowed)
        drop_.reset();
    }
    PreviewDrop();
    drop_outline_.Visibility(drop_ ? Visibility::Visible
                                   : Visibility::Collapsed);
    if (drop_) {
      drop_outline_.Width(drop_->bounds.Width);
      drop_outline_.Height(drop_->bounds.Height);
      Canvas::SetLeft(drop_outline_, drop_->bounds.X);
      Canvas::SetTop(drop_outline_, drop_->bounds.Y);
    }
    const bool tile =
        drop_ && drop_->placement == SpacesManagerPlacement::kEssentials;
    auto& face = *drag_->face;
    if (!drag_->split)
      SidebarSpaces::PresentDragFace(face, tile, SidebarAnimationsEnabled());
    face.root.Width(tile ? drop_->bounds.Width : 252);
    face.root.Height(tile ? 52 : 37);
    face.root.CornerRadius(Radius(11));
    if (!drag_->split) {
      face.icon.Width(tile ? 24 : 16);
      face.icon.Height(tile ? 24 : 16);
      face.icon_offset.X(tile ? (face.root.Width() - 44) / 2 : 0);
    }
    Canvas::SetLeft(face.root, point.X - 20);
    Canvas::SetTop(face.root, point.Y - (tile ? 26 : 18.5));
    UpdateDragScroll(point);
  }

  void RestoreDropLayout() {
    if (const auto parent = drop_placeholder_.Parent().try_as<Panel>()) {
      uint32_t index;
      if (parent.Children().IndexOf(drop_placeholder_, index))
        parent.Children().RemoveAt(index);
    }
    const auto target = entries_.find(preview_space_);
    if (target != entries_.end()) {
      auto& sidebar = *target->second->sidebar;
      const size_t count = std::ranges::count(
          sidebar.last_, SidebarRowKind::kEssential, &SidebarSpaces::Row::kind);
      const size_t columns = std::clamp(count, size_t{1}, size_t{4});
      while (sidebar.essentials_.ColumnDefinitions().Size() > columns)
        sidebar.essentials_.ColumnDefinitions().RemoveAtEnd();
      while (sidebar.essentials_.ColumnDefinitions().Size() < columns)
        sidebar.essentials_.ColumnDefinitions().Append(ColumnDefinition());
      const size_t row_count =
          std::max(size_t{1}, (count + columns - 1) / columns);
      while (sidebar.essentials_.RowDefinitions().Size() > row_count)
        sidebar.essentials_.RowDefinitions().RemoveAtEnd();
      for (const auto& row : sidebar.essentials_.RowDefinitions())
        row.Height(count ? GridLength{52, GridUnitType::Pixel}
                         : GridLength{1, GridUnitType::Auto});
      size_t essential = 0;
      for (size_t index = 0; index < sidebar.last_.size(); ++index) {
        if (sidebar.last_[index].kind != SidebarRowKind::kEssential)
          continue;
        const auto root = sidebar.controls_[index].root;
        Grid::SetColumn(root, static_cast<int>(essential % columns));
        Grid::SetRow(root, static_cast<int>(essential++ / columns));
      }
      sidebar.essentials_group_.Height(NAN);
      if (sidebar.empty_essentials_)
        sidebar.empty_essentials_.Opacity(1);
    }
    preview_space_.clear();
    preview_anchor_.clear();
  }

  void PreviewDrop() {
    if (!drag_ || !drop_) {
      RestoreDropLayout();
      return;
    }
    // Group and order can use the same pin as anchor. A previous
    // insertion placeholder must not survive a switch to the area cue.
    if (drop_->group || drop_->placement == SpacesManagerPlacement::kFolder) {
      RestoreDropLayout();
      return;
    }
    if (preview_space_ == drop_->space && preview_anchor_ == drop_->anchor &&
        preview_placement_ == drop_->placement)
      return;
    RestoreDropLayout();
    const auto target = entries_.find(drop_->space);
    if (target == entries_.end())
      return;
    preview_space_ = drop_->space;
    preview_anchor_ = drop_->anchor;
    preview_placement_ = drop_->placement;
    auto& sidebar = *target->second->sidebar;
    if (drop_->placement == SpacesManagerPlacement::kEssentials) {
      const auto source =
          std::ranges::find(sidebar.last_, drag_->row, &SidebarSpaces::Row::id);
      if (source != sidebar.last_.end() &&
          source->kind == SidebarRowKind::kEssential)
        return;
      std::vector<std::string> ids;
      for (const auto& row : sidebar.last_)
        if (row.kind == SidebarRowKind::kEssential)
          ids.push_back(row.id);
      const auto insertion = drop_->anchor.empty()
                                 ? ids.end()
                                 : std::ranges::find(ids, drop_->anchor);
      ids.insert(insertion, drag_->row);
      const size_t columns = std::clamp(ids.size(), size_t{1}, size_t{4});
      while (sidebar.essentials_.ColumnDefinitions().Size() < columns)
        sidebar.essentials_.ColumnDefinitions().Append(ColumnDefinition());
      const size_t row_count = (ids.size() + columns - 1) / columns;
      while (sidebar.essentials_.RowDefinitions().Size() < row_count)
        sidebar.essentials_.RowDefinitions().Append(RowDefinition());
      for (const auto& row : sidebar.essentials_.RowDefinitions())
        row.Height({52, GridUnitType::Pixel});
      for (size_t index = 0; index < sidebar.last_.size(); ++index) {
        const auto& row = sidebar.last_[index];
        if (row.kind != SidebarRowKind::kEssential)
          continue;
        const auto position = std::ranges::find(ids, row.id) - ids.begin();
        Grid::SetColumn(sidebar.controls_[index].root,
                        static_cast<int>(position % columns));
        Grid::SetRow(sidebar.controls_[index].root,
                     static_cast<int>(position / columns));
      }
      sidebar.essentials_group_.Height(row_count * 60 - 8);
      if (sidebar.empty_essentials_)
        sidebar.empty_essentials_.Opacity(0);
      return;
    }
    const auto source =
        std::ranges::find(sidebar.last_, drag_->row, &SidebarSpaces::Row::id);
    if (source != sidebar.last_.end()) {
      const bool source_pin = source->kind == SidebarRowKind::kPin ||
                              source->kind == SidebarRowKind::kFolderTab;
      if (source_pin == (drop_->placement == SpacesManagerPlacement::kPins) &&
          source->kind != SidebarRowKind::kEssential)
        return;
    }
    drop_placeholder_.Height(37);
    uint32_t insertion = sidebar.rows_.Children().Size();
    if (!drop_->anchor.empty()) {
      const auto row = std::ranges::find(sidebar.last_, drop_->anchor,
                                         &SidebarSpaces::Row::id);
      if (row != sidebar.last_.end()) {
        const auto& control = sidebar.controls_[row - sidebar.last_.begin()];
        const auto element = control.root ? control.root.as<UIElement>()
                                          : control.button.as<UIElement>();
        sidebar.rows_.Children().IndexOf(element, insertion);
      }
    } else if (drop_->placement == SpacesManagerPlacement::kPins) {
      for (size_t index = 0; index < sidebar.last_.size(); ++index) {
        if (sidebar.last_[index].kind == SidebarRowKind::kDivider) {
          sidebar.rows_.Children().IndexOf(sidebar.controls_[index].root,
                                           insertion);
          break;
        }
      }
    }
    sidebar.rows_.Children().InsertAt(insertion, drop_placeholder_);
    sidebar.rows_.UpdateLayout();
    drop_->bounds = Bounds(drop_placeholder_);
  }

  void FinishDrag(bool commit) {
    if (!drag_ || finishing_drag_)
      return;
    finishing_drag_ = true;
    StopDragScroll();
    const auto gesture = std::move(*drag_);
    RestoreDropLayout();
    const auto destination = commit ? drop_ : std::nullopt;
    const auto callback = action_;
    const auto context = context_;
    const auto request_serial = ++request_serial_;
    if (const auto source = gesture.source.get())
      source.Opacity(1);
    if (gesture.started) {
      suppressed_space_ = gesture.space;
      suppressed_row_ = gesture.row;
    }
    drag_.reset();
    drop_.reset();
    drag_layer_.Children().Clear();
    drag_layer_.Children().Append(drop_outline_);
    drop_outline_.Visibility(Visibility::Collapsed);
    if (const auto button = gesture.button.get())
      button.ReleasePointerCaptures();
    finishing_drag_ = false;
    if (lifetime_)
      root_.DispatcherQueue().TryEnqueue(
          [this, life = std::weak_ptr<int>(lifetime_), space = gesture.space,
           row = gesture.row] {
            if (!life.expired() && suppressed_space_ == space &&
                suppressed_row_ == row) {
              suppressed_space_.clear();
              suppressed_row_.clear();
            }
          });
    // Native may synchronously publish or ask for a cross-profile unload.
    // Everything after this call belongs to the captured request, not this UI.
    if (destination && destination->group) {
      GroupForm(gesture.space, gesture.row, gesture.ticket, destination->space,
                destination->anchor);
      return;
    }
    if (destination && callback && context) {
      SpacesManagerRequest request{};
      request.ticket = gesture.ticket;
      request.request = request_serial;
      request.action = SpacesManagerAction::kMoveTab;
      request.source_space = gesture.space.c_str();
      request.row = gesture.row.c_str();
      request.destination_space = destination->space.c_str();
      request.folder = destination->folder.c_str();
      request.anchor = destination->anchor.c_str();
      request.placement = destination->placement;
      const auto scope = std::make_shared<uint64_t>(request.request);
      dispatch_scope_ = scope;
      callback(context, request);
    }
  }

  void GroupForm(const std::string& space,
                 const std::string& row,
                 uint64_t ticket,
                 const std::string& destination,
                 const std::string& anchor) {
    if (dialog_)
      return;
    form_space_ = space;
    TextBox name;
    Name(name, L"Folder name");
    name.PlaceholderText(L"Folder name");
    form_valid_ = [this, space, name] {
      const auto text = name.Text();
      return Send(space, SpacesManagerAction::kValidateName, {}, {},
                  {text.c_str(), text.size()});
    };
    name.TextChanged([this, life = std::weak_ptr<int>(lifetime_),
                      body = make_weak(name)](auto&&, auto&&) {
      if (!life.expired() && form_body_.get() == body.get())
        RefreshFormValidity();
    });
    ShowForm(L"New Folder", name, L"Create",
             [this, space, row, ticket, destination, anchor, name] {
               const auto current = entries_.find(space);
               if (current == entries_.end())
                 return false;
               const auto source = FindRow(*current->second, row);
               const auto text = name.Text();
               if (!source || source->ticket != ticket ||
                   !Send(space, SpacesManagerAction::kValidateName, {}, {},
                         {text.c_str(), text.size()}))
                 return false;
               SpacesManagerRequest request{};
               request.ticket = ticket;
               request.request = ++request_serial_;
               active_request_ = request.request;
               request.action = SpacesManagerAction::kGroupTabs;
               request.source_space = space.c_str();
               request.row = row.c_str();
               request.destination_space = destination.c_str();
               request.folder = "";
               request.anchor = anchor.c_str();
               request.placement = SpacesManagerPlacement::kPins;
               request.text = text.c_str();
               request.text_count = text.size();
               return action_(context_, request);
             });
  }

  void ResetFormState() {
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto request = std::exchange(active_request_, 0);
    const auto space = std::exchange(form_space_, {});
    const auto found = entries_.find(space);
    const auto ticket = found == entries_.end() ? 0 : found->second->ticket;
    const auto owner = owner_;
    const auto callback = action_;
    const auto context = context_;
    const auto secrets = std::exchange(form_secrets_, {});
    const auto controls = std::exchange(form_control_state_, {});
    form_valid_ = {};
    form_auth_fields_ = {};
    form_body_ = {};
    form_method_ = {};
    storage_install_ = {};
    storage_notice_ = {};
    form_result_busy_ = false;
    submitting_form_ = false;
    form_inputs_blocked_ = false;
    for (const auto& secret : secrets)
      secret.Password(L"");
    for (const auto& [weak, enabled] : controls)
      if (const auto control = weak.get())
        control.IsEnabled(enabled);
    if (!request || !ticket || life.expired() || owner_ != owner ||
        action_ != callback || context_ != context || !bound())
      return;
    SpacesManagerRequest cancel{};
    cancel.ticket = ticket;
    cancel.request = request;
    cancel.action = SpacesManagerAction::kCancelRequest;
    cancel.source_space = space.c_str();
    cancel.row = cancel.destination_space = cancel.folder = cancel.anchor = "";
    callback(context, cancel);
  }

  void RestoreFormInput() {
    for (const auto& [weak, enabled] : form_control_state_)
      if (const auto control = weak.get())
        control.IsEnabled(enabled);
    form_control_state_.clear();
    form_inputs_blocked_ = false;
  }

  void RefreshFormInputState() {
    const bool pending = busy_ || form_result_busy_;
    if (!pending && form_inputs_blocked_) {
      RestoreFormInput();
    } else if (pending && !form_inputs_blocked_) {
      const auto body = form_body_.get();
      if (body) {
        const auto collect = [&](auto&& self,
                                 const DependencyObject& node) -> void {
          if (const auto control = node.try_as<Control>()) {
            form_control_state_.emplace_back(make_weak(control),
                                             control.IsEnabled());
          }
          for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
               ++index)
            self(self, VisualTreeHelper::GetChild(node, index));
        };
        collect(collect, body);
        for (const auto& [weak, enabled] : form_control_state_)
          if (const auto control = weak.get())
            control.IsEnabled(false);
        form_inputs_blocked_ = true;
      }
    }
    RefreshFormValidity();
  }

  void RefreshFormValidity() {
    if (dialog_)
      dialog_.IsPrimaryButtonEnabled(!busy_ && !form_result_busy_ &&
                                     (!form_valid_ || form_valid_()));
  }

  void BuildLockedSurface() {
    locked_root_.Visibility(Visibility::Collapsed);
    Name(locked_root_, L"Locked private Space");
    locked_root_.Background(style_.clear());
    lock_body_.Spacing(14);
    lock_body_.MaxWidth(376);
    lock_body_.Padding({28, 28, 28, 28});
    lock_body_.HorizontalAlignment(HorizontalAlignment::Center);
    lock_body_.VerticalAlignment(VerticalAlignment::Center);
    auto icon = NamedGlyph(L"lock.fill", 30);
    icon.Foreground(style_.secondary());
    lock_body_.Children().Append(icon);
    lock_title_.FontSize(20);
    lock_title_.FontWeight(Windows::UI::Text::FontWeight{600});
    lock_title_.TextAlignment(TextAlignment::Center);
    lock_body_.Children().Append(lock_title_);
    auto explanation = Caption(L"This private Space is locked.");
    explanation.TextAlignment(TextAlignment::Center);
    lock_body_.Children().Append(explanation);
    Name(lock_secret_, L"Password or passcode");
    lock_secret_.PlaceholderText(L"Password or passcode");
    const auto life = std::weak_ptr<int>(lifetime_);
    Name(lock_password_, L"Use Aven password instead");
    lock_password_.Content(box_value(L"Use Aven password instead"));
    const auto changed = [this, life](auto&&, auto&&) {
      if (!life.expired())
        UpdateLockedSurface();
    };
    lock_password_.Checked(changed);
    lock_password_.Unchecked(changed);
    lock_body_.Children().Append(lock_password_);
    lock_secret_.Loaded([this, life](auto&&, auto&&) {
      if (!life.expired())
        UpdateLockedSurface();
    });
    lock_secret_.PasswordChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        RefreshLockedValidity();
    });
    lock_secret_.KeyDown([this, life](auto&&,
                                      const Input::KeyRoutedEventArgs& args) {
      if (!life.expired() && args.Key() == Windows::System::VirtualKey::Enter) {
        UnlockSelected();
        args.Handled(true);
      }
    });
    lock_body_.Children().Append(lock_secret_);
    Automation::AutomationProperties::SetLiveSetting(
        lock_error_, Automation::Peers::AutomationLiveSetting::Off);
    lock_error_.FontSize(12);
    lock_error_.Foreground(style_.secondary());
    lock_error_.TextWrapping(TextWrapping::Wrap);
    lock_body_.Children().Append(lock_error_);
    lock_unlock_ = style_.MakeButton(L"Unlock Space");
    lock_unlock_.Content(box_value(L"Unlock Space"));
    lock_unlock_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        UnlockSelected();
    });
    lock_body_.Children().Append(lock_unlock_);
    lock_cancel_ = style_.MakeButton(L"Cancel Authentication");
    lock_cancel_.Content(box_value(L"Cancel"));
    lock_cancel_.Visibility(Visibility::Collapsed);
    lock_cancel_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        CancelLockRequest();
    });
    lock_body_.Children().Append(lock_cancel_);
    locked_root_.Children().Append(lock_body_);
    locked_root_.Unloaded([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        CancelLockRequest();
        lock_secret_.Password(L"");
      }
    });
  }

  void CancelLockRequest() {
    const auto request = std::exchange(lock_request_, 0);
    const auto found = entries_.find(lock_space_);
    if (request && bound() && found != entries_.end()) {
      SpacesManagerRequest cancel{};
      cancel.ticket = found->second->ticket;
      cancel.request = request;
      cancel.action = SpacesManagerAction::kCancelRequest;
      cancel.source_space = lock_space_.c_str();
      cancel.row = cancel.destination_space = cancel.folder = cancel.anchor =
          "";
      action_(context_, cancel);
    }
    lock_result_busy_ = false;
    lock_secret_.Password(L"");
    RefreshLockedValidity();
  }

  void UnlockSelected() {
    const auto found = entries_.find(lock_space_);
    if (found == entries_.end() || lock_request_ || !found->second->locked)
      return;
    if (!StorageReady(lock_space_)) {
      ProtectionForm(lock_space_, true);
      return;
    }
    if (!found->second->authentication.known) {
      Send(lock_space_, SpacesManagerAction::kReadAuthentication);
      return;
    }
    const auto credential = AuthenticationCredential(
        *found->second,
        lock_password_.IsChecked() && lock_password_.IsChecked().Value());
    if (!CanAuthenticate(*found->second, credential, lock_secret_))
      return;
    lock_result_busy_ = true;
    auto secret = lock_secret_.Password();
    lock_secret_.Password(L"");
    submitting_lock_ = true;
    const bool accepted =
        Send(lock_space_, SpacesManagerAction::kUnlockSpace, {}, {},
             {secret.c_str(), secret.size()}, {}, found->second->method, 0,
             credential, found->second->authentication.mode);
    submitting_lock_ = false;
    secret.clear();
    if (!accepted) {
      lock_request_ = 0;
      lock_result_busy_ = false;
      RefreshLockedValidity();
      SetStatus(lock_error_,
                hstring(error_.empty()
                            ? L"The Space was not unlocked. Please try again."
                            : error_));
    }
  }

  void RefreshLockedValidity() {
    const auto found = entries_.find(lock_space_);
    if (found == entries_.end())
      return;
    const bool pending =
        lock_result_busy_ || (busy_ && pending_space_ == lock_space_);
    const bool sealing = found->second->capabilities & kSpacesStorageSealing;
    const bool setup = !StorageReady(lock_space_);
    const auto& options = found->second->authentication;
    const auto credential = AuthenticationCredential(
        *found->second,
        lock_password_.IsChecked() && lock_password_.IsChecked().Value());
    const auto retry = AuthenticationRetrySeconds(*found->second, credential);
    lock_secret_.IsEnabled(!pending && !sealing);
    lock_password_.IsEnabled(!pending && !sealing);
    lock_unlock_.IsEnabled(
        !pending && !sealing &&
        (setup || (!options.known && !options.recovery_required) ||
         CanAuthenticate(*found->second, credential, lock_secret_)));
    lock_unlock_.Content(box_value(sealing          ? L"Sealing…"
                                   : pending        ? L"Authenticating…"
                                   : setup          ? L"Set Up and Unlock…"
                                   : !options.known ? L"Check Authentication…"
                                   : credential == 2
                                       ? L"Unlock with Windows Hello"
                                       : L"Unlock Space"));
    if (retry && !pending && !sealing)
      lock_unlock_.Content(
          box_value(hstring(L"Try again in " + std::to_wstring(retry) + L"s")));
    lock_cancel_.Visibility(pending ? Visibility::Visible
                                    : Visibility::Collapsed);
  }

  void UpdateLockedSurface() {
    const auto selected = std::ranges::find_if(entries_, [](const auto& entry) {
      return entry.second->selected && entry.second->locked;
    });
    const std::string id = selected == entries_.end() ? "" : selected->first;
    if (id != lock_space_) {
      CancelLockRequest();
      lock_space_ = id;
      lock_password_.IsChecked(
          box_value(false).as<Windows::Foundation::IReference<bool>>());
      lock_auto_started_ = false;
      lock_storage_sealing_ = false;
      SetStatus(lock_error_, L"");
      lock_hint_error_.clear();
    }
    locked_root_.Visibility(id.empty() ? Visibility::Collapsed
                                       : Visibility::Visible);
    if (id.empty())
      return;
    const auto& column = *selected->second;
    lock_title_.Text(column.name);
    const auto& options = column.authentication;
    if (!options.known && options.error && *options.error) {
      lock_hint_error_ = options.error;
      SetStatus(lock_error_, hstring(lock_hint_error_));
    } else if (options.known && !lock_hint_error_.empty()) {
      if (lock_error_.Text() == lock_hint_error_)
        SetStatus(lock_error_, L"");
      lock_hint_error_.clear();
    }
    const auto credential = AuthenticationCredential(
        column,
        lock_password_.IsChecked() && lock_password_.IsChecked().Value());
    lock_password_.Visibility(
        options.known && options.presence_enabled && options.password_enabled &&
                !options.fallback_required && supports_device_auth_
            ? Visibility::Visible
            : Visibility::Collapsed);
    lock_secret_.Visibility(options.known && credential == 1 &&
                                    options.password_enabled
                                ? Visibility::Visible
                                : Visibility::Collapsed);
    if (lock_secret_.Visibility() != Visibility::Visible &&
        !lock_secret_.Password().empty())
      lock_secret_.Password(L"");
    RefreshLockedValidity();
    constexpr auto sealing_message =
        L"Sealing… Waiting for private storage to close.";
    const bool sealing = column.capabilities & kSpacesStorageSealing;
    if (sealing && !lock_storage_sealing_)
      SetStatus(lock_error_, sealing_message);
    else if (!sealing && lock_error_.Text() == sealing_message)
      SetStatus(lock_error_, L"");
    lock_storage_sealing_ = sealing;
    if (!lock_auto_started_) {
      locked_root_.DispatcherQueue().TryEnqueue(
          [this, life = std::weak_ptr<int>(lifetime_), id] {
            if (life.expired() || lock_space_ != id || lock_auto_started_ ||
                locked_root_.Visibility() != Visibility::Visible ||
                GetForegroundWindow() != owner_)
              return;
            if (CanRestoreLockedSpaceFocus())
              FocusLockedSpace();
          });
    }
  }

  const SidebarStyle& style_;
  HWND owner_ = nullptr;
  void* context_ = nullptr;
  SpacesManagerCallback action_ = nullptr;
  SpacesManagerCommitStyle save_ = nullptr;
  std::function<void(const SpaceStyleDisplay&)> preview_;
  std::function<void()> manage_spaces_;
  std::function<void()> editor_layout_;
  Grid root_, locked_root_;
  StackPanel lock_body_;
  TextBlock lock_title_, lock_error_;
  PasswordBox lock_secret_;
  CheckBox lock_password_;
  weak_ref<Button> storage_install_;
  weak_ref<TextBlock> storage_notice_;
  Button lock_unlock_{nullptr}, lock_cancel_{nullptr};
  std::string lock_space_;
  std::wstring lock_hint_error_;
  uint64_t lock_request_ = 0;
  bool lock_auto_started_ = false, submitting_lock_ = false;
  ScrollViewer scroll_;
  StackPanel columns_;
  Grid create_column_;
  Button create_{nullptr};
  ContentDialog dialog_{nullptr};
  double form_width_ = 350;
  TextBlock form_error_;
  std::vector<PasswordBox> form_secrets_;
  uint64_t request_serial_ = 0, active_request_ = 0, form_generation_ = 0;
  bool submitting_form_ = false;
  std::weak_ptr<uint64_t> dispatch_scope_;
  bool chosen_menu_scope_ = false;
  std::function<bool()> form_valid_;
  std::function<void()> form_auth_fields_;
  weak_ref<ComboBox> form_method_;
  weak_ref<FrameworkElement> form_body_;
  std::vector<std::pair<weak_ref<Control>, bool>> form_control_state_;
  bool form_result_busy_ = false, lock_result_busy_ = false,
       form_inputs_blocked_ = false;
  bool lock_storage_sealing_ = false;
  std::string form_space_;
  weak_ref<Button> sidebar_editor_anchor_;
  Windows::UI::Color editor_surface_ =
      Windows::UI::ViewManagement::UISettings().GetColorValue(
          Windows::UI::ViewManagement::UIColorType::Background);
  double editor_sidebar_ = 0;
  bool editor_left_ = true;
  integrations::Query integrations_;
  std::shared_ptr<integrations::SpaceVPNSettings> vpn_;
  std::unique_ptr<integrations::Panel> live_settings_;
  ElementTheme editor_theme_ = ElementTheme::Default;
  SpaceEditor::FirstIconLength first_icon_length_;
  std::unique_ptr<SpaceEditor> editor_;
  std::map<std::string, std::unique_ptr<Column>> entries_;
  std::vector<std::string> ordered_;
  std::vector<Profile> profiles_;
  std::vector<std::string> owned_target_ids_;
  bool menus_visible_ = false;
  bool busy_ = false;
  bool supports_device_auth_ = false, supports_hardware_auth_ = false;
  Microsoft::UI::Dispatching::DispatcherQueueTimer authentication_retry_timer_{
      nullptr};
  std::string pending_space_;
  std::wstring error_, status_;
  Canvas drag_layer_;
  Border drop_outline_;
  Grid drop_placeholder_;
  std::string preview_space_, preview_anchor_;
  SpacesManagerPlacement preview_placement_ =
      SpacesManagerPlacement::kUnchanged;
  std::optional<Drag> drag_;
  std::optional<Drop> drop_;
  bool finishing_drag_ = false;
  std::string suppressed_space_, suppressed_row_;
  std::shared_ptr<int> menu_binding_ = std::make_shared<int>(0);
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPACES_MANAGER_H_
