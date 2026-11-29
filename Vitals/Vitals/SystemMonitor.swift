import Foundation
import Combine
import Darwin
import IOKit
import IOKit.ps
import CoreGraphics

// MARK: - Data Models

struct CoreUsage: Identifiable {
    let id: Int
    let percent: Double
}

struct NetworkInterface: Identifiable {
    let id: String
    let uploadBytesPerSec: UInt64
    let downloadBytesPerSec: UInt64
}

struct TemperatureSensor: Identifiable {
    let id: String
    let label: String
    let celsius: Double
}

struct StorageVolume: Identifiable {
    let id: String
    let name: String
    let totalGB: Double
    let usedGB: Double       // total used (system + apps + all personal files)
    let purgeableGB: Double  // cache macOS can free automatically
    let freeGB: Double
}

// MARK: - SystemMonitor

class SystemMonitor: ObservableObject, PanelVisibilityAware {

    // RAM
    @Published var ramUsedGB: Double = 0
    @Published var ramTotalGB: Double = 0
    @Published var ramAvailableGB: Double = 0
    @Published var ramAppMemoryGB: Double = 0
    @Published var ramWiredGB: Double = 0
    @Published var ramCompressedGB: Double = 0
    @Published var ramCachedGB: Double = 0
    @Published var ramFreeGB: Double = 0

    // CPU
    @Published var cpuUsagePercent: Double = 0
    @Published var perCoreUsage: [CoreUsage] = []

    // Fan + Temp
    @Published var fanRPM: [Int] = []
    @Published var fanMinRPM: [Int] = []
    @Published var fanMaxRPM: [Int] = []
    @Published var temperatures: [TemperatureSensor] = []

    // Battery
    @Published var batteryPercent: Int = 0
    @Published var isCharging: Bool = false
    @Published var isConnected: Bool = false
    @Published var batteryHealthCondition: String = "Normal"
    @Published var batteryHealthPercent: Int = 100
    @Published var batteryCycles: Int = 0
    @Published var batteryWatts: Double = 0
    @Published var timeRemainingMinutes: Int = -1

    // Network
    @Published var networkUpBytesPerSec: UInt64 = 0
    @Published var networkDownBytesPerSec: UInt64 = 0
    @Published var networkInterfaces: [NetworkInterface] = []

    // Storage
    @Published var volumes: [StorageVolume] = []

    // Display
    @Published var displayRefreshRate: Double = 0

    // GPU
    @Published var gpuUsagePercent: Double = 0
    @Published var gpuRendererPercent: Double = 0
    @Published var gpuTilerPercent: Double = 0
    @Published var gpuCoreCount: Int = 0
    @Published var chipName: String = ""

    // Disk I/O
    @Published var diskReadBytesPerSec: UInt64 = 0
    @Published var diskWriteBytesPerSec: UInt64 = 0
    @Published var diskInternalReadBytesPerSec:  UInt64 = 0
    @Published var diskInternalWriteBytesPerSec: UInt64 = 0
    @Published var diskExternalReadBytesPerSec:  UInt64 = 0
    @Published var diskExternalWriteBytesPerSec: UInt64 = 0

    // Storage category breakdown (filled by background scan; -1 = still scanning)
    @Published var storageAppsGB: Double = -1       // du /Applications + app data
    @Published var storageYourFilesGB: Double = -1  // du of personal dirs in ~/

    // MARK: - Private state

    private var timer: Timer?                    // only exists while the panel is open
    private let smc = SMCHelper()
    private let queue = DispatchQueue(label: "Vitals.SystemMonitor", qos: .utility)   // one update at a time
    private var isRefreshing = false
    private var lastSampleTime: TimeInterval = 0 // when the last update ran (only touched on `queue`)

    private var prevNetworkBytes: [String: (up: UInt64, down: UInt64)] = [:]
    private var prevCoreInfo: processor_info_array_t?
    private var prevCoreCount: natural_t = 0
    private var prevDiskRead:  UInt64 = 0
    private var prevDiskWrite: UInt64 = 0
    private var prevDiskInternalRead:  UInt64 = 0
    private var prevDiskInternalWrite: UInt64 = 0
    private var prevDiskExternalRead:  UInt64 = 0
    private var prevDiskExternalWrite: UInt64 = 0
    private var diskTypeCache: [UInt64: Bool] = [:]   // registryEntryID → isInternal

