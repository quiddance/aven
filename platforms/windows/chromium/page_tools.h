#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_TOOLS_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_TOOLS_H_

#include <set>
#include "aven_desktop/content_blocking.h"
#include "aven_desktop/extension_routes.h"
#include "aven_desktop/page_actions_bridge.h"
#include "aven_desktop/page_favicon.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/extensions/tab_helper.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/printing/print_view_manager.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/views/extensions/extension_view_views.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/browser/media/media_web_contents_observer.h"
#include "content/browser/web_contents/web_contents_impl.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/peer_connection_tracker_host_observer.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_user_data.h"
#include "content/public/common/url_utils.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/manifest_handlers/incognito_info.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "ui/views/bubble/bubble_dialog_delegate_view.h"

namespace aven::tools {
struct Choice {
  std::wstring key, title, detail;
  bool selected = false, enabled = true;
  std::vector<uint8_t> icon;
  PageToolChoice View() const {
    return {key.c_str(), title.c_str(), detail.c_str(), selected,
            enabled,     icon.data(),   icon.size()};
  }
};

struct Snapshot {
  PageToolState state{};
  std::wstring host, profile, css, status;
  std::vector<Choice> cleanup, extensions;
  std::vector<uint8_t> favicon;
  void Visit(void* sink, PageToolVisitor visit) {
    std::vector<PageToolChoice> options, items;
    for (auto& c : cleanup)
      options.push_back(c.View());
    for (auto& c : extensions)
      items.push_back(c.View());
    state.cleanup = options.data();
    state.cleanup_count = options.size();
    state.extensions = items.data();
    state.extension_count = items.size();
    state.host = host.c_str();
    state.profile = profile.c_str();
    state.css = css.c_str();
    state.status = status.c_str();
    state.favicon = favicon.data();
    state.favicon_size = favicon.size();
    visit(sink, &state);
  }
};

inline bool Eligible(const extensions::Extension& ext,
                     content::BrowserContext* profile) {
  return ext.is_extension() &&
         !extensions::Manifest::IsComponentLocation(ext.location()) &&
         (!profile->IsOffTheRecord() ||
          extensions::util::IsIncognitoEnabled(ext.id(), profile));
}

inline std::string Actions(content::WebContents* page, Snapshot& result) {
  auto* context = page->GetBrowserContext();
  auto* registry = extensions::ExtensionRegistry::Get(context);
  if (!registry)
    return {};
  std::string available;
  for (const auto& ext : registry->enabled_extensions()) {
    if (!Eligible(*ext, context))
      continue;
    auto* action =
        extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
            *ext);
    if (!action)
      continue;
    if (!extensions::TabHelper::FromWebContents(page)) {
      sessions::SessionTabHelper::CreateForWebContents(
          page,
          base::BindRepeating(
              [](content::WebContents*) -> sessions::SessionTabHelperDelegate* {
                return nullptr;
              }));
      extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(
          page);
      extensions::TabHelper::CreateForWebContents(page);
    }
    const int tab = sessions::SessionTabHelper::IdForTab(page).id();
    auto image = action->GetExplicitlySetIcon(tab);
    if (image.IsEmpty())
      image = action->GetDefaultIconImage();
    if (!available.empty())
      available += ',';
    available += ext->id();
    result.extensions.push_back(
        {base::UTF8ToWide(ext->id()), base::UTF8ToWide(ext->name()),
         base::UTF8ToWide(action->GetDisplayBadgeText(tab)), false,
         action->GetIsVisible(tab), PageFavicon::Encode(image)});
  }
  return available;
}

class PopupDelegate final : public extensions::ExtensionViewHost::Delegate {
 public:
  ~PopupDelegate() override;
  explicit PopupDelegate(content::WebContents* page);
  content::WebContents* OpenURL(
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)> callback) override;
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents*,
      const input::NativeWebKeyboardEvent&) override;
  std::unique_ptr<content::EyeDropper> OpenEyeDropper(
      content::RenderFrameHost*,
      content::EyeDropperListener*) override;
  extensions::WindowController* GetExtensionWindowController() override;

 private:
  base::WeakPtr<content::WebContents> page_;
};

