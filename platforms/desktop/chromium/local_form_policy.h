#ifndef AVEN_DESKTOP_CHROMIUM_LOCAL_FORM_POLICY_H_
#define AVEN_DESKTOP_CHROMIUM_LOCAL_FORM_POLICY_H_

#include <string>

#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/autofill/chrome_autofill_client.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_profile.h"
#include "components/autofill/core/browser/foundations/autofill_client.h"
#include "components/autofill/core/browser/ui/addresses/autofill_address_util.h"
#include "content/public/browser/web_contents.h"

namespace aven {

// The embedder supplies the current page, security and profile eligibility.
// Account migration and merging require a different consent contract.
inline bool IsLocalAddressOffer(
    const autofill::AutofillProfile& profile,
    const autofill::AutofillProfile* original,
    autofill::AutofillClient::SaveAddressBubbleType type) {
  constexpr auto local =
      autofill::AutofillProfile::RecordType::kLocalOrSyncable;
  return type == autofill::AutofillClient::SaveAddressBubbleType::kSave &&
         profile.record_type() == local &&
         (!original || original->record_type() == local);
}

inline std::u16string DescribeLocalAddress(
    const autofill::AutofillProfile& profile,
    const std::string& locale) {
  auto lines = autofill::GetEnvelopeStyleAddress(
      profile, locale, /*include_recipient=*/true, /*include_country=*/true);
  for (auto field :
       {autofill::EMAIL_ADDRESS, autofill::PHONE_HOME_WHOLE_NUMBER}) {
    const auto contact = profile.GetInfo(field, locale);
    if (!contact.empty())
      lines += u"\n" + contact;
  }
  return lines;
}

inline autofill::AutofillClient::AddressPromptUserDecision LocalAddressDecision(
    bool eligible,
    bool accepted) {
  using Decision = autofill::AutofillClient::AddressPromptUserDecision;
  if (!eligible)
    return Decision::kIgnored;
  return accepted ? Decision::kAccepted : Decision::kDeclined;
}

// The client enumerates its retained pages. Chromium owns popup identity.
inline void DismissPasswordSuggestions(content::WebContents* contents,
                                       Profile* profile) {
  if (!contents || !profile || contents->IsBeingDestroyed() ||
      contents->GetBrowserContext() != profile)
    return;
  if (auto* client =
          autofill::ChromeAutofillClient::FromWebContents(contents)) {
    client->HideSuggestions(autofill::SuggestionHidingReason::kStaleData,
                            autofill::FillingProduct::kPassword);
  }
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_LOCAL_FORM_POLICY_H_
