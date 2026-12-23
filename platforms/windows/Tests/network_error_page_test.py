"""Exercise the shared renderer document with controlled Chromium data."""

from __future__ import annotations

import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MAC = ROOT / "platforms/macos/chromium"


def main() -> None:
    # Compare the complete renderer hook, including main-frame, POST and
    # alternative-document exclusions, against the macOS renderer integration.
    path = "chrome/renderer/net/net_error_helper.cc"
    patch = (ROOT / "platforms/windows/chromium/network_error_page.patch").read_text()
    reference = (MAC / "patches/native-ui.patch").read_text()
    start = reference.index(f"--- a/{path}")
    hook = reference[start : reference.index("\n--- a/", start) + 1]
    assert patch == hook.replace("IS_MAC", "IS_WIN").replace("aven_embedder/", "aven_desktop/")
    assert "render_frame()->IsMainFrame()" in patch
    assert "!is_failed_post && !alternative_error_page_info" in patch

    header = (MAC / "embedder/aven_error_page.h").read_text()
    # Keep the implementation and document verbatim, substituting the
    # Chromium interfaces with controlled inputs for a host-only check.
    implementation = header[header.index("inline bool AvenNetworkErrorPage") : header.index("#endif")]
    errors = sorted(set(re.findall(r"net::(ERR_[A-Z_]+)", implementation)))
    source = r"""
#include <cassert>
#include <initializer_list>
#include <string>
#include <string_view>
namespace net {
enum { ERR_CERT_INVALID, ERR_BLOCKED_BY_ADMINISTRATOR, ERR_ABORTED, ERRORS };
}
namespace base {
struct DictValue {
  std::string code;
  bool reload;
  const std::string* FindString(std::string_view key)const{
    assert(key=="errorCode");return &code;
  }
  bool FindDict(std::string_view key)const{assert(key=="reloadButton");return reload;}
};
std::string StrCat(std::initializer_list<std::string_view> parts){
  std::string result;for(auto part:parts)result+=part;return result;
}
std::string EscapeForHTML(std::string_view text){
  std::string result;
  for(char c:text){
    if(c=='<') result+="&lt;"; else result+=c;
  }
  return result;
}
}
namespace error_page {
struct Error {
  static constexpr int kNetErrorDomain=1,kDnsProbeErrorDomain=2;
  int failure, source=kNetErrorDomain;
  bool web=true;
  int domain()const{return source;}
  int reason()const{return failure;}
  const Error& url()const{return *this;}
  bool SchemeIsHTTPOrHTTPS()const{return web;}
  std::string host()const{return "example.org";}
};
}
IMPLEMENTATION
int main(){
  using namespace net;
  using error_page::Error;
  for(auto [reason,heading]:std::initializer_list<std::pair<int,std::string_view>>{
      {ERR_INTERNET_DISCONNECTED,"offline"},
      {ERR_TIMED_OUT,"took too long"},
      {ERR_CONNECTION_TIMED_OUT,"took too long"},
      {ERR_NAME_NOT_RESOLVED,"find this site"},
      {ERR_CONNECTION_REFUSED,"Check your connection"}}){
    std::string html;
    assert(AvenNetworkErrorPage({reason},{"ERR_<CODE",true},&html));
    assert(html.contains(heading) && html.contains("example.org"));
    assert(html.contains("ERR_&lt;CODE") && !html.contains("ERR_<CODE"));
    assert(html.contains("<details><summary>Technical details</summary>"));
    assert(html.contains("type=\"button\">Reload</button>"));
    assert(html.contains("window.errorPageController?.reloadButtonClick()"));
    assert(html.contains(":focus-visible") && !html.contains("animation:"));
    assert(AvenNetworkErrorPage({reason},{"ERR_OFFLINE",false},&html));
    assert(html.contains("type=\"button\" hidden>Reload</button>"));
  }
  std::string html;
  assert(AvenNetworkErrorPage({0,Error::kDnsProbeErrorDomain},{"DNS_PROBE",true},&html));
  assert(html.contains("window.updateForDnsProbe") && html.contains("DNS_PROBE_FINISHED_NO_INTERNET"));
  for(auto untouched:std::initializer_list<Error>{{ERR_CERT_INVALID},{ERR_BLOCKED_BY_ADMINISTRATOR},
      {ERR_ABORTED},{ERR_TIMED_OUT,99},{ERR_TIMED_OUT,Error::kNetErrorDomain,false}}){
    html="Chromium";
    assert(!AvenNetworkErrorPage(untouched,{"ignored",true},&html));
    assert(html=="Chromium");
  }
}
"""
    source = source.replace("ERRORS", ", ".join(errors)).replace("IMPLEMENTATION", implementation)
    with tempfile.TemporaryDirectory(prefix="aven-error-page-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++23", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Shared network document, reload eligibility, exclusions and renderer hook match passed")


if __name__ == "__main__":
    main()
