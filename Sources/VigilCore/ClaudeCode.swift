import Foundation

/// Claude Code. Only reads its files, configures and changes nothing:
/// ~/.claude/sessions/<pid>.json                      live sessions and their status
/// ~/.claude/projects/<folder>/<session>.jsonl          log: which tool is running now
/// ~/.claude/projects/<folder>/<session>/subagents/     subagents at any nesting level
/// ~/Library/Application Support/Claude/…/local_*.json  names and chats of the Claude app
public final class ClaudeCodeAdapter: Adapter {
  public let id = "claude-code", name = "Claude Code"
  private let home: URL, desktop: URL, keep: TimeInterval, now: () -> Double, isAlive: (Int32, Double) -> Bool, background: (Int32) -> Bool
  private let queue = DispatchQueue(label: "vigil.claude-code", qos: .utility)
  private var timer: DispatchSourceTimer?, last: [Agent]?
  private var tails: [String: (Double, Int, Tail)] = [:], paths: [String: URL] = [:], owners: [String: String] = [:], roots: [String: String?] = [:]
  private var names: [String: String] = [:] // the session name lives in a file that disappears together with the terminal
  private let fm = FileManager.default

  public init(home: URL? = nil, desktop: URL? = nil, keep: TimeInterval, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, isAlive: ((Int32, Double) -> Bool)? = nil, background: ((Int32) -> Bool)? = nil) {
    let user = FileManager.default.homeDirectoryForCurrentUser
    self.home = home ?? ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? user.appendingPathComponent(".claude")
    self.desktop = desktop ?? user.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    self.keep = keep; self.now = now; self.isAlive = isAlive ?? Self.running; self.background = background ?? Processes.background
  }

