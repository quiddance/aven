// Include once in the desktop client's Chromium adapter, after
// page_screenshot.h.
#include <cmath>
#include <memory>
#include <string>
#include <utility>

#include "base/base64.h"
#include "base/containers/span.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/weak_ptr.h"
#include "base/numerics/byte_conversions.h"
#include "base/strings/string_view_util.h"
#include "base/supports_user_data.h"
#include "base/task/sequenced_task_runner.h"
#include "base/timer/timer.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "third_party/blink/public/common/web_preferences/web_preferences.h"

namespace aven::screenshot {
namespace {

// The renderer reports contentSize in physical pixels, including page zoom.
// Export one pixel per DIP. Bound both the temporary surface and the PNG.
inline gfx::Size FullPageSize(double width, double height, double scale) {
  if (!std::isfinite(scale) || scale < 1 || scale > 8 ||
      !(width > 0 && height > 0))
    return {};
  width = std::ceil(width / scale);
  height = std::ceil(height / scale);
  if (width > 16384 || height > 16384 || width * height > 16 * 1024 * 1024)
    return {};
  return gfx::Size(static_cast<int>(width), static_cast<int>(height));
}

// A local Page client, scoped to one WebContents and one document. Chromium
// restores temporary settings before replying. On interruption we must do
// that cleanup ourselves after detaching the session and its callbacks.
class FullPage final : public base::SupportsUserData::Data,
                       public content::DevToolsAgentHostClient {
 public:
  using Completion = base::OnceCallback<void(std::string, std::string)>;

  static bool InFlight(content::WebContents& page) {
    return page.GetUserData(&kKey) != nullptr;
  }

  static void Capture(content::WebContents& page,
                      base::RepeatingCallback<bool()> current,
                      Completion done,
                      base::OnceClosure restore_layout = {}) {
    if (!Allowed(page) || !page.GetPrimaryMainFrame() ||
        !page.GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
        (page.GetContentsMimeType() != "text/html" &&
         page.GetContentsMimeType() != "application/xhtml+xml")) {
      return std::move(done).Run({}, "Full page capture requires a web page");
    }
    if (InFlight(page))
      return std::move(done).Run({}, "The previous screenshot is finishing");
    auto host = content::DevToolsAgentHost::GetOrCreateFor(&page);
    if (!host || host->IsAttached())
      return std::move(done).Run(
          {}, "Close Developer Tools before capturing the full page");
    auto request = std::unique_ptr<FullPage>(
        new FullPage(page, std::move(current), std::move(done)));
    request->restore_layout_ = std::move(restore_layout);
    auto client = request->weak_.GetWeakPtr();
    page.SetUserData(&kKey, std::move(request));
    if (!client->Current() || !host->AttachClient(client.get())) {
      if (client)
        client->Finish("Full page capture unavailable");
      return;
    }
    if (!client || client->finishing_)
      return;
    client->host_ = std::move(host);
    client->deadline_ = base::TimeTicks::Now() + base::Seconds(20);
    client->watch_.Start(FROM_HERE, base::Milliseconds(100), client.get(),
                         &FullPage::CheckRequest);
    client->Send(1, "Page.getLayoutMetrics", {});
  }

  ~FullPage() override;

 private:
  FullPage(content::WebContents& page,
           base::RepeatingCallback<bool()> current,
           Completion done);

  bool IsTrusted() override;
  bool MayReadLocalFiles() override;
  bool MayWriteLocalFiles() override;
  bool AllowUnsafeOperations() override;

  bool Current() const {
    auto* frame = document_.AsRenderFrameHostIfValid();
    return page_ && frame && frame->IsActive() &&
           frame == page_->GetPrimaryMainFrame() &&
           page_->GetLastCommittedURL() == url_ && Allowed(*page_) &&
           page_->GetVisibility() == content::Visibility::VISIBLE &&
           page_->GetRenderWidgetHostView() && current_.Run();
  }

  void Send(int id, const char* method, base::DictValue params) {
    waiting_ = id;
    base::DictValue command;
    command.Set("id", id);
    command.Set("method", method);
    command.Set("params", std::move(params));
    auto json = base::WriteJson(command);
    if (!json)
      return Finish("Screenshot unavailable");
    host_->DispatchProtocolMessage(this, base::as_byte_span(*json));
  }

  void DispatchProtocolMessage(content::DevToolsAgentHost*,
                               base::span<const uint8_t> message) override;

  bool MatchesSize() const {
    auto bytes = base::as_byte_span(png_);
    return bytes.size() >= 24 && png_.starts_with("\x89PNG\r\n\x1a\n") &&
           png_.compare(12, 4, "IHDR") == 0 &&
           base::U32FromBigEndian(bytes.subspan<16, 4>()) ==
               static_cast<uint32_t>(size_.width()) &&
           base::U32FromBigEndian(bytes.subspan<20, 4>()) ==
               static_cast<uint32_t>(size_.height());
  }

  void AgentHostClosed(content::DevToolsAgentHost*) override;

  void CheckRequest() {
    if (!Current())
      return Finish("The page changed during capture");
    if (base::TimeTicks::Now() >= deadline_)
      Finish("Full page capture timed out");
  }

  void Finish(std::string error) {
    if (finishing_)
      return;
    finishing_ = true;
    watch_.Stop();
    // Leave the dispatch stack before detaching. Recheck the document one
    // last time, then remove the client before the caller can start a retry.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&FullPage::Deliver, weak_.GetWeakPtr(),
                                  std::move(error)));
  }

