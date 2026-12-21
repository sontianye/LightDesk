import AVFoundation

// Feed the hardware image directly to the compositor, without RGB readback.
// One pending image at most if the UI thread stalls during resize.
final class Display {
    let layer = AVSampleBufferDisplayLayer()
    private let lock = NSLock()
    private var pending: CVPixelBuffer?
    private var description: CMVideoFormatDescription?

    func present(_ image: CVPixelBuffer, didSubmit: @escaping (CVPixelBuffer) -> Void) {
        let waiting = lock.withLock {
            defer { pending = image }
            return pending != nil
        }
        if !waiting {
            DispatchQueue.main.async { [weak self] in
                guard let self, let frame = self.take(), self.enqueue(frame) else { return }
                didSubmit(frame)
            }
        }
    }
    private func take() -> CVPixelBuffer? {
        lock.withLock {
            defer { pending = nil }
            return pending
        }
    }

    func enqueue(_ image: CVPixelBuffer) -> Bool {
        if layer.status == .failed { layer.flush() }
        guard layer.isReadyForMoreMediaData else { return false }
        if description.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: image) }) != true {
            guard
                CMVideoFormatDescriptionCreateForImageBuffer(
                    allocator: nil, imageBuffer: image, formatDescriptionOut: &description) == noErr
            else { return false }
        }
        guard let description else { return false }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: image, formatDescription: description, sampleTiming: &timing,
                sampleBufferOut: &sample) == noErr, let sample
        else { return false }
        if let entries = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let flags = unsafeBitCast(CFArrayGetValueAtIndex(entries, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                flags, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        layer.enqueue(sample)
        return true
    }
}
