// Validate Apple framework decode on a local clear H.264/AAC MP4. No player or network access.
import AVFoundation
import VideoToolbox
import os

struct DecodeFailure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

func require(_ ok: Bool, _ message: String) throws {
    if !ok { throw DecodeFailure(message) }
}

func samples(
    _ asset: AVAsset, type: AVMediaType, codec: FourCharCode, output: [String: Any]?,
    consume: (CMSampleBuffer, CMFormatDescription) throws -> Void
) async throws {
    guard let track = try await asset.loadTracks(withMediaType: type).first,
        let format = try await track.load(.formatDescriptions).first, format.mediaSubType.rawValue == codec
    else { throw DecodeFailure("Expected \(type.rawValue) codec \(codec)") }
    let reader = try AVAssetReader(asset: asset)
    let stream = AVAssetReaderTrackOutput(track: track, outputSettings: output)
    try require(reader.canAdd(stream), "Cannot attach track")
    reader.add(stream)
    try require(reader.startReading(), "Cannot read media")
    while let buffer = stream.copyNextSampleBuffer() {
        guard buffer.numSamples > 0, buffer.dataBuffer != nil else { continue }
        try consume(buffer, format)
    }
    try require(reader.status == .completed, "Incomplete track")
}

@main
struct NativeMediaProbe {
    static func main() async {
        do {
            try await verify()
        } catch {
            print("Native media check failed — \(error)")
            exit(1)
        }
    }

    static func verify() async throws {
        guard CommandLine.arguments.count == 2 else { throw DecodeFailure("Pass one local H.264/AAC MP4") }
        let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        let frames = OSAllocatedUnfairLock(initialState: 0)
        var session: VTDecompressionSession?
        defer { if let session { VTDecompressionSessionInvalidate(session) } }
        try await samples(asset, type: .video, codec: kCMVideoCodecType_H264, output: nil) { sample, trackFormat in
            if session == nil {
                let format = sample.formatDescription ?? trackFormat
                let status = VTDecompressionSessionCreate(
                    allocator: nil, formatDescription: format, decoderSpecification: nil,
                    imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &session)
                try require(status == noErr, "VideoToolbox session error \(status)")
            }
            guard let session else { throw DecodeFailure("Missing video session") }
            let status = VTDecompressionSessionDecodeFrame(
                session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
            ) { result, _, image, _, _ in
                if result == noErr, image != nil { frames.withLock { $0 += 1 } }
            }
            try require(status == noErr, "H.264 decode error \(status)")
        }
        guard let session else { throw DecodeFailure("Missing video track") }
        try require(VTDecompressionSessionFinishDelayedFrames(session) == noErr, "Cannot flush video")
        try require(VTDecompressionSessionWaitForAsynchronousFrames(session) == noErr, "Incomplete video")
        var hardware: Unmanaged<CFTypeRef>?
        let query = VTSessionCopyProperty(
            session, key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, allocator: nil,
            valueOut: &hardware)
        let accelerated =
            query == noErr ? String(describing: hardware?.takeRetainedValue() as? Bool ?? false) : "unknown"
        let count = frames.withLock { $0 }
        var pcm = 0
        try await samples(
            asset, type: .audio, codec: kAudioFormatMPEG4AAC, output: [AVFormatIDKey: kAudioFormatLinearPCM]
        ) { sample, _ in
            try require(sample.formatDescription?.mediaSubType.rawValue == kAudioFormatLinearPCM, "Expected PCM")
            pcm += sample.numSamples
        }
        try require(count > 0 && pcm > 0, "No decoded samples")
        print("VideoToolbox H.264 frames \(count), hardware \(accelerated), AVFoundation PCM samples \(pcm)")
    }
}
