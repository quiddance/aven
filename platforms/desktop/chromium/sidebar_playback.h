#ifndef AVEN_DESKTOP_CHROMIUM_SIDEBAR_PLAYBACK_H_
#define AVEN_DESKTOP_CHROMIUM_SIDEBAR_PLAYBACK_H_

#include <algorithm>
#include <map>
#include <optional>
#include <set>
#include <vector>

#include "content/browser/media/media_web_contents_observer.h"
#include "content/browser/web_contents/web_contents_impl.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/web_contents_observer.h"
#include "media/base/media_content_type.h"

namespace aven {

// One attempt per foreground departure. Dismissing a floating window while
// away cannot trigger a retry, and returning never closes a manual session.
enum class PictureTransition { kNone, kEnter, kExit };
inline PictureTransition PictureChange(bool was_away,
                                       bool away,
                                       bool floating,
                                       bool automatic,
                                       bool dismissed) {
  if (!away && automatic && floating)
    return PictureTransition::kExit;
  if (away && !was_away && !dismissed && !floating)
    return PictureTransition::kEnter;
  return PictureTransition::kNone;
}

using MediaAction = media_session::mojom::MediaSessionAction;
inline bool HasMediaAction(content::WebContents* page, MediaAction action) {
  auto* session = content::MediaSession::GetIfExists(page);
  if (!session)
    return false;
  const auto actions = session->GetMediaSessionActionsSync();
  return std::ranges::find(actions, action) != actions.end();
}

// Retain a started player's identity through pause and tab mute. An unrelated
// sound must never qualify the tab or change a paused track's playing state.
class SidebarPlayers {
  static auto* Observer(content::WebContents* page) {
    return static_cast<content::WebContentsImpl*>(page)
        ->media_web_contents_observer();
  }

 public:
  SidebarPlayers();
  ~SidebarPlayers();

  using Id = content::MediaPlayerId;
  using Info = content::WebContentsObserver::MediaPlayerInfo;
  using Reason = content::WebContentsObserver::MediaStoppedReason;
  enum class Kind { kNone, kAudio, kVideo };

  void Start(const Info& info, const Id& id) {
    auto* frame = content::RenderFrameHost::FromID(id.frame_routing_id);
    // A resumed autoplay video can coincide with an unrelated click.
    if (!known_.contains(id) && info.has_video && frame &&
        frame->HasTransientUserActivation())
      videos_.insert(id);
    playing_.insert(id);
    known_.insert_or_assign(id, info);
    Remember(id);
  }
  void Stop(const Id& id, Reason reason) {
    playing_.erase(id);
    if (reason == Reason::kReachedEndOfStream) {
      known_.erase(id);
      videos_.erase(id);
    }
  }
  void Metadata(const Info& info, const Id& id) {
    if (known_.contains(id))
      known_.insert_or_assign(id, info);
    Remember(id);
  }
  void Mute(const Id& id, bool muted) {
    if (muted)
      unmuted_.erase(id);
    else {
      unmuted_.insert(id);
      Remember(id);
    }
  }
  void Destroy(const Id& id) {
    Stop(id, Reason::kReachedEndOfStream);
    unmuted_.erase(id);
  }
  void FrameDeleted(content::GlobalRenderFrameHostId frame) {
    const auto matches = [&](const Id& id) {
      return id.frame_routing_id == frame;
    };
    std::erase_if(known_,
                  [&](const auto& item) { return matches(item.first); });
    std::erase_if(playing_, matches);
    std::erase_if(unmuted_, matches);
    std::erase_if(videos_, matches);
  }
  bool empty() const { return known_.empty(); }
  bool playing() const { return !playing_.empty(); }

  Kind MediaKind(content::WebContents* page, bool meeting) const {
    if (page->IsCrashed() || meeting)
      return Kind::kNone;
    if (Presented(page))
      return Kind::kVideo;
    bool audio = false;
    for (const auto& [id, info] : known_) {
      const auto kind = Classify(page, id, info);
      if (kind == Kind::kVideo)
        return kind;
      audio |= kind == Kind::kAudio;
    }
    return audio ? Kind::kAudio : Kind::kNone;
  }
  std::optional<bool> Playing(content::WebContents* page) const {
    if (Presented(page))
      return playing();
    std::optional<bool> result;
    for (const auto& [id, info] : known_) {
      if (Classify(page, id, info) == Kind::kNone)
        continue;
      if (playing_.contains(id))
        return true;
      result = false;
    }
    return result;
  }

