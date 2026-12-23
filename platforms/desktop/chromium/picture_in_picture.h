#ifndef AVEN_DESKTOP_CHROMIUM_PICTURE_IN_PICTURE_H_
#define AVEN_DESKTOP_CHROMIUM_PICTURE_IN_PICTURE_H_

#include <algorithm>
#include <cstdint>
#include <optional>
#include <set>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/media/webrtc/media_stream_capture_indicator.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "content/browser/media/media_web_contents_observer.h"
#include "content/browser/media/session/media_session_impl.h"
#include "content/browser/web_contents/web_contents_impl.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"

namespace aven {

// A synthetic Chromium action does not imply that a meeting has a handler.
inline content::MediaSessionImpl* PictureHandler(content::WebContents* page) {
  auto* session = static_cast<content::MediaSessionImpl*>(
      content::MediaSession::GetIfExists(page));
  constexpr auto action =
      media_session::mojom::MediaSessionAction::kEnterPictureInPicture;
  return session && session->ShouldRouteAction(action) ? session : nullptr;
}

// Chromium's default Media Session action can select a different player.
inline bool EnterPlayingVideo(content::WebContents* page,
                              const content::MediaPlayerId& video) {
  auto* frame = content::RenderFrameHost::FromID(video.frame_routing_id);
  auto* media = static_cast<content::WebContentsImpl*>(page)
                    ->media_web_contents_observer();
  if (!frame || !frame->IsActive() ||
      !media->IsMediaPlayerRemoteAvailable(video))
    return false;
  if (auto* handler = PictureHandler(page);
      handler && handler->GetRoutedFrame() == frame) {
    handler->EnterPictureInPicture();
  } else {
    media->GetMediaPlayerRemote(video)->RequestEnterPictureInPicture(
        std::nullopt);
  }
  return true;
}

using MeetingPeers = std::set<std::pair<content::GlobalRenderFrameHostId, int>>;

inline void UpdateMeetingPeer(MeetingPeers& peers,
                              content::GlobalRenderFrameHostId frame,
                              int id,
                              const std::string& type,
                              const std::string& value) {
  if (type == "close") {
    peers.erase({frame, id});
    return;
  }
  if (type != "onconnectionstatechange" && type != "connectionstatechange")
    return;
  if (value == "connected" || value == R"("connected")")
    peers.insert({frame, id});
  else if (value == "closed" || value == "failed" || value == R"("failed")" ||
           value == R"("closed")")
    peers.erase({frame, id});
}

inline bool HasActiveMedia(content::WebContents* page, bool playing) {
  if (playing)
    return true;
  auto indicator = MediaCaptureDevicesDispatcher::GetInstance()
                       ->GetMediaStreamCaptureIndicator();
  return indicator->IsCapturingUserMedia(page) ||
         indicator->IsCapturingDisplay(page) ||
         indicator->IsCapturingWindow(page) || indicator->IsCapturingTab(page);
}

inline bool IsMediaMeeting(content::WebContents* page,
                           bool playing,
                           const MeetingPeers& peers) {
  if (!HasActiveMedia(page, playing))
    return false;
  if (!peers.empty())
    return true;
  auto* session = content::MediaSession::GetIfExists(page);
  if (!session)
    return false;
  const auto actions = session->GetMediaSessionActionsSync();
  return std::ranges::find(actions,
                           media_session::mojom::MediaSessionAction::kHangUp) !=
         actions.end();
}

// The manager owns one global PiP. Chromium may reuse both controller and
// window for a different video on the same page. All calls run on the UI
// thread.
// Both regular and private delegates reside in one embedder translation unit.
static uint64_t video_picture_generation = 0;
inline content::PictureInPictureResult EnterVideoPicture(
    content::WebContents* page) {
  const auto result =
      PictureInPictureWindowManager::GetInstance()->EnterVideoPictureInPicture(
          page);
  // Closing the previous session can call the delegate during entry.
  if (result == content::PictureInPictureResult::kSuccess)
    ++video_picture_generation;
  return result;
}

class PictureSession {
 public:
  explicit PictureSession(content::WebContents* opener);
  PictureSession(const PictureSession&);
  PictureSession(PictureSession&&);
  PictureSession& operator=(const PictureSession&);
  PictureSession& operator=(PictureSession&&);
  ~PictureSession();

  bool Current(content::WebContents* page) const {
    auto* manager = PictureInPictureWindowManager::GetInstance();
    if (!page || opener_.get() != page || manager->GetWebContents() != page ||
        !document_.AsRenderFrameHostIfValid() ||
        document_.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
        generation_ != video_picture_generation)
      return false;
    // A closing document may have already cleared its child. An expired
    // originally-present child must never match a subsequent video session.
    auto* current = manager->GetChildWebContents();
    return child_ ? current && current == child_->get() : !current;
  }

  bool Exit() const {
    return Current(opener_.get()) &&
           PictureInPictureWindowManager::GetInstance()->ExitPictureInPicture();
  }

 private:
  base::WeakPtr<content::WebContents> opener_;
  content::WeakDocumentPtr document_;
  std::optional<base::WeakPtr<content::WebContents>> child_;
  uint64_t generation_ = video_picture_generation;
};

inline PictureSession::PictureSession(content::WebContents* opener)
    : opener_(opener->GetWeakPtr()),
      document_(opener->GetPrimaryMainFrame()->GetWeakDocumentPtr()) {
  if (auto* child =
          PictureInPictureWindowManager::GetInstance()->GetChildWebContents())
    child_ = child->GetWeakPtr();
}

inline PictureSession::PictureSession(const PictureSession&) = default;
inline PictureSession::PictureSession(PictureSession&&) = default;
inline PictureSession& PictureSession::operator=(const PictureSession&) =
    default;
inline PictureSession& PictureSession::operator=(PictureSession&&) = default;
inline PictureSession::~PictureSession() = default;

inline void DeferPictureExit(content::WebContents* opener) {
  if (!opener ||
      opener !=
          PictureInPictureWindowManager::GetInstance()->GetWebContents() ||
      !opener->GetPrimaryMainFrame())
    return;
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce([](PictureSession session) { session.Exit(); },
                                PictureSession(opener)));
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_PICTURE_IN_PICTURE_H_
