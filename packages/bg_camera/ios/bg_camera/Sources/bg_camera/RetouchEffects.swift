import CoreGraphics
import CoreImage
import Foundation

/// The beauty_engine retouch extras (teeth whitening, bright eyes, dark
/// circles, smile lines, clarity) running natively per frame. The engine
/// projects baked canonical masks through the face mesh; here the regions
/// are drawn straight from the live landmarks (the same areas, anchored
/// better) and the ported kernels do the pixel work.
final class RetouchEffects {
  static let keys: Set<String> = [
    "mouth.white_teeth", "eye.bright", "eye.dark_circles", "skin.smile_lines", "skin.clarity",
  ]

  static func active(_ params: [String: Double]) -> Bool {
    keys.contains { (params[$0] ?? 0) > 1e-3 }
  }

  /// True when an extra that renders on the face box is on (everything
  /// but clarity).
  static func faceActive(_ params: [String: Double]) -> Bool {
    keys.contains { $0 != "skin.clarity" && (params[$0] ?? 0) > 1e-3 }
  }

  /// Longest side of the mask bitmaps (they cover the face box only).
  private static let bitmapSize: CGFloat = 256

  private struct Kernels {
    let teeth: CIColorKernel
    let details: CIKernel
    let clarity: CIKernel
  }

  private var kernels: Kernels?
  private var loadFailed = false

  private var cachedPoints: [CGPoint]?
  private var cachedSignature = ""
  private var cachedTeeth: CIImage?
  private var cachedDetails: CIImage?
  private var cachedFace: CIImage?

  // Landmark rings.
  private static let lipsInner = [
    78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191,
  ]
  private static let rightEye = [33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246]
  private static let leftEye = [263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466]
  private static let rightLowerLid = [33, 7, 163, 144, 145, 153, 154, 155, 133]
  private static let leftLowerLid = [263, 249, 390, 373, 374, 380, 381, 382, 362]
  private static let faceOval = [
    10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377,
    152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
  ]

