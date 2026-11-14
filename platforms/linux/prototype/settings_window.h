#ifndef AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_
#define AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_

#include <algorithm>
#include <string>
#include <utility>

#include "aven_view.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/views/cef_button_delegate.h"
#include "include/views/cef_display.h"
#include "include/views/cef_window_delegate.h"
#include "include/cef_task.h"
#include "include/wrapper/cef_closure_task.h"
#include "workspace.h"

namespace aven::linux_ui {

class SettingsWindow final : public CefWindowDelegate,
                             public CefButtonDelegate {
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

  SettingsWindow(CefRefPtr<CefWindow> parent,
                 cef_color_t accent,
                 Read read,
                 Write write,
                 Closed closed)
      : parent_(std::move(parent)),
        accent_(accent),
        read_(std::move(read)),
        write_(std::move(write)),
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
    kClose,
    kContents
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
    close_ = Button(contents_, kClose, "Close");
    close_->SetAccessibleName("Close Settings");
    close_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    status_ = Label(contents_, "", "Sans, 13px");
    status_->SetVisible(false);
    window_->SetAccelerator(kClose, 27, false, false, false, true);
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
    if (command != kClose)
      return false;
    RequestClose(window);
    return true;
  }

  bool OnKeyEvent(CefRefPtr<CefWindow> window,
                  const CefKeyEvent& event) override {
    if (event.type != KEYEVENT_RAWKEYDOWN || event.windows_key_code != 27)
      return false;
    RequestClose(window);
    return true;
  }

  void OnButtonPressed(CefRefPtr<CefButton> button) override {
    switch (button->GetID()) {
      case kGeneral:
      case kLinks:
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
    status_->SetBounds({pane, 274, width, 30});
    close_->SetBounds({bounds.width - 112, bounds.height - 52, 84, 34});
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
  }

  CefRefPtr<CefWindow> parent_;
  CefRefPtr<CefWindow> window_;
  CefRefPtr<CefPanel> contents_, rail_, group_;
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
  Closed closed_;
  Values values_;
  CefRect settings_bounds_{0, 0, 880, 670};
  bool links_selected_ = false;
  bool restore_parent_focus_ = false;
  bool close_requested_ = false;
  IMPLEMENT_REFCOUNTING(SettingsWindow);
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_SETTINGS_WINDOW_H_
