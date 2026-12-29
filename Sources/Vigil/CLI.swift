import AppKit
import WebKit
import VigilCore

/// Commands for those who make visuals and adapters — people and their agents
final class CLI {
  static let help = """
  vigil                                   launch the app
  vigil show                              open or close the running app's screen
  vigil agents [--json]                   who is working now
  vigil demo [--visual id]                made-up agents on full screen, Esc — close
  vigil demo --check [--out f.mp4]        same off-screen: check each step and record a video
  vigil visuals                           which visuals exist
  vigil guide                             the guide: how to make a visual and connect an agent

  vigil new visual <id>                   template for your own visual
  vigil new adapter <id>                  template for an adapter for another agent
  vigil check <id or folder>              check a visual or adapter
  vigil preview <id or folder> [--agents 150] [--port 4180] [--no-open]
  vigil shot <id or folder> --out f.png [--agents 150 | --live] [--size 1440x900] [--after 4]
  """
  private let library = Library(); private var args: [String], keep: [Any] = [], stage: Stage?
  init(_ args: [String]) { self.args = args }

  func run() -> Never {
    let name = args.isEmpty ? "help" : args.removeFirst()
    do {
      switch name {
      case "show": DistributedNotificationCenter.default().postNotificationName(App.show, object: nil, userInfo: nil, deliverImmediately: true); exit(0)
      case "agents": agents()
      case "visuals": for v in library.visuals() { print(v.id, "—", v.name, v.own ? tr("(own)") : "") }; exit(0)
      case "guide": print("# " + library.resources.path + "/AGENTS.md\n"); print(try String(contentsOf: library.resources.appendingPathComponent("AGENTS.md"), encoding: .utf8)); exit(0)
      case "new": try create()
      case "check": try check()
      case "preview": try preview()
      case "shot": try shot()
      case "demo": try play()
      case "help", "--help", "-h": print(tr(Self.help)); exit(0)
      default: throw Problem(tr("No command “{0}”.\n\n", name) + tr(Self.help))
      }
    } catch { fail("\(error)") }
    NSApplication.shared.setActivationPolicy(name == "demo" ? .accessory : .prohibited); NSApplication.shared.run(); exit(0)
  }

  private func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
  private func option(_ k: String) -> String? { guard let i = args.firstIndex(of: k), i + 1 < args.count else { return nil }; let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v }
  private func flag(_ k: String) -> Bool { guard let i = args.firstIndex(of: k) else { return false }; args.remove(at: i); return true }
  private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

  private func folder(_ what: String) throws -> URL {
    guard let a = args.first else { throw Problem(tr("Specify an id or folder: vigil {0} <id or folder>", what)) }
    let u = URL(fileURLWithPath: a).standardizedFileURL; if FileManager.default.fileExists(atPath: u.path), a.contains("/") || !Library.isID(a) || library.visuals().allSatisfy({ $0.id != a }) { return u }
    if let v = library.visuals().first(where: { $0.id == a }) { return v.dir }
    let own = library.user.appendingPathComponent("adapters/\(a)"); if FileManager.default.fileExists(atPath: own.path) { return own }
    throw Problem(tr("Couldn't find “{0}”: no such folder, visual, or adapter", a))
  }

  private func agents() {
    let json = flag("--json"), e = Engine(library: library, config: Config(library.user.appendingPathComponent("config.json")), log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }); keep.append(e); e.start()
    after(2.5) {
      let all = e.store.all; e.stop()
      if json { print(String(decoding: try! JSONSerialization.data(withJSONObject: all.map(e.store.json), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)) } else { self.tree(all.map(\.agent)) }
      exit(0)
    }
  }

  private func tree(_ all: [Agent]) {
    let ids = Set(all.map(\.id)), kids = Dictionary(grouping: all) { $0.parent.flatMap { ids.contains($0) ? $0 : nil } ?? "" }
    func show(_ p: String, _ pad: String) { for a in kids[p] ?? [] { print(pad + "• " + a.name + "  [" + a.state.rawValue + "]" + (a.project.map { "  " + $0 } ?? "") + (a.detail.map { "  · " + $0 } ?? "")); show(a.id, pad + "   ") } }
    print(tr("{0} agents", all.count)); show("", "")
  }

