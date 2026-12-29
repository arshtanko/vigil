import Foundation

/// Brings the agents of all adapters into one forest and gives the visual only the changes.
public final class Store {
  public struct Item: Equatable { public var agent: Agent; public var source: String }
  public struct Change { public var changed: [Item] = []; public var gone: [String] = []; public var isEmpty: Bool { changed.isEmpty && gone.isEmpty } }

  public static let limit = 5000
  public var keep: TimeInterval, keepOpen: Bool
  public private(set) var items: [String: Item] = [:]
  private var raw: [String: [Agent]] = [:]
  private let now: () -> Double

  public init(keep: TimeInterval, keepOpen: Bool = false, now: @escaping () -> Double = { Date().timeIntervalSince1970 }) { self.keep = keep; self.keepOpen = keepOpen; self.now = now }

  public func put(_ agents: [Agent], from source: String) { raw[source] = agents }

  /// Rebuilds the forest and returns what changed since last time
  public func refresh() -> Change {
    var next: [String: Item] = [:]
    for source in raw.keys.sorted() {
      for var a in raw[source]!.prefix(Self.limit) where !a.id.isEmpty {
        a.parent = a.parent.map { "\(source):\($0)" }
        a.fork = a.parent == nil ? a.fork.map { "\(source):\($0)" } : nil
        a.id = "\(source):\(a.id)"
        a.name = clean(a.name, 120) ?? "—"
        a.detail = clean(a.detail, 160)
        a.project = clean(a.project, 80)
        next[a.id] = Item(agent: a, source: source)
      }
    }
    // Finished agents disappear when their time runs out. We keep a parent while its children are on screen
    let edge = now() - keep
    var stays = Set<String>()
    for (id, item) in next {
      let a = item.agent
      if a.state == .done || a.state == .error, !(keepOpen && a.alive == true), let t = a.endedAt, t < edge { continue }
      var up: String? = id
      while let k = up, let p = next[k], stays.insert(k).inserted { up = p.agent.parent }
    }
    next = next.filter { stays.contains($0.key) }
    for id in next.keys.sorted() { next[id]!.agent.parent = sound(id, next) } // order is fixed: the ring always breaks in the same place
    for id in next.keys.sorted() where next[id]!.agent.fork != nil { next[id]!.agent.fork = origin(id, next) }

    var change = Change()
    for (id, item) in next where items[id] != item { change.changed.append(item) }
    change.gone = items.keys.filter { next[$0] == nil }.sorted()
    change.changed.sort { ($0.agent.startedAt ?? 0, $0.agent.id) < ($1.agent.startedAt ?? 0, $1.agent.id) }
    items = next
    return change
  }

  public var all: [Item] { items.values.sorted { ($0.agent.startedAt ?? 0, $0.agent.id) < ($1.agent.startedAt ?? 0, $1.agent.id) } }

  /// An agent's chat, and if it has none, the nearest parent that has one
  public func target(for id: String) -> OpenTarget? {
    var up: String? = id, seen = Set<String>()
    while let k = up, let item = items[k], seen.insert(k).inserted {
      if let t = item.agent.open { return t }
      up = item.agent.parent
    }
    return nil
  }

  /// The agent's view for the visual: no process id, links or commands
  public func json(_ item: Item) -> [String: Any] {
    let a = item.agent
    var o: [String: Any] = ["id": a.id, "source": item.source, "name": a.name, "state": a.state.rawValue, "canOpen": target(for: a.id) != nil, "alive": a.alive ?? (a.state != .done)]
    o["parent"] = a.parent; o["fork"] = a.fork; o["detail"] = a.detail; o["project"] = a.project; o["startedAt"] = a.startedAt; o["endedAt"] = a.endedAt
    return o
  }

  /// The parent, if it is on screen and the branch doesn't close into a ring
  private func sound(_ id: String, _ all: [String: Item]) -> String? {
    guard let parent = all[id]?.agent.parent, all[parent] != nil else { return nil }
    var up: String? = parent, seen: Set<String> = [id]
    while let k = up { if !seen.insert(k).inserted { return nil }; up = all[k]?.agent.parent }
    return parent
  }

  /// The chat that was forked from, if it is still on screen. It doesn't stay there because of forks itself
  private func origin(_ id: String, _ all: [String: Item]) -> String? {
    guard let from = all[id]?.agent.fork, all[from] != nil else { return nil }
    var up: String? = from, seen: Set<String> = [id]
    while let k = up { if !seen.insert(k).inserted { return nil }; up = all[k]?.agent.parent ?? all[k]?.agent.fork }
    return from
  }

  private func clean(_ s: String?, _ max: Int) -> String? {
    guard let s else { return nil }
    let one = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return one.isEmpty ? nil : one.count > max ? String(one.prefix(max - 1)) + "…" : one
  }
}
