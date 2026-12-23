#ifndef AVEN_WINDOWS_CHROMIUM_LOCAL_FORM_OFFERS_H_
#define AVEN_WINDOWS_CHROMIUM_LOCAL_FORM_OFFERS_H_

#include <string>

#include "base/functional/callback.h"

namespace content {
class WebContents;
}

namespace aven {

enum class LocalFormType { kAddress, kAddressUpdate, kCard };
enum class LocalFormDecision { kAccept, kDecline, kIgnore };
using LocalFormReply = base::OnceCallback<void(LocalFormDecision)>;
using LocalFormPending = base::RepeatingCallback<bool()>;

// The Chromium client owns the data and completion. Only a display summary
// (network and masked suffix for a card) crosses the presentation boundary.
void OfferLocalForm(content::WebContents* page,
                    LocalFormType type,
                    std::u16string summary,
                    LocalFormReply reply,
                    LocalFormPending pending = {});

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_LOCAL_FORM_OFFERS_H_
