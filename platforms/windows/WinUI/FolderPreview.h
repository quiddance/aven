#ifndef AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_
#define AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.UI.ViewManagement.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.System.h>

#include "AvenPrompt.h"
#include "../chromium/pinned_folder_bridge.h"
#include "IconPicker.h"
#include "PopoverMotion.h"
#include "PopoverPolicy.h"
#include "RelativeAge.h"
#include "SidebarIcons.h"

namespace aven::winui {

// Aven FolderRow's owned preview and header edits. Sessions authorize actions;
// the independent visual generation only scopes copied favicon work.
class FolderPreview {
 public:
  struct Source {
    std::string id;
    uint64_t ticket;
    Button button{nullptr};
    Grid label{nullptr};
    TextBlock title{nullptr};
    bool collapsed = false;
  };
  struct Drop {
    std::string member, row;
    uint64_t ticket;
    bool incoming, after;
    bool operator==(const Drop&) const = default;
  };
  using Target = std::function<std::optional<Drop>(const std::string&,
                                                   Windows::Foundation::Point)>;
  using Cue = std::function<void(const std::optional<Drop>&)>;
  void SetTargets(Target target, Cue cue) {
    target_ = std::move(target);
    cue_ = std::move(cue);
  }
  using Lookup = std::function<std::optional<Source>(std::string_view)>;
  using Available = std::function<bool(bool interactive)>;
  using Status = std::function<void(const wchar_t*)>;
  using Changed = std::function<void()>;

