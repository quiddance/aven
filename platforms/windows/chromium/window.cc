#include "aven_desktop/desktop.h"
#include "aven_desktop/ui_bridge.h"

#include <algorithm>
#include <array>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/space_picker_bridge.h"
#include "base/base_paths.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/weak_ptr.h"
#include "base/native_library.h"
#include "base/path_service.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/color/color_id.h"
#include "ui/compositor/layer.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/views/background.h"
#include "ui/views/border.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/focus/focus_manager.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"

// The Windows SDK macro conflicts with Aven's factory.
#undef CreateWindow

namespace aven {
namespace {

namespace appearance = desktop::appearance;
constexpr int kSplitFrameInset = 6;

class PageBoard final : public views::View {
  METADATA_HEADER(PageBoard, views::View)

 public:
  explicit PageBoard(base::RepeatingClosure layout)
      : layout_(std::move(layout)) {}

  void Layout(PassKey) override {
    layout_.Run();
    LayoutSuperclass<views::View>(this);
  }

 private:
  base::RepeatingClosure layout_;
};

BEGIN_METADATA(PageBoard)
END_METADATA

CommandRowKind WinUICommandRowKind(CommandRowType type) {
  switch (type) {
    case CommandRowType::kProvider:
      return CommandRowKind::kProvider;
    case CommandRowType::kNavigation:
      return CommandRowKind::kNavigation;
    case CommandRowType::kOpenTab:
      return CommandRowKind::kOpenTab;
    case CommandRowType::kClosedTab:
      return CommandRowKind::kClosedTab;
    case CommandRowType::kHistory:
      return CommandRowKind::kHistory;
  }
}

class WindowsWindow final : public Desktop {
 public:
  WindowsWindow(Profile* profile, base::OnceClosure closed)
      : Desktop(profile), profile_(profile), closed_(std::move(closed)) {}

  ~WindowsWindow() override {
    weak_factory_.InvalidateWeakPtrs();
    EndRankedCommand();
    ResetRenderer();
    if (api_)
      api_->destroy();
  }

