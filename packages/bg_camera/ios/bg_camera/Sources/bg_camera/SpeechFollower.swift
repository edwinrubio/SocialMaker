import AVFoundation
import Speech

enum SpeechFollowError: LocalizedError {
  /// The device cannot recognize this language without a network round trip.
  case unsupported(String)
  /// The recognizer exists but is not usable right now (may come back).
  case unavailable(String)
  /// The user refused (or a profile restricts) speech recognition.
  case denied

  var code: String {
    switch self {
    case .unsupported: return "speech_unsupported"
    case .unavailable: return "speech_unavailable"
    case .denied: return "speech_denied"
    }
  }

  var errorDescription: String? {
    switch self {
    case .unsupported(let id): return "On-device speech recognition is not supported for \(id)"
    case .unavailable(let id): return "Speech recognition for \(id) is not available right now"
    case .denied: return "Speech recognition permission denied"
    }
  }
}

/// Live on-device speech recognition over the camera's microphone samples,
/// so the teleprompter can follow the reader. Audio never leaves the phone:
/// every request sets `requiresOnDeviceRecognition`.
///
/// `start`, `stop` and the callbacks run on the main thread; `append` is
/// called from the audio capture queue.
final class SpeechFollower {
  /// SFSpeech tasks degrade (and eventually stop) on long audio, so a fresh
  /// session replaces the running one this often.
  private static let sessionLength: TimeInterval = 40
  /// A session that dies sooner than this waits before the next one, so a
  /// recognizer that keeps failing does not spin.
  private static let minHealthySession: TimeInterval = 1
  /// Ceiling for the wait between sessions that keep failing.
  private static let maxRetryDelay: TimeInterval = 8

  /// Gets the words of the current session (oldest first) and whether this
  /// is the session's first update. Main thread.
  var onWords: (([String], Bool) -> Void)?

  private var recognizer: SFSpeechRecognizer?
  private var task: SFSpeechRecognitionTask?
  /// Bumped per session; callbacks from older sessions are ignored.
  private var generation = 0
  private var sessionStart = Date()
  private var sentFirst = false
  /// Sessions in a row that ended in an error without hearing anything;
  /// drives the retry backoff. Reset by any result.
  private var failures = 0
  private var recycleTimer: Timer?
  private var running = false

  /// The request the audio queue feeds; swapped under `requestLock`.
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private let requestLock = NSLock()

  /// Own microphone capture for the camera-free prompter; nil while the
  /// camera's samples feed the requests instead.
  private var audioEngine: AVAudioEngine?

  deinit {
    recycleTimer?.invalidate()
    task?.cancel()
    stopStandaloneAudio()
  }

