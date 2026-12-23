"""Exercise the shared PiP policy, Windows targets and live WinUI timer against host peers."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class PictureInPictureTests(unittest.TestCase):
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