  bool Show() override {
    base::FilePath directory;
    if (!base::PathService::Get(base::DIR_EXE, &directory))
      return false;
    base::NativeLibraryLoadError error;
    auto library =
        base::LoadNativeLibrary(directory.AppendASCII("AvenWinUI.dll"), &error);
    if (!library) {
      LOG(ERROR) << "Could not load AvenWinUI.dll: " << error.ToString();
      return false;
    }
    auto get_api = reinterpret_cast<GetUiApi>(
        base::GetFunctionPointerFromNativeLibrary(library, kGetUiApiSymbol));
    if (!get_api)
      return false;
    api_ = get_api();
    refresh_command_results_ = reinterpret_cast<RefreshCommandResults>(
        base::GetFunctionPointerFromNativeLibrary(
            library, kRefreshCommandResultsSymbol));
    update_split_tabs_ = reinterpret_cast<UpdateSplitTabs>(
        base::GetFunctionPointerFromNativeLibrary(library,
                                                  kUpdateSplitTabsSymbol));
    update_space_picker_ = reinterpret_cast<UpdateSpacePicker>(
        base::GetFunctionPointerFromNativeLibrary(library,
                                                  kUpdateSpacePickerSymbol));
    focus_empty_page_ = reinterpret_cast<FocusEmptyPageControl>(
        base::GetFunctionPointerFromNativeLibrary(
            library, kFocusEmptyPageControlSymbol));
    UiCallbacks callbacks{
        .context = this,
        .action =
            [](void* self, Action action, size_t index) {
              static_cast<WindowsWindow*>(self)->OnAction(action, index);
            },
        .resolve =
            [](void* self, const wchar_t* text, bool* valid) {
              return static_cast<WindowsWindow*>(self)->ResolveInput(text,
                                                                     valid);
            },
        .submit =
            [](void* self) {
              static_cast<WindowsWindow*>(self)->SubmitInput();
            },
        .layout =
            [](void* self, int x, int y, int width, int height, bool visible) {
              static_cast<WindowsWindow*>(self)->Layout(x, y, width, height,
                                                        visible);
            },
        .closed =
            [](void* self) { static_cast<WindowsWindow*>(self)->OnClosed(); },
        .find =
            [](void* self, const wchar_t* query, bool forward, bool next) {
              static_cast<WindowsWindow*>(self)->FindText(
                  base::WideToUTF16(query), forward, next);
            },
        .dismiss_find =
            [](void* self) {
              static_cast<WindowsWindow*>(self)->DismissFind(true);
            },
    };
    if (CanRankCommands()) {
      callbacks.command_results = [](void* self, const wchar_t* query, int move,
                                     bool clear_provider, void* sink,
                                     CommandResults results) {
        static_cast<WindowsWindow*>(self)->GetCommandRows(
            query, move, clear_provider, sink, results);
      };
      callbacks.command_submit = [](void* self, size_t index, bool use_index,
                                    bool provider_only) {
        return static_cast<WindowsWindow*>(self)->SubmitRankedCommand(
            use_index ? std::optional(index) : std::nullopt, provider_only);
      };
    }
    host_ = api_->open(callbacks);
    if (!host_) {
      LOG(ERROR) << "Could not open the WinUI shell. Error: " << GetLastError();
      return false;
    }

    renderer_ = std::make_unique<views::Widget>();
    views::Widget::InitParams params(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET,
        views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
    params.bounds = gfx::Rect(1, 1);
    renderer_->Init(std::move(params));
    board_ = renderer_->SetContentsView(
        std::make_unique<PageBoard>(base::BindRepeating(
            &WindowsWindow::LayoutPanes, weak_factory_.GetWeakPtr())));
    board_->SetBackground(
        views::CreateSolidBackground(ui::kColorWindowBackground));
    for (auto& pane : panes_) {
      pane.frame = board_->AddChildView(std::make_unique<views::View>());
      pane.frame->SetPaintToLayer();
      pane.frame->layer()->SetFillsBoundsOpaquely(false);
      pane.frame->SetVisible(false);
      pane.web =
          pane.frame->AddChildView(std::make_unique<views::WebView>(profile_));
      pane.web->SetPaintToLayer();
      pane.web->layer()->SetFillsBoundsOpaquely(false);
      pane.web->layer()->SetRoundedCornerRadius(
          gfx::RoundedCornersF(appearance::kPageCornerRadius));
      pane.focus = pane.web->AddWebContentsFocusedCallback(base::BindRepeating(
          &WindowsWindow::OnPaneFocused, weak_factory_.GetWeakPtr()));
    }
    HWND child = views::HWNDForWidget(renderer_.get());
    SetWindowLongPtrW(
        child, GWL_STYLE,
        (GetWindowLongPtrW(child, GWL_STYLE) & ~WS_POPUP) | WS_CHILD);
    SetLastError(ERROR_SUCCESS);
    if (!SetParent(child, host_) && GetLastError() != ERROR_SUCCESS)
      return false;
    Update();
    return true;
  }

 private:
  void Update() override {
    if (!board_ || !host_)
      return;
    auto* selected = active();
    const auto groups = GetSplitGroups();
    const auto group =
        std::ranges::find(groups, selected, &SplitGroup::selected);
    UpdatePanes(selected && group != groups.end() ? &*group : nullptr);
    if (previous_selection_.get() != selected) {
      previous_selection_ = selected ? selected->GetWeakPtr() : nullptr;
      RefreshRankedCommand();
    }
    std::vector<std::wstring> titles;
    const auto pages = tabs();
    titles.reserve(pages.size());
    for (const auto& tab : pages) {
      auto title = tab->GetTitle();
      if (title.empty())
        title = base::UTF8ToUTF16(tab->GetVisibleURL().host());
      titles.push_back(title.empty() ? L"New Tab" : base::UTF16ToWide(title));
    }
    std::vector<TabDisplay> rows;
    if (update_split_tabs_) {
      std::erase_if(sidebar_tabs_, [&](const auto& tab) {
        return !tab.second ||
               std::ranges::find(pages, tab.second.get()) == pages.end();
      });
    }
    for (size_t index = 0; index < titles.size(); ++index)
      rows.push_back({titles[index].c_str(), pages[index].get() == selected,
                      SidebarTabToken(pages[index].get())});
    const GURL url = selected ? selected->GetVisibleURL() : GURL();
    std::wstring address =
        url.has_host() ? base::UTF8ToWide(url.host()) : L"Search or Enter URL…";
    if (url.SchemeIs("http"))
      address = L"Not secure  ·  " + address;
    if (update_split_tabs_)
      UpdateSidebar(rows, pages, groups);
    api_->update(rows.data(), rows.size(), address.c_str(),
                 selected && selected->GetController().CanGoBack(),
                 selected && selected->GetController().CanGoForward(),
                 selected && selected->IsLoading(), selected != nullptr);
  }

  void UpdateSidebar(const std::vector<TabDisplay>& rows,
                     const std::vector<raw_ptr<content::WebContents>>& pages,
                     const std::vector<SplitGroup>& groups) {
    std::map<content::WebContents*, size_t> index;
    for (size_t i = 0; i < pages.size(); ++i)
      index.emplace(pages[i].get(), i);
    std::vector<std::array<size_t, kSplitLimit>> panes;
    std::vector<TabSplitDisplay> display;
    panes.reserve(groups.size());
    display.reserve(groups.size());
    for (const auto& group : groups) {
      auto& order = panes.emplace_back();
      for (size_t i = 0; i < group.pages.size(); ++i)
        order[i] = index.find(group.pages[i].get())->second;
      display.push_back({index.find(group.anchor.get())->second, order.data(),
                         group.pages.size()});
    }
    update_split_tabs_(rows.data(), rows.size(), display.data(), display.size(),
                       this, [](void* context, Action action, uintptr_t token) {
                         static_cast<WindowsWindow*>(context)->OnSplitTabAction(
                             action, token);
                       });
  }

  uintptr_t SidebarTabToken(content::WebContents* page) {
    if (!update_split_tabs_)
      return 0;
    const auto found = std::ranges::find_if(
        sidebar_tabs_,
        [page](const auto& tab) { return tab.second.get() == page; });
    if (found != sidebar_tabs_.end())
      return found->first;
    const auto token = next_sidebar_token_++;
    sidebar_tabs_.emplace(token, page->GetWeakPtr());
    return token;
  }

  void OnSplitTabAction(Action action, uintptr_t token) {
    const auto tab = sidebar_tabs_.find(token);
    if (tab == sidebar_tabs_.end())
      return;
    if (action == Action::kSelect)
      SelectSidebarPage(tab->second);
    else if (action == Action::kClose)
      CloseSidebarPage(tab->second);
  }

  void UpdatePanes(const SplitGroup* split) {
    split_layout_ = split ? std::optional(split->layout) : std::nullopt;
    const auto page_at = [&](size_t index) -> content::WebContents* {
      if (split)
        return index < split->pages.size() ? split->pages[index].get()
                                           : nullptr;
      return index == 0 ? active() : nullptr;
    };
    // A retained WebContents can move slots when the active group changes.
    for (size_t index = 0; index < panes_.size(); ++index) {
      auto& pane = panes_[index];
      if (pane.web->web_contents() != page_at(index))
        pane.web->SetWebContents(nullptr);
    }
    for (size_t index = 0; index < panes_.size(); ++index) {
      auto& pane = panes_[index];
      auto* page = page_at(index);
      if (pane.web->web_contents() != page)
        pane.web->SetWebContents(page);
      pane.frame->SetVisible(page != nullptr);
      const bool selected = split && page && page == active();
      if (selected != pane.selected) {
        pane.selected = selected;
        pane.frame->SetBorder(selected ? views::CreateRoundedRectBorder(
                                             kSplitFrameInset,
                                             appearance::kPageCornerRadius,
                                             ui::kColorSysPrimary)
                                       : nullptr);
      }
    }
    board_->InvalidateLayout();
  }

  void LayoutPanes() {
    if (!board_)
      return;
    const auto bounds = board_->GetLocalBounds();
    const auto frames = split_layout_ ? SplitFrames(bounds, *split_layout_)
                                      : std::vector<gfx::Rect>{bounds};
    for (size_t index = 0; index < frames.size(); ++index) {
      auto& pane = panes_[index];
      pane.frame->SetBoundsRect(frames[index]);
      auto page = pane.frame->GetLocalBounds();
      if (split_layout_)
        page.Inset(gfx::Insets(kSplitFrameInset));
      pane.web->SetBoundsRect(page);
    }
  }

  void OnPaneFocused(views::WebView* view) {
    if (!split_layout_ || command_open_ || !view->web_contents())
      return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WindowsWindow::ConfirmPaneFocus,
                                  weak_factory_.GetWeakPtr(),
                                  view->web_contents()->GetWeakPtr()));
  }

