"""Exercise the shared PiP policy, Windows targets and live WinUI timer against host peers."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class PictureInPictureTests(unittest.TestCase):
    def test_meeting_link_identity_disposition_and_activation(self):
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        window = (WINDOWS / "chromium/window.cc").read_text()
        direct = desktop[desktop.index("content::WebContents* Desktop::OpenURLFromTab(") :]
        created = desktop[desktop.index("content::WebContents* Desktop::AddNewContents(") :]
        self.assertLess(created.index("AdoptRendererTab("), created.index("QuickViewLink("))
        self.assertIn("!picture && extension_open != &params", direct)
        self.assertIn("(picture ||", direct[: direct.index("OpenBackgroundLink(")])
        patch = (WINDOWS / "chromium/meeting_link.patch").read_text()
        self.assertIn("bool ShouldResumeRequestsForCreatedWindow() override;", patch)
        resume = patch[patch.index("+bool DocumentPipHost::ShouldResumeRequestsForCreatedWindow()") :]
        resume = resume[: resume.index("\n }")]
        navigation = window[window.index("  void RenderViewReady() override { FinishMeetingLinkFocus(); }") :]
        headers = {
            "navigation.h": navigation[: navigation.index("  void DocumentOnLoadCompletedInPrimaryMainFrame()")],
            "resume.h": "\n".join(line.removeprefix("+") for line in resume.splitlines()) + "\n}",
            "opener.h": desktop[
                desktop.index("content::WebContents* Desktop::MeetingLinkOpener(") : desktop.index(
                    "void Desktop::WebContentsCreated("
                )
            ],
            "direct.h": direct[direct.index("  const bool picture =") : direct.index("  if (extension_open ==")],
            "created.h": created[
                created.index("  if (source && source->GetPicture") : created.index(
                    "  if (source && !IsWorkspacePageAccessible"
                )
            ],
            "activation.h": window[
                window.index("  bool PrepareMeetingLinkHost()") : window.index("  bool PrepareRegularTabHost()")
            ],
        }
        fixture = Path(__file__).with_name("meeting_link_test.cc")
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.read_text(), headers)

    def test_session_identity_and_playback_updates(self):
        shared = (WINDOWS.parent / "desktop/chromium/picture_in_picture.h").read_text()
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        windows = (WINDOWS / "chromium/page_tools.h").read_text()
        panel = (WINDOWS / "WinUI/PageTools.h").read_text()
        window = (WINDOWS / "chromium/window.cc").read_text()
        playback = (WINDOWS / "chromium/playback_native.h").read_text()
        start = window.index("  content::PictureInPictureResult EnterPictureInPicture(")
        headers = {
            "request.h": windows[windows.index("struct VideoRequest {") : windows.index("class Players final")],
            "clear.h": desktop[
                desktop.index("  std::optional<uint32_t> ClearMediaFlags()") : desktop.index(
                    "#endif", desktop.index("  std::optional<uint32_t> ClearMediaFlags()")
                )
            ],
            "interaction.h": playback[
                playback.index("bool FreshPictureInteraction(") : playback.index("DocumentEntry AdmitDocumentPicture(")
            ],
            "playback.h": playback[
                playback.index("bool RequestPlaybackPicture(") : playback.index("bool CanActOnPlayback(")
            ],
            "admission.h": window[start : window.index("  void ExitPictureInPicture()", start)],
            "shared.h": "".join(line for line in shared.splitlines(True) if not line.startswith('#include "')),
            "target.h": windows[windows.index("struct PictureTarget {") : windows.index("}  // namespace aven::tools")],
            "timer.h": panel[panel.index("void BeginCounts()") : panel.index("void ClearTools()")],
        }
        links_settings_test.LinksSettingsTests.compile_run(self, Path(__file__).with_suffix(".cc").read_text(), headers)


if __name__ == "__main__":
    unittest.main()
