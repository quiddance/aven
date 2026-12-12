#ifndef AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_
#define AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_

#include <algorithm>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "aven_view.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/cef_menu_model_delegate.h"
#include "include/views/cef_box_layout.h"
#include "include/views/cef_button_delegate.h"
#include "include/views/cef_display.h"
#include "include/views/cef_scroll_view.h"
#include "include/views/cef_textfield_delegate.h"
#include "include/views/cef_window_delegate.h"
#include "include/cef_task.h"
#include "include/wrapper/cef_closure_task.h"
#include "workspace.h"

namespace aven::linux_ui {

class SettingsWindow final : public CefWindowDelegate,
                             public CefButtonDelegate,
                             public CefTextfieldDelegate,
                             public CefMenuModelDelegate {
 public:
  struct Values {
    bool right = false;
    bool full_url = false;
    bool shift_quick_view = true;
  };

  enum class Change { kSidebarRight, kFullURL, kShiftQuickView };
  using Read = base::RepeatingCallback<Values()>;
  using Write = base::RepeatingCallback<desktop::WorkspaceResult(Change, bool)>;
  using Closed = base::OnceCallback<void(bool)>;

  struct WebsiteProfiles {
    struct Profile {
      std::string id;
      std::string title;
    };

    std::string active_profile;
    std::vector<Profile> profiles;
    std::vector<desktop::WebsiteProfileRule> rules;
  };

  struct WebsiteActions {
    base::RepeatingCallback<WebsiteProfiles()> read;
    base::RepeatingCallback<bool(const std::string&, const std::string&)>
        can_add;
    base::RepeatingCallback<desktop::WorkspaceResult(
        const std::string&,
        const std::optional<std::string>&)>
        write;
  };

  SettingsWindow(CefRefPtr<CefWindow> parent,
                 cef_color_t accent,
                 Read read,
                 Write write,
                 WebsiteActions websites,
                 Closed closed)
      : parent_(std::move(parent)),
        accent_(accent),
        read_(std::move(read)),
        write_(std::move(write)),
        websites_(std::move(websites)),
        closed_(std::move(closed)) {}

  void Show() {
    if (!window_) {
      CefWindow::CreateTopLevelWindow(this);
      return;
    }
    window_->Show();
    window_->Activate();
  }

  void CloseForParent() {
    closed_.Reset();
    read_.Reset();
    write_.Reset();
    websites_ = {};
    parent_ = nullptr;
    if (window_)
      window_->Close();
  }

  void Refresh() {
    if (window_ && read_) {
      values_ = read_.Run();
      ApplyValues();
    }
  }

 private:
  enum Control {
    kGeneral = 1,
    kLinks,
    kLeft,
    kRight,
    kFullURL,
    kShiftPreview,
    kWebsites,
    kWebsiteDone,
    kWebsiteAdd,
    kWebsiteProfile,
    kWebsiteReassign,
    kWebsiteRemove,
    kClose,
    kContents
  };

  struct WebsitePane {
    struct Row {
      std::string host;
      std::string profile_id;
      CefRefPtr<CefPanel> view;
      CefRefPtr<CefLabelButton> label;
      CefRefPtr<CefLabelButton> profile;
      CefRefPtr<CefLabelButton> remove;
    };

    CefRefPtr<CefPanel> view, editor, list;
    CefRefPtr<CefScrollView> scroll;
    CefRefPtr<CefTextfield> input;
    CefRefPtr<CefLabelButton> title, explanation, profile, add, empty, status,
        done;
    std::vector<Row> rows;
  };

  struct ProfileMenuAction {
    std::string host;
    std::string old_profile;
    std::string profile;
    size_t generation;
  };

  bool CanResize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMaximize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMinimize(CefRefPtr<CefWindow>) override { return false; }

  CefSize GetPreferredSize(CefRefPtr<CefView> view) override {
    return view->GetID() == 0
               ? CefSize(settings_bounds_.width, settings_bounds_.height)
               : CefSize();
  }

  CefRect GetInitialBounds(CefRefPtr<CefWindow>) override {
    constexpr int kWidth = 880;
    constexpr int kHeight = 670;
    if (!parent_) {
      settings_bounds_ = {0, 0, kWidth, kHeight};
      return settings_bounds_;
    }
    const auto bounds = parent_->GetBoundsInScreen();
    const auto display = CefDisplay::GetDisplayNearestPoint(
        {bounds.x + bounds.width / 2, bounds.y + bounds.height / 2}, true);
    const auto area = display ? display->GetWorkArea() : bounds;
    const int width = area.width > 0 ? std::min(area.width, kWidth) : kWidth;
    const int height =
        area.height > 0 ? std::min(area.height, kHeight) : kHeight;
    settings_bounds_ = {area.x + (area.width - width) / 2,
                        area.y + (area.height - height) / 2, width, height};
    return settings_bounds_;
  }

  bool GetLinuxWindowProperties(CefRefPtr<CefWindow>,
                                CefLinuxWindowProperties& properties) override {
    CefString(&properties.wayland_app_id) = "aven-prototype";
    CefString(&properties.wm_class_class) = "Aven";
    return true;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window_ = window;
    window_->SetTitle("Aven Settings");
    window_->SetSize({settings_bounds_.width, settings_bounds_.height});
    window_->SetToFillLayout();
    contents_ = CefPanel::CreatePanel(this);
    contents_->SetID(kContents);
    window_->AddChildView(contents_);
    rail_ = CefPanel::CreatePanel(nullptr);
    group_ = CefPanel::CreatePanel(nullptr);
    contents_->AddChildView(rail_);
    contents_->AddChildView(group_);
    rail_title_ = Label(rail_, "Aven Settings", "Sans, Bold 18px");
    browsing_ = Label(rail_, "Browsing", "Sans, Bold 12px");
    general_ = Button(rail_, kGeneral, "General");
    links_ = Button(rail_, kLinks, "Links");
    title_ = Label(contents_, "General", "Sans, Bold 28px");
    group_title_ = Label(group_, "Sidebar and address bar", "Sans, Bold 14px");
    position_ = Label(group_, "Sidebar position", "Sans, 13px");
    left_ = Button(group_, kLeft, "Left");
    right_ = Button(group_, kRight, "Right");
    full_url_ = Button(group_, kFullURL, "Show full URL in the address bar");
    shift_preview_ =
        Button(group_, kShiftPreview,
               "Open Quick View when clicking links with Shift held");
    routing_ = CefPanel::CreatePanel(nullptr);
    contents_->AddChildView(routing_);
    routing_title_ = Label(routing_, "Link routing", "Sans, Bold 14px");
    website_settings_ = Button(routing_, kWebsites, "Website Profiles…");
    BuildWebsiteProfiles();
    close_ = Button(contents_, kClose, "Close");
    close_->SetAccessibleName("Close Settings");
    close_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    status_ = Label(contents_, "", "Sans, 13px");
    status_->SetVisible(false);
    window_->SetAccelerator(kWebsiteDone, 27, false, false, false, true);
    window_->SetAccelerator(kClose, 'W', false, true, false, true);
    ApplyTheme();
    Refresh();
    Layout();
    window_->Show();
    general_->RequestFocus();
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow>) override {
    auto closed = std::move(closed_);
    window_ = nullptr;
    parent_ = nullptr;
    contents_ = rail_ = group_ = nullptr;
    rail_title_ = browsing_ = general_ = links_ = title_ = group_title_ =
        position_ = left_ = right_ = full_url_ = shift_preview_ = status_ =
            close_ = nullptr;
    read_.Reset();
    write_.Reset();
    websites_ = {};
    websites_pane_ = {};
    profile_menu_ = nullptr;
    routing_ = nullptr;
    website_settings_ = routing_title_ = nullptr;
    if (closed)
      CefPostTask(TID_UI,
                  base::BindOnce(std::move(closed), restore_parent_focus_));
  }

  void OnWindowClosing(CefRefPtr<CefWindow> window) override {
    restore_parent_focus_ = restore_parent_focus_ || window->IsActive();
  }

  void OnWindowBoundsChanged(CefRefPtr<CefWindow>, const CefRect&) override {
    if (status_)
      Layout();
  }

  void OnLayoutChanged(CefRefPtr<CefView> view, const CefRect&) override {
    if (status_ && view->GetID() == kContents)
      Layout();
  }

  void OnThemeChanged(CefRefPtr<CefView> view) override {
    if (status_ && window_ && view->IsSame(window_))
      ApplyTheme();
  }

  bool OnAccelerator(CefRefPtr<CefWindow> window, int command) override {
    if (command == kWebsiteDone) {
      if (websites_open_)
        SetWebsitesOpen(false);
      else
        RequestClose(window);
      return true;
    }
    if (command != kClose)
      return false;
    RequestClose(window);
    return true;
  }

  bool OnKeyEvent(CefRefPtr<CefWindow> window,
                  const CefKeyEvent& event) override {
    if (event.type != KEYEVENT_RAWKEYDOWN || event.windows_key_code != 27)
      return false;
    if (websites_open_)
      SetWebsitesOpen(false);
    else
      RequestClose(window);
    return true;
  }

  bool OnKeyEvent(CefRefPtr<CefTextfield> field,
                  const CefKeyEvent& event) override {
    if (!websites_open_ || !field->IsSame(websites_pane_.input) ||
        event.type != KEYEVENT_RAWKEYDOWN || event.windows_key_code != 13) {
      return false;
    }
    PostWebsiteSubmit();
    return true;
  }

  void OnAfterUserAction(CefRefPtr<CefTextfield>) override {
    if (!websites_open_)
      return;
    websites_pane_.status->SetVisible(false);
    UpdateWebsiteAdd();
  }

  void OnButtonPressed(CefRefPtr<CefButton> button) override {
    switch (button->GetID()) {
      case kGeneral:
      case kLinks:
        if (websites_open_)
          SetWebsitesOpen(false);
        links_selected_ = button->GetID() == kLinks;
        status_->SetVisible(false);
        ApplyValues();
        Layout();
        break;
      case kLeft:
      case kRight:
        Commit(Change::kSidebarRight, button->GetID() == kRight);
        break;
      case kFullURL:
        Commit(Change::kFullURL, !values_.full_url);
        break;
      case kShiftPreview:
        Commit(Change::kShiftQuickView, !values_.shift_quick_view);
        break;
      case kWebsites:
        SetWebsitesOpen(true);
        break;
      case kWebsiteDone:
        SetWebsitesOpen(false);
        break;
      case kWebsiteAdd:
        PostWebsiteSubmit();
        break;
      case kWebsiteProfile:
        ShowWebsiteProfileMenu(button, {}, website_selected_profile_);
        break;
      case kWebsiteReassign:
      case kWebsiteRemove:
        for (const auto& row : websites_pane_.rows) {
          if (row.profile->IsSame(button)) {
            ShowWebsiteProfileMenu(button, row.host, row.profile_id);
            return;
          }
          if (row.remove->IsSame(button)) {
            CefPostTask(TID_UI,
                        base::BindOnce(&SettingsWindow::ChangeWebsiteRule,
                                       CefRefPtr<SettingsWindow>(this),
                                       row.host, std::optional<std::string>(),
                                       row.profile_id, website_generation_));
            return;
          }
        }
        break;
      case kClose:
        RequestClose(window_);
        break;
    }
  }

  void RequestClose(CefRefPtr<CefWindow> window) {
    if (close_requested_)
      return;
    close_requested_ = true;
    restore_parent_focus_ = window->IsActive();
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<CefWindow> target) {
                              if (!target->IsClosed())
                                target->Close();
                            },
                            window));
  }

  CefRefPtr<CefLabelButton> Button(CefRefPtr<CefPanel> parent,
                                   int id,
                                   const CefString& text) {
    auto button = CefLabelButton::CreateLabelButton(this, text);
    button->SetID(id);
    button->SetFontList("Sans, 13px");
    button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_LEFT);
    button->SetInsets({0, 10, 0, 10});
    parent->AddChildView(button);
    return button;
  }

  CefRefPtr<CefLabelButton> Label(CefRefPtr<CefPanel> parent,
                                  const char* text,
                                  const char* type) {
    auto label = Button(parent, 0, text);
    label->SetFontList(type);
    label->SetFocusable(false);
    label->SetInkDropEnabled(false);
    label->SetInsets({});
    return label;
  }

  void BuildWebsiteProfiles() {
    auto& pane = websites_pane_;
    pane.view = CefPanel::CreatePanel(nullptr);
    contents_->AddChildView(pane.view);
    pane.title = Label(pane.view, "Website Profiles", "Sans, Bold 24px");
    pane.explanation = Label(
        pane.view, "Assign a profile to an exact website host.", "Sans, 13px");
    pane.editor = CefPanel::CreatePanel(nullptr);
    pane.view->AddChildView(pane.editor);
    pane.input = CefTextfield::CreateTextfield(this);
    pane.input->SetAccessibleName("Website host");
    pane.input->SetPlaceholderText("example.com");
    pane.editor->AddChildView(pane.input);
    pane.profile = Button(pane.editor, kWebsiteProfile, "");
    pane.add = Button(pane.editor, kWebsiteAdd, "Add");
    pane.add->SetAccessibleName("Add Website Profile");
    pane.add->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    pane.status = Label(pane.view, "", "Sans, 13px");
    pane.status->SetVisible(false);
    pane.scroll = CefScrollView::CreateScrollView(nullptr);
    pane.list = CefPanel::CreatePanel(nullptr);
    pane.scroll->SetContentView(pane.list);
    pane.view->AddChildView(pane.scroll);
    pane.empty = Label(pane.view, "No website profiles assigned", "Sans, 13px");
    pane.empty->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    pane.done = Button(pane.view, kWebsiteDone, "Done");
    pane.done->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
  }

  void SetWebsitesOpen(bool show) {
    if (websites_open_ == show)
      return;
    websites_open_ = show;
    ++website_generation_;
    if (profile_menu_)
      window_->CancelMenu();
    profile_menu_ = nullptr;
    profile_menu_actions_.clear();
    if (show) {
      website_data_ = websites_.read.Run();
      website_selected_profile_ = website_data_.active_profile;
      ClearWebsiteHost();
      websites_pane_.status->SetVisible(false);
      RenderWebsiteRules();
    }
    ApplyValues();
    Layout();
    if (show)
      websites_pane_.input->RequestFocus();
    else
      website_settings_->RequestFocus();
  }

  std::string WebsiteProfileName(const std::string& id) const {
    const auto profile = std::ranges::find(website_data_.profiles, id,
                                           &WebsiteProfiles::Profile::id);
    return profile == website_data_.profiles.end() ? "Choose Profile"
                                                   : profile->title;
  }

  void UpdateWebsiteAdd() {
    auto& pane = websites_pane_;
    pane.add->SetEnabled(websites_.can_add &&
                         websites_.can_add.Run(pane.input->GetText().ToString(),
                                               website_selected_profile_));
    const auto name = WebsiteProfileName(website_selected_profile_);
    pane.profile->SetText(name + "  ▾");
    pane.profile->SetAccessibleName("Website profile: " + name);
  }

  void RenderWebsiteRules() {
    auto& pane = websites_pane_;
    pane.list->RemoveAllChildViews();
    pane.rows.clear();
    for (const auto& rule : website_data_.rules) {
      auto row = CefPanel::CreatePanel(nullptr);
      pane.list->AddChildView(row);
      auto label = Label(row, rule.host.c_str(), "Sans, 13px");
      label->SetTooltipText(rule.host);
      label->SetAccessibleName(rule.host);
      auto profile = Button(row, kWebsiteReassign,
                            WebsiteProfileName(rule.profile_id) + "  ▾");
      profile->SetAccessibleName("Profile for " + rule.host + ": " +
                                 WebsiteProfileName(rule.profile_id));
      auto remove = Button(row, kWebsiteRemove, "−");
      remove->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      remove->SetAccessibleName("Remove rule for " + rule.host);
      remove->SetTooltipText("Remove rule for " + rule.host);
      pane.rows.push_back(
          {rule.host, rule.profile_id, row, label, profile, remove});
    }
    pane.empty->SetVisible(pane.rows.empty());
    pane.scroll->SetVisible(!pane.rows.empty());
    UpdateWebsiteAdd();
    ApplyWebsiteTheme();
    Layout();
  }

  void ShowWebsiteProfileMenu(CefRefPtr<CefButton> button,
                              const std::string& host,
                              const std::string& selected) {
    if (!websites_open_ || !button->IsAttached())
      return;
    profile_menu_ = CefMenuModel::CreateMenuModel(this);
    profile_menu_actions_.clear();
    for (const auto& profile : website_data_.profiles) {
      const int id = ++last_menu_command_;
      profile_menu_actions_.emplace(
          id,
          ProfileMenuAction{host, selected, profile.id, website_generation_});
      profile_menu_->AddRadioItem(id, profile.title, 1);
      profile_menu_->SetChecked(id, profile.id == selected);
    }
    const auto bounds = button->GetBoundsInScreen();
    window_->ShowMenu(profile_menu_, {bounds.x, bounds.y + bounds.height},
                      CEF_MENU_ANCHOR_TOPLEFT);
  }

  void ExecuteCommand(CefRefPtr<CefMenuModel>,
                      int command,
                      cef_event_flags_t) override {
    const auto item = profile_menu_actions_.find(command);
    if (!websites_open_ || item == profile_menu_actions_.end() ||
        item->second.generation != website_generation_) {
      return;
    }
    const auto& selection = item->second;
    if (selection.host.empty()) {
      website_selected_profile_ = selection.profile;
      UpdateWebsiteAdd();
      return;
    }
    CefPostTask(TID_UI,
                base::BindOnce(&SettingsWindow::ChangeWebsiteRule,
                               CefRefPtr<SettingsWindow>(this), selection.host,
                               std::optional<std::string>(selection.profile),
                               selection.old_profile, selection.generation));
  }

  void PostWebsiteSubmit() {
    if (!websites_open_ || !websites_.can_add)
      return;
    const auto text = websites_pane_.input->GetText().ToString();
    if (text.find_first_not_of(" \t\r\n") == text.npos)
      return;
    CefPostTask(
        TID_UI,
        base::BindOnce(
            [](CefRefPtr<SettingsWindow> self, const std::string& text,
               const std::string& profile, size_t generation) {
              if (!self->window_ || generation != self->website_generation_ ||
                  !self->websites_.can_add ||
                  self->websites_pane_.input->GetText().ToString() != text)
                return;
              if (!self->websites_.can_add.Run(text, profile)) {
                self->ShowWebsiteError(
                    "Enter a valid website host and select a profile.");
                self->websites_pane_.input->RequestFocus();
                return;
              }
              self->ChangeWebsiteRule(text, profile, {}, generation);
            },
            CefRefPtr<SettingsWindow>(this), text, website_selected_profile_,
            website_generation_));
  }

  void ChangeWebsiteRule(const std::string& host,
                         const std::optional<std::string>& profile,
                         const std::string& old_profile,
                         size_t generation) {
    if (!window_ || !websites_open_ || close_requested_ || !websites_.write ||
        generation != website_generation_) {
      return;
    }
    const bool adding = old_profile.empty();
    if (!adding) {
      const auto current = websites_.read.Run();
      const auto row = std::ranges::find(current.rules, host,
                                         &desktop::WebsiteProfileRule::host);
      if (row == current.rules.end() || row->profile_id != old_profile)
        return;
    }
    const auto result = websites_.write.Run(host, profile);
    if (!result) {
      ShowWebsiteError(result.error.empty()
                           ? "Could not save this website profile."
                           : result.error);
      if (adding)
        websites_pane_.input->RequestFocus();
      else if (auto row = std::ranges::find(websites_pane_.rows, host,
                                            &WebsitePane::Row::host);
               row != websites_pane_.rows.end()) {
        (profile ? row->profile : row->remove)->RequestFocus();
      }
      return;
    }
    websites_pane_.status->SetVisible(false);
    if (adding)
      ClearWebsiteHost();
    website_data_ = websites_.read.Run();
    RenderWebsiteRules();
    const auto row =
        std::ranges::find(websites_pane_.rows, host, &WebsitePane::Row::host);
    if (!adding && profile && row != websites_pane_.rows.end())
      row->profile->RequestFocus();
    else
      websites_pane_.input->RequestFocus();
  }

  void ClearWebsiteHost() {
    // The CEF wrapper declines empty SetText arguments.
    websites_pane_.input->SelectAll(false);
    websites_pane_.input->ExecuteCommand(CEF_TFC_DELETE);
  }

  void ShowWebsiteError(const std::string& message) {
    auto& status = websites_pane_.status;
    status->SetText(message);
    status->SetAccessibleName(message);
    status->SetVisible(true);
  }

  void LayoutWebsiteProfiles(int x, int width, int height) {
    auto& pane = websites_pane_;
    constexpr int kRow = 42;
    constexpr int kInset = 10;
    const int profile = std::min(152, width / 4 + 18);
    const int list_height = std::max(24, height - 285);
    pane.view->SetBounds({x, 0, width, height});
    pane.title->SetBounds({0, 44, width, 44});
    pane.explanation->SetBounds({0, 88, width, 32});
    pane.editor->SetBounds({0, 132, width, 56});
    pane.input->SetBounds({10, 10, std::max(44, width - profile - 90), 36});
    pane.profile->SetBounds({width - profile - 70, 10, profile, 36});
    pane.add->SetBounds({width - 62, 10, 52, 36});
    pane.status->SetBounds({0, 192, width, 24});
    pane.scroll->SetBounds({0, 222, width, list_height});
    pane.list->SetSize(
        {width,
         std::max(list_height, static_cast<int>(pane.rows.size()) * kRow)});
    pane.empty->SetBounds({0, 222, width, std::min(list_height, 95)});
    pane.done->SetBounds({width - 174, height - 52, 78, 34});
    for (size_t i = 0; i < pane.rows.size(); ++i) {
      const auto& row = pane.rows[i];
      const int edge = width - 20;
      row.view->SetBounds({0, static_cast<int>(i) * kRow, edge, kRow});
      row.label->SetBounds({kInset, 3, std::max(0, edge - profile - 60), 36});
      row.profile->SetBounds({edge - profile - 40, 3, profile, 36});
      row.remove->SetBounds({edge - 34, 3, 32, 36});
    }
  }

  void ApplyWebsiteTheme() {
    auto& pane = websites_pane_;
    pane.view->SetVisible(websites_open_);
    pane.view->SetEnabled(websites_open_);
    pane.view->SetBackgroundColor(surface_);
    pane.editor->SetBackgroundColor(group_color_);
    pane.scroll->SetBackgroundColor(group_color_);
    pane.list->SetBackgroundColor(group_color_);
    pane.input->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorTextfieldBackground));
    const auto secondary = Blend(surface_, text_, 0.74);
    const auto action = Blend(group_color_, text_, 0.075);
    StyleButton(pane.title, surface_, text_, secondary);
    StyleButton(pane.explanation, surface_, secondary, secondary);
    StyleButton(pane.status, surface_, text_, secondary);
    StyleButton(pane.empty, group_color_, secondary, secondary);
    for (const auto& button : {pane.profile, pane.add, pane.done})
      StyleButton(button, action, text_, secondary);
    for (const auto& row : pane.rows) {
      row.view->SetBackgroundColor(group_color_);
      StyleButton(row.label, group_color_, text_, secondary);
      StyleButton(row.profile, action, text_, secondary);
      StyleButton(row.remove, group_color_, text_, secondary);
    }
  }

  void Layout() {
    const auto bounds = contents_->GetBounds();
    constexpr int kRailWidth = 208;
    constexpr int kPaneInset = 28;
    const int width = std::max(210, bounds.width - kRailWidth - 2 * kPaneInset);
    const int pane = kRailWidth + kPaneInset;
    rail_->SetBounds({0, 0, kRailWidth, bounds.height});
    rail_title_->SetBounds({18, 44, kRailWidth - 36, 32});
    general_->SetBounds({10, 89, kRailWidth - 20, 36});
    browsing_->SetBounds({20, 145, kRailWidth - 40, 22});
    links_->SetBounds({10, 174, kRailWidth - 20, 36});
    title_->SetBounds({pane, 44, width, 52});
    group_->SetBounds({pane, 112, width, links_selected_ ? 106 : 151});
    group_title_->SetBounds({14, 12, width - 28, 26});
    position_->SetBounds({14, 47, width - 173, 34});
    left_->SetBounds({width - 154, 47, 66, 34});
    right_->SetBounds({width - 84, 47, 70, 34});
    full_url_->SetBounds({14, 95, width - 28, 38});
    shift_preview_->SetBounds({14, 49, width - 28, 38});
    routing_->SetBounds({pane, 230, width, 106});
    routing_title_->SetBounds({14, 12, width - 28, 26});
    website_settings_->SetBounds({14, 48, width - 28, 38});
    status_->SetBounds({pane, links_selected_ ? 348 : 274, width, 30});
    close_->SetBounds({bounds.width - 112, bounds.height - 52, 84, 34});
    LayoutWebsiteProfiles(pane, width, bounds.height);
  }

  void Commit(Change change, bool value) {
    if (!write_)
      return;
    const auto result = write_.Run(change, value);
    Refresh();
    if (result) {
      status_->SetVisible(false);
    } else {
      status_->SetText(result.error.empty() ? "Could not save this setting."
                                            : result.error);
      status_->SetVisible(true);
    }
  }

  void ApplyTheme() {
    surface_ = window_->GetThemeColor(CEF_ColorPrimaryBackground);
    text_ = window_->GetThemeColor(CEF_ColorPrimaryForeground);
    rail_color_ = Blend(surface_, accent_, 0.055);
    group_color_ = Blend(surface_, text_, 0.035);
    window_->SetBackgroundColor(surface_);
    contents_->SetBackgroundColor(surface_);
    rail_->SetBackgroundColor(rail_color_);
    group_->SetBackgroundColor(group_color_);
    ApplyValues();
  }

  void ApplyValues() {
    const auto choice = [&](CefRefPtr<CefLabelButton> button,
                            const std::string& label, cef_color_t fill,
                            bool selected) {
      button->SetAccessibleName(label + (selected ? ", selected" : ""));
      StyleButton(button, selected ? Blend(fill, text_, 0.105) : fill, text_,
                  text_);
    };
    const auto toggle = [&](CefRefPtr<CefLabelButton> button,
                            const std::string& label, bool on) {
      const std::string state = on ? "On" : "Off";
      button->SetText(label + "  ·  " + state);
      button->SetAccessibleName(label + ", " + state);
      StyleButton(button, Blend(group_color_, text_, on ? 0.105 : 0.035), text_,
                  text_);
    };
    choice(general_, "General", rail_color_, !links_selected_);
    choice(links_, "Links", rail_color_, links_selected_);
    choice(left_, "Sidebar position, Left", group_color_, !values_.right);
    choice(right_, "Sidebar position, Right", group_color_, values_.right);
    toggle(full_url_, "Show full URL in the address bar", values_.full_url);
    toggle(shift_preview_,
           "Open Quick View when clicking links with Shift held",
           values_.shift_quick_view);
    title_->SetText(links_selected_ ? "Links" : "General");
    group_title_->SetText(links_selected_ ? "Quick View"
                                          : "Sidebar and address bar");
    StyleButton(rail_title_, rail_color_, text_, text_);
    const auto secondary = Blend(rail_color_, text_, 0.74);
    StyleButton(browsing_, rail_color_, secondary, secondary);
    StyleButton(title_, surface_, text_, text_);
    StyleButton(group_title_, group_color_, text_, text_);
    StyleButton(position_, group_color_, text_, text_);
    StyleButton(status_, surface_, text_, text_);
    StyleButton(close_, Blend(surface_, text_, 0.08), text_, text_);
    for (const auto& item : {position_, left_, right_, full_url_}) {
      item->SetVisible(!links_selected_);
      item->SetEnabled(!links_selected_);
    }
    shift_preview_->SetVisible(links_selected_);
    shift_preview_->SetEnabled(links_selected_);
    title_->SetVisible(!websites_open_);
    group_->SetVisible(!websites_open_);
    group_->SetEnabled(!websites_open_);
    routing_->SetVisible(links_selected_ && !websites_open_);
    routing_->SetEnabled(links_selected_ && !websites_open_);
    routing_->SetBackgroundColor(group_color_);
    StyleButton(routing_title_, group_color_, text_, text_);
    StyleButton(website_settings_, Blend(group_color_, text_, 0.035), text_,
                text_);
    ApplyWebsiteTheme();
  }

  CefRefPtr<CefWindow> parent_;
  CefRefPtr<CefWindow> window_;
  CefRefPtr<CefPanel> contents_, rail_, group_;
  CefRefPtr<CefPanel> routing_;
  CefRefPtr<CefLabelButton> routing_title_, website_settings_;
  CefRefPtr<CefLabelButton> close_;
  CefRefPtr<CefLabelButton> rail_title_, browsing_, general_, links_, title_,
      group_title_, position_, left_, right_, full_url_, shift_preview_,
      status_;
  cef_color_t accent_;
  cef_color_t surface_ = 0;
  cef_color_t rail_color_ = 0;
  cef_color_t group_color_ = 0;
  cef_color_t text_ = 0;
  Read read_;
  Write write_;
  WebsiteActions websites_;
  WebsitePane websites_pane_;
  WebsiteProfiles website_data_;
  CefRefPtr<CefMenuModel> profile_menu_;
  std::map<int, ProfileMenuAction> profile_menu_actions_;
  std::string website_selected_profile_;
  int last_menu_command_ = 0;
  size_t website_generation_ = 0;
  Closed closed_;
  Values values_;
  CefRect settings_bounds_{0, 0, 880, 670};
  bool links_selected_ = false;
  bool websites_open_ = false;
  bool restore_parent_focus_ = false;
  bool close_requested_ = false;
  IMPLEMENT_REFCOUNTING(SettingsWindow);
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_
