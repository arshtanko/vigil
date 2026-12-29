import Foundation

/// Nous Research Hermes Agent adapter.
/// Reads ~/.hermes/state.db and ~/.hermes/profiles/*/state.db (SQLite: sessions + messages).
/// Tracks parent_session_id lineage (subagents and forks), tool calls, and live process state. Strictly read-only.
public final class HermesAdapter: PollingAdapter {
  private let home: URL
  private let liveProcs: () -> [Processes.Entry]
  private var lastGood: [Agent] = []

  public init(home: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    self.home = home ?? env["HERMES_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["hermes", "hermes-agent"])
      }
    }
    super.init(id: "hermes", name: "Hermes", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: home.path) else { lastGood = []; return [] }

    var dbs: [URL] = []
    let mainDB = home.appendingPathComponent("state.db")
    if fm.fileExists(atPath: mainDB.path) { dbs.append(mainDB) }
    let profilesDir = home.appendingPathComponent("profiles")
    for p in HarnessSupport.list(profilesDir) {
      let pdb = p.appendingPathComponent("state.db")
      if fm.fileExists(atPath: pdb.path) { dbs.append(pdb) }
    }
    guard !dbs.isEmpty else { lastGood = []; return [] }

    let procs = liveProcs()
    var out: [Agent] = []
    for dbURL in dbs {
      guard let db = SQLiteReader(path: dbURL.path), let found = scanDB(db, procs: procs) else { return nil }
      out += found
    }
    lastGood = out
    return out
  }

  private func scanDB(_ db: SQLiteReader, procs: [Processes.Entry]) -> [Agent]? {
    guard let hasSessions = db.hasTableChecked("sessions") else { return nil }
    guard hasSessions else { return [] }
    guard let sCols = db.columnsChecked(of: "sessions") else { return nil }
    let wantCols = ["id", "source", "title", "model", "started_at", "ended_at", "parent_session_id", "cwd", "working_dir"].filter { sCols.contains($0) }
    guard wantCols.contains("id") else { return [] }

    let orderCol = sCols.contains("started_at") ? "started_at" : "id"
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
    let hasLive = !procs.isEmpty
    var out: [Agent] = []

    for row in rows {
      guard let id = row["id"] as? String, !id.isEmpty else { continue }
      let source = (row["source"] as? String ?? "cli").lowercased()
      let title = HarnessSupport.shorten(row["title"] as? String)
      let started = HarnessSupport.parseTimestamp(row["started_at"]) ?? current
      let endedRaw = HarnessSupport.parseTimestamp(row["ended_at"])
      let parentRef = (row["parent_session_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let cwd = (row["cwd"] as? String) ?? (row["working_dir"] as? String)

      let isSubagent = source.contains("subagent") || source.contains("delegate") || source.contains("worker")
      let parentId = isSubagent ? parentRef : nil
      let forkId = !isSubagent ? parentRef : nil

      var state: AgentState = .done
      var detail: String? = nil
      var lastMsgTime = endedRaw ?? started
      var firstPrompt: String? = nil

      if hasMessages {
        let mWant = ["role", "content", "tool_calls", "tool_name", "timestamp"].filter { mCols.contains($0) }
        if !mWant.isEmpty {
          let orderBy = mCols.contains("id") ? "id DESC" : (mCols.contains("timestamp") ? "timestamp DESC" : "rowid DESC")
          let msgs = db.query("SELECT \(mWant.joined(separator: ", ")) FROM messages WHERE session_id = ? ORDER BY \(orderBy) LIMIT 12", bind: [id])
          let chronological = Array(msgs.reversed())
          if let lastTs = chronological.reversed().compactMap({ HarnessSupport.parseTimestamp($0["timestamp"]) }).first {
            lastMsgTime = max(lastMsgTime, lastTs)
          }
          (state, detail, firstPrompt) = evaluateMessages(chronological, ended: endedRaw != nil, isLive: hasLive)
        }
      } else if endedRaw == nil && hasLive {
        state = .thinking
      }

      if endedRaw != nil && state != .error { state = .done; detail = nil }
      if !hasLive && state != .done && state != .error { state = .done; detail = nil }
      if (state == .done || state == .error) && lastMsgTime < edge { continue }

      let matched = HarnessSupport.matchProcess(procs, sessionId: id, cwd: cwd)
      let alive = hasLive && endedRaw == nil && (state != .done || matched != nil)
      let open: OpenTarget? = parentId != nil ? nil : (matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["hermes", "--resume", id], cwd: cwd))

      out.append(Agent(
        id: id,
        parent: parentId,
        fork: forkId,
        name: title ?? firstPrompt ?? HarnessSupport.untitled,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: cwd) : nil,
        startedAt: started,
        endedAt: (state == .done || state == .error) ? (endedRaw ?? lastMsgTime) : nil,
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

  private func evaluateMessages(_ msgs: [[String: Any]], ended: Bool, isLive: Bool) -> (AgentState, String?, String?) {
    var firstUser: String? = nil
    var pendingTools: [(id: String, name: String, args: [String: Any])] = []
    var lastRole = ""

    for m in msgs {
      let role = (m["role"] as? String ?? "").lowercased()
      lastRole = role
      if role == "user" {
        if firstUser == nil { firstUser = HarnessSupport.shorten(m["content"] as? String) }
        pendingTools.removeAll()
      } else if role == "assistant" {
        pendingTools.removeAll()
        if let rawCalls = HarnessSupport.string(m["tool_calls"]), let calls = HarnessSupport.jsonArray(rawCalls) {
          for c in calls {
            let cid = c["id"] as? String ?? UUID().uuidString
            let fn = c["function"] as? [String: Any] ?? c
            let name = fn["name"] as? String ?? "tool"
            let args = (fn["arguments"] as? [String: Any]) ?? HarnessSupport.jsonObject(fn["arguments"] as? String) ?? [:]
            pendingTools.append((cid, name, args))
          }
        }
      } else if role == "tool" {
        if let tname = m["tool_name"] as? String, let idx = pendingTools.firstIndex(where: { $0.name == tname }) {
          pendingTools.remove(at: idx)
        } else if !pendingTools.isEmpty {
          pendingTools.removeFirst()
        }
      }
    }

    if ended || !isLive { return (.done, nil, firstUser) }
    if let tool = pendingTools.last {
      let lower = tool.name.lowercased()
      if lower == "clarify" || lower == "ask_user" || lower == "request_approval" {
        return (.asking, HarnessSupport.describeTool(tool.name, input: tool.args), firstUser)
      }
      if lower.contains("delegate") || lower.contains("subagent") {
        return (.waiting, HarnessSupport.describeTool(tool.name, input: tool.args), firstUser)
      }
      return (.working, HarnessSupport.describeTool(tool.name, input: tool.args), firstUser)
    }
    if lastRole == "user" || lastRole == "tool" {
      return (.thinking, nil, firstUser)
    }
    return (.done, nil, firstUser)
  }
}
