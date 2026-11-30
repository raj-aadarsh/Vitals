import Foundation
import AppKit
import Combine
import CoreMediaIO
import CoreAudio
import AudioToolbox
import CoreWLAN
import CoreLocation
import LocalAuthentication
import IOKit
import IOKit.hid
import IOKit.ps
import SystemConfiguration

// MARK: - Data Models

enum TouchIDStatus: Equatable {
    case unknown      // not checked yet
    case ready        // fingerprints added, sensor usable
    case notSetUp     // sensor present but no fingerprints added
    case locked       // too many failed tries; needs the password once
    case unavailable  // present but not usable right now (e.g. lid closed)
    case notPresent   // this Mac has no Touch ID
}

struct WiFiStatus: Equatable {
    let isOn: Bool
    let rssi: Int           // signal strength in dBm (e.g. -52); 0 = not connected
    let speedMbps: Double   // current link speed; 0 = not connected
}

/// One sensor on the Mac's sensor chip (accelerometer, gyroscope and friends).
struct ChipSensorStatus: Equatable {
    let id: String                     // the chip's own name, e.g. "accel"
    let isOn: Bool                     // switched on, or reported something in the last 10 s
    let readingsPerSecond: Int         // counted between refreshes (0 = not streaming, or under 5 a second)
    let readingsSinceWake: Int?        // the sensor's own counter
    let lastActiveSecondsAgo: Double?  // nil = not used since the Mac last woke
    let usedBy: [String]               // apps that have it open right now
}

/// One snapshot of every sensor. It's a plain value, so the background reader
/// can fill in a copy and hand the finished result back to the main thread.
struct SensorReadings: Equatable {

    // Camera + microphone: checked whenever the Vitals panel is open,
    // because the main list shows them.
    var privacyChecked = false
    var cameraCount = 0
    var camerasInUse: [String] = []   // names of cameras that are switched on
    var micInUse = false
    var micApps: [String] = []        // apps recording sound

    // Everything else: checked only while the Sensors page is open.
    var detailsChecked = false
    var micName: String? = nil
    var soundApps: [String] = []      // apps playing sound
    var locationOn: Bool? = nil
    var wifi: WiFiStatus? = nil       // nil = no Wi-Fi hardware
    var bluetoothOn: Bool? = nil      // nil = couldn't tell
    var outputName: String? = nil
    var outputVolume: Double? = nil   // 0...1; nil = device has a fixed volume
    var outputMuted = false
    var soundPlaying = false
    var touchID: TouchIDStatus = .unknown
    var lidClosed: Bool? = nil        // nil = no lid (desktop Mac)
    var lidAngle: Int? = nil          // degrees
    var lightLux: Double? = nil
    var lightKelvin: Double? = nil    // colour of the room light (what True Tone uses)
    var thermalState: ProcessInfo.ThermalState = .nominal
    var ssdCelsius: Double? = nil
    var powerChipCelsius: Double? = nil
    var systemWatts: Double? = nil    // whole Mac, right now
    var chargerConnected = false
    var chargerWatts: Int? = nil
    var chipSensors: [ChipSensorStatus] = []   // accelerometer, gyroscope and friends

    var cameraInUse: Bool { !camerasInUse.isEmpty }
    func chipSensor(_ id: String) -> ChipSensorStatus? { chipSensors.first { $0.id == id } }
}

// MARK: - SensorMonitor

/// Checks the Mac's sensors, but only while the Vitals panel is on screen.
///
/// Battery plan:
///   • Panel closed      → no timer at all; nothing is read.
///   • Main list open    → every 2 s, camera + microphone only (≈0.1 ms of work).
///   • Sensors page open → every 2 s, everything; Touch ID + Location every 10 s.
final class SensorMonitor: ObservableObject, PanelVisibilityAware {

    @Published private(set) var readings = SensorReadings()

    /// True while the Sensors page is on screen; switches on the full read.
    var showingDetails = false {
        didSet {
            guard showingDetails != oldValue else { return }
            if showingDetails { lastSlowRead = .distantPast }   // fresh Touch ID / Location on open
            refresh()
        }
    }

    private let reader = SensorReader()
    private let queue = DispatchQueue(label: "Vitals.SensorMonitor", qos: .utility)
    private var timer: Timer?   // only exists while the panel is open
    private var isReading = false
    private var readAgain = false
    private var lastSlowRead = Date.distantPast

