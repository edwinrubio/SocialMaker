import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// CPU-only image helpers for photos and thumbnails. They never touch a
/// `CIContext`, so they don't queue behind the live beauty rendering on the
/// GPU.
enum ImageWriting {
  /// Copies [buffer] into a `CGImage`. The image owns its pixels, so the
  /// pool can reuse the buffer as soon as this returns.
  static func cgImage(from buffer: CVPixelBuffer) -> CGImage? {
    var image: CGImage?
    guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr else {
      return nil
    }
    return image
  }

  /// [image] scaled so its longest side is at most [longestSide]; the input
  /// itself when it already fits.
  static func scaled(_ image: CGImage, longestSide: CGFloat) -> CGImage? {
    let longest = CGFloat(max(image.width, image.height))
    guard longest > 0 else { return nil }
    guard longest > longestSide else { return image }
    let scale = longestSide / longest
    let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
    let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  /// Encodes [image] as a JPEG at [url] with ImageIO.
  static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
    guard
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw CameraError.cannotWriteImage }
    CGImageDestinationAddImage(
      destination, image,
      [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CameraError.cannotWriteImage }
  }

  /// Saves a small JPEG of [image] at [url]. Thumbnails are optional, so a
  /// failure gives nil instead of throwing.
  @discardableResult
  static func writeThumbnail(
    _ image: CGImage, to url: URL, longestSide: CGFloat = 240, quality: Double = 0.8
  ) -> URL? {
    guard let small = scaled(image, longestSide: longestSide),
      (try? writeJPEG(small, to: url, quality: quality)) != nil
    else { return nil }
    return url
  }
}
