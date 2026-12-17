import AVFoundation

enum MergeError: LocalizedError {
  case noSegments
  case exportFailed(String)

  var errorDescription: String? {
    switch self {
    case .noSegments: return "There are no segments to merge"
    case .exportFailed(let reason): return "Export failed: \(reason)"
    }
  }
}

/// Part of a recorded segment to keep: `end` nil means up to the end.
struct SegmentPiece {
  let url: URL
  let start: CMTime
  let end: CMTime?
  /// In reaction mode, where in the reacted-to video this take started.
  var reactionOffsetMs: Int?
}

/// Concatenates recorded segments, in order, into one .mp4.
enum SegmentMerger {
  static func merge(
    pieces: [SegmentPiece], reactionURL: URL? = nil,
    completion: @escaping (Result<URL, Error>) -> Void
  ) {
    guard !pieces.isEmpty else {
      completion(.failure(MergeError.noSegments))
      return
    }
    let composition = AVMutableComposition()
    // Tracks are added only when a fragment has that media: an empty audio
    // track (fragments recorded without microphone) makes the export fail.
    var videoTrack: AVMutableCompositionTrack?
    var audioTrack: AVMutableCompositionTrack?
    // Reaction takes get the reacted-to video's sound as a parallel track;
    // a re-encoding export mixes it with the microphone.
    let reactionAsset = reactionURL.map { AVURLAsset(url: $0) }
    let reactionAudio = reactionAsset?.tracks(withMediaType: .audio).first
    var reactionTrack: AVMutableCompositionTrack?

    var cursor = CMTime.zero
    /// Each inserted piece's place in the composition and its frame size,
    /// to detect and scale mixed resolutions.
    var inserted: [(range: CMTimeRange, size: CGSize, fps: Float)] = []
    do {
      for piece in pieces {
        let asset = AVURLAsset(url: piece.url)
        let full = CMTimeRange(start: .zero, duration: asset.duration)
        let range = CMTimeRange(
          start: piece.start, end: min(piece.end ?? asset.duration, asset.duration)
        ).intersection(full)
        guard range.duration > .zero else { continue }
        if let video = asset.tracks(withMediaType: .video).first {
          if videoTrack == nil {
            videoTrack = composition.addMutableTrack(
              withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            videoTrack?.preferredTransform = video.preferredTransform
          }
          try videoTrack?.insertTimeRange(range, of: video, at: cursor)
          inserted.append(
            (
              range: CMTimeRange(start: cursor, duration: range.duration),
              size: video.naturalSize, fps: video.nominalFrameRate
            ))
        }
        if let audio = asset.tracks(withMediaType: .audio).first {
          if audioTrack == nil {
            audioTrack = composition.addMutableTrack(
              withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
          }
          let audioRange = range.intersection(audio.timeRange)
          if audioRange.duration > .zero {
            // Audio can start a little after the video; keep it in sync.
            try audioTrack?.insertTimeRange(
              audioRange, of: audio, at: cursor + (audioRange.start - range.start))
          }
        }
        if let offsetMs = piece.reactionOffsetMs, let reactionAudio {
          if reactionTrack == nil {
            reactionTrack = composition.addMutableTrack(
              withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
          }
          // The offset names the take's start; a trimmed start moves with it.
          let from = CMTime(value: Int64(offsetMs), timescale: 1000) + range.start
          let available = reactionAudio.timeRange.intersection(
            CMTimeRange(start: from, duration: range.duration))
          if available.duration > .zero {
            try reactionTrack?.insertTimeRange(
              available, of: reactionAudio, at: cursor + (available.start - from))
          }
        }
        cursor = cursor + range.duration
      }
    } catch {
      completion(.failure(error))
      return
    }
    guard let videoTrack else {
      completion(.failure(MergeError.exportFailed("segments have no video")))
      return
    }

    // Segments recorded at different resolutions (the beauty cap lowers 4K
    // to 1080p mid-session) cannot be stitched as one track as-is: scale
    // every piece to the first one's size and re-encode.
    let mixed = inserted.contains { $0.size != inserted[0].size }
    if mixed {
      let render = inserted[0].size
      let videoComposition = AVMutableVideoComposition()
      videoComposition.renderSize = render
      let fps = max(30, inserted.map(\.fps).max() ?? 30)
      videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
      videoComposition.instructions = inserted.map { piece in
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = piece.range
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        // Recorded and imported segments are upright (identity transform)
        // and share the aspect ratio, so an aspect-fit scale is enough.
        let scale = min(render.width / piece.size.width, render.height / piece.size.height)
        let dx = (render.width - piece.size.width * scale) / 2
        let dy = (render.height - piece.size.height * scale) / 2
        layer.setTransform(
          CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale),
          at: piece.range.start)
        instruction.layerInstructions = [layer]
        return instruction
      }
      run(
        preset: AVAssetExportPresetHighestQuality, composition: composition,
        videoComposition: videoComposition, completion: completion)
      return
    }

    // A parallel reaction track must be mixed into one audio stream, and
    // only a re-encoding export does that; passthrough would keep two
    // tracks and players would pick just one.
    if reactionTrack != nil {
      run(preset: AVAssetExportPresetHighestQuality, composition: composition, completion: completion)
      return
    }

    // Segments share codec and settings, so passthrough keeps the recorded
    // quality instead of compressing a second time. Re-encode only when the
    // composition can't be stitched as-is (e.g. imported clips).
    run(preset: AVAssetExportPresetPassthrough, composition: composition) { result in
      switch result {
      case .success(let url):
        completion(.success(url))
      case .failure:
        run(preset: AVAssetExportPresetHighestQuality, composition: composition) { fallback in
          completion(fallback)
        }
      }
    }
  }

  private static func run(
    preset: String, composition: AVMutableComposition,
    videoComposition: AVVideoComposition? = nil,
    completion: @escaping (Result<URL, Error>) -> Void
  ) {
    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("socialmaker_\(UUID().uuidString).mp4")
    guard let export = AVAssetExportSession(asset: composition, presetName: preset) else {
      completion(.failure(MergeError.exportFailed("cannot create export session")))
      return
    }
    export.videoComposition = videoComposition
    export.outputURL = outputURL
    export.outputFileType = .mp4
    export.shouldOptimizeForNetworkUse = true
    export.exportAsynchronously {
      if export.status == .completed {
        completion(.success(outputURL))
      } else {
        try? FileManager.default.removeItem(at: outputURL)
        completion(.failure(export.error ?? MergeError.exportFailed("status \(export.status.rawValue)")))
      }
    }
  }
}
