import CoreGraphics
import CoreImage
import Foundation

/// The beauty_engine makeup layers (family D) painted natively per frame, so
/// makeup shows live and records without any post step. The engine paints a
/// canonical-UV atlas and mesh-warps it; here each layer draws its shapes
/// straight from the live landmarks in frame space (same geometry, anchored
/// better), is feathered, and composites as `color x blend mode x coverage`.
final class MakeupPainter {
  /// Longest side of the coverage bitmaps (they cover the face box only).
  private static let bitmapSize: CGFloat = 384
  /// The canonical atlas distance between the outer eye corners (33..263)
  /// in its 512 UV space: every canonical offset and size scales by
  /// (live eye distance / this).
  private static let canonicalEyeDistance: CGFloat = 225.18

  private struct Layer {
    let key: String
    /// Screen blend instead of multiply (highlight).
    let screen: Bool
    let defaultColor: UInt32
    /// Opacity at slider = 1.
    let maxOpacity: Double
    /// Share of the flat color mixed into the multiply, so the pigment
    /// shows instead of only darkening the skin.
    let tint: Double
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
    Layer(key: "makeup.lips", screen: false, defaultColor: 0xB81E46, maxOpacity: 0.9, tint: 0.35, blur: 1.5) { c, g in
      let path = CGMutablePath()
      path.addLines(between: lipsOuter.map(g.at))
      path.closeSubpath()
      path.addLines(between: lipsInner.map(g.at))
      path.closeSubpath()
      c.addPath(path)
      c.fillPath(using: .evenOdd)
    },
    Layer(key: "makeup.blush", screen: false, defaultColor: 0xE85C78, maxOpacity: 0.7, tint: 0.3, blur: 16) { c, g in
      for (i, dx) in [(50, CGFloat(-4)), (280, CGFloat(4))] {
        let center = g.at(i) + g.offset(dx, -2)
        g.oval(c, center: center, width: 60, height: 40)
      }
    },
    Layer(key: "makeup.eyeshadow", screen: false, defaultColor: 0x8A5548, maxOpacity: 0.85, tint: 0.15, blur: 5) { c, g in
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
    Layer(key: "makeup.eyeliner", screen: false, defaultColor: 0x140C10, maxOpacity: 1.0, tint: 0.3, blur: 0.8) { c, g in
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
    Layer(key: "makeup.brows", screen: false, defaultColor: 0x4A3428, maxOpacity: 0.8, tint: 0.1, blur: 2) { c, g in
      for brow in [rightBrow, leftBrow] {
        let path = CGMutablePath()
        path.addLines(between: brow.map(g.at))
        path.closeSubpath()
        c.addPath(path)
        c.fillPath()
      }
    },
    Layer(key: "makeup.contour", screen: false, defaultColor: 0x9A6E58, maxOpacity: 0.7, tint: 0, blur: 12) { c, g in
      for (a, b) in [(234, 192), (454, 416)] {
        g.line(c, g.at(a), g.at(b), width: 22)
      }
    },
    Layer(key: "makeup.highlight", screen: true, defaultColor: 0x8C8070, maxOpacity: 0.55, tint: 0, blur: 4) { c, g in
      g.line(c, g.at(6), g.at(4), width: 6)
      for i in [117, 346] {
        g.oval(c, center: g.at(i) + g.offset(0, 4), width: 34, height: 16)
      }
      g.oval(c, center: g.at(151), width: 40, height: 22)
    },
  ]

  private var cachedPoints: [CGPoint]?
  private var cachedMasks: [String: CIImage] = [:]
  private var kernel: CIColorKernel?
  private var loadFailed = false

  /// True when any layer in [params] is on.
  static func active(_ params: [String: Double]) -> Bool {
    layers.contains { (params[$0.key] ?? 0) > 1e-3 }
  }

  /// [image] (nonlinear sRGB values) with the makeup layers in [params]
  /// applied. [points] are normalized (0..1, y down) over the camera frame
  /// of [frameExtent], which is shown aspect-filled into [outputExtent];
  /// [image] may be any crop of that output. Returns [image] untouched
  /// without landmarks or active layers.
  func apply(
    to image: CIImage, params: [String: Double], colors: [String: UInt32],
    points: [CGPoint]?, frameExtent: CGRect, outputExtent: CGRect
  ) -> CIImage {
    guard let points, points.count >= 478, let kernel = load() else { return image }
    if !(cachedPoints?.elementsEqual(points) ?? false) {
      cachedMasks = [:]
      cachedPoints = points
    }
    var result = image
    let extent = image.extent
    var canvas: FaceCanvas?
    for layer in Self.layers {
      let value = (params[layer.key] ?? 0).clamp01()
      guard value > 1e-3 else { continue }
      if canvas == nil {
        canvas = FaceCanvas(points: points, frameSize: frameExtent.size, longSide: Self.bitmapSize)
      }
      guard let canvas,
        let mask = coverage(for: layer, canvas: canvas, frameExtent: frameExtent)?
          .mapped(fromFrame: frameExtent, to: outputExtent)
      else { continue }
      let rgb = colors[layer.key] ?? layer.defaultColor
      let color = CIVector(
        x: CGFloat((rgb >> 16) & 0xFF) / 255,
        y: CGFloat((rgb >> 8) & 0xFF) / 255,
        z: CGFloat(rgb & 0xFF) / 255)
      result =
        kernel.apply(
          extent: extent,
          arguments: [
            result, mask, color, Float(value * layer.maxOpacity), Float(layer.tint),
            Float(layer.screen ? 1 : 0),
          ]) ?? result
    }
    return result
  }

  /// The layer's feathered white-on-black coverage laid over the camera
  /// frame, cached until the landmarks change.
  private func coverage(for layer: Layer, canvas: FaceCanvas, frameExtent: CGRect) -> CIImage? {
    if let cached = cachedMasks[layer.key] { return cached }
    guard let context = canvas.context() else { return nil }
    context.setFillColor(gray: 1, alpha: 1)
    context.setStrokeColor(gray: 1, alpha: 1)

    let right = canvas.points[33]
    let left = canvas.points[263]
    let eyeDistance = hypot(left.x - right.x, left.y - right.y)
    guard eyeDistance > 1 else { return nil }
    let f = eyeDistance / Self.canonicalEyeDistance
    let ex = CGPoint(x: (left.x - right.x) / eyeDistance, y: (left.y - right.y) / eyeDistance)
    // Perpendicular towards the forehead (bitmap y still grows downwards
    // here; the flip is a transform on the context, not on the points).
    let ey = CGPoint(x: ex.y, y: -ex.x)

    layer.draw(context, Geometry(points: canvas.points, f: f, ex: ex, ey: ey))
    let mask = canvas.mask(from: context, feather: layer.blur * f, frameExtent: frameExtent)
    cachedMasks[layer.key] = mask
    return mask
  }

  private func load() -> CIColorKernel? {
    if let kernel { return kernel }
    guard !loadFailed else { return nil }
    guard let data = SkinChain.libraryData() else {
      loadFailed = true
      return nil
    }
    do {
      kernel = try CIColorKernel(functionName: "makeupTint", fromMetalLibraryData: data)
      return kernel
    } catch {
      NSLog("bg_camera: makeup kernel unavailable: \(error)")
      loadFailed = true
      return nil
    }
  }
}

extension CGPoint {
  static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
}

extension Double {
  fileprivate func clamp01() -> Double { Swift.min(Swift.max(self, 0), 1) }
}
