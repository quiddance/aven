#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_OPEN_FILE_DIALOG_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_OPEN_FILE_DIALOG_H_

#include <memory>

#include "ui/shell_dialogs/select_file_dialog.h"

namespace aven {

ui::SelectFileDialog* CreatePinnedOpenFileDialog(
    ui::SelectFileDialog::Listener* listener,
    std::unique_ptr<ui::SelectFilePolicy> policy,
    HWND owner);

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_OPEN_FILE_DIALOG_H_
