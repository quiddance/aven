#ifndef AVEN_WINDOWS_PASSWORD_PREFERENCES_H_
#define AVEN_WINDOWS_PASSWORD_PREFERENCES_H_
#include "base/values.h"
#include "components/password_manager/core/common/password_manager_pref_names.h"
#include "components/prefs/pref_service.h"

namespace aven {
inline constexpr char kPasswordSuggestionsEnabled[] =
    "aven.password_suggestions_enabled";
inline bool SuppressPasswordSuggestions(bool owned,
                                        bool password,
                                        bool enabled) {
  return owned && password && !enabled;
}
inline void ApplyCredentialDefaults(PrefService* prefs) {
  prefs->SetDefaultPrefValue(
      password_manager::prefs::kCredentialsEnableAutosignin,
      base::Value(false));
  prefs->SetDefaultPrefValue(
      password_manager::prefs::kPasswordLeakDetectionEnabled,
      base::Value(false));
}
}  // namespace aven
#endif
