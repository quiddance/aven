#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SAVE_FILE_DIALOG_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SAVE_FILE_DIALOG_H_

#include <memory>

#include "ui/shell_dialogs/select_file_dialog.h"

namespace aven {

// Use Chrome's isolated Windows chooser with a verified native Save As owner.
ui::SelectFileDialog* CreatePinnedPrivateSaveFileDialog(
    ui::SelectFileDialog::Listener* listener,
    std::unique_ptr<ui::SelectFilePolicy> policy,
    HWND owner);

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SAVE_FILE_DIALOG_H_
