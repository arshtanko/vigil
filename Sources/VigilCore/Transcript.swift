import Foundation

/// End of the Claude Code log: what the agent is doing right now. Files run to a hundred megabytes, so we read only the tail.
struct Tail: Equatable {
  var state: AgentState = .thinking
  var detail: String?
  var failed = false
  var title: String?
  var entrypoint: String?
  var cwd: String?
  /// The last message. The file date won't do: the Claude app updates it when a chat is merely opened
  var last: Double?

  static func read(_ url: URL) -> Tail {
    var t = Tail()
    for size in [256 << 10, 4 << 20] {
      guard let (lines, whole) = lastLines(url, size) else { return t }
      if t.parse(lines) || whole { break }
    }
    return t
  }

  private static func lastLines(_ url: URL, _ size: Int) -> ([Data], Bool)? {
    guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? f.close() }
    let end = (try? f.seekToEnd()) ?? 0, from = end > UInt64(size) ? end - UInt64(size) : 0
    try? f.seek(toOffset: from)
    guard let data = try? f.readToEnd() else { return ([], true) }
    var lines = data.split(separator: 10).map { Data($0) }
    if from > 0, !lines.isEmpty { lines.removeFirst() }
    return (lines, from == 0)
  }

  private static let turns = ["\"type\":\"assistant\"", "\"type\":\"user\""].map { Data($0.utf8) }, titles = ["\"type\":\"custom-title\"", "\"type\":\"agent-name\""].map { Data($0.utf8) }, entry = Data("\"entrypoint\":\"".utf8)

  /// We go from the end. true if we found what the agent is busy with
  mutating func parse(_ lines: [Data]) -> Bool {
    var answered = Set<String>(), message: String?, pending: [(String, [String: Any])] = [], known = false
    for line in lines.reversed() {
      if known, title != nil { break }
      let has = { (m: [Data]) in m.contains { line.range(of: $0) != nil } }
      guard !known && has(Self.turns) || title == nil && has(Self.titles) || entrypoint == nil && has([Self.entry]), let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = row["type"] as? String else { continue }
      if title == nil { title = (row["customTitle"] ?? row["agentName"]) as? String }
      entrypoint = entrypoint ?? row["entrypoint"] as? String
      cwd = cwd ?? row["cwd"] as? String
      if last == nil, type == "user" || type == "assistant" { last = (row["timestamp"] as? String).flatMap(Self.date) }
      guard !known, let m = row["message"] as? [String: Any] else { continue }
      let blocks = m["content"] as? [[String: Any]] ?? []
      if type == "user" {
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        for r in results { if let id = r["tool_use_id"] as? String { answered.insert(id) } }
        if message != nil || results.isEmpty { if row["isMeta"] as? Bool != true { known = true } }
      } else if type == "assistant" {
        let id = m["id"] as? String ?? ""
        if message == nil { message = id; failed = row["isApiErrorMessage"] as? Bool ?? false } else if message != id { known = true; continue }
        // One reply with several tools is written as several lines with a shared id
        for b in blocks where b["type"] as? String == "tool_use" {
          if let u = b["id"] as? String, !answered.contains(u), let name = b["name"] as? String { pending.append((name, b["input"] as? [String: Any] ?? [:])) }
        }
      }
    }
    let ask = pending.first { ["AskUserQuestion", "ExitPlanMode"].contains($0.0) }
    if ask != nil { state = .asking } else if let p = pending.last { state = pending.allSatisfy { Self.agents.contains($0.0) } ? .waiting : .working; detail = Self.describe(p.0, p.1) } else { state = .thinking }
    return known || message != nil
  }

  private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
  static func date(_ s: String) -> Double? { iso.date(from: s)?.timeIntervalSince1970 }

  /// Which background command has not finished yet: the last one whose completion Claude Code hasn't reported
  static func awaited(_ url: URL) -> String? {
    guard let (lines, _) = lastLines(url, 1 << 20) else { return nil }
    let launch = Data("\"run_in_background\":true".utf8), news = Data("<tool-use-id>".utf8); var over = Set<String>()
    for line in lines.reversed() {
      if line.range(of: news) != nil { for p in String(decoding: line, as: UTF8.self).components(separatedBy: "<tool-use-id>").dropFirst() { over.insert(String(p.prefix { $0 != "<" })) } }
      guard line.range(of: launch) != nil, let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], row["type"] as? String == "assistant", let blocks = (row["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
      for b in blocks where b["type"] as? String == "tool_use" { if let id = b["id"] as? String, !over.contains(id), let name = b["name"] as? String, !agents.contains(name), let i = b["input"] as? [String: Any], i["run_in_background"] as? Bool == true { return describe(name, i) } }
    }
    return nil
  }

  private static let agents: Set<String> = ["Agent", "Task"]

  static func describe(_ tool: String, _ input: [String: Any]) -> String {
    let name = tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ") : tool
    if let d = input["description"] as? String { return "\(name): \(d)" }
    if let f = (input["file_path"] ?? input["notebook_path"]) as? String { return "\(name): \((f as NSString).lastPathComponent)" }
    if let q = (input["query"] ?? input["pattern"]) as? String { return "\(name): \(q)" }
    return name
  }
}
