import Darwin
import Foundation

/// Process inspection utilities: background commands, running harness processes, and working directories
public enum Processes {
  public struct Entry: Sendable {
    public var pid: Int32
    public var args: String
    public var cwd: String?
    public init(pid: Int32, args: String, cwd: String? = nil) { self.pid = pid; self.args = args; self.cwd = cwd }
  }

  private static let cacheLock = NSLock()
  private static var cacheTime: Double = 0
  private static var cachedEntries: [Entry] = []

  /// A command run by the Bash tool is seen from the environment snapshot in the arguments. A server listening on a port doesn't count: nobody is waiting for it
  static func background(_ pid: Int32) -> Bool { children(pid).contains { arguments($0).contains("/shell-snapshots/snapshot-") && !serves($0, 4) } }

  static func children(_ pid: Int32) -> [Int32] {
    var ids = [Int32](repeating: 0, count: 1024); let n = proc_listchildpids(pid, &ids, Int32(ids.count * MemoryLayout<Int32>.stride))
    return ids.prefix(max(0, Int(n))).filter { $0 > 0 }
  }

  public static func arguments(_ pid: Int32) -> String {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0; guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
    var bytes = [UInt8](repeating: 0, count: size); guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return "" }
    // After the arguments comes the environment; we don't read it
    let count = bytes.withUnsafeBytes { $0.load(as: Int32.self) }, parts = bytes[4..<size].split(separator: 0); return parts.prefix(Int(count) + 1).map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
  }

  public static func cwd(_ pid: Int32) -> String? {
    var info = proc_vnodepathinfo()
    let got = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.stride))
    guard got > 0 else { return nil }
    let path = withUnsafePointer(to: info.pvi_cdir.vip_path) {
      $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
    }
    return path.isEmpty ? nil : path
  }

  /// Cached snapshot of running processes owned by the current user (shared across built-in adapters)
  public static func snapshot() -> [Entry] {
    let now = Date().timeIntervalSince1970
    cacheLock.lock()
    if now - cacheTime < 0.5, !cachedEntries.isEmpty {
      let out = cachedEntries; cacheLock.unlock(); return out
    }
    cacheLock.unlock()

    let count = max(1024, Int(proc_listallpids(nil, 0)) + 256)
    var pids = [Int32](repeating: 0, count: count)
    let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.stride)))
    let myPid = getpid()
    var out: [Entry] = []
    out.reserveCapacity(min(got, 256))
    for pid in pids.prefix(max(0, got)) where pid > 1 && pid != myPid {
      let args = arguments(pid)
      if !args.isEmpty { out.append(Entry(pid: pid, args: args, cwd: nil)) }
    }

    cacheLock.lock(); cacheTime = now; cachedEntries = out; cacheLock.unlock()
    return out
  }

  /// Matches running processes by executable basename or command arguments, lazily resolving cwd only for matches
  public static func matching(_ predicate: (String) -> Bool) -> [Entry] {
    snapshot().compactMap { e in
      guard predicate(e.args) else { return nil }
      return Entry(pid: e.pid, args: e.args, cwd: e.cwd ?? cwd(e.pid))
    }
  }

  /// Extracts the executable name (first whitespace-delimited token's basename) from an argv string
  public static func executableName(_ args: String) -> String {
    guard let first = args.split(separator: " ", maxSplits: 1).first else { return "" }
    return (String(first) as NSString).lastPathComponent.lowercased()
  }

  /// Checks whether an argv string invokes a given CLI tool directly or via a runtime (node, python, bun, deno, uv)
  public static func isTool(_ args: String, names: [String]) -> Bool {
    let parts = args.split(whereSeparator: \.isWhitespace).prefix(5).map { String($0) }
    guard !parts.isEmpty else { return false }
    let exe = (parts[0] as NSString).lastPathComponent.lowercased()
    if names.contains(exe) { return true }
    let runtimes: Set<String> = ["node", "nodejs", "bun", "deno", "python", "python3", "uv", "npx", "tsx"]
    if runtimes.contains(exe) || exe.hasPrefix("python3.") {
      for p in parts.dropFirst() {
        if p.hasPrefix("-") { continue }
        let base = (p as NSString).lastPathComponent.lowercased()
        if names.contains(base) { return true }
        for n in names where p.lowercased().contains("/\(n)/") || p.lowercased().hasSuffix("/\(n)") || p.lowercased().hasSuffix("/\(n).js") || p.lowercased().hasSuffix("/\(n).mjs") {
          return true
        }
        break
      }
    }
    return false
  }

  private static func serves(_ pid: Int32, _ depth: Int) -> Bool { listens(pid) || depth > 0 && children(pid).contains { serves($0, depth - 1) } }

  private static func listens(_ pid: Int32) -> Bool {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0); guard size > 0 else { return false }
    var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 8)
    let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.stride))
    return fds.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride).contains { fd in
      guard fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
      var s = socket_fdinfo(); guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &s, Int32(MemoryLayout<socket_fdinfo>.stride)) > 0 else { return false }
      return s.psi.soi_kind == Int32(SOCKINFO_TCP) && s.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
    }
  }
}
