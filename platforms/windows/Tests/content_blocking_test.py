"""Run Windows' request policy and document counters with synthetic pages."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "chromium"


class ContentBlockingTests(unittest.TestCase):
    def test_overlap_exact_host_refresh_and_document_replacement(self):
        adapter = (ROOT / "content_blocking.cc").read_text()
        fixture = r"""
#include "platforms/windows/chromium/content_blocking.h"
#include <cassert>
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
namespace content {
struct Page;
struct WeakDocumentPtr {
  Page* frame=nullptr;
  Page* AsRenderFrameHostIfValid() const;
};
struct Page {
  GURL top;
  PageBlockCounts counts{};
  bool live=true;
  Page& GetPage(){return *this;}
  Page& GetMainDocument(){return *this;}
  WeakDocumentPtr GetWeakDocumentPtr(){return {this};}
  GURL GetLastCommittedURL() const {return top;}
};
Page* WeakDocumentPtr::AsRenderFrameHostIfValid() const {
  return frame && frame->live ? frame : nullptr;
}
class WebContents { public:
  Page* primary;
  Page& GetPrimaryPage(){return *primary;}
  GURL GetLastCommittedURL() const {return primary->top;}
};
}
struct PageCounts {
  static auto* GetForPage(content::Page& page){return &page;}
  static auto* GetOrCreateForPage(content::Page& page){return &page;}
};
const char* RequestType(int){return "script";}
uint8_t Match(std::string_view name,const char*,const char*,const char*,bool ads,bool trackers){
  return (ads && (name=="ad" || name=="both") ? 1 : 0) |
         (trackers && (name=="tracker" || name=="both") ? 2 : 0);
}
struct Engine { decltype(&Match) match=&Match; };
Engine& Rules(){static Engine rules;return rules;}
SETTINGS
BlockingSettings& Settings(){static BlockingSettings settings;return settings;}
HOST
POLICY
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
    RequestPolicy policy(request,&tab,&page);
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
  SetContentBlocking(true,true,{{"example.test",1},{"sub.example.test",2}});
  check("example.test.",false,true);
  check("sub.example.test",true,false);
  check("other.example.test",true,true);

  content::Page first{{"example.test"}},second{{"example.test"}},next{{"other.test"}};
  content::WebContents regular{&first},work{&second};
  RequestPolicy redirect(request,&regular,&first);
  SetContentBlocking(true,true,{{"example.test",2}});
  for(auto* tab:{&regular,&work}) {
    assert(RequestPolicy(request,tab,tab->primary).Blocks({"both"},"GET"));
    assert(BlockCounts(tab).ads==1 && BlockCounts(tab).trackers==0);
  }
  regular.primary=&next;
  assert(redirect.Blocks({"both"},"GET"));
  assert(first.counts.ads==1 && first.counts.trackers==1);
  first.live=false;
  assert(redirect.Blocks({"both"},"GET"));
  assert(first.counts.trackers==1);
  assert(!BlockCounts(&regular).ads && !BlockCounts(&regular).trackers);
  assert(BlockCounts(&work).ads==1 && !BlockCounts(&work).trackers);
  request.mode=network::mojom::RequestMode::kNavigate;
  check("example.test",false,false);
}
"""
        for key, start, end in [
            ("SETTINGS", "struct BlockingSettings {", "BlockingSettings& Settings()"),
            ("HOST", "std::string Host(", "const char* RequestType("),
            ("POLICY", "struct RequestPolicy {", "class BlockingRequest :"),
            ("COUNTS", "PageBlockCounts BlockCounts(", "bool ContentBlockingAvailable()"),
            ("SET", "void SetContentBlocking(", "}  // namespace aven"),
        ]:
            offset = adapter.index(start)
            fixture = fixture.replace(key, adapter[offset : adapter.index(end, offset)])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()
