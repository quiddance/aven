"""Check actual Windows popup ownership and post-install routing with controlled peers."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "chromium"


class ExtensionRouteTests(unittest.TestCase):
    def test_popup_and_profile_admission(self):
        source = (ROOT / "page_tools_native.h").read_text()
        selector = source[
            source.index("static content::WebContents* ExtensionSource") : source.index(
                "static void ExtensionInstalled"
            )
        ]
        fixture = r"""
#include <cassert>
#include <string>
#include <map>
namespace content {
struct BrowserContext {
  bool priv = false;
  bool IsOffTheRecord() { return priv; }
};
struct WebContents {
  BrowserContext* profile;
  BrowserContext* GetBrowserContext() {return profile;}
};
}
namespace extensions {
struct ExtensionRegistry {
  static ExtensionRegistry* Get(content::BrowserContext*) {static ExtensionRegistry reg;return &reg;}
  ExtensionRegistry& enabled_extensions() {return *this;}
  bool Contains(const std::string& id) {return id == "enabled";}
};
}
int foreground = 0;
int GetForegroundWindow() {return foreground;}
struct Popup {
  content::WebContents* popup = nullptr;
  content::WebContents* source = nullptr;
  bool Owns(content::WebContents* sender) {return sender==popup;}
  content::WebContents* Source(const std::string&) {return source;}
};
struct Owner {
  int host_ = 1;
  bool pinned_permission_ = false, pinned_password_ = false, accessible=true;
  content::WebContents* page = nullptr;
  Popup extension_panel_;
  content::WebContents* active(){return page;}
  bool IsWorkspacePageAccessible(content::WebContents*){return accessible;}
};
std::map<int,Owner*> owners;
auto& LegacyCallbacks(){return owners;}
SELECTOR
int main(){
  content::BrowserContext a,b;
  content::WebContents page{&a},popup{&a},other{&a},foreign{&b};
  Owner owner;
  owner.page=&page;
  owner.extension_panel_={&popup,&page};
  owners[1]=&owner;
  assert(ExtensionSource(&popup,&a,"enabled")==&page);
  assert(!ExtensionSource(&other,&a,"enabled"));
  assert(!ExtensionSource(&popup,&a,"disabled"));
  assert(!ExtensionSource(&popup,&b,"enabled"));
  owner.page=&other;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  owner.page=&page;
  owner.accessible=false;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  owner.accessible=true;
  assert(!ExtensionSource(nullptr,&a,"enabled"));
  foreground=1;
  assert(ExtensionSource(nullptr,&a,"enabled")==&page);
  assert(!ExtensionSource(&foreign,&a,"enabled"));
  a.priv=true;
  assert(!ExtensionSource(&popup,&a,"enabled"));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("SELECTOR", selector))

    def test_install_does_not_create_a_chromium_browser(self):
        patch = (ROOT / "extension_routes.patch").read_text()
        added = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        hook = added[added.index("  if (aven::extension_routes.installed)") :]
        hook = hook[: hook.index("#endif")]
        fixture = r"""
#include <cassert>
#include <string>
struct Profile {Profile* GetOriginalProfile() {return this;}} original;
Profile* profile(){return &original;}
struct Extension {std::string name(){return "Sample";}} value;
int notified = 0, browsers = 0;
namespace aven {
struct Routes {void (*installed)(Profile*,const std::string&) = nullptr;} extension_routes;
}
void Success(Extension* extension){
HOOK
  ++browsers;
}
int main(){
  Success(&value);
  assert(browsers==1 && notified==0);
  aven::extension_routes.installed=[](Profile* context,const std::string& name){
    assert(context==profile() && name=="Sample");
    ++notified;
  };
  Success(&value);
  assert(browsers==1 && notified==1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("HOOK", hook))
