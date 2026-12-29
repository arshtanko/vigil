import Foundation
import Network
import VigilCore

/// Serves the visual to an ordinary browser. This computer only, only visual and SDK files, agents in it are fake
final class Preview {
  private let listener: NWListener, library: Library, visual: Library.Visual
  init(library: Library, visual: Library.Visual, port: UInt16) throws {
    let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!); p.allowLocalEndpointReuse = true
    listener = try NWListener(using: p); self.library = library; self.visual = visual
  }
  func start(_ ready: @escaping (UInt16) -> Void, failed: @escaping (String) -> Void) {
    listener.stateUpdateHandler = { [listener] s in if case .ready = s { ready(listener.port!.rawValue) } else if case .failed(let e) = s { failed("\(e)") } }
    listener.newConnectionHandler = { [weak self] c in c.start(queue: .main); self?.read(c, Data()) }
    listener.start(queue: .main)
  }
  private func read(_ c: NWConnection, _ got: Data) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 16 << 10) { [weak self] d, _, done, e in
      let all = got + (d ?? Data()); guard let self, e == nil, all.count < 64 << 10 else { c.cancel(); return }
      if all.range(of: Data("\r\n\r\n".utf8)) != nil { self.answer(c, String(decoding: all, as: UTF8.self)) } else if done { c.cancel() } else { self.read(c, all) }
    }
  }
  private func answer(_ c: NWConnection, _ request: String) {
    let words = request.split(separator: " ", maxSplits: 2), path = words.count > 1 ? String(words[1].split(separator: "?", maxSplits: 1)[0]).removingPercentEncoding ?? "/" : "/"
    var head = "HTTP/1.1 404 Not Found\r\n", body = Data("404".utf8)
    if words.first == "GET", let f = library.file(path, visuals: [visual]), let d = try? Data(contentsOf: f) { head = "HTTP/1.1 200 OK\r\nContent-Type: \(Library.mime(f))\r\nContent-Security-Policy: \(Policy.csp("'self'"))\r\n"; body = d }
    c.send(content: Data((head + "Cache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n").utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }
}
