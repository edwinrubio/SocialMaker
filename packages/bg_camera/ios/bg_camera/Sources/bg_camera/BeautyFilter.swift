import CoreImage

/// Skin smoothing and a brighter tone for the front camera. Both intensities
/// go from 0 (off) to 1 (strong); `identity` skips the stage entirely.
struct BeautySettings: Equatable {
  /// Noise reduction strength at no and full smoothing. Higher levels flatten
  /// pores and blemishes; lower sharpness keeps the result soft.
  private static let noiseLevelRange: ClosedRange<Double> = 0.02...0.08
  private static let sharpnessRange: ClosedRange<Double> = 0.1...0.4
  /// Gamma power at full brightness (1 leaves the image unchanged; below 1
  /// lifts mid-tones without blowing out highlights).
  private static let minGammaPower = 0.85
  /// Vibrance at full brightness, so the lifted image doesn't look washed out.
  private static let maxVibrance = 0.2

  static let identity = BeautySettings(smoothing: 0, brightness: 0)

  let smoothing: Double
  let brightness: Double

  init(smoothing: Double, brightness: Double) {
    self.smoothing = min(max(smoothing, 0), 1)
    self.brightness = min(max(brightness, 0), 1)
  }

  var isIdentity: Bool { smoothing == 0 && brightness == 0 }

  /// [image] with skin smoothed and tone lifted, same extent.
  func applied(to image: CIImage) -> CIImage {
    guard !isIdentity else { return image }
    let extent = image.extent
    var result = image

    if smoothing > 0 {
      let noiseLevel = Self.lerp(Self.noiseLevelRange, smoothing)
      // Sharper at low intensity, softer as it rises.
      let sharpness = Self.lerp(Self.sharpnessRange, 1 - smoothing)
      let smoothed = image.clampedToExtent()
        .applyingFilter(
          "CINoiseReduction",
          parameters: ["inputNoiseLevel": noiseLevel, "inputSharpness": sharpness]
        )
        .cropped(to: extent)
      // CIMix shows its input at amount 1 and the background at 0.
      result = smoothed.applyingFilter(
        "CIMix",
        parameters: [kCIInputBackgroundImageKey: image, kCIInputAmountKey: smoothing])
    }

    if brightness > 0 {
      result =
        result
        .applyingFilter(
          "CIGammaAdjust", parameters: ["inputPower": 1 - (1 - Self.minGammaPower) * brightness]
        )
        .applyingFilter("CIVibrance", parameters: ["inputAmount": Self.maxVibrance * brightness])
    }
    return result.cropped(to: extent)
  }

  private static func lerp(_ range: ClosedRange<Double>, _ t: Double) -> Double {
    range.lowerBound + (range.upperBound - range.lowerBound) * t
  }
}
