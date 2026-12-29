import AppKit
// Draws the app icon: seven circles in a honeycomb, the same mark as in the menu bar. From the project root:
// swiftc assets/icon.swift -o /tmp/vigil-icon && /tmp/vigil-icon assets
let out = URL(fileURLWithPath: CommandLine.arguments[1]), set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
func shape(_ r: CGRect) -> CGPath { NSBezierPath.smooth(r, 186) }
extension NSBezierPath {
  // continuous corners: the curve starts earlier than a plain arc, like system icons
  static func smooth(_ r: CGRect, _ q: CGFloat) -> CGPath {
    let p = CGMutablePath(), e = q * 1.28
    func c(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    let (l, t, w, b) = (r.minX, r.maxY, r.maxX, r.minY)
    p.move(to: c(l + e, t)); p.addLine(to: c(w - e, t)); p.addCurve(to: c(w - q * 0.293, t - q * 0.293), control1: c(w - q * 0.83, t), control2: c(w - q * 0.553, t - q * 0.033)); p.addCurve(to: c(w, t - e), control1: c(w - q * 0.033, t - q * 0.553), control2: c(w, t - q * 0.83))
    p.addLine(to: c(w, b + e)); p.addCurve(to: c(w - q * 0.293, b + q * 0.293), control1: c(w, b + q * 0.83), control2: c(w - q * 0.033, b + q * 0.553)); p.addCurve(to: c(w - e, b), control1: c(w - q * 0.553, b + q * 0.033), control2: c(w - q * 0.83, b))
    p.addLine(to: c(l + e, b)); p.addCurve(to: c(l + q * 0.293, b + q * 0.293), control1: c(l + q * 0.83, b), control2: c(l + q * 0.553, b + q * 0.033)); p.addCurve(to: c(l, b + e), control1: c(l + q * 0.033, b + q * 0.553), control2: c(l, b + q * 0.83))
    p.addLine(to: c(l, t - e)); p.addCurve(to: c(l + q * 0.293, t - q * 0.293), control1: c(l, t - q * 0.83), control2: c(l + q * 0.033, t - q * 0.553)); p.addCurve(to: c(l + e, t), control1: c(l + q * 0.553, t - q * 0.033), control2: c(l + q * 0.83, t))
    p.closeSubpath(); return p
  }
}

/// Every size is drawn on its own: at small ones the lines are thicker and the mark is larger, otherwise it blurs
func icon(_ n: Int) -> Data {
  let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); let c = NSGraphicsContext.current!.cgContext; c.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
  let path = shape(CGRect(x: 100, y: 100, width: 824, height: 824)), rgb = CGColorSpaceCreateDeviceRGB()
  c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(n) / 1024), blur: 24 * CGFloat(n) / 1024, color: CGColor(gray: 0, alpha: 0.3)); c.addPath(path); c.setFillColor(CGColor(gray: 0.13, alpha: 1)); c.fillPath(); c.restoreGState()
  c.saveGState(); c.addPath(path); c.clip()
  c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [CGColor(red: 0.205, green: 0.215, blue: 0.235, alpha: 1), CGColor(red: 0.095, green: 0.10, blue: 0.112, alpha: 1)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []); c.restoreGState()
  let small = n <= 32, step: CGFloat = small ? 218 : 196, radius: CGFloat = small ? 74 : 73, line: CGFloat = n <= 16 ? 0 : small ? 40 : 26
  c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(line)
  for i in 0..<7 {
    let a = CGFloat(i) * .pi / 3, x = 512 + (i == 6 ? 0 : cos(a) * step), y = 512 + (i == 6 ? 0 : sin(a) * step), dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
    if line == 0 { c.fillEllipse(in: dot) } else { c.strokeEllipse(in: dot) }
  }
  return r.representation(using: .png, properties: [:])!
}
try? FileManager.default.removeItem(at: set); try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] { for k in [1, 2] { try! icon(pt * k).write(to: set.appendingPathComponent("icon_\(pt)x\(pt)\(k == 2 ? "@2x" : "").png")) } }
try! icon(1024).write(to: out.appendingPathComponent("icon.png"))
let p = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]); p.waitUntilExit(); exit(p.terminationStatus)
