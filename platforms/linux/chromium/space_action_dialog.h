#ifndef AVEN_LINUX_SPACE_ACTION_DIALOG_H_
#define AVEN_LINUX_SPACE_ACTION_DIALOG_H_

#include "aven_desktop/desktop.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "ui/base/models/combobox_model.h"
#include "ui/base/models/simple_combobox_model.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/controls/combobox/combobox.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/window/dialog_delegate.h"
#include "ui/views/widget/widget_observer.h"

namespace aven {

// The owner keeps the dialog alive through asynchronous profile loading.
class SpaceActionDialog : public views::WidgetObserver {
 public:
  using Submit = base::RepeatingCallback<std::u16string(const std::u16string&,
                                                        const std::string&)>;
  SpaceActionDialog(views::Widget* parent,
                    std::u16string title,
                    std::u16string accept,
                    std::u16string explanation,
                    bool request_name,
                    std::vector<Desktop::PinnedCreateProfile> profiles,
                    Submit submit);
  ~SpaceActionDialog() override;
  void OnWidgetClosing(views::Widget*) override;

  bool IsActive() const { return widget_ && widget_->IsActive(); }

  void SetError(std::u16string message) {
    if (!status_)
      return;
    status_->SetText(message);
    status_->GetViewAccessibility().AnnouncePolitely(message);
  }

 private:
  bool Accept() {
    if (name_ && name_->IsIMEComposing())
      return false;
    const auto selected =
        profile_ ? profile_->GetSelectedIndex() : std::nullopt;
    const auto error =
        submit_.Run(name_ ? std::u16string(name_->GetText()) : std::u16string(),
                    selected ? profiles_[*selected].id : std::string());
    SetError(error);
    return error.empty();
  }
  std::vector<Desktop::PinnedCreateProfile> profiles_;
  Submit submit_;
  views::DialogDelegate delegate_;
  raw_ptr<views::Textfield> name_ = nullptr;
  raw_ptr<views::Combobox> profile_ = nullptr;
  raw_ptr<views::Label> status_ = nullptr;
  std::unique_ptr<views::Widget> widget_;
  base::WeakPtrFactory<SpaceActionDialog> weak_factory_{this};
};

SpaceActionDialog::SpaceActionDialog(
    views::Widget* parent,
    std::u16string title,
    std::u16string accept,
    std::u16string explanation,
    bool request_name,
    std::vector<Desktop::PinnedCreateProfile> profiles,
    Submit submit)
    : profiles_(std::move(profiles)), submit_(std::move(submit)) {
  delegate_.SetTitle(title);
  delegate_.SetModalType(ui::mojom::ModalType::kWindow);
  delegate_.SetButtonLabel(ui::mojom::DialogButton::kOk, accept);
  auto body = std::make_unique<views::View>();
  body->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(20), 12));
  body->SetPreferredSize(gfx::Size(380, 220));
  if (!explanation.empty()) {
    auto* label =
        body->AddChildView(std::make_unique<views::Label>(explanation));
    label->SetMultiLine(true);
    label->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  }
  if (request_name) {
    name_ = body->AddChildView(std::make_unique<views::Textfield>());
    name_->SetPlaceholderText(u"Name");
    name_->GetViewAccessibility().SetName(u"Name");
    delegate_.SetInitiallyFocusedView(name_);
  }
  if (!profiles_.empty()) {
    std::vector<ui::SimpleComboboxModel::Item> items;
    size_t selected = 0;
    for (size_t i = 0; i < profiles_.size(); ++i) {
      items.emplace_back(profiles_[i].title);
      if (profiles_[i].current)
        selected = i;
    }
    profile_ = body->AddChildView(std::make_unique<views::Combobox>(
        std::make_unique<ui::SimpleComboboxModel>(std::move(items))));
    profile_->SetTooltipTextAndAccessibleName(u"Profile");
    profile_->SetSelectedIndex(selected);
  }
  status_ = body->AddChildView(std::make_unique<views::Label>());
  status_->SetMultiLine(true);
  status_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  status_->GetViewAccessibility().SetRole(ax::mojom::Role::kStatus);
  delegate_.SetAcceptCallbackWithClose(
      base::BindRepeating(&SpaceActionDialog::Accept, base::Unretained(this)));
  delegate_.SetContentsView(std::move(body));
  auto params = views::DialogDelegate::GetDialogWidgetInitParams(
      &delegate_, parent->GetNativeWindow(), parent->GetNativeView(), {});
  params.ownership = views::Widget::InitParams::CLIENT_OWNS_WIDGET;
  widget_ = std::make_unique<views::Widget>();
  widget_->Init(std::move(params));
  widget_->AddObserver(this);
  widget_->Show();
}

void SpaceActionDialog::OnWidgetClosing(views::Widget*) {
  name_ = nullptr;
  profile_ = nullptr;
  status_ = nullptr;
  // Release the closed client-owned widget and its accessibility tree.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<SpaceActionDialog> dialog) {
                       if (dialog && dialog->widget_) {
                         dialog->widget_->RemoveObserver(dialog.get());
                         dialog->widget_.reset();
                       }
                     },
                     weak_factory_.GetWeakPtr()));
}

SpaceActionDialog::~SpaceActionDialog() {
  if (widget_)
    widget_->RemoveObserver(this);
  name_ = nullptr;
  profile_ = nullptr;
  status_ = nullptr;
}

}  // namespace aven
#endif