  public func start(_ emit: @escaping ([Agent]) -> Void) {
    let t = DispatchSource.makeTimerSource(queue: queue); timer = t
    t.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(200))
    t.setEventHandler { [weak self] in
      guard let self else { return }
      let list = self.scan()
      if list != self.last { self.last = list; emit(list) }
    }
    t.resume()
  }

  public func stop() { timer?.cancel(); timer = nil; queue.async { self.last = nil } }

  // MARK: sessions

  private struct Live { var pid: Int32, session: String, cwd: String, name: String?, status: String?, since: Double, started: Double, host: String? }
  private struct Chat { var local: String, title: String?, archived: Bool, prior: [String], fork: String? }

  public func scan() -> [Agent] {
    let edge = now() - keep, chats = desktopChats(); var out: [Agent] = []
    let sessions = Dictionary(chats.map { ($1.local, $0) }) { a, _ in a }, origin = { (s: String) in chats[s]?.fork.flatMap { sessions[$0] } }
    // After /clear the chat continues in a new log: the old logs are the same agent
    var seen = Set(chats.values.flatMap(\.prior)).subtracting(chats.keys)
    for s in live() where seen.insert(s.session).inserted {
      if let n = s.name { names[s.session] = n }
      let file = transcript(s.session, s.cwd), tail = file.map(self.tail) ?? Tail(), kids = crew(s.session, chats[s.session], file, from: s.started, edge: edge)
      var a = Agent(id: s.session, name: s.name ?? chats[s.session]?.title ?? tail.title ?? file.flatMap(opening) ?? untitled, state: .done, project: project(s.cwd), startedAt: s.started, alive: true)
      switch s.status {
      case "waiting": a.state = .asking; a.detail = tail.detail // what exactly is waiting for permission
      case "busy": a.state = tail.state; a.detail = tail.detail
      case "idle": a.state = tail.failed ? .error : .done
      // Old versions don't write a status: we judge by whether the log is growing
      default: if let f = file, now() - modified(f) < 20 { a.state = tail.state; a.detail = tail.detail }
      }
      // The turn is over, but subagents or a command are still running in the background
      if a.state == .done, kids.contains(where: { $0.state != .done }) { a.state = .waiting } else if a.state == .done, background(s.pid) { a.state = .waiting; a.detail = file.flatMap(awaited) }
      if a.state == .done || a.state == .error { a.endedAt = tail.last ?? s.since }
      a.fork = origin(s.session)
      a.open = s.host.map { OpenTarget(url: Self.chatURL($0)) } ?? OpenTarget(pid: s.pid)
      out.append(a); out += kids
    }
    // Closed sessions: their process is gone, but the log is fresh
    for (session, file, time) in recent(edge) where seen.insert(session).inserted {
      let chat = chats[session]; if chat?.archived == true { continue }
      let tail = self.tail(file), cwd = tail.cwd ?? "", ended = tail.last ?? time; if ended < edge { continue }
      // Service logs and chats already deleted in the app
      if chat == nil, tail.entrypoint == nil || tail.entrypoint == "claude-desktop" { continue }
      var a = Agent(id: session, name: chat?.title ?? names[session] ?? tail.title ?? opening(file) ?? untitled, state: .done, project: project(cwd), startedAt: created(file), endedAt: ended); a.fork = origin(session)
      a.open = chat.map { OpenTarget(url: Self.chatURL($0.local)) } ?? OpenTarget(run: ["claude", "--resume", session], cwd: cwd.isEmpty ? nil : cwd)
      out.append(a); out += crew(session, chat, file, from: .infinity, edge: edge)
    }
    return out
  }

  static func chatURL(_ local: String) -> String { "claude://code/continue?session=\(local)" }
  private var untitled: String { tr("Untitled") }

  private func live() -> [Live] {
    list(home.appendingPathComponent("sessions")).filter { $0.pathExtension == "json" }.compactMap { f in
      guard let d = json(f), let pid = (d["pid"] as? NSNumber)?.int32Value, let session = d["sessionId"] as? String, let cwd = d["cwd"] as? String else { return nil }
      let ms = { (k: String) in (d[k] as? NSNumber).map { $0.doubleValue / 1000 } }, updated = ms("statusUpdatedAt") ?? ms("updatedAt") ?? self.modified(f)
      guard isAlive(pid, max(updated, ms("startedAt") ?? 0)) else { return nil }
      let host = (d["hostSessionId"] as? String).flatMap { $0.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil ? $0 : nil }
      return Live(pid: pid, session: session, cwd: cwd, name: d["name"] as? String, status: d["status"] as? String, since: updated, started: ms("startedAt") ?? updated, host: host)
    }.sorted { $0.started > $1.started }
  }

  private func desktopChats() -> [String: Chat] {
    var out: [String: Chat] = [:]
    for account in list(desktop) { for org in list(account) { for f in list(org) where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
      guard let d = cachedJSON(f), let cli = d["cliSessionId"] as? String, let local = d["sessionId"] as? String else { continue }
      out[cli] = Chat(local: local, title: d["title"] as? String, archived: d["isArchived"] as? Bool ?? false, prior: d["priorCliSessionIds"] as? [String] ?? [], fork: d["forkedFromSessionId"] as? String ?? (d["spawnedFrom"] as? [String: Any])?["sessionId"] as? String)
    } } }
    return out
  }

  private func recent(_ edge: Double) -> [(String, URL, Double)] {
    list(home.appendingPathComponent("projects")).flatMap { dir in
      list(dir).filter { $0.pathExtension == "jsonl" }.compactMap { f in let t = modified(f); return t > edge ? (f.deletingPathExtension().lastPathComponent, f, t) : nil }
    }.sorted { $0.2 > $1.2 }
  }

  // MARK: subagents

  private func crew(_ session: String, _ chat: Chat?, _ file: URL?, from started: Double, edge: Double) -> [Agent] {
    let old = (chat?.prior ?? []).compactMap { transcript($0, "") }.flatMap { subagents(of: session, file: $0, from: .infinity, edge: edge) }
    return old + (file.map { subagents(of: session, file: $0, from: started, edge: edge) } ?? [])
  }

  private func subagents(of session: String, file: URL, from started: Double, edge: Double) -> [Agent] {
    let dir = file.deletingPathExtension().appendingPathComponent("subagents")
    guard let walk = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
    var found: [(key: String, log: URL, meta: [String: Any], depth: Int)] = []
    for case let f as URL in walk where f.lastPathComponent.hasSuffix(".meta.json") {
      guard let meta = cachedJSON(f) else { continue }
      let key = String(f.lastPathComponent.dropLast(".meta.json".count))
      found.append((key, f.deletingLastPathComponent().appendingPathComponent(key + ".jsonl"), meta, (meta["spawnDepth"] as? NSNumber)?.intValue ?? 1))
    }
    return found.compactMap { s in
      let time = modified(s.log), over = s.meta["finished"] as? Bool == true || time < started
      if over && time < edge { return nil }
      var a = Agent(id: "\(session)/\(s.key)", parent: session, name: s.meta["description"] as? String ?? s.meta["agentType"] as? String ?? untitled, state: .done, startedAt: created(s.log))
      if over { a.endedAt = time } else { let t = tail(s.log); a.state = t.state == .asking ? .working : t.state; a.detail = t.detail }
      // The nested one was started by the subagent whose log contains this tool call
      if s.depth > 1, let call = s.meta["toolUseId"] as? String {
        if owners[call] == nil { owners[call] = found.first { $0.depth == s.depth - 1 && contains($0.log, "\"id\":\"\(call)\"") }?.key }
        if let owner = owners[call] { a.parent = "\(session)/\(owner)" }
      }
      return a
    }
  }

  private func contains(_ f: URL, _ text: String) -> Bool { (try? Data(contentsOf: f, options: .mappedIfSafe))?.range(of: Data(text.utf8)) != nil }

  // MARK: files

  private func transcript(_ session: String, _ cwd: String) -> URL? {
    if let p = paths[session], fm.fileExists(atPath: p.path) { return p }
    let base = home.appendingPathComponent("projects"), slug = String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    for dir in [base.appendingPathComponent(slug)] + list(base) {
      let f = dir.appendingPathComponent(session + ".jsonl"); if fm.fileExists(atPath: f.path) { paths[session] = f; return f }
    }
    return nil
  }

  /// There's no name — we take the start of the person's first message
  private var openings: [String: String] = [:]
  private func opening(_ f: URL) -> String? {
    if let s = openings[f.path] { return s }
    guard let h = try? FileHandle(forReadingFrom: f), let head = try? h.read(upToCount: 256 << 10) else { return nil }; try? h.close()
    for line in head.split(separator: 10) {
      guard let d = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], d["type"] as? String == "user", d["isMeta"] as? Bool != true, let c = (d["message"] as? [String: Any])?["content"] else { continue }
      let text = (c as? String ?? (c as? [[String: Any]])?.compactMap { $0["text"] as? String }.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      // Service inserts start with a tag
      if !text.isEmpty, !text.hasPrefix("<") { let s = text.count > 60 ? String(text.prefix(59)) + "…" : text; openings[f.path] = s; return s }
    }
    return nil
  }

  private var awaits: [String: (Double, String?)] = [:]
  private func awaited(_ f: URL) -> String? { let m = modified(f); if let c = awaits[f.path], c.0 == m { return c.1 }; let s = Tail.awaited(f); awaits[f.path] = (m, s); return s }

  private func tail(_ f: URL) -> Tail {
    let m = modified(f), n = size(f); if let c = tails[f.path], c.0 == m, c.1 == n { return c.2 }
    let t = Tail.read(f); tails[f.path] = (m, n, t); return t
  }

  /// The project folder is the repository root. App temp folders and the home folder have no project
  private func project(_ cwd: String) -> String? {
    if let r = roots[cwd] { return r }
    var out: String? = nil
    if !cwd.isEmpty, cwd != fm.homeDirectoryForCurrentUser.path, !cwd.contains("/scratch-workspaces/") {
      var u = URL(fileURLWithPath: cwd.components(separatedBy: "/.claude/worktrees/")[0]); out = u.lastPathComponent
      while u.path.count > 1 { if fm.fileExists(atPath: u.appendingPathComponent(".git").path) { out = u.lastPathComponent; break }; u.deleteLastPathComponent() }
    }
    roots[cwd] = .some(out); return out
  }

  private var jsons: [String: (Double, [String: Any])] = [:]
  private func cachedJSON(_ f: URL) -> [String: Any]? {
    let m = modified(f); if let c = jsons[f.path], c.0 == m { return c.1 }
    guard let d = json(f) else { return nil }; jsons[f.path] = (m, d); return d
  }
  private func json(_ f: URL) -> [String: Any]? { (try? Data(contentsOf: f)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
  private func list(_ d: URL) -> [URL] { (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
  private func attr(_ f: URL) -> stat { var s = stat(); return stat(f.path, &s) == 0 ? s : stat() }
  private func modified(_ f: URL) -> Double { let t = attr(f).st_mtimespec; return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
  private func created(_ f: URL) -> Double { Double(attr(f).st_birthtimespec.tv_sec) }
  private func size(_ f: URL) -> Int { Int(attr(f).st_size) }

  /// A process number could have gone to another program: then that program started after the session's last record
  static func running(_ pid: Int32, _ seen: Double) -> Bool {
    var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
    return Double(info.kp_proc.p_starttime.tv_sec) <= seen + 2
  }
}
