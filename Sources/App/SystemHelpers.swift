import AppKit
import Carbon
import Foundation

final class HotKeyManager {
    static let shared = HotKeyManager()
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, _, _) -> OSStatus in
            DispatchQueue.main.async {
                foldLog("hotkey event delivered")
                App.shared.toggleAwake(source: "carbon hotkey")
            }
            return noErr
        }, 1, &eventType, nil, &eventHandler)
    }

    func update(keyCode: Int, modifiers: UInt) {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        guard keyCode >= 0 else { return }
        let hotKeyID = EventHotKeyID(signature: 0x53494E4F, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
        }
    }
}

// MARK: - Clamshell / pmset sleep helper
enum FanCtl {
    static var ready: Bool {
        FileManager.default.fileExists(atPath: "/var/run/com.lov3u.sino.smcwrite.sock")
    }

    static var bundledHelper: String {
        Bundle.main.path(forResource: "sino-smcwrite", ofType: nil)
            ?? Bundle.main.bundlePath + "/Contents/Resources/sino-smcwrite"
    }

    static func install() -> Bool {
        let src = bundledHelper
        guard FileManager.default.isExecutableFile(atPath: src) || FileManager.default.fileExists(atPath: src) else {
            return false
        }
        let escaped = src.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\\\"\(escaped)\\\" --install\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }
}

enum PMSetHelper {
    static let legacySudoersFile = "/private/etc/sudoers.d/sino_awake"
    static let sudoersFile = "/private/etc/sudoers.d/sino_awake_v2"
    /// sudo ignores sudoers.d names containing a ".", so the temp file is inert until moved.
    private static let sudoersTemp = "/private/etc/sudoers.d/.sino_awake_v2.tmp"

    /// Current user only; nil when the user name is unsafe to put into sudoers.
    static var sudoersBody: String? {
        let user = NSUserName()
        guard PMSetParser.isValidPosixUsername(user) else { return nil }
        return "Cmnd_Alias SINO_PMSET = /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a lowpowermode 1, /usr/bin/pmset -a lowpowermode 0\n\(user) ALL=(root) NOPASSWD: SINO_PMSET\n"
    }

    static var isSudoersInstalled: Bool {
        FileManager.default.fileExists(atPath: sudoersFile)
    }

    /// The only writer of the rule: visudo-checked before it goes live, then the legacy file is removed.
    private static func installCommand(_ body: String) -> String {
        "printf '%s' '\(body)' > \(sudoersTemp) && /usr/sbin/visudo -cf \(sudoersTemp) && chmod 0440 \(sudoersTemp) && mv \(sudoersTemp) \(sudoersFile) && rm -f \(legacySudoersFile)"
    }

    @discardableResult
    static func installSudoers() -> Bool {
        if isSudoersInstalled { return true }
        guard let body = sudoersBody else { return false }
        return runPrivileged(installCommand(body))
    }

    static var isSleepDisabled: Bool { pmsetFlag("SleepDisabled") }
    static var isLowPowerMode: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    /// Off-main authoritative check used right after toggling Low Power Mode via `pmset`.
    static func readLowPowerMode() -> Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled || pmsetFlag("lowpowermode")
    }

    private static func pmsetFlag(_ key: String) -> Bool {
        let pipe = Pipe()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let str = String(data: data, encoding: .utf8) else { return false }
            return PMSetParser.parseFlag(key, from: str)
        } catch {}
        return false
    }

    private static let pmsetQueue = DispatchQueue(label: "com.lov3u.sino.pmset")

    /// Serialised because launch and quit both write this key. Callers enqueue here directly —
    /// wrapping this in their own global queue would let a quit-time clear overtake an enable
    /// that had not reached the queue yet.
    static func setSleepDisabled(_ disable: Bool, completion: ((Bool) -> Void)? = nil) {
        pmsetQueue.async {
            let ok = setPmset("disablesleep", disable)
            if let completion {
                DispatchQueue.main.async { completion(ok) }
            }
        }
    }

    /// Drains anything already queued, then applies `disable` last.
    @discardableResult
    static func setSleepDisabledNow(_ disable: Bool) -> Bool {
        pmsetQueue.sync { setPmset("disablesleep", disable) }
    }

    @discardableResult
    static func setLowPowerMode(_ on: Bool) -> Bool {
        setPmset("lowpowermode", on)
    }

    @discardableResult
    private static func setPmset(_ key: String, _ on: Bool) -> Bool {
        // Test hook: exercises the failure paths without revoking the sudoers rule.
        if ProcessInfo.processInfo.environment["SINO_PMSET_FAIL"] == "1" { return false }
        let flag = key == "disablesleep" ? "SleepDisabled" : key
        if pmsetFlag(flag) == on { return true }  // already in the wanted state: no sudo, no prompt
        let val = on ? "1" : "0"
        let sudoProc = Process()
        sudoProc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        sudoProc.arguments = ["-n", "/usr/bin/pmset", "-a", key, val]
        sudoProc.standardOutput = Pipe()
        sudoProc.standardError = Pipe()
        do {
            try sudoProc.run()
            sudoProc.waitUntilExit()
            if sudoProc.terminationStatus == 0 { return true }
        } catch {}
        guard let body = sudoersBody else { return false }
        return runPrivileged(installCommand(body) + " && /usr/bin/pmset -a \(key) \(val)")
    }

    static func runPrivileged(_ command: String) -> Bool {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }
}
