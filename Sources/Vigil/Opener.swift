import AppKit
import VigilCore

/// Switch to the agent's chat
enum Opener {
  static func open(_ t: OpenTarget) {
    if let s = t.url, let u = URL(string: s) { NSWorkspace.shared.open(u) }
    else if let pid = t.pid { focus(pid) }
    else if let run = t.run, !run.isEmpty { launch(run, in: t.cwd) }
  }

  /// The program whose window hosts the process, and its terminal
  static func owner(of pid: Int32) -> (app: NSRunningApplication?, tty: String?) {
    let tty = Shell.output("/bin/ps", ["-o", "tty=", "-p", "\(pid)"]); var up = pid, app: NSRunningApplication?
    for _ in 0..<12 where up > 1 {
      if let a = NSRunningApplication(processIdentifier: up), a.activationPolicy == .regular { app = a; break }
      up = Int32(Shell.output("/bin/ps", ["-o", "ppid=", "-p", "\(up)"])) ?? 0
    }
    return (app, tty.hasPrefix("ttys") ? "/dev/" + tty : nil)
  }

  private static func focus(_ pid: Int32) {
    let (app, tty) = owner(of: pid)
    if let tty, let script = script(for: app?.bundleIdentifier, tty: tty) {
      var error: NSDictionary?; NSAppleScript(source: script)?.executeAndReturnError(&error)
      if let error { note(tr("Terminal tab: {0}", error)) } else { return }
    }
    // Other terminals can't show a tab by tty number: we bring the window itself to the front
    if let u = app?.bundleURL { let c = NSWorkspace.OpenConfiguration(); c.activates = true; NSWorkspace.shared.openApplication(at: u, configuration: c) }
  }

  static func script(for bundle: String?, tty: String) -> String? {
    guard tty.range(of: "^/dev/ttys[0-9]+$", options: .regularExpression) != nil else { return nil }
    switch bundle {
    case "com.googlecode.iterm2":
      return """
      tell application id "com.googlecode.iterm2"
        repeat with w in windows
          repeat with t in tabs of w
            repeat with s in sessions of t
              if tty of s is "\(tty)" then
                select w
                select t
                select s
                activate
                return
              end if
            end repeat
          end repeat
        end repeat
      end tell
      """
    case "com.apple.Terminal":
      return """
      tell application id "com.apple.Terminal"
        repeat with w in windows
          repeat with t in tabs of w
            if tty of t is "\(tty)" then
              set selected of t to true
              set index of w to 1
              activate
              return
            end if
          end repeat
        end repeat
      end tell
      """
    default: return nil
    }
  }

  /// New terminal window with the command. The file deletes itself
  static func command(_ run: [String], in cwd: String?) -> String {
    "#!/bin/zsh -il\nrm -f -- \"$0\"\n" + (cwd.map { "cd -- \(Shell.quote($0)) || exit\n" } ?? "") + "exec " + run.map(Shell.quote).joined(separator: " ") + "\n"
  }

  private static func launch(_ run: [String], in cwd: String?) {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("vigil-\(UUID().uuidString).command")
    guard FileManager.default.createFile(atPath: f.path, contents: Data(command(run, in: cwd).utf8), attributes: [.posixPermissions: 0o700]) else { return }
    let running = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.googlecode.iterm2" }
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: running ? "com.googlecode.iterm2" : "com.apple.Terminal") else { return }
    NSWorkspace.shared.open([f], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
  }
}