    deinit {
        timer?.invalidate()
    }

    // MARK: Panel shown / hidden → start / stop

    /// Called when the Vitals panel is shown or hidden (see PanelVisibility.swift).
    func panelVisibilityChanged(_ isVisible: Bool) {
        if isVisible {
            guard timer == nil else { return }
            refresh()
            let newTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            newTimer.tolerance = 0.5   // lets macOS batch this wake-up with others
            RunLoop.main.add(newTimer, forMode: .common)
            timer = newTimer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: Reading

    private func refresh() {
        guard !isReading else { readAgain = true; return }
        isReading = true

        let full = showingDetails
        let includeSlow = full && Date().timeIntervalSince(lastSlowRead) >= 10
        if includeSlow { lastSlowRead = Date() }
        let snapshot = readings
        let reader = self.reader

        queue.async { [weak self] in
            var next = snapshot
            reader.readPrivacy(into: &next)
            if full { reader.readDetails(into: &next, includeSlow: includeSlow) }
            let result = next

            DispatchQueue.main.async {
                guard let self else { return }
                self.isReading = false
                if result != self.readings { self.readings = result }   // no redraw if nothing changed
                if self.readAgain {
                    self.readAgain = false
                    self.refresh()
                }
            }
        }
    }
}

// MARK: - SensorReader

/// Talks to the hardware. Only ever used on SensorMonitor's private serial
/// queue, so the handles it keeps are never touched by two threads at once.
/// Every call here only *reads* status; nothing is switched on, and none of
/// them trigger a macOS permission prompt.
final class SensorReader {

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let audioSystem = AudioObjectID(kAudioObjectSystemObject)
    private lazy var hidSensors = HIDSensors()
    private lazy var lidSensor = LidAngleSensor()
    private lazy var sensorChip = SensorChip()
    private lazy var smc = SMCHelper()
    private lazy var dynamicStore = SCDynamicStoreCreate(nil, "Vitals" as CFString, nil, nil)

    // MARK: Quick check: runs every tick while the panel is open

    func readPrivacy(into r: inout SensorReadings) {
        let cameras = cameraDevices()
        r.cameraCount = cameras.count
        r.camerasInUse = cameras.filter { cameraIsOn($0) }.map { cameraName($0) ?? "Camera" }

        // Cheap test first: is any device that has a microphone running at all?
        // Only then ask Core Audio which apps are actually recording.
        let runningMics = audioObjects(audioSystem, kAudioHardwarePropertyDevices)
            .filter { streams(of: $0).input && audioDeviceIsRunning($0) }
        if runningMics.isEmpty {
            r.micApps = []
            r.micInUse = false
        } else {
            r.micApps = audioApps().recording
            // A headset that is only *playing* sound also counts as running, so trust
            // the app list, unless a microphone-only device is running for someone.
            r.micInUse = !r.micApps.isEmpty || runningMics.contains { !streams(of: $0).output }
        }
        r.privacyChecked = true
    }

    // MARK: Full check: only while the Sensors page is open

    func readDetails(into r: inout SensorReadings, includeSlow: Bool) {
        r.micName = defaultAudioDevice(input: true).flatMap { audioString($0, kAudioObjectPropertyName) }

        let output = defaultAudioDevice(input: false)
        r.soundApps    = audioApps().playing
        r.outputName   = output.flatMap { audioString($0, kAudioObjectPropertyName) }
        r.outputVolume = output.flatMap { outputVolume($0) }
        r.outputMuted  = output.map { audioUInt32($0, kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput) == 1 } ?? false
        r.soundPlaying = !r.soundApps.isEmpty || (output.map { audioDeviceIsRunning($0) } ?? false)

        r.wifi = wifiStatus()
        r.bluetoothOn = bluetoothIsOn()

        r.lidClosed = lidIsClosed()
        r.lidAngle  = r.lidClosed == false ? lidSensor.angle() : nil
        let light = hidSensors.light()
        r.lightLux    = light?.lux
        r.lightKelvin = light?.kelvin
        r.thermalState = ProcessInfo.processInfo.thermalState

        r.systemWatts      = smc.floatValue("PSTR").flatMap { (0.01...500).contains($0) ? $0 : nil }  // "System Total" power
        let charger = chargerStatus()
        r.chargerConnected = charger.connected
        r.chargerWatts     = charger.watts

        r.chipSensors = sensorChip.statuses()

        // These rarely change, so SensorMonitor only asks for them every 10 s.
        if includeSlow {
            r.locationOn = CLLocationManager.locationServicesEnabled()
            r.touchID = touchIDStatus(lidClosed: r.lidClosed == true)
            // Each named heat sensor takes ~1 ms to read (the chip measures fresh),
            // and temperatures change slowly, so these ride along every 10 s too.
            r.ssdCelsius       = hidSensors.ssdTemperature()
            r.powerChipCelsius = hidSensors.powerChipTemperature()
        }
        r.detailsChecked = true
    }

    // MARK: Camera (CoreMediaIO)

    private func cmioAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private func cameraDevices() -> [CMIOObjectID] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var address = cmioAddress(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == 0 else { return [] }
        return ids
    }

    /// "Running somewhere" = some app on this Mac has this camera switched on.
    private func cameraIsOn(_ id: CMIOObjectID) -> Bool {
        var address = cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(id, &address, 0, nil,
                                               UInt32(MemoryLayout<UInt32>.size), &used, &running)
        return status == 0 && running != 0
    }

    private func cameraName(_ id: CMIOObjectID) -> String? {
        var address = cmioAddress(kCMIOObjectPropertyName)
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            CMIOObjectGetPropertyData(id, &address, 0, nil, size, &used, $0)
        }
        guard status == 0 else { return nil }
        return name.map { $0.takeRetainedValue() as String }
    }

    // MARK: Microphone + speakers (CoreAudio)

    private func audioAddress(_ selector: AudioObjectPropertySelector,
                              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                              _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
                              -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func audioUInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = audioAddress(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func audioOutputFloat(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                  element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Float32? {
        var address = audioAddress(selector, kAudioObjectPropertyScopeOutput, element)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func audioString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = audioAddress(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }

    private func audioObjects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                              scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = audioAddress(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    /// Which apps are recording (microphone) or playing (speakers) right now,
    /// from Core Audio's list of audio processes.
    private func audioApps() -> (recording: [String], playing: [String]) {
        var recording: [String] = []
        var playing: [String] = []
        for process in audioObjects(audioSystem, kAudioHardwarePropertyProcessObjectList) {
            let isRecording = (audioUInt32(process, kAudioProcessPropertyIsRunningInput) ?? 0) != 0
            let isPlaying   = (audioUInt32(process, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0
            guard isRecording || isPlaying else { continue }

            let pid = pid_t(bitPattern: audioUInt32(process, kAudioProcessPropertyPID) ?? 0)
            guard pid != ownPID else { continue }
            let name = appName(pid: pid, bundleID: audioString(process, kAudioProcessPropertyBundleID))
            if isRecording, !recording.contains(name) { recording.append(name) }
            if isPlaying, !playing.contains(name) { playing.append(name) }
        }
        return (recording, playing)
    }

    private func appName(pid: pid_t, bundleID: String?) -> String {
        if let name = NSRunningApplication(processIdentifier: pid)?.localizedName, !name.isEmpty { return name }
        if let last = bundleID?.split(separator: ".").last { return String(last) }
        return "Unknown app"
    }

    /// Whether a device has microphone (input) and/or speaker (output) channels.
    /// Cached, because a device's layout doesn't change while it's connected.
    private var deviceStreams: [AudioObjectID: (input: Bool, output: Bool)] = [:]

    private func streams(of device: AudioObjectID) -> (input: Bool, output: Bool) {
        if let known = deviceStreams[device] { return known }
        let layout = (input:  !audioObjects(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty,
                      output: !audioObjects(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty)
        deviceStreams[device] = layout
        return layout
    }

    private func audioDeviceIsRunning(_ device: AudioObjectID) -> Bool {
        (audioUInt32(device, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0
    }

    private func defaultAudioDevice(input: Bool) -> AudioObjectID? {
        let selector = input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        guard let id = audioUInt32(audioSystem, selector), id != 0 else { return nil }   // 0 = kAudioObjectUnknown
        return id
    }

    private func outputVolume(_ device: AudioObjectID) -> Double? {
        if let v = audioOutputFloat(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume) { return Double(v) }
        if let v = audioOutputFloat(device, kAudioDevicePropertyVolumeScalar) { return Double(v) }
        let channels: [AudioObjectPropertyElement] = [1, 2]
        let levels = channels.compactMap { audioOutputFloat(device, kAudioDevicePropertyVolumeScalar, element: $0) }
        return levels.isEmpty ? nil : Double(levels.reduce(0, +)) / Double(levels.count)
    }

    // MARK: Wi-Fi (CoreWLAN). The network name would need Location permission, so it's skipped.

    private func wifiStatus() -> WiFiStatus? {
        guard let wifi = CWWiFiClient.shared().interface() else { return nil }
        let isOn = wifi.powerOn()
        return WiFiStatus(isOn: isOn,
                          rssi: isOn ? wifi.rssiValue() : 0,
                          speedMbps: isOn ? wifi.transmitRate() : 0)
    }

    // MARK: Bluetooth. macOS publishes the radio's power state in the
    // System Configuration store, which needs no Bluetooth permission.

    private func bluetoothIsOn() -> Bool? {
        guard let store = dynamicStore,
              let info = SCDynamicStoreCopyValue(store, "com.apple.MobileBluetooth" as CFString) as? [String: Any]
        else { return nil }
        return info["Powered"] as? Bool
    }

    // MARK: Lid (open/closed from the power manager)

    private func lidIsClosed() -> Bool? {
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(rootDomain) }
        return IORegistryEntryCreateCFProperty(rootDomain, "AppleClamshellState" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }

    // MARK: Charger (public IOKit power-source API)

    private func chargerStatus() -> (connected: Bool, watts: Int?) {
        guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else {
            return (false, nil)
        }
        return (true, details[kIOPSPowerAdapterWattsKey] as? Int)
    }

    // MARK: Touch ID (only asks "could Touch ID be used?"; never shows a prompt)

    private func touchIDStatus(lidClosed: Bool) -> TouchIDStatus {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) { return .ready }
        switch error.flatMap({ LAError.Code(rawValue: $0.code) }) {
        case .biometryNotEnrolled?:  return .notSetUp
        case .biometryLockout?:      return .locked
        case .biometryNotAvailable?: return (context.biometryType == LABiometryType.none && !lidClosed) ? .notPresent : .unavailable
        default:                     return .unavailable
        }
    }
}

// MARK: - Lid angle sensor

/// The hinge sensor in newer MacBooks, read through the public IOKit HID API
/// (no permission needed). It's opened only for the instant we read it.
private final class LidAngleSensor {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var device: IOHIDDevice?

    init() {
        // Apple's sensor hub: HID "Sensor" page (0x20), "Orientation" usage (0x8A).
        let match: [String: Int] = [kIOHIDVendorIDKey: 0x05AC, kIOHIDProductIDKey: 0x8104,
                                    kIOHIDPrimaryUsagePageKey: 0x20, kIOHIDPrimaryUsageKey: 0x8A]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first
    }

    func angle() -> Int? {
        guard let device,
              IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        var report = [UInt8](repeating: 0, count: 8)
        var length = CFIndex(report.count)
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &report, &length) == kIOReturnSuccess,
              length >= 3 else { return nil }
        let degrees = Int(report[2]) << 8 | Int(report[1])
        return degrees <= 360 ? degrees : nil
    }
}

// MARK: - HID event-system sensors (light + named heat sensors)

/// Sensors macOS only exposes through its HID "event system": the light sensor
/// next to the camera (brightness + colour) and named heat sensors such as the
/// SSD and the power-management chips. There's no public API for these, so the
/// IOKit functions are looked up at runtime. If a future macOS removes them, the
/// readings are simply missing ("Unavailable"); nothing crashes.
private final class HIDSensors {
    private typealias CreateClient  = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching   = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServices  = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyProperty  = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent     = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloatValue = @convention(c) (AnyObject, Int32) -> Double

    private static let lightEvent: Int64 = 12         // kIOHIDEventTypeAmbientLightSensor
    private static let temperatureEvent: Int64 = 15   // kIOHIDEventTypeTemperature

    private var client: AnyObject?
    private var lightService: AnyObject?
    private var ssdServices: [AnyObject] = []
    private var powerChipServices: [AnyObject] = []
    private var copyEvent: CopyEvent?
    private var getFloatValue: GetFloatValue?

    init() {
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let createPtr   = dlsym(iokit, "IOHIDEventSystemClientCreate"),
              let matchPtr    = dlsym(iokit, "IOHIDEventSystemClientSetMatching"),
              let servicesPtr = dlsym(iokit, "IOHIDEventSystemClientCopyServices"),
              let propertyPtr = dlsym(iokit, "IOHIDServiceClientCopyProperty"),
              let eventPtr    = dlsym(iokit, "IOHIDServiceClientCopyEvent"),
              let floatPtr    = dlsym(iokit, "IOHIDEventGetFloatValue"),
              let client = unsafeBitCast(createPtr, to: CreateClient.self)(kCFAllocatorDefault)?.takeRetainedValue()
        else { return }

        let setMatching  = unsafeBitCast(matchPtr, to: SetMatching.self)
        let copyServices = unsafeBitCast(servicesPtr, to: CopyServices.self)
        let copyProperty = unsafeBitCast(propertyPtr, to: CopyProperty.self)

        // Apple vendor page 0xFF00: usage 4 = light sensor, usage 5 = heat sensors.
        func services(usage: Int) -> [AnyObject] {
            _ = setMatching(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": usage] as CFDictionary)
            return (copyServices(client)?.takeRetainedValue() as? [AnyObject]) ?? []
        }

        lightService = services(usage: 4).first

        // Most heat sensors are listed several times; one per name is enough.
        var seen = Set<String>()
        for service in services(usage: 5) {
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  seen.insert(name).inserted else { continue }
            if name.hasPrefix("NAND") { ssdServices.append(service) }                // SSD flash memory
            else if name.hasPrefix("PMU tdie") { powerChipServices.append(service) } // power-management chips
        }
        // The power chips have 14 sensors within ~2 °C of each other; 4 give the same picture.
        powerChipServices = Array(powerChipServices.prefix(4))

        self.client = client
        self.copyEvent = unsafeBitCast(eventPtr, to: CopyEvent.self)
        self.getFloatValue = unsafeBitCast(floatPtr, to: GetFloatValue.self)
    }

    /// Room brightness (lux) and light colour (Kelvin, the value True Tone uses).
    func light() -> (lux: Double, kelvin: Double?)? {
        guard let lightService, let getFloatValue,
              let event = copyEvent?(lightService, Self.lightEvent, 0, 0)?.takeRetainedValue() else { return nil }
        let lux = getFloatValue(event, Self.field(Self.lightEvent, 0))      // brightness
        let kelvin = getFloatValue(event, Self.field(Self.lightEvent, 10))  // colour temperature
        guard lux.isFinite, lux >= 0 else { return nil }
        return (lux, (1_000...20_000).contains(kelvin) ? kelvin : nil)
    }

    func ssdTemperature() -> Double? { hottest(ssdServices) }
    func powerChipTemperature() -> Double? { hottest(powerChipServices) }

    private func hottest(_ services: [AnyObject]) -> Double? {
        guard let copyEvent, let getFloatValue else { return nil }
        return services.compactMap { service -> Double? in
            guard let event = copyEvent(service, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
            let celsius = getFloatValue(event, Self.field(Self.temperatureEvent, 0))
            return (-40...150).contains(celsius) ? celsius : nil   // skips unused/invalid sensors
        }.max()
    }

    private static func field(_ eventType: Int64, _ index: Int32) -> Int32 { Int32(eventType << 16) | index }
}

// MARK: - Sensor chip (accelerometer, gyroscope and friends)

/// The Mac's always-on sensor chip hosts the accelerometer, gyroscope and a few
/// helper sensors. macOS keeps the motion ones switched off and away from normal
/// apps, but each sensor's driver publishes whether it's on, its own activity
/// counter, and which programs have it open. That's all we read: Vitals never
/// switches any of them on.
private final class SensorChip {
    private struct Sensor {
        let driver: io_service_t     // publishes on/off + activity
        let device: io_service_t?    // where apps' connections show up
    }

    /// The sensors we show, by the chip's own names.
    private static let tracked: Set<String> = ["accel", "gyro", "devmotion6", "cma"]
    private static let friendlyNames = ["locationd": "Location Services", "cameracaptured": "Camera service",
                                        "audioanalyticsd": "Audio service"]

    private var sensors: [String: Sensor] = [:]
    private var lastCount: [String: (events: Int, time: UInt64)] = [:]   // for readings a second
    private let timebase: mach_timebase_info_data_t
    private let ownPID = getpid()

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = info

        var devices: [String: io_service_t] = [:]
        for (name, device) in Self.services("AppleSPUHIDDevice") {
            if Self.tracked.contains(name), devices[name] == nil { devices[name] = device } else { IOObjectRelease(device) }
        }
        for (name, driver) in Self.services("AppleSPUHIDDriver") {
            guard Self.tracked.contains(name), sensors[name] == nil else { IOObjectRelease(driver); continue }
            sensors[name] = Sensor(driver: driver, device: devices.removeValue(forKey: name))
        }
        devices.values.forEach { IOObjectRelease($0) }   // devices without a driver we track
    }

    deinit {
        for sensor in sensors.values {
            IOObjectRelease(sensor.driver)
            if let device = sensor.device { IOObjectRelease(device) }
        }
    }

    func statuses() -> [ChipSensorStatus] {
        sensors.keys.sorted().compactMap { name in sensors[name].map { status(name, $0) } }   // fixed order
    }

    private func status(_ name: String, _ sensor: Sensor) -> ChipSensorStatus {
        let interval = (Self.property(sensor.driver, "ReportInterval") as? NSNumber)?.intValue ?? 0   // µs; 0 = not streaming
        let debug = Self.property(sensor.driver, "DebugState") as? [String: Any]
        let sinceWake = (debug?["_num_events_after_wake"] as? NSNumber)?.intValue
        let now = mach_absolute_time()

        var lastActive: Double? = nil
        if (sinceWake ?? 0) > 0, let stamp = (debug?["_last_event_timestamp"] as? NSNumber)?.uint64Value, now >= stamp {
            lastActive = seconds(now - stamp)
        }

        // Readings a second, counted from the sensor's own counter since the last refresh:
        // some sensors stream while their ReportInterval still says 0. Under 5 a second counts
        // as not streaming, so slow sensors show their total instead and the text doesn't flicker.
        var perSecond = interval > 0 ? 1_000_000 / interval : 0
        if let events = sinceWake {
            if let before = lastCount[name], events >= before.events, now > before.time {
                let gap = seconds(now - before.time)
                if gap >= 0.5 && gap <= 5 {
                    let measured = Int((Double(events - before.events) / gap).rounded())
                    perSecond = measured >= 5 ? measured : 0
                }
            }
            lastCount[name] = (events, now)
        }

        let isOn = interval > 0 || (lastActive ?? .infinity) < 10
        return ChipSensorStatus(id: name, isOn: isOn,
                                readingsPerSecond: perSecond,
                                readingsSinceWake: sinceWake,
                                lastActiveSecondsAgo: lastActive,
                                usedBy: isOn ? appsUsing(sensor.device ?? sensor.driver) : [])
    }

    private func seconds(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    /// macOS gives every program that opens a device a "user client" object under it,
    /// stamped "pid 123, Name". WindowServer (macOS's own link to every sensor) and
    /// Vitals itself are left out.
    private func appsUsing(_ entry: io_registry_entry_t) -> [String] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(entry, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var names: [String] = []
        var object = IOIteratorNext(iterator)
        while object != IO_OBJECT_NULL {
            if IOObjectConformsTo(object, "IOUserClient") != 0,
               let creator = Self.property(object, "IOUserClientCreator") as? String {
                let parts = creator.split(separator: ",", maxSplits: 1)            // ["pid 123", " Name"]
                let pid = parts.first.flatMap { Int32($0.dropFirst(4)) }
                let program = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                let name = Self.friendlyNames[program] ?? program
                if !program.isEmpty, program != "WindowServer", pid != ownPID, !names.contains(name) {
                    names.append(name)
                }
            }
            IOObjectRelease(object)
            object = IOIteratorNext(iterator)
        }
        return names
    }

    /// (Product name, retained service) for every instance of an IOKit class.
    private static func services(_ className: String) -> [(String, io_service_t)] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className),
                                           &iterator) == kIOReturnSuccess else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [(String, io_service_t)] = []
        var service = IOIteratorNext(iterator)
        while service != IO_OBJECT_NULL {
            if let name = property(service, "Product") as? String { found.append((name, service)) }
            else { IOObjectRelease(service) }
            service = IOIteratorNext(iterator)
        }
        return found
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
