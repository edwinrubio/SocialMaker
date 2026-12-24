import CoreImage
import Foundation

/// The beauty_engine reshape sliders (family C) running natively per frame:
/// each slider is a chain of liquify ops (stretch / enlarge / narrow) in a
/// face-local frame, resolved to pixels from the live landmarks and
/// evaluated per pixel by the `warpFace` kernel (inverse mapping), so face
/// shape, eyes, nose, mouth and brows reshape live and record directly.
///
/// Geometry is a 1:1 port of beauty_engine's warp_ops.dart + features.dart.
/// All math runs in y-DOWN pixel coordinates (like the landmarks); the
/// kernel converts from Core Image's y-up space.
final class ReshapeWarper {
  // MARK: - Op model (warp_ops.dart)

  private enum OpType: Int { case stretch = 0, enlarge = 1, narrow = 2 }

  private struct WarpOp {
    let type: OpType
    let anchor: [Int]
    var offset: CGPoint = .zero
    var d: CGPoint = .zero
    let r: CGFloat
    let w: CGFloat

    /// Mirrored to the other side of the face (x -> -x), anchored elsewhere.
    func mirror(_ otherAnchor: [Int]) -> WarpOp {
      WarpOp(
        type: type, anchor: otherAnchor, offset: CGPoint(x: -offset.x, y: offset.y),
        d: CGPoint(x: -d.x, y: d.y), r: r, w: w)
    }
  }

  private struct Feature {
    let key: String
    let pos: [WarpOp]
    var neg: [WarpOp] = []
  }

  private struct ResolvedOp {
    let type: OpType
    let s: CGPoint
    let e: CGPoint
    let r: CGFloat
    let w: CGFloat

    func apply(_ x: CGPoint) -> CGPoint {
      switch type {
      case .stretch:
        let f = max(0, min(1, 1 - hypot(x.x - s.x, x.y - s.y) / r))
        return CGPoint(x: x.x - (e.x - s.x) * f * w, y: x.y - (e.y - s.y) * f * w)
      case .enlarge:
        let f = max(0, min(1, 1 - hypot(x.x - e.x, x.y - e.y) / (1.2 * r)))
        let k = 1 - w * f
        return CGPoint(x: e.x + (x.x - e.x) * k, y: e.y + (x.y - e.y) * k)
      case .narrow:
        let d = hypot(x.x - e.x, x.y - e.y)
        let k = max(1e-4, min(1, 1 - w * (1 - (d / r) * (d / r))))
        return CGPoint(x: e.x + (x.x - e.x) / k, y: e.y + (x.y - e.y) / k)
      }
    }
  }

  /// A face's local frame in pixels (y-down): x towards the face's left
  /// eye, y towards the forehead, unit = interocular distance.
  private struct FaceFrame {
    let points: [CGPoint]
    let ex: CGPoint
    let ey: CGPoint
    let scale: CGFloat
    let center: CGPoint

    init?(points: [CGPoint]) {
      guard points.count >= 478 else { return nil }
      self.points = points
      let right = points[468]
      let left = points[473]
      let distance = hypot(left.x - right.x, left.y - right.y)
      guard distance > 1 else { return nil }
      scale = distance
      ex = CGPoint(x: (left.x - right.x) / distance, y: (left.y - right.y) / distance)
      // Perpendicular pointing up (image y grows downwards).
      ey = CGPoint(x: ex.y, y: -ex.x)
      center = points[168]
    }

    func anchor(_ idx: [Int]) -> CGPoint {
      var x: CGFloat = 0
      var y: CGFloat = 0
      for i in idx {
        x += points[i].x
        y += points[i].y
      }
      return CGPoint(x: x / CGFloat(idx.count), y: y / CGFloat(idx.count))
    }

    func toImage(_ local: CGPoint) -> CGPoint {
      CGPoint(
        x: (ex.x * local.x + ey.x * local.y) * scale,
        y: (ex.y * local.x + ey.y * local.y) * scale)
    }

