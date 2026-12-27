import Darwin
import Foundation

struct VpnDaemonStatus: Decodable, Equatable {
    let ver: Int
    let running: Bool
    let pid: Int
    let port: Int
    let iface: String
    let service: String
    let dnsBackup: Bool
}

enum VpnDaemonError: LocalizedError {
    case socketUnavailable
    case helperMissing
    case invalidArgument(String)
    case io(String)
    case remote(String)
    case malformedResponse(String)

    var errorDescription: String? {
        switch self {
        case .socketUnavailable:
            return "TUN helper daemon is not running."
        case .helperMissing:
            return "Bundled sino-vpnd helper is missing from Sino.app."
        case .invalidArgument(let msg):
            return msg
        case .io(let msg):
            return msg
        case .remote(let msg):
            return msg
        case .malformedResponse(let msg):
            return msg
        }
    }
}

enum VpnDaemonClient {
    static let socketPath = "/var/run/com.lov3u.sino.vpnd.sock"
    static let expectedHelperVersion = 1
    static let maxHeaderBytes = 256
    static let maxPayloadBytes = 262_144
    static let maxLogBytes = 8_192

    static var bundledHelperPath: String {
        Bundle.main.path(forResource: "sino-vpnd", ofType: nil)
            ?? Bundle.main.bundlePath + "/Contents/Resources/sino-vpnd"
    }

    static var socketExists: Bool {
        FileManager.default.fileExists(atPath: socketPath)
    }

    // MARK: - IPC Commands

    static func version(timeoutSec: Int = 2) -> Int? {
        guard let fd = try? connectSocket(timeoutSec: timeoutSec) else { return nil }
        defer { close(fd) }
        guard (try? writeAll(fd, Data("VER\n".utf8))) != nil,
              let line = try? readLine(fd, maxBytes: 64),
              line.hasPrefix("VER ") else {
            return nil
        }
        return Int(line.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func status(timeoutSec: Int = 2) throws -> VpnDaemonStatus {
        let fd = try connectSocket(timeoutSec: timeoutSec)
        defer { close(fd) }
        try writeAll(fd, Data("STATUS\n".utf8))
        let line = try readLine(fd, maxBytes: 512)
        if line.hasPrefix("ERR ") {
            throw VpnDaemonError.remote(String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard line.hasPrefix("OK ") else {
            throw VpnDaemonError.malformedResponse("Unexpected STATUS reply: \(line)")
        }
        let jsonStr = String(line.dropFirst(3))
        guard let data = jsonStr.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(VpnDaemonStatus.self, from: data) else {
            throw VpnDaemonError.malformedResponse("Malformed STATUS JSON.")
        }
        return parsed
    }

    static func start(
        iface: String,
        httpPort: Int,
        service: String,
        configData: Data,
        timeoutSec: Int = 12
    ) throws -> pid_t {
        guard isValidInterface(iface) else {
            throw VpnDaemonError.invalidArgument("Invalid physical interface name.")
        }
        guard (1024...65535).contains(httpPort) else {
            throw VpnDaemonError.invalidArgument("Invalid local HTTP port.")
        }
        guard isValidService(service) else {
            throw VpnDaemonError.invalidArgument("Invalid network service name.")
        }
        guard !configData.isEmpty, configData.count <= maxPayloadBytes else {
            throw VpnDaemonError.invalidArgument("VPN config size exceeds daemon limit (256 KB).")
        }
        let header = "START \(iface) \(httpPort) \(configData.count) \(service)\n"
        guard let headerData = header.data(using: .utf8), headerData.count <= maxHeaderBytes else {
            throw VpnDaemonError.invalidArgument("START command header is too long.")
        }

        let fd = try connectSocket(timeoutSec: timeoutSec)
        defer { close(fd) }
        try writeAll(fd, headerData)
        try writeAll(fd, configData)

        let line = try readLine(fd, maxBytes: 512)
        if line.hasPrefix("OK ") {
            let rawPid = line.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pid = Int32(rawPid), pid > 1 else {
                throw VpnDaemonError.malformedResponse("Malformed START PID: \(rawPid)")
            }
            return pid
        }
        if line.hasPrefix("ERR ") {
            throw VpnDaemonError.remote(String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if line == "ERR" {
            throw VpnDaemonError.remote("Daemon rejected START command.")
        }
        throw VpnDaemonError.malformedResponse("Unexpected START reply: \(line)")
    }

    static func stop(timeoutSec: Int = 3) throws {
        let fd = try connectSocket(timeoutSec: timeoutSec)
        defer { close(fd) }
        try writeAll(fd, Data("STOP\n".utf8))
        let line = try readLine(fd, maxBytes: 512)
        if line == "OK" || line.hasPrefix("OK ") {
            return
        }
        if line.hasPrefix("ERR ") {
            throw VpnDaemonError.remote(String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        throw VpnDaemonError.malformedResponse("Unexpected STOP reply: \(line)")
    }

    static func logTail(timeoutSec: Int = 2) -> String {
        guard let fd = try? connectSocket(timeoutSec: timeoutSec) else { return "" }
        defer { close(fd) }
        guard (try? writeAll(fd, Data("LOG\n".utf8))) != nil,
              let line = try? readLine(fd, maxBytes: 64),
              line.hasPrefix("OK "),
              let len = Int(line.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)),
              len > 0,
              len <= maxLogBytes else {
            return ""
        }
        guard let data = try? readExact(fd, count: len) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - One-Time Privileged Helper CLI

    static func installHelper(srcBinDir: String) -> (ok: Bool, error: String?) {
        runPrivilegedHelper(args: ["--install", srcBinDir], action: "install")
    }

    static func syncCore(srcBinDir: String) -> (ok: Bool, error: String?) {
        runPrivilegedHelper(args: ["--sync-core", srcBinDir], action: "core sync")
    }

    static func uninstallHelper() -> (ok: Bool, error: String?) {
        runPrivilegedHelper(args: ["--uninstall"], action: "uninstall")
    }

    private static func runPrivilegedHelper(args: [String], action: String) -> (ok: Bool, error: String?) {
        let helper = bundledHelperPath
        guard FileManager.default.isExecutableFile(atPath: helper) else {
            return (false, VpnDaemonError.helperMissing.localizedDescription)
        }
        let quotedCmd = ([helper] + args).map(shellQuote).joined(separator: " ")
        let script = "do shell script \(appleScriptQuote(quotedCmd)) with administrator privileges"

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.wait()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return (true, nil)
            }
            let errText = String(data: errData, encoding: .utf8) ?? ""
            let outText = String(data: outData, encoding: .utf8) ?? ""
            let msg = lastNonEmptyLine(errText.isEmpty ? outText : errText)
            if msg.lowercased().contains("cancel") || msg.contains("-128") {
                return (false, "Admin prompt cancelled.")
            }
            return (false, msg.isEmpty ? "Helper \(action) failed (\(p.terminationStatus))." : msg)
        } catch {
            return (false, "Helper \(action) failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Validation

    static func isValidInterface(_ iface: String) -> Bool {
        guard !iface.isEmpty, iface.count <= 15 else { return false }
        return iface.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) != nil
    }

    static func isValidService(_ service: String) -> Bool {
        guard !service.isEmpty, service.count <= 64, !service.hasPrefix("-") else { return false }
        return service.range(of: #"^[A-Za-z0-9 _()-]+$"#, options: .regularExpression) != nil
    }

    // MARK: - Socket Primitives

    private static func connectSocket(timeoutSec: Int) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw VpnDaemonError.io("Cannot create Unix socket (\(errno)).")
        }
        var nosig: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
        let clampedTimeout = max(1, timeoutSec)
        var tv = timeval(tv_sec: clampedTimeout, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            throw VpnDaemonError.invalidArgument("Daemon socket path too long.")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: pathBytes)
            buf[pathBytes.count] = 0
        }

        let len = socklen_t(MemoryLayout<sa_family_t>.size + MemoryLayout<UInt8>.size + pathBytes.count + 1)
        addr.sun_len = UInt8(len)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, len)
            }
        }
        guard rc == 0 else {
            let err = errno
            close(fd)
            if err == ENOENT || err == ECONNREFUSED {
                throw VpnDaemonError.socketUnavailable
            }
            throw VpnDaemonError.io("Daemon connection failed (\(String(cString: strerror(err)))).")
        }
        return fd
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw VpnDaemonError.io("Daemon write failed (\(String(cString: strerror(errno)))).")
                }
                if n == 0 {
                    throw VpnDaemonError.io("Daemon closed connection while writing.")
                }
                sent += n
            }
        }
    }

