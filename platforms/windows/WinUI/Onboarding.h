#ifndef AVEN_WINDOWS_WINUI_ONBOARDING_H_
#define AVEN_WINDOWS_WINUI_ONBOARDING_H_

#include "../chromium/onboarding_bridge.h"
#include "AppIcon.h"
#include "BrowserImport.h"
#include "GeneralSettings.h"

namespace aven::winui {

class Onboarding : public std::enable_shared_from_this<Onboarding> {
  using Page = SetupPage;
  using Action = SetupAction;
  using Storyboard = Media::Animation::Storyboard;

 public:
  static HWND Show(HWND parent, SetupCallbacks callbacks) {
    if (Current()) {
      Current()->window_.Activate();
      return nullptr;
    }
    auto setup = std::make_shared<Onboarding>();
    try {
      Current() = setup;
      setup->Open(parent, callbacks);
      return Current() == setup ? setup->hwnd_ : nullptr;
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      Current().reset();
      if (setup->window_)
        setup->window_.Close();
      return nullptr;
    }
  }

  static void RetireReplay(void* context) {
    const auto setup = Current();
    if (!setup || !setup->replay_ || setup->callbacks_.context != context)
      return;
    // The native presentation already released the shared tour. A late
    // Closed event must not release a different window's new presentation.
    Current().reset();
    setup->life_.reset();
    try {
      setup->window_.Close();
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
  }

 private:
  friend struct SidebarSpacesTest;

  static std::shared_ptr<Onboarding>& Current() {
    static thread_local std::shared_ptr<Onboarding> current;
    return current;
  }

  void Open(HWND parent, SetupCallbacks callbacks) {
    callbacks_ = callbacks;
    replay_ = parent != nullptr;
    window_ = Window();
    window_.Title(L"Getting Started with Aven");
    SetAppIcon(window_.AppWindow());
    check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&hwnd_));
    if (parent) {
      SetWindowLongPtrW(hwnd_, GWLP_HWNDPARENT,
                        reinterpret_cast<LONG_PTR>(parent));
      if (GetWindow(hwnd_, GW_OWNER) != parent)
        throw_hresult(E_FAIL);
    }
    const auto weak = weak_from_this();
    window_.Closed([weak](auto&&, auto&&) {
      auto self = weak.lock();
      if (!self || self != Current())
        return;
      Current().reset();
      self->life_.reset();
      self->StopIntro();
      self->default_check_.reset();
      self->callbacks_.closed(self->callbacks_.context, self->hwnd_);
    });
    window_.Activated([weak](auto&&, const auto& event) {
      if (auto self = weak.lock();
          self && self->life_ && self->page_ == Page::kDefaultBrowser &&
          event.WindowActivationState() != WindowActivationState::Deactivated)
        self->RefreshDefault();
    });
    root_ = SettingsBackground();
    if (!Windows::UI::ViewManagement::AccessibilitySettings().HighContrast()) {
      root_.RequestedTheme(ElementTheme::Light);
      root_.Background(SolidColorBrush(Windows::UI::Color{255, 250, 247, 240}));
    }
    root_.KeyDown([weak](auto&&, const Input::KeyRoutedEventArgs& event) {
      auto self = weak.lock();
      if (!self || !self->life_ || event.Handled() || self->moving_)
        return;
      using Windows::System::VirtualKey;
      if (event.Key() == VirtualKey::Escape) {
        event.Handled(true);
        if (self->import_ && self->import_->Dismiss())
          return;
        self->Move(self->page_ < Page::kReady ? Action::kSkip
                                              : Action::kDismiss);
      } else if (event.Key() == VirtualKey::Enter &&
                 !event.OriginalSource().try_as<Button>() &&
                 !(self->import_ && self->import_->Open())) {
        event.Handled(true);
        self->Move(self->primary_);
      }
    });
    RowDefinition body;
    body.Height({1, GridUnitType::Star});
    root_.RowDefinitions().Append(body);
    RowDefinition footer;
    footer.Height({0, GridUnitType::Auto});
    root_.RowDefinitions().Append(footer);
    window_.Content(root_);
    const auto first = callbacks_.move(
        callbacks_.context, replay_ ? Action::kReplay : Action::kBegin,
        Page::kClosed, false, false, nullptr, this,
        [](void* sink, const char*, int32_t ads, int32_t trackers,
           const char* name, const char* keyword) {
          auto& self = *static_cast<Onboarding*>(sink);
          self.ads_ = ads != 0;
          self.trackers_ = trackers != 0;
          self.engines_.push_back({name, keyword});
        });
    if (first <= Page::kClosed || (!replay_ && engines_.empty()))
      throw_hresult(E_FAIL);
    Render(first, false);
    MONITORINFO info{sizeof(info)};
    if (GetMonitorInfoW(MonitorFromWindow(parent ? parent : hwnd_,
                                          MONITOR_DEFAULTTONEAREST),
                        &info)) {
      const auto work = info.rcWork;
      const auto dpi = GetDpiForWindow(hwnd_);
      const int width =
          std::min<int>(MulDiv(780, dpi, 96), work.right - work.left);
      const int height =
          std::min<int>(MulDiv(580, dpi, 96), work.bottom - work.top);
      window_.AppWindow().MoveAndResize(
          {work.left + (work.right - work.left - width) / 2,
           work.top + (work.bottom - work.top - height) / 2, width, height});
    }
    window_.Activate();
    FocusPrimary();
  }

