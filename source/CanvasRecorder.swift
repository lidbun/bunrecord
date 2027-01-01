import AppKit
import AVFoundation
import CoreVideo
import ImageIO
import CoreGraphics
import Darwin
import UniformTypeIdentifiers

enum RecorderError: LocalizedError {
    case message(String, String)
    var errorDescription: String? {
        if case .message(let en, _) = self { return en }
        return nil
    }
    var text: InterfaceText {
        if case .message(let en, let zh) = self { return InterfaceText(en: en, zh: zh) }
        return InterfaceText(en: "Unknown error", zh: "未知错误")
    }
}
struct Session: Codable {
    let document: String
    let maxEdge: Int
    let created: Date
}
struct CaptureResult {
    let kind: String
    let message: String
}

// Photoshop only reads live composite pixels. All resizing/matting/encoding and
// project writes happen here, in the independent macOS process.
private let bridgeProtocol = 1
private func bridgeDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/bunrecord/bridge-v1", isDirectory: true)
}
private struct BridgeMarker: Decodable {
    let protocolVersion: Int
    let token: String
    enum CodingKeys: String, CodingKey { case protocolVersion = "protocol", token }
}
private struct BridgeHeartbeat: Decodable {
    let protocolVersion: Int
    let token: String
    let time: Double
    enum CodingKeys: String, CodingKey { case protocolVersion = "protocol", token, time }
}
private struct BridgeReply: Decodable {
    let protocolVersion: Int
    let id: String
    let token: String
    let kind: String
    let message: String
    let detail: String?
    let width: Int?
    let height: Int?
    let left: Int?
    let top: Int?
    let right: Int?
    let bottom: Int?
    let pixelWidth: Int?
    let pixelHeight: Int?
    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol", id, token, kind, message, detail, width, height, left, top, right, bottom, pixelWidth, pixelHeight
    }
}
private func writeBridgeJPEG(reply: BridgeReply, raw: Data, destination: URL, maxEdge: Int) throws {
    guard let w = reply.width, let h = reply.height, let pw = reply.pixelWidth, let ph = reply.pixelHeight,
          let left = reply.left, let top = reply.top, let right = reply.right, let bottom = reply.bottom,
          (1...maxEdge).contains(w), (1...maxEdge).contains(h),
          (1...maxEdge).contains(pw), (1...maxEdge).contains(ph),
          left >= 0, top >= 0, right > left, bottom > top, right <= w, bottom <= h,
          raw.count == pw * ph * 3,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let provider = CGDataProvider(data: raw as CFData),
          let image = CGImage(width: pw, height: ph, bitsPerComponent: 8, bitsPerPixel: 24,
                              bytesPerRow: pw * 3, space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true,
                              intent: .relativeColorimetric),
          let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw RecorderError.message("Invalid direct-capture RGB data", "直读像素数据无效") }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: left, y: h - bottom, width: right - left, height: bottom - top))
    guard let composite = context.makeImage(),
          let writer = CGImageDestinationCreateWithURL(destination as CFURL, "public.jpeg" as CFString, 1, nil)
    else { throw RecorderError.message("Could not create JPEG frame", "无法创建 JPEG 帧") }
    CGImageDestinationAddImage(writer, composite, [kCGImageDestinationLossyCompressionQuality as String: 0.92] as CFDictionary)
    guard CGImageDestinationFinalize(writer) else { throw RecorderError.message("Could not encode JPEG", "JPEG 编码失败") }
}
// Read only aggregate event ages and mouse button state; no event monitor or input log.
private let quietWindow: TimeInterval = 2.0
private let drawingEventTypes: [CGEventType] = [
    .leftMouseDown, .leftMouseDragged, .leftMouseUp,
    .rightMouseDown, .rightMouseDragged, .rightMouseUp,
    .otherMouseDown, .otherMouseDragged, .otherMouseUp,
    .scrollWheel, .keyDown, .keyUp
]
private func photoshopForeground() -> Bool {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.adobe.Photoshop"
}
private func pointerHeld() -> Bool {
    [CGMouseButton.left, .right, .center].contains {
        CGEventSource.buttonState(.combinedSessionState, button: $0)
    }
}
private func recentInput(within seconds: TimeInterval) -> Bool {
    drawingEventTypes.contains {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < seconds
    }
}
private func captureCanvas(destination: URL, expected: String, maxEdge: Int, automatic: Bool) throws -> CaptureResult {
    guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.adobe.Photoshop" }) else {
        return CaptureResult(kind: "WAIT", message: "PHOTOSHOP_NOT_RUNNING")
    }
    let fm = FileManager.default
    let dir = bridgeDirectory()
    let markerURL = dir.appendingPathComponent("bridge.json")
    let readyURL = dir.appendingPathComponent("ready.json")
    guard let markerData = try? Data(contentsOf: markerURL),
          let marker = try? JSONDecoder().decode(BridgeMarker.self, from: markerData),
          marker.protocolVersion == bridgeProtocol, UUID(uuidString: marker.token) != nil,
          let heartbeatData = try? Data(contentsOf: readyURL),
          let heartbeat = try? JSONDecoder().decode(BridgeHeartbeat.self, from: heartbeatData),
          heartbeat.protocolVersion == bridgeProtocol, heartbeat.token == marker.token,
          abs(Date().timeIntervalSince1970 * 1000 - heartbeat.time) < 15000
    else { return CaptureResult(kind: "WAIT", message: "BRIDGE_NOT_CONNECTED") }
    guard [1280, 1600, 1920, 2560].contains(maxEdge) else {
        throw RecorderError.message("Invalid capture size", "采集分辨率无效")
    }
    // Clean only abandoned recorder-generated exchange files (not artwork).
    if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
        for item in items {
            let stem = item.deletingPathExtension().lastPathComponent
            let isReply = stem.hasPrefix("reply-") && item.pathExtension == "json"
            let isPixels = stem.hasPrefix("pixels-") && item.pathExtension == "rgb"
            if (isReply || isPixels), UUID(uuidString: String(stem.dropFirst(isReply ? 6 : 7))) != nil,
               let modified = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date().timeIntervalSince(modified) > 300 {
                try? fm.removeItem(at: item)
            }
        }
    }
    let id = UUID().uuidString.lowercased()
    let requestURL = dir.appendingPathComponent("request.json")
    let responseURL = dir.appendingPathComponent("reply-\(id).json")
    let rawURL = dir.appendingPathComponent("pixels-\(id).rgb")
    // Only one process uses this mailbox. The token and short expiry prevent
    // stale requests after either app is restarted. The old JSX path is removed.
    let deadline = Date().addingTimeInterval(12)
    var request: [String: Any] = [
        "protocol": bridgeProtocol, "id": id, "token": marker.token,
        "expected": expected, "maxEdge": maxEdge, "expires": deadline.timeIntervalSince1970 * 1000
    ]
    // Automatic sampling is allowed only while Photoshop is in front and quiet.
    // If the user resumes before the bridge answers, abandon the request.
    func mustYield() -> Bool {
        let front = photoshopForeground()
        if automatic && !front { return true }
        return front && (pointerHeld() || recentInput(within: quietWindow))
    }
    if mustYield() { return CaptureResult(kind: "WAIT", message: "DRAWING_RESUMED") }
    request["startBy"] = Date().timeIntervalSince1970 * 1000 + (automatic ? 900.0 : 1500.0)
    try JSONSerialization.data(withJSONObject: request).write(to: requestURL, options: .atomic)
    defer {
        try? Data("{}".utf8).write(to: requestURL, options: .atomic)
        try? fm.removeItem(at: responseURL)
        try? fm.removeItem(at: rawURL)
    }
    while Date() < deadline {
        if let data = try? Data(contentsOf: responseURL),
           let reply = try? JSONDecoder().decode(BridgeReply.self, from: data),
           reply.protocolVersion == bridgeProtocol, reply.id == id, reply.token == marker.token {
            if reply.kind == "WAIT" {
                if let detail = reply.detail { NSLog("bunrecord Bridge: %@", detail) }
                return CaptureResult(kind: "WAIT", message: reply.message)
            }
            guard reply.kind == "OK", reply.message.hasPrefix("/"),
                  ["psd", "psb"].contains(URL(fileURLWithPath: reply.message).pathExtension.lowercased()),
                  expected.isEmpty || expected.precomposedStringWithCanonicalMapping == reply.message.precomposedStringWithCanonicalMapping
            else { throw RecorderError.message("Unexpected bridge response", "采集桥接返回无效") }
            // Validate length from filesystem metadata before reading the buffer.
            guard let pw = reply.pixelWidth, let ph = reply.pixelHeight,
                  (1...maxEdge).contains(pw), (1...maxEdge).contains(ph),
                  let length = try? rawURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  length == pw * ph * 3
            else { throw RecorderError.message("Incomplete bridge pixels", "桥接像素数据不完整") }
            let raw = try Data(contentsOf: rawURL)
            try writeBridgeJPEG(reply: reply, raw: raw, destination: destination, maxEdge: maxEdge)
            return CaptureResult(kind: "OK", message: reply.message)
        }
        if mustYield() { return CaptureResult(kind: "WAIT", message: "DRAWING_RESUMED") }
        Thread.sleep(forTimeInterval: 0.05)
    }
    return CaptureResult(kind: "WAIT", message: "BRIDGE_TIMEOUT")
}

