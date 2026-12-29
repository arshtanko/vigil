import AppKit
import VigilCore

/// Demo: made-up agents live a little over a minute — they appear, start subagents, ask the person, err, fade and disappear.
/// The path is real: the scene writes files in Claude Code's format and lines for an external adapter, and then the same adapters, Store and visual take over.
/// So this is also an end-to-end check: the scene knows what should be on screen and compares.
final class Demo {
  static let fade = 10.0, keep = 14.0
  /// This is how long we give the path from file to screen: poll once a second, then an engine tick
  static let lag = 2.2

  final class Actor {
    let name: String, parent: Actor?, key: String, session: String, file: String, other: Bool
    var history: [(t: Double, state: AgentState)] = [], left: Double?, kids = 0, calls = 0, batch: String?, open: String?, closed = false, fork: Actor?
    var state: AgentState? { history.last?.state }
    init(_ name: String, _ parent: Actor?, key: String, session: String, file: String, other: Bool) { self.name = name; self.parent = parent; self.key = key; self.session = session; self.file = file; self.other = other }
  }
  private struct Node { var name: String, kids: [Node] = [], asks = false, fails = false }
  /// Session numbers that currently have a background command running. Read from the adapter stream
  private final class Busy { private let lock = NSLock(); private var pids = Set<Int32>(); func set(_ p: Int32, _ on: Bool) { lock.lock(); if on { pids.insert(p) } else { pids.remove(p) }; lock.unlock() }; func has(_ p: Int32) -> Bool { lock.lock(); defer { lock.unlock() }; return pids.contains(p) } }
  private let busy = Busy()
  private struct Chat { var project: String?, pid: Int32, host: String?, name: String }

  let engine: Engine, config: Config
  var onEnd: () -> Void = {}
  private(set) var length = 0.0, actors: [Actor] = [], opened: [String] = [], pointed: [[String: Any]] = []
  private let root: URL, fm = FileManager.default
  private var script: [(t: Double, run: () -> Void)] = [], chats: [String: Chat] = [:], hosts: [VisualHost] = [], timer: Timer?, began = 0.0, seed: UInt64 = 11, count = 0
  private(set) var asker: Actor?

