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
        playback = (ROOT / "platforms/desktop/chromium/sidebar_playback.h").read_text()
        playback = "".join(line for line in playback.splitlines(True) if not line.startswith('#include "'))
        methods = []
        for signature in (
            "AVMediaKind MediaKind() const",
            "std::optional<bool> SidebarMediaPlaying() const",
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
#include <string_view>
#include <vector>
namespace media { enum class MediaContentType { kPersistent, kTransient, kOneShot, kAmbient }; }
namespace media_session::mojom { enum class MediaSessionAction { kEnterPictureInPicture, kPause, kPlay }; }
namespace content {
using GlobalRenderFrameHostId = int;
struct WebContentsObserver {
  struct MediaPlayerInfo { bool has_video, has_audio; };
  enum class MediaStoppedReason { kUnspecified, kReachedEndOfStream };
};
struct MediaPlayerId {
  int frame_routing_id;
  int player_id;
  MediaPlayerId(int id, int player = 1) : frame_routing_id(id), player_id(player) {}
  auto operator<=>(const MediaPlayerId&) const = default;
};
struct RenderFrameHost {
  bool active = true, gesture = false, ad = false;
  bool IsAdFrame() const { return ad; }
  bool HasTransientUserActivation() const { return gesture; }
  bool IsActive() { return active; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frames[5];
    return &frames[id];
  }
};
struct WebContentsImpl;
struct MediaSession {
  static MediaSession* GetIfExists(WebContentsImpl*);
  enum class SuspendType { kUI };
  using Action = media_session::mojom::MediaSessionAction;
  std::vector<Action> actions;
  bool is_controllable = false;
  int resumed = 0, suspended = 0, handled = 0;
  auto GetMediaSessionActionsSync() const { return actions; }
  auto* GetMediaSessionInfoSync() { return this; }
  void Suspend(SuspendType) { ++suspended; }
  void Resume(SuspendType) { ++resumed; }
  void DidReceiveAction(Action) { ++handled; }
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
  int requests = 0, plays = 0, pauses = 0;
  void RequestPlay(bool) { ++plays; }
  void RequestPause(bool) { ++pauses; }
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
  bool crashed = false, audible = false, presented = false;
  std::string_view host = "example.test";
  auto& GetLastCommittedURL() { return *this; }
  bool DomainIs(std::string_view domain) const { return host == domain; }
  bool HasPictureInPictureVideo() { return presented; }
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
"""
            + playback
            + r"""
enum AVMediaKind { AVMediaKindNone, AVMediaKindAudio, AVMediaKindVideo };
using MediaStoppedReason = content::WebContentsObserver::MediaStoppedReason;
struct PageDelegate : content::WebContentsObserver {
  content::WebContentsImpl contents;
  bool meeting = false;
  int notifications = 0;
  aven::SidebarPlayers playback_;
  content::WebContentsImpl* web_contents() const { return const_cast<content::WebContentsImpl*>(&contents); }
  bool IsMeeting() const { return meeting; }
"""
            + "\n".join(methods)
            + r"""
};
int main() {
  using Type = media::MediaContentType;
  PageDelegate page;
  page.contents.audible = true;
  assert(page.MediaKind() == AVMediaKindNone); // Web Audio / audibility alone.
  page.playback_.Start({false,true},1);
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
  page.playback_.Start({false,true},2);
  page.contents.observer.types[2] = Type::kTransient;
  auto* source = page.web_contents();
  source->observer.remotes[1];
  source->observer.remotes[2];
  assert(page.playback_.CanToggle(source, false));
  assert(page.playback_.Toggle(source, false));
  assert(source->observer.remotes[1].plays == 1 && source->observer.remotes[2].plays == 0);
  auto* adFrame = content::RenderFrameHost::FromID(2);
  adFrame->ad = true;
  page.contents.observer.types[2] = Type::kPersistent;
  assert(page.SidebarMediaPlaying() == false);
  assert(!page.playback_.Toggle(source, true) && !source->observer.remotes[2].pauses);
  page.contents.observer.types[2] = Type::kTransient;
  adFrame->ad = false;
  assert(page.SidebarMediaPlaying() == false); // A sound cannot resume paused music controls.
  page.MediaStoppedPlaying({false,true},1,MediaStoppedReason::kReachedEndOfStream);
  assert(page.MediaKind() == AVMediaKindNone); // Only the incidental sound remains.
  page.playback_.Start({true,true},3);
  assert(page.MediaKind() == AVMediaKindNone); // Decorative video remains excluded.
  page.playback_.Mute(3, false);
  assert(page.MediaKind() == AVMediaKindVideo && page.SidebarMediaPlaying() == true);
  page.meeting = true;
  assert(page.MediaKind() == AVMediaKindNone);
  page.contents.presented = true;
  assert(page.MediaKind() == AVMediaKindNone); // Meeting PiP does not bypass exclusion.
  page.meeting = false;
  assert(page.MediaKind() == AVMediaKindVideo);
  page.contents.crashed = true;
  assert(page.MediaKind() == AVMediaKindNone);
  page.contents.crashed = false; page.contents.presented = false;
  page.MediaStoppedPlaying({true,true},3,MediaStoppedReason::kReachedEndOfStream);
  assert(page.MediaKind() == AVMediaKindNone);
  assert(page.notifications == 3);
  page.playback_.Destroy(3);

  auto& observer = page.contents.observer;
  auto& session = page.contents.session;
  session.registered = true;
  session.routed = content::RenderFrameHost::FromID(3);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Notification, even with a handler.
  page.playback_.Start({true,true},3);
  observer.remotes[3];
  assert(!page.EnterPlayingVideoPictureInPicture()); // Decorative autoplay.
  observer.fullscreen = 3;
  assert(!page.EnterPlayingVideoPictureInPicture()); // No volume report yet.
  page.playback_.Mute(3, true);
  assert(page.MediaKind() == AVMediaKindNone && !page.EnterPlayingVideoPictureInPicture());
  page.playback_.Metadata({true,false},3);
  page.playback_.Mute(3, false);
  assert(page.EnterPlayingVideoPictureInPicture() && session.requests == 1);
  observer.fullscreen.reset();
  assert(page.MediaKind() == AVMediaKindNone); // Silent autoplay left fullscreen.
  page.playback_.Metadata({true,true},3);
  assert(page.MediaKind() == AVMediaKindVideo);
  page.playback_.Mute(3, true);
  page.playback_.Metadata({true,true},3);
  source->presented = true;
  assert(page.MediaKind() == AVMediaKindNone && !page.SidebarMediaPlaying());
  assert(!page.EnterPlayingVideoPictureInPicture());
  source->presented = false;
  session.registered = false;
  assert(!page.EnterPlayingVideoPictureInPicture()); // No direct fallback either.
  content::RenderFrameHost::FromID(4)->gesture = true;
  page.playback_.Mute(4, true);
  page.playback_.Start({true,false},4); // A click cannot override mute.
  assert(page.MediaKind() == AVMediaKindNone);
  observer.remotes[4];
  assert(!page.EnterPlayingVideoPictureInPicture());
  observer.remotes.erase(4);
  page.playback_.Mute(4, false);
  assert(page.MediaKind() == AVMediaKindNone); // A click alone cannot qualify silent video.
  page.playback_.Metadata({true,true},4);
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
  page.playback_.Mute(3, false);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Ambiguous players.
  session.routed->ad = true;
  assert(page.playback_.Video(source) == 3); // Ignore the ad alongside real media.
  session.routed->ad = false;
  auto* other = content::RenderFrameHost::FromID(3);
  other->ad = true;
  observer.fullscreen = 3;
  assert(page.playback_.Video(source) == 4);
  page.playback_.Mute(4, true);
  assert(page.MediaKind() == AVMediaKindNone && !page.SidebarMediaPlaying());
  assert(!page.EnterPlayingVideoPictureInPicture());
  page.playback_.Mute(4, false);
  assert(page.MediaKind() == AVMediaKindVideo);
  observer.fullscreen.reset();
  other->ad = false;
  page.playback_.Destroy(3);
  assert(!page.playback_.CanToggle(source, true));
  session.actions = {aven::MediaAction::kPause};
  assert(page.playback_.CanToggle(source, true));
  assert(page.playback_.Toggle(source, true) && session.handled == 1);
  session.is_controllable = true;
  assert(page.playback_.Toggle(source, true) && session.suspended == 1);
  assert(page.playback_.Toggle(source, false) && session.resumed == 1);
  page.MediaStoppedPlaying({true,false},4,MediaStoppedReason::kUnspecified);
  assert(page.MediaKind() == AVMediaKindVideo);
  assert(!page.EnterPlayingVideoPictureInPicture()); // Notification + decoration over paused video.
  assert(!observer.remotes[3].requests && observer.remotes[4].requests == 2 && session.requests == 2);
  page.playback_.FrameDeleted(4);
  assert(page.MediaKind() == AVMediaKindNone);
  page.playback_.Start({true,true},4);
  assert(page.MediaKind() == AVMediaKindNone); // Frame reuse has no unmute report.
  page.playback_.Destroy(4);
  source->host = "x.com";
  frame->gesture = false;
  page.playback_.Mute(4, false);
  page.playback_.Start({true,true},4); // Unprompted inline autoplay with remembered volume.
  assert(page.MediaKind() == AVMediaKindNone && !page.playback_.Video(source));
  page.playback_.Mute(4, true);
  frame->gesture = true;
  page.playback_.Mute(4, false);
  assert(page.MediaKind() == AVMediaKindVideo && page.playback_.Video(source) == 4);
  frame->gesture = false;
  page.playback_.Mute(4, true);
  page.playback_.Mute(4, false);
  assert(page.MediaKind() == AVMediaKindNone && !page.playback_.Video(source));
  page.playback_.Destroy(4);
  frame->gesture = true;
  page.playback_.Mute(4, false);
  page.playback_.Start({true,true},4);
  assert(page.MediaKind() == AVMediaKindVideo && page.playback_.Video(source) == 4);
  const content::MediaPlayerId adjacent(4, 2);
  observer.remotes[adjacent];
  page.playback_.Mute(adjacent, true);
  page.playback_.Start({true,true},adjacent); // Muted autoplay coincides with the click.
  frame->gesture = false;
  page.playback_.Mute(adjacent, false); // No interaction with this player.
  assert(page.playback_.Video(source) == 4);
  frame->ad = true;
  assert(page.MediaKind() == AVMediaKindNone && !page.playback_.Video(source));
  using aven::PictureChange;
  using Action = aven::PictureTransition;
  assert(PictureChange(false, true, false, false, false) == Action::kEnter);
  assert(PictureChange(true, true, false, false, false) == Action::kNone);
  assert(PictureChange(false, true, false, false, true) == Action::kNone);
  assert(PictureChange(true, false, true, false, false) == Action::kNone);
  assert(PictureChange(true, false, true, true, false) == Action::kExit);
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
