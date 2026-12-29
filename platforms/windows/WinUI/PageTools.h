// Included by PageActions. UI objects belong to the same XAML root as
// the address control. The native binding supplies copied display values.
struct ToolChoice {
  std::wstring key, title, detail;
  bool selected, enabled;
  std::vector<uint8_t> icon;
};
struct ToolModel {
  std::wstring host, profile, css, status, playback;
  std::vector<ToolChoice> extensions, cleanup;
  std::vector<uint8_t> favicon;
  bool priv = false, picture = false, can_picture = false, meeting = false;
  bool blocking = false, ads = false, trackers = false;
  bool styles = false, global = false, transparent = false, custom = false,
       updating = false;
  int security = 0;
  uint64_t ads_count = 0, tracker_count = 0, request_count = 0;
  static void Read(void* output, const PageToolState* s) {
    auto& model = *static_cast<ToolModel*>(output);
    model.host = s->host;
    model.profile = s->profile;
    model.css = s->css;
    model.status = s->status;
    model.priv = s->private_page;
    model.picture = s->picture;
    model.can_picture = s->can_picture;
    model.meeting = s->meeting;
    model.blocking = s->blocking;
    model.ads = s->allow_ads;
    model.trackers = s->allow_trackers;
    model.ads_count = s->ads;
    model.tracker_count = s->trackers;
    model.request_count = s->requests;
    model.styles = s->styles;
    model.global = s->globally_enabled;
    model.transparent = s->transparent;
    model.custom = s->custom;
    model.updating = s->updating;
    model.security = s->security;
    if (s->favicon_size)
      model.favicon.assign(s->favicon, s->favicon + s->favicon_size);
    const auto copy = [](auto& list, const PageToolChoice* row, size_t length) {
      for (size_t i = 0; i < length; ++i) {
        const auto& item = row[i];
        ToolChoice c{item.key,      item.title,   item.detail,
                     item.selected, item.enabled, {}};
        if (item.size)
          c.icon.assign(item.icon, item.icon + item.size);
        list.push_back(std::move(c));
      }
    };
    copy(model.cleanup, s->cleanup, s->cleanup_count);
    copy(model.extensions, s->extensions, s->extension_count);
  }
};
enum class Section { kOverview, kAppearance, kCSS, kReset };
PageToolBinding tools_{};
ToolModel model_;
std::vector<ToolChoice> hidden_elements_;
bool appearance_editor_ = false;
Button hide_element_{nullptr};
Section section_ = Section::kOverview;
const SidebarStyle& style_;
ScrollViewer scroll_;
StackPanel body_, overview_, extensions_, options_, subpanel_, privacy_;
Border protection_, quick_bar_;
Expander playback_;
TextBlock playback_detail_;
TextBlock counts_, blocking_reason_, failure_, reader_label_, picture_label_;
Button settings_{nullptr};
Button appearance_{nullptr}, picture_{nullptr}, back_{nullptr},
    css_edit_{nullptr}, reset_{nullptr}, enable_{nullptr}, update_{nullptr},
    save_css_{nullptr};