  void ConfirmPaneFocus(base::WeakPtr<content::WebContents> page) {
    if (!page || !host_ || !renderer_ || !split_layout_ || command_open_)
      return;
    const HWND child = views::HWNDForWidget(renderer_.get());
    const HWND focus = GetFocus();
    const auto* focus_manager = renderer_->GetFocusManager();
    if (!IsWindowVisible(child) || !focus || !focus_manager ||
        (focus != child && !IsChild(child, focus)))
      return;
    for (const auto& pane : panes_) {
      if (pane.web == focus_manager->GetFocusedView() &&
          pane.frame->IsDrawn() && pane.web->web_contents() == page.get()) {
        SelectFocusedPane(page.get());
        return;
      }
    }
  }

  void OpenCommandBar(bool new_tab) override {
    command_open_ = true;
    new_tab_ = new_tab;
    last_command_query_.reset();
    ranked_command_open_ = BeginCommandBar(
        new_tab, base::BindRepeating(&WindowsWindow::RefreshRankedCommand,
                                     weak_factory_.GetWeakPtr()));
    const std::wstring address =
        new_tab || !active()
            ? L""
            : base::UTF8ToWide(active()->GetVisibleURL().spec());
    api_->command_bar(new_tab, address.c_str());
  }

  void CloseWindow() override {
    EndRankedCommand();
    api_->close();
  }

