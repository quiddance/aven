#ifndef AVEN_LINUX_PROTOTYPE_BROWSER_CALLBACK_HOSTS_H_
#define AVEN_LINUX_PROTOTYPE_BROWSER_CALLBACK_HOSTS_H_

#include <algorithm>
#include <map>
#include <vector>

#include "include/cef_browser.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_window.h"

namespace aven::linux_ui {

// CEF calls this registry on its UI thread. A host unregisters before clearing
// its native window. A dispatch takes a temporary reference to the target.
template <typename Host>
class BrowserCallbackHosts {
 public:
  void AddWindow(Host* host, CefWindow* window) {
    windows_.push_back({host, window});
  }

  void RemoveWindow(Host* host) {
    std::erase_if(windows_,
                  [host](const Window& window) { return window.host == host; });
    std::erase_if(pending_views_,
                  [host](const auto& item) { return item.second == host; });
    std::erase_if(last_hosts_,
                  [host](const auto& item) { return item.second == host; });
  }

  template <typename Predicate>
  CefRefPtr<Host> FindWindow(Predicate matches) const {
    for (const auto& entry : windows_) {
      if (matches(*entry.host))
        return entry.host;
    }
    return nullptr;
  }

  void ExpectView(CefBrowserView* view, Host* host) {
    pending_views_[view] = host;
  }

  CefRefPtr<Host> ViewCreated(CefRefPtr<CefBrowserView> view,
                              CefRefPtr<CefBrowser> browser) {
    auto host = ForView(view);
    pending_views_.erase(view.get());
    if (host)
      last_hosts_[browser->GetIdentifier()] = host.get();
    return host;
  }

  CefRefPtr<Host> ForBrowser(CefRefPtr<CefBrowser> browser) {
    if (!browser)
      return nullptr;
    const int id = browser->GetIdentifier();
    if (auto host = ForView(CefBrowserView::GetForBrowser(browser))) {
      last_hosts_[id] = host.get();
      return host;
    }
    const auto last = last_hosts_.find(id);
    return last == last_hosts_.end() ? nullptr : CefRefPtr<Host>(last->second);
  }

  void Forget(int browser_id) { last_hosts_.erase(browser_id); }

 private:
  CefRefPtr<Host> ForView(CefRefPtr<CefBrowserView> view) const {
    if (!view)
      return nullptr;
    const auto window = view->GetWindow();
    if (window) {
      for (const auto& entry : windows_) {
        if (window->IsSame(entry.window))
          return entry.host;
      }
    }
    const auto pending = pending_views_.find(view.get());
    return pending == pending_views_.end() ? nullptr
                                           : CefRefPtr<Host>(pending->second);
  }

  struct Window {
    Host* host;
    CefWindow* window;
  };
  std::vector<Window> windows_;
  std::map<CefBrowserView*, Host*> pending_views_;
  std::map<int, Host*> last_hosts_;
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_BROWSER_CALLBACK_HOSTS_H_
