import SwiftUI

struct SensorsDetailView: View {
    @ObservedObject var sensors: SensorMonitor
    @ObservedObject var monitor: SystemMonitor   // temperatures are already measured there

    var body: some View {
        let r = sensors.readings

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Live while this panel is open · hover a sensor to learn more")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                if r.detailsChecked {
                    SensorSectionTitle("Privacy")
                    cameraRow(r)
                    microphoneRow(r)
                    locationRow(r)

                    Divider()
                    SensorSectionTitle("Wireless")
                    wifiRow(r)
                    bluetoothRow(r)

                    Divider()
                    SensorSectionTitle("Hardware")
                    speakersRow(r)
                    touchIDRow(r)
                    if r.lidClosed != nil { lidRow(r) }
                    lightRow(r)
                    temperatureRow(r)
                } else {
                    HStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Checking sensors…").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 20)
                }
            }
            .padding()
        }
        .frame(height: 420)
        .onAppear    { sensors.showingDetails = true }
        .onDisappear { sensors.showingDetails = false }
    }

    // MARK: Privacy

    private func cameraRow(_ r: SensorReadings) -> SensorRow {
        SensorRow(icon: "camera", name: "Camera",
                  isOn: r.cameraInUse,
                  status: r.cameraInUse ? "In use" : "Off",
                  detail: r.cameraInUse ? r.camerasInUse.joined(separator: ", ")
                        : r.cameraCount == 0 ? "No camera found" : "No app is using it",
                  help: "Turns on when any app uses a camera. It's the same as the green dot in your menu bar.")
    }

    private func microphoneRow(_ r: SensorReadings) -> SensorRow {
        let detail: String
        if !r.micInUse            { detail = "No app is listening" }
        else if r.micApps.isEmpty { detail = "In use: \(r.micName ?? "microphone")" }
        else                      { detail = "Used by \(r.micApps.joined(separator: ", "))" }

        return SensorRow(icon: "mic", name: "Microphone",
                         isOn: r.micInUse,
                         status: r.micInUse ? "In use" : "Off",
                         detail: detail,
                         tint: .orange,
                         help: "Turns on when any app records sound. It's the same as the orange dot in your menu bar.")
    }

    private func locationRow(_ r: SensorReadings) -> SensorRow {
        SensorRow(icon: "location", name: "Location Services",
                  isOn: r.locationOn == true,
                  status: r.locationOn.map { $0 ? "On" : "Off" } ?? "--",
                  detail: r.locationOn == false ? "No app can see where you are"
                                                : "Apps you've allowed can see where you are",
                  help: "The main switch in System Settings › Privacy & Security › Location Services.")
    }

    // MARK: Wireless

    private func wifiRow(_ r: SensorReadings) -> SensorRow {
        guard let wifi = r.wifi else {
            return SensorRow(icon: "wifi.slash", name: "Wi-Fi", isOn: false, status: "Not found",
                             detail: "This Mac has no Wi-Fi", help: "No Wi-Fi hardware was found.")
        }
        let connected = wifi.isOn && wifi.rssi != 0
        let signal = Self.signalPercent(wifi.rssi)
        let detail = !wifi.isOn ? "Wi-Fi is turned off"
                   : connected  ? "\(Self.signalWord(wifi.rssi)) signal · \(Int(wifi.speedMbps)) Mbps"
                   : "On, but not connected to a network"

        return SensorRow(icon: wifi.isOn ? "wifi" : "wifi.slash", name: "Wi-Fi",
                         isOn: wifi.isOn,
                         status: wifi.isOn ? "On" : "Off",
                         detail: detail,
                         level: connected ? signal : nil,
                         levelLabel: "\(Int((signal * 100).rounded()))%",
                         levelTint: signal > 0.6 ? .green : signal > 0.35 ? .orange : .red,
                         help: "How strong your Wi-Fi signal is, and how fast the link to your router is.")
    }

    private func bluetoothRow(_ r: SensorReadings) -> SensorRow {
        let detail = r.bluetoothOn == true  ? "Ready for headphones, mice and keyboards"
                   : r.bluetoothOn == false ? "Bluetooth is turned off"
                   : "Couldn't read the Bluetooth state"
        return SensorRow(icon: "antenna.radiowaves.left.and.right", name: "Bluetooth",
                         isOn: r.bluetoothOn == true,
                         status: r.bluetoothOn.map { $0 ? "On" : "Off" } ?? "Unknown",
                         detail: detail,
                         help: "Whether the Bluetooth radio is switched on.")
    }

    // MARK: Hardware

    private func speakersRow(_ r: SensorReadings) -> SensorRow {
        var detail = r.outputName ?? "No sound output"
        if !r.soundApps.isEmpty { detail += "\nSound from \(r.soundApps.joined(separator: ", "))" }

        return SensorRow(icon: r.outputMuted ? "speaker.slash" : "speaker.wave.2", name: "Speakers",
                         isOn: r.soundPlaying && !r.outputMuted,
                         status: r.outputMuted ? "Muted" : r.soundPlaying ? "Playing" : "Silent",
                         detail: detail,
                         level: r.outputVolume,
                         levelLabel: r.outputVolume.map { "Volume \(Int(($0 * 100).rounded()))%" },
                         help: "Where your sound goes, its volume, and which apps are playing sound right now.")
    }

    private func touchIDRow(_ r: SensorReadings) -> SensorRow {
        let (status, detail): (String, String) = switch r.touchID {
        case .ready:       ("Ready", "You can unlock with your fingerprint")
        case .notSetUp:    ("Not set up", "No fingerprints added yet")
        case .locked:      ("Locked", "Too many tries. Type your password once")
        case .unavailable: ("Unavailable", r.lidClosed == true ? "Lid is closed" : "Can't be used right now")
        case .notPresent:  ("Not found", "This Mac has no Touch ID")
        case .unknown:     ("--", "Checking…")
        }
        return SensorRow(icon: "touchid", name: "Touch ID",
                         isOn: r.touchID == .ready,
                         status: status,
                         detail: detail,
                         help: "The fingerprint reader in the top-right key of your keyboard.")
    }

    private func lidRow(_ r: SensorReadings) -> SensorRow {
        let closed = r.lidClosed == true
        return SensorRow(icon: "laptopcomputer", name: "Lid",
                         isOn: !closed,
                         status: closed ? "Closed" : "Open",
                         detail: closed ? "Screen is closed" : r.lidAngle.map { "Opened to \($0)°" } ?? "Screen is open",
                         help: "A sensor in the hinge knows whether the lid is open, and at what angle.")
    }

    private func lightRow(_ r: SensorReadings) -> SensorRow {
        guard let lux = r.lightLux else {
            return SensorRow(icon: "sun.max", name: "Light sensor", isOn: false, status: "Unavailable",
                             detail: "Couldn't read the light sensor",
                             help: "Measures how bright your room is.")
        }
        // Log scale, so a dim room still shows a bar: 1 lux = empty, 10,000 lux = full.
        let level = min(log10(max(lux, 1)) / 4, 1)
        return SensorRow(icon: "sun.max", name: "Light sensor",
                         isOn: true,
                         status: Self.lightWord(lux),
                         detail: "\(Int(lux.rounded())) lux · used for auto-brightness",
                         level: level,
                         levelTint: .yellow,
                         help: "Sits next to the camera and measures how bright your room is (in lux). macOS uses it to adjust screen and keyboard brightness. Cover it with a finger to watch it change.")
    }

    private func temperatureRow(_ r: SensorReadings) -> SensorRow {
        let (word, color): (String, Color) = switch r.thermalState {
        case .nominal:    ("Normal", .green)
        case .fair:       ("Warm", .orange)
        case .serious:    ("Hot", .red)
        case .critical:   ("Too hot", .red)
        @unknown default: ("--", .secondary)
        }
        let temps = monitor.temperatures
        return SensorRow(icon: "thermometer.medium", name: "Temperature",
                         isOn: true,
                         status: word,
                         detail: temps.isEmpty ? "No readings yet"
                               : temps.map { "\($0.label) \(Int($0.celsius.rounded()))°C" }.joined(separator: " · "),
                         tint: color,
                         help: "Your Mac has dozens of heat sensors; these are the averages. The word is macOS's own verdict: Normal, Warm, Hot or Too hot.")
    }

    // MARK: Plain-English helpers

    /// -100 dBm (unusable) = 0 %, -50 dBm or stronger = 100 %.
    private static func signalPercent(_ rssi: Int) -> Double {
        min(max(Double(rssi + 100) / 50, 0), 1)
    }

    private static func signalWord(_ rssi: Int) -> String {
        if rssi >= -55 { return "Excellent" }
        if rssi >= -67 { return "Good" }
        if rssi >= -75 { return "Fair" }
        return "Weak"
    }

    private static func lightWord(_ lux: Double) -> String {
        switch lux {
        case ..<10:     return "Dark"
        case ..<100:    return "Dim"
        case ..<1_000:  return "Indoor light"
        case ..<10_000: return "Bright"
        default:        return "Sunlight"
        }
    }
}

