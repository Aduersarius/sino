import Foundation

@main
struct CoreParsersTests {
    static func main() {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            if !ok {
                failures += 1
                print("FAIL \(what)")
            }
        }

        // CPUCoreLayout: label
        check(CPUCoreLayout.label(index: 0, eCores: 6, pCores: 5, totalCores: 11) == "Efficiency Core #1", "6E+5P index 0 is Efficiency Core #1")
        check(CPUCoreLayout.label(index: 5, eCores: 6, pCores: 5, totalCores: 11) == "Efficiency Core #6", "6E+5P index 5 is Efficiency Core #6")
        check(CPUCoreLayout.label(index: 6, eCores: 6, pCores: 5, totalCores: 11) == "Performance Core #1", "6E+5P index 6 is Performance Core #1")
        check(CPUCoreLayout.label(index: 10, eCores: 6, pCores: 5, totalCores: 11) == "Performance Core #5", "6E+5P index 10 is Performance Core #5")
        check(CPUCoreLayout.label(index: 3, eCores: 4, pCores: 4, totalCores: 8) == "Efficiency Core #4", "4E+4P index 3 is Efficiency Core #4")
        check(CPUCoreLayout.label(index: 4, eCores: 4, pCores: 4, totalCores: 8) == "Performance Core #1", "4E+4P index 4 is Performance Core #1")
        check(CPUCoreLayout.label(index: 0, eCores: 6, pCores: 5, totalCores: 12) == "Core #1", "mismatched counts fall back to Core #1")
        check(CPUCoreLayout.label(index: 2, eCores: 0, pCores: 4, totalCores: 4) == "Core #3", "zero eCores falls back to Core #3")
        check(CPUCoreLayout.label(index: 1, eCores: 4, pCores: 0, totalCores: 4) == "Core #2", "zero pCores falls back to Core #2")

        let validHex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let upperHex = "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD"

        // UpdateValidator: parseSHA256Digest
        check(UpdateValidator.parseSHA256Digest("sha256:" + validHex) == validHex, "parse valid lowercase with prefix")
        check(UpdateValidator.parseSHA256Digest(upperHex) == validHex, "parse uppercase hex lowercased")
        check(UpdateValidator.parseSHA256Digest("sha256:" + upperHex) == validHex, "parse uppercase hex with prefix lowercased")
        check(UpdateValidator.parseSHA256Digest(String(validHex.dropLast())) == nil, "63 chars returns nil")
        check(UpdateValidator.parseSHA256Digest(String(validHex.dropLast()) + "g") == nil, "64 chars containing 'g' returns nil")
        check(UpdateValidator.parseSHA256Digest(nil) == nil, "nil returns nil")
        check(UpdateValidator.parseSHA256Digest("  sha256:\(validHex)\n") == validHex, "trimmed whitespace with prefix returns hex")

        // UpdateValidator: isTrustedGitHubURL
        guard let urlHttpsGitHub = URL(string: "https://github.com/a/b"),
              let urlHttpGitHub = URL(string: "http://github.com/a/b"),
              let urlEvil = URL(string: "https://evil.com"),
              let urlEvilSubdomain = URL(string: "https://github.com.evil.com/x"),
              let urlObjectsGitHub = URL(string: "https://objects.githubusercontent.com/x"),
              let urlEvilGitHubUserContent = URL(string: "https://evilgithubusercontent.com/x") else {
            fatalError("Failed to construct test URLs")
        }

        check(UpdateValidator.isTrustedGitHubURL(urlHttpsGitHub), "https://github.com/a/b is trusted")
        check(!UpdateValidator.isTrustedGitHubURL(urlHttpGitHub), "http://github.com/a/b is not trusted")
        check(!UpdateValidator.isTrustedGitHubURL(urlEvil), "https://evil.com is not trusted")
        check(!UpdateValidator.isTrustedGitHubURL(urlEvilSubdomain), "https://github.com.evil.com/x is not trusted")
        check(UpdateValidator.isTrustedGitHubURL(urlObjectsGitHub), "https://objects.githubusercontent.com/x is trusted")
        check(!UpdateValidator.isTrustedGitHubURL(urlEvilGitHubUserContent), "https://evilgithubusercontent.com/x is not trusted")

