import Foundation
import SQLite3

/// Base class for built-in polling adapters: scans once a second on a background queue and emits only on changes
open class PollingAdapter: Adapter {
  public let id: String
  public let name: String
  public let keep: TimeInterval
  public let now: () -> Double
  private let queue: DispatchQueue
  private var timer: DispatchSourceTimer?
  private var last: [Agent]?

  public init(id: String, name: String, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
    self.id = id
    self.name = name
    self.keep = keep
    self.now = now
    self.queue = DispatchQueue(label: "vigil.\(id)", qos: .utility)
  }

  open func scan() -> [Agent] { [] }
  /// Return nil on transient read errors (e.g. SQLITE_BUSY during WAL checkpoint) to preserve the previous list
  open func scanIfReady() -> [Agent]? { scan() }

  public func start(_ emit: @escaping ([Agent]) -> Void) {
    let t = DispatchSource.makeTimerSource(queue: queue); timer = t
    t.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(200))
    t.setEventHandler { [weak self] in
      guard let self else { return }
      guard let list = self.scanIfReady() else { return }
      if list != self.last { self.last = list; emit(list) }
    }
    t.resume()
  }

  public func stop() {
    timer?.cancel(); timer = nil
    queue.async { self.last = nil }
  }
}

/// Minimal read-only SQLite helper. Never writes, never locks, closes immediately on deinit
final class SQLiteReader {
  private var db: OpaquePointer?

  init?(path: String) {
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    var handle: OpaquePointer?
    if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let h = handle {
      sqlite3_busy_timeout(h, 500)
      self.db = h
      return
    }
    if let h = handle { sqlite3_close_v2(h) }
    // Fallback for read-only directories where WAL shm cannot be created
    let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
    var h2: OpaquePointer?
    if sqlite3_open_v2("file:\(escaped)?mode=ro&immutable=1", &h2, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let h = h2 {
      sqlite3_busy_timeout(h, 500)
      self.db = h
      return
    }
    if let h = h2 { sqlite3_close_v2(h) }
    return nil
  }

  deinit { if let db { sqlite3_close_v2(db) } }

  /// Returns nil on transient SQLite error (e.g. SQLITE_BUSY), Bool otherwise
  func hasTableChecked(_ name: String) -> Bool? {
    guard let rows = queryChecked("SELECT 1 AS ok FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", bind: [name]) else { return nil }
    return !rows.isEmpty
  }

  func hasTable(_ name: String) -> Bool { hasTableChecked(name) ?? false }

  func columnsChecked(of table: String) -> Set<String>? {
    guard table.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return [] }
    guard let rows = queryChecked("PRAGMA table_info(\(table))") else { return nil }
    return Set(rows.compactMap { $0["name"] as? String })
  }

  func columns(of table: String) -> Set<String> {
    columnsChecked(of: table) ?? []
  }

