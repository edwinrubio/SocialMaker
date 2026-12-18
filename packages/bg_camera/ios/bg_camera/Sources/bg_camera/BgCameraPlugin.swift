import AVFoundation
import Flutter
import UIKit

public class BgCameraPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private let textures: FlutterTextureRegistry
  private var pipeline: CameraPipeline?
  /// Where hand readings go while Dart listens to `bg_camera/hands`.
  private var handSink: FlutterEventSink?
  /// Live on-device recognition for voice follow; outlives camera
  /// re-initializations and is attached to each new pipeline.
  private var speech: SpeechFollower?
  /// Bumped by every voice-follow enable/disable (and dispose/detach), so a
  /// permission prompt answered late cannot start a follower nobody wants.
  private var voiceFollowRequest = 0
  private let speechStream = SpeechStreamHandler()
  /// Composited preview frames for the live beauty overlay.
  private let frameStream = SinkStreamHandler()
  private let reactionStream = SinkStreamHandler()
  /// Frame-by-frame segment retouching through the Dart beauty engine.
  private let retoucher = VideoRetoucher()
  #if canImport(MediaPipeTasksVision)
    /// Serves `beauty_studio/face_landmarker` for the beauty editor.
    private var faceTracker: FaceTracker?
  #endif

  init(textures: FlutterTextureRegistry) {
    self.textures = textures
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "bg_camera", binaryMessenger: registrar.messenger())
    let instance = BgCameraPlugin(textures: registrar.textures())
    registrar.addMethodCallDelegate(instance, channel: channel)
    FlutterEventChannel(name: "bg_camera/hands", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance)
    instance.speechStream.onCancel = { [weak instance] in instance?.stopVoiceFollow() }
    FlutterEventChannel(name: "bg_camera/speech", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.speechStream)
    FlutterEventChannel(name: "bg_camera/frames", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.frameStream)
    FlutterEventChannel(name: "bg_camera/reaction", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.reactionStream)
    #if canImport(MediaPipeTasksVision)
      instance.faceTracker = FaceTracker(messenger: registrar.messenger())
    #endif
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    stopVoiceFollow()
    dispose()
    #if canImport(MediaPipeTasksVision)
      faceTracker?.close()
      faceTracker = nil
    #endif
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    handSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    handSink = nil
    return nil
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "requestPermissions":
      #if targetEnvironment(simulator)
        // Simulator feed (see SimulatorCameraFeed): nothing to ask for.
        if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) == nil {
          result(true)
          return
        }
      #endif
      AVCaptureDevice.requestAccess(for: .video) { video in
        AVCaptureDevice.requestAccess(for: .audio) { audio in
          DispatchQueue.main.async { result(video && audio) }
        }
      }
    case "openAppSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
      result(nil)
    case "supportedResolutions":
      result(OutputResolution.supported().map(\.rawValue))
    case "initialize":
      initialize(
        lens: args["lens"] as? String ?? "front",
        resolution: OutputResolution(rawValue: args["resolution"] as? String ?? "") ?? .p1080,
        frameRate: args["frameRate"] as? Int ?? 30,
        result: result)
    case "supportedFrameRates":
      let resolution = OutputResolution(rawValue: args["resolution"] as? String ?? "") ?? .p1080
      result(resolution.supportedFrameRates())
    case "setZoom":
      withPipeline(result) {
        $0.setZoom(args["fraction"] as? Double ?? 0)
        result(nil)
      }
    case "shareToApp":
      guard let path = args["path"] as? String, let app = args["app"] as? String else {
        result(FlutterError(code: "share_failed", message: "Missing arguments", details: nil))
        return
      }
      AppSharer.share(video: URL(fileURLWithPath: path), to: app) { outcome in
        switch outcome {
        case .success(let outcome): result(outcome.rawValue)
        case .failure(let error):
          result(FlutterError(code: "share_failed", message: error.localizedDescription, details: nil))
        }
      }
    case "dualCameraSupported":
      result(CameraPipeline.dualSupported)
    case "dualCameraResolutions":
      result(OutputResolution.dualSupported().map(\.rawValue))
    case "setDualCamera":
      withPipeline(result) { pipeline in
        pipeline.setDual(args["enabled"] as? Bool ?? false) { error in
          DispatchQueue.main.async {
            if let error {
              result(FlutterError(code: "dual_failed", message: error.localizedDescription, details: nil))
            } else {
              result(nil)
            }
          }
        }
      }
    case "setPictureInPicture":
      withPipeline(result) { pipeline in
        pipeline.setPictureInPicture(
          CGRect(
            x: args["x"] as? Double ?? 0, y: args["y"] as? Double ?? 0,
            width: args["width"] as? Double ?? 0, height: args["height"] as? Double ?? 0))
        result(nil)
      }
    case "subtitlesSupported":
      result(true)
    case "transcribe":
      transcribe(path: args["path"] as? String, localeId: args["locale"] as? String, result: result)
    case "burnSubtitles":
      burnSubtitles(path: args["path"] as? String, captions: args["captions"] as? [[String: Any]], result: result)
    case "setBackground":
      setBackground(
        type: args["type"] as? String ?? "none", path: args["path"] as? String,
        blurStrength: args["blurStrength"] as? Double ?? 0.5, result: result)
    case "setEngineBeauty":
      withPipeline(result) { pipeline in
        let params = (args["params"] as? [String: Any] ?? [:]).compactMapValues {
          ($0 as? NSNumber)?.doubleValue
        }
        let colors = (args["colors"] as? [String: Any] ?? [:]).compactMapValues {
          ($0 as? NSNumber).map { UInt32(truncating: $0) }
        }
        pipeline.setEngineBeauty(params: params, colors: colors)
        result(nil)
      }
    case "setBeauty":
      withPipeline(result) {
        $0.beauty = BeautySettings(
          smoothing: args["smoothing"] as? Double ?? 0,
          brightness: args["brightness"] as? Double ?? 0)
        result(nil)
      }
    case "switchCamera":
      withPipeline(result) { $0.switchCamera(); result(nil) }
    case "torchAvailable":
      withPipeline(result) { pipeline in
        pipeline.torchAvailable { available in
          DispatchQueue.main.async { result(available) }
        }
      }
    case "setTorch":
      withPipeline(result) {
        $0.setTorch(args["on"] as? Bool ?? false)
        result(nil)
      }
    case "setPreviewFrames":
      withPipeline(result) {
        $0.previewFrames = args["enabled"] as? Bool ?? false
        result(nil)
      }
    case "setHandTracking":
      withPipeline(result) {
        $0.setHandTracking(args["enabled"] as? Bool ?? false)
        result(nil)
      }
    case "setVoiceFollow":
      setVoiceFollow(
        enabled: args["enabled"] as? Bool ?? false, localeId: args["locale"] as? String ?? "en",
        result: result)
    case "importVideo":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "import_failed", message: "Missing path", details: nil))
        return
      }
      withPipeline(result) { pipeline in
        SegmentImporter.importVideo(
          URL(fileURLWithPath: path), width: pipeline.outputWidth, height: pipeline.outputHeight,
          frameRate: pipeline.frameRate, bitRate: pipeline.bitRate
        ) { outcome in
          DispatchQueue.main.async { self.reply(result, with: outcome, code: "import_failed") }
        }
      }
    case "log":
      // Dart-side timestamps in the same file as the native ones; works
      // with no pipeline so app-level events land too.
      let message =
        call.arguments as? String ?? (call.arguments as? [String: Any])?["message"] as? String ?? ""
      DiagnosticLog.log("dart: \(message)")
      result(nil)
    case "startSegment":
      withPipeline(result) { pipeline in
        pipeline.startSegment { outcome in
          DispatchQueue.main.async {
            switch outcome {
            case .success:
              result(nil)
            case .failure(let error):
              result(
                FlutterError(code: "record_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      }
    case "stopSegment":
      withPipeline(result) { pipeline in
        pipeline.stopSegment { outcome in
          DispatchQueue.main.async {
            switch outcome {
            case .success(let segment):
              result([
                "path": segment.url.path,
                "durationMs": segment.durationMs,
                "thumbnailPath": segment.thumbnailURL?.path as Any,
                "reactionOffsetMs": pipeline.lastReactionOffsetMs as Any,
              ])
            case .failure(let error):
              result(
                FlutterError(code: "record_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      }
    case "setReaction":
      withPipeline(result) { pipeline in
        let path = args["path"] as? String
        let duration = pipeline.setReaction(url: path.map { URL(fileURLWithPath: $0) }) {
          [weak self] positionMs, ended in
          self?.reactionStream.sink?(["positionMs": positionMs, "ended": ended])
        }
        result(["durationMs": duration])
      }
    case "takePhoto":
      withPipeline(result) { pipeline in
        pipeline.takePhoto { outcome in
          DispatchQueue.main.async {
            switch outcome {
            case .success(let photo):
              result(["path": photo.url.path, "thumbnailPath": photo.thumbnailURL?.path as Any])
            case .failure(let error):
              result(FlutterError(code: "photo_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      }
    case "updatePhoto":
      guard let path = args["path"] as? String, let png = args["png"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "update_failed", message: "Missing path or png", details: nil))
        return
      }
      CameraPipeline.updatePhoto(at: URL(fileURLWithPath: path), with: png.data) { error in
        DispatchQueue.main.async {
          if let error {
            result(FlutterError(code: "update_failed", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    case "mergeSegments":
      let segments = args["segments"] as? [[String: Any]] ?? []
      let pieces = segments.compactMap { segment -> SegmentPiece? in
        guard let path = segment["path"] as? String else { return nil }
        let millis = { (key: String) in
          (segment[key] as? NSNumber).map { CMTime(value: $0.int64Value, timescale: 1000) }
        }
        return SegmentPiece(
          url: URL(fileURLWithPath: path), start: millis("startMs") ?? .zero, end: millis("endMs"),
          reactionOffsetMs: (segment["reactionOffsetMs"] as? NSNumber)?.intValue)
      }
      let reactionURL = (args["reactionPath"] as? String).map { URL(fileURLWithPath: $0) }
      SegmentMerger.merge(pieces: pieces, reactionURL: reactionURL) { outcome in
        DispatchQueue.main.async {
          switch outcome {
          case .success(let url): result(url.path)
          case .failure(let error):
            result(FlutterError(code: "merge_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "changeSpeed":
      guard let path = args["path"] as? String, let speed = args["speed"] as? Double else {
        result(FlutterError(code: "speed_failed", message: "Missing path or speed", details: nil))
        return
      }
      SpeedChanger.change(url: URL(fileURLWithPath: path), speed: speed) { outcome in
        DispatchQueue.main.async {
          switch outcome {
          case .success(let url): result(url.path)
          case .failure(let error):
            result(FlutterError(code: "speed_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "retouchBegin":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "retouch_failed", message: "Missing path", details: nil))
        return
      }
      retoucher.begin(url: URL(fileURLWithPath: path)) { outcome in
        DispatchQueue.main.async { self.replyMap(result, with: outcome) }
      }
    case "retouchNext":
      retoucher.next(id: args["id"] as? String ?? "") { outcome in
        DispatchQueue.main.async { self.replyMap(result, with: outcome) }
      }
    case "retouchWrite":
      guard let rgba = args["image"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "retouch_failed", message: "Missing image", details: nil))
        return
      }
      retoucher.write(
        id: args["id"] as? String ?? "", rgba: rgba.data, ptsMs: args["ptsMs"] as? Int ?? 0
      ) { outcome in
        DispatchQueue.main.async {
          switch outcome {
          case .success: result(nil)
          case .failure(let error):
            result(
              FlutterError(code: "retouch_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "retouchFinish":
      retoucher.finish(id: args["id"] as? String ?? "") { outcome in
        DispatchQueue.main.async { self.replyMap(result, with: outcome) }
      }
    case "retouchCancel":
      retoucher.cancel(id: args["id"] as? String ?? "")
      result(nil)
    case "dispose":
      stopVoiceFollow()
      dispose()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func initialize(
    lens: String, resolution: OutputResolution, frameRate: Int, result: @escaping FlutterResult
  ) {
    dispose()
    let pipeline = CameraPipeline(textures: textures, resolution: resolution, frameRate: frameRate)
    do {
      try pipeline.start(position: lens == "back" ? .back : .front)
    } catch {
      pipeline.stop()
      result(FlutterError(code: "camera_unavailable", message: error.localizedDescription, details: nil))
      return
    }
    pipeline.onHand = { [weak self] reading in
      // NSNull, not a nil Optional: the codec reads it as null.
      self?.handSink?(reading ?? NSNull())
    }
    pipeline.onPreviewFrame = { [weak self] payload in
      self?.frameStream.sink?(payload)
    }
    // The camera's samples feed the follower again; the standalone tap
    // (camera-free prompter) must let the microphone go first.
    speech?.stopStandaloneAudio()
    pipeline.speech = speech
    self.pipeline = pipeline
    result([
      "textureId": pipeline.textureId,
      "width": pipeline.outputWidth,
      "height": pipeline.outputHeight,
    ])
  }

  private func setBackground(
    type: String, path: String?, blurStrength: Double, result: @escaping FlutterResult
  ) {
    withPipeline(result) { pipeline in
      let url = path.map { URL(fileURLWithPath: $0) }
      switch (type, url) {
      case ("image", let url?):
        guard let source = ImageBackground(url: url) else {
          result(FlutterError(code: "bad_background", message: "Cannot read image \(url.path)", details: nil))
          return
        }
        pipeline.background = source
      case ("video", let url?):
        pipeline.background = VideoBackground(url: url)
      case ("blur", _):
        pipeline.background = BlurBackground(strength: blurStrength)
      default:
        pipeline.background = nil
      }
      result(nil)
    }
  }

  private func transcribe(path: String?, localeId: String?, result: @escaping FlutterResult) {
    guard let path else {
      result(FlutterError(code: "transcribe_failed", message: "Missing path", details: nil))
      return
    }
    let localeId = localeId ?? Locale.current.identifier
    Task {
      do {
        let words = try await Transcriber.transcribe(video: URL(fileURLWithPath: path), localeId: localeId)
        await MainActor.run { result(words.map(\.map)) }
      } catch {
        await MainActor.run {
          result(FlutterError(code: "transcribe_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func burnSubtitles(path: String?, captions: [[String: Any]]?, result: @escaping FlutterResult) {
    guard let path, let captions else {
      result(FlutterError(code: "subtitles_failed", message: "Missing arguments", details: nil))
      return
    }
    let specs = captions.compactMap { map -> CaptionSpec? in
      guard let start = map["startMs"] as? Int, let end = map["endMs"] as? Int,
        let text = map["text"] as? String
      else { return nil }
      return CaptionSpec(start: Double(start) / 1000, end: Double(end) / 1000, text: text)
    }
    SubtitleBurner.burn(video: URL(fileURLWithPath: path), captions: specs) { outcome in
      DispatchQueue.main.async {
        switch outcome {
        case .success(let url): result(url.path)
        case .failure(let error):
          result(FlutterError(code: "subtitles_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func reply(
    _ result: FlutterResult, with outcome: Result<RecordedSegment, Error>, code: String
  ) {
    switch outcome {
    case .success(let segment):
      result([
        "path": segment.url.path,
        "durationMs": segment.durationMs,
        "thumbnailPath": segment.thumbnailURL?.path as Any,
      ])
    case .failure(let error):
      result(FlutterError(code: code, message: error.localizedDescription, details: nil))
    }
  }

  private func replyMap(_ result: FlutterResult, with outcome: Result<[String: Any], Error>) {
    switch outcome {
    case .success(let map): result(map)
    case .failure(let error):
      result(FlutterError(code: "retouch_failed", message: error.localizedDescription, details: nil))
    }
  }

  private func withPipeline(_ result: @escaping FlutterResult, _ body: (CameraPipeline) -> Void) {
    guard let pipeline else {
      result(FlutterError(code: "not_initialized", message: "Call initialize first", details: nil))
      return
    }
    body(pipeline)
  }

  private func dispose() {
    pipeline?.speech = nil
    pipeline?.stop()
    pipeline = nil
  }

  private func setVoiceFollow(enabled: Bool, localeId: String, result: @escaping FlutterResult) {
    guard enabled else {
      stopVoiceFollow()
      result(nil)
      return
    }
    voiceFollowRequest += 1
    let request = voiceFollowRequest
    SpeechFollower.authorize { [weak self] granted in
      // Superseded while the permission prompt was up (disabled, enabled
      // again, disposed): reply, but leave the current state alone.
      guard let self, self.voiceFollowRequest == request else {
        result(
          FlutterError(
            code: "speech_cancelled", message: "Voice follow request was superseded", details: nil))
        return
      }
      do {
        guard granted else { throw SpeechFollowError.denied }
        let follower = self.speech ?? SpeechFollower()
        follower.onWords = { [weak self] words, reset in
          self?.speechStream.sink?(["words": words, "reset": reset])
        }
        try follower.start(localeId: localeId)
        // No camera open (the screen-only prompter): the follower listens
        // with its own microphone tap instead of the capture session's.
        if self.pipeline == nil {
          try follower.startStandaloneAudio()
        } else {
          follower.stopStandaloneAudio()
          self.pipeline?.speech = follower
        }
        self.speech = follower
        result(nil)
      } catch let error as SpeechFollowError {
        self.stopVoiceFollow()
        result(FlutterError(code: error.code, message: error.localizedDescription, details: nil))
      } catch {
        self.stopVoiceFollow()
        result(
          FlutterError(code: "speech_unsupported", message: error.localizedDescription, details: nil))
      }
    }
  }

  private func stopVoiceFollow() {
    voiceFollowRequest += 1
    pipeline?.speech = nil
    speech?.stop()
    speech = nil
  }
}

/// Plain sink holder for an event channel.
private final class SinkStreamHandler: NSObject, FlutterStreamHandler {
  var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

/// Hands `bg_camera/speech` events to Dart; cancelling the stream turns
/// voice follow off.
private final class SpeechStreamHandler: NSObject, FlutterStreamHandler {
  var sink: FlutterEventSink?
  var onCancel: (() -> Void)?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    onCancel?()
    return nil
  }
}