ToggleSwitch ads_switch_, trackers_switch_, transparent_;
TextBox css_;
bool css_composing_ = false;
bool reflecting_ = false;
Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
Microsoft::UI::Xaml::Media::Animation::Storyboard slide_{nullptr};
std::shared_ptr<int> tool_life_ = std::make_shared<int>();
static TextBlock Caption(const hstring& label,
                         double size = 12,
                         bool bold = false) {
  TextBlock text;
  text.Text(label);
  text.FontSize(size);
  if (bold)
    text.FontWeight(Windows::UI::Text::FontWeight{600});
  text.VerticalAlignment(VerticalAlignment::Center);
  text.TextTrimming(TextTrimming::CharacterEllipsis);
  return text;
}
static Grid Pair(const FrameworkElement& left, const FrameworkElement& right) {
  Grid row;
  row.ColumnSpacing(8);
  row.ColumnDefinitions().Append(ColumnDefinition());
  ColumnDefinition edge;
  edge.Width({1, GridUnitType::Auto});
  row.ColumnDefinitions().Append(edge);
  left.VerticalAlignment(VerticalAlignment::Center);
  right.VerticalAlignment(VerticalAlignment::Center);
  Grid::SetColumn(right, 1);
  row.Children().Append(left);
  row.Children().Append(right);
  return row;
}
static StackPanel Line(const wchar_t* symbol, const FrameworkElement& label) {
  StackPanel line;
  line.Orientation(Orientation::Horizontal);
  line.Spacing(9);
  auto icon = NamedGlyph(symbol, 15);
  icon.Width(19);
  icon.VerticalAlignment(VerticalAlignment::Center);
  icon.Opacity(.8);
  line.Children().Append(icon);
  line.Children().Append(label);
  return line;
}
static void Visible(const UIElement& e, bool on) {
  e.Visibility(on ? Visibility::Visible : Visibility::Collapsed);
}
static UIElement Artwork(const std::vector<uint8_t>& png,
                         const wchar_t* fallback) {
  if (!png.empty() && png.size() <= 1024 * 1024)
    try {
      using Windows::Storage::Streams::IRandomAccessStream;
      winrt::com_ptr<IStream> stream;
      check_hresult(CreateStreamOnHGlobal(nullptr, TRUE, stream.put()));
      ULONG written = 0;
      check_hresult(
          stream->Write(png.data(), static_cast<ULONG>(png.size()), &written));
      check_hresult(stream->Seek({}, STREAM_SEEK_SET, nullptr));
      IRandomAccessStream random{nullptr};
      check_hresult(CreateRandomAccessStreamOverStream(
          stream.get(), BSOS_DEFAULT, guid_of<IRandomAccessStream>(),
          put_abi(random)));
      Microsoft::UI::Xaml::Media::Imaging::BitmapImage bitmap;
      bitmap.DecodePixelWidth(48);
      bitmap.SetSource(random);
      Image image;
      image.Source(bitmap);
      image.Width(20);
      image.Height(20);
      return image;
    } catch (const hresult_error&) {
    }
  return NamedGlyph(fallback, 19);
}
Button Row(const wchar_t* text, const wchar_t* symbol, const TextBlock& label) {
  auto b = style_.MakeButton(text);
  b.Height(34);
  b.HorizontalAlignment(HorizontalAlignment::Stretch);
  b.HorizontalContentAlignment(HorizontalAlignment::Stretch);
  b.Padding({7, 0, 7, 0});
  label.Text(text);
  label.FontSize(13);
  label.VerticalAlignment(VerticalAlignment::Center);
  b.Content(Line(symbol, label));
  return b;
}
Button Link(const wchar_t* label) {
  auto b = style_.MakeButton(label);
  b.Content(box_value(hstring(label)));
  b.FontSize(12);
  b.Padding({7, 2, 7, 2});
  b.MinHeight(28);
  return b;
}
void Fail(const wchar_t* error) {
  failure_.Text(error);
  Visible(failure_, *error != 0);
}
void Command(const Button& b, PageTool command, std::wstring key = {}) {
  b.Click([this, life = std::weak_ptr<int>(tool_life_), command,
           generation = tools_.generation,
           key = std::move(key)](auto&&, auto&&) {
    if (!life.expired() && (!generation || generation == tools_.generation))
      RunTool(command, key);
  });
}
bool ReadTools() {
  const auto binding = tools_;
  auto life = std::weak_ptr<int>(tool_life_);
  ToolModel next;
  if (!binding.perform ||
      !binding.perform(binding.owner, binding.generation, PageTool::kRead, L"",
                       false, &next, ToolModel::Read) ||
      life.expired() || tools_.generation != binding.generation ||
      next.priv != private_page_)
    return false;
  ToolModel detail;
  const bool editor = next.styles && !next.priv &&
                      binding.perform(binding.owner, binding.generation,
                                      PageTool::kReadAppearance, L"", false,
                                      &detail, ToolModel::Read);
  if (life.expired() || tools_.generation != binding.generation)
    return false;
  if (!next.priv && !reader_showing_) {
    const bool available = binding.perform(
        binding.owner, binding.generation, PageTool::kReadStreaming, L"", false,
        &next, [](void* output, const PageToolState* state) {
          if (state && state->status)
            static_cast<ToolModel*>(output)->playback = state->status;
        });
    if (life.expired() || tools_.generation != binding.generation)
      return false;
    if (!available)
      next.playback.clear();
  }
  appearance_editor_ = editor;
  hidden_elements_ = std::move(detail.cleanup);
  model_ = std::move(next);
  return true;
}
void RunTool(PageTool action,
             const std::wstring& key = {},
             bool enabled = false) {
  if (!open_ || retiring_ || !tools_.perform || reflecting_ || read_only_ ||
      password_token_ || permission_token_)
    return;
  auto current = std::weak_ptr<int>(open_);
  const auto binding = tools_;
  const auto launcher = extension_owner_;
  auto life = std::weak_ptr<int>(tool_life_);
  const bool ok = binding.perform(binding.owner, binding.generation, action,
                                  key.c_str(), enabled, nullptr, nullptr);
  if (ok && action == PageTool::kRunExtension && !life.expired() && launcher &&
      launcher == extension_owner_)
    TrackPopup(key, false, true);
  if (current.expired() || tools_.generation != binding.generation)
    return;
  if (!ReadTools()) {
    if (!current.expired())
      Retire();
    return;
  }
  if (current.expired())
    return;
  if (action == PageTool::kRestoreElement || action == PageTool::kReset)
    BuildChoices();
  ReflectTools(action == PageTool::kPin);
  if (action == PageTool::kRestoreElement)
    hide_element_.Focus(FocusState::Programmatic);
  if (action == PageTool::kPin && toolbar_tools_.perform)
    RefreshPins();
  if (ok && (action == PageTool::kReset || action == PageTool::kCSS))
    ShowSection(Section::kAppearance);
  if (!ok)
    Fail(action == PageTool::kHideElement
             ? L"Open a loaded HTML page in a regular, unprotected tab outside "
               L"Reader and Library to pick an element."
             : L"Couldn’t apply the change. Check the site and try again.");
}
Grid Switch(const wchar_t* text,
            const ToggleSwitch& toggle,
            PageTool command,
            std::wstring key = {}) {
  Name(toggle, text);
  toggle.OnContent(nullptr);
  toggle.OffContent(nullptr);
  toggle.MinWidth(0);
  toggle.Width(48);
  toggle.Height(34);
  toggle.Toggled(
      [this, life = std::weak_ptr<int>(tool_life_), command,
       generation = tools_.generation, key = std::move(key)](
          const winrt::Windows::Foundation::IInspectable& sender, auto&&) {
        if (!life.expired() && !reflecting_ &&
            (!generation || generation == tools_.generation))
          RunTool(command, key, sender.as<ToggleSwitch>().IsOn());
      });
  auto title = Caption(text);
  title.TextWrapping(TextWrapping::Wrap);
  return Pair(title, toggle);
}
Button Quick(const wchar_t* text, const wchar_t* label, const wchar_t* symbol) {
  auto b = style_.MakeButton(label);
  b.HorizontalAlignment(HorizontalAlignment::Stretch);
  b.Padding({0, 4, 0, 4});
  b.Height(51);
  StackPanel stack;
  stack.Spacing(4);
  auto icon = NamedGlyph(symbol, 16);
  icon.HorizontalAlignment(HorizontalAlignment::Center);
  stack.Children().Append(icon);
  auto title = Caption(text, 10, true);
  title.HorizontalAlignment(HorizontalAlignment::Center);
  stack.Children().Append(title);
  b.Content(stack);
  return b;
}
void PaintCard(const Border& card, const UIElement& content, float inset) {
  card.CornerRadius(Radius(10));
  card.Padding({inset, inset, inset, inset});
  card.Background(style_.address());
  card.Child(content);
}
PageToolBinding toolbar_tools_{};
std::array<Button, 3> extension_pins_{};
std::array<std::wstring, 3> pin_keys_{};
void RefreshPins() {
  // Each toolbar belongs to the active Space and effective page profile.
  // A native read may reenter and bind another page or clear the toolbar.
  const auto binding = toolbar_tools_;
  auto life = std::weak_ptr<int>(tool_life_);
  ToolModel snapshot;
  const bool valid =
      binding.perform &&
      binding.perform(binding.owner, binding.generation, PageTool::kReadPins,
                      L"", false, &snapshot, ToolModel::Read);
  if (life.expired() || toolbar_tools_.generation != binding.generation)
    return;
  if (valid)
    RenderPins(snapshot);
  else
    RenderPins(ToolModel{});
}
#include "ExtensionToolbar.h"

