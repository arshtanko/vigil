import Foundation

/// An adapter is any program. It prints JSON lines to stdout, each line the full list of its agents:
/// {"agents":[{"id":"1","name":"Search","state":"working"}]}
/// While the screen is open, the program runs; when it is closed, the program is stopped.
public final class ProcessAdapter: Adapter {
  public struct Manifest: Codable { public var id: String, name: String, command: [String] }
  public let id: String, name: String, dir: URL
  /// Format errors: shown by `vigil check`
  public var onProblem: (String) -> Void = { _ in }
  private let command: [String], path: () -> String, queue: DispatchQueue
  private var process: Process?, buffer = Data(), wanted = false, delay = 1.0, emit: (([Agent]) -> Void)?

  public init(dir: URL, path: @escaping () -> String) throws {
    let m = try Self.manifest(dir)
    id = m.id; name = m.name; command = m.command; self.dir = dir; self.path = path; queue = DispatchQueue(label: "vigil.adapter.\(m.id)", qos: .utility)
  }

  public static func manifest(_ dir: URL) throws -> Manifest {
    let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: dir.appendingPathComponent("adapter.json")))
    guard Library.isID(m.id) else { throw Problem(tr("id “{0}”: use lowercase Latin letters, digits and hyphens", m.id)) }
    guard !m.command.isEmpty else { throw Problem(tr("command is empty")) }
    return m
  }

  public func start(_ emit: @escaping ([Agent]) -> Void) { queue.async { self.emit = emit; self.wanted = true; self.delay = 1; self.launch() } }
  public func stop() { queue.async { self.wanted = false; self.process?.terminate(); self.process = nil } }

  private func launch() {
    guard wanted, process == nil else { return }
    let p = Process(), out = Pipe(), err = Pipe(); buffer = Data()
    var env = ProcessInfo.processInfo.environment; env["PATH"] = path(); p.environment = env
    // The first word of the command is a file next to the adapter or a program from PATH
    let local = dir.appendingPathComponent(command[0]).path, own = FileManager.default.isExecutableFile(atPath: local)
    p.executableURL = URL(fileURLWithPath: own ? local : "/usr/bin/env"); p.arguments = own ? Array(command.dropFirst()) : command
    p.currentDirectoryURL = dir; p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
      let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; return }
      self?.queue.async { if self?.process === p { self?.feed(d) } }
    }
    err.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; return }
      if let s = String(data: d, encoding: .utf8) { self?.onProblem("stderr: " + s.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    p.terminationHandler = { [weak self, weak p] done in
      self?.queue.async {
        guard let self, self.wanted, self.process === p else { return }
        self.process = nil; self.onProblem(tr("program exited with code {0}, retrying in {1} s", done.terminationStatus, Int(self.delay)))
        self.queue.asyncAfter(deadline: .now() + self.delay) { self.launch() }; self.delay = min(60, self.delay * 2)
      }
    }
    do { try p.run(); process = p } catch { onProblem(tr("won't start: {0}", error.localizedDescription)) }
  }

  private func feed(_ data: Data) {
    buffer.append(data)
    if buffer.count > 32 << 20 { onProblem(tr("line longer than 32 MB")); buffer = Data(); return }
    while let i = buffer.firstIndex(of: 10) {
      let line = Data(buffer[buffer.startIndex..<i]); buffer = Data(buffer[(i + 1)...])
      if line.allSatisfy({ $0 == 32 || $0 == 13 }) { continue }
      do { let list = try Self.parse(line); delay = 1; emit?(list) } catch { onProblem("\(error)") }
    }
  }

  struct Line: Decodable { var agents: [Agent] }
  public static func parse(_ line: Data) throws -> [Agent] {
    do { return try JSONDecoder().decode(Line.self, from: line).agents }
    catch let e as DecodingError {
      let c: DecodingError.Context, what: String
      switch e {
      case .keyNotFound(let k, let x): c = x; what = tr("no field {0}", k.stringValue)
      case .typeMismatch(_, let x), .valueNotFound(_, let x), .dataCorrupted(let x): c = x; what = x.codingPath.last?.stringValue == "state" ? tr("unknown state, possible: ") + AgentState.allCases.map(\.rawValue).joined(separator: ", ") : x.debugDescription
      @unknown default: throw e
      }
      throw Problem((c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".") + ": " + what))
    }
  }
}

public struct Problem: Error, CustomStringConvertible { public var description: String; public init(_ s: String) { description = s } }
