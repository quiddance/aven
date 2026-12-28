#ifndef AVEN_WINDOWS_WINUI_SPACES_MANAGER_H_
#define AVEN_WINDOWS_WINUI_SPACES_MANAGER_H_

#include <map>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Windows.Data.Json.h>

#include "AvenPrompt.h"
#include "../chromium/spaces_manager_bridge.h"
#include "../chromium/space_protection_routes.h"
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
    const auto reposition = [this, life = std::weak_ptr<int>(lifetime_)](
                                auto&&, auto&&) {
      if (!life.expired())
        ResizeFolderPreviews();
    };
    scroll_.ViewChanged(reposition);
    root_.Loaded([this, life = std::weak_ptr<int>(lifetime_), reposition](
                     auto&&, auto&&) {
      if (life.expired())
        return;
      if (const auto xaml = root_.XamlRoot())
        folder_resize_ = xaml.Changed(auto_revoke, reposition);
      ResizeFolderPreviews();
    });
    root_.Unloaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (life.expired())
            return;
          folder_resize_.revoke();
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

  Grid Root() const { return root_; }
  Grid LockedRoot() const { return locked_root_; }
  bool CanRestoreLockedSpaceFocus() const {
    const auto root = locked_root_.XamlRoot();
    if (!root || locked_root_.Visibility() != Visibility::Visible)
      return false;
    const auto focused = Input::FocusManager::GetFocusedElement(root);
    return !focused ||
           Within(focused.try_as<DependencyObject>(), lock_secret_) ||
           Within(focused.try_as<DependencyObject>(), lock_unlock_) ||
           (lock_cancel_.Visibility() != Visibility::Visible &&
            Within(focused.try_as<DependencyObject>(), lock_cancel_));
  }
  void FocusLockedSpace() {
    const auto selected = entries_.find(lock_space_);
    if (selected == entries_.end() || !selected->second->authentication.known)
      return;
    const Control target =
        lock_secret_.Visibility() == Visibility::Visible
            ? lock_secret_.as<Control>()
        : !lock_unlock_.IsEnabled() &&
                lock_password_.Visibility() == Visibility::Visible
            ? lock_password_.as<Control>()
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
      lock_focus_set_ = true;
  }
  void DismissForms() {
    CancelGroupFocus();
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto dialog = dialog_;
    const auto generation = form_generation_;
    // Dismiss even idle columns. They may still have a delayed hover open.
    const auto ids = ordered_;
    for (const auto& id : ids) {
      const auto found = entries_.find(id);
      if (found != entries_.end())
        found->second->sidebar->FolderDismiss();
      if (life.expired() || generation != form_generation_ || dialog != dialog_)
        return;
    }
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
  void Layout(double width, double height) {
    ResizeFolderPreviews();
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
  void EditSidebarSpace(const SidebarSpaces& sidebar,
                        const Button& anchor,
                        SpaceEditor::Entry entry,
                        bool hidden_sidebar) {
    // A hidden sidebar disables its entire subtree until the editor opens.
    // EditSpace still checks the selected Space, permission and live ticket.
    if (!bound() || busy_ || drag_ || dialog_ || !anchor ||
        anchor != sidebar.SpaceEditorAnchor() || !anchor.IsLoaded() ||
        (!hidden_sidebar && !anchor.IsEnabled()) || !anchor.XamlRoot() ||
        anchor.Visibility() != Visibility::Visible ||
        GetForegroundWindow() != owner_ || !IsWindowEnabled(owner_))
      return;
    const auto id = sidebar.SelectedSpaceID();
    if (id.empty() || id != SelectedSpace())
      return;
    // Like a menu selection, a shortcut can originate outside the manager.
    // Limit that permission to this synchronous, ticketed edit request.
    DispatchMenuChoice([&] { EditSpace(id, anchor, entry); });
  }
  void NewSpace(const std::string& space) {
    CreateForm(SpacesManagerAction::kCreateSpace, space);
  }
  void AppendTabActions(const MenuFlyout& menu,
                        const FrameworkElement& source,
                        const std::string& id,
                        std::optional<size_t> pane,
                        const std::string& column = {},
                        std::function<bool()> sidebar_current = {}) {
    // Keep the action controls stable while the menu is attached to a
    // reusable sidebar button. Each opening supplies a new ticketed handler.
    using Action = SpacesManagerAction;
    auto invoke = std::make_shared<std::function<void(Action)>>();
    const auto command = [&](const wchar_t* label, Action action) {
      return MenuItem(label, true, [invoke, action] {
        const auto callback = *invoke;
        if (callback)
          callback(action);
      });
    };
    const auto copy = command(L"Copy Link", Action::kCopyLink);
    const auto share = command(L"Share…", Action::kShare);
    const auto icon = command(L"Change Icon…", Action::kChangeTabIcon);
    const auto mute = command(L"Mute", Action::kToggleMute);
    const auto reset =
        command(L"Reset to Original URL", Action::kReturnPinnedURL);
    MenuFlyoutSubItem pinned;
    pinned.Text(L"Edit Pinned Page");
    const auto replace =
        command(L"Replace Pinned URL with Current", Action::kReplacePinnedURL);
    pinned.Items().Append(replace);
    pinned.Items().Append(command(L"Edit…", Action::kEditPinnedURL));
    for (const auto& item : {copy, share, icon, mute, reset})
      menu.Items().Append(item);
    menu.Items().Append(pinned);
    MenuFlyoutItem shared;
    shared.Text(L"Shared Essential · Uses this Space’s profile");
    shared.IsEnabled(false);
    shared.Visibility(Visibility::Collapsed);
    menu.Items().Append(shared);
    MenuFlyoutSubItem profiles;
    profiles.Text(L"Website Profile");
    profiles.Visibility(Visibility::Collapsed);
    menu.Items().Append(profiles);
    MenuFlyoutSubItem move;
    move.Text(L"Move to");
    move.Visibility(Visibility::Collapsed);
    menu.Items().Append(move);
    struct Choice {
      uint64_t opening = 0;
      std::function<void()> commit;
    };
    const auto choice = std::make_shared<Choice>();
    if (column.empty()) {
      // Publishing a sidebar change while its menu covers the page hides the
      // renderer. Wait for dismissal, even when removing a rule won't reload.
      menu.Closed([choice, queue = source.DispatcherQueue()](auto&&, auto&&) {
        if (auto commit = std::exchange(choice->commit, {})) {
          queue.TryEnqueue([choice, opening = choice->opening, commit] {
            if (choice->opening == opening)
              commit();
          });
        }
      });
    }
    // Sidebar buttons survive navigation and split reordering. Resolve the
    // pane's real tab ID on opening, then require its exact revision on click.
    menu.Opening([this, life = std::weak_ptr<int>(lifetime_),
                  anchor = make_weak(source), flyout = make_weak(menu),
                  profiles, move, id, pane, column, choice, invoke, copy, share,
                  icon, mute, reset, pinned, replace, shared,
                  sidebar_current](auto&&, auto&&) {
      ++choice->opening;
      *invoke = {};
      for (const auto& item : {copy, share, icon, mute, reset})
        item.Visibility(Visibility::Collapsed);
      pinned.Visibility(Visibility::Collapsed);
      shared.Visibility(Visibility::Collapsed);
      choice->commit = {};
      profiles.Visibility(Visibility::Collapsed);
      profiles.Items().Clear();
      move.Visibility(Visibility::Collapsed);
      move.Items().Clear();
      if (life.expired() || !bound() || busy_ || dialog_)
        return;
      const auto space = column.empty() ? SelectedSpace() : column;
      const auto entry = entries_.find(space);
      if (entry == entries_.end() || entry->second->locked)
        return;
      const auto& rows = entry->second->rows;
      auto row = std::ranges::find(rows, id, &Row::id);
      if (pane && row != rows.end()) {
        if (*pane >= row->panes.size())
          return;
        row = std::ranges::find(rows, row->panes[*pane].id, &Row::id);
      }
      if (row == rows.end())
        return;
      if (row->capabilities & kSpacesSharedEssential)
        shared.Visibility(Visibility::Visible);
      const auto choices = entry->second->profiles;
      const auto checked = row->website_profile;
      const bool can_set_profile =
          !entry->second->protected_space &&
          Allowed(*row, SpacesManagerAction::kSetWebsiteProfile);
      const auto choose = [this, life, anchor, flyout, space, choice,
                           sidebar = column.empty(), sidebar_current,
                           binding = std::weak_ptr<int>(menu_binding_),
                           target = row->id, ticket = row->ticket,
                           opening = choice->opening](
                              SpacesManagerAction action,
                              const std::string& destination) {
        const auto menu = flyout.get();
        const auto source = anchor.get();
        if (life.expired() || binding.expired() || !bound() || busy_ ||
            dialog_ || !menu || !source || source.ContextFlyout() != menu ||
            opening != choice->opening)
          return;
        const auto send = [this, space, target, action, destination, ticket,
                           sidebar] {
          if (action == Action::kEditPinnedURL ||
              action == Action::kChangeTabIcon) {
            const auto column = entries_.find(space);
            if (column == entries_.end() || column->second->locked)
              return;
            const auto& rows = column->second->rows;
            const auto row = std::ranges::find(rows, target, &Row::id);
            if (row == rows.end() || row->ticket != ticket ||
                !Allowed(*row, action))
              return;
            if (action == Action::kChangeTabIcon)
              IconForm(space, target, false, sidebar);
            else
              TextForm(space, target, action, L"Edit Pinned Page", sidebar);
            return;
          }
          if (action == SpacesManagerAction::kMoveTab && destination.empty()) {
            CreateForm(SpacesManagerAction::kCreateSpace, space, target,
                       ticket);
            return;
          }
          Send(space, action, target, destination, {}, {},
               SpacesManagerProtectionMethod::kNone, ticket);
        };
        if (!sidebar) {
          MenuChoice(menu, source, send);
          return;
        }
        if (!MenuCurrent(menu, source))
          return;
        choice->commit = [this, life, binding, anchor, flyout, space,
                          sidebar_current, send] {
          const auto source = anchor.get();
          const auto menu = flyout.get();
          if (life.expired() || binding.expired() || !bound() || busy_ ||
              dialog_ || !menu || menu.IsOpen() || !source ||
              !source.IsLoaded() ||
              source.Visibility() != Visibility::Visible ||
              source.ContextFlyout() != menu || SelectedSpace() != space ||
              !sidebar_current || !sidebar_current())
            return;
          DispatchMenuChoice(send);
        };
        // UI Automation can toggle an item without dismissing the flyout.
        // Retire this verified menu so Closed can dispatch the choice once.
        menu.Hide();
      };
      // Manager sends the actual pane ID (including the anchor pane).
      // Only a bare sidebar split wrapper lacks an individual target.
      if (pane || !column.empty() || row->kind != SidebarRowKind::kSplit) {
        *invoke = [choose](Action action) { choose(action, {}); };
        if (Allowed(*row, Action::kCopyLink))
          copy.Visibility(Visibility::Visible);
        if (Allowed(*row, Action::kShare))
          share.Visibility(Visibility::Visible);
        if (Allowed(*row, Action::kChangeTabIcon))
          icon.Visibility(Visibility::Visible);
        if (Allowed(*row, Action::kToggleMute)) {
          mute.Text(row->muted ? L"Unmute" : L"Mute");
          mute.Visibility(Visibility::Visible);
        }
        if (row->kind == SidebarRowKind::kEssential) {
          reset.IsEnabled(Allowed(*row, Action::kReturnPinnedURL));
          reset.Visibility(Visibility::Visible);
        }
        if (Allowed(*row, Action::kEditPinnedURL)) {
          replace.IsEnabled(Allowed(*row, Action::kReplacePinnedURL));
          pinned.Visibility(Visibility::Visible);
        }
      }
      if (Allowed(*row, SpacesManagerAction::kMoveTab)) {
        const auto source_id = row->id;
        const auto ticket = row->ticket;
        const auto targets = ordered_;
        for (const auto& target : targets) {
          const auto name = entries_.at(target)->name;
          if (space == target) {
            ToggleMenuFlyoutItem current;
            current.Text(name);
            current.IsChecked(true);
            current.IsEnabled(false);
            move.Items().Append(current);
            continue;
          }
          // The visible split wrapper does not carry the underlying pane's
          // placement or profile binding. Ask Core about the actual tab.
          bool accepts = false;
          if (!entries_.at(target)->locked) {
            DispatchMenuChoice([&] {
              accepts = Send(space, SpacesManagerAction::kCheckMoveTab,
                             source_id, target, {}, {},
                             SpacesManagerProtectionMethod::kNone, ticket);
            });
            if (life.expired() || targets != ordered_)
              return;
          }
          move.Items().Append(MenuItem(name.c_str(), accepts, [choose, target] {
            choose(SpacesManagerAction::kMoveTab, target);
          }));
        }
        move.Items().Append(MenuFlyoutSeparator());
        move.Items().Append(MenuItem(L"New Space…", true, [choose] {
          choose(SpacesManagerAction::kMoveTab, {});
        }));
        move.Visibility(Visibility::Visible);
      }
      if (!can_set_profile)
        return;
      const auto add = [&](const std::wstring& name,
                           const std::string& profile) {
        ToggleMenuFlyoutItem item;
        item.Text(name);
        item.IsChecked(checked == profile);
        item.Click([choose, profile](auto&&, auto&&) {
          choose(SpacesManagerAction::kSetWebsiteProfile, profile);
        });
        profiles.Items().Append(item);
      };
      add(L"No Website Rule", "");
      for (const auto& profile : choices)
        add(profile.name, profile.id);
      profiles.Visibility(Visibility::Visible);
    });
  }
  bool CancelDrag() {
    if (finishing_drag_)
      return false;
    if (!drag_) {
      for (const auto& [id, column] : entries_) {
        if (!column->locked && column->folder_bound &&
            column->sidebar->CancelBranchPress())
          return true;
      }
      return false;
    }
    FinishDrag(false);
    return true;
  }

  const FolderPreview* FolderEditor() const {
    for (const auto& [id, column] : entries_) {
      if (!column->locked && column->folder_bound)
        if (const auto editor = column->sidebar->FolderEditor())
          return editor;
    }
    return nullptr;
  }

  bool InlineTabRenameActive() const {
    for (const auto& [id, column] : entries_)
      if (!column->locked && column->sidebar->InlineTabRenameActive())
        return true;
    return false;
  }

  bool EditorComposing() const {
    if (form_composing_ || (editor_ && editor_->composing()))
      return true;
    for (const auto& [id, column] : entries_)
      if (!column->locked && column->folder_bound &&
          column->sidebar->FolderComposing())
        return true;
    return false;
  }

  bool DismissModal() {
    if (CancelDrag())
      return true;
    if (PickerOpen())
      return true;
    if (dialog_) {
      if (!form_composing_)
        DismissForms();
      return true;
    }
    if (editor_ && editor_->presented()) {
      if (!editor_->composing())
        editor_->Close();
      return true;
    }
    for (const auto& [id, column] : entries_)
      if (!column->locked && column->folder_bound &&
          column->sidebar->DismissFolderPreview())
        return true;
    return false;
  }

  bool HandleLockEscape() {
    if (locked_root_.Visibility() != Visibility::Visible)
      return false;
    const bool pending = lock_request_ || lock_result_busy_ ||
                         (busy_ && pending_space_ == lock_space_);
    if (pending || entering_password_) {
      CancelLockRequest();
      lock_focus_set_ = false;
      UpdateLockedSurface();
      return true;
    }
    return false;
  }

  bool CanInvoke(uint64_t request) const {
    if (!bound() || !owner_ || !IsWindowVisible(owner_) ||
        !IsWindowEnabled(owner_))
      return false;
    // A final, synchronous save may run after the owner loses activation.
    // Only allow the editor's own retained draft, never a menu or dialog.
    if (!request && editor_ && editor_->committing_ && editor_->dirty_ &&
        editor_->SavedSpaceMatches(editor_->draft_.id))
      return true;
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

  void RepositionSpaceEditor() {
    if (editor_)
      editor_->Reposition();
  }
  bool FinishSpaceEdit() { return !editor_ || editor_->Finish(false); }
  bool SpaceAutosavePresented() const {
    return editor_ && editor_->autosave() && editor_->presented();
  }
  void DeactivateSpaceEditor() {
    if (editor_)
      editor_->Deactivate();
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
    const bool changed = editor_surface_ != surface || editor_theme_ != theme ||
                         editor_contrast_ != style_.high_contrast();
    editor_contrast_ = style_.high_contrast();
    editor_surface_ = surface;
    editor_theme_ = theme;
    if (editor_)
      editor_->ApplyTheme(surface, theme);
    if (changed) {
      RefreshBrushes();
    } else if (editor_ && editor_->presented()) {
      // Auto and transparency can change without changing a forced active
      // palette. Refresh only the card that owns the local sample.
      const auto found = entries_.find(editor_->draft_.id);
      if (found != entries_.end() && found->second->sample)
        PaintColumn(*found->second);
    }
  }


  void SetFirstIconLength(const SpaceEditor::FirstIconLength& length) {
    first_icon_length_ = length;
    if (editor_)
      editor_->SetFirstIconLength(length);
  }

  bool SidebarEditorPresented() const {
    return editor_ && editor_->presented() && sidebar_editor_anchor_.get();
  }

  bool OwnsSpaceEditorPopup(const UIElement& child) const {
    return editor_ && editor_->presented() && editor_->Floating() &&
           editor_->popup_.IsOpen() &&
           (child == editor_->panel_ ||
            editor_->icon_picker_->OwnsEmojiPopup(child));
  }
  bool PickerOpen() const {
    return (editor_ && editor_->PickerOpen()) ||
           (dialog_ && form_picker_open_ && form_picker_open_());
  }
  bool ModalPresented() const {
    return dialog_ || (editor_ && editor_->presented());
  }
  bool InlineEditorPresented() const {
    return editor_ && editor_->presented() && !editor_->Floating();
  }
  bool bound() const { return owner_ && context_ && action_; }
  bool HasEligiblePrivateProfile() const { return !profiles_.empty(); }
  bool PreviewingSpace(std::string_view id) const {
    if (!editor_ || !editor_->presented() || !editor_->dirty_ ||
        editor_->draft_.id != id)
      return false;
    const auto found = entries_.find(editor_->draft_.id);
    return found != entries_.end() && CanPreviewEditor(*found->second);
  }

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
  bool CanSwipeBack() const {
    return !dialog_ && !drag_ && !busy_ && (!editor_ || !editor_->presented());
  }

  bool CanPreview(const std::string& id) const {
    const auto found = entries_.find(id);
    return bound() && !busy_ && found != entries_.end() &&
           !found->second->locked && !found->second->selected &&
           found->second->sidebar &&
           found->second->sidebar->SelectedSpaceID() == id;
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
    if (!CanPreview(id))
      return nullptr;
    return column.sidebar->BuildSpaceSnapshot(source);
  }

  std::vector<std::string> LockedSpaces() const {
    std::vector<std::string> result;
    for (const auto& [id, column] : entries_)
      if (column->locked)
        result.push_back(id);
    return result;
  }

  void BindIntegrations(integrations::Query query) {
    integration_binding_ = std::make_shared<int>(0);
    integrations_ = std::move(query);
    const auto life = std::weak_ptr<int>(lifetime_);
    RetireInvalidLiveMenu();
    if (!life.expired() && integration_current_)
      DismissForms();
  }

  void Bind(HWND owner,
            void* context,
            SpacesManagerCallback action,
            SpacesManagerCommitStyle save,
            std::function<void()> layout = {},
            const Grid& editor_host = nullptr) {
    Clear();
    owner_ = owner;
    context_ = context;
    action_ = action;
    save_ = save;
    editor_layout_ = std::move(layout);
    editor_host_ = editor_host ? editor_host : root_;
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
            if (found == entries_.end())
              return;
            PaintColumn(*found->second);
            if (CanPreviewEditor(*found->second) && preview_)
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
      editor_host_.Children().Append(editor_->Root());
    }
  }

  void Clear() {
    menu_binding_ = std::make_shared<int>(0);
    pending_pin_reset_.reset();
    const bool live_at_entry = static_cast<bool>(lifetime_);
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto dialog = dialog_;
    const auto generation = form_generation_;
    RetireInvalidLiveMenu();
    if (live_at_entry && life.expired())
      return;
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
      if (editor_host_.Children().IndexOf(editor_->Root(), index))
        editor_host_.Children().RemoveAt(index);
    }
    if (dialog_)
      dialog_.Hide();
    dialog_ = nullptr;
    columns_.Children().Clear();
    columns_.Children().Append(create_column_);
    entries_.clear();
    ordered_.clear();
    pending_order_.reset();
    CancelGroupFocus();
    profiles_.clear();
  }

  bool Update(std::span<const SpacesManagerColumn> columns,
              std::span<const SpacesManagerProfile> profiles,
              const SpacesManagerProtectionState& protection,
              const SpacesManagerResult& result,
              const wchar_t* status) {
    if (!lifetime_ || !bound())
      return false;
    if (dialog_ && row_form_ && !RowFormCurrent(*row_form_, columns)) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto generation = form_generation_;
      const auto dialog = dialog_;
      const auto body = form_body_.get();
      // Row edits are synchronous. There is no authentication request to
      // cancel. Invalidate the callbacks before hiding or clearing controls.
      active_request_ = 0;
      ResetFormState();
      if (body) {
        body.Visibility(Visibility::Collapsed);
        if (const auto input = body.try_as<TextBox>())
          input.Text(L"");
      }
      if (life.expired() || !bound() || generation != form_generation_)
        return false;
      if (dialog_ == dialog)
        dialog.Hide();
      if (life.expired() || !bound() || generation != form_generation_)
        return false;
    }
    // Native publication checks the editor's base before issuing a new
    // ticket. Retire stale drafts before replacing the application quit base,
    // including a hidden draft retained for retry after a failed save.
    if (editor_ && editor_->saved_ &&
        (editor_->presented() || editor_->dirty_)) {
      const auto& id = editor_->saved_->id;
      const auto previous = entries_.find(id);
      const auto current = std::ranges::find_if(
          columns, [&](const auto& item) { return item.id && id == item.id; });
      if (previous == entries_.end() || current == columns.end() ||
          !EditorCurrent(*previous->second, *current)) {
        const auto life = std::weak_ptr<int>(lifetime_);
        const bool reset_preview = editor_->presented() && editor_->dirty_ &&
                                   previous != entries_.end() &&
                                   previous->second->selected;
        editor_->StopTimer();
        editor_->dirty_ = false;
        editor_->save_failed_ = false;
        editor_->saved_.reset();
        editor_->Hide(false);
        if (reset_preview && !life.expired() && bound() && preview_) {
          // A publication can arrive before or after the active-style event.
          // Repaint from its current selection, never from the retired draft.
          const auto selected = std::ranges::find_if(
              columns, [](const auto& item) { return item.selected; });
          if (selected != columns.end() && !selected->locked &&
              selected->style.id && selected->id &&
              std::string_view(selected->id) == selected->style.id) {
            preview_(selected->style);
          } else {
            SpaceStyleDisplay fallback{"", L"", L"", L""};
            fallback.effective_opacity = appearance::kDefaultBackgroundOpacity;
            preview_(fallback);
          }
        }
        if (life.expired() || !bound())
          return false;
      }
    }
    // A ticket change invalidates the entire drag, including folders that
    // were under the pointer before another window changed the destination.
    if (drag_ && (protection.busy || !DragSnapshotCurrent(columns))) {
      const auto life = std::weak_ptr<int>(lifetime_);
      FinishDrag(false);
      if (life.expired() || !bound())
        return false;
    }
    bool reset_unlock = false;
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
      if (value.capabilities & kSpacesResetUnlock)
        reset_unlock = true;
      column.capabilities = value.capabilities & ~kSpacesResetUnlock;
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
      Automation::AutomationProperties::SetPositionInSet(
          column.root, static_cast<int32_t>(order.size() + 1));
      Automation::AutomationProperties::SetSizeOfSet(
          column.root, static_cast<int32_t>(columns.size()));
      Name(column.edit, hstring(L"Edit " + column.name));
      column.edit.IsEnabled(Allowed(column, SpacesManagerAction::kEditSpace));
      column.left.IsEnabled(!column.locked && value.can_move_left);
      column.right.IsEnabled(!column.locked && value.can_move_right);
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
    const auto updated_binding = std::weak_ptr<int>(menu_binding_);
    RetireInvalidLiveMenu();
    if (updated_binding.expired())
      return false;
    ResizeFolderPreviews();
    for (const auto& id : ordered_) {
      auto& column = *entries_.at(id);
      column.header.ContextFlyout(SpaceMenu(id));
      column.more.ContextFlyout(SpaceMenu(id, column.more));
      PublishRows(column);
    }
    for (const auto& id : ordered_)
      BindColumnDrag(*entries_.at(id));
    for (const auto& value : columns) {
      const auto found = value.id ? entries_.find(value.id) : entries_.end();
      if (found != entries_.end() && !found->second->locked)
        found->second->sidebar->SetFavicons(
            {value.favicons, value.favicon_count});
    }
    create_.IsEnabled(!busy_ && !ordered_.empty());
    RefreshBrushes();
    RefreshStorageFields();
    if (reset_unlock && !form_secrets_.empty()) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto generation = form_generation_;
      ClearFormSecrets();
      if (life.expired() || !bound() || generation != form_generation_)
        return false;
      // System lock drops a pending native proof without a completion.
      // Keep a matching result, including a durable creation, authoritative.
      if (active_request_ && form_result_busy_ && !result.request &&
          !result.busy) {
        active_request_ = 0;
        form_result_busy_ = false;
        SetStatus(form_error_,
                  L"Windows interrupted this request. Check the "
                  L"Space before trying again.");
      }
    }
    // A terminal refusal may have disabled the originating control while
    // Windows held focus. Reuse the foreground and ticket guards, never
    // dispatching an automatic retry.
    const bool refused = !result.busy && !result.succeeded && result.request;
    if (refused && result.request == lock_request_)
      lock_focus_set_ = false;
    const auto retry_field = refused && result.request == active_request_ &&
                                     form_result_busy_ && !form_secrets_.empty()
                                 ? form_secrets_.front()
                                 : PasswordBox{nullptr};
    UpdateLockedSurface(reset_unlock);
    if (lock_request_ && result.request == lock_request_ &&
        !lock_storage_sealing_) {
      SetStatus(lock_error_, result.message ? result.message : L"");
      lock_result_busy_ = result.busy;
      RefreshLockedValidity();
      if (!result.busy)
        lock_request_ = 0;
    }
    if (active_request_ && result.request == active_request_) {
      form_result_busy_ = result.busy;
      // A refused submission is editable again only after checking its
      // source against this publication.
      if (!result.busy &&
          (result.succeeded || guarded_form_ticket_ || !form_secrets_.empty()))
        active_request_ = 0;
      const auto message = result.message ? result.message : L"";
      const bool checking = result.busy && !*message &&
                            !pending_space_.empty() && !form_secrets_.empty();
      SetStatus(form_error_, checking
                                 ? L"Checking Space protection… Keep Aven open."
                                 : message);
      if (!result.busy && result.succeeded && dialog_) {
        guarded_form_ticket_ = 0;
        dialog_.Hide();
      }
    }
    if (dialog_ && (guarded_form_ticket_ || integration_current_) &&
        !active_request_) {
      const auto current = entries_.find(form_space_);
      if (current == entries_.end() ||
          (integration_current_ ? !integration_current_()
                                : !RefreshFormTicket(*current->second))) {
        const auto life = std::weak_ptr<int>(lifetime_);
        const auto dialog = dialog_;
        ResetFormState();
        if (life.expired() || !bound())
          return false;
        if (dialog_ == dialog)
          dialog.Hide();
        if (life.expired() || !bound())
          return false;
      }
    }
    RefreshFormInputState();
    if (form_auth_fields_)
      form_auth_fields_();
    if (retry_field)
      QueuePasswordFocus(retry_field, retry_field);
    RefreshAuthenticationRetry();
    RefreshStorageFields();
    if (pending_pin_reset_ && pending_pin_reset_->request == result.request) {
      try {
        UpdatePinReset(result);
      } catch (const hresult_error&) {
        // A retiring focus or automation peer cannot reject publication.
      }
    } else {
      CompleteGroup(result);
      CompleteColumnMove(result);
    }
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Profile {
    std::string id;
    std::wstring name, icon;

    bool operator==(const Profile&) const = default;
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
    std::unique_ptr<BrowserBackground> sample;
    ContentControl icon;
    TextBlock title, profile;
    Button edit{nullptr}, left{nullptr}, right{nullptr}, more{nullptr};
    std::unique_ptr<SidebarSpaces> sidebar;
    std::map<std::string, weak_ref<Button>> drag_buttons;
  };

  struct PendingPinReset {
    uint64_t request;
    std::string id;
    std::weak_ptr<int> column;
    weak_ref<Button> anchor;
    std::function<bool()> current;
    bool announced = false;
  };

  void ResetPins(const std::string& id,
                 uint64_t ticket,
                 const weak_ref<Button>& anchor,
                 const std::function<bool()>& current) {
    const auto found = entries_.find(id);
    if (pending_pin_reset_ || busy_ || drag_ || dialog_ ||
        found == entries_.end() || found->second->ticket != ticket ||
        found->second->locked ||
        !Allowed(*found->second, SpacesManagerAction::kResetSpacePins))
      return;
    // The initial busy publication can arrive inside Send. Capture the
    // invoking control first, without retaining a closing menu or column.
    const auto request = request_serial_ + 1;
    const auto life = std::weak_ptr<int>(lifetime_);
    PendingPinReset reset{request, id, found->second->menu_lifetime, anchor,
                          current};
    if (!PinResetAnchor(reset))
      return;
    pending_pin_reset_ = std::move(reset);
    if (!Send(id, SpacesManagerAction::kResetSpacePins, {}, {}, {}, {},
              SpacesManagerProtectionMethod::kNone, ticket) &&
        !life.expired() && pending_pin_reset_ &&
        pending_pin_reset_->request == request)
      pending_pin_reset_.reset();
  }

  Button PinResetAnchor(const PendingPinReset& reset) const {
    const auto found = entries_.find(reset.id);
    const auto button = reset.anchor.get();
    if (!bound() || drag_ || dialog_ || (editor_ && editor_->presented()) ||
        found == entries_.end() || found->second->locked ||
        reset.column.lock() != found->second->menu_lifetime ||
        (reset.current && !reset.current()) || !button || !button.IsLoaded() ||
        !button.IsEnabled() || !button.XamlRoot() || !VisibleInTree(button) ||
        GetForegroundWindow() != owner_ || !IsWindowEnabled(owner_) ||
        !IsWindowVisible(owner_) || IsIconic(owner_) || GetCapture())
      return nullptr;
    return button;
  }

  void UpdatePinReset(const SpacesManagerResult& result) {
    if (result.busy) {
      if (std::exchange(pending_pin_reset_->announced, true))
        return;
      if (const auto button = PinResetAnchor(*pending_pin_reset_)) {
        const auto& column = *entries_.at(pending_pin_reset_->id);
        const hstring message(L"Waiting to reset pinned tabs in “" +
                              column.name + L"”.");
        auto peer = Automation::Peers::FrameworkElementAutomationPeer::
            CreatePeerForElement(button);
        if (peer)
          peer.RaiseNotificationEvent(
              Automation::Peers::AutomationNotificationKind::Other,
              Automation::Peers::AutomationNotificationProcessing::
                  CurrentThenMostRecent,
              message, L"Aven.ResetSpacePins");
      }
      return;
    }
    // Native presents and announces the terminal toast, including refusal.
    // Return keyboard focus to the original control on either outcome.
    const auto reset = std::exchange(pending_pin_reset_, std::nullopt);
    const auto button = PinResetAnchor(*reset);
    if (!button || busy_ || request_serial_ != reset->request)
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto island = button.XamlRoot().ContentIsland();
    if (!island)
      return;
    const auto focus =
        Microsoft::UI::Input::InputFocusController::GetForIsland(island);
    if (focus && focus.TrySetFocus() && !life.expired() &&
        request_serial_ == reset->request && PinResetAnchor(*reset) == button)
      button.Focus(FocusState::Programmatic);
  }

  struct ColumnMove {
    std::string id;
    uint64_t request;
    size_t index;
    bool left, focused;
  };

  void MoveColumn(const std::string& id, bool left) {
    const auto pos = std::ranges::find(ordered_, id);
    if (pos == ordered_.end() || busy_ || drag_ || dialog_)
      return;
    const auto& column = *entries_.at(id);
    const auto button = left ? column.left : column.right;
    if (!button.IsEnabled())
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto request = request_serial_ + 1;
    pending_order_ =
        ColumnMove{id, request, static_cast<size_t>(pos - ordered_.begin()),
                   left, FocusWithin(button)};
    if (!Send(id, left ? SpacesManagerAction::kMoveSpaceLeft
                       : SpacesManagerAction::kMoveSpaceRight) &&
        !life.expired() && pending_order_ && pending_order_->request == request)
      pending_order_.reset();
  }

  void CompleteColumnMove(const SpacesManagerResult& result) {
    if (!pending_order_ || result.request != pending_order_->request ||
        result.busy)
      return;
    const auto move = std::exchange(pending_order_, std::nullopt);
    const auto pos = std::ranges::find(ordered_, move->id);
    if (!result.succeeded || pos == ordered_.end() || !bound() || dialog_ ||
        (editor_ && editor_->presented()) || GetForegroundWindow() != owner_ ||
        !root_.IsLoaded() || root_.Visibility() != Visibility::Visible)
      return;
    const auto index = static_cast<size_t>(pos - ordered_.begin());
    if (index == move->index)
      return;
    const auto& column = *entries_.at(move->id);
    auto button = move->left ? column.left : column.right;
    if (!button.IsEnabled())
      button = move->left ? column.right : column.left;
    const hstring message(column.name + L", Space " +
                          std::to_wstring(index + 1) + L" of " +
                          std::to_wstring(ordered_.size()));
    const auto life = std::weak_ptr<int>(lifetime_);
    if (move->focused && button.IsEnabled())
      button.Focus(FocusState::Keyboard);
    if (life.expired() || !button.IsLoaded())
      return;
    auto peer =
        Automation::Peers::FrameworkElementAutomationPeer::CreatePeerForElement(
            button);
    if (peer)
      peer.RaiseNotificationEvent(
          Automation::Peers::AutomationNotificationKind::Other,
          Automation::Peers::AutomationNotificationProcessing::
              CurrentThenMostRecent,
          message, L"Aven.SpaceOrder");
  }

  bool DragSnapshotCurrent(std::span<const SpacesManagerColumn> columns) const {
    if (columns.size() != ordered_.size())
      return false;
    for (size_t index = 0; index < columns.size(); ++index) {
      const auto& value = columns[index];
      if (!value.id || ordered_[index] != value.id || !value.ticket)
        return false;
      const auto found = entries_.find(value.id);
      if (found == entries_.end() || found->second->ticket != value.ticket ||
          found->second->locked != value.locked)
        return false;
    }
    return true;
  }

  std::string SelectedSpace() const {
    const auto selected = std::ranges::find_if(
        entries_, [](const auto& entry) { return entry.second->selected; });
    return selected == entries_.end() ? std::string() : selected->first;
  }

  static bool Allowed(const Column& column, SpacesManagerAction action) {
    return column.ticket &&
           (column.capabilities & SpacesManagerCapability(action));
  }

  struct CreationTarget {
    SpacesManagerAction action;
    std::weak_ptr<int> source;
    std::string profile_id;
    std::wstring name;
    bool locked, protected_space, moving;
    std::vector<Profile> profiles;
    weak_ref<CheckBox> private_space;
  };

  bool RefreshFormTicket(const Column& column) {
    const bool exact = column.ticket == guarded_form_ticket_;
    if (!creation_target_)
      return exact;
    const auto& target = *creation_target_;
    // The combo box retains its original indices. Never reinterpret them
    // against a reordered, renamed or replaced set of profiles.
    if (target.source.lock() != column.menu_lifetime ||
        target.profile_id != column.profile_id || target.name != column.name ||
        target.locked != column.locked ||
        target.protected_space != column.protected_space ||
        !Allowed(column, target.action) ||
        (target.action == SpacesManagerAction::kCreateSpace &&
         target.profiles != profiles_))
      return false;
    if (exact)
      return true;
    // A background tab update rotates all tickets. Only plain creation can
    // follow that refresh. Moves, profile changes and secrets stay pinned.
    if (target.moving || column.locked)
      return false;
    if (target.action == SpacesManagerAction::kCreateSpace) {
      const auto toggle = target.private_space.get();
      if (!toggle || !toggle.IsChecked() || toggle.IsChecked().Value())
        return false;
    } else if (target.action != SpacesManagerAction::kCreateFolder) {
      return false;
    }
    guarded_form_ticket_ = column.ticket;
    return true;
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

  static bool VisibleInTree(DependencyObject node) {
    for (; node; node = VisualTreeHelper::GetParent(node)) {
      if (const auto element = node.try_as<UIElement>();
          element && (element.Visibility() != Visibility::Visible ||
                      element.Opacity() <= 0))
        return false;
    }
    return true;
  }

  static void SetStatus(const TextBlock& status, const hstring& message) {
    if (status.Text() == message)
      return;
    Automation::AutomationProperties::SetLiveSetting(
        status, Automation::Peers::AutomationLiveSetting::Off);
    status.Text(message);
    if (message.empty() || !status.IsLoaded() || !VisibleInTree(status))
      return;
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
    return row.ticket && (row.capabilities & SpacesManagerCapability(action));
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
        id, scroll_,
        [this, id](const std::string& row, const Button& button) {
          return RowMenu(id, row, button);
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
                 : action == PinnedSidebarAction::kCloseLive
                     ? SpacesManagerAction::kCloseLiveTab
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
    column.left = IconButton(L"Move Space Left", L"arrow.left", 24,
                             [this, id] { MoveColumn(id, true); });
    column.right = IconButton(L"Move Space Right", L"arrow.right", 24,
                              [this, id] { MoveColumn(id, false); });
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

  void ResizeFolderPreviews() {
    // Placement transforms the header into XamlRoot coordinates. A Library
    // card or its scroll viewport is not the popup's available rectangle.
    const auto xaml = root_.XamlRoot();
    if (!xaml || !root_.IsLoaded())
      return;
    const auto size = xaml.Size();
    for (const auto& [id, column] : entries_) {
      if (column->folder_bound && !column->locked)
        column->sidebar->FolderResize(size.Width, size.Height, true);
    }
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
      if (!row.folder.empty() && (row.kind == SidebarRowKind::kFolder ||
                                  row.kind == SidebarRowKind::kFolderTab))
        owned_target_ids_.push_back(PinnedSidebarParentID(row.folder, row.id));
      if (row.away)
        owned_target_ids_.push_back(PinnedSidebarPinAwayID(row.id));
      if (row.kind == SidebarRowKind::kPin ||
          row.kind == SidebarRowKind::kFolderTab)
        owned_target_ids_.push_back(
            PinnedSidebarPinCloseID(row.id, row.remove_pin));
      if (row.capabilities & kSpacesSharedEssential)
        owned_target_ids_.push_back(PinnedSidebarSharedEssentialID(row.id));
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
                 : action == PinnedSidebarAction::kCloseLive
                     ? SpacesManagerAction::kCloseLiveTab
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
    auto found = std::ranges::find(column->second->rows, row, &Row::id);
    if (action == SpacesManagerAction::kCloseLiveTab &&
        (found == column->second->rows.end() ||
         found->kind == SidebarRowKind::kSidebar ||
         found->ticket != expected_ticket)) {
      // A non-anchor pane also has a hidden fact with its own ticket. Only
      // accept the visible wrapper we pressed, preserving the pane ID.
      found = std::ranges::find_if(column->second->rows, [&](const Row& item) {
        return item.kind == SidebarRowKind::kSplit &&
               item.ticket == expected_ticket &&
               std::ranges::find(item.panes, row, &Row::Pane::id) !=
                   item.panes.end();
      });
    }
    const uint64_t ticket = row.empty() ? column->second->ticket
                            : found == column->second->rows.end()
                                ? 0
                                : found->ticket;
    if (!ticket || (expected_ticket && expected_ticket != ticket))
      return false;
    SpacesManagerRequest request{};
    request.ticket = ticket;
    request.request = ++request_serial_;
    if (submitting_form_ && action != SpacesManagerAction::kValidateName &&
        action != SpacesManagerAction::kValidateSecret &&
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

  static bool EditorCurrent(const Column& before,
                            const SpacesManagerColumn& after) {
    return before.has_style && !before.locked && after.ticket &&
           !after.locked && after.id && after.profile_id && after.style.id &&
           before.id == after.id && before.id == after.style.id &&
           before.profile_id == after.profile_id &&
           before.protected_space == after.protected_space &&
           before.method == after.method &&
           (after.capabilities &
            SpacesManagerCapability(SpacesManagerAction::kEditSpace)) &&
           (before.ticket == after.ticket ||
            (after.capabilities & kSpacesEditorCurrent));
  }

  static bool CanPreviewEditor(const Column& column) {
    return column.selected && !column.locked && column.has_style &&
           Allowed(column, SpacesManagerAction::kEditSpace);
  }

  void PaintColumn(Column& column) {
    // A background edit belongs to this card only. Keep its contrast low
    // enough for the current window's labels and restore the saved wash on
    // dismissal. Never expose a preview through the lock view.
    const bool editing =
        editor_ && editor_->presented() && editor_->draft_.id == column.id;
    if (editing && !column.selected && !column.locked &&
        !style_.high_contrast()) {
      if (!column.sample) {
        Grid host;
        host.Opacity(.23);
        host.CornerRadius(Radius(16));
        host.IsHitTestVisible(false);
        column.sample = std::make_unique<BrowserBackground>();
        column.sample->Attach(host);
        column.tint_wash.Background(style_.clear());
        column.tint_wash.Child(host);
      }
      column.sample->PreviewSample(editor_->draft_.Display());
      return;
    }
    if (column.sample) {
      column.tint_wash.Child(nullptr);
      column.sample.reset();
    }
    const auto tint =
        ParseSpaceTint(editing ? editor_->draft_.tint : column.tint);
    column.tint_wash.Background(
        tint && !column.locked && !style_.high_contrast() ? Brush(*tint, .23)
                                                          : style_.clear());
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
      PaintColumn(*column);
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
    DispatchMenuChoice(invoke);
  }
  void DispatchMenuChoice(const std::function<void()>& invoke) {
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

  // Ticket changes invalidate a pending menu choice, but normal refreshes
  // must not discard a draft for the same Space, profile and window.
  std::function<bool()> IntegrationScope(const Column& column) const {
    return [this, life = std::weak_ptr<int>(lifetime_),
            binding = std::weak_ptr<int>(menu_binding_),
            query = std::weak_ptr<int>(integration_binding_),
            source = std::weak_ptr<int>(column.menu_lifetime), id = column.id,
            profile = column.profile_id,
            protected_space = column.protected_space] {
      if (life.expired() || binding.expired() || query.expired() ||
          source.expired() || !bound() || !integrations_ || profile.empty() ||
          id.empty())
        return false;
      const auto found = entries_.find(id);
      return found != entries_.end() && found->second->ticket &&
             source.lock() == found->second->menu_lifetime &&
             found->second->profile_id == profile && !found->second->locked &&
             found->second->protected_space == protected_space;
    };
  }

  void RetireInvalidLiveMenu() {
    if (!live_menu_current_ || live_menu_current_())
      return;
    const auto submenu = open_live_menu_.get();
    open_live_menu_ = {};
    live_menu_current_ = {};
    if (submenu) {
      submenu.IsEnabled(false);
      submenu.Items().Clear();
    }
  }

  void ShowSpaceVPN(const std::string& id,
                    const weak_ref<Button>& origin,
                    const std::function<bool()>& valid) {
    if (!valid() || ModalPresented() || busy_ || drag_)
      return;
    const auto anchor = origin.get();
    if (!anchor || !anchor.IsLoaded() || !anchor.XamlRoot())
      return;
    auto assignment = std::make_shared<integrations::VPNAssignment>(
        integrations_, to_hstring(id), to_hstring(entries_.at(id)->profile_id));
    if (!valid() || ModalPresented() || busy_ || drag_ || !anchor.IsLoaded() ||
        !anchor.XamlRoot())
      return;
    ScrollViewer scroller;
    scroller.MaxHeight(
        std::max(140.0, anchor.XamlRoot().Size().Height - 200.0));
    scroller.Content(assignment->root());
    const bool editable = assignment->Ready();
    form_space_ = id;
    integration_current_ = valid;
    form_picker_open_ = [assignment] { return assignment->PickerOpen(); };
    ShowForm(
        L"Space VPN", scroller, editable ? L"Done" : L"",
        [this, valid, assignment] {
          if (!valid() || !assignment->Ready())
            return false;
          const auto generation = form_generation_;
          if (!assignment->Commit())
            return false;
          // Assignment is synchronous. No later Space action will close it.
          if (valid() && generation == form_generation_ && dialog_)
            dialog_.Hide();
          return true;
        },
        std::nullopt, ContentDialogButton::Close);
    FinishIntegrationForm(origin, valid, !editable);
  }

  void ShowLiveFolders(const std::string& id,
                       const weak_ref<Button>& origin,
                       const std::function<bool()>& valid,
                       const hstring& error = {}) {
    if (!valid() || ModalPresented() || busy_ || drag_)
      return;
    const auto anchor = origin.get();
    const auto xaml = anchor ? anchor.XamlRoot() : nullptr;
    if (!xaml || !anchor.IsLoaded())
      return;
    ScrollViewer scroller;
    scroller.MaxHeight(std::max(140.0, xaml.Size().Height - 200.0));
    std::shared_ptr<integrations::Panel> panel;
    if (error.empty()) {
      panel = std::make_shared<integrations::Panel>(integrations_);
      panel->ShowLiveSpace(to_hstring(id),
                           to_hstring(entries_.at(id)->profile_id));
      if (!valid() || ModalPresented())
        return;
      scroller.Content(panel->root());
    } else {
      scroller.Content(Caption(error.c_str()));
    }
    form_space_ = id;
    integration_current_ = valid;
    form_picker_open_ = [panel] { return panel && panel->PickerOpen(); };
    ShowForm(
        L"Live Folders", scroller, L"", [] { return false; }, std::nullopt,
        ContentDialogButton::Close);
    FinishIntegrationForm(origin, valid, true);
  }

  void FinishIntegrationForm(const weak_ref<Button>& origin,
                             const std::function<bool()>& valid,
                             bool close_only) {
    if (!valid())
      return;
    if (!dialog_) {
      ResetFormState();
      return;
    }
    const auto xaml = dialog_.XamlRoot();
    if (xaml)
      SetFormWidth(std::clamp(xaml.Size().Width - 48.0, 280.0, 520.0));
    if (close_only)
      dialog_.CloseButtonText(L"Done");
    dialog_.Closed(
        [this, valid, origin, generation = form_generation_](auto&&, auto&&) {
          if (!valid() || generation != form_generation_)
            return;
          root_.DispatcherQueue().TryEnqueue(
              Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
              [this, valid, origin, generation] {
                if (!valid() || generation != form_generation_ ||
                    ModalPresented() || GetForegroundWindow() != owner_)
                  return;
                const auto button = origin.get();
                if (button && button.IsLoaded() && button.IsEnabled() &&
                    VisibleInTree(button))
                  button.Focus(FocusState::Programmatic);
              });
        });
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
         ticket = column.ticket, capabilities = column.capabilities,
         protected_space = column.protected_space, locked = column.locked,
         profile = column.profile_id, current] {
          if (life.expired() || binding.expired() ||
              column_lifetime.expired() || (current && !current()))
            return false;
          const auto found = entries_.find(id);
          return found != entries_.end() && found->second->ticket == ticket &&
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
              DispatchMenuChoice(invoke);
          });
    });
    const auto origin = make_weak(source);
    const auto make_item = [this, weak_menu, origin, eligible](
                               const wchar_t* title, bool enabled,
                               std::function<void()> invoke) {
      return MenuItem(
          title, enabled,
          [this, weak_menu, origin, eligible, invoke = std::move(invoke)] {
            const auto menu = weak_menu.get();
            if (menu && eligible())
              MenuChoice(menu, origin.get(), invoke);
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
    if (!column.protected_space)
      append(L"Make Space Private…", SpacesManagerAction::kProtectSpace,
             [this, id] { ProtectionForm(id, false); });
    else {
      if (column.locked)
        append(L"Unlock Private Space…", SpacesManagerAction::kUnlockSpace,
               [this, id] { OpenLockedSpace(id); });
      else
        append(L"Lock Private Space", SpacesManagerAction::kLockSpace);
      append(L"Remove Protection…", SpacesManagerAction::kRemoveProtection,
             [this, id] { ProtectionForm(id, false); });
    }
    menu.Items().Append(MenuFlyoutSeparator());
    const auto edit = [&](const wchar_t* title, SpaceEditor::Entry entry) {
      append(title, SpacesManagerAction::kEditSpace,
             [this, id, origin, entry, pending] {
               // Return focus to the owner before opening a second popup.
               // The menu's Closed handler revalidates the anchor and ticket.
               *pending = [this, id, origin, entry] {
                 if (const auto trigger = origin.get())
                   EditSpace(id, trigger.try_as<Button>(), entry);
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
      item.Click([this, id, profile = profile.id, weak_menu, origin, eligible,
                  pending](auto&&, auto&&) {
        const auto menu = weak_menu.get();
        if (!menu || !eligible() || !MenuCurrent(menu, origin.get()))
          return;
        *pending = [this, id, profile] {
          if (entries_.at(id)->profile_id != profile)
            Send(id, SpacesManagerAction::kAssignProfile, {}, profile);
        };
        menu.Hide();
      });
      profiles.Items().Append(item);
    }
    profiles.Items().Append(MenuFlyoutSeparator());
    profiles.Items().Append(make_item(
        L"New Profile…", !column.protected_space,
        [this, id] { CreateForm(SpacesManagerAction::kCreateProfile, id); }));
    menu.Items().Append(profiles);
    const auto open_vpn = std::make_shared<std::function<void()>>();
    const auto vpn = make_item(L"Space VPN…", false,
                               [pending, open_vpn] { *pending = *open_vpn; });
    menu.Items().Append(vpn);
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"New Folder…", SpacesManagerAction::kCreateFolder,
           [this, id] { CreateForm(SpacesManagerAction::kCreateFolder, id); });
    MenuFlyoutSubItem live;
    live.Text(L"Live Folders");
    live.IsEnabled(false);
    menu.Items().Append(live);
    menu.Opening([this, id, eligible, live, vpn, open_vpn, pending, make_item,
                  button = make_weak(anchor ? anchor : column.more)](auto&&,
                                                                     auto&&) {
      *open_vpn = {};
      vpn.IsEnabled(false);
      live.Items().Clear();
      live.IsEnabled(false);
      if (!eligible())
        return;
      const auto valid = IntegrationScope(*entries_.at(id));
      if (!valid() || busy_ || drag_ || ModalPresented())
        return;
      *open_vpn = [this, id, button, valid] {
        if (valid())
          ShowSpaceVPN(id, button, valid);
      };
      vpn.IsEnabled(true);
      const auto profile = to_hstring(entries_.at(id)->profile_id);
      auto request = integrations::Action(L"settings");
      integrations::Put(request, L"space", to_hstring(id));
      integrations::Put(request, L"profile", profile);
      integrations::Put(request, L"section", L"live");
      const auto query = integrations_;
      const auto data = query(request);
      if (!eligible() || !valid())
        return;
      open_live_menu_ = make_weak(live);
      live_menu_current_ = valid;
      live.IsEnabled(true);
      const integrations::LiveSpace scope{to_hstring(id), profile};
      if (!data.HasKey(L"error") && !scope.Name(data).empty()) {
        for (const auto& row : integrations::Rows(data, L"connections")) {
          const auto action = integrations::Scoped(data, L"addExisting", row);
          auto service = integrations::Text(row, L"label");
          if (service.empty())
            service = integrations::Text(row, L"service");
          const bool attached = integrations::Flag(row, L"attached");
          auto item = make_item(
              service.c_str(), !attached,
              [this, id, button, valid, action, pending] {
                *pending = [this, id, button, valid, action] {
                  if (!valid() || busy_ || drag_ || ModalPresented())
                    return;
                  const auto send = integrations_;
                  const auto result = send(action);
                  if (valid() && !integrations::Flag(result, L"changed")) {
                    const auto error = integrations::Text(result, L"error");
                    ShowLiveFolders(id, button, valid,
                                    error.empty()
                                        ? hstring(L"Couldn’t add this folder.")
                                        : error);
                  }
                };
              });
          if (attached) {
            item.Icon(SymbolIcon(Symbol::Accept));
            Automation::AutomationProperties::SetName(item,
                                                      service + L", added");
          }
          live.Items().Append(item);
        }
      }
      if (live.Items().Size())
        live.Items().Append(MenuFlyoutSeparator());
      live.Items().Append(make_item(L"Live Folder Settings…", true,
                                    [this, id, button, valid, pending] {
                                      *pending = [this, id, button, valid] {
                                        ShowLiveFolders(id, button, valid);
                                      };
                                    }));
    });
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"New Space…", SpacesManagerAction::kCreateSpace,
           [this, id, pending] { *pending = [this, id] { NewSpace(id); }; });
    for (const bool left : {true, false}) {
      menu.Items().Append(
          make_item(left ? L"Move Space Left" : L"Move Space Right",
                    (left ? column.left : column.right).IsEnabled(),
                    [this, id, left, pending] {
                      *pending = [this, id, left] { MoveColumn(id, left); };
                    }));
    }
    MenuFlyoutSubItem share;
    share.Text(L"Share Space");
    const bool can_share =
        !column.protected_space && !column.locked &&
        Allowed(column, SpacesManagerAction::kCopySpaceLinks);
    share.IsEnabled(can_share);
    for (const auto action : {SpacesManagerAction::kCopySpaceLinks,
                              SpacesManagerAction::kShareSpaceLinks}) {
      share.Items().Append(make_item(
          action == SpacesManagerAction::kCopySpaceLinks ? L"Copy Web Links"
                                                         : L"Share Web Links…",
          can_share && Allowed(column, action), [this, id, action, pending] {
            *pending = [this, id, action] { Send(id, action); };
          }));
    }
    menu.Items().Append(share);
    MenuFlyoutSubItem export_menu;
    export_menu.Text(L"Export “" + column.name + L"” into Folder");
    bool can_export = false;
    for (const auto& target : ordered_) {
      if (target == id)
        continue;
      const auto& destination = *entries_.at(target);
      const bool allowed = Allowed(column, SpacesManagerAction::kExportSpace) &&
                           !destination.locked && destination.ticket;
      can_export |= allowed;
      export_menu.Items().Append(make_item(
          destination.name.c_str(), allowed,
          [this, id, target, pending, ticket = destination.ticket,
           life = std::weak_ptr<int>(destination.menu_lifetime)] {
            *pending = [this, id, target, life, ticket] {
              const auto found = entries_.find(target);
              if (!life.expired() && found != entries_.end() &&
                  found->second->ticket == ticket && !found->second->locked)
                Send(id, SpacesManagerAction::kExportSpace, {}, target);
            };
          }));
    }
    export_menu.IsEnabled(can_export);
    menu.Items().Append(export_menu);
    menu.Items().Append(MenuFlyoutSeparator());
    if (manage_spaces_) {
      menu.Items().Append(make_item(L"Manage Spaces…", true, [this, pending] {
        *pending = manage_spaces_;
      }));
      menu.Items().Append(MenuFlyoutSeparator());
    }
    // A context click on the non-focusable card header returns to its
    // Space Settings button. Sidebar and footer triggers retain their own.
    append(L"Reset Pinned Tabs in This Space…",
           SpacesManagerAction::kResetSpacePins,
           [this, id, ticket = column.ticket, pending, current,
            button = make_weak(anchor ? anchor : column.more)] {
             *pending = [this, id, ticket, current, button] {
               ResetPins(id, ticket, button, current);
             };
           });
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"Delete Space", SpacesManagerAction::kDeleteSpace,
           [this, id, pending, ticket = column.ticket] {
             *pending = [this, id, ticket] {
               const auto& space = *entries_.at(id);
               const auto title = L"Delete “" + space.name + L"”?";
               form_space_ = id;
               guarded_form_ticket_ = ticket;
               ShowForm(
                   title.c_str(),
                   Caption(L"This closes its tabs and removes its pins, "
                           L"folders and Space rules. The browsing "
                           L"profile stays available. This cannot be undone."),
                   L"Delete",
                   [this, id, ticket] {
                     return Send(id, SpacesManagerAction::kDeleteSpace, {}, {},
                                 {}, {}, SpacesManagerProtectionMethod::kNone,
                                 ticket);
                   },
                   std::nullopt, ContentDialogButton::Close);
             };
           });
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
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto binding = std::weak_ptr<int>(menu_binding_);
    const auto origin = make_weak(source);
    const auto weak_menu = make_weak(menu);
    const auto make_item = [this, life, binding, weak_menu, origin](
                               const wchar_t* title, bool enabled,
                               std::function<void()> invoke) {
      return MenuItem(
          title, enabled,
          [this, life, binding, weak_menu, origin, invoke = std::move(invoke)] {
            if (!life.expired() && !binding.expired())
              MenuChoice(weak_menu.get(), origin.get(), invoke);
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
      if (source && source.try_as<Button>())
        AppendTabActions(menu, source, id, std::nullopt, space);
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
      append(L"Remove Folder, Move Contents Up",
             SpacesManagerAction::kRemoveFolder);
      return menu;
    }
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
    menu.Items().Append(MenuFlyoutSeparator());
    append(L"Open in Split View", SpacesManagerAction::kOpenSplit);
    append(L"Duplicate", SpacesManagerAction::kDuplicateTab);
    if (Allowed(row, SpacesManagerAction::kShowTabInWindow))
      append(L"Show in New Window", SpacesManagerAction::kShowTabInWindow);
    AppendTabActions(menu, source, id, std::nullopt, space);
    menu.Items().Append(MenuFlyoutSeparator());
    if ((row.kind == SidebarRowKind::kPin ||
         row.kind == SidebarRowKind::kFolderTab) &&
        Allowed(row, SpacesManagerAction::kMoveTab)) {
      MenuFlyoutSubItem folders;
      folders.Text(L"Move to Folder");
      folders.Visibility(Visibility::Collapsed);
      menu.Items().Append(folders);
      // Row publication builds many menus. Only the open menu needs its
      // destination controls, using the current column and source ticket.
      menu.Opening([this, life, binding, origin, weak_menu, make_item,
                    submenu = make_weak(folders), space, id,
                    ticket = row.ticket](auto&&, auto&&) {
        if (life.expired() || binding.expired())
          return;
        const auto folders = submenu.get();
        if (!folders)
          return;
        folders.Items().Clear();
        folders.Visibility(Visibility::Collapsed);
        const auto anchor = origin.get();
        const auto menu = weak_menu.get();
        if (!anchor || !menu || anchor.ContextFlyout() != menu || !bound() ||
            busy_ || drag_)
          return;
        const auto column = entries_.find(space);
        if (column == entries_.end() || column->second->locked)
          return;
        const auto& rows = column->second->rows;
        const auto pin = std::ranges::find(rows, id, &Row::id);
        if (pin == rows.end() || pin->ticket != ticket ||
            !Allowed(*pin, SpacesManagerAction::kMoveTab))
          return;
        const auto add = [&](const std::wstring& path,
                             const std::string& parent) {
          folders.Items().Append(
              make_item(path.c_str(), true, [this, space, id, ticket, parent] {
                if (!bound() || busy_ || drag_)
                  return;
                const auto placement = parent.empty()
                                           ? SpacesManagerPlacement::kPins
                                           : SpacesManagerPlacement::kFolder;
                DispatchPlacement({space, parent, {}, placement, {}},
                                  SpacesManagerAction::kMoveTab, space, id,
                                  ticket);
              }));
        };
        if (!pin->folder.empty())
          add(L"Top Level", {});
        for (const auto& candidate : rows)
          if (candidate.kind == SidebarRowKind::kFolder &&
              candidate.id != pin->folder &&
              Allowed(candidate, SpacesManagerAction::kRenameFolder))
            add(candidate.title, candidate.id);
        if (folders.Items().Size())
          folders.Visibility(Visibility::Visible);
      });
      menu.Closed([submenu = make_weak(folders)](auto&&, auto&&) {
        if (const auto folders = submenu.get())
          folders.Items().Clear();
      });
    }
    append(row.pinned ? L"Remove Pin" : L"Pin",
           row.pinned ? SpacesManagerAction::kUnpinTab
                      : SpacesManagerAction::kPinTab);
    return menu;
  }

  void EditSpace(const std::string& id,
                 const Button& anchor = nullptr,
                 SpaceEditor::Entry entry = SpaceEditor::Entry::kName) {
    if (!editor_ || editor_->presented() || dialog_ || busy_)
      return;
    if (editor_->dirty_ && !editor_->SavedSpaceMatches(id) &&
        !FinishSpaceEdit())
      return;
    const auto found = entries_.find(id);
    if (found == entries_.end() || found->second->locked ||
        !Allowed(*found->second, SpacesManagerAction::kEditSpace) ||
        !Send(id, SpacesManagerAction::kEditSpace))
      return;
    auto& column = *found->second;
    sidebar_editor_anchor_ = anchor && anchor != column.more
                                 ? make_weak(anchor)
                                 : weak_ref<Button>{};
    Layout(root_.ActualWidth(), root_.ActualHeight());
    editor_->UpdateSaved(column.style);
    editor_->Open(anchor ? anchor : column.edit, entry);
    if (editor_->presented())
      PaintColumn(column);
  }

  // A dialog is hosted independently of its sidebar or Manager column.
  // Retire its contents when the addressed row is no longer published.
  struct RowFormTarget {
    std::string space, id, profile;
    SpacesManagerAction action;
    bool sidebar;
    SidebarRowKind kind;
    std::wstring original;
    uint64_t ticket;
  };

  static bool RowFormCurrent(RowFormTarget& target,
                             std::span<const SpacesManagerColumn> columns) {
    for (const auto& column : columns) {
      if (!column.id || target.space != column.id)
        continue;
      if (column.locked || (target.sidebar && !column.selected) || !column.rows)
        return false;
      for (size_t index = 0; index < column.row_count; ++index) {
        const auto& row = column.rows[index];
        if (!row.display.id || target.id != row.display.id)
          continue;
        if (!row.ticket || !row.display.profile_id ||
            target.profile != row.display.profile_id ||
            target.kind != row.display.kind ||
            !(row.capabilities & SpacesManagerCapability(target.action)))
          return false;
        const wchar_t* value = row.display.title;
        if (target.action == SpacesManagerAction::kEditPinnedURL)
          value = row.pinned_url && *row.pinned_url ? row.pinned_url : row.url;
        else if (target.action == SpacesManagerAction::kChangeTabIcon)
          value = row.display.icon;
        if (target.original != (value ? value : L""))
          return false;
        // Unrelated workspace changes also rotate all row tickets. Advance
        // only while the authorized field still has its original value.
        target.ticket = row.ticket;
        return true;
      }
      return false;
    }
    return false;
  }

  bool SubmitRowForm(std::wstring_view value) {
    if (!row_form_ || !row_form_->ticket)
      return false;
    const auto target = *row_form_;
    return Send(target.space, target.action, target.id, {}, value, {},
                SpacesManagerProtectionMethod::kNone, target.ticket);
  }

  void TextForm(const std::string& space,
                const std::string& id,
                SpacesManagerAction action,
                const wchar_t* title,
                bool sidebar = false) {
    const auto column = entries_.find(space);
    if (dialog_ || column == entries_.end())
      return;
    const auto row = std::ranges::find(column->second->rows, id, &Row::id);
    if (row == column->second->rows.end())
      return;
    form_space_ = space;
    TextBox input;
    const bool pin = action == SpacesManagerAction::kEditPinnedURL;
    const auto& original =
        pin ? (row->pinned_url.empty() ? row->url : row->pinned_url)
            : row->title;
    RowFormTarget target{space,   id,        row->profile_id, action,
                         sidebar, row->kind, original,        row->ticket};
    Name(input, pin ? L"Saved URL" : L"Name");
    input.Text(original);
    WatchFormComposition(input, input);
    if (pin)
      input.Header(box_value(L"Saved URL"));
    ShowForm(
        title, input, L"Save",
        [this, input] {
          const auto text = input.Text();
          return SubmitRowForm({text.c_str(), text.size()});
        },
        std::move(target));
  }

  void IconForm(const std::string& space,
                const std::string& id,
                bool folder,
                bool sidebar = false) {
    if (!folder) {
      const auto column = entries_.find(space);
      if (dialog_ || column == entries_.end())
        return;
      const auto& rows = column->second->rows;
      const auto row = std::ranges::find(rows, id, &Row::id);
      if (row == rows.end())
        return;
      form_space_ = space;
      auto picker = IconPicker::Create(row->icon, L"Use Website Icon");
      WatchFormComposition(picker->emoji, picker->view);
      form_picker_open_ = [picker] { return picker->EmojiPopupOpen(); };
      ShowForm(
          L"Change Icon", picker->view, L"Save",
          [this, picker] {
            const auto text = picker->Value();
            return SubmitRowForm({text.c_str(), text.size()});
          },
          RowFormTarget{space, id, row->profile_id,
                        SpacesManagerAction::kChangeTabIcon, sidebar, row->kind,
                        row->icon, row->ticket});
      return;
    }
    static constexpr const wchar_t* icons[] = {
        L"📁", L"💻", L"🛠️",  L"📚", L"🌿", L"🏠", L"💼", L"🎨", L"🎮",
        L"🎵", L"⭐️", L"🔖", L"🧪", L"💬", L"📰", L"✈️",  L"🍿", L"🛒"};
    form_space_ = space;
    StackPanel form;
    form.Spacing(18);
    TextBox input;
    Name(input, L"Custom Icon");
    Grid grid;
    grid.RowSpacing(8);
    grid.ColumnSpacing(8);
    for (int column = 0; column < 6; ++column)
      grid.ColumnDefinitions().Append(ColumnDefinition());
    for (int row = 0; row < 3; ++row)
      grid.RowDefinitions().Append(RowDefinition());
    for (size_t index = 0; index < std::size(icons); ++index) {
      const auto symbol = icons[index];
      auto button = style_.MakeButton(symbol);
      button.Width(40);
      button.Height(40);
      TextBlock icon;
      icon.Text(symbol);
      icon.FontSize(24);
      button.Content(icon);
      button.Click([input, symbol](auto&&, auto&&) { input.Text(symbol); });
      Grid::SetColumn(button, static_cast<int>(index % 6));
      Grid::SetRow(button, static_cast<int>(index / 6));
      grid.Children().Append(button);
    }
    form.Children().Append(grid);
    form.Children().Append(input);
    WatchFormComposition(input, form);
    ShowForm(L"Change Icon", form, L"Save", [this, space, id, input] {
      const auto text = input.Text();
      return Send(space, SpacesManagerAction::kChangeFolderIcon, id, {},
                  {text.c_str(), text.size()});
    });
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

  // A workspace update can hide the native viewport while the modal still
  // owns input. Reapply normal presentation checks after its popup leaves.
  void QueueFormLayout(uint64_t generation) {
    if (!editor_layout_ || !bound())
      return;
    root_.DispatcherQueue().TryEnqueue(
        Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
        [this, generation, life = std::weak_ptr<int>(lifetime_),
         binding = std::weak_ptr<int>(menu_binding_)] {
          if (life.expired() || binding.expired() || !bound() || dialog_ ||
              generation != form_generation_)
            return;
          if (const auto layout = editor_layout_)
            layout();
        });
  }

  void ShowForm(
      const wchar_t* title,
      const FrameworkElement& body,
      const wchar_t* primary,
      std::function<bool()> submit,
      std::optional<RowFormTarget> target = std::nullopt,
      ContentDialogButton default_button = ContentDialogButton::Primary) {
    const auto xaml =
        root_.XamlRoot() ? root_.XamlRoot() : locked_root_.XamlRoot();
    if (dialog_ || !xaml)
      return;
    row_form_ = std::move(target);
    dialog_ = ContentDialog();
    dialog_.XamlRoot(xaml);
    SetFormWidth(350);
    RefreshBrushes();
    dialog_.Title(box_value(title));
    winui::AvenPrompt::Decorate(dialog_, PromptKind::kNormal, true);
    StackPanel content;
    content.Spacing(12);
    content.Children().Append(body);
    form_error_ = TextBlock();
    Automation::AutomationProperties::SetLiveSetting(
        form_error_, Automation::Peers::AutomationLiveSetting::Off);
    form_error_.TextWrapping(TextWrapping::Wrap);
    form_error_.Foreground(style_.secondary());
    content.Children().Append(form_error_);
    dialog_.Content(content);
    form_body_ = make_weak(body);
    dialog_.CloseButtonText(L"Cancel");
    dialog_.PrimaryButtonText(primary);
    dialog_.DefaultButton(default_button);
    RefreshFormValidity();
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto request = ++form_generation_;
    dialog_.Opened([this, life, request, body = make_weak(body),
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
      const auto focused =
          Input::FocusManager::GetFocusedElement(current.XamlRoot());
      if (focused && Within(focused.try_as<DependencyObject>(), current) &&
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
              form_body_.get() != body.get() || busy_ || form_composing_ ||
              form_result_busy_)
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
            if (integration_current_) {
              SetStatus(form_error_,
                        L"Couldn’t save this assignment. Close "
                        L"and reopen Space VPN to try again.");
              return;
            }
            SetStatus(
                form_error_,
                hstring(
                    !guarded_form_ticket_ && !error_.empty()
                        ? error_
                        : L"The change was not applied. Please try again."));
          }
        });
    dialog_.Closing([this, life, request, dialog = make_weak(dialog_)](
                        auto&&, const ContentDialogClosingEventArgs& args) {
      if (!life.expired() && request == form_generation_ &&
          dialog.get() == dialog_ && !args.Cancel())
        ClearFormSecrets();
    });
    dialog_.Closed(
        [this, life, request, dialog = make_weak(dialog_),
         binding = std::weak_ptr<int>(menu_binding_)](auto&&, auto&&) {
          if (life.expired() || binding.expired() ||
              request != form_generation_ || dialog.get() != dialog_)
            return;
          ResetFormState();
          if (life.expired() || binding.expired() ||
              request != form_generation_ || dialog.get() != dialog_)
            return;
          dialog_ = nullptr;
          QueueFormLayout(request);
        });
    dialog_.ShowAsync();
  }

  void WatchFormComposition(const TextBox& field,
                            const FrameworkElement& form) {
    const auto live = [this, life = std::weak_ptr<int>(lifetime_),
                       body = make_weak(form)] {
      return !life.expired() && body.get() && form_body_.get() == body.get();
    };
    field.TextCompositionStarted([this, live](auto&&, auto&&) {
      if (live()) {
        form_composing_ = true;
        RefreshFormValidity();
      }
    });
    field.TextCompositionEnded([this, live](auto&&, auto&&) {
      if (live()) {
        form_composing_ = false;
        RefreshFormValidity();
      }
    });
  }

  static Expander IconOptions(const wchar_t* title,
                              const std::shared_ptr<IconPicker>& picker) {
    Expander expander;
    Name(expander, title);
    expander.Header(box_value(title));
    expander.HorizontalAlignment(HorizontalAlignment::Stretch);
    expander.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    expander.Content(picker->view);
    return expander;
  }

  void CreateForm(SpacesManagerAction action,
                  const std::string& space,
                  const std::string& row = {},
                  uint64_t expected_ticket = 0) {
    const auto found = entries_.find(space);
    if (dialog_ || found == entries_.end() || !Allowed(*found->second, action))
      return;
    if (!row.empty()) {
      const auto* source = FindRow(*found->second, row);
      if (!source || !expected_ticket || source->ticket != expected_ticket ||
          !Allowed(*source, SpacesManagerAction::kMoveTab))
        return;
    }
    const auto& source = *found->second;
    guarded_form_ticket_ = source.ticket;
    form_space_ = space;
    StackPanel form;
    form.Spacing(20);
    TextBox name;
    Name(name, L"Name");
    name.PlaceholderText(L"Name");
    WatchFormComposition(name, form);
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
    std::shared_ptr<IconPicker> icon, space_icon;
    TextBox profile_name;
    Name(profile_name, L"Profile name");
    profile_name.Header(box_value(L"Profile name"));
    CheckBox private_space;
    creation_target_ = CreationTarget{action,
                                      source.menu_lifetime,
                                      source.profile_id,
                                      source.name,
                                      source.locked,
                                      source.protected_space,
                                      !row.empty(),
                                      profiles_,
                                      make_weak(private_space)};
    Name(private_space, L"Private Space");
    private_space.Content(box_value(L"Private Space"));
    StackPanel protection;
    protection.Spacing(12);
    PasswordBox secret, confirmation;
    protection.Children().Append(
        Caption(L"A new profile will be created exclusively for this Space, "
                L"with separate cookies and logins."));
    ProtectionFields(protection, secret, confirmation);
    protection.Visibility(Visibility::Collapsed);
    if (action == SpacesManagerAction::kCreateSpace) {
      form.Children().Append(private_space);
      StackPanel regular;
      regular.Spacing(12);
      space_icon =
          IconPicker::Create(L"circle.fill", L"Use Default", L"circle.fill");
      Name(space_icon->emoji, L"Space emoji");
      WatchFormComposition(space_icon->emoji, form);
      regular.Children().Append(IconOptions(L"Choose Space icon", space_icon));
      StackPanel extra;
      extra.Spacing(12);
      profile.Items().Append(box_value(L"New Profile…"));
      if (ids.empty())
        profile.SelectedIndex(0);
      regular.Children().Append(profile);
      extra.Visibility(ids.empty() ? Visibility::Visible
                                   : Visibility::Collapsed);
      WatchFormComposition(profile_name, form);
      extra.Children().Append(profile_name);
      icon = IconPicker::Create(L"", L"Use Default");
      Name(icon->emoji, L"Profile emoji");
      WatchFormComposition(icon->emoji, form);
      extra.Children().Append(IconOptions(L"Choose Profile icon", icon));
      regular.Children().Append(extra);
      form.Children().Append(regular);
      profile.SelectionChanged([this, life = std::weak_ptr<int>(lifetime_),
                                body = make_weak(form), extra,
                                index = static_cast<int>(ids.size())](
                                   const auto& sender, auto&&) {
        if (life.expired() || !body.get() || form_body_.get() != body.get())
          return;
        const bool show =
            sender.template as<ComboBox>().SelectedIndex() == index;
        extra.Visibility(show ? Visibility::Visible : Visibility::Collapsed);
        RefreshFormValidity();
      });
      profile_name.TextChanged([this, life = std::weak_ptr<int>(lifetime_),
                                body = make_weak(form)](auto&&, auto&&) {
        if (!life.expired() && body.get() && form_body_.get() == body.get())
          RefreshFormValidity();
      });
      form.Children().Append(protection);
      private_space.Checked(
          [this, life = std::weak_ptr<int>(lifetime_), regular, protection,
           secret, body = make_weak(form)](const auto& sender, auto&&) {
            const auto private_space = sender.template as<CheckBox>();
            if (life.expired() || !body.get() || form_body_.get() != body.get())
              return;
            regular.Visibility(Visibility::Collapsed);
            protection.Visibility(Visibility::Visible);
            if (dialog_) {
              SetFormWidth(410);
              dialog_.PrimaryButtonText(L"Create Private Space");
            }
            RefreshFormValidity();
            if (!life.expired())
              QueuePasswordFocus(secret, private_space);
          });
      private_space.Unchecked([this, life = std::weak_ptr<int>(lifetime_),
                               regular, protection, secret, confirmation, name,
                               body = make_weak(form)](const auto& sender,
                                                       auto&&) {
        const auto private_space = sender.template as<CheckBox>();
        if (life.expired() || !body.get() || form_body_.get() != body.get())
          return;
        secret.Password(L"");
        confirmation.Password(L"");
        protection.Visibility(Visibility::Collapsed);
        regular.Visibility(Visibility::Visible);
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
      WatchFormComposition(icon->emoji, form);
      form.Children().Append(icon->view);
      form.Children().Append(
          Caption(L"This space’s tabs will reopen in the new profile, with "
                  L"separate cookies and logins."));
    }
    form_picker_open_ = [profile, icon, space_icon] {
      return profile.IsDropDownOpen() || (icon && icon->EmojiPopupOpen()) ||
             (space_icon && space_icon->EmojiPopupOpen());
    };
    const auto title = action == SpacesManagerAction::kCreateSpace
                           ? (row.empty() ? L"New Space" : L"Move to New Space")
                       : action == SpacesManagerAction::kCreateFolder
                           ? L"New Folder"
                           : L"New Profile";
    form_valid_ = [this, space, action, name, private_space, secret,
                   confirmation, profile, profile_name,
                   inline_index = static_cast<int>(ids.size())] {
      const auto title = name.Text();
      if (!Send(space, SpacesManagerAction::kValidateName, {}, {},
                {title.c_str(), title.size()}))
        return false;
      const bool protect = action == SpacesManagerAction::kCreateSpace &&
                           private_space.IsChecked() &&
                           private_space.IsChecked().Value();
      if (!protect) {
        if (action != SpacesManagerAction::kCreateSpace)
          return true;
        const int selected = profile.SelectedIndex();
        if (selected != inline_index)
          return selected >= 0 && selected < inline_index;
        const auto value = profile_name.Text();
        return Send(space, SpacesManagerAction::kValidateName, {}, {},
                    {value.c_str(), value.size()});
      }
      if (!StorageReady(space))
        return false;
      if (!supports_hardware_auth_)
        return false;
      const auto value = secret.Password();
      const auto confirm = confirmation.Password();
      return Send(space, SpacesManagerAction::kValidateSecret, {}, {},
                  {value.c_str(), value.size()},
                  {confirm.c_str(), confirm.size()},
                  SpacesManagerProtectionMethod::kPassword);
    };
    name.TextChanged([this, life = std::weak_ptr<int>(lifetime_),
                      body = make_weak(form)](auto&&, auto&&) {
      if (!life.expired() && form_body_.get() == body.get())
        RefreshFormValidity();
    });
    ShowForm(
        title, form, L"Create",
        [this, space, row, action, name, profile, ids, private_space, secret,
         confirmation, icon, space_icon, profile_name, expected_ticket] {
          if (!guarded_form_ticket_ || form_space_ != space)
            return false;
          const auto ticket =
              row.empty() ? guarded_form_ticket_ : expected_ticket;
          const auto text = name.Text();
          if (!Send(space, SpacesManagerAction::kValidateName, {}, {},
                    {text.c_str(), text.size()}))
            return false;
          const bool protect = action == SpacesManagerAction::kCreateSpace &&
                               private_space.IsChecked() &&
                               private_space.IsChecked().Value();
          if (protect && !supports_hardware_auth_)
            return false;
          if (!protect && action == SpacesManagerAction::kCreateSpace) {
            const int selected = profile.SelectedIndex();
            if (selected < 0 || static_cast<size_t>(selected) > ids.size())
              return false;
            const bool create_profile =
                static_cast<size_t>(selected) == ids.size();
            const auto symbol =
                SpaceEditor::IconValue(*space_icon, first_icon_length_);
            using namespace Windows::Data::Json;
            JsonObject draft;
            draft.SetNamedValue(L"name", JsonValue::CreateStringValue(text));
            draft.SetNamedValue(
                L"symbol",
                JsonValue::CreateStringValue(
                    symbol.empty() ? hstring(L"circle.fill") : symbol));
            if (create_profile) {
              draft.SetNamedValue(L"profileName", JsonValue::CreateStringValue(
                                                      profile_name.Text()));
              const auto mark =
                  SpaceEditor::IconValue(*icon, first_icon_length_);
              if (!mark.empty())
                draft.SetNamedValue(L"profileIcon",
                                    JsonValue::CreateStringValue(mark));
            }
            const auto json = draft.Stringify();
            return Send(space, SpacesManagerAction::kCreateSpaceDraft, row,
                        create_profile ? "" : ids[selected],
                        {json.c_str(), json.size()}, {},
                        SpacesManagerProtectionMethod::kNone, ticket);
          }
          auto value = protect ? secret.Password()
                       : icon
                           ? SpaceEditor::IconValue(*icon, first_icon_length_)
                           : hstring{};
          if (protect) {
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
                       : SpacesManagerProtectionMethod::kPassword;
          const bool accepted = Send(
              space, action, row, destination, {text.c_str(), text.size()},
              {value.c_str(), value.size()}, protection_method, ticket, 1, 3);
          value.clear();
          return accepted;
        });
  }

  TextBlock Caption(const wchar_t* text) const {
    TextBlock label;
    label.Text(text);
    label.FontSize(12);
    label.Foreground(style_.secondary());
    label.TextWrapping(TextWrapping::Wrap);
    return label;
  }

  void QueuePasswordFocus(const PasswordBox& field,
                          const FrameworkElement& source) {
    if (!dialog_ || !dialog_.IsLoaded() || busy_ || form_result_busy_ ||
        form_secrets_.empty() || form_secrets_.front() != field ||
        field.Visibility() != Visibility::Visible || !field.IsLoaded() ||
        !field.XamlRoot())
      return;
    const auto generation = form_generation_;
    const auto focused =
        Input::FocusManager::GetFocusedElement(field.XamlRoot());
    field.DispatcherQueue().TryEnqueue(
        [this, life = std::weak_ptr<int>(lifetime_), generation,
         field = make_weak(field), source = make_weak(source),
         dialog = make_weak(dialog_),
         previous = focused ? make_weak(focused)
                            : weak_ref<Windows::Foundation::IInspectable>{}] {
          if (life.expired() || generation != form_generation_ ||
              dialog.get() != dialog_ || busy_ || form_result_busy_)
            return;
          const auto password = field.get();
          const auto origin = source.get();
          if (!password || !origin || !origin.IsLoaded() ||
              form_secrets_.empty() || form_secrets_.front() != password ||
              !password.IsLoaded() || !password.IsEnabled() ||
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
                        const PasswordBox& secret,
                        const PasswordBox& confirmation) {
    form_secrets_.push_back(secret);
    form_secrets_.push_back(confirmation);
    Name(secret, L"New password or passcode");
    secret.PlaceholderText(L"New password or passcode");
    Name(confirmation, L"Confirm password or passcode");
    confirmation.PlaceholderText(L"Confirm password or passcode");
    auto length =
        Caption(L"Use at least 8 characters, or a passcode of 6 to 12 digits.");
    auto detail = Caption(L"");
    const auto life = std::weak_ptr<int>(lifetime_);
    form_auth_fields_ = [this, life, secret, confirmation, length, detail] {
      if (life.expired() || form_secrets_.empty() ||
          form_secrets_.front() != secret)
        return;
      const auto visibility =
          supports_hardware_auth_ ? Visibility::Visible : Visibility::Collapsed;
      for (const auto& field : {secret, confirmation}) {
        field.Visibility(visibility);
        if (!supports_hardware_auth_ && !field.Password().empty())
          field.Password(L"");
      }
      length.Visibility(visibility);
      detail.Text(
          supports_hardware_auth_
              ? L"Use an Aven password or passcode with this PC’s TPM. "
                L"Windows Hello isn’t available for setup. Your password "
                L"alone won’t open the Space on another PC."
              : L"Aven needs a hardware-backed TPM provider. Check "
                L"Windows Security and restart Aven. A password alone "
                L"can’t protect this Space.");
      RefreshFormValidity();
    };
    const auto secret_changed = [this, life, source = make_weak(secret)](
                                    auto&&, auto&&) {
      if (!life.expired() && source.get() && !form_secrets_.empty() &&
          form_secrets_.front() == source.get())
        RefreshFormValidity();
    };
    secret.PasswordChanged(secret_changed);
    confirmation.PasswordChanged(secret_changed);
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

  WindowsSpaceRoutes Routes(const Column& column) const {
    const auto& options = column.authentication;
    if (!options.known || options.recovery_required)
      return {};
    return WindowsEnrolledRoutes(
        options.hardware, supports_hardware_auth_, supports_device_auth_,
        options.password_enabled, options.presence_enabled,
        options.fallback_required);
  }

  uint32_t AuthenticationCredential(const Column& column, bool password) const {
    return Routes(column).Credential(password);
  }

  const wchar_t* AuthenticationHint(const Column& column,
                                    uint32_t credential) const {
    const auto& options = column.authentication;
    if (!options.known)
      return options.error && *options.error ? options.error : L"";
    if (options.recovery_required)
      return L"Use this Space’s recovery key with its encrypted profile.";
    const auto routes = Routes(column);
    if (options.hardware && options.password_enabled && !routes.password) {
      if (routes.hello)
        return credential == 2
                   ? L"Password unavailable. Confirm to use Windows Hello."
                   : L"Password unavailable. Clear “Use Aven password instead” "
                     L"to return to Windows Hello.";
      return L"The original device key is unavailable. Check this PC’s TPM "
             L"and restart Aven, or use your recovery key and encrypted "
             L"profile.";
    }
    if (!credential)
      return routes.choose_password
                 ? L"Windows Hello is unavailable. Select “Use Aven password "
                   L"instead” to use this Space’s existing fallback."
                 : L"Windows Hello is unavailable. This Space has no password "
                   L"fallback. You’ll need its recovery key and encrypted "
                   L"profile.";
    return options.fallback_required
               ? L"Use this Space's Aven password to continue."
               : L"";
  }

  bool CanAuthenticate(const Column& column,
                       uint32_t credential,
                       const PasswordBox& secret) const {
    const auto routes = Routes(column);
    return !AuthenticationRetrySeconds(column, credential) &&
           ((credential == 2 && routes.hello) ||
            (credential == 1 && routes.password && !secret.Password().empty()));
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
    if (!credential)
      return 0;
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
      const bool selected =
          password.IsChecked() && password.IsChecked().Value();
      const auto routes = Routes(*found->second);
      const auto credential = routes.Credential(selected);
      password.Visibility(routes.ShowPasswordChoice(selected)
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
      const auto hint = AuthenticationHint(*found->second, credential);
      detail.Text(wait ? L"Authentication is temporarily delayed. Wait before "
                         L"trying again."
                  : *hint          ? hint
                  : !options.known ? L"Loading authentication options…"
                  : credential == 2
                      ? L"Windows Hello opens when you confirm this action."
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
    const auto found = entries_.find(space);
    if (dialog_ || found == entries_.end())
      return;
    form_space_ = space;
    auto& column = *found->second;
    const bool protected_space = column.protected_space;
    const bool remove = column.protected_space && !unlock;
    const auto action = unlock   ? SpacesManagerAction::kUnlockSpace
                        : remove ? SpacesManagerAction::kRemoveProtection
                                 : SpacesManagerAction::kProtectSpace;
    StackPanel form;
    form.Spacing(18);
    form.Children().Append(Caption(column.name.c_str()));
    if (remove) {
      // A previous unlock's cached options cannot enable a new removal.
      // Wait for the fresh read requested below, even on an open Space.
      column.authentication = {};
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
    CheckBox password;
    PasswordBox secret, confirmation;
    if (!column.protected_space)
      ProtectionFields(form, secret, confirmation);
    else {
      AuthenticationFields(form, space, password, secret);
      StorageFields(form);
    }
    const auto title = unlock   ? L"Unlock Space"
                       : remove ? L"Remove Space Protection"
                                : L"Make Space Private";
    form_valid_ = [this, space, unlock, remove, password, secret,
                   confirmation] {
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
      if (!supports_hardware_auth_)
        return false;
      const auto value = secret.Password();
      const auto confirm = confirmation.Password();
      return Send(space, SpacesManagerAction::kValidateSecret, {}, {},
                  {value.c_str(), value.size()},
                  {confirm.c_str(), confirm.size()},
                  SpacesManagerProtectionMethod::kPassword);
    };
    ShowForm(
        title, form,
        unlock   ? L"Unlock Space"
        : remove ? L"Remove Protection"
                 : L"Protect Space",
        [this, space, action, password, secret, confirmation, remove, unlock] {
          if (!form_valid_ || !form_valid_())
            return false;
          const auto found = entries_.find(space);
          if (found == entries_.end())
            return false;
          const auto chosen = unlock || remove
                                  ? found->second->method
                                  : SpacesManagerProtectionMethod::kPassword;
          const auto credential =
              unlock || remove
                  ? AuthenticationCredential(
                        *found->second,
                        password.IsChecked() && password.IsChecked().Value())
                  : 1;
          auto value = secret.Password();
          secret.Password(L"");
          confirmation.Password(L"");
          const bool accepted =
              Send(space, action, {}, {}, {value.c_str(), value.size()}, {},
                   chosen, 0, credential,
                   unlock || remove ? found->second->authentication.mode : 3);
          value.clear();
          return accepted;
        });
    SetFormWidth(410);
    if (protected_space) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto generation = form_generation_;
      if (!Send(space, SpacesManagerAction::kReadAuthentication) &&
          !life.expired() && generation == form_generation_ && dialog_)
        SetStatus(form_error_,
                  L"Couldn’t load protection settings. Close "
                  L"and reopen this dialog to try again.");
    }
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
    bool started = false, split = false, groupable = false;
    Windows::Foundation::Point grip{};
    double opacity = 1;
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
                  const auto bounds = Bounds(current);
                  drag_->grip = {drag_->origin.X - bounds.X,
                                 drag_->origin.Y - bounds.Y};
                  drag_->opacity = current.Opacity();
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
          if (!life.expired() && drag_ && drag_->started)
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

  static std::string NextDropAnchor(std::span<const SidebarSpaces::Row> rows,
                                    bool child,
                                    std::string_view moving) {
    // A split and an ordinary tab each occupy one slot in the Tabs list.
    // Children stop at the end of their own folder.
    for (const auto& row : rows) {
      if (child && row.kind != SidebarRowKind::kFolderTab)
        break;
      if ((child || row.kind == SidebarRowKind::kRegular ||
           row.kind == SidebarRowKind::kSplit) &&
          row.id != moving)
        return row.id;
    }
    return {};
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
        const bool last_child =
            child && (index + 1 == sidebar.last_.size() ||
                      sidebar.last_[index + 1].depth < row.depth);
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
            const bool children = index + 1 < sidebar.last_.size() &&
                                  sidebar.last_[index + 1].depth > row.depth;
            if (point.Y >= bounds.Y + edge &&
                (children || point.Y <= bottom - edge))
              return Drop{id, row.id, row.id, SpacesManagerPlacement::kFolder,
                          bounds};
          } else if (!below) {
            if (row.id == drag_->row)
              return {};
            if (drag_->groupable && point.Y > bounds.Y + edge &&
                point.Y < bottom - edge) {
              if (!column.folder_bound)
                return {};
              return Drop{id,     "",  row.id, SpacesManagerPlacement::kPins,
                          bounds, true};
            }
          }
        }
        if (row.id == drag_->row && !below)
          return {};
        if (child || header || kind == SidebarRowKind::kPin) {
          auto sibling = sidebar.last_.begin() + index;
          if (below) {
            sibling = std::ranges::find(sidebar.last_, row.parent,
                                        &SidebarSpaces::Row::id);
            if (sibling == sidebar.last_.end() ||
                sibling->kind != SidebarRowKind::kFolder)
              return {};
            bounds = Bounds(
                sidebar.controls_[sibling - sidebar.last_.begin()].button);
          }
          const auto parent = sibling->parent;
          const auto placement =
              after            ? SpacesManagerPlacement::kAfterPinnedSibling
              : parent.empty() ? SpacesManagerPlacement::kPins
                               : SpacesManagerPlacement::kFolder;
          return Drop{id,
                      parent,
                      sibling->id,
                      placement,
                      {bounds.X, line, bounds.Width, 2}};
        }
        const std::string before =
            after ? NextDropAnchor(std::span(sidebar.last_).subspan(index + 1),
                                   false, drag_->row)
                  : row.id;
        return Drop{id,
                    "",
                    before,
                    SpacesManagerPlacement::kTabs,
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
    return DispatchPlacement(drop, action, drag_->space, drag_->row,
                             drag_->ticket);
  }

  bool DispatchPlacement(const Drop& drop,
                         SpacesManagerAction action,
                         const std::string& space,
                         const std::string& row,
                         uint64_t ticket) {
    SpacesManagerRequest request{};
    request.ticket = ticket;
    request.request = ++request_serial_;
    request.action = action;
    request.source_space = space.c_str();
    request.row = row.c_str();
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
    if (!bound() || busy_ || dialog_ || (editor_ && editor_->presented()) ||
        GetForegroundWindow() != owner_ || !root_.IsLoaded() ||
        root_.Visibility() != Visibility::Visible ||
        source_column == entries_.end() || source_column->second->locked ||
        !source) {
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
      drag_->groupable = row->kind == SidebarRowKind::kRegular ||
                         row->kind == SidebarRowKind::kPin ||
                         row->kind == SidebarRowKind::kFolderTab;
      source.Opacity(drag_->opacity * 0.35);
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
      const bool allowed = DispatchDrop(
          *drop_, drop_->group ? SpacesManagerAction::kCheckGroupTabs
                               : SpacesManagerAction::kCheckMoveTab);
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
    Canvas::SetLeft(face.root, point.X - std::clamp<double>(drag_->grip.X, 0,
                                                            face.root.Width()));
    Canvas::SetTop(face.root, point.Y - std::clamp<double>(drag_->grip.Y, 0,
                                                           face.root.Height()));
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
    // A row-edge cue must not push a pin out from under the pointer.
    // Reserve space only for broad section targets and the Essential grid.
    if (drop_->group || drop_->bounds.Height == 2 ||
        drop_->placement == SpacesManagerPlacement::kFolder) {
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
      source.Opacity(gesture.opacity);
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
    if (destination && callback && context) {
      SpacesManagerRequest request{};
      request.ticket = gesture.ticket;
      request.request = request_serial;
      request.action = destination->group ? SpacesManagerAction::kGroupTabs
                                          : SpacesManagerAction::kMoveTab;
      request.source_space = gesture.space.c_str();
      request.row = gesture.row.c_str();
      request.destination_space = destination->space.c_str();
      request.folder = destination->folder.c_str();
      request.anchor = destination->anchor.c_str();
      request.placement = destination->placement;
      const auto scope = std::make_shared<uint64_t>(request.request);
      dispatch_scope_ = scope;
      if (destination->group) {
        const auto column = entries_.find(destination->space);
        if (column == entries_.end() || column->second->locked)
          return;
        PendingGroup group{
            request_serial, destination->space, destination->anchor, {}};
        for (const auto& row : column->second->rows) {
          if (row.kind == SidebarRowKind::kFolder)
            group.previous_folders.push_back(row.id);
        }
        pending_group_ = std::move(group);
      }
      const auto life = std::weak_ptr<int>(lifetime_);
      if (!callback(context, request) && !life.expired() && pending_group_ &&
          pending_group_->request == request_serial)
        pending_group_.reset();
    }
  }

  struct PendingGroup {
    uint64_t request;
    std::string space, anchor;
    std::vector<std::string> previous_folders;
  };

  void CancelGroupFocus() {
    pending_group_.reset();
    ++group_generation_;
  }

  void CompleteGroup(const SpacesManagerResult& result) {
    if (!pending_group_ || result.request != pending_group_->request ||
        result.busy)
      return;
    const auto group = std::exchange(pending_group_, std::nullopt);
    const auto found = entries_.find(group->space);
    if (!result.succeeded || found == entries_.end() || found->second->locked)
      return;
    // A cross-profile move may replace the source ID. The original
    // destination pin must now belong to a newly created folder, never an
    // existing folder that acquired the pin before this result arrived.
    const auto& rows = found->second->rows;
    const auto pin = std::ranges::find(rows, group->anchor, &Row::id);
    if (pin == rows.end() || pin->kind != SidebarRowKind::kFolderTab ||
        pin->folder.empty() ||
        std::ranges::find(group->previous_folders, pin->folder) !=
            group->previous_folders.end())
      return;
    // Defer the live folder query until native publication has unwound.
    root_.DispatcherQueue().TryEnqueue(
        [this, life = std::weak_ptr<int>(lifetime_), group,
         ticket = found->second->ticket, generation = group_generation_] {
          if (life.expired() || generation != group_generation_ || !bound() ||
              drag_ || dialog_ || (editor_ && editor_->presented()) ||
              GetForegroundWindow() != owner_ || !root_.IsLoaded() ||
              root_.Visibility() != Visibility::Visible)
            return;
          const auto column = entries_.find(group->space);
          if (column == entries_.end() || column->second->ticket != ticket ||
              column->second->locked || !column->second->folder_bound)
            return;
          column->second->sidebar->RenameGroup(group->anchor, {});
        });
  }

  void ClearFormSecrets() {
    // PasswordChanged may retire this form while clearing the first field.
    const auto fields = form_secrets_;
    for (const auto& field : fields)
      field.Password(L"");
  }

  void ResetFormState() {
    row_form_.reset();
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
    form_picker_open_ = {};
    form_composing_ = false;
    guarded_form_ticket_ = 0;
    integration_current_ = {};
    creation_target_.reset();
    form_auth_fields_ = {};
    form_body_ = {};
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
      dialog_.IsPrimaryButtonEnabled(!busy_ && !form_composing_ &&
                                     !form_result_busy_ &&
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
    auto explanation = Caption(
        L"This private Space is locked. Pages reload after unlock. Unsaved "
        L"form entries may be lost.");
    explanation.TextAlignment(TextAlignment::Center);
    lock_body_.Children().Append(explanation);
    Name(lock_secret_, L"Password or passcode");
    lock_secret_.PlaceholderText(L"Password or passcode");
    const auto life = std::weak_ptr<int>(lifetime_);
    Name(lock_password_, L"Use Aven password instead");
    lock_password_.Content(box_value(L"Use Aven password instead"));
    const auto changed = [this, life](auto&&, auto&&) {
      if (!life.expired()) {
        entering_password_ = false;
        UpdateLockedSurface();
      }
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
        HandleLockEscape();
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
    entering_password_ = false;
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
    if (found == entries_.end() || lock_request_ || !found->second->locked ||
        !lock_unlock_.IsEnabled() ||
        (found->second->capabilities & kSpacesStorageSealing))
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
    if (credential == 1 && !entering_password_ &&
        found->second->authentication.password_enabled) {
      entering_password_ = true;
      lock_secret_.Password(L"");
      UpdateLockedSurface();
      FocusLockedSpace();
      return;
    }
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
    const bool start_password = !entering_password_ && options.known &&
                                options.password_enabled && credential == 1 &&
                                !retry;
    lock_secret_.IsEnabled(entering_password_ && !pending && !sealing);
    lock_password_.IsEnabled(!pending && !sealing);
    lock_unlock_.IsEnabled(
        !pending && !sealing &&
        (setup || start_password ||
         (!options.known && !options.recovery_required) ||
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
    lock_cancel_.Visibility(pending || entering_password_
                                ? Visibility::Visible
                                : Visibility::Collapsed);
  }

  void UpdateLockedSurface(bool reset_unlock = false) {
    const auto selected = std::ranges::find_if(entries_, [](const auto& entry) {
      return entry.second->selected && entry.second->locked;
    });
    const std::string id = selected == entries_.end() ? "" : selected->first;
    if (id != lock_space_) {
      CancelLockRequest();
      lock_space_ = id;
      lock_password_.IsChecked(
          box_value(false).as<Windows::Foundation::IReference<bool>>());
      lock_focus_set_ = false;
      lock_storage_sealing_ = false;
      SetStatus(lock_error_, L"");
      lock_hint_error_.clear();
    }
    locked_root_.Visibility(id.empty() ? Visibility::Collapsed
                                       : Visibility::Visible);
    if (id.empty())
      return;
    const auto& column = *selected->second;
    const bool sealing = column.capabilities & kSpacesStorageSealing;
    if (sealing || reset_unlock) {
      // Native has already revoked the ticket. Do not submit it again from
      // inside a publication, even if a late completion reused the request.
      lock_request_ = 0;
      lock_result_busy_ = entering_password_ = false;
      lock_secret_.Password(L"");
    }
    lock_title_.Text(column.name);
    const auto& options = column.authentication;
    const bool fallback =
        lock_password_.IsChecked() && lock_password_.IsChecked().Value();
    const auto routes = Routes(column);
    const auto credential = routes.Credential(fallback);
    const auto hint = AuthenticationHint(column, credential);
    if (*hint) {
      lock_hint_error_ = hint;
      SetStatus(lock_error_, hstring(lock_hint_error_));
    } else if (!lock_hint_error_.empty()) {
      if (lock_error_.Text() == lock_hint_error_)
        SetStatus(lock_error_, L"");
      lock_hint_error_.clear();
    }
    lock_password_.Visibility(routes.ShowPasswordChoice(fallback)
                                  ? Visibility::Visible
                                  : Visibility::Collapsed);
    if (!options.known || credential != 1 || !options.password_enabled)
      entering_password_ = false;
    lock_secret_.Visibility(entering_password_ ? Visibility::Visible
                                               : Visibility::Collapsed);
    if (lock_secret_.Visibility() != Visibility::Visible &&
        !lock_secret_.Password().empty())
      lock_secret_.Password(L"");
    RefreshLockedValidity();
    constexpr auto sealing_message =
        L"Sealing… Waiting for private storage to close.";
    constexpr auto retry_message =
        L"Private storage could not close. Aven will retry automatically.";
    constexpr auto sealed_message = L"Private storage is sealed.";
    const bool retrying = column.capabilities & kSpacesStorageRetrying;
    if (sealing)
      SetStatus(lock_error_, retrying ? retry_message : sealing_message);
    else if (lock_storage_sealing_ &&
             (column.capabilities & kSpacesStorageSealed) &&
             (lock_error_.Text() == sealing_message ||
              lock_error_.Text() == retry_message))
      SetStatus(lock_error_, sealed_message);
    else if (lock_error_.Text() == sealing_message ||
             lock_error_.Text() == retry_message ||
             (lock_error_.Text() == sealed_message &&
              !(column.capabilities & kSpacesStorageSealed)))
      SetStatus(lock_error_, L"");
    lock_storage_sealing_ = sealing;
    if (!lock_focus_set_) {
      locked_root_.DispatcherQueue().TryEnqueue(
          [this, life = std::weak_ptr<int>(lifetime_), id] {
            if (life.expired() || lock_space_ != id || lock_focus_set_ ||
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
  Grid editor_host_{nullptr};
  XamlRoot::Changed_revoker folder_resize_;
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
  bool lock_focus_set_ = false, submitting_lock_ = false;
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
  integrations::Query integrations_;
  std::shared_ptr<int> integration_binding_;
  std::function<bool()> integration_current_, live_menu_current_;
  weak_ref<MenuFlyoutSubItem> open_live_menu_;
  std::function<bool()> form_valid_, form_picker_open_;
  std::function<void()> form_auth_fields_;
  weak_ref<FrameworkElement> form_body_;
  std::vector<std::pair<weak_ref<Control>, bool>> form_control_state_;
  bool form_result_busy_ = false, lock_result_busy_ = false,
       form_inputs_blocked_ = false;
  uint64_t guarded_form_ticket_ = 0;
  std::optional<CreationTarget> creation_target_;
  bool form_composing_ = false;
  bool lock_storage_sealing_ = false;
  bool entering_password_ = false;
  std::string form_space_;
  std::optional<RowFormTarget> row_form_;
  weak_ref<Button> sidebar_editor_anchor_;
  Windows::UI::Color editor_surface_ =
      Windows::UI::ViewManagement::UISettings().GetColorValue(
          Windows::UI::ViewManagement::UIColorType::Background);
  double editor_sidebar_ = 0;
  bool editor_left_ = true;
  ElementTheme editor_theme_ = ElementTheme::Default;
  SpaceEditor::FirstIconLength first_icon_length_;
  bool editor_contrast_ = false;
  std::unique_ptr<SpaceEditor> editor_;
  std::map<std::string, std::unique_ptr<Column>> entries_;
  std::vector<std::string> ordered_;
  std::optional<ColumnMove> pending_order_;
  std::optional<PendingPinReset> pending_pin_reset_;
  std::optional<PendingGroup> pending_group_;
  uint64_t group_generation_ = 0;
  std::vector<Profile> profiles_;
  std::vector<std::string> owned_target_ids_;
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
