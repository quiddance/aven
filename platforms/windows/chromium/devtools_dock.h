#ifndef AVEN_WINDOWS_CHROMIUM_DEVTOOLS_DOCK_H_
#define AVEN_WINDOWS_CHROMIUM_DEVTOOLS_DOCK_H_

#include <memory>
#include <utility>

#include "base/functional/callback.h"
#include "base/supports_user_data.h"
#include "content/public/browser/web_contents.h"

namespace aven {

// Keep the docking capability on the inspected page. A tab may be hidden,
// move to a different split slot or change windows while its tools are open.
class DevToolsDock final : public base::SupportsUserData::Data {
 public:
  explicit DevToolsDock(base::RepeatingCallback<bool(bool)> update);
  ~DevToolsDock() override;

  static void Bind(content::WebContents& page,
                   base::RepeatingCallback<bool(bool)> update) {
    page.SetUserData(&key_, std::make_unique<DevToolsDock>(std::move(update)));
  }

  static DevToolsDock* Get(content::WebContents* page) {
    return page ? static_cast<DevToolsDock*>(page->GetUserData(&key_))
                : nullptr;
  }

  // Only the active pane may take focus when the frontend finishes loading.
  bool Update(bool focus = true) const {
    auto update = update_;
    return update.Run(focus);
  }

 private:
  static inline constexpr int key_ = 0;
  base::RepeatingCallback<bool(bool)> update_;
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DEVTOOLS_DOCK_H_