    /// Yaw rebalance: far-side ops attenuated, near side slightly boosted.
    func sideWeight(_ p: CGPoint, yaw: CGFloat) -> CGFloat {
      let x = ((p.x - center.x) * ex.x + (p.y - center.y) * ex.y) / scale
      if abs(x) < 0.15 || yaw == 0 { return 1 }
      let t = max(0, min(1, abs(yaw) / 30))
      let farSide = (x < 0) == (yaw < 0)
      return farSide ? 1 - 0.5 * t : 1 + 0.15 * t
    }

    func resolve(_ op: WarpOp, yaw: CGFloat) -> ResolvedOp {
      let base = anchor(op.anchor)
      let shift = toImage(op.offset)
      let a = CGPoint(x: base.x + shift.x, y: base.y + shift.y)
      let move = toImage(op.d)
      return ResolvedOp(
        type: op.type, s: a, e: CGPoint(x: a.x + move.x, y: a.y + move.y),
        r: op.r * scale, w: op.w * sideWeight(a, yaw: yaw))
    }
  }

  // MARK: - Feature table (features.dart, verbatim)

  /// Image-left contour (subject's right), top to bottom, and its mirror.
  private static let contourL = [234, 93, 132, 58, 172, 136, 150, 149, 176, 148]
  private static let contourR = [454, 323, 361, 288, 397, 365, 379, 378, 400, 377]

  private static func st(_ a: [Int], _ dx: CGFloat, _ dy: CGFloat, _ r: CGFloat, _ w: CGFloat)
    -> WarpOp
  {
    WarpOp(type: .stretch, anchor: a, d: CGPoint(x: dx, y: dy), r: r, w: w)
  }

  private static func sym(_ pairs: [(Int, Int, ([Int]) -> WarpOp)]) -> [WarpOp] {
    pairs.flatMap { (left, right, make) in [make([left]), make([left]).mirror([right])] }
  }

  private static func contour(
    _ which: [Int], _ dx: CGFloat, _ dy: CGFloat, _ r: CGFloat, _ w: CGFloat
  ) -> [WarpOp] {
    sym(which.map { i in (contourL[i], contourR[i], { st($0, dx, dy, r, w) }) })
  }