    private static func readLine(_ fd: Int32, maxBytes: Int) throws -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(min(maxBytes, 128))
        var byte: UInt8 = 0
        while bytes.count < maxBytes {
            let n = Darwin.read(fd, &byte, 1)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    throw VpnDaemonError.io("Daemon reply timed out.")
                }
                throw VpnDaemonError.io("Daemon read failed (\(String(cString: strerror(errno)))).")
            }
            if n == 0 {
                throw VpnDaemonError.io("Daemon closed connection unexpectedly.")
            }
            if byte == 0x0A { // '\n'
                if let last = bytes.last, last == 0x0D { bytes.removeLast() }
                return String(decoding: bytes, as: UTF8.self)
            }
            bytes.append(byte)
        }
        throw VpnDaemonError.malformedResponse("Daemon reply line exceeded \(maxBytes) bytes.")
    }

    private static func readExact(_ fd: Int32, count: Int) throws -> Data {
        var out = Data(count: count)
        var got = 0
        try out.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while got < count {
                let n = Darwin.read(fd, base.advanced(by: got), count - got)
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        throw VpnDaemonError.io("Daemon payload read timed out.")
                    }
                    throw VpnDaemonError.io("Daemon payload read failed (\(String(cString: strerror(errno)))).")
                }
                if n == 0 {
                    throw VpnDaemonError.io("Daemon closed connection before sending full payload.")
                }
                got += n
            }
        }
        return out
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuote(_ s: String) -> String {
        let esc = s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + esc + "\""
    }

    private static func lastNonEmptyLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty } ?? ""
    }
}
