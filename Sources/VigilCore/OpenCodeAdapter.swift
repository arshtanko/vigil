import Foundation

/// OpenCode (Anomalyco / SST) adapter.
/// Reads ~/.local/share/opencode/opencode.db (SQLite: session, message/session_message, part)
/// and falls back to legacy ~/.local/share/opencode/storage/ JSON files. Strictly read-only.
public final class OpenCodeAdapter: PollingAdapter {
  private let root: URL
  private let liveProcs: () -> [Processes.Entry]
  private var lastGood: [Agent] = []

  public init(root: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    let dataHome = env["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
    self.root = root ?? dataHome.appendingPathComponent("opencode")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["opencode"]) || args.contains("/OpenCode.app/")
      }
    }
    super.init(id: "opencode", name: "OpenCode", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: root.path) else { lastGood = []; return [] }
    let dbURL = root.appendingPathComponent("opencode.db")
    if fm.fileExists(atPath: dbURL.path) {
      guard let db = SQLiteReader(path: dbURL.path), let found = scanSQLite(db) else { return nil }
      lastGood = found
      return found
    }
    let storageURL = root.appendingPathComponent("storage")
    if fm.fileExists(atPath: storageURL.path) {
      let found = scanLegacyStorage(storageURL)
      lastGood = found
      return found
    }
    lastGood = []
    return []
  }

  private func scanSQLite(_ db: SQLiteReader) -> [Agent]? {
    guard let hasSession = db.hasTableChecked("session") else { return nil }
    let sessionTable: String?
    if hasSession {
      sessionTable = "session"
    } else {
      guard let hasV2 = db.hasTableChecked("session_v2") else { return nil }
      sessionTable = hasV2 ? "session_v2" : nil
    }
    guard let sTable = sessionTable else { return [] }
    guard let sCols = db.columnsChecked(of: sTable) else { return nil }
    let wantCols = ["id", "parent_id", "directory", "path", "title", "time_created", "time_updated", "time_archived"].filter { sCols.contains($0) }
    guard wantCols.contains("id") else { return [] }

    let current = now(), edge = current - keep
    let edgeMs = Int64((edge - 60) * 1000)
    let edgeSec = Int64(edge - 60)
    let timeCol = sCols.contains("time_updated") ? "time_updated" : "time_created"
    let sql = "SELECT \(wantCols.joined(separator: ", ")) FROM \(sTable) WHERE (\(timeCol) > 1000000000000 AND \(timeCol) >= ?) OR (\(timeCol) <= 1000000000000 AND \(timeCol) >= ?) ORDER BY \(timeCol) DESC LIMIT 400"
    guard let rows = db.queryChecked(sql, bind: [edgeMs, edgeSec]) else { return nil }
    guard !rows.isEmpty else { return [] }

    guard let hasMsg = db.hasTableChecked("message") else { return nil }
    let msgTable: String?
    if hasMsg {
      msgTable = "message"
    } else {
      guard let hasSessMsg = db.hasTableChecked("session_message") else { return nil }
      msgTable = hasSessMsg ? "session_message" : nil
    }
    guard let hasPart = db.hasTableChecked("part") else { return nil }
    let procs = liveProcs()
    let hasLive = !procs.isEmpty
    var out: [Agent] = []

    for row in rows {
      guard let id = row["id"] as? String, !id.isEmpty else { continue }
      if let arch = HarnessSupport.number(row["time_archived"]), arch > 0 { continue }
      let parentId = (row["parent_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let dir = (row["directory"] as? String) ?? (row["path"] as? String)
      let title = HarnessSupport.shorten(row["title"] as? String) ?? HarnessSupport.untitled
      let created = HarnessSupport.parseTimestamp(row["time_created"]) ?? current
      let updated = HarnessSupport.parseTimestamp(row["time_updated"]) ?? created

      var state: AgentState = .done
      var detail: String? = nil
      var lastMsgTime = updated

      if let mTable = msgTable {
        let msgs = db.query("SELECT id, time_created, data FROM \(mTable) WHERE session_id = ? ORDER BY time_created DESC LIMIT 6", bind: [id])
        if let latest = msgs.first {
          let mData = HarnessSupport.jsonObject(HarnessSupport.string(latest["data"])) ?? [:]
          let role = (mData["role"] as? String) ?? ""
          let timeObj = mData["time"] as? [String: Any]
          let completed = HarnessSupport.parseTimestamp(timeObj?["completed"])
          let createdM = HarnessSupport.parseTimestamp(timeObj?["created"]) ?? HarnessSupport.parseTimestamp(latest["time_created"])
          lastMsgTime = completed ?? createdM ?? updated

          let msgId = latest["id"] as? String
          var parts: [[String: Any]] = []
          if hasPart, let msgId {
            let pRows = db.query("SELECT data FROM part WHERE message_id = ? ORDER BY time_created ASC", bind: [msgId])
            parts = pRows.compactMap { HarnessSupport.jsonObject(HarnessSupport.string($0["data"])) }
          }

          (state, detail) = evaluateTurn(role: role, msgData: mData, parts: parts, isLive: hasLive)
        }
      }

      if (state == .done || state == .error) && lastMsgTime < edge { continue }

      let matched = HarnessSupport.matchProcess(procs, sessionId: id, cwd: dir)
      let alive = hasLive && (state != .done || (matched != nil && current - lastMsgTime < 1800))
      let open: OpenTarget? = parentId != nil ? nil : (matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["opencode", "-s", id], cwd: dir))

      out.append(Agent(
        id: id,
        parent: parentId,
        name: title,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: dir) : nil,
        startedAt: created,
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

  private func scanLegacyStorage(_ storage: URL) -> [Agent] {
    let sessRoot = storage.appendingPathComponent("session")
    guard let walk = FileManager.default.enumerator(at: sessRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
    let current = now(), edge = current - keep
    let procs = liveProcs(), hasLive = !procs.isEmpty
    var out: [Agent] = []

    for case let f as URL in walk where f.pathExtension == "json" {
      guard HarnessSupport.modified(f) >= edge - 60 else { continue }
      guard let s = HarnessSupport.jsonFile(f) as? [String: Any], let id = s["id"] as? String else { continue }
      let timeObj = s["time"] as? [String: Any]
      if timeObj?["archived"] != nil { continue }
      let created = HarnessSupport.parseTimestamp(timeObj?["created"]) ?? HarnessSupport.created(f)
      let updated = HarnessSupport.parseTimestamp(timeObj?["updated"]) ?? created
      let parentId = (s["parentID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let dir = s["directory"] as? String
      let title = HarnessSupport.shorten(s["title"] as? String) ?? HarnessSupport.untitled

      var state: AgentState = .done
      var detail: String? = nil
      var lastMsgTime = updated

      let msgDir = storage.appendingPathComponent("message").appendingPathComponent(id)
      let msgFiles = HarnessSupport.list(msgDir).filter { $0.pathExtension == "json" }.sorted { HarnessSupport.modified($0) > HarnessSupport.modified($1) }
      if let latestFile = msgFiles.first, let mData = HarnessSupport.jsonFile(latestFile) as? [String: Any] {
        let role = mData["role"] as? String ?? ""
        let mTime = mData["time"] as? [String: Any]
        let completed = HarnessSupport.parseTimestamp(mTime?["completed"])
        lastMsgTime = completed ?? HarnessSupport.parseTimestamp(mTime?["created"]) ?? updated
        var parts: [[String: Any]] = []
        if let mid = mData["id"] as? String {
          let partDir = storage.appendingPathComponent("part").appendingPathComponent(mid)
          parts = HarnessSupport.list(partDir).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { HarnessSupport.jsonFile($0) as? [String: Any] }
        }
        (state, detail) = evaluateTurn(role: role, msgData: mData, parts: parts, isLive: hasLive)
      }

      if (state == .done || state == .error) && lastMsgTime < edge { continue }
      let matched = HarnessSupport.matchProcess(procs, sessionId: id, cwd: dir)
      let alive = hasLive && (state != .done || matched != nil)
      out.append(Agent(
        id: id,
        parent: parentId,
        name: title,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: dir) : nil,
        startedAt: created,
        endedAt: (state == .done || state == .error) ? lastMsgTime : nil,
        alive: alive ? true : nil,
        open: parentId != nil ? nil : (matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["opencode", "-s", id], cwd: dir))
      ))
    }

    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting; out[i].endedAt = nil
    }
    return out
  }

  private func evaluateTurn(role: String, msgData: [String: Any], parts: [[String: Any]], isLive: Bool) -> (AgentState, String?) {
    if let err = msgData["error"] {
      let msg = (err as? [String: Any])?["message"] as? String ?? (err as? [String: Any])?["name"] as? String ?? (err as? String)
      return (.error, HarnessSupport.shorten(msg))
    }

    let timeObj = msgData["time"] as? [String: Any]
    let completed = HarnessSupport.parseTimestamp(timeObj?["completed"])

    // Inspect active tool parts first
    var activeTools: [(String, [String: Any], String?)] = []
    for p in parts where (p["type"] as? String) == "tool" {
      let st = p["state"] as? [String: Any] ?? [:]
      let status = (st["status"] as? String ?? "").lowercased()
      if status == "running" || status == "pending" {
        let name = p["tool"] as? String ?? "tool"
        let input = st["input"] as? [String: Any] ?? [:]
        let title = st["title"] as? String
        activeTools.append((name, input, title))
      }
    }

    if !activeTools.isEmpty && isLive {
      if let q = activeTools.first(where: { $0.0.lowercased() == "question" || $0.0.lowercased() == "ask" }) {
        return (.asking, q.2 ?? HarnessSupport.describeTool(q.0, input: q.1))
      }
      let agentTools: Set<String> = ["task", "agent", "subagent"]
      if activeTools.allSatisfy({ agentTools.contains($0.0.lowercased()) }) {
        let last = activeTools.last!
        return (.waiting, last.2 ?? HarnessSupport.describeTool(last.0, input: last.1))
      }
      let last = activeTools.last!
      return (.working, last.2 ?? HarnessSupport.describeTool(last.0, input: last.1))
    }

    if completed != nil {
      if let lastPart = parts.last, (lastPart["type"] as? String) == "tool",
         ((lastPart["state"] as? [String: Any])?["status"] as? String)?.lowercased() == "error" {
        let errText = (lastPart["state"] as? [String: Any])?["error"] as? String
        return (.error, HarnessSupport.shorten(errText))
      }
      return (.done, nil)
    }

    if isLive && (role == "user" || role == "assistant") {
      return (.thinking, nil)
    }
    return (.done, nil)
  }
}
