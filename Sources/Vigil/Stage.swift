import AppKit
import Carbon.HIToolbox
import IOKit.pwr_mgt
import VigilCore

/// Screen on top of everything: a window per monitor. While it is open, the Mac doesn't sleep
final class Stage {
  /// The panel takes the keyboard and mouse without making Vigil the active app: macOS doesn't always allow this for a keyboard shortcut.
  /// When the screen closes, focus returns by itself to where it was
  private final class Window: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Hover works only in the key window, and there may be several monitors: the key one is the one with the mouse
    func follow(_ view: NSView) { view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)) }
    override func mouseEntered(with event: NSEvent) { if !isKeyWindow { makeKey() } }
  }
  private let library: Library
  private var windows: [NSWindow] = [], hosts: [VisualHost] = [], engine: Engine?, keys: Any?, awake = IOPMAssertionID(0), screens: Any?
  var isOpen: Bool { !windows.isEmpty }
  var onClosed: () -> Void = {}
  private var esc: EventHotKeyRef?, demo: Demo?

  init(library: Library) {
    self.library = library
    // The screen covers the whole monitor, so we catch Esc at system level: it works even if focus stayed with another app
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
      guard EventHotKeyID.of(event).id == 2 else { return OSStatus(eventNotHandledErr) }
      Unmanaged<Stage>.fromOpaque(me!).takeUnretainedValue().close(); return noErr
    }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
  }

  func toggle(_ config: Config) { isOpen ? close() : open(config) }

  func open(_ user: Config, demo: Demo? = nil) {
    guard !isOpen else { return }
    let config = demo?.config ?? user, all = library.visuals(); guard let visual = all.first(where: { $0.id == config.visual }) ?? all.first else { note(tr("No visuals")); return }
    let engine = demo?.engine ?? Engine(library: library, config: config); self.engine = engine; self.demo = demo
    var settings = visual.settings; settings.merge(config.settings[visual.id] ?? [:]) { $1 }
    for screen in NSScreen.screens {
      let w = Window(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.setFrame(screen.frame, display: false); w.level = .screenSaver; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]; w.isReleasedWhenClosed = false; w.animationBehavior = .none; w.hidesOnDeactivate = false; w.becomesKeyOnlyIfNeeded = false
      w.backgroundColor = NSColor(hex: visual.background); w.acceptsMouseMovedEvents = true; w.alphaValue = 0
      let h = VisualHost(library: library, visual: visual, frame: NSRect(origin: .zero, size: screen.frame.size)); w.contentView = h.view; w.follow(h.view)
      h.onReady = { [weak h, weak engine] in
        guard let h, let engine else { return }
        h.send(["hello": true, "settings": settings, "fadeSeconds": config.fadeSeconds, "set": engine.store.all.map(engine.store.json)])
      }
      demo?.attach(h)
      h.onOpen = { [weak self] id in if let demo = self?.demo { demo.open(id); return }; guard let self, let t = self.engine?.store.target(for: id) else { return }; self.close(fade: false); DispatchQueue.main.async { Opener.open(t) } }
      h.onClose = { [weak self] in self?.close() }
      h.load(); w.orderFrontRegardless(); windows.append(w); hosts.append(h)
    }
    engine.onChange = { [weak self, weak engine] c in guard let self, let engine else { return }; let m: [String: Any] = ["set": c.changed.map(engine.store.json), "gone": c.gone]; for h in self.hosts where h.ready { h.send(m) } }
    engine.start(); demo?.start(); demo?.onEnd = { [weak self] in self?.close() }
    (windows.first { $0.frame.contains(NSEvent.mouseLocation) } ?? windows.first)?.makeKeyAndOrderFront(nil)
    NSAnimationContext.runAnimationGroup { $0.duration = 0.35; windows.forEach { $0.animator().alphaValue = 1 } }
    IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Vigil agent screen" as CFString, &awake)
    if RegisterEventHotKey(53, 0, EventHotKeyID(signature: EventHotKeyID.vigil, id: 2), GetApplicationEventTarget(), 0, &esc) != noErr { note(tr("Esc is used by another app: the screen closes with a hotkey")) }
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in if e.keyCode == 53 { self?.close(); return nil }; return e }
    // A monitor was connected or disconnected: we reopen on the new screens
    screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in guard let self else { return }; let play = self.demo != nil; self.close(fade: false); self.open(user, demo: play ? Demo(user) : nil) }
  }

  func close(fade: Bool = true) {
    guard isOpen else { return }
    let old = windows; windows = []; hosts = []; engine?.stop(); engine = nil; if let esc { UnregisterEventHotKey(esc) }; esc = nil; let played = demo; demo = nil; played?.stop()
    if awake != 0 { IOPMAssertionRelease(awake); awake = 0 }
    if let keys { NSEvent.removeMonitor(keys) }; keys = nil
    if let screens { NotificationCenter.default.removeObserver(screens) }; screens = nil
    var gone = false; let end = { if gone { return }; gone = true; old.forEach { $0.orderOut(nil); $0.contentView = nil }; if !self.isOpen { self.onClosed() } }
    guard fade else { end(); return }
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; old.forEach { $0.animator().alphaValue = 0 } }, completionHandler: end)
    // The window covers the whole monitor, so it must go away even if the animation is interrupted
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: end)
  }
}

extension EventHotKeyID {
  static let vigil: OSType = 0x5647_494C
  static func of(_ event: EventRef?) -> EventHotKeyID { var id = EventHotKeyID(); GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id); return id }
}