  void Move(Action action) {
    if (moving_ || !life_ || GetForegroundWindow() != hwnd_)
      return;
    moving_ = true;
    try {
      const auto next = callbacks_.move(
          callbacks_.context, action, page_, ads_, trackers_,
          engines_.empty() ? nullptr : engines_[engine_].keyword.c_str(),
          nullptr, nullptr);
      if (!life_)
        return;
      if (next == Page::kClosed) {
        window_.Close();
        return;
      }
      if (next == Page::kError || next == page_) {
        error_.Text(next == Page::kSearch
                        ? L"Preferences were saved, but setup could not "
                          L"finish. Search may be managed or unavailable. Try "
                          L"another engine, retry or skip setup."
                        : L"Aven could not save setup. Retry or browse without "
                          L"finishing. Setup will return next time.");
        error_.Visibility(Visibility::Visible);
        leave_.Visibility(Visibility::Visible);
        leave_.Focus(FocusState::Keyboard);
      } else {
        Render(next, action == Action::kBack);
        FocusPrimary();
      }
      moving_ = false;
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      window_.Close();
    }
  }

  void FocusPrimary() {
    auto button = primary_button_;
    const auto generation = generation_;
    primary_loaded_.revoke();
    if (!button.IsLoaded()) {
      // The first dispatch can run before the new footer joins the tree.
      primary_loaded_ = button.Loaded(
          auto_revoke, [weak = weak_from_this(), generation](auto&&, auto&&) {
            if (auto self = weak.lock(); self && self->life_ &&
                                         self->generation_ == generation)
              self->FocusPrimary();
          });
      return;
    }
    button.DispatcherQueue().TryEnqueue(
        [weak = weak_from_this(), generation, button] {
          if (auto self = weak.lock(); self && self->life_ &&
                                       self->generation_ == generation &&
                                       GetForegroundWindow() == self->hwnd_)
            button.Focus(FocusState::Keyboard);
        });
  }

