import CoreText
import Foundation
import VideoToolbox

func check(_ status: OSStatus, _ operation: String) {
    guard status == noErr else {
        fputs("\(operation) failed (OSStatus \(status))\n", stderr)
        exit(1)
    }
}

func now() -> Double { ProcessInfo.processInfo.systemUptime }

final class Loop {
    let lock = NSLock()
    var decoder: VTDecompressionSession?
    var enc = [Double](), total = [Double](), sizes = [Double]()
    let slots = DispatchSemaphore(value: 3)

    func receive(_ sample: CMSampleBuffer, _ start: Double, _ measure: Bool) {
        let encoded = now()
        // Encoder emits frames in decode order with reordering disabled.
        if decoder == nil {
            let spec = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true]
            check(
                VTDecompressionSessionCreate(
                    allocator: nil, formatDescription: sample.formatDescription!,
                    decoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                    outputCallback: nil, decompressionSessionOut: &decoder), "hardware decoder")
            check(
                VTSessionSetProperty(
                    decoder!, key: kVTDecompressionPropertyKey_RealTime,
                    value: kCFBooleanTrue), "decoder real-time")
        }
        let bytes = Double(sample.totalSampleSize)
        let result = VTDecompressionSessionDecodeFrame(
            decoder!, sampleBuffer: sample,
            flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
        ) { [self] status, _, image, _, _ in
            let end = now()
            check(status, "decode result")
            if measure && image != nil {
                lock.lock()
                enc.append((encoded - start) * 1000)
                total.append((end - start) * 1000)
                sizes.append(bytes)
                lock.unlock()
            }
            slots.signal()
        }
        check(result, "decode")
    }
}

func percentile(_ data: [Double], _ p: Double) -> Double {
    data.sorted()[Int(ceil(Double(data.count) * p)) - 1]
}

func probe(_ codec: CMVideoCodecType, _ w: Int, _ h: Int, _ fps: Int, _ mbps: Int, _ seconds: Int) {
    let editor = Editor(w, h)
    var session: VTCompressionSession?
    let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
    check(
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(w), height: Int32(h),
            codecType: codec, encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &session), "hardware encoder")
    let encoder = session!
    defer { VTCompressionSessionInvalidate(encoder) }
    let options: [CFString: Any] = [
        kVTCompressionPropertyKey_RealTime: true, kVTCompressionPropertyKey_AllowFrameReordering: false,
        kVTCompressionPropertyKey_ExpectedFrameRate: fps,
        kVTCompressionPropertyKey_AverageBitRate: mbps * 1_000_000,
        kVTCompressionPropertyKey_MaxKeyFrameInterval: 2 * fps,
    ]
    for (key, value) in options {
        check(VTSessionSetProperty(encoder, key: key, value: value as CFTypeRef), key as String)
    }
    check(VTCompressionSessionPrepareToEncodeFrames(encoder), "encoder prepare")
    let loop = Loop()
    let frames = fps * seconds
    let base = now()
    for i in 0..<(frames + fps) {
        let target = base + Double(i) / Double(fps)
        let wait = target - now()
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        guard now() - target < 1 / Double(fps), loop.slots.wait(timeout: .now()) == .success else { continue }
        let buffer = editor.frame(i)
        let start = now()
        let result = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: buffer,
            presentationTimeStamp: CMTime(value: Int64(i), timescale: Int32(fps)),
            duration: CMTime(value: 1, timescale: Int32(fps)), frameProperties: nil,
            infoFlagsOut: nil
        ) { status, _, sample in
            check(status, "encode result")
            if let sample { loop.receive(sample, start, i >= fps) } else { loop.slots.signal() }
        }
        check(result, "encode")
    }
    check(VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid), "flush")
    if let d = loop.decoder {
        check(VTDecompressionSessionWaitForAsynchronousFrames(d), "decoder flush")
        VTDecompressionSessionInvalidate(d)
    }
    guard !loop.total.isEmpty else {
        fputs("No decoded frames\n", stderr)
        exit(1)
    }
    print(
        (codec == kCMVideoCodecType_HEVC ? "HEVC," : "H264,")
            + String(
                format: "%dx%d,%d,%d,%d,%d,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f", w, h, fps, mbps, frames,
                loop.total.count,
                Double(loop.total.count) / Double(seconds), percentile(loop.enc, 0.5),
                percentile(loop.enc, 0.95),
                percentile(loop.total, 0.5), percentile(loop.total, 0.95),
                loop.sizes.reduce(0, +) * 8e-6 / Double(seconds)))
    fflush(stdout)
}

@main
struct Probe {
    static func main() {
        print(
            "codec,resolution,target_fps,target_mbps,scheduled,decoded,delivered_fps,enc_p50_ms,enc_p95_ms,codec_p50_ms,codec_p95_ms,payload_mbps"
        )
        for (w, h, rate) in [(2560, 1440, 12), (3840, 2160, 24), (5120, 2880, 40)] {
            if w <= 3840 { probe(kCMVideoCodecType_H264, w, h, 60, rate, 5) }
            probe(kCMVideoCodecType_HEVC, w, h, 60, rate, 5)
        }
    }
}
