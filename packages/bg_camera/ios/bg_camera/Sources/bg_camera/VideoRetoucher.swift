import AVFoundation
import Accelerate
import Flutter

/// Re-renders a recorded segment through Dart's beauty engine: Dart pulls
/// decoded frames one by one (`retouchNext`), processes them, and pushes
/// them back (`retouchWrite`) with their ORIGINAL timestamps, so the file's
/// frame timing never changes. `retouchFinish` then copies the original
/// audio track untouched (passthrough, no re-encode), replaces the segment
/// file in place and refreshes its thumbnail.
///
/// Frames cross the channel as tight-row RGBA (what both the Dart engine
/// and the landmarker want); the BGRA swizzles happen here with vImage.
final class VideoRetoucher {
  private final class Session {
    let id = UUID().uuidString
    let url: URL
    let tmpURL: URL
    let asset: AVURLAsset
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let writer: AVAssetWriter
    let videoInput: AVAssetWriterInput
    let audioInput: AVAssetWriterInput?
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    /// Output (and channel) size: the source capped to [maxLongSide].
    let width: Int
    let height: Int
    /// The decoded source size.
    let srcWidth: Int
    let srcHeight: Int
    let frameCount: Int
    var startedSession = false
    var lastTime = CMTime.zero
    var writeBuffer: CVPixelBuffer?
    /// Scratch for the BGRA downscale, reused across frames.
    var scaled: Data?

    init(url: URL) throws {
      self.url = url
      tmpURL = url.deletingLastPathComponent()
        .appendingPathComponent("retouch_\(UUID().uuidString).mp4")
      asset = AVURLAsset(url: url)
      guard let track = asset.tracks(withMediaType: .video).first else {
        throw VideoRetoucher.error(1, "no video track in \(url.lastPathComponent)")
      }
      let size = track.naturalSize.applying(track.preferredTransform)
      srcWidth = Int(abs(size.width))
      srcHeight = Int(abs(size.height))
      // The engine is tuned for ~1080p and a 4K round trip per frame takes
      // seconds; the retouched file caps there (only when effects are on).
      let scale = min(1, Double(VideoRetoucher.maxLongSide) / Double(max(srcWidth, srcHeight)))
      width = max(2, Int(Double(srcWidth) * scale) & ~1)
      height = max(2, Int(Double(srcHeight) * scale) & ~1)
      let fps = track.nominalFrameRate > 0 ? track.nominalFrameRate : 30
      frameCount = max(1, Int((CMTimeGetSeconds(asset.duration) * Double(fps)).rounded()))

      reader = try AVAssetReader(asset: asset)
      output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
      output.alwaysCopiesSampleData = false
      reader.add(output)

      writer = try AVAssetWriter(outputURL: tmpURL, fileType: .mp4)
      // Re-encoding compresses twice: a generous bit rate (double the
      // original, floored per resolution) keeps the retouched file from
      // looking worse than the plain recording.
      let floor = height >= 1080 || width >= 1080 ? 20_000_000 : 10_000_000
      let bitRate = max(Int(track.estimatedDataRate) * 2, floor)
      videoInput = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: SegmentWriter.videoSettings(
          width: width, height: height, bitRate: bitRate))
      videoInput.expectsMediaDataInRealTime = false
      adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)
      writer.add(videoInput)

