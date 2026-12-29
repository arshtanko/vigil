import Foundation
import VigilCore

/// Starts the adapters and distributes changes. Works only while the screen is open.
final class Engine {
  struct AdapterInfo { let id: String, name: String, own: Bool }
  struct AdapterSpec { let id: String, name: String, make: (TimeInterval) -> Adapter }

  static let builtinSpecs: [AdapterSpec] = [
    AdapterSpec(id: "claude-code", name: "Claude Code") { ClaudeCodeAdapter(keep: $0) },
    AdapterSpec(id: "antigravity", name: "Antigravity") { AntigravityAdapter(keep: $0) },
    AdapterSpec(id: "codex", name: "Codex") { CodexAdapter(keep: $0) },
    AdapterSpec(id: "opencode", name: "OpenCode") { OpenCodeAdapter(keep: $0) },
    AdapterSpec(id: "gemini-cli", name: "Gemini CLI") { GeminiCLIAdapter(keep: $0) },
    AdapterSpec(id: "cursor", name: "Cursor") { CursorAdapter(keep: $0) },
    AdapterSpec(id: "cline", name: "Cline") { ClineAdapter(variant: .cline, keep: $0) },
    AdapterSpec(id: "roo-code", name: "Roo Code") { ClineAdapter(variant: .rooCode, keep: $0) },
    AdapterSpec(id: "goose", name: "Goose") { GooseAdapter(keep: $0) },
    AdapterSpec(id: "pi", name: "Pi") { PiAdapter(keep: $0) },
    AdapterSpec(id: "copilot-cli", name: "Copilot CLI") { CopilotCLIAdapter(keep: $0) },
    AdapterSpec(id: "hermes", name: "Hermes") { HermesAdapter(keep: $0) },
    AdapterSpec(id: "aider", name: "Aider") { AiderAdapter(keep: $0) },
  ]

  static func availableAdapters(library: Library) -> [AdapterInfo] {
    let own = library.adapters(path: { "" }).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    let custom = Set(own.map(\.id))
    let base = builtinSpecs.filter { !custom.contains($0.id) }.map { AdapterInfo(id: $0.id, name: $0.name, own: false) }
    return base + own.map { AdapterInfo(id: $0.id, name: $0.name, own: true) }
  }

  let store: Store
  var onChange: (Store.Change) -> Void = { _ in }
  private let adapters: [Adapter]
  private var timer: Timer?, dirty = false, last = Date.distantPast

  init(library: Library, config: Config, log: @escaping (String) -> Void = note) {
    let keep = config.keepHours * 3600
    store = Store(keep: keep, keepOpen: config.keepOpen)
    let own = library.adapters { Shell.path }
    for a in own { let id = a.id; a.onProblem = { log(tr("Adapter {0}: {1}", id, $0)) } }
    // A custom adapter with the same id replaces the built-in one
    let custom = Set(own.map(\.id))
    let builtin = Self.builtinSpecs
      .filter { !custom.contains($0.id) && config.isAdapterEnabled($0.id) }
      .map { $0.make(keep) }
    adapters = builtin + own.filter { config.isAdapterEnabled($0.id) }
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