  private static let features: [Feature] = [
    Feature(key: "shape.slim", pos: contour([1, 2, 3, 4, 5, 6], 0.10, 0, 0.45, 0.5)),
    Feature(
      key: "shape.small_face",
      pos: contour([0, 1, 2, 3, 4, 5], 0.08, 0.02, 0.45, 0.5) + [st([152], 0, 0.08, 0.5, 0.5)]),
    Feature(
      key: "shape.v_shape",
      pos: contour([4, 5, 6, 7], 0.12, 0.06, 0.35, 0.5)
        + contour([8, 9], 0.05, 0.03, 0.25, 0.5)),
    Feature(key: "shape.width", pos: contour([0, 1], 0.10, 0, 0.40, 0.5)),
    Feature(
      key: "shape.cheekbones",
      pos: contour([0], 0.08, 0, 0.35, 0.5)
        + sym([(127, 356, { st($0, 0.06, 0, 0.30, 0.5) })])),
    Feature(key: "shape.jaw", pos: contour([3, 4], 0.12, 0.02, 0.35, 0.5)),
    Feature(key: "shape.chin", pos: [st([152], 0, -0.12, 0.50, 0.5)]),
    Feature(
      key: "shape.shorten",
      pos: [st([152], 0, 0.15, 0.90, 0.3)] + contour([8, 9], 0, 0.10, 0.6, 0.3)),
    Feature(key: "shape.forehead", pos: [st([10], 0, 0.10, 0.70, 0.5)]),
    Feature(key: "shape.upper_third", pos: [st([151], 0, 0.12, 0.60, 0.5)]),
    Feature(
      key: "shape.middle_third",
      pos: [st([2], 0, -0.08, 0.55, 0.5), st([13, 14], 0, -0.05, 0.55, 0.5)]),
    Feature(
      key: "shape.lower_third",
      pos: [st([152], 0, -0.10, 0.70, 0.5), st([17], 0, -0.04, 0.40, 0.5)]),
    Feature(
      key: "eye.size",
      pos: sym([(468, 473, { WarpOp(type: .enlarge, anchor: $0, r: 0.38, w: 0.3) })]),
      neg: sym([(468, 473, { WarpOp(type: .narrow, anchor: $0, r: 0.38, w: 0.3) })])),
    Feature(key: "eye.distance", pos: sym([(468, 473, { st($0, -0.06, 0, 0.35, 0.6) })])),
    Feature(key: "eye.position", pos: sym([(468, 473, { st($0, 0, 0.06, 0.35, 0.6) })])),
    Feature(
      key: "eye.slant",
      pos: sym([(33, 263, { st($0, 0, 0.05, 0.22, 0.6) })])
        + sym([(133, 362, { st($0, 0, -0.03, 0.18, 0.6) })])),
    Feature(key: "eye.inner_corner", pos: sym([(133, 362, { st($0, 0.04, 0, 0.12, 0.6) })])),
    Feature(key: "nose.width", pos: sym([(129, 358, { st($0, 0.06, 0, 0.25, 0.6) })])),
    Feature(key: "nose.bridge", pos: sym([(122, 351, { st($0, 0.045, 0, 0.18, 0.6) })])),
    Feature(key: "nose.length", pos: [st([4, 1, 2], 0, 0.06, 0.30, 0.5)]),
    Feature(key: "nose.root", pos: sym([(193, 417, { st($0, 0.045, 0, 0.15, 0.6) })])),
    Feature(
      key: "nose.tip",
      pos: [WarpOp(type: .enlarge, anchor: [4], r: 0.20, w: 0.4)],
      neg: [WarpOp(type: .narrow, anchor: [4], r: 0.20, w: 0.4)]),
    Feature(
      key: "mouth.size",
      pos: [WarpOp(type: .enlarge, anchor: [13, 14], r: 0.50, w: 0.2)],
      neg: [WarpOp(type: .narrow, anchor: [13, 14], r: 0.50, w: 0.2)]),
    Feature(key: "mouth.width", pos: sym([(61, 291, { st($0, -0.08, 0, 0.25, 0.5) })])),
    Feature(key: "mouth.position", pos: [st([13, 14], 0, 0.06, 0.45, 0.6)]),
    Feature(key: "mouth.smile", pos: sym([(61, 291, { st($0, -0.02, 0.07, 0.18, 0.6) })])),
    Feature(
      key: "mouth.plump",
      pos: [st([0], 0, 0.03, 0.22, 0.6), st([17], 0, -0.038, 0.22, 0.6)]),
    // Not mirrored on purpose: one corner up, the other down.
    Feature(
      key: "mouth.lopsided",
      pos: [st([61], 0, 0.05, 0.18, 0.6), st([291], 0, -0.05, 0.18, 0.6)]),
    Feature(key: "brow.position", pos: sym([(105, 334, { st($0, 0, 0.06, 0.40, 0.6) })])),
    Feature(key: "brow.distance", pos: sym([(55, 285, { st($0, -0.05, 0, 0.25, 0.6) })])),
    Feature(
      key: "brow.tilt",
      pos: sym([(46, 276, { st($0, 0, 0.05, 0.22, 0.6) })])
        + sym([(55, 285, { st($0, 0, -0.02, 0.18, 0.6) })])),
    Feature(key: "brow.arch", pos: sym([(52, 282, { st($0, 0, 0.05, 0.15, 0.6) })])),
  ]

  static let keys: Set<String> = Set(features.map(\.key))

  static func active(_ params: [String: Double]) -> Bool {
    features.contains { abs(params[$0.key] ?? 0) > 1e-3 }
  }

  // MARK: - Kernel

  private static let maxOps = 96

  /// Displacement at slider = 1 relative to the feature table's (the
  /// table alone was too timid at full strength); the fold guard still
  /// caps combinations that would tear the image.
  static let gain: CGFloat = 1.4

  private var kernel: CIKernel?
  private var loadFailed = false
  /// Fold-guard cache: (params signature, frames since computed, scale).
  private var guardSignature: String = ""
  private var guardAge = 0
  private var guardScale: CGFloat = 1
  private static let guardRefreshFrames = 15

