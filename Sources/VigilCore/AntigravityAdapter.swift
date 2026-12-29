import Foundation

/// Google Antigravity (App, IDE, and CLI) adapter.
/// Reads ~/.gemini/antigravity/conversation_summaries.db (and ~/.gemini/antigravity-cli/conversation_summaries.db),
/// annotations/<id>.pbtxt, and brain/<id>/.system_generated/logs/transcript.jsonl. Strictly read-only.
public final class AntigravityAdapter: PollingAdapter {
  private let roots: [URL]
  private let liveProcs: () -> [Processes.Entry]
  private var startCache: [String: Double] = [:]
  private var tailCache: [String: (Double, Int, TranscriptTail)] = [:]
  private var lastGood: [Agent] = []

  public init(roots: [URL]? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let user = FileManager.default.homeDirectoryForCurrentUser
    self.roots = roots ?? [
      user.appendingPathComponent(".gemini/antigravity"),
      user.appendingPathComponent(".gemini/antigravity-cli"),
    ]
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        args.contains("/Antigravity.app/")
          || args.contains("override_ide_name antigravity")
          || Processes.isTool(args, names: ["antigravity", "agy"])
      }
    }
    super.init(id: "antigravity", name: "Antigravity", keep: keep, now: now)
  }

  private struct TranscriptTail: Equatable {
    var state: AgentState = .done
    var detail: String?
    var lastTime: Double?
    var failed: Bool = false
    var recentFocus: String?
  }

  private struct Annotation {
    var title: String?
    var archived: Bool = false
  }

  public override func scan() -> [Agent] {
    scanIfReady() ?? lastGood
  }

  public override func scanIfReady() -> [Agent]? {
    let fm = FileManager.default
    let existing = roots.filter { fm.fileExists(atPath: $0.appendingPathComponent("conversation_summaries.db").path) }
    guard !existing.isEmpty else { lastGood = []; return [] }

    let current = now(), edge = current - keep
    let procs = liveProcs()
    let guiAlive = procs.contains { $0.args.contains("/Antigravity.app/") || $0.args.contains("override_ide_name antigravity") }
    let cliProcs = procs.filter { Processes.isTool($0.args, names: ["antigravity", "agy"]) }
    let cliAlive = !cliProcs.isEmpty

    var byId: [String: (Agent, Double)] = [:]
    var hadTransientError = false
    for root in existing {
      let isCLI = root.lastPathComponent.hasSuffix("-cli")
      guard let found = scanRoot(root, isCLI: isCLI, current: current, edge: edge, guiAlive: guiAlive, cliAlive: cliAlive, cliProcs: cliProcs) else {
        hadTransientError = true
        continue
      }
      for (agent, updated) in found {
        if let prev = byId[agent.id], prev.1 >= updated { continue }
        byId[agent.id] = (agent, updated)
      }
    }
    // Preserve previous agents if SQLite was transiently busy during a WAL commit/checkpoint
    if hadTransientError { return nil }

    var out = byId.values.map(\.0)
    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting
      out[i].endedAt = nil
      out[i].alive = true
    }

    // Filter aged-out finished agents AFTER keeping any parents of active subagents.
    // Keep alive agents so Store can honor keepOpen when configured.
    let keepParents = Set(out.compactMap { $0.parent })
    out = out.filter { a in
      if a.state != .done && a.state != .error { return true }
      if a.alive == true { return true }
      if keepParents.contains(a.id) { return true }
      guard let ended = a.endedAt else { return false }
      return ended >= edge
    }

    if startCache.count > 512 { startCache.removeAll(keepingCapacity: true) }
    if tailCache.count > 512 { tailCache.removeAll(keepingCapacity: true) }
    lastGood = out
    return out
  }

  private func scanRoot(_ root: URL, isCLI: Bool, current: Double, edge: Double, guiAlive: Bool, cliAlive: Bool, cliProcs: [Processes.Entry]) -> [(Agent, Double)]? {
    let dbURL = root.appendingPathComponent("conversation_summaries.db")
    guard let db = SQLiteReader(path: dbURL.path) else { return nil }
    guard let hasSummaries = db.hasTableChecked("conversation_summaries") else { return nil }
    guard hasSummaries else { return [] }

    guard let cols = db.columnsChecked(of: "conversation_summaries") else { return nil }
    let wantCols = [
      "conversation_id", "title", "preview", "agent_name", "last_modified_time", "workspace_uris",
      "status", "source", "parent_conversation_id", "not_fully_idle", "killed", "last_user_input_time",
    ].filter { cols.contains($0) }
    guard wantCols.contains("conversation_id") else { return [] }

    let orderCol = cols.contains("last_modified_time") ? "last_modified_time DESC" : "rowid DESC"
    guard let rows = db.queryChecked("SELECT \(wantCols.joined(separator: ", ")) FROM conversation_summaries ORDER BY \(orderCol) LIMIT 250") else {
      return nil
    }
    guard !rows.isEmpty else { return [] }

    var parentMap: [String: String] = [:]
    guard let hasParents = db.hasTableChecked("conversation_parents") else { return nil }
    if hasParents {
      guard let parentRows = db.queryChecked("SELECT conversation_id, parent_id FROM conversation_parents") else { return nil }
      for pr in parentRows {
        if let c = pr["conversation_id"] as? String, let p = pr["parent_id"] as? String, !p.isEmpty {
          parentMap[c] = p
        }
      }
    }

    var activeParentIds = Set<String>()
    for row in rows {
      let rawStatus = (row["status"] as? String ?? "").uppercased()
      let notIdle = (HarnessSupport.number(row["not_fully_idle"]) ?? 0) != 0
      let killed = (HarnessSupport.number(row["killed"]) ?? 0) != 0
      if !killed && (rawStatus.contains("RUNNING") || rawStatus.contains("WAITING") || notIdle),
         let cid = row["conversation_id"] as? String,
         let pid = nonEmpty(row["parent_conversation_id"] as? String) ?? parentMap[cid] {
        activeParentIds.insert(pid)
      }
    }

    let fm = FileManager.default
    var out: [(Agent, Double)] = []

    for row in rows {
      guard let id = row["conversation_id"] as? String, !id.isEmpty else { continue }
      let ann = readAnnotation(root.appendingPathComponent("annotations/\(id).pbtxt"))
      if ann.archived { continue }

      let modified = HarnessSupport.parseTimestamp(row["last_modified_time"]) ?? 0
      let userInputTime = HarnessSupport.parseTimestamp(row["last_user_input_time"])
      let rawStatus = (row["status"] as? String ?? "").uppercased()
      let notIdle = (HarnessSupport.number(row["not_fully_idle"]) ?? 0) != 0
      let killed = (HarnessSupport.number(row["killed"]) ?? 0) != 0
      let isRunningStatus = !killed && (rawStatus.contains("RUNNING") || rawStatus.contains("WAITING") || notIdle)

      let transcriptURL = root.appendingPathComponent("brain/\(id)/.system_generated/logs/transcript.jsonl")
      let hasTranscript = fm.fileExists(atPath: transcriptURL.path)
      let fileMod = hasTranscript ? HarnessSupport.modified(transcriptURL) : 0
      let convDB = root.appendingPathComponent("conversations/\(id).db")
      let convWAL = root.appendingPathComponent("conversations/\(id).db-wal")
      let convMod = max(HarnessSupport.modified(convDB), HarnessSupport.modified(convWAL))
      let roughTime = max(modified, fileMod, convMod, userInputTime ?? 0)

      // Skip genuinely old or uninitialized idle rows before parsing transcript tails, unless an active child references them
      if !isRunningStatus && !activeParentIds.contains(id) && roughTime < edge - 120 { continue }

      let tail = hasTranscript ? cachedTail(transcriptURL) : TranscriptTail(state: .done, detail: nil, lastTime: modified > 0 ? modified : userInputTime, failed: false, recentFocus: nil)
      let lastTime = [tail.lastTime ?? 0, modified, fileMod, convMod, userInputTime ?? 0].max() ?? 0
      let cwd = extractWorkspacePath(row["workspace_uris"] as? String)
      let parentId = nonEmpty(row["parent_conversation_id"] as? String) ?? parentMap[id]

      let sourceStr = (row["source"] as? String ?? "").uppercased()
      let fromCLI = isCLI || sourceStr.contains("CLI")
      let hostLive = fromCLI ? (cliAlive || guiAlive) : guiAlive

      var state: AgentState
      var detail: String? = nil

      if isRunningStatus && hostLive {
        if rawStatus.contains("WAITING") {
          state = .asking
          detail = tail.detail ?? tail.recentFocus
        } else if tail.state != .done {
          state = tail.state
          detail = tail.detail ?? tail.recentFocus
        } else {
          state = .thinking
          detail = tail.recentFocus
        }
      } else if tail.failed {
        state = .error
        detail = tail.detail
      } else {
        state = .done
      }

      let agentName = formatAgentName(row["agent_name"] as? String)
      let title = ann.title
        ?? HarnessSupport.shorten(row["title"] as? String)
        ?? HarnessSupport.shorten(row["preview"] as? String)
        ?? agentName
        ?? HarnessSupport.untitled
      let started = (hasTranscript ? cachedStart(transcriptURL) : nil) ?? userInputTime ?? (lastTime > 0 ? lastTime : current)
      let matchedCLI = fromCLI ? HarnessSupport.matchProcess(cliProcs, sessionId: id, cwd: cwd) : nil
      let alive = hostLive && (state != .done || (lastTime > 0 && current - lastTime < 1800 && !killed))

      let open: OpenTarget?
      if parentId != nil {
        open = nil
      } else if let p = matchedCLI {
        open = OpenTarget(pid: p.pid)
      } else if let cwd, let enc = cwd.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
        open = OpenTarget(url: "antigravity://file\(enc)")
      } else {
        open = OpenTarget(url: "antigravity://")
      }

      let agent = Agent(
        id: id,
        parent: parentId,
        name: title,
        state: state,
        detail: detail,
        project: parentId == nil ? HarnessSupport.project(from: cwd) : nil,
        startedAt: started,
        endedAt: (state == .done || state == .error) ? (lastTime > 0 ? lastTime : nil) : nil,
        alive: alive ? true : nil,
        open: open
      )
      out.append((agent, lastTime))
    }
    return out
  }

  private func formatAgentName(_ raw: String?) -> String? {
    guard let s = nonEmpty(raw) else { return nil }
    let clean = s.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
    return clean.prefix(1).uppercased() + clean.dropFirst()
  }

  private func readAnnotation(_ url: URL) -> Annotation {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return Annotation() }
    var out = Annotation()
    if text.range(of: #"\barchived\s*:\s*true\b"#, options: .regularExpression) != nil {
      out.archived = true
    }
    if let r = text.range(of: #"\btitle\s*:\s*"((?:[^"\\]|\\.)*)""#, options: .regularExpression) {
      let matched = String(text[r])
      if let firstQ = matched.firstIndex(of: "\""), let lastQ = matched.lastIndex(of: "\""), firstQ < lastQ {
        let raw = String(matched[matched.index(after: firstQ)..<lastQ])
        if let decoded = try? JSONDecoder().decode(String.self, from: Data("\"\(raw)\"".utf8)) {
          out.title = HarnessSupport.shorten(decoded)
        } else {
          out.title = HarnessSupport.shorten(raw)
        }
      }
    }
    return out
  }

  private func extractWorkspacePath(_ raw: String?) -> String? {
    guard let raw = nonEmpty(raw) else { return nil }
    if let d = raw.data(using: .utf8), let arr = (try? JSONSerialization.jsonObject(with: d)) as? [String] {
      for uri in arr {
        if let u = URL(string: uri), u.isFileURL { return u.path }
        if uri.hasPrefix("/") { return uri }
      }
    }
    if let u = URL(string: raw), u.isFileURL { return u.path }
    return raw.hasPrefix("/") ? raw : nil
  }

  private func cachedStart(_ url: URL) -> Double? {
    if let s = startCache[url.path] { return s }
    for line in HarnessSupport.headLines(of: url, maxBytes: 16 << 10) {
      guard let row = HarnessSupport.jsonObject(line),
            let ts = HarnessSupport.parseTimestamp(row["created_at"]) else { continue }
      startCache[url.path] = ts
      return ts
    }
    return nil
  }

  private func cachedTail(_ url: URL) -> TranscriptTail {
    let m = HarnessSupport.modified(url), s = HarnessSupport.fileSize(url)
    if let c = tailCache[url.path], c.0 == m, c.1 == s { return c.2 }
    let t = parseTail(url)
    tailCache[url.path] = (m, s, t)
    return t
  }

  private func parseTail(_ url: URL) -> TranscriptTail {
    var rows: [[String: Any]] = []
    for size in [256 << 10, 2 << 20] {
      let lines = HarnessSupport.tailLines(of: url, maxBytes: size)
      rows = lines.compactMap(HarnessSupport.jsonObject)
      if !rows.isEmpty { break }
    }
    guard !rows.isEmpty else { return TranscriptTail() }

    var tail = TranscriptTail()
    for r in rows.reversed() {
      if let ts = HarnessSupport.parseTimestamp(r["created_at"]) { tail.lastTime = ts; break }
    }

    var recentFocus: String? = nil
    for r in rows.reversed() {
      guard (r["type"] as? String) == "PLANNER_RESPONSE",
            let calls = r["tool_calls"] as? [[String: Any]] else { continue }
      if let fCall = calls.last(where: { ($0["name"] as? String) == "update_focus" }),
         let args = fCall["args"] as? [String: Any],
         let focus = unquote(args["focus"] as? String) {
        recentFocus = HarnessSupport.shorten(focus, max: 56)
        break
      }
    }
    tail.recentFocus = recentFocus

    guard let last = rows.last else { return tail }
    let lastType = (last["type"] as? String ?? "").uppercased()
    let lastStatus = (last["status"] as? String ?? "").uppercased()

    if lastStatus == "ERROR" {
      tail.failed = true
      tail.state = .error
      tail.detail = HarnessSupport.shorten(last["content"] as? String)
      return tail
    }
    if lastStatus.contains("WAIT") {
      tail.state = .asking
      tail.detail = recentFocus
      return tail
    }

    if let plannerIdx = rows.lastIndex(where: { ($0["type"] as? String) == "PLANNER_RESPONSE" }) {
      let planner = rows[plannerIdx]
      let pStatus = (planner["status"] as? String ?? "").uppercased()
      let calls = planner["tool_calls"] as? [[String: Any]] ?? []
      let after = rows[(plannerIdx + 1)...]
      let hasUserAfter = after.contains { ($0["type"] as? String) == "USER_INPUT" }

      if !hasUserAfter && !calls.isEmpty {
        let completedResults = after.filter { ($0["type"] as? String) == "GENERIC" && ($0["status"] as? String)?.uppercased() == "DONE" }.count
        let runningResults = after.filter { ($0["status"] as? String)?.uppercased() == "RUNNING" }
        if completedResults < calls.count || !runningResults.isEmpty {
          let pending = Array(calls.dropFirst(min(completedResults, calls.count)))
          let activeCalls = pending.isEmpty ? calls : pending
          if let ask = activeCalls.first(where: { ($0["name"] as? String) == "ask_question" }) {
            tail.state = .asking
            tail.detail = describeAntigravityTool(ask)
            return tail
          }
          let subagentTools: Set<String> = ["invoke_subagent", "send_message", "run_workflow"]
          let meaningful = activeCalls.filter {
            let n = $0["name"] as? String ?? ""
            return n != "update_focus" && n != "update_steps"
          }
          let chosen = meaningful.last ?? activeCalls.last!
          if !meaningful.isEmpty && meaningful.allSatisfy({ subagentTools.contains($0["name"] as? String ?? "") }) {
            tail.state = .waiting
            tail.detail = describeAntigravityTool(chosen)
            return tail
          }
          tail.state = .working
          tail.detail = describeAntigravityTool(chosen)
          return tail
        }
        tail.state = .thinking
        tail.detail = recentFocus
        return tail
      }

      if !hasUserAfter && calls.isEmpty {
        tail.state = pStatus == "RUNNING" ? .thinking : .done
        tail.detail = pStatus == "RUNNING" ? recentFocus : nil
        return tail
      }
    }

    if lastType == "USER_INPUT" || lastStatus == "RUNNING" {
      tail.state = .thinking
      tail.detail = recentFocus
      return tail
    }

    tail.state = .done
    return tail
  }

  private func describeAntigravityTool(_ call: [String: Any]) -> String {
    let rawName = call["name"] as? String ?? "tool"
    let rawArgs = call["args"] as? [String: Any] ?? [:]
    var cleanArgs: [String: Any] = [:]
    for (k, v) in rawArgs {
      if let s = v as? String { cleanArgs[k] = unquote(s) ?? s }
      else { cleanArgs[k] = v }
    }
    if let summary = HarnessSupport.shorten(cleanArgs["toolSummary"] as? String, max: 48) {
      return summary
    }
    if rawName == "invoke_subagent", let role = HarnessSupport.shorten(cleanArgs["Role"] as? String, max: 48) {
      return "Subagent: \(role)"
    }
    if rawName == "update_focus", let focus = HarnessSupport.shorten(cleanArgs["focus"] as? String, max: 48) {
      return focus
    }
    if let p = cleanArgs["Path"] as? String { cleanArgs["file_path"] = p }
    if let cmd = cleanArgs["CommandLine"] as? String { cleanArgs["command"] = cmd }
    if let desc = cleanArgs["Description"] as? String { cleanArgs["description"] = desc }
    return HarnessSupport.describeTool(rawName, input: cleanArgs)
  }

  private func unquote(_ s: String?) -> String? {
    guard let s else { return nil }
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2,
       let decoded = try? JSONDecoder().decode(String.self, from: Data(t.utf8)) {
      return decoded
    }
    return t
  }

  private func nonEmpty(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}