  init(_ user: Config) {
    root = fm.temporaryDirectory.appendingPathComponent("vigil-demo-\(UUID().uuidString)")
    var c = user; c.keepHours = Self.keep / 3600; c.fadeMinutes = Self.fade / 60; config = c
    for d in ["claude/sessions", "claude/projects/-demo", "desktop/a/o", "other"] { try? fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
    fm.createFile(atPath: root.appendingPathComponent("other/agents.jsonl").path, contents: Data("{\"agents\":[]}\n".utf8))
    try? Data(#"{"id":"demo","name":"Another agent","command":["/usr/bin/tail","-n","1","-F","agents.jsonl"]}"#.utf8).write(to: root.appendingPathComponent("other/adapter.json"))
    let claude = ClaudeCodeAdapter(home: root.appendingPathComponent("claude"), desktop: root.appendingPathComponent("desktop"), keep: Self.keep, isAlive: { _, _ in true }, background: { [busy] in busy.has($0) })
    engine = Engine(adapters: [claude] + ((try? ProcessAdapter(dir: root.appendingPathComponent("other"), path: { "/usr/bin:/bin" })).map { [$0] } ?? []), keep: Self.keep)
    write()
  }

  func attach(_ h: VisualHost) { hosts.append(h) }
  var clock: Double { began == 0 ? 0 : ProcessInfo.processInfo.systemUptime - began }

  func start() {
    script.sort { $0.t < $1.t }; length = (script.last?.t ?? 0) + Self.keep + 5; began = ProcessInfo.processInfo.systemUptime; var next = 0
    let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      guard let self else { return }
      while next < self.script.count, self.script[next].t <= self.clock { self.script[next].run(); next += 1 }
      self.retire(); if self.clock > self.length { self.stop(); self.onEnd() }
    }
    timer = t; RunLoop.main.add(t, forMode: .common)
  }

  func stop() { timer?.invalidate(); timer = nil; script = []; try? fm.removeItem(at: root) }

  // MARK: scene

  private func write() {
    let search = """
    New search
      Build index
        Parse morphology
        Check speed
          Find bottleneck
            Compare algorithms
            Take profile
          Speed up recording
      Typing hints
        Frequent queries
        Typo correction
      Results page
    Profile redesign
      Assemble screens
        Header and avatar
        Settings
          Dark theme
          Large font
      Check accessibility
    Autotests
      Search tests
        Rare queries
        Empty response
      Profile tests
    """
    let pay = """
    Compare schemas
      Old tables
      New tables
    Migrate data
      Customers
      Invoices
        Check totals
          Find discrepancy
      Refunds
    Rollback plan
      Check the copy
    """
    let crash = """
    Server logs
      Night spike
        Repeat requests
          Who sends them ?
          How many there were
      Database errors
    Reproduce the crash !
    Write the fix
      Test on a copy
    """
    let langs = "English\nGerman\nSpanish\nJapanese\nTurkish\nKorean\nPolish\nPortuguese"
    let release = chat("Ship version 2.0", "atlas", app: true, at: 0.6, search)
    let quick = chat("Quick question", nil, app: true, at: 4, "")
    let notes = chat("Release notes", "atlas", app: false, at: 6, "Gather changes\nPick the main thing")
    let money = chat("Payments migration", "bridge", app: false, at: 9, pay, asks: true)
    let other = chat("Crash analysis", "comet", other: true, at: 5, crash)
    let words = chat("UI translation", "grove", app: true, at: 15, langs)
    for c in [release, quick, money, other, words] { at(c.end + 1.5) { self.close(c.actor) } }
    // A faded chat lights up again: the person sent one more message
    var end = notes.end + 8; let again = end; at(again) { self.prompt(notes.actor) }
    end = life(notes.actor, from: again, Self.outline("Build release\n  Sign build\n  Publish update\nWrite post"), chat: true, least: max(release.end, money.end)); at(end + 1.5) { self.close(notes.actor) }
    // A chat forked from another, and a chat waiting on a background command
    let twin = chat("Version 2.0 without the redesign", "atlas", app: true, at: 13, "", fork: release.actor), night = chat("Nightly build", "bridge", app: false, at: 11, "", waits: true)
    for c in [twin, night] { at(c.end + 1.5) { self.close(c.actor) } }
  }

  private func chat(_ name: String, _ project: String?, app: Bool = false, other: Bool = false, at t: Double, _ text: String, asks: Bool = false, waits: Bool = false, fork: Actor? = nil) -> (actor: Actor, end: Double) {
    count += 1; let n = count, session = other ? "s\(n)" : String(format: "0000000%d-0000-4000-8000-000000000000", n)
    let name = tr(name), a = Actor(name, nil, key: (other ? "demo:" : "claude-code:") + session, session: session, file: session, other: other); a.open = other ? "https://example.com/chat/\(session)" : app ? "claude://code/continue?session=local_demo\(n)" : nil
    chats[session] = Chat(project: project, pid: Int32(n), host: app ? "local_demo\(n)" : nil, name: name)
    a.fork = fork; at(t) { self.born(a) }; return (a, life(a, from: t, Self.outline(text), chat: true, asks: asks, waits: waits))
  }

  /// One agent's schedule: thought, started subagents, waited, collected the result. Returns when it finished
  private func life(_ a: Actor, from t: Double, _ kids: [Node], chat: Bool = false, asks: Bool = false, fails: Bool = false, waits: Bool = false, least: Double = 0) -> Double {
    var c = t + rnd(1.3, 2.1)
    if chat || kids.isEmpty || rnd(0, 1) < 0.4 { at(c) { self.tool(a) }; c += rnd(1.3, 2.4) }
    if !kids.isEmpty {
      var ends: [Double] = []
      for k in kids {
        count += 1; let kid = Actor(k.name, a, key: a.key.components(separatedBy: "/")[0] + "/agent-\(count)", session: a.session, file: "agent-\(count)", other: a.other); if k.asks { asker = kid }
        at(c) { self.born(kid) }; ends.append(life(kid, from: c, k.kids, asks: k.asks, fails: k.fails)); c += rnd(0.45, 1.0)
      }
      c = ends.max()! + rnd(1, 1.5); at(c) { self.tool(a) }; c += rnd(1.3, 2.3)
    } else {
      let end = max(least, t + rnd(5, 9.5)); while c < end { at(c) { self.think(a) }; c += rnd(1.2, 3.2); at(c) { self.tool(a) }; c += rnd(2, 5) }
    }
    if fails { at(c) { self.fail(a) }; c += 7; at(c) { self.think(a) }; c += 2.5; at(c) { self.tool(a) }; c += 3 }
    if asks { at(c) { self.ask(a) }; if !chat { at(c + 2.4) { self.point(a) } }; c += chat ? 6 : 8.4; at(c) { self.think(a) }; c += 2.6; at(c) { self.tool(a) }; c += 2.6 }
    if waits { at(c) { self.wait(a) }; c += 7; at(c) { self.think(a) }; c += 2.6; at(c) { self.tool(a) }; c += 2.6 }
    if chat, c < least { at(c) { self.think(a) }; c = least }
    at(c) { self.done(a) }; return c
  }

  private func at(_ t: Double, _ f: @escaping () -> Void) { script.append((t, f)) }
  private func rnd(_ a: Double, _ b: Double) -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Double((seed >> 33) & 0xFFFFFF) / Double(0xFFFFFF) }