  /// [image] with the active reshape sliders in [params] applied. [points]
  /// are y-DOWN pixel landmarks in [image]'s coordinate space (origin at
  /// its top-left). [yaw] is the head yaw in degrees.
  func apply(
    to image: CIImage, params: [String: Double], points: [CGPoint], yaw: CGFloat
  ) -> CIImage {
    guard let kernel = load(), let frame = FaceFrame(points: points) else { return image }
    let fade = max(0, min(1, 1 - (abs(yaw) - 20) / 25))
    guard fade > 0 else { return image }

    var chains: [(CGFloat, [ResolvedOp])] = []
    for feature in Self.features {
      let raw = max(-1, min(1, params[feature.key] ?? 0))
      let value = CGFloat(raw) * fade * Self.gain
      guard abs(value) > 1e-3 else { continue }
      let negOps = feature.neg
      let ops = value > 0 ? feature.pos : (negOps.isEmpty ? feature.pos : negOps)
      // Without dedicated negative ops, a negative value reverses the field.
      let signed = value < 0 && negOps.isEmpty ? value : abs(value)
      chains.append((signed, ops.map { frame.resolve($0, yaw: yaw) }))
    }
    guard !chains.isEmpty else { return image }

    let guardScale = foldGuard(chains: chains, frame: frame, params: params)
    if guardScale < 1 {
      chains = chains.map { (value, ops) in (value * guardScale, ops) }
    }

    var total = 0
    for chain in chains { total += chain.1.count }
    guard total <= Self.maxOps else { return image }

    // Face patch: displacement fades to zero towards its border.
    var minX = CGFloat.greatestFiniteMagnitude
    var minY = CGFloat.greatestFiniteMagnitude
    var maxX = -CGFloat.greatestFiniteMagnitude
    var maxY = -CGFloat.greatestFiniteMagnitude
    for p in points {
      minX = min(minX, p.x)
      minY = min(minY, p.y)
      maxX = max(maxX, p.x)
      maxY = max(maxY, p.y)
    }
    let pad = max(maxX - minX, maxY - minY) * 0.6
    let extent = image.extent
    let height = extent.height
    let area = CIVector(
      x: max(extent.minX, minX - pad), y: max(0, minY - pad),
      z: min(extent.maxX, maxX + pad), w: min(height, maxY + pad))

    // Ops as a 2-row RGBAf data image. Bitmap rows go top-down while Core
    // Image samples y-up, so the FIRST data row lands at y=1.5 (where the
    // kernel reads the (type, w, r, chainValue) tuple) and the second at
    // y=0.5 (the positions).
    var a = [Float](repeating: 0, count: Self.maxOps * 4)
    var b = [Float](repeating: 0, count: Self.maxOps * 4)
    var i = 0
    var maxReach: CGFloat = 0
    for (value, ops) in chains {
      for (k, op) in ops.enumerated() {
        a[i * 4] = Float(op.type.rawValue)
        a[i * 4 + 1] = Float(op.w)
        a[i * 4 + 2] = Float(op.r)
        a[i * 4 + 3] = k == 0 ? Float(value) : 0
        b[i * 4] = Float(op.s.x)
        b[i * 4 + 1] = Float(op.s.y)
        b[i * 4 + 2] = Float(op.e.x)
        b[i * 4 + 3] = Float(op.e.y)
        maxReach = max(maxReach, op.r)
        i += 1
      }
    }
    let data = (a + b).withUnsafeBufferPointer { Data(buffer: $0) }
    let ops = CIImage(
      bitmapData: data, bytesPerRow: Self.maxOps * 16,
      size: CGSize(width: Self.maxOps, height: 2), format: .RGBAf, colorSpace: nil)

    let reach = maxReach * 1.5
    // Only the face patch is warped (the kernel returns the source past
    // it), so only that rect is rendered and laid back over the frame.
    let patch = CGRect(
      x: area.x, y: height - area.w, width: area.z - area.x, height: area.w - area.y
    ).integral.intersection(extent)
    guard !patch.isNull, !patch.isEmpty else { return image }
    let out = kernel.apply(
      extent: patch,
      roiCallback: { index, rect in
        index == 0 ? rect.insetBy(dx: -reach, dy: -reach) : ops.extent
      },
      arguments: [image, ops, Float(i), Float(height), area])
    return out?.cropped(to: patch).composited(over: image) ?? image
  }

