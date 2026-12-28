#ifndef AVEN_WINDOWS_WINUI_SITE_TRANSPARENCY_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_SITE_TRANSPARENCY_SETTINGS_H_

#include <chrono>
#include <cmath>
#include <ctime>
#include <cwchar>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "AvenPrompt.h"
#include "../chromium/settings_site_styles_bridge.h"
#include "SettingsStyle.h"
#include "SiteScriptControl.h"
#include "SiteTintControl.h"

namespace aven::winui {

class SiteTransparencySettings {
 public:
  static bool Available(const SiteStyleSettingsCallbacks& c) {
    return c.read && c.set && c.update && c.can_edit_current && c.open_draft &&
           c.read_draft && c.edit_draft && c.save_draft && c.close_draft;
  }
  SiteTransparencySettings(void* context,
                           HWND settings,
                           SiteStyleSettingsCallbacks callbacks,
                           std::weak_ptr<int> owner,
                           std::function<bool()> admitted,
                           std::function<void(bool)> navigate)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        admitted_(std::move(admitted)),
        navigate_(std::move(navigate)) {
    summary_.Spacing(12);
    summary_.Children().Append(Label(L"Web transparency", 15, true));
    Name(transparent_, L"Make supported websites transparent");
    StackPanel summary_rows;
    AppendSettingsRow(summary_rows, L"Make supported websites transparent",
                      transparent_);
    launcher_.Content(box_value(L"Site Transparency\u2026"));
    Name(launcher_, L"Site transparency settings");
    AppendSettingsRow(summary_rows,
                      L"Find supported sites and manage custom rules",
                      launcher_);
    summary_.Children().Append(SettingsCard(summary_rows));
    root_.Spacing(12);
    root_.Visibility(Visibility::Collapsed);
    root_.Children().Append(Label(
        L"Search website styles or edit the current site. Subdomains inherit "
        L"the closest site rule."));
    search_.Header(box_value(L"Search sites"));
    // Keep even multibyte pasted host names within Core's 16 KiB read limit.
    search_.MaxLength(4096);
    Name(search_, L"Search site transparency rules");
    root_.Children().Append(search_);
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.Spacing(8);
    current_.Content(box_value(L"Edit Current Site"));
    add_.Content(box_value(L"Add Site"));
    edit_.Content(box_value(L"Edit Selected Site"));
    for (const auto& button : {current_, add_, edit_})
      actions.Children().Append(button);
    root_.Children().Append(actions);
    sites_.SelectionMode(ListViewSelectionMode::Single);
    sites_.MaxHeight(360);
    Name(sites_, L"Sites and custom transparency rules");
    root_.Children().Append(sites_);
    empty_ = Label(L"No sites found");
    root_.Children().Append(empty_);
    count_ = Label(L"");
    root_.Children().Append(count_);
    root_.Children().Append(
        Label(L"Community website styles by Transparent Zen, MIT licensed. "
              L"Custom CSS is applied after community styles."));
    automatic_.Header(box_value(L"Update styles automatically"));
    Name(automatic_, L"Update site styles automatically once a day");
    root_.Children().Append(Label(L"Community styles", 15, true));
    StackPanel update_rows;
    AppendSettingsRow(update_rows, L"Update styles automatically", automatic_);
    update_.Content(box_value(L"Update Now"));
    AppendSettingsRow(update_rows, L"Check for new website styles", update_);
    root_.Children().Append(SettingsCard(update_rows));
    status_ = Label(L"");
    error_ = Label(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    // ContentDialog is a separate popup. Keep its theme in sync with
    // Settings without replacing the editor or its focused field.
    root_.ActualThemeChanged([this, life](auto&&, auto&&) {
      if (life.expired() || !dialog_)
        return;
      dialog_.RequestedTheme(root_.ActualTheme());
      if (reset_confirm_ && dialog_.IsLoaded())
        AvenPrompt::Decorate(dialog_, PromptKind::kDestructive);
    });
    launcher_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !CanAct())
        return;
      Show(true);
      search_.Focus(FocusState::Programmatic);
    });
    search_.TextChanged([this, life](auto&&, auto&&) {
      if (!life.expired() && !rendering_)
        Refresh();
    });
    transparent_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !rendering_)
        Set(false, transparent_.IsOn());
    });
    automatic_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !rendering_)
        Set(true, automatic_.IsOn());
    });
    current_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        OpenEditor("", true);
    });
    add_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        OpenEditor("", false);
    });
    edit_.Click([this, life](auto&&, auto&&) {
      const auto index = sites_.SelectedIndex();
      if (!life.expired() && index >= 0 && size_t(index) < rows_.size())
        OpenEditor(rows_[index].host, false);
    });
    sites_.SelectionChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        edit_.IsEnabled(readable_ && sites_.SelectedIndex() >= 0);
    });
    update_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !CanAct())
        return;
      const bool started = callbacks_.update(context_, settings_);
      if (life.expired())
        return;
      Refresh();
      if (!started)
        error_.Text(L"Could not start the style update. Try again.");
    });
    Refresh();
  }
  ~SiteTransparencySettings() {
    Close();
    lifetime_.reset();
  }
  StackPanel summary() const { return summary_; }
  StackPanel root() const { return root_; }
  bool EditCurrent() {
    const auto life = std::weak_ptr<int>(lifetime_);
    Show(true);
    if (life.expired() || !shown_)
      return false;
    root_.UpdateLayout();
    if (life.expired() || !shown_)
      return false;
    OpenEditor("", true);
    return !!dialog_;
  }
  bool dialog_open() const { return !!dialog_; }
  void WindowActivationChanged(bool active) {
    active_ = active;
    if (script_)
      script_->WindowActivationChanged(active);
    if (!active)
      EndPreview();
  }
  void BackToGeneral() {
    if (shown_ && !dialog_) {
      Show(false);
      launcher_.Focus(FocusState::Programmatic);
    }
  }
  void Show(bool visible) {
    if (dialog_)
      return;
    shown_ = visible;
    root_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    navigate_(visible);
    if (visible)
      Refresh();
  }
  void Dismiss() {
    if (dialog_)
      dialog_.Hide();
  }
  void Close() {
    if (dialog_) {
      dialog_.Closed(closed_token_);
      reset_confirm_ = false;
      dialog_.Hide();
    }
    DisposeDraft();
  }
  bool Refresh() {
    if (owner_.expired() || calling_)
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    struct Snapshot {
      bool transparent = false, automatic = false, updating = false;
      double checked = 0;
      int64_t count = 0;
      unsigned calls = 0;
      std::string error;
      std::vector<Row> rows;
    } next;
    const auto query = to_string(search_.Text());
    calling_ = true;
    const bool read = callbacks_.read(
        context_, settings_, query.c_str(), &next,
        [](void* sink, int32_t transparent, int32_t automatic, int32_t updating,
           double checked, int64_t count, const char* error) {
          auto& next = *static_cast<Snapshot*>(sink);
          ++next.calls;
          next.transparent = transparent;
          next.automatic = automatic;
          next.updating = updating;
          next.checked = checked;
          next.count = count;
          next.error = error ? error : "";
        },
        [](void* sink, const char* host, int32_t custom, int32_t enabled) {
          if (host)
            static_cast<Snapshot*>(sink)->rows.push_back(
                {host, !!custom, !!enabled});
        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    readable_ = read && next.calls == 1;
    rendering_ = true;
    transparent_.IsOn(readable_ && next.transparent);
    automatic_.IsOn(readable_ && next.automatic);
    for (const auto& control : std::vector<Control>{
             transparent_, automatic_, launcher_, current_, add_, search_})
      control.IsEnabled(readable_);
    update_.IsEnabled(readable_ && !next.updating);
    current_.Visibility(readable_ &&
                                callbacks_.can_edit_current(context_, settings_)
                            ? Visibility::Visible
                            : Visibility::Collapsed);
    auto rows = readable_ ? std::move(next.rows) : std::vector<Row>{};
    // Background status refreshes must not recreate the scrolled list.
    if (rows != rows_) {
      const auto selected = sites_.SelectedIndex();
      const auto host = selected >= 0 && size_t(selected) < rows_.size()
                            ? rows_[selected].host
                            : "";
      rows_ = std::move(rows);
      sites_.Items().Clear();
      for (size_t index = 0; index < rows_.size(); ++index) {
        const auto& row = rows_[index];
        auto label = to_hstring(row.host);
        if (row.custom)
          label = label + (row.enabled ? L"  \u00b7 Custom" : L"  \u00b7 Off");
        sites_.Items().Append(box_value(label));
        if (row.host == host)
          sites_.SelectedIndex(int32_t(index));
      }
    }
    edit_.IsEnabled(readable_ && sites_.SelectedIndex() >= 0);
    empty_.Visibility(readable_ && rows_.empty() ? Visibility::Visible
                                                 : Visibility::Collapsed);
    count_.Text(to_hstring(next.count) + L" supported sites");
    std::wstring status;
    if (!readable_)
      status = L"Site styles are unavailable for this session.";
    else if (next.updating)
      status = L"Updating website styles\u2026";
    else if (std::isfinite(next.checked) && next.checked > 0 &&
             next.checked < 32503680000.0) {
      const auto time = static_cast<__time64_t>(next.checked);
      tm local{};
      wchar_t text[128]{};
      if (!_localtime64_s(&local, &time) &&
          std::wcsftime(text, 128, L"%x %X", &local))
        status = std::wstring(L"Last checked: ") + text;
    } else
      status = L"Using the included website styles.";
    status_.Text(status);
    error_.Text(readable_ ? to_hstring(next.error) : hstring{});
    rendering_ = false;
    return readable_;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Row {
    std::string host;
    bool custom, enabled;
    bool operator==(const Row&) const = default;
  };
  struct DraftValues {
    std::string host, css;
    bool enabled = false, exact = false, valid = false;
    unsigned calls = 0;
  };
  static void DraftSink(void* sink,
                        const char* host,
                        int32_t enabled,
                        const char* css,
                        int32_t exact,
                        int32_t valid) {
    auto& values = *static_cast<DraftValues*>(sink);
    ++values.calls;
    values.host = host ? host : "";
    values.css = css ? css : "";
    values.enabled = enabled;
    values.exact = exact;
    values.valid = valid;
  }
  static TextBlock Label(const wchar_t* text,
                         double size = 13,
                         bool heading = false) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, size > 20 ? Automation::Peers::AutomationHeadingLevel::Level1
                           : Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }
  bool CanAct() {
    return !owner_.expired() && !calling_ && readable_ && admitted_();
  }
  static void Error(void* sink, const wchar_t* text) {
    if (text)
      *static_cast<std::wstring*>(sink) = text;
  }
  void Set(bool automatic, bool value) {
    if (!CanAct()) {
      Refresh();
      return;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    std::wstring error;
    const bool saved =
        callbacks_.set(context_, settings_, automatic, value, &error, Error);
    if (life.expired())
      return;
    Refresh();
    if (!saved)
      error_.Text(error.empty() ? L"Could not save this preference. Try again."
                                : error);
  }
  void OpenEditor(const std::string& host, bool current) {
    if (dialog_ || !CanAct())
      return;
    editor_life_ = std::make_shared<int>(0);
    const auto life = std::weak_ptr<int>(editor_life_);
    const auto release = callbacks_.close_draft;
    auto* draft =
        callbacks_.open_draft(context_, settings_, host.c_str(), current);
    if (life.expired()) {
      if (draft)
        release(draft);
      return;
    }
    if (!draft) {
      error_.Text(
          L"Choose a website with an HTTP or HTTPS address, or add a site.");
      return;
    }
    draft_ = draft;
    DraftValues values;
    if (!callbacks_.read_draft(context_, settings_, draft_, &values,
                               DraftSink) ||
        values.calls != 1) {
      DisposeDraft();
      return;
    }
    try {
      dialog_ = ContentDialog();
      dialog_.XamlRoot(root_.XamlRoot());
      dialog_.Title(box_value(L"Site Appearance"));
      winui::AvenPrompt::Decorate(dialog_, PromptKind::kNormal, true);
      dialog_.PrimaryButtonText(L"Save");
      dialog_.CloseButtonText(L"Cancel");
      dialog_.SecondaryButtonText(values.exact ? L"Reset" : L"");
      dialog_.DefaultButton(ContentDialogButton::Primary);
      editor_ = StackPanel();
      editor_.Spacing(12);
      editor_.MinWidth(260);
      host_ = TextBox();
      host_.Header(box_value(L"Site"));
      host_.Text(to_hstring(values.host));
      Name(host_, L"Website host for this style");
      host_.MaxLength(16384);
      enabled_ = ToggleSwitch();
      enabled_.Header(box_value(L"Use transparency for this site"));
      Name(enabled_, L"Use transparency for this site");
      enabled_.IsOn(values.enabled);
      css_ = TextBox();
      css_.Header(box_value(L"Custom CSS"));
      css_.FontFamily(Media::FontFamily(L"Consolas"));
      css_.AcceptsReturn(true);
      css_.TextWrapping(TextWrapping::Wrap);
      css_.MinHeight(104);
      css_.MaxHeight(188);
      css_.MaxLength(100000);
      css_.Text(to_hstring(values.css));
      Name(css_, L"Custom CSS, up to 100 kilobytes");
      hidden_ = StackPanel();
      hidden_.Spacing(4);
      custom_ = CheckBox();
      custom_.Content(box_value(L"Use custom CSS"));
      const int choice = HiddenElements();
      legacy_ = !callbacks_.appearance || choice == -2;
      if (legacy_)
        custom_.Visibility(Visibility::Collapsed);
      else if (choice < 0) {
        DisposeDraft();
        error_.Text(L"Site appearance is unavailable.");
        return;
      }
      custom_.IsChecked(choice == 1);
      custom_.Click([this, life](auto&&, auto&&) {
        if (!life.expired())
          Validate();
      });
      actions_ = StackPanel();
      actions_.Orientation(Orientation::Horizontal);
      actions_.Spacing(8);
      clear_css_ = Button();
      auto clear = clear_css_;
      clear.Content(box_value(L"Clear CSS"));
      clear.Click([this, life](auto&&, auto&&) {
        if (!life.expired() && !composing_)
          css_.Text(L"");
      });
      actions_.Children().Append(clear);
      preview_ = Button();
      if (legacy_)
        preview_.Visibility(Visibility::Collapsed);
      preview_.Content(box_value(L"Preview"));
      preview_.Click([this, life](auto&&, auto&&) {
        if (life.expired())
          return;
        if (previewing_) {
          EndPreview();
          return;
        }
        if (!Validate() || life.expired())
          return;
        StartPreview();
      });
      actions_.Children().Append(preview_);
      editor_error_ = Label(L"");
      Automation::AutomationProperties::SetLiveSetting(
          editor_error_, Automation::Peers::AutomationLiveSetting::Polite);
      if (!legacy_ && callbacks_.editor)
        BuildTabs(life);
      editor_.Children().Append(host_);
      if (script_) {
        editor_.Children().Append(inheritance_);
        editor_.Children().Append(colors_);
      }
      for (const auto& control : std::vector<UIElement>{
               enabled_, hidden_, custom_, css_, actions_, editor_error_})
        editor_.Children().Append(control);
      if (!transparent_.IsOn()) {
        enable_global_ = Button();
        auto enable = enable_global_;
        enable.Content(box_value(L"Enable Web Transparency"));
        enable.Click([this, life, enable](auto&&, auto&&) {
          if (life.expired())
            return;
          EndPreview();
          Set(false, true);
          if (!life.expired()) {
            enable.IsEnabled(!transparent_.IsOn());
            if (!transparent_.IsOn())
              editor_error_.Text(
                  error_.Text().empty()
                      ? L"Could not enable web transparency. Try again."
                      : error_.Text());
          }
        });
        editor_.Children().Append(enable);
      }
      if (script_) {
        editor_.Children().Append(script_->root());
        SelectPage(Page::kColors);
      }
      dialog_.Content(editor_);
      for (const auto& field : {host_, css_}) {
        field.TextChanged([this, life](auto&&, auto&&) {
          // A rebase can enqueue TextChanged after its replacement fields
          // were validated. That event must not end the new live preview.
          if (!life.expired() &&
              (host_.Text() != checked_host_ || css_.Text() != checked_css_))
            Validate();
        });
        field.TextCompositionStarted([this, life](auto&&, auto&&) {
          if (!life.expired()) {
            EndPreview();
            composing_ = true;
            dialog_.IsPrimaryButtonEnabled(false);
          }
        });
        field.TextCompositionEnded([this, life](auto&&, auto&&) {
          if (!life.expired()) {
            composing_ = false;
            Validate();
          }
        });
      }
      enabled_.Toggled([this, life](auto&&, auto&&) {
        if (!life.expired())
          Validate();
      });
      dialog_.PrimaryButtonClick([this, life](auto&&, const auto& event) {
        if (life.expired())
          return;
        const bool saved = page_ != Page::kScript && Save(reset_confirm_);
        event.Cancel(!saved);
      });
      dialog_.SecondaryButtonClick([this, life](auto&&, const auto& event) {
        event.Cancel(true);
        if (!life.expired())
          ConfirmReset();
      });
      dialog_.CloseButtonClick([this, life](auto&&, const auto& event) {
        if (!life.expired() && reset_confirm_) {
          event.Cancel(true);
          ReturnToEditor();
        }
      });
      dialog_.Closing([this, life](auto&&, const auto& event) {
        if (!life.expired() && reset_confirm_ && !saved_) {
          event.Cancel(true);
          ReturnToEditor();
        }
      });
      closed_token_ = dialog_.Closed([this, life](auto&&, auto&&) {
        if (life.expired())
          return;
        DisposeDraft();
        Refresh();
        if (!owner_.expired())
          search_.Focus(FocusState::Programmatic);
      });
      Validate();
      dialog_.ShowAsync();
    } catch (const hresult_error&) {
      DisposeDraft();
      error_.Text(L"Could not open the site editor. Try again.");
    }
  }
  enum class Page { kColors, kCSS, kScript };
  void BuildTabs(const std::weak_ptr<int>& life) {
    script_ =
        std::make_unique<SiteScriptControl>(draft_, callbacks_, [this, life] {
          return !life.expired() && !owner_.expired() && !reset_confirm_ &&
                 page_ == Page::kScript && admitted_();
        });
    Grid tabs;
    tabs.ColumnSpacing(6);
    const wchar_t* labels[] = {L"Colors", L"CSS", L"JS"};
    for (size_t i = 0; i < tabs_.size(); ++i) {
      tabs.ColumnDefinitions().Append(ColumnDefinition());
      auto button = Button();
      Name(button, labels[i]);
      button.Padding({6, 4, 6, 4});
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.Click([this, life, page = static_cast<Page>(i)](auto&&, auto&&) {
        if (!life.expired())
          SelectPage(page);
      });
      Grid::SetColumn(button, static_cast<int>(i));
      tabs.Children().Append(button);
      tabs_[i] = button;
    }
    editor_.Children().Append(tabs);
    inheritance_ = Label(
        L"Colors and CSS apply to this domain and inheriting subdomains. "
        L"JavaScript has its own permissions.");
    colors_ = StackPanel();
    colors_.Spacing(4);
    if (callbacks_.set_tint && script_->has_snapshot()) {
      colors_.Children().Append(Label(L"Page tint", 14, true));
      tint_ = std::make_unique<SiteTintControl>([this, life](double hue,
                                                             double strength) {
        if (life.expired())
          return;
        if (page_ != Page::kColors || reset_confirm_ || composing_ ||
            owner_.expired() || !draft_ || !admitted_() ||
            !callbacks_.set_tint(draft_, hue, strength)) {
          tint_->Set(tint_hue_, tint_strength_);
          EndPreview();
          editor_error_.Text(L"Could not change the tint. Reopen this editor.");
          return;
        }
        tint_hue_ = hue;
        tint_strength_ = strength;
        // As with manual Preview, recheck the current draft and document.
        // A script snapshot can predate a corrected host or CSS edit.
        if (preview_.IsEnabled())
          StartPreview();
      });
      ReadTint();
      colors_.Children().Append(tint_->root());
    } else {
      colors_.Children().Append(
          Label(L"Page tint is unavailable in this build."));
    }
  }

  void ReadTint() {
    tint_hue_ = script_->hue();
    tint_strength_ = script_->strength();
    tint_->Set(tint_hue_, tint_strength_);
  }

  void SelectPage(Page page) {
    if (!script_ || composing_ || script_->composing() || reset_confirm_)
      return;
    page_ = page;
    for (size_t i = 0; i < tabs_.size(); ++i) {
      const bool selected = static_cast<Page>(i) == page;
      const auto label = Automation::AutomationProperties::GetName(tabs_[i]);
      tabs_[i].Content(box_value(selected ? L"\u2713 " + label : label));
      Automation::AutomationProperties::SetItemStatus(
          tabs_[i], selected ? L"Selected" : L"");
    }
    const auto colors =
        page == Page::kColors ? Visibility::Visible : Visibility::Collapsed;
    const auto css =
        page == Page::kCSS ? Visibility::Visible : Visibility::Collapsed;
    const bool js = page == Page::kScript;
    const auto appearance = js ? Visibility::Collapsed : Visibility::Visible;
    host_.Visibility(appearance);
    inheritance_.Visibility(appearance);
    actions_.Visibility(appearance);
    colors_.Visibility(colors);
    enabled_.Visibility(colors);
    hidden_.Visibility(colors);
    if (enable_global_)
      enable_global_.Visibility(colors);
    custom_.Visibility(css);
    css_.Visibility(css);
    clear_css_.Visibility(css);
    editor_error_.Visibility(appearance);
    dialog_.PrimaryButtonText(js ? L"" : L"Save");
    dialog_.SecondaryButtonText(!js && exact_ ? L"Reset" : L"");
    dialog_.DefaultButton(js ? ContentDialogButton::None
                             : ContentDialogButton::Primary);
    script_->Show(js);
  }

  void StartPreview() {
    if (!active_)
      return;
    const auto life = std::weak_ptr<int>(editor_life_);
    const bool started = callbacks_.preview && callbacks_.preview(draft_, true);
    if (life.expired())
      return;
    if (!started) {
      EndPreview();
      editor_error_.Text(
          L"Preview needs the matching, loaded web page in a regular, "
          L"unprotected tab outside Reader and Library.");
      return;
    }
    editor_error_.Text(L"");
    if (previewing_)
      return;
    previewing_ = true;
    if (callbacks_.preview_active) {
      preview_timer_ = preview_.DispatcherQueue().CreateTimer();
      preview_timer_.Interval(std::chrono::milliseconds(250));
      preview_timer_.Tick([this, life](auto&&, auto&&) {
        if (!life.expired() && previewing_ &&
            !callbacks_.preview_active(draft_))
          EndPreview();
      });
      preview_timer_.Start();
    }
    preview_.Content(box_value(L"End Preview"));
  }

  void EndPreview() {
    if (std::exchange(previewing_, false)) {
      if (preview_timer_)
        preview_timer_.Stop();
      preview_.Content(box_value(L"Preview"));
      callbacks_.preview(draft_, false);
    }
  }
  int HiddenElements() {
    if (!callbacks_.appearance)
      return 1;
    std::vector<std::pair<std::string, std::string>> rows;
    const auto choice = callbacks_.appearance(
        draft_, -1, &rows,
        [](void* sink, const char* selector, const char* label) {
          static_cast<decltype(rows)*>(sink)->emplace_back(selector, label);
        });
    hidden_.Children().Clear();
    if (!rows.empty())
      hidden_.Children().Append(Label(L"Hidden elements", 13, true));
    size_t count = 0;
    for (const auto& row : rows) {
      Button restore;
      restore.Content(box_value(to_hstring(
          "Restore " + std::to_string(++count) + " · " + row.second)));
      restore.Click([this, life = std::weak_ptr<int>(editor_life_),
                     selector = row.first](auto&&, auto&&) {
        if (life.expired() || composing_)
          return;
        EndPreview();
        if (!callbacks_.restore ||
            !callbacks_.restore(draft_, selector.c_str())) {
          editor_error_.Text(
              L"This site changed. Reopen the editor to try again.");
          return;
        }
        HiddenElements();
        Validate();
        if (script_)
          enabled_.Focus(FocusState::Programmatic);
        else
          custom_.Focus(FocusState::Programmatic);
      });
      hidden_.Children().Append(restore);
    }
    return choice;
  }
  bool Validate(bool* exact = nullptr) {
    if (refreshing_)
      return false;
    EndPreview();
    if (!draft_ || reset_confirm_ || composing_ || owner_.expired())
      return false;
    DraftValues values;
    checked_host_ = host_.Text();
    checked_css_ = css_.Text();
    const auto host = to_string(checked_host_), css = to_string(checked_css_);
    const bool read =
        (legacy_ ||
         callbacks_.appearance(draft_, custom_.IsChecked().Value() ? 1 : 0,
                               nullptr, nullptr) >= 0) &&
        callbacks_.edit_draft(context_, settings_, draft_, host.c_str(),
                              enabled_.IsOn(), css.c_str(), &values,
                              DraftSink) &&
        values.calls == 1;
    exact_ = read && values.exact;
    if (exact)
      *exact = exact_;
    const bool valid = read && values.valid;
    preview_.IsEnabled(valid && callbacks_.preview);
    dialog_.IsPrimaryButtonEnabled(valid);
    dialog_.SecondaryButtonText(page_ != Page::kScript && exact_ ? L"Reset"
                                                                 : L"");
    editor_error_.Text(
        !read ? L"Site settings are unavailable. Close and reopen this editor."
        : valid
            ? L""
            : L"Enter a valid website host and CSS of at most 100 kilobytes.");
    return valid;
  }
  bool Save(bool reset) {
    if (page_ == Page::kScript || owner_.expired() || !admitted_() ||
        (!reset && !Validate()))
      return false;
    const auto life = std::weak_ptr<int>(editor_life_);
    std::wstring error;
    const bool saved = callbacks_.save_draft(context_, settings_, draft_, reset,
                                             &error, Error);
    if (life.expired())
      return saved;
    // Saving the domain is independent of any unsaved exact-origin script.
    // Rebase on the saved rule without reopening on a newer tab or document.
    if (saved && script_ && script_->dirty()) {
      DraftValues values;
      const bool reloaded = callbacks_.read_draft(context_, settings_, draft_,
                                                  &values, DraftSink) &&
                            values.calls == 1;
      if (life.expired())
        return false;
      if (reset_confirm_)
        ReturnToEditor(false);
      if (!reloaded) {
        editor_error_.Text(
            L"Appearance saved. Reopen the editor to refresh this site.");
        dialog_.IsPrimaryButtonEnabled(false);
        return false;
      }
      refreshing_ = true;
      host_.Text(to_hstring(values.host));
      css_.Text(to_hstring(values.css));
      enabled_.IsOn(values.enabled);
      custom_.IsChecked(HiddenElements() == 1);
      if (script_->Read() && tint_)
        ReadTint();
      refreshing_ = false;
      if (Validate() && script_->can_preview())
        StartPreview();
      SelectPage(Page::kScript);
      tabs_[2].Focus(FocusState::Programmatic);
      return false;
    }
    saved_ = saved;
    if (!saved) {
      if (reset_confirm_)
        ReturnToEditor();
      editor_error_.Text(error.empty()
                             ? L"Could not save this site style. Try again."
                             : error);
    }
    return saved;
  }
  void ConfirmReset() {
    if (composing_ || !draft_ || owner_.expired())
      return;
    // A rejected edit can leave Core's draft pointing at the previous host.
    // Require the current edit's response before offering destructive reset.
    bool exact = false;
    Validate(&exact);
    if (!exact)
      return;
    reset_confirm_ = true;
    dialog_.Title(box_value(L"Reset Site Style?"));
    winui::AvenPrompt::Decorate(dialog_, PromptKind::kDestructive);
    dialog_.Content(Label(
        L"Remove this site's custom rule? It will use the closest inherited or "
        L"community style. Other site rules stay as they are."));
    dialog_.PrimaryButtonText(L"Reset");
    dialog_.SecondaryButtonText(L"");
    dialog_.CloseButtonText(L"Keep Editing");
    dialog_.DefaultButton(ContentDialogButton::Close);
    dialog_.IsPrimaryButtonEnabled(true);
  }
  void ReturnToEditor(bool validate = true) {
    reset_confirm_ = false;
    dialog_.Title(box_value(L"Site Appearance"));
    winui::AvenPrompt::Decorate(dialog_, PromptKind::kNormal, true);
    dialog_.Content(editor_);
    dialog_.PrimaryButtonText(L"Save");
    dialog_.CloseButtonText(L"Cancel");
    dialog_.DefaultButton(ContentDialogButton::Primary);
    if (validate)
      Validate();
  }
  void DisposeDraft() {
    editor_life_.reset();
    script_.reset();
    tint_.reset();
    checked_host_.clear();
    checked_css_.clear();
    page_ = Page::kColors;
    exact_ = refreshing_ = false;
    tabs_.fill(nullptr);
    colors_ = actions_ = nullptr;
    enable_global_ = clear_css_ = nullptr;
    inheritance_ = nullptr;
    if (preview_timer_)
      preview_timer_.Stop();
    preview_timer_ = nullptr;
    previewing_ = false;
    custom_ = nullptr;
    hidden_ = nullptr;
    preview_ = nullptr;
    dialog_ = nullptr;
    closed_token_ = {};
    if (draft_)
      callbacks_.close_draft(std::exchange(draft_, nullptr));
    host_ = nullptr;
    css_ = nullptr;
    enabled_ = nullptr;
    editor_ = nullptr;
    editor_error_ = nullptr;
    composing_ = false;
    reset_confirm_ = false;
    saved_ = false;
  }

  void* context_;
  HWND settings_;
  SiteStyleSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> admitted_;
  std::function<void(bool)> navigate_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  bool shown_ = false, readable_ = false, calling_ = false, rendering_ = false;
  bool composing_ = false, reset_confirm_ = false, saved_ = false;
  StackPanel summary_, root_;
  ToggleSwitch transparent_, automatic_;
  Button launcher_, current_, add_, edit_, update_;
  TextBox search_;
  ListView sites_;
  TextBlock count_{nullptr}, status_{nullptr}, error_{nullptr}, empty_{nullptr};
  std::vector<Row> rows_;
  void* draft_ = nullptr;
  ContentDialog dialog_{nullptr};
  event_token closed_token_{};
  StackPanel editor_{nullptr};
  TextBox host_{nullptr}, css_{nullptr};
  ToggleSwitch enabled_{nullptr};
  std::shared_ptr<int> editor_life_;
  StackPanel hidden_{nullptr};
  CheckBox custom_{nullptr};
  Button preview_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer preview_timer_{nullptr};
  std::unique_ptr<SiteScriptControl> script_;
  std::unique_ptr<SiteTintControl> tint_;
  std::array<Button, 3> tabs_{nullptr, nullptr, nullptr};
  Page page_ = Page::kColors;
  hstring checked_host_, checked_css_;
  double tint_hue_ = 0, tint_strength_ = 0;
  StackPanel colors_{nullptr}, actions_{nullptr};
  TextBlock inheritance_{nullptr};
  Button clear_css_{nullptr}, enable_global_{nullptr};
  bool refreshing_ = false, exact_ = false;
  bool legacy_ = false;
  bool active_ = true, previewing_ = false;
  TextBlock editor_error_{nullptr};
};

}  // namespace aven::winui

#endif
