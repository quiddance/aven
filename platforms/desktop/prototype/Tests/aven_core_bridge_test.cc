#include "../aven_core_bridge.h"

#include <cstdlib>
#include <memory>
#include <string>

namespace {

void Check(bool condition) {
  if (!condition)
    std::abort();
}

std::string Resolve(const char* input, AvenCoreNavigationKind expected) {
  int32_t kind = -1;
  const std::unique_ptr<char, decltype(&aven_core_dispose_string)> result(
      aven_core_resolve_navigation(input, &kind), aven_core_dispose_string);
  Check(kind == expected);
  Check(static_cast<bool>(result) == (kind != AVEN_CORE_INVALID_NAVIGATION));
  return result ? result.get() : "";
}

}  // namespace

int main() {
  Check(Resolve(" http://127.0.0.1:8123/first ", AVEN_CORE_PAGE) ==
        "http://127.0.0.1:8123/first");
  Check(Resolve("192.168.0.5", AVEN_CORE_PAGE) == "http://192.168.0.5");
  Check(Resolve("[::1]:8123/first", AVEN_CORE_PAGE) ==
        "http://[::1]:8123/first");
  Resolve("HTTPS://example.org/", AVEN_CORE_PAGE);
  Check(Resolve("native tabs", AVEN_CORE_SEARCH)
            .starts_with("https://duckduckgo.com/"));
  Check(Resolve("caf\xC3\xA9", AVEN_CORE_SEARCH).find("caf%C3%A9") !=
        std::string::npos);

  Resolve("", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("https://user:secret@example.org/", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("javascript:alert(1)", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("chrome://settings/", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("about:blank", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("mailto:test@example.org", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("\xFF", AVEN_CORE_INVALID_NAVIGATION);
  Resolve(nullptr, AVEN_CORE_INVALID_NAVIGATION);

  Check(aven_core_resolve_navigation("example.org", nullptr) == nullptr);
  aven_core_dispose_string(nullptr);
}
