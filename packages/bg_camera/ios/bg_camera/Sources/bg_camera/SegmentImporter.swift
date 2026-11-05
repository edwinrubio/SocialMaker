import AVFoundation
import CoreImage

enum ImportError: LocalizedError {
  case noVideo
  case failed(String)

  var errorDescription: String? {
    switch self {
    case .noVideo: return "The file has no video"
    case .failed(let reason): return "Cannot convert the video: \(reason)"
    }
  }
}

/// Converts a video (e.g. from the gallery) to the recording's format: the
/// output size filled edge to edge, at most the recording's frame rate,
/// H.264 + AAC like `SegmentWriter`, so it merges with recorded fragments.
enum SegmentImporter {
  static func importVideo(
    _ source: URL, width: Int, height: Int, frameRate: Int, bitRate: Int,
    completion: @escaping (Result<RecordedSegment, Error>) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      completion(
        Result {
          try convert(source, width: width, height: height, frameRate: frameRate, bitRate: bitRate)
        })
    }
  }

  private static func convert(
    _ source: URL, width: Int, height: Int, frameRate: Int, bitRate: Int
  ) throws -> RecordedSegment {
    let asset = AVURLAsset(url: source)
    guard let videoTrack = asset.tracks(withMediaType: .video).first else { throw ImportError.noVideo }

    let reader = try AVAssetReader(asset: asset)
    let videoOutput = AVAssetReaderTrackOutput(
      track: videoTrack,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    videoOutput.alwaysCopiesSampleData = false
    reader.add(videoOutput)
    // Decoded to the microphone's PCM format; the writer encodes it to AAC.
    let audioOutput = asset.tracks(withMediaType: .audio).first.map {
      AVAssetReaderTrackOutput(
        track: $0,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM,
          AVSampleRateKey: 44_100,
          AVNumberOfChannelsKey: 1,
          AVLinearPCMBitDepthKey: 16,
          AVLinearPCMIsFloatKey: false,
          AVLinearPCMIsBigEndianKey: false,
          AVLinearPCMIsNonInterleaved: false,
        ])
    }
    if let audioOutput { reader.add(audioOutput) }

    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("segment_\(UUID().uuidString).mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoInput = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: SegmentWriter.videoSettings(width: width, height: height, bitRate: bitRate))
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
      ])
    writer.add(videoInput)
    let audioInput = audioOutput.map { _ in
      AVAssetWriterInput(mediaType: .audio, outputSettings: SegmentWriter.audioSettings)
    }
    if let audioInput { writer.add(audioInput) }

    guard reader.startReading() else {
      throw ImportError.failed(reader.error?.localizedDescription ?? "unreadable")
    }
    guard writer.startWriting() else {
      throw ImportError.failed(writer.error?.localizedDescription ?? "cannot write")
    }
    let start = videoTrack.timeRange.start
    writer.startSession(atSourceTime: start)

    let context = CIContext(options: [.cacheIntermediates: false])
    let orientation = Self.orientation(of: videoTrack.preferredTransform)
    let frame = CGRect(x: 0, y: 0, width: width, height: height)
    // Frames closer than this are skipped, so a 60 fps clip records at 30.
    let minGap = CMTimeMultiplyByFloat64(CMTime(value: 1, timescale: CMTimeScale(frameRate)), multiplier: 0.9)
    var lastTime: CMTime?
    var failure: String?

    let group = DispatchGroup()
    group.enter()
    videoInput.requestMediaDataWhenReady(on: DispatchQueue(label: "bg_camera.import.video")) {
      while videoInput.isReadyForMoreMediaData {
        guard let sample = videoOutput.copyNextSampleBuffer() else {
          videoInput.markAsFinished()
          group.leave()
          return
        }
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        if let lastTime, time - lastTime < minGap { continue }
        var output: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output
        else { continue }
        let upright = CIImage(cvPixelBuffer: pixels).oriented(orientation)
        let image = upright.transformed(
          by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
        context.render(image.aspectFilled(to: frame), to: output)
        if adaptor.append(output, withPresentationTime: time) {
          lastTime = time
        } else {
          failure = writer.error?.localizedDescription ?? "frame rejected"
          reader.cancelReading()
        }
      }
    }
    if let audioOutput, let audioInput {
      group.enter()
      audioInput.requestMediaDataWhenReady(on: DispatchQueue(label: "bg_camera.import.audio")) {
        while audioInput.isReadyForMoreMediaData {
          guard let sample = audioOutput.copyNextSampleBuffer() else {
            audioInput.markAsFinished()
            group.leave()
            return
          }
          audioInput.append(sample)
        }
      }
    }
    group.wait()

    guard reader.status != .failed, failure == nil, let lastTime else {
      writer.cancelWriting()
      try? FileManager.default.removeItem(at: url)
      throw ImportError.failed(failure ?? reader.error?.localizedDescription ?? "no frames")
    }
    // The last frame lasts one frame.
    let end = lastTime + CMTime(value: 1, timescale: CMTimeScale(frameRate))
    writer.endSession(atSourceTime: end)
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else {
      try? FileManager.default.removeItem(at: url)
      throw ImportError.failed(writer.error?.localizedDescription ?? "cannot finish")
    }
    return RecordedSegment(
      url: url,
      durationMs: Int((CMTimeGetSeconds(end - start) * 1000).rounded()),
      thumbnailURL: SegmentWriter.writeThumbnail(for: url))
  }

  /// How to turn the stored frames upright, from the track's transform
  /// (phone videos are stored landscape and rotated on playback).
  private static func orientation(of transform: CGAffineTransform) -> CGImagePropertyOrientation {
    switch (transform.a, transform.b, transform.c, transform.d) {
    case (0, 1, -1, 0): return .right
    case (0, -1, 1, 0): return .left
    case (-1, 0, 0, -1): return .down
    default: return .up
    }
  }
}