func frameFiles(in directory: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.range(of: "^frame-[0-9]{8}\\.jpg$", options: .regularExpression) != nil }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}
func frameNumber(_ url: URL) -> Int {
    Int(url.deletingPathExtension().lastPathComponent.dropFirst(6)) ?? 0
}
func loadImage(_ url: URL) throws -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw RecorderError.message("Could not read frame: " + url.lastPathComponent, "无法读取帧：" + url.lastPathComponent)
    }
    return image
}

func exportMovie(frames: [URL], fps: Int, destination: URL, progress: @escaping (Int) -> Void) throws {
    guard let first = frames.first else { throw RecorderError.message("No frames have been recorded", "还没有录制帧") }
    let firstImage = try loadImage(first)
    let width = max(2, firstImage.width - firstImage.width % 2)
    let height = max(2, firstImage.height - firstImage.height % 2)
    // All work is written to a temporary local file until export succeeds.
    let temporary = destination.deletingLastPathComponent().appendingPathComponent(".canvas-recorder-" + UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: temporary) }
    let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: max(1_000_000, min(24_000_000, width * height * 6)),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ])
    guard writer.canAdd(input) else { throw RecorderError.message("This Mac does not support the video encoding dimensions", "当前 Mac 不支持指定视频编码尺寸") }
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? RecorderError.message("Video encoder could not start", "视频编码器无法启动") }
    writer.startSession(atSourceTime: .zero)
    defer { if writer.status == .writing { writer.cancelWriting() } }
    for (index, frame) in frames.enumerated() {
        try autoreleasepool {
            let deadline = Date().addingTimeInterval(30)
            while !input.isReadyForMoreMediaData {
                if writer.status != .writing || Date() > deadline {
                    throw writer.error ?? RecorderError.message("Video encoding timed out", "视频编码等待超时")
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
            let image = try loadImage(frame)
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let pixel = buffer else { throw RecorderError.message("Could not allocate a video frame", "无法分配视频帧") }
            try {
            guard CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else {
                throw RecorderError.message("Could not lock the video frame", "无法锁定视频帧")
            }
            defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
            guard let base = CVPixelBufferGetBaseAddress(pixel),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: space,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { throw RecorderError.message("Could not draw video frame", "无法绘制视频帧") }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let scale = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
            let w = Double(image.width) * scale, h = Double(image.height) * scale
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2, width: w, height: h))
            }()
            let time = CMTime(value: Int64(index), timescale: Int32(fps))
            let appended = adaptor.append(pixel, withPresentationTime: time)
            guard appended else { throw writer.error ?? RecorderError.message("Could not append video frame", "视频帧写入失败") }
        }
        if index % 10 == 0 || index + 1 == frames.count { progress(index + 1) }
    }
    writer.endSession(atSourceTime: CMTime(value: Int64(frames.count), timescale: Int32(fps)))
    input.markAsFinished()
    let completion = DispatchSemaphore(value: 0)
    writer.finishWriting { completion.signal() }
    guard completion.wait(timeout: .now() + 120) == .success, writer.status == .completed else {
        throw writer.error ?? RecorderError.message("Video encoding did not finish successfully", "视频尚未正常完成编码")
    }
    if FileManager.default.fileExists(atPath: destination.path) {
        // NSSavePanel requests permission before replacing a chosen file.
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
    } else { try FileManager.default.moveItem(at: temporary, to: destination) }
}

