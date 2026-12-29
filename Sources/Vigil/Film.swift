import AppKit
import AVFoundation
import ScreenCaptureKit
import VigilCore

/// A window under the desktop wallpaper: it doesn't bother the person, and the page in it runs as on a real screen
final class Backstage: NSWindow {
  override var occlusionState: NSWindow.OcclusionState { .visible }
  init(_ size: NSSize) {
    super.init(contentRect: NSRect(origin: NSScreen.main?.frame.origin ?? .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1); isReleasedWhenClosed = false; ignoresMouseEvents = true; animationBehavior = .none; collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
  }
}

/// Writes its one window to an mp4. The rest of the screen doesn't go into the recording
final class Film: NSObject, SCStreamOutput, SCStreamDelegate {
  private let file: URL, size: CGSize, writer: AVAssetWriter, input: AVAssetWriterInput, queue = DispatchQueue(label: "vigil.film")
  private var stream: SCStream?, number = 0, first = true, closing = false, opening = false, seen = 0.0, guardian: DispatchSourceTimer?; private(set) var frames = 0, lost = 0, breaks = 0, reason: String?

  init(_ file: URL, size: CGSize) throws {
    try? FileManager.default.removeItem(at: file); self.file = file; self.size = size; writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height, AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 7_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalDurationKey: 4]])
    input.expectsMediaDataInRealTime = true; writer.add(input); writer.shouldOptimizeForNetworkUse = true; super.init()
  }

  func start(_ number: Int) async throws { self.number = number; writer.startWriting(); try await open()
    let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now() + 2, repeating: 0.5); t.setEventHandler { [weak self] in guard let self, self.seen > 0, ProcessInfo.processInfo.systemUptime - self.seen > 2 else { return }; self.resume(nil) }; t.resume(); guardian = t
  }

  private func open() async throws {
    let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let w = all.windows.first(where: { Int($0.windowID) == number }) else { throw CocoaError(.fileNoSuchFile) }
    let c = SCStreamConfiguration(); c.width = Int(size.width); c.height = Int(size.height); c.minimumFrameInterval = CMTime(value: 1, timescale: 30); c.showsCursor = false; c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange; c.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2; c.colorSpaceName = CGColorSpace.sRGB; c.queueDepth = 8; c.scalesToFit = true
    let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: self); try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue); try await s.startCapture(); stream = s
  }

  /// Under load macOS sometimes cuts the recording itself or silently stops sending frames: we start over and write to the same file
  private func resume(_ e: Error?) {
    guard !closing, !opening, reason == nil else { return }; guard breaks < 12 else { reason = e?.localizedDescription ?? tr("the system sends no frames"); return }
    breaks += 1; opening = true; let old = stream
    Task { try? await old?.stopCapture(); var fault: String?; do { try await self.open() } catch { fault = error.localizedDescription }; let f = fault; self.queue.async { self.opening = false; self.seen = ProcessInfo.processInfo.systemUptime; self.reason = self.reason ?? f } }
  }

  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
    guard let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first, info[.status] as? Int == SCFrameStatus.complete.rawValue, writer.status == .writing else { return }
    seen = ProcessInfo.processInfo.systemUptime
    if first { first = false; writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(b)) }
    if input.isReadyForMoreMediaData, input.append(b) { frames += 1 } else { lost += 1; if writer.status == .failed { reason = reason ?? "\(writer.error!)" } }
  }

  /// If the person stopped the recording, we don't resume
  func stream(_ s: SCStream, didStopWithError e: Error) { queue.async { if (e as NSError).code == -3821 { self.resume(e) } else if !self.closing { self.reason = self.reason ?? e.localizedDescription } } }

  func stop() async -> Bool { queue.sync { closing = true; guardian?.cancel() }; try? await stream?.stopCapture(); queue.sync { input.markAsFinished() }; await writer.finishWriting(); return writer.status == .completed }
}
