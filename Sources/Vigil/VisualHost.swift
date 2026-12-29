import WebKit
import VigilCore

enum Policy {
  /// The visual only draws and does nothing else: it has no network, so agent names and tasks can't leave
  static func csp(_ origin: String) -> String {
    "default-src 'none'; script-src \(origin) 'unsafe-inline' 'unsafe-eval'; style-src \(origin) 'unsafe-inline'; img-src \(origin) data: blob:; font-src \(origin) data:; media-src \(origin) data: blob:; connect-src \(origin) data: blob:; worker-src \(origin) blob:; base-uri 'none'; form-action 'none'"
  }
}

/// Shows the visual and passes agents to it
final class VisualHost: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  let view: WKWebView
  var onReady: () -> Void = {}, onOpen: (String) -> Void = { _ in }, onClose: () -> Void = {}, onError: (String) -> Void = { note(tr("visual: {0}", $0)) }
  private let library: Library, visual: Library.Visual
  private(set) var ready = false

  /// WebRTC is not subject to CSP, so we remove it separately
  private static let guardScript = """
  for (const k of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'WebTransport']) { try { Object.defineProperty(window, k, { value: undefined, writable: false, configurable: false }); } catch (e) {} }
  (() => { const say = (m) => webkit.messageHandlers.vigil.postMessage({ type: 'error', message: String(m).slice(0, 600) });
    addEventListener('error', (e) => say(e.message ? `${e.message} (${(e.filename || '').split('/').pop()}:${e.lineno})` : `didn't load ${e.target && (e.target.src || e.target.href)}`), true);
    addEventListener('unhandledrejection', (e) => say(e.reason && e.reason.stack || e.reason));
    addEventListener('securitypolicyviolation', (e) => say(`blocked: ${e.blockedURI} (${e.effectiveDirective}). A visual can only load files from its own folder`));
    const err = console.error; console.error = (...a) => { say(a.join(' ')); err(...a); }; })();
  """

  init(library: Library, visual: Library.Visual, frame: NSRect) {
    self.library = library; self.visual = visual
    let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.mediaTypesRequiringUserActionForPlayback = []
    if #available(macOS 14, *) { c.preferences.inactiveSchedulingPolicy = .none }
    c.userContentController.addUserScript(WKUserScript(source: Self.guardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    // Attach handlers before creating the WKWebView: the configuration is copied at that point
    let proxy = Proxy(); c.setURLSchemeHandler(proxy, forURLScheme: "vigil"); c.userContentController.add(proxy, name: "vigil")
    view = WKWebView(frame: frame, configuration: c)
    super.init(); proxy.host = self
    view.navigationDelegate = self; view.uiDelegate = self; view.autoresizingMask = [.width, .height]; view.underPageBackgroundColor = NSColor(hex: visual.background); view.allowsMagnification = false
  }

  func load(query: [String: String] = [:]) {
    ready = false; var u = URLComponents(string: "vigil://app/visuals/\(visual.id)/index.html")!
    u.queryItems = query.merging(["lang": Text.language]) { a, _ in a }.map { URLQueryItem(name: $0, value: $1) }
    view.load(URLRequest(url: u.url!))
  }

  func send(_ message: [String: Any]) { view.callAsyncJavaScript("vigil.receive(m)", arguments: ["m": message], in: nil, in: .page) { [weak self] r in if case .failure(let e) = r { self?.onError(e.localizedDescription) } } }

  func webView(_ w: WKWebView, start task: WKURLSchemeTask) {
    guard let u = task.request.url, let f = library.file(u.path, visuals: [visual]), let data = try? Data(contentsOf: f) else {
      task.didReceive(HTTPURLResponse(url: task.request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!); task.didFinish(); onError(tr("No file {0}", task.request.url?.path ?? "")); return
    }
    task.didReceive(HTTPURLResponse(url: u, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": Library.mime(f), "Content-Length": "\(data.count)", "Content-Security-Policy": Policy.csp("vigil:"), "Cache-Control": "no-store"])!)
    task.didReceive(data); task.didFinish()
  }
  func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}

  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let d = m.body as? [String: Any] else { return }
    switch d["type"] as? String {
    case "ready": ready = true; onReady()
    case "open": if let id = d["id"] as? String { onOpen(id) }
    case "close": onClose()
    case "error": onError(d["message"] as? String ?? "?")
    default: break
    }
  }

  func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) { decisionHandler(a.request.url?.scheme == "vigil" ? .allow : .cancel) }
  func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
  func webViewWebContentProcessDidTerminate(_ w: WKWebView) { onError(tr("Page process crashed, reloading")); load() }

  private final class Proxy: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    weak var host: VisualHost?
    func webView(_ w: WKWebView, start t: WKURLSchemeTask) { host?.webView(w, start: t) }
    func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { host?.userContentController(c, didReceive: m) }
  }
}

extension NSColor {
  convenience init(hex: String) { let v = Int(hex.dropFirst(), radix: 16) ?? 0; self.init(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
}