// MARK: - Row

/// One line on the Sensors page: icon, name, on/off dot with a status word, a
/// plain-English explanation, and (when the sensor has one) a bar for "how much".
struct SensorRow: View {
    let icon: String
    let name: String
    let isOn: Bool
    let status: String
    let detail: String
    var tint: Color = .green           // dot + status colour when on
    var level: Double? = nil           // 0...1 → draws a bar
    var levelLabel: String? = nil
    var levelTint: Color = .blue
    let help: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name)
                    Spacer(minLength: 4)
                    Circle()
                        .fill(isOn ? tint : Color.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                    Text(status)
                        .fontWeight(.medium)
                        .foregroundStyle(isOn ? tint : Color.secondary)
                        .lineLimit(1)
                }
                .font(.subheadline)

                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let level {
                    HStack(spacing: 6) {
                        ProgressView(value: min(max(level, 0), 1))
                            .tint(levelTint)
                        if let levelLabel {
                            Text(levelLabel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .help(help)
    }
}

private struct SensorSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - Main-list summary

extension SensorReadings {
    /// Short text for the "Sensors" row on the main Vitals list.
    var summaryText: String {
        guard privacyChecked else { return "--" }
        switch (cameraInUse, micInUse) {
        case (true, true):   return "Camera & Mic on"
        case (true, false):  return "Camera on"
        case (false, true):  return "Mic on"
        case (false, false): return "Camera & Mic off"
        }
    }

    /// Same colours macOS uses in the menu bar: green = camera, orange = microphone.
    /// nil = nothing on, so the row keeps its normal colour.
    var summaryColor: Color? {
        if cameraInUse { return .green }
        if micInUse { return .orange }
        return nil
    }
}
