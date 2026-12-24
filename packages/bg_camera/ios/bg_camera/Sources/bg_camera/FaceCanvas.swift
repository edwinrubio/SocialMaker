import CoreGraphics
import CoreImage

/// A small bitmap canvas covering only the face's bounding box (padded),
/// shared by every landmark-drawn mask. Drawing the face alone instead of
/// the whole camera frame gives the masks several times the resolution for
/// fewer pixels.
struct FaceCanvas {
  let width: Int
  let height: Int
  /// The landmarks in bitmap pixels (y down).
  let points: [CGPoint]
  /// The camera-frame rect the bitmap covers, in frame pixels (y down).
  private let region: CGRect

  /// [points] are normalized (0..1, y down) over a camera frame of
  /// [frameSize]; the bitmap's longest side is [longSide] pixels.
  init?(points: [CGPoint], frameSize: CGSize, longSide: CGFloat) {
    guard !points.isEmpty, frameSize.width > 0, frameSize.height > 0 else { return nil }
    var minX = CGFloat.greatestFiniteMagnitude
    var minY = CGFloat.greatestFiniteMagnitude
    var maxX = -CGFloat.greatestFiniteMagnitude
    var maxY = -CGFloat.greatestFiniteMagnitude
    for p in points {
      minX = min(minX, p.x * frameSize.width)
      minY = min(minY, p.y * frameSize.height)
      maxX = max(maxX, p.x * frameSize.width)
      maxY = max(maxY, p.y * frameSize.height)
    }
    let pad = max(maxX - minX, maxY - minY) * Self.padding
    let region = CGRect(
      x: minX - pad, y: minY - pad, width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad)
    guard region.width > 1, region.height > 1 else { return nil }
    let scale = longSide / max(region.width, region.height)
    let width = Int((region.width * scale).rounded(.up))
    let height = Int((region.height * scale).rounded(.up))
    guard width > 0, height > 0 else { return nil }
    let sx = CGFloat(width) / region.width
    let sy = CGFloat(height) / region.height
    self.width = width
    self.height = height
    self.region = region
    self.points = points.map {
      CGPoint(
        x: ($0.x * frameSize.width - region.minX) * sx,
        y: ($0.y * frameSize.height - region.minY) * sy)
    }
  }

  /// Margin around the landmarks' bounding box, as a fraction of its
  /// longest side: room for the feathering and the shapes drawn past the
  /// face contour.
  static let padding: CGFloat = 0.3

  /// The padded face box of [points] in the pixels of an image that shows
  /// the camera frame of [frameExtent] aspect-filled into [extent] (y up).
  static func outputRect(points: [CGPoint], frameExtent: CGRect, extent: CGRect) -> CGRect? {
    guard let canvas = FaceCanvas(points: points, frameSize: frameExtent.size, longSide: 8)
    else { return nil }
    let scale = max(extent.width / frameExtent.width, extent.height / frameExtent.height)
    let frameRect = CGRect(
      x: canvas.region.minX, y: frameExtent.height - canvas.region.maxY,
      width: canvas.region.width, height: canvas.region.height)
    let rect = frameRect.applying(CGAffineTransform(scaleX: scale, y: scale))
      .offsetBy(
        dx: extent.midX - frameExtent.width * scale / 2,
        dy: extent.midY - frameExtent.height * scale / 2)
    let clipped = rect.integral.intersection(extent)
    return clipped.isNull || clipped.isEmpty ? nil : clipped
  }

  /// A black context drawn in y-down bitmap pixels (like the landmarks).
  func context(rgb: Bool = false) -> CGContext? {
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: rgb ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(),
        bitmapInfo: rgb ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue)
    else { return nil }
    // Landmarks are y-down; Quartz draws y-up.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    if rgb {
      context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    } else {
      context.setFillColor(gray: 0, alpha: 1)
    }
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context
  }

  /// [context]'s bitmap blurred by [radius] bitmap pixels and laid over the
  /// camera frame of [frameExtent] (y up); transparent outside the face box.
  func mask(from context: CGContext, feather radius: CGFloat, frameExtent: CGRect) -> CIImage? {
    guard let cgImage = context.makeImage() else { return nil }
    let raw = CIImage(cgImage: cgImage)
    let feathered = raw.clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(0.5, radius)])
      .cropped(to: raw.extent)
    return feathered
      .transformed(
        by: CGAffineTransform(
          scaleX: region.width / CGFloat(width), y: region.height / CGFloat(height))
      )
      .transformed(
        by: CGAffineTransform(
          translationX: frameExtent.minX + region.minX,
          y: frameExtent.minY + frameExtent.height - region.maxY))
  }
}

extension CIImage {
  /// An image laid over the camera frame of [frameExtent], moved to where
  /// that frame lands when it is aspect-filled into [extent].
  func mapped(fromFrame frameExtent: CGRect, to extent: CGRect) -> CIImage {
    let scale = max(extent.width / frameExtent.width, extent.height / frameExtent.height)
    return transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      .transformed(
        by: CGAffineTransform(
          translationX: extent.midX - frameExtent.midX * scale,
          y: extent.midY - frameExtent.midY * scale))
  }
}
