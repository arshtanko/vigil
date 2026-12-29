import Foundation

/// System language. The translation key is the English text itself; translations live in sdk/strings/<language>.json, and the visual page reads them too.
/// What's missing in the person's language is shown in English. VIGIL_LANG=de switches on a language for checking
public enum Text {
  public static var language: String { chosen.0 }
  private static let chosen: (String, [String: String]) = {
    let dir = Library.found.appendingPathComponent("sdk/strings"), read = { (l: String) in (try? Data(contentsOf: dir.appendingPathComponent(l + ".json"))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } }
    for l in (ProcessInfo.processInfo.environment["VIGIL_LANG"].map { [$0] } ?? Locale.preferredLanguages).map({ String($0.prefix(2)) }) {
      if l == "en" { return (l, [:]) }
      if let t = read(l) { return (l, t) }
    }
    return ("en", [:])
  }()

  static func fill(_ s: String, _ args: [Any?]) -> String {
    var out = chosen.1[s] ?? s; for (i, a) in args.enumerated() { out = out.replacingOccurrences(of: "{\(i)}", with: a.map { "\($0)" } ?? "?") }; return out
  }
}

/// String in the system language: tr("Shortcut {0} is already taken", name)
public func tr(_ s: String, _ args: Any?...) -> String { Text.fill(s, args) }
