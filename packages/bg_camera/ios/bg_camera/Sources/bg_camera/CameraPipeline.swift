import AVFoundation
import CoreImage
import Flutter
import ImageIO
import Vision

enum CameraError: LocalizedError {
  case noDevice
  case cannotAddInput
  case alreadyRecording
  case notRecording
  case dualUnsupported
  case noFrame
  case badImage
  case recordStartTimeout
  case cannotWriteImage

  var errorDescription: String? {
    switch self {
    case .noDevice: return "No camera or microphone available"
    case .cannotAddInput: return "Cannot attach camera or microphone to the session"
    case .alreadyRecording: return "A segment is already being recorded"
    case .notRecording: return "No segment is being recorded"
    case .dualUnsupported: return "This device cannot use both cameras at once"
    case .noFrame: return "No camera frame yet"
    case .badImage: return "Cannot decode the image"
    case .recordStartTimeout: return "The camera produced no frame to start the recording"
    case .cannotWriteImage: return "Cannot write the image"
    }
  }
}

/// Recorded video size (portrait), capture preset and bit rate. Raw values
/// match the Dart enum.
/// A photo written by `CameraPipeline.takePhoto`, with its small JPEG
/// thumbnail when that could be written.
struct CapturedPhoto {
  let url: URL
  let thumbnailURL: URL?
}

enum OutputResolution: String, CaseIterable {
  case p720, p1080, p2160

  var width: Int { [.p720: 720, .p1080: 1080, .p2160: 2160][self]! }
  var height: Int { [.p720: 1280, .p1080: 1920, .p2160: 3840][self]! }
  var bitRate: Int { [.p720: 8_000_000, .p1080: 16_000_000, .p2160: 50_000_000][self]! }

  var preset: AVCaptureSession.Preset {
    switch self {
    case .p720: return .hd1280x720
    case .p1080: return .hd1920x1080
    case .p2160: return .hd4K3840x2160
    }
  }

  /// What the front camera can capture (the simulator feed upscales, so it
  /// stops at 1080p).
  static func supported() -> [OutputResolution] {
    guard
      let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    else { return [.p720, .p1080] }
    let supported = allCases.filter { camera.supportsSessionPreset($0.preset) }
    return supported.isEmpty ? [.p720] : supported
  }

  /// Sizes both cameras can capture at once (dual mode): the multi-camera
  /// formats of back and front must both cover them.
  static func dualSupported() -> [OutputResolution] {
    #if targetEnvironment(simulator)
      return CameraPipeline.dualSupported ? [.p720, .p1080] : []
    #else
      guard AVCaptureMultiCamSession.isMultiCamSupported else { return [] }
      let cameras = [AVCaptureDevice.Position.back, .front].map {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: $0)
      }
      return allCases.filter { resolution in
        cameras.allSatisfy { camera in
          camera?.formats.contains { $0.isMultiCamSupported && resolution.covers($0) } ?? false
        }
      }
    #endif
  }

  /// Frame rates (24, 30, 60) the front camera offers at this size.
  func supportedFrameRates() -> [Int] {
    guard
      let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    else { return [24, 30] }
    let rates = [24, 30, 60].filter { rate in
      camera.formats.contains { fits($0, frameRate: rate) }
    }
    return rates.isEmpty ? [30] : rates
  }

  /// Whether [format] covers this size (landscape) at [frameRate].
  func fits(_ format: AVCaptureDevice.Format, frameRate: Int) -> Bool {
    covers(format)
      && format.videoSupportedFrameRateRanges.contains {
        $0.minFrameRate <= Double(frameRate) && Double(frameRate) <= $0.maxFrameRate
      }
  }

  /// Whether [format] (landscape) is at least this size.
  func covers(_ format: AVCaptureDevice.Format) -> Bool {
    let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    return Int(size.width) >= height && Int(size.height) >= width
  }
}

