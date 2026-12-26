import AppKit
import CoreWLAN
import Darwin
import Foundation
import IOKit
import SystemConfiguration

func topLevelAppBundle(forPath p: String) -> (name: String, icon: NSImage?)? {
    let url = URL(fileURLWithPath: p)
    var matched: URL? = nil
    var cur = url
    while cur.pathComponents.count > 1 {
        if cur.pathExtension == "app" {
            matched = cur
        }
        cur = cur.deletingLastPathComponent()
    }
    if let appURL = matched {
        let bundle = Bundle(url: appURL)
        let name = (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.infoDictionary?["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        return (name, icon)
    }
    return nil
}

func canonicalAppName(from rawName: String) -> String {
    var clean = rawName
    for pattern in [
        " Helper (Renderer)",
        " Helper (GPU)",
        " Helper (Plugin)",
        " Helper (Alerts)",
        " Helper",
        " (Renderer)",
        " (GPU)",
        " (Prewarmed)"
    ] {
        if clean.hasSuffix(pattern) {
            clean = String(clean.dropLast(pattern.count))
            break
        }
    }
    if clean.hasPrefix("com.apple.WebKit.") || clean == "Safari Web Content" {
        return "Safari"
    }
    if clean.lowercased().hasPrefix("semgrep") {
        return "Semgrep"
    }
    return clean
}

func procPath(_ pid: pid_t) -> String? {
    var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard proc_pidpath(pid, &path, UInt32(MAXPATHLEN)) > 0 else { return nil }
    let s = String(cString: path)
    guard !s.isEmpty else { return nil }
    return s
}

func procIdentity(_ pid: pid_t, rawPath: String?) -> (String, NSImage?) {
    if let p = rawPath {
        if p.contains("WebKit.framework") || p.contains("Safari") {
            return ("Safari", NSWorkspace.shared.icon(forFile: "/Applications/Safari.app"))
        }
        if let topApp = topLevelAppBundle(forPath: p) {
            return topApp
        }
    }

    if let app = NSRunningApplication(processIdentifier: pid) {
        let name = canonicalAppName(from: app.localizedName ?? app.bundleIdentifier ?? "pid \(pid)")
        return (name, app.icon)
    }

    if let p = rawPath {
        let leaf = URL(fileURLWithPath: p).lastPathComponent
        let name = canonicalAppName(from: leaf)
        let icon = NSWorkspace.shared.icon(forFile: p)
        return (name, icon)
    }

    return ("pid \(pid)", nil)
}

func aggregateProcs<T: Comparable>(_ procs: [ProcSample], by keyPath: KeyPath<ProcSample, T>) -> [ProcSample] {
    var dict: [String: ProcSample] = [:]
    var order: [String] = []

    for p in procs {
        if var existing = dict[p.name] {
            existing.cpu += p.cpu
            existing.mem += p.mem
            existing.energyW += p.energyW
            existing.count += p.count
            existing.pids.append(contentsOf: p.pids)
            dict[p.name] = existing
        } else {
            dict[p.name] = p
            order.append(p.name)
        }
    }

    return order.compactMap { dict[$0] }.sorted { $0[keyPath: keyPath] > $1[keyPath: keyPath] }
}

func pciVendor(_ dict: NSDictionary) -> String {
    var id: UInt32 = 0
    if let d = dict["vendor-id"] as? Data, !d.isEmpty {
        id = d.prefix(4).enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
    } else if let n = dict["vendor-id"] as? NSNumber {
        id = n.uint32Value
    } else {
        return ""
    }
    switch id {
    case 0x106B: return "Apple"
    case 0x10DE: return "NVIDIA"
    case 0x1002: return "AMD"
    case 0x8086: return "Intel"
    default: return id == 0 ? "" : String(format: "0x%04X", id)
    }
}

func copyProps(_ svc: io_object_t) -> NSDictionary? {
    var ref: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(svc, &ref, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
    return ref?.takeRetainedValue() as NSDictionary?
}

func nvmeModel() -> String? {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IONVMeBlockStorageDevice"), &it) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(it) }
    var svc = IOIteratorNext(it)
    while svc != 0 {
        defer { IOObjectRelease(svc); svc = IOIteratorNext(it) }
        guard let d = copyProps(svc) else { continue }
        for k in ["Model Number", "Product Name", "device-model", "Model"] {
            if let s = d[k] as? String { return s.trimmingCharacters(in: .whitespaces) }
            if let b = d[k] as? Data, let s = String(data: b, encoding: .utf8) {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }
    return nil
}

func ioMAC(for bsd: String) -> String? {
    guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsd) else { return nil }
    var svc = IOServiceGetMatchingService(kIOMainPortDefault, matching)
    guard svc != 0 else { return nil }
    for _ in 0..<8 {
        if let mac = ioMACOn(svc) {
            IOObjectRelease(svc)
            return mac
        }
        var parent: io_registry_entry_t = 0
        let kr = IORegistryEntryGetParentEntry(svc, kIOServicePlane, &parent)
        IOObjectRelease(svc)
        guard kr == KERN_SUCCESS else { return nil }
        svc = parent
    }
    IOObjectRelease(svc)
    return nil
}

func ioMACOn(_ svc: io_registry_entry_t) -> String? {
    guard let cf = IORegistryEntryCreateCFProperty(svc, "IOMACAddress" as CFString, kCFAllocatorDefault, 0) else { return nil }
    let val = cf.takeRetainedValue()
    let data = (val as? Data) ?? (val as? NSData).map { $0 as Data }
    guard let data, data.count >= 6 else { return nil }
    return data.prefix(6).map { String(format: "%02X", $0) }.joined(separator: ":")
}

func linkMAC(_ sa: UnsafePointer<sockaddr>) -> String? {
    sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { sdl -> String? in
        let nlen = Int(sdl.pointee.sdl_nlen)
        let alen = Int(sdl.pointee.sdl_alen)
        guard alen == 6 else { return nil }
        return withUnsafePointer(to: sdl.pointee.sdl_data) { dataPtr in
            dataPtr.withMemoryRebound(to: UInt8.self, capacity: nlen + alen) { bytes in
                let mac = UnsafeBufferPointer(start: bytes + nlen, count: 6)
                return mac.map { String(format: "%02X", $0) }.joined(separator: ":")
            }
        }
    }
}

func currentSSID(bsd: String, wifi: CWInterface?) -> String? {
    let iface = wifi ?? CWWiFiClient.shared().interface(withName: bsd) ?? CWWiFiClient.shared().interface()
    if let s = iface?.ssid(), !s.isEmpty { return s }
    let name = iface?.interfaceName ?? bsd
    if let store = SCDynamicStoreCreate(nil, "sino-ssid" as CFString, nil, nil),
       let d = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/AirPort" as CFString) as? [String: Any] {
        if let s = d["SSID_STR"] as? String, !s.isEmpty { return s }
        if let data = d["SSID"] as? Data,
           let s = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)),
           !s.isEmpty {
            return s
        }
    }
    return nil
}

func currentBSSID(wifi: CWInterface?, ssid: String, channel: Int) -> String? {
    if let b = wifi?.bssid(), !b.isEmpty, b != "00:00:00:00:00:00", b != "02:00:00:00:00:00" {
        return b
    }
    guard !ssid.isEmpty, ssid != "—",
          let wifi, let profiles = wifi.configuration()?.networkProfiles else { return nil }
    let sel = NSSelectorFromString("bssidList")
    var bestMatch: (Date, String)?
    var fallbackMatch: (Date, String)?
    for i in 0..<profiles.count {
        guard let np = profiles.object(at: i) as? CWNetworkProfile,
              let npSSID = np.ssid, npSSID == ssid,
              np.responds(to: sel),
              let list = np.value(forKey: "bssidList") as? [[String: Any]]
        else { continue }
        for e in list {
            guard let at = e["AssociatedAt"] as? Date,
                  let bssid = e["BSSID"] as? String, !bssid.isEmpty else { continue }
            let ch = e["Channel"] as? Int ?? 0
            if ch == channel && channel > 0 {
                if bestMatch == nil || at > bestMatch!.0 {
                    bestMatch = (at, bssid)
                }
            } else {
                if fallbackMatch == nil || at > fallbackMatch!.0 {
                    fallbackMatch = (at, bssid)
                }
            }
        }
    }
    return (bestMatch ?? fallbackMatch)?.1
}

func sysctlInt(_ name: String) -> Int? {
    var v: Int32 = 0
    var sz = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &v, &sz, nil, 0) == 0 else { return nil }
    return Int(v)
}

func sysctlU64(_ name: String) -> UInt64? {
    var v: UInt64 = 0
    var sz = MemoryLayout<UInt64>.size
    guard sysctlbyname(name, &v, &sz, nil, 0) == 0 else { return nil }
    return v
}
