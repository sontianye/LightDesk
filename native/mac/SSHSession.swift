import Darwin
import Foundation

// Only locally configured aliases may start a desktop. Never take a host from an invitation.
final class SSHSession {
    static let hosts: [String: String] = {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LightDesk/SSHHosts.plist")
        guard let bytes = try? Data(contentsOf: file),
            let hosts = try? PropertyListDecoder().decode([String: String].self, from: bytes)
        else { return [:] }
        return hosts.filter { !$0.key.isEmpty && valid($0.value) }
    }()

    private static func valid(_ alias: String) -> Bool {
        alias.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
    }

    private let alias: String
    private let input = Pipe()
    private let writer = DispatchQueue(label: "LightDesk.ssh.input", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: [(data: Data, move: Bool)] = []
    private var task: Process?
    private var stopped = false
    var textStatus: ((Bool) -> Void)?

    init(alias: String) { self.alias = alias }

    func run(
        demo: Bool, width: Int, fps: Int, mbps: Int,
        receive: (UnsafePointer<UInt8>, Int) -> Void
    ) -> String {
        guard Self.valid(alias), demo || Self.hosts.values.contains(alias),
            [1280, 1920, 2560, 3840].contains(width), [30, 60, 120].contains(fps),
            fps != 120 || width <= 2560, (2...24).contains(mbps)
        else { return "SSH 主机或画质设置无效" }
        let mode = demo ? "demo" : "control"
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [
            "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2", "-o", "ClearAllForwardings=yes",
            "--", alias, ".local/bin/lightdesk-session \(mode) \(width) \(fps) \(mbps)",
        ]
        process.standardInput = input
        process.standardOutput = output
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard !lock.withLock({ stopped }) else { return "" }
        do {
            try process.run()
        } catch { return "无法启动 SSH" }
        defer {
            stop()
            process.waitUntilExit()
        }
        let cancelled = lock.withLock {
            task = process
            return stopped
        }
        if cancelled { return "" }

        // The worker prefixes each Annex B access unit with its big-endian byte count.
        let fd = output.fileHandleForReading.fileDescriptor
        func readAll(_ bytes: UnsafeMutableRawBufferPointer) -> Bool {
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.read(fd, bytes.baseAddress! + offset, bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
        var length: UInt32 = 0
        var frame = [UInt8]()
        var normalized = [UInt8]()
        while withUnsafeMutableBytes(of: &length, readAll) {
            let count = Int(length.bigEndian)
            guard (5...16 * 1024 * 1024).contains(count) else { return "SSH 视频数据无效" }
            if frame.count < count { frame = [UInt8](repeating: 0, count: count) }
            let complete = frame.withUnsafeMutableBytes { bytes in
                readAll(UnsafeMutableRawBufferPointer(rebasing: bytes[..<count]))
            }
            guard complete else { break }
            if count == 5 && frame.starts(with: "LDtx".utf8) {
                textStatus?(frame[4] == Character("1").asciiValue)
                continue
            }
            // x264 mixes 3- and 4-byte start codes. The Apple decoder expects 4 throughout.
            normalized.removeAll(keepingCapacity: true)
            var start = 0
            for i in 2..<count where frame[i] == 1 && frame[i - 1] == 0 && frame[i - 2] == 0 {
                if i > 2 && frame[i - 3] == 0 { continue }
                normalized.append(contentsOf: frame[start..<i])
                normalized.append(0)
                start = i
            }
            if start > 0 { normalized.append(contentsOf: frame[start..<count]) }
            let size = start > 0 ? normalized.count : count
            (start > 0 ? normalized : frame).withUnsafeBufferPointer { buffer in
                autoreleasepool { receive(buffer.baseAddress!, size) }
            }
        }
        return "SSH 已断开，请检查主机连接和桌面会话"
    }

    // The UI never waits on ssh. Collapse consecutive moves without crossing a click or key event.
    func send(_ data: Data, move: Bool) {
        let overflow = lock.withLock {
            if stopped { return false }
            if move && pending.last?.move == true {
                pending[pending.count - 1].data = data
                return false
            }
            if pending.count >= 128 { return true }
            if pending.isEmpty { writer.async { self.flush() } }
            pending.append((data, move))
            return false
        }
        if overflow { stop() }
    }

    private func flush() {
        let batch = lock.withLock {
            defer { pending = [] }
            return pending
        }
        var lines = Data()
        for event in batch {
            lines.append(event.data)
            lines.append(10)
        }
        do { try input.fileHandleForWriting.write(contentsOf: lines) } catch { stop() }
    }

    func stop() {
        let process = lock.withLock {
            stopped = true
            defer { task = nil }
            return task
        }
        if let process, process.isRunning { process.terminate() }
    }
}
