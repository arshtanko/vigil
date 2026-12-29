import Darwin
import Foundation

/// What a finished-turn chat is waiting for: its background commands are child processes of Claude Code
enum Processes {
  /// A command run by the Bash tool is seen from the environment snapshot in the arguments. A server listening on a port doesn't count: nobody is waiting for it
  static func background(_ pid: Int32) -> Bool { children(pid).contains { arguments($0).contains("/shell-snapshots/snapshot-") && !serves($0, 4) } }

  static func children(_ pid: Int32) -> [Int32] {
    var ids = [Int32](repeating: 0, count: 1024); let n = proc_listchildpids(pid, &ids, Int32(ids.count * MemoryLayout<Int32>.stride))
    return ids.prefix(max(0, Int(n))).filter { $0 > 0 }
  }

  static func arguments(_ pid: Int32) -> String {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0; guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
    var bytes = [UInt8](repeating: 0, count: size); guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return "" }
    // After the arguments comes the environment; we don't read it
    let count = bytes.withUnsafeBytes { $0.load(as: Int32.self) }, parts = bytes[4..<size].split(separator: 0); return parts.prefix(Int(count) + 1).map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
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
