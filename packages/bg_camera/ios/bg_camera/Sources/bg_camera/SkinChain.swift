import CoreImage
import Foundation

/// The beauty_engine skin-retouch chain (edge-preserving blur, spot lift,
/// two ring blurs, frequency-separation blend) running live on the GPU, so
/// the camera's skin matches the photo editor. Kernels live in
/// `SkinChain.ci.metallib` (see SkinChain.ci.metal); when the library can't
/// be loaded the caller falls back to the simple masked smoothing.
final class SkinChain {
  /// Frames whose shorter side exceeds this run the chain at
  /// `workingSize` and the smoothed face is scaled back (the chain's
  /// neighbourhood taps are tuned for ~1080p, and 4K costs too much).
  private static let downscaleThreshold: CGFloat = 1440
  private static let workingSize: CGFloat = 1080

  private struct Kernels {
    let edgeBlur: CIKernel
    let ringBlur: CIKernel
    let spotLift: CIColorKernel
    let smoothBlend: CIColorKernel
  }

  private var kernels: Kernels?
  private var loadFailed = false

  /// [image] with the facial skin inside [mask] retouched by [intensity]
  /// (0..1). [interocular] is the eye distance in [image] pixels, which
  /// scales every neighbourhood like the original shaders. With
  /// [nonlinearInput] the image already carries nonlinear sRGB values (and
  /// comes back that way). Returns nil when the kernels are unavailable.
  func apply(
    to image: CIImage, mask: CIImage, interocular: CGFloat, intensity: Double,
    nonlinearInput: Bool = false
  ) -> CIImage? {
    guard intensity > 0, interocular > 0, let kernels = load() else { return nil }
    let extent = image.extent
    let minDim = min(extent.width, extent.height)
    guard minDim > 0 else { return nil }
    let scale = minDim > Self.downscaleThreshold ? Self.workingSize / minDim : 1

    // The shader math was tuned on nonlinear sRGB values (Flutter images);
    // the pipeline's context works in linear light, so the chain runs
    // between the two tone-curve conversions.
    var src = nonlinearInput ? image : image.applyingFilter("CILinearToSRGBToneCurve")
    var chainMask = mask
    if scale != 1 {
      src = Self.scaled(src, by: scale)
      chainMask = Self.scaled(mask, by: scale)
    }
    let working = src.extent
    let io = interocular * scale

    let step = min(max(io * 0.028, 1), 12)
    let radius = min(max(io * 0.12, 3), 60)
    func run(_ kernel: CIKernel, reach: CGFloat, _ args: [Any]) -> CIImage? {
      kernel.apply(
        extent: working,
        roiCallback: { index, rect in index == 0 ? rect.insetBy(dx: -reach, dy: -reach) : rect },
        arguments: args)
    }
    guard
      let h = run(kernels.edgeBlur, reach: step * 4, [src, chainMask, CIVector(x: step, y: 0), 0.0]),
      let hv = run(kernels.edgeBlur, reach: step * 4, [h, chainMask, CIVector(x: 0, y: step), 1.0]),
      let pre = kernels.spotLift.apply(extent: working, arguments: [src, hv, chainMask]),
      let r1 = run(kernels.ringBlur, reach: radius, [pre, chainMask, radius, 50.0]),
      let r2 = run(kernels.ringBlur, reach: radius, [r1, chainMask, radius, 25.0]),
      let blended = kernels.smoothBlend.apply(
        extent: working, arguments: [src, pre, r1, r2, hv, chainMask, intensity])
    else { return nil }

    var out = nonlinearInput ? blended : blended.applyingFilter("CISRGBToneCurveToLinear")
    if scale != 1 {
      // Only the face came out at working resolution: paste it over the
      // full-resolution original through the mask so everything outside
      // (already returned untouched by the kernels) keeps its sharpness.
      out = Self.scaled(out, by: 1 / scale, to: extent)
      out = out.applyingFilter(
        "CIBlendWithMask",
        parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask])
    }
    return out.cropped(to: extent)
  }

  private func load() -> Kernels? {
    if let kernels { return kernels }
    guard !loadFailed else { return nil }
    guard let data = Self.libraryData() else {
      NSLog("bg_camera: SkinChain.ci.metallib missing; falling back to simple smoothing")
      loadFailed = true
      return nil
    }
    do {
      let loaded = Kernels(
        edgeBlur: try CIKernel(functionName: "edgeBlur", fromMetalLibraryData: data),
        ringBlur: try CIKernel(functionName: "ringBlur", fromMetalLibraryData: data),
        spotLift: try CIColorKernel(functionName: "spotLift", fromMetalLibraryData: data),
        smoothBlend: try CIColorKernel(functionName: "smoothBlend", fromMetalLibraryData: data))
      kernels = loaded
      return loaded
    } catch {
      NSLog("bg_camera: skin chain kernels unavailable: \(error)")
      loadFailed = true
      return nil
    }
  }

  static func libraryData() -> Data? {
    for bundle in [Bundle(for: SkinChain.self), Bundle.main] {
      if let url = bundle.url(forResource: "bg_camera_models", withExtension: "bundle"),
        let models = Bundle(url: url),
        let path = models.url(forResource: "SkinChain.ci", withExtension: "metallib")
      {
        return try? Data(contentsOf: path)
      }
      if let path = bundle.url(forResource: "SkinChain.ci", withExtension: "metallib") {
        return try? Data(contentsOf: path)
      }
    }
    return nil
  }

  /// [image] scaled by [scale] with Lanczos, clamped so the borders don't
  /// pull in transparency, cropped to [extent] when given.
  private static func scaled(_ image: CIImage, by scale: CGFloat, to extent: CGRect? = nil) -> CIImage {
    let target =
      extent ?? image.extent.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
    return image.clampedToExtent()
      .applyingFilter(
        "CILanczosScaleTransform",
        parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
      .cropped(to: target)
  }
}