  Button AddButton(const StackPanel& row, const wchar_t* label, Action action) {
    Button button;
    button.Content(box_value(label));
    Name(button, label);
    button.Click([weak = weak_from_this(), generation = generation_, action](
                     auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->generation_ == generation)
        self->Move(action);
    });
    row.Children().Append(button);
    return button;
  }

  void Heading(const wchar_t* title, const wchar_t* detail) {
    auto heading = SettingsText(title, 32, true);
    heading.FontFamily(Media::FontFamily(L"Georgia"));
    Automation::AutomationProperties::SetHeadingLevel(
        heading, Automation::Peers::AutomationHeadingLevel::Level1);
    Automation::AutomationProperties::SetLiveSetting(
        heading, Automation::Peers::AutomationLiveSetting::Polite);
    body_.Children().Append(heading);
    body_.Children().Append(SettingsText(detail, 16));
    title_ = title;
  }

  void Switch(const wchar_t* title, bool ads) {
    ToggleSwitch toggle;
    toggle.IsOn(ads ? ads_ : trackers_);
    toggle.IsEnabled(callbacks_.blocking_available);
    Name(toggle, title);
    toggle.Toggled([weak = weak_from_this(), ads](const auto& sender, auto&&) {
      if (auto self = weak.lock(); self && self->page_ == Page::kBlocking)
        (ads ? self->ads_ : self->trackers_) =
            sender.template as<ToggleSwitch>().IsOn();
    });
    body_.Children().Append(SettingsCard(SettingsRow(title, toggle)));
  }

  void RefreshDefault() {
    default_check_ = std::make_shared<int>(0);
    GeneralSettings::CheckDefaultBrowser(
        default_check_, default_status_.DispatcherQueue(),
        make_weak(default_status_), [weak = weak_from_this()](bool active) {
          if (auto self = weak.lock();
              self && self->life_ && self->page_ == Page::kDefaultBrowser) {
            self->default_button_.Visibility(active ? Visibility::Collapsed
                                                    : Visibility::Visible);
            const auto label = active ? L"Continue" : L"Not Now";
            self->primary_button_.Content(box_value(label));
            Name(self->primary_button_, label);
          }
        });
  }

  void DefaultApps() {
    Heading(L"Open links in Aven",
            L"Windows lets you choose which browser opens web links.");
    default_status_ = SettingsText(L"Checking the default browser…");
    Automation::AutomationProperties::SetLiveSetting(
        default_status_, Automation::Peers::AutomationLiveSetting::Polite);
    body_.Children().Append(default_status_);
    default_button_ = Button();
    default_button_.Content(box_value(L"Make Aven Default…"));
    default_button_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && self->life_ && self->page_ == Page::kDefaultBrowser) {
        self->default_check_.reset();
        self->callbacks_.defaults(
            self->callbacks_.context, self->hwnd_, self.get(),
            [](void* value, const wchar_t* message) {
              static_cast<Onboarding*>(value)->default_status_.Text(message);
            });
      }
    });
    body_.Children().Append(default_button_);
    RefreshDefault();
  }

  void Search() {
    Heading(L"Choose a search engine",
            L"Your choice applies to your starting profile. Some providers may "
            L"be unavailable or managed by your organization.");
    RadioButtons list;
    list.Header(box_value(L"Default search engine"));
    Name(list, L"Default search engine");
    for (const auto& engine : engines_)
      list.Items().Append(
          box_value(to_hstring(engine.name + "  ·  " + engine.keyword)));
    list.SelectedIndex(static_cast<int>(engine_));
    list.SelectionChanged([weak = weak_from_this()](const auto& sender,
                                                    auto&&) {
      auto self = weak.lock();
      auto index = static_cast<size_t>(
          sender.template as<RadioButtons>().SelectedIndex());
      if (self && self->page_ == Page::kSearch && index < self->engines_.size())
        self->engine_ = index;
    });
    body_.Children().Append(list);
  }

  void AddIllustration(const wchar_t* symbol) {
    auto icon = NamedGlyph(symbol, 34);
    icon.HorizontalAlignment(HorizontalAlignment::Left);
    Automation::AutomationProperties::SetAccessibilityView(
        icon, Automation::Peers::AccessibilityView::Raw);
    body_.Children().Append(icon);
  }

  void Tour() {
    struct Lesson {
      const wchar_t* symbol;
      const wchar_t* title;
      const wchar_t* detail;
      const wchar_t* example;
      const wchar_t* result;
    };
    static constexpr Lesson lessons[] = {
        {L"square.grid.2x2", L"Spaces and profiles",
         L"Switch Spaces at the bottom of the sidebar. Use separate profiles "
         L"for different sign-ins.",
         L"Personal", L"Work"},
        {L"pin", L"Essentials and pins",
         L"Use a tab’s menu to pin it or make it an Essential. Your saved "
         L"pages stay near the top of the sidebar.",
         L"Open tabs", L"Pinned · Project notes"},
        {L"magnifyingglass", L"Command bar",
         L"Choose New Tab and start typing. Select a matching open tab or "
         L"search the web.",
         L"project", L"Switch to Project notes"},
        {L"rectangle.split.2x1", L"Split view",
         L"Choose Open in Split View from a tab’s menu to read two pages side "
         L"by side.",
         L"Project notes", L"Reference"},
        {L"square.on.square", L"Glance",
         L"Choose New Glance from the Aven menu for a separate browsing "
         L"window.",
         L"Your browser", L"Glance"},
    };
    const auto index =
        static_cast<int>(page_) - static_cast<int>(Page::kSpaces);
    if (index < 0 || static_cast<size_t>(index) >= std::size(lessons))
      throw_hresult(E_INVALIDARG);
    const auto& lesson = lessons[index];
    AddIllustration(lesson.symbol);
    const auto step = L"Tour  ·  " + std::to_wstring(index + 1) + L" of " +
                      std::to_wstring(std::size(lessons));
    body_.Children().Append(SettingsText(step.c_str(), 14, true));
    Heading(lesson.title, lesson.detail);
    StackPanel example;
    example.Orientation(page_ == Page::kSplits ? Orientation::Horizontal
                                               : Orientation::Vertical);
    example.Spacing(10);
    example.Children().Append(
        SettingsCard(SettingsText(lesson.example), {16, 14, 16, 14}));
    auto result =
        SettingsCard(SettingsText(lesson.result, 16), {16, 14, 16, 14});
    example.Children().Append(result);
    auto sample = SettingsCard(example, {20, 20, 20, 20});
    Automation::AutomationProperties::SetAccessibilityView(
        sample, Automation::Peers::AccessibilityView::Raw);
    for (auto child : example.Children())
      Automation::AutomationProperties::SetAccessibilityView(
          child.as<Border>().Child(),
          Automation::Peers::AccessibilityView::Raw);
    body_.Children().Append(sample);
    if (SidebarAnimationsEnabled())
      Reveal(result, 16, 520, 520);
  }

  void Reveal(const FrameworkElement& item,
              double offset,
              int duration,
              int wait) {
    using namespace Media::Animation;
    auto animate = [&](const DependencyObject& target, const wchar_t* property,
                       double from, double to) {
      DoubleAnimation animation;
      animation.From(
          box_value(from).as<Windows::Foundation::IReference<double>>());
      animation.To(box_value(to).as<Windows::Foundation::IReference<double>>());
      animation.Duration(
          {std::chrono::milliseconds(duration), DurationType::TimeSpan});
      animation.BeginTime(box_value(Windows::Foundation::TimeSpan(
                                        std::chrono::milliseconds(wait)))
                              .as<Windows::Foundation::IReference<
                                  Windows::Foundation::TimeSpan>>());
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      animation.EasingFunction(ease);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      motion_.Children().Append(animation);
    };
    item.Opacity(0);
    animate(item, L"Opacity", 0, 1);
    if (offset) {
      TranslateTransform shift;
      item.RenderTransform(shift);
      animate(shift, L"X", offset, 0);
    }
  }

  void StopIntro() {
    if (intro_) {
      intro_.Stop();
      intro_ = nullptr;
    }
  }

  void SettleMark(const Image& mark) {
    if (!SidebarAnimationsEnabled())
      return;
    TranslateTransform shift;
    shift.Y(14);
    mark.RenderTransform(shift);
    intro_ = mark.DispatcherQueue().CreateTimer();
    intro_.IsRepeating(true);
    intro_.Interval(std::chrono::milliseconds(34));
    const auto start = std::chrono::steady_clock::now();
    intro_.Tick([weak = weak_from_this(), start, shift](auto&&, auto&&) {
      auto self = weak.lock();
      if (!self || !self->intro_)
        return;
      const std::chrono::duration<double> elapsed =
          std::chrono::steady_clock::now() - start;
      const double remaining = SidebarAnimationsEnabled()
                                   ? std::max(0., 1. - elapsed.count() / 0.7)
                                   : 0.;
      shift.Y(14 * remaining * remaining * remaining);
      if (!remaining)
        self->StopIntro();
    });
    intro_.Start();
  }

  void Render(Page page, bool back) {
    ++generation_;
    StopIntro();
    default_check_.reset();
    if (motion_)
      motion_.Stop();
    motion_ = Storyboard();
    if (import_ && import_->CanResumeDia()) {
      import_->SuspendDia(true);
      uint32_t index;
      if (body_.Children().IndexOf(import_section_, index))
        body_.Children().RemoveAt(index);
      paused_import_ = std::move(import_);
    } else if (import_) {
      import_->Dismiss(false);
      import_.reset();
      import_section_ = nullptr;
    }
    root_.Children().Clear();
    page_ = page;
    body_ = StackPanel();
    body_.MaxWidth(590);
    body_.Margin({28, 28, 28, 16});
    body_.Spacing(16);
    ScrollViewer scroll;
    scroll.Content(body_);
    scroll.HorizontalScrollMode(ScrollMode::Disabled);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    root_.Children().Append(scroll);
    const wchar_t* primary = L"Continue";
    primary_ = Action::kNext;
    switch (page_) {
      case Page::kIntro: {
        Image mark;
        mark.Width(108);
        mark.Height(108);
        mark.HorizontalAlignment(HorizontalAlignment::Left);
        Media::Imaging::BitmapImage source;
        source.UriSource(Windows::Foundation::Uri(
            L"file:///" +
            ApplicationIconPath("ivory", true).generic_wstring()));
        mark.Source(source);
        Automation::AutomationProperties::SetAccessibilityView(
            mark, Automation::Peers::AccessibilityView::Raw);
        body_.Children().Append(mark);
        SettleMark(mark);
        Heading(L"Welcome to Aven",
                L"Bring your bookmarks, choose how you browse, or get started "
                L"right away.");
        primary = L"Start";
        break;
      }
      case Page::kBookmarks:
        Heading(L"Bring your bookmarks",
                L"Review your selection, or continue without importing.");
        if (callbacks_.bookmarks) {
          if (paused_import_) {
            import_ = std::move(paused_import_);
            import_->SuspendDia(false);
          } else {
            import_ = std::make_shared<BrowserImport>(
                hwnd_, callbacks_.context, callbacks_.bookmarks, life_,
                BrowserImport::Scope::kSetup);
            import_section_ = StackPanel();
            import_->Mount(import_section_);
          }
          body_.Children().Append(import_section_);
        } else {
          body_.Children().Append(
              SettingsText(L"Bookmark import is unavailable in this build."));
        }
        break;
      case Page::kBlocking:
        AddIllustration(L"aven.armour");
        Heading(L"Aven Armour",
                L"These settings apply to all profiles. Your site exceptions "
                L"stay in place.");
        Switch(L"Block ads", true);
        Switch(L"Block trackers", false);
        if (!callbacks_.blocking_available)
          body_.Children().Append(
              SettingsText(L"Aven Armour is unavailable in this build."));
        body_.Children().Append(
            SettingsText(L"Setup leaves diagnostic preferences unchanged.", 14,
                         false, true));
        break;
      case Page::kDefaultBrowser:
        DefaultApps();
        primary = L"Not Now";
        break;
      case Page::kSearch:
        Search();
        primary = L"Save and Continue";
        primary_ = Action::kSave;
        break;
      case Page::kReady:
        Heading(L"You’re ready",
                L"Take a short tour now or find it later under Help in the "
                L"Aven menu.");
        primary = L"Start Browsing";
        primary_ = Action::kDismiss;
        break;
      default:
        Tour();
        if (page_ == Page::kGlance)
          primary = replay_ ? L"Done" : L"Start Browsing";
        break;
    }
    error_ = SettingsText(L"");
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Assertive);
    error_.Visibility(Visibility::Collapsed);
    body_.Children().Append(error_);
    leave_ = AddButton(body_, L"Browse Without Finishing", Action::kDismiss);
    leave_.Visibility(Visibility::Collapsed);

    StackPanel actions;
    actions.Spacing(10);
    actions.Margin({16, 12, 16, 20});
    actions.HorizontalAlignment(HorizontalAlignment::Center);
    actions.Orientation(Orientation::Horizontal);
    Grid footer;
    footer.Children().Append(actions);
    footer.SizeChanged([actions](auto&&, const SizeChangedEventArgs& args) {
      actions.Orientation(args.NewSize().Width < 480 ? Orientation::Vertical
                                                     : Orientation::Horizontal);
    });
    if ((page >= Page::kBlocking && page <= Page::kSearch) ||
        (page >= Page::kSpaces && (!replay_ || page != Page::kSpaces)))
      AddButton(actions, L"Back", Action::kBack);
    if (page < Page::kReady)
      AddButton(actions, L"Skip Setup", Action::kSkip);
    else if (page == Page::kReady)
      AddButton(actions, L"Take a Tour", Action::kTour);
    else if (page != Page::kGlance)
      AddButton(actions, replay_ ? L"Close Tour" : L"Skip Tour",
                Action::kDismiss);
    primary_button_ = AddButton(actions, primary, primary_);
    Automation::AutomationProperties::SetHelpText(primary_button_, title_);
    const auto styles = Application::Current().Resources();
    const auto accent = box_value(L"AccentButtonStyle");
    if (styles.HasKey(accent))
      primary_button_.Style(styles.Lookup(accent).as<Style>());
    Grid::SetRow(footer, 1);
    root_.Children().Append(footer);
    const bool animate = SidebarAnimationsEnabled();
    if (page != Page::kIntro)
      Reveal(body_, animate ? (back ? -24 : 24) : 0, animate ? 220 : 120, 0);
    if (motion_.Children().Size())
      motion_.Begin();
  }

  SetupCallbacks callbacks_{};
  bool replay_ = false, moving_ = false, ads_ = true, trackers_ = true;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  uint64_t generation_ = 0;
  std::shared_ptr<int> default_check_;
  Button default_button_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer intro_{nullptr};
  HWND hwnd_ = nullptr;
  Window window_{nullptr};
  Grid root_{nullptr};
  StackPanel body_{nullptr};
  FrameworkElement::Loaded_revoker primary_loaded_;
  Button primary_button_{nullptr}, leave_{nullptr};
  TextBlock error_{nullptr}, default_status_{nullptr};
  const wchar_t* title_ = nullptr;
  Storyboard motion_{nullptr};
  Page page_ = Page::kClosed;
  Action primary_ = Action::kNext;
  struct Engine {
    std::string name, keyword;
  };
  std::vector<Engine> engines_;
  size_t engine_ = 0;
  std::shared_ptr<BrowserImport> import_, paused_import_;
  StackPanel import_section_{nullptr};
};

}  // namespace aven::winui

#endif
