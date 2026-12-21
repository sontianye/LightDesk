import CoreVideo
import Foundation

final class Connection {
    private let client = ld_client()!
    private let scroll = ScrollDecoder()
    private(set) var strips = 0
    private let decoder = Decoder()
    private var failures = 0
    private(set) var mode = ""
    private(set) var codec = ""
    private(set) var os = ""
    private(set) var error = ""
    var output: ((CVPixelBuffer) -> Void)?
    var chunk: ((Data) -> Void)?
    private(set) var detail = false
    var demoOnly = false
    #if os(macOS)
        private let ssh: SSHSession?
        init(ssh: SSHSession? = nil) { self.ssh = ssh }
    #endif
    deinit { ld_release(client) }

    func run(code: String, width: Int, fps: Int, hevc: Bool) {
        let rate = [1280: 4, 1920: 8, 2560: 12, 3840: 24, 5120: 40][width] ?? 12
        #if os(macOS)
            if let ssh {
                mode = demoOnly ? "Demo" : "Control"
                codec = "H.264"
                os = "linux"
                let reason = ssh.run(demo: demoOnly, width: width, fps: fps, mbps: rate) { bytes, count in
                    if !self.receive(2, bytes, count) && self.failures == 1 {
                        self.send(["t": "refresh"])
                    }
                }
                if error.isEmpty { error = reason }
                return
            }
        #endif
        let opts = #"{"sdp":"","width":\#(width),"fps":\#(fps),"mbps":\#(rate),"hevc":\#(hevc),"scroll":true}"#
        ld_run(client, code, opts, Unmanaged.passUnretained(self).toOpaque()) { context, kind, data, count in
            guard let context, let data else { return false }
            let connection = Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue()
            return autoreleasepool { connection.receive(kind, data, count) }
        }
    }

    private func receive(_ kind: UInt8, _ bytes: UnsafePointer<UInt8>, _ count: Int) -> Bool {
        switch kind {
        case 0: error = String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
        case 1:
            guard
                let answer = try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: count))
                    as? [String: Any],
                let name = answer["mode"] as? String, ["Demo", "View", "Control"].contains(name),
                !demoOnly || name == "Demo"
            else {
                error = "无效的会话类型"
                return false
            }
            mode = name
            detail = answer["detail"] as? Bool ?? false
            os = answer["os"] as? String ?? ""
            decoder.hevc = answer["hevc"] as? Bool ?? false
            codec = decoder.hevc ? "H.265" : "H.264"
        case 2:
            let ok = decoder.decode(bytes, count: count) { [weak self] image in
                self?.scroll.reference = image
                self?.output?(image)
            }
            failures = ok ? 0 : failures + 1
            if failures >= 12 {
                error = "硬件解码失败，请降低分辨率或切换编码。"
                stop()
            }
            return ok
        case 4:
            guard let image = scroll.apply(bytes, count) else { return false }
            strips += 1
            output?(image)
        case 3: chunk?(Data(bytes: bytes, count: count))
        default: return false
        }
        return true
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let move = message["t"] as? String == "move"
        #if os(macOS)
            if let ssh { return ssh.send(data, move: move) }
        #endif
        data.withUnsafeBytes { ld_input(client, $0.bindMemory(to: UInt8.self).baseAddress, data.count, move) }
    }

    func stop() {
        #if os(macOS)
            if let ssh { return ssh.stop() }
        #endif
        ld_stop(client)
    }
}
