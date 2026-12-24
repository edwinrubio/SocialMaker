import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

#if canImport(MediaPipeTasksVision)
  import MediaPipeTasksVision

  /// MediaPipe face landmarks for the live pipeline: one FaceLandmarker in
  /// VIDEO mode, largest face only, detecting on every frame. The landmarker
  /// is built off the frame queue (model load takes 1-3 s, which would freeze
  /// the preview and stall a recording start); until it is ready `track`
  /// returns no points. Detection runs on the pipeline's video queue, which
  /// keeps the VIDEO-mode requirement of monotonically increasing timestamps.
  final class LiveFaceTracker {
    /// Guards landmarker/failed/preparing: they are written by the background
    /// build and read by the frame queue.
    private let lock = NSLock()
    private var landmarker: FaceLandmarker?
    private var failed = false
    private var preparing = false
    private var lastTimestampMs = -1
    private let detectQueue = DispatchQueue(label: "bg_camera.live_faces", qos: .userInitiated)
    /// How long a frame waits for its own landmarks before going on with
    /// the previous ones. Detection normally fits well inside; this only
    /// keeps a slow one (thermal pressure, a busy neural engine) from
    /// stalling the camera.
    private static let maxWait: DispatchTimeInterval = .milliseconds(20)

    private var _points: [CGPoint]?
    private var _yaw: CGFloat = 0
    private var _busy = false

    /// Normalized (0..1, y down) landmark points of the last detection, or
    /// nil when no face was seen.
    var points: [CGPoint]? {
      lock.lock()
      defer { lock.unlock() }
      return _points
    }

    /// Head yaw in degrees (+ = face pointing to image-right), 0 without a
    /// transformation matrix; the reshape warp fades with it.
    var yaw: CGFloat {
      lock.lock()
      defer { lock.unlock() }
      return _yaw
    }

    /// True while a detection that outlived its frame is still running: its
    /// buffer is in use, so the caller must not hand in (or overwrite) one.
    var busy: Bool {
      lock.lock()
      defer { lock.unlock() }
      return _busy
    }

    /// Latest landmarks for [buffer]. Detects on every call: skipping frames
    /// makes makeup visibly trail a fast-moving mouth at 30 fps. The
    /// detection runs on its own queue and the caller waits for it at most
    /// `maxWait`; a slower one lands for the next frame. Not while [busy].
    func track(_ buffer: CVPixelBuffer, atMs timestampMs: Int) -> [CGPoint]? {
      guard timestampMs > lastTimestampMs else { return points }
      lock.lock()
      let ready = landmarker
      let running = _busy
      if ready != nil, !running { _busy = true }
      lock.unlock()
      guard let landmarker = ready else {
        // Self-trigger in case nobody called prepare(); never block the frame.
        prepare()
        return points
      }
      guard !running else { return points }
      lastTimestampMs = timestampMs
      let finished = DispatchSemaphore(value: 0)
      detectQueue.async { [weak self] in
        let found = LiveFaceTracker.detect(landmarker, buffer, atMs: timestampMs)
        if let self {
          self.lock.lock()
          self._points = found.points
          self._yaw = found.yaw
          self._busy = false
          self.lock.unlock()
        }
        finished.signal()
      }
      _ = finished.wait(timeout: .now() + Self.maxWait)
      return points
    }

    private static func detect(
      _ landmarker: FaceLandmarker, _ buffer: CVPixelBuffer, atMs timestampMs: Int
    ) -> (points: [CGPoint]?, yaw: CGFloat) {
      do {
        let image = try MPImage(pixelBuffer: buffer)
        let result = try landmarker.detect(
          videoFrame: image, timestampInMilliseconds: timestampMs)
        let points = result.faceLandmarks.first.map {
          $0.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        }
        // Yaw in degrees from the transformation's forward axis (third
        // rotation column), like beauty_engine's headYaw.
        guard let m = result.facialTransformationMatrixes.first else { return (points, 0) }
        var fx = CGFloat(m.value(atRow: 0, column: 2))
        let fy = CGFloat(m.value(atRow: 1, column: 2))
        var fz = CGFloat(m.value(atRow: 2, column: 2))
        let norm = sqrt(fx * fx + fy * fy + fz * fz)
        guard norm > 0 else { return (points, 0) }
        fx /= norm
        fz /= norm
        if fz < 0 {
          fx = -fx
          fz = -fz
        }
        return (points, atan2(fx, fz) * 180 / .pi)
      } catch {
        return (nil, 0)
      }
    }

    /// Starts building the landmarker in the background; a no-op once it
    /// exists, failed, or is already being built.
    func prepare() {
      lock.lock()
      guard landmarker == nil, !failed, !preparing else {
        lock.unlock()
        return
      }
      preparing = true
      lock.unlock()
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let start = DispatchTime.now()
        let result = LiveFaceTracker.buildLandmarker()
        let ms = (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        guard let self else { return }
        self.lock.lock()
        switch result {
        case .success(let created): self.landmarker = created
        case .failure: self.failed = true
        }
        self.preparing = false
        self.lock.unlock()
        switch result {
        case .success: DiagnosticLog.log("live face landmarker ready in \(ms) ms")
        case .failure(let error): DiagnosticLog.log("live face landmarker unavailable: \(error)")
        }
      }
    }

    private struct ModelMissing: Error, CustomStringConvertible {
      var description: String { "face_landmarker.task not found" }
    }

    private static func buildLandmarker() -> Result<FaceLandmarker, Error> {
      guard let path = modelPath() else { return .failure(ModelMissing()) }
      let options = FaceLandmarkerOptions()
      options.baseOptions.modelAssetPath = path
      options.runningMode = .video
      options.numFaces = 1
      options.outputFaceBlendshapes = false
      // The matrix gives the head yaw, which fades the reshape warp.
      options.outputFacialTransformationMatrixes = true
      return Result { try FaceLandmarker(options: options) }
    }

    private static func modelPath() -> String? {
      for bundle in [Bundle(for: LiveFaceTracker.self), Bundle.main] {
        if let url = bundle.url(forResource: "bg_camera_models", withExtension: "bundle"),
          let models = Bundle(url: url),
          let path = models.path(forResource: "face_landmarker", ofType: "task")
        {
          return path
        }
        if let path = bundle.path(forResource: "face_landmarker", ofType: "task") { return path }
      }
      return nil
    }
  }
