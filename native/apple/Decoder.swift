import Foundation
import VideoToolbox

// Network queue only. Convert Annex B prefixes on the compressed stream.
// The decoded picture stays in a hardware-backed NV12 surface.
final class Decoder {
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    var hevc = false

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    private func configure(_ pointers: [UnsafePointer<UInt8>], _ sizes: [Int]) -> Bool {
        var next: CMVideoFormatDescription?
        let status =
            hevc
            ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &next)
            : CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &next)
        guard status == noErr, let next else { return false }
        let size = CMVideoFormatDescriptionGetDimensions(next)
        guard size.width > 0, size.height > 0, max(size.width, size.height) <= 5120 else { return false }
        if let format, CMFormatDescriptionEqual(format, otherFormatDescription: next) { return true }
        let spec = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true]
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var decoder: VTDecompressionSession?
        guard
            VTDecompressionSessionCreate(
                allocator: nil, formatDescription: next, decoderSpecification: spec as CFDictionary,
                imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
                decompressionSessionOut: &decoder
            ) == noErr, let decoder
        else { return false }
        VTSessionSetProperty(decoder, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        if let session { VTDecompressionSessionInvalidate(session) }
        session = decoder
        format = next
        return true
    }

    func decode(_ bytes: UnsafePointer<UInt8>, count: Int, output: @escaping (CVPixelBuffer) -> Void) -> Bool {
        guard count > 4, count <= 16 * 1024 * 1024 else { return false }
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: count, blockAllocator: nil,
                customBlockSource: nil,
                offsetToData: 0, dataLength: count, flags: 0, blockBufferOut: &block) == noErr, let block,
            CMBlockBufferReplaceDataBytes(
                with: bytes, blockBuffer: block, offsetIntoDestination: 0, dataLength: count) == noErr
        else { return false }
        var raw: UnsafeMutablePointer<Int8>?
        guard
            CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &raw) == noErr,
            let raw
        else { return false }
        let dest = UnsafeMutableRawPointer(raw)
        var sets: [UnsafePointer<UInt8>] = []
        var lengths: [Int] = []
        var offset = 0
        while offset < count {
            guard offset + 4 < count,
                UnsafeRawPointer(bytes + offset).loadUnaligned(as: UInt32.self) == UInt32(1).bigEndian
            else { return false }
            let start = offset + 4
            var end = start
            while end + 4 <= count {
                if bytes[end] == 0 && bytes[end + 1] == 0 && bytes[end + 2] == 0 && bytes[end + 3] == 1 {
                    break
                }
                end += 1
            }
            if end + 4 > count { end = count }
            guard end > start else { return false }
            let type = hevc ? (bytes[start] >> 1) & 63 : bytes[start] & 31
            if hevc ? (32...34).contains(type) : (7...8).contains(type) {
                guard sets.count < 16 else { return false }
                sets.append(bytes + start)
                lengths.append(end - start)
            }
            dest.storeBytes(of: UInt32(end - start).bigEndian, toByteOffset: offset, as: UInt32.self)
            offset = end
        }
        if !sets.isEmpty && !configure(sets, lengths) { return false }
        guard let session, let format else { return false }
        var sample: CMSampleBuffer?
        var size = count
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        guard
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample
        else { return false }
        // No B-frames. With synchronous decode, an error can request a keyframe
        // on the same network turn and no decode queue accumulates.
        var delivered = false
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { status, _, image, _, _ in
            if status == noErr, let image {
                delivered = true
                output(image)
            }
        }
        return status == noErr && delivered
    }
}
