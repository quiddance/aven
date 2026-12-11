#ifndef AVEN_WINDOWS_PROFILE_PREFERENCES_H_
#define AVEN_WINDOWS_PROFILE_PREFERENCES_H_

#include <array>
#include <cstdint>
#include <string>
#include <utility>

#include "aven_desktop/settings_profiles_bridge.h"
#include "aven_desktop/password_preferences.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/raw_ptr.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "components/autofill/core/common/autofill_prefs.h"
#include "components/password_manager/core/common/password_manager_pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"

namespace aven {
// Observes only the five setting flags, never credential, address or
// payment records. No profile keepalive: sealing/destruction stays
// authoritative.
class WindowsProfilePreferences final : private ProfileObserver {
 public:
  WindowsProfilePreferences(Profile* profile,
                            base::RepeatingClosure changed,
                            uint64_t revision = 1);
  ~WindowsProfilePreferences() override;
  bool Matches(Profile* profile) const {
    return profile_ && profile_ == profile;
  }
  AutofillSettingsDisplay Read() const {
    AutofillSettingsDisplay result{revision_, 0, 0, 0};
    if (!profile_ || !profile_->IsRegularProfile() ||
        profile_->IsOffTheRecord() || profile_->ShutdownStarted())
      return result;
    auto* prefs = profile_->GetPrefs();
    const auto keys = Keys();
    for (size_t index = 0; index < keys.size(); ++index) {
      const auto* pref = prefs->FindPreference(keys[index]);
      if (!pref || !pref->GetValue()->is_bool())
        continue;
      const auto bit = uint32_t{1} << index;
      result.available |= bit;
      if (!pref->IsUserModifiable())
        result.controlled |= bit;
      const bool value =
          index == 2   ? autofill::prefs::IsAutofillProfileEnabled(prefs)
          : index == 3 ? autofill::prefs::IsAutofillPaymentMethodsEnabled(prefs)
                       : prefs->GetBoolean(keys[index]);
      if (value)
        result.values |= bit;
    }
    return result;
  }
  bool Set(uint64_t expected, AutofillPreference setting, bool value) {
    const auto index = static_cast<uint32_t>(setting);
    if (index >= Keys().size() || !profile_)
      return false;
    const auto before = Read();
    const auto bit = uint32_t{1} << index;
    if (before.revision != expected || !(before.available & bit) ||
        (before.controlled & bit))
      return false;
    auto* prefs = profile_->GetPrefs();
    writing_ = true;
    if (index == 2)
      autofill::prefs::SetAutofillProfileEnabled(prefs, value);
    else if (index == 3)
      autofill::prefs::SetAutofillPaymentMethodsEnabled(prefs, value);
    else
      prefs->SetBoolean(Keys()[index], value);
    writing_ = false;
    prefs->CommitPendingWrite();
    const auto after = Read();
    const bool accepted = (after.available & bit) &&
                          !(after.controlled & bit) &&
                          !!(after.values & bit) == value;
    changed_.Run();
    return accepted;
  }

 private:
  static std::array<const char*, 5> Keys() {
    return {password_manager::prefs::kCredentialsEnableService,
            password_manager::prefs::kCredentialsEnableAutosignin,
            autofill::prefs::kAutofillProfileEnabled,
            autofill::prefs::kAutofillCreditCardEnabled,
            kPasswordSuggestionsEnabled};
  }
  void Changed() {
    ++revision_;
    if (!writing_)
      changed_.Run();
  }
  void OnProfileWillBeDestroyed(Profile* profile) override;
  raw_ptr<Profile> profile_;
  base::RepeatingClosure changed_;
  PrefChangeRegistrar registrar_;
  uint64_t revision_ = 1;
  bool writing_ = false;
};
inline WindowsProfilePreferences::WindowsProfilePreferences(
    Profile* profile,
    base::RepeatingClosure changed,
    uint64_t revision)
    : profile_(profile), changed_(std::move(changed)), revision_(revision) {
  ApplyCredentialDefaults(profile_->GetPrefs());
  profile_->AddObserver(this);
  registrar_.Init(profile_->GetPrefs());
  for (const auto* key : Keys()) {
    if (profile_->GetPrefs()->FindPreference(key))
      registrar_.Add(key,
                     base::BindRepeating(&WindowsProfilePreferences::Changed,
                                         base::Unretained(this)));
  }
}

inline WindowsProfilePreferences::~WindowsProfilePreferences() {
  registrar_.RemoveAll();
  if (profile_)
    profile_->RemoveObserver(this);
}

inline void WindowsProfilePreferences::OnProfileWillBeDestroyed(
    Profile* profile) {
  if (profile_ != profile)
    return;
  registrar_.RemoveAll();
  profile_->RemoveObserver(this);
  profile_ = nullptr;
  ++revision_;
  changed_.Run();
}

}  // namespace aven
#endif
