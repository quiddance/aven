#ifndef AVEN_DESKTOP_CHROMIUM_AUTOMATIC_DOWNLOADS_H_
#define AVEN_DESKTOP_CHROMIUM_AUTOMATIC_DOWNLOADS_H_

#include "base/values.h"
#include "chrome/browser/profiles/profile.h"
#include "components/content_settings/core/browser/website_settings_registry.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/download_manager.h"

namespace aven {

// Call only after the client admits the profile for download observation.
// Off-the-record sessions share the registered fallback with their parent.
// Never copy a session's effective choice into that store or a user pref.
inline void ApplyAutomaticDownloadDefault(PrefService* prefs) {
  const auto* setting =
      content_settings::WebsiteSettingsRegistry::GetInstance()->Get(
          ContentSettingsType::AUTOMATIC_DOWNLOADS);
  if (!setting)
    return;
  const auto& key = setting->default_value_pref_name();
  if (!prefs || !prefs->FindPreference(key))
    return;
  const auto* fallback = prefs->GetDefaultPrefValue(key);
  if (fallback && fallback->GetIfInt() == CONTENT_SETTING_ASK) {
    prefs->SetDefaultPrefValue(
        key, base::Value(static_cast<int>(CONTENT_SETTING_ALLOW)));
  }
}

inline void ApplyAutomaticDownloadDefault(Profile* profile,
                                          content::DownloadManager* manager) {
  if (profile && manager && manager->GetBrowserContext() == profile)
    ApplyAutomaticDownloadDefault(profile->GetPrefs());
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_AUTOMATIC_DOWNLOADS_H_
