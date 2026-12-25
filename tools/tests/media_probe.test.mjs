import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

import { run } from "../fixtures/media-probe.mjs";

const page = readFileSync(new URL("../fixtures/protected-media.html", import.meta.url), "utf8");
const script = page.split("<script>")[1].split("</script>")[0];
new vm.Script(script); // Parse the complete fixture, including the ordinary macOS entry point.

function fixture({video = {mimeType: "video/VP8"}, decoded = video, framesDecoded = 5} = {}) {
  const peers = [];
  const tracks = [];
  class Peer {
    constructor(options) {
      assert.equal(options.iceServers.length, 0);
      peers.push(this);
    }
    addTransceiver() { return {setCodecPreferences() {}}; }
    async setLocalDescription() {}
    async setRemoteDescription() {}
    async getStats() {
      return new Map([
        ["audio", {mimeType: "audio/opus"}],
        ["video", decoded],
        ["a", {type: "inbound-rtp", codecId: "audio", packetsReceived: 3, totalSamplesReceived: 1440}],
        ["v", {type: "inbound-rtp", codecId: "video", framesDecoded}],
      ]);
    }
    close() { this.signalingState = "closed"; }
    static getCapabilities(kind) {
      return {codecs: [kind === "audio" ? {mimeType: "audio/opus"} : video]};
    }
  }
  class Track {
    constructor() { tracks.push(this); }
    writable = {getWriter() {}};
    stop() { this.readyState = "ended"; }
  }
  const context = {
    RTCPeerConnection: Peer, RTCRtpSender: Peer, RTCRtpReceiver: Peer,
    MediaStreamTrackGenerator: Track, OffscreenCanvas: class { getContext() {} },
    DOMException, clearInterval, setInterval() {}, setTimeout(callback) { callback(); },
  };
  // No live timers, audio, video, media devices, network or renderer.
  vm.runInNewContext(script.split("(async () => {")[0], context);
  return {context, peers, tracks};
}

test("one failed negotiation cannot mask a decoded VP8/Opus fallback", async () => {
  const {context, peers, tracks} = fixture();
  const results = {};
  await run(new AbortController().signal, (name, result) => results[name] = result, {
    "webrtc-h264": signal => context.loopback("H264", signal),
    "webrtc-vp8": signal => context.loopback("VP8", signal),
  });
  assert.deepEqual(results["webrtc-h264"], {status: "failed", reason: "NotSupportedError"});
  assert.deepEqual(results["webrtc-vp8"], {
    status: "passed", video: "video/VP8", audio: "audio/opus", framesDecoded: 5, samplesReceived: 1440,
    decoder: null, powerEfficientDecoder: null, tracksEnded: true, peersClosed: true,
  });
  assert.equal(peers.filter(peer => peer.signalingState === "closed").length, 4);
  assert.equal(tracks.filter(track => track.readyState === "ended").length, 4);
});

test("ordinary H.264 negotiates independently of the strict Constrained Baseline call", async () => {
  const video = {mimeType: "video/H264", sdpFmtpLine: "private=hidden; profile-level-id=4D001F;packetization-mode=1"};
  const {context} = fixture({video});
  await assert.rejects(context.loopback("H264"), {name: "NotSupportedError"});
  const evidence = await context.loopback("H264", undefined, {constrainedBaseline: false});
  assert.deepEqual({...evidence}, {
    video: "video/H264", audio: "audio/opus", profileLevelId: "4d001f", packetizationMode: 1,
    framesDecoded: 5, samplesReceived: 1440, decoder: null, powerEfficientDecoder: null,
    peersClosed: true, tracksEnded: true,
  });
  for (const invalid of [{framesDecoded: 0}, {decoded: {mimeType: "video/VP8"}}]) {
    const {context: stalled} = fixture({video, ...invalid});
    await assert.rejects(stalled.loopback("H264", undefined, {constrainedBaseline: false}), /stalled/);
  }
});

test("strict H.264 rejects a mismatched negotiated profile", async () => {
  const video = {mimeType: "video/H264", sdpFmtpLine: "packetization-mode=1;profile-level-id=42e01f"};
  const decoded = {mimeType: "video/H264", sdpFmtpLine: "packetization-mode=1;profile-level-id=4d001f"};
  const {context} = fixture({video});
  assert.equal((await context.loopback("H264")).profileLevelId, "42e01f");
  const mismatch = fixture({video, decoded});
  await assert.rejects(mismatch.context.loopback("H264"), /Unexpected negotiated/);
});