Grid ActionIcon(const ToolChoice& item, bool compact) {
  Grid face;
  face.Width(compact ? 24 : 34);
  face.Height(compact ? 24 : 30);
  face.Children().Append(Artwork(item.icon, L"puzzlepiece.extension"));
  if (!item.detail.empty()) {
    auto badge = Caption(hstring(item.detail), 9, true);
    badge.MaxWidth(compact ? 24 : 34);
    Border badge_card;
    badge_card.Background(style_.address());
    badge_card.CornerRadius(Radius(3));
    badge_card.VerticalAlignment(VerticalAlignment::Bottom);
    badge_card.HorizontalAlignment(HorizontalAlignment::Left);
    badge_card.Child(badge);
    face.Children().Append(badge_card);
  }
  return face;
}
static std::wstring PinLabel(const ToolChoice& item,
                             const std::wstring& profile) {
  std::wstring label = item.selected
                           ? L"Unpin " + item.title + L" from this Space"
                           : L"Pin " + item.title + L" to this Space";
  if (!profile.empty())
    label += L" (“" + profile + L"” profile)";
  return label;
}
void RenderPins(const ToolModel& snapshot) {
  const auto token = snapshot.priv || !snapshot.profile.empty()
                         ? toolbar_tools_.generation
                         : 0;
  if (extension_owner_ != token) {
    extension_owner_ = token;
    menu_owner_ = 0;
    pending_extension_ = {};
    extension_menu_.Hide();
    hovered_extensions_ = false;
    ForgetPopup();
    launcher_rows_.clear();
    extension_list_.Children().Clear();
  }
  Visible(extension_strip_, token != 0);
  extension_snapshot_ = snapshot;
  size_t i = 0;
  for (const auto& item : snapshot.extensions) {
    if (!item.selected || i == extension_pins_.size())
      continue;
    auto button = extension_pins_[i];
    pin_keys_[i++] = item.key;
    ActionLabel(button, item);
    button.Content(ActionIcon(item, true));
    button.IsEnabled(item.enabled);
  }
  for (; i < extension_pins_.size(); ++i) {
    pin_keys_[i].clear();
    auto button = extension_pins_[i];
    button.Content(nullptr);
    Name(button, L"Extension");
    ToolTipService::SetToolTip(button, nullptr);
  }
  FitPins();
  if (extension_owner_ && menu_owner_ == extension_owner_)
    RefreshLauncher();
}
void BuildPlayback() {
  playback_.Visibility(Visibility::Collapsed);
  playback_.HorizontalAlignment(HorizontalAlignment::Stretch);
  playback_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
  Name(playback_, L"Video playback, Chromium");
  Grid header;
  header.ColumnSpacing(9);
  ColumnDefinition leading;
  leading.Width({0, GridUnitType::Auto});
  header.ColumnDefinitions().Append(leading);
  header.ColumnDefinitions().Append(ColumnDefinition());
  auto icon = NamedGlyph(L"play.fill", 15);
  icon.VerticalAlignment(VerticalAlignment::Center);
  header.Children().Append(icon);
  StackPanel summary;
  auto title = Caption(L"Video playback", 13, true);
  title.TextWrapping(TextWrapping::Wrap);
  summary.Children().Append(title);
  auto mode = Caption(L"Chromium", 12);
  mode.Foreground(style_.secondary());
  summary.Children().Append(mode);
  Grid::SetColumn(summary, 1);
  header.Children().Append(summary);
  playback_.Header(header);
  StackPanel body;
  body.Spacing(6);
  auto active = Caption(L"Chromium", 13, true);
  Name(active, L"Chromium, current mode");
  body.Children().Append(Pair(active, NamedGlyph(L"checkmark", 13)));
  auto profile =
      Caption(L"This tab keeps your current profile and extensions.");
  for (const auto& text : {profile, playback_detail_}) {
    text.TextWrapping(TextWrapping::Wrap);
    text.TextTrimming(TextTrimming::None);
    text.FontSize(12);
    body.Children().Append(text);
  }
  playback_.Content(body);
  normal_.Children().Append(playback_);
}
void BuildOverview() {
  SetupPins();
  normal_.Spacing(9);
  Grid bar;
  share_ = Quick(L"Share", L"Share Page", L"square.and.arrow.up");
  save_ = Quick(L"Save", L"Save Page", L"arrow.down.to.line");
  print_ = Quick(L"Print", L"Print", L"printer");
  devtools_ = Quick(L"DevTools", L"Developer Tools", L"curlybraces");
  devtools_.IsEnabled(false);
  const PageAction quick[] = {PageAction::kShare, PageAction::kSave,
                              PageAction::kPrint, PageAction::kDevTools};
  int i = 0;
  for (auto b : {share_, save_, print_, devtools_}) {
    b.Click([this, action = quick[i]](auto&&, auto&&) { Invoke(action); });
    bar.ColumnDefinitions().Append(ColumnDefinition());
    Grid::SetColumn(b, i++);
    bar.Children().Append(b);
  }
  PaintCard(quick_bar_, bar, 4);
  normal_.Children().Append(quick_bar_);
  BuildPlayback();
  StackPanel zoom;
  zoom.Orientation(Orientation::Horizontal);
  const wchar_t* labels[] = {L"Zoom Out", L"Reset Zoom", L"Zoom In"};
  const PageAction ops[] = {PageAction::kZoomOut, PageAction::kResetZoom,
                            PageAction::kZoomIn};
  for (int j = 0; j < 3; ++j) {
    auto button = style_.MakeButton(labels[j]);
    button.Width(j == 1 ? 54 : 34);
    button.Height(30);
    button.Padding({0, 0, 0, 0});
    if (j != 1)
      button.Content(NamedGlyph(j ? L"plus" : L"minus", 14));
    button.Click([this, action = ops[j]](auto&&, auto&&) { Invoke(action); });
    zoom_[j] = button;
    zoom.Children().Append(button);
  }
  Border zoom_card;
  PaintCard(zoom_card, zoom, 1);
  normal_.Children().Append(
      Pair(Line(L"textformat.size", Caption(L"Zoom", 13)), zoom_card));
  extensions_.Spacing(6);
  normal_.Children().Append(extensions_);
  StackPanel rows;
  reader_button_ = Row(L"Reader Mode", L"text.page", reader_label_);
  reader_button_.IsEnabled(false);
  reader_button_.Click([this](auto&&, auto&&) { Invoke(PageAction::kReader); });
  rows.Children().Append(reader_button_);
  picture_ = Row(L"Picture in Picture", L"pip.enter", picture_label_);
  Command(picture_, PageTool::kPicture);
  rows.Children().Append(picture_);
  media_ = Row(L"Mute Tab", L"speaker.wave.2", media_label_);
  media_.Click([this](auto&&, auto&&) {
    Invoke(muted_ ? PageAction::kUnmute : PageAction::kMute);
  });
  rows.Children().Append(media_);
  appearance_ =
      Row(L"Transparency and cleanup", L"circle.lefthalf.filled", TextBlock());
  appearance_.Content(Pair(
      Line(L"circle.lefthalf.filled", Caption(L"Transparency and cleanup", 13)),
      NamedGlyph(L"chevron.right", 11)));
  appearance_.Click(
      [this](auto&&, auto&&) { ShowSection(Section::kAppearance); });
  rows.Children().Append(appearance_);
  auto settings = Row(L"Site Settings", L"gearshape", TextBlock());
  settings_ = settings;
  settings.Click([this](auto&&, auto&&) { Invoke(PageAction::kSiteSettings); });
  rows.Children().Append(settings);
  normal_.Children().Append(rows);
  privacy_.Spacing(3);
  privacy_.Children().Append(
      Line(L"shield.lefthalf.filled", Caption(L"Site protection", 12, true)));
  counts_ = Caption(L"", 11);
  counts_.Foreground(style_.secondary());
  counts_.TextWrapping(TextWrapping::Wrap);
  counts_.TextTrimming(TextTrimming::None);
  Automation::AutomationProperties::SetHelpText(
      counts_,
      L"Blocked network requests on this page. Categories can overlap.");
  counts_.Margin({0, 4, 0, 2});
  ToolTipService::SetToolTip(
      counts_,
      box_value(
          L"Blocked network requests on this page. Categories can overlap."));
  privacy_.Children().Append(counts_);
  privacy_.Children().Append(
      Switch(L"Allow ads on this site", ads_switch_, PageTool::kAllowAds));
  privacy_.Children().Append(Switch(L"Allow trackers on this site",
                                    trackers_switch_,
                                    PageTool::kAllowTrackers));
  blocking_reason_ = Caption(L"", 11);
  blocking_reason_.Foreground(style_.secondary());
  blocking_reason_.TextWrapping(TextWrapping::Wrap);
  blocking_reason_.TextTrimming(TextTrimming::None);
  Visible(blocking_reason_, false);
  privacy_.Children().Append(blocking_reason_);
  auto reload = Link(L"Reload");
  reload.Content(Line(L"arrow.clockwise", Caption(L"Reload", 11)));
  Name(reload, L"Reload Page");
  reload.Click([this](auto&&, auto&&) { Invoke(PageAction::kReload); });
  auto hint = Caption(L"Reload to apply changes", 10);
  hint.Foreground(style_.secondary());
  privacy_.Children().Append(Pair(hint, reload));
  PaintCard(protection_, privacy_, 10);
  normal_.Children().Append(protection_);
  private_note_.Text(
      L"Sharing and saved site settings are unavailable in private windows.");
  private_note_.TextWrapping(TextWrapping::Wrap);
  private_note_.FontSize(12);
  normal_.Children().Append(private_note_);
}
void BuildTools() {
  BuildOverview();
  subpanel_.Spacing(10);
  back_ = Link(L"Back");
  back_.Content(NamedGlyph(L"chevron.left", 14));
  back_.Click([this](auto&&, auto&&) { Back(); });
  StackPanel title;
  title.Children().Append(Caption(L"Transparency and cleanup", 14, true));
  detail_host_.FontSize(11);
  detail_host_.Foreground(style_.secondary());
  detail_host_.TextTrimming(TextTrimming::CharacterEllipsis);
  title.Children().Append(detail_host_);
  Grid header;
  header.ColumnSpacing(8);
  ColumnDefinition leading;
  leading.Width({1, GridUnitType::Auto});
  header.ColumnDefinitions().Append(leading);
  header.ColumnDefinitions().Append(ColumnDefinition());
  back_.VerticalAlignment(VerticalAlignment::Center);
  Grid::SetColumn(title, 1);
  header.Children().Append(back_);
  header.Children().Append(title);
  auto close = style_.MakeButton(L"Close Page Actions", true);
  close.Content(Glyph(L"\uE711", 12));
  close.Width(26);
  close.Height(24);
  close.Click([this](auto&&, auto&&) { Dismiss(); });
  subpanel_.Children().Append(Pair(header, close));
  options_.Spacing(7);
  options_.Children().Append(
      Switch(L"Transparent background", transparent_, PageTool::kTransparent));
  enable_ = Link(L"Enable Web Transparency");
  Command(enable_, PageTool::kEnableTransparency);
  options_.Children().Append(enable_);
  ScrollViewer rules;
  rules.MaxHeight(210);
  rules.HorizontalScrollMode(ScrollMode::Disabled);
  rules.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
  rules.Content(cleanup_);
  rules.IsTabStop(false);
  options_.Children().Append(rules);
  cleanup_.Spacing(6);
  css_edit_ = Link(L"Custom CSS…");
  css_edit_.Click([this](auto&&, auto&&) {
    if (appearance_editor_)
      RunTool(PageTool::kAppearance);
    else
      ShowSection(Section::kCSS);
  });
  hide_element_ = Link(L"Hide Element…");
  Command(hide_element_, PageTool::kHideElement);
  options_.Children().Append(hide_element_);
  reset_ = Link(L"Reset");
  reset_.Click([this](auto&&, auto&&) { ShowSection(Section::kReset); });
  options_.Children().Append(Pair(css_edit_, reset_));
  update_ = Link(L"Check for Style Updates");
  Command(update_, PageTool::kUpdate);
  options_.Children().Append(update_);
  editor_.Spacing(10);
  css_.TextCompositionStarted([this](auto&&, auto&&) {
    if (open_ && section_ == Section::kCSS)
      css_composing_ = true;
  });
  css_.TextCompositionEnded([this](auto&&, auto&&) { css_composing_ = false; });
  css_.LostFocus([this](auto&&, auto&&) { css_composing_ = false; });
  css_.AcceptsReturn(true);
  css_.TextWrapping(TextWrapping::Wrap);
  css_.Height(180);
  css_.FontFamily(FontFamily(L"Consolas"));
  css_.PlaceholderText(L"/* Custom CSS for this site */");
  Name(css_, L"Custom CSS");
  editor_.Children().Append(css_);
  save_css_ = Link(L"Save CSS");
  save_css_.Click([this](auto&&, auto&&) {
    RunTool(PageTool::kCSS, std::wstring(css_.Text()));
  });
  editor_.Children().Append(save_css_);
  reset_confirm_.Spacing(10);
  auto explanation = Caption(
      L"Reset this site’s appearance? This removes the custom CSS and restores "
      L"the default background and cleanup options.");
  explanation.TextWrapping(TextWrapping::Wrap);
  reset_confirm_.Children().Append(explanation);
  auto cancel = Link(L"Cancel");
  cancel.Click([this](auto&&, auto&&) { Back(); });
  auto confirm = Link(L"Reset Site");
  Command(confirm, PageTool::kReset);
  reset_confirm_.Children().Append(Pair(confirm, cancel));
  const auto layers = [](std::initializer_list<StackPanel> pages) {
    Grid host;
    for (const auto& page : pages) {
      page.VerticalAlignment(VerticalAlignment::Top);
      host.Children().Append(page);
    }
    return host;
  };
  subpanel_.Children().Append(layers({options_, editor_, reset_confirm_}));
  body_.Children().Append(layers({overview_, subpanel_}));
  failure_ = Caption(L"", 11);
  failure_.TextWrapping(TextWrapping::Wrap);
  Automation::AutomationProperties::SetLiveSetting(
      failure_, Automation::Peers::AutomationLiveSetting::Polite);
  body_.Children().Append(failure_);
  scroll_.IsTabStop(false);
  scroll_.HorizontalScrollMode(ScrollMode::Disabled);
  scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
  scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
  scroll_.Content(body_);
  panel_.Child(scroll_);
  Visible(subpanel_, false);
}
StackPanel cleanup_, editor_, reset_confirm_;
StackPanel outgoing_{nullptr};
PopoverMotion outgoing_access_;
TranslateTransform incoming_x_, outgoing_x_;
winrt::event_token slide_completed_{};
std::shared_ptr<int> slide_run_;

