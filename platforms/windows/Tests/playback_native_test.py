"""Exercise Windows sidebar publication, source admission and actions without a UI or a browser profile."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class PlaybackTests(unittest.TestCase):
    def test_documents_transports_and_automatic_exit(self):
        native = (WINDOWS / "chromium/playback_native.h").read_text()
        tools = (WINDOWS / "chromium/page_tools.h").read_text()
        bridge = (WINDOWS / "chromium/page_actions_bridge.h").read_text()
        shared = (WINDOWS.parent / "desktop/chromium/sidebar_playback.h").read_text()
        picture = (WINDOWS.parent / "desktop/chromium/picture_in_picture.h").read_text()
        headers = {
            "ack.h": picture[
                picture.index("inline constexpr auto kMeetingVisibilityTimeout") : picture.index(
                    "inline void UpdateMeetingPeer"
                )
            ],
            "visit.h": tools[tools.index("struct MeetingVisit {") : tools.index("// The Aura view")],
            "visibility.h": tools[tools.index("// The Aura view") : tools.index("// Track players from page creation")],
            "request.h": tools[tools.index("struct VideoRequest {") : tools.index("class Players final")],
            "navigation.h": tools[
                tools.index("inline void Players::DidStartNavigation(") : tools.index(
                    "inline void Players::MediaStartedPlaying("
                )
            ],
            "display.h": bridge[bridge.index("enum class PlaybackCommand") : bridge.index("// Optional reader")],
            "departure.h": shared[shared.index("enum class PictureTransition") : shared.index("using MediaAction")],
            "native.h": (
                native[: native.index("void QueuePlayback()")]
                + native[native.index("void RememberPlayback(") : native.index("bool RequestPlaybackPicture(")]
                + native[native.index("bool CanActOnPlayback(") :]
            ),
        }
        links_settings_test.LinksSettingsTests.compile_run(self, Path(__file__).with_suffix(".cc").read_text(), headers)


if __name__ == "__main__":
    unittest.main()