  private static func outline(_ text: String) -> [Node] {
    var rows = text.split(separator: "\n").map { ($0.prefix { $0 == " " }.count / 2, $0.trimmingCharacters(in: .whitespaces)) }[...]
    func take(_ depth: Int) -> [Node] {
      var out: [Node] = []
      while let (d, s) = rows.first, d == depth { rows.removeFirst(); out.append(Node(name: tr(s.trimmingCharacters(in: CharacterSet(charactersIn: " ?!"))), kids: take(depth + 1), asks: s.hasSuffix("?"), fails: s.hasSuffix("!"))) }
      return out
    }
    return take(0)
  }

  // MARK: what happens to an agent — and how it looks in its files

  private static let tools: [(String, [String: Any])] = [("Bash", ["description": tr("Run tests")]), ("Read", ["file_path": "/demo/index.ts"]), ("Edit", ["file_path": "/demo/schema.sql"]), ("Grep", ["pattern": "useSession"]), ("Write", ["file_path": "/demo/README.md"]), ("WebSearch", ["query": tr("best practices")])]

  private func enter(_ a: Actor, _ s: AgentState) { a.history.append((clock, s)); if a.other { feed() } }

  private func born(_ a: Actor) {
    actors.append(a); a.history.append((clock, .thinking)); if a.other { if let p = a.parent { p.kids += 1; if p.state != .waiting { p.history.append((clock, .waiting)) } }; feed(); return }
    row(a, ["type": "user", "message": ["role": "user", "content": "Make: \(a.name)"]])
    guard let p = a.parent else {
      if let h = chats[a.session]!.host { put("desktop/a/o/\(h).json", ["sessionId": h, "cliSessionId": a.session, "title": a.name].merging(a.fork.flatMap { chats[$0.session]?.host }.map { ["forkedFromSessionId": $0] } ?? [:]) { $1 }) }
      status(a, "busy"); return
    }
    settle(p); p.kids += 1; if p.batch == nil { p.calls += 1; p.batch = "msg_\(p.file)_\(p.calls)" }
    meta(a, over: false); call(p, p.batch!, "toolu_\(a.file)", "Agent", ["description": a.name]); if p.state != .waiting { p.history.append((clock, .waiting)) }
  }

