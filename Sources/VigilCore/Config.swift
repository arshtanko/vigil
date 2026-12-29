import Foundation

/// ~/Library/Application Support/Vigil/config.json. Any field may be omitted
public struct Config {
  public var hotkey = "ctrl+alt+l", visual = "nodes", keepHours = 3.0, fadeMinutes = 20.0, keepOpen = false
  public var disabledAdapters: Set<String> = []
  public var settings: [String: [String: Any]] = [:]

  /// A finished agent always fades before it disappears
  public var fadeSeconds: Double { min(fadeMinutes * 60, keepHours * 3600 * 0.8) }
  public func isAdapterEnabled(_ id: String) -> Bool { !disabledAdapters.contains(id) }

  public init() {}
  public init(_ file: URL) {
    guard let d = (try? Data(contentsOf: file)).flatMap({ (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }) else { return }
    if let v = d["hotkey"] as? String { hotkey = v }
    if let v = d["visual"] as? String { visual = v }
    if let v = (d["keepHours"] as? NSNumber)?.doubleValue, v > 0 { keepHours = v }
    if let v = (d["fadeMinutes"] as? NSNumber)?.doubleValue, v > 0 { fadeMinutes = v }
    if let v = d["keepOpen"] as? Bool { keepOpen = v }
    if let v = d["disabledAdapters"] as? [String] { disabledAdapters = Set(v) }
    settings = d["settings"] as? [String: [String: Any]] ?? [:]
  }

  /// Changes one field and leaves the rest of what the person wrote untouched
  public static func set(_ key: String, _ value: Any, in file: URL) throws {
    var d: [String: Any] = [:]
    if let data = try? Data(contentsOf: file) {
      guard let old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem(tr("config.json is damaged, fix it manually")) }
      d = old
    }
    d[key] = value; try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: file, options: .atomic)
  }
}

/// 'ctrl+alt+l' → Carbon codes
public struct Hotkey: Equatable {
  public var key: UInt32, mods: UInt32, label: String
  private static let codes: [String: UInt32] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "space": 49, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111]
  private static let flags: [(names: [String], bit: UInt32, sign: String)] = [(["ctrl", "control"], 4096, "⌃"), (["alt", "opt", "option"], 2048, "⌥"), (["shift"], 512, "⇧"), (["cmd", "command"], 256, "⌘")]

  public init?(_ text: String) {
    let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let last = parts.last, let code = Self.codes[last] else { return nil }
    var m: UInt32 = 0
    for p in parts.dropLast() { guard let f = Self.flags.first(where: { $0.names.contains(p) }) else { return nil }; m |= f.bit }
    // A letter without ⌃, ⌥ or ⌘ would catch normal text typing
    guard m & (4096 | 2048 | 256) != 0 || last.count > 1 && last != "space" else { return nil }
    key = code; mods = m; label = Self.flags.filter { m & $0.bit != 0 }.map(\.sign).joined() + (last == "space" ? "Space" : last.uppercased())
  }
}
