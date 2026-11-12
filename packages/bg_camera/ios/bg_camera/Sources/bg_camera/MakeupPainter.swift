import CoreGraphics
import CoreImage
import Foundation

/// The beauty_engine makeup layers (family D) painted natively per frame, so
/// makeup shows live and records without any post step. The engine paints a
/// canonical-UV atlas and mesh-warps it; here each layer draws its shapes
/// straight from the live landmarks in frame space (same geometry, anchored
/// better), is feathered, and composites as `color x blend mode x coverage`.
final class MakeupPainter {
  /// Longest side of the coverage bitmaps.
  private static let bitmapSize: CGFloat = 512
  /// The canonical atlas distance between the outer eye corners (33..263)
  /// in its 512 UV space: every canonical offset and size scales by
  /// (live eye distance / this).
  private static let canonicalEyeDistance: CGFloat = 225.18

  private struct Layer {
    let key: String
    /// Screen blend instead of multiply (highlight).
    let screen: Bool
    let defaultColor: UInt32
    let maxOpacity: Double
    /// Blur radius and shape drawing in canonical units (scaled by `f`).
    let blur: CGFloat
    let draw: (CGContext, Geometry) -> Void
  }

  /// Landmarks resolved into the coverage bitmap's space.
  struct Geometry {
    let points: [CGPoint]
    /// Canonical unit -> bitmap pixels.
    let f: CGFloat
    /// Face axes in bitmap space: `ex` towards the face's left eye,
    /// `ey` towards the forehead.
    let ex: CGPoint
    let ey: CGPoint

    func at(_ index: Int) -> CGPoint { points[index] }

    /// A canonical-space offset in bitmap pixels.
    func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
      // Canonical y grows towards the chin; `ey` points to the forehead.
      CGPoint(
        x: (ex.x * dx - ey.x * dy) * f,
        y: (ex.y * dx - ey.y * dy) * f)
    }

    func oval(_ context: CGContext, center: CGPoint, width: CGFloat, height: CGFloat) {
      context.fillEllipse(
        in: CGRect(
          x: center.x - width * f / 2, y: center.y - height * f / 2,
          width: width * f, height: height * f))
    }

