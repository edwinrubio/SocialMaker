import AVFoundation

/// Re-renders a finished video at a faster rate, keeping the voice pitch.
enum SpeedChanger {
  static func change(url: URL, speed: Double, completion: @escaping (Result<URL, Error>) -> Void) {
    guard speed > 0 else {
      completion(.failure(MergeError.exportFailed("invalid speed \(speed)")))
      return
    }
    let asset = AVURLAsset(url: url)
    let composition = AVMutableComposition()
    let full = CMTimeRange(start: .zero, duration: asset.duration)
    do {
      for track in asset.tracks where track.mediaType == .video || track.mediaType == .audio {
        guard
          let target = composition.addMutableTrack(
            withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { continue }
        try target.insertTimeRange(track.timeRange.intersection(full), of: track, at: track.timeRange.start)
        if track.mediaType == .video {
          target.preferredTransform = track.preferredTransform
        }
      }
    } catch {
      completion(.failure(error))
      return
    }
    let scaled = CMTimeMultiplyByFloat64(asset.duration, multiplier: 1 / speed)
    composition.scaleTimeRange(full, toDuration: scaled)

    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("socialmaker_speed_\(UUID().uuidString).mp4")
    guard
      let export = AVAssetExportSession(
        asset: composition, presetName: AVAssetExportPresetHighestQuality)
    else {
      completion(.failure(MergeError.exportFailed("cannot create export session")))
      return
    }
    export.outputURL = outputURL
    export.outputFileType = .mp4
    export.shouldOptimizeForNetworkUse = true
    // Keeps the voice pitch instead of raising it with the speed.
    export.audioTimePitchAlgorithm = .timeDomain
    export.exportAsynchronously {
      if export.status == .completed {
        completion(.success(outputURL))
      } else {
        try? FileManager.default.removeItem(at: outputURL)
        completion(
          .failure(export.error ?? MergeError.exportFailed("status \(export.status.rawValue)")))
      }
    }
  }
}
