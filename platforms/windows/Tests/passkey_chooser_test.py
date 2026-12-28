"""Exercise Windows chooser ownership on the host with synthetic UI objects."""

import unittest
from pathlib import Path

import links_settings_test as peers

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = WINDOWS / "chromium"


class ChooserOwnerTests(unittest.TestCase):
    def test_dialog_ownership(self):
        window = (NATIVE / "window.cc").read_text()
        owner = window[
            window.index("struct WindowsPasskeyChooser::Binding") : window.index("PinnedFileInput::PinnedFileInput")
        ]
        parent = peers.method(window, "  views::Widget* PasskeyParent(")
        layout = peers.method(window, "  bool ApplyLayout(")
        retain = layout[layout.index("    if (passkey_chooser_)") : layout.index("    const auto owns =")]
        winui = (WINDOWS / "WinUI/window.cpp").read_text()
        shortcut = peers.method((WINDOWS / "WinUI/AvenView.h").read_text(), "  bool CanBrowserShortcut(")
        shortcut_gate = shortcut[
            shortcut.index("    if (!browser_shortcut_routing_") : shortcut.index("    if (developer_capture_)")
        ]
        header = (NATIVE / "passkey_chooser.h").read_text()
        peers.LinksSettingsTests.compile_run(
            self,
            Path(__file__).with_suffix(".cc").read_text(),
            {
                "passkey_chooser.h": "".join(
                    line for line in header.splitlines(True) if not line.startswith("#include")
                ),
                "owner.inc": owner,
                "parent.inc": parent,
                "retain.inc": peers.method(window, "  bool RetainPasskeyViewport("),
                "refresh.inc": retain,
                "presentation.inc": peers.method(winui, "  bool CanPresentRegularPages("),
                "shortcut.inc": shortcut_gate,
                "input.inc": peers.method(winui, "  bool CanTraversePinnedTabFocus("),
            },
        )

    def test_windows_overlay_owns_only_dialog_steps(self):
        build = (WINDOWS.parent / "desktop/build.py").read_text()
        self.assertIn('apply_patch_series(chromium, [client / "chromium/passkey_chooser.patch"])', build)
        patch = (NATIVE / "passkey_chooser.patch").read_text()
        for hook in (
            "WindowsPasskeyChooser::Capture(render_frame_host)",
            "if (!manager && !model->aven_chooser)",
            "CurrentStep(model_->generation)",
            "std::move(widget_)",
            "request->generation == generation",
            "request->OnCancelRequest()",
            "view_->SetModalType(ui::mojom::ModalType::kWindow)",
            "parent->GetNativeView()",
            "chooser->Attach(widget_.get())",
            "ShowWebModalDialogViewsOwned(",
            "AddSecurityDialog(",
            "GetWidget()->CenterWindow(",
            "AuthenticatorRequestDialogModel::Step::kPasskeyAutofill",
        ):
            self.assertIn(hook, patch)
        self.assertNotIn("view_controller_.reset()", patch)
        self.assertLess(patch.index("chooser->Begin("), patch.index("CreateDialogWidget("))
        window = (NATIVE / "window.cc").read_text()
        configure = peers.method(window, "  void ConfigureCredentialPage(")
        self.assertLess(configure.index("IsOffTheRecord()"), configure.index("WindowsPasskeyChooser::Configure("))
        self.assertIn("passkey_chooser_->Invalidate()", peers.method(window, "  void RetirePresentation()"))
        self.assertIn("passkey_chooser_->CheckOwner()", window)


if __name__ == "__main__":
    unittest.main()