  /// [image] (nonlinear sRGB values) with the active retouch extras
  /// applied. [points] are normalized (0..1, y down) over the camera frame
  /// of [frameExtent], which is shown aspect-filled into [outputExtent];
  /// [image] may be any crop of that output. [interocular] is in output
  /// pixels.
  func apply(
    to image: CIImage, params: [String: Double], points: [CGPoint]?, frameExtent: CGRect,
    outputExtent: CGRect, interocular: CGFloat
  ) -> CIImage {
    guard let points, points.count >= 478, let kernels = load() else { return image }
    let extent = image.extent
    refreshMasks(points: points, params: params, frameExtent: frameExtent)
    func placed(_ mask: CIImage?) -> CIImage? {
      mask?.mapped(fromFrame: frameExtent, to: outputExtent)
    }
    var result = image

    let teethValue = (params["mouth.white_teeth"] ?? 0).clamped()
    if teethValue > 1e-3, let mask = placed(cachedTeeth) {
      result =
        kernels.teeth.apply(
          extent: extent, arguments: [result, mask, Float(teethValue)]) ?? result
    }

    let bright = (params["eye.bright"] ?? 0).clamped()
    let smile = (params["skin.smile_lines"] ?? 0).clamped()
    let circles = (params["eye.dark_circles"] ?? 0).clamped()
    if max(bright, max(smile, circles)) > 1e-3,
      let mask = placed(cachedDetails)
    {
      // Low frequencies for the shadow fill, like the engine (15% of the
      // interocular distance).
      let low = result.clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: interocular * 0.15])
        .cropped(to: extent)
      let eyeStep = max(1, interocular * 0.02)
      let reach = max(eyeStep * 2.5, 2)
      result =
        kernels.details.apply(
          extent: extent,
          roiCallback: { index, rect in
            index == 0 ? rect.insetBy(dx: -reach, dy: -reach) : rect
          },
          arguments: [result, low, mask, Float(eyeStep)]) ?? result
    }

    return result.cropped(to: extent)
  }

  /// True when the clarity slider in [params] is on.
  static func clarityActive(_ params: [String: Double]) -> Bool {
    (params["skin.clarity"] ?? 0) > 1e-3
  }

  /// [image] (the whole frame, linear light) sharpened by the clarity
  /// slider. Unlike the other extras it works on everything in the picture
  /// (weaker on the face), so it runs on the full frame, not the face box.
  func applyClarity(
    to image: CIImage, params: [String: Double], points: [CGPoint]?, frameExtent: CGRect,
    interocular: CGFloat
  ) -> CIImage {
    let clarity = (params["skin.clarity"] ?? 0).clamped()
    guard clarity > 1e-3, let points, points.count >= 478, let kernels = load() else {
      return image
    }
    let extent = image.extent
    refreshMasks(points: points, params: params, frameExtent: frameExtent)
    // No face mask just means nothing is held back.
    let face =
      cachedFace?.mapped(fromFrame: frameExtent, to: extent)
      ?? CIImage(color: .clear).cropped(to: extent)
    let step = max(1, interocular * 0.02)
    let sharpened = kernels.clarity.apply(
      extent: extent,
      roiCallback: { index, rect in
        index == 0 ? rect.insetBy(dx: -step * 2, dy: -step * 2) : rect
      },
      arguments: [
        image.applyingFilter("CILinearToSRGBToneCurve"), face, Float(clarity), Float(step),
      ])
    return sharpened?.applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent) ?? image
  }

  /// Redraws the region masks when the landmarks or the slider SET change.
  private func refreshMasks(points: [CGPoint], params: [String: Double], frameExtent: CGRect) {
    let signature = Self.keys.sorted().map { (params[$0] ?? 0) > 1e-3 ? "1" : "0" }.joined()
    if cachedPoints?.elementsEqual(points) ?? false, signature == cachedSignature { return }
    cachedPoints = points
    cachedSignature = signature
    cachedTeeth = nil
    cachedDetails = nil
    cachedFace = nil

    guard
      let canvas = FaceCanvas(
        points: points, frameSize: frameExtent.size, longSide: Self.bitmapSize)
    else { return }
    let bitmapPoints = canvas.points
    let right = bitmapPoints[33]
    let left = bitmapPoints[263]
    let eyeDistance = hypot(left.x - right.x, left.y - right.y)
    guard eyeDistance > 1 else { return }
    let ex = CGPoint(x: (left.x - right.x) / eyeDistance, y: (left.y - right.y) / eyeDistance)
    // Towards the chin in bitmap (y-down) coordinates.
    let down = CGPoint(x: -ex.y, y: ex.x)

    func gray(feather: CGFloat, _ draw: (CGContext) -> Void) -> CIImage? {
      guard let context = canvas.context() else { return nil }
      draw(context)
      return canvas.mask(from: context, feather: feather, frameExtent: frameExtent)
    }

    func ring(_ context: CGContext, _ indices: [Int]) {
      let path = CGMutablePath()
      path.addLines(between: indices.map { bitmapPoints[$0] })
      path.closeSubpath()
      context.addPath(path)
      context.fillPath()
    }

    if (params["mouth.white_teeth"] ?? 0) > 1e-3 {
      cachedTeeth = gray(feather: eyeDistance * 0.01) { c in
        c.setFillColor(gray: 1, alpha: 1)
        ring(c, Self.lipsInner)
      }
    }

    let needsDetails =
      (params["eye.bright"] ?? 0) > 1e-3 || (params["skin.smile_lines"] ?? 0) > 1e-3
      || (params["eye.dark_circles"] ?? 0) > 1e-3
    if needsDetails {
      // R = eyes x bright, G = folds x smile lines, B = under-eye x circles,
      // each channel already weighted by its slider (like the engine's
      // projected atlas).
      let bright = CGFloat((params["eye.bright"] ?? 0).clamped())
      let smile = CGFloat((params["skin.smile_lines"] ?? 0).clamped())
      let circles = CGFloat((params["eye.dark_circles"] ?? 0).clamped())
      guard let context = canvas.context(rgb: true) else { return }
      context.setBlendMode(.plusLighter)

      if bright > 0 {
        context.setFillColor(CGColor(red: bright, green: 0, blue: 0, alpha: 1))
        ring(context, Self.rightEye)
        ring(context, Self.leftEye)
      }
      if smile > 0 {
        // Nasolabial folds: nose wing to just past the mouth corner.
        context.setStrokeColor(CGColor(red: 0, green: smile, blue: 0, alpha: 1))
        context.setLineWidth(eyeDistance * 0.14)
        context.setLineCap(.round)
        for (wing, corner) in [(129, 61), (358, 291)] {
          let a = bitmapPoints[wing]
          let b = bitmapPoints[corner]
          context.move(to: a)
          context.addLine(
            to: CGPoint(
              x: b.x + down.x * eyeDistance * 0.05, y: b.y + down.y * eyeDistance * 0.05))
          context.strokePath()
        }
      }
      if circles > 0 {
        // Under-eye crescents: the lower lid arc pushed towards the cheek.
        context.setFillColor(CGColor(red: 0, green: 0, blue: circles, alpha: 1))
        for lid in [Self.rightLowerLid, Self.leftLowerLid] {
          let arc = lid.map { bitmapPoints[$0] }
          let shift = CGPoint(x: down.x * eyeDistance * 0.16, y: down.y * eyeDistance * 0.16)
          let lower = arc.reversed().map { CGPoint(x: $0.x + shift.x, y: $0.y + shift.y) }
          let start = arc.map {
            CGPoint(
              x: $0.x + down.x * eyeDistance * 0.04, y: $0.y + down.y * eyeDistance * 0.04)
          }
          let path = CGMutablePath()
          path.addLines(between: start + lower)
          path.closeSubpath()
          context.addPath(path)
          context.fillPath()
        }
      }
      cachedDetails = canvas.mask(
        from: context, feather: eyeDistance * 0.05, frameExtent: frameExtent)
    }

    if (params["skin.clarity"] ?? 0) > 1e-3 {
      // The clarity kernel reads the face oval from G.
      cachedFace = gray(feather: eyeDistance * 0.1) { c in
        c.setFillColor(gray: 1, alpha: 1)
        ring(c, Self.faceOval)
      }
    }
  }

  private func load() -> Kernels? {
    if let kernels { return kernels }
    guard !loadFailed else { return nil }
    guard let data = SkinChain.libraryData() else {
      loadFailed = true
      return nil
    }
    do {
      kernels = Kernels(
        teeth: try CIColorKernel(functionName: "teethWhiten", fromMetalLibraryData: data),
        details: try CIKernel(functionName: "detailsLift", fromMetalLibraryData: data),
        clarity: try CIKernel(functionName: "claritySharpen", fromMetalLibraryData: data))
      return kernels
    } catch {
      NSLog("bg_camera: retouch kernels unavailable: \(error)")
      loadFailed = true
      return nil
    }
  }
}

extension Double {
  fileprivate func clamped() -> Double { Swift.min(Swift.max(self, 0), 1) }
}