/// Captures camera + microphone, replaces the background behind the person and
/// feeds the composited frames to a Flutter texture and, while recording, to a
/// `SegmentWriter`.
///
/// In dual mode both cameras run at once (AVCaptureMultiCamSession): the main
/// one fills the frame and the other is drawn as a picture-in-picture window,
/// so it is part of the recording too.
///
/// All frame work happens on `queue`; public mutators hop onto it.
final class CameraPipeline: NSObject, FlutterTexture,
  AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate
{
  let resolution: OutputResolution
  let frameRate: Int
  var outputWidth: Int { resolution.width }
  var outputHeight: Int { resolution.height }

  private(set) var textureId: Int64 = 0

  private let textures: FlutterTextureRegistry
  private var session = AVCaptureSession()
  private let queue = DispatchQueue(label: "bg_camera.pipeline")
  // Outputs are recreated with every session: an output that moved to a new
  // session makes the old one assert when it is freed.
  /// The camera in single mode; the back camera in dual mode.
  private var videoOutput = AVCaptureVideoDataOutput()
  /// The front camera in dual mode.
  private var frontOutput = AVCaptureVideoDataOutput()
  private var audioOutput = AVCaptureAudioDataOutput()
  private var cameraInputs: [AVCaptureDevice.Position: AVCaptureDeviceInput] = [:]
  /// The camera that fills the frame.
  private var position: AVCaptureDevice.Position = .front

  private var dual = false
  /// Video being reacted to: it fills the frame and the camera moves to the
  /// picture-in-picture window. Plays only while a take records.
  private var reaction: ReactionSource?
  /// Playback position when the current take started, for the audio mix.
  private var reactionOffsetMs: Int?
  /// The last finished take's [reactionOffsetMs], read by the plugin.
  private(set) var lastReactionOffsetMs: Int?
  /// Latest frame of the picture-in-picture camera (dual mode).
  private var latestPip: CVPixelBuffer?
  /// Picture-in-picture window as fractions of the frame, top-left origin.
  private var pipRect = CGRect(x: 0.58, y: 0.42, width: 0.28, height: 0.28)

  private let ciContext = CIContext(options: [.cacheIntermediates: false])
  /// Cameras are segmented off `queue`: waiting for Vision on every frame
  /// held the picture under 30 fps (and with two cameras stalled it and
  /// starved the window's camera). Frames use the latest mask.
  private let mainMasks = LatestMask(quality: .balanced, label: "bg_camera.segmentation.main")
  /// `.fast` is plenty at the window's size.
  private let windowMasks = LatestMask(quality: .fast, label: "bg_camera.segmentation.window")
  private var bufferPool: CVPixelBufferPool?

  private let latestLock = NSLock()
  private var latestBuffer: CVPixelBuffer?

  /// Set on `queue`, also read from `audioQueue`.
  private var writer: SegmentWriter? {
    get {
      writerLock.lock()
      defer { writerLock.unlock() }
      return _writer
    }
    set {
      writerLock.lock()
      _writer = newValue
      writerLock.unlock()
    }
  }
  private var _writer: SegmentWriter?
  private let writerLock = NSLock()
  /// The microphone's own queue: reconfiguring the session on `queue` (e.g.
  /// switching cameras) must not hold up audio, or samples get dropped.
  private let audioQueue = DispatchQueue(label: "bg_camera.audio")
  /// Live speech recognition fed with every microphone sample while set
  /// (voice follow). Set on main, read from `audioQueue`.
  var speech: SpeechFollower? {
    get {
      speechLock.lock()
      defer { speechLock.unlock() }
      return _speech
    }
    set {
      speechLock.lock()
      _speech = newValue
      speechLock.unlock()
    }
  }
  private var _speech: SpeechFollower?
  private let speechLock = NSLock()
  /// Completion of a `startSegment` waiting for its first frame; the writer
  /// is only created once a frame arrives, so the caller is answered then.
  private var pendingStart: ((Result<Void, Error>) -> Void)?
  /// Distinguishes the start a timeout was armed for from a newer one.
  private var startGeneration = 0
  /// When the pending start was requested, for the diagnostics log. On `queue`.
  private var startRequestedAt: CFAbsoluteTime = 0

  /// What a writer is built for; a prepared writer is only used if it still
  /// matches the pipeline's.
  private struct WriterSpec: Equatable {
    let width: Int
    let height: Int
    let bitRate: Int
  }
  private var writerSpec: WriterSpec {
    WriterSpec(width: outputWidth, height: outputHeight, bitRate: bitRate)
  }
  /// A writer whose encoder is already allocated, so a start only has to
  /// append the next frame: building one under a heavy beauty look took
  /// 1-2 s and made short takes come out shorter than the user held.
  /// On `queue` only, like the three fields below.
  private var preparedWriter: SegmentWriter?
  private var preparedSpec: WriterSpec?
  private var preparing = false
  /// Bumped when prepared writers are discarded, so a build still in flight
  /// throws its result away instead of storing it.
  private var prepareToken = 0
  /// Set when a start found a preparation in flight: that writer goes
  /// straight to the start instead of building a second encoder.
  private var startAwaitsPrepared: Int?
  /// Set by `stop()`: a frame still queued behind it must not prepare an
  /// encoder for a pipeline that is gone. On `queue`.
  private var stopped = false

  // MARK: - Control mailbox

  /// Public-API work waiting to run on `queue`. A saturated frame queue
  /// starved blocks enqueued from other threads for tens of seconds (a
  /// stop waited 28 s on a 15 s beauty take): AVFoundation's delivery queue
  /// targets ours and keeps winning. So `process()` drains this mailbox on
  /// every frame, and a plain async covers an idle queue.
  private let controlLock = NSLock()
  private var control: [() -> Void] = []
  private static let queueKey = DispatchSpecificKey<Void>()
  /// True while `process()` drains the mailbox, for the diagnostics log. On `queue`.
  private var drainingFromFrame = false

  /// Runs [work] on `queue` at the first opportunity: the next frame's
  /// `process()` drains the mailbox, and a plain async covers an idle queue.
  /// Needed because a saturated frame queue starves blocks enqueued from
  /// other threads for tens of seconds (28 s observed on a 15 s take).
  private func onQueue(_ work: @escaping () -> Void) {
    controlLock.lock()
    control.append(work)
    controlLock.unlock()
    // A no-op if a frame got there first.
    queue.async { self.drainControl() }
  }

  /// Runs every pending block in order, including ones they enqueue. The
  /// lock is never held while a block runs, so blocks may call `onQueue`.
  /// On `queue`.
  private func drainControl() {
    while true {
      controlLock.lock()
      guard !control.isEmpty else {
        controlLock.unlock()
        return
      }
      let work = control.removeFirst()
      controlLock.unlock()
      work()
    }
  }

  /// On `queue`, from `process()`.
  private func drainControlFromFrame() {
    drainingFromFrame = true
    drainControl()
    drainingFromFrame = false
  }

  /// Session-level ops in flight; frames skip all work while any is (see
  /// `onQueuePausingFrames`). On `queue`.
  private var framesPaused = 0

  /// Two-phase path for work that reconfigures the session or a device's
  /// inputs/outputs, which must not run inside a capture callback (where a
  /// frame drain would put it). Phase one, via the mailbox, pauses frames:
  /// each then costs microseconds, the delivery queue gets idle gaps, and
  /// the plain async of phase two runs within about a frame. A counter, so
  /// overlapping ops don't resume frames under each other.
  private func onQueuePausingFrames(_ name: String, _ work: @escaping () -> Void) {
    onQueue {
      self.framesPaused += 1
      DiagnosticLog.log("frames paused for \(name)")
    }
    let requested = CFAbsoluteTimeGetCurrent()
    queue.async {
      work()
      self.framesPaused -= 1
      DiagnosticLog.log(
        "frames resumed after \(name) "
          + "(\(Int((CFAbsoluteTimeGetCurrent() - requested) * 1000)) ms since request)")
    }
  }

  /// Synchronous `onQueue` for getters and `stop()`. Inline when already on
  /// `queue` (including AVFoundation's delivery queue, which targets it),
  /// where waiting would deadlock.
  private func syncOnQueue<T>(_ work: () -> T) -> T {
    if DispatchQueue.getSpecific(key: Self.queueKey) != nil { return work() }
    return withoutActuallyEscaping(work) { work in
      var result: T?
      let done = DispatchSemaphore(value: 0)
      onQueue {
        result = work()
        done.signal()
      }
      done.wait()
      return result!
    }
  }

  /// Per-second frame stats for the diagnostics log; touched on `queue` only
  /// (`process` and the drop callback both run there), so no locking.
  private struct FrameStats {
    var since = CFAbsoluteTimeGetCurrent()
    var frames = 0
    var totalMs = 0.0
    var maxMs = 0.0
    var appended = 0
    var skipped = 0
    var dropped = 0
    /// Where the time went: waiting for face landmarks, and inside Core
    /// Image's render (the rest is building the frame's filter graph).
    var faceMs = 0.0
    var renderMs = 0.0
  }
  private var frameStats = FrameStats()

  /// Looks for a hand in the main camera while on (see `setHandTracking`).
  private let hands = HandTracker()
  private var handTracking = false
  /// Gets each hand reading: 42 numbers (x, y per joint) or nil. Main thread.
  var onHand: (([Double]?) -> Void)? {
    get { hands.onHand }
    set { hands.onHand = newValue }
  }

  private var _background: BackgroundSource?
  var background: BackgroundSource? {
    get { syncOnQueue { _background } }
    set { onQueue { self._background = newValue } }
  }

  /// Downscaled composited frames for Dart's live beauty overlay. The
  /// closure runs on the main thread; `previewFrames` turns the tap on.
  var onPreviewFrame: (([String: Any]) -> Void)?
  private var _previewFrames = false
  var previewFrames: Bool {
    get { syncOnQueue { _previewFrames } }
    set { onQueue { self._previewFrames = newValue } }
  }
  /// Longest side of the frames sent to Dart: the engine's speed caps it,
  /// but below ~768 the upscaled overlay looks visibly soft on the screen.
  private static let previewFrameLongSide: CGFloat = 768
  /// Minimum interval between frames sent to Dart (~15 fps): the engine
  /// never keeps up with the camera and the channel shouldn't queue.
  private static let previewFrameIntervalMs = 66
  private var lastPreviewFrameMs = 0
  private var previewFrameBuffer: CVPixelBuffer?

  /// Engine beauty sliders rendered natively per frame (preview, recording
  /// and photos alike): makeup, reshape, retouch extras and the engine's
  /// skin smoothing. Touched on `queue`.
  private var _engineParams: [String: Double] = [:]
  private var _makeupColors: [String: UInt32] = [:]
  func setEngineBeauty(params: [String: Double], colors: [String: UInt32]) {
    onQueue {
      self._engineParams = params
      self._makeupColors = colors
      self.updateBeautyCap()
    }
  }

  private var engineFaceWork: Bool {
    MakeupPainter.active(_engineParams) || ReshapeWarper.active(_engineParams)
      || RetouchEffects.active(_engineParams) || (_engineParams["skin.smooth"] ?? 0) > 1e-3
  }

  private var _beauty = BeautySettings.identity
  /// Applied to the front camera only, before the background is replaced.
  var beauty: BeautySettings {
    get { syncOnQueue { _beauty } }
    set {
      onQueue {
        self._beauty = newValue
        self.updateBeautyCap()
      }
    }
  }

  init(textures: FlutterTextureRegistry, resolution: OutputResolution, frameRate: Int) {
    self.textures = textures
    self.resolution = resolution
    self.frameRate = frameRate
    super.init()
    queue.setSpecific(key: Self.queueKey, value: ())
    makeOutputs()
    // 4K with effects heats the device up; capping the frame rate under
    // thermal pressure keeps the preview fluid instead of stuttering.
    thermalObserver = NotificationCenter.default.addObserver(
      forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
    ) { [weak self] _ in self?.updateThermalCap() }
    updateThermalCap()
  }

  private func makeOutputs() {
    videoOutput = AVCaptureVideoDataOutput()
    frontOutput = AVCaptureVideoDataOutput()
    audioOutput = AVCaptureAudioDataOutput()
    for output in [videoOutput, frontOutput] {
      output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
      output.alwaysDiscardsLateVideoFrames = true
      output.setSampleBufferDelegate(self, queue: queue)
    }
    audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
  }

  /// Both cameras at once: real devices that support it, or the simulator
  /// feed (shown twice) so the layout can be tested.
  static var dualSupported: Bool {
    #if targetEnvironment(simulator)
      return SimulatorCameraFeed.videoURL != nil
    #else
      return AVCaptureMultiCamSession.isMultiCamSupported
    #endif
  }

  func start(position: AVCaptureDevice.Position) throws {
    self.position = position
    #if targetEnvironment(simulator)
      if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) == nil {
        try startSimulatorFeed()
        return
      }
    #endif
    configureAudioRouting()
    session.beginConfiguration()
    do {
      try configureSession(position: position)
    } catch {
      // stopRunning() aborts the app while a configuration is still open.
      session.commitConfiguration()
      throw error
    }
    session.commitConfiguration()

    textureId = textures.register(self)
    observeSession()
    onQueuePausingFrames("session start") { self.session.startRunning() }
  }

  /// How many times in a row the session died without a healthy stretch;
  /// drives the restart backoff. Touched on `queue`.
  private var sessionRestarts = 0
  private var sessionObservers: [NSObjectProtocol] = []

  /// Brings the session back when the system takes it down: another app
  /// holding the microphone with higher priority kills it with a runtime
  /// error ('!pri'), and interruptions (calls, Siri) pause it. Without this
  /// the preview freezes on the last composited frame forever.
  private func observeSession() {
    for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
    sessionObservers = [
      NotificationCenter.default.addObserver(
        forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
      ) { [weak self] note in
        NSLog("bg_camera: session runtime error: \(String(describing: note.userInfo))")
        self?.restartSession()
      },
      NotificationCenter.default.addObserver(
        forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil
      ) { [weak self] _ in
        NSLog("bg_camera: session interruption ended")
        guard let self else { return }
        self.onQueuePausingFrames("interruption ended") {
          self.sessionRestarts = 0
          if !self.session.isRunning { self.session.startRunning() }
        }
      },
      NotificationCenter.default.addObserver(
        forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
      ) { [weak self] note in
        NSLog("bg_camera: session interrupted: \(String(describing: note.userInfo))")
        self?.onQueue { self?.dropPreparedWriter(reason: "session interrupted") }
        // A phone call owns the audio hardware; capturing audio tied to the
        // call's clock makes the whole video stutter. Let the microphone go
        // (the poller brings it back once the call ends).
        let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
          .flatMap(AVCaptureSession.InterruptionReason.init)
        if reason == .audioDeviceInUseByAnotherClient {
          self?.onQueuePausingFrames("mic detach (interrupted)") {
            guard let self, !self.micDetached else { return }
            self.detachMic()
          }
        }
      },
      // In the background iOS revokes the hardware encoder and the prepared
      // writer goes to .failed; `process` re-arms a fresh one on the next frame.
      NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
      ) { [weak self] _ in
        self?.onQueue { self?.dropPreparedWriter(reason: "app in background") }
      },
      // Coming back to the foreground, start the session at once instead of
      // waiting for interruptionEnded, which can arrive seconds later and
      // leaves the user staring at the last frozen frame meanwhile.
      NotificationCenter.default.addObserver(
        forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
      ) { [weak self] _ in
        guard let self else { return }
        self.onQueuePausingFrames("app in foreground") {
          self.sessionRestarts = 0
          if !self.session.isRunning { self.session.startRunning() }
        }
      },
      NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(), queue: nil
      ) { [weak self] note in
        // Calls can take the audio session without interrupting the capture
        // session itself (mixWithOthers keeps it alive but choppy).
        let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
          .flatMap(AVAudioSession.InterruptionType.init)
        guard type == .began else { return }
        NSLog("bg_camera: audio session interrupted (call?); detaching the microphone")
        self?.onQueuePausingFrames("mic detach (audio interruption)") {
          guard let self, !self.micDetached else { return }
          self.detachMic()
        }
      },
    ]
  }

  /// Restarts a session the system stopped, waiting 1, 2, 4... up to 8
  /// seconds while the cause (say, another app on the microphone) persists.
  private func restartSession() {
    onQueuePausingFrames("session restart") {
      self.sessionRestarts += 1
      // Three strikes: the microphone is being held by something with
      // higher priority ('!pri' kills the whole session), so give it up and
      // keep the camera alive without audio until the microphone frees up.
      if self.sessionRestarts >= 3 && !self.micDetached { self.detachMic() }
      let delay = min(pow(2, Double(self.sessionRestarts - 1)), 8)
      self.queue.asyncAfter(deadline: .now() + delay) {
        guard !self.session.isRunning else { return }
        NSLog("bg_camera: session restart attempt \(self.sessionRestarts)")
        self.session.startRunning()
        // A session that keeps dying re-enters through the runtime error
        // notification, so one attempt per failure is enough. A survivor
        // resets the backoff after a healthy stretch.
        self.queue.asyncAfter(deadline: .now() + 5) {
          if self.session.isRunning { self.sessionRestarts = 0 }
        }
      }
    }
  }

  /// True while the session runs without its microphone because another app
  /// holds it with higher priority. Touched on `queue`.
  private var micDetached = false

  /// Drops the microphone input so the camera can live without it, and
  /// starts polling to bring it back once the holder lets go.
  private func detachMic() {
    micDetached = true
    session.beginConfiguration()
    for input in session.inputs {
      if let device = (input as? AVCaptureDeviceInput)?.device, device.hasMediaType(.audio) {
        session.removeInput(input)
      }
    }
    session.commitConfiguration()
    NSLog("bg_camera: microphone detached (held by another app); video continues without audio")
    scheduleMicReattach()
  }

  /// Every few seconds, tries to put the microphone back. A failure to add
  /// it (or a new '!pri') just keeps the camera in video-only mode.
  private func scheduleMicReattach() {
    queue.asyncAfter(deadline: .now() + 6) { [weak self] in
      guard let self, self.micDetached else { return }
      guard let mic = AVCaptureDevice.default(for: .audio),
        let micInput = try? AVCaptureDeviceInput(device: mic)
      else {
        self.scheduleMicReattach()
        return
      }
      self.session.beginConfiguration()
      if self.session.canAddInput(micInput) {
        self.session.addInput(micInput)
        self.micDetached = false
        NSLog("bg_camera: microphone reattached")
      }
      self.session.commitConfiguration()
      if self.micDetached {
        self.scheduleMicReattach()
      } else if !self.session.isRunning {
        self.session.startRunning()
      }
    }
  }

  /// Lets recording use whatever microphone the user plugged in or paired:
  /// wired or Bluetooth headsets and external/wireless microphones follow
  /// the audio session's route, which the capture session would otherwise
  /// configure without Bluetooth. `mixWithOthers` also keeps us from losing
  /// the whole session to a higher-priority audio app ('!pri').
  private func configureAudioRouting() {
    session.automaticallyConfiguresApplicationAudioSession = false
    let audio = AVAudioSession.sharedInstance()
    do {
      try audio.setCategory(
        .playAndRecord,
        mode: .videoRecording,
        options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers])
      try audio.setActive(true)
    } catch {
      NSLog("bg_camera: audio session configuration failed: \(error)")
    }
  }

  private func configureSession(position: AVCaptureDevice.Position) throws {
    session.sessionPreset = session.canSetSessionPreset(resolution.preset) ? resolution.preset : .high

    try attachCamera(position: position)

    guard let mic = AVCaptureDevice.default(for: .audio) else { throw CameraError.noDevice }
    let micInput = try AVCaptureDeviceInput(device: mic)
    guard session.canAddInput(micInput) else { throw CameraError.cannotAddInput }
    session.addInput(micInput)

    guard session.canAddOutput(videoOutput) else { throw CameraError.cannotAddInput }
    session.addOutput(videoOutput)

    guard session.canAddOutput(audioOutput) else { throw CameraError.cannotAddInput }
    session.addOutput(audioOutput)

    configureVideoConnection()
  }

  func stop() {
    for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
    sessionObservers = []
    if let thermalObserver {
      NotificationCenter.default.removeObserver(thermalObserver)
      self.thermalObserver = nil
    }
    // Two-phase like `onQueuePausingFrames`, but synchronous; frames never
    // resume (`stopped` keeps them skipped). Never called on `queue`.
    onQueue {
      self.framesPaused += 1
      self.reaction?.pause()
      self.reaction = nil
      DiagnosticLog.log("frames paused for stop")
    }
    queue.sync {
      #if targetEnvironment(simulator)
        simulatorFeed?.stop()
      #endif
      applyTorch(false)
      handTracking = false
      hands.reset()
      session.stopRunning()
      writer?.cancel()
      writer = nil
      stopped = true
      discardPreparedWriter()
      if let pending = pendingStart {
        pendingStart = nil
        pending(.failure(CameraError.notRecording))
      }
    }
    if textureId != 0 {
      textures.unregisterTexture(textureId)
      textureId = 0
    }
  }

  /// Works while recording. In dual mode it swaps the main and the
  /// picture-in-picture cameras.
  func switchCamera() {
    onQueuePausingFrames("camera switch") {
      self.applyTorch(false)
      let next: AVCaptureDevice.Position = self.position == .front ? .back : .front
      if self.dual {
        self.position = next
        self.latestPip = nil  // Until the other camera's next frame.
        self.resetMasks()
        return
      }
      self.session.beginConfiguration()
      if let current = self.cameraInputs[self.position] { self.session.removeInput(current) }
      do {
        try self.attachCamera(position: next)
        self.position = next
        self.resetMasks()
      } catch {
        try? self.attachCamera(position: self.position)
      }
      self.configureVideoConnection()
      self.session.commitConfiguration()
    }
  }

  /// Whether the camera filling the frame has a torch (back cameras). Asks
  /// on `queue`, after any start or switch in progress, without blocking
  /// the caller.
  func torchAvailable(_ completion: @escaping (Bool) -> Void) {
    onQueue {
      completion(self.cameraInputs[self.position]?.device.isTorchModeSupported(.on) ?? false)
    }
  }

  /// Turns the main camera's torch on or off; nothing without one.
  func setTorch(_ on: Bool) {
    onQueue { self.applyTorch(on) }
  }

  /// On `queue`.
  private func applyTorch(_ on: Bool) {
    guard let device = cameraInputs[position]?.device,
      device.isTorchModeSupported(on ? .on : .off),
      (try? device.lockForConfiguration()) != nil
    else { return }
    device.torchMode = on ? .on : .off
    device.unlockForConfiguration()
  }

  func setHandTracking(_ enabled: Bool) {
    onQueue {
      self.handTracking = enabled
      if !enabled { self.hands.reset() }
    }
  }

  /// [fraction] 0...1 over the useful zoom range (capped at 10×).
  func setZoom(_ fraction: Double) {
    onQueue {
      guard let device = self.cameraInputs[self.position]?.device,
        (try? device.lockForConfiguration()) != nil
      else {
        return
      }
      let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 10)
      device.videoZoomFactor = 1 + CGFloat(min(max(fraction, 0), 1)) * (maxZoom - 1)
      device.unlockForConfiguration()
    }
  }

  /// Rebuilds the capture session with one or both cameras. Not while recording.
  func setDual(_ enabled: Bool, completion: @escaping (Error?) -> Void) {
    onQueuePausingFrames("dual mode") {
      guard enabled != self.dual else { return completion(nil) }
      #if targetEnvironment(simulator)
        if self.simulatorFeed != nil {
          self.dual = enabled
          self.latestPip = nil
          self.resetMasks()
          return completion(nil)
        }
      #endif
      self.session.stopRunning()
      self.teardownSession()
      var failure: Error?
      do {
        if enabled {
          try self.configureMultiCam(width: self.resolution.height)
          // Over budget: two smaller feeds, except at 4K, which would then
          // be upscaled.
          if let multiCam = self.session as? AVCaptureMultiCamSession, multiCam.hardwareCost > 1 {
            if self.resolution == .p2160 { throw CameraError.dualUnsupported }
            self.teardownSession()
            try self.configureMultiCam(width: 1280)
            if let retry = self.session as? AVCaptureMultiCamSession, retry.hardwareCost > 1 {
              throw CameraError.dualUnsupported
            }
          }
        } else {
          try self.configureSingle()
        }
        self.dual = enabled
      } catch {
        NSLog("bg_camera: cannot switch dual mode: \(error)")
        failure = error
        self.teardownSession()
        try? self.configureSingle()
        self.dual = false
      }
      self.latestPip = nil
      self.resetMasks()
      self.session.startRunning()
      completion(failure)
    }
  }

  /// [rect]: fractions of the frame, top-left origin.
  func setPictureInPicture(_ rect: CGRect) {
    onQueue { self.pipRect = rect }
  }

  /// Enters reaction mode on [url] (nil leaves it). [onProgress] gets
  /// (positionMs, ended) on the main queue; the duration is handed back.
  func setReaction(url: URL?, onProgress: ((Int, Bool) -> Void)?) -> Int {
    let source = url.map { ReactionSource(url: $0) }
    source?.onProgress = onProgress
    onQueue {
      self.reaction?.pause()
      self.reaction = source
      self.reactionOffsetMs = nil
    }
    return source?.durationMs ?? 0
  }

  /// Answers only once the first frame has been handed to the writer (or the
  /// writer could not start): a success means the recording really exists.
  func startSegment(completion: @escaping (Result<Void, Error>) -> Void) {
    // Logged before the hop so the file separates the call from the queue wait.
    DiagnosticLog.log("segment start: entry (main thread: \(Thread.isMainThread))")
    onQueue {
      if self.writer != nil || self.pendingStart != nil {
        completion(.failure(CameraError.alreadyRecording))
        return
      }
      self.pendingStart = completion
      self.reactionOffsetMs = self.reaction?.positionMs
      self.startGeneration += 1
      let generation = self.startGeneration
      let requested = CFAbsoluteTimeGetCurrent()
      self.startRequestedAt = requested
      DiagnosticLog.log(
        "segment start requested (\(self.outputWidth)x\(self.outputHeight) @\(self.effectiveFrameRate)fps, "
          + "beautyCap \(self.beautyCap.map(String.init) ?? "none"), "
          + "thermalCap \(self.thermalCap.map(String.init) ?? "none"), "
          + "via \(self.drainingFromFrame ? "frame" : "async"))")
      // Heavy looks slow frames down; a stalled session would otherwise
      // leave the caller "recording" forever.
      self.queue.asyncAfter(deadline: .now() + 2) {
        guard generation == self.startGeneration, let pending = self.pendingStart else { return }
        self.pendingStart = nil
        DiagnosticLog.log(
          "segment start TIMEOUT after 2 s (writer built: \(self.writer != nil ? "yes" : "no"))")
        pending(.failure(CameraError.recordStartTimeout))
        // Left in place, an orphan writer makes every later start fail
        // with `alreadyRecording`.
        if let orphan = self.writer {
          DiagnosticLog.log("segment start TIMEOUT: cancelling the orphan writer (\(orphan.stats))")
          orphan.cancel()
          self.writer = nil
        }
      }
      // The next frame appends to it and confirms, as with a fresh writer.
      // A writer prepared before a trip to the background has lost its
      // encoder (status .failed) and would skip every frame.
      if let prepared = self.preparedWriter, !prepared.isUsable {
        DiagnosticLog.log("prepared writer stale (status \(prepared.writerStatus)), rebuilding")
        prepared.cancel()
        self.preparedWriter = nil
        self.preparedSpec = nil
      }
      if let prepared = self.preparedWriter, self.preparedSpec == self.writerSpec {
        self.preparedWriter = nil
        self.preparedSpec = nil
        DiagnosticLog.log("segment start: using prepared writer")
        self.writer = prepared
        return
      }
      // A second encoder built alongside the one in flight would only slow
      // both down; `prepareWriter` hands its writer to this start instead.
      if self.preparing {
        DiagnosticLog.log("segment start: waiting for the writer being prepared")
        self.startAwaitsPrepared = generation
        return
      }
      self.buildWriter(forStart: generation, requested: requested)
    }
  }

  /// Fallback when no prepared writer is at hand. On `queue`.
  private func buildWriter(forStart generation: Int, requested: CFAbsoluteTime) {
    // `startWriting()` allocates the encoder, which takes long enough at
    // high resolutions to drop frames, so it runs off the frame queue; the
    // writer's session then starts at the first frame's timestamp.
    let spec = writerSpec
    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = Result {
        try SegmentWriter(width: spec.width, height: spec.height, bitRate: spec.bitRate)
      }
      // A start is waiting on this hop: a plain async would sit behind the
      // frames for seconds.
      self.onQueue {
        guard generation == self.startGeneration, self.pendingStart != nil else {
          // Stopped or timed out while the writer was being built.
          if case .success(let writer) = outcome { writer.cancel() }
          return
        }
        switch outcome {
        case .success(let writer):
          DiagnosticLog.log(
            "writer ready in \(Int((CFAbsoluteTimeGetCurrent() - requested) * 1000)) ms")
          self.writer = writer
        case .failure(let error):
          let pending = self.pendingStart
          self.pendingStart = nil
          DiagnosticLog.log("cannot start segment: \(error)")
          pending?(.failure(error))
        }
      }
    }
  }

  /// Builds the next take's writer ahead of time, off `queue`. On `queue`.
  /// `.userInitiated`, not `.utility`: under beauty and thermal load the
  /// latter took 8.5 s, and a start may be waiting on it.
  private func prepareWriter() {
    let spec = writerSpec
    if stopped || preparing || (preparedWriter != nil && preparedSpec == spec) { return }
    if let stale = preparedWriter {
      stale.cancel()
      preparedWriter = nil
      preparedSpec = nil
    }
    preparing = true
    let token = prepareToken
    let began = CFAbsoluteTimeGetCurrent()
    DispatchQueue.global(qos: .userInitiated).async {
      let outcome = Result {
        try SegmentWriter(width: spec.width, height: spec.height, bitRate: spec.bitRate)
      }
      // A start may be waiting on this hop (see `startAwaitsPrepared`).
      self.onQueue {
        guard token == self.prepareToken else {
          // Discarded (stop) while it was being built.
          if case .success(let writer) = outcome { writer.cancel() }
          return
        }
        self.preparing = false
        let awaiting = self.startAwaitsPrepared
        self.startAwaitsPrepared = nil
        let startWaits =
          awaiting != nil && awaiting == self.startGeneration && self.pendingStart != nil
          && self.writer == nil
        switch outcome {
        case .success(let writer) where spec == self.writerSpec:
          let ms = Int((CFAbsoluteTimeGetCurrent() - began) * 1000)
          DiagnosticLog.log("writer prepared in \(ms) ms (\(spec.width)x\(spec.height))")
          if startWaits {
            DiagnosticLog.log("segment start: using prepared writer")
            self.writer = writer
          } else if self.preparedWriter == nil {
            self.preparedWriter = writer
            self.preparedSpec = spec
          } else {
            writer.cancel()
          }
          return
        case .success(let writer):
          // The output changed while it was being built.
          writer.cancel()
        case .failure(let error):
          DiagnosticLog.log("cannot prepare writer: \(error)")
        }
        // A start was counting on this writer: build one the usual way.
        if startWaits, let generation = awaiting {
          self.buildWriter(forStart: generation, requested: self.startRequestedAt)
        }
      }
    }
  }

  /// Drops the prepared writer without touching `stopped`, so the next
  /// frame re-arms it. On `queue`.
  private func dropPreparedWriter(reason: String) {
    guard preparedWriter != nil || preparing else { return }
    DiagnosticLog.log("discarding prepared writer: \(reason)")
    let awaiting = startAwaitsPrepared
    discardPreparedWriter()
    // A start waiting on the discarded build would otherwise time out.
    if let generation = awaiting, generation == startGeneration, pendingStart != nil,
      writer == nil
    {
      buildWriter(forStart: generation, requested: startRequestedAt)
    }
  }

  /// Frees the prepared encoder (and its temp file). On `queue`.
  private func discardPreparedWriter() {
    prepareToken += 1
    preparing = false
    startAwaitsPrepared = nil
    preparedWriter?.cancel()
    preparedWriter = nil
    preparedSpec = nil
  }

  func stopSegment(completion: @escaping (Result<RecordedSegment, Error>) -> Void) {
    // Timed so a late fragment in the strip can be blamed on the frame queue
    // (beauty load) or on the encoder flush.
    let requested = CFAbsoluteTimeGetCurrent()
    DiagnosticLog.log("segment stop: entry (main thread: \(Thread.isMainThread))")
    onQueue {
      let dequeued = CFAbsoluteTimeGetCurrent()
      if let pending = self.pendingStart {
        self.pendingStart = nil
        pending(.failure(CameraError.notRecording))
      }
      guard let writer = self.writer else {
        completion(.failure(CameraError.notRecording))
        return
      }
      self.writer = nil
      if let reaction = self.reaction {
        DispatchQueue.main.async { reaction.pause() }
        self.lastReactionOffsetMs = self.reactionOffsetMs
        self.reactionOffsetMs = nil
      } else {
        self.lastReactionOffsetMs = nil
      }
      DiagnosticLog.log(
        "segment stop requested via \(self.drainingFromFrame ? "frame" : "async"): \(writer.stats)")
      writer.finish { outcome in
        let done = CFAbsoluteTimeGetCurrent()
        let result: String
        switch outcome {
        case .success(let segment): result = "ok, \(segment.durationMs) ms long"
        case .failure(let error): result = "failed: \(error)"
        }
        DiagnosticLog.log(
          "segment finished in \(Int((done - requested) * 1000)) ms "
            + "(queue wait \(Int((dequeued - requested) * 1000)) ms, "
            + "flush \(Int((done - dequeued) * 1000)) ms): \(result)")
        completion(outcome)
      }
    }
  }

  /// Writes the latest composited frame (background and picture in picture
  /// included, already upright and mirrored) as a JPEG at the pipeline's
  /// full resolution. Reads `latestBuffer` under `latestLock` (which
  /// `process` also takes) instead of hopping through `queue`: under live
  /// beauty the frame queue is backed up and the shutter would wait on it.
  func takePhoto(completion: @escaping (Result<CapturedPhoto, Error>) -> Void) {
    let start = CFAbsoluteTimeGetCurrent()
    latestLock.lock()
    let buffer = latestBuffer
    latestLock.unlock()
    guard let buffer else {
      completion(.failure(CameraError.noFrame))
      return
    }
    // Encoding a 4K JPEG takes long enough to drop frames, so it runs off
    // the frame queue. Holding the buffer keeps the pool from reusing it.
    // The user is waiting at the shutter: at .utility the live beauty load
    // starves this for seconds.
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        // Photos persist across launches until the user saves or deletes
        // them, so they live outside `tmp`, which the system purges.
        let directory = try Self.photosDirectory()
        // Epoch milliseconds first so sorting by name keeps capture order.
        let millis = Int64(Date().timeIntervalSince1970 * 1000)
        let base = "photo_\(millis)_\(Int.random(in: 0..<1_000_000))"
        let url = directory.appendingPathComponent("\(base).jpg")
        let thumbnailURL = directory.appendingPathComponent("\(base)_thumb.jpg")
        let thumbnail: URL?
        let size: (width: Int, height: Int)
        // CPU copy + ImageIO: the shared `ciContext` is saturated by the live
        // beauty rendering, and encoding through it took seconds.
        if let image = ImageWriting.cgImage(from: buffer) {
          try Self.writeAtomically(to: url) { partial in
            try ImageWriting.writeJPEG(image, to: partial, quality: Self.photoQuality)
          }
          // Atomic like the photo; a missing thumbnail is tolerated.
          do {
            try Self.writeAtomically(to: thumbnailURL) { partial in
              guard
                ImageWriting.writeThumbnail(
                  image, to: partial, longestSide: Self.photoThumbnailSize,
                  quality: Self.photoThumbnailQuality) != nil
              else { throw CameraError.cannotWriteImage }
            }
            thumbnail = thumbnailURL
          } catch {
            thumbnail = nil
          }
          size = (image.width, image.height)
        } else {
          // Unusual pixel format: fall back to Core Image, on a context of
          // its own so it never queues behind the live frames.
          let image = CIImage(cvPixelBuffer: buffer)
          let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
          let context = Self.photoContext
          try Self.writeAtomically(to: url) { partial in
            try context.writeJPEGRepresentation(
              of: image, to: partial, colorSpace: colorSpace,
              options: [Self.jpegQualityKey: Self.photoQuality])
          }
          thumbnail = Self.writePhotoThumbnail(
            of: image, to: thumbnailURL, colorSpace: colorSpace, context: context)
          size = (Int(image.extent.width), Int(image.extent.height))
        }
        NSLog(
          "bg_camera: photo encoded in %d ms (%dx%d)",
          Int((CFAbsoluteTimeGetCurrent() - start) * 1000), size.width, size.height)
        completion(.success(CapturedPhoto(url: url, thumbnailURL: thumbnail)))
      } catch {
        completion(.failure(error))
      }
    }
  }

  /// Core Image context for the rare photo `ImageWriting` cannot convert.
  /// Never `ciContext`: that one renders the live frames. A static `let` is
  /// created lazily and thread-safely, unlike a `lazy var` read off-queue.
  private static let photoContext = CIContext()

  /// Replaces the photo at [url] with the encoded image [data] (the beauty
  /// editor's PNG), re-encoded as a JPEG written atomically over the same
  /// path, and regenerates its `<base>_thumb.jpg`. Runs on a utility queue;
  /// [completion] gets nil on success (a failed thumbnail is tolerated, like
  /// when the photo was taken).
  static func updatePhoto(
    at url: URL, with data: Data, completion: @escaping (Error?) -> Void
  ) {
    DispatchQueue.global(qos: .utility).async {
      guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
        completion(CameraError.badImage)
        return
      }
      let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
      let context = CIContext()
      do {
        try writeAtomically(to: url) { partial in
          try context.writeJPEGRepresentation(
            of: image, to: partial, colorSpace: colorSpace,
            options: [jpegQualityKey: editedPhotoQuality])
        }
        let base = url.deletingPathExtension().lastPathComponent
        _ = writePhotoThumbnail(
          of: image, to: url.deletingLastPathComponent().appendingPathComponent("\(base)_thumb.jpg"),
          colorSpace: colorSpace, context: context)
        completion(nil)
      } catch {
        completion(error)
      }
    }
  }

  private static let photoQuality = 0.9
  /// A bit above capture quality so re-edits lose little.
  private static let editedPhotoQuality = 0.92
  private static let photoThumbnailQuality = 0.8
  /// Longest side of a photo's thumbnail, like the segments' thumbnails.
  private static let photoThumbnailSize: CGFloat = 240
  private static let jpegQualityKey = CIImageRepresentationOption(
    rawValue: kCGImageDestinationLossyCompressionQuality as String)

  /// `Library/Application Support/photos`, created on demand and excluded
  /// from backups (captures are transient until the user saves them). The
  /// app reads the same folder to restore pending photos.
  static func photosDirectory() throws -> URL {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var directory = support.appendingPathComponent("photos", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? directory.setResourceValues(values)
    return directory
  }

  /// Saves a small JPEG of [image] at [url]. A thumbnail is optional: on
  /// failure the photo itself still stands, so this returns nil.
  private static func writePhotoThumbnail(
    of image: CIImage, to url: URL, colorSpace: CGColorSpace, context: CIContext
  ) -> URL? {
    let longest = max(image.extent.width, image.extent.height)
    guard longest > 0 else { return nil }
    let scale = min(1, photoThumbnailSize / longest)
    let small = image.applyingFilter(
      "CILanczosScaleTransform",
      parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
    do {
      try writeAtomically(to: url) { partial in
        try context.writeJPEGRepresentation(
          of: small, to: partial, colorSpace: colorSpace,
          options: [jpegQualityKey: photoThumbnailQuality])
      }
      return url
    } catch {
      return nil
    }
  }

  /// Runs [write] against `<url>.tmp` and renames it to [url] only once it
  /// succeeded, so an app killed mid-write never leaves a truncated
  /// `photo_*.jpg` for the restore scan (which ignores the `.tmp` name).
  private static func writeAtomically(to url: URL, _ write: (URL) throws -> Void) throws {
    let partial = url.appendingPathExtension("tmp")
    let files = FileManager.default
    do {
      try write(partial)
      // rename(2) swaps the file in one step, so readers of an existing
      // photo (e.g. one being edited) never see it missing.
      if rename(partial.path, url.path) != 0 {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
    } catch {
      try? files.removeItem(at: partial)
      throw error
    }
  }

  // MARK: - FlutterTexture

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    latestLock.lock()
    defer { latestLock.unlock() }
    guard let buffer = latestBuffer else { return nil }
    return Unmanaged.passRetained(buffer)
  }

  // MARK: - Capture delegates

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    // By type: `audioOutput` itself is replaced on `queue`.
    if output is AVCaptureAudioDataOutput {
      writer?.appendAudio(sampleBuffer)
      speech?.append(sampleBuffer)
      return
    }
    guard let cameraBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    if dual {
      let source: AVCaptureDevice.Position = output === frontOutput ? .front : .back
      if source != position {
        latestPip = cameraBuffer
        return
      }
    }
    process(cameraBuffer, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
  }

  func captureOutput(
    _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    // Audio drops arrive on `audioQueue`; only video drops (on `queue`)
    // tell whether the frame queue fell behind.
    guard !(output is AVCaptureAudioDataOutput) else { return }
    frameStats.dropped += 1
  }

  /// Live face landmarks and the skin mask they produce, so the beauty
  /// smoothing stays on facial skin. Touched on `queue` only.
  private let liveFaces = LiveFaceTracker()
  private let skinMasks = SkinMaskBuilder()
  private let skinChain = SkinChain()
  private let makeupPainter = MakeupPainter()
  private let retouchEffects = RetouchEffects()
  private let reshapeWarper = ReshapeWarper()

  /// Composites one camera frame, shows it and records it. Runs on `queue`.
  private func process(_ cameraBuffer: CVPixelBuffer, at time: CMTime) {
    let began = CFAbsoluteTimeGetCurrent()
    defer { recordFrameStats(since: began) }
    drainControlFromFrame()
    // Stopped: nothing may reach a texture being unregistered. Paused: a
    // session op waits for the idle gaps this early return leaves.
    if stopped || framesPaused > 0 { return }
    if handTracking { hands.track(cameraBuffer, hop: onQueue) }
    if _beauty.smoothing > 0 || engineFaceWork, time.isNumeric, !liveFaces.busy {
      // The landmarker does not need 4K input; feeding it a small copy keeps
      // the neural engine free for Vision's person segmentation (otherwise
      // the background blur starts failing once the device heats up).
      let faceBegan = CFAbsoluteTimeGetCurrent()
      _ = liveFaces.track(
        faceTrackingBuffer(from: cameraBuffer), atMs: Int(time.seconds * 1000))
      frameStats.faceMs += (CFAbsoluteTimeGetCurrent() - faceBegan) * 1000
    }
    guard let frame = composite(cameraBuffer) else { return }

    latestLock.lock()
    latestBuffer = frame
    latestLock.unlock()
    textures.textureFrameAvailable(textureId)
    if _previewFrames { sendPreviewFrame(frame, at: time) }

    guard let writer else {
      // Re-arms the next take's writer after every stop (cheap check per
      // frame); not while a start is pending, whose first frames would
      // compete with the encoder allocation.
      if pendingStart == nil && preparedWriter == nil && !preparing { prepareWriter() }
      return
    }
    let result = writer.append(frame, at: time)
    if case .appended = result { frameStats.appended += 1 } else { frameStats.skipped += 1 }
    // The start is confirmed once the first frame really reached the file.
    if let pending = pendingStart, writer.hasVideo {
      pendingStart = nil
      DiagnosticLog.log(
        "segment started: first frame appended "
          + "\(Int((CFAbsoluteTimeGetCurrent() - startRequestedAt) * 1000)) ms after request")
      pending(.success(()))
      // The reacted-to video runs only while a take does.
      if let reaction {
        reactionOffsetMs = reaction.positionMs
        DispatchQueue.main.async { reaction.play() }
      }
    }
    // A stop tapped during this (up to ~50 ms) frame should not wait for
    // the next one; after the confirmation, so a start lands before it.
    drainControlFromFrame()
  }

  /// Adds one `process` call to the per-second stats and logs them about
  /// once a second: tells a slow `process` from a stalled writer.
  private func recordFrameStats(since began: CFAbsoluteTime) {
    let now = CFAbsoluteTimeGetCurrent()
    let ms = (now - began) * 1000
    frameStats.frames += 1
    frameStats.totalMs += ms
    frameStats.maxMs = max(frameStats.maxMs, ms)
    guard now - frameStats.since >= 1 else { return }
    let stats = frameStats
    var line =
      "frames \(stats.frames), avg \(Int(stats.totalMs / Double(stats.frames))) ms, "
      + "max \(Int(stats.maxMs)) ms, dropped \(stats.dropped), "
      + "face \(Int(stats.faceMs / Double(stats.frames))) ms, "
      + "render \(Int(stats.renderMs / Double(stats.frames))) ms"
    if stats.appended + stats.skipped > 0 {
      line += ", appended \(stats.appended), skipped \(stats.skipped)"
    }
    DiagnosticLog.log(line)
    frameStats = FrameStats(since: now)
  }

  /// Reused downscaled copy of the camera frame for the face landmarker.
  private var faceTrackingScratch: CVPixelBuffer?

  /// [cameraBuffer] itself when it is small, else a copy whose long side is
  /// `faceTrackingLongSide`: landmarks are normalized, so nothing downstream
  /// changes. Runs on `queue`.
  private func faceTrackingBuffer(from cameraBuffer: CVPixelBuffer) -> CVPixelBuffer {
    downscaled(cameraBuffer, into: &faceTrackingScratch)
  }

  // Vision segments a small copy too; each consumer keeps its own scratch
  // (the main and window masks can be in flight at the same time).
  private var mainSegmentationScratch: CVPixelBuffer?
  private var windowSegmentationScratch: CVPixelBuffer?

  /// [cameraBuffer] itself when it is small, else a copy in [scratch] whose
  /// long side is `faceTrackingLongSide`. Runs on `queue`.
  private func downscaled(
    _ cameraBuffer: CVPixelBuffer, into scratch: inout CVPixelBuffer?
  ) -> CVPixelBuffer {
    let fullWidth = CGFloat(CVPixelBufferGetWidth(cameraBuffer))
    let fullHeight = CGFloat(CVPixelBufferGetHeight(cameraBuffer))
    let long = max(fullWidth, fullHeight)
    guard long > Self.faceTrackingLongSide * 1.5 else { return cameraBuffer }
    let scale = Self.faceTrackingLongSide / long
    let width = max(2, Int(fullWidth * scale) & ~1)
    let height = max(2, Int(fullHeight * scale) & ~1)
    if scratch == nil
      || CVPixelBufferGetWidth(scratch!) != width
      || CVPixelBufferGetHeight(scratch!) != height
    {
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
      scratch = buffer
    }
    guard let small = scratch else { return cameraBuffer }
    let image = CIImage(cvPixelBuffer: cameraBuffer)
      .transformed(
        by: CGAffineTransform(
          scaleX: CGFloat(width) / fullWidth, y: CGFloat(height) / fullHeight))
    ciContext.render(image, to: small)
    return small
  }

  private static let faceTrackingLongSide: CGFloat = 640

  /// Sends [frame] (the composited output, background and PiP included) to
  /// Dart as small tight-row BGRA bytes, throttled. Runs on `queue`.
  private func sendPreviewFrame(_ frame: CVPixelBuffer, at time: CMTime) {
    guard let onPreviewFrame, time.isNumeric else { return }
    let ms = Int(time.seconds * 1000)
    guard ms - lastPreviewFrameMs >= Self.previewFrameIntervalMs else { return }
    lastPreviewFrameMs = ms

    let fullWidth = CGFloat(CVPixelBufferGetWidth(frame))
    let fullHeight = CGFloat(CVPixelBufferGetHeight(frame))
    guard fullWidth > 0, fullHeight > 0 else { return }
    let scale = min(1, Self.previewFrameLongSide / max(fullWidth, fullHeight))
    // Even dimensions keep every downstream consumer happy.
    let width = max(2, Int(fullWidth * scale) & ~1)
    let height = max(2, Int(fullHeight * scale) & ~1)

    if previewFrameBuffer == nil
      || CVPixelBufferGetWidth(previewFrameBuffer!) != width
      || CVPixelBufferGetHeight(previewFrameBuffer!) != height
    {
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
      previewFrameBuffer = buffer
    }
    guard let small = previewFrameBuffer else { return }

    let image = CIImage(cvPixelBuffer: frame)
      .transformed(
        by: CGAffineTransform(
          scaleX: CGFloat(width) / fullWidth, y: CGFloat(height) / fullHeight))
    ciContext.render(image, to: small)

    guard CVPixelBufferLockBaseAddress(small, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(small, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(small) else { return }
    let stride = CVPixelBufferGetBytesPerRow(small)
    let rowBytes = width * 4
    var data = Data(capacity: rowBytes * height)
    for row in 0..<height {
      data.append(
        Data(bytes: base.advanced(by: row * stride), count: rowBytes))
    }
    let payload: [String: Any] = [
      "image": FlutterStandardTypedData(bytes: data),
      "width": width,
      "height": height,
      "timestampMs": ms,
    ]
    DispatchQueue.main.async { onPreviewFrame(payload) }
  }

  // MARK: - Private

  #if targetEnvironment(simulator)
    private var simulatorFeed: SimulatorCameraFeed?

    /// Simulator only: a video file as camera and microphone.
    private func startSimulatorFeed() throws {
      guard
        let feed = SimulatorCameraFeed(
          queue: queue,
          onFrame: { [weak self] buffer, time in
            guard let self else { return }
            // One feed plays both cameras in dual mode.
            if self.dual { self.latestPip = buffer }
            self.process(buffer, at: time)
          },
          onAudio: { [weak self] sample in
            self?.writer?.appendAudio(sample)
            self?.speech?.append(sample)
          })
      else { throw CameraError.noDevice }
      simulatorFeed = feed

      textureId = textures.register(self)
      onQueue { feed.start() }
    }
  #endif

  private func attachCamera(position: AVCaptureDevice.Position) throws {
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    else { throw CameraError.noDevice }
    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
    session.addInput(input)
    cameraInputs = [position: input]
    applyFrameRate(device)
  }

  /// Locks [device] to `frameRate`, switching to a format that offers it at
  /// the output size when the session preset's doesn't. Inside a session
  /// configuration.
  private func applyFrameRate(_ device: AVCaptureDevice) {
    let format =
      resolution.fits(device.activeFormat, frameRate: frameRate)
      ? device.activeFormat
      : device.formats.filter { resolution.fits($0, frameRate: frameRate) }.min {
        let a = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
        let b = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
        return Int(a.width) * Int(a.height) < Int(b.width) * Int(b.height)
      }
    guard let format, (try? device.lockForConfiguration()) != nil else { return }
    if format != device.activeFormat { device.activeFormat = format }
    let duration = CMTime(value: 1, timescale: CMTimeScale(effectiveFrameRate))
    device.activeVideoMinFrameDuration = duration
    device.activeVideoMaxFrameDuration = duration
    device.unlockForConfiguration()
  }

  // MARK: - Thermal adaptation

  private var thermalObserver: NSObjectProtocol?
  /// Frame rate ceiling while the device runs hot; nil when cool. On `queue`.
  private var thermalCap: Int?
  /// Frame rate ceiling while beauty renders per frame; nil without it. On
  /// `queue`. The pipeline cannot sustain 60 fps of live beauty at high
  /// resolutions, so capping keeps the preview and the recording steady.
  private var beautyCap: Int?

  /// The user's frame rate, capped under thermal pressure or live beauty.
  private var effectiveFrameRate: Int {
    min(frameRate, thermalCap ?? frameRate, beautyCap ?? frameRate)
  }

  /// Re-applies `effectiveFrameRate` in place; the session and the active
  /// format stay untouched, and the writer keeps real timestamps, so a
  /// recording stays valid. Runs on `queue`.
  private func reapplyFrameDuration() {
    for input in cameraInputs.values {
      let device = input.device
      guard (try? device.lockForConfiguration()) != nil else { continue }
      let duration = CMTime(value: 1, timescale: CMTimeScale(effectiveFrameRate))
      device.activeVideoMinFrameDuration = duration
      device.activeVideoMaxFrameDuration = duration
      device.unlockForConfiguration()
    }
  }

  /// Runs on `queue`.
  private func updateBeautyCap() {
    let cap: Int? = (engineFaceWork || _beauty.smoothing > 0) ? 30 : nil
    // Built lazily in `track`, the landmarker blocked this queue 1-3 s on the
    // first frame after a look turned on, timing out a start. Idempotent.
    if cap != nil { liveFaces.prepare() }
    guard cap != beautyCap else { return }
    beautyCap = cap
    DiagnosticLog.log(
      "live beauty "
        + (cap.map { "on: capping the frame rate at \($0)" }
          ?? "off: restoring \(frameRate) fps"))
    reapplyFrameDuration()
  }

  private func updateThermalCap() {
    let state = ProcessInfo.processInfo.thermalState
    onQueue { [weak self] in
      guard let self else { return }
      let cap: Int? = (state == .serious || state == .critical) ? 30 : nil
      guard cap != self.thermalCap else { return }
      self.thermalCap = cap
      DiagnosticLog.log(
        "thermal state \(state.rawValue): "
          + (cap.map { "capping the frame rate at \($0)" }
            ?? "restoring \(self.frameRate) fps"))
      self.reapplyFrameDuration()
    }
  }

  /// More frames need more bits for the same quality.
  var bitRate: Int { frameRate > 30 ? resolution.bitRate * 3 / 2 : resolution.bitRate }

  /// A fresh single-camera session with the current main camera. On `queue`.
  private func configureSingle() throws {
    makeOutputs()
    session = AVCaptureSession()
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    try configureSession(position: position)
  }

  private func teardownSession() {
    session.beginConfiguration()
    session.inputs.forEach(session.removeInput)
    session.outputs.forEach(session.removeOutput)
    session.commitConfiguration()
    cameraInputs = [:]
  }

  /// Back camera into `videoOutput`, front into `frontOutput`, each with an
  /// explicit connection, plus the microphone. On `queue`.
  private func configureMultiCam(width targetWidth: Int) throws {
    guard AVCaptureMultiCamSession.isMultiCamSupported else { throw CameraError.dualUnsupported }
    makeOutputs()
    let multiCam = AVCaptureMultiCamSession()
    session = multiCam
    multiCam.beginConfiguration()
    defer { multiCam.commitConfiguration() }

    // 4K only on phones where `OutputResolution.dualSupported()` has it.
    for (position, output) in [(AVCaptureDevice.Position.back, videoOutput), (.front, frontOutput)] {
      guard
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
      else { throw CameraError.noDevice }
      let input = try AVCaptureDeviceInput(device: device)
      guard multiCam.canAddInput(input), multiCam.canAddOutput(output) else {
        throw CameraError.cannotAddInput
      }
      multiCam.addInputWithNoConnections(input)
      multiCam.addOutputWithNoConnections(output)
      guard
        let port = input.ports(
          for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: position
        ).first
      else { throw CameraError.cannotAddInput }
      let connection = AVCaptureConnection(inputPorts: [port], output: output)
      guard multiCam.canAddConnection(connection) else { throw CameraError.cannotAddInput }
      multiCam.addConnection(connection)
      orient(connection, mirrored: position == .front)
      try selectMultiCamFormat(device, width: targetWidth)
      cameraInputs[position] = input
    }

    guard let mic = AVCaptureDevice.default(for: .audio) else { throw CameraError.noDevice }
    let micInput = try AVCaptureDeviceInput(device: mic)
    guard multiCam.canAddInput(micInput), multiCam.canAddOutput(audioOutput) else {
      throw CameraError.cannotAddInput
    }
    multiCam.addInputWithNoConnections(micInput)
    multiCam.addOutputWithNoConnections(audioOutput)
    guard let micPort = micInput.ports.first(where: { $0.mediaType == .audio }) else {
      throw CameraError.cannotAddInput
    }
    let micConnection = AVCaptureConnection(inputPorts: [micPort], output: audioOutput)
    guard multiCam.canAddConnection(micConnection) else { throw CameraError.cannotAddInput }
    multiCam.addConnection(micConnection)
  }

  /// The smallest multi-camera format at least [width] wide (landscape), or
  /// the largest one there is.
  private func selectMultiCamFormat(_ device: AVCaptureDevice, width: Int) throws {
    let formats = device.formats.filter(\.isMultiCamSupported).sorted {
      CMVideoFormatDescriptionGetDimensions($0.formatDescription).width
        < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
    }
    guard
      let format = formats.first(where: {
        CMVideoFormatDescriptionGetDimensions($0.formatDescription).width >= width
      }) ?? formats.last
    else { throw CameraError.dualUnsupported }
    try device.lockForConfiguration()
    device.activeFormat = format
    device.unlockForConfiguration()
  }

  private func configureVideoConnection() {
    guard let connection = videoOutput.connection(with: .video) else { return }
    orient(connection, mirrored: position == .front)
  }

  /// Portrait, mirrored for the front camera (like a mirror).
  private func orient(_ connection: AVCaptureConnection, mirrored: Bool) {
    if #available(iOS 17.0, *) {
      if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
    } else if connection.isVideoOrientationSupported {
      connection.videoOrientation = .portrait
    }
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = mirrored
    }
  }

  /// Renders the camera frame (with the background replaced, if any) into an
  /// output-sized buffer.
  private func composite(_ cameraBuffer: CVPixelBuffer) -> CVPixelBuffer? {
    let extent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
    // Reaction mode: the reacted-to video fills the frame and the camera
    // takes the picture-in-picture window.
    if let reaction {
      var image = reaction.image(for: extent) ?? CIImage(color: .black).cropped(to: extent)
      let frame = Self.pipFrame(pipRect, in: extent)
      let window = filled(
        cameraBuffer, to: CGRect(origin: .zero, size: frame.size), withBackground: false,
        isWindow: true
      ).transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY))
      image = Self.addingPictureInPicture(window, to: image, at: frame)
      guard let output = makeOutputBuffer() else { return nil }
      renderTimed(image.cropped(to: extent), to: output)
      return output
    }
    // In dual mode the background effect follows the front camera, the one
    // filming the person, whether it fills the frame or the small window.
    let mainHasBackground = !dual || position == .front
    // Beauty applies to every camera, main frame and window alike.
    var image = filled(cameraBuffer, to: extent, withBackground: mainHasBackground)

    if dual, let pip = latestPip {
      let frame = Self.pipFrame(pipRect, in: extent)
      let window = filled(
        pip, to: CGRect(origin: .zero, size: frame.size), withBackground: !mainHasBackground,
        isWindow: true).transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY))
      image = Self.addingPictureInPicture(window, to: image, at: frame)
    }

    guard let output = makeOutputBuffer() else { return nil }
    renderTimed(image.cropped(to: extent), to: output)
    return output
  }

  /// Renders the composited frame, adding the time to the frame stats.
  private func renderTimed(_ image: CIImage, to output: CVPixelBuffer) {
    let began = CFAbsoluteTimeGetCurrent()
    ciContext.render(image, to: output)
    frameStats.renderMs += (CFAbsoluteTimeGetCurrent() - began) * 1000
  }

  /// [cameraBuffer] cropped to fill [extent] and beautified, with the
  /// background behind the person replaced when [withBackground] and one is
  /// set.
  private func filled(
    _ cameraBuffer: CVPixelBuffer, to extent: CGRect, withBackground: Bool, isWindow: Bool = false
  ) -> CIImage {
    let frame = CIImage(cvPixelBuffer: cameraBuffer)
    let raw = frame.aspectFilled(to: extent)
    let points = isWindow ? nil : liveFaces.points
    let engine = _engineParams
    // The engine's own smoothing slider rides the same native skin chain.
    let smoothing = max(_beauty.smoothing, engine["skin.smooth"] ?? 0)
    var camera = raw
    if let points, points.count >= 478,
      let faceRect = FaceCanvas.outputRect(
        points: points, frameExtent: frame.extent, extent: extent)
    {
      // Eye distance in the aspect-filled frame's pixels; it scales every
      // landmark-driven effect.
      let fillScale = max(
        extent.width / frame.extent.width, extent.height / frame.extent.height)
      let interocular = SkinMaskBuilder.interocular(points: points, frameSize: frame.extent.size)
        .map { $0 * fillScale }
      let retouch = RetouchEffects.faceActive(engine)
      let makeup = MakeupPainter.active(engine)
      if let interocular, smoothing > 0 || retouch || makeup {
        // Skin, retouch and makeup only touch the face: they render on its
        // box alone (a fraction of the frame) and the result is laid back
        // over the camera. Their kernels are tuned on nonlinear sRGB values,
        // so the box makes one round trip out of the context's linear light.
        var face = raw.cropped(to: faceRect).applyingFilter("CILinearToSRGBToneCurve")
        if smoothing > 0,
          let skinMask = skinMasks.mask(points: points, frameExtent: frame.extent)?
            .mapped(fromFrame: frame.extent, to: extent)
        {
          face = BeautySettings(smoothing: smoothing, brightness: 0).applied(
            to: face, skinMask: skinMask, interocular: interocular, chain: skinChain,
            nonlinearInput: true)
        }
        if retouch {
          face = retouchEffects.apply(
            to: face, params: engine, points: points, frameExtent: frame.extent,
            outputExtent: extent, interocular: interocular)
        }
        if makeup {
          face = makeupPainter.apply(
            to: face, params: engine, colors: _makeupColors,
            points: points, frameExtent: frame.extent, outputExtent: extent)
        }
        camera = face.applyingFilter("CISRGBToneCurveToLinear").cropped(to: faceRect)
          .composited(over: raw)
      }
      if let interocular, RetouchEffects.clarityActive(engine) {
        camera = retouchEffects.applyClarity(
          to: camera, params: engine, points: points, frameExtent: frame.extent,
          interocular: interocular)
      }
      if ReshapeWarper.active(engine) {
        // Landmarks into the aspect-filled image's y-down pixels.
        let dx = extent.midX - frame.extent.width * fillScale / 2
        let dy = (extent.height - frame.extent.height * fillScale) / 2
        let pixelPoints = points.map {
          CGPoint(
            x: $0.x * frame.extent.width * fillScale + dx,
            y: $0.y * frame.extent.height * fillScale + dy)
        }
        camera = reshapeWarper.apply(
          to: camera, params: engine, points: pixelPoints, yaw: liveFaces.yaw)
      }
    } else if smoothing > 0 {
      // No landmarks (no face in sight, or the picture-in-picture window,
      // which shows the other camera): the whole frame is smoothed.
      camera = BeautySettings(smoothing: smoothing, brightness: 0).applied(to: raw)
    }
    camera = BeautySettings(smoothing: 0, brightness: _beauty.brightness).applied(to: camera)
    // The blur background samples the raw frame: smoothing it first would be
    // wasted work behind an already heavy blur.
    guard withBackground, let background = _background,
      let backgroundImage = background.image(for: extent, camera: raw)
    else { return camera }

    let mask: CIImage
    if let maskBuffer = personMask(for: cameraBuffer, isWindow: isWindow) {
      // Vision's mask has its own size and aspect ratio: stretch it over the
      // frame first, then crop it exactly like the camera.
      mask = Self.refined(CIImage(cvPixelBuffer: maskBuffer))
        .stretched(to: frame.extent)
        .aspectFilled(to: extent)
    } else {
      #if targetEnvironment(simulator)
        // Recent simulators can't run person segmentation ("E5RT is not
        // supported"): a centered oval stands in for the person.
        mask = Self.simulatorMask(in: extent)
      #else
        return camera
      #endif
    }
    return camera.applyingFilter(
      "CIBlendWithMask",
      parameters: [kCIInputBackgroundImageKey: backgroundImage, kCIInputMaskImageKey: mask])
  }

  /// Vision's person mask for [cameraBuffer].
  private func personMask(for cameraBuffer: CVPixelBuffer, isWindow: Bool) -> CVPixelBuffer? {
    // Vision only needs a small input; the copy is made just when a new run
    // starts (the previous run has released the scratch by then).
    if isWindow {
      return windowMasks.mask(hop: onQueue) {
        self.downscaled(cameraBuffer, into: &self.windowSegmentationScratch)
      }
    }
    return mainMasks.mask(hop: onQueue) {
      self.downscaled(cameraBuffer, into: &self.mainSegmentationScratch)
    }
  }

  /// After the cameras swap or dual mode changes: drop masks of the old
  /// layout, including ones still being computed.
  private func resetMasks() {
    mainMasks.reset()
    windowMasks.reset()
  }

  #if targetEnvironment(simulator)
    private static func simulatorMask(in extent: CGRect) -> CIImage {
      let radius = extent.width * 0.3
      return (CIFilter(
        name: "CIRadialGradient",
        parameters: [
          "inputCenter": CIVector(x: extent.midX, y: extent.midY), "inputRadius0": radius * 0.9,
          "inputRadius1": radius, "inputColor0": CIColor.white, "inputColor1": CIColor.black,
        ])?.outputImage ?? CIImage.empty())
        .transformed(by: CGAffineTransform(translationX: -extent.midX, y: -extent.midY))
        .transformed(by: CGAffineTransform(scaleX: 1, y: 1.4))
        .transformed(by: CGAffineTransform(translationX: extent.midX, y: extent.midY))
        .cropped(to: extent)
    }
  #endif

  /// The picture-in-picture window [rect] (fractions of [extent], top-left
  /// origin) in Core Image coordinates, whose origin is bottom-left.
  private static func pipFrame(_ rect: CGRect, in extent: CGRect) -> CGRect {
    CGRect(
      x: rect.minX * extent.width, y: (1 - rect.maxY) * extent.height,
      width: rect.width * extent.width, height: rect.height * extent.height
    ).integral
  }

  /// Draws [window], already sized to [frame], as a rounded window over [image].
  private static func addingPictureInPicture(
    _ window: CIImage, to image: CIImage, at frame: CGRect
  ) -> CIImage {
    let mask =
      CIFilter(
        name: "CIRoundedRectangleGenerator",
        parameters: [
          "inputExtent": CIVector(cgRect: frame), "inputRadius": frame.width * 0.1, "inputColor": CIColor.white,
        ]
      )?.outputImage ?? CIImage.empty()
    return window.applyingFilter(
      "CIBlendWithMask",
      parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask])
  }

  /// Pulls the mask's edge slightly inside the person and softens it, so no
  /// rim of the real background shows around the silhouette.
  private static func refined(_ mask: CIImage) -> CIImage {
    mask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 1])
      .clampedToExtent()
      .applyingGaussianBlur(sigma: 1)
      .cropped(to: mask.extent)
  }

  private func makeOutputBuffer() -> CVPixelBuffer? {
    if bufferPool == nil {
      let attributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: outputWidth,
        kCVPixelBufferHeightKey as String: outputHeight,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ]
      CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &bufferPool)
    }
    guard let pool = bufferPool else { return nil }
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    return buffer
  }
}

