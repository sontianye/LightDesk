import CoreVideo
import Foundation
import QuartzCore

// A headless integration probe. Refuse real sessions before sending any input.
func nativeProbe() {
    let args = CommandLine.arguments
    #if DEBUG
        if args.contains("--windows") {
            if args.count == 3 {
                Viewer.checkWindows()
            } else if args.count == 6, args[3] == "--ssh-demo", args[4] != args[5] {
                Viewer.checkWindows(ssh: (SSHSession(alias: args[4]), SSHSession(alias: args[5])))
            } else {
                fail("--native-probe --windows [--ssh-demo ALIAS_A ALIAS_B]")
            }
            return
        }
        if args.contains("--window") {
            Viewer.checkLayout()
            return
        }
    #endif
    guard args.count >= 5, let width = Int(args[2]), let fps = Int(args[3]) else {
        fail("--native-probe WIDTH FPS h264|h265 [--direct]")
    }
    var code = ""
    var ssh: SSHSession?
    if args.contains("--ssh-demo") {
        guard args.count == 7, width == 1280, fps == 60, args[4] == "h264", args[5] == "--ssh-demo" else {
            fail("--native-probe 1280 60 h264 --ssh-demo ALIAS")
        }
        ssh = SSHSession(alias: args[6])
    } else if args.contains("--direct") {
        guard let line = readLine(), line.hasPrefix("LD2-") else { fail("Expected demo invitation on stdin") }
        code = line
    }
    let link = Connection(ssh: ssh)
    let display = Display()
    var submitted = 0
    let lock = NSLock()
    var decoded = 0
    var baseline: Int?
    link.demoOnly = true
    let pointer = ssh == nil && ProcessInfo.processInfo.environment["LIGHTDESK_DEMO"] != "scroll"
    let start = CACurrentMediaTime()
    var first = 0.0
    var sent = 0.0

    var samples = [Double]()
    var done = false
    link.output = { image in
        lock.withLock { decoded += 1 }
        let patches = link.strips
        display.present(image) { image in
            let now = CACurrentMediaTime()
            let w = CVPixelBufferGetWidth(image)
            let h = CVPixelBufferGetHeight(image)
            if first == 0 { first = now }
            let duration = now - first - 1
            if duration < 0 || done { return }
            let frames = lock.withLock { decoded }
            if baseline == nil { baseline = frames }
            submitted += 1
            if pointer {
                func x() -> Double { samples.count % 2 == 0 ? 0.15 : 0.85 }
                if sent > 0 {
                    CVPixelBufferLockBaseAddress(image, .readOnly)
                    let offset =
                        Int(Double(h) * 0.4) * CVPixelBufferGetBytesPerRowOfPlane(image, 0)
                        + Int(x() * Double(w))
                    let y = CVPixelBufferGetBaseAddressOfPlane(image, 0)!.load(
                        fromByteOffset: offset, as: UInt8.self)
                    CVPixelBufferUnlockBaseAddress(image, .readOnly)
                    if y < 100 { return }
                    samples.append((now - sent) * 1000)
                }
                if samples.count < 15 {
                    sent = CACurrentMediaTime()
                    link.send(["t": "move", "x": x(), "y": 0.4, "seq": samples.count + 1])
                    return
                }
            } else if duration < 5 {
                return
            }
            done = true
            var result: [String: Any] = [
                "width": w, "height": h, "codec": link.codec, "fps": fps, "direct": !code.isEmpty,
                "firstFrameMs": Int((first - start) * 1000),
            ]
            if ssh != nil { result["sshDemo"] = true }
            if pointer {
                samples.sort()
                result["pointerMedianMs"] = samples[7]
                result["pointerMaxMs"] = samples.last!
                result["pointerSamples"] = samples.count
            } else {
                result["stripsIncludingWarmup"] = patches
                result["reconstructedFPS"] = Double(frames - baseline!) / duration
                result["submittedFPS"] = Double(submitted - 1) / duration
            }
            if let data = try? JSONSerialization.data(withJSONObject: result, options: .sortedKeys) {
                print(String(decoding: data, as: UTF8.self))
            }
            link.stop()
        }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
        link.stop()
        fail("Native probe timed out")
    }
    let invitation = code
    DispatchQueue.global(qos: .userInteractive).async {
        link.run(code: invitation, width: width, fps: fps, hevc: args[4] == "h265")
        DispatchQueue.main.async {
            link.output = nil
            if !done { fail(link.error) }
            exit(0)
        }
    }
    RunLoop.main.run()
}
