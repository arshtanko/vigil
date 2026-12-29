import Foundation

/// OpenAI Codex CLI and Desktop adapter.
/// Reads ~/.codex/state_*.sqlite (threads + thread_spawn_edges), ~/.codex/session_index.jsonl,
/// and ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl. Strictly read-only.
public final class CodexAdapter: PollingAdapter {
  private let home: URL
  private let liveProcs: () -> [Processes.Entry]
  private var tailCache: [String: (Double, Int, RolloutTail)] = [:]
  private var headCache: [String: RolloutHead] = [:]
  private var lastGood: [Agent] = []

  public init(home: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let user = FileManager.default.homeDirectoryForCurrentUser
    self.home = home ?? ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? user.appendingPathComponent(".codex")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["codex"]) || args.contains("/Codex.app/") || args.contains("codex app-server")
      }
    }
    super.init(id: "codex", name: "Codex", keep: keep, now: now)
  }

  private struct ThreadMeta {
    var id: String
    var rolloutPath: String?
    var createdAt: Double?
    var updatedAt: Double?
    var cwd: String?
    var title: String?
    var archived: Bool = false
    var parentId: String?
    var forkId: String?
  }

  private struct RolloutHead {
    var id: String?
    var cwd: String?
    var startedAt: Double?
    var parentId: String?
    var forkId: String?
    var firstPrompt: String?
  }

  private struct RolloutTail: Equatable {
    var state: AgentState = .done
    var detail: String?
    var lastTime: Double?
    var cwd: String?
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: home.path) else { lastGood = []; return [] }

    let current = now()
    let edge = current - keep
    var threads: [String: ThreadMeta] = [:]

    // 1. SQLite state database (threads + subagent spawn edges)
    if let dbURL = latestStateDB() {
      guard let db = SQLiteReader(path: dbURL.path), let hasThreads = db.hasTableChecked("threads") else { return nil }
      if hasThreads {
        guard let cols = db.columnsChecked(of: "threads") else { return nil }
        let selectCols = ["id", "rollout_path", "created_at", "updated_at", "created_at_ms", "updated_at_ms", "cwd", "title", "name", "first_user_message", "archived", "attached_thread_parent_id"]
          .filter { cols.contains($0) }
        if !selectCols.isEmpty {
          let timeCol = cols.contains("updated_at_ms") ? "COALESCE(updated_at_ms / 1000.0, updated_at)" : "updated_at"
          let sql = "SELECT \(selectCols.joined(separator: ", ")) FROM threads WHERE \(timeCol) >= ? ORDER BY \(timeCol) DESC LIMIT 400"
          guard let rows = db.queryChecked(sql, bind: [edge - 60]) else { return nil }
          for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty else { continue }
            let archived = (HarnessSupport.number(row["archived"]) ?? 0) != 0
            let title = nonEmpty(row["name"] as? String) ?? nonEmpty(row["title"] as? String) ?? HarnessSupport.shorten(row["first_user_message"] as? String)
            let created = HarnessSupport.parseTimestamp(row["created_at_ms"]) ?? HarnessSupport.parseTimestamp(row["created_at"])
            let updated = HarnessSupport.parseTimestamp(row["updated_at_ms"]) ?? HarnessSupport.parseTimestamp(row["updated_at"])
            threads[id] = ThreadMeta(
              id: id,
              rolloutPath: nonEmpty(row["rollout_path"] as? String),
              createdAt: created,
              updatedAt: updated,
              cwd: nonEmpty(row["cwd"] as? String),
              title: title,
              archived: archived,
              parentId: nonEmpty(row["attached_thread_parent_id"] as? String),
              forkId: nil
            )
          }
        }
      }
      guard let hasEdges = db.hasTableChecked("thread_spawn_edges") else { return nil }
      if hasEdges {
        guard let edgeRows = db.queryChecked("SELECT parent_thread_id, child_thread_id FROM thread_spawn_edges") else { return nil }
        for row in edgeRows {
          guard let p = row["parent_thread_id"] as? String, let c = row["child_thread_id"] as? String else { continue }
          if threads[c] != nil && threads[c]?.parentId == nil { threads[c]?.parentId = p }
        }
      }
    }

    // 2. Session index fallback / titles
    let indexNames = readSessionIndex()

    // 3. Recent rollout JSONL files (covers sessions not yet indexed or older versions without SQLite)
    for file in recentRolloutFiles(edge: edge) {
      let head = cachedHead(file)
      let sid = head.id ?? extractSessionID(from: file)
      guard !sid.isEmpty else { continue }
      if var existing = threads[sid] {
        if existing.rolloutPath == nil { existing.rolloutPath = file.path }
        if existing.parentId == nil { existing.parentId = head.parentId }
        if existing.forkId == nil { existing.forkId = head.forkId }
        if existing.cwd == nil { existing.cwd = head.cwd }
        if existing.title == nil { existing.title = indexNames[sid] ?? head.firstPrompt }
        threads[sid] = existing
      } else {
        threads[sid] = ThreadMeta(
          id: sid,
          rolloutPath: file.path,
          createdAt: head.startedAt ?? HarnessSupport.created(file),
          updatedAt: HarnessSupport.modified(file),
          cwd: head.cwd,
          title: indexNames[sid] ?? head.firstPrompt,
          archived: false,
          parentId: head.parentId,
          forkId: head.forkId
        )
      }
    }

    guard !threads.isEmpty else { lastGood = []; return [] }
    let procs = liveProcs()
    let hasLiveCodex = !procs.isEmpty
    var out: [Agent] = []

    for meta in threads.values {
      if meta.archived { continue }
      let rolloutURL = meta.rolloutPath.map { URL(fileURLWithPath: $0) }
      let fileExists = rolloutURL.map { fm.fileExists(atPath: $0.path) } ?? false
      let head = fileExists ? cachedHead(rolloutURL!) : RolloutHead()
      let tail = fileExists ? cachedTail(rolloutURL!) : RolloutTail(state: .done, detail: nil, lastTime: meta.updatedAt, cwd: meta.cwd)

      let lastEvent = tail.lastTime ?? meta.updatedAt ?? meta.createdAt ?? current
      let cwd = tail.cwd ?? meta.cwd ?? head.cwd
      let parentId = meta.parentId ?? head.parentId
      let forkId = parentId == nil ? (meta.forkId ?? head.forkId) : nil
      let matchedProc = HarnessSupport.matchProcess(procs, sessionId: meta.id, cwd: cwd)

      var state = tail.state
      var detail = tail.detail
      var alive = false

      if hasLiveCodex {
        let recent = current - lastEvent < 120
        if state != .done && state != .error {
          // Active state in rollout: keep only if Codex is actually alive and file is reasonably fresh (or explicitly asking)
          if matchedProc != nil || recent || state == .asking {
            alive = true
          } else {
            state = .done; detail = nil
          }
        } else if matchedProc != nil && current - lastEvent < 1800 {
          alive = true
        }
      } else {
        if state != .done && state != .error {
          state = .done; detail = nil
        }
      }

      if (state == .done || state == .error) && lastEvent < edge { continue }

      let name = meta.title ?? indexNames[meta.id] ?? head.firstPrompt ?? HarnessSupport.untitled
      let started = meta.createdAt ?? head.startedAt ?? lastEvent
      let ended: Double? = (state == .done || state == .error) ? lastEvent : nil
      let open: OpenTarget?
      if parentId != nil {
        open = nil
      } else if let p = matchedProc, !p.args.contains("/Codex.app/"), !p.args.contains("app-server") {
        open = OpenTarget(pid: p.pid)
      } else {
        open = OpenTarget(run: ["codex", "resume", meta.id], cwd: cwd)
      }

      out.append(Agent(
        id: meta.id,
        parent: parentId,
        fork: forkId,
        name: name,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: cwd) : nil,
        startedAt: started,
        endedAt: ended,
        alive: alive ? true : nil,
        open: open
      ))
    }

    // If a parent is idle/done while any subagent child is still active, mark parent as waiting
    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting
      out[i].endedAt = nil
    }
    lastGood = out
    return out
  }

  private func latestStateDB() -> URL? {
    let candidates = HarnessSupport.list(home).filter { $0.lastPathComponent.hasPrefix("state_") && $0.pathExtension == "sqlite" }
    return candidates.sorted { versionNum($0) > versionNum($1) }.first
  }

  private func versionNum(_ u: URL) -> Int {
    let stem = u.deletingPathExtension().lastPathComponent
    return Int(stem.replacingOccurrences(of: "state_", with: "")) ?? 0
  }

  private func readSessionIndex() -> [String: String] {
    let f = home.appendingPathComponent("session_index.jsonl")
    var out: [String: String] = [:]
    for line in HarnessSupport.tailLines(of: f, maxBytes: 128 << 10) {
      guard let obj = HarnessSupport.jsonObject(line), let id = obj["id"] as? String, let name = nonEmpty(obj["thread_name"] as? String) else { continue }
      out[id] = name
    }
    return out
  }

  private func recentRolloutFiles(edge: Double) -> [URL] {
    let base = home.appendingPathComponent("sessions")
    guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
    var files: [(URL, Double)] = []
    for case let u as URL in walk where u.pathExtension == "jsonl" {
      let m = HarnessSupport.modified(u)
      if m >= edge - 60 { files.append((u, m)) }
    }
    return files.sorted { $0.1 > $1.1 }.prefix(200).map(\.0)
  }

  private func extractSessionID(from url: URL) -> String {
    let name = url.deletingPathExtension().lastPathComponent
    // rollout-2026-12-23T21-34-12-<uuid>
    if let r = name.range(of: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: [.regularExpression, .caseInsensitive]) {
      return String(name[r])
    }
    return name
  }

  private func cachedHead(_ url: URL) -> RolloutHead {
    if let c = headCache[url.path] { return c }
    var head = RolloutHead()
    for line in HarnessSupport.headLines(of: url, maxBytes: 128 << 10) {
      guard let row = HarnessSupport.jsonObject(line), let type = row["type"] as? String else { continue }
      if type == "session_meta", let p = row["payload"] as? [String: Any] {
        head.id = nonEmpty(p["id"] as? String) ?? nonEmpty(p["session_id"] as? String)
        head.cwd = nonEmpty(p["cwd"] as? String)
        head.startedAt = HarnessSupport.parseTimestamp(p["timestamp"]) ?? HarnessSupport.parseTimestamp(row["timestamp"])
        head.forkId = nonEmpty(p["forked_from_id"] as? String)
        if let src = p["source"] as? [String: Any], let sub = src["subagent"] as? [String: Any] {
          if let spawn = sub["thread_spawn"] as? [String: Any] {
            head.parentId = nonEmpty(spawn["parent_thread_id"] as? String)
          } else {
            head.parentId = nonEmpty(sub["parent_thread_id"] as? String)
          }
        }
      } else if head.firstPrompt == nil {
        if type == "event_msg", let p = row["payload"] as? [String: Any], p["type"] as? String == "user_message" {
          head.firstPrompt = HarnessSupport.shorten(p["message"] as? String)
        } else if type == "response_item", let p = row["payload"] as? [String: Any], p["type"] as? String == "message", p["role"] as? String == "user" {
          if let content = p["content"] as? [[String: Any]] {
            for item in content {
              if let t = HarnessSupport.shorten(item["text"] as? String) { head.firstPrompt = t; break }
            }
          }
        }
      }
      if head.id != nil && head.firstPrompt != nil { break }
    }
    headCache[url.path] = head
    return head
  }

  private func cachedTail(_ url: URL) -> RolloutTail {
    let m = HarnessSupport.modified(url), s = HarnessSupport.fileSize(url)
    if let c = tailCache[url.path], c.0 == m, c.1 == s { return c.2 }
    let t = parseTail(url)
    tailCache[url.path] = (m, s, t)
    return t
  }

  private func parseTail(_ url: URL) -> RolloutTail {
    let lines = HarnessSupport.tailLines(of: url, maxBytes: 256 << 10)
    var tail = RolloutTail()
    var pendingTools: [(id: String, name: String, input: [String: Any])] = []
    var pendingAsk: String?
    var inTurn = false
    var sawAssistantFinal = false
    var failed = false

    for line in lines {
      guard let row = HarnessSupport.jsonObject(line), let type = row["type"] as? String else { continue }
      let ts = HarnessSupport.parseTimestamp(row["timestamp"])
      let payload = row["payload"] as? [String: Any] ?? [:]

      switch type {
      case "turn_context":
        if let c = nonEmpty(payload["cwd"] as? String) { tail.cwd = c }

      case "event_msg":
        let kind = payload["type"] as? String ?? ""
        if let ts, kind != "token_count" { tail.lastTime = ts }
        switch kind {
        case "task_started", "turn_started":
          inTurn = true; failed = false; sawAssistantFinal = false; pendingAsk = nil; pendingTools.removeAll()
        case "user_message":
          inTurn = true; failed = false; sawAssistantFinal = false; pendingAsk = nil; pendingTools.removeAll()
        case "task_complete", "turn_complete":
          inTurn = false; sawAssistantFinal = true; pendingAsk = nil; pendingTools.removeAll()
          if let doneAt = HarnessSupport.parseTimestamp(payload["completed_at"]) { tail.lastTime = doneAt }
        case "turn_aborted":
          inTurn = false; pendingAsk = nil; pendingTools.removeAll()
          let reason = (payload["reason"] as? String ?? "").lowercased()
          failed = reason.contains("error") || reason.contains("fail")
        case "error", "stream_error":
          inTurn = false; failed = true; pendingAsk = nil
          tail.detail = HarnessSupport.shorten(payload["message"] as? String)
        case "exec_approval_request", "apply_patch_approval_request", "request_user_input", "elicitation_request":
          inTurn = true
          if let cmd = payload["command"] as? [String], !cmd.isEmpty {
            pendingAsk = "Exec: " + (HarnessSupport.shorten(cmd.joined(separator: " "), max: 48) ?? "")
          } else if let q = HarnessSupport.shorten(payload["question"] as? String ?? payload["prompt"] as? String ?? payload["message"] as? String, max: 48) {
            pendingAsk = q
          } else {
            pendingAsk = kind == "apply_patch_approval_request" ? "Apply patch" : "Approval"
          }
        case "agent_reasoning":
          inTurn = true; pendingAsk = nil
        case "agent_message":
          // Legacy Codex CLI (without task_complete) ends a turn with agent_message
          sawAssistantFinal = true; pendingAsk = nil
        case "item_completed":
          if let item = payload["item"] as? [String: Any], item["type"] as? String == "AgentMessage" {
            sawAssistantFinal = true; pendingAsk = nil
          }
        default: break
        }

      case "response_item":
        let kind = payload["type"] as? String ?? ""
        if let ts { tail.lastTime = ts }
        switch kind {
        case "function_call", "custom_tool_call", "local_shell_call":
          inTurn = true; sawAssistantFinal = false; pendingAsk = nil
          let cid = payload["call_id"] as? String ?? payload["id"] as? String ?? UUID().uuidString
          let name = payload["name"] as? String ?? (kind == "local_shell_call" ? "shell" : "tool")
          let args = HarnessSupport.jsonObject(payload["arguments"] as? String) ?? (payload["arguments"] as? [String: Any]) ?? (payload["action"] as? [String: Any]) ?? [:]
          pendingTools.append((cid, name, args))
        case "function_call_output", "custom_tool_call_output":
          let cid = payload["call_id"] as? String ?? ""
          pendingTools.removeAll { $0.id == cid }
          pendingAsk = nil
        case "message":
          let role = payload["role"] as? String ?? ""
          if role == "user" {
            inTurn = true; failed = false; sawAssistantFinal = false; pendingAsk = nil; pendingTools.removeAll()
          } else if role == "assistant" {
            if pendingTools.isEmpty { sawAssistantFinal = true }
          }
        default: break
        }

      default: break
      }
    }

    if let ask = pendingAsk {
      tail.state = .asking
      tail.detail = ask
    } else if failed {
      tail.state = .error
    } else if let lastTool = pendingTools.last {
      let agentTools: Set<String> = ["spawn_agent", "wait", "wait_agent", "agent", "subagent"]
      tail.state = pendingTools.allSatisfy { agentTools.contains($0.name.lowercased()) } ? .waiting : .working
      tail.detail = HarnessSupport.describeTool(lastTool.name, input: lastTool.input)
    } else if inTurn && !sawAssistantFinal {
      tail.state = .thinking
    } else {
      tail.state = .done
    }
    return tail
  }

  private func nonEmpty(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}