        // UpdateValidator: verifyFile
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("sino-test-update-\(UUID().uuidString).txt")
        do {
            try "abc".write(to: tempFile, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: tempFile) }

            let abcDigest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            let badDigest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ae"

            check(UpdateValidator.verifyFile(tempFile, matchesDigest: abcDigest), "verifyFile matching sha256 digest")
            check(!UpdateValidator.verifyFile(tempFile, matchesDigest: badDigest), "verifyFile wrong digest returns false")
            check(!UpdateValidator.verifyFile(tempFile, matchesDigest: nil), "verifyFile nil digest returns false")
        } catch {
            check(false, "failed to write tempFile: \(error)")
        }

        // PMSetParser: parseFlag and isValidPosixUsername
        let pmsetSample = """
        System-wide power settings:
         SleepDisabled\t\t1
         lowpowermode         0
        """
        check(PMSetParser.parseFlag("SleepDisabled", from: pmsetSample), "parseFlag detects SleepDisabled = 1")
        check(!PMSetParser.parseFlag("lowpowermode", from: pmsetSample), "parseFlag detects lowpowermode = 0")
        check(!PMSetParser.parseFlag("missingkey", from: pmsetSample), "parseFlag returns false for absent key")
        check(PMSetParser.isValidPosixUsername("lov3u"), "lov3u is a valid user name")
        check(!PMSetParser.isValidPosixUsername("a b"), "user name with space is invalid")
        check(!PMSetParser.isValidPosixUsername("x;rm"), "user name with ';' is invalid")
        check(!PMSetParser.isValidPosixUsername(""), "empty user name is invalid")
        check(!PMSetParser.isValidPosixUsername(String(repeating: "a", count: 65)), "65-char user name is invalid")

        // CatAnim: frame and ticksUntilChange
        let expectedPoses: [(Int, Int)] = [
            (0, 0), (10, 1), (23, 8), (38, 2), (42, 10), (66, 9),
            (495, 16), (500, 17), (536, 18), (544, 19), (995, 16),
        ]
        for (tick, expectedFrame) in expectedPoses {
            check(CatAnim.frame(at: tick) == expectedFrame, "CatAnim.frame(at: \(tick)) == \(expectedFrame)")
        }
        for t in 0..<CatAnim.cycleLength {
            let d = CatAnim.ticksUntilChange(from: t)
            let cur = CatAnim.frame(at: t)
            check(d >= 1 && d <= CatAnim.cycleLength, "ticksUntilChange(\(t)) in 1...1000")
            check(CatAnim.frame(at: t + d) != cur, "frame changes after d=\(d) from t=\(t)")
            for k in 1..<d {
                check(CatAnim.frame(at: t + k) == cur, "frame constant for k=\(k) < d=\(d) from t=\(t)")
            }
        }

        // SysProcParser: parsePS
        let psSample = """
            PID  %CPU COMM
          56004  31.5 Paseo Helper (Plugin)
            423  25,6 WindowServer
            473  19.2 syspolicyd
              0  29.6 kernel_task
            999   0.0 idle_proc
          99999 1800.0 runaway
        """
        let parsedPS = SysProcParser.parsePS(psSample, exclude: [56004], totalCores: 11)
        check(parsedPS.count == 3, "parsePS keeps 3 readable system procs (excludes user PID, kernel_task, 0%)")
        check(parsedPS.first?.pid == 423 && parsedPS.first?.name == "WindowServer" && abs((parsedPS.first?.cpu ?? 0) - 0.256) < 1e-6, "parsePS handles comma decimal and preserves WindowServer")
        check(parsedPS.contains { $0.pid == 473 && $0.name == "syspolicyd" && abs($0.cpu - 0.192) < 1e-6 }, "parsePS parses syspolicyd")
        check(parsedPS.contains { $0.pid == 99999 && abs($0.cpu - 11.0) < 1e-6 }, "parsePS clamps CPU to totalCores")

        if failures == 0 {
            print("core parsers: all checks passed")
        } else {
            print("core parsers: \(failures) failure(s)")
        }
        exit(failures == 0 ? 0 : 1)
    }
}
