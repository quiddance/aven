#ifndef AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_
#define AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_

#include "AvenPrompt.h"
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
#include <winrt/Windows.System.h>

#include "../chromium/pinned_folder_bridge.h"
#include "IconPicker.h"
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
    FolderDropKind kind = FolderDropKind::kNone;
    std::string anchor;
    uint64_t ticket = 0;
  };
  using DropTarget = std::function<Drop(std::optional<POINT>)>;
  void SetDropTarget(DropTarget target) { drop_target_ = std::move(target); }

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
        if (phase_ == Phase::kPreview && !press_)
          Close(true);
      }
    });
    panel_.KeyDown(
        [this, life = Weak()](auto&&, const KeyRoutedEventArgs& args) {
          if (life.expired() || composing_)
            return;
          if (args.Key() == Windows::System::VirtualKey::Escape) {
            if (intent_ || closing_)
              Abort(false);
            else
              Close(true);
            args.Handled(true);
          } else if (args.Key() == Windows::System::VirtualKey::Enter &&
                     !matches_.empty()) {
            Choose(matches_.front());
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
    input_ = style_.PlainInput(Windows::UI::Text::FontWeights::Normal());
    hint_.FontSize(13);
    hint_.Foreground(style_.secondary());
    hint_.VerticalAlignment(VerticalAlignment::Center);
    hint_.TextTrimming(TextTrimming::CharacterEllipsis);
    hint_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        hint_, Automation::Peers::AccessibilityView::Raw);
    Grid::SetColumn(hint_, 1);
    header.Children().Append(hint_);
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
    list_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    list_.HorizontalScrollMode(ScrollMode::Disabled);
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

  bool bound() const { return binding_ != nullptr; }
  bool editing() const {
    return phase_ == Phase::kRename || phase_ == Phase::kIcon;
  }
  bool active() const { return phase_ != Phase::kIdle; }
  bool CanYieldToSwipe() const {
    // Only a passive hover belongs to the sidebar. Editors, menu choices
    // and captured rows keep ownership until they are finished.
    return phase_ == Phase::kPreview && !menu_ && !press_ && !intent_ &&
           !composing_ && !in_panel_ && input_ && input_.Text().empty();
  }

  bool DismissHover() {
    if (phase_ != Phase::kPreview || closing_ || intent_ || composing_)
      return false;
    // A pointer-only preview never took focus from the page.
    Close(false);
    return true;
  }
  bool OwnsPopup(const UIElement& child) const {
    if (ghost_ && ghost_.IsOpen() && child == ghost_.Child())
      return true;
    if (popup_ && popup_.IsOpen() && child == panel_)
      return true;
    if (menu_ && menu_.IsOpen()) {
      for (const auto& item : menu_.Items())
        if (Within(item, child))
          return true;
    }
    if (dialog_ && phase_ == Phase::kIcon) {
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

  void Hover(const Source& source, bool inside) {
    if (!bound() || editing() || phase_ == Phase::kMenu || intent_)
      return;
    StopHover();
    if (inside) {
      if (!source.collapsed)
        return;
      if (phase_ == Phase::kPreview && folder_ == source.id && !closing_)
        return;
      Schedule(source, 450, true);
    } else if (phase_ == Phase::kPreview && folder_ == source.id &&
               !in_panel_) {
      Schedule(source, 180, false);
    }
  }

  void RenameCreated(const Source& source) {
    if (active() || !bound())
      return;
    // A newly projected header can arrive before the XAML island has
    // attached it. Query the current ticket after the button is loaded.
    if (!source.button.IsLoaded()) {
      created_loaded_ = source.button.Loaded(
          auto_revoke, [this, weak = Weak(), binding = Binding(),
                        id = source.id, button = make_weak(source.button),
                        serial = serial_](auto&&, auto&&) {
            if (weak.expired() || binding.expired() || serial != serial_)
              return;
            created_loaded_.revoke();
            const auto current = source_(id);
            if (current && current->button == button.get() &&
                !current->collapsed)
              RenameCreated(*current);
          });
      return;
    }
    if (Query(source, Phase::kMenu))
      Rename();
  }

  using OpenIconEditor =
      std::function<void(const std::string&, const std::string&)>;
  void SetIconEditor(OpenIconEditor open) {
    open_icon_editor_ = std::move(open);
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
    if (!Ready()) {
      Abort(false);
      return;
    }
    const auto serial = serial_;
    const auto weak = Weak();
    const auto binding = Binding();
    MenuFlyout menu;
    menu_ = menu;
    auto choice = std::make_shared<std::optional<PinnedFolderEdit>>();
    const auto item = [&](const wchar_t* name, PinnedFolderEdit edit) {
      MenuFlyoutItem command;
      command.Text(name);
      command.Click([choice, edit](auto&&, auto&&) { *choice = edit; });
      menu.Items().Append(command);
    };
    item(L"Rename…", PinnedFolderEdit::kRename);
    item(L"Change Icon…", PinnedFolderEdit::kIcon);
    menu.Items().Append(MenuFlyoutSeparator());
    item(L"Remove Folder, Keep Pins", PinnedFolderEdit::kRemoveKeepPins);
    menu.Opened([this, weak, binding, serial](auto&&, auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_)
        changed_();
    });
    menu.Closed([this, weak, binding, serial, choice](auto&&, auto&&) {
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
      panel_.DispatcherQueue().TryEnqueue([this, weak, binding, serial, edit] {
        if (weak.expired() || binding.expired() || serial != serial_)
          return;
        if (!Ready()) {
          Abort(false);
        } else if (edit == PinnedFolderEdit::kRename) {
          Rename();
        } else if (edit == PinnedFolderEdit::kIcon && open_icon_editor_) {
          // End the header menu session before transferring modal ownership
          // to the same ticket-checked form used by Spaces Manager.
          const auto open = open_icon_editor_;
          const auto space = data_->rows.front().container;
          const auto id = folder_;
          Abort(false);
          if (!weak.expired() && !binding.expired())
            open(space, id);
        } else if (edit == PinnedFolderEdit::kIcon) {
          Icon();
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
  bool HoldsMemberDrag() const {
    if (!press_ || !press_->dragging || press_->session != session_ ||
        phase_ != Phase::kPreview || closing_ || composing_ || intent_ ||
        !CanPresent(folder_, header_ticket_, session_))
      return false;
    const auto label = press_->source.get();
    if (!label)
      return false;
    for (const auto& pointer : label.PointerCaptures()) {
      if (pointer.PointerId() == press_->pointer && pointer.IsInContact())
        return true;
    }
    return false;
  }
  void RefreshMemberDrop() {
    POINT screen{};
    if (HoldsMemberDrag() && GetCursorPos(&screen))
      drop_target_(screen);
  }
  void Reposition() {
    if (phase_ == Phase::kPreview && !refreshing_ && !closing_ &&
        !(press_ && press_->dragging))
      Place();
  }
  void SettleMotion() {
    StopMotion();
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

  void ObservePress(POINT screen) {
    if (phase_ == Phase::kPreview && !closing_ &&
        !PointInside(panel_, screen) && !PointInside(anchor_.get(), screen))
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
        refreshing_)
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
        const bool header = rows.empty();
        if ((header ? row.kind != PinnedFolderRowKind::kFolder
                    : row.kind != PinnedFolderRowKind::kMember) ||
            (header &&
             ((row.flags & ~kPinnedFolderCollapsed) || *row.url ||
              row.has_visited || row.favicon_available || row.live_image_size ||
              row.saved_image_size || *row.return_url)) ||
            (!header && ((row.flags & kPinnedFolderCollapsed) ||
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

  bool Ready() const { return CanInvoke(session_) && ValidSession(); }

  void Open(const Source& source) {
    const auto previous_life = Weak();
    const auto previous_binding = Binding();
    Abort(false);
    if (previous_life.expired() || previous_binding.expired())
      return;
    if (!source.collapsed || !Query(source, Phase::kPreview))
      return;
    if (!(data_->rows.front().flags & kPinnedFolderCollapsed)) {
      Abort(false);
      return;
    }
    if (visual_generation_ == UINT64_MAX) {
      Abort(false);
      return;
    }
    ++visual_generation_;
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
    popup_.XamlRoot(root_);
    panel_.IsHitTestVisible(true);
    RestoreAccessibility();
    Name(panel_, hstring(L"Folder " + data_->rows[0].title));
    panel_.Opacity(SidebarAnimationsEnabled() ? 0.4 : 1);
    offset_.Y(SidebarAnimationsEnabled() ? 5 : 0);
    opened_ = popup_.Opened(auto_revoke, [this, weak, binding, serial](auto&&,
                                                                       auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_ && Ready())
        input_.Focus(FocusState::Programmatic);
    });
    closed_ = popup_.Closed(
        auto_revoke, [this, weak, binding, serial](auto&&, auto&&) {
          if (!weak.expired() && !binding.expired() && serial == serial_)
            OnClosed();
        });
    Place();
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
    Fade(true);
  }

  void Place() {
    const auto anchor = anchor_.get();
    if (placing_ || !anchor || !root_ || width_ <= 24 || height_ <= 24)
      return;
    const auto weak = Weak();
    const auto serial = serial_;
    placing_ = true;
    const auto bounds =
        anchor.TransformToVisual(root_.Content().as<UIElement>())
            .TransformBounds({0, 0, static_cast<float>(anchor.ActualWidth()),
                              static_cast<float>(anchor.ActualHeight())});
    const double width = std::min(240.0, width_ - 24);
    panel_.Width(width);
    panel_.MaxHeight(height_ - 24);
    panel_.Measure(
        {static_cast<float>(width), static_cast<float>(height_ - 24)});
    if (weak.expired() || serial != serial_)
      return;
    const double height = std::min(
        static_cast<double>(panel_.DesiredSize().Height), height_ - 24);
    const double left = bounds.X - 12 - 8;
    const double right = width_ - 12 - bounds.X - bounds.Width - 8;
    const bool place_right = left_ ? !(right < width && left > right)
                                   : (left < width && right > left);
    const double x =
        place_right ? bounds.X + bounds.Width + 8 : bounds.X - 8 - width;
    const double y = bounds.Y + bounds.Height / 2 - height / 2;
    popup_.HorizontalOffset(std::clamp(x, 12.0, width_ - 12 - width));
    popup_.VerticalOffset(std::clamp(y, 12.0, height_ - 12 - height));
    if (!weak.expired() && serial == serial_)
      placing_ = false;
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
      const auto source = source_(id);
      if (!source || source->ticket != ticket || source->button != anchor.get())
        return;
      try {
        if (open && source->collapsed)
          Open(*source);
        else if (!open && !in_panel_)
          Close(true);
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
    const double now = std::chrono::duration<double>(
                           std::chrono::system_clock::now().time_since_epoch())
                           .count();
    const double delta = now - *item.visited;
    const double seconds = std::abs(delta);
    if (seconds < 60)
      return L"Just now";
    const auto amount =
        static_cast<uint64_t>(seconds < 3600       ? seconds / 60
                              : seconds < 86400    ? seconds / 3600
                              : seconds < 2592000  ? seconds / 86400
                              : seconds < 31536000 ? seconds / 2592000
                                                   : seconds / 31536000);
    const wchar_t* unit = seconds < 3600       ? L"minute"
                          : seconds < 86400    ? L"hour"
                          : seconds < 2592000  ? L"day"
                          : seconds < 31536000 ? L"month"
                                               : L"year";
    auto value =
        std::to_wstring(amount) + L" " + unit + (amount == 1 ? L"" : L"s");
    return delta >= 0 ? value + L" ago" : L"In " + value;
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
        visual.button.HorizontalAlignment(HorizontalAlignment::Stretch);
        visual.button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
        visual.button.CornerRadius(Radius(11));
        visual.label = Grid();
        visual.label.ColumnSpacing(12);
        ColumnDefinition leading;
        leading.Width({16, GridUnitType::Pixel});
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
        if (api_.prepare_drop && drop_target_)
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
    hint_.Text(hstring(L"Search " + data->rows[0].title + L"…"));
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
    hint_.Visibility(query.empty() ? Visibility::Visible
                                   : Visibility::Collapsed);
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
    Place();
  }

  struct MemberPress {
    std::string id;
    uint32_t pointer;
    POINT origin;
    uint64_t session;
    weak_ref<Grid> source;
    bool dragging = false;
  };

  void ClearPress() {
    const auto old = std::exchange(press_, std::nullopt);
    if (!old)
      return;
    if (ghost_ && ghost_.IsOpen())
      ghost_.IsOpen(false);
    if (old->dragging) {
      panel_.Opacity(1);
      if (drop_target_)
        drop_target_(std::nullopt);
    }
    if (const auto label = old->source.get())
      label.ReleasePointerCaptures();
  }

  void MoveMember(POINT screen) {
    if (!press_ || session_ != press_->session || closing_)
      return;
    if (!press_->dragging) {
      const auto dx = screen.x - press_->origin.x;
      const auto dy = screen.y - press_->origin.y;
      if (std::hypot(dx, dy) < 5 * root_.RasterizationScale())
        return;
      StopHover();
      StopMotion();
      press_->dragging = true;
      panel_.Opacity(0.25);
      Border face;
      face.Background(Brush(surface_color_));
      face.CornerRadius(Radius(10));
      face.Padding({12, 8, 12, 8});
      face.BorderThickness({1, 1, 1, 1});
      face.BorderBrush(outline_);
      TextBlock text;
      text.MaxWidth(200);
      text.TextTrimming(TextTrimming::CharacterEllipsis);
      text.Text(visuals_.at(press_->id).title.Text());
      text.Foreground(style_.primary());
      text.FontSize(13);
      face.Child(text);
      face.IsHitTestVisible(false);
      Automation::AutomationProperties::SetAccessibilityView(
          face, Automation::Peers::AccessibilityView::Raw);
      ghost_ = Controls::Primitives::Popup();
      ghost_.ShouldConstrainToRootBounds(false);
      ghost_.XamlRoot(root_);
      ghost_.Child(face);
    }
    auto client = screen;
    if (!ScreenToClient(owner_, &client))
      return;
    const auto scale = root_.RasterizationScale();
    ghost_.HorizontalOffset(client.x / scale + 12);
    ghost_.VerticalOffset(client.y / scale + 12);
    if (!ghost_.IsOpen())
      ghost_.IsOpen(true);
    drop_target_(screen);
  }

  void BindMemberPointer(const Grid& label, const std::string& id) {
    // The popup owns capture throughout the gesture. The destination is
    // resolved in the regular window, independently of popup placement.
    label.Background(style_.clear());
    label.PointerPressed([this, life = Weak(), id](
                             const auto& sender,
                             const Input::PointerRoutedEventArgs& args) {
      if (life.expired() || press_ || !api_.prepare_drop || composing_ ||
          closing_ || phase_ != Phase::kPreview || intent_ || !session_ ||
          args.Pointer().PointerDeviceType() !=
              Microsoft::UI::Input::PointerDeviceType::Mouse)
        return;
      const auto source = sender.template as<Grid>();
      const auto found = visuals_.find(id);
      POINT point{};
      if (found == visuals_.end() || found->second.label != source ||
          !args.GetCurrentPoint(source).Properties().IsLeftButtonPressed() ||
          !GetCursorPos(&point) || !source.CapturePointer(args.Pointer()))
        return;
      press_ = MemberPress{id, args.Pointer().PointerId(), point, session_,
                           make_weak(source)};
      args.Handled(true);
    });
    label.PointerMoved([this, life = Weak()](
                           auto&&, const Input::PointerRoutedEventArgs& args) {
      if (life.expired() || !press_ ||
          press_->pointer != args.Pointer().PointerId())
        return;
      POINT screen{};
      if (GetCursorPos(&screen))
        MoveMember(screen);
      args.Handled(true);
    });
    label.PointerReleased([this, life = Weak()](
                              auto&&,
                              const Input::PointerRoutedEventArgs& args) {
      if (life.expired() || !press_ ||
          press_->pointer != args.Pointer().PointerId())
        return;
      args.Handled(true);
      const auto press = *press_;
      POINT screen{};
      const bool current = GetCursorPos(&screen) && press.session == session_ &&
                           !closing_ && !intent_ && !composing_ &&
                           phase_ == Phase::kPreview;
      const auto drop =
          current && press.dragging ? drop_target_(screen) : Drop{};
      const auto serial = serial_;
      const bool inside = current && PointInside(panel_, screen);
      ClearPress();
      if (life.expired() || serial != serial_)
        return;
      if (!current ||
          (press.dragging ? drop.kind == FolderDropKind::kNone : !inside)) {
        Close(false);
        return;
      }
      // Wait for the popup's capture release before invoking the native
      // selection guard. Never reinterpret a rejected drop as a click.
      panel_.DispatcherQueue().TryEnqueue(
          [this, life, serial, press, drop, screen] {
            if (life.expired() || serial != serial_ ||
                press.session != session_ || press_ || !Ready() ||
                std::ranges::find(matches_, press.id) == matches_.end())
              return;
            Choose(press.id, drop, screen);
          });
    });
    const auto cancel = [this, life = Weak()](
                            auto&&, const Input::PointerRoutedEventArgs& args) {
      if (!life.expired() && press_ &&
          press_->pointer == args.Pointer().PointerId()) {
        ClearPress();
        if (!life.expired())
          Close(false);
      }
    };
    label.PointerCanceled(cancel);
    label.PointerCaptureLost(cancel);
  }

  void Choose(const std::string& id,
              std::optional<Drop> drop = {},
              POINT screen = {}) {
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
    const bool moving = drop && drop->kind != FolderDropKind::kNone;
    const auto intent =
        moving ? api.prepare_drop(api.context, owner, session_, id.c_str(),
                                  drop->kind, drop->anchor.c_str(),
                                  drop->ticket, screen)
               : api.prepare_select(api.context, owner, session_, id.c_str());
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
  void Rename() {
    const auto source = source_(folder_);
    if (!source || !source->label || !source->title || !Ready()) {
      Abort(false);
      return;
    }
    phase_ = Phase::kRename;
    rename_ = style_.InlineTitle(hstring(data_->rows[0].title),
                                 source->title.FontWeight());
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
        Abort(true);
      }
    });
    rename_.LostFocus([this, weak, binding, serial](auto&&, auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_ &&
          phase_ == Phase::kRename && !committing_ && !composing_)
        Save(PinnedFolderEdit::kRename, rename_.Text());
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
    winui::AvenPrompt::Apply(dialog, PromptKind::kNormal, true);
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
    dialog.Opened([this, weak, binding, serial](auto&&, auto&&) {
      if (!weak.expired() && !binding.expired() && serial == serial_ &&
          Ready()) {
        icon_input_.Focus(FocusState::Programmatic);
        icon_input_.SelectAll();
      }
    });
    try {
      co_await dialog.ShowAsync();
    } catch (const hresult_error&) {
      if (!weak.expired() && !binding.expired() && serial == serial_)
        status_(L"The folder icon editor could not be opened.");
    }
    if (!weak.expired() && !binding.expired() && serial == serial_) {
      dialog_ = nullptr;
      Abort(true);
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
  void Save(PinnedFolderEdit edit, const hstring& draft) {
    if (committing_ || composing_ || !Ready())
      return;
    const auto value = Trim(draft);
    if (edit != PinnedFolderEdit::kRemoveKeepPins && value.empty()) {
      Error(edit, L"Enter a name or icon before saving.");
      return;
    }
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto api = api_;
    committing_ = true;
    const auto result =
        api.edit(api.context, owner_, session_, edit, value.c_str());
    if (weak.expired() || binding.expired() || serial != serial_)
      return;
    committing_ = false;
    switch (result) {
      case PinnedFolderEditResult::kDone:
        Abort(false);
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

  struct Accessibility {
    weak_ref<UIElement> element;
    Automation::Peers::AccessibilityView view;
    std::optional<bool> tab_stop;
  };
  void HideAccessibility(const DependencyObject& element) {
    if (const auto ui = element.try_as<UIElement>()) {
      const auto control = ui.try_as<Control>();
      hidden_.push_back(
          {make_weak(ui),
           Automation::AutomationProperties::GetAccessibilityView(ui),
           control ? std::optional(control.IsTabStop()) : std::nullopt});
      Automation::AutomationProperties::SetAccessibilityView(
          ui, Automation::Peers::AccessibilityView::Raw);
      if (control)
        control.IsTabStop(false);
    }
    const int count = VisualTreeHelper::GetChildrenCount(element);
    for (int i = 0; i < count; ++i)
      HideAccessibility(VisualTreeHelper::GetChild(element, i));
  }
  void RestoreAccessibility() {
    for (const auto& original : hidden_) {
      if (const auto element = original.element.get()) {
        Automation::AutomationProperties::SetAccessibilityView(element,
                                                               original.view);
        if (original.tab_stop)
          if (const auto control = element.try_as<Control>())
            control.IsTabStop(*original.tab_stop);
      }
    }
    hidden_.clear();
  }

  void Close(bool restore) {
    StopHover();
    if (phase_ != Phase::kPreview || closing_)
      return;
    closing_ = true;
    ClearPress();
    scroll_layout_.revoke();
    pending_scroll_.reset();
    restore_ = restore;
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    panel_.IsHitTestVisible(false);
    HideAccessibility(panel_);
    changed_();
    if (!weak.expired() && !binding.expired() && serial == serial_)
      Fade(false);
  }
  void FinishClose() {
    if (popup_.IsOpen())
      popup_.IsOpen(false);
    else
      Abort(false);
  }
  void OnClosed() {
    StopMotion();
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
    StopMotion();
    const auto api = api_;
    const auto owner = owner_;
    const auto token = intent_ ? intent_ : session_;
    notify = notify && !querying_ && !refreshing_;
    closed_.revoke();
    opened_.revoke();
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
    ClearPress();
    source_unloaded_.revoke();
    created_loaded_.revoke();
    composition_started_.revoke();
    composition_ended_.revoke();
    scroll_layout_.revoke();
    pending_scroll_.reset();
    phase_ = Phase::kIdle;
    session_ = intent_ = header_ticket_ = 0;
    querying_ = refreshing_ = closing_ = committing_ = composing_ = false;
    restore_ = in_panel_ = placing_ = false;
    folder_.clear();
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
    icon_input_ = nullptr;
    icon_picker_.reset();
    icon_error_ = nullptr;
    rename_host_ = {};
    rename_title_ = {};
    RestoreAccessibility();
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

  void StopMotion() {
    ++motion_serial_;
    if (motion_) {
      motion_.Completed(completed_);
      motion_.Stop();
      motion_ = nullptr;
    }
  }
  void Fade(bool showing) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double opacity = panel_.Opacity();
    const double y = offset_.Y();
    StopMotion();
    panel_.Opacity(showing ? 1 : 0);
    offset_.Y(showing ? 0 : 5);
    if (!SidebarAnimationsEnabled()) {
      if (!showing)
        FinishClose();
      return;
    }
    motion_ = Storyboard();
    motion_.FillBehavior(FillBehavior::Stop);
    const auto append = [&](const DependencyObject& target,
                            const wchar_t* property, double from, double to) {
      if (showing) {
        DoubleAnimationUsingKeyFrames animation;
        DiscreteDoubleKeyFrame start;
        start.Value(from);
        start.KeyTime(
            KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
        animation.KeyFrames().Append(start);
        SplineDoubleKeyFrame end;
        end.Value(to);
        end.KeyTime(
            KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(160)));
        KeySpline curve;
        curve.ControlPoint1({0.22, 1});
        curve.ControlPoint2({0.36, 1});
        end.KeySpline(curve);
        animation.KeyFrames().Append(end);
        Storyboard::SetTarget(animation, target);
        Storyboard::SetTargetProperty(animation, property);
        motion_.Children().Append(animation);
      } else {
        DoubleAnimation animation;
        animation.From(
            box_value(from).as<Windows::Foundation::IReference<double>>());
        animation.To(
            box_value(to).as<Windows::Foundation::IReference<double>>());
        animation.Duration(
            {std::chrono::milliseconds(120), DurationType::TimeSpan});
        CubicEase ease;
        ease.EasingMode(EasingMode::EaseOut);
        animation.EasingFunction(ease);
        Storyboard::SetTarget(animation, target);
        Storyboard::SetTargetProperty(animation, property);
        motion_.Children().Append(animation);
      }
    };
    append(panel_, L"Opacity", opacity, showing ? 1 : 0);
    append(offset_, L"Y", y, showing ? 0 : 5);
    const auto weak = Weak();
    const auto binding = Binding();
    const auto serial = serial_;
    const auto motion = motion_serial_;
    completed_ = motion_.Completed(
        [this, weak, binding, serial, motion, showing](auto&&, auto&&) {
          if (weak.expired() || binding.expired() || serial != serial_ ||
              motion != motion_serial_)
            return;
          StopMotion();
          if (!showing)
            FinishClose();
        });
    try {
      motion_.Begin();
    } catch (const hresult_error&) {
      StopMotion();
      if (!showing)
        FinishClose();
    }
  }

  const SidebarStyle& style_;
  Lookup source_;
  Status status_;
  Changed changed_;
  Available available_;
  HWND owner_ = nullptr;
  PinnedFolderCallbacks api_{};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0), binding_;
  Phase phase_ = Phase::kIdle;
  uint64_t serial_ = 0, session_ = 0, intent_ = 0, header_ticket_ = 0;
  uint64_t visual_generation_ = 0, hover_serial_ = 0, motion_serial_ = 0;
  std::string folder_;
  weak_ref<Button> anchor_;
  FrameworkElement::Unloaded_revoker source_unloaded_;
  XamlRoot root_{nullptr};
  std::shared_ptr<const Snapshot> data_ = std::make_shared<Snapshot>();
  std::map<std::string, RowVisual> visuals_;
  std::vector<std::string> matches_;
  SidebarIcons icons_;
  Controls::Primitives::Popup popup_;
  Controls::Primitives::Popup::Opened_revoker opened_;
  Controls::Primitives::Popup::Closed_revoker closed_;
  Border panel_;
  SolidColorBrush outline_{nullptr};
  StackPanel content_, rows_;
  ScrollViewer list_;
  TextBox input_{nullptr};
  TextBlock hint_;
  DropTarget drop_target_;
  std::optional<MemberPress> press_;
  Controls::Primitives::Popup ghost_{nullptr};
  TextBox::TextCompositionStarted_revoker composition_started_;
  TextBox::TextCompositionEnded_revoker composition_ended_;
  FrameworkElement::LayoutUpdated_revoker scroll_layout_;
  std::optional<double> pending_scroll_;
  TextBlock empty_;
  TranslateTransform offset_;
  MenuFlyout menu_{nullptr};
  OpenIconEditor open_icon_editor_;
  std::shared_ptr<IconPicker> icon_picker_;
  FrameworkElement::Loaded_revoker created_loaded_;
  TextBox rename_{nullptr}, icon_input_{nullptr};
  TextBlock icon_error_{nullptr};
  weak_ref<Grid> rename_host_;
  weak_ref<TextBlock> rename_title_;
  ContentDialog dialog_{nullptr};
  std::vector<Accessibility> hidden_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer::Tick_revoker timer_tick_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard motion_{nullptr};
  event_token completed_{};
  Windows::UI::Color surface_color_{};
  ElementTheme theme_ = ElementTheme::Default;
  double width_ = 0, height_ = 0;
  bool left_ = true, updating_ = false, querying_ = false, refreshing_ = false;
  bool placing_ = false;
  bool closing_ = false, restore_ = false, composing_ = false,
       committing_ = false, in_panel_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLDER_PREVIEW_H_