test("cancelling a stalled negotiation releases live peers and skips later work", async () => {
  const {context, peers, tracks} = fixture();
  const cancel = new AbortController();
  context.RTCPeerConnection.prototype.setLocalDescription = () => {
    cancel.abort();
    return new Promise(() => {});
  };
  const results = {};
  await run(cancel.signal, (name, result) => results[name] = result, {
    "webrtc-vp8": signal => context.loopback("VP8", signal),
    later: () => ({}),
  });
  assert.deepEqual(results, {"webrtc-vp8": {status: "cancelled", reason: "AbortError"}});
  assert.equal(peers.filter(peer => peer.signalingState === "closed").length, 2);
  assert.equal(tracks.filter(track => track.readyState === "ended").length, 2);
});

test("timeout, partial teardown and synchronous failure cannot pass or leak exception text", async () => {
  const results = {};
  await run(new AbortController().signal, (name, result) => results[name] = result, {
    stalled: () => new Promise(() => {}),
    "webrtc-vp8": () => ({peersClosed: true, tracksEnded: false}),
    failure: () => { throw new Error("private network details"); },
    next: () => ({seconds: 0.3}),
  }, 5);
  assert.deepEqual(results, {
    stalled: {status: "failed", reason: "TimeoutError"},
    "webrtc-vp8": {status: "failed", peersClosed: true, tracksEnded: false},
    failure: {status: "failed", reason: "Error"},
    next: {status: "passed", seconds: 0.3},
  });
});

test("the default checks require a presented post-seek frame and advance past a failed MSE append", async t => {
  const removed = [];
  const element = new EventTarget();
  let time = 0.3;
  const times = [1, 1.2];
  Object.defineProperty(element, "currentTime", {
    get() { return time; },
    set(value) { time = value; element.dispatchEvent(new Event("seeked")); },
  });
  Object.assign(element, {
    videoWidth: 320, webkitDecodedFrameCount: 8, webkitAudioDecodedByteCount: 64,
    getVideoPlaybackQuality() { return {totalVideoFrames: 8}; },
    requestVideoFrameCallback(fn) { queueMicrotask(() => fn(0, {mediaTime: times.shift()})); },
    cancelVideoFrameCallback() {},
    play() {}, pause() {}, removeAttribute() {}, load() {}, remove() { removed.push(this); },
  });
  const {context} = fixture();
  context.document = {createElement: () => element, body: {append() {}}};
  const globals = {
    playClear: context.playClear, loopback: context.loopback, delay: () => new Promise(() => {}),
    decodeAudio: async () => { throw new DOMException("Unsupported", "NotSupportedError"); },
    fetch: async () => ({arrayBuffer: async () => new ArrayBuffer(8)}),
    MediaSource: class extends Blob {
      constructor() {
        super();
        const events = new EventTarget();
        this.addEventListener = events.addEventListener.bind(events);
        queueMicrotask(() => events.dispatchEvent(new Event("sourceopen")));
      }
      addSourceBuffer() {
        const buffer = new EventTarget();
        buffer.appendBuffer = () => { throw new DOMException("Failed", "InvalidStateError"); };
        return buffer;
      }
    },
  };
  for (const [name, value] of Object.entries(globals)) {
    const previous = Object.getOwnPropertyDescriptor(globalThis, name);
    t.after(() => previous ? Object.defineProperty(globalThis, name, previous) : delete globalThis[name]);
    globalThis[name] = value;
  }
  const results = {};
  await run(new AbortController().signal, (name, result) => results[name] = result);
  assert.deepEqual(results["progressive-mp4-seek"], {
    status: "passed", before: 0.3, after: 1, presentedAt: 1.2, framesDecoded: 8, audioBytesDecoded: 64,
  });
  assert.deepEqual(results["mse-adts"], {status: "failed", reason: "InvalidStateError"});
  assert.equal(results["webrtc-h264-platform"].reason, "NotSupportedError");
  assert.equal(results["webrtc-vp8"].status, "passed");
  assert.equal(removed.length, 3);
});

test("Web Audio requires decoded samples on both channels", async () => {
  const {context} = fixture();
  context.fetch = async () => ({arrayBuffer: async () => new ArrayBuffer(0)});
  for (const silent of [0, 1, -1]) {
    context.OfflineAudioContext = class {
      async decodeAudioData() {
        return {duration: 2, numberOfChannels: 2, length: 88200,
          getChannelData: channel => [channel === silent ? 0 : 0.25]};
      }
    };
    const check = context.decodeAudio("/native-audio.aac");
    if (silent < 0) assert.equal((await check).channels, 2);
    else await assert.rejects(check, /Missing decoded AAC samples/);
  }
});