  /// Captures the microphone itself (an AVAudioEngine input tap) while the
  /// camera is closed; the tap feeds the same requests `append` would.
  /// Main thread, after `start`.
  func startStandaloneAudio() throws {
    guard audioEngine == nil else { return }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord, mode: .measurement, options: [.allowBluetooth, .defaultToSpeaker])
    try session.setActive(true)
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      guard let self else { return }
      self.requestLock.lock()
      self.request?.append(buffer)
      self.requestLock.unlock()
    }
    engine.prepare()
    try engine.start()
    audioEngine = engine
  }

  func stopStandaloneAudio() {
    guard let engine = audioEngine else { return }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    audioEngine = nil
  }

  /// Asks for speech permission when not decided yet. Calls back on main.
  static func authorize(_ completion: @escaping (Bool) -> Void) {
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
      completion(true)
    case .notDetermined:
      SFSpeechRecognizer.requestAuthorization { status in
        DispatchQueue.main.async { completion(status == .authorized) }
      }
    default:
      completion(false)
    }
  }

  /// Starts recognizing in `localeId` (BCP-47, e.g. "es" or "en-US"),
  /// replacing any running session. Main thread, after `authorize`.
  func start(localeId: String) throws {
    stop()
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      throw SpeechFollowError.denied
    }
    guard let locale = Self.resolve(localeId),
      let recognizer = SFSpeechRecognizer(locale: locale)
    else { throw SpeechFollowError.unsupported(localeId) }
    // Never send the user's voice to Apple's servers.
    guard recognizer.supportsOnDeviceRecognition else {
      throw SpeechFollowError.unsupported(localeId)
    }
    guard recognizer.isAvailable else { throw SpeechFollowError.unavailable(localeId) }
    recognizer.queue = .main
    self.recognizer = recognizer
    failures = 0
    running = true
    beginSession()
  }

  /// Feeds one microphone sample. Cheap; safe from any thread. Holds the
  /// lock across the append so a request is never fed after `endAudio`.
  func append(_ sampleBuffer: CMSampleBuffer) {
    requestLock.lock()
    defer { requestLock.unlock() }
    request?.appendAudioSampleBuffer(sampleBuffer)
  }

  /// Ends recognition and releases the recognizer. Main thread.
  func stop() {
    stopStandaloneAudio()
    running = false
    generation += 1
    recycleTimer?.invalidate()
    recycleTimer = nil
    replaceRequest(with: nil)
    task?.cancel()
    task = nil
    recognizer = nil
  }

  // MARK: - Sessions

  private func beginSession() {
    guard running, let recognizer else { return }
    generation += 1
    let session = generation
    sessionStart = Date()
    sentFirst = false

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    if #available(iOS 16.0, *) { request.addsPunctuation = false }

    // Swap first so the audio queue moves to the new request without a gap,
    // then drop the old task (its late results would rewrite the new list).
    replaceRequest(with: request)
    task?.cancel()
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      // Delivered on `recognizer.queue` (main).
      self?.handle(result: result, error: error, session: session)
    }

    recycleTimer?.invalidate()
    recycleTimer = Timer.scheduledTimer(withTimeInterval: Self.sessionLength, repeats: false) {
      [weak self] _ in
      guard let self, self.running, self.generation == session else { return }
      self.beginSession()
    }
  }

  private func handle(result: SFSpeechRecognitionResult?, error: Error?, session: Int) {
    guard running, session == generation else { return }
    if let result {
      let words = result.bestTranscription.formattedString
        .split(whereSeparator: { $0.isWhitespace })
        .map(String.init)
      let reset = !sentFirst
      sentFirst = true
      failures = 0
      onWords?(words, reset)
    }
    // The task ended on its own (silence timeout, error, final result):
    // keep following with a fresh session while still enabled.
    if error != nil || result?.isFinal == true {
      if let error, !sentFirst { failures += 1 }
      let age = Date().timeIntervalSince(sessionStart)
      // Healthy endings restart at once; repeated failures (or a session
      // that died instantly) wait 1, 2, 4... seconds, up to the ceiling.
      var delay: TimeInterval = 0
      if failures > 1 || age < Self.minHealthySession {
        let exponent = Double(max(failures - 1, 0))
        delay = min(Self.minHealthySession * pow(2, exponent), Self.maxRetryDelay)
      }
      if let error {
        NSLog("bg_camera: speech session ended (retry in \(delay)s): \(error.localizedDescription)")
      }
      if delay == 0 {
        beginSession()
      } else {
        // Stop feeding the dead request while waiting.
        replaceRequest(with: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
          guard let self, self.running, self.generation == session else { return }
          self.beginSession()
        }
      }
    }
  }

  /// Points the audio queue at `next` and ends the old request's audio in
  /// the same critical section, so no sample lands after its `endAudio`.
  private func replaceRequest(with next: SFSpeechAudioBufferRecognitionRequest?) {
    requestLock.lock()
    defer { requestLock.unlock() }
    request?.endAudio()
    request = next
  }

  /// Maps a tag like "es" or "en-US" to a locale the recognizer supports:
  /// the exact one, else the same language in the user's region, else any
  /// region of that language.
  private static func resolve(_ id: String) -> Locale? {
    let wanted = Locale(identifier: id.replacingOccurrences(of: "_", with: "-"))
    let supported = SFSpeechRecognizer.supportedLocales()
    let normalize = { (locale: Locale) in
      locale.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
    }
    if let exact = supported.first(where: { normalize($0) == normalize(wanted) }) {
      return exact
    }
    guard let language = languageOf(wanted) else { return nil }
    let sameLanguage = supported.filter { languageOf($0) == language }
    let region = regionOf(Locale.current)
    return sameLanguage.first(where: { regionOf($0) == region })
      ?? sameLanguage.sorted { $0.identifier < $1.identifier }.first
  }

  private static func languageOf(_ locale: Locale) -> String? {
    if #available(iOS 16.0, *) { return locale.language.languageCode?.identifier.lowercased() }
    return locale.languageCode?.lowercased()
  }

  private static func regionOf(_ locale: Locale) -> String? {
    if #available(iOS 16.0, *) { return locale.region?.identifier }
    return locale.regionCode
  }
}