// One pending interval at most; no catch-up captures. Pure logic for self-tests.
struct QuietIntervalClock {
    var lastTick: TimeInterval
    var autoPause: Bool
    var lastInput: TimeInterval?
    var elapsed: TimeInterval = 0
    var isIdle = true
    var initialPending = true
    var workSinceFrame = false
    var tailPending = false

    init(now: TimeInterval, autoPause: Bool) {
        lastTick = now
        self.autoPause = autoPause
        isIdle = autoPause
    }

    mutating func tick(now: TimeInterval, frontmost: Bool, inputObserved: Bool,
                       penDown: Bool, quiet: Bool, captureBusy: Bool, interval: TimeInterval) -> Bool {
        let delta = max(0, min(1, now - lastTick))
        lastTick = now
        guard frontmost else {
            if autoPause && workSinceFrame { tailPending = true }
            isIdle = autoPause
            lastInput = nil
            return false
        }
        if inputObserved || penDown {
            lastInput = now
            workSinceFrame = true
            tailPending = false
        }
        let active = !autoPause || (lastInput.map { now - $0 < 10 } ?? false)
        if active && !isIdle && (!autoPause || workSinceFrame) { elapsed = min(interval, elapsed + delta) }
        if !active && workSinceFrame { tailPending = true }
        isIdle = !active
        // No action until the pen and tools are quiet. No backlog if busy.
        return quiet && !penDown && !captureBusy && !inputObserved &&
            (initialPending || elapsed >= interval || (autoPause && tailPending))
    }

    mutating func frameRequested() {
        initialPending = false
        elapsed = 0
        workSinceFrame = false
        tailPending = false
    }
}
func verifyIdleClock() -> Bool {
    func step(_ clock: inout QuietIntervalClock, _ sec: Double, input: Bool = false,
              front: Bool = true, pen: Bool = false, quiet: Bool = true, busy: Bool = false,
              interval: Double = 5) -> Bool {
        return clock.tick(now: sec, frontmost: front, inputObserved: input, penDown: pen,
                          quiet: quiet, captureBusy: busy, interval: interval)
    }
    var c = QuietIntervalClock(now: 0, autoPause: true)
    guard !step(&c, 1, front: false), !step(&c, 2, input: true, pen: true, quiet: false),
          !step(&c, 3, quiet: false), step(&c, 4) else { return false }
    c.frameRequested()
    for i in 5...20 {
        guard !step(&c, Double(i)) else { return false }
    }
    guard c.isIdle, !step(&c, 21, input: true), !c.isIdle else { return false }
    // Continuous drawing never starts a capture, however overdue.
    for i in 22...40 {
        guard !step(&c, Double(i), input: true, pen: true, quiet: false) else { return false }
    }
    guard !step(&c, 41, quiet: false), !step(&c, 42, busy: true), step(&c, 43) else { return false }
    c.frameRequested()
    guard !step(&c, 44), !step(&c, 45, input: true), !step(&c, 46, front: false),
          !step(&c, 47, front: false), !step(&c, 48, quiet: false), step(&c, 49) else { return false }
    c.frameRequested()
    guard !step(&c, 50), !step(&c, 51) else { return false }
    var tail = QuietIntervalClock(now: 0, autoPause: true)
    guard step(&tail, 1, interval: 60) else { return false }
    tail.frameRequested()
    guard !step(&tail, 2, input: true, interval: 60) else { return false }
    for i in 3...11 { guard !step(&tail, Double(i), interval: 60) else { return false } }
    guard !step(&tail, 12, busy: true, interval: 60), tail.isIdle, step(&tail, 13, interval: 60) else { return false }
    tail.frameRequested()
    guard !step(&tail, 14, interval: 60) else { return false }
    var always = QuietIntervalClock(now: 0, autoPause: false)
    guard step(&always, 1) else { return false }
    always.frameRequested()
    for i in 2...7 { guard !step(&always, Double(i), pen: true, quiet: false) else { return false } }
    guard !step(&always, 8, front: false), step(&always, 9) else { return false }
    always.frameRequested()
    return !step(&always, 10)
}

