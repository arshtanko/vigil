import Foundation

/// Block Goose CLI and Desktop adapter.
/// Reads ~/.local/share/goose/sessions/sessions.db (SQLite: sessions + messages)
/// and falls back to legacy ~/.local/share/goose/sessions/*.jsonl. Strictly read-only.
public final class GooseAdapter: PollingAdapter {
  private let sessionsDir: URL
  private let liveProcs: () -> [Processes.Entry]
  private var lastGood: [Agent] = []

  public init(sessionsDir: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    let dataHome = env["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
    self.sessionsDir = sessionsDir ?? dataHome.appendingPathComponent("goose/sessions")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["goose"]) || args.contains("/Goose.app/") || args.contains("goosed")
      }
    }
    super.init(id: "goose", name: "Goose", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: sessionsDir.path) else { lastGood = []; return [] }

    let dbURL = sessionsDir.appendingPathComponent("sessions.db")
    if fm.fileExists(atPath: dbURL.path) {
      guard let db = SQLiteReader(path: dbURL.path), let hasSessions = db.hasTableChecked("sessions") else { return nil }
      if hasSessions {
        guard let found = scanSQLite(db) else { return nil }
        lastGood = found
        return found
      }
    }
    let found = scanLegacyJSONL()
    lastGood = found
    return found
  }

  private func scanSQLite(_ db: SQLiteReader) -> [Agent]? {
    guard let sCols = db.columnsChecked(of: "sessions") else { return nil }
    let wantCols = ["id", "name", "description", "working_dir", "created_at", "updated_at", "created_timestamp", "timestamp", "session_type", "parent_session_id"]
      .filter { sCols.contains($0) }
    guard wantCols.contains("id") else { return [] }

    let orderCol = sCols.contains("updated_at") ? "updated_at" : (sCols.contains("timestamp") ? "timestamp" : "id")
    guard let rows = db.queryChecked("SELECT \(wantCols.joined(separator: ", ")) FROM sessions ORDER BY \(orderCol) DESC LIMIT 200") else { return nil }
    guard !rows.isEmpty else { return [] }

    guard let hasMessages = db.hasTableChecked("messages") else { return nil }
    let mCols: Set<String>
    if hasMessages {
      guard let c = db.columnsChecked(of: "messages") else { return nil }
      mCols = c
    } else {
      mCols = []
    }
    let current = now(), edge = current - keep
    let procs = liveProcs(), hasLive = !procs.isEmpty
    var out: [Agent] = []

    for row in rows {
      guard let id = row["id"] as? String, !id.isEmpty else { continue }
      let cwd = (row["working_dir"] as? String).flatMap { $0 == "." || $0.isEmpty ? nil : $0 }
      let title = HarnessSupport.shorten(row["name"] as? String) ?? HarnessSupport.shorten(row["description"] as? String)
      let created = HarnessSupport.parseTimestamp(row["created_at"]) ?? HarnessSupport.parseTimestamp(row["created_timestamp"]) ?? HarnessSupport.parseTimestamp(row["timestamp"])
      let updated = HarnessSupport.parseTimestamp(row["updated_at"]) ?? HarnessSupport.parseTimestamp(row["timestamp"]) ?? created ?? 0
      let parentId = (row["parent_session_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }

      var state: AgentState = .done
      var detail: String? = nil
      var lastMsgTime = updated
      var firstUserText: String? = nil

      if hasMessages {
        let timeSelect = mCols.contains("created_timestamp") ? "created_timestamp" : (mCols.contains("timestamp") ? "timestamp" : "0 AS ts")
        let orderBy = mCols.contains("id") ? "id DESC" : "\(timeSelect) DESC"
        let msgs = db.query("SELECT role, content_json, \(timeSelect) AS ts FROM messages WHERE session_id = ? ORDER BY \(orderBy) LIMIT 12", bind: [id])
        let chronological = Array(msgs.reversed())
        if let lastTs = chronological.reversed().compactMap({ HarnessSupport.parseTimestamp($0["ts"]) }).first {
          lastMsgTime = lastTs
        }
        (state, detail, firstUserText) = evaluateMessages(chronological, isLive: hasLive)
      }

      if !hasLive && state != .done && state != .error { state = .done; detail = nil }
      if (state == .done || state == .error) && lastMsgTime < edge { continue }

      let matched = HarnessSupport.matchProcess(procs, sessionId: id, cwd: cwd)
      let alive = hasLive && (state != .done || (matched != nil && current - lastMsgTime < 1800))
      let open: OpenTarget? = parentId != nil ? nil : (matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["goose", "session", "-r", "-n", id], cwd: cwd))

      out.append(Agent(
        id: id,
        parent: parentId,
        name: title ?? firstUserText ?? HarnessSupport.untitled,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: cwd) : nil,
        startedAt: created ?? lastMsgTime,
        endedAt: (state == .done || state == .error) ? lastMsgTime : nil,
        alive: alive ? true : nil,
        open: open
      ))
    }

    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting; out[i].endedAt = nil
    }
    return out
  }

  private func scanLegacyJSONL() -> [Agent] {
    let current = now(), edge = current - keep
    let files = HarnessSupport.list(sessionsDir).filter { $0.pathExtension == "jsonl" && HarnessSupport.modified($0) >= edge - 60 }
    guard !files.isEmpty else { return [] }

    let procs = liveProcs(), hasLive = !procs.isEmpty
    var out: [Agent] = []

    for f in files {
      let id = f.deletingPathExtension().lastPathComponent
      let head = HarnessSupport.headLines(of: f, maxBytes: 16 << 10)
      let tail = HarnessSupport.tailLines(of: f, maxBytes: 256 << 10)
      var cwd: String?, title: String?
      if let first = head.first, let meta = HarnessSupport.jsonObject(first), meta["role"] == nil {
        cwd = meta["working_dir"] as? String
        title = HarnessSupport.shorten(meta["description"] as? String ?? meta["name"] as? String)
      }
      var rows: [[String: Any]] = []
      for line in tail {
        guard let obj = HarnessSupport.jsonObject(line), obj["role"] != nil else { continue }
        var norm: [String: Any] = ["role": obj["role"] ?? ""]
        if let c = obj["content"] {
          if let d = try? JSONSerialization.data(withJSONObject: c), let s = String(data: d, encoding: .utf8) {
            norm["content_json"] = s
          }
        }
        norm["ts"] = obj["created"] ?? obj["timestamp"]
        rows.append(norm)
      }
      let lastTime = rows.reversed().compactMap { HarnessSupport.parseTimestamp($0["ts"]) }.first ?? HarnessSupport.modified(f)
      let (state, detail, fallbackTitle) = evaluateMessages(rows, isLive: hasLive)
      if (state == .done || state == .error) && lastTime < edge { continue }

      let matched = HarnessSupport.matchProcess(procs, sessionId: id, cwd: cwd)
      out.append(Agent(
        id: id,
        name: title ?? fallbackTitle ?? HarnessSupport.untitled,
        state: state,
        detail: detail,
        project: HarnessSupport.project(from: cwd),
        startedAt: HarnessSupport.created(f),
        endedAt: (state == .done || state == .error) ? lastTime : nil,
        alive: hasLive && (state != .done || matched != nil) ? true : nil,
        open: matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["goose", "session", "-r", "-n", id], cwd: cwd)
      ))
    }
    return out
  }

  private func evaluateMessages(_ msgs: [[String: Any]], isLive: Bool) -> (AgentState, String?, String?) {
    var pendingTools: [(id: String, name: String, args: [String: Any])] = []
    var pendingConfirm: String? = nil
    var lastRole = ""
    var sawError: String? = nil
    var firstUser: String? = nil

    for m in msgs {
      let role = (m["role"] as? String ?? "").lowercased()
      lastRole = role
      let blocks = HarnessSupport.jsonArray(HarnessSupport.string(m["content_json"])) ?? []
      for b in blocks {
        let type = b["type"] as? String ?? ""
        switch type {
        case "text":
          if role == "user", firstUser == nil { firstUser = HarnessSupport.shorten(b["text"] as? String) }
          if role == "assistant" { sawError = nil; pendingConfirm = nil }
        case "toolRequest":
          sawError = nil; pendingConfirm = nil
          let cid = b["id"] as? String ?? UUID().uuidString
          let call = (b["toolCall"] as? [String: Any])?["value"] as? [String: Any] ?? (b["toolCall"] as? [String: Any]) ?? b
          let name = (call["name"] as? String) ?? "tool"
          let args = (call["arguments"] as? [String: Any]) ?? [:]
          pendingTools.append((cid, name, args))
        case "toolResponse":
          let cid = b["id"] as? String ?? ""
          pendingTools.removeAll { $0.id == cid }
          pendingConfirm = nil
        case "toolConfirmationRequest", "actionRequired":
          let name = (b["toolName"] as? String) ?? (b["name"] as? String) ?? "Confirmation"
          let args = (b["arguments"] as? [String: Any]) ?? [:]
          pendingConfirm = HarnessSupport.describeTool(name, input: args)
        case "error":
          sawError = HarnessSupport.shorten(b["error"] as? String ?? b["message"] as? String)
        default: break
        }
      }
    }

    if let err = sawError { return (.error, err, firstUser) }
    if let ask = pendingConfirm, isLive { return (.asking, ask, firstUser) }
    if let tool = pendingTools.last, isLive {
      let isSub = tool.name.lowercased().contains("subagent") || tool.name.lowercased().contains("delegate")
      return (isSub ? .waiting : .working, HarnessSupport.describeTool(tool.name, input: tool.args), firstUser)
    }
    if lastRole == "user", isLive { return (.thinking, nil, firstUser) }
    return (.done, nil, firstUser)
  }
}