extension CIImage {
  /// Scales the image to exactly `rect`, ignoring its aspect ratio.
  func stretched(to rect: CGRect) -> CIImage {
    transformed(
      by: CGAffineTransform(scaleX: rect.width / extent.width, y: rect.height / extent.height)
    ).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
  }

  /// Scales and centers the image so it covers `rect`, cropping the overflow.
  func aspectFilled(to rect: CGRect) -> CIImage {
    let scale = max(rect.width / extent.width, rect.height / extent.height)
    let scaled = transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let dx = rect.midX - scaled.extent.midX
    let dy = rect.midY - scaled.extent.midY
    return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: rect)
  }
}

/// Person segmentation run on its own queue, one frame at a time: callers
/// get the latest finished mask without waiting. Its state lives on the
/// caller's queue.
private final class LatestMask {
  private let request = VNGeneratePersonSegmentationRequest()
  private let segmentationQueue: DispatchQueue
  private var segmenting = false
  private var latest: CVPixelBuffer?
  /// Bumped by `reset`, so a mask still in flight is dropped.
  private var generation = 0

  init(quality: VNGeneratePersonSegmentationRequest.QualityLevel, label: String) {
    request.qualityLevel = quality
    request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    segmentationQueue = DispatchQueue(label: label)
  }

