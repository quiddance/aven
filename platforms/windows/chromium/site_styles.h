#ifndef AVEN_WINDOWS_SITE_STYLES_H_
#define AVEN_WINDOWS_SITE_STYLES_H_

#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "aven_desktop/site_styles_core.h"
#include "base/base_paths.h"
#include "base/callback_list.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/path_service.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/timer/timer.h"
#include "chrome/browser/browser_process.h"
#include "crypto/hash.h"
#include "chrome/browser/net/system_network_context_manager.h"
#include "net/base/load_flags.h"
#include "net/base/net_errors.h"
#include "net/url_request/redirect_info.h"
#include "net/http/http_response_headers.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/cpp/shared_url_loader_factory.h"
#include "services/network/public/mojom/url_response_head.mojom.h"

namespace aven {

// One application-lifetime catalog/policy. Workers parse immutable bytes and
// requests; only a surviving UI owner attaches/uses the workspace. The existing
// house Core module remains loaded for process lifetime.
class WindowsSiteStyles {
 public:
  struct Service {
    SiteStylesCore core;
    raw_ptr<void> value = nullptr;
    ~Service() {
      if (value)
        core.close(value);
    }
  };
  struct Request {
    std::shared_ptr<Service> service;
    raw_ptr<void> value = nullptr;
    ~Request() {
      if (value)
        service->core.update_close(value);
    }
  };
  struct Prepared {
    std::shared_ptr<Request> request;
    raw_ptr<void> value = nullptr;
    ~Prepared() {
      if (value)
        request->service->core.prepared_close(value);
    }
  };
  struct CSS {
    std::string text;
    bool transparent = false;
  };

  WindowsSiteStyles(SiteStylesCore core,
                    base::FilePath support,
                    base::RepeatingClosure changed);
  ~WindowsSiteStyles();
  base::WeakPtr<WindowsSiteStyles> GetWeakPtr() { return weak_.GetWeakPtr(); }
  bool available() const { return service_ && service_->value; }
  std::shared_ptr<Service> service() const { return service_; }
  base::CallbackListSubscription Subscribe(base::RepeatingClosure callback) {
    return pages_.Add(std::move(callback));
  }
  CSS Resolve(const GURL& url, bool is_private) const {
    CSS css;
    if (available())
      service_->core.resolve(
          service_->value, url.spec().c_str(), is_private, &css,
          [](void* sink, const char* text, int32_t transparent) {
            auto& css = *static_cast<CSS*>(sink);
            css.text = text ? text : "";
            css.transparent = transparent;
          });
    return css;
  }
  void PreferencesChanged(bool automatic_changed = false) {
    // An explicit Update Now can be in flight even with daily checks off.
    if (!automatic_changed) {
      RulesChanged();
      return;
    }
    if (!Automatic())
      Cancel(false);
    if (!Check(false))
      changed_.Run();
  }
  void RulesChanged() { Notify(); }
  bool Check(bool force) {
    if (!available() || request_ || (!force && !Automatic()))
      return false;
    struct Endpoint {
      std::string url, etag;
    } endpoint;
    auto request = std::shared_ptr<Request>(
        new Request,
        [ui = ui_](const Request* value) { ui->DeleteSoon(FROM_HERE, value); });
    request->service = service_;
    request->value = service_->core.update_begin(
        service_->value, force, &endpoint,
        [](void* sink, const char* url, const char* etag) {
          auto& endpoint = *static_cast<Endpoint*>(sink);
          endpoint.url = url ? url : "";
          endpoint.etag = etag ? etag : "";
        });
    if (!request->value)
      return false;
    request_ = std::move(request);
    auto resource = std::make_unique<network::ResourceRequest>();
    resource->url = GURL(endpoint.url);
    resource->credentials_mode = network::mojom::CredentialsMode::kOmit;
    resource->load_flags = net::LOAD_DISABLE_CACHE | net::LOAD_BYPASS_CACHE;
    if (!endpoint.etag.empty())
      resource->headers.SetHeader("If-None-Match", endpoint.etag);
    if (force)
      resource->headers.SetHeader("Cache-Control", "no-cache");
    constexpr auto annotation =
        net::DefineNetworkTrafficAnnotation("aven_community_site_styles", R"(
          semantics {
            sender: "Aven site transparency settings"
            description: "Downloads the community website style catalog."
            trigger: "Update now, or an enabled daily automatic update."
            data: "Only a previous catalog ETag. No browsing URLs or cookies."
            destination: WEBSITE
          }
          policy {
            cookies_allowed: NO
            setting: "General: Site transparency: Update automatically. Off by default."
            policy_exception_justification: "An explicit user preference controls automatic requests."
          })");
    loader_ = network::SimpleURLLoader::Create(std::move(resource), annotation);
    // A 304 has no body. Other non-success responses still pass the existing
    // shared status/catalog validation and cannot replace the working catalog.
    loader_->SetAllowHttpErrorResults(true);
    loader_->SetTimeoutDuration(base::Seconds(30));
    loader_->SetOnRedirectCallback(
        base::BindRepeating(&WindowsSiteStyles::Redirect, weak_.GetWeakPtr()));
    loader_->DownloadToString(
        g_browser_process->system_network_context_manager()
            ->GetSharedURLLoaderFactory()
            .get(),
        base::BindOnce(&WindowsSiteStyles::Downloaded, weak_.GetWeakPtr()),
        8000000);
    changed_.Run();
    return true;
  }

