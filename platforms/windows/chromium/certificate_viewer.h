#ifndef AVEN_WINDOWS_CHROMIUM_CERTIFICATE_VIEWER_H_
#define AVEN_WINDOWS_CHROMIUM_CERTIFICATE_VIEWER_H_

#include <cryptuiapi.h>

#include "base/functional/bind.h"
#include "base/task/single_thread_task_runner.h"
#include "crypto/scoped_capi_types.h"
#include "net/cert/x509_certificate.h"
#include "net/cert/x509_util_win.h"
#include "ui/shell_dialogs/base_shell_dialog_win.h"

namespace aven {

class CertificateViewer : public ui::BaseShellDialogImpl {
 public:
  CertificateViewer();
  ~CertificateViewer() override;

  static void Show(HWND owner,
                   scoped_refptr<net::X509Certificate> certificate,
                   base::OnceClosure closed) {
    auto viewer = std::make_unique<CertificateViewer>();
    if (!certificate || !IsWindow(owner) || !IsWindowEnabled(owner) ||
        GetAncestor(owner, GA_ROOT) != owner ||
        viewer->IsRunningDialogForOwner(owner)) {
      std::move(closed).Run();
      return;
    }
    viewer->run_ = viewer->BeginRun(owner);
    auto runner = viewer->run_->dialog_task_runner;
    runner->PostTaskAndReply(FROM_HERE,
                             base::BindOnce(&CertificateViewer::Inspect, owner,
                                            std::move(certificate)),
                             base::BindOnce(
                                 [](std::unique_ptr<CertificateViewer> viewer,
                                    base::OnceClosure closed) {
                                   viewer.reset();
                                   std::move(closed).Run();
                                 },
                                 std::move(viewer), std::move(closed)));
  }

 private:
  static void Inspect(HWND owner,
                      scoped_refptr<net::X509Certificate> certificate) {
    ::crypto::ScopedPCCERT_CONTEXT chain(
        net::x509_util::CreateCertContextWithChain(certificate.get()));
    if (!chain)
      return;
    CRYPTUI_VIEWCERTIFICATE_STRUCT info{};
    info.dwSize = sizeof(info);
    info.hwndParent = owner;
    info.dwFlags = CRYPTUI_DISABLE_EDITPROPERTIES | CRYPTUI_DISABLE_ADDTOSTORE;
    info.pCertContext = chain.get();
    HCERTSTORE store = chain->hCertStore;
    info.cStores = 1;
    info.rghStores = &store;
    BOOL changed = FALSE;
    CryptUIDlgViewCertificate(&info, &changed);
    DisableOwner(owner);
  }

  std::unique_ptr<RunState> run_;
};

inline CertificateViewer::CertificateViewer() = default;

inline CertificateViewer::~CertificateViewer() {
  if (run_)
    EndRun(std::move(run_));
}

}  // namespace aven

#endif
