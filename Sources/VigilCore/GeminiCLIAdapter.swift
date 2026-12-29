import Foundation

/// Google Gemini CLI adapter.
/// Reads ~/.gemini/tmp/<project_hash>/chats/session-*.jsonl and session-*.json,
/// plus ~/.gemini/projects.json for project path mapping. Strictly read-only.
public final class GeminiCLIAdapter: PollingAdapter {
  private let home: URL
  private let liveProcs: () -> [Processes.Entry]

  public init(home: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    self.home = home ?? env["GEMINI_CLI_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["gemini"]) && !args.contains("antigravity")
      }
    }
    super.init(id: "gemini-cli", name: "Gemini CLI", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    let tmpDir = home.appendingPathComponent("tmp")
    guard FileManager.default.fileExists(atPath: tmpDir.path) else { return [] }

    let current = now(), edge = current - keep
    let projectMap = loadProjects()
    var sessionFiles: [(URL, String)] = []

    for projDir in HarnessSupport.list(tmpDir) {
      let chatsDir = projDir.appendingPathComponent("chats")
      guard FileManager.default.fileExists(atPath: chatsDir.path) else { continue }
      let hash = projDir.lastPathComponent
      for f in HarnessSupport.list(chatsDir) {
        let name = f.lastPathComponent
        guard name.hasPrefix("session-"), f.pathExtension == "jsonl" || f.pathExtension == "json" else { continue }
        if HarnessSupport.modified(f) >= edge - 60 {
          sessionFiles.append((f, hash))
        }
      }
    }

    guard !sessionFiles.isEmpty else { return [] }
    let procs = liveProcs()
    let hasLive = !procs.isEmpty
    var out: [Agent] = []

    for (file, hash) in sessionFiles {
      guard let parsed = file.pathExtension == "jsonl" ? parseJSONL(file) : parseJSON(file) else { continue }
      let lastTime = parsed.lastTime ?? HarnessSupport.modified(file)
      let cwd = parsed.cwd ?? projectMap[hash]
      let matched = HarnessSupport.matchProcess(procs, sessionId: parsed.id, cwd: cwd)

      var state = parsed.state
      var detail = parsed.detail
      if !hasLive && state != .done && state != .error {
        state = .done; detail = nil
      } else if hasLive && state != .done && state != .error && state != .asking && matched == nil && current - lastTime > 120 {
        state = .done; detail = nil
      }

      if (state == .done || state == .error) && lastTime < edge { continue }

      let alive = hasLive && (state != .done || (matched != nil && current - lastTime < 1800))
      out.append(Agent(
        id: parsed.id,
        name: parsed.title ?? HarnessSupport.untitled,
        state: state,
        detail: detail,
        project: HarnessSupport.project(from: cwd) ?? (projectMap[hash].map { ($0 as NSString).lastPathComponent }),
        startedAt: parsed.startedAt ?? HarnessSupport.created(file),
        endedAt: (state == .done || state == .error) ? lastTime : nil,
        alive: alive ? true : nil,
        open: matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["gemini", "--resume", parsed.id], cwd: cwd)
      ))
    }
    return out
  }

  private struct ParsedSession {
    var id: String
    var title: String?
    var cwd: String?
    var startedAt: Double?
    var lastTime: Double?
    var state: AgentState
    var detail: String?
  }

  private func loadProjects() -> [String: String] {
    var map: [String: String] = [:]
    let f = home.appendingPathComponent("projects.json")
    guard let obj = HarnessSupport.jsonFile(f) as? [String: Any] else { return map }
    // Handles both { "projects": { "/path": "slug-or-hash" } } and flat { "hash": "/path" }
    let table = (obj["projects"] as? [String: Any]) ?? obj
    for (k, v) in table {
      if let s = v as? String {
        if k.hasPrefix("/") { map[s] = k }
        else if s.hasPrefix("/") { map[k] = s }
      } else if let d = v as? [String: Any], let p = d["path"] as? String ?? d["root"] as? String {
        map[k] = p
      }
    }
    return map
  }

  private func parseJSONL(_ file: URL) -> ParsedSession? {
    let head = HarnessSupport.headLines(of: file, maxBytes: 32 << 10)
    let tail = HarnessSupport.tailLines(of: file, maxBytes: 256 << 10)
    var id = file.deletingPathExtension().lastPathComponent
    var title: String?
    var cwd: String?
    var startedAt: Double?

    for line in head {
      guard let row = HarnessSupport.jsonObject(line) else { continue }
      let type = row["type"] as? String ?? ""
      if type == "session_metadata" {
        if let s = row["id"] as? String ?? row["sessionId"] as? String, !s.isEmpty { id = s }
        if let t = HarnessSupport.shorten(row["title"] as? String) { title = t }
        cwd = (row["cwd"] as? String) ?? (row["projectRoot"] as? String)
        startedAt = HarnessSupport.parseTimestamp(row["timestamp"] ?? row["startTime"])
      } else if title == nil && isUserRow(row) {
        title = extractText(row)
      }
      if startedAt != nil && title != nil { break }
    }

    var messages: [[String: Any]] = []
    for line in tail {
      guard let row = HarnessSupport.jsonObject(line) else { continue }
      let type = row["type"] as? String ?? ""
      if type == "session_metadata" { continue }
      if type == "$rewindTo", let target = row["targetMessageId"] as? String,
         let idx = messages.firstIndex(where: { ($0["id"] as? String) == target }) {
        messages = Array(messages.prefix(idx + 1))
        continue
      }
      messages.append(row)
    }

    let eval = evaluateMessages(messages)
    if title == nil { title = messages.first(where: isUserRow).flatMap(extractText) }
    return ParsedSession(id: id, title: title, cwd: cwd, startedAt: startedAt, lastTime: eval.lastTime, state: eval.state, detail: eval.detail)
  }

  private func parseJSON(_ file: URL) -> ParsedSession? {
    guard let obj = HarnessSupport.jsonFile(file) as? [String: Any] else { return nil }
    let id = (obj["sessionId"] as? String) ?? (obj["id"] as? String) ?? file.deletingPathExtension().lastPathComponent
    let startedAt = HarnessSupport.parseTimestamp(obj["startTime"] ?? obj["createdAt"])
    let cwd = (obj["cwd"] as? String) ?? (obj["projectRoot"] as? String)
    let messages = obj["messages"] as? [[String: Any]] ?? []
    let title = HarnessSupport.shorten(obj["summary"] as? String ?? obj["title"] as? String) ?? messages.first(where: isUserRow).flatMap(extractText)
    let eval = evaluateMessages(messages)
    let lastTime = eval.lastTime ?? HarnessSupport.parseTimestamp(obj["lastUpdated"])
    return ParsedSession(id: id, title: title, cwd: cwd, startedAt: startedAt, lastTime: lastTime, state: eval.state, detail: eval.detail)
  }

  private func evaluateMessages(_ messages: [[String: Any]]) -> (state: AgentState, detail: String?, lastTime: Double?) {
    var lastTime: Double?
    for m in messages.reversed() {
      if let ts = HarnessSupport.parseTimestamp(m["timestamp"]) { lastTime = ts; break }
    }
    guard let last = messages.last else { return (.done, nil, lastTime) }

    let role = (last["role"] as? String ?? last["type"] as? String ?? "").lowercased()
    if role == "error" {
      return (.error, extractText(last), lastTime)
    }
    if role == "user" {
      return (.thinking, nil, lastTime)
    }

    if let calls = last["toolCalls"] as? [[String: Any]], !calls.isEmpty {
      for call in calls.reversed() {
        let status = (call["status"] as? String ?? "").lowercased()
        let name = (call["displayName"] as? String) ?? (call["name"] as? String) ?? "tool"
        let args = (call["args"] as? [String: Any]) ?? (call["input"] as? [String: Any]) ?? [:]
        if status == "awaiting_approval" || status == "confirming" {
          return (.asking, HarnessSupport.describeTool(name, input: args), lastTime)
        }
        if status == "executing" || status == "scheduled" || status == "validating" || (status.isEmpty && call["result"] == nil && call["output"] == nil) {
          let isSub = name.lowercased().contains("subagent") || name.lowercased().contains("delegate")
          return (isSub ? .waiting : .working, HarnessSupport.describeTool(name, input: args), lastTime)
        }
        if status == "error" && extractText(last) == nil {
          return (.error, HarnessSupport.describeTool(name, input: args), lastTime)
        }
      }
    }

    return (.done, nil, lastTime)
  }

  private func isUserRow(_ row: [String: Any]) -> Bool {
    let r = (row["role"] as? String ?? row["type"] as? String ?? "").lowercased()
    return r == "user"
  }

  private func extractText(_ row: [String: Any]) -> String? {
    if let s = HarnessSupport.shorten(row["content"] as? String) { return s }
    if let parts = (row["parts"] as? [[String: Any]]) ?? (row["content"] as? [[String: Any]]) {
      for p in parts {
        if let s = HarnessSupport.shorten(p["text"] as? String) { return s }
      }
    }
    return nil
  }
}
