import CryptoKit
import Foundation

/// Pure Apple Silicon / multi-core labeling helpers.
/// On Apple Silicon, `host_processor_info` returns Efficiency cores first (`0 ..< eCores`),
/// followed by Performance cores (`eCores ..< total`).
enum CPUCoreLayout {
    static func label(index: Int, eCores: Int, pCores: Int, totalCores: Int) -> String {
        if eCores > 0, pCores > 0, eCores + pCores == totalCores {
            if index < eCores {
                return "Efficiency Core #\(index + 1)"
            }
            return "Performance Core #\(index - eCores + 1)"
        }
        return "Core #\(index + 1)"
    }
}

enum PMSetParser {
    static func parseFlag(_ key: String, from output: String) -> Bool {
        let needle = key.lowercased()
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2, parts[0].lowercased() == needle else { continue }
            if parts[1] == "1" { return true }
        }
        return false
    }

    static func isValidPosixUsername(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z") ||
            (scalar >= "A" && scalar <= "Z") ||
            (scalar >= "0" && scalar <= "9") ||
            scalar == "_" || scalar == "-" || scalar == "."
        }
    }
}

enum UpdateValidator {
    static let allowedHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "github-releases.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    static func isTrustedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        if allowedHosts.contains(host) { return true }
        return host.hasSuffix(".githubusercontent.com")
    }

    static func parseSHA256Digest(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex = trimmed.hasPrefix("sha256:") ? String(trimmed.dropFirst(7)) : trimmed
        guard hex.count == 64, hex.unicodeScalars.allSatisfy({
            ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f")
        }) else { return nil }
        return hex
    }

    static func sha256Hex(fileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 65536)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verifyFile(_ url: URL, matchesDigest rawDigest: String?) -> Bool {
        guard let expected = parseSHA256Digest(rawDigest),
              let actual = sha256Hex(fileAt: url) else { return false }
        return actual == expected
    }
}

/// Pure menu-bar cat animation schedule, decoupled from AppKit for unit testing and event-driven scheduling.
enum CatAnim {
    static let cycleLength = 1000
    static let tickInterval: TimeInterval = 0.12

    static func frame(at tick: Int) -> Int {
        let t = (tick % cycleLength + cycleLength) % cycleLength
        if t < 495 {
            let sub = t % 125
            if (10...12).contains(sub) { return 1 }
            if (22...28).contains(sub) {
                return (23...26).contains(sub) ? 8 : 7
            }
            if (38...53).contains(sub) {
                switch sub - 38 {
                case 0, 1, 12, 13: return 2
                case 4, 5, 8, 9:   return 10
                case 6, 7:         return 11
                default:           return 0
                }
            }
            if (60...72).contains(sub) {
                switch sub {
                case 60, 61, 72: return 5
                case 62...65, 70, 71: return 6
                case 66...69: return 9
                default: return 0
                }
            }
            return 0
        }
        if t < 500 { return 16 }
        if t < 995 {
            let sleepSub = (t - 500) % 60
            if sleepSub < 36 { return 17 }
            if (36..<44).contains(sleepSub) { return 18 }
            if (44..<52).contains(sleepSub) { return 19 }
            return 18
        }
        return 16
    }

    static func ticksUntilChange(from tick: Int) -> Int {
        let current = frame(at: tick)
        for d in 1...cycleLength {
            if frame(at: tick + d) != current {
                return d
            }
        }
        return cycleLength
    }
}

enum SysProcParser {
    static func parsePS(_ output: String, exclude: Set<Int32>, totalCores: Int) -> [(pid: Int32, name: String, cpu: Double)] {
        let cap = Double(max(1, totalCores))
        var out: [(pid: Int32, name: String, cpu: Double)] = []
        for line in output.split(separator: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3,
                  let pid = Int32(parts[0]), pid > 0, !exclude.contains(pid),
                  let pcpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  pcpu >= 0.1 else { continue }
            let name = String(parts[2]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != "kernel_task" else { continue }
            out.append((pid: pid, name: name, cpu: min(cap, pcpu / 100.0)))
        }
        return out
    }
}
