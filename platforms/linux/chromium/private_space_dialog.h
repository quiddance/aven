#ifndef AVEN_LINUX_CHROMIUM_PRIVATE_SPACE_DIALOG_H_
#define AVEN_LINUX_CHROMIUM_PRIVATE_SPACE_DIALOG_H_

#include "aven_desktop/desktop.h"
#include "base/strings/utf_string_conversions.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/button/checkbox.h"
#include "ui/shell_dialogs/select_file_dialog.h"
#include "ui/shell_dialogs/select_file_policy.h"
#include "ui/shell_dialogs/selected_file_info.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/window/dialog_delegate.h"

namespace aven {

class PrivateSpaceDialog : public views::View,
                           public ui::SelectFileDialog::Listener {
  METADATA_HEADER(PrivateSpaceDialog, views::View)
 public:
  PrivateSpaceDialog(views::DialogDelegate& delegate,
                     base::WeakPtr<Desktop> owner,
                     std::string space,
                     bool protect);
  ~PrivateSpaceDialog() override;
  bool Accept();
  void Cancel();
  void FileSelected(const ui::SelectedFileInfo& file, int index) override;
  void FileSelectionCanceled() override;
  views::View* InitialFocus() { return name_ ? name_.get() : password_.get(); }

 private:
  views::Textfield* Field(std::u16string label, bool password) {
    auto* caption = AddChildView(std::make_unique<views::Label>(label));
    caption->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    auto* input = AddChildView(std::make_unique<views::Textfield>());
    input->GetViewAccessibility().SetName(label);
    if (password)
      input->SetTextInputType(ui::TEXT_INPUT_TYPE_PASSWORD);
    return input;
  }
  void Status(std::u16string text) {
    status_->SetText(text);
    status_->GetViewAccessibility().AnnouncePolitely(text);
  }
  raw_ref<views::DialogDelegate> delegate_;
  base::WeakPtr<Desktop> owner_;
  std::string space_;
  bool protect_;
  bool busy_ = false;
  base::FilePath recovery_;
  scoped_refptr<ui::SelectFileDialog> picker_;
  raw_ptr<views::Checkbox> reset_ = nullptr;
  raw_ptr<views::Textfield> name_ = nullptr;
  raw_ptr<views::Textfield> password_;
  raw_ptr<views::Textfield> confirmation_ = nullptr;
  raw_ptr<views::Label> status_;
  base::WeakPtrFactory<PrivateSpaceDialog> weak_{this};
};

PrivateSpaceDialog::PrivateSpaceDialog(views::DialogDelegate& delegate,
                                       base::WeakPtr<Desktop> owner,
                                       std::string space,
                                       bool protect)
    : delegate_(delegate),
      owner_(owner),
      space_(std::move(space)),
      protect_(protect) {
  const bool create = space_.empty() || protect;
  delegate_->SetTitle(space_.empty() ? u"New Private Space"
                      : protect      ? u"Make Space Private"
                                     : u"Unlock Private Space");
  delegate_->SetModalType(ui::mojom::ModalType::kWindow);
  delegate_->SetButtonLabel(ui::mojom::DialogButton::kOk,
                            create ? u"Create Private Space" : u"Unlock");
  SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(20), 8));
  SetPreferredSize(gfx::Size(420, create ? 390 : 250));
  auto* explanation = AddChildView(std::make_unique<views::Label>(
      create
          ? u"This Space’s tabs and browsing data are encrypted with your "
            u"password and this device’s TPM. Save a recovery key outside Aven "
            u"to regain access if either is lost. Locking closes pages and "
            u"can discard unsaved input."
          : u"Enter your password to open this encrypted Space."));
  explanation->SetMultiLine(true);
  explanation->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  if (space_.empty())
    name_ = Field(u"Space name", false);
  password_ = Field(u"Password", true);
  if (create)
    confirmation_ = Field(u"Confirm password", true);
  else {
    reset_ = AddChildView(std::make_unique<views::Checkbox>(
        u"Use a recovery key and set a new password"));
  }
  status_ = AddChildView(std::make_unique<views::Label>());
  status_->SetMultiLine(true);
  status_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
}

PrivateSpaceDialog::~PrivateSpaceDialog() {
  if (picker_)
    picker_->ListenerDestroyed();
  if (busy_ && owner_)
    owner_->CancelPrivateSpaceOpen();
}

void PrivateSpaceDialog::Cancel() {
  if (picker_) {
    picker_->ListenerDestroyed();
    picker_.reset();
  }
  recovery_.clear();
  password_->SetText({});
  if (confirmation_)
    confirmation_->SetText({});
  if (busy_ && owner_)
    owner_->CancelPrivateSpaceOpen();
  busy_ = false;
}

