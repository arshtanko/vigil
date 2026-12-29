import Foundation

/// Pi Coding Agent (@mariozechner/pi-coding-agent) adapter.
/// Reads ~/.pi/agent/sessions/<encoded-cwd>/<timestamp>_<uuid>.jsonl (tree-structured JSONL).
/// Supports parentSession fork links, toolCall/toolResult tracking, and live process detection. Strictly read-only.
public final class PiAdapter: PollingAdapter {
  private let sessionsDir: URL
  private let liveProcs: () -> [Processes.Entry]
  private var headerCache: [String: Header] = [:]

  public init(sessionsDir: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    if let custom = sessionsDir {
      self.sessionsDir = custom
    } else if let sdir = env["PI_CODING_AGENT_SESSION_DIR"], !sdir.isEmpty {
      self.sessionsDir = URL(fileURLWithPath: sdir)
    } else if let adir = env["PI_CODING_AGENT_DIR"], !adir.isEmpty {
      self.sessionsDir = URL(fileURLWithPath: adir).appendingPathComponent("sessions")
    } else {
      self.sessionsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".pi/agent/sessions")
    }
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["pi", "pi-coding-agent"])
      }
    }
    super.init(id: "pi", name: "Pi", keep: keep, now: now)
  }

  private struct Header {
    var id: String
    var cwd: String?
    var startedAt: Double?
    var parentSessionPath: String?
    var firstPrompt: String?
  }

  public override func scan() -> [Agent] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: sessionsDir.path) else { return [] }

    let current = now(), edge = current - keep
    var files: [URL] = []
    if let walk = fm.enumerator(at: sessionsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
      for case let u as URL in walk where u.pathExtension == "jsonl" {
        if HarnessSupport.modified(u) >= edge - 60 { files.append(u) }
      }
    }
    guard !files.isEmpty else { return [] }

    let procs = liveProcs(), hasLive = !procs.isEmpty
    // Build path -> session id map so parentSession fork links resolve cleanly
    var pathToId: [String: String] = [:]
    var headers: [(URL, Header)] = []
    for f in files {
      let h = readHeader(f)
      pathToId[f.standardizedFileURL.path] = h.id
      headers.append((f, h))
    }

    var out: [Agent] = []
    for (file, head) in headers {
      let eval = evaluateTail(file)
      let lastTime = eval.lastTime ?? head.startedAt ?? HarnessSupport.modified(file)
      let matched = HarnessSupport.matchProcess(procs, sessionId: head.id, cwd: head.cwd)

      var state = eval.state
      var detail = eval.detail
      if !hasLive && state != .done && state != .error {
        state = .done; detail = nil
      } else if hasLive && state != .done && state != .error && matched == nil && current - lastTime > 120 {
        state = .done; detail = nil
      }

      if (state == .done || state == .error) && lastTime < edge { continue }

      var forkId: String? = nil
      if let parentPath = head.parentSessionPath {
        let norm = URL(fileURLWithPath: parentPath).standardizedFileURL.path
        if let hit = pathToId[norm] {
          forkId = hit
        } else if fm.fileExists(atPath: norm) {
          forkId = readHeader(URL(fileURLWithPath: norm)).id
        }
      }

      let name = eval.customName ?? head.firstPrompt ?? HarnessSupport.untitled
      let alive = hasLive && (state != .done || (matched != nil && current - lastTime < 1800))
      out.append(Agent(
        id: head.id,
        fork: forkId,
        name: name,
        state: state,
        detail: detail,
        project: HarnessSupport.project(from: head.cwd),
        startedAt: head.startedAt ?? HarnessSupport.created(file),
        endedAt: (state == .done || state == .error) ? lastTime : nil,
        alive: alive ? true : nil,
        open: matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["pi", "--session", file.path], cwd: head.cwd)
      ))
    }
    return out
  }

  private func readHeader(_ file: URL) -> Header {
    if let c = headerCache[file.path] { return c }
    var id = file.deletingPathExtension().lastPathComponent
    var cwd: String?, started: Double?, parentPath: String?, prompt: String?

    for line in HarnessSupport.headLines(of: file, maxBytes: 32 << 10) {
      guard let row = HarnessSupport.jsonObject(line), let type = row["type"] as? String else { continue }
      if type == "session" {
        if let s = row["id"] as? String, !s.isEmpty { id = s }
        cwd = row["cwd"] as? String
        started = HarnessSupport.parseTimestamp(row["timestamp"])
        parentPath = row["parentSession"] as? String
      } else if type == "message", prompt == nil,
                let msg = row["message"] as? [String: Any], (msg["role"] as? String) == "user" {
        prompt = extractMessageText(msg)
      }
      if started != nil && prompt != nil { break }
    }
    let h = Header(id: id, cwd: cwd, startedAt: started, parentSessionPath: parentPath, firstPrompt: prompt)
    headerCache[file.path] = h
    return h
  }

  private func evaluateTail(_ file: URL) -> (state: AgentState, detail: String?, lastTime: Double?, customName: String?) {
    let lines = HarnessSupport.tailLines(of: file, maxBytes: 256 << 10)
    var entries: [[String: Any]] = []
    var byId: [String: [String: Any]] = [:]
    var customName: String? = nil

    for line in lines {
      guard let row = HarnessSupport.jsonObject(line) else { continue }
      let type = row["type"] as? String ?? ""
      if type == "session_info", let n = HarnessSupport.shorten(row["name"] as? String) {
        customName = n
      }
      if type == "message" {
        entries.append(row)
        if let id = row["id"] as? String { byId[id] = row }
      }
    }

    guard let leaf = entries.last else { return (.done, nil, nil, customName) }

    // Walk back along parentId chain on the active branch (up to 24 nodes)
    var branch: [[String: Any]] = []
    var cur: [String: Any]? = leaf
    var seen = Set<String>()
    while let node = cur, branch.count < 24 {
      branch.append(node)
      if let id = node["id"] as? String { seen.insert(id) }
      if let pid = node["parentId"] as? String, !seen.contains(pid), let next = byId[pid] {
        cur = next
      } else {
        break
      }
    }
    branch.reverse()

    let lastTime = branch.reversed().compactMap { HarnessSupport.parseTimestamp($0["timestamp"]) }.first
    var pendingCalls: [(id: String, name: String, args: [String: Any])] = []
    var lastRole = ""
    var lastStopReason = ""

    for node in branch {
      guard let msg = node["message"] as? [String: Any] else { continue }
      let role = (msg["role"] as? String ?? "").lowercased()
      lastRole = role
      if role == "user" {
        pendingCalls.removeAll()
        lastStopReason = ""
      } else if role == "assistant" {
        lastStopReason = (msg["stopReason"] as? String ?? "").lowercased()
        if let content = msg["content"] as? [[String: Any]] {
          for b in content where (b["type"] as? String) == "toolCall" {
            let cid = b["id"] as? String ?? UUID().uuidString
            let name = b["name"] as? String ?? "tool"
            let args = b["arguments"] as? [String: Any] ?? [:]
            pendingCalls.append((cid, name, args))
          }
        }
      } else if role == "toolresult" {
        if let cid = msg["toolCallId"] as? String {
          pendingCalls.removeAll { $0.id == cid }
        } else {
          pendingCalls.removeAll()
        }
      }
    }

    if lastStopReason == "error" {
      return (.error, nil, lastTime, customName)
    }
    if let call = pendingCalls.last {
      let lower = call.name.lowercased()
      if lower == "ask_user" || lower == "question" || lower == "confirm" {
        return (.asking, HarnessSupport.describeTool(call.name, input: call.args), lastTime, customName)
      }
      if lower.contains("subagent") || lower == "task" {
        return (.waiting, HarnessSupport.describeTool(call.name, input: call.args), lastTime, customName)
      }
      return (.working, HarnessSupport.describeTool(call.name, input: call.args), lastTime, customName)
    }
    if lastRole == "user" || lastRole == "toolresult" {
      return (.thinking, nil, lastTime, customName)
    }
    return (.done, nil, lastTime, customName)
  }

  private func extractMessageText(_ msg: [String: Any]) -> String? {
    if let s = HarnessSupport.shorten(msg["content"] as? String) { return s }
    if let arr = msg["content"] as? [[String: Any]] {
      for b in arr {
        if let s = HarnessSupport.shorten(b["text"] as? String) { return s }
      }
    }
    return nil
  }
}
