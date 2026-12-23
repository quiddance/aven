import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "platforms/macos/chromium/embedder/aven_engine.mm"


@unittest.skipUnless(shutil.which("c++"), "Requires a C++ compiler")
class SidebarMediaTests(unittest.TestCase):
    # shortcut: native duration/type is not content recognition; revisit with a failing service and better native signal.
    def test_actual_player_classification_and_lifecycle(self):
        source = SOURCE.read_text()
        shared = (ROOT / "platforms/desktop/chromium/picture_in_picture.h").read_text()
        routing = shared[
            shared.index("inline content::MediaSessionImpl* PictureHandler") : shared.index("using MeetingPeers")
        ]
        methods = []
        for signature in (
            "AVMediaKind MediaKind() const",
            "std::optional<bool> SidebarMediaPlaying() const",
            "AVMediaKind SidebarPlayerKind(",
            "bool EnterPlayingVideoPictureInPicture()",
            "void MediaStoppedPlaying(",
        ):
            match = re.search(r"^  " + re.escape(signature) + r".*?^  \}", source, re.MULTILINE | re.DOTALL)
            self.assertIsNotNone(match)
            methods.append(match.group().replace(" override", "").replace("[page_ notifyChange];", "++notifications;"))
        program = (
            r"""
#include <cassert>
#include <compare>
#include <map>
#include <optional>
#include <set>
namespace media { enum class MediaContentType { kPersistent, kTransient, kOneShot, kAmbient }; }
namespace media_session::mojom { enum class MediaSessionAction { kEnterPictureInPicture }; }
namespace content {
struct MediaPlayerId {
  int frame_routing_id;
  MediaPlayerId(int id) : frame_routing_id(id) {}
  auto operator<=>(const MediaPlayerId&) const = default;
};
struct RenderFrameHost {
  bool active = true;
  bool IsActive() { return active; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frames[5];
    return &frames[id];
  }
};
struct WebContentsImpl;
struct MediaSession {
  static MediaSession* GetIfExists(WebContentsImpl*);
};
struct MediaSessionImpl : MediaSession {
  bool registered = false;
  int requests = 0;
  RenderFrameHost* routed = nullptr;
  bool ShouldRouteAction(media_session::mojom::MediaSessionAction) { return registered; }
  RenderFrameHost* GetRoutedFrame() { return routed; }
  void EnterPictureInPicture() { ++requests; }
};
struct Remote {
  int requests = 0;
  void RequestEnterPictureInPicture(std::nullopt_t) { ++requests; }
};
struct MediaObserver {
  std::map<MediaPlayerId, Remote> remotes;
  std::optional<MediaPlayerId> fullscreen;
  auto GetFullscreenVideoMediaPlayerId() { return fullscreen; }
  bool IsMediaPlayerRemoteAvailable(MediaPlayerId id) { return remotes.contains(id); }
  Remote* GetMediaPlayerRemote(MediaPlayerId id) { return &remotes.at(id); }
  std::map<int, media::MediaContentType> types;
  std::optional<media::MediaContentType> GetMediaPlayerContentType(MediaPlayerId id) {
    auto it = types.find(id.frame_routing_id);
    return it == types.end() ? std::nullopt : std::optional(it->second);
  }
};
struct WebContentsImpl {
  bool crashed = false, audible = false;
  MediaObserver observer;
  MediaSessionImpl session;
  bool HasActiveEffectivelyFullscreenVideo() { return observer.fullscreen.has_value(); }
  bool IsCrashed() { return crashed; }
  bool IsCurrentlyAudible() { return audible; }
  MediaObserver* media_web_contents_observer() { return &observer; }
};
MediaSession* MediaSession::GetIfExists(WebContentsImpl* contents) { return &contents->session; }
}
namespace content { using WebContents = WebContentsImpl; }
namespace aven {
"""
            + routing
            + r"""
}
enum AVMediaKind { AVMediaKindNone, AVMediaKindAudio, AVMediaKindVideo };
struct MediaPlayerInfo { bool has_video, has_audio; };
enum class MediaStoppedReason { kUnspecified, kReachedEndOfStream };
struct PageDelegate {
  content::WebContentsImpl contents;
  bool meeting = false, presented = false;
  int notifications = 0;
  std::map<content::MediaPlayerId, MediaPlayerInfo> media_players_;
  std::set<content::MediaPlayerId> players_, sidebar_videos_;
  content::WebContentsImpl* web_contents() const { return const_cast<content::WebContentsImpl*>(&contents); }
  bool IsMeeting() const { return meeting; }
  bool HasPresentedVideo() const { return presented; }
  bool HasPlayingMedia() const { return !players_.empty(); }
"""
            + "\n".join(methods)
            + r"""
};
int main() {
  using Type = media::MediaContentType;
  PageDelegate page;
  page.contents.audible = true;
  assert(page.MediaKind() == AVMediaKindNone); // Web Audio / audibility alone.
  page.media_players_[1] = {false, true}; page.players_.insert(1);
  assert(page.MediaKind() == AVMediaKindNone); // Metadata has not arrived.
  for (Type type : {Type::kTransient, Type::kOneShot, Type::kAmbient}) {
    page.contents.observer.types[1] = type;
    assert(page.MediaKind() == AVMediaKindNone);
    assert(!page.SidebarMediaPlaying().has_value());
  }
  page.contents.observer.types[1] = Type::kPersistent;
  assert(page.MediaKind() == AVMediaKindAudio && page.SidebarMediaPlaying() == true);
  page.contents.audible = false; // Tab mute does not remove its native player/type.
  assert(page.MediaKind() == AVMediaKindAudio);
  page.MediaStoppedPlaying({false,true},1,MediaStoppedReason::kUnspecified);
  assert(page.MediaKind() == AVMediaKindAudio && page.SidebarMediaPlaying() == false);
  page.media_players_[2] = {false,true}; page.players_.insert(2);
  page.contents.observer.types[2] = Type::kTransient;
  assert(page.SidebarMediaPlaying() == false); // A sound cannot resume paused music controls.
  page.MediaStoppedPlaying({false,true},1,MediaStoppedReason::kReachedEndOfStream);
  assert(page.MediaKind() == AVMediaKindNone); // Only the incidental sound remains.
  page.media_players_[3] = {true,true}; page.players_.insert(3);
  assert(page.MediaKind() == AVMediaKindNone); // Decorative video remains excluded.
  page.sidebar_videos_.insert(3);
  assert(page.MediaKind() == AVMediaKindVideo && page.SidebarMediaPlaying() == true);
  page.meeting = true;
  assert(page.MediaKind() == AVMediaKindNone);
  page.presented = true;
  assert(page.MediaKind() == AVMediaKindNone); // Meeting PiP does not bypass exclusion.
  page.meeting = false;
  assert(page.MediaKind() == AVMediaKindVideo);
  page.contents.crashed = true;
  assert(page.MediaKind() == AVMediaKindNone);
  page.contents.crashed = false; page.presented = false;
  page.MediaStoppedPlaying({true,true},3,MediaStoppedReason::kReachedEndOfStream);
  assert(page.MediaKind() == AVMediaKindNone && !page.sidebar_videos_.contains(3));
  assert(page.notifications == 3);

  auto& observer = page.contents.observer;
  auto& session = page.contents.session;
  session.registered = true;
  session.routed = content::RenderFrameHost::FromID(3);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Notification, even with a handler.
  page.media_players_[3] = {true, true}; page.players_.insert(3);
  observer.remotes[3];
  assert(!page.EnterPlayingVideoPictureInPicture()); // Decorative autoplay.
  observer.fullscreen = 3;
  assert(page.EnterPlayingVideoPictureInPicture() && session.requests == 1);
  observer.fullscreen.reset();
  session.registered = false;
  assert(!page.EnterPlayingVideoPictureInPicture()); // No direct fallback either.
  page.media_players_[4] = {true, false}; page.players_.insert(4);
  page.sidebar_videos_.insert(4); // Deliberately played muted video.
  assert(!page.EnterPlayingVideoPictureInPicture()); // No remote yet.
  observer.remotes[4];
  auto* frame = content::RenderFrameHost::FromID(4);
  frame->active = false;
  assert(!page.EnterPlayingVideoPictureInPicture());
  frame->active = true;
  assert(page.EnterPlayingVideoPictureInPicture() && observer.remotes[4].requests == 1);
  session.registered = true; // Handler belongs to the decorative frame.
  assert(page.EnterPlayingVideoPictureInPicture() && observer.remotes[4].requests == 2);
  session.routed = frame;
  assert(page.EnterPlayingVideoPictureInPicture() && session.requests == 2);
  page.sidebar_videos_.insert(3);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Ambiguous players.
  page.sidebar_videos_.erase(3);
  page.MediaStoppedPlaying({true,false},4,MediaStoppedReason::kUnspecified);
  assert(page.MediaKind() == AVMediaKindVideo);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Notification + decoration over paused video.
  assert(!observer.remotes[3].requests && observer.remotes[4].requests == 2 && session.requests == 2);
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "sidebar-media-test"
            compile_result = subprocess.run(
                ["c++", "-std=c++20", "-Wall", "-Wextra", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                timeout=60,
            )
            self.assertEqual(compile_result.returncode, 0, compile_result.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