      // Inputs can only be added before startWriting: the audio input (a
      // passthrough copy of the original track) is created now and fed in
      // finish().
      if let audioTrack = asset.tracks(withMediaType: .audio).first {
        let input = AVAssetWriterInput(
          mediaType: .audio, outputSettings: nil,
          sourceFormatHint: audioTrack.formatDescriptions.first
            .map { ($0 as! CMFormatDescription) })
        input.expectsMediaDataInRealTime = false
        audioInput = input
        writer.add(input)
      } else {
        audioInput = nil
      }
    }
  }

  /// Long side of the frames handed to the engine and of the output file.
  static let maxLongSide = 1920

  private var sessions: [String: Session] = [:]
  private let queue = DispatchQueue(label: "bg_camera.retouch")

  /// Opens [url] and returns `{id, width, height, frameCount}`.
  func begin(url: URL, completion: @escaping (Result<[String: Any], Error>) -> Void) {
    queue.async {
      do {
        let session = try Session(url: url)
        guard session.reader.startReading() else {
          throw session.reader.error ?? Self.error(2, "cannot read the segment")
        }
        guard session.writer.startWriting() else {
          throw session.writer.error ?? Self.error(3, "cannot write the retouched segment")
        }
        self.sessions[session.id] = session
        completion(
          .success([
            "id": session.id,
            "width": session.width,
            "height": session.height,
            "frameCount": session.frameCount,
          ]))
      } catch {
        completion(.failure(error))
      }
    }
  }

  /// The next decoded frame as `{image (RGBA), width, height, ptsMs}`, or
  /// `{done: true}` after the last one.
  func next(id: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
    queue.async {
      guard let session = self.sessions[id] else {
        completion(.failure(Self.error(4, "unknown retouch session")))
        return
      }
      guard let sample = session.output.copyNextSampleBuffer(),
        let buffer = CMSampleBufferGetImageBuffer(sample)
      else {
        if session.reader.status == .failed {
          completion(.failure(session.reader.error ?? Self.error(5, "decoding failed")))
        } else {
          completion(.success(["done": true]))
        }
        return
      }
      let pts = CMSampleBufferGetPresentationTimeStamp(sample)
      guard let rgba = Self.tightRGBA(from: buffer, session: session) else {
        completion(.failure(Self.error(6, "cannot convert the frame")))
        return
      }
      completion(
        .success([
          "image": FlutterStandardTypedData(bytes: rgba),
          "width": session.width,
          "height": session.height,
          "ptsMs": Int((CMTimeGetSeconds(pts) * 1000).rounded()),
        ]))
    }
  }

  /// Appends the processed RGBA frame with its original timestamp.
  func write(
    id: String, rgba: Data, ptsMs: Int,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    queue.async {
      guard let session = self.sessions[id] else {
        completion(.failure(Self.error(4, "unknown retouch session")))
        return
      }
      do {
        let time = CMTime(value: CMTimeValue(ptsMs), timescale: 1000)
        if !session.startedSession {
          session.writer.startSession(atSourceTime: time)
          session.startedSession = true
        }
        let buffer = try self.bgraBuffer(for: session, rgba: rgba)
        // The writer is not in real time, but it can still ask for a
        // breather on long segments.
        while !session.videoInput.isReadyForMoreMediaData {
          Thread.sleep(forTimeInterval: 0.005)
        }
        guard session.adaptor.append(buffer, withPresentationTime: time) else {
          throw session.writer.error ?? Self.error(7, "frame rejected")
        }
        session.lastTime = time
        completion(.success(()))
      } catch {
        completion(.failure(error))
      }
    }
  }

  /// Copies the audio track as is, closes the file, swaps it over the
  /// original and refreshes the thumbnail. Returns `{thumbnailPath?}`.
  func finish(id: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
    queue.async {
      guard let session = self.sessions.removeValue(forKey: id) else {
        completion(.failure(Self.error(4, "unknown retouch session")))
        return
      }
      do {
        guard session.startedSession else { throw Self.error(15, "no frames were written") }
        try self.copyAudio(from: session.asset, into: session)
        session.videoInput.markAsFinished()
        session.reader.cancelReading()
        session.writer.endSession(atSourceTime: session.lastTime)
        let done = DispatchSemaphore(value: 0)
        session.writer.finishWriting { done.signal() }
        done.wait()
        guard session.writer.status == .completed else {
          throw session.writer.error ?? Self.error(8, "could not close the file")
        }
        _ = try FileManager.default.replaceItemAt(session.url, withItemAt: session.tmpURL)
        let thumbnail = SegmentWriter.writeThumbnail(for: session.url)
        completion(.success(["thumbnailPath": thumbnail?.path as Any]))
      } catch {
        try? FileManager.default.removeItem(at: session.tmpURL)
        completion(.failure(error))
      }
    }
  }

  func cancel(id: String) {
    queue.async {
      guard let session = self.sessions.removeValue(forKey: id) else { return }
      session.reader.cancelReading()
      session.writer.cancelWriting()
      try? FileManager.default.removeItem(at: session.tmpURL)
    }
  }

  /// Appends the original audio samples untouched (passthrough) on `queue`.
  private func copyAudio(from asset: AVAsset, into session: Session) throws {
    guard let track = asset.tracks(withMediaType: .audio).first,
      let input = session.audioInput
    else { return }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? Self.error(10, "cannot read the audio")
    }
    while let sample = output.copyNextSampleBuffer() {
      while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
      }
      guard input.append(sample) else {
        throw session.writer.error ?? Self.error(11, "audio sample rejected")
      }
    }
    if reader.status == .failed { throw reader.error ?? Self.error(10, "cannot read the audio") }
    input.markAsFinished()
  }

  /// [buffer]'s pixels as tight-row RGBA bytes at the session's (capped)
  /// output size.
  private static func tightRGBA(from buffer: CVPixelBuffer, session: Session) -> Data? {
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
    let srcWidth = CVPixelBufferGetWidth(buffer)
    let srcHeight = CVPixelBufferGetHeight(buffer)
    let width = session.width
    let height = session.height
    var source = vImage_Buffer(
      data: base, height: vImagePixelCount(srcHeight), width: vImagePixelCount(srcWidth),
      rowBytes: CVPixelBufferGetBytesPerRow(buffer))

    if srcWidth != width || srcHeight != height {
      if session.scaled == nil { session.scaled = Data(count: width * height * 4) }
      let ok = session.scaled!.withUnsafeMutableBytes { raw -> Bool in
        var small = vImage_Buffer(
          data: raw.baseAddress, height: vImagePixelCount(height),
          width: vImagePixelCount(width), rowBytes: width * 4)
        return vImageScale_ARGB8888(&source, &small, nil, vImage_Flags(kvImageNoFlags))
          == kvImageNoError
      }
      guard ok else { return nil }
      return session.scaled!.withUnsafeMutableBytes { raw -> Data? in
        var small = vImage_Buffer(
          data: raw.baseAddress, height: vImagePixelCount(height),
          width: vImagePixelCount(width), rowBytes: width * 4)
        return permuted(&small, width: width, height: height)
      }
    }
    return permuted(&source, width: width, height: height)
  }

  /// BGRA [buffer] as tight-row RGBA bytes (the channel swap).
  private static func permuted(_ buffer: inout vImage_Buffer, width: Int, height: Int) -> Data? {
    var out = Data(count: width * height * 4)
    let swapped = out.withUnsafeMutableBytes { raw -> Bool in
      var destination = vImage_Buffer(
        data: raw.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width),
        rowBytes: width * 4)
      var map: [UInt8] = [2, 1, 0, 3]
      return vImagePermuteChannels_ARGB8888(&buffer, &destination, &map, 0) == kvImageNoError
    }
    return swapped ? out : nil
  }

  /// RGBA bytes back into the session's reusable BGRA pixel buffer.
  private func bgraBuffer(for session: Session, rgba: Data) throws -> CVPixelBuffer {
    let width = session.width
    let height = session.height
    guard rgba.count >= width * height * 4 else { throw Self.error(12, "short frame") }
    if session.writeBuffer == nil {
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
      session.writeBuffer = buffer
    }
    guard let buffer = session.writeBuffer,
      CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
    else { throw Self.error(13, "no frame buffer") }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      throw Self.error(13, "no frame buffer")
    }
    let swapped = rgba.withUnsafeBytes { raw -> Bool in
      var source = vImage_Buffer(
        data: UnsafeMutableRawPointer(mutating: raw.baseAddress), height: vImagePixelCount(height),
        width: vImagePixelCount(width), rowBytes: width * 4)
      var destination = vImage_Buffer(
        data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
        rowBytes: CVPixelBufferGetBytesPerRow(buffer))
      // RGBA -> BGRA (the same swap).
      var map: [UInt8] = [2, 1, 0, 3]
      return vImagePermuteChannels_ARGB8888(&source, &destination, &map, 0) == kvImageNoError
    }
    guard swapped else { throw Self.error(14, "cannot convert the frame") }
    return buffer
  }

  private static func error(_ code: Int, _ message: String) -> NSError {
    NSError(domain: "VideoRetoucher", code: code, userInfo: [NSLocalizedDescriptionKey: message])
  }
}