  bool SupportsCommandHistory() const override {
    return refresh_command_results_ != nullptr;
  }

  bool SupportsSplitView() const override { return true; }

  bool SupportsSpaceSwitching() const override {
    return update_split_tabs_ && Desktop::SupportsSpaceSwitching();
  }

  bool IsCommandBarOpen() const override { return command_open_; }

  bool CanFocusAfterSpaceSwitch() const override {
    return host_ && GetForegroundWindow() == host_;
  }

  void FocusEmptyPage() override {
    if (!CanFocusAfterSpaceSwitch())
      return;
    if (focus_empty_page_)
      focus_empty_page_();
    else
      SetFocus(host_);
  }

  void SpaceChanged() override {
    if (!host_ || !update_space_picker_ || !SupportsSpaceSwitching())
      return;
    const auto spaces = Spaces();
    struct SpaceLabels {
      std::wstring title;
      std::wstring symbol;
    };
    std::vector<SpaceLabels> labels;
    labels.reserve(spaces.size());
    std::vector<SidebarRowDisplay> rows;
    rows.reserve(spaces.size());
    for (const auto& space : spaces) {
      const auto& label = labels.emplace_back(base::UTF16ToWide(space.title),
                                              base::UTF16ToWide(space.symbol));
      rows.push_back({SidebarRowKind::kSpace, space.id.c_str(),
                      label.title.c_str(), label.symbol.c_str(), space.selected,
                      false, false});
    }
    update_space_picker_(rows.data(), rows.size(), this,
                         [](void* context, const char* id) {
                           auto* window = static_cast<WindowsWindow*>(context);
                           if (id && *id)
                             window->SelectSpaceFromFooter(id);
                         });
  }

