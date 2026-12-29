import Foundation

/// Cline and Roo Code adapter (VS Code, VS Code Insiders, Cursor extensions, and Cline CLI).
/// Reads tasks/<task-id>/ui_messages.json and task_metadata.json (plus Roo taskHistory for subagent trees).
/// Strictly read-only.
public final class ClineAdapter: PollingAdapter {
  public enum Variant {
    case cline
    case rooCode

    var id: String { self == .cline ? "cline" : "roo-code" }
    var name: String { self == .cline ? "Cline" : "Roo Code" }
    var extensionId: String { self == .cline ? "saoudrizwan.claude-dev" : "rooveterinaryinc.roo-cline" }
  }

  public struct Source {
    public var tasksDir: URL
    public var urlScheme: String?  // "vscode", "vscode-insiders", "cursor", or nil for CLI
    public var procMatch: String   // substring to verify host app / CLI is alive
    public init(tasksDir: URL, urlScheme: String?, procMatch: String) {
      self.tasksDir = tasksDir; self.urlScheme = urlScheme; self.procMatch = procMatch
    }
  }

  private let variant: Variant
  private let sources: [Source]
  private let liveProcs: () -> [Processes.Entry]

  public init(variant: Variant, sources: [Source]? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    self.variant = variant
    let user = FileManager.default.homeDirectoryForCurrentUser
    let appSup = user.appendingPathComponent("Library/Application Support")
    let ext = variant.extensionId
    var defaults: [Source] = [
      Source(tasksDir: appSup.appendingPathComponent("Code/User/globalStorage/\(ext)/tasks"), urlScheme: "vscode", procMatch: "Visual Studio Code.app"),
      Source(tasksDir: appSup.appendingPathComponent("Code - Insiders/User/globalStorage/\(ext)/tasks"), urlScheme: "vscode-insiders", procMatch: "Visual Studio Code - Insiders.app"),
      Source(tasksDir: appSup.appendingPathComponent("Cursor/User/globalStorage/\(ext)/tasks"), urlScheme: "cursor", procMatch: "Cursor.app"),
    ]
    if variant == .cline {
      defaults.append(Source(tasksDir: user.appendingPathComponent(".cline/data/tasks"), urlScheme: nil, procMatch: "cline"))
    }
    self.sources = sources ?? defaults
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        args.contains("Visual Studio Code") || args.contains("Cursor.app") || Processes.isTool(args, names: ["cline"])
      }
    }
    super.init(id: variant.id, name: variant.name, keep: keep, now: now)
  }

  private struct TaskRecord {
    var id: String
    var parentId: String?
    var cwd: String?
    var name: String
    var state: AgentState
    var detail: String?
    var startedAt: Double
    var lastTime: Double
    var alive: Bool
    var open: OpenTarget?
  }

  public override func scan() -> [Agent] {
    let fm = FileManager.default
    let existing = sources.filter { fm.fileExists(atPath: $0.tasksDir.path) }
    guard !existing.isEmpty else { return [] }

    let current = now(), edge = current - keep
    let procs = liveProcs()
    var records: [TaskRecord] = []

    for src in existing {
      let hostAlive = procs.contains { $0.args.contains(src.procMatch) || (src.urlScheme == nil && Processes.isTool($0.args, names: ["cline"])) }
      let history = loadHistoryMeta(for: src.tasksDir)
      var taskDirs: [(URL, Double)] = []
      for dir in HarnessSupport.list(src.tasksDir) {
        let uiFile = dir.appendingPathComponent("ui_messages.json")
        guard fm.fileExists(atPath: uiFile.path) else { continue }
        let mod = HarnessSupport.modified(uiFile)
        if mod >= edge - 60 { taskDirs.append((dir, mod)) }
      }
      taskDirs.sort { $0.1 > $1.1 }

      for (index, pair) in taskDirs.prefix(150).enumerated() {
        let dir = pair.0
        let id = dir.lastPathComponent
        let uiFile = dir.appendingPathComponent("ui_messages.json")
        guard let msgs = HarnessSupport.jsonFile(uiFile) as? [[String: Any]], !msgs.isEmpty else { continue }

        let meta = HarnessSupport.jsonFile(dir.appendingPathComponent("task_metadata.json")) as? [String: Any] ?? [:]
        let hist = history[id] ?? [:]
        let parentId = nonEmpty(meta["parentTaskId"] as? String) ?? nonEmpty(hist["parentTaskId"] as? String)
        let cwd = nonEmpty(meta["workspace"] as? String) ?? nonEmpty(meta["cwd"] as? String) ?? nonEmpty(hist["workspace"] as? String)

        let started = HarnessSupport.parseTimestamp(msgs.first?["ts"]) ?? HarnessSupport.created(uiFile)
        let lastTime = msgs.reversed().compactMap { HarnessSupport.parseTimestamp($0["ts"]) }.first ?? pair.1
        let firstTaskMsg = msgs.first { ($0["type"] as? String) == "say" && ($0["say"] as? String) == "task" } ?? msgs.first
        let name = HarnessSupport.shorten(firstTaskMsg?["text"] as? String) ?? HarnessSupport.shorten(hist["task"] as? String) ?? HarnessSupport.untitled

        // Only the most recently touched tasks can truly be awaiting user approval in an IDE sidebar
        let mayAsk = hostAlive && (index < 3 || current - lastTime < 300)
        var (state, detail) = evaluate(messages: msgs, hostAlive: hostAlive, mayAsk: mayAsk, current: current, lastTime: lastTime)
        if !hostAlive && state != .done && state != .error { state = .done; detail = nil }

        if (state == .done || state == .error) && lastTime < edge { continue }

        let open: OpenTarget?
        if parentId != nil {
          open = nil
        } else if let scheme = src.urlScheme {
          if let cwd, let enc = cwd.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            open = OpenTarget(url: "\(scheme)://file\(enc)")
          } else {
            open = OpenTarget(url: "\(scheme)://")
          }
        } else {
          let cliProc = HarnessSupport.matchProcess(procs.filter { Processes.isTool($0.args, names: ["cline"]) }, sessionId: id, cwd: cwd)
          open = cliProc.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["cline", "task", "open", id], cwd: cwd)
        }

        records.append(TaskRecord(
          id: id,
          parentId: parentId,
          cwd: cwd,
          name: name,
          state: state,
          detail: detail,
          startedAt: started,
          lastTime: lastTime,
          alive: hostAlive && (state != .done || current - lastTime < 1800),
          open: open
        ))
      }
    }

    // Deduplicate by id (preferring active / most recent)
    var unique: [String: TaskRecord] = [:]
    for r in records {
      if let prev = unique[r.id], prev.lastTime >= r.lastTime { continue }
      unique[r.id] = r
    }

    var out = unique.values.map { r in
      Agent(
        id: r.id,
        parent: r.parentId,
        name: r.name,
        state: r.state,
        detail: r.detail,
        project: r.parentId == nil ? HarnessSupport.project(from: r.cwd) : nil,
        startedAt: r.startedAt,
        endedAt: (r.state == .done || r.state == .error) ? r.lastTime : nil,
        alive: r.alive ? true : nil,
        open: r.open
      )
    }

    let activeParents = Set(out.compactMap { $0.state != .done && $0.state != .error ? $0.parent : nil })
    for i in out.indices where out[i].state == .done && activeParents.contains(out[i].id) {
      out[i].state = .waiting; out[i].endedAt = nil
    }
    return out
  }

  private func loadHistoryMeta(for tasksDir: URL) -> [String: [String: Any]] {
    let base = tasksDir.deletingLastPathComponent()
    let candidates = [
      base.appendingPathComponent("state/taskHistory.json"),
      base.appendingPathComponent("settings/taskHistory.json"),
    ]
    for f in candidates {
      guard let arr = HarnessSupport.jsonFile(f) as? [[String: Any]] else { continue }
      var map: [String: [String: Any]] = [:]
      for item in arr {
        if let id = item["id"] as? String { map[id] = item }
      }
      return map
    }
    return [:]
  }

  private func evaluate(messages: [[String: Any]], hostAlive: Bool, mayAsk: Bool, current: Double, lastTime: Double) -> (AgentState, String?) {
    guard let last = messages.last else { return (.done, nil) }
    let type = (last["type"] as? String ?? "").lowercased()
    let partial = (last["partial"] as? Bool) == true
    let text = last["text"] as? String

    if type == "ask" {
      let ask = (last["ask"] as? String ?? "").lowercased()
      switch ask {
      // Cline and Roo end completed tasks with ask: "completion_result" — that is DONE, not asking
      case "completion_result", "resume_task", "resume_completed_task":
        return (.done, nil)
      case "api_req_failed":
        return (.error, HarnessSupport.shorten(text))
      case "command_output":
        return hostAlive && (partial || current - lastTime < 120) ? (.working, "Command output") : (.done, nil)
      case "followup", "command", "tool", "browser_action_launch", "use_mcp_server", "plan_mode_respond", "mistake_limit_reached", "auto_approval_max_req_reached":
        guard mayAsk else { return (.done, nil) }
        return (.asking, describeAsk(ask, text: text))
      default:
        return (.done, nil)
      }
    }

    if type == "say" {
      let say = (last["say"] as? String ?? "").lowercased()
      switch say {
      case "completion_result":
        return (.done, nil)
      case "error", "diff_error", "clineignore_error":
        return (.error, HarnessSupport.shorten(text))
      case "command", "command_output", "tool", "browser_action", "mcp_server_request_started":
        guard hostAlive && (partial || current - lastTime < 60) else { return (.done, nil) }
        return (.working, describeAsk(say, text: text))
      case "subtask_result":
        return hostAlive && (partial || current - lastTime < 60) ? (.thinking, nil) : (.done, nil)
      case "reasoning", "api_req_started", "text", "task", "user_feedback":
        guard hostAlive && (partial || current - lastTime < 45) else { return (.done, nil) }
        return (.thinking, nil)
      default:
        return (.done, nil)
      }
    }

    return (.done, nil)
  }

  private func describeAsk(_ kind: String, text: String?) -> String? {
    if let obj = HarnessSupport.jsonObject(text) {
      if let tool = obj["tool"] as? String {
        if let path = obj["path"] as? String, !path.isEmpty {
          return "\(tool): \((path as NSString).lastPathComponent)"
        }
        return tool
      }
      if let question = HarnessSupport.shorten(obj["question"] as? String, max: 52) {
        return question
      }
      if let server = obj["serverName"] as? String, let tool = obj["toolName"] as? String {
        return "\(server): \(tool)"
      }
    }
    if let s = HarnessSupport.shorten(text, max: 52) {
      return kind == "command" ? "Command: \(s)" : s
    }
    return kind
  }

  private func nonEmpty(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}
