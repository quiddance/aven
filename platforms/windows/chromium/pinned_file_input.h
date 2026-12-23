#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_FILE_INPUT_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_FILE_INPUT_H_

#include <windows.h>

#include <memory>
#include <utility>

#include "aven_desktop/web_file_input.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/file_select_helper.h"
#include "components/javascript_dialogs/app_modal_dialog_queue.h"
#include "content/public/browser/file_select_listener.h"
#include "content/public/browser/weak_document_ptr.h"
#include "ui/aura/window.h"
#include "ui/aura/window_tree_host.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"

namespace aven {

// One native dialog per WinUI owner, including time spent preparing filters.
// Chromium retains the original input's listener and owns cancellation.
class PinnedFileInput {
 public:
  PinnedFileInput();
  ~PinnedFileInput();

  using Eligible = base::RepeatingCallback<bool(content::WebContents*)>;

  void Run(content::RenderFrameHost* frame,
           scoped_refptr<content::FileSelectListener> listener,
           const blink::mojom::FileChooserParams& params,
           content::WebContents* selected,
           HWND owner,
           views::Widget* widget,
           Eligible eligible) {
    if (!pending_.expired() ||
        !CanChooseWebFiles(selected, frame, params.mode) || !owner || !widget ||
        widget->IsClosed()) {
      listener->FileSelectionCanceled();
      return;
    }

    auto request = std::make_shared<Eligible>(std::move(eligible));
    pending_ = request;
    auto check = base::BindRepeating(
        &CheckOwner, std::move(request), selected->GetWeakPtr(),
        frame->GetWeakDocumentPtr(), widget->GetWeakPtr(), owner,
        views::HWNDForWidget(widget), params.mode);
    if (!check.Run(false)) {
      listener->FileSelectionCanceled();
      return;
    }
    FileSelectHelper::RunFileChooser(frame, std::move(listener), params,
                                     std::move(check));
  }

 private:
  std::weak_ptr<Eligible> pending_;

  static HWND CheckOwner(const std::shared_ptr<Eligible>& eligible,
                         base::WeakPtr<content::WebContents> page,
                         content::WeakDocumentPtr document,
                         base::WeakPtr<views::Widget> widget,
                         HWND owner,
                         HWND viewport,
                         blink::mojom::FileChooserParams::Mode mode,
                         bool returning) {
    auto* frame = document.AsRenderFrameHostIfValid();
    // The system chooser disables the owner and can occlude it until after
    // Chromium calls the listener. Hidden pages remain ineligible throughout.
    if (!CanChooseWebFiles(page.get(), frame, mode) ||
        !frame->IsRenderFrameLive() || page->IsBeingDestroyed() ||
        page->IsCrashed() ||
        page->GetVisibility() == content::Visibility::HIDDEN || !widget ||
        widget->IsClosed() || !widget->IsVisible() || !viewport ||
        views::HWNDForWidget(widget.get()) != viewport ||
        GetParent(viewport) != owner ||
        GetAncestor(viewport, GA_ROOT) != owner ||
        GetWindowThreadProcessId(viewport, nullptr) != GetCurrentThreadId() ||
        GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId() ||
        !IsWindowVisible(viewport) || !IsWindowEnabled(viewport) ||
        !IsWindowVisible(owner) || IsIconic(owner) ||
        (!returning &&
         (!IsWindowEnabled(owner) || GetForegroundWindow() != owner ||
          page->GetVisibility() != content::Visibility::VISIBLE)) ||
        javascript_dialogs::AppModalDialogQueue::GetInstance()
            ->HasActiveDialog())
      return nullptr;
    auto* view = page->GetNativeView();
    if (!view || !view->IsVisible() || !view->GetHost() ||
        view->GetHost()->GetAcceleratedWidget() != viewport ||
        !eligible->Run(page.get()))
      return nullptr;
    return owner;
  }
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_FILE_INPUT_H_