  private var held: [ObjectIdentifier: String] = [:]
  /// A reply to a tool call that is still pending
  private func settle(_ a: Actor) { if let id = held.removeValue(forKey: ObjectIdentifier(a)) { result(a, id) } }
  private func result(_ a: Actor, _ id: String) { row(a, ["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]]) }
  private func call(_ a: Actor, _ msg: String, _ id: String, _ name: String, _ input: [String: Any]) { row(a, ["type": "assistant", "message": ["id": msg, "role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]]) }

  private func tool(_ a: Actor) {
    let t = Self.tools[Int(rnd(0, Double(Self.tools.count) - 0.01))]
    if !a.other { settle(a); a.calls += 1; let id = "toolu_\(a.file)_\(a.calls)"; call(a, "msg_\(a.file)_\(a.calls)", id, t.0, t.1); held[ObjectIdentifier(a)] = id }
    enter(a, .working)
  }
  private func think(_ a: Actor) { if !a.other { busy.set(chats[a.session]!.pid, false); settle(a); if a.parent == nil { status(a, "busy") } }; enter(a, .thinking) }
  private func ask(_ a: Actor) { if !a.other { tool(a); a.history.removeLast(); status(a, "waiting") }; enter(a, .asking) }
  /// Started a command in the background and ended the turn
  private func wait(_ a: Actor) { let pid = chats[a.session]!.pid; settle(a); a.calls += 1; let id = "toolu_\(a.file)_\(a.calls)"; call(a, "msg_\(a.file)_\(a.calls)", id, "Bash", ["description": tr("Build the app"), "run_in_background": true]); result(a, id); busy.set(pid, true); status(a, "idle"); enter(a, .waiting) }
  private func fail(_ a: Actor) { enter(a, .error) }
  private func prompt(_ a: Actor) { row(a, ["type": "user", "message": ["role": "user", "content": "And also build the release"]]); a.batch = nil; status(a, "busy"); enter(a, .thinking) }

  private func done(_ a: Actor) {
    if !a.other { settle(a); a.calls += 1; row(a, ["type": "assistant", "message": ["id": "msg_\(a.file)_\(a.calls)", "role": "assistant", "content": [["type": "text", "text": "Done"]]]]); if a.parent == nil { status(a, "idle") } else { meta(a, over: true) } }
    if let p = a.parent { p.kids -= 1; if !p.other { result(p, "toolu_\(a.file)") }; if p.kids == 0 { p.batch = nil; p.history.append((clock, .thinking)) } }
    enter(a, .done)
  }
  private func close(_ a: Actor) { a.closed = true; if !a.other { try? fm.removeItem(at: root.appendingPathComponent("claude/sessions/\(chats[a.session]!.pid).json")) } else { feed() } }

  /// When an agent should vanish from the screen: its time ran out
  private func retire() {
    var news = false
    for a in actors where a.left == nil && a.state == .done && clock - a.history.last!.t > Self.keep { a.left = clock; news = news || a.other }
    if news { feed() }
  }

  // MARK: files

  private static let stamp: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
  private func log(_ a: Actor) -> String { "claude/projects/-demo/" + (a.parent == nil ? a.session : "\(a.session)/subagents/\(a.file)") + ".jsonl" }
  private func row(_ a: Actor, _ o: [String: Any]) { append(log(a), o.merging(["cwd": "/demo/\(chats[a.session]?.project ?? "")", "entrypoint": chats[a.session]?.host == nil ? "cli" : "claude-desktop", "sessionId": a.session, "timestamp": Self.stamp.string(from: Date())]) { $1 }) }
  private func append(_ path: String, _ o: [String: Any]) {
    let u = root.appendingPathComponent(path); if !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); fm.createFile(atPath: u.path, contents: nil) }
    guard let f = try? FileHandle(forWritingTo: u), let d = try? JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes) else { return }; defer { try? f.close() }
    _ = try? f.seekToEnd(); try? f.write(contentsOf: d + Data([10]))
  }
  private func put(_ path: String, _ o: [String: Any]) { let u = root.appendingPathComponent(path); try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? JSONSerialization.data(withJSONObject: o).write(to: u, options: .atomic) }
  private func meta(_ a: Actor, over: Bool) {
    var depth = 0, up = a.parent; while let p = up { depth += 1; up = p.parent }
    put("claude/projects/-demo/\(a.session)/subagents/\(a.file).meta.json", ["agentType": "general-purpose", "description": a.name, "toolUseId": "toolu_\(a.file)", "spawnDepth": depth, "finished": over])
  }
  private func status(_ a: Actor, _ s: String) {
    let c = chats[a.session]!, now = Date().timeIntervalSince1970 * 1000; if starts[a.session] == nil { starts[a.session] = now }
    var o: [String: Any] = ["pid": c.pid, "sessionId": a.session, "cwd": c.project.map { "/demo/\($0)" } ?? "", "name": c.name, "status": s, "statusUpdatedAt": now, "startedAt": starts[a.session]!]; o["hostSessionId"] = c.host
    put("claude/sessions/\(c.pid).json", o)
  }
  private var starts: [String: Double] = [:]
  private func feed() {
    let wall = Date().timeIntervalSince1970 - clock
    append("other/agents.jsonl", ["agents": actors.filter { $0.other && $0.left == nil }.map { a -> [String: Any] in
      var o: [String: Any] = ["id": String(a.key.dropFirst(5)), "name": a.name, "state": a.state!.rawValue, "startedAt": wall + a.history[0].t, "alive": a.parent == nil && !a.closed]
      o["parent"] = a.parent.map { String($0.key.dropFirst(5)) }; if a.parent == nil { o["project"] = chats[a.session]?.project; o["open"] = ["url": a.open!] }; if a.state == .done { o["endedAt"] = wall + a.history.last!.t }; if a.state == .working { o["detail"] = tr("Log search") }
      return o
    }])
  }

  // MARK: person at the screen

  /// The cursor moves up to an agent that is waiting, reads the label and clicks — with real mouse events
  private func point(_ a: Actor) {
    for h in hosts { h.view.callAsyncJavaScript(Self.hand, arguments: ["id": a.key], in: nil, in: .page) { [weak self] r in if case .success(let v) = r, let d = v as? [String: Any] { self?.pointed.append(d) } else { self?.pointed.append(["error": "\(r)"]) } } }
  }
  /// The demo doesn't open the chat, only shows that it would open
  func open(_ id: String) { opened.append(id); let name = actors.first { $0.key == id }?.name ?? "?"; for h in hosts { h.view.callAsyncJavaScript("vigil.say(s, 3200)", arguments: ["s": tr("Would open: {0}", name)], in: nil, in: .page, completionHandler: nil) } }

  private static let hand = """
  const el = document.createElement('div'); el.style.cssText = 'position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none;transition:opacity .3s;opacity:0;filter:drop-shadow(0 2px 4px rgba(0,0,0,.45))';
  el.innerHTML = '<svg width="26" height="26" viewBox="0 0 24 24"><path d="M5 2.5v17l4.6-4.2 2.9 6.4 2.8-1.3-2.9-6.2 6.3-.5z" fill="#fff" stroke="#14181d" stroke-width="1.3" stroke-linejoin="round"/></svg>'; document.body.append(el);
  const frame = () => new Promise((f) => requestAnimationFrame(f)), wait = async (ms) => { const t = performance.now() + ms; while (performance.now() < t) { await frame(); follow(); } }, on = document.querySelector('canvas') || document.body;
  const fire = (t, C = PointerEvent) => on.dispatchEvent(new C(t, { clientX: x, clientY: y, bubbles: true })), move = (a, b) => { x = a; y = b; el.style.transform = `translate(${x - 5}px,${y - 3}px)`; fire('pointermove'); };
  let x = innerWidth * .62, y = innerHeight * .97, to = vigil.find(id), seen = performance.now(); if (!to) { el.remove(); return { error: 'hit() does not find the agent' }; }
  // The camera drifts, so we re-find the target from time to time
  const follow = () => { if (performance.now() - seen > 400) { seen = performance.now(); to = vigil.find(id) || to; } move(x + (to.x - x) * .25, y + (to.y - y) * .25); };
  el.style.opacity = 1; const x0 = x, y0 = y, t0 = performance.now(), T = 1500;
  for (let k = 0; k < 1;) { await frame(); k = Math.min(1, (performance.now() - t0) / T); if (performance.now() - seen > 400) { seen = performance.now(); to = vigil.find(id) || to; } const e = k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2; move(x0 + (to.x - x0) * e + Math.sin(k * Math.PI) * 50, y0 + (to.y - y0) * e); }
  await wait(2000); const cursor = document.documentElement.style.cursor; el.firstChild.style.transition = 'transform .12s'; el.firstChild.style.transform = 'scale(.8)'; await wait(140); fire('pointerdown'); fire('pointerup'); fire('click', MouseEvent); el.firstChild.style.transform = '';
  await wait(1300); el.style.opacity = 0; await wait(320); el.remove(); document.dispatchEvent(new PointerEvent('pointerleave')); return { cursor };
  """
}
