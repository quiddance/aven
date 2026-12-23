#ifndef AVEN_DESKTOP_DEVICE_CAPTURE_REQUEST_H_
#define AVEN_DESKTOP_DEVICE_CAPTURE_REQUEST_H_

#include <memory>

#include "base/supports_user_data.h"
#include "content/public/browser/media_stream_request.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"

namespace aven {

struct DeviceRequestGate final : base::SupportsUserData::Data {
  DeviceRequestGate();
  ~DeviceRequestGate() override;
  std::weak_ptr<const int> active;
};

inline DeviceRequestGate::DeviceRequestGate() = default;
inline DeviceRequestGate::~DeviceRequestGate() = default;

// Chromium can coalesce same-origin media requests before creating the
// permission prompt. Permit a single outstanding decision per WebContents,
// even when that page moves to another window. The dispatcher callback owns
// the ticket, so denial, successful completion and abandonment all release it.
inline std::shared_ptr<const int> BeginDeviceRequest(
    content::WebContents* page) {
  static constexpr char key = 0;
  auto* gate = static_cast<DeviceRequestGate*>(page->GetUserData(&key));
  if (!gate) {
    auto data = std::make_unique<DeviceRequestGate>();
    gate = data.get();
    page->SetUserData(&key, std::move(data));
  }
  if (!gate->active.expired())
    return {};
  auto ticket = std::make_shared<const int>(0);
  gate->active = ticket;
  return ticket;
}

inline bool IsDeviceRequest(const content::MediaStreamRequest& request) {
  using Type = blink::mojom::MediaStreamType;
  return (request.audio_type == Type::DEVICE_AUDIO_CAPTURE ||
          request.video_type == Type::DEVICE_VIDEO_CAPTURE) &&
         (request.audio_type == Type::NO_SERVICE ||
          request.audio_type == Type::DEVICE_AUDIO_CAPTURE) &&
         (request.video_type == Type::NO_SERVICE ||
          request.video_type == Type::DEVICE_VIDEO_CAPTURE);
}

// This also binds an embedded requester to its top-level document. Chromium
// still owns the permissions policy, site decision and device selection.
inline bool IsDeviceRequester(content::WebContents* page,
                              content::RenderFrameHost* frame,
                              const url::Origin& origin) {
  return page && frame && frame->IsActive() && frame->IsRenderFrameLive() &&
         !frame->IsErrorDocument() && !origin.opaque() &&
         frame->GetLastCommittedOrigin() == origin &&
         frame->GetMainFrame() == page->GetPrimaryMainFrame() &&
         content::WebContents::FromRenderFrameHost(frame) == page;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_DEVICE_CAPTURE_REQUEST_H_
