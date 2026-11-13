import AVFoundation
import UIKit

struct RecordedSegment {
  let url: URL
  let durationMs: Int
  let thumbnailURL: URL?
}

/// What one `append` call did with its frame.
enum AppendResult {
  enum SkipReason { case notReady, status, timestamp, rejected }
  case appended
  case skipped(SkipReason)
}

/// Writes one recorded fragment (H.264 + AAC) to a temporary .mp4.
/// Video comes from the pipeline queue and audio from its own queue, so every
/// call is serialized with `lock`.
final class SegmentWriter {
  private let lock = NSLock()
  private let writer: AVAssetWriter
  private let videoInput: AVAssetWriterInput
  private let audioInput: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor
  /// Set when the first video frame arrives; the writer session starts there
  /// so the heavy `startWriting()` can run before any frame exists.
  private var startTime = CMTime.invalid
  private var lastVideoTime = CMTime.invalid
  private var sessionStarted = false
  private var wroteVideo = false
  /// Where the written audio ends; a later sample means audio was lost.
  private var audioEnd: CMTime?
  /// Diagnostics: why frames did or didn't reach the file. Under `lock`.
  private var appended = 0
  private var skippedNotReady = 0
  private var skippedStatus = 0
  private var skippedTimestamp = 0
  private var rejected = 0
  private var audioAppended = 0
  private var audioSkipped = 0
  /// The thumbnail is written from the first appended frame while recording,
  /// so `finish` doesn't decode the finished .mp4 before answering.
  /// `thumbnailLock` (not `lock`) guards the two fields below: the write
  /// lands on a background queue and must never wait on the writer.
  private let thumbnailLock = NSLock()
  private var thumbnailURL: URL?
  /// Set by `cancel` or a failed fragment; a write landing later deletes
  /// its own file.
  private var thumbnailDiscarded = false
  private let thumbnailGroup = DispatchGroup()

  init(width: Int, height: Int, bitRate: Int) throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("segment_\(UUID().uuidString).mp4")
    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