void FinishSlide() {
  slide_run_.reset();
  if (slide_) {
    slide_.Completed(slide_completed_);
    slide_.Stop();
    slide_ = nullptr;
  }
  if (outgoing_) {
    Visible(outgoing_, false);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    outgoing_access_.RestoreAccessibility();
    outgoing_.IsHitTestVisible(true);
    outgoing_ = nullptr;
  }
}

void SlideSections(const StackPanel& from,
                   const StackPanel& to,
                   double start,
                   double distance,
                   double height) {
  using namespace Microsoft::UI::Xaml::Media::Animation;
  // The destination has already been laid out on its own. The departing
  // view shares its grid just for painting and cannot receive another click.
  const double target = scroll_.ActualHeight();
  if (height <= 0 || target <= 0)
    return;
  try {
    outgoing_ = from;
    // Two layers briefly share the viewport. Their combined layout can
    // flash a scrollbar over moving text even when both views fit.
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    from.IsHitTestVisible(false);
    Visible(from, true);
    outgoing_access_.HideAccessibility(from);
    if (distance) {
      outgoing_x_ = TranslateTransform();
      incoming_x_ = TranslateTransform();
      from.RenderTransform(outgoing_x_);
      to.RenderTransform(incoming_x_);
    }
    slide_ = Storyboard();
    slide_run_ = std::make_shared<int>();
    slide_completed_ = slide_.Completed(
        [this, run = std::weak_ptr<int>(slide_run_)](auto&&, auto&&) {
          if (!run.expired())
            FinishSlide();
        });
    const auto animate = [&](const DependencyObject& object, const wchar_t* key,
                             double a, double b, bool layout = false) {
      DoubleAnimation change;
      change.EnableDependentAnimation(layout);
      change.From(box_value(a).as<Windows::Foundation::IReference<double>>());
      change.To(box_value(b).as<Windows::Foundation::IReference<double>>());
      change.Duration({std::chrono::milliseconds(200), DurationType::TimeSpan});
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      change.EasingFunction(ease);
      Storyboard::SetTarget(change, object);
      Storyboard::SetTargetProperty(change, key);
      slide_.Children().Append(change);
    };
    if (distance) {
      animate(incoming_x_, L"X", start, 0);
      animate(outgoing_x_, L"X", start - distance, -distance);
      animate(scroll_, L"Height", height, target, true);
    } else {
      // Keep layout stationary with reduced motion. WinUI may suppress
      // these nonessential opacity animations altogether.
      animate(to, L"Opacity", start, 1);
      animate(from, L"Opacity", 1 - start, 0);
    }
    slide_.Begin();
  } catch (const hresult_error&) {
    FinishSlide();
  }
}