  /// Starts segmenting a new frame unless one is already being segmented,
  /// and returns the latest finished mask. [input] is evaluated only when a
  /// run starts, so it may reuse a scratch buffer. Always called on [queue].
  /// [hop] runs a block back on the caller's queue (the pipeline's
  /// `onQueue`, which a saturated frame queue cannot starve).
  func mask(
    hop: @escaping (@escaping () -> Void) -> Void, input: () -> CVPixelBuffer
  ) -> CVPixelBuffer? {
    if !segmenting {
      segmenting = true
      let started = generation
      let buffer = input()
      segmentationQueue.async { [request] in
        // A fresh handler per frame: VNSequenceRequestHandler smooths the
        // mask over time, which leaves a ghost of the previous pose.
        var mask: CVPixelBuffer?
        do {
          try VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
          mask = request.results?.first?.pixelBuffer
        } catch {
          // Under thermal or neural-engine pressure (4K + face tracking)
          // Vision can fail for a while; losing the mask would silently
          // turn the background effect off.
          NSLog("bg_camera: person segmentation failed: \(error)")
        }
        hop {
          self.segmenting = false
          guard started == self.generation else { return }
          // A failed run keeps the previous mask: a slightly stale person
          // outline beats the blur vanishing.
          if let mask { self.latest = mask }
        }
      }
    }
    return latest
  }

