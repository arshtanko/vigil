import Foundation

/// GitHub Copilot CLI adapter.
/// Reads ~/.copilot/session-state/<uuid>/events.jsonl + workspace.yaml (and legacy <uuid>.jsonl).
/// Tracks turns, tool executions, subagents, and permission requests. Strictly read-only.
public final class CopilotCLIAdapter: PollingAdapter {
  private let sessionRoot: URL
  private let liveProcs: () -> [Processes.Entry]

  public init(sessionRoot: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    let env = ProcessInfo.processInfo.environment
    let base = env["COPILOT_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot")
    self.sessionRoot = sessionRoot ?? base.appendingPathComponent("session-state")
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["copilot", "github-copilot-cli"])
      }
    }
    super.init(id: "copilot-cli", name: "Copilot CLI", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: sessionRoot.path) else { return [] }

    let current = now(), edge = current - keep
    var targets: [(id: String, events: URL, workspace: URL?)] = []

    for item in HarnessSupport.list(sessionRoot) {
      if item.hasDirectoryPath {
        let ev = item.appendingPathComponent("events.jsonl")
        guard fm.fileExists(atPath: ev.path), HarnessSupport.modified(ev) >= edge - 60 else { continue }
        let ws = item.appendingPathComponent("workspace.yaml")
        targets.append((item.lastPathComponent, ev, fm.fileExists(atPath: ws.path) ? ws : nil))
      } else if item.pathExtension == "jsonl" {
        guard HarnessSupport.modified(item) >= edge - 60 else { continue }
        targets.append((item.deletingPathExtension().lastPathComponent, item, nil))
      }
    }

    guard !targets.isEmpty else { return [] }
    let procs = liveProcs(), hasLive = !procs.isEmpty
    var out: [Agent] = []

    for t in targets {
      let ws = t.workspace.map(parseWorkspaceYAML) ?? WorkspaceInfo()
      let parsed = parseEvents(t.events, fallbackId: t.id)
      let cwd = ws.cwd ?? parsed.cwd
      let lastTime = parsed.lastTime ?? HarnessSupport.modified(t.events)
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
      let name = ws.summary ?? parsed.title ?? HarnessSupport.untitled

      var subs: [Agent] = []
      for sub in parsed.subagents {
        var subState = sub.state
        if !hasLive && subState != .done && subState != .error { subState = .done }
        let subEnd = sub.endedAt ?? lastTime
        if (subState == .done || subState == .error) && subEnd < edge { continue }
        subs.append(Agent(
          id: "\(parsed.id)/\(sub.id)",
          parent: parsed.id,
          name: sub.name,
          state: subState,
          detail: subState == .done ? nil : sub.detail,
          startedAt: sub.startedAt ?? parsed.startedAt,
          endedAt: (subState == .done || subState == .error) ? subEnd : nil
        ))
      }

      if state == .done && subs.contains(where: { $0.state != .done && $0.state != .error }) {
        state = .waiting
      }

      out.append(Agent(
        id: parsed.id,
        name: name,
        state: state,
        detail: detail,
        project: HarnessSupport.project(from: cwd) ?? ws.repository,
        startedAt: parsed.startedAt ?? HarnessSupport.created(t.events),
        endedAt: (state == .done || state == .error) ? lastTime : nil,
        alive: alive ? true : nil,
        open: matched.map { OpenTarget(pid: $0.pid) } ?? OpenTarget(run: ["copilot", "--resume", parsed.id], cwd: cwd)
      ))
      out += subs
    }
    return out
  }

  private struct WorkspaceInfo {
    var cwd: String?
    var repository: String?
    var summary: String?
  }

  private func parseWorkspaceYAML(_ url: URL) -> WorkspaceInfo {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return WorkspaceInfo() }
    var info = WorkspaceInfo()
    for rawLine in text.split(separator: "\n") {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty || line.hasPrefix("#") { continue }
      guard let sep = line.firstIndex(of: ":") else { continue }
      let key = line[..<sep].trimmingCharacters(in: .whitespaces)
      var val = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
      if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
        val = String(val.dropFirst().dropLast())
      }
      if val.isEmpty { continue }
      switch key {
      case "cwd": info.cwd = val
      case "repository": info.repository = val.split(separator: "/").last.map(String.init) ?? val
      case "summary", "title", "name": info.summary = HarnessSupport.shorten(val)
      default: break
      }
    }
    return info
  }

  private struct SubagentInfo {
    var id: String
    var name: String
    var state: AgentState
    var detail: String?
    var startedAt: Double?
    var endedAt: Double?
  }

  private struct EventSummary {
    var id: String
    var cwd: String?
    var title: String?
    var startedAt: Double?
    var lastTime: Double?
    var state: AgentState
    var detail: String?
    var subagents: [SubagentInfo]
  }

  private func parseEvents(_ url: URL, fallbackId: String) -> EventSummary {
    let head = HarnessSupport.headLines(of: url, maxBytes: 32 << 10)
    let tail = HarnessSupport.tailLines(of: url, maxBytes: 256 << 10)

    var id = fallbackId
    var cwd: String?
    var title: String?
    var startedAt: Double?

    for line in head {
      guard let row = HarnessSupport.jsonObject(line), let type = row["type"] as? String else { continue }
      let data = row["data"] as? [String: Any] ?? [:]
      if type == "session.start" {
        if let s = data["sessionId"] as? String, !s.isEmpty { id = s }
        if let ctx = data["context"] as? [String: Any], let c = ctx["cwd"] as? String { cwd = c }
        else if let c = data["cwd"] as? String { cwd = c }
        startedAt = HarnessSupport.parseTimestamp(row["timestamp"])
      } else if type == "user.message", title == nil {
        title = HarnessSupport.shorten(data["content"] as? String ?? data["prompt"] as? String ?? data["text"] as? String)
      }
      if startedAt != nil && title != nil { break }
    }

    var state: AgentState = .done
    var detail: String? = nil
    var lastTime: Double? = startedAt
    var pendingTools: [(id: String, name: String, args: [String: Any])] = []
    var pendingAsk: String? = nil
    var subs: [String: SubagentInfo] = [:]

    for line in tail {
      guard let row = HarnessSupport.jsonObject(line), let type = row["type"] as? String else { continue }
      let data = row["data"] as? [String: Any] ?? [:]
      let ts = HarnessSupport.parseTimestamp(row["timestamp"])
      if let ts { lastTime = ts }

      switch type {
      case "user.message":
        if title == nil { title = HarnessSupport.shorten(data["content"] as? String ?? data["prompt"] as? String) }
        state = .thinking; detail = nil; pendingAsk = nil; pendingTools.removeAll()
      case "assistant.turn_start":
        state = .thinking; detail = nil; pendingAsk = nil
      case "tool.execution_start":
        pendingAsk = nil
        let cid = data["toolCallId"] as? String ?? UUID().uuidString
        let name = data["toolName"] as? String ?? data["name"] as? String ?? "tool"
        let args = (data["arguments"] as? [String: Any]) ?? HarnessSupport.jsonObject(data["arguments"] as? String) ?? [:]
        pendingTools.append((cid, name, args))
      case "tool.execution_complete":
        let cid = data["toolCallId"] as? String ?? ""
        pendingTools.removeAll { $0.id == cid }
        pendingAsk = nil
      case "permission.requested", "user_input.requested":
        let tool = data["toolName"] as? String ?? data["kind"] as? String ?? "Permission"
        let desc = HarnessSupport.shorten(data["command"] as? String ?? data["message"] as? String ?? data["question"] as? String, max: 48)
        pendingAsk = desc.map { "\(tool): \($0)" } ?? tool
      case "permission.resolved", "user_input.resolved":
        pendingAsk = nil
      case "subagent.started":
        let sid = data["subagentId"] as? String ?? data["toolCallId"] as? String ?? row["id"] as? String ?? UUID().uuidString
        let sname = HarnessSupport.shorten(data["description"] as? String ?? data["name"] as? String ?? data["agentName"] as? String) ?? HarnessSupport.untitled
        subs[sid] = SubagentInfo(id: sid, name: sname, state: .working, detail: HarnessSupport.shorten(data["agentType"] as? String), startedAt: ts, endedAt: nil)
      case "subagent.completed", "subagent.failed":
        let sid = data["subagentId"] as? String ?? data["toolCallId"] as? String ?? ""
        if var s = subs[sid] {
          s.state = type == "subagent.failed" ? .error : .done
          s.endedAt = ts
          subs[sid] = s
        }
      case "assistant.turn_end", "session.idle", "session.task_complete", "session.shutdown":
        pendingTools.removeAll(); pendingAsk = nil; state = .done; detail = nil
      case "session.error":
        pendingTools.removeAll(); pendingAsk = nil; state = .error
        detail = HarnessSupport.shorten(data["message"] as? String ?? data["error"] as? String)
      default: break
      }
    }

    if let ask = pendingAsk {
      state = .asking; detail = ask
    } else if let tool = pendingTools.last {
      let agentTools: Set<String> = ["task", "agent", "subagent", "delegate"]
      state = pendingTools.allSatisfy { agentTools.contains($0.name.lowercased()) } ? .waiting : .working
      detail = HarnessSupport.describeTool(tool.name, input: tool.args)
    }

    return EventSummary(id: id, cwd: cwd, title: title, startedAt: startedAt, lastTime: lastTime, state: state, detail: detail, subagents: Array(subs.values))
  }
}
