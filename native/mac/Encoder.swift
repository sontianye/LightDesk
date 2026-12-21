import CoreImage
import Foundation
import VideoToolbox

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func check(_ status: OSStatus, _ label: String) {
    if status != noErr { fail("\(label) (\(status))") }
}

// VideoToolbox emits length-prefixed NAL units. WebRTC takes one Annex B
// access unit at a time, with parameter sets repeated on random access frames.
private func annexB(_ sample: CMSampleBuffer, hevc: Bool) -> Data? {
    guard let block = sample.dataBuffer, let format = sample.formatDescription else { return nil }
    // Reserve the frame length for the worker pipe. Payload and header
    // travel in one write, even when a frame spans multiple NAL units.
    var result = Data(count: 4)
    result.reserveCapacity(block.dataLength + 256)
    let prefix: [UInt8] = [0, 0, 0, 1]
    if CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
        .flatMap({ $0 as? [[CFString: Any]] })?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
    {
        for i in 0..<(hevc ? 3 : 2) {
            var ptr: UnsafePointer<UInt8>?
            var size = 0
            let status =
                hevc
                ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format, parameterSetIndex: i,
                    parameterSetPointerOut: &ptr, parameterSetSizeOut: &size, parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil)
                : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i,
                    parameterSetPointerOut: &ptr, parameterSetSizeOut: &size, parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil)
            guard status == noErr, let ptr else { return nil }
            result.append(contentsOf: prefix)
            result.append(ptr, count: size)
        }
    }
    let start = result.count
    result.count += block.dataLength
    let valid = result.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
        guard let dest = bytes.baseAddress?.advanced(by: start),
            CMBlockBufferCopyDataBytes(
                block, atOffset: 0, dataLength: block.dataLength,
                destination: dest) == noErr
        else { return false }
        bytes.storeBytes(of: UInt32(bytes.count - 4).bigEndian, as: UInt32.self)
        var i = start
        while i + 4 <= bytes.count {
            let length = Int(bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self).bigEndian)
            guard length > 0, i + 4 + length <= bytes.count else { return false }
            bytes.storeBytes(of: UInt32(1).bigEndian, toByteOffset: i, as: UInt32.self)
            i += 4 + length
        }
        return i == bytes.count
    }
    return valid ? result : nil
}

final class Encoder {
    private let output = NSLock()
    private var preparingDetail = false
    private let encoder: VTCompressionSession
    private let slots: DispatchSemaphore
    let queueDepth: Int
    private let hevc: Bool
    private var last: CVPixelBuffer?
    private var force = true
    private let interval: CMTime
    private let scroll: ScrollEncoder?
    private var chain = 0
    private var submitted = false
    private var blockedUntil = 0.0
    private var stripBudget: Int
    private var lastTime = 0.0
    private let tail = DispatchSource.makeTimerSource(queue: captureQueue)
    private let refine = DispatchSource.makeTimerSource(queue: captureQueue)

    init(width: Int, height: Int, settings: Settings) {
        hevc = settings.hevc
        scroll = ProcessInfo.processInfo.environment["LIGHTDESK_SCROLL"] == "1" ? ScrollEncoder() : nil
        stripBudget = settings.mbps * 100000 / settings.fps
        // Reserve one capture surface for the next frame. Extra queueing
        // beyond four submissions increased latency without improving 5K fps.
        queueDepth = max(width, height) > 4096 ? 5 : 4
        slots = DispatchSemaphore(value: queueDepth - 1)
        interval = CMTime(value: 1, timescale: Int32(settings.fps))
        var session: VTCompressionSession?
        let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
        check(
            VTCompressionSessionCreate(
                allocator: nil, width: Int32(width), height: Int32(height),
                codecType: hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                compressionSessionOut: &session), "Hardware encoder")
        encoder = session!
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: hevc
                ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_Baseline_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: settings.fps,
            kVTCompressionPropertyKey_AverageBitRate: settings.mbps * 1_000_000,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: settings.fps * 3,
        ]
        check(
            VTSessionSetProperties(encoder, propertyDictionary: properties as CFDictionary), "Encoder options")
        // Best effort on older hardware. Keep the negotiated resolution
        // and bitrate, but favour meeting frame deadlines during motion.
        _ = VTSessionSetProperty(
            encoder, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        check(VTCompressionSessionPrepareToEncodeFrames(encoder), "Encoder setup")
        tail.setEventHandler { [weak self] in self?.drain() }
        refine.setEventHandler { [weak self] in self?.refresh() }
        tail.resume()
        refine.resume()
    }

