#ifndef AVEN_DESKTOP_CHROMIUM_PASSKEY_CHOOSER_H_
#define AVEN_DESKTOP_CHROMIUM_PASSKEY_CHOOSER_H_

#include <cstdint>
#include <memory>

#include "base/functional/callback.h"
#include "base/memory/weak_ptr.h"
#include "base/timer/timer.h"
#include "base/win/win_handle_types.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents_observer.h"

namespace views {
class Widget;
}

namespace aven {

// Chromium owns the request and its Views UI. Each model remembers the page
// binding it started with. Only a dialog step claims the native window.
class WindowsPasskeyChooser final : public content::WebContentsObserver {
 public:
  enum class Phase { kCapture, kPresent, kCurrent, kRestore };
  using Parent = base::RepeatingCallback<views::Widget*(
      content::WebContents*,
      Phase,
      base::WeakPtr<WindowsPasskeyChooser>)>;

  static void Configure(content::WebContents* page, Parent parent);
  static std::unique_ptr<WindowsPasskeyChooser> Capture(
      content::RenderFrameHost* frame);
  ~WindowsPasskeyChooser() override;

  views::Widget* Begin(int generation, base::OnceCallback<void(int)> cancel);
  bool Attach(views::Widget* dialog);
  bool CurrentStep(int generation);
  bool Current(bool allow_opening = false);
  void CheckOwner();
  void Finish(bool restore_focus, std::unique_ptr<views::Widget> widget);
  void Invalidate();

 private:
  struct Binding;

  WindowsPasskeyChooser(content::WebContents* page,
                        content::RenderFrameHost* frame,
                        Binding& binding);

  void OnVisibilityChanged(content::Visibility visibility) override;
  void PrimaryPageChanged(content::Page& page) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void WebContentsDestroyed() override;
  void Cancel(int generation);

  const content::WeakDocumentPtr main_;
  const content::WeakDocumentPtr frame_;
  const base::WeakPtr<Binding> binding_;
  HWND owner_ = {};
  base::WeakPtr<views::Widget> parent_;
  base::WeakPtr<views::Widget> dialog_;
  base::OnceCallback<void(int)> cancel_;
  int generation_ = 0;
  bool opening_ = false;
  base::RepeatingTimer watch_;
  uint64_t focus_serial_ = 0;
  bool invalidated_ = false;
  base::WeakPtrFactory<WindowsPasskeyChooser> weak_{this};
};

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_PASSKEY_CHOOSER_H_
