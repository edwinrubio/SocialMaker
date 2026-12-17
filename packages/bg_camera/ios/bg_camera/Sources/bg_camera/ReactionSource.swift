import AVFoundation
import CoreImage
import QuartzCore

/// Video the user reacts to: fills the frame (aspect-fit over black) while
/// the camera is drawn in the small window. Paused until a take starts, it
/// plays with its audio out loud and never loops; reaching the end reports
/// through [onProgress] so the take can stop itself.
final class ReactionSource {
  private let player: AVPlayer
  private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
  ])
  private let exifOrientation: Int32
  private var endObserver: NSObjectProtocol?
  private var timeObserver: Any?
  private var lastFrame: (extent: CGRect, image: CIImage)?

  let durationMs: Int

  /// Called on the main queue about twice a second and at the end,
  /// with (positionMs, ended).
  var onProgress: ((Int, Bool) -> Void)?

  init(url: URL) {
    let asset = AVURLAsset(url: url)
    exifOrientation =
      asset.tracks(withMediaType: .video).first?.preferredTransform.exifOrientation ?? 1
    durationMs = Int((asset.duration.seconds * 1000).rounded())
    let item = AVPlayerItem(asset: asset)
    item.add(output)
    player = AVPlayer(playerItem: item)
    player.actionAtItemEnd = .pause
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.onProgress?(self.durationMs, true)
    }
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 2), queue: .main
    ) { [weak self] time in
      guard let self else { return }
      self.onProgress?(Int((time.seconds * 1000).rounded()), false)
    }
  }

  deinit {
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    if let timeObserver { player.removeTimeObserver(timeObserver) }
    player.pause()
  }

  var positionMs: Int {
    Int((player.currentTime().seconds * 1000).rounded())
  }

  func play() {
    // A finished video restarts, so a new take can react from the top.
    if durationMs > 0 && durationMs - positionMs < 100 {
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    player.play()
  }

  func pause() {
    player.pause()
  }

  /// The current video frame fitted into [extent] over black bars. Called
  /// on the pipeline queue.
  func image(for extent: CGRect) -> CIImage? {
    let black = CIImage(color: .black).cropped(to: extent)
    let time = output.itemTime(forHostTime: CACurrentMediaTime())
    if output.hasNewPixelBuffer(forItemTime: time),
      let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    {
      let frame = CIImage(cvPixelBuffer: buffer).oriented(forExifOrientation: exifOrientation)
      let scale = min(extent.width / frame.extent.width, extent.height / frame.extent.height)
      let scaled = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      let dx = extent.midX - scaled.extent.midX
      let dy = extent.midY - scaled.extent.midY
      lastFrame = (
        extent,
        scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
          .composited(over: black).cropped(to: extent)
      )
    }
    guard let lastFrame, lastFrame.extent == extent else { return black }
    return lastFrame.image
  }
}