  /// Largest global scale (<= 1) that keeps the combined field fold-free,
  /// recomputed when the sliders change and every few frames otherwise
  /// (a coarse port of beauty_engine's foldGuardScale).
  private func foldGuard(
    chains: [(CGFloat, [ResolvedOp])], frame: FaceFrame, params: [String: Double]
  ) -> CGFloat {
    let signature = Self.features.compactMap { feature -> String? in
      let v = params[feature.key] ?? 0
      return abs(v) > 1e-3 ? "\(feature.key)=\(v)" : nil
    }.joined(separator: ",")
    if signature == guardSignature, guardAge < Self.guardRefreshFrames {
      guardAge += 1
      return guardScale
    }
    guardSignature = signature
    guardAge = 0
    guardScale = Self.foldGuardScale(chains: chains, frame: frame)
    return guardScale
  }

  private static func foldGuardScale(
    chains: [(CGFloat, [ResolvedOp])], frame: FaceFrame, minJacobian: CGFloat = 0.3, steps: Int = 24
  ) -> CGFloat {
    guard chains.count >= 2 else { return 1 }
    var minX = CGFloat.greatestFiniteMagnitude
    var minY = CGFloat.greatestFiniteMagnitude
    var maxX = -CGFloat.greatestFiniteMagnitude
    var maxY = -CGFloat.greatestFiniteMagnitude
    for p in frame.points {
      minX = min(minX, p.x)
      minY = min(minY, p.y)
      maxX = max(maxX, p.x)
      maxY = max(maxY, p.y)
    }
    let inflate = (maxX - minX) * 0.3
    let left = minX - inflate
    let top = minY - inflate
    let hx = (maxX - minX + 2 * inflate) / CGFloat(steps)
    let hy = (maxY - minY + 2 * inflate) / CGFloat(steps)

    func field(_ x: CGPoint, scale: CGFloat) -> CGPoint {
      var dx: CGFloat = 0
      var dy: CGFloat = 0
      for (value, ops) in chains {
        var y = x
        for op in ops { y = op.apply(y) }
        dx += (y.x - x.x) * value * scale
        dy += (y.y - x.y) * value * scale
      }
      return CGPoint(x: dx, y: dy)
    }

    func worst(_ scale: CGFloat) -> CGFloat {
      var minJ = CGFloat.greatestFiniteMagnitude
      for j in 0...steps {
        for i in 0...steps {
          let x = CGPoint(x: left + CGFloat(i) * hx, y: top + CGFloat(j) * hy)
          let d = field(x, scale: scale)
          let dxp = field(CGPoint(x: x.x + hx * 0.5, y: x.y), scale: scale)
          let dyp = field(CGPoint(x: x.x, y: x.y + hy * 0.5), scale: scale)
          let ax = CGPoint(x: (dxp.x - d.x) / (hx * 0.5), y: (dxp.y - d.y) / (hx * 0.5))
          let ay = CGPoint(x: (dyp.x - d.x) / (hy * 0.5), y: (dyp.y - d.y) / (hy * 0.5))
          minJ = min(minJ, (1 + ax.x) * (1 + ay.y) - ax.y * ay.x)
        }
      }
      return minJ
    }

    if worst(1) >= minJacobian { return 1 }
    var lo: CGFloat = 0
    var hi: CGFloat = 1
    for _ in 0..<6 {
      let mid = (lo + hi) / 2
      if worst(mid) >= minJacobian { lo = mid } else { hi = mid }
    }
    return lo
  }

  private func load() -> CIKernel? {
    if let kernel { return kernel }
    guard !loadFailed else { return nil }
    guard let data = SkinChain.libraryData() else {
      loadFailed = true
      return nil
    }
    do {
      kernel = try CIKernel(functionName: "warpFace", fromMetalLibraryData: data)
      return kernel
    } catch {
      NSLog("bg_camera: warp kernel unavailable: \(error)")
      loadFailed = true
      return nil
    }
  }
}
