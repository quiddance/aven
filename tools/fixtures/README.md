# Protected-media fixtures

`encrypted-h264.mp4` and `encrypted-aac.mp4` are Chromium's `media/test/data/bear-640x360-v_frag-cenc.mp4` and `bear-640x360-a_frag-cenc.mp4` from revision `6449d9f9a6a906edff724b7b220199b3fde4615c`. They use the public test key in `media/test/data/eme_player_js/globals.js`. The samples are described in Chromium's `media/test/data/README.md`; the Chromium license is preserved in `CHROMIUM-LICENSE`.

The local-only HTML fixture tests actual CENC H.264 video and AAC audio decryption/decoding through the standard Clear Key key system and MediaSource. It does not contain or test a Widevine binary, license server, subscription account, or commercial streaming service. It prohibits distinctive identifiers and persistent DRM state, and uses muted playback without weakening autoplay policy.

SHA-256:
- `encrypted-h264.mp4`: `2a49e1a5fb287bd427d6528a28bb6f7925100b746df704de5f5897b676c9e2cc`
- `encrypted-aac.mp4`: `a01672328cadca11f9a731682d993661d99056bdff5156de39fbdddda6e77c8f`

## Tab media fixture — 8 November 2026

`tab-media.html` is independently authored Aven test code. It synthesizes a ten-second PCM WAV tone in JavaScript and generates video from a canvas capture stream. It tests per-tab audio/video classification, mute, pause/resume, Media Session next/previous handlers, and player removal without downloaded media, DRM, service accounts, or proprietary assets. See [tab media behavior](../../docs/UI_BEHAVIOR.md#playback-controls-and-picture-in-picture) for the current controls.

On 9 November 2026, `tools/smoke.py` adopted Chromium's `--mute-audio` switch for fixture runs. The switch zeroes PCM samples at audio output, so the tab mute and playback checks can still exercise their normal paths. See the [audio service at Aven's pinned Chromium revision](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/services/audio/sync_reader.cc).

## PiP fixture — 8 November 2026

`pip.html` is independently authored Aven test code. It records its own canvas and oscillator into a local video blob, opens standard Document PiP, and connects two local WebRTC peers without a service account or third-party media. Its microphone/hang-up/chat elements exercise preservation of the live meeting page. The device-permission check uses Chromium's fake audio/video devices while retaining Aven's explicit permission sheet; it does not open real hardware or bypass the site's permission decision. See [Picture in Picture](../../docs/UI_BEHAVIOR.md#playback-controls-and-picture-in-picture) for the current behavior.

## Extension action fixtures — 8 November 2026

`extensions/popup` and `extensions/button` are independently authored, local Manifest V3 extensions with no declared permissions, host permissions, network resources, or third-party assets. Their small solid-color PNG icons are generated from Aven-authored pixel data. The popup fixture reads its own manifest and action badge using Chromium's extension APIs and requests a content-sized view. The button fixture changes its tab-specific badge from its `action.onClicked` handler. `tools/smoke.py` loads them through Chromium's standard `--load-extension` switch only in the disposable smoke profile; they stay in disposable smoke profiles and outside the Aven bundle. The command-line switch loads fixtures in each smoke profile, so profile isolation checks compare independent per-tab badge state rather than assuming another profile has no installed fixtures.

## Blocking-report fixture — 8 November 2026

The existing local ad/tracker fixture now assigns a fresh document identifier to each result. The browser harness verifies exact per-category blocked-request totals, reload/new-document resets, fragment-navigation retention, and independent tabs/profiles, while retaining the cross-site-frame and redirect cases. Overlapping category attribution is also tested with independently authored in-memory filter rules in the Rust adapter. No advertising/analytics service is contacted and the fixture uses disposable browser data.
