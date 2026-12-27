import AppKit
import Foundation

struct TempSample: Identifiable {
    let id: Int
    let name: String
    var c: Double
}

struct VolumeSample: Identifiable {
    let id: String
    let name: String
    var avail: UInt64
    var total: UInt64
    var usedPct: Double
}

struct CoreSample: Identifiable {
    let id: Int
    let name: String
    var usage: Double
}

struct FanSample: Identifiable {
    let id: Int
    let name: String
    var rpm: Double
    var minRPM: Double
    var maxRPM: Double
}

struct ProcSample: Identifiable, Equatable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    var cpu: Double = 0
    var mem: UInt64 = 0
    var energyW: Double = 0
    var count: Int = 1
    var pids: [pid_t] = []

    static func == (lhs: ProcSample, rhs: ProcSample) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.cpu == rhs.cpu && lhs.mem == rhs.mem && lhs.count == rhs.count
    }
}

struct NetworkGeo: Equatable {
    var publicIPv4: String = "—"
    var location: String = "—"
    var geoCoordinates: String = "—"
    var timezone: String = "—"
    var asName: String = "—"
    var isp: String = "—"
    var organization: String = "—"
}

struct Snapshot {
    var cpuUser = 0.0
    var cpuSystem = 0.0
    var cpuHistory: [Double] = []
    var cpuMin = 0.0
    var cpuMax = 0.0
    var cpuAvg = 0.0
    var cores: [CoreSample] = []
    var ramPressure = 0.0
    var ramHistory: [Double] = []
    var ramWired: UInt64 = 0
    var ramCompressed: UInt64 = 0
    var ramUsed: UInt64 = 0
    var ramTotal: UInt64 = 0
    var ramSwapUsed: UInt64 = 0
    var ramSwapTotal: UInt64 = 0
    var gpuName = "GPU"
    var gpuUsage = 0.0
    var gpuMemUsed: UInt64 = 0
    var gpuMemTotal: UInt64 = 0
    var gpuMemAlloc: UInt64 = 0
    var gpuRenderer = 0.0
    var gpuTiler = 0.0
    var gpuCores = 0
    var gpuVendor = ""
    var diskName = "Disk"
    var diskAvail: UInt64 = 0
    var diskTotal: UInt64 = 0
    var diskUsedPct = 0.0
    var diskRead = 0.0
    var diskWrite = 0.0
    var diskReadHistory: [Double] = []
    var diskWriteHistory: [Double] = []
    var diskReadPeak = 0.0
    var diskWritePeak = 0.0
    var volumes: [VolumeSample] = []
    var netName = "Wi-Fi"
    var mac = "—"
    var wifi = true
    var netInterface = "en0"
    var netBSSID = "—"
    var netRSSI = 0
    var netNoise = 0
    var netTxRate = 0.0
    var netChannel = "—"
    var netStandard = "—"
    var netIn = 0.0
    var netOut = 0.0
    var netIPv4 = "—"
    var netIPv6 = "—"
    var netRouter = "—"
    var netSSID = "—"
    var netInHistory: [Double] = []
    var netOutHistory: [Double] = []
    var netInPeak = 0.0
    var netOutPeak = 0.0
    var publicIP = "—"
    var netGeo = NetworkGeo()
    var netTopName = "—"
    var netTopIcon: NSImage?
    var netTopBps = 0.0
    var fans: [FanSample] = []
    var fanHistory: [Double] = []
    var temps: [TempSample] = []
    var battCharge = 0.0
    var battHealth = 0.0
    var battCycles = 0
    var battMinutesRemaining = -1
    var charging = false
    var systemLoadW = 0.0
    var adapterPowerW = 0.0
    var batteryPowerW = 0.0
    var processes: [ProcSample] = []
    var memProcesses: [ProcSample] = []
    var energyProcesses: [ProcSample] = []
    var uptimeSec: TimeInterval = 0
    var loadAvg1: Double = 0
}
