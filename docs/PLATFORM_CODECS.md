# Playback with platform codecs

## macOS decision

Keep H.264 and AAC playback enabled for the current release. Leave the current GN configuration unchanged until a candidate without the bundled decoders passes equivalent playback tests. No codec packs, CDMs or third-party plug-ins are installed. Widevine remains disabled.

The findings below use the [macOS pin](../platforms/macos/chromium/lock.json) at Chromium 159.0.8154.113, reviewed on 20 December 2026. Paths refer to the upstream tree at d5259508ce2741a8a95a777bc5322901f84ffbf2.

- [Decoder order](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/media/renderers/default_decoder_factory.cc) puts available accelerated video decoders ahead of the FFmpeg video decoder. The [Mac implementation](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/media/gpu/mac/video_toolbox_video_decoder.cc) checks VideoToolbox hardware support and GPU workarounds for H.264 Baseline through High. Decoder selection can change with hardware, streams and acceleration settings.
- For audio, FFmpeg appears before the external audio decoder. Chromium's [AudioToolbox adapter](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/media/filters/mac/audio_toolbox_audio_decoder.cc) limits AAC to xHE-AAC and assumes its codec configuration in the converter. The [Mac GPU media client](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/media/mojo/services/gpu_mojo_media_client_mac.cc) also exposes that profile. Extending the acceptance predicate alone would reach an incompatible converter.
- [Type support](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/media/base/supported_types.cc) gates both H.264 and AAC on proprietary codec support. Switching it off can prevent selection even on a capable Mac. Disabling FFmpeg video decoders is broader than H.264 and does not solve audio or establish what is in the binary. See [Chromium media options](https://www.chromium.org/audio-video/).

## Native capability check

From the root of a macOS checkout, run the following with Xcode and an existing FFmpeg development installation. The local fixture is one second of grey video and silence. Keep the probe and fixture outside the app.

~~~sh
mkdir -p .local/media-check
ffmpeg -nostdin -y -v error -f lavfi -i 'color=c=gray:s=320x180:r=24:d=1' -f lavfi -i 'anullsrc=r=48000:cl=stereo:d=1' -c:v libx264 -profile:v main -pix_fmt yuv420p -c:a aac -profile:a aac_low -movflags +faststart .local/media-check/test.mp4
swiftc -parse-as-library tools/tests/NativeMediaProbe.swift -o .local/media-check/probe
.local/media-check/probe .local/media-check/test.mp4
~~~

On the Apple silicon test host [VideoToolbox](https://developer.apple.com/documentation/videotoolbox/vtdecompressionsession) returned 24 hardware-decoded frames. [AVAssetReader](https://developer.apple.com/documentation/avfoundation/avassetreadertrackoutput) returned 48,000 PCM samples. This establishes OS capability for that input. Chromium's actual decoder choice still needs per-stream verification. The Aven history smoke suite uses the existing local Clear Key MSE fixture for H.264 and AAC and checks Widevine exclusion.

## Migration experiment

1. On a separate experimental build, log decoder names and fallback reasons locally for synthetic streams. Compare accelerator on and off. Keep the current release build usable throughout the experiment.
2. Extend the Mac Mojo audio configuration, AudioToolbox format setup and decoder selection for LC and HE profiles. Validate AudioSpecificConfig, ADTS, channel layout, rate changes, seek, reset, priming, end-of-stream and gapless playback. Use the platform video path where supported and check the software-only case explicitly.
3. Compare an upstream Chromium FFmpeg configuration that excludes the target decoders while retaining the required containers, parsers and types. Inspect actual build inputs and linked components. Merely preferring an OS decoder at runtime can leave bundled code in the product. Verify distribution terms separately.
4. Gate any change on progressive MP4, seeking, adaptive MediaSource, Clear Key, HLS, video conferencing and regression coverage for VP9, AV1, Opus and audio-only media. Include unsupported and older hardware. Do not silently advertise playback that fails to decode.

## Portability

Use one playback test matrix and each platform's existing media stack. The other platforms below are research targets, unqualified in this test.

| System | Candidate path | Important limit |
| --- | --- | --- |
| Windows | [Media Foundation](https://learn.microsoft.com/en-us/windows/win32/medfound/supported-media-formats-in-media-foundation) and Chromium D3D video decode | Probe installed transforms, missing media features, virtual machines and devices without acceleration. Verify ordinary AAC routing separately. |
| Linux | [VA-API](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/gpu/vaapi.md) for hardware video plus an explicitly supported distribution media stack | No universal installed H.264 or AAC provider. Verify driver, sandbox and library ABI compatibility. |
| iPhone and iPad | Existing WebKit host and system media frameworks | Qualify on real devices with OS-specific playback policy. |
| Android | [MediaCodec](https://developer.android.com/media/platform/supported-formats) through Chromium's Android media client | Probe profiles and levels by device and test decoder failures. |

No platform's API availability alone establishes distribution rights. The release review still applies.

## Windows qualification

**Open, QUI-179, 23 December 2026.** The isolated Windows ARM64 Aven
159.0.8154.113 baseline returned `NotSupportedError` for MP4, ADTS, MediaSource
ADTS and WebRTC H.264 Constrained Baseline. Web Audio returned `EncodingError`
for both files. VP8 and Opus loopback passed. These are muted results **before**
the engine change. Aven `ac9d456a` did not enable proprietary format signaling
in the Windows template. The result does not establish hardware availability.

### Windows candidate

[Windows GN arguments](../platforms/windows/args.gn) enable format signaling
while keeping Chromium-branded FFmpeg, disabling FFmpeg video decoding,
OpenH264 and WebRTC's bundled H.264 path, and excluding Widevine.
[Desktop staging](../platforms/desktop/build.py) checks the pin and
[validates the arguments and nested dependency](../tools/platform_codecs.py).
The protected settings must each be a single literal assignment. Stale values,
duplicates and expressions fail before the engine checkout changes. For the first stage, retain the reviewed
toolchain inputs and regenerate `args.gn` from the template without
`--preserve-gn-args`. Inspect effective GN arguments, generated codec lists
and linked components before qualification. Do not add codec packs or CDMs.

The [shared Chromium patch](../platforms/desktop/chromium/platform_codecs.patch)
uses the existing Aven macOS Web Audio worker and sandboxed Mojo decoder path
for both clients. The [FFmpeg patch](../platforms/desktop/chromium/ffmpeg-adts.patch)
only adds ADTS framing and metadata to the Chromium configuration. Both
platform adapters accept raw AAC access units and use the same ADTS header
validation. The [Windows patch](../platforms/windows/chromium/platform_codecs.patch)
requires an activatable Media Foundation AAC transform, keeps the Windows
version check for xHE-AAC and requires a successful D3D H.264 profile and
resolution query. The pinned Chromium renderer populates the D3D profile
cache through its optional HEVC discovery path. Machines with disabled or
missing D3D decoding have no H.264 software fallback here. VP8 remains available
for peers supporting it. The Windows WebRTC encoder still requires an advertised
hardware profile. Chromium's Windows Constrained Baseline feature gate remains
off by default and its driver exclusions apply. Keep the strict call result
separate from ordinary MP4 playback.

**Implementation sources, 23 December 2026.** Aven `ac9d456a` macOS codec
patches and platform build tools, [Chromium d5259508](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/)
(`media/filters/win/media_foundation_audio_decoder.cc`,
`media/gpu/windows/supported_profile_helpers.cc`,
`media/mojo/services/gpu_mojo_media_client_win.cc`,
`content/renderer/media/render_media_client.cc` and Blink peer connection
factories), and [Chromium FFmpeg 69fcec93](https://chromium.googlesource.com/chromium/third_party/ffmpeg/+/69fcec9338cdd9f1c48ee80851c2edbb337328b7/)
(Chromium configuration and ADTS demuxer). The patches apply to the pinned
media sources. [Host tests](../tools/tests/test_platform_media.py) cover
argument conflicts, dependency drift, repeat application and AAC framing.
The pinned GN parser accepted the ARM64 and x64 argument templates and patched
build files. Both patched Chromium-branded Windows FFmpeg configurations
enable the ADTS demuxer with AAC and H.264 decoder flags off. Neither generated
codec list registers those decoders. In WebRTC `e4a7ca72`,
`modules/video_coding/BUILD.gn` gates OpenH264 on `rtc_use_h264`, set to false.
The D3D and supported-type unit tests in the Windows patch still need a
Windows test build.

### ARM64 playback results on 23 December 2026

The Mac host rebuilt Chromium 159.0.8154.113 for Windows ARM64 from the
`4f347138` Aven baseline with the QUI-179 codec changes. The six subsequent
Windows parity merges were excluded to isolate the engine change. The build
receipt SHA-256 starts with `ff60910f4db5`. The corresponding `chrome.dll`,
`media.dll` and `ffmpeg.dll` hashes start with `704bdd0ab9ae`, `9b35bed4baae`
and `75a3d1984d14`. GN generation succeeded and a repeat Ninja run had no work.

We ran the WinUI browser in disposable profiles on Windows 11 Pro build
26300 with Parallels WDDM 20.18.2710.58756. A guest loopback server supplied
the repository fixtures and handled byte ranges. We repeated the eight muted
checks with accelerated video decoding and encoding disabled. Both runs passed
the same five checks.

| Check | Default | Video acceleration disabled |
| --- | --- | --- |
| Progressive ADTS | Clock advanced | Clock advanced |
| Web Audio from MP4 | 89,088 samples/channel | 89,088 samples/channel |
| Web Audio from ADTS | 92,160 samples/channel | 92,160 samples/channel |
| MediaSource ADTS | Two appends, 1.81 s | Two appends, 1.81 s |
| VP8 and Opus loopback | 3 frames, 13,920 samples | 3 frames, 14,880 samples |
| MP4 seek | No video frame | No video frame |
| H.264 Constrained Baseline loopback | `NotSupportedError` | `NotSupportedError` |
| Any H.264 profile loopback | `NotSupportedError` | `NotSupportedError` |

Both Web Audio files yielded nonzero stereo PCM. The VP8 calls ended their
tracks and closed both peers. A third run instrumented the MP4 failure.
Playback ended at 2.021 seconds with zero width and zero video frames, before
the fixture could seek. The site reported no H.264 support for `avc1.42E01E`.
All runs accepted cancellation on a second attempt and exited normally.

A separate host-built ARM64 probe activated the installed AAC and software
H.264 Media Foundation transforms outside the browser. The D3D11 video
device advertised **zero decoder profiles**. The candidate has no software
H.264 path. Activation alone does not show that a sandboxed browser can use
the transform. The linked FFmpeg library returned a decoder for MP3 and none
for AAC or H.264. This leaves H.264 playback on systems without D3D profiles
unresolved. Hardware H.264 playback, seeking and calls still need a machine
advertising the required capabilities.

### Run the local checks

1. Use a host-built Windows candidate in an isolated guest. Verify its exact
   executable, loaded libraries and disposable profile. Record the build receipt,
   architecture, Windows build, installed media features, GPU and acceleration
   setting. Leave the installed browser and personal profile alone.
2. From the matching source tree **inside the guest**, run
   `python -B tools/media_probe.py`. Open the printed loopback URL in the
   candidate. Keep the tab visible and choose **Run muted checks**.
3. Save the displayed JSON alongside the build record. Compare ARM64 and x64,
   acceleration enabled and disabled, and a system missing media features.
   Record actual decoder selection or fallback from candidate diagnostics when
   available. Leave unknown values open. Do not save SDP, ICE addresses or
   unrelated tab data.
4. Run again and choose **Cancel** during negotiation. Check focus, keyboard
   and pointer operation, Narrator and reduced motion. Close the disposable
   candidate and stop the fixture server with Ctrl+C. Verify retirement and
   remove owned test data per [platform development](PLATFORM_DEVELOPMENT.md#build-cleanup).

Each check has a 15-second deadline. A failure leaves later checks available.
The MP4 check requires forward seeking and presentation of a subsequent video
frame. Decoded frame and audio byte counters can be unavailable. ADTS playback
checks clock progress. Offline Web Audio checks both files for nonzero stereo
PCM. Two MediaSource appends exercise incremental ADTS playback at one bitrate.
The local calls independently check H.264 Constrained Baseline
(`webrtc-h264`), any mutually supported H.264 profile
(`webrtc-h264-platform`) and VP8. Each requires negotiated inbound video and
Opus, decoded frames, received audio samples, closed peers and ended synthetic
source tracks. The platform case was added after the baseline run. It cannot
satisfy the strict case. When available, the report includes the negotiated
H.264 profile-level ID and packetization mode. Decoder and power-efficiency
fields alone cannot establish physical acceleration.

**Remaining release evidence** includes x64, physical ARM64 hardware, systems missing media features,
adaptive video with rendition changes, audible output and synchronization across
tab switches, physical consent and capture release, real calling services, and
separate distribution review. Muted tests do not exercise those paths. Widevine
and commercial protected playback remain outside this check.

**Sources and host tests.** The behavior comes from QUI-179 and Aven's
[macOS smoke entry](../platforms/macos/Sources/AvenUI/EngineSmokePlayback.swift),
reviewed at `ac9d456a` on 23 December 2026. The
[server](../tools/media_probe.py) serves the
[shared fixture](../tools/fixtures/protected-media.html), its
[probe module](../tools/fixtures/media-probe.mjs) and only Aven's existing
[clear test media](PROVENANCE.md#macos-system-codecs-20-december-2026).
`python3 -B -m unittest tools.tests.test_media_probe` checks HTTP isolation and
ranges. `node --test tools/tests/media_probe.test.mjs` checks orchestration and
teardown using simulated browser APIs. Neither runs the Windows renderer.