bool PrivateSpaceDialog::Accept() {
  if (busy_ || !owner_)
    return false;
  auto password = base::UTF16ToUTF8(password_->GetText());
  if ((name_ && !owner_->ValidateSpaceName(std::u16string(name_->GetText()))) ||
      !owner_->ValidateSpaceSecret(password) ||
      password.find_first_of("\r\n\0", 0, 3) != password.npos ||
      (confirmation_ && confirmation_->GetText() != password_->GetText())) {
    explicit_bzero(password.data(), password.size());
    Status(
        u"Use 6–12 digits or at least 8 characters. Confirm the same password"
        u" and enter a name for a new Space.");
    return false;
  }
  if ((space_.empty() || protect_ || (reset_ && reset_->GetChecked())) &&
      recovery_.empty()) {
    explicit_bzero(password.data(), password.size());
    busy_ = true;
    delegate_->SetButtonEnabled(ui::mojom::DialogButton::kOk, false);
    picker_ = ui::SelectFileDialog::Create(this, nullptr);
    if (!picker_) {
      FileSelectionCanceled();
      return false;
    }
    const bool restore = reset_ && reset_->GetChecked();
    Status(
        restore
            ? u"Choose your saved recovery key. The password above will become "
              u"your new password."
            : u"Save your recovery key in a safe place outside Aven’s data.");
    picker_->SelectFile(
        restore ? ui::SelectFileDialog::SELECT_OPEN_FILE
                : ui::SelectFileDialog::SELECT_SAVEAS_FILE,
        restore ? u"Open recovery key" : u"Save recovery key",
        base::FilePath(restore ? "" : "Aven recovery key.avenkey"), nullptr, 0,
        {}, GetWidget()->GetNativeWindow(), nullptr);
    return false;
  }
  busy_ = true;
  delegate_->SetButtonEnabled(ui::mojom::DialogButton::kOk, false);
  password_->SetText({});
  if (confirmation_)
    confirmation_->SetText({});
  Status(u"Opening private Space…");
  owner_->OpenPrivateSpace(
      space_, name_ ? std::u16string(name_->GetText()) : std::u16string(),
      std::move(password), protect_, std::exchange(recovery_, {}),
      reset_ && reset_->GetChecked(),
      base::BindOnce(
          [](base::WeakPtr<PrivateSpaceDialog> dialog, std::u16string error) {
            if (!dialog)
              return;
            dialog->busy_ = false;
            if (error.empty()) {
              dialog->GetWidget()->CloseWithReason(
                  views::Widget::ClosedReason::kAcceptButtonClicked);
            } else {
              dialog->delegate_->SetButtonEnabled(ui::mojom::DialogButton::kOk,
                                                  true);
              dialog->Status(std::move(error));
              dialog->password_->RequestFocus();
            }
          },
          weak_.GetWeakPtr()));
  return false;
}

void PrivateSpaceDialog::FileSelected(const ui::SelectedFileInfo& file, int) {
  picker_.reset();
  busy_ = false;
  recovery_ = file.path();
  if (recovery_.empty()) {
    FileSelectionCanceled();
    return;
  }
  Accept();
}

void PrivateSpaceDialog::FileSelectionCanceled() {
  picker_.reset();
  busy_ = false;
  delegate_->SetButtonEnabled(ui::mojom::DialogButton::kOk, true);
  Status(u"Recovery-key selection canceled. Your Space has not changed.");
  password_->RequestFocus();
}

class PrivateSpaceWindow {
 public:
  PrivateSpaceWindow(Desktop& owner,
                     views::Widget* parent,
                     std::string space,
                     bool protect);
  ~PrivateSpaceWindow();

 private:
  views::DialogDelegate delegate_;
  std::unique_ptr<views::Widget> widget_;
};

PrivateSpaceWindow::PrivateSpaceWindow(Desktop& owner,
                                       views::Widget* parent,
                                       std::string space,
                                       bool protect) {
  auto contents = std::make_unique<PrivateSpaceDialog>(
      delegate_, owner.PrivateSpaceOwner(), std::move(space), protect);
  delegate_.SetInitiallyFocusedView(contents->InitialFocus());
  delegate_.SetAcceptCallbackWithClose(base::BindRepeating(
      &PrivateSpaceDialog::Accept, base::Unretained(contents.get())));
  delegate_.SetCancelCallback(base::BindOnce(&PrivateSpaceDialog::Cancel,
                                             base::Unretained(contents.get())));
  delegate_.SetCloseCallback(base::BindOnce(&PrivateSpaceDialog::Cancel,
                                            base::Unretained(contents.get())));
  delegate_.SetContentsView(std::move(contents));
  auto params = views::DialogDelegate::GetDialogWidgetInitParams(
      &delegate_, parent->GetNativeWindow(), parent->GetNativeView(), {});
  params.ownership = views::Widget::InitParams::CLIENT_OWNS_WIDGET;
  widget_ = std::make_unique<views::Widget>();
  widget_->Init(std::move(params));
  widget_->Show();
}

PrivateSpaceWindow::~PrivateSpaceWindow() = default;

BEGIN_METADATA(PrivateSpaceDialog)
END_METADATA

}  // namespace aven
#endif  // AVEN_LINUX_CHROMIUM_PRIVATE_SPACE_DIALOG_H_
