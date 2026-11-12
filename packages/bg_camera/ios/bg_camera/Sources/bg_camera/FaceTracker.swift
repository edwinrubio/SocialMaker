#if canImport(MediaPipeTasksVision)
  import Flutter
  import MediaPipeTasksVision
  import UIKit

  /// MethodChannel `beauty_studio/face_landmarker`, used by beauty_engine's
  /// `NativeFaceLandmarker`:
  /// - `detect(image)`: encoded image bytes (PNG/JPEG), IMAGE mode, up to 5 faces.
  /// - `detectRgba(image, width, height, timestampMs)`: an upright raw RGBA
  ///   camera frame, VIDEO mode (tracks between frames), up to 3 faces.
  ///
  /// Both reply with JSON `{width, height, faces: [{points, blendshapes, matrix}]}`:
  /// points in pixels, blendshape scores by name, and the facial transformation
  /// as a row-major 4x4. The landmarkers are created lazily and only touched on
  /// `queue`.
  final class FaceTracker {
    static let channelName = "beauty_studio/face_landmarker"

    private let channel: FlutterMethodChannel
    private let queue = DispatchQueue(label: "bg_camera.face_landmarker")
    private var imageLandmarker: FaceLandmarker?
    /// One VIDEO-mode landmarker per caller ("stream" argument): each needs
    /// its own monotonically increasing timestamps, and the live overlay and
    /// a segment retouch run at the same time with unrelated clocks.
    private var videoLandmarkers: [String: FaceLandmarker] = [:]

    init(messenger: FlutterBinaryMessenger) {
      channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handle(call, result: result)
      }
    }

    func close() {
      channel.setMethodCallHandler(nil)
      queue.async {
        self.imageLandmarker = nil
        self.videoLandmarkers = [:]
      }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
      guard call.method == "detect" || call.method == "detectRgba" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
        let data = args["image"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "args", message: "missing image", details: nil))
        return
      }
      queue.async {
        do {
          let json: String
          if call.method == "detect" {
            json = try self.detect(data.data)
          } else {
            json = try self.detectRgba(
              data.data,
              width: args["width"] as? Int ?? 0,
              height: args["height"] as? Int ?? 0,
              timestampMs: (args["timestampMs"] as? NSNumber)?.intValue ?? 0,
              stream: args["stream"] as? String ?? "")
          }
          DispatchQueue.main.async { result(json) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "detect", message: "\(error)", details: nil))
          }
        }
      }
    }

    private func makeImageLandmarker() throws -> FaceLandmarker {
      if let imageLandmarker { return imageLandmarker }
      let created = try Self.create(mode: .image, faces: 5)
      imageLandmarker = created
      return created
    }

    /// VIDEO mode tracks between frames (faster and steadier than detecting every frame).
    private func makeVideoLandmarker(stream: String) throws -> FaceLandmarker {
      if let landmarker = videoLandmarkers[stream] { return landmarker }
      let created = try Self.create(mode: .video, faces: 3)
      videoLandmarkers[stream] = created
      return created
    }

    private static func create(mode: RunningMode, faces: Int) throws -> FaceLandmarker {
      guard let path = modelPath() else { throw error(1, "face_landmarker.task not bundled") }
      let options = FaceLandmarkerOptions()
      options.baseOptions.modelAssetPath = path
      options.runningMode = mode
      options.numFaces = faces
      options.outputFaceBlendshapes = true
      options.outputFacialTransformationMatrixes = true
      return try FaceLandmarker(options: options)
    }

    /// The model ships in the pod's `bg_camera_models` resource bundle, which
    /// sits next to this class's code (the app bundle with static frameworks).
    private static func modelPath() -> String? {
      let candidates = [Bundle(for: FaceTracker.self), Bundle.main]
      for bundle in candidates {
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

    private func detect(_ bytes: Data) throws -> String {
      guard let image = UIImage(data: bytes) else { throw Self.error(2, "cannot decode image") }
      let result = try makeImageLandmarker().detect(image: try MPImage(uiImage: image))
      // MediaPipe normalizes to the oriented image size.
      return try Self.json(
        result, width: Double(image.size.width * image.scale),
        height: Double(image.size.height * image.scale))
    }

    /// Upright RGBA camera frame (already rotated and mirrored on the Dart side).
    private func detectRgba(
      _ rgba: Data, width: Int, height: Int, timestampMs: Int, stream: String
    ) throws -> String {
      guard width > 0, height > 0, rgba.count >= width * height * 4,
        let provider = CGDataProvider(data: rgba as CFData),
        let cg = CGImage(
          width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
      else {
        throw Self.error(3, "bad RGBA frame")
      }
      let image = try MPImage(uiImage: UIImage(cgImage: cg))
      let result = try makeVideoLandmarker(stream: stream).detect(
        videoFrame: image, timestampInMilliseconds: timestampMs)
      return try Self.json(result, width: Double(width), height: Double(height))
    }

    /// Same schema as beauty_engine's fixtures: pixels, blendshapes, row-major 4x4.
    private static func json(_ result: FaceLandmarkerResult, width w: Double, height h: Double)
      throws -> String
    {
      var faces: [[String: Any]] = []
      for (i, landmarks) in result.faceLandmarks.enumerated() {
        var face: [String: Any] = [
          "points": landmarks.map { [Double($0.x) * w, Double($0.y) * h] }
        ]
        if i < result.faceBlendshapes.count {
          var shapes: [String: Double] = [:]
          for category in result.faceBlendshapes[i].categories {
            shapes[category.categoryName ?? ""] = Double(category.score)
          }
          face["blendshapes"] = shapes
        }
        if i < result.facialTransformationMatrixes.count {
          let m = result.facialTransformationMatrixes[i]
          var rowMajor: [Double] = []
          for r in 0..<4 {
            for c in 0..<4 { rowMajor.append(Double(m.value(atRow: UInt(r), column: UInt(c)))) }
          }
          face["matrix"] = rowMajor
        }
        faces.append(face)
      }
      let data = try JSONSerialization.data(
        withJSONObject: ["width": w, "height": h, "faces": faces])
      return String(data: data, encoding: .utf8) ?? "{\"faces\":[]}"
    }

    private static func error(_ code: Int, _ message: String) -> NSError {
      NSError(domain: "FaceTracker", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
  }
#endif