#else
  /// Without MediaPipe (SwiftPM build) there are no live landmarks and the
  /// beauty filter stays unmasked, as before.
  final class LiveFaceTracker {
    var points: [CGPoint]? { nil }
    var yaw: CGFloat { 0 }
    var busy: Bool { false }
    func prepare() {}
    func track(_ buffer: CVPixelBuffer, atMs timestampMs: Int) -> [CGPoint]? { nil }
  }
#endif

/// Grayscale skin mask built from face landmarks: white over the face oval,
/// black over eyes, brows and lips, feathered. The bitmap is drawn small and
/// reused until the landmarks change.
final class SkinMaskBuilder {
  /// Longest side of the mask bitmap (it covers the face box only); the
  /// mask is soft anyway.
  private static let bitmapSize: CGFloat = 192
  /// Feather radius as a fraction of the interocular distance.
  private static let featherFraction: CGFloat = 0.25
  /// Iris centers, for the interocular distance.
  private static let rightIris = 468
  private static let leftIris = 473

  // MediaPipe FaceMesh index rings (from beauty_engine's Regions).
  private static let faceOval = [
    10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377,
    152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
  ]
  private static let holes = [
    // Right eye, left eye.
    [33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246],
    [263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466],
    // Right brow, left brow.
    [46, 53, 52, 65, 55, 107, 66, 105, 63, 70],
    [276, 283, 282, 295, 285, 336, 296, 334, 293, 300],
    // Outer lips.
    [61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185],
  ]

  private var cachedMask: CIImage?
  private var cachedPoints: [CGPoint]?
  private var cachedFrame = CGRect.null

  /// Eye distance in pixels of a frame of [size], or nil without landmarks.
  /// Scales the live skin chain's neighbourhoods like the original shaders.
  static func interocular(points: [CGPoint]?, frameSize: CGSize) -> CGFloat? {
    guard let points, points.count > leftIris else { return nil }
    let dx = (points[leftIris].x - points[rightIris].x) * frameSize.width
    let dy = (points[leftIris].y - points[rightIris].y) * frameSize.height
    let distance = hypot(dx, dy)
    return distance > 0 ? distance : nil
  }

  /// The mask laid over the camera frame of [frameExtent] (transparent
  /// outside the face box), or nil without landmarks. [points] are
  /// normalized (0..1, y down) over the frame.
  func mask(points: [CGPoint]?, frameExtent: CGRect) -> CIImage? {
    guard let points, points.count > Self.leftIris else {
      cachedMask = nil
      cachedPoints = nil
      return nil
    }
    if let cachedMask, cachedPoints == points, cachedFrame == frameExtent {
      return cachedMask
    }
    guard
      let canvas = FaceCanvas(
        points: points, frameSize: frameExtent.size, longSide: Self.bitmapSize),
      let context = canvas.context()
    else { return nil }

    func path(_ indices: [Int]) -> CGPath {
      let path = CGMutablePath()
      path.addLines(between: indices.map { canvas.points[$0] })
      path.closeSubpath()
      return path
    }
    context.setFillColor(gray: 1, alpha: 1)
    context.addPath(path(Self.faceOval))
    context.fillPath()
    context.setFillColor(gray: 0, alpha: 1)
    for hole in Self.holes {
      context.addPath(path(hole))
      context.fillPath()
    }

    let left = canvas.points[Self.leftIris]
    let right = canvas.points[Self.rightIris]
    let interocular = hypot(left.x - right.x, left.y - right.y)
    let mask = canvas.mask(
      from: context, feather: max(2, interocular * Self.featherFraction),
      frameExtent: frameExtent)
    cachedMask = mask
    cachedPoints = points
    cachedFrame = frameExtent
    return mask
  }
}
