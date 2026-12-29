import Foundation

/// Where visuals and adapters live: built-in ones next to the program, custom ones in Application Support
public final class Library {
  public struct Visual { public var id: String, name: String, dir: URL, background: String, settings: [String: Any], own: Bool }
  public let resources: URL, user: URL

  public init(resources: URL? = nil, user: URL? = nil) {
    self.resources = resources ?? Self.found
    // VIGIL_HOME — another folder with settings, visuals and adapters: for checks
    self.user = user ?? ProcessInfo.processInfo.environment["VIGIL_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Vigil")
  }

  public static func isID(_ s: String) -> Bool { s.range(of: "^[a-z0-9][a-z0-9-]{0,40}$", options: .regularExpression) != nil }

  /// In the app — Contents/Resources, when run from source — the repository root
  static let found = findResources()
  private static func findResources() -> URL {
    if let r = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: r.appendingPathComponent("sdk/vigil.js").path) { return r }
    var u = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    while u.path.count > 1 { u.deleteLastPathComponent(); if FileManager.default.fileExists(atPath: u.appendingPathComponent("sdk/vigil.js").path) { return u } }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  }

  public static func visual(at dir: URL, own: Bool = true) throws -> Visual {
    let file = dir.appendingPathComponent("visual.json")
    guard let data = try? Data(contentsOf: file) else { throw Problem(tr("No file visual.json")) }
    guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem(tr("visual.json: not a JSON object")) }
    guard d["api"] as? Int == 1 else { throw Problem(tr("visual.json: needs \"api\": 1")) }
    guard let id = d["id"] as? String, isID(id) else { throw Problem(tr("visual.json: id uses lowercase Latin letters, digits and hyphens")) }
    guard id == dir.lastPathComponent else { throw Problem(tr("visual.json: id “{0}” must match the folder name “{1}”", id, dir.lastPathComponent)) }
    guard let name = d["name"] as? String, !name.isEmpty else { throw Problem(tr("visual.json: no name field")) }
    let bg = d["background"] as? String ?? "#000000"
    guard bg.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw Problem(tr("visual.json: background must be a color like #07090d")) }
    guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("index.html").path) else { throw Problem(tr("No file index.html")) }
    return Visual(id: id, name: own ? name : tr(name), dir: dir, background: bg, settings: d["settings"] as? [String: Any] ?? [:], own: own)
  }

  /// A custom visual with the same id replaces the built-in one
  public func visuals() -> [Visual] {
    var out: [String: Visual] = [:]
    for (base, own) in [(resources, false), (user, true)] { for d in dirs(base.appendingPathComponent("visuals")) { if let v = try? Self.visual(at: d, own: own) { out[v.id] = v } } }
    return out.values.sorted { ($0.own ? 1 : 0, $0.name) < ($1.own ? 1 : 0, $1.name) }
  }

  public func adapters(path: @escaping () -> String) -> [ProcessAdapter] { dirs(user.appendingPathComponent("adapters")).compactMap { try? ProcessAdapter(dir: $0, path: path) } }

  private func dirs(_ d: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).filter { $0.hasDirectoryPath } }

  /// File at the page address: /sdk/… or /visuals/<id>/…  Going outside these folders is not allowed, including via links
  public func file(_ path: String, visuals: [Visual]) -> URL? {
    let parts = path.split(separator: "/").map(String.init); guard parts.count >= 2, !parts.contains("..") else { return nil }
    let root: URL, rest: ArraySlice<String>
    if parts[0] == "sdk" { root = resources.appendingPathComponent("sdk"); rest = parts[1...] }
    else if parts[0] == "visuals", let v = visuals.first(where: { $0.id == parts[1] }) { root = v.dir; rest = parts[2...] } else { return nil }
    let file = rest.reduce(root) { $0.appendingPathComponent($1) }.resolvingSymlinksInPath(), base = root.resolvingSymlinksInPath().path
    var isDir: ObjCBool = false
    guard file.path.hasPrefix(base + "/") || file.path == base, FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir) else { return nil }
    return isDir.boolValue ? file.appendingPathComponent("index.html") : file
  }

  public static func mime(_ f: URL) -> String {
    ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "json": "application/json; charset=utf-8", "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif", "woff2": "font/woff2", "wasm": "application/wasm", "mp4": "video/mp4"][f.pathExtension.lowercased()] ?? "application/octet-stream"
  }
}