void Back() {
  ShowSection(section_ == Section::kAppearance ? Section::kOverview
                                               : Section::kAppearance);
}
void ShowSection(Section section, bool animate = true) {
  if (retiring_)
    return;
  const auto previous = section_;
  const bool root =
      section == Section::kOverview || previous == Section::kOverview;
  const auto view = [&](Section value) -> StackPanel {
    if (root)
      return value == Section::kOverview ? overview_ : subpanel_;
    if (value == Section::kCSS)
      return editor_;
    return value == Section::kReset ? reset_confirm_ : options_;
  };
  const auto from = view(previous);
  const auto to = view(section);
  const double height = scroll_.ActualHeight();
  // Include both padding insets so the moving columns stay separated.
  const double direction =
      panel_.FlowDirection() == FlowDirection::RightToLeft ? -1.0 : 1.0;
  const double distance =
      SidebarAnimationsEnabled()
          ? (section > previous ? direction : -direction) * panel_.ActualWidth()
          : 0;
  // Reverse from the current position if Back interrupts the same pair.
  const double start = outgoing_ != to ? distance
                       : distance      ? outgoing_x_.X()
                                       : to.Opacity();
  FinishSlide();
  section_ = section;
  Visible(overview_, section == Section::kOverview);
  Visible(subpanel_, section != Section::kOverview);
  Visible(options_,
          section == Section::kAppearance || section == Section::kOverview);
  Visible(editor_, section == Section::kCSS);
  Visible(reset_confirm_, section == Section::kReset);
  if (section == Section::kCSS)
    css_.Text(model_.css);
  else if (previous == Section::kCSS)
    css_.Text(L"");
  Fail(section == Section::kAppearance ? model_.status.c_str() : L"");
  scroll_.ChangeView(
      nullptr, box_value(0.).as<Windows::Foundation::IReference<double>>(),
      nullptr, true);
  if (!animate || !open_)
    return;
  if (!Place()) {
    Retire();
    return;
  }
  panel_.UpdateLayout();
  if (section == Section::kCSS)
    css_.Focus(FocusState::Programmatic);
  else if (section == Section::kOverview)
    appearance_.Focus(FocusState::Programmatic);
  else if (section == Section::kAppearance && previous == Section::kCSS)
    css_edit_.Focus(FocusState::Programmatic);
  else if (section == Section::kAppearance && previous == Section::kReset &&
           reset_.IsEnabled())
    reset_.Focus(FocusState::Programmatic);
  else
    back_.Focus(FocusState::Programmatic);
  if (from != to && !high_contrast_)
    SlideSections(from, to, start, distance, height);
}
void BuildExtensions() {
  extensions_.Children().Clear();
  StackPanel heading;
  heading.Children().Append(Caption(L"Extensions", 12, true));
  auto profile = Caption(hstring(model_.profile), 11);
  ToolTipService::SetToolTip(profile, box_value(hstring(model_.profile)));
  Visible(profile, !model_.priv);
  profile.Foreground(style_.secondary());
  heading.Children().Append(profile);
  auto manage = Link(L"Manage");
  Label(manage, L"Manage Extensions");
  Command(manage, PageTool::kExtensions);
  Visible(manage, !model_.priv);
  extensions_.Children().Append(Pair(heading, manage));
  StackPanel tiles;
  tiles.Orientation(Orientation::Horizontal);
  tiles.Spacing(5);
  size_t pins = 0;
  for (const auto& item : model_.extensions)
    if (item.selected)
      ++pins;
  for (auto& item : model_.extensions) {
    auto action = Link(item.title.c_str());
    ActionLabel(action, item);
    action.IsEnabled(item.enabled);
    action.Width(52);
    action.Height(36);
    action.Padding({0, 0, 0, 0});
    action.Content(ActionIcon(item, false));
    Command(action, PageTool::kRunExtension, item.key);
    if (model_.priv)
      tiles.Children().Append(action);
    else {
      const auto label = PinLabel(item, model_.profile);
      auto pin = Link(label.c_str());
      Automation::AutomationProperties::SetHelpText(
          pin,
          L"Up to three extensions can be pinned in this Space for this "
          L"profile.");
      pin.Content(NamedGlyph(item.selected ? L"pin.fill" : L"pin", 9));
      pin.MinWidth(0);
      pin.MinHeight(0);
      pin.Width(16);
      pin.Height(16);
      pin.Padding({0, 0, 0, 0});
      pin.HorizontalAlignment(HorizontalAlignment::Right);
      pin.VerticalAlignment(VerticalAlignment::Bottom);
      pin.IsEnabled(item.selected || pins < 3);
      Command(pin, PageTool::kPin, item.key);
      Grid tile;
      tile.Children().Append(action);
      tile.Children().Append(pin);
      Border card;
      PaintCard(card, tile, 1);
      tiles.Children().Append(card);
    }
  }
  if (!model_.priv) {
    auto add = Link(L"Add Extension");
    add.Width(48);
    add.Height(36);
    add.Background(style_.address());
    add.Content(NamedGlyph(L"plus", 15));
    Command(add, PageTool::kAdd);
    if (model_.extensions.empty()) {
      StackPanel hint;
      hint.VerticalAlignment(VerticalAlignment::Center);
      hint.Children().Append(Caption(L"No extension buttons yet", 11, true));
      auto text = Caption(L"Add an extension to this profile.", 10);
      text.Foreground(style_.secondary());
      hint.Children().Append(text);
      tiles.Children().Append(hint);
    }
    tiles.Children().Append(add);
  }
  ScrollViewer strip;
  strip.HorizontalScrollMode(ScrollMode::Enabled);
  strip.HorizontalScrollBarVisibility(ScrollBarVisibility::Auto);
  strip.VerticalScrollMode(ScrollMode::Disabled);
  strip.VerticalScrollBarVisibility(ScrollBarVisibility::Disabled);
  strip.Content(tiles);
  extensions_.Children().Append(strip);
  Visible(extensions_,
          tools_.perform && (!model_.priv || !model_.extensions.empty()));
}
void BuildChoices() {
  cleanup_.Children().Clear();
  cleanup_switches_.clear();
  if (!hidden_elements_.empty()) {
    cleanup_.Children().Append(Caption(L"Hidden elements", 12, true));
    size_t index = 0;
    for (const auto& item : hidden_elements_) {
      const auto title =
          L"Restore " + std::to_wstring(++index) + L" · " + item.title;
      auto restore = Link(title.c_str());
      Command(restore, PageTool::kRestoreElement, item.key);
      cleanup_.Children().Append(restore);
    }
  }
  if (model_.cleanup.empty()) {
    auto text = Caption(
        L"No cleanup options are bundled for this site. You can add your own "
        L"CSS below.",
        11);
    text.TextWrapping(TextWrapping::Wrap);
    text.Foreground(style_.secondary());
    cleanup_.Children().Append(text);
  } else {
    cleanup_.Children().Append(Caption(L"Cleanup", 12, true));
    for (const auto& feature : model_.cleanup) {
      ToggleSwitch toggle;
      cleanup_.Children().Append(Switch(feature.title.c_str(), toggle,
                                        PageTool::kCleanup, feature.key));
      if (!feature.detail.empty()) {
        auto detail = Caption(hstring(feature.detail), 11);
        detail.TextWrapping(TextWrapping::Wrap);
        detail.Foreground(style_.secondary());
        cleanup_.Children().Append(detail);
      }
      cleanup_switches_.push_back(toggle);
    }
  }
}
std::vector<ToggleSwitch> cleanup_switches_;
void Counts(uint64_t ads, uint64_t trackers, uint64_t requests) {
  model_.request_count = requests;
  model_.ads_count = ads;
  model_.tracker_count = trackers;
  counts_.Text(hstring(L"Blocked requests: " + std::to_wstring(requests) +
                       L"   ·   Ads: " + std::to_wstring(ads) +
                       L"   ·   Trackers: " + std::to_wstring(trackers)));
}
void ReflectPicture() {
  picture_.IsEnabled(model_.can_picture);
  const wchar_t* text = model_.picture   ? L"Exit Picture in Picture"
                        : model_.meeting ? L"Float Meeting"
                                         : L"Picture in Picture";
  picture_label_.Text(text);
  Name(picture_, text);
  Visible(picture_, has_tools_);
}
void ReflectTools(bool refresh_extensions) {
  reflecting_ = true;
  if (refresh_extensions)
    BuildExtensions();
  const bool show_playback = has_tools_ && !model_.priv && !private_page_ &&
                             !reader_showing_ && !model_.playback.empty();
  if (!show_playback)
    playback_.IsExpanded(false);
  playback_detail_.Text(model_.playback);
  Visible(playback_, show_playback);
  Visible(protection_, model_.blocking && !model_.priv);
  const hstring editor_name =
      appearance_editor_ ? L"Edit Site Appearance…" : L"Custom CSS…";
  css_edit_.Content(box_value(editor_name));
  Name(css_edit_, editor_name);
  ToolTipService::SetToolTip(css_edit_, box_value(editor_name));
  Visible(hide_element_, appearance_editor_);
  Visible(appearance_, model_.styles && !model_.priv);
  ReflectPicture();
  Visible(settings_, has_tools_ && !private_page_);
  ads_switch_.IsOn(model_.ads);
  trackers_switch_.IsOn(model_.trackers);
  Counts(model_.ads_count, model_.tracker_count, model_.request_count);
  transparent_.IsEnabled(model_.global);
  transparent_.IsOn(model_.global && model_.transparent);
  Visible(enable_, !model_.global);
  reset_.IsEnabled(model_.custom);
  update_.IsEnabled(!model_.updating);
  update_.Content(box_value(
      hstring(model_.updating ? L"Updating…" : L"Check for Style Updates")));
  for (size_t i = 0;
       i < std::min(model_.cleanup.size(), cleanup_switches_.size()); ++i)
    cleanup_switches_[i].IsOn(model_.cleanup[i].selected);
  Fail(model_.status.c_str());
  reflecting_ = false;
}
void PresentTools() {
  playback_.IsExpanded(false);
  model_ = {};
  appearance_editor_ = false;
  hidden_elements_.clear();
  if (!has_tools_ || read_only_ || !ReadTools())
    tools_ = {};
  BuildChoices();
  ReflectTools(true);
  ShowSection(Section::kOverview, false);
}
TextBlock detail_host_;
void BeginCounts() {
  if (!tools_.perform || !open_)
    return;
  timer_ = panel_.DispatcherQueue().CreateTimer();
  timer_.Interval(std::chrono::seconds(1));
  timer_.Tick([this, life = std::weak_ptr<int>(open_)](auto&&, auto&&) {
    if (life.expired() || retiring_ || !tools_.perform || password_token_ ||
        permission_token_)
      return;
    if (model_.updating && ReadTools() && !life.expired()) {
      if (!model_.updating) {
        BuildChoices();
        ReflectTools(false);
      } else {
        ReflectPicture();
      }
    }
    if (life.expired() || !tools_.perform)
      return;
    // Poll only dynamic media and blocking state. Avoid rebuilding extensions
    // or overwriting a focused editor as playback starts and stops.
    const auto binding = tools_;
    PageToolState update{};
    if (!binding.perform(binding.owner, binding.generation, PageTool::kCounts,
                         L"", false, &update,
                         [](void* ctx, const PageToolState* state) {
                           auto& copy = *static_cast<PageToolState*>(ctx);
                           copy.ads = state->ads;
                           copy.trackers = state->trackers;
                           copy.requests = state->requests;
                           copy.picture = state->picture;
                           copy.meeting = state->meeting;
                           copy.can_picture = state->can_picture;
                         }) ||
        life.expired() || retiring_ || tools_.generation != binding.generation)
      return;
    if (model_.blocking)
      Counts(update.ads, update.trackers, update.requests);
    if (model_.picture != update.picture || model_.meeting != update.meeting ||
        model_.can_picture != update.can_picture) {
      model_.picture = update.picture;
      model_.meeting = update.meeting;
      model_.can_picture = update.can_picture;
      ReflectPicture();
    }
  });
  timer_.Start();
}
void ClearTools() {
  css_composing_ = false;
  UpdateTools(nullptr);
  if (timer_) {
    timer_.Stop();
    timer_ = nullptr;
  }
  FinishSlide();
  ShowSection(Section::kOverview, false);
  css_.Text(L"");
  model_ = {};
  tools_ = {};
}
bool BackFromTools() {
  if (section_ == Section::kOverview) {
    FinishSlide();
    return false;
  }
  Back();
  return true;
}
