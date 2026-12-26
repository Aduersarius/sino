import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps

extension Sampler {
    func kickNetTop() {
        if dumping || netTopBusy || Date().timeIntervalSince(netTopAt) < 2 { return }
        netTopBusy = true
        let lastAt = netTopAt
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.netTopAt = Date()
                    self?.netTopBusy = false
                }
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
            p.arguments = ["-P", "-L", "1", "-x"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return }
            let killWork = DispatchWorkItem {
                guard p.isRunning else { return }
                p.terminate()
                let pid = p.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if p.isRunning, pid > 0 { kill(pid, SIGKILL) }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0, execute: killWork)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killWork.cancel()
            try? pipe.fileHandleForReading.close()
            guard p.terminationStatus == 0,
                  let raw = String(data: data, encoding: .utf8), !raw.isEmpty,
                  let self else { return }
            var next: [pid_t: (UInt64, UInt64)] = [:]
            var best: (pid_t, String, Double) = (0, "—", 0)
            let dt = max(0.5, Date().timeIntervalSince(lastAt == .distantPast ? Date() : lastAt))
            for line in raw.split(separator: "\n").dropFirst() {
                let cols = line.split(separator: ",", omittingEmptySubsequences: false)
                guard cols.count > 5 else { continue }
                let np = String(cols[1])
                guard let dot = np.lastIndex(of: ".") else { continue }
                let name = String(np[..<dot])
                guard name != "kernel_task", name != "launchd", name != "Pulse", name != "Sino" else { continue }
                let pid = pid_t(np[np.index(after: dot)...]) ?? 0
                let inn = UInt64(cols[4]) ?? 0
                let out = UInt64(cols[5]) ?? 0
                next[pid] = (inn, out)
                guard let prev = self.prevNetProc[pid] else { continue }
                let dIn = inn >= prev.0 ? Double(inn - prev.0) / dt : 0
                let dOut = out >= prev.1 ? Double(out - prev.1) / dt : 0
                let sum = dIn + dOut
                if sum > best.2 { best = (pid, name, sum) }
            }
            self.prevNetProc = next
            DispatchQueue.main.async {
                guard self.heavy, best.2 > 0 else { return }
                let app = best.0 > 0 ? NSRunningApplication(processIdentifier: best.0) : nil
                self.netTopName = app?.localizedName ?? best.1
                self.netTopIcon = app?.icon
                self.netTopBps = best.2
            }
        }
    }

    func sampleFans(_ s: inout Snapshot) {
        if heavy || dumping || s.fans.isEmpty || trackTemps || Prefs.shared.bar.contains("fans") {
            var rpm = [Float](repeating: 0, count: 8)
            var mn = [Float](repeating: 0, count: 8)
            var mx = [Float](repeating: 0, count: 8)
            let n = Int(sino_smc_fans(&rpm, &mn, &mx, 8))
            let fans: [FanSample] = (0..<n).map { i in
                FanSample(id: i, name: "Fan #\(i + 1)", rpm: Double(rpm[i]), minRPM: Double(mn[i]), maxRPM: Double(mx[i]))
            }
            s.fans = fans
            let maxFrac = fans.compactMap { $0.maxRPM > 0 ? min(1.0, max(0.0, $0.rpm / $0.maxRPM)) : 0.0 }.max() ?? 0.0
            fanHistory.removeFirst()
            fanHistory.append(maxFrac)
            s.fanHistory = fanHistory
        }
        if heavy || dumping || trackTemps {
            var nameBuf = [CChar](repeating: 0, count: 16 * 32)
            var cels = [Float](repeating: 0, count: 16)
            let tn = nameBuf.withUnsafeMutableBufferPointer { nb in
                cels.withUnsafeMutableBufferPointer { cb in
                    sino_smc_temps(nb.baseAddress, cb.baseAddress, 16)
                }
            }
            var temps: [TempSample] = []
            for i in 0..<Int(tn) {
                let name = nameBuf.withUnsafeBufferPointer { p in
                    String(cString: p.baseAddress! + i * 32)
                }
                temps.append(TempSample(id: i, name: name, c: Double(cels[i])))
            }
            s.temps = temps
        }
    }

    func sampleBattery(_ s: inout Snapshot) {
        // IOPS is instant on plug/unplug; AppleSmartBattery lags the 1.25s tick
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            let list = IOPSCopyPowerSourcesList(info).takeRetainedValue() as NSArray
            for case let ps as CFTypeRef in list {
                guard let raw = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() else { continue }
                let d = raw as NSDictionary
                guard (d[kIOPSTypeKey] as? String) == (kIOPSInternalBatteryType as String) else { continue }
                if let cap = d[kIOPSCurrentCapacityKey] as? NSNumber {
                    s.battCharge = cap.doubleValue / 100
                }
                let ac = (d[kIOPSPowerSourceStateKey] as? String) == (kIOPSACPowerValue as String)
                let charging = (d[kIOPSIsChargingKey] as? NSNumber)?.boolValue
                    ?? (d[kIOPSIsChargingKey] as? Bool)
                    ?? false
                s.charging = ac || charging

                if s.charging, let mins = d[kIOPSTimeToFullChargeKey] as? NSNumber {
                    s.battMinutesRemaining = mins.intValue
                } else if !s.charging, let mins = d[kIOPSTimeToEmptyKey] as? NSNumber {
                    s.battMinutesRemaining = mins.intValue
                } else {
                    s.battMinutesRemaining = -1
                }
                break
            }
        }
        guard heavy || dumping else { return }
        let now = Date()
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            defer { IOObjectRelease(svc) }
            guard let dict = copyProps(svc) else { return }

            if let ptd = dict["PowerTelemetryData"] as? [String: Any] {
                if let sl = ptd["SystemLoad"] as? NSNumber {
                    s.systemLoadW = sl.doubleValue / 1000.0
                }
                if let spi = ptd["SystemPowerIn"] as? NSNumber {
                    s.adapterPowerW = spi.doubleValue / 1000.0
                }
                if let bp = ptd["BatteryPower"] as? NSNumber {
                    s.batteryPowerW = bp.doubleValue / 1000.0
                }
            }

            // Fallback for power if telemetry didn't provide it
            if s.systemLoadW <= 0 {
                let amp = (dict["Amperage"] as? NSNumber)?.doubleValue ?? 0
                let volt = (dict["Voltage"] as? NSNumber)?.doubleValue ?? 0
                let watts = abs(amp * volt) / 1_000_000.0
                if s.charging {
                    s.adapterPowerW = max(s.adapterPowerW, watts)
                    s.batteryPowerW = watts
                    s.systemLoadW = max(1.0, s.adapterPowerW - s.batteryPowerW)
                } else {
                    s.systemLoadW = max(s.systemLoadW, watts)
                    s.batteryPowerW = -watts
                }
            }

            if heavy || s.battHealth == 0 || now.timeIntervalSince(lastBattStaticAt) >= 60 {
                lastBattStaticAt = now
                if let c = dict["CycleCount"] as? NSNumber { s.battCycles = c.intValue }
                if let bd = dict["BatteryData"] as? [String: Any],
                   let fcc = (bd["FullChargeCapacity"] as? NSNumber)?.doubleValue,
                   let dc = (bd["DesignCapacity"] as? NSNumber)?.doubleValue, dc > 0 {
                    s.battHealth = fcc / dc
                }
            }
        }
    }

    func syncProcs(_ s: inout Snapshot) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let raw = procQueue.sync { collectRawProcs(myPID: myPID) }
        let t0 = Date()
        applyRawProcs(raw, to: &s)
        lastProcsMs = Date().timeIntervalSince(t0) * 1000.0
    }

    func kickProcs() {
        guard !procBusy else { return }
        procBusy = true
        let myPID = ProcessInfo.processInfo.processIdentifier
        procQueue.async { [weak self] in
            guard let self else { return }
            let raw = self.collectRawProcs(myPID: myPID)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.procBusy = false
                guard self.heavy else { return }
                let t0 = Date()
                var s = self.snap
                self.applyRawProcs(raw, to: &s)
                self.lastProcsMs = Date().timeIntervalSince(t0) * 1000.0
                self.snap = s
            }
        }
    }

    func collectRawProcs(myPID: pid_t) -> [RawProc] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(MemoryLayout<pid_t>.stride * pids.count))
        guard bytes > 0 else { return [] }
        let n = Int(bytes) / MemoryLayout<pid_t>.stride
        let now = Date()
        let dt = now.timeIntervalSince(prevProcAt)
        var next: [pid_t: UInt64] = [:]
        var nextEnergy: [pid_t: UInt64] = [:]
        var readablePIDs = Set<pid_t>()
        var out: [RawProc] = []
        for i in 0..<n {
            let pid = pids[i]
            if pid <= 0 { continue }
            var ti = proc_taskinfo()
            let sz = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, Int32(MemoryLayout<proc_taskinfo>.stride))
            guard sz == Int32(MemoryLayout<proc_taskinfo>.stride) else { continue }
            readablePIDs.insert(pid)
            let total = ti.pti_total_user + ti.pti_total_system
            next[pid] = total
            let rss = ti.pti_resident_size
            var foot: UInt64 = 0
            var nj: UInt64 = 0
            let hasRusage = sino_pid_rusage(Int32(pid), &foot, &nj) == 0
            if !hasRusage || foot == 0 { foot = rss }
            let hasE = hasRusage
            if hasE { nextEnergy[pid] = nj }

            var cpu: Double?
            if dt > 0.2 && dt < 10.0, let prev = prevProc[pid] {
                let d = total >= prev ? total - prev : 0
                let nanos = (Double(d) * Double(timebaseNumer)) / Double(timebaseDenom)
                let pct = (nanos / 1_000_000_000.0) / max(dt, 0.001)
                if pct >= 0.001 {
                    cpu = min(Double(totalCores), pct)
                }
            }
            let mem: UInt64? = (foot > 16 * 1024 * 1024 || pid == myPID) ? foot : nil
            var energyW: Double?
            if hasE, dt > 0.2 && dt < 10.0, let prev = prevEnergy[pid], nj >= prev {
                let watts = Double(nj - prev) / 1_000_000_000 / max(dt, 0.2)
                if watts > 0.03 {
                    energyW = watts
                }
            }
            guard cpu != nil || mem != nil || energyW != nil else { continue }
            out.append(RawProc(pid: pid, rawPath: procPath(pid), fallbackName: nil, cpu: cpu, mem: mem, energyW: energyW))
        }
        // Unprivileged proc_pidinfo fails with EPERM on root/_windowserver daemons; supplement
        // unreadable PIDs via setuid /bin/ps on this background queue (throttled to 2 s).
        if !dumping && now.timeIntervalSince(lastSysPsAt) >= 2.0 {
            lastSysPsAt = now
            cachedSysProcs = readSystemProcsFromPS(exclude: readablePIDs)
        }
        for sp in cachedSysProcs where !readablePIDs.contains(sp.pid) {
            out.append(RawProc(pid: sp.pid, rawPath: nil, fallbackName: sp.name, cpu: sp.cpu, mem: nil, energyW: nil))
        }
        prevProc = next
        prevEnergy = nextEnergy
        prevProcAt = now
        return out
    }

    private func readSystemProcsFromPS(exclude: Set<pid_t>) -> [(pid: pid_t, name: String, cpu: Double)] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pid,pcpu,comm", "-r"]
        p.environment = ["LC_ALL": "C", "LANG": "C"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let killWork = DispatchWorkItem {
            guard p.isRunning else { return }
            p.terminate()
            let pid = p.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                if p.isRunning, pid > 0 { kill(pid, SIGKILL) }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5, execute: killWork)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killWork.cancel()
        try? pipe.fileHandleForReading.close()
        guard p.terminationStatus == 0, let raw = String(data: data, encoding: .utf8), !raw.isEmpty else {
            return []
        }
        return SysProcParser.parsePS(raw, exclude: exclude, totalCores: totalCores)
    }

    func applyRawProcs(_ raw: [RawProc], to s: inout Snapshot) {
        var ranked: [(pid_t, String, NSImage?, Double)] = []
        var byMem: [(pid_t, String, NSImage?, UInt64)] = []
        var byEnergy: [(pid_t, String, NSImage?, Double)] = []
        for r in raw {
            let identity: (String, NSImage?)
            if let fallback = r.fallbackName {
                identity = (fallback, nil)
            } else if let rawPath = r.rawPath, let cached = identityCache[rawPath] {
                identity = cached
            } else {
                let resolved = procIdentity(r.pid, rawPath: r.rawPath)
                if let rawPath = r.rawPath {
                    identityCache[rawPath] = resolved
                }
                identity = resolved
            }
            let (name, icon) = identity
            if name == "kernel_task" { continue }
            if let mem = r.mem {
                byMem.append((r.pid, name, icon, mem))
            }
            if let cpu = r.cpu {
                ranked.append((r.pid, name, icon, cpu))
            }
            if let energyW = r.energyW {
                byEnergy.append((r.pid, name, icon, energyW))
            }
        }
        ranked.sort { $0.3 > $1.3 }
        s.processes = aggregateProcs(
            ranked.map { ProcSample(id: $0.0, name: $0.1, icon: $0.2, cpu: $0.3, count: 1, pids: [$0.0]) },
            by: \.cpu
        ).prefix(30).map { $0 }

        byMem.sort { $0.3 > $1.3 }
        // ponytail: keep full RAM list so search can find Sino outside the displayed top N
        s.memProcesses = aggregateProcs(
            byMem.map { ProcSample(id: $0.0, name: $0.1, icon: $0.2, mem: $0.3, count: 1, pids: [$0.0]) },
            by: \.mem
        )

        byEnergy.sort { $0.3 > $1.3 }
        s.energyProcesses = aggregateProcs(
            byEnergy.map { ProcSample(id: $0.0, name: $0.1, icon: $0.2, energyW: $0.3, count: 1, pids: [$0.0]) },
            by: \.energyW
        ).prefix(5).map { $0 }
    }
}
