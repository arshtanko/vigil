import AppKit
import Carbon.HIToolbox
import ServiceManagement
import VigilCore

/// The app lives in the menu bar and waits for a keyboard shortcut
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
  static let show = Notification.Name("app.vigil.show"), bundle = "app.vigil.Vigil"
  private let library = Library(), item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private lazy var stage = Stage(library: library)
  private var config = Config(), hotkey: EventHotKeyRef?, bound: Hotkey?, problem: String?
  private var file: URL { library.user.appendingPathComponent("config.json") }

  static func run() { let app = NSApplication.shared, me = App(); app.delegate = me; app.setActivationPolicy(.accessory); withExtendedLifetime(me) { app.run() } }

  func applicationDidFinishLaunching(_ n: Notification) {
    item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: "Vigil"); let menu = NSMenu(); menu.delegate = self; item.menu = menu
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
      guard EventHotKeyID.of(event).id == 1 else { return OSStatus(eventNotHandledErr) }
      Unmanaged<App>.fromOpaque(me!).takeUnretainedValue().toggle(); return noErr
    }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    DistributedNotificationCenter.default().addObserver(self, selector: #selector(toggle), name: Self.show, object: nil, suspensionBehavior: .deliverImmediately)
    handle(); reload()
  }

  /// The vigil command next to the settings: skills and agents find the app by it, wherever it lies
  private func handle() {
    guard let tool = Bundle.main.executablePath else { return }; let f = library.user.appendingPathComponent("vigil"), text = "#!/bin/sh\nexec \(Shell.quote(tool)) \"$@\"\n"
    guard (try? String(contentsOf: f, encoding: .utf8)) != text else { return }
    try? FileManager.default.createDirectory(at: library.user, withIntermediateDirectories: true); try? text.write(to: f, atomically: true, encoding: .utf8); try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
  }

  private func reload() {
    config = Config(file); let want = Hotkey(config.hotkey); guard want != bound || want == nil || hotkey == nil else { return }
    if let hotkey { UnregisterEventHotKey(hotkey) }; hotkey = nil; bound = want
    guard let want else { problem = tr("Unknown hotkey “{0}”", config.hotkey); return }
    let r = RegisterEventHotKey(want.key, want.mods, EventHotKeyID(signature: EventHotKeyID.vigil, id: 1), GetApplicationEventTarget(), 0, &hotkey)
    problem = r == noErr ? nil : tr("{0} is already taken", want.label)
  }

  @objc func toggle() { reload(); stage.toggle(config) }

  func menuNeedsUpdate(_ menu: NSMenu) {
    reload(); menu.removeAllItems(); let add = { (m: NSMenu, title: String, action: Selector?) -> NSMenuItem in let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; m.addItem(i); return i }
    _ = add(menu, tr("Open screen") + (hotkey != nil ? "   \(bound!.label)" : ""), #selector(toggle)); if let problem { _ = add(menu, problem, nil) }
    _ = add(menu, tr("Play the demo"), #selector(demo))
    menu.addItem(.separator())
    let all = library.visuals(), sub = NSMenu(); for v in all { let i = add(sub, v.name, #selector(pick)); i.representedObject = v.id; i.state = v.id == config.visual ? .on : .off }
    sub.addItem(.separator()); _ = add(sub, tr("Ask an agent for a new visual…"), #selector(brief))
    add(menu, tr("Visual"), nil).submenu = sub
    let harnesses = NSMenu(); harnesses.autoenablesItems = false
    let available = Engine.availableAdapters(library: library)
    var customDivided = false
    for a in available {
      if a.own && !customDivided { harnesses.addItem(.separator()); customDivided = true }
      let i = add(harnesses, a.name, #selector(toggleAdapter))
      i.representedObject = a.id
      i.state = config.isAdapterEnabled(a.id) ? .on : .off
    }
    harnesses.addItem(.separator())
    let allEnabled = available.allSatisfy { config.isAdapterEnabled($0.id) }
    let allDisabled = available.allSatisfy { !config.isAdapterEnabled($0.id) }
    let enableAll = add(harnesses, tr("Enable all"), #selector(enableAllAdapters)); enableAll.isEnabled = !allEnabled
    let disableAll = add(harnesses, tr("Disable all"), #selector(disableAllAdapters)); disableAll.isEnabled = !allDisabled
    add(menu, tr("Harnesses"), nil).submenu = harnesses
    let stay = NSMenu(); for (hours, title) in [(0.25, tr("after 15 minutes")), (1, tr("after an hour")), (3, tr("after 3 hours")), (12, tr("after 12 hours")), (24, tr("after a day"))] { let i = add(stay, title, #selector(keep)); i.representedObject = hours; i.state = hours == config.keepHours ? .on : .off }
    stay.addItem(.separator()); add(stay, tr("Keep open chats"), #selector(keepOpen)).state = config.keepOpen ? .on : .off
    add(menu, tr("Remove finished agents"), nil).submenu = stay
    _ = add(menu, tr("Visuals and adapters folder"), #selector(folder)); _ = add(menu, tr("Settings…"), #selector(settings))
    add(menu, tr("Launch at login"), #selector(login)).state = SMAppService.mainApp.status == .enabled ? .on : .off
    menu.addItem(.separator()); add(menu, tr("Quit Vigil"), #selector(NSApplication.terminate)).target = NSApp
  }

  @objc private func demo() { reload(); if !stage.isOpen { stage.open(config, demo: Demo(config)) } }
  @objc private func pick(_ i: NSMenuItem) { save("visual", i.representedObject as! String) }
  @objc private func toggleAdapter(_ i: NSMenuItem) {
    let id = i.representedObject as! String
    var next = config.disabledAdapters
    if next.contains(id) { next.remove(id) } else { next.insert(id) }
    save("disabledAdapters", next.sorted())
  }
  @objc private func enableAllAdapters() { save("disabledAdapters", [String]()) }
  @objc private func disableAllAdapters() { save("disabledAdapters", Engine.availableAdapters(library: library).map(\.id).sorted()) }
  @objc private func keep(_ i: NSMenuItem) { save("keepHours", i.representedObject as! Double) }
  @objc private func keepOpen() { save("keepOpen", !config.keepOpen) }
  /// A task for the person's agent: with paths to the instructions and the command of this exact copy of the app
  @objc private func brief() {
    let guide = library.resources.appendingPathComponent("AGENTS.md").path, tool = Bundle.main.executablePath ?? "vigil"
    let text = tr("Make a visual for Vigil. Read the guide: {0}\nThe vigil command it mentions: {1}\n\nWhat I want: ", guide, Shell.quote(tool))
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    alert(tr("Brief copied"), tr("Paste it to your agent and describe the look you want. The visual will appear in this menu when it is done."))
  }
  @objc private func folder() { for d in ["visuals", "adapters"] { try? FileManager.default.createDirectory(at: library.user.appendingPathComponent(d), withIntermediateDirectories: true) }; NSWorkspace.shared.open(library.user) }
  @objc private func settings() {
    if !FileManager.default.fileExists(atPath: file.path) { save("hotkey", config.hotkey); save("visual", config.visual); save("keepHours", config.keepHours); save("fadeMinutes", config.fadeMinutes); save("disabledAdapters", config.disabledAdapters.sorted()) }
    NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
  }
  @objc private func login() { do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } } catch { alert(error.localizedDescription) } }
  private func save(_ k: String, _ v: Any) { do { try Config.set(k, v, in: file) } catch { alert("\(error)") }; reload() }
  private func alert(_ s: String, _ info: String = "") { NSApp.activate(ignoringOtherApps: true); let a = NSAlert(); a.messageText = s; a.informativeText = info; a.runModal() }
}