  void Deliver(std::string error) {
    if (error.empty() && !Current())
      error = "The page changed during capture";
    if (!page_)
      return;
    // Keep the client alive locally and keep InFlight true through detach
    // and layout. Both operations can reenter or close the WebContents.
    auto owner = page_->TakeUserData(&kKey);
    page_->SetUserData(&kKey, std::make_unique<base::SupportsUserData::Data>());
    // Detach disposes the Page handler (invalidating its weak screenshot
    // callback) and resets device emulation. If it never replied, restore
    // only the two preferences it overrides. The adapter sizes the
    // live widget using the current pane bounds, even after cancellation.
    if (auto host = std::move(host_))
      host->DetachClient(this);
    if (waiting_ == 2 && page_ && !page_->IsBeingDestroyed()) {
      auto prefs = page_->GetOrCreateWebPreferences();
      prefs.hide_scrollbars = hide_scrollbars_;
      prefs.record_whole_document = record_whole_document_;
      page_->SetWebPreferences(prefs);
    }
    if (waiting_ >= 2 && restore_layout_ && page_ && !page_->IsBeingDestroyed())
      std::move(restore_layout_).Run();
    if (page_)
      page_->RemoveUserData(&kKey);
    if (!error.empty())
      png_.clear();
    std::move(done_).Run(std::move(png_), std::move(error));
  }

  static inline const char kKey = 0;
  base::WeakPtr<content::WebContents> page_;
  content::WeakDocumentPtr document_;
  const GURL url_;
  base::RepeatingCallback<bool()> current_;
  Completion done_;
  base::OnceClosure restore_layout_;
  scoped_refptr<content::DevToolsAgentHost> host_;
  base::RepeatingTimer watch_;
  base::TimeTicks deadline_;
  bool hide_scrollbars_ = false;
  bool record_whole_document_ = false;
  int waiting_ = 0;
  bool finishing_ = false;
  base::DictValue content_;
  base::DictValue viewport_;
  float scale_ = 0;
  gfx::Size size_;
  std::string png_;
  base::WeakPtrFactory<FullPage> weak_{this};
};

FullPage::FullPage(content::WebContents& page,
                   base::RepeatingCallback<bool()> current,
                   Completion done)
    : page_(page.GetWeakPtr()),
      document_(page.GetPrimaryMainFrame()->GetWeakDocumentPtr()),
      url_(page.GetLastCommittedURL()),
      current_(std::move(current)),
      done_(std::move(done)) {}

FullPage::~FullPage() {
  if (host_)
    host_->DetachClient(this);
  if (done_)
    std::move(done_).Run({}, "The page closed during capture");
}

bool FullPage::IsTrusted() {
  return false;
}

bool FullPage::MayReadLocalFiles() {
  return false;
}

bool FullPage::MayWriteLocalFiles() {
  return false;
}

bool FullPage::AllowUnsafeOperations() {
  return false;
}

void FullPage::DispatchProtocolMessage(content::DevToolsAgentHost*,
                                       base::span<const uint8_t> message) {
  if (finishing_)
    return;
  if (message.size() > 96 * 1024 * 1024)
    return Finish("Page too large for a full screenshot");
  auto response = base::JSONReader::ReadDict(base::as_string_view(message),
                                             base::JSON_PARSE_RFC);
  if (!response || response->FindInt("id") != waiting_)
    return;
  const auto* result = response->FindDict("result");
  if (!done_ || !Current())
    return Finish("The page changed during capture");
  if (!result)
    return Finish("Full page capture unavailable");

  if (waiting_ == 2) {
    auto* data = result->FindString("data");
    if (!data || !base::Base64Decode(*data, &png_) || !MatchesSize())
      return Finish("Couldn’t capture the complete page");
    return Send(3, "Page.getLayoutMetrics", {});
  }

  const auto* content = result->FindDict("contentSize");
  const auto* viewport = result->FindDict("visualViewport");
  if (!content || !viewport)
    return Finish("Page dimensions unavailable");
  const auto scale = page_->GetRenderWidgetHostView()->GetDeviceScaleFactor();
  if (waiting_ == 3) {
    if (*content != content_ || *viewport != viewport_ || scale != scale_)
      return Finish("Page layout changed during capture. Try again.");
    return Finish({});
  }
  content_ = content->Clone();
  viewport_ = viewport->Clone();
  scale_ = scale;
  size_ = FullPageSize(content->FindDouble("width").value_or(0),
                       content->FindDouble("height").value_or(0), scale);
  if (size_.IsEmpty())
    return Finish("Page too large for a full screenshot");
  base::DictValue clip;
  clip.Set("x", 0);
  clip.Set("y", 0);
  clip.Set("width", size_.width());
  clip.Set("height", size_.height());
  clip.Set("scale", 1.0 / scale);
  base::DictValue params;
  params.Set("format", "png");
  params.Set("fromSurface", true);
  params.Set("captureBeyondViewport", true);
  params.Set("clip", std::move(clip));
  const auto& prefs = page_->GetOrCreateWebPreferences();
  hide_scrollbars_ = prefs.hide_scrollbars;
  record_whole_document_ = prefs.record_whole_document;
  Send(2, "Page.captureScreenshot", std::move(params));
}

void FullPage::AgentHostClosed(content::DevToolsAgentHost*) {
  host_.reset();
  Finish("The page closed during capture");
}

}  // namespace
}  // namespace aven::screenshot
