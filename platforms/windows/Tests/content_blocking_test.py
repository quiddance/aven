"""Run Windows' request policy and document counters with synthetic pages."""

import unittest
from pathlib import Path

import links_settings_test
import lorica_test_host

ROOT = Path(__file__).resolve().parents[1] / "chromium"


class ContentBlockingTests(unittest.TestCase):
    def test_overlap_exact_host_refresh_and_document_replacement(self):
        adapter = (ROOT / "content_blocking.cc").read_text()
        fixture = r"""
#include "platforms/windows/chromium/content_blocking.h"
#include <cassert>
#include <array>
#include <vector>
#include <limits>
#include <string_view>
#include <utility>
using namespace aven;
#define DCHECK_CURRENTLY_ON(thread)
struct GURL {
  std::string name;
  const auto& host() const {return name;}
  const auto& spec() const {return name;}
  bool SchemeIsHTTPOrHTTPS() const {return !name.empty();}
};
namespace blink::mojom { enum class ResourceType {kScript,kPing,kCspReport}; }
namespace network {
namespace mojom {enum class RequestMode {kCors,kNavigate};}
struct Origin {
  bool opaque() const {return false;}
  GURL GetURL() const {return {"frame.test"};}
};
struct ResourceRequest {
  bool is_outermost_main_frame=true;
  mojom::RequestMode mode=mojom::RequestMode::kCors;
  Origin* request_initiator=nullptr;
  int resource_type=0,destination=0;
};
}
namespace network::mojom {
struct URLResponseHead {
  std::vector<std::string> dns_aliases;
  bool network_accessed=true, was_fetched_via_cache=false, was_fetched_via_service_worker=false,
       was_in_prefetch_cache=false;
};
}
namespace url { struct Origin {
  static auto Create(const GURL&) {return network::Origin{};}
}; }
namespace base {
template<typename T> struct WeakPtr {
  T* value=nullptr;
  explicit operator bool() const {return value && value->live;}
  T& operator*() const {return *value;}
};
}
namespace content {
constexpr int INVALIDATE_TYPE_TAB=1;
struct Page {
  GURL top;
  PageBlockCounts counts{};
  bool live=true;
  Page& GetMainDocument(){return *this;}
  bool IsPrimary() const {return true;}
  auto* GetBrowserContext(){return this;}
  bool IsOffTheRecord() const {return false;}
  base::WeakPtr<Page> GetWeakPtr(){return {this};}
  GURL GetLastCommittedURL() const {return top;}
  void NotifyNavigationStateChanged(int){}
  auto& page(){return *this;}
  std::map<std::string,PageBlockCounts> destinations{};
  void Add(uint8_t,const GURL&,bool);
};
class WebContents { public:
  Page* primary;
  static auto* FromRenderFrameHost(Page* frame){return frame;}
  Page& GetPrimaryPage(){return *primary;}
  GURL GetLastCommittedURL() const {return primary->top;}
};
ADD_COUNTS
}
struct BlockingCounts {
  static auto* GetForPage(content::Page& page){return &page;}
  static auto* GetOrCreateForPage(content::Page& page){return &page;}
};
struct CosmeticPage {
  inline static int refreshes = 0;
  static void PolicyChanged() { ++refreshes; }
};
const char* RequestType(int){return "script";}
uint8_t Match(const char* raw,const char*,const char*,const char*,bool ads,bool trackers){
  std::string_view name(raw);
  return (ads && (name=="ad" || name=="both") ? 1 : 0) |
         (trackers && (name=="tracker" || name=="both") ? 2 : 0);
}
#include "lorica_sdk.h"
#include "lorica_request.h"
struct Engine { decltype(&Match) match=&Match; decltype(&lorica_site_policy) policy=&lorica_site_policy; };
Engine& Rules(){static Engine rules;return rules;}
SETTINGS
BlockingSettings& Settings(){static BlockingSettings settings;return settings;}
using lorica::AllowedCategories;
POLICY
const Hooks native{&Match, &lorica_site_policy};
namespace aven {
COUNTS
SET
}
int main() {
  network::ResourceRequest request;
  network::Origin frame;
  const auto check=[&](const char* host,bool ads,bool trackers) {
    content::Page page{{host}};
    content::WebContents tab{&page};
    RequestPolicy policy(request,&tab,&page,native);
    assert(policy.Blocks({"ad"},"GET")==ads);
    assert(policy.Blocks({"tracker"},"GET")==trackers);
    assert(policy.Blocks({"both"},"GET")==(ads || trackers));
    assert(!policy.Blocks({"ordinary"},"GET"));
    assert(BlockCounts(&tab).ads==(ads ? 2u : 0u));
    assert(BlockCounts(&tab).trackers==(trackers ? 2u : 0u));
  };
  for(bool ads:{true,false}) for(bool trackers:{true,false}) {
    SetContentBlocking(ads,trackers,{});
    check("example.test",ads,trackers);
  }
  request.request_initiator=&frame;
  int previous = CosmeticPage::refreshes;
  SetContentBlocking(true,true,{{"example.test",1},{"sub.example.test",2}});
  assert(CosmeticPage::refreshes == previous + 1);
  check("example.test.",false,true);
  check("sub.example.test",true,false);
  check("other.example.test",true,true);

  content::Page first{{"example.test"}},second{{"example.test"}},next{{"other.test"}};
  content::WebContents regular{&first},work{&second};
  RequestPolicy redirect(request,&regular,&first,native);
  SetContentBlocking(true,true,{{"example.test",2}});
  for(auto* tab:{&regular,&work}) {
    assert(RequestPolicy(request,tab,tab->primary,native).Blocks({"both"},"GET"));
    assert(BlockCounts(tab).ads==1 && BlockCounts(tab).trackers==0);
  }
  SetContentBlocking(true,true,{});
  assert(RequestPolicy(request,&work,&second,native).Blocks({"both"},"GET"));
  assert(second.counts.requests==2 && second.counts.ads==2 && second.counts.trackers==1);
  regular.primary=&next;
  assert(redirect.Blocks({"both"},"GET"));
  assert(first.counts.ads==1 && first.counts.trackers==1);
  first.live=false;
  assert(redirect.Blocks({"both"},"GET"));
  assert(first.counts.trackers==1);
  assert(!BlockCounts(&regular).ads && !BlockCounts(&regular).trackers);
  assert(BlockCounts(&work).requests==2 && !BlockCounts(&regular).requests);
  request.mode=network::mojom::RequestMode::kNavigate;
  check("example.test",false,false);
}
"""
        loader = (lorica_test_host.sdk() / "lorica_loader.inc").read_text()
        method = links_settings_test.method(loader, "  void Add(")
        fixture = fixture.replace("ADD_COUNTS", method.replace("void Add(", "void Page::Add("))
        for key, start, end in [
            ("SETTINGS", "struct BlockingSettings {", "inline BlockingSettings& Settings()"),
            ("POLICY", "struct Hooks {", "class BlockingRequest :"),
        ]:
            fixture = fixture.replace(key, loader[loader.index(start) : loader.index(end)])
        for key, start, end in [
            ("COUNTS", "PageBlockCounts BlockCounts(", "bool ContentBlockingAvailable()"),
            ("SET", "void SetContentBlocking(", "}  // namespace aven"),
        ]:
            offset = adapter.index(start)
            fixture = fixture.replace(key, adapter[offset : adapter.index(end, offset)])
        lorica_test_host.compile_run(self, fixture)

    def test_automatic_sheet_is_owned_by_the_exact_document(self):
        headers = dict.fromkeys(
            (
                "third_party/blink/public/platform/web_security_origin.h",
                "third_party/blink/public/platform/web_url.h",
                "third_party/blink/public/web/web_document.h",
                "url/gurl.h",
            ),
            "",
        )
        headers["cosmetic_renderer.h"] = (lorica_test_host.sdk() / "cosmetic_renderer.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <array>
#include <vector>
#include <string>
struct GURL {
  std::string url;
  const auto& spec() const { return url; }
  bool SchemeIsHTTPOrHTTPS() const { return url.starts_with("https:"); }
};
namespace blink {
enum class WebCssOrigin { kUser };
struct WebStyleSheetKey {
  int value = 0;
  bool IsNull() const { return !value; }
};
struct WebString {
  static auto FromUtf8(const std::string& s) { return s; }
};
struct Origin {
  bool IsOpaque() const { return false; }
  bool IsSameOriginWith(Origin) const { return true; }
};
struct Document {
  std::string token, url, css;
  int key = 0;
  auto ToString() const { return token; }
};
struct WebDocument {
  Document* state;
  bool IsNull() const { return !state; }
  const auto& Token() const { return *state; }
  GURL Url() const { return {state->url}; }
  bool IsActive() const { return true; }
  Origin GetSecurityOrigin() const { return {}; }
  Origin TopFrameOrigin() const { return {}; }
  WebStyleSheetKey InsertStyleSheet(std::string css, void*, WebCssOrigin) {
    assert(state->css.empty());
    state->css = css;
    return {++state->key};
  }
  void RemoveInsertedStyleSheet(WebStyleSheetKey key, WebCssOrigin) {
    assert(!state->css.empty() && key.value == state->key);
    state->css.clear();
  }
};
}
#include "cosmetic_renderer.h"
int main() {
  lorica::cosmetic::Renderer renderer([](blink::WebDocument document, std::string_view applied) {
    assert(document.state->css == applied);
    return 4;
  });
  blink::Document a{"one", "https://example.test/", ""}, b{"two", a.url, ""};
  renderer.Set({}, "", a.url + "#:~:text=Continue", "initial");
  renderer.Start({&a});
  renderer.Set({&a}, "", b.url, "staged");
  assert(a.css == "initial");
  // A policy update wins even if the new document's root is delayed.
  renderer.Set({&b}, b.token, b.url, "updated");
  renderer.Start({&b});
  renderer.Set({&b}, a.token, b.url, "late from previous document");
  b.url += "#section";
  renderer.Set({&b}, b.token, a.url, "late from previous URL");
  assert(b.css == "updated" && a.css == "initial");
  assert(renderer.Count({&b}, b.token) == 4);
  assert(renderer.Count({&b}, a.token) == -1);
  assert(renderer.Count({&a}, a.token) == -1);
  renderer.Set({&b}, b.token, b.url + ":~:text=Continue", "");
  assert(b.css.empty());
  assert(renderer.Count({&b}, b.token) == 0);
  // A cancelled navigation cannot style another URL or a later visit.
  renderer.Set({&b}, "", a.url, "cancelled");
  blink::Document c{"three", b.url, ""}, d{"four", a.url, ""};
  renderer.Start({&c});
  renderer.Start({&d});
  assert(c.css.empty() && d.css.empty());
}
""",
            headers,
        )


if __name__ == "__main__":
    unittest.main()