  void SelectSpaceFromFooter(std::string id) {
    // Finish dismissing the menu before a locally loaded Space repaints it.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<WindowsWindow> window, std::string id) {
                         if (window && window->CanFocusAfterSpaceSwitch())
                           window->SelectSpace(std::move(id), true);
                       },
                       weak_factory_.GetWeakPtr(), std::move(id)));
  }

  bool ShowFind(bool focus) override { return host_ && api_->show_find(focus); }

  void HideFind() override {
    if (host_)
      api_->hide_find();
  }

  void UpdateFindCount(int total, int ordinal, bool final) override {
    if (host_)
      api_->find_result(total, ordinal);
  }

  const wchar_t* ResolveInput(const wchar_t* text, bool* valid) {
    destination_ = Resolve(base::WideToUTF16(text), new_tab_);
    label_ = base::UTF16ToWide(destination_.label);
    *valid = destination_.url.is_valid();
    return label_.c_str();
  }

  void SubmitInput() {
    if (destination_.url.is_valid())
      Submit(destination_.url, new_tab_);
  }

  void GetCommandRows(const wchar_t* query,
                      int move,
                      bool clear_provider,
                      void* sink,
                      CommandResults results) {
    if (!ranked_command_open_) {
      results(sink, nullptr, 0, L"");
      return;
    }
    auto text = base::WideToUTF16(query);
    if (last_command_query_ != text) {
      EditCommandBar(text);
      last_command_query_ = std::move(text);
    }
    if (clear_provider)
      ClearCommandProvider();
    if (move) {
      CommandRows();
      MoveCommandSelection(move);
    }
    const auto rows = CommandRows();
    const auto provider = base::UTF16ToWide(CommandProvider());
    if (rows.empty() && CommandHistoryUnavailable()) {
      const CommandRowDisplay unavailable{CommandRowKind::kHistory,
                                          L"History is unavailable.",
                                          L"",
                                          L"",
                                          false,
                                          false};
      results(sink, &unavailable, 1, provider.c_str());
      return;
    }
    struct Text {
      std::wstring title, detail, action;
    };
    std::vector<Text> labels;
    std::vector<CommandRowDisplay> display;
    labels.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      const auto& label = labels.emplace_back(base::UTF16ToWide(row.title),
                                              base::UTF16ToWide(row.detail),
                                              base::UTF16ToWide(row.action));
      display.push_back({WinUICommandRowKind(row.type), label.title.c_str(),
                         label.detail.c_str(), label.action.c_str(),
                         row.selected, row.enabled});
    }
    results(sink, display.data(), display.size(), provider.c_str());
  }

  CommandResult SubmitRankedCommand(std::optional<size_t> index,
                                    bool provider_only) {
    switch (SubmitCommand(index, provider_only)) {
      case CommandSubmission::kNone:
        return CommandResult::kNone;
      case CommandSubmission::kProvider:
        return CommandResult::kProvider;
      case CommandSubmission::kDismiss:
        return CommandResult::kDismiss;
    }
  }

  void RefreshRankedCommand() {
    if (host_ && ranked_command_open_)
      refresh_command_results_();
  }

  void EndRankedCommand() {
    ranked_command_open_ = false;
    last_command_query_.reset();
    EndCommandBar();
  }

  void Layout(int x, int y, int width, int height, bool visible) {
    if (!renderer_)
      return;
    SetWindowPos(views::HWNDForWidget(renderer_.get()), nullptr, x, y, width,
                 height,
                 SWP_NOACTIVATE | SWP_NOZORDER |
                     (visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
  }

  void OnAction(Action action, size_t index) {
    switch (action) {
      case Action::kNewTab:
        Run(Command::kNewTab);
        break;
      case Action::kLocation:
        Run(Command::kLocation);
        break;
      case Action::kSelect:
        Select(index);
        break;
      case Action::kClose:
        CloseTab(index);
        break;
      case Action::kBack:
        Run(Command::kBack);
        break;
      case Action::kForward:
        Run(Command::kForward);
        break;
      case Action::kReload:
        Run(Command::kReload);
        break;
      case Action::kDevTools:
        Run(Command::kDevTools);
        break;
      case Action::kEndCommandSession:
        EndRankedCommand();
        break;
      case Action::kDismiss:
        command_open_ = false;
        if (active())
          active()->Focus();
        break;
      case Action::kCloseWindow:
        if (RequestClose())
          CloseWindow();
        break;
      case Action::kToggleSidebar:
        api_->toggle_sidebar();
        break;
      case Action::kFind:
        Run(Command::kFind);
        break;
      case Action::kNavigateSidebar: {
        const auto shortcut = static_cast<SidebarNavigation>(index >> 4);
        const int ordinal = index & 15;
        if (shortcut == SidebarNavigation::kNextSpace) {
          HandleSpaceShortcut(ui::VKEY_RIGHT, true, true);
        } else if (shortcut == SidebarNavigation::kPreviousSpace) {
          HandleSpaceShortcut(ui::VKEY_LEFT, true, true);
        } else if (shortcut == SidebarNavigation::kNumberedSpace &&
                   ordinal >= 1 && ordinal <= 9) {
          HandleSpaceShortcut(ui::VKEY_0 + ordinal, false, true);
        }
        break;
      }
    }
  }

  void OnClosed() {
    EndRankedCommand();
    DismissFind(false);
    ResetRenderer();
    host_ = nullptr;
    if (closed_)
      std::move(closed_).Run();
  }

  void ResetRenderer() {
    for (auto& pane : panes_)
      pane = {};
    board_ = nullptr;
    renderer_.reset();
  }

  struct Pane {
    raw_ptr<views::View> frame;
    raw_ptr<views::WebView> web;
    base::CallbackListSubscription focus;
    bool selected = false;
  };

  raw_ptr<Profile> profile_;
  base::OnceClosure closed_;
  raw_ptr<const UiApi> api_ = nullptr;
  HWND host_ = nullptr;
  std::unique_ptr<views::Widget> renderer_;
  raw_ptr<views::View> board_ = nullptr;
  std::array<Pane, kSplitLimit> panes_;
  std::optional<SplitLayout> split_layout_;
  base::WeakPtr<content::WebContents> previous_selection_;
  Destination destination_;
  std::wstring label_;
  std::optional<std::u16string> last_command_query_;
  RefreshCommandResults refresh_command_results_ = nullptr;
  UpdateSplitTabs update_split_tabs_ = nullptr;
  UpdateSpacePicker update_space_picker_ = nullptr;
  FocusEmptyPageControl focus_empty_page_ = nullptr;
  std::map<uintptr_t, base::WeakPtr<content::WebContents>> sidebar_tabs_;
  uintptr_t next_sidebar_token_ = 1;
  bool new_tab_ = true;
  bool ranked_command_open_ = false;
  bool command_open_ = false;
  base::WeakPtrFactory<WindowsWindow> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Desktop> CreateWindow(Profile* profile,
                                      base::OnceClosure closed) {
  return std::make_unique<WindowsWindow>(profile, std::move(closed));
}

}  // namespace aven