    init() {
        fetchStaticInfo()
        refresh()
        scanStorageCategories()
        // No timer here. It only runs while the panel is open: see panelVisibilityChanged(_:).
    }

    /// Called when the Vitals panel is shown or hidden (see PanelVisibility.swift).
    /// While it's hidden there is no timer at all, so Vitals does no work in the background.
    func panelVisibilityChanged(_ isVisible: Bool) {
        if isVisible {
            guard timer == nil else { return }
            refresh()   // fresh numbers straight away
            // Speeds need two readings, so the first timed update comes 1 s later, then every 2 s.
            let newTimer = Timer(fire: Date().addingTimeInterval(1), interval: 2.0, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            newTimer.tolerance = 0.25
            RunLoop.main.add(newTimer, forMode: .common)
            timer = newTimer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func fetchStaticInfo() {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
            chipName = String(cString: buf)
        }
        // Seed GPU core count from chip name so it shows immediately.
        // IOKit may override this later with a live value.
        gpuCoreCount = Self.gpuCoresForChip(chipName)
    }

    // Known GPU core counts for Apple Silicon chips.
    private static func gpuCoresForChip(_ name: String) -> Int {
        if      name.contains("M4 Pro")  { return 20 }
        else if name.contains("M4 Max")  { return 40 }
        else if name.contains("M4")      { return 10 }
        else if name.contains("M3 Pro")  { return 18 }
        else if name.contains("M3 Max")  { return 40 }
        else if name.contains("M3")      { return 10 }
        else if name.contains("M2 Pro")  { return 19 }
        else if name.contains("M2 Max")  { return 38 }
        else if name.contains("M2")      { return 10 }
        else if name.contains("M1 Pro")  { return 16 }
        else if name.contains("M1 Max")  { return 32 }
        else if name.contains("M1")      { return  8 }
        return 0
    }

    deinit {
        timer?.invalidate()
        if let prev = prevCoreInfo {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev),
                          vm_size_t(prevCoreCount) * vm_size_t(MemoryLayout<integer_t>.size) * vm_size_t(CPU_STATE_MAX))
        }
    }

    private func refresh() {
        guard !isRefreshing else { return }   // the previous update is still running
        isRefreshing = true

        queue.async { [weak self] in
            guard let self else { return }

            // Speeds (CPU %, network, disk) come from comparing with the previous
            // update. If that one is too old (the panel was closed for a while) or
            // too recent, this update only sets a fresh starting point for them.
            let now = ProcessInfo.processInfo.systemUptime
            let seconds = now - self.lastSampleTime
            self.lastSampleTime = now
            let speedsValid = seconds >= 0.5 && seconds <= 5

            let ram     = self.fetchRAM()
            let cpu     = self.fetchCPU()
            let battery = self.fetchBattery()
            let network = self.fetchNetwork(seconds: seconds)
            let storage = self.fetchStorage()
            let fanData = self.fetchFan()
            let temps   = self.fetchTemperatures()
            let hz      = self.fetchDisplayHz()
            let gpu     = self.fetchGPU()
            let disk    = self.fetchDiskIO(seconds: seconds)

            DispatchQueue.main.async {
                self.isRefreshing = false

                self.ramUsedGB       = ram.used
                self.ramTotalGB      = ram.total
                self.ramAvailableGB  = ram.available
                self.ramAppMemoryGB  = ram.appMemory
                self.ramWiredGB      = ram.wired
                self.ramCompressedGB = ram.compressed
                self.ramCachedGB     = ram.cached
                self.ramFreeGB       = ram.free

                // (The very first time, show the CPU figure anyway so the page isn't empty.)
                if speedsValid || self.perCoreUsage.isEmpty {
                    self.cpuUsagePercent = cpu.overall
                    self.perCoreUsage    = cpu.cores
                }

                self.batteryPercent          = battery.percent
                self.isCharging              = battery.charging
                self.isConnected             = battery.connected
                self.batteryHealthCondition  = battery.healthCondition
                self.batteryHealthPercent    = battery.healthPercent
                self.batteryCycles           = battery.cycles
                self.batteryWatts            = battery.watts
                self.timeRemainingMinutes    = battery.minutesRemaining

                if speedsValid {
                    self.networkUpBytesPerSec   = network.totalUp
                    self.networkDownBytesPerSec = network.totalDown
                    self.networkInterfaces      = network.interfaces
                }

                self.volumes = storage

                self.fanRPM    = fanData.rpm
                self.fanMinRPM = fanData.min
                self.fanMaxRPM = fanData.max

                self.temperatures       = temps
                self.displayRefreshRate = hz

                self.gpuUsagePercent    = gpu.usage
                self.gpuRendererPercent = gpu.renderer
                self.gpuTilerPercent    = gpu.tiler
                if gpu.coreCount > 0 {
                    self.gpuCoreCount = gpu.coreCount
                } else if self.gpuCoreCount == 0 {
                    self.gpuCoreCount = Self.gpuCoresForChip(self.chipName)
                }
                if speedsValid {
                    self.diskReadBytesPerSec  = disk.read
                    self.diskWriteBytesPerSec = disk.write
                    self.diskInternalReadBytesPerSec  = disk.intRead
                    self.diskInternalWriteBytesPerSec = disk.intWrite
                    self.diskExternalReadBytesPerSec  = disk.extRead
                    self.diskExternalWriteBytesPerSec = disk.extWrite
                }
            }
        }
    }