    videoInput = AVAssetWriterInput(
      mediaType: .video, outputSettings: Self.videoSettings(width: width, height: height, bitRate: bitRate))
    videoInput.expectsMediaDataInRealTime = true
    adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)

    audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
    audioInput.expectsMediaDataInRealTime = true

    writer.add(videoInput)
    writer.add(audioInput)
    guard writer.startWriting() else {
      throw writer.error ?? CameraError.cannotAddInput
    }
  }

  /// Every fragment's format; imported videos use it too so all merge.
  static func videoSettings(width: Int, height: Int, bitRate: Int) -> [String: Any] {
    [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: bitRate,
        // High profile compresses visibly better than the baseline default
        // at the same bit rate.
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      ],
    ]
  }

  static let audioSettings: [String: Any] = [
    AVFormatIDKey: kAudioFormatMPEG4AAC,
    AVSampleRateKey: 44_100,
    AVNumberOfChannelsKey: 1,
    AVEncoderBitRateKey: 96_000,
  ]

  /// Returns whether at least one video frame has been written so far.
  @discardableResult
  func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime) -> Bool {
    append(buffer, at: time)
    return hasVideo
  }

  /// False once the encoder died (say, revoked while the app was in the
  /// background): a prepared writer in that state would skip every frame.
  var isUsable: Bool {
    lock.lock()
    defer { lock.unlock() }
    return writer.status == .writing
  }

  /// Raw `AVAssetWriter.Status`, for diagnostics.
  var writerStatus: Int {
    lock.lock()
    defer { lock.unlock() }
    return writer.status.rawValue
  }

  var hasVideo: Bool {
    lock.lock()
    defer { lock.unlock() }
    return wroteVideo
  }

  /// One-line counters for the pipeline's diagnostics.
  var stats: String {
    lock.lock()
    defer { lock.unlock() }
    return statsLocked
  }

  /// Caller holds `lock`.
  private var statsLocked: String {
    "appended \(appended), skipped notReady/status/timestamp = "
      + "\(skippedNotReady)/\(skippedStatus)/\(skippedTimestamp), rejected \(rejected), "
      + "audio appended \(audioAppended) skipped \(audioSkipped)"
  }

  /// Appends [buffer] and says whether this very frame reached the file.
  @discardableResult
  func append(_ buffer: CVPixelBuffer, at time: CMTime) -> AppendResult {
    lock.lock()
    defer { lock.unlock() }
    guard writer.status == .writing else {
      skippedStatus += 1
      // A writer that left `.writing` never recovers; say why once.
      if skippedStatus == 1 || skippedStatus % 60 == 0 {
        DiagnosticLog.log(
          "status skip: \(skippedStatus) skipped so far, writer status \(writer.status.rawValue), "
            + "error \(String(describing: writer.error))")
      }
      return .skipped(.status)
    }
    guard videoInput.isReadyForMoreMediaData else {
      skippedNotReady += 1
      // A stalled encoder is the prime suspect for fragments cut short;
      // log the first stall and then every 60 so the file stays small.
      if skippedNotReady == 1 || skippedNotReady % 60 == 0 {
        DiagnosticLog.log(
          "input not ready: \(skippedNotReady) skipped so far, status \(writer.status.rawValue), "
            + "error \(String(describing: writer.error))")
      }
      return .skipped(.notReady)
    }
    if !sessionStarted {
      writer.startSession(atSourceTime: time)
      startTime = time
      lastVideoTime = time
      sessionStarted = true
    }
    // Timestamps must increase: after the cameras swap, the other camera's
    // first frame can be no later than the last one written, and appending
    // it fails the whole fragment.
    guard !wroteVideo || time > lastVideoTime else {
      skippedTimestamp += 1
      return .skipped(.timestamp)
    }
    guard adaptor.append(buffer, withPresentationTime: time) else {
      rejected += 1
      DiagnosticLog.log("video frame rejected: \(String(describing: writer.error))")
      return .skipped(.rejected)
    }
    appended += 1
    lastVideoTime = time
    if !wroteVideo {
      wroteVideo = true
      startThumbnail(from: buffer)
    }
    return .appended
  }

  /// Copies [buffer] (already upright and mirrored) on the caller's thread,
  /// so the pool can reuse it, then encodes the JPEG off the frame queue.
  private func startThumbnail(from buffer: CVPixelBuffer) {
    thumbnailGroup.enter()
    guard let image = ImageWriting.cgImage(from: buffer) else {
      thumbnailGroup.leave()
      return
    }
    let url = Self.thumbnailURL(for: writer.outputURL)
    DispatchQueue.global(qos: .utility).async { [self] in
      let written = ImageWriting.writeThumbnail(image, to: url)
      thumbnailLock.lock()
      if thumbnailDiscarded {
        try? FileManager.default.removeItem(at: url)
      } else {
        thumbnailURL = written
      }
      thumbnailLock.unlock()
      thumbnailGroup.leave()
    }
  }

  private static func thumbnailURL(for video: URL) -> URL {
    video.deletingPathExtension().appendingPathExtension("jpg")
  }

  private func discardThumbnail() {
    thumbnailLock.lock()
    thumbnailDiscarded = true
    thumbnailURL = nil
    thumbnailLock.unlock()
    try? FileManager.default.removeItem(at: Self.thumbnailURL(for: writer.outputURL))
  }

  func appendAudio(_ sample: CMSampleBuffer) {
    lock.lock()
    defer { lock.unlock() }
    let time = CMSampleBufferGetPresentationTimeStamp(sample)
    guard sessionStarted, writer.status == .writing, audioInput.isReadyForMoreMediaData,
      time >= startTime
    else {
      audioSkipped += 1
      return
    }
    // Audio samples are written back to back, whatever their timestamps: a
    // gap (microphone samples dropped while switching cameras) would pull
    // the rest of the audio ahead of the video. Fill it with silence.
    if let audioEnd, time - audioEnd > Self.maxAudioGap,
      let silence = Self.silence(like: sample, at: audioEnd, duration: time - audioEnd),
      audioInput.append(silence)
    {
      self.audioEnd = time
    }
    guard audioInput.isReadyForMoreMediaData, audioInput.append(sample) else {
      audioSkipped += 1
      return
    }
    audioAppended += 1
    audioEnd = time + CMSampleBufferGetDuration(sample)
  }

  private static let maxAudioGap = CMTime(value: 1, timescale: 50)

  /// Silent PCM in [sample]'s format, from [time] for [duration].
  private static func silence(like sample: CMSampleBuffer, at time: CMTime, duration: CMTime)
    -> CMSampleBuffer?
  {
    guard let format = CMSampleBufferGetFormatDescription(sample),
      let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
      description.mFormatID == kAudioFormatLinearPCM, description.mBytesPerFrame > 0
    else { return nil }
    let frames = Int((CMTimeGetSeconds(duration) * description.mSampleRate).rounded())
    guard frames > 0 else { return nil }
    let nonInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
    let bytes =
      frames * Int(description.mBytesPerFrame) * (nonInterleaved ? Int(description.mChannelsPerFrame) : 1)
    var block: CMBlockBuffer?
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
        blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
        dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
      let block,
      CMBlockBufferFillDataBytes(
        with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr
    else { return nil }
    var silence: CMSampleBuffer?
    guard
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
        sampleCount: frames, presentationTimeStamp: time, packetDescriptions: nil,
        sampleBufferOut: &silence) == noErr
    else { return nil }
    return silence
  }

  func finish(completion: @escaping (Result<RecordedSegment, Error>) -> Void) {
    lock.lock()
    defer { lock.unlock() }
    let durationMs =
      wroteVideo ? Int((CMTimeGetSeconds(lastVideoTime - startTime) * 1000).rounded()) : 0
    DiagnosticLog.log("finish: \(statsLocked), duration \(durationMs) ms")
    // A fragment without a single video frame is useless; a success here
    // would surface as an empty clip.
    guard wroteVideo else {
      DiagnosticLog.log("finish: no video frame written; fragment dropped")
      writer.cancelWriting()
      try? FileManager.default.removeItem(at: writer.outputURL)
      completion(.failure(CameraError.notRecording))
      return
    }
    videoInput.markAsFinished()
    audioInput.markAsFinished()
    writer.endSession(atSourceTime: lastVideoTime)
    // Runs in AVFoundation's completion, outside `lock`, so waiting on the
    // thumbnail never blocks the frame or audio queues.
    writer.finishWriting { [self, writer] in
      DiagnosticLog.log(
        "finishWriting: status \(writer.status.rawValue), error \(String(describing: writer.error))")
      if writer.status == .completed {
        let thumbnail: URL?
        switch thumbnailGroup.wait(timeout: .now() + .milliseconds(300)) {
        case .success:
          thumbnailLock.lock()
          thumbnail = thumbnailURL
          thumbnailLock.unlock()
        case .timedOut:
          // Still pass the expected path: the JPEG lands milliseconds later
          // and the strip loads thumbnails by path, so answering now beats
          // holding the fragment back.
          thumbnail = Self.thumbnailURL(for: writer.outputURL)
        }
        completion(
          .success(RecordedSegment(url: writer.outputURL, durationMs: durationMs, thumbnailURL: thumbnail)))
      } else {
        DiagnosticLog.log("segment failed: \(String(describing: writer.error))")
        discardThumbnail()
        completion(.failure(writer.error ?? CameraError.notRecording))
      }
    }
  }

  /// Saves the first frame next to the video as a small JPEG. Decodes the
  /// file, so it suits finished videos (imports, retouches); live
  /// recordings take theirs from the first appended frame instead.
  static func writeThumbnail(for video: URL) -> URL? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 240, height: 240)
    guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil),
      let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    else { return nil }
    let url = video.deletingPathExtension().appendingPathExtension("jpg")
    return (try? data.write(to: url)) != nil ? url : nil
  }

  func cancel() {
    lock.lock()
    defer { lock.unlock() }
    writer.cancelWriting()
    try? FileManager.default.removeItem(at: writer.outputURL)
    discardThumbnail()
  }
}