private let appBrand = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Canvas Recorder"

enum InterfaceLanguage: String {
    case english = "en"
    case chinese = "zh-Hans"
}
struct InterfaceText {
    let en: String
    let zh: String
    func value(_ language: InterfaceLanguage) -> String { language == .english ? en : zh }
}

private func errorText(_ error: Error) -> InterfaceText {
    if let ownError = error as? RecorderError { return ownError.text }
    return InterfaceText(en: error.localizedDescription, zh: error.localizedDescription)
}
private func waitText(_ code: String) -> InterfaceText {
    switch code {
    case "PHOTOSHOP_NOT_RUNNING": return InterfaceText(en: "Open Photoshop 2025 first.", zh: "请先打开 Photoshop 2025。")
    case "NO_DOCUMENT": return InterfaceText(en: "No Photoshop document is open.", zh: "Photoshop 没有打开文件。")
    case "NOT_SAVED": return InterfaceText(en: "Save the document as a local PSD or PSB first.", zh: "请先将文件保存为本地 PSD/PSB。")
    case "WRONG_FORMAT": return InterfaceText(en: "Open a saved local PSD or PSB.", zh: "请打开并保存本地 PSD 或 PSB 文件。")
    case "BRIDGE_NOT_CONNECTED": return InterfaceText(en: "Bridge not connected. In Photoshop: Plugins → bunrecord Bridge → Connect to bunrecord.", zh: "桥接未连接。请在 Photoshop：插件 → bunrecord Bridge → 连接 bunrecord。")
    case "BRIDGE_TIMEOUT": return InterfaceText(en: "Bridge timed out. Check Photoshop and Connection status.", zh: "桥接响应超时。请检查 Photoshop 及连接状态。")
    case "PIXELS_UNAVAILABLE": return InterfaceText(en: "Photoshop pixels unavailable; this frame was skipped.", zh: "Photoshop 暂时无法读取像素，已跳过本帧。")
    case "CANCELLED", "DRAWING_RESUMED": return InterfaceText(en: "Capture skipped to keep Photoshop responsive.", zh: "为保持 Photoshop 流畅，已跳过本次采样。")
    case "OTHER_DOCUMENT": return InterfaceText(en: "Return to the PSD for this recording project.", zh: "当前画布不是录制中的 PSD，请切回原文件。")
    default: return InterfaceText(en: code, zh: code)
    }
}