 private:
  static std::string ReadCatalogFile(const base::FilePath& path, size_t limit) {
    // A failed bounded read can leave a parseable prefix. Never publish
    // that prefix in place of the intact bundle or validated cache.
    std::string bytes;
    if (!base::ReadFileToStringWithMaxSize(path, &bytes, limit))
      return {};
    return bytes;
  }
  bool Automatic() const {
    if (!available())
      return false;
    int32_t value = 0;
    return service_->core.get_preference(
               service_->core.workspace,
               AVEN_BROWSER_PREF_AUTOMATIC_SITE_STYLE_UPDATES, &value) == 0 &&
           value;
  }
  void Loaded(std::shared_ptr<Service> service) {
    if (service->value && !service->core.attach(service->value, workspace_))
      return;
    service->core.workspace = workspace_;
    // Missing script support or an unreadable local store does not disable
    // the existing site styles, preview or editor.
    const auto& core = service->core;
    if (service->value && core.script_attach && core.script_bind &&
        core.script_read && core.script_change && core.script_approved) {
      core.script_attach(service->value, [](const uint8_t* bytes, size_t count,
                                            uint8_t* output) {
        // SAFETY: Core borrows exactly count input bytes and provides
        // 32 writable bytes for this synchronous digest operation.
        const auto digest =
            ::crypto::hash::Sha256(UNSAFE_BUFFERS(base::span(bytes, count)));
        UNSAFE_BUFFERS(base::span(output, digest.size())).copy_from(digest);
      });
    }
    service_ = std::move(service);
    Notify();
    if (available()) {
      polling_.Start(FROM_HERE, base::Hours(1), this, &WindowsSiteStyles::Poll);
      Check(false);
    }
  }
  void Poll() { Check(false); }
  void Notify() {
    pages_.Notify();
    changed_.Run();
  }
  void Cancel(bool failed) {
    loader_.reset();
    if (request_) {
      service_->core.update_cancel(service_->value, request_->value, failed);
      request_.reset();
    }
  }
  void FailUpdate() {
    Cancel(true);
    // Only a published catalog should interrupt a page's live preview.
    changed_.Run();
  }
  void Redirect(const GURL& before,
                const net::RedirectInfo& redirect,
                const network::mojom::URLResponseHead&,
                std::vector<std::string>*) {
    if (!service_->core.redirect_allowed(before.spec().c_str(),
                                         redirect.new_url.spec().c_str())) {
      FailUpdate();
    }
  }
  void Downloaded(std::optional<std::string> bytes) {
    if (!request_ || !loader_)
      return;
    const auto* info = loader_->ResponseInfo();
    const auto status =
        info && info->headers ? info->headers->response_code() : 0;
    const auto etag =
        info && info->headers
            ? info->headers->GetNormalizedHeader("ETag").value_or("")
            : "";
    const auto url = loader_->GetFinalURL().spec();
    if (loader_->NetError() != net::OK || (status != 304 && !bytes)) {
      FailUpdate();
      return;
    }
    loader_.reset();
    auto request = request_;
    const bool posted = base::ThreadPool::PostTaskAndReplyWithResult(
        FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
        base::BindOnce(
            [](std::shared_ptr<Request> request, std::string url, int status,
               std::string bytes, std::string etag,
               scoped_refptr<base::SequencedTaskRunner> ui) {
              auto prepared = std::shared_ptr<Prepared>(
                  new Prepared, [ui](const Prepared* value) {
                    ui->DeleteSoon(FROM_HERE, value);
                  });
              prepared->request = request;
              prepared->value = request->service->core.update_prepare(
                  request->value, url.c_str(), status,
                  reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size(),
                  etag.c_str());
              return prepared;
            },
            request, url, status, bytes.value_or(""), etag, ui_),
        base::BindOnce(&WindowsSiteStyles::PreparedUpdate, weak_.GetWeakPtr(),
                       request));
    if (!posted)
      FailUpdate();
  }
  void PreparedUpdate(std::shared_ptr<Request> request,
                      std::shared_ptr<Prepared> prepared) {
    if (request_ != request)
      return;
    const auto path = cache_.AsUTF8Unsafe();
    if (!prepared->value ||
        service_->core.update_commit(service_->value, request->value,
                                     prepared->value, path.c_str()) == 0) {
      FailUpdate();
      return;
    }
    request_.reset();
    Notify();
  }

