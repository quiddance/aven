#ifndef AVEN_WINDOWS_CHROMIUM_SITE_TRUST_H_
#define AVEN_WINDOWS_CHROMIUM_SITE_TRUST_H_

#include <string>

#include "base/functional/callback.h"
#include "content/public/browser/web_contents.h"

namespace aven {

// Chromium owns the underlying profile data and persistence callback.
// No card number or verification code crosses this boundary.
enum class LocalFormType { kAddress, kAddressUpdate, kCard };
enum class LocalFormDecision { kIgnore, kAccept, kDecline };
void OfferLocalForm(content::WebContents* page,
                    LocalFormType type,
                    std::u16string summary,
                    base::OnceCallback<void(LocalFormDecision)> reply);

}  // namespace aven
#endif
