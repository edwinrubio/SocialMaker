import CoreImage

/// Skin smoothing and a brighter tone, applied to every camera. Both
/// intensities go from 0 (off) to 1 (strong); `identity` skips the stage
/// entirely.
struct BeautySettings: Equatable {
  /// Blur radius as a fraction of the frame's shorter side, at no and full
  /// smoothing (proportional so 720p and 4K look alike).
  private static let blurRadiusFraction: ClosedRange<Double> = 0.004...0.012
  /// Absolute blur radius bounds in pixels.
  private static let blurRadiusBounds: ClosedRange<Double> = 2...24
  /// Frames whose shorter side exceeds this are blurred at
  /// `smoothingWorkingSize` and scaled back: a big blur at 4K costs too much.
  private static let downscaleThreshold: CGFloat = 1440
  private static let smoothingWorkingSize: CGFloat = 1080
  /// `CIEdges` intensity for the edge mask that keeps eyes, brows and hair
  /// sharp.
  private static let edgeIntensity = 5.0
  /// Gain applied to the edge mask so faint edges still protect detail.
  private static let edgeGain: CGFloat = 4
  /// Feather radius of the edge mask as a fraction of the blur radius.
  private static let edgeFeatherFraction = 0.4
  private static let minEdgeFeather = 2.0
  /// Exposure lift (EV) at full brightness. The pipeline's context works in
  /// linear light, where an exposure change is clearly visible, but it also
  /// scales highlights past white: 0.28 EV (x1.21) only clips the top ~18% of
  /// linear values (near-white in sRGB), and the result is clamped to [0, 1]
  /// so nothing goes out of range. Most of the lift comes from the gamma.
  private static let maxExposureEV = 0.28
  /// Gamma power drop at full brightness (power 1 - this): lifts mid-tones
  /// while 0 and 1 stay fixed, so it can't blow out highlights.
  private static let maxGammaDrop = 0.38
  /// Vibrance at full brightness, so the lifted image doesn't look washed out.
  private static let maxVibrance = 0.25

  static let identity = BeautySettings(smoothing: 0, brightness: 0)

  let smoothing: Double
  let brightness: Double

  init(smoothing: Double, brightness: Double) {
    self.smoothing = min(max(smoothing, 0), 1)
    self.brightness = min(max(brightness, 0), 1)
  }

  var isIdentity: Bool { smoothing == 0 && brightness == 0 }

