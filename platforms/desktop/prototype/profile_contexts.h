#ifndef AVEN_DESKTOP_PROTOTYPE_PROFILE_CONTEXTS_H_
#define AVEN_DESKTOP_PROTOTYPE_PROFILE_CONTEXTS_H_

#include <filesystem>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "include/base/cef_callback.h"
#include "include/cef_request_context.h"
#include "include/cef_request_context_handler.h"

namespace aven::desktop {

inline bool IsProfileID(std::string_view id) {
  if (id.size() != 36)
    return false;
  for (size_t index = 0; index < id.size(); ++index) {
    const char character = id[index];
    if (index == 8 || index == 13 || index == 18 || index == 23) {
      if (character != '-')
        return false;
    } else if (!((character >= '0' && character <= '9') ||
                 (character >= 'a' && character <= 'f') ||
                 (character >= 'A' && character <= 'F'))) {
      return false;
    }
  }
  return true;
}

// A browser may be attached only once its profile context is initialized and
// confirmed to use its own storage. The default retains its existing cache.
class ProfileContexts {
 public:
  using Initialized = base::OnceCallback<void(CefRefPtr<CefRequestContext>)>;

  explicit ProfileContexts(std::filesystem::path root)
      : root_(std::move(root)) {}

  CefRefPtr<CefRequestContext> Find(const std::string& id) const {
    const auto found = contexts_.find(id);
    return found == contexts_.end() ? nullptr : found->second;
  }

  std::optional<std::string> ProfileFor(
      const CefRefPtr<CefRequestContext>& context) const {
    if (context) {
      for (const auto& [id, known] : contexts_) {
        if (known && known->IsSame(context))
          return id;
      }
    }
    return std::nullopt;
  }

  void SetDefault(std::string id) {
    contexts_.emplace(std::move(id), CefRequestContext::GetGlobalContext());
  }

  bool Start(const std::string& id, Initialized initialized) {
    if (pending_.contains(id))
      return true;
    if (!IsProfileID(id))
      return false;
    const auto path = ProfilePath(id);
    CefRequestContextSettings settings;
#if defined(_WIN32)
    CefString(&settings.cache_path) = path.wstring();
#else
    CefString(&settings.cache_path) = path.string();
#endif
    auto callback = std::make_shared<Initialized>(std::move(initialized));
    pending_.emplace(id, Pending{callback, nullptr});
    auto context = CefRequestContext::CreateContext(
        settings, new ContextHandler(callback));
    if (!context) {
      pending_.erase(id);
      return false;
    }
    if (auto pending = pending_.find(id); pending != pending_.end())
      pending->second.context = std::move(context);
    return true;
  }

  bool Finish(const std::string& id, CefRefPtr<CefRequestContext> context) {
    pending_.erase(id);
    if (!context || context->IsGlobal() ||
        CachePath(context) != ProfilePath(id)) {
      return false;
    }
    for (const auto& entry : contexts_) {
      if (context->IsSharingWith(entry.second))
        return false;
    }
    return contexts_.emplace(id, std::move(context)).second;
  }

  void Clear() {
    pending_.clear();
    contexts_.clear();
  }

 private:
  static std::filesystem::path CachePath(
      const CefRefPtr<CefRequestContext>& context) {
#if defined(_WIN32)
    return std::filesystem::path(context->GetCachePath().ToWString());
#else
    return std::filesystem::path(context->GetCachePath().ToString());
#endif
  }

  std::filesystem::path ProfilePath(const std::string& id) const {
    return root_ / ("Profile " + id);
  }

  class ContextHandler final : public CefRequestContextHandler {
   public:
    explicit ContextHandler(std::weak_ptr<Initialized> initialized)
        : initialized_(std::move(initialized)) {}

    void OnRequestContextInitialized(
        CefRefPtr<CefRequestContext> context) override {
      if (auto initialized = initialized_.lock(); initialized && *initialized)
        std::move(*initialized).Run(std::move(context));
    }

   private:
    std::weak_ptr<Initialized> initialized_;
    IMPLEMENT_REFCOUNTING(ContextHandler);
  };

  const std::filesystem::path root_;
  struct Pending {
    std::shared_ptr<Initialized> callback;
    CefRefPtr<CefRequestContext> context;
  };
  std::map<std::string, CefRefPtr<CefRequestContext>> contexts_;
  std::map<std::string, Pending> pending_;
};

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_PROFILE_CONTEXTS_H_