inline PopupDelegate::~PopupDelegate() = default;
inline PopupDelegate::PopupDelegate(content::WebContents* page)
    : page_(page->GetWeakPtr()) {}
inline content::WebContents* PopupDelegate::OpenURL(
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  if (!page_ || !page_->GetDelegate() || !params.url.SchemeIsHTTPOrHTTPS())
    return nullptr;
  return page_->GetDelegate()->OpenURLFromTab(page_.get(), params,
                                              std::move(callback));
}
inline content::KeyboardEventProcessingResult
PopupDelegate::PreHandleKeyboardEvent(content::WebContents*,
                                      const input::NativeWebKeyboardEvent&) {
  return content::KeyboardEventProcessingResult::NOT_HANDLED;
}
inline std::unique_ptr<content::EyeDropper> PopupDelegate::OpenEyeDropper(
    content::RenderFrameHost*,
    content::EyeDropperListener*) {
  return nullptr;
}
inline extensions::WindowController*
PopupDelegate::GetExtensionWindowController() {
  return nullptr;
}
// Own the extension renderer independently of the WinUI panel. Never load an
// extension's popup URL as an ordinary browser tab.
class ExtensionPanel final : public content::WebContentsObserver,
                             public ExtensionViewViews::Container {
 public:
  ExtensionPanel();
  ~ExtensionPanel() override;
  gfx::Size GetMinBounds() override;
  gfx::Size GetMaxBounds() override;
  void PrimaryPageChanged(content::Page&) override;
  void WebContentsDestroyed() override;
  void OnVisibilityChanged(content::Visibility visibility) override;
  void Reset() {
    weak_.InvalidateWeakPtrs();
    Observe(nullptr);
    widget_.reset();
    delegate_.reset();
    host_.reset();
  }
  bool ActiveFor(content::WebContents* page) const {
    return page && page == web_contents() && host_ && widget_ &&
           !widget_->IsClosed() && widget_->IsActive() &&
           document_.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  }
  base::OnceClosure HideForConsent() {
    delegate_->set_close_on_deactivate(false);
    auto weak = weak_.GetWeakPtr();
    widget_->Hide();
    return base::BindOnce(
        [](base::WeakPtr<ExtensionPanel> current) {
          if (current && current->widget_ && !current->widget_->IsClosed()) {
            current->delegate_->set_close_on_deactivate(true);
            current->widget_->Show();
          }
        },
        weak);
  }
  bool Owns(content::WebContents* sender) const {
    return sender && host_ && host_->host_contents() == sender;
  }
  content::WebContents* Source(const std::string& id) const {
    return host_ && host_->extension_id() == id && web_contents() &&
                   document_.AsRenderFrameHostIfValid() ==
                       web_contents()->GetPrimaryMainFrame()
               ? web_contents()
               : nullptr;
  }
  bool Run(content::WebContents* page, const std::string& id) {
    auto* context = page->GetBrowserContext();
    auto* registry = extensions::ExtensionRegistry::Get(context);
    const auto* ext =
        registry ? registry->enabled_extensions().GetByID(id) : nullptr;
    if (!ext || !Eligible(*ext, context))
      return false;
    auto* action =
        extensions::ExtensionActionManager::Get(context)->GetExtensionAction(
            *ext);
    int tab = sessions::SessionTabHelper::IdForTab(page).id();
    auto* runner = extensions::ExtensionActionRunner::GetForWebContents(page);
    if (!action || !action->GetIsVisible(tab) || !runner)
      return false;
    Reset();
    auto weak = weak_.GetWeakPtr();
    auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    auto result = runner->RunAction(ext, true);
    if (result != extensions::ExtensionAction::ShowAction::kShowPopup)
      return result !=
             extensions::ExtensionAction::ShowAction::kToggleSidePanel;
    if (!weak || !document.AsRenderFrameHostIfValid() ||
        registry->enabled_extensions().GetByID(id) != ext)
      return false;
    const auto url = action->GetPopupUrl(tab);
    if (!url.is_valid() || url.host() != id ||
        !url.SchemeIs("chrome-extension"))
      return false;
    document_ = document;
    Observe(page);
    auto* profile = Profile::FromBrowserContext(context);
    if (profile->IsOffTheRecord() &&
        !extensions::IncognitoInfo::IsSplitMode(ext))
      profile = profile->GetOriginalProfile();
    host_ = std::make_unique<extensions::ExtensionViewHost>(
        ext, profile, url, extensions::mojom::ViewType::kExtensionPopup,
        std::make_unique<PopupDelegate>(page));
    auto panel = std::make_unique<ExtensionViewViews>(profile, host_.get());
    panel->SetContainer(this);
    panel->Init();
    delegate_ = std::make_unique<views::BubbleDialogDelegate>(
        nullptr, views::BubbleBorder::TOP_RIGHT,
        views::BubbleBorder::DIALOG_SHADOW, true);
    delegate_->SetButtons(0);
    delegate_->set_parent_window(page->GetNativeView());
    auto bounds = page->GetContainerBounds();
    delegate_->SetAnchorRect(gfx::Rect(bounds.right() - 36, bounds.y(), 1, 1));
    delegate_->SetContentsView(std::move(panel));
    host_->SetCloseHandler(base::BindOnce(
        [](base::WeakPtr<ExtensionPanel> self, extensions::ExtensionHost*) {
          if (self && self->widget_)
            self->widget_->Close();
        },
        weak));
    widget_ = views::BubbleDialogDelegate::CreateBubble(
        delegate_.get(),
        base::BindOnce(
            [](base::WeakPtr<ExtensionPanel> self,
               views::Widget::ClosedReason) {
              base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                  FROM_HERE, base::BindOnce(&ExtensionPanel::Reset, self));
            },
            weak));
    widget_->Show();
    return true;
  }

 private:
  content::WeakDocumentPtr document_;
  std::unique_ptr<extensions::ExtensionViewHost> host_;
  std::unique_ptr<views::BubbleDialogDelegate> delegate_;
  std::unique_ptr<views::Widget> widget_;
  base::WeakPtrFactory<ExtensionPanel> weak_{this};
};
inline ExtensionPanel::~ExtensionPanel() = default;
inline ExtensionPanel::ExtensionPanel() = default;
inline gfx::Size ExtensionPanel::GetMinBounds() {
  return {120, 80};
}
inline gfx::Size ExtensionPanel::GetMaxBounds() {
  return {800, 600};
}
inline void ExtensionPanel::PrimaryPageChanged(content::Page&) {
  Reset();
}
inline void ExtensionPanel::WebContentsDestroyed() {
  Reset();
}
inline void ExtensionPanel::OnVisibilityChanged(
    content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN && widget_)
    widget_->Close();
}
// Track players from page creation, including silent video and streams that
// don't publish a Media Session. A meeting must opt in to its own action.
class Players final : public content::WebContentsObserver,
                      public content::PeerConnectionTrackerHostObserver,
                      public content::WebContentsUserData<Players> {
 public:
  ~Players() override;
  void MediaStartedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id) override;
  void MediaMetadataChanged(const MediaPlayerInfo& info,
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
  void RenderFrameDeleted(content::RenderFrameHost* frame) override;
  void PrimaryPageChanged(content::Page&) override;
  bool meeting() const {
    return !peers_.empty() &&
           (!playing_.empty() || web_contents()->IsBeingCaptured());
  }
  std::optional<content::MediaPlayerId> Video() {
    auto* media = static_cast<content::WebContentsImpl*>(web_contents())
                      ->media_web_contents_observer();
    std::optional<content::MediaPlayerId> result;
    for (const auto& [id, video] : playing_) {
      auto* frame = content::RenderFrameHost::FromID(id.frame_routing_id);
      if (!video || !frame || !frame->IsActive() ||
          !media->IsMediaPlayerRemoteAvailable(id))
        continue;
      if (result)
        return std::nullopt;
      result = id;
    }
    return result;
  }

 private:
  friend class content::WebContentsUserData<Players>;
  explicit Players(content::WebContents* page);
  std::map<content::MediaPlayerId, bool> playing_;
  std::set<std::pair<content::GlobalRenderFrameHostId, int>> peers_;
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};
inline Players::~Players() = default;
inline Players::Players(content::WebContents* page)
    : content::WebContentsObserver(page),
      content::WebContentsUserData<Players>(*page) {}