final class RecorderController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var folder: URL?
    var session: Session?
    var recording = false
    var busy = false
    var exporting = false
    var timer: Timer?
    var count = 0
    var nextFrameNumber = 1
    var idleClock: QuietIntervalClock?
    var previousInputPoll: TimeInterval = 0
    var language = InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: "preferredLanguage") ?? "en") ?? .english
    var lastStatus = InterfaceText(en: "Choose a project folder and open a saved PSD or PSB in Photoshop.",
                                   zh: "选择项目文件夹，然后在 Photoshop 打开已保存的 PSD 或 PSB。")
    let titleLabel = NSTextField(labelWithString: appBrand)
    let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let folderHeading = NSTextField(labelWithString: "")
    let intervalHeading = NSTextField(labelWithString: "")
    let edgeHeading = NSTextField(labelWithString: "")
    let fpsHeading = NSTextField(labelWithString: "FPS")
    let autoPauseHeading = NSTextField(labelWithString: "")
    let autoPause = NSSwitch()
    let statusDot = NSView()
    let activityLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    let frameLabel = NSTextField(labelWithString: "0 frames")
    let intervalField = NSTextField(string: "60")
    let edgePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let fpsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let choose = NSButton(title: "", target: nil, action: nil)
    let start = NSButton(title: "", target: nil, action: nil)
    let snap = NSButton(title: "", target: nil, action: nil)
    let export = NSButton(title: "Export MP4…", target: nil, action: nil)
    let reveal = NSButton(title: "", target: nil, action: nil)
    let quitMenu = NSMenuItem(title: "", action: nil, keyEquivalent: "q")

    func tr(_ en: String, _ zh: String) -> String { language == .english ? en : zh }
    func setStatus(_ en: String, _ zh: String) {
        lastStatus = InterfaceText(en: en, zh: zh)
        statusLabel.stringValue = lastStatus.value(language)
        statusLabel.toolTip = statusLabel.stringValue
    }

    // A real system-composited, behind-window glass effect. No animated assets,
    // custom blur filter, shaders, continuously refreshed images, or gradients.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let width: CGFloat = 680
        let height: CGFloat = 365
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = appBrand
        window.delegate = self
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true

        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        window.contentView = glass

        let tint = NSView()
        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.15).cgColor
        glass.addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            tint.topAnchor.constraint(equalTo: glass.topAnchor),
            tint.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])

        func row(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = spacing
            return stack
        }
        func column(_ views: [NSView], spacing: CGFloat = 6) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = spacing
            return stack
        }
        func spacer() -> NSView {
            let view = NSView()
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return view
        }
        func divider(vertical: Bool = false) -> NSView {
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor(white: 1, alpha: 0.15).cgColor
            if vertical {
                view.widthAnchor.constraint(equalToConstant: 1).isActive = true
                view.heightAnchor.constraint(equalToConstant: 20).isActive = true
            } else {
                view.heightAnchor.constraint(equalToConstant: 1).isActive = true
            }
            return view
        }
        func setLabelStyle(_ view: NSTextField, size: CGFloat = 12, weight: NSFont.Weight = .regular) {
            view.font = .systemFont(ofSize: size, weight: weight)
            view.textColor = NSColor.white.withAlphaComponent(0.74)
            view.lineBreakMode = .byTruncatingTail
            view.maximumNumberOfLines = 1
        }

        // Preserve the window's real traffic lights. The title and language
        // selector sit alongside them in the transparent titlebar.
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        languagePopup.addItems(withTitles: ["English", "简体中文"])
        languagePopup.selectItem(at: language == .english ? 0 : 1)
        languagePopup.target = self
        languagePopup.action = #selector(changeLanguage)
        languagePopup.controlSize = .regular
        languagePopup.widthAnchor.constraint(equalToConstant: 116).isActive = true
        let header = row([titleLabel, spacer(), languagePopup])
        header.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 81),
            header.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -19),
            header.topAnchor.constraint(equalTo: glass.topAnchor, constant: 4),
            header.heightAnchor.constraint(equalToConstant: 34)
        ])
        let headerLine = divider()
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(headerLine)
        NSLayoutConstraint.activate([
            headerLine.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            headerLine.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 5)
        ])

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 5
        statusDot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 10).isActive = true
        activityLabel.font = .systemFont(ofSize: 15, weight: .medium)
        activityLabel.textColor = NSColor.white.withAlphaComponent(0.91)
        frameLabel.font = .monospacedDigitSystemFont(ofSize: 23, weight: .medium)
        frameLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        let statusRow = row([statusDot, activityLabel, divider(vertical: true), frameLabel, spacer()], spacing: 12)
        statusRow.heightAnchor.constraint(equalToConstant: 32).isActive = true

        for label in [folderHeading, intervalHeading, edgeHeading, fpsHeading, autoPauseHeading] { setLabelStyle(label) }
        folderHeading.font = .systemFont(ofSize: 12, weight: .medium)
        choose.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Project folder")
        choose.imagePosition = .imageLeft
        choose.alignment = .left
        choose.bezelStyle = .rounded
        choose.controlSize = .large
        choose.heightAnchor.constraint(equalToConstant: 34).isActive = true
        if let cell = choose.cell as? NSButtonCell { cell.lineBreakMode = .byTruncatingMiddle }
        let project = column([folderHeading, choose])

        intervalField.controlSize = .large
        intervalField.alignment = .left
        intervalField.font = .systemFont(ofSize: 13)
        intervalField.placeholderString = "60"
        intervalField.widthAnchor.constraint(equalToConstant: 106).isActive = true
        intervalField.heightAnchor.constraint(equalToConstant: 30).isActive = true
        edgePopup.addItems(withTitles: ["1280", "1600", "1920", "2560"])
        edgePopup.selectItem(withTitle: "1600")
        edgePopup.controlSize = .large
        edgePopup.widthAnchor.constraint(equalToConstant: 124).isActive = true
        edgePopup.heightAnchor.constraint(equalToConstant: 30).isActive = true
        fpsPopup.addItems(withTitles: ["6", "12", "24", "30"])
        fpsPopup.selectItem(withTitle: "24")
        fpsPopup.controlSize = .large
        fpsPopup.widthAnchor.constraint(equalToConstant: 76).isActive = true
        fpsPopup.heightAnchor.constraint(equalToConstant: 30).isActive = true

        autoPause.state = .on
        autoPause.controlSize = .regular
        autoPauseHeading.font = .systemFont(ofSize: 13, weight: .medium)
        autoPauseHeading.textColor = NSColor.white.withAlphaComponent(0.90)
        let settingRow = row([
            column([intervalHeading, intervalField]),
            column([edgeHeading, edgePopup]),
            column([fpsHeading, fpsPopup]),
            spacer(),
            divider(vertical: true),
            autoPause,
            autoPauseHeading
        ], spacing: 14)
        settingRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true

        let buttons = [start, snap, export, reveal]
        for button in buttons {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        start.keyEquivalent = "\r"
        reveal.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Folder")
        reveal.imagePosition = .imageLeft
        let footer = row(buttons, spacing: 10)
        footer.distribution = .fillEqually

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = NSColor.white.withAlphaComponent(0.61)
        statusLabel.maximumNumberOfLines = 2
        statusLabel.isSelectable = true
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true

        let separator = divider()
        let body = column([statusRow, project, settingRow, separator, footer, statusLabel], spacing: 13)
        body.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 22),
            body.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -22),
            body.topAnchor.constraint(equalTo: headerLine.bottomAnchor, constant: 17),
            body.bottomAnchor.constraint(lessThanOrEqualTo: glass.bottomAnchor, constant: -18),
            statusRow.widthAnchor.constraint(equalTo: body.widthAnchor),
            project.widthAnchor.constraint(equalTo: body.widthAnchor),
            choose.widthAnchor.constraint(equalTo: project.widthAnchor),
            settingRow.widthAnchor.constraint(equalTo: body.widthAnchor),
            footer.widthAnchor.constraint(equalTo: body.widthAnchor),
            separator.widthAnchor.constraint(equalTo: body.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: body.widthAnchor)
        ])

        let mappings: [(NSButton, Selector)] = [(choose,#selector(chooseFolder)), (start,#selector(toggleRecording)),
                                              (snap,#selector(snapshot)), (export,#selector(exportVideo)), (reveal,#selector(revealFolder))]
        for (button, action) in mappings { button.target = self; button.action = action }

        let mainMenu = NSMenu()
        let menuItem = NSMenuItem()
        menuItem.title = appBrand
        mainMenu.addItem(menuItem)
        let appMenu = NSMenu()
        quitMenu.action = #selector(NSApplication.terminate(_:))
        quitMenu.keyEquivalent = "q"
        appMenu.addItem(quitMenu)
        menuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu

        applyLanguage()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func changeLanguage() {
        language = languagePopup.indexOfSelectedItem == 1 ? .chinese : .english
        UserDefaults.standard.set(language.rawValue, forKey: "preferredLanguage")
        applyLanguage()
    }
    func applyLanguage() {
        folderHeading.stringValue = tr("Project folder", "项目文件夹")
        intervalHeading.stringValue = tr("Interval (s)", "采样间隔（秒）")
        edgeHeading.stringValue = tr("Long edge (px)", "长边（像素）")
        autoPauseHeading.stringValue = tr("Auto-pause after 10s", "10 秒无操作暂停")
        autoPause.toolTip = tr("Automatically resumes when you draw in Photoshop.", "再次在 Photoshop 绘画时自动恢复。")
        autoPause.setAccessibilityLabel(autoPauseHeading.stringValue)
        choose.setAccessibilityLabel(folderHeading.stringValue)
        snap.title = tr("Capture frame", "立即采样")
        export.title = tr("Export MP4…", "导出 MP4…")
        reveal.title = tr("Open folder", "打开文件夹")
        quitMenu.title = tr("Quit " + appBrand, "退出 " + appBrand)
        statusLabel.stringValue = lastStatus.value(language)
        statusLabel.toolTip = statusLabel.stringValue
        refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if busy || exporting {
            setStatus("Please wait for the current capture or export to finish.", "采样或导出尚未完成，请稍等再关闭。")
            return false
        }
        pause()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if busy || exporting {
            setStatus("Please wait for the current capture or export to finish.", "采样或导出尚未完成，请稍等再退出。")
            return .terminateCancel
        }
        pause()
        return .terminateNow
    }

    private func updatePrimaryButton() {
        // A warm neutral primary action with real NSButton semantics/keyboard support.
        start.isBordered = false
        start.wantsLayer = true
        start.layer?.cornerRadius = 8
        start.layer?.backgroundColor = NSColor(calibratedWhite: 0.93, alpha: start.isEnabled ? 1 : 0.24).cgColor
        let color = start.isEnabled ? NSColor(calibratedWhite: 0.11, alpha: 1) : NSColor.white.withAlphaComponent(0.42)
        start.attributedTitle = NSAttributedString(string: start.title, attributes: [
            .foregroundColor: color,
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
        ])
    }

    func refresh() {
        frameLabel.stringValue = tr("\(count) " + (count == 1 ? "frame" : "frames"), "\(count) 帧")
        choose.title = folder?.path ?? tr("Choose folder…", "选择项目文件夹…")
        choose.toolTip = folder?.path
        choose.isEnabled = !recording && !busy && !exporting
        start.title = recording ? tr("Pause recording", "暂停录制") :
            (count > 0 ? tr("Continue recording", "继续录制") : tr("Start recording", "开始录制"))
        start.isEnabled = folder != nil && !exporting && (!busy || recording)
        snap.isEnabled = folder != nil && !busy && !exporting
        export.isEnabled = count > 0 && !recording && !busy && !exporting
        reveal.isEnabled = folder != nil
        intervalField.isEnabled = !recording && !busy && !exporting
        edgePopup.isEnabled = session == nil && !recording && !busy && !exporting
        fpsPopup.isEnabled = !exporting
        autoPause.isEnabled = !recording && !busy && !exporting
        let dot: NSColor
        if exporting {
            activityLabel.stringValue = tr("Exporting", "正在导出")
            dot = NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.90, alpha: 1)
        } else if recording && idleClock?.isIdle == true {
            activityLabel.stringValue = tr("Auto-paused", "自动暂停")
            dot = NSColor(calibratedRed: 0.83, green: 0.67, blue: 0.40, alpha: 1)
        } else if recording {
            activityLabel.stringValue = tr("Recording", "正在录制")
            dot = NSColor(calibratedRed: 0.55, green: 0.75, blue: 0.50, alpha: 1)
        } else if count > 0 {
            activityLabel.stringValue = tr("Paused", "已暂停")
            dot = NSColor(calibratedRed: 0.83, green: 0.67, blue: 0.40, alpha: 1)
        } else {
            activityLabel.stringValue = tr("Ready to record", "准备录制")
            dot = NSColor(calibratedWhite: 0.61, alpha: 1)
        }
        statusDot.layer?.backgroundColor = dot.cgColor
        updatePrimaryButton()
    }
    @objc func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = tr("Choose", "选择")
        panel.message = tr("Use a separate project folder for each PSD. Choose or create an empty folder for a new recording.", "每个 PSD 使用独立项目文件夹。首次录制请选择或新建一个空文件夹。")
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        do {
            let fm = FileManager.default
            let manifest = picked.appendingPathComponent("session.json")
            let frames = picked.appendingPathComponent("frames", isDirectory: true)
            var loaded: Session?
            if fm.fileExists(atPath: manifest.path) {
                loaded = try JSONDecoder().decode(Session.self, from: Data(contentsOf: manifest))
                guard [1280, 1600, 1920, 2560].contains(loaded!.maxEdge) else { throw RecorderError.message("Invalid project settings", "项目参数无效") }
            } else {
                let others = try fm.contentsOfDirectory(at: picked, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent != ".DS_Store" }
                let harmless = try others.allSatisfy { url in
                    guard url.lastPathComponent == "frames" else { return false }
                    return try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).isEmpty
                }
                guard harmless else { throw RecorderError.message("Choose an empty folder for a new recording project.", "首次录制请使用空文件夹，以免混入已有文件。") }
            }
            try fm.createDirectory(at: frames, withIntermediateDirectories: true, attributes: nil)
            let existing = try frameFiles(in: frames)
            folder = picked; session = loaded; count = existing.count
            nextFrameNumber = (existing.last.map(frameNumber) ?? 0) + 1
            if let loaded = loaded { edgePopup.selectItem(withTitle: String(loaded.maxEdge)) }
            setStatus(loaded != nil ? "Project restored. Open the original PSD to continue." : "Project ready. Start recording when you are ready.",
                      loaded != nil ? "已恢复项目。请打开原 PSD，再继续录制。" : "新项目已准备好。点击开始录制。")
        } catch {
            let detail = errorText(error)
            setStatus("Could not open project: " + detail.en, "打开项目失败：" + detail.zh)
        }
        refresh()
    }
    func pause() {
        recording = false; timer?.invalidate(); timer = nil; idleClock = nil; refresh()
    }
    @objc func toggleRecording() {
        if recording { pause(); setStatus("Paused. Frames are saved locally.", "录制已暂停，帧已保存在本地。"); return }
        guard let seconds = Int(intervalField.stringValue), (5...3600).contains(seconds) else {
            setStatus("Enter an interval between 5 and 3600 seconds.", "采样间隔请填写 5–3600 秒。"); return
        }
        recording = true
        let now = ProcessInfo.processInfo.systemUptime
        idleClock = QuietIntervalClock(now: now, autoPause: autoPause.state == .on)
        previousInputPoll = now
        refresh()
        setStatus("Waiting for a quiet moment in Photoshop…", "等待 Photoshop 停笔后采样…")
        if recording {
            timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.pollDrawingActivity(interval: Double(seconds))
            }
            if let timer = timer { RunLoop.main.add(timer, forMode: .common) }
        }
    }
    // Poll aggregate input state rather than installing an input monitor.
    func pollDrawingActivity(interval: TimeInterval) {
        guard recording, var clock = idleClock else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let front = photoshopForeground()
        let window = min(1.0, max(0.65, now - previousInputPoll + 0.15))
        previousInputPoll = now
        let held = front && pointerHeld()
        let input = front && recentInput(within: window)
        let quiet = front && !held && !recentInput(within: quietWindow)
        let wasIdle = clock.isIdle
        let due = clock.tick(now: now, frontmost: front, inputObserved: input,
                             penDown: held, quiet: quiet, captureBusy: busy, interval: interval)
        idleClock = clock
        if clock.isIdle != wasIdle {
            refresh()
            if !busy {
                setStatus(clock.isIdle ? "Auto-paused. Drawing resumes recording." : "Recording active. Captures wait until you pause.",
                          clock.isIdle ? "已自动暂停，继续绘画时自动恢复。" : "正在录制，采样会等待停笔。")
            }
        }
        if due { performCapture(automatic: true) }
    }
    @objc func snapshot() { performCapture(automatic: false) }
    func performCapture(automatic: Bool) {
        guard !busy, !exporting, let folder = folder else { return }
        let expected = session?.document ?? ""
        let maxEdge = session?.maxEdge ?? Int(edgePopup.titleOfSelectedItem ?? "1600") ?? 1600
        let frames = folder.appendingPathComponent("frames", isDirectory: true)
        let temporary = frames.appendingPathComponent(".pending-" + UUID().uuidString + ".jpg")
        idleClock?.frameRequested()
        let next = nextFrameNumber
        let previousCount = count
        busy = true; refresh(); setStatus("Capturing canvas…", "正在采集当前画布…")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer { try? FileManager.default.removeItem(at: temporary) }
            do {
                let result = try captureCanvas(destination: temporary, expected: expected, maxEdge: maxEdge, automatic: automatic)
                if result.kind == "WAIT" {
                    let advice = waitText(result.message)
                    DispatchQueue.main.async {
                        self?.busy = false
                        if ["BRIDGE_NOT_CONNECTED", "BRIDGE_TIMEOUT"].contains(result.message) { self?.pause() }
                        self?.setStatus(advice.en + " No frame was saved.", advice.zh + " 本次未写入帧。")
                        self?.refresh()
                    }
                    return
                }
                guard result.kind == "OK" else { throw RecorderError.message(result.message, result.message) }
                let newSession = Session(document: result.message, maxEdge: maxEdge, created: Date())
                if expected.isEmpty {
                    let bytes = try JSONEncoder().encode(newSession)
                    try bytes.write(to: folder.appendingPathComponent("session.json"), options: .atomic)
                }
                let final = frames.appendingPathComponent(String(format: "frame-%08d.jpg", next))
                try FileManager.default.moveItem(at: temporary, to: final)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if self.session == nil { self.session = newSession }
                    self.count = previousCount + 1
                    self.nextFrameNumber = next + 1
                    self.busy = false
                    self.setStatus("Saved: " + final.lastPathComponent, "已保存：" + final.lastPathComponent)
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.busy = false; self.pause()
                    let detail = errorText(error)
                    self.setStatus("Capture failed; paused: " + detail.en, "采样失败，已暂停：" + detail.zh)
                }
            }
        }
    }
    @objc func revealFolder() { if let folder = folder { NSWorkspace.shared.open(folder) } }
    @objc func exportVideo() {
        guard !busy, !recording, !exporting, let folder = folder else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Canvas-Timelapse.mp4"
        panel.directoryURL = folder
        panel.allowedContentTypes = [.mpeg4Movie]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let fps = Int(fpsPopup.titleOfSelectedItem ?? "24") ?? 24
        exporting = true; refresh(); setStatus("Exporting MP4…", "正在导出 MP4…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let frames = try frameFiles(in: folder.appendingPathComponent("frames"))
                try exportMovie(frames: frames, fps: fps, destination: destination) { n in
                    DispatchQueue.main.async { self?.setStatus("Exporting MP4: \(n) / \(frames.count) frames", "正在导出 MP4：\(n) / \(frames.count) 帧") }
                }
                DispatchQueue.main.async {
                    self?.exporting = false; self?.refresh()
                    self?.setStatus("Video exported: " + destination.lastPathComponent, "视频已导出：" + destination.lastPathComponent)
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
            } catch {
                DispatchQueue.main.async {
                    self?.exporting = false; self?.refresh()
                    let detail = errorText(error)
                    self?.setStatus("Export failed: " + detail.en + ". Original frames are kept.", "导出失败：" + detail.zh + "。原始帧仍保留。")
                }
            }
        }
    }
}

