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
    /// Normalized (0..1, y down) landmark points of the last detection, or
    /// nil when no face was seen.
    private(set) var points: [CGPoint]?

    /// Head yaw in degrees (+ = face pointing to image-right), 0 without a
    /// transformation matrix; the reshape warp fades with it.
    private(set) var yaw: CGFloat = 0

    /// Latest landmarks for [buffer]. Detects on every call: skipping frames
    /// makes makeup visibly trail a fast-moving mouth at 30 fps.
    func track(_ buffer: CVPixelBuffer, atMs timestampMs: Int) -> [CGPoint]? {
      guard timestampMs > lastTimestampMs else { return points }
      lock.lock()
      let ready = landmarker
      lock.unlock()
      guard let landmarker = ready else {
        // Self-trigger in case nobody called prepare(); never block the frame.
        prepare()
        return points
      }
      lastTimestampMs = timestampMs
      do {
        let image = try MPImage(pixelBuffer: buffer)
        let result = try landmarker.detect(
          videoFrame: image, timestampInMilliseconds: timestampMs)
        let face = result.faceLandmarks.first
        points = face.map { $0.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) } }
        // Yaw in degrees from the transformation's forward axis (third
        // rotation column), like beauty_engine's headYaw.
        if let m = result.facialTransformationMatrixes.first {
          var fx = CGFloat(m.value(atRow: 0, column: 2))
          let fy = CGFloat(m.value(atRow: 1, column: 2))
          var fz = CGFloat(m.value(atRow: 2, column: 2))
          let norm = sqrt(fx * fx + fy * fy + fz * fz)
          if norm > 0 {
            fx /= norm
            fz /= norm
            if fz < 0 {
              fx = -fx
              fz = -fz
            }
            yaw = atan2(fx, fz) * 180 / .pi
          } else {
            yaw = 0
          }
        } else {
          yaw = 0
        }
      } catch {
        points = nil
        yaw = 0
      }
      return points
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
    func prepare() {}
    func track(_ buffer: CVPixelBuffer, atMs timestampMs: Int) -> [CGPoint]? { nil }
  }
#endif

/// Grayscale skin mask built from face landmarks: white over the face oval,
/// black over eyes, brows and lips, feathered. The bitmap is drawn small and
/// reused until the landmarks change.
final class SkinMaskBuilder {
  /// Longest side of the mask bitmap; the mask is soft anyway.
  private static let bitmapSize: CGFloat = 288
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

  /// Eye distance in pixels of a frame of [size], or nil without landmarks.
  /// Scales the live skin chain's neighbourhoods like the original shaders.
  static func interocular(points: [CGPoint]?, frameSize: CGSize) -> CGFloat? {
    guard let points, points.count > leftIris else { return nil }
    let dx = (points[leftIris].x - points[rightIris].x) * frameSize.width
    let dy = (points[leftIris].y - points[rightIris].y) * frameSize.height
    let distance = hypot(dx, dy)
    return distance > 0 ? distance : nil
  }

  /// The mask as a CIImage covering [frameExtent], or nil without landmarks.
  /// [points] are normalized (0..1, y down) over the frame.
  func mask(points: [CGPoint]?, frameExtent: CGRect) -> CIImage? {
    guard let points, points.count > Self.leftIris else {
      cachedMask = nil
      cachedPoints = nil
      return nil
    }
    if let cachedMask, cachedPoints == points,
      cachedMask.extent.size == frameExtent.size
    {
      return cachedMask
    }
    guard let bitmap = Self.draw(points: points, frameSize: frameExtent.size) else { return nil }

    let interocular =
      hypot(
        points[Self.leftIris].x - points[Self.rightIris].x,
        points[Self.leftIris].y - points[Self.rightIris].y)
      * min(bitmap.extent.width, bitmap.extent.height)
    let feather = max(2, interocular * Self.featherFraction)
    let feathered = bitmap.clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: feather])
      .cropped(to: bitmap.extent)

    let scaleX = frameExtent.width / bitmap.extent.width
    let scaleY = frameExtent.height / bitmap.extent.height
    let mask =
      feathered
      .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
      .transformed(by: CGAffineTransform(translationX: frameExtent.minX, y: frameExtent.minY))
      .cropped(to: frameExtent)
    cachedMask = mask
    cachedPoints = points
    return mask
  }

  /// Black bitmap with the white face shape, at a small working size.
  private static func draw(points: [CGPoint], frameSize: CGSize) -> CIImage? {
    guard frameSize.width > 0, frameSize.height > 0 else { return nil }
    let scale = bitmapSize / max(frameSize.width, frameSize.height)
    let width = Int(frameSize.width * scale)
    let height = Int(frameSize.height * scale)
    guard width > 0, height > 0,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }

    // Landmarks are y-down; Quartz draws y-up. Flip so the drawn rows match
    // the camera frame's.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)

    func path(_ indices: [Int]) -> CGPath {
      let path = CGMutablePath()
      let ring = indices.map { index -> CGPoint in
        let p = points[index]
        return CGPoint(x: p.x * CGFloat(width), y: p.y * CGFloat(height))
      }
      path.addLines(between: ring)
      path.closeSubpath()
      return path
    }

    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(gray: 1, alpha: 1)
    context.addPath(path(faceOval))
    context.fillPath()
    context.setFillColor(gray: 0, alpha: 1)
    for hole in holes {
      context.addPath(path(hole))
      context.fillPath()
    }
    guard let image = context.makeImage() else { return nil }
    return CIImage(cgImage: image)
  }
}