  func reset() {
    latest = nil
    generation += 1
  }
}

/// Finds one hand with Vision on its own queue, about ten times a second,
/// and hands its joints to `onHand` in MediaPipe order (wrist, then thumb,
/// index, middle, ring and little finger from base to tip) as fractions of
/// the upright frame with y down. Its state lives on the caller's queue.
private final class HandTracker {
  private let request: VNDetectHumanHandPoseRequest = {
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 1
    return request
  }()
  private let visionQueue = DispatchQueue(label: "bg_camera.hands")
  private var busy = false
  private var lastRun: CFTimeInterval = 0
  /// Bumped by `reset`, so a reading still in flight is dropped.
  private var generation = 0
  var onHand: (([Double]?) -> Void)?

  private static let interval: CFTimeInterval = 0.1
  private static let joints: [VNHumanHandPoseObservation.JointName] = [
    .wrist,
    .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
    .indexMCP, .indexPIP, .indexDIP, .indexTip,
    .middleMCP, .middlePIP, .middleDIP, .middleTip,
    .ringMCP, .ringPIP, .ringDIP, .ringTip,
    .littleMCP, .littlePIP, .littleDIP, .littleTip,
  ]

  /// Looks at [buffer] unless the last look is recent or still running.
  /// Always called on the caller's queue; [hop] runs a block back on it.
  func track(_ buffer: CVPixelBuffer, hop: @escaping (@escaping () -> Void) -> Void) {
    let now = CACurrentMediaTime()
    guard !busy, now - lastRun >= Self.interval else { return }
    busy = true
    lastRun = now
    let started = generation
    visionQueue.async { [request] in
      try? VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
      let reading = request.results?.first.flatMap(Self.reading)
      hop {
        self.busy = false
        guard started == self.generation, let onHand = self.onHand else { return }
        DispatchQueue.main.async { onHand(reading) }
      }
    }
  }

  func reset() {
    generation += 1
  }

  /// The joints as x, y pairs, or nil when Vision is unsure of the hand.
  private static func reading(_ hand: VNHumanHandPoseObservation) -> [Double]? {
    guard let points = try? hand.recognizedPoints(.all) else { return nil }
    var values: [Double] = []
    var confidence: Float = 0
    for joint in joints {
      guard let point = points[joint] else { return nil }
      confidence += point.confidence
      // Vision's origin is the bottom left.
      values += [Double(point.location.x), 1 - Double(point.location.y)]
    }
    return confidence / Float(joints.count) >= 0.3 ? values : nil
  }
}
