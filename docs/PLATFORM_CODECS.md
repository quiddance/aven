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