if CommandLine.arguments.contains("--test-bridge-encoding") {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("bunrecord-test-" + UUID().uuidString + ".jpg")
    do {
        // A 4x4 red region on a white 8x8 canvas, validating the RGB provider,
        // the white padded canvas and the system JPEG encoder.
        let reply = BridgeReply(protocolVersion: 1, id: "test", token: "test",
                                kind: "OK", message: "/test.psd", detail: nil,
                                width: 8, height: 8, left: 2, top: 2, right: 6, bottom: 6,
                                pixelWidth: 4, pixelHeight: 4)
        let raw = Data(Array(repeating: [UInt8(255), UInt8(0), UInt8(0)], count: 16).flatMap { $0 })
        try writeBridgeJPEG(reply: reply, raw: raw, destination: temp, maxEdge: 1600)
        let result = try loadImage(temp)
        guard result.width == 8 && result.height == 8 else {
            throw RecorderError.message("JPEG size mismatch", "JPEG 尺寸不匹配")
        }
        try? FileManager.default.removeItem(at: temp)
        print("PASS: direct RGB to JPEG on macOS.")
        exit(0)
    } catch {
        try? FileManager.default.removeItem(at: temp)
        fputs("FAIL: bridge JPEG test: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
if CommandLine.arguments.contains("--test-idle-clock") {
    let translated = InterfaceText(en: "Recording", zh: "正在录制")
    let supportedWaitCodes = ["PHOTOSHOP_NOT_RUNNING", "NO_DOCUMENT", "NOT_SAVED", "WRONG_FORMAT", "OTHER_DOCUMENT", "BRIDGE_NOT_CONNECTED", "BRIDGE_TIMEOUT", "PIXELS_UNAVAILABLE", "CANCELLED", "DRAWING_RESUMED"]
    let languageTest = translated.value(.english) == "Recording" &&
        translated.value(.chinese) == "正在录制" &&
        supportedWaitCodes.allSatisfy { waitText($0).en != $0 && waitText($0).zh != $0 }
    if verifyIdleClock() && languageTest {
        print("PASS: 等待停笔、自动暂停、恢复、单次请求、尾帧及语言测试。")
        exit(0)
    }
    fputs("FAIL: idle capture clock test\n", stderr)
    exit(1)
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let controller = RecorderController()
app.delegate = controller
app.run()