  base::RepeatingClosure changed_;
  base::RepeatingClosureList pages_;
  const base::FilePath cache_;
  const scoped_refptr<base::SequencedTaskRunner> ui_;
  const raw_ptr<void> workspace_;  // Only the surviving UI owner attaches/uses this.
  std::shared_ptr<Service> service_;
  std::shared_ptr<Request> request_;
  std::unique_ptr<network::SimpleURLLoader> loader_;
  base::RepeatingTimer polling_;
  base::WeakPtrFactory<WindowsSiteStyles> weak_{this};
};

inline WindowsSiteStyles::WindowsSiteStyles(SiteStylesCore core,
                    base::FilePath support,
                    base::RepeatingClosure changed)
      : changed_(std::move(changed)),
        cache_(support.AppendASCII("site-styles-cache.json")),
        ui_(base::SequencedTaskRunner::GetCurrentDefault()),
        workspace_(core.workspace) {
    core.workspace = nullptr;
    base::ThreadPool::PostTaskAndReplyWithResult(
        FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
        base::BindOnce(
            [](SiteStylesCore core, const base::FilePath& cache,
               scoped_refptr<base::SequencedTaskRunner> ui) {
              auto service = std::shared_ptr<Service>(
                  new Service, [ui](const Service* value) {
                    ui->DeleteSoon(FROM_HERE, value);
                  });
              service->core = std::move(core);
              base::FilePath executable;
              std::string notice;
              if (!base::PathService::Get(base::DIR_EXE, &executable) ||
                  !base::ReadFileToStringWithMaxSize(
                      executable.AppendASCII("ZenInternetStyles-LICENSE.txt"),
                      &notice, 65536) ||
                  notice.empty())
                return service;
              const auto styles = ReadCatalogFile(
                  executable.AppendASCII("AvenSiteTransparency.json"), 8000000);
              const auto cleanup = ReadCatalogFile(
                  executable.AppendASCII("AvenSiteCleanup.json"), 8000000);
              const auto saved = ReadCatalogFile(cache, 12000000);
              service->value = service->core.open(
                  nullptr, reinterpret_cast<const uint8_t*>(styles.data()),
                  styles.size(),
                  reinterpret_cast<const uint8_t*>(cleanup.data()),
                  cleanup.size(),
                  reinterpret_cast<const uint8_t*>(saved.data()), saved.size());
              return service;
            },
            std::move(core), cache_, ui_),
        base::BindOnce(&WindowsSiteStyles::Loaded, weak_.GetWeakPtr()));
  }

inline WindowsSiteStyles::~WindowsSiteStyles() { Cancel(false); }

}  // namespace aven

#endif
