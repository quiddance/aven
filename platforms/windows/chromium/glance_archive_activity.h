#ifndef AVEN_WINDOWS_GLANCE_ARCHIVE_ACTIVITY_H_
#define AVEN_WINDOWS_GLANCE_ARCHIVE_ACTIVITY_H_
#include <algorithm>
#include <set>
#include <string>
#include <utility>
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
namespace aven {
// Observe from creation, like the ordinary-tab house observer. An adopted or
// already-navigated page has unknown prior media state and is kept open.
class GlanceArchiveActivity final : public content::WebContentsObserver {
 public:
  explicit GlanceArchiveActivity(content::WebContents* page)
      : content::WebContentsObserver(page),
        known_(page && page->GetController().GetEntryCount() == 0) {}
  bool Quiet() const {
    auto* page = web_contents();
    return known_ && page && !page->IsBeingDestroyed() &&
           !page->IsCurrentlyAudible() && !page->IsBeingCaptured() &&
           !page->HasPictureInPictureVideo() &&
           !page->HasPictureInPictureDocument() && playing_.empty() &&
           connections_.empty() && captures_.empty() &&
           !page->NeedToFireBeforeUnloadOrUnloadEvents();
  }

 private:
  void MediaStartedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& id) override {
    playing_.insert(id);
  }
  void MediaStoppedPlaying(const MediaPlayerInfo&,
                           const content::MediaPlayerId& id,
                           MediaStoppedReason) override {
    playing_.erase(id);
  }
  void MediaDestroyed(const content::MediaPlayerId& id) override {
    playing_.erase(id);
  }
  void OnPeerConnectionUpdated(content::GlobalRenderFrameHostId frame,
                               int id,
                               const std::string& type,
                               const std::string& value) override {
    auto* host = content::RenderFrameHost::FromID(frame);
    if (!host ||
        content::WebContents::FromRenderFrameHost(host) != web_contents())
      return;
    if (type == "onconnectionstatechange" || type == "connectionstatechange") {
      if (value == "connected" || value == "\"connected\"")
        connections_.insert({frame, id});
      else if (value == "closed" || value == "failed" ||
               value == "\"closed\"" || value == "\"failed\"")
        connections_.erase({frame, id});
    } else if (type == "close")
      connections_.erase({frame, id});
  }
  void OnPeerConnectionRemoved(content::GlobalRenderFrameHostId frame,
                               int id) override {
    connections_.erase({frame, id});
  }
  void OnFrameIsCapturingMediaStreamChanged(content::RenderFrameHost* frame,
                                            bool capturing) override {
    if (capturing)
      captures_.insert(frame->GetGlobalId());
    else
      captures_.erase(frame->GetGlobalId());
  }
  void RenderFrameDeleted(content::RenderFrameHost* frame) override {
    std::erase_if(connections_, [frame](const auto& value) {
      return value.first == frame->GetGlobalId();
    });
    std::erase_if(playing_, [frame](const auto& value) {
      return value.frame_routing_id == frame->GetGlobalId();
    });
    captures_.erase(frame->GetGlobalId());
  }
  bool known_ = false;
  std::set<content::MediaPlayerId> playing_;
  std::set<std::pair<content::GlobalRenderFrameHostId, int>> connections_;
  std::set<content::GlobalRenderFrameHostId> captures_;
};
}  // namespace aven
#endif