  /// [image] with skin smoothed and tone lifted, same extent. With
  /// [skinMask] (white over facial skin), the smoothing stays inside it —
  /// hair, eyes, lips and the background keep their texture; without one
  /// (no face, or no landmarker) the whole frame is smoothed as before.
  /// When [chain] and [interocular] come along, the beauty_engine retouch
  /// chain replaces the simple smoothing so the live skin matches the
  /// photo editor. [nonlinearInput] says [image] carries nonlinear sRGB
  /// values instead of the pipeline's linear light.
  func applied(
    to image: CIImage, skinMask: CIImage? = nil, interocular: CGFloat? = nil,
    chain: SkinChain? = nil, nonlinearInput: Bool = false
  ) -> CIImage {
    guard !isIdentity else { return image }
    let extent = image.extent
    var result = image

    if smoothing > 0 {
      if let chain, let skinMask, let interocular,
        let retouched = chain.apply(
          to: image, mask: skinMask, interocular: interocular, intensity: smoothing,
          nonlinearInput: nonlinearInput)
      {
        result = retouched
      } else {
        result = smoothed(image)
        if let skinMask {
          result = result.applyingFilter(
            "CIBlendWithMask",
            parameters: [
              kCIInputBackgroundImageKey: image,
              kCIInputMaskImageKey: skinMask,
            ]
          ).cropped(to: extent)
        }
      }
    }

    if brightness > 0 {
      result =
        result
        .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: Self.maxExposureEV * brightness])
        .applyingFilter("CIColorClamp")
        .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 - Self.maxGammaDrop * brightness])
        .applyingFilter("CIVibrance", parameters: ["inputAmount": Self.maxVibrance * brightness])
    }
    return result.cropped(to: extent)
  }

  /// Frequency separation: a blur flattens skin texture, an edge mask from
  /// the original keeps real detail (eyes, brows, hair, outline) sharp, and
  /// the result is mixed with the original by `smoothing`. Large frames build
  /// the blur and the mask at `smoothingWorkingSize` and scale both back: two
  /// full-resolution convolutions per camera per frame cost too much at 4K.
  private func smoothed(_ image: CIImage) -> CIImage {
    let extent = image.extent
    let minDim = min(extent.width, extent.height)
    guard minDim > 0 else { return image }
    let fraction = Self.lerp(Self.blurRadiusFraction, smoothing)
    let radius = min(
      max(Double(minDim) * fraction, Self.blurRadiusBounds.lowerBound),
      Self.blurRadiusBounds.upperBound)

    let scale = minDim > Self.downscaleThreshold ? Self.smoothingWorkingSize / minDim : 1
    let working = Self.scaled(image, by: scale)
    let workingRadius = radius * Double(scale)
    let blurred = Self.scaled(Self.blurred(working, radius: workingRadius), by: 1 / scale, to: extent)
    let edgeMask = Self.scaled(Self.edgeMask(of: working, radius: workingRadius), by: 1 / scale, to: extent)

    // Original over the blur where there are edges.
    let detailKept = image.applyingFilter(
      "CIBlendWithMask",
      parameters: [kCIInputBackgroundImageKey: blurred, kCIInputMaskImageKey: edgeMask]
    ).cropped(to: extent)

    // CIMix shows its input at amount 1 and the background at 0.
    return detailKept.applyingFilter(
      "CIMix",
      parameters: [kCIInputBackgroundImageKey: image, kCIInputAmountKey: smoothing]
    ).cropped(to: extent)
  }

  /// [image] blurred by [radius] pixels, same extent.
  private static func blurred(_ image: CIImage, radius: Double) -> CIImage {
    image.clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
      .cropped(to: image.extent)
  }

  /// Opaque grayscale mask of [image], same extent: white where it has
  /// detail, black on flat skin, feathered relative to the blur [radius].
  private static func edgeMask(of image: CIImage, radius: Double) -> CIImage {
    let extent = image.extent
    // Clamped first: the transparent area past the frame would read as a
    // strong edge along all four borders and leave them unsmoothed.
    let edges = image.clampedToExtent()
      .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: edgeIntensity])
      .cropped(to: extent)
      .applyingFilter("CIMaximumComponent")
    // Gain on color; alpha forced to 1 so the (premultiplied) mask isn't
    // weakened by a partial alpha.
    let gained = edges.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputRVector": CIVector(x: edgeGain, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: edgeGain, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: edgeGain, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
      ]
    )
    .applyingFilter("CIColorClamp")
    return blurred(gained, radius: max(minEdgeFeather, radius * edgeFeatherFraction))
  }

  /// [image] scaled by [scale] with Lanczos, cropped to [extent] (or the
  /// scaled extent). Clamped before and after so the resampling never pulls
  /// in the transparent area past the frame (a dark fringe at the borders),
  /// and rounding can't leave the result a pixel short.
  private static func scaled(_ image: CIImage, by scale: CGFloat, to extent: CGRect? = nil) -> CIImage {
    guard scale != 1 else { return extent.map { image.cropped(to: $0) } ?? image }
    let target = extent ?? image.extent.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
    return image.clampedToExtent()
      .applyingFilter(
        "CILanczosScaleTransform",
        parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
      .cropped(to: target)
      .clampedToExtent()
      .cropped(to: target)
  }

  private static func lerp(_ range: ClosedRange<Double>, _ t: Double) -> Double {
    range.lowerBound + (range.upperBound - range.lowerBound) * t
  }
}
