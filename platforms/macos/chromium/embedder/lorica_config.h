#ifndef AVEN_EMBEDDER_LORICA_CONFIG_H_
#define AVEN_EMBEDDER_LORICA_CONFIG_H_

namespace lorica::privacy {
// Must match the registered Chromium profile dictionary, including old
// profiles.
inline constexpr char kSettings[] = "aven.site_privacy";
}  // namespace lorica::privacy

#endif  // AVEN_EMBEDDER_LORICA_CONFIG_H_
