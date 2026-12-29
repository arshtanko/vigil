import Foundation

/// Aider CLI adapter.
/// Detects running aider processes (by executable/python invocation) and reads <cwd>/.aider.chat.history.md
/// to determine session name, project, activity state, and timestamps. Remembers recently seen repos so
/// finished Aider sessions fade out smoothly after exit. Strictly read-only.
public final class AiderAdapter: PollingAdapter {
  private let liveProcs: () -> [Processes.Entry]
  private var knownRepos: [String: (startedAt: Double, name: String?)] = [:]

  public init(knownRepos: [String] = [], keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, liveProcs: (() -> [Processes.Entry])? = nil) {
    self.liveProcs = liveProcs ?? {
      Processes.matching { args in
        Processes.isTool(args, names: ["aider"])
      }
    }
    let t = now()
    for r in knownRepos { self.knownRepos[r] = (t, nil) }
    super.init(id: "aider", name: "Aider", keep: keep, now: now)
  }

  public override func scan() -> [Agent] {
    let current = now(), edge = current - keep
    let procs = liveProcs()
    var activeByCwd: [String: Processes.Entry] = [:]

    for p in procs {
      guard let cwd = p.cwd, !cwd.isEmpty else { continue }
      let norm = URL(fileURLWithPath: cwd).standardizedFileURL.path
      activeByCwd[norm] = p
      if knownRepos[norm] == nil { knownRepos[norm] = (current, nil) }
    }

    guard !knownRepos.isEmpty else { return [] }
    let fm = FileManager.default
    var out: [Agent] = []
    var stale: [String] = []

    for (cwd, info) in knownRepos {
      let proc = activeByCwd[cwd]
      let historyURL = URL(fileURLWithPath: cwd).appendingPathComponent(".aider.chat.history.md")
      let hasHistory = fm.fileExists(atPath: historyURL.path)
      let parsed = hasHistory ? parseHistory(historyURL) : HistoryTail()
      let mod = hasHistory ? HarnessSupport.modified(historyURL) : info.startedAt
      let lastTime = parsed.lastTime ?? mod
      let started = parsed.sessionStartedAt ?? info.startedAt
      let name = parsed.firstPrompt ?? info.name ?? HarnessSupport.project(from: cwd) ?? HarnessSupport.untitled

      if proc == nil && lastTime < edge {
        stale.append(cwd)
        continue
      }

      var state: AgentState = .done
      var detail: String? = nil
      if let p = proc {
        // If history was just written with a user prompt and no assistant answer yet, or file is actively streaming
        if parsed.awaitingReply && (current - mod < 120) {
          state = .thinking
        } else if current - mod < 6 {
          state = .working
          detail = "Editing files"
        } else {
          state = .done
        }
        knownRepos[cwd] = (started, name)
        out.append(Agent(
          id: cwd,
          name: name,
          state: state,
          detail: detail,
          project: HarnessSupport.project(from: cwd),
          startedAt: started,
          endedAt: state == .done ? lastTime : nil,
          alive: true,
          open: OpenTarget(pid: p.pid)
        ))
      } else {
        out.append(Agent(
          id: cwd,
          name: name,
          state: .done,
          project: HarnessSupport.project(from: cwd),
          startedAt: started,
          endedAt: lastTime,
          alive: nil,
          open: OpenTarget(run: ["aider", "--restore-chat-history"], cwd: cwd)
        ))
      }
    }

    for k in stale { knownRepos.removeValue(forKey: k) }
    return out
  }

  private struct HistoryTail {
    var sessionStartedAt: Double?
    var lastTime: Double?
    var firstPrompt: String?
    var awaitingReply: Bool = false
  }

  private func parseHistory(_ url: URL) -> HistoryTail {
    let lines = HarnessSupport.tailLines(of: url, maxBytes: 128 << 10)
      .compactMap { String(data: $0, encoding: .utf8) }
    guard !lines.isEmpty else { return HistoryTail() }

    // Find the start of the most recent "# aider chat started at YYYY-MM-DD HH:MM:SS" block
    let startIdx = lines.lastIndex(where: { $0.hasPrefix("# aider chat started at ") }) ?? 0
    let slice = lines[startIdx...]
    var out = HistoryTail()

    if lines[startIdx].hasPrefix("# aider chat started at ") {
      let stamp = String(lines[startIdx].dropFirst("# aider chat started at ".count)).trimmingCharacters(in: .whitespaces)
      out.sessionStartedAt = parseLocalTimestamp(stamp)
    }

    var lastSection = ""
    for line in slice {
      let t = line.trimmingCharacters(in: .whitespaces)
      if t.hasPrefix("#### ") {
        let prompt = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if !prompt.isEmpty && !prompt.hasPrefix("/") {
          if out.firstPrompt == nil { out.firstPrompt = HarnessSupport.shorten(prompt) }
          lastSection = "user"
        }
      } else if !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix("> ") {
        if lastSection == "user" { lastSection = "assistant" }
      }
    }
    out.awaitingReply = (lastSection == "user")
    out.lastTime = HarnessSupport.modified(url)
    return out
  }

  private static let localDate: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
  }()

  private func parseLocalTimestamp(_ s: String) -> Double? {
    Self.localDate.date(from: s)?.timeIntervalSince1970
  }
}
