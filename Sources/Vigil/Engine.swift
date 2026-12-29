import Foundation
import VigilCore

/// Starts the adapters and distributes changes. Works only while the screen is open.
final class Engine {
  let store: Store
  var onChange: (Store.Change) -> Void = { _ in }
  private let adapters: [Adapter]
  private var timer: Timer?, dirty = false, last = Date.distantPast

  init(library: Library, config: Config, log: @escaping (String) -> Void = note) {
    let keep = config.keepHours * 3600
    store = Store(keep: keep, keepOpen: config.keepOpen)
    let own = library.adapters { Shell.path }
    for a in own { let id = a.id; a.onProblem = { log(tr("Adapter {0}: {1}", id, $0)) } }
    // A custom adapter with id claude-code replaces the built-in one
    adapters = (own.contains { $0.id == "claude-code" } ? [] : [ClaudeCodeAdapter(keep: keep)]) + own
  }

  init(adapters: [Adapter], keep: TimeInterval) { store = Store(keep: keep); self.adapters = adapters }

  func start() {
    let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
    timer = t; RunLoop.main.add(t, forMode: .common)
    for a in adapters { a.start { [weak self] list in DispatchQueue.main.async { guard let self, self.timer != nil else { return }; self.store.put(list, from: a.id); self.dirty = true } } }
  }

  func stop() { timer?.invalidate(); timer = nil; adapters.forEach { $0.stop() } }

  private func tick() {
    // Every half minute recalculation is needed even without news: finished agents' time runs out
    guard dirty || Date().timeIntervalSince(last) > 30 else { return }
    dirty = false; last = Date(); let c = store.refresh(); if !c.isEmpty { onChange(c) }
  }
}

enum Shell {
  /// The person's PATH. Apps get a short one: without it, node from nvm and programs from Homebrew wouldn't be found
  static let path: String = {
    let env = ProcessInfo.processInfo.environment, base = env["PATH"] ?? "/usr/bin:/bin", mark = "__VIGIL__"
    let text = output(env["SHELL"] ?? "/bin/zsh", ["-ilc", "echo \(mark); /usr/bin/printenv PATH; echo \(mark)"], limit: 5), parts = text.components(separatedBy: mark)
    let found = parts.count > 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    return found.isEmpty ? base : found
  }()

  static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

  static func output(_ tool: String, _ args: [String], limit: Double = 2) -> String {
    let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
    p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { p.terminate() } }
    return (String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// To the system log, and when run from a terminal — also to it
func note(_ s: String) { NSLog("%@", s); if isatty(2) == 0 { FileHandle.standardError.write(Data((s + "\n").utf8)) } }
