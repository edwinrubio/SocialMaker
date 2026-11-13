import Foundation

/// Persistent diagnostics: NSLog can't be read from a user's device, so
/// every line also lands in `tmp/bg_camera.log`, which can be pulled from
/// the app container. Never blocks the caller.
enum DiagnosticLog {
  static let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("bg_camera.log")

  private static let queue = DispatchQueue(label: "bg_camera.diagnostics", qos: .utility)
  /// Only touched on `queue`.
  private static var handle: FileHandle?
  private static let maxBytes: UInt64 = 2 * 1024 * 1024
  private static let keptBytes = 512 * 1024

  private static let formatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  static func log(_ message: String) {
    NSLog("bg_camera: %@", message)
    // Stamped on the caller's thread so the time matches the event, not
    // when the utility queue gets to it.
    let now = Date()
    queue.async {
      let line = "\(formatter.string(from: now)) \(message)\n"
      guard let data = line.data(using: .utf8), let handle = openHandle() else { return }
      handle.write(data)
      if handle.offsetInFile > maxBytes { trim() }
    }
  }

  /// Reopens when the file was deleted (tmp purge) since the last write.
  private static func openHandle() -> FileHandle? {
    let path = fileURL.path
    if handle != nil, FileManager.default.fileExists(atPath: path) { return handle }
    handle?.closeFile()
    handle = nil
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    guard let opened = FileHandle(forWritingAtPath: path) else { return nil }
    opened.seekToEndOfFile()
    handle = opened
    return opened
  }

  /// Keeps only the newest ~512 KB so the file never grows unbounded.
  private static func trim() {
    handle?.closeFile()
    handle = nil
    guard let data = try? Data(contentsOf: fileURL) else { return }
    var tail = data.suffix(keptBytes)
    // Start at a line boundary so the first kept line isn't cut in half.
    if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) {
      tail = tail[tail.index(after: newline)...]
    }
    try? Data(tail).write(to: fileURL, options: .atomic)
  }
}
