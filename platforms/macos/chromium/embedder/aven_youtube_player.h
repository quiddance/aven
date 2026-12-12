#ifndef AVEN_EMBEDDER_AVEN_YOUTUBE_PLAYER_H_
#define AVEN_EMBEDDER_AVEN_YOUTUBE_PLAYER_H_

#include "url/gurl.h"

inline bool AvenIsYouTubePlayerPage(const GURL& url) {
  const auto host = url.host();
  return url.SchemeIs("https") &&
         (host == "youtube.com" || host == "www.youtube.com" ||
          host == "m.youtube.com");
}

#endif  // AVEN_EMBEDDER_AVEN_YOUTUBE_PLAYER_H_
