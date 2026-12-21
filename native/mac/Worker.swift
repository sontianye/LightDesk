import AppKit
import ScreenCaptureKit

let captureQueue = DispatchQueue(label: "lightdesk.capture", qos: .userInteractive)

struct Settings {
    let mode: String
    let width, fps, mbps: Int
    let hevc: Bool

    init() {
        let args = CommandLine.arguments
        guard args.count == 7, ["demo", "view", "control"].contains(args[2]),
            let w = Int(args[3]), (320...5120).contains(w),
            let f = Int(args[4]), (1...120).contains(f),
            let b = Int(args[5]), (2...60).contains(b)
        else { fail("Invalid capture options") }
        mode = args[2]
        width = w
        fps = f
        mbps = b
        hevc = args[6] == "h265"
    }
}

struct Control: Decodable {
    let t: String
    let id: UInt32?
    let x, y, dx, dy: Double?
    let button, count, mbps: Int?
    let code, text: String?
    let down: Bool?
}

final class Desktop: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var encoder: Encoder?
    private var demo: Demo?
    private var input: Input?

    func start(_ cfg: Settings) async throws {
        if cfg.mode == "demo" {
            let width = cfg.width
            let height = width * 9 / 16
            let codec = Encoder(width: width, height: height, settings: cfg)
            encoder = codec
            demo = Demo(width, height, cfg.fps, codec)
            return
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            fail("请在系统设置中允许录屏，重新打开 LightDesk。")
        }
        if cfg.mode == "control" {
            guard AXIsProcessTrusted() else { fail("请先允许辅助功能权限。") }
            input = Input()
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == id }),
            let mode = CGDisplayCopyDisplayMode(id)
        else { fail("No main display") }
        let scale = min(1, Double(cfg.width) / Double(max(mode.pixelWidth, mode.pixelHeight)))
        let c = SCStreamConfiguration()
        c.width = Int(Double(mode.pixelWidth) * scale) & ~1
        c.height = Int(Double(mode.pixelHeight) * scale) & ~1
        c.minimumFrameInterval = CMTime(value: 1, timescale: Int32(cfg.fps))
        c.showsCursor = cfg.mode == "view"
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let codec = Encoder(width: c.width, height: c.height, settings: cfg)
        encoder = codec
        c.queueDepth = codec.queueDepth
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let source = SCStream(filter: filter, configuration: c, delegate: self)
        stream = source
        try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        try await source.startCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let image = sample.imageBuffer,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue
        else { return }
        encoder?.update(image, still: true)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fail(error.localizedDescription)
    }

    func listen() {
        let decoder = JSONDecoder()
        while let line = readLine() {
            guard let event = try? decoder.decode(Control.self, from: Data(line.utf8)) else { continue }
            if event.t == "resync" {
                captureQueue.async { self.encoder?.resync() }
            } else if event.t == "refresh" {
                captureQueue.async { self.encoder?.refresh() }
            } else if event.t == "detail", let id = event.id {
                captureQueue.async { self.encoder?.detail(id) }
            } else if event.t == "budget", let mbps = event.mbps {
                captureQueue.async { self.encoder?.budget(mbps) }
            } else if let demo {
                captureQueue.async { demo.receive(event) }
            } else {
                input?.handle(event)
            }
        }
        input?.reset()
        exit(0)
    }
}

@_cdecl("lightdesk_mac")
public func lightdeskMac(worker: Bool) {
    if !worker {
        if CommandLine.arguments.dropFirst().first == "--native-probe" {
            nativeProbe()
            return
        }
        runMenu()
        return
    }
    signal(SIGINT, SIG_IGN)
    let desktop = Desktop()
    Task {
        do {
            try await desktop.start(Settings())
            desktop.listen()
        } catch { fail(error.localizedDescription) }
    }
    dispatchMain()
}