    func line(_ context: CGContext, _ a: CGPoint, _ b: CGPoint, width: CGFloat) {
      context.setLineWidth(width * f)
      context.setLineCap(.round)
      context.move(to: a)
      context.addLine(to: b)
      context.strokePath()
    }
  }

  private static let upperLidRight = [33, 246, 161, 160, 159, 158, 157, 173, 133]
  private static let upperLidLeft = [263, 466, 388, 387, 386, 385, 384, 398, 362]
  private static let lipsOuter = [
    61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185,
  ]
  private static let lipsInner = [
    78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191,
  ]
  private static let rightBrow = [46, 53, 52, 65, 55, 107, 66, 105, 63, 70]
  private static let leftBrow = [276, 283, 282, 295, 285, 336, 296, 334, 293, 300]

  private static let layers: [Layer] = [
    Layer(key: "makeup.lips", screen: false, defaultColor: 0xC0405A, maxOpacity: 0.6, blur: 1.5) { c, g in
      let path = CGMutablePath()
      path.addLines(between: lipsOuter.map(g.at))
      path.closeSubpath()
      path.addLines(between: lipsInner.map(g.at))
      path.closeSubpath()
      c.addPath(path)
      c.fillPath(using: .evenOdd)
    },
    Layer(key: "makeup.blush", screen: false, defaultColor: 0xF08A8A, maxOpacity: 0.35, blur: 16) { c, g in
      for (i, dx) in [(50, CGFloat(-4)), (280, CGFloat(4))] {
        let center = g.at(i) + g.offset(dx, -2)
        g.oval(c, center: center, width: 60, height: 40)
      }
    },
    Layer(key: "makeup.eyeshadow", screen: false, defaultColor: 0xB08070, maxOpacity: 0.5, blur: 5) { c, g in
      for lid in [upperLidRight, upperLidLeft] {
        let top = lid.map(g.at)
        let lift = g.offset(0, 16)
        let band = top + top.reversed().map { $0 + lift }
        let path = CGMutablePath()
        path.addLines(between: band)
        path.closeSubpath()
        c.addPath(path)
        c.fillPath()
      }
    },
    Layer(key: "makeup.eyeliner", screen: false, defaultColor: 0x201418, maxOpacity: 0.85, blur: 0.8) { c, g in
      for (lid, wing) in [
        (upperLidRight, CGPoint(x: -7, y: -4)), (upperLidLeft, CGPoint(x: 7, y: -4)),
      ] {
        let lift = g.offset(0, 0.8)
        c.setLineWidth(2.2 * g.f)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.move(to: g.at(lid.last!))
        for i in lid.dropLast().reversed() {
          c.addLine(to: g.at(i) + lift)
        }
        let end = g.at(lid.first!) + lift + g.offset(wing.x, -wing.y)
        c.addLine(to: end)
        c.strokePath()
      }
    },
    Layer(key: "makeup.brows", screen: false, defaultColor: 0x6A5040, maxOpacity: 0.45, blur: 2) { c, g in
      for brow in [rightBrow, leftBrow] {
        let path = CGMutablePath()
        path.addLines(between: brow.map(g.at))
        path.closeSubpath()
        c.addPath(path)
        c.fillPath()
      }
    },
    Layer(key: "makeup.contour", screen: false, defaultColor: 0xB89080, maxOpacity: 0.35, blur: 12) { c, g in
      for (a, b) in [(234, 192), (454, 416)] {
        g.line(c, g.at(a), g.at(b), width: 22)
      }
    },
    Layer(key: "makeup.highlight", screen: true, defaultColor: 0x5A5048, maxOpacity: 0.3, blur: 4) { c, g in
      g.line(c, g.at(6), g.at(4), width: 6)
      for i in [117, 346] {
        g.oval(c, center: g.at(i) + g.offset(0, 4), width: 34, height: 16)
      }
      g.oval(c, center: g.at(151), width: 40, height: 22)
    },
  ]

  private var cachedPoints: [CGPoint]?
  private var cachedMasks: [String: CIImage] = [:]

  /// True when any layer in [params] is on.
  static func active(_ params: [String: Double]) -> Bool {
    layers.contains { (params[$0.key] ?? 0) > 1e-3 }
  }

  /// [image] with the makeup layers in [params] applied. [points] are
  /// normalized (0..1, y down) over the camera frame of [frameExtent];
  /// the masks follow the same aspect fill as the camera into [image]'s
  /// extent. Returns [image] untouched without landmarks or active layers.
  func apply(
    to image: CIImage, params: [String: Double], colors: [String: UInt32],
    points: [CGPoint]?, frameExtent: CGRect
  ) -> CIImage {
    guard let points, points.count >= 478 else { return image }
    if !(cachedPoints?.elementsEqual(points) ?? false) {
      cachedMasks = [:]
      cachedPoints = points
    }
    var result = image
    let extent = image.extent
    for layer in Self.layers {
      let value = (params[layer.key] ?? 0).clamp01()
      guard value > 1e-3 else { continue }
      guard
        let mask = coverage(for: layer, points: points, frameSize: frameExtent.size)?
          .aspectFilled(to: extent)
      else { continue }
      let opacity = value * layer.maxOpacity
      let rgb = colors[layer.key] ?? layer.defaultColor
      let color = CIImage(
        color: CIColor(
          red: CGFloat((rgb >> 16) & 0xFF) / 255,
          green: CGFloat((rgb >> 8) & 0xFF) / 255,
          blue: CGFloat(rgb & 0xFF) / 255)
      ).cropped(to: extent)
      let blended = color.applyingFilter(
        layer.screen ? "CIScreenBlendMode" : "CIMultiplyBlendMode",
        parameters: [kCIInputBackgroundImageKey: result])
      // The mask carries the slider: scale its brightness by the opacity.
      let weighted = mask.applyingFilter(
        "CIColorMatrix",
        parameters: [
          "inputRVector": CIVector(x: CGFloat(opacity), y: 0, z: 0, w: 0),
          "inputGVector": CIVector(x: 0, y: CGFloat(opacity), z: 0, w: 0),
          "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(opacity), w: 0),
        ])
      result = blended.applyingFilter(
        "CIBlendWithMask",
        parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: weighted]
      ).cropped(to: extent)
    }
    return result
  }

  /// The layer's feathered white-on-black coverage over the camera frame,
  /// cached until the landmarks change.
  private func coverage(for layer: Layer, points: [CGPoint], frameSize: CGSize) -> CIImage? {
    if let cached = cachedMasks[layer.key] { return cached }
    guard frameSize.width > 0, frameSize.height > 0 else { return nil }
    let scale = Self.bitmapSize / max(frameSize.width, frameSize.height)
    let width = Int(frameSize.width * scale)
    let height = Int(frameSize.height * scale)
    guard width > 0, height > 0,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }

    // Landmarks are y-down; Quartz draws y-up.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(gray: 1, alpha: 1)
    context.setStrokeColor(gray: 1, alpha: 1)

    let bitmapPoints = points.map {
      CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height))
    }
    let right = bitmapPoints[33]
    let left = bitmapPoints[263]
    let eyeDistance = hypot(left.x - right.x, left.y - right.y)
    guard eyeDistance > 1 else { return nil }
    let f = eyeDistance / Self.canonicalEyeDistance
    let ex = CGPoint(x: (left.x - right.x) / eyeDistance, y: (left.y - right.y) / eyeDistance)
    // Perpendicular towards the forehead (bitmap y still grows downwards
    // here; the flip is a transform on the context, not on the points).
    let ey = CGPoint(x: ex.y, y: -ex.x)

    let geometry = Geometry(points: bitmapPoints, f: f, ex: ex, ey: ey)
    layer.draw(context, geometry)
    guard let cgImage = context.makeImage() else { return nil }

    let radius = max(0.5, layer.blur * f)
    let raw = CIImage(cgImage: cgImage)
    let mask = raw.clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
      .cropped(to: raw.extent)
    cachedMasks[layer.key] = mask
    return mask
  }
}

extension CGPoint {
  static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
}

extension Double {
  fileprivate func clamp01() -> Double { Swift.min(Swift.max(self, 0), 1) }
}