  private func create() throws {
    guard args.count == 2, ["visual", "adapter"].contains(args[0]), Library.isID(args[1]) else { throw Problem(tr("vigil new visual <id> or vigil new adapter <id>. The id uses lowercase Latin letters, digits and hyphens")) }
    let to = library.user.appendingPathComponent("\(args[0])s/\(args[1])"), fm = FileManager.default
    guard !fm.fileExists(atPath: to.path) else { throw Problem(tr("Already exists: {0}", to.path)) }
    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: library.resources.appendingPathComponent("templates/\(args[0])"), to: to)
    let m = to.appendingPathComponent("\(args[0]).json"); try String(contentsOf: m, encoding: .utf8).replacingOccurrences(of: "\"template\"", with: "\"\(args[1])\"").write(to: m, atomically: true, encoding: .utf8)
    print(to.path + tr("\n\nHow to: {0}\nCheck: vigil check {1}", library.resources.appendingPathComponent("AGENTS.md").path, args[1])); exit(0)
  }

  private func preview() throws {
    let n = option("--agents") ?? "150", port = UInt16(option("--port") ?? "4180") ?? 4180, quiet = flag("--no-open"), v = try Library.visual(at: folder("preview"))
    let p = try Preview(library: library, visual: v, port: port); keep.append(p)
    p.start({ got in let u = "http://127.0.0.1:\(got)/visuals/\(v.id)/index.html?agents=\(n)"; print(u); fflush(stdout); if !quiet { NSWorkspace.shared.open(URL(string: u)!) } }, failed: { self.fail(tr("Couldn't use port {0}: {1}", port, $0)) })
  }

  /// A page in a window off-screen. Frames go by timer: the system doesn't give them to invisible windows
  private func offscreen(_ v: Library.Visual, _ size: NSSize, _ query: [String: String]) -> VisualHost {
    let frame = NSRect(x: -30000, y: -30000, width: size.width, height: size.height), w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false), h = VisualHost(library: library, visual: v, frame: NSRect(origin: .zero, size: size))
    w.contentView = h.view; w.orderBack(nil); keep += [w, h]; h.load(query: query.merging(["shot": "1"]) { $1 }); return h
  }

  private func play() throws {
    var config = Config(library.user.appendingPathComponent("config.json")); if let v = option("--visual") { config.visual = v }
    let out = option("--out"), all = library.visuals(); guard let v = all.first(where: { $0.id == config.visual }) else { throw Problem(tr("No visual “{0}”", config.visual)) }
    let demo = Demo(config); keep.append(demo)
    guard flag("--check") || out != nil else {
      let s = Stage(library: library); stage = s; s.onClosed = { exit(0) }; DispatchQueue.main.async { s.open(config, demo: demo) }; return
    }
    let size = NSSize(width: 1440, height: 900), w = Backstage(size), h = VisualHost(library: library, visual: v, frame: NSRect(origin: .zero, size: size)), test = DemoCheck(demo), e = demo.engine
    final class Run { var target: String?, film: Film?, busy = false, started = false, fps: Double? }; let run = Run()
    let nap = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Vigil demo"); keep += [w, h, nap]
    w.contentView = h.view; w.backgroundColor = NSColor(hex: v.background); w.orderFrontRegardless(); demo.attach(h); h.onError = { test.fail(tr("visual: {0}", $0)) }
    h.onOpen = { id in run.target = e.store.target(for: id)?.url; demo.open(id) }
    e.onChange = { [unowned h] c in if h.ready { h.send(["set": c.changed.map(e.store.json), "gone": c.gone]) } }
    let watch = Timer(timeInterval: 0.25, repeats: true) { [unowned h] _ in
      guard run.started, !run.busy else { return }; run.busy = true; let t = demo.clock
      h.view.callAsyncJavaScript("return vigil.agents.map(({ id, state, parent, fork, name }) => ({ id, state, parent: parent || undefined, fork: fork || undefined, name }))", arguments: [:], in: nil, in: .page) { r in run.busy = false; if case .success(let l) = r, let l = l as? [[String: Any]] { test.look(l, at: t) } }
    }
    let finish = {
      watch.invalidate()
      h.view.callAsyncJavaScript("return window.__frames / (performance.now() - window.__since) * 1000", arguments: [:], in: nil, in: .page) { r in
        if case .success(let f) = r { run.fps = f as? Double }
        Task { @MainActor in
          if let film = run.film { let saved = await film.stop(); if saved, film.reason == nil { print(tr("Video: {0}, frames {1}, skipped {2}", out!, film.frames, film.lost)); if film.breaks > 0 { print(tr("The system interrupted the recording {0} time(s). Recording continued", film.breaks)) }; let rate = Double(film.frames) / demo.length; if rate < 12 { test.fail(tr("too few frames in the video: {0} per second", Int(rate))) } } else { test.fail(tr("video stopped: {0}", film.reason ?? "?")) } }
          let ok = test.report(fps: run.fps, target: run.target); print(ok ? tr("\nDone, no errors") : tr("\nErrors found")); exit(ok ? 0 : 1)
        }
      }
    }
    demo.onEnd = { e.stop(); finish() }
    h.onReady = { [unowned h] in
      h.send(["hello": true, "settings": v.settings.merging(config.settings[v.id] ?? [:]) { $1 }, "fadeSeconds": config.fadeSeconds, "set": []])
      h.view.callAsyncJavaScript("window.__frames = 0; window.__since = performance.now(); (function f() { window.__frames++; requestAnimationFrame(f); })()", arguments: [:], in: nil, in: .page, completionHandler: nil)
      Task { @MainActor in
        if let out { do { let f = try Film(URL(fileURLWithPath: out), size: CGSize(width: 1920, height: 1200)); try await f.start(w.windowNumber); run.film = f } catch { self.fail(tr("Recording did not start: {0}. Allow screen recording in System Settings or run without --out", error.localizedDescription)) } }
        run.started = true; e.start(); demo.start(); print(String(format: tr("“%@”, scene at %.0f s"), v.name, demo.length)); fflush(stdout); RunLoop.main.add(watch, forMode: .common)
      }
    }
    h.load()
  }

  private func shot() throws {
    guard let out = option("--out") else { throw Problem(tr("Specify a file: --out f.png")) }
    let live = flag("--live"), n = option("--agents") ?? "150", time = Double(option("--after") ?? "4") ?? 4, wh = (option("--size") ?? "1440x900").split(separator: "x").compactMap { Double($0) }
    guard wh.count == 2 else { throw Problem("--size 1440x900") }
    let v = try Library.visual(at: folder("shot")), size = NSSize(width: wh[0], height: wh[1]), h = offscreen(v, size, live ? [:] : ["agents": n]); h.onError = { print(tr("error:"), $0) }
    if live {
      let config = Config(library.user.appendingPathComponent("config.json")), e = Engine(library: library, config: config); keep.append(e)
      h.onReady = { [unowned h] in h.send(["hello": true, "settings": v.settings.merging(config.settings[v.id] ?? [:]) { $1 }, "fadeSeconds": config.fadeSeconds, "set": e.store.all.map(e.store.json)]) }
      e.onChange = { [unowned h] c in if h.ready { h.send(["set": c.changed.map(e.store.json), "gone": c.gone]) } }; e.start()
    }
    after(time) {
      h.view.callAsyncJavaScript("return typeof vigil === 'object' ? vigil.report() : null", arguments: [:], in: nil, in: .page) { r in
        guard case .success(let v) = r, let d = v as? [String: Any], d["started"] as? Bool == true else { self.fail(tr("Page did not start within {0} s: {1}", time, r)) }
        self.snap(h.view) { data in guard let data else { self.fail(tr("Screenshot failed")) }; do { try data.write(to: URL(fileURLWithPath: out)); print(out, tr("agents: {0}", d["agents"] ?? 0), tr("frames: {0}", d["frames"] ?? 0)); exit(0) } catch { self.fail("\(error)") } }
      }
    }
  }

  private func snap(_ view: WKWebView, _ f: @escaping (Data?) -> Void) {
    let c = WKSnapshotConfiguration(); c.snapshotWidth = NSNumber(value: Double(view.bounds.width) / Double(NSScreen.main?.backingScaleFactor ?? 1) * 1)
    view.takeSnapshot(with: c) { image, _ in f(image?.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])) }
  }

  private func check() throws {
    let dir = try folder("check"); if FileManager.default.fileExists(atPath: dir.appendingPathComponent("adapter.json").path) { return try checkAdapter(dir) }
    let v = try Library.visual(at: dir); var left = [0, 1, 40, 1500], bad = 0
    func next() {
      guard !left.isEmpty else { print(bad == 0 ? tr("\nDone, no errors") : tr("\nErrors found: {0}", bad)); exit(bad == 0 ? 0 : 1) }
      let n = left.removeFirst(), h = offscreen(v, NSSize(width: 1440, height: 900), ["agents": "\(n)", "speed": "6"]); var errors: [String] = []
      h.onError = { if !errors.contains($0), errors.count < 6 { errors.append($0) } }
      after(2.6) {
        h.view.callAsyncJavaScript("return typeof vigil === 'object' ? vigil.report() : null", arguments: [:], in: nil, in: .page) { r in
          var notes: [String] = []
          if case .success(let v) = r, let d = v as? [String: Any], d["started"] as? Bool == true {
            let seen = d["agents"] as? Int ?? 0, hit = d["reachable"] as? Int ?? 0, ms = d["frame"] as? Double ?? 0
            notes.append(String(format: tr("agents %d, hit finds %d, frame %.1f ms"), seen, hit, ms))
            if let e = d["errors"] as? [String] { errors += e }
            if seen > 0, Double(hit) < Double(seen) * (n > 100 ? 0.4 : 0.9) { errors.append(tr("hit() doesn't find everyone: a person won't be able to point at the rest")) }
            if ms > 33 { errors.append(tr("frame longer than 33 ms: the screen will stutter")) }
          } else { errors.append(tr("page did not call vigil.start() within 2.6 seconds")) }
          print(errors.isEmpty ? "✓" : "✗", tr("{0} agents:", n), notes.joined()); errors.forEach { print("    \($0)") }
          bad += errors.count; h.view.stopLoading(); (h.view.window)?.contentView = nil; self.keep.removeAll(); next()
        }
      }
    }
    next()
  }

  private func checkAdapter(_ dir: URL) throws {
    let a = try ProcessAdapter(dir: dir, path: { Shell.path }), store = Store(keep: 1e9); var got: [Agent]?, count = 0, problems: [String] = []; keep.append(a)
    a.onProblem = { p in DispatchQueue.main.async { if !problems.contains(p) { problems.append(p) } } }; a.start { l in DispatchQueue.main.async { got = l; count += 1; store.put(l, from: a.id) } }
    after(5) {
      a.stop(); problems.forEach { print("✗", $0) }
      guard let got else { print(tr("✗ no list arrived within 5 seconds")); exit(1) }
      let ids = got.map(\.id), twice = Set(ids.filter { i in ids.filter { $0 == i }.count > 1 }), lost = got.filter { $0.parent != nil && !ids.contains($0.parent!) }.count, late = got.filter { $0.state == .done && $0.endedAt == nil }.count
      if !twice.isEmpty { print(tr("✗ duplicate ids:"), twice.sorted().joined(separator: ", ")) }
      if late > 0 { print(tr("✗ {0} finished agents have no endedAt: they won't fade or disappear", late)) }
      if lost > 0 { print(tr("! {0} agents have a parent missing from the list: they will become roots", lost)) }
      _ = store.refresh(); print(tr("Lists within 5 seconds: {0}", count)); self.tree(store.all.map(\.agent)); exit(problems.isEmpty && twice.isEmpty && late == 0 ? 0 : 1)
    }
  }
}
