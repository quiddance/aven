import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";

import { fixture, script } from "../fixtures/player-filter.mjs";

const endpoint = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false";
const playback = { streamingData: { formats: [{ url: "https://example.org/video" }] } };
const mixed = () => ({ ...playback, adPlacements: [1], playerAds: [2], adSlots: [3] });

function page(origin = "https://www.youtube.com", child = false) {
  class Response {
    constructor(url, data) { this.url = url; this.data = data; }
    async json() { return JSON.parse(await this.data); }
    async text() { return this.data; }
  }
  class XMLHttpRequest {
    constructor(responseURL, data, responseType = "") {
      Object.assign(this, { responseURL, data, responseType, readyState: 4 });
    }
    get response() { return this.data; }
    get responseText() {
      if (this.responseType === "json") throw new Error("invalid state");
      return this.data;
    }
  }
  const context = { location: new URL(origin), URL, Response, XMLHttpRequest };
  context.self = context;
  context.top = child ? {} : context;
  vm.runInNewContext(script, context);
  return context;
}

test("desktop and mobile boot records and later replacements retain playback data", () => {
  for (const host of ["youtube.com", "www.youtube.com", "m.youtube.com"]) {
    const p = page("https://" + host);
    for (const key of ["ytInitialPlayerResponse", "playerResponse"]) {
      const first = mixed();
      p[key] = first;
      assert.equal(p[key], first);
      assert.deepEqual(p[key], playback);
      p[key] = { playerResponse: mixed(), tracking: { adSlots: [1] } };
      assert.deepEqual(p[key], { playerResponse: playback, tracking: { adSlots: [1] } });
      const frozen = Object.freeze(mixed());
      p[key] = frozen;
      assert.equal(p[key], frozen);
    }
  }
});

test("response readers handle direct and playlist payloads, retaining large IDs", async () => {
  const p = page();
  const direct = new p.Response(endpoint, JSON.stringify(mixed()));
  assert.deepEqual(await direct.json(), playback);
  const wrapped = [{ playerResponse: mixed() }, { unrelated: { playerAds: [1] } }];
  const queue = new p.Response("https://m.youtube.com/playlist?list=one", JSON.stringify(wrapped));
  assert.deepEqual(await queue.json(), [{ playerResponse: playback }, wrapped[1]]);
  const text = ")]}'\n" + '{"playerResponse":{"adSlots":[],"id":9007199254740993}}';
  const response = new p.Response("https://www.youtube.com/watch?v=two", text);
  assert.equal(await response.text(), text.replace('"adSlots":[],', ""));
  await assert.rejects(response.json(), SyntaxError);
});

test("aborted player reads retain the cancellation and leave the next navigation usable", async () => {
  const p = page();
  const aborted = new DOMException("Canceled", "AbortError");
  for (const reader of ["json", "text"]) {
    const response = new p.Response(endpoint, Promise.reject(aborted));
    await assert.rejects(response[reader](), error => error === aborted);
  }
  const next = new p.Response("https://www.youtube.com/youtubei/v1/next", JSON.stringify(mixed()));
  assert.deepEqual(await next.json(), playback);
});

test("XHR respects native state, errors and non-text responses", () => {
  const p = page();
  const text = JSON.stringify(mixed());
  const xhr = new p.XMLHttpRequest(endpoint, text);
  xhr.readyState = 3;
  assert.equal(xhr.responseText, text);
  xhr.readyState = 4;
  assert.deepEqual(JSON.parse(xhr.responseText), playback);
  assert.equal(xhr.responseText, xhr.response);
  const parsed = new p.XMLHttpRequest(endpoint, mixed(), "json");
  assert.throws(() => parsed.responseText, /invalid state/);
  assert.deepEqual(parsed.response, playback);
  const data = new Uint8Array([1, 2]);
  assert.equal(new p.XMLHttpRequest(endpoint, data, "arraybuffer").response, data);
});

test("subframes, unrelated sites and unrelated endpoints pass through", async () => {
  const text = JSON.stringify(mixed());
  for (const p of [page("http://youtube.com"), page("https://youtube.com.example.org"),
                   page("https://studio.youtube.com"), page(undefined, true)]) {
    p.ytInitialPlayerResponse = mixed();
    assert.deepEqual(p.ytInitialPlayerResponse, mixed());
    assert.equal(await new p.Response(endpoint, text).text(), text);
  }
  const p = page();
  for (const url of ["https://example.org/player", "https://youtube.com/youtubei/v1/search",
                     "https://youtube.com/player/stats", "https://youtube.com/get_drm_license",
                     "https://youtube.com/videoplayback", "https://youtube.com/?next=/player", ""]) {
    assert.equal(await new p.Response(url, text).text(), text);
    assert.equal(new p.XMLHttpRequest(url, text).responseText, text);
  }
  for (const body of ['{ "duration": 10 }', '{"adSlots":', '{"caption":{"playerAds":1}}', "null"]) {
    assert.equal(await new p.Response(endpoint, body).text(), body);
  }
});

test("offline playback fixture checks startup, navigation and seeking with both filter states", async () => {
  const probe = fixture().split("<script>")[1].split("</script>")[0];
  for (const enabled of [false, true]) {
    // Each page gets its own reader prototypes. The guest supplies actual media timing.
    class Reader extends Response {
      json() { return super.json(); }
      text() { return super.text(); }
    }
    let time = 0, navigated = false, paused = false;
    const media = {
      async play() { this.currentSrc = this.src; time = 0.1; },
      pause() { paused = true; },
      addEventListener(event, resolve) { assert.equal(event, "seeked"); this.seeked = resolve; },
      get currentTime() { return time; },
      set currentTime(value) {
        assert.equal(value, 3);
        assert.equal(navigated, true);
        time = value + 0.1;
        this.seeked();
      },
    };
    const context = {
      URL, Blob, Response: Reader, XMLHttpRequest: class {}, setTimeout, clearTimeout,
      document: { querySelector: () => media, getElementById: () => ({}) },
      location: new URL("http://127.0.0.1/player.html" + (enabled ? "?filter=1" : "")),
      history: { pushState(_, __, hash) { navigated = hash === "#next"; } },
    };
    context.window = context.self = context.top = context;
    await vm.runInNewContext(probe, context);
    assert.equal(context.document.title, enabled ? "Player filtered" : "Player intact");
    assert.equal(paused, true);
    assert.ok(time > 3);
  }
});