  // Windows Page Actions also supports an explicit request for a single
  // silent video. The sidebar and automatic entry always require intent.
  enum class VideoScope { kPlayback, kExplicitPageAction };
  std::optional<Id> Video(content::WebContents* page,
                          VideoScope scope = VideoScope::kPlayback) const {
    auto* media = Observer(page);
    std::optional<Id> result;
    for (const auto& [id, info] : known_) {
      if (!info.has_video || !playing_.contains(id))
        continue;
      if (scope == VideoScope::kPlayback && !videos_.contains(id) &&
          !(page->HasActiveEffectivelyFullscreenVideo() &&
            media->GetFullscreenVideoMediaPlayerId() == id))
        continue;
      if (!Reachable(page, id))
        continue;
      if (result)
        return std::nullopt;
      result = id;
    }
    return result;
  }
  bool CanToggle(content::WebContents* page, bool playing) const {
    auto* session = content::MediaSession::GetIfExists(page);
    return !AudioPlayers(page).empty() ||
           (session && (session->GetMediaSessionInfoSync()->is_controllable ||
                        HasMediaAction(page, playing ? MediaAction::kPause
                                                     : MediaAction::kPlay)));
  }
  bool Toggle(content::WebContents* page, bool playing) const {
    auto* session = content::MediaSession::GetIfExists(page);
    if (session && session->GetMediaSessionInfoSync()->is_controllable) {
      if (playing)
        session->Suspend(content::MediaSession::SuspendType::kUI);
      else
        session->Resume(content::MediaSession::SuspendType::kUI);
      return true;
    }
    const auto command = playing ? MediaAction::kPause : MediaAction::kPlay;
    if (session && HasMediaAction(page, command)) {
      session->DidReceiveAction(command);
      return true;
    }
    // Muting the tab can remove its Media Session. Direct commands must
    // still be restricted to persistent audio, including during dismissal.
    bool sent = false;
    for (const auto& id : AudioPlayers(page)) {
      if (playing_.contains(id) != playing)
        continue;
      if (playing)
        Observer(page)->GetMediaPlayerRemote(id)->RequestPause(true);
      else
        Observer(page)->GetMediaPlayerRemote(id)->RequestPlay(true);
      sent = true;
    }
    return sent;
  }

 private:
  static bool Presented(content::WebContents* page) {
    return page->HasPictureInPictureVideo() ||
           page->HasActiveEffectivelyFullscreenVideo();
  }
  static bool Reachable(content::WebContents* page, const Id& id) {
    auto* frame = content::RenderFrameHost::FromID(id.frame_routing_id);
    return frame && frame->IsActive() &&
           Observer(page)->IsMediaPlayerRemoteAvailable(id);
  }
  void Remember(const Id& id) {
    const auto it = known_.find(id);
    if (it != known_.end() && it->second.has_video && it->second.has_audio &&
        playing_.contains(id) && unmuted_.contains(id))
      videos_.insert(id);
  }
  Kind Classify(content::WebContents* page,
                const Id& id,
                const Info& info) const {
    if (info.has_video)
      return videos_.contains(id) ? Kind::kVideo : Kind::kNone;
    return info.has_audio && Observer(page)->GetMediaPlayerContentType(id) ==
                                 media::MediaContentType::kPersistent
               ? Kind::kAudio
               : Kind::kNone;
  }
  std::vector<Id> AudioPlayers(content::WebContents* page) const {
    std::vector<Id> result;
    for (const auto& [id, info] : known_) {
      if (Classify(page, id, info) == Kind::kAudio && Reachable(page, id))
        result.push_back(id);
    }
    return result;
  }
  std::map<Id, Info> known_;
  std::set<Id> playing_, unmuted_, videos_;
};

inline SidebarPlayers::SidebarPlayers() = default;
inline SidebarPlayers::~SidebarPlayers() = default;

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_SIDEBAR_PLAYBACK_H_
