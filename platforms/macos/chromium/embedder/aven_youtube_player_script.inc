// Aven's player-data filter. The embedder checks the site's ad setting before injection.
R"aven_player(
(() => {
  "use strict";
  const hosts = new Set(["youtube.com", "www.youtube.com", "m.youtube.com"]);
  if (self !== top || location.protocol !== "https:" || !hosts.has(location.hostname)) return;

  function playerEndpoint(value) {
    if (!value) return false;
    try {
      const { protocol, hostname, pathname } = new URL(value);
      if (protocol !== "https:") return false;
      const api = /^\/youtubei\/v1\/(?:player|next)\/?$/.test(pathname);
      if (hostname === "youtubei.googleapis.com") return api;
      return hosts.has(hostname) && (api || /^\/(?:watch|playlist|player)\/?$/.test(pathname));
    } catch {
      return false;
    }
  }

  // Work only on player records and documented envelopes, never arbitrary nested objects.
  // An ad-free record keeps its identity and its original text representation.
  function removeBreaks(record) {
    if (!record || typeof record !== "object") return false;
    let changed = false;
    for (const key of ["adPlacements", "adSlots", "playerAds"]) {
      const field = Object.getOwnPropertyDescriptor(record, key);
      if (field?.configurable && "value" in field && Reflect.deleteProperty(record, key)) {
        changed = true;
      }
    }
    return changed;
  }

  function filter(data) {
    let changed = false;
    for (const entry of Array.isArray(data) ? data : [data]) {
      if (!entry || typeof entry !== "object") continue;
      if (removeBreaks(entry)) changed = true;
      if (removeBreaks(entry.playerResponse)) changed = true;
    }
    return changed;
  }

  function clean(value) {
    try {
      if (typeof value !== "string") {
        filter(value);
        return value;
      }
      if (!/"(?:adPlacements|adSlots|playerAds)"\s*:/.test(value)) return value;
      const prefix = value.match(/^\)\]\}'[ \t]*\r?\n/)?.[0] ?? "";
      // Preserve numeric tokens, including IDs outside the safe integer range.
      const data = JSON.parse(value.slice(prefix.length), (_, item, context) =>
        typeof item === "number" ? JSON.rawJSON(context.source) : item);
      if (filter(data)) return prefix + JSON.stringify(data);
    } catch {
      // A malformed or unfamiliar response must not interrupt playback.
    }
    return value;
  }

  // The initial document publishes the player separately from subsequent navigations.
  for (const key of ["ytInitialPlayerResponse", "playerResponse"]) {
    const current = Object.getOwnPropertyDescriptor(self, key);
    if (current && (!current.configurable || !current.writable)) continue;
    let data = clean(current?.value);
    Object.defineProperty(self, key, {
      configurable: true,
      enumerable: current?.enumerable ?? true,
      get() { return data; },
      set(value) { data = clean(value); },
    });
  }

  // Keep the native fetch promise, response metadata, streaming and clone semantics.
  for (const key of ["json", "text"]) {
    const descriptor = Object.getOwnPropertyDescriptor(Response.prototype, key);
    if (!descriptor?.configurable || typeof descriptor.value !== "function") continue;
    const read = descriptor.value;
    descriptor.value = function (...args) {
      const result = Reflect.apply(read, this, args);
      return playerEndpoint(this.url) ? result.then(clean) : result;
    };
    Object.defineProperty(Response.prototype, key, descriptor);
  }

  for (const key of ["response", "responseText"]) {
    const descriptor = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, key);
    if (!descriptor?.configurable || !descriptor.get) continue;
    const read = descriptor.get;
    descriptor.get = function () {
      const result = Reflect.apply(read, this, []);
      if (this.readyState !== 4 || !["", "text", "json"].includes(this.responseType)) return result;
      return playerEndpoint(this.responseURL) ? clean(result) : result;
    };
    Object.defineProperty(XMLHttpRequest.prototype, key, descriptor);
  }
})();
)aven_player"