  FolderPreview(const SidebarStyle& style,
                Lookup source,
                Status status,
                Changed changed)
      : style_(style),
        source_(std::move(source)),
        status_(std::move(status)),
        changed_(std::move(changed)) {
    using namespace Input;
    panel_.CornerRadius(Radius(16));
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    outline_ = SolidColorBrush(style_.primary().Color());
    outline_.Opacity(0.14);
    panel_.BorderBrush(outline_);
    panel_.RenderTransform(offset_);
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 20});
    panel_.Width(240);
    panel_.Child(content_);
    panel_.SizeChanged([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired() && popup_ && popup_.IsOpen() && !refreshing_ &&
          !closing_)
        Place();
    });
    panel_.PointerEntered([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired()) {
        in_panel_ = true;
        StopHover();
      }
    });
    panel_.PointerExited([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired()) {
        in_panel_ = false;
        if (phase_ == Phase::kPreview && !press_ && !dwell_ && !closing_)
          ScheduleExit();
      }
    });
    panel_.PreviewKeyDown(
        [this, life = Weak()](auto&&, const KeyRoutedEventArgs& args) {
          if (life.expired() || !closing_)
            return;
          if (args.Key() != Windows::System::VirtualKey::Escape ||
              DismissPreview())
            args.Handled(true);
        });
    panel_.PreviewKeyDown(
        [this, life = Weak()](auto&&, const KeyRoutedEventArgs& args) {
          using Key = Windows::System::VirtualKey;
          if (life.expired() || composing_ || closing_ || press_ || dwell_ ||
              pending_drop_ || phase_ != Phase::kPreview || args.Handled())
            return;
          if (args.Key() == Key::Up || args.Key() == Key::Down ||
              args.Key() == Key::Enter) {
            args.Handled(true);
            Navigate(args.Key());
          }
        });
    panel_.KeyDown(
        [this, life = Weak()](auto&&, const KeyRoutedEventArgs& args) {
          if (life.expired() || composing_)
            return;
          if (args.Key() == Windows::System::VirtualKey::Escape) {
            if (DismissPreview())
              args.Handled(true);
          }
        });
    Grid header;
    header.Height(46);
    header.Padding({12, 0, 12, 0});
    header.ColumnSpacing(9);
    ColumnDefinition icon_column;
    icon_column.Width({16, GridUnitType::Pixel});
    header.ColumnDefinitions().Append(icon_column);
    header.ColumnDefinitions().Append(ColumnDefinition());
    auto search = Glyph(L"\uE721", 14);
    search.Foreground(style_.secondary());
    search.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        search, Automation::Peers::AccessibilityView::Raw);
    header.Children().Append(search);
    input_.FontSize(13);
    input_.BorderThickness({0, 0, 0, 0});
    input_.Background(style_.clear());
    input_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(input_, 1);
    header.Children().Append(input_);
    input_.TextChanged([this, life = Weak()](auto&&, auto&&) {
      if (!life.expired() && !updating_ && phase_ == Phase::kPreview)
        Filter();
    });
    content_.Children().Append(header);
    Border line;
    line.Height(0.5);
    line.Background(style_.divider());
    content_.Children().Append(line);
    list_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    list_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    rows_.Spacing(2);
    rows_.Padding({4, 4, 4, 4});
    list_.Content(rows_);
    content_.Children().Append(list_);
    empty_.Margin({18, 18, 18, 18});
    empty_.Foreground(style_.secondary());
    empty_.TextWrapping(TextWrapping::Wrap);
    content_.Children().Append(empty_);
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(false);
    popup_.Child(panel_);
  }

  ~FolderPreview() {
    try {
      Abort(false, false);
    } catch (const hresult_error&) {
    }
    lifetime_.reset();
  }

  bool Bind(HWND owner,
            const PinnedFolderCallbacks& callbacks,
            Available available) {
    const bool any = callbacks.query || callbacks.validate ||
                     callbacks.prepare_select || callbacks.commit_select ||
                     callbacks.edit || callbacks.cancel;
    const bool all = callbacks.query && callbacks.validate &&
                     callbacks.prepare_select && callbacks.commit_select &&
                     callbacks.edit && callbacks.cancel;
    if (!owner || callbacks.version != kPinnedFolderVersion ||
        callbacks.size != sizeof(PinnedFolderCallbacks) || !callbacks.context ||
        (any && !all) ||
        (!any && (owner != owner_ || callbacks.context != api_.context)))
      return false;
    const auto weak = Weak();
    Abort(false, false);
    if (weak.expired())
      return false;
    binding_.reset();
    api_ = {};
    prepare_drop_ = nullptr;
    available_ = {};
    owner_ = nullptr;
    if (all) {
      api_ = callbacks;
      owner_ = owner;
      available_ = std::move(available);
      binding_ = std::make_shared<int>(0);
    }
    return true;
  }

  bool BindDrop(HWND owner, void* context, PreparePinnedFolderDrop prepare) {
    if (!bound() || owner != owner_ || context != api_.context || !prepare)
      return false;
    prepare_drop_ = prepare;
    return true;
  }
  bool bound() const { return binding_ != nullptr; }
  bool editing() const {
    return phase_ == Phase::kRename || phase_ == Phase::kIcon;
  }
  TextBox EditField() const {
    if (composing_ || !editing())
      return nullptr;
    return phase_ == Phase::kRename ? rename_ : icon_input_;
  }
  bool active() const { return phase_ != Phase::kIdle; }
  bool CanYieldToClick() const {
    return phase_ == Phase::kPreview && !menu_ && !intent_ && !press_ &&
           !pending_drop_ && !dwell_ && !querying_ && !refreshing_ &&
           !composing_ && root_ &&
           (closing_ || !Within(Input::FocusManager::GetFocusedElement(root_)
                                    .try_as<DependencyObject>(),
                                panel_)) &&
           ResolvePopover(PopoverKind::kClick, PopoverKind::kHover)
               .takes_precedence;
  }
  bool composing() const { return composing_; }
  bool DismissPreview() {
    if (phase_ != Phase::kPreview || menu_ ||
        !ResolvePopover(PopoverKind::kHover, PopoverKind::kNone, composing_)
             .handles_escape)
      return false;
    // The member selection is still provisional until this popup closes.
    if (intent_ || press_ || pending_drop_ || dwell_)
      Abort(false);
    else if (!closing_)
      Close(true);
    return true;
  }
  bool CanYieldToSwipe() const {
    return phase_ == Phase::kPreview && !menu_ && !intent_ && !closing_ &&
           !press_ && !pending_drop_ && !dwell_ && !composing_ && !in_panel_ &&
           input_ && input_.Text().empty();
  }
  // Opened can precede Loaded. Until both have fired the dialog and its
  // dimmer can be listed as open popups without their final children.
  void WatchIconDialog(const ContentDialog& dialog) {
    const auto ready = [this, weak = Weak(), binding = Binding(),
                        serial = serial_](auto&&, auto&&) {
      if (weak.expired() || binding.expired() || serial != serial_)
        return;
      BindIconBackdrop();
      if (Ready()) {
        icon_input_.Focus(FocusState::Programmatic);
        icon_input_.SelectAll();
      }
    };
    dialog.Opened([ready](const ContentDialog& sender, const auto& args) {
      if (sender.IsLoaded())
        ready(sender, args);
      else
        sender.Loaded(ready);
    });
  }

  void BindIconBackdrop() {
    icon_backdrop_ = {};
    if (!dialog_ || !root_ || !dialog_.IsLoaded() ||
        dialog_.XamlRoot() != root_)
      return;
    UIElement backdrop{nullptr};
    bool found_dialog = false;
    for (const auto& popup :
         VisualTreeHelper::GetOpenPopupsForXamlRoot(root_)) {
      const auto child = popup.Child();
      if (child == dialog_)
        found_dialog = true;
      if (!child)
        continue;
      const auto dimmer =
          child.try_as<Microsoft::UI::Xaml::Shapes::Rectangle>();
      if (!dimmer || dimmer.Name() != L"SmokeLayerBackground")
        continue;
      if (backdrop)
        return;
      backdrop = dimmer;
    }
    if (found_dialog && backdrop)
      icon_backdrop_ = make_weak(backdrop);
  }

  bool OwnsPopup(const UIElement& child) const {
    if (popup_ && popup_.IsOpen() && child == panel_)
      return true;
    if (menu_ && menu_.IsOpen()) {
      for (const auto& item : menu_.Items()) {
        if (Within(item, child))
          return true;
        if (const auto submenu = item.try_as<MenuFlyoutSubItem>())
          for (const auto& destination : submenu.Items())
            if (Within(destination, child))
              return true;
      }
    }
    if (dialog_ && phase_ == Phase::kIcon) {
      if (session_ && icon_picker_ && icon_input_ == icon_picker_->emoji &&
          icon_picker_->view.XamlRoot() == root_ &&
          (icon_picker_->OwnsEmojiPopup(child) ||
           (child && child == icon_backdrop_.get() && dialog_.IsLoaded() &&
            child.XamlRoot() == root_)))
        return true;
      DependencyObject current = dialog_;
      while (current) {
        if (current == child)
          return true;
        current = VisualTreeHelper::GetParent(current);
      }
    }
    return false;
  }

  bool CanPresent(std::string_view folder,
                  uint64_t ticket,
                  uint64_t session) const {
    if (!bound() || width_ <= 24 || height_ <= 24 || folder != folder_ ||
        ticket != header_ticket_ ||
        (session ? session != session_ && session != intent_ : !querying_) ||
        !available_ || !available_(false))
      return false;
    if (session && session == intent_ &&
        (!closing_ || phase_ != Phase::kPreview || !popup_.IsOpen()))
      return false;
    const auto source = source_(folder);
    return source && (phase_ != Phase::kPreview || source->collapsed) &&
           source->ticket == ticket && source->button == anchor_.get() &&
           source->button.IsLoaded() && source->button.IsEnabled() &&
           source->button.Visibility() == Visibility::Visible &&
           source->button.XamlRoot() == root_;
  }

  bool CanInvoke(uint64_t session) const {
    return session && session == session_ && !intent_ && !closing_ && !menu_ &&
           CanPresent(folder_, header_ticket_, session) && available_(true);
  }

  void ScheduleExit() {
    const auto current = source_(folder_);
    if (current && current->collapsed && current->ticket == header_ticket_ &&
        current->button == anchor_.get()) {
      StopHover();
      Schedule(*current, 180, false);
    } else {
      Abort(false);
    }
  }

  void RenameCreated(const Source& source) {
    if (active() || !bound())
      return;
    // A newly projected header can arrive before the XAML island has
    // attached it. Query the current ticket after the button is loaded.
    if (!source.button.IsLoaded()) {
      created_loaded_ = source.button.Loaded(
          auto_revoke,
          [this, weak = Weak(), binding = Binding(), id = source.id,
           ticket = source.ticket, button = make_weak(source.button),
           serial = serial_](auto&&, auto&&) {
            if (weak.expired() || binding.expired() || serial != serial_)
              return;
            created_loaded_.revoke();
            const auto current = source_(id);
            if (current && current->ticket == ticket &&
                current->button == button.get() && !current->collapsed)
              RenameCreated(*current);
          });
      return;
    }
    if (Query(source, Phase::kMenu))
      Rename();
  }

  bool FinishDismissal() {
    if (!closing_)
      return true;
    if (intent_ || !session_)
      return false;
    const auto life = Weak();
    const auto binding = Binding();
    Abort(false);
    return !life.expired() && !binding.expired() && !active();
  }

  void Hover(const Source& source, bool inside) {
    if (!bound() || !source.collapsed || active_drag_ || press_ || dwell_ ||
        pending_drop_ || editing() || phase_ == Phase::kMenu || intent_ ||
        querying_ || refreshing_ ||
        (closing_ && (!inside || !FinishDismissal())))
      return;
    if (!inside) {
      // Exit from a previous header must not close its successor.
      if (source.id != hovered_header_)
        return;
      hovered_header_.clear();
      if (phase_ == Phase::kPreview && !in_panel_)
        ScheduleExit();
      else
        StopHover();
      return;
    }
    StopHover();
    hovered_header_ = source.id;
    if (phase_ == Phase::kPreview) {
      if (folder_ != source.id && !composing_)
        Open(source);
    } else {
      Schedule(source, 450, true);
    }
  }

  void BeginDrag() {
    StopHover();
    expired_dwell_ = false;
    active_drag_ = true;
    if (phase_ == Phase::kPreview)
      Abort(false);
  }

  bool ExpiredDwell() const { return active_drag_ && expired_dwell_; }
  bool DwellPresented() const {
    return active_drag_ && dwell_ && !intent_ && !menu_ && session_ &&
           phase_ == Phase::kPreview && popup_.IsOpen();
  }
  bool EscapeMemberDrag() {
    if (!press_ && !pending_drop_)
      return false;
    Abort(false);
    return true;
  }

  void EndDrag() {
    if (!active_drag_)
      return;
    active_drag_ = false;
    StopHover();
    dwell_header_.clear();
    if (dwell_ && !pending_drop_)
      Abort(false);
  }

  // Capture is held by the source row. Enter/exit events on the header
  // cannot stand in for the validated cue under that pointer.
  void Dwell(const std::optional<Source>& source) {
    if (!prepare_drop_ || !active_drag_ || expired_dwell_ || pending_drop_ ||
        (closing_ && (!source || !source->collapsed || !FinishDismissal())))
      return;
    if (source && source->collapsed) {
      if (dwell_header_ == source->id && dwell_ticket_ == source->ticket)
        return;
      StopHover();
      dwell_header_ = source->id;
      dwell_ticket_ = source->ticket;
      if (dwell_ && Showing(source->id))
        return;
      if (dwell_ && phase_ == Phase::kPreview)
        Open(*source);
      else
        Schedule(*source, 450, true);
      return;
    }
    if (dwell_header_.empty() && (!dwell_ || (timer_ && timer_.IsRunning())))
      return;
    dwell_header_.clear();
    StopHover();
    if (dwell_)
      ScheduleExit();
  }

  bool OverPreview(Windows::Foundation::Point point,
                   const std::string& row,
                   uint64_t ticket,
                   bool release) {
    if (!dwell_ || !active_drag_ || !popup_.IsOpen())
      return false;
    const auto local = PanelPoint(point);
    if (!local) {
      ClearLine();
      return false;
    }
    StopHover();
    if (closing_ || !session_)
      return true;
    const auto target = InsertionAt(*local, row, ticket);
    if (release) {
      // Deferred release may arrive after capture is gone. Compare against
      // the painted line now and revalidate after the drag has retired.
      if (target && shown_drop_ == target)
        QueueDrop(*target);
      return true;
    }
    const auto life = Weak();
    const auto serial = serial_;
    const auto session = session_;
    const bool allowed = target && CheckDrop(*target, false);
    if (life.expired() || serial != serial_ || session != session_ ||
        !active_drag_ || !dwell_ || closing_)
      return true;
    if (shown_drop_ != target || !allowed) {
      ClearLine();
      if (allowed) {
        shown_drop_ = target;
        auto button = visuals_.at(target->member).button;
        button.BorderBrush(style_.accent());
        button.BorderThickness(target->after ? Thickness{0, 0, 0, 2}
                                             : Thickness{0, 2, 0, 0});
      }
    }
    return true;
  }

  std::function<std::string(const std::string&)> first_child;
  std::function<void(const std::string&)> rename_child;

  bool BeginBranch(const Source& source) {
    if (!bound() || editing())
      return false;
    const auto weak = Weak();
    const auto binding = Binding();
    Abort(false);
    if (weak.expired() || binding.expired() || !Query(source, Phase::kMenu))
      return false;
    if (data_->rows.front().flags & kPinnedFolderManaged) {
      Abort(false);
      return false;
    }
    return true;
  }

  uint64_t BranchSession() const {
    return phase_ == Phase::kMenu && !menu_ ? session_ : 0;
  }

  bool CanMoveBranch(std::string_view parent) const {
    if (!session_ || phase_ != Phase::kMenu || menu_ || !data_ ||
        data_->rows.empty())
      return false;
    if (parent.empty())
      return data_->rows.front().flags & kPinnedFolderCanPromote;
    return std::ranges::any_of(data_->destinations, [&](const auto& item) {
      return item.first == parent;
    });
  }

  void CommitBranch(PinnedFolderEdit operation, std::string parent = {}) {
    if (phase_ != Phase::kMenu || menu_ || !Ready() ||
        (operation == PinnedFolderEdit::kMove && !CanMoveBranch(parent))) {
      Abort(false);
      return;
    }
    Save(operation, to_hstring(parent));
  }

  void HeaderMenu(const Source& source) {
    if (!bound() || editing())
      return;
    const auto previous_life = Weak();
    const auto previous_binding = Binding();
    Abort(false);
    if (previous_life.expired() || previous_binding.expired())
      return;
    if (!Query(source, Phase::kMenu))
      return;
    if ((data_->rows.front().flags & kPinnedFolderManaged) || !Ready()) {
      Abort(false);
      return;
    }
    const auto serial = serial_;
    const auto weak = Weak();
    const auto binding = Binding();
    MenuFlyout menu;
    menu_ = menu;
    auto choice = std::make_shared<std::optional<PinnedFolderEdit>>();
    auto destination = std::make_shared<std::string>();
    const auto item = [&](const wchar_t* name, PinnedFolderEdit edit) {
      MenuFlyoutItem command;
      command.Text(name);
      command.Click([choice, edit](auto&&, auto&&) { *choice = edit; });
      menu.Items().Append(command);
    };
    if (data_->rows.front().flags & kPinnedFolderCanCreate)
      item(L"New Subfolder", PinnedFolderEdit::kNewSubfolder);
    item(L"Rename…", PinnedFolderEdit::kRename);
    item(L"Change Icon…", PinnedFolderEdit::kIcon);
    MenuFlyoutSubItem moves;
    moves.Text(L"Move Folder to");
    const auto append = [&](const std::string& id, const std::wstring& path) {
      MenuFlyoutItem command;
      command.Text(path);
      command.Click([choice, destination, id](auto&&, auto&&) {
        *destination = id;
        *choice = PinnedFolderEdit::kMove;
      });
      moves.Items().Append(command);
    };
    if (data_->rows.front().flags & kPinnedFolderCanPromote)
      append({}, L"Top Level");
    for (const auto& [id, path] : data_->destinations)
      append(id, path);
    if (moves.Items().Size())
      menu.Items().Append(moves);
    menu.Items().Append(MenuFlyoutSeparator());
    item(L"Remove Folder, Move Contents Up", PinnedFolderEdit::kRemoveKeepPins);
    menu.Opened([this, weak, binding, serial](auto&&, auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_)
        changed_();
    });
    menu.Closed(
        [this, weak, binding, serial, choice, destination](auto&&, auto&&) {
          if (weak.expired() || binding.expired() || serial != serial_)
            return;
          menu_ = nullptr;
          changed_();
          if (weak.expired() || binding.expired() || serial != serial_)
            return;
          if (!*choice) {
            Abort(true);
            return;
          }
          const auto edit = **choice;
          panel_.DispatcherQueue().TryEnqueue(
              [this, weak, binding, serial, edit, destination] {
                if (weak.expired() || binding.expired() || serial != serial_)
                  return;
                if (!Ready()) {
                  Abort(false);
                } else if (edit == PinnedFolderEdit::kRename) {
                  Rename();
                } else if (edit == PinnedFolderEdit::kIcon) {
                  Icon();
                } else if (edit == PinnedFolderEdit::kMove) {
                  CommitBranch(edit, *destination);
                } else {
                  Save(edit, L"");
                }
              });
        });
    try {
      menu.ShowAt(source.button);
    } catch (const hresult_error&) {
      if (!weak.expired() && !binding.expired() && serial == serial_) {
        Abort(false);
        if (!weak.expired() && !binding.expired())
          status_(L"The folder menu could not be opened.");
      }
    }
  }

  void ApplyTheme(Windows::UI::Color surface, ElementTheme theme) {
    outline_.Color(style_.primary().Color());
    panel_.Background(Brush(surface));
    panel_.RequestedTheme(theme);
    try {
      const Windows::UI::ViewManagement::UISettings settings;
      const bool material =
          Microsoft::UI::Composition::SystemBackdrops::
              DesktopAcrylicController::IsSupported() &&
          settings.AdvancedEffectsEnabled() &&
          !Windows::UI::ViewManagement::AccessibilitySettings()
               .HighContrast() &&
          Windows::Foundation::Metadata::ApiInformation::IsPropertyPresent(
              L"Microsoft.UI.Xaml.Controls.Primitives.Popup",
              L"SystemBackdrop");
      if (material) {
        popup_.SystemBackdrop(DesktopAcrylicBackdrop());
        panel_.Background(style_.clear());
      } else if (Windows::Foundation::Metadata::ApiInformation::
                     IsPropertyPresent(
                         L"Microsoft.UI.Xaml.Controls.Primitives.Popup",
                         L"SystemBackdrop")) {
        popup_.SystemBackdrop(nullptr);
      }
    } catch (const hresult_error&) {
      panel_.Background(Brush(surface));
    }
    surface_color_ = surface;
    theme_ = theme;
  }
  void Resize(double width, double height, bool left) {
    width_ = width;
    height_ = height;
    left_ = left;
    if (phase_ == Phase::kPreview && !refreshing_ && !closing_)
      Place();
  }
  void Reposition() {
    if (phase_ == Phase::kPreview && !refreshing_ && !closing_)
      Place();
  }
  void SettleMotion() {
    motion_.Stop();
    if (closing_)
      FinishClose();
    else {
      panel_.Opacity(1);
      offset_.Y(0);
    }
  }
  void SourceChanged() {
    if (!active())
      return;
    const auto source = source_(folder_);
    if (!source || (phase_ == Phase::kPreview && !source->collapsed) ||
        source->button != anchor_.get() || source->ticket != header_ticket_)
      Abort(false);
  }

  void ObserveOutside(const MSG& message) {
    if (phase_ != Phase::kPreview || closing_ ||
        (message.message != WM_LBUTTONDOWN &&
         message.message != WM_RBUTTONDOWN &&
         message.message != WM_MBUTTONDOWN &&
         message.message != WM_XBUTTONDOWN &&
         message.message != WM_POINTERDOWN &&
         message.message != WM_NCLBUTTONDOWN &&
         message.message != WM_NCRBUTTONDOWN))
      return;
    if (!PointInside(panel_, message.pt) &&
        !PointInside(anchor_.get(), message.pt))
      Close(false);
  }

  void Dismiss(bool restore = false) { Abort(restore); }
  bool Showing(std::string_view id) const {
    return folder_ == id && phase_ == Phase::kPreview && !closing_;
  }
  bool OwnsFocusedPopup(HWND foreground) const {
    if (!bound() || !root_ || !active() || !foreground ||
        foreground == owner_ || !IsWindowVisible(foreground) ||
        !IsWindowEnabled(foreground) ||
        GetAncestor(foreground, GA_ROOTOWNER) != owner_ ||
        GetAncestor(GetFocus(), GA_ROOT) != foreground)
      return false;
    DWORD process = 0;
    wchar_t name[96]{};
    if (GetWindowThreadProcessId(foreground, &process) !=
            GetCurrentThreadId() ||
        process != GetCurrentProcessId() ||
        !GetClassNameW(foreground, name, std::size(name)) ||
        std::wstring_view(name) !=
            L"Microsoft.UI.Content.PopupWindowSiteBridge")
      return false;
    const auto focused = Input::FocusManager::GetFocusedElement(root_)
                             .try_as<DependencyObject>();
    for (const auto& popup :
         VisualTreeHelper::GetOpenPopupsForXamlRoot(root_)) {
      if (OwnsPopup(popup.Child()) && Within(focused, popup.Child()))
        return true;
    }
    return false;
  }

  bool Retire(uint64_t token) {
    if (!token || (token != session_ && token != intent_))
      return false;
    Abort(false, false);
    return true;
  }

  bool Refresh(uint64_t old,
               uint64_t replacement,
               std::span<const PinnedFolderRow> display) {
    if (!old || !replacement || old != session_ || old == replacement ||
        phase_ != Phase::kPreview || closing_ || intent_ || querying_ ||
        refreshing_ || press_ || pending_drop_)
      return false;
    const auto serial = serial_;
    const auto weak = Weak();
    const auto binding = Binding();
    refreshing_ = true;
    Snapshot copied;
    for (const auto& row : display)
      copied.Append(row);
    if (!copied.Valid(folder_) || !SameScope(*data_, copied)) {
      refreshing_ = false;
      return false;
    }
    // Native is visiting: no availability, validation or action callback here.
    const auto previous = data_;
    const auto offset = pending_scroll_.value_or(list_.VerticalOffset());
    ClearLine();
    data_ = std::make_shared<Snapshot>(std::move(copied));
    session_ = replacement;
    try {
      UpdateRows(previous.get());
      if (weak.expired() || binding.expired())
        return false;
      if (serial == serial_)
        RestoreScrollAfterLayout(offset);
    } catch (const hresult_error&) {
      if (!weak.expired() && !binding.expired() && serial == serial_)
        Abort(false, false);
      return false;
    }
    if (weak.expired() || binding.expired())
      return false;
    const bool current = serial == serial_ && phase_ == Phase::kPreview &&
                         session_ == replacement && !closing_;
    refreshing_ = false;
    return current;
  }

 private:
  friend struct SidebarSpacesTest;
  enum class Phase { kIdle, kPreview, kMenu, kRename, kIcon };
  struct Item {
    std::string id, container, profile;
    std::wstring title, url, icon, return_url;
    uint32_t flags = 0;
    std::optional<double> visited;
    bool cache_available = false;
    std::vector<uint8_t> live, saved;
  };
  struct Snapshot {
    std::vector<Item> rows;
    std::vector<std::pair<std::string, std::wstring>> destinations;
    bool invalid = false;
    size_t image_bytes = 0;
    void Append(const PinnedFolderRow& row) noexcept {
      try {
        if (invalid || !row.id || !row.container_id || !row.profile_id ||
            !row.title || !row.url || !row.icon || !row.return_url ||
            !UUID(row.id) || !UUID(row.container_id) || !UUID(row.profile_id) ||
            (row.flags & ~kPinnedFolderFlags) || row.has_visited > 1 ||
            row.favicon_available > 1 || !std::isfinite(row.visited_seconds) ||
            (!row.has_visited && row.visited_seconds != 0) ||
            (row.has_visited && (row.visited_seconds < -62135596800.0 ||
                                 row.visited_seconds > 253402300799.0)) ||
            row.live_image_size > kPinnedFolderImageByteLimit ||
            row.saved_image_size > kPinnedFolderImageByteLimit ||
            (row.live_image_size && !row.live_image) ||
            (row.saved_image_size && !row.saved_image) ||
            (!row.favicon_available && row.saved_image_size)) {
          invalid = true;
          return;
        }
        if (row.kind == PinnedFolderRowKind::kDestination) {
          if (rows.empty() || rows.front().id != row.container_id ||
              rows.front().profile != row.profile_id ||
              rows.front().id == row.id || row.flags || row.has_visited ||
              row.favicon_available || row.live_image_size ||
              row.saved_image_size || *row.url || *row.icon ||
              *row.return_url || (rows.front().flags & kPinnedFolderManaged)) {
            invalid = true;
            return;
          }
          destinations.emplace_back(row.id, row.title);
          return;
        }
        const bool header = rows.empty();
        if ((header ? row.kind != PinnedFolderRowKind::kFolder
                    : row.kind != PinnedFolderRowKind::kMember) ||
            (header && ((row.flags &
                         ~(kPinnedFolderCollapsed | kPinnedFolderManaged |
                           kPinnedFolderCanCreate | kPinnedFolderCanPromote)) ||
                        *row.url || row.has_visited || row.favicon_available ||
                        row.live_image_size || row.saved_image_size ||
                        *row.return_url)) ||
            (!header && ((row.flags &
                          (kPinnedFolderCollapsed | kPinnedFolderManaged |
                           kPinnedFolderCanCreate | kPinnedFolderCanPromote)) ||
                         !(row.flags & kPinnedFolderPinned))) ||
            std::ranges::any_of(
                rows, [&](const Item& item) { return item.id == row.id; })) {
          invalid = true;
          return;
        }
        image_bytes += row.live_image_size + row.saved_image_size;
        if (image_bytes > 64 * kPinnedFolderImageByteLimit) {
          invalid = true;
          return;
        }
        Item item{row.id,  row.container_id, row.profile_id, row.title,
                  row.url, row.icon,         row.return_url, row.flags};
        if (row.has_visited)
          item.visited = row.visited_seconds;
        item.cache_available = row.favicon_available != 0;
        if (row.live_image_size)
          item.live.assign(row.live_image,
                           row.live_image + row.live_image_size);
        if (row.saved_image_size)
          item.saved.assign(row.saved_image,
                            row.saved_image + row.saved_image_size);
        rows.push_back(std::move(item));
      } catch (...) {
        invalid = true;
      }
    }
    bool Valid(std::string_view folder) const {
      return !invalid && !rows.empty() && rows[0].id == folder &&
             std::ranges::all_of(
                 rows.begin() + 1, rows.end(),
                 [&](const Item& row) { return row.container == folder; });
    }
  };
  struct RowVisual {
    Button button{nullptr};
    Grid label{nullptr};
    TextBlock title{nullptr}, detail{nullptr};
    FrameworkElement icon{nullptr};
  };

  static bool Within(DependencyObject element, const DependencyObject& root) {
    while (element) {
      if (element == root)
        return true;
      element = VisualTreeHelper::GetParent(element);
    }
    return false;
  }
  std::weak_ptr<int> Weak() const { return lifetime_; }
  std::weak_ptr<int> Binding() const { return binding_; }
  static bool UUID(std::string_view value) {
    if (value.size() != 36)
      return false;
    for (size_t i = 0; i < value.size(); ++i) {
      const char c = value[i];
      if (i == 8 || i == 13 || i == 18 || i == 23) {
        if (c != '-')
          return false;
      } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
                   (c >= 'A' && c <= 'F'))) {
        return false;
      }
    }
    return true;
  }
  static bool SameScope(const Snapshot& a, const Snapshot& b) {
    return a.rows.size() == b.rows.size() &&
           std::ranges::equal(a.rows, b.rows, [](const Item& x, const Item& y) {
             return x.id == y.id && x.container == y.container &&
                    x.profile == y.profile && x.url == y.url &&
                    (x.flags & ~kPinnedFolderSelectAvailable) ==
                        (y.flags & ~kPinnedFolderSelectAvailable);
           });
  }
  bool Query(const Source& source, Phase phase) {
    if (!bound() || !source.button || !source.button.XamlRoot())
      return false;
    StopHover();
    folder_ = source.id;
    header_ticket_ = source.ticket;
    anchor_ = make_weak(source.button);
    root_ = source.button.XamlRoot();
    phase_ = phase;
    ++serial_;
    const auto serial = serial_;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto api = api_;
    const auto owner = owner_;
    source_unloaded_ = source.button.Unloaded(
        auto_revoke, [this, weak, binding, serial](auto&&, auto&&) {
          if (!weak.expired() && !binding.expired() && serial == serial_)
            Abort(false);
        });
    querying_ = true;
    Snapshot copied;
    const auto session =
        api.query(api.context, owner, folder_.c_str(), header_ticket_, &copied,
                  [](void* context, const PinnedFolderRow& row) {
                    static_cast<Snapshot*>(context)->Append(row);
                  });
    if (weak.expired() || binding.expired())
      return false;
    querying_ = false;
    if (serial != serial_ || !session || !copied.Valid(source.id)) {
      if (session)
        api.cancel(api.context, owner, session, false);
      if (serial == serial_)
        Reset();
      return false;
    }
    data_ = std::make_shared<Snapshot>(std::move(copied));
    session_ = session;
    if (!ValidSession()) {
      Abort(false);
      return false;
    }
    return true;
  }

  bool ValidSession() const {
    if (querying_ || refreshing_ ||
        !CanPresent(folder_, header_ticket_, session_))
      return false;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto session = session_;
    const bool valid = api_.validate(api_.context, owner_, session);
    return !weak.expired() && !binding.expired() && serial == serial_ &&
           session == session_ && valid;
  }

  bool Ready() const {
    return !pending_drop_ && !press_ && !dwell_ && CanInvoke(session_) &&
           ValidSession();
  }

  void Open(const Source& source) {
    const auto previous_life = Weak();
    const auto previous_binding = Binding();
    const bool reuse = Showing(folder_) && popup_.IsOpen() && !intent_ &&
                       source.button.XamlRoot() == root_;
    if (reuse) {
      // Each manager column can hold multiple sessions. Explicitly release
      // the old one, while retaining the mounted panel across the swap.
      const auto previous_serial = serial_;
      StopHover();
      closed_.revoke();
      source_unloaded_.revoke();
      scroll_layout_.revoke();
      pending_scroll_.reset();
      const auto old = std::exchange(session_, 0);
      if (old)
        api_.cancel(api_.context, owner_, old, false);
      if (previous_life.expired() || previous_binding.expired() ||
          previous_serial != serial_)
        return;
      in_panel_ = false;
      SettleMotion();
      FocusSearchIfCurrent(FocusedResult());
      if (previous_life.expired() || previous_binding.expired() ||
          previous_serial != serial_)
        return;
      if (!popup_.IsOpen() || !source.button.XamlRoot()) {
        Abort(false);
        return;
      }
    } else if (active()) {
      Abort(false);
    }
    if (previous_life.expired() || previous_binding.expired())
      return;
    if (!source.collapsed || !Query(source, Phase::kPreview)) {
      if (reuse && !previous_life.expired() && !previous_binding.expired() &&
          !active() && popup_.IsOpen())
        popup_.IsOpen(false);
      return;
    }
    dwell_ = active_drag_;
    if (!(data_->rows.front().flags & kPinnedFolderCollapsed) ||
        (dwell_ && (data_->rows.front().flags & kPinnedFolderManaged))) {
      Abort(false);
      return;
    }
    if (visual_generation_ == UINT64_MAX) {
      Abort(false);
      return;
    }
    ++visual_generation_;
    ClearLine();
    WatchComposition(input_, Phase::kPreview);
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    updating_ = true;
    input_.Text(L"");
    updating_ = false;
    UpdateRows();
    if (weak.expired() || binding.expired() || serial != serial_)
      return;
    if (!reuse) {
      popup_.XamlRoot(root_);
      motion_.Prepare(panel_, offset_);
    }
    panel_.IsHitTestVisible(!dwell_);
    RestoreScrollAfterLayout(0);
    Name(panel_, hstring(L"Folder " + data_->rows[0].title));
    // Hover does not take the page's caret. A deliberate click or Tab can
    // still put focus in search or on a member.
    closed_ = popup_.Closed(
        auto_revoke, [this, weak, binding, serial](auto&&, auto&&) {
          if (!weak.expired() && !binding.expired() && serial == serial_)
            OnClosed();
        });
    Place();
    if (weak.expired() || binding.expired() || serial != serial_)
      return;
    if (!reuse)
      popup_.IsOpen(true);
    if (weak.expired() || binding.expired() || serial != serial_)
      return;
    changed_();
    if (weak.expired() || binding.expired() || serial != serial_)
      return;
    if (popup_.IsConstrainedToRootBounds()) {
      Abort(false);
      return;
    }
    if (!reuse)
      motion_.Play(panel_, offset_, true, [] {});
  }

  // Shrinking the filtered list must not recenter the search field out
  // from under a stationary pointer and start the hover dismissal timer.
  // Reserve the unfiltered height for positioning only. The panel still
  // sizes to the results and the shared fitter handles viewport changes.
  double PlacementHeight(double measured, bool filtering) {
    if (!filtering)
      unfiltered_height_ = measured;
    return std::max(measured, unfiltered_height_);
  }

  void Place() {
    if (placing_ || phase_ != Phase::kPreview || closing_ || querying_)
      return;
    const auto weak = Weak();
    const auto serial = serial_;
    placing_ = true;
    try {
      const auto fit = [&](double width, double height) {
        return FitPopover(
            left_ ? PopoverEdge::kTrailing : PopoverEdge::kLeading,
            anchor_.get(), root_, width_, height_, width, height);
      };
      const auto limit = fit(240, height_);
      if (!limit) {
        Abort(false);
        return;
      }
      panel_.Width(limit->width);
      panel_.MaxHeight(limit->height);
      panel_.Measure({static_cast<float>(limit->width),
                      static_cast<float>(limit->height)});
      if (weak.expired() || serial != serial_)
        return;
      const auto frame = fit(
          limit->width,
          PlacementHeight(panel_.DesiredSize().Height, !input_.Text().empty()));
      if (!frame) {
        Abort(false);
        return;
      }
      popup_.HorizontalOffset(frame->x);
      popup_.VerticalOffset(frame->y);
      if (!weak.expired() && serial == serial_)
        placing_ = false;
    } catch (const hresult_error&) {
      if (!weak.expired() && serial == serial_)
        Abort(false);
    }
  }

  bool PointInside(const FrameworkElement& element, POINT point) const {
    if (!element || !root_ || element.XamlRoot() != root_ ||
        !element.IsLoaded())
      return false;
    Windows::Foundation::Rect bounds;
    if (element == panel_) {
      bounds = {static_cast<float>(popup_.HorizontalOffset()),
                static_cast<float>(popup_.VerticalOffset()),
                static_cast<float>(panel_.ActualWidth()),
                static_cast<float>(panel_.ActualHeight())};
    } else {
      bounds =
          element.TransformToVisual(root_.Content().as<UIElement>())
              .TransformBounds({0, 0, static_cast<float>(element.ActualWidth()),
                                static_cast<float>(element.ActualHeight())});
    }
    POINT origin{};
    if (!owner_ || !ClientToScreen(owner_, &origin))
      return false;
    const double scale = root_.RasterizationScale();
    const double x = (point.x - origin.x) / scale;
    const double y = (point.y - origin.y) / scale;
    return x >= bounds.X && x < bounds.X + bounds.Width && y >= bounds.Y &&
           y < bounds.Y + bounds.Height;
  }

  void StopHover() {
    ++hover_serial_;
    if (timer_)
      timer_.Stop();
    timer_tick_.revoke();
  }
  void FinishHover(const std::string& id,
                   uint64_t ticket,
                   const Button& anchor,
                   bool open) {
    const auto source = source_(id);
    if (open && anchor && source && source->ticket == ticket &&
        source->button == anchor && source->collapsed) {
      Open(*source);
      return;
    }
    // A replacement header can disappear, expand or change identity during
    // the delay. Its cancelled open must still retire the previous preview.
    if (phase_ == Phase::kPreview && !intent_ && !in_panel_ && !closing_)
      Close(true);
  }
  void Schedule(const Source& source, int delay, bool open) {
    const auto queue = source.button.DispatcherQueue();
    if (!queue)
      return;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = hover_serial_;
    const auto anchor = make_weak(source.button);
    const auto id = source.id;
    const auto ticket = source.ticket;
    if (!timer_) {
      timer_ = queue.CreateTimer();
      timer_.IsRepeating(false);
    }
    timer_.Interval(std::chrono::milliseconds(delay));
    timer_tick_ = timer_.Tick(auto_revoke, [this, weak, binding, serial, anchor,
                                            id, ticket, open](auto&&, auto&&) {
      if (weak.expired() || binding.expired() || serial != hover_serial_)
        return;
      try {
        FinishHover(id, ticket, anchor.get(), open);
      } catch (const hresult_error&) {
        if (!weak.expired() && !binding.expired()) {
          Abort(false);
          if (!weak.expired() && !binding.expired())
            status_(L"The folder preview could not be opened.");
        }
      }
    });
    timer_.Start();
  }

  static bool Contains(const std::wstring& text, const hstring& query) {
    return query.empty() ||
           FindNLSStringEx(LOCALE_NAME_USER_DEFAULT,
                           FIND_FROMSTART | NORM_IGNORECASE, text.c_str(),
                           static_cast<int>(text.size()), query.c_str(),
                           static_cast<int>(query.size()), nullptr, nullptr,
                           nullptr, 0) >= 0;
  }
  static std::wstring Detail(const Item& item) {
    if (!item.visited) {
      try {
        const auto host = Windows::Foundation::Uri(item.url).Host();
        return host.empty() ? L"Not opened yet" : std::wstring(host);
      } catch (const hresult_error&) {
        return L"Not opened yet";
      }
    }
    return RelativeAge(*item.visited);
  }

  struct FocusedMember {
    Button button{nullptr};
    DependencyObject element{nullptr};
  };
  FocusedMember FocusedResult() const {
    if (root_) {
      const auto focused = Input::FocusManager::GetFocusedElement(root_)
                               .try_as<DependencyObject>();
      for (const auto& [id, visual] : visuals_)
        if (Within(focused, visual.button))
          return {visual.button, focused};
    }
    return {};
  }
  Control FilteredFocusTarget(const Button& focused,
                              std::span<const UIElement> visible) const {
    if (!focused)
      return nullptr;
    return focused.IsEnabled() &&
                   std::ranges::find(visible, focused.as<UIElement>()) !=
                       visible.end()
               ? focused.as<Control>()
               : input_.as<Control>();
  }
  void Navigate(Windows::System::VirtualKey key) {
    using Key = Windows::System::VirtualKey;
    if (!Ready())
      return;
    const auto current = FocusedResult().button;
    if (!current && input_.FocusState() == FocusState::Unfocused)
      return;
    std::vector<std::string> enabled;
    for (const auto& id : matches_) {
      const auto& button = visuals_.at(id).button;
      if (button.IsEnabled())
        enabled.push_back(id);
    }
    const auto position = std::ranges::find_if(enabled, [&](const auto& id) {
      return visuals_.at(id).button == current;
    });
    if (enabled.empty() || (current && position == enabled.end()))
      return;
    if (key == Key::Enter) {
      const auto id = current ? *position : enabled.front();
      Choose(id);
      return;
    }
    if (key == Key::Up && position == enabled.begin()) {
      input_.Focus(FocusState::Keyboard);
      return;
    }
    if (key == Key::Down && current && position + 1 == enabled.end())
      return;
    const auto& id = key == Key::Up ? *(position - 1)
                     : current      ? *(position + 1)
                                    : enabled.front();
    const auto button = visuals_.at(id).button;
    if (button.Focus(FocusState::Keyboard) && button.IsLoaded())
      button.StartBringIntoView();
  }
  void FocusSearchIfCurrent(const FocusedMember& focused) {
    const auto foreground = GetForegroundWindow();
    if (foreground != owner_ && !OwnsFocusedPopup(foreground))
      return;
    if (root_ && focused.element && input_.IsLoaded() && input_.IsEnabled() &&
        Input::FocusManager::GetFocusedElement(root_) == focused.element)
      input_.Focus(FocusState::Programmatic);
  }
  static double ClampScrollOffset(double offset, double maximum) {
    return std::isfinite(offset) && std::isfinite(maximum) && maximum >= 0
               ? std::clamp(offset, 0.0, maximum)
               : 0;
  }
  void RestoreScrollAfterLayout(double offset) {
    scroll_layout_.revoke();
    pending_scroll_ = offset;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto session = session_;
    scroll_layout_ = list_.LayoutUpdated(
        auto_revoke, [this, weak, binding, serial, session](auto&&, auto&&) {
          if (weak.expired() || binding.expired() || serial != serial_ ||
              session != session_ || phase_ != Phase::kPreview || closing_)
            return;
          const auto offset = pending_scroll_;
          scroll_layout_.revoke();
          pending_scroll_.reset();
          if (offset)
            list_.ChangeView(
                nullptr,
                box_value(ClampScrollOffset(*offset, list_.ScrollableHeight()))
                    .as<Windows::Foundation::IReference<double>>(),
                nullptr, true);
        });
    list_.InvalidateMeasure();
  }

  void UpdateRows(const Snapshot* previous = nullptr) {
    const auto focused = FocusedResult();
    const auto data = data_;
    const auto weak = Weak();
    const auto serial = serial_;
    std::vector<SidebarFaviconDisplay> images;
    for (size_t i = 1; i < data->rows.size(); ++i) {
      const auto& row = data->rows[i];
      images.push_back({row.id.c_str(), 0, visual_generation_, row.icon.c_str(),
                        row.live.data(), row.live.size(), row.saved.data(),
                        row.saved.size()});
    }
    if (!icons_.Replace(images, [](const auto&) { return true; }))
      throw_hresult(E_INVALIDARG);
    if (weak.expired() || serial != serial_)
      return;
    std::set<std::string> retained;
    for (size_t i = 1; i < data->rows.size(); ++i) {
      if (weak.expired() || serial != serial_)
        return;
      const auto& row = data->rows[i];
      retained.insert(row.id);
      auto& visual = visuals_[row.id];
      const bool fresh = !visual.button;
      if (fresh) {
        visual.button = style_.MakeButton(hstring(row.title));
        visual.button.Height(44);
        visual.button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
        visual.button.CornerRadius(Radius(11));
        visual.label = Grid();
        ColumnDefinition leading;
        leading.Width({25, GridUnitType::Pixel});
        visual.label.ColumnDefinitions().Append(leading);
        visual.label.ColumnDefinitions().Append(ColumnDefinition());
        StackPanel text;
        text.VerticalAlignment(VerticalAlignment::Center);
        visual.title = TextBlock();
        visual.title.FontSize(13);
        visual.title.TextTrimming(TextTrimming::CharacterEllipsis);
        visual.detail = TextBlock();
        visual.detail.FontSize(11);
        visual.detail.Foreground(style_.secondary());
        visual.detail.TextTrimming(TextTrimming::CharacterEllipsis);
        text.Children().Append(visual.title);
        text.Children().Append(visual.detail);
        Grid::SetColumn(text, 1);
        visual.label.Children().Append(text);
        visual.button.Content(visual.label);
        BindMemberPointer(visual.label, row.id);
        visual.button.Click([this, life = Weak(), id = row.id,
                             button = make_weak(visual.button)](auto&&,
                                                                auto&&) {
          if (life.expired() || refreshing_ || querying_)
            return;
          const auto found = visuals_.find(id);
          if (found != visuals_.end() && found->second.button == button.get() &&
              found->second.button.IsLoaded() &&
              std::ranges::find(matches_, id) != matches_.end())
            Choose(id);
        });
      }
      const auto old =
          previous ? std::ranges::find(previous->rows, row.id, &Item::id)
                   : data->rows.end();
      const bool same_icon = previous && old != previous->rows.end() &&
                             old->icon == row.icon && old->live == row.live &&
                             old->saved == row.saved;
      if (fresh || !same_icon) {
        const auto icon = icons_.Make(row.id, 0, visual_generation_, row.icon,
                                      16, style_.secondary());
        icon.VerticalAlignment(VerticalAlignment::Center);
        if (visual.icon) {
          uint32_t index = 0;
          if (visual.label.Children().IndexOf(visual.icon, index))
            visual.label.Children().RemoveAt(index);
        }
        visual.icon = icon;
        visual.label.Children().Append(icon);
      }
      visual.title.Text((row.return_url.empty() ? L"" : L"/ ") + row.title);
      visual.title.FontWeight(row.flags & kPinnedFolderSelected
                                  ? Windows::UI::Text::FontWeights::Medium()
                                  : Windows::UI::Text::FontWeights::Normal());
      visual.detail.Text(Detail(row));
      visual.button.Background(row.flags & kPinnedFolderSelected
                                   ? style_.selected()
                                   : style_.clear());
      const bool enabled = (row.flags & kPinnedFolderSelectAvailable) != 0;
      if (!enabled && focused.button == visual.button) {
        FocusSearchIfCurrent(focused);
        if (weak.expired() || serial != serial_)
          return;
      }
      visual.button.IsEnabled(enabled);
      Name(visual.button, hstring(row.title + L", " + Detail(row)));
      Automation::AutomationProperties::SetItemStatus(
          visual.button, row.flags & kPinnedFolderSelected ? L"Selected" : L"");
      ToolTipService::SetToolTip(visual.button, box_value(hstring(row.url)));
    }
    std::erase_if(visuals_, [&](const auto& value) {
      return !retained.contains(value.first);
    });
    input_.PlaceholderText(hstring(L"Search " + data->rows[0].title + L"…"));
    Name(input_, hstring(L"Search " + data->rows[0].title));
    Filter(focused);
  }

  void Filter() { Filter(FocusedResult()); }
  void Filter(const FocusedMember& focused) {
    if (data_->rows.empty())
      return;
    const auto weak = Weak();
    const auto serial = serial_;
    matches_.clear();
    std::vector<UIElement> next;
    const auto query = input_.Text();
    for (size_t i = 1; i < data_->rows.size(); ++i) {
      const auto& row = data_->rows[i];
      if (!Contains(row.title, query) && !Contains(row.url, query))
        continue;
      matches_.push_back(row.id);
      next.push_back(visuals_.at(row.id).button);
    }
    if (FilteredFocusTarget(focused.button, next) == input_) {
      FocusSearchIfCurrent(focused);
      if (weak.expired() || serial != serial_)
        return;
    }
    // Filtering preserves order: remove nonmatches first, so reconciliation
    // never unmounts a retained focused row merely to change its index.
    for (uint32_t index = rows_.Children().Size(); index > 0; --index)
      if (std::ranges::find(next, rows_.Children().GetAt(index - 1)) ==
          next.end())
        rows_.Children().RemoveAt(index - 1);
    ReconcileSidebarChildren(rows_, next);
    list_.Height(std::min(266.0, matches_.size() * 46.0 + 8));
    list_.Visibility(matches_.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
    empty_.Text(query.empty() ? L"This folder is empty" : L"No matching tabs");
    empty_.Visibility(matches_.empty() ? Visibility::Visible
                                       : Visibility::Collapsed);
    // Data can refresh while detached. Open validates and positions the
    // anchor before mounting, and only live previews need repositioning.
    if (popup_.IsOpen())
      Place();
  }

  struct MemberPress {
    std::string id;
    uint32_t pointer;
    Windows::Foundation::Point origin;
    uint64_t session;
    weak_ref<Grid> source;
    bool dragging = false;
  };

  static bool Moved(Windows::Foundation::Point from,
                    Windows::Foundation::Point to) {
    return std::hypot(to.X - from.X, to.Y - from.Y) >= 5;
  }
  Windows::Foundation::Point MemberPoint(
      const Input::PointerRoutedEventArgs& args) const {
    auto point = args.GetCurrentPoint(panel_).Position();
    point.X += static_cast<float>(popup_.HorizontalOffset());
    point.Y += static_cast<float>(popup_.VerticalOffset());
    return point;
  }

  std::optional<Windows::Foundation::Point> PanelPoint(
      Windows::Foundation::Point point) const {
    point.X -= static_cast<float>(popup_.HorizontalOffset());
    point.Y -= static_cast<float>(popup_.VerticalOffset());
    if (point.X < 0 || point.X >= panel_.ActualWidth() || point.Y < 0 ||
        point.Y >= panel_.ActualHeight())
      return std::nullopt;
    return point;
  }

  std::optional<Drop> InsertionAt(Windows::Foundation::Point point,
                                  const std::string& row,
                                  uint64_t ticket) const {
    const auto bounds = [&](const FrameworkElement& element) {
      return element.TransformToVisual(panel_).TransformBounds(
          {0, 0, static_cast<float>(element.ActualWidth()),
           static_cast<float>(element.ActualHeight())});
    };
    const auto clip = bounds(list_);
    if (point.Y < clip.Y || point.Y >= clip.Y + clip.Height)
      return std::nullopt;
    for (const auto& id : matches_) {
      const auto& button = visuals_.at(id).button;
      const auto frame = bounds(button);
      if (button.IsEnabled() && point.X >= frame.X &&
          point.X < frame.X + frame.Width && point.Y >= frame.Y &&
          point.Y < frame.Y + frame.Height)
        return Drop{id, row, ticket, true,
                    point.Y >= frame.Y + frame.Height / 2};
    }
    return std::nullopt;
  }

  void ClearLine() {
    const auto previous = std::exchange(shown_drop_, std::nullopt);
    if (!previous)
      return;
    if (previous->incoming) {
      const auto row = visuals_.find(previous->member);
      if (row != visuals_.end()) {
        row->second.button.BorderThickness({});
        row->second.button.BorderBrush(style_.clear());
      }
    } else if (cue_) {
      cue_(std::nullopt);
    }
  }

  uint64_t CheckDrop(const Drop& drop, bool prepare) const {
    if (!prepare_drop_ || !session_ || !data_ || intent_ || refreshing_ ||
        querying_ || composing_ || closing_ || phase_ != Phase::kPreview ||
        data_->rows.empty() ||
        !(data_->rows.front().flags & kPinnedFolderCollapsed) ||
        (data_->rows.front().flags & kPinnedFolderManaged) ||
        std::ranges::find(matches_, drop.member) == matches_.end())
      return 0;
    return prepare_drop_(api_.context, owner_, session_, drop.member.c_str(),
                         drop.row.c_str(), drop.ticket, drop.incoming,
                         drop.after, prepare);
  }

  void QueueDrop(Drop drop) {
    StopHover();
    const auto weak = Weak();
    pending_drop_ = true;
    const auto queue = panel_.DispatcherQueue();
    if (!queue || !queue.TryEnqueue([this, weak, serial = serial_,
                                     session = session_, drop] {
          if (weak.expired() || serial != serial_ || !pending_drop_)
            return;
          // Keep Escape armed during native validation, which can reenter
          // this presentation or publish a different folder session.
          const auto api = api_;
          const auto owner = owner_;
          const auto binding = Binding();
          const auto intent =
              session == session_ && !GetCapture() && !press_ && !active_drag_
                  ? CheckDrop(drop, true)
                  : 0;
          if (weak.expired() || binding.expired())
            return;
          if (serial != serial_ || session != session_ || !pending_drop_) {
            if (serial == serial_ && pending_drop_) {
              pending_drop_ = false;
              Abort(false);
            }
            if (intent && !binding.expired())
              api.cancel(api.context, owner, intent, false);
            return;
          }
          pending_drop_ = false;
          if (!intent) {
            Abort(false);
            return;
          }
          ClearLine();
          intent_ = intent;
          session_ = 0;
          Close(false);
        }))
      Abort(false);
  }

  void ClearPress() {
    const auto old = std::exchange(press_, std::nullopt);
    if (!old)
      return;
    ClearLine();
    if (const auto source = old->source.get()) {
      source.Opacity(1);
      source.ReleasePointerCaptures();
    }
  }

  void BindMemberPointer(const Grid& label, const std::string& id) {
    if (!prepare_drop_ || !target_ ||
        (data_->rows.front().flags & kPinnedFolderManaged))
      return;
    label.Background(style_.clear());
    label.PointerPressed([this, life = Weak(), id](
                             const auto& sender,
                             const Input::PointerRoutedEventArgs& args) {
      if (life.expired() || press_ || composing_ || closing_ || active_drag_ ||
          pending_drop_ || querying_ || refreshing_ ||
          phase_ != Phase::kPreview || intent_ || !session_ ||
          args.Pointer().PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Mouse)
        return;
      const auto source = sender.template as<Grid>();
      const auto found = visuals_.find(id);
      const auto serial = serial_;
      const auto session = session_;
      const auto point = MemberPoint(args);
      if (found == visuals_.end() || found->second.label != source ||
          !args.GetCurrentPoint(source).Properties().IsLeftButtonPressed() ||
          !source.CapturePointer(args.Pointer()))
        return;
      if (life.expired() || serial != serial_ || session != session_ ||
          closing_) {
        source.ReleasePointerCapture(args.Pointer());
        return;
      }
      StopHover();
      press_ = MemberPress{id, args.Pointer().PointerId(), point, session_,
                           make_weak(source)};
      args.Handled(true);
    });
    label.PointerMoved([this, life = Weak()](
                           auto&&, const Input::PointerRoutedEventArgs& args) {
      if (life.expired() || !press_ ||
          press_->pointer != args.Pointer().PointerId())
        return;
      args.Handled(true);
      const auto point = MemberPoint(args);
      const auto source = press_->source.get();
      if (!source ||
          !args.GetCurrentPoint(source).Properties().IsLeftButtonPressed()) {
        Abort(false);
        return;
      }
      if (!press_->dragging) {
        if (!Moved(press_->origin, point))
          return;
        press_->dragging = true;
        source.Opacity(.35);
      }
      const auto serial = serial_;
      const auto drop = Outgoing(point);
      const bool valid = drop && CheckDrop(*drop, false);
      if (life.expired() || serial != serial_ || !press_)
        return;
      ClearLine();
      if (valid) {
        shown_drop_ = drop;
        cue_(drop);
      }
    });
    label.PointerReleased(
        [this, life = Weak()](auto&&,
                              const Input::PointerRoutedEventArgs& args) {
          if (life.expired() || !press_ ||
              press_->pointer != args.Pointer().PointerId())
            return;
          args.Handled(true);
          const auto point = MemberPoint(args);
          const auto press = *press_;
          const auto source = press.source.get();
          const auto serial = serial_;
          const bool current =
              source && press.session == session_ && !closing_ &&
              !args.GetCurrentPoint(source).Properties().IsLeftButtonPressed();
          const auto drop =
              current && press.dragging ? Outgoing(point) : std::nullopt;
          const bool move = drop && drop == shown_drop_;
          const auto local = current ? args.GetCurrentPoint(source).Position()
                                     : Windows::Foundation::Point{};
          const bool click = current && !press.dragging && local.X >= 0 &&
                             local.X < source.ActualWidth() && local.Y >= 0 &&
                             local.Y < source.ActualHeight() &&
                             !Moved(press.origin, point) && PanelPoint(point);
          ClearPress();
          if (life.expired() || serial != serial_)
            return;
          if (move)
            QueueDrop(*drop);
          else if (click)
            Choose(press.id);
          else
            Abort(false);
        });
    const auto cancel = [this, life = Weak()](
                            auto&&, const Input::PointerRoutedEventArgs& args) {
      if (!life.expired() && press_ &&
          press_->pointer == args.Pointer().PointerId())
        Abort(false);
    };
    label.PointerCanceled(cancel);
    label.PointerCaptureLost(cancel);
  }

  std::optional<Drop> Outgoing(Windows::Foundation::Point point) const {
    if (PanelPoint(point))
      return std::nullopt;
    return target_(press_->id, point);
  }

  void Choose(const std::string& id) {
    if (!Ready())
      return;
    const auto data = data_;
    const auto row = std::ranges::find(data->rows, id, &Item::id);
    if (row == data->rows.end() || !(row->flags & kPinnedFolderSelectAvailable))
      return;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto api = api_;
    const auto owner = owner_;
    const auto intent =
        api.prepare_select(api.context, owner, session_, id.c_str());
    if (weak.expired() || binding.expired())
      return;
    if (serial != serial_ || !intent) {
      if (intent)
        api.cancel(api.context, owner, intent, false);
      return;
    }
    intent_ = intent;
    session_ = 0;
    Close(false);
  }
  // An accepted edit may synchronously republish rows and retire this
  // session. Resolve the header again after the editor has unmounted.
  void RestoreHeader(const std::string& id,
                     const ContentDialog& closing = nullptr) {
    if (closing && closing.IsLoaded()) {
      // Hide can start a transition. The modal popup still owns focus until
      // it unloads, even though the edit has already been published.
      closing.Unloaded([this, weak = Weak(), binding = Binding(),
                        generation = serial_, id](auto&&, auto&&) {
        if (!weak.expired() && !binding.expired() && generation == serial_)
          RestoreHeader(id);
      });
      return;
    }
    panel_.DispatcherQueue().TryEnqueue(
        [this, weak = Weak(), binding = Binding(), generation = serial_, id] {
          if (weak.expired() || binding.expired() || generation != serial_ ||
              active() || GetForegroundWindow() != owner_ || !available_ ||
              !available_(true))
            return;
          const auto source = source_(id);
          if (source && source->button.IsLoaded() &&
              source->button.IsEnabled() &&
              source->button.Visibility() == Visibility::Visible)
            source->button.Focus(FocusState::Programmatic);
        });
  }

  void CancelHeaderEdit() {
    const auto id = folder_;
    const auto weak = Weak();
    const auto binding = Binding();
    Abort(false);
    if (!weak.expired() && !binding.expired())
      RestoreHeader(id);
  }

  void Rename() {
    const auto source = source_(folder_);
    if (!source || !source->label || !source->title || !Ready()) {
      Abort(false);
      return;
    }
    phase_ = Phase::kRename;
    rename_ = style_.InlineTitle(hstring(data_->rows[0].title),
                                 source->title.FontWeight());
    Name(rename_, L"Folder name");
    WatchComposition(rename_, Phase::kRename);
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    // Attach before requesting focus. Handle edit keys before the TextBox
    // consumes Escape or Enter, but leave composition to the input method.
    rename_.Loaded([this, weak, binding, serial](auto&&, auto&&) {
      if (weak.expired() || binding.expired() || serial != serial_ ||
          phase_ != Phase::kRename)
        return;
      const auto input = rename_;
      if (input.Focus(FocusState::Programmatic))
        input.SelectAll();
    });
    rename_.PreviewKeyDown([this, weak, binding, serial](
                               auto&&, const Input::KeyRoutedEventArgs& args) {
      if (weak.expired() || binding.expired() || serial != serial_ ||
          composing_)
        return;
      if (args.Key() == Windows::System::VirtualKey::Enter) {
        args.Handled(true);
        Save(PinnedFolderEdit::kRename, rename_.Text());
      } else if (args.Key() == Windows::System::VirtualKey::Escape) {
        args.Handled(true);
        CancelHeaderEdit();
      }
    });
    rename_.LostFocus([this, weak, binding, serial](auto&&, auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_ &&
          phase_ == Phase::kRename && !committing_ && !composing_)
        Save(PinnedFolderEdit::kRename, rename_.Text(), false);
    });
    Grid::SetColumn(rename_, 1);
    source->title.Visibility(Visibility::Collapsed);
    rename_host_ = make_weak(source->label);
    rename_title_ = make_weak(source->title);
    source->label.Children().Append(rename_);
    if (!weak.expired() && !binding.expired() && serial == serial_)
      changed_();
  }

  winrt::fire_and_forget Icon() {
    if (!Ready()) {
      Abort(false);
      co_return;
    }
    phase_ = Phase::kIcon;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    changed_();
    if (weak.expired() || binding.expired() || serial != serial_)
      co_return;
    ContentDialog dialog;
    dialog_ = dialog;
    dialog.XamlRoot(root_);
    dialog.RequestedTheme(theme_);
    dialog.Title(box_value(L"Change Icon"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kNormal, true);
    dialog.PrimaryButtonText(L"Save");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Primary);
    StackPanel content;
    content.Width(298);
    content.Spacing(18);
    icon_picker_ =
        IconPicker::Create(data_->rows[0].icon, L"Use Default", L"folder");
    icon_input_ = icon_picker_->emoji;
    icon_input_.TabIndex(0);
    WatchComposition(icon_input_, Phase::kIcon);
    content.Children().Append(icon_picker_->view);
    icon_error_ = TextBlock();
    icon_error_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        icon_error_, Automation::Peers::AutomationLiveSetting::Polite);
    icon_error_.Visibility(Visibility::Collapsed);
    content.Children().Append(icon_error_);
    RefreshIconSave();
    WatchIconDraft();
    dialog.Content(content);
    dialog.PrimaryButtonClick(
        [this, weak, binding, serial](
            auto&&, const ContentDialogButtonClickEventArgs& args) {
          args.Cancel(true);
          if (!weak.expired() && !binding.expired() && serial == serial_ &&
              !composing_)
            Save(PinnedFolderEdit::kIcon, icon_picker_->Value());
        });
    WatchIconDialog(dialog);
    try {
      co_await dialog.ShowAsync();
    } catch (const hresult_error&) {
      if (!weak.expired() && !binding.expired() && serial == serial_)
        status_(L"The folder icon editor could not be opened.");
    }
    if (!weak.expired() && !binding.expired() && serial == serial_) {
      dialog_ = nullptr;
      CancelHeaderEdit();
    }
  }

  static std::wstring Trim(const hstring& text) {
    std::wstring value(text);
    const auto begin = value.find_first_not_of(L" \t\r\n");
    if (begin == std::wstring::npos)
      return {};
    const auto end = value.find_last_not_of(L" \t\r\n");
    return value.substr(begin, end - begin + 1);
  }
  void Save(PinnedFolderEdit edit, const hstring& draft, bool restore = true) {
    if (committing_ || composing_ || !Ready())
      return;
    const auto value = Trim(draft);
    if ((edit == PinnedFolderEdit::kRename ||
         edit == PinnedFolderEdit::kIcon) &&
        value.empty()) {
      Error(edit, L"Enter a name or icon before saving.");
      return;
    }
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto api = api_;
    const auto id = folder_;
    const auto closing = dialog_;
    const bool creating = edit == PinnedFolderEdit::kNewSubfolder;
    const auto previous =
        creating && first_child ? first_child(id) : std::string();
    committing_ = true;
    const auto result =
        api.edit(api.context, owner_, session_, edit, value.c_str());
    if (weak.expired() || binding.expired())
      return;
    if (serial != serial_ && result != PinnedFolderEditResult::kDone)
      return;
    if (serial == serial_)
      committing_ = false;
    switch (result) {
      case PinnedFolderEditResult::kDone:
        if (serial == serial_)
          Abort(false);
        if (restore && !weak.expired() && !binding.expired()) {
          if (creating && first_child && rename_child) {
            const auto child = first_child(id);
            if (!child.empty() && child != previous) {
              rename_child(child);
              return;
            }
          }
          if (edit != PinnedFolderEdit::kRemoveKeepPins)
            RestoreHeader(id, closing);
        }
        return;
      case PinnedFolderEditResult::kRetry:
        Error(edit, L"Could not save this folder. Try again.");
        return;
      case PinnedFolderEditResult::kInvalidValue:
        Error(edit, edit == PinnedFolderEdit::kIcon
                        ? L"Choose one emoji or symbol."
                        : L"Enter a valid folder name.");
        return;
      case PinnedFolderEditResult::kStale:
        status_(L"This folder changed. Open it again to edit it.");
        Abort(false);
        return;
    }
  }
  void Error(PinnedFolderEdit edit, const wchar_t* message) {
    if (edit == PinnedFolderEdit::kIcon && dialog_) {
      icon_error_.Text(message);
      icon_error_.Visibility(Visibility::Visible);
      Automation::AutomationProperties::SetHelpText(icon_input_, message);
    } else if (edit == PinnedFolderEdit::kRename && rename_) {
      Automation::AutomationProperties::SetHelpText(rename_, message);
      ToolTipService::SetToolTip(rename_, box_value(message));
      status_(message);
    } else {
      status_(message);
      Abort(false);
    }
  }

  bool CompositionCurrent(const TextBox& field,
                          const std::weak_ptr<int>& binding,
                          uint64_t serial,
                          Phase phase) const {
    if (!field || binding.expired() || serial != serial_ || phase != phase_)
      return false;
    return phase == Phase::kPreview ? field == input_
           : phase == Phase::kRename
               ? field == rename_
               : phase == Phase::kIcon && field == icon_input_;
  }
  void WatchIconDraft() {
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    icon_picker_->changed = [this, weak, binding, serial,
                             field = make_weak(icon_input_)] {
      if (!weak.expired() &&
          CompositionCurrent(field.get(), binding, serial, Phase::kIcon))
        RefreshIconSave();
    };
  }
  void RefreshIconSave() {
    if (phase_ == Phase::kIcon && dialog_ && icon_input_)
      dialog_.IsPrimaryButtonEnabled(!composing_ &&
                                     !Trim(icon_picker_->Value()).empty());
  }
  void CompositionChanged(const weak_ref<TextBox>& field,
                          const std::weak_ptr<int>& binding,
                          uint64_t serial,
                          Phase phase,
                          bool composing) {
    if (!CompositionCurrent(field.get(), binding, serial, phase))
      return;
    composing_ = composing;
    RefreshIconSave();
  }
  void WatchComposition(const TextBox& field, Phase phase) {
    composition_started_.revoke();
    composition_ended_.revoke();
    composing_ = false;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto source = make_weak(field);
    composition_started_ = field.TextCompositionStarted(
        auto_revoke,
        [this, weak, binding, serial, phase, source](auto&&, auto&&) {
          if (!weak.expired())
            CompositionChanged(source, binding, serial, phase, true);
        });
    composition_ended_ = field.TextCompositionEnded(
        auto_revoke,
        [this, weak, binding, serial, phase, source](auto&&, auto&&) {
          if (!weak.expired())
            CompositionChanged(source, binding, serial, phase, false);
        });
  }

  void Close(bool restore) {
    StopHover();
    ClearPress();
    if (phase_ != Phase::kPreview || closing_)
      return;
    closing_ = true;
    scroll_layout_.revoke();
    pending_scroll_.reset();
    // A passive hover never acquires the right to restore focus.
    restore_ = restore && root_ &&
               Within(Input::FocusManager::GetFocusedElement(root_)
                          .try_as<DependencyObject>(),
                      panel_);
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    panel_.IsHitTestVisible(false);
    motion_.HideAccessibility(panel_);
    changed_();
    if (!weak.expired() && !binding.expired() && serial == serial_)
      motion_.Play(panel_, offset_, false, [this, weak, binding, serial] {
        if (!weak.expired() && !binding.expired() && serial == serial_ &&
            closing_)
          FinishClose();
      });
  }
  void FinishClose() {
    if (popup_.IsOpen())
      popup_.IsOpen(false);
    else
      Abort(false);
  }
  void OnClosed() {
    motion_.Stop();
    const auto api = api_;
    const auto owner = owner_;
    const auto token = intent_ ? intent_ : session_;
    const bool chosen = intent_ != 0;
    const bool restore = restore_;
    const bool notify = !refreshing_ && !querying_;
    const auto binding = Binding();
    Reset();
    if (!token || !notify || !api.context || binding.expired())
      return;
    if (chosen)
      api.commit_select(api.context, owner, token);
    else
      api.cancel(api.context, owner, token, restore);
  }
  void Abort(bool restore, bool notify = true) {
    StopHover();
    motion_.Stop();
    const auto api = api_;
    const auto owner = owner_;
    const auto token = intent_ ? intent_ : session_;
    notify = notify && !querying_ && !refreshing_;
    closed_.revoke();
    if (menu_) {
      const auto menu = std::exchange(menu_, nullptr);
      ++serial_;
      menu.Hide();
    }
    const auto popup = popup_;
    const auto binding = Binding();
    const auto weak = Weak();
    Reset();
    if (popup.IsOpen())
      popup.IsOpen(false);
    if (!weak.expired())
      changed_();
    if (notify && token && api.context && !binding.expired())
      api.cancel(api.context, owner, token, restore);
  }
  void Reset() {
    ++serial_;
    created_loaded_.revoke();
    pending_drop_ = false;
    if (active_drag_ && dwell_ && !closing_)
      expired_dwell_ = true;
    dwell_ = false;
    ClearPress();
    ClearLine();
    source_unloaded_.revoke();
    composition_started_.revoke();
    composition_ended_.revoke();
    scroll_layout_.revoke();
    pending_scroll_.reset();
    phase_ = Phase::kIdle;
    session_ = intent_ = header_ticket_ = 0;
    querying_ = refreshing_ = closing_ = committing_ = composing_ = false;
    restore_ = in_panel_ = placing_ = false;
    folder_.clear();
    hovered_header_.clear();
    anchor_ = {};
    root_ = nullptr;
    if (rename_) {
      const auto input = std::exchange(rename_, nullptr);
      if (const auto host = rename_host_.get()) {
        uint32_t index = 0;
        if (host.Children().IndexOf(input, index))
          host.Children().RemoveAt(index);
      }
      if (const auto title = rename_title_.get())
        title.Visibility(Visibility::Visible);
    }
    if (dialog_) {
      const auto dialog = std::exchange(dialog_, nullptr);
      dialog.Hide();
    }
    icon_backdrop_ = {};
    icon_input_ = nullptr;
    icon_picker_.reset();
    icon_error_ = nullptr;
    rename_host_ = {};
    rename_title_ = {};
    motion_.RestoreAccessibility();
    panel_.IsHitTestVisible(false);
    rows_.Children().Clear();
    visuals_.clear();
    matches_.clear();
    data_ = std::make_shared<Snapshot>();
    icons_.Clear();
    updating_ = true;
    input_.Text(L"");
    updating_ = false;
    changed_();
  }

  const SidebarStyle& style_;
  Lookup source_;
  Status status_;
  Changed changed_;
  Available available_;
  HWND owner_ = nullptr;
  PinnedFolderCallbacks api_{};
  PreparePinnedFolderDrop prepare_drop_ = nullptr;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0), binding_;
  Phase phase_ = Phase::kIdle;
  uint64_t serial_ = 0, session_ = 0, intent_ = 0, header_ticket_ = 0;
  uint64_t visual_generation_ = 0, hover_serial_ = 0;
  std::string folder_, hovered_header_;
  bool active_drag_ = false, dwell_ = false, pending_drop_ = false;
  bool expired_dwell_ = false;
  std::string dwell_header_;
  uint64_t dwell_ticket_ = 0;
  std::optional<Drop> shown_drop_;
  std::optional<MemberPress> press_;
  Target target_;
  Cue cue_;
  weak_ref<Button> anchor_;
  FrameworkElement::Unloaded_revoker source_unloaded_;
  FrameworkElement::Loaded_revoker created_loaded_;
  XamlRoot root_{nullptr};
  std::shared_ptr<const Snapshot> data_ = std::make_shared<Snapshot>();
  std::map<std::string, RowVisual> visuals_;
  std::vector<std::string> matches_;
  SidebarIcons icons_;
  Controls::Primitives::Popup popup_;
  Controls::Primitives::Popup::Closed_revoker closed_;
  Border panel_;
  SolidColorBrush outline_{nullptr};
  StackPanel content_, rows_;
  ScrollViewer list_;
  TextBox input_;
  TextBox::TextCompositionStarted_revoker composition_started_;
  TextBox::TextCompositionEnded_revoker composition_ended_;
  FrameworkElement::LayoutUpdated_revoker scroll_layout_;
  std::optional<double> pending_scroll_;
  TextBlock empty_;
  TranslateTransform offset_;
  MenuFlyout menu_{nullptr};
  std::shared_ptr<IconPicker> icon_picker_;
  TextBox rename_{nullptr}, icon_input_{nullptr};
  TextBlock icon_error_{nullptr};
  weak_ref<Grid> rename_host_;
  weak_ref<TextBlock> rename_title_;
  weak_ref<UIElement> icon_backdrop_;
  ContentDialog dialog_{nullptr};
  PopoverMotion motion_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer::Tick_revoker timer_tick_;
  Windows::UI::Color surface_color_{};
  ElementTheme theme_ = ElementTheme::Default;
  double width_ = 0, height_ = 0;
  double unfiltered_height_ = 0;
  bool left_ = true, updating_ = false, querying_ = false, refreshing_ = false;
  bool placing_ = false;
  bool closing_ = false, restore_ = false, composing_ = false,
       committing_ = false, in_panel_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_
