import AppKit
import VigilCore

/// Checks that what the visual shows matches what is happening in the scene
final class DemoCheck {
  private let demo: Demo; private(set) var errors: [String] = [], checks = 0, peak = 0, delays: [Double] = [], shown = Set<AgentState>()
  private var known = Set<String>(), caught = Set<String>(), last: [String: [String: Any]] = [:]
  init(_ d: Demo) { demo = d }

  func fail(_ s: String) { if !errors.contains(s) { errors.append(s) } }

  /// list — agents the page currently sees; t — the moment the page was asked
  func look(_ list: [[String: Any]], at t: Double) {
    let seen = Dictionary(list.compactMap { a in (a["id"] as? String).map { ($0, a) } }) { a, _ in a }; peak = max(peak, seen.count); last = seen
    if seen.count != list.count { fail(tr("one agent shown twice")) }
    for a in demo.actors {
      guard let now = a.history.last(where: { $0.t <= t }) else { continue }; let s = seen[a.key], n = a.history.lastIndex { $0.t <= t }!
      if let gone = a.left, gone <= t { if t - gone > Demo.lag + 1, s != nil { fail(tr("“{0}” did not disappear", a.name)) }; checks += 1; continue }
      // Delay: when the new state first reached the page
      if s?["state"] as? String == now.state.rawValue { shown.insert(now.state); if caught.insert("\(a.key)#\(n)").inserted, t - now.t < 6 { delays.append(t - now.t) } }
      guard t - now.t > Demo.lag, !(now.state == .done && t - now.t > Demo.keep - 1.5) else { continue }
      checks += 1; guard let s else { fail(tr("“{0}” did not appear", a.name)); continue }; known.insert(a.key)
      if s["state"] as? String != now.state.rawValue { fail(tr("{0} s: “{1}” should be {2}, but shown as {3}", Int(t), a.name, now.state.rawValue, s["state"] ?? "?")) }
      if s["parent"] as? String != a.parent?.key { fail(tr("“{0}” is not under its parent", a.name)) }
      if s["fork"] as? String != a.fork.flatMap({ seen[$0.key] == nil ? nil : $0.key }) { fail(tr("“{0}” is not linked to the chat it was forked from", a.name)) }
      if s["name"] as? String != a.name { fail(tr("“{0}” is shown with name “{1}”", a.name, s["name"] ?? "?")) }
    }
    let real = Set(demo.actors.map(\.key)); for id in seen.keys where !real.contains(id) { fail(tr("extra agent {0}", id)) }
  }

  /// Summary in words; fps — frames per second the page drew
  func report(fps: Double?, target: String?) -> Bool {
    let depth = demo.actors.map { a -> Int in var d = 1, u = a.parent; while let p = u { d += 1; u = p.parent }; return d }.max() ?? 0, all = demo.actors.count, d = delays.sorted()
    var ok = true; func line(_ good: Bool, _ s: String) { print(good ? "✓" : "✗", s); ok = ok && good }
    line(known.count == all, tr("agents shown {0} of {1}, up to {2} at once, depth {3}", known.count, all, peak, depth))
    line(shown.isSuperset(of: [.thinking, .working, .waiting, .asking, .error, .done]), tr("states on screen: ") + AgentState.allCases.filter(shown.contains).map(\.rawValue).joined(separator: ", "))
    line(errors.isEmpty, tr("checks {0}, mismatches {1}", checks, errors.count)); errors.prefix(12).forEach { print("    \($0)") }
    if !d.isEmpty { line(d[d.count * 95 / 100] <= Demo.lag, String(format: tr("from file write to visual: usually %.1f s, almost always no longer than %.1f s"), d[d.count / 2], d[d.count * 95 / 100])) }
    let id = demo.asker?.key ?? ""; line(demo.opened == [id] && target == demo.asker.flatMap { a in var u: Actor? = a; while let p = u?.parent { u = p }; return u?.open } && demo.pointed.first?["cursor"] as? String == "pointer", tr("cursor found the one waiting for a human; click leads to chat: {0}", target ?? tr("none")) + (demo.pointed.first?["error"].map { "; \($0)" } ?? ""))
    line(last.isEmpty, last.isEmpty ? tr("finished ones faded and disappeared, screen is empty") : tr("at the end, left on screen: {0}", last.count))
    if let fps { line(fps > 20, String(format: tr("%.0f fps"), fps)) }
    return ok
  }
  private typealias Actor = Demo.Actor
}