    // MARK: - RAM

    private func fetchRAM() -> (used: Double, total: Double, available: Double,
                                  appMemory: Double, wired: Double, compressed: Double,
                                  cached: Double, free: Double) {
        let page = Double(vm_kernel_page_size)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)

        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0,0,0,0,0,0,0,0) }

        let gb = 1_073_741_824.0
        let total      = Double(ProcessInfo.processInfo.physicalMemory)
        let appMemory  = Double(stats.internal_page_count) * page   // anonymous app pages
        let wired      = Double(stats.wire_count)           * page   // kernel, unswappable
        let compressed = Double(stats.compressor_page_count) * page  // compressed old pages
        let cached     = Double(stats.external_page_count)  * page   // file cache, freed first
        let free       = Double(stats.free_count)           * page   // truly empty
        let speculative = Double(stats.speculative_count)   * page   // pre-read, easily freed

        // Matches Activity Monitor "Memory Used"
        let used      = (appMemory + wired + compressed) / gb
        // Everything that can be given to an app immediately
        let available = (cached + free + speculative) / gb

        return (used, total / gb, available, appMemory / gb, wired / gb, compressed / gb, cached / gb, free / gb)
    }

    // MARK: - CPU

    private func fetchCPU() -> (overall: Double, cores: [CoreUsage]) {
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0

        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                   &numCPUs, &cpuInfo, &numCPUInfo) == KERN_SUCCESS,
              let cpuInfo else { return (0, []) }

        var cores: [CoreUsage] = []
        var totalUsed: Double = 0
        var totalAll:  Double = 0

        for i in 0..<Int(numCPUs) {
            let base = Int(CPU_STATE_MAX) * i
            let user   = Double(cpuInfo[base + Int(CPU_STATE_USER)])
            let system = Double(cpuInfo[base + Int(CPU_STATE_SYSTEM)])
            let nice   = Double(cpuInfo[base + Int(CPU_STATE_NICE)])
            let idle   = Double(cpuInfo[base + Int(CPU_STATE_IDLE)])

            var coreUsed = user + system + nice
            var coreAll  = coreUsed + idle

            if let prev = prevCoreInfo {
                let pUser   = Double(prev[base + Int(CPU_STATE_USER)])
                let pSystem = Double(prev[base + Int(CPU_STATE_SYSTEM)])
                let pNice   = Double(prev[base + Int(CPU_STATE_NICE)])
                let pIdle   = Double(prev[base + Int(CPU_STATE_IDLE)])
                coreUsed = (user - pUser) + (system - pSystem) + (nice - pNice)
                coreAll  = coreUsed + (idle - pIdle)
            }

            let pct = coreAll > 0 ? (coreUsed / coreAll) * 100 : 0
            cores.append(CoreUsage(id: i, percent: max(0, min(100, pct))))
            totalUsed += coreUsed
            totalAll  += coreAll
        }

        if let prev = prevCoreInfo {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev),
                          vm_size_t(prevCoreCount) * vm_size_t(MemoryLayout<integer_t>.size) * vm_size_t(CPU_STATE_MAX))
        }
        prevCoreInfo  = cpuInfo
        prevCoreCount = numCPUs

        let overall = totalAll > 0 ? (totalUsed / totalAll) * 100 : 0
        return (max(0, min(100, overall)), cores)
    }

    // MARK: - Battery

    private func fetchBattery() -> (percent: Int, charging: Bool, connected: Bool,
                                     healthCondition: String, healthPercent: Int,
                                     cycles: Int, watts: Double, minutesRemaining: Int) {
        var percent       = 0
        var healthPercent = 100
        var charging      = false
        var connected     = false
        var minutesRemaining = -1

        let psInfo = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(psInfo).takeRetainedValue() as! [CFTypeRef]
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(psInfo, source)
                    .takeUnretainedValue() as? [String: Any] else { continue }
            percent          = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            healthPercent    = desc[kIOPSMaxCapacityKey]     as? Int ?? 100
            charging         = desc[kIOPSIsChargingKey]       as? Bool ?? false
            connected        = desc[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            minutesRemaining = desc[kIOPSTimeToEmptyKey]     as? Int ?? -1
        }

        var healthCondition = "Normal"
        var cycles = 0
        var watts  = 0.0

        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSmartBattery"))
        if service != IO_OBJECT_NULL {
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef,
                                                  kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {
                cycles = dict["CycleCount"] as? Int ?? 0

                if let condition = dict["BatteryHealthCondition"] as? String {
                    healthCondition = condition
                } else if dict["BatteryHealthServiceRecommended"] as? Bool == true {
                    healthCondition = "Service Recommended"
                }

                let voltage  = dict["Voltage"]  as? Int ?? 0
                let amperage = dict["Amperage"] as? Int ?? 0
                watts = Double(abs(amperage)) * Double(voltage) / 1_000_000.0
            }
            IOObjectRelease(service)
        }

        return (percent, charging, connected, healthCondition, healthPercent, cycles, watts, minutesRemaining)
    }

    // MARK: - Network

    private func fetchNetwork(seconds: Double) -> (totalUp: UInt64, totalDown: UInt64, interfaces: [NetworkInterface]) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return (0, 0, []) }
        defer { freeifaddrs(ifaddr) }

        var current = ifaddr
        var snapshot: [String: (up: UInt64, down: UInt64)] = [:]

        while let ifa = current {
            let name = String(cString: ifa.pointee.ifa_name)
            if ifa.pointee.ifa_addr.pointee.sa_family == UInt8(AF_LINK),
               name != "lo0",
               let dataPtr = ifa.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                snapshot[name] = (UInt64(dataPtr.pointee.ifi_obytes),
                                  UInt64(dataPtr.pointee.ifi_ibytes))
            }
            current = ifa.pointee.ifa_next
        }

        var interfaces: [NetworkInterface] = []
        var totalUp:   UInt64 = 0
        var totalDown: UInt64 = 0

        for (name, curr) in snapshot {
            let prev   = prevNetworkBytes[name] ?? curr
            let upPS   = Self.perSecond(curr.up,   since: prev.up,   seconds: seconds)
            let downPS = Self.perSecond(curr.down, since: prev.down, seconds: seconds)
            if upPS > 0 || downPS > 0 {
                interfaces.append(NetworkInterface(id: name,
                                                    uploadBytesPerSec: upPS,
                                                    downloadBytesPerSec: downPS))
            }
            totalUp   += upPS
            totalDown += downPS
        }

        prevNetworkBytes = snapshot
        return (totalUp, totalDown, interfaces.sorted { $0.id < $1.id })
    }

    // MARK: - Storage

    private func fetchStorage() -> [StorageVolume] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityForOpportunisticUsageKey,
        ]
        let vols = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: []) ?? []

        var result: [StorageVolume] = []
        let gb = 1_000_000_000.0

        for url in vols {
            guard url.path == "/" || url.path.hasPrefix("/Volumes/") else { continue }
            guard let vals = try? url.resourceValues(forKeys: keys) else { continue }

            let total         = Int64(vals.volumeTotalCapacity ?? 0)
            let important     = vals.volumeAvailableCapacityForImportantUsage ?? 0
            let opportunistic = vals.volumeAvailableCapacityForOpportunisticUsage ?? important
            guard total > 1_000_000_000 else { continue }

            let totalGB     = Double(total) / gb
            let freeGB      = Double(important) / gb
            let purgeableGB = Double(max(0, opportunistic - important)) / gb
            let usedGB      = max(0, totalGB - freeGB - purgeableGB)

            // Strip " HD" suffix — it's an SSD, not a hard disk
            var name = vals.volumeName ?? url.lastPathComponent
            if name.isEmpty { name = "Macintosh" }
            name = name.replacingOccurrences(of: " HD", with: "")

            result.append(StorageVolume(
                id:          url.path,
                name:        name,
                totalGB:     totalGB,
                usedGB:      usedGB,
                purgeableGB: purgeableGB,
                freeGB:      freeGB
            ))
        }

        var seen: Set<Int64> = []
        return result.filter { seen.insert(Int64($0.totalGB * 10)).inserted }
    }

    // MARK: - Fan

    private func fetchFan() -> (rpm: [Int], min: [Int], max: [Int]) {
        let count = smc.fanCount()
        guard count > 0 else { return ([], [], []) }
        var rpm: [Int] = []
        var minR: [Int] = []
        var maxR: [Int] = []
        for i in 0..<count {
            rpm.append(smc.fanRPM(index: i) ?? 0)
            minR.append(smc.fanMinRPM(index: i) ?? 0)
            maxR.append(smc.fanMaxRPM(index: i) ?? 0)
        }
        return (rpm, minR, maxR)
    }

    // MARK: - Temperature

    private func fetchTemperatures() -> [TemperatureSensor] {
        smc.allTemperatures()
    }

    // MARK: - Display

    private func fetchDisplayHz() -> Double {
        guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()) else { return 0 }
        return mode.refreshRate
    }

    // MARK: - GPU

    private func fetchGPU() -> (usage: Double, renderer: Double, tiler: Double, coreCount: Int) {
        for serviceName in ["AGXAccelerator", "IOAccelerator"] {
            if let r = gpuStats(service: serviceName) { return r }
        }
        return (0, 0, 0, 0)
    }

    private func gpuStats(service: String) -> (usage: Double, renderer: Double, tiler: Double, coreCount: Int)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching(service),
                                           &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        var totalUsage = 0.0; var totalRenderer = 0.0; var totalTiler = 0.0
        var count = 0;        var coreCount = 0

        var entry = IOIteratorNext(iterator)
        while entry != IO_OBJECT_NULL {
            defer { IOObjectRelease(entry) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &propsRef,
                                                  kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {

                if coreCount == 0, let cc = dict["GpuCoreCount"] as? Int { coreCount = cc }

                if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                    let util = (perf["Device Utilization %"] as? Double)
                            ?? Double(perf["Device Utilization %"] as? Int ?? -1)
                    if util >= 0 {
                        totalUsage    += util
                        totalRenderer += (perf["Renderer Utilization %"] as? Double)
                                      ?? Double(perf["Renderer Utilization %"] as? Int ?? 0)
                        totalTiler    += (perf["Tiler Utilization %"] as? Double)
                                      ?? Double(perf["Tiler Utilization %"] as? Int ?? 0)
                        count += 1
                    }
                }
            }
            entry = IOIteratorNext(iterator)
        }
        guard count > 0 else { return nil }
        return (totalUsage / Double(count), totalRenderer / Double(count),
                totalTiler / Double(count), coreCount)
    }

    // MARK: - Storage categories (background scan)

    private func scanStorageCategories() {
        // Applications: /Applications bundles + sandboxed app data in ~/Library.
        DispatchQueue.global(qos: .background).async { [weak self] in
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            var total = Self.duGB("/Applications")
            for sub in ["Applications", "Library/Containers", "Library/Application Support"] {
                let path = home + "/" + sub
                if FileManager.default.fileExists(atPath: path) { total += Self.duGB(path) }
            }
            DispatchQueue.main.async { self?.storageAppsGB = total }
        }

        // Your Files: personal dirs + ~/Library/Developer (Xcode, simulators, device support).
        DispatchQueue.global(qos: .background).async { [weak self] in
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let dirs = ["Documents", "Downloads", "Desktop", "Movies", "Music",
                        "Pictures", "Projects", "MyWork", "Work", "Code",
                        "repos", "src", "Sites", "Workspace", "Games",
                        "Books", "Podcasts", "Public",
                        "Library/Developer"]   // Xcode derived data, simulators, device support
            let total = dirs
                .map { home + "/" + $0 }
                .filter { FileManager.default.fileExists(atPath: $0) }
                .map { Self.duGB($0) }
                .reduce(0.0, +)
            DispatchQueue.main.async { self?.storageYourFilesGB = total }
        }
    }

    private static func duGB(_ path: String) -> Double {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-sxk", path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        guard (try? p.run()) != nil else { return 0 }
        p.waitUntilExit()
        let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let kb = UInt64(s.split(separator: "\t").first?.trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
        return Double(kb) * 1024.0 / 1_000_000_000.0
    }

    // MARK: - Disk I/O

    // Walk up the IOKit parent chain to find Protocol Characteristics → Physical Interconnect Location.
    // Returns true for internal (NVMe, SATA) and false for external (USB, Thunderbolt).
    private func isInternalDisk(_ entry: io_registry_entry_t) -> Bool {
        var entryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &entryID)
        if let cached = diskTypeCache[entryID] { return cached }

        var toRelease: [io_registry_entry_t] = []
        var current = entry
        var result  = true  // default: internal

        for _ in 0..<8 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == kIOReturnSuccess,
                  parent != IO_OBJECT_NULL else { break }
            toRelease.append(parent)
            current = parent

            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(current, &propsRef,
                                                  kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict    = propsRef?.takeRetainedValue() as? [String: Any],
               let chars   = dict["Protocol Characteristics"] as? [String: Any],
               let location = chars["Physical Interconnect Location"] as? String {
                result = (location == "Internal")
                break
            }
        }

        for obj in toRelease { IOObjectRelease(obj) }
        diskTypeCache[entryID] = result
        return result
    }

    private func fetchDiskIO(seconds: Double) -> (read: UInt64, write: UInt64,
                                    intRead: UInt64, intWrite: UInt64,
                                    extRead: UInt64, extWrite: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == kIOReturnSuccess else { return (0,0,0,0,0,0) }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0; var totalWrite: UInt64 = 0
        var intRead:   UInt64 = 0; var intWrite:   UInt64 = 0
        var extRead:   UInt64 = 0; var extWrite:   UInt64 = 0

        var entry = IOIteratorNext(iterator)
        while entry != IO_OBJECT_NULL {
            defer { IOObjectRelease(entry) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &propsRef,
                                                  kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict  = propsRef?.takeRetainedValue() as? [String: Any],
               let stats = dict["Statistics"] as? [String: Any] {
                let r = stats["Bytes (Read)"]  as? UInt64 ?? 0
                let w = stats["Bytes (Write)"] as? UInt64 ?? 0
                totalRead  += r; totalWrite += w
                if isInternalDisk(entry) { intRead += r; intWrite += w }
                else                     { extRead += r; extWrite += w }
            }
            entry = IOIteratorNext(iterator)
        }

        let readPS     = Self.perSecond(totalRead,  since: prevDiskRead,          seconds: seconds)
        let writePS    = Self.perSecond(totalWrite, since: prevDiskWrite,         seconds: seconds)
        let intReadPS  = Self.perSecond(intRead,    since: prevDiskInternalRead,  seconds: seconds)
        let intWritePS = Self.perSecond(intWrite,   since: prevDiskInternalWrite, seconds: seconds)
        let extReadPS  = Self.perSecond(extRead,    since: prevDiskExternalRead,  seconds: seconds)
        let extWritePS = Self.perSecond(extWrite,   since: prevDiskExternalWrite, seconds: seconds)

        prevDiskRead  = totalRead;  prevDiskWrite  = totalWrite
        prevDiskInternalRead  = intRead;  prevDiskInternalWrite  = intWrite
        prevDiskExternalRead  = extRead;  prevDiskExternalWrite  = extWrite

        return (readPS, writePS, intReadPS, intWritePS, extReadPS, extWritePS)
    }

    /// Bytes per second from two readings of an ever-growing byte counter.
    private static func perSecond(_ now: UInt64, since before: UInt64, seconds: Double) -> UInt64 {
        guard now > before, seconds > 0 else { return 0 }
        return UInt64(min(Double(now - before) / seconds, 1e15))   // cap guards against odd inputs
    }
}

// MARK: - Formatting

extension UInt64 {
    var formattedBytesPerSec: String {
        switch self {
        case 0..<1_024:          return "\(self) B/s"
        case 1_024..<1_048_576:  return String(format: "%.0f KB/s", Double(self) / 1_024)
        default:                  return String(format: "%.1f MB/s", Double(self) / 1_048_576)
        }
    }
}