    // A single click may generate only one sample. Drain a burst immediately
    // after idle, and its tail after one missed frame, before the quality refresh.
    func update(_ image: CVPixelBuffer, still: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let previous = last
        last = image
        if still, submitted, let scroll, let previous, chain < 600, !force, now >= blockedUntil,
            let patch = scroll.encode(previous, image, limit: stripBudget)
        {
            if chain == 0 { drain() }
            chain += 1
            output.withLock { FileHandle.standardOutput.write(patch) }
            tail.schedule(deadline: .distantFuture)
            lastTime = now
            refine.schedule(deadline: .now() + .milliseconds(240))
            return
        }
        if chain > 0 {
            chain = 0
            force = true
        }
        submit(image)
        guard still else { return }
        if now - lastTime > 0.12 {
            tail.schedule(deadline: .distantFuture)
            drain()
        } else {
            tail.schedule(deadline: .now() + 1.5 * interval.seconds)
        }
        lastTime = now
        refine.schedule(deadline: .now() + .milliseconds(240))
    }

    // Encode off the capture queue. An intervening frame makes this result obsolete.
    func detail(_ id: UInt32) {
        guard let image = last, !preparingDetail,
            ProcessInfo.processInfo.systemUptime - lastTime > 0.3
        else { return }
        preparingDetail = true
        DispatchQueue.global(qos: .utility).async {
            let png = Self.png.pngRepresentation(
                of: CIImage(cvPixelBuffer: image), format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            captureQueue.async {
                self.preparingDetail = false
                guard self.last === image, let png, png.count <= 1536 * 1024 else { return }
                var data = Data()
                data.reserveCapacity(png.count + 12)
                for field in [UInt32(png.count + 8), 0x4c44_706e, id] {
                    withUnsafeBytes(of: field.bigEndian) { data.append(contentsOf: $0) }
                }
                data.append(png)
                self.output.withLock { FileHandle.standardOutput.write(data) }
            }
        }
    }

    private static let png = CIContext(options: [.cacheIntermediates: false])

    private func drain() {
        check(VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid), "Flush")
    }

    func budget(_ mbps: Int) {
        stripBudget = mbps * 100000 / Int(interval.timescale)
        let value = NSNumber(value: mbps * 1_000_000)
        _ = VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AverageBitRate, value: value)
    }

    func resync() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= blockedUntil else { return }
        blockedUntil = now + 1
        refresh()
    }

    func refresh() {
        chain = 0
        force = true
        guard let last else { return }
        submit(last)
        drain()
    }

    private func submit(_ image: CVPixelBuffer) {
        submitted = slots.wait(timeout: .now()) == .success
        guard submitted else { return }
        let options = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        force = false
        let ts = CMClockGetTime(CMClockGetHostTimeClock())
        let ret = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: image, presentationTimeStamp: ts,
            duration: interval, frameProperties: options, infoFlagsOut: nil
        ) { [slots, hevc, output] status, _, sample in
            defer { slots.signal() }
            check(status, "Video output")
            guard let sample, let frame = annexB(sample, hevc: hevc), !frame.isEmpty else { return }
            output.withLock { FileHandle.standardOutput.write(frame) }
        }
        check(ret, "Video frame")
    }
}
