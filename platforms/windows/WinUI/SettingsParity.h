#ifndef AVEN_WINDOWS_WINUI_SETTINGS_PARITY_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_PARITY_H_

#include <initializer_list>

#include "SettingsStyle.h"

namespace aven::winui {

enum class SettingsSection : int32_t {
  kGeneral,
  kPrivacy,
  kProfiles,
  kAutofill,
  kLinks,
  kLiveFolders,
  kEssentials,
  kShortcuts,
  kIcon,
  kAdvanced,
};

inline const wchar_t* SettingsSectionTitle(SettingsSection section) {
  switch (section) {
    case SettingsSection::kGeneral:
      return L"General";
    case SettingsSection::kPrivacy:
      return L"Privacy";
    case SettingsSection::kProfiles:
      return L"Profiles";
    case SettingsSection::kAutofill:
      return L"Passwords & Autofill";
    case SettingsSection::kLinks:
      return L"Links";
    case SettingsSection::kLiveFolders:
      return L"Live Folders";
    case SettingsSection::kEssentials:
      return L"Dynamic Essentials";
    case SettingsSection::kShortcuts:
      return L"Shortcuts";
    case SettingsSection::kIcon:
      return L"App Icon";
    case SettingsSection::kAdvanced:
      return L"Advanced";
  }
  return L"";
}

struct SettingsCapabilities {
  bool integrations = false;
  bool debugging = false;
  bool chromium_settings = false;
  bool browser_import = false;
  bool workspace_export = false;
  bool workspace_restore = false;
  bool glance_open = false;
  bool glance_shortcut = false;
  bool glance_modifier = false;
  bool glance_archive = false;
  bool general = false, styles = false, profiles = false, search = false;
  bool profile_pages = false, pinned_links = false, shift_click = false;
  bool providers = false, downloads = false, autofill = false, links = false;
  bool hover = false, traffic = false, websites = false, shortcuts = false;
  bool icon = false, default_apps = false, updates = false, blocking = false;
};

inline ListViewItem AppendSettingsSection(const ListView& list,
                                         SettingsSection section) {
  if (section == SettingsSection::kPrivacy ||
      section == SettingsSection::kShortcuts) {
    ListViewItem group;
    group.Content(SettingsText(
        section == SettingsSection::kPrivacy ? L"Browsing" : L"App", 12, true, true));
    group.IsEnabled(false);
    group.Padding({14, 14, 12, 4});
    list.Items().Append(group);
  }
  ListViewItem row;
  const wchar_t* icons[] = {L"gearshape",
                            L"hand.raised",
                            L"person",
                            L"key",
                            L"rectangle.on.rectangle",
                            L"bolt.fill",
                            L"square.grid.2x2",
                            L"keyboard",
                            L"app",
                            L"slider.horizontal.3"};
  Grid label;
  ColumnDefinition icon_column;
  icon_column.Width({20, GridUnitType::Pixel});
  label.ColumnDefinitions().Append(icon_column);
  label.ColumnDefinitions().Append(ColumnDefinition());
  auto icon = NamedGlyph(icons[static_cast<int32_t>(section)], 18);
  Automation::AutomationProperties::SetAccessibilityView(
      icon, Automation::Peers::AccessibilityView::Raw);
  const auto tint = [section, weak = make_weak(icon)](auto&&, auto&&) {
    const auto glyph = weak.get();
    if (!glyph)
      return;
    if (Windows::UI::ViewManagement::AccessibilitySettings().HighContrast()) {
      glyph.ClearValue(IconElement::ForegroundProperty());
      return;
    }
    // Pair each Aven glyph with a tone that works on its current surface.
    struct Tone {
      uint32_t light;
      uint32_t dark;
    };
    static constexpr Tone tones[] = {
        {0x375AA7, 0x94BBFF}, {0x107361, 0x67D9BE}, {0x375AA7, 0x94BBFF},
        {0x915200, 0xFFC066}, {0x17698E, 0x78D4FC}, {0x994715, 0xFFAB75},
        {0x7048B0, 0xC4ABFF}, {0x465F80, 0xA7C7F0}, {0x7048B0, 0xC4ABFF},
        {0x476075, 0xB0C6DE}};
    const auto tone = tones[static_cast<int32_t>(section)];
    const auto rgb = glyph.ActualTheme() == ElementTheme::Dark ? tone.dark : tone.light;
    glyph.Foreground(Brush({255, static_cast<uint8_t>(rgb >> 16),
                            static_cast<uint8_t>(rgb >> 8),
                            static_cast<uint8_t>(rgb)}));
  };
  icon.Loaded(tint);
  icon.ActualThemeChanged(tint);
  label.Children().Append(icon);
  const auto text = SettingsText(SettingsSectionTitle(section));
  text.Margin({12, 0, 0, 0});
  Grid::SetColumn(text, 1);
  label.Children().Append(text);
  row.Content(label);
  row.Padding({14, 8, 10, 8});
  row.Margin({0, 1, 0, 1});
  row.CornerRadius(Radius(6));
  Name(row, SettingsSectionTitle(section));
  row.HorizontalContentAlignment(HorizontalAlignment::Stretch);
  row.Tag(box_value(static_cast<int32_t>(section)));
  list.Items().Append(row);
  return row;
}

inline ListViewItem AppendSettingsSections(const ListView& sections) {
  using Section = SettingsSection;
  const auto general = AppendSettingsSection(sections, Section::kGeneral);
  for (int32_t value = static_cast<int32_t>(Section::kPrivacy);
       value <= static_cast<int32_t>(Section::kAdvanced); ++value)
    AppendSettingsSection(sections, static_cast<Section>(value));
  return general;
}

// Missing controls are readable cards, never editable preferences with no
// effect.
inline StackPanel SettingsPlaceholders(
    SettingsSection section,
    const SettingsCapabilities& c,
    const UIElement& general_controls = nullptr) {
  using Section = SettingsSection;
  StackPanel root;
  root.Spacing(24);
  const auto group = [&](const wchar_t* title, const wchar_t* status,
                         const wchar_t* detail,
                         std::initializer_list<const wchar_t*> features,
                         const wchar_t* symbol = nullptr) {
    StackPanel block;
    block.Spacing(8);
    Grid header;
    header.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition status_column;
    status_column.Width({0, GridUnitType::Auto});
    header.ColumnDefinitions().Append(status_column);
    if (symbol) {
      header.Children().Append(SettingsIconHeading(title, symbol));
    } else {
      auto heading = SettingsText(title, 14, true);
      heading.VerticalAlignment(VerticalAlignment::Center);
      header.Children().Append(heading);
    }
    auto state = SettingsText(status, 12, false, true);
    state.Margin({12, 0, 0, 0});
    state.MaxWidth(170);
    Grid::SetColumn(state, 1);
    header.Children().Append(state);
    block.Children().Append(header);
    auto explanation = SettingsText(detail, 12, false, true);
    block.Children().Append(explanation);
    StackPanel rows;
    for (const auto* feature : features) {
      if (!feature)
        continue;
      SettingsDivider(rows);
      auto text = SettingsText(feature);
      text.Margin({16, 12, 16, 12});
      rows.Children().Append(text);
    }
    if (!rows.Children().Size())
      return;
    block.Children().Append(SettingsCard(rows));
    root.Children().Append(block);
  };
  constexpr auto missing = L"Not available yet";
  constexpr auto partial = L"Partially available";
  switch (section) {
    case Section::kGeneral:
      if (!c.general) {
        group(L"Startup", partial,
              L"Window restoration and quit warnings exist. Their Settings "
              L"controls are not connected in this Windows build.",
              {L"Restore browsing windows when Aven opens",
               L"Warn before quitting"});
      }
      if (general_controls)
        root.Children().Append(general_controls);
      if (!c.default_apps) {
        group(L"Default browser", missing,
              L"The Windows default-browser setup is not connected here.",
              {L"Make Default"});
      }
      if (!c.styles)
        group(L"Web transparency", missing,
              L"Website transparency controls are not connected in this "
              L"Windows build.",
              {L"Make supported websites transparent",
               L"Site Transparency: search, add and edit sites",
               L"Site rules: enable, custom CSS, save and reset",
               L"Community styles: automatic updates and Update Now"});
      if (!c.updates)
        group(L"Updates", missing,
              L"Automatic update settings are not connected in this Windows "
              L"build.",
              {L"Download updates automatically", L"Check for Updates",
               L"Restart to Update"});
      break;
    case Section::kPrivacy:
      if (!c.integrations)
        group(L"Space VPN", missing,
            L"VPN connections and per-Space routing are not available in this "
            L"Windows client. This placeholder does not protect traffic.",
            {L"Add, edit and remove VPN connections",
             L"Configure a Space: connection and disconnected traffic policy",
             L"Connect, disconnect and connection status"});
      if (!c.blocking) {
        group(L"Aven Armour", missing,
              L"These protection controls are not connected in this Windows "
              L"build.",
              {L"Block ads", L"Block trackers"}, L"aven.armour");
        group(L"Site exceptions", missing,
              L"Exceptions will apply to the exact host across profiles.",
              {L"Add or remove a site", L"Allow ads", L"Allow trackers"});
      }
      break;
    case Section::kProfiles:
      if (!c.profiles)
        group(L"Profile management", partial,
              L"Existing profiles are used for browsing. Creating, editing and "
              L"removing profiles from Settings is not connected yet.",
              {L"Browsing profile and Spaces using this profile",
               L"Manage Profiles: new, edit and remove"});
      if (!c.search)
        group(L"Search", missing,
              L"Search preferences for the selected profile are not available "
              L"here.",
              {L"Search engine", L"Search Settings",
               L"Include search engine suggestions"});
      if (!c.providers)
        group(L"Command bar search providers", missing,
              L"The profile search-provider editor is not available here.",
              {L"Provider name and query URL", L"Add Provider",
               L"Remove provider"});
      if (!c.downloads)
        group(L"Downloads", missing,
              L"Download preferences for the selected profile are not "
              L"available here.",
              {L"Download location", L"Ask where to save each file"});
      if (!c.profile_pages)
        group(L"Browsing data", missing,
              L"These profile-specific management actions are not connected in "
              L"Settings yet.",
              {L"Privacy & Security", L"Third-party cookies", L"Passwords",
               L"Credit cards", L"Notifications",
               L"Clear Chromium Browsing Data"});
      break;
    case Section::kAutofill:
      if (!c.autofill) {
        group(L"Passwords", partial,
              L"Password saving and filling work in supported regular pages. "
              L"Per-profile Settings controls are not connected yet.",
              {L"Browsing profile", L"Show built-in password suggestions",
               L"Offer to save passwords", L"Sign in automatically",
               L"Manage Saved Passwords"});
        group(L"Form autofill", missing,
              L"These preferences and managers will apply to the selected "
              L"browsing profile.",
              {L"Fill addresses and contact details", L"Manage Addresses",
               L"Fill payment methods", L"Manage Payment Methods"});
      }
      break;
    case Section::kLinks:
      if (!c.links && c.glance_open)
        group(
            L"More Glance options", missing,
            L"These Glance preferences are not connected yet.",
            {c.glance_shortcut ? nullptr
                               : L"Use the Glance shortcut in any app",
             c.glance_modifier ? nullptr : L"Open Glance with a modifier-click",
             L"Links from other apps open in Glance",
             c.glance_archive ? nullptr
                              : L"Archive inactive Glance windows after"});
      else if (!c.links)
        group(
            L"Glance", partial,
            L"The complete Glance workflow and its settings are not "
            L"connected in this Windows build.",
            {L"Open Glance", L"Use the Glance shortcut in any app",
             c.glance_modifier ? nullptr : L"Open Glance with a modifier-click",
             L"Links from other apps open in Glance",
             c.glance_archive ? nullptr
                              : L"Archive inactive Glance windows after"});
      if (!c.hover) {
        if (c.shift_click)
          group(L"Hover previews", missing,
                L"Hover preview preferences are not connected here.",
                {L"Preview links on hover: modifier"});
        else
          group(L"Quick View", missing,
                L"Hover and Shift-click preview preferences are not connected "
                L"here.",
                {L"Preview links on hover: modifier",
                 L"Shift-click opens Quick View"});
      }
      if (!c.links && !c.pinned_links)
        group(
            L"Pinned links", missing,
            L"Pinned-tab link presentation settings are not connected here.",
            {L"Preview links that open a new tab or window from pinned tabs"});
      if (!c.websites)
        group(L"Website Profiles", missing,
              L"Choose a profile for an exact website host. This editor is not "
              L"connected here.",
              {L"Add, change and remove website assignments"});
      if (!c.traffic)
        group(L"Traffic Control", missing,
              L"Route links from other apps to Spaces. This editor is not "
              L"connected here.",
              {L"Add, edit, enable and reorder rules", L"Default destination",
               L"Apply or cancel changes"});
      break;
    case Section::kLiveFolders:
      if (c.integrations)
        break;
      group(
          L"Profile updates", missing,
          L"Live Folder connections and updates are not implemented in this "
          L"Windows client.",
          {L"Space and profile", L"Add folders for signed-in services I use",
           L"Refresh automatically", L"Refresh every: 1, 5, 15 or 30 minutes"});
      group(L"Connections", missing,
            L"Connections will be shared by Spaces using the same profile. No "
            L"account is connected by this placeholder.",
            {L"GitHub", L"GitLab", L"Linear", L"Jira", L"Feeds",
             L"Connect, add to Space, refresh and connection settings",
             L"Account sources and filters",
             L"Pause updates, restore dismissed items and disconnect"});
      break;
    case Section::kEssentials:
      if (c.integrations)
        break;
      group(L"Previews", missing,
            L"Dynamic Essential previews are not implemented in this Windows "
            L"client. Preferences will be scoped to a profile.",
            {L"Show previews when hovering Essentials",
             L"Automatically update open previews",
             L"Show a badge for available preview items",
             L"Refresh every: 1, 5, 15 or 30 minutes",
             L"Customize Preview: view, item limit and account"});
      group(L"Services", missing,
            L"Per-service previews and switches are not available yet.",
            {L"Google Meet",
             L"Google Calendar",
             L"Gmail",
             L"Google Docs",
             L"Google Sheets",
             L"Google Slides",
             L"Google Drive",
             L"Outlook Mail",
             L"Outlook Calendar",
             L"Microsoft Teams",
             L"Microsoft 365",
             L"Kontur Talk",
             L"GitHub",
             L"GitLab",
             L"Linear",
             L"Jira",
             L"Notion",
             L"Figma",
             L"Spotify",
             L"YouTube Music"});
      break;
    case Section::kShortcuts:
      if (!c.shortcuts)
        group(L"Keyboard shortcuts", missing,
              L"The shortcut editor is not available for this window.",
              {L"Search actions and shortcuts", L"Change or disable a shortcut",
               L"Reset one or all shortcuts"});
      break;
    case Section::kIcon:
      if (!c.icon)
        group(L"App appearance", missing,
              L"Choosing the Windows app icon is not connected in this build.",
              {L"Ivory", L"Cobalt", L"Midnight", L"Ember"});
      break;
    case Section::kAdvanced:
      if (!c.debugging)
        group(L"Developer tools", missing,
              L"Session-only remote debugging with connection approval is not "
              L"connected in Settings.",
              {L"Allow remote debugging connections",
               L"Endpoint status and Copy Endpoint"});
      if (!c.chromium_settings)
        group(L"Chromium settings", missing,
              L"The profile-specific Settings launcher is not connected here.",
              {L"Profile", L"More Settings"});
      if (!c.browser_import)
        group(L"Workspace data", missing,
              L"Browser import is unavailable in this build.",
              {L"Import Browser Data"});
      if (!c.workspace_restore && c.workspace_export) {
        group(L"Restore", missing,
              L"This build cannot restore a workspace backup.",
              {L"Restore Aven Backup",
               L"Scheduled restore status and Cancel Restore"});
      } else if (!c.workspace_export) {
        group(L"Backup and restore", missing,
              L"Backup and restore are not available in Windows Settings yet.",
              {L"Restore Aven Backup",
               L"Scheduled restore status and Cancel Restore",
               L"Export Aven Data"});
      }
      break;
  }
  root.Visibility(root.Children().Size() ? Visibility::Visible
                                         : Visibility::Collapsed);
  return root;
}

}  // namespace aven::winui
#endif