inline void Players::MediaStartedPlaying(const MediaPlayerInfo& info,
                                         const content::MediaPlayerId& id) {
  playing_.insert_or_assign(id, info.has_video);
}
inline void Players::MediaMetadataChanged(const MediaPlayerInfo& info,
                                          const content::MediaPlayerId& id) {
  if (playing_.contains(id))
    playing_[id] = info.has_video;
}
inline void Players::MediaStoppedPlaying(const MediaPlayerInfo&,
                                         const content::MediaPlayerId& id,
                                         MediaStoppedReason) {
  playing_.erase(id);
}
inline void Players::MediaDestroyed(const content::MediaPlayerId& id) {
  playing_.erase(id);
}
inline void Players::OnPeerConnectionUpdated(
    content::GlobalRenderFrameHostId frame,
    int id,
    const std::string& type,
    const std::string& value) {
  auto* source = content::RenderFrameHost::FromID(frame);
  if (!source || !source->IsActive() ||
      content::WebContents::FromRenderFrameHost(source) != web_contents())
    return;
  if (type == "close")
    peers_.erase({frame, id});
  if (type != "onconnectionstatechange" && type != "connectionstatechange")
    return;
  if (value == "connected" || value == R"("connected")")
    peers_.insert({frame, id});
  else if (value == "closed" || value == "failed" || value == R"("failed")" ||
           value == R"("closed")")
    peers_.erase({frame, id});
}
inline void Players::OnPeerConnectionRemoved(
    content::GlobalRenderFrameHostId frame,
    int id) {
  peers_.erase({frame, id});
}
inline void Players::RenderFrameDeleted(content::RenderFrameHost* frame) {
  std::erase_if(peers_,
                [&](auto& p) { return p.first == frame->GetGlobalId(); });
  std::erase_if(playing_, [&](auto& p) {
    return p.first.frame_routing_id == frame->GetGlobalId();
  });
}
inline void Players::PrimaryPageChanged(content::Page&) {
  peers_.clear();
  playing_.clear();
}
inline void PreparePage(content::WebContents* page) {
  if (!printing::PrintViewManager::FromWebContents(page))
    printing::InitializePrintingForWebContents(page);
  Players::CreateForWebContents(page);
}
inline bool CanSave(content::WebContents* page) {
  auto* prefs_for_page =
      DownloadPrefs::FromBrowserContext(page->GetBrowserContext());
  return prefs_for_page && content::IsSavableURL(page->GetLastCommittedURL()) &&
         prefs_for_page->download_restriction() !=
             policy::DownloadRestriction::ALL_FILES &&
         (!g_browser_process->local_state() ||
          g_browser_process->local_state()->GetBoolean(
              prefs::kAllowFileSelectionDialogs));
}
inline void Media(content::WebContents* page, PageToolState& state) {
  state.picture =
      page->HasPictureInPictureVideo() || page->HasPictureInPictureDocument();
  auto* players = Players::FromWebContents(page);
  auto* session = content::MediaSession::GetIfExists(page);
  using Action = media_session::mojom::MediaSessionAction;
  auto actions =
      session ? session->GetMediaSessionActionsSync() : std::vector<Action>{};
  state.meeting = (players && players->meeting()) ||
                  std::ranges::contains(actions, Action::kHangUp);
  state.can_picture =
      state.picture ||
      (state.meeting
           ? std::ranges::contains(actions, Action::kEnterPictureInPicture)
           : players && players->Video().has_value());
}
inline bool Picture(content::WebContents* page) {
  PageToolState state{};
  Media(page, state);
  if (!state.can_picture)
    return false;
  if (state.picture) {
    auto* manager = PictureInPictureWindowManager::GetInstance();
    return manager->GetWebContents() == page && manager->ExitPictureInPicture();
  }
  if (state.meeting) {
    content::MediaSession::GetIfExists(page)->EnterPictureInPicture();
    return true;
  }
  const auto id = Players::FromWebContents(page)->Video();
  if (!id)
    return false;
  auto* media = static_cast<content::WebContentsImpl*>(page)
                    ->media_web_contents_observer();
  media->GetMediaPlayerRemote(*id)->RequestEnterPictureInPicture(std::nullopt);
  return true;
}
}  // namespace aven::tools
#endif
