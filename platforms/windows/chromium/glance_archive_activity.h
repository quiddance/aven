#ifndef AVEN_WINDOWS_GLANCE_ARCHIVE_ACTIVITY_H_
#define AVEN_WINDOWS_GLANCE_ARCHIVE_ACTIVITY_H_
#include <algorithm>
#include <set>
#include <string>
#include <utility>
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/peer_connection_tracker_host_observer.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
namespace aven {
// Observe from creation, like the ordinary-tab house observer. An adopted or
// already-navigated page has unknown prior media state and is kept open.
class GlanceArchiveActivity final
    : public content::WebContentsObserver,
      public content::PeerConnectionTrackerHostObserver {
 public:
  explicit GlanceArchiveActivity(content::WebContents* page);
  ~GlanceArchiveActivity() override;
  bool Quiet() const;

 private:
  void MediaStartedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& id) override;
  void MediaStoppedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& id,
                           MediaStoppedReason) override;
  void MediaDestroyed(const content::MediaPlayerId& id) override;
  void OnPeerConnectionUpdated(content::GlobalRenderFrameHostId frame,
                               int id,
                               const std::string& type,
                               const std::string& value) override;
  void OnPeerConnectionRemoved(content::GlobalRenderFrameHostId frame,
                               int id) override;
  void OnFrameIsCapturingMediaStreamChanged(content::RenderFrameHost* frame,
                                            bool capturing) override;
  void RenderFrameDeleted(content::RenderFrameHost* frame) override;
  bool known_ = false;
  std::set<content::MediaPlayerId> playing_;
  std::set<std::pair<content::GlobalRenderFrameHostId, int>> connections_;
  std::set<content::GlobalRenderFrameHostId> captures_;
};
}  // namespace aven
#endif