  /// Returns nil if SQLite prepare or step fails (e.g. SQLITE_BUSY during WAL checkpoint), so callers keep the last known state
  func queryChecked(_ sql: String, bind: [Any] = []) -> [[String: Any]]? {
    guard let db else { return nil }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
    defer { sqlite3_finalize(s) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (i, val) in bind.enumerated() {
      let idx = Int32(i + 1)
      switch val {
      case let v as String: sqlite3_bind_text(s, idx, v, -1, transient)
      case let v as Int: sqlite3_bind_int64(s, idx, Int64(v))
      case let v as Int64: sqlite3_bind_int64(s, idx, v)
      case let v as Double: sqlite3_bind_double(s, idx, v)
      default: sqlite3_bind_null(s, idx)
      }
    }
    var rows: [[String: Any]] = []
    let cols = sqlite3_column_count(s)
    while true {
      let rc = sqlite3_step(s)
      if rc == SQLITE_DONE { return rows }
      guard rc == SQLITE_ROW else { return nil }
      var row: [String: Any] = [:]
      for c in 0..<cols {
        guard let namePtr = sqlite3_column_name(s, c) else { continue }
        let key = String(cString: namePtr)
        switch sqlite3_column_type(s, c) {
        case SQLITE_INTEGER: row[key] = sqlite3_column_int64(s, c)
        case SQLITE_FLOAT: row[key] = sqlite3_column_double(s, c)
        case SQLITE_TEXT:
          if let ptr = sqlite3_column_text(s, c) { row[key] = String(cString: ptr) }
        case SQLITE_BLOB:
          let len = Int(sqlite3_column_bytes(s, c))
          if len > 0, let ptr = sqlite3_column_blob(s, c) { row[key] = Data(bytes: ptr, count: len) }
        default: break
        }
      }
      rows.append(row)
    }
  }

  func query(_ sql: String, bind: [Any] = []) -> [[String: Any]] {
    queryChecked(sql, bind: bind) ?? []
  }
}

/// Shared file, timestamp, JSON, and tool formatting helpers for built-in harness adapters
enum HarnessSupport {
  private static let isoFrac: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
  }()
  private static let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
  }()
  private static let sqlDate: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
  }()
  private static let sqlDateFrac: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f
  }()
  private static let dateLock = NSLock()
  private static var projectCache: [String: String?] = [:]
  private static let projectLock = NSLock()

  static var untitled: String { tr("Untitled") }

  static func parseTimestamp(_ raw: Any?) -> Double? {
    if let n = raw as? Double { return normalizeEpoch(n) }
    if let n = raw as? Int64 { return normalizeEpoch(Double(n)) }
    if let n = raw as? Int { return normalizeEpoch(Double(n)) }
    if let n = raw as? NSNumber { return normalizeEpoch(n.doubleValue) }
    guard let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    if let n = Double(s) { return normalizeEpoch(n) }
    dateLock.lock(); defer { dateLock.unlock() }
    if let d = isoFrac.date(from: s) ?? isoPlain.date(from: s) ?? sqlDateFrac.date(from: s) ?? sqlDate.date(from: s) {
      return normalizeEpoch(d.timeIntervalSince1970)
    }
    // Handle Go/SQLite RFC3339 variants with space separator and microsecond/nanosecond precision (e.g. "2026-12-29 12:33:13.622152+00:00")
    if s.count >= 19, s[s.index(s.startIndex, offsetBy: 10)] == " " {
      var t = s
      let spaceIdx = t.index(t.startIndex, offsetBy: 10)
      t.replaceSubrange(spaceIdx...spaceIdx, with: "T")
      if let d = isoFrac.date(from: t) ?? isoPlain.date(from: t) {
        return normalizeEpoch(d.timeIntervalSince1970)
      }
      // Trim fractional seconds beyond 3 digits for ISO8601DateFormatter compatibility
      if let dot = t.firstIndex(of: ".") {
        let afterDot = t.index(after: dot)
        var endFrac = afterDot
        while endFrac < t.endIndex, t[endFrac].isNumber { endFrac = t.index(after: endFrac) }
        let digits = t[afterDot..<endFrac]
        let trimmed = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
        let norm = String(t[..<afterDot]) + trimmed + String(t[endFrac...])
        if let d = isoFrac.date(from: norm) { return normalizeEpoch(d.timeIntervalSince1970) }
      }
    }
    return nil
  }

  private static func normalizeEpoch(_ v: Double) -> Double? {
    guard v.isFinite else { return nil }
    let sec = v > 1_000_000_000_000 ? v / 1000.0 : v
    // Reject sentinel / zero-time dates like Go's 0001-01-01 00:00:00+00:00
    return sec > 946_684_800 ? sec : nil
  }

  static func number(_ raw: Any?) -> Double? {
    if let n = raw as? Double { return n }
    if let n = raw as? Int64 { return Double(n) }
    if let n = raw as? Int { return Double(n) }
    if let n = raw as? NSNumber { return n.doubleValue }
    return nil
  }

  static func string(_ raw: Any?) -> String? {
    if let s = raw as? String, !s.isEmpty { return s }
    if let d = raw as? Data { return String(data: d, encoding: .utf8) }
    return nil
  }

  static func jsonObject(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  static func jsonObject(_ text: String?) -> [String: Any]? {
    guard let text, let d = text.data(using: .utf8) else { return nil }
    return jsonObject(d)
  }

  static func jsonArray(_ text: String?) -> [[String: Any]]? {
    guard let text, let d = text.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]]
  }

  static func jsonFile(_ url: URL) -> Any? {
    guard let d = try? Data(contentsOf: url) else { return nil }
    return try? JSONSerialization.jsonObject(with: d)
  }

  static func tailLines(of url: URL, maxBytes: Int = 256 << 10) -> [Data] {
    guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
    defer { try? h.close() }
    let end = (try? h.seekToEnd()) ?? 0
    let from = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
    try? h.seek(toOffset: from)
    guard let data = try? h.readToEnd() else { return [] }
    var lines = data.split(separator: 10).map { Data($0) }
    if from > 0, !lines.isEmpty { lines.removeFirst() }
    return lines
  }

  static func headLines(of url: URL, maxBytes: Int = 64 << 10) -> [Data] {
    guard let h = try? FileHandle(forReadingFrom: url), let data = try? h.read(upToCount: maxBytes) else { return [] }
    try? h.close()
    return data.split(separator: 10).map { Data($0) }
  }

  static func list(_ dir: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
  }

  static func attr(_ url: URL) -> stat {
    var s = stat(); return stat(url.path, &s) == 0 ? s : stat()
  }

  static func modified(_ url: URL) -> Double {
    let t = attr(url).st_mtimespec; return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
  }

  static func created(_ url: URL) -> Double {
    let t = attr(url).st_birthtimespec; return Double(t.tv_sec)
  }

  static func fileSize(_ url: URL) -> Int {
    Int(attr(url).st_size)
  }

  /// Resolves a repository root name from a working directory, ignoring home and scratch folders
  static func project(from cwd: String?) -> String? {
    guard let raw = cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    projectLock.lock()
    if let hit = projectCache[raw] { projectLock.unlock(); return hit }
    projectLock.unlock()

    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser.path
    var out: String? = nil
    if raw != home && raw != "/" && !raw.contains("/scratch-workspaces/") {
      var u = URL(fileURLWithPath: raw).standardizedFileURL
      out = u.lastPathComponent
      while u.path.count > 1 {
        if fm.fileExists(atPath: u.appendingPathComponent(".git").path) { out = u.lastPathComponent; break }
        u.deleteLastPathComponent()
      }
    }
    projectLock.lock(); projectCache[raw] = .some(out); projectLock.unlock()
    return out
  }

  static func shorten(_ text: String?, max: Int = 60) -> String? {
    guard let raw = text else { return nil }
    let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !collapsed.isEmpty, !collapsed.hasPrefix("<") else { return nil }
    return collapsed.count > max ? String(collapsed.prefix(max - 1)) + "…" : collapsed
  }

  static func describeTool(_ rawName: String, input: [String: Any] = [:]) -> String {
    let name: String
    if rawName.hasPrefix("mcp__") {
      name = rawName.components(separatedBy: "__").dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ")
    } else if rawName.contains("__") {
      name = rawName.replacingOccurrences(of: "__", with: ": ")
    } else {
      name = rawName
    }
    for key in ["description", "title", "explanation"] {
      if let s = shorten(input[key] as? String, max: 48) { return "\(name): \(s)" }
    }
    for key in ["file_path", "filePath", "path", "target_file", "notebook_path"] {
      if let f = input[key] as? String, !f.isEmpty { return "\(name): \((f as NSString).lastPathComponent)" }
    }
    for key in ["command", "cmd", "query", "pattern", "search_term", "url"] {
      if let s = shorten(input[key] as? String, max: 48) { return "\(name): \(s)" }
    }
    return name
  }

  /// Finds a live process matching a given session id or working directory
  static func matchProcess(_ procs: [Processes.Entry], sessionId: String? = nil, cwd: String? = nil) -> Processes.Entry? {
    if let sid = sessionId, !sid.isEmpty, let hit = procs.first(where: { $0.args.contains(sid) }) { return hit }
    if let cwd, !cwd.isEmpty {
      let norm = URL(fileURLWithPath: cwd).standardizedFileURL.path
      if let hit = procs.first(where: { p in
        guard let pcwd = p.cwd else { return false }
        let pnorm = URL(fileURLWithPath: pcwd).standardizedFileURL.path
        return pnorm == norm || norm.hasPrefix(pnorm + "/") || pnorm.hasPrefix(norm + "/")
      }) { return hit }
    }
    return procs.count == 1 ? procs.first : nil
  }
}
