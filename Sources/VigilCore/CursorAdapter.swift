import Foundation

/// Cursor IDE Agent (Composer) and Cursor CLI (cursor-agent) adapter.
/// Reads ~/Library/Application Support/Cursor/User/globalStorage/state.vscdb (cursorDiskKV)
/// and ~/.cursor/chats/<workspace-hash>/<chat-id>/. Strictly read-only.
public final class CursorAdapter: PollingAdapter {
  private let ideDB: URL
  private let cliRoot: URL
  private let liveProcs: () -> [Processes.Entry]
  private var lastGood: [Agent] = []

  public init(ideDB: URL? = nil, cliRoot: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let user = FileManager.default.homeDirectoryForCurrentUser
    self.ideDB = ideDB ?? user.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    self.cliRoot = cliRoot ?? user.appendingPathComponent(".cursor/chats")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        args.contains("/Cursor.app/") || Processes.isTool(args, names: ["cursor-agent", "agent"])
      }
    }
    super.init(id: "cursor", name: "Cursor", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    let hasIDE = fm.fileExists(atPath: ideDB.path)
    let hasCLI = fm.fileExists(atPath: cliRoot.path)
    guard hasIDE || hasCLI else { lastGood = []; return [] }

    let procs = liveProcs()
    var out: [Agent] = []
    if hasIDE {
      guard let ideAgents = scanIDE(procs: procs) else { return nil }
      out += ideAgents
    }
    if hasCLI { out += scanCLI(procs: procs) }
    lastGood = out
    return out
  }

  private func scanIDE(procs: [Processes.Entry]) -> [Agent]? {
    guard let db = SQLiteReader(path: ideDB.path), let hasKV = db.hasTableChecked("cursorDiskKV") else { return nil }
    guard hasKV else { return [] }
    let current = now(), edge = current - keep
    let ideRunning = procs.contains { $0.args.contains("/Cursor.app/") }

    // Range scan guarantees PRIMARY KEY B-tree index usage even on multi-gigabyte state.vscdb files
    guard let rows = db.queryChecked("SELECT key, value FROM cursorDiskKV WHERE key >= 'composerData:' AND key < 'composerData;'") else { return nil }
    var out: [Agent] = []

    for row in rows {
      guard let key = row["key"] as? String,
            let val = HarnessSupport.string(row["value"]),
            let obj = HarnessSupport.jsonObject(val) else { continue }
      if (obj["isArchived"] as? Bool) == true { continue }

      let id = (obj["composerId"] as? String) ?? String(key.dropFirst("composerData:".count))
      let created = HarnessSupport.parseTimestamp(obj["createdAt"])
      let updated = HarnessSupport.parseTimestamp(obj["lastUpdatedAt"]) ?? created ?? 0
      let rawStatus = (obj["status"] as? String ?? "").lowercased()
      let isActiveStatus = rawStatus == "generating" || rawStatus == "running" || rawStatus == "streaming"

      if !isActiveStatus && updated < edge { continue }

      var state: AgentState = .done
      var detail: String? = nil

      if isActiveStatus && ideRunning && (current - updated < 300) {
        state = .thinking
        // Inspect the last bubble to distinguish thinking vs tool execution vs waiting for approval
        if let lastBubbleId = lastBubbleID(for: id, composer: obj, db: db),
           let bRow = db.query("SELECT value FROM cursorDiskKV WHERE key = ? LIMIT 1", bind: ["bubbleId:\(id):\(lastBubbleId)"]).first,
           let bObj = HarnessSupport.jsonObject(HarnessSupport.string(bRow["value"])) {
          if let tool = bObj["toolFormerData"] as? [String: Any] {
            let tStatus = (tool["status"] as? String ?? "").lowercased()
            let tName = (tool["name"] as? String) ?? "tool"
            let tParams = HarnessSupport.jsonObject(tool["rawArgs"] as? String) ?? (tool["params"] as? [String: Any]) ?? [:]
            if tStatus == "waiting_for_approval" || tStatus == "pending_approval" || tStatus == "asking" {
              state = .asking
              detail = HarnessSupport.describeTool(tName, input: tParams)
            } else if tStatus == "running" || tStatus == "loading" || tStatus == "pending" {
              state = tName.lowercased().contains("subagent") || tName.lowercased() == "task" ? .waiting : .working
              detail = HarnessSupport.describeTool(tName, input: tParams)
            }
          }
        }
      } else if rawStatus == "error" {
        state = .error
      } else {
        state = .done
      }

      if (state == .done || state == .error) && updated < edge { continue }

      let parentId = (obj["parentComposerId"] as? String)
        ?? ((obj["subagentInfo"] as? [String: Any])?["parentComposerId"] as? String)
      let forkId = parentId == nil ? (obj["forkedFrom"] as? String ?? obj["forkedFromComposerId"] as? String) : nil
      let workspacePath = extractWorkspacePath(obj)
      let name = HarnessSupport.shorten(obj["name"] as? String) ?? HarnessSupport.shorten(obj["text"] as? String) ?? HarnessSupport.untitled
      let open: OpenTarget?
      if parentId != nil {
        open = nil
      } else if let wp = workspacePath, let enc = wp.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
        open = OpenTarget(url: "cursor://file\(enc)")
      } else {
        open = OpenTarget(url: "cursor://")
      }

      out.append(Agent(
        id: id,
        parent: parentId,
        fork: forkId,
        name: name,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: workspacePath) : nil,
        startedAt: created ?? updated,
        endedAt: (state == .done || state == .error) ? updated : nil,
        alive: ideRunning && (state != .done || current - updated < 1800) ? true : nil,
        open: open
      ))
    }

    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting; out[i].endedAt = nil
    }
    return out
  }

  private func lastBubbleID(for id: String, composer: [String: Any], db: SQLiteReader) -> String? {
    if let headers = composer["fullConversationHeadersOnly"] as? [[String: Any]], let last = headers.last?["bubbleId"] as? String {
      return last
    }
    // Cursor v18+ chunked headers: composerConvHeaders:<id>:000000
    let chunks = db.query("SELECT value FROM cursorDiskKV WHERE key >= ? AND key < ? ORDER BY key DESC LIMIT 1", bind: ["composerConvHeaders:\(id):", "composerConvHeaders:\(id);"])
    if let val = HarnessSupport.string(chunks.first?["value"]),
       let arr = HarnessSupport.jsonArray(val),
       let last = arr.last?["bubbleId"] as? String {
      return last
    }
    return nil
  }

  private func extractWorkspacePath(_ obj: [String: Any]) -> String? {
    if let s = obj["workspacePath"] as? String, !s.isEmpty { return s }
    if let uri = obj["workspaceUri"] as? String, let u = URL(string: uri), u.isFileURL { return u.path }
    if let uris = obj["workspaceUris"] as? [String], let first = uris.first, let u = URL(string: first), u.isFileURL { return u.path }
    return nil
  }

  private func scanCLI(procs: [Processes.Entry]) -> [Agent] {
    let cliProcs = procs.filter { !$0.args.contains("/Cursor.app/") }
    let hasLive = !cliProcs.isEmpty
    let current = now(), edge = current - keep
    var out: [Agent] = []

    for wsDir in HarnessSupport.list(cliRoot) {
      for chatDir in HarnessSupport.list(wsDir) {
        let metaURL = chatDir.appendingPathComponent("meta.json")
        let dbURL = chatDir.appendingPathComponent("store.db")
        let mod = max(HarnessSupport.modified(metaURL), HarnessSupport.modified(dbURL))
        guard mod >= edge - 60 else { continue }

        let meta = HarnessSupport.jsonFile(metaURL) as? [String: Any] ?? [:]
        let id = (meta["id"] as? String) ?? (meta["chatId"] as? String) ?? chatDir.lastPathComponent
        let cwd = meta["cwd"] as? String ?? meta["workspace"] as? String
        let name = HarnessSupport.shorten(meta["name"] as? String ?? meta["title"] as? String) ?? HarnessSupport.untitled
        let created = HarnessSupport.parseTimestamp(meta["createdAt"]) ?? HarnessSupport.created(chatDir)
        let updated = HarnessSupport.parseTimestamp(meta["updatedAt"] ?? meta["lastUpdatedAt"]) ?? mod
        let rawStatus = (meta["status"] as? String ?? "").lowercased()
        let matched = HarnessSupport.matchProcess(cliProcs, sessionId: id, cwd: cwd)

        var state: AgentState = .done
        if hasLive && (rawStatus == "running" || rawStatus == "working" || rawStatus == "thinking" || (matched != nil && current - mod < 15)) {
          state = rawStatus == "working" ? .working : .thinking
        } else if rawStatus == "error" {
          state = .error
        }
        if (state == .done || state == .error) && updated < edge { continue }

        out.append(Agent(
          id: "cli/\(id)",
          name: name,
          state: state,
          project: HarnessSupport.project(from: cwd),
          startedAt: created,
          endedAt: (state == .done || state == .error) ? updated : nil,
          alive: matched != nil ? true : nil,
          open: matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["cursor-agent", "--resume", id], cwd: cwd)
        ))
      }
    }
    return out
  }
}
