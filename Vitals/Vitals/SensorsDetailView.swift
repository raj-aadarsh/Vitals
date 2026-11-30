import SwiftUI

struct SensorsDetailView: View {
    @ObservedObject var sensors: SensorMonitor
    @ObservedObject var monitor: SystemMonitor   // temperatures are already measured there

    /// The list's visible height, and a name for its coordinate space. Motion rows use
    /// both to decide whether their hover bubble fits below them or goes above.
    static let listHeight: CGFloat = 460
    static let listSpace = "sensorList"

    var body: some View {
        let r = sensors.readings

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Live while this panel is open · hover a motion sensor to learn more")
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

                    chipSection("Motion", Self.motionSensors, r)

                    Divider()
                    SensorSectionTitle("Hardware")
                    speakersRow(r)
                    touchIDRow(r)
                    if r.lidClosed != nil { lidRow(r) }
                    lightRow(r)

                    Divider()
                    SensorSectionTitle("Power & heat")
                    powerRow(r)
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
        .coordinateSpace(.named(Self.listSpace))
        .frame(height: Self.listHeight)
        .onAppear    { sensors.showingDetails = true }
        .onDisappear { sensors.showingDetails = false }
    }

    // MARK: Privacy

    private func cameraRow(_ r: SensorReadings) -> SensorRow {
        SensorRow(icon: "camera", name: "Camera",
                  isOn: r.cameraInUse,
                  status: r.cameraInUse ? "In use" : "Off",
                  detail: r.cameraInUse ? r.camerasInUse.joined(separator: ", ")
                        : r.cameraCount == 0 ? "No camera found" : "No app is using it")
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
                         tint: .orange)
    }

    private func locationRow(_ r: SensorReadings) -> SensorRow {
        SensorRow(icon: "location", name: "Location Services",
                  isOn: r.locationOn == true,
                  status: r.locationOn.map { $0 ? "On" : "Off" } ?? "--",
                  detail: r.locationOn == false ? "No app can see where you are"
                                                : "Apps you've allowed can see where you are")
    }

    // MARK: Wireless

    private func wifiRow(_ r: SensorReadings) -> SensorRow {
        guard let wifi = r.wifi else {
            return SensorRow(icon: "wifi.slash", name: "Wi-Fi", isOn: false, status: "Not found",
                             detail: "This Mac has no Wi-Fi")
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
                         levelTint: signal > 0.6 ? .green : signal > 0.35 ? .orange : .red)
    }

    private func bluetoothRow(_ r: SensorReadings) -> SensorRow {
        let detail = r.bluetoothOn == true  ? "Ready for headphones, mice and keyboards"
                   : r.bluetoothOn == false ? "Bluetooth is turned off"
                   : "Couldn't read the Bluetooth state"
        return SensorRow(icon: "antenna.radiowaves.left.and.right", name: "Bluetooth",
                         isOn: r.bluetoothOn == true,
                         status: r.bluetoothOn.map { $0 ? "On" : "Off" } ?? "Unknown",
                         detail: detail)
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
                         levelLabel: r.outputVolume.map { "Volume \(Int(($0 * 100).rounded()))%" })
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
                         detail: detail)
    }

    private func lidRow(_ r: SensorReadings) -> SensorRow {
        let closed = r.lidClosed == true
        return SensorRow(icon: "laptopcomputer", name: "Lid",
                         isOn: !closed,
                         status: closed ? "Closed" : "Open",
                         detail: closed ? "Screen is closed" : r.lidAngle.map { "Opened to \($0)°" } ?? "Screen is open")
    }

    private func lightRow(_ r: SensorReadings) -> SensorRow {
        guard let lux = r.lightLux else {
            return SensorRow(icon: "sun.max", name: "Light sensor", isOn: false, status: "Unavailable",
                             detail: "Couldn't read the light sensor")
        }
        // Log scale, so a dim room still shows a bar: 1 lux = empty, 10,000 lux = full.
        let level = min(log10(max(lux, 1)) / 4, 1)
        var detail = "\(Int(lux.rounded())) lux"
        if let kelvin = r.lightKelvin {
            detail += " · \(Self.lightColourWord(kelvin)) colour (\(Int((kelvin / 100).rounded()) * 100) K)"
        }
        return SensorRow(icon: "sun.max", name: "Light sensor",
                         isOn: true,
                         status: Self.lightWord(lux),
                         detail: detail,
                         level: level,
                         levelTint: .yellow)
    }

    // MARK: Motion (sensor chip)

    private struct ChipSensorInfo {
        let id: String       // the chip's own name
        let icon: String
        let name: String
        let about: String    // shown in the hover bubble, in everyday words
    }

    private struct ChipRowData: Identifiable {
        let info: ChipSensorInfo
        let status: ChipSensorStatus
        var id: String { info.id }
    }

    private static let motionSensors = [
        ChipSensorInfo(id: "accel", icon: "move.3d", name: "Accelerometer",
                       about: "Feels your Mac moving, tilting or getting bumped."),
        ChipSensorInfo(id: "gyro", icon: "gyroscope", name: "Gyroscope",
                       about: "Feels your Mac turning or twisting."),
        ChipSensorInfo(id: "devmotion6", icon: "rotate.3d", name: "Combined motion",
                       about: "The accelerometer and gyroscope working together to track how your Mac moves."),
        ChipSensorInfo(id: "cma", icon: "figure.walk", name: "Motion activity",
                       about: "Tells whether your Mac is sitting still or being moved."),
    ]

    /// A titled group of sensor-chip rows; sensors this Mac doesn't have are skipped.
    @ViewBuilder
    private func chipSection(_ title: String, _ infos: [ChipSensorInfo], _ r: SensorReadings) -> some View {
        let rows = infos.compactMap { info in r.chipSensor(info.id).map { ChipRowData(info: info, status: $0) } }
        if !rows.isEmpty {
            Divider()
            SensorSectionTitle(title)
            ForEach(rows) { chipRow($0.info, $0.status) }
        }
    }

    private func chipRow(_ info: ChipSensorInfo, _ s: ChipSensorStatus) -> some View {
        let sinceWake = s.readingsSinceWake.map { "\(Self.compact($0)) readings since wake" }
        var detail: String
        if s.isOn {
            detail = s.readingsPerSecond > 0 ? "Active now · \(s.readingsPerSecond) readings a second"
                                             : "Active now" + (sinceWake.map { " · \($0)" } ?? "")
            if !s.usedBy.isEmpty { detail += "\nUsed by \(s.usedBy.joined(separator: ", "))" }
        } else if let ago = s.lastActiveSecondsAgo {
            detail = "Last active \(Self.agoText(ago))" + (sinceWake.map { " · \($0)" } ?? "")
        } else {
            detail = "Not used since your Mac last woke up"
        }
        return SensorRow(icon: info.icon, name: info.name,
                         isOn: s.isOn,
                         status: s.isOn ? "On" : "Off",
                         detail: detail)
            .modifier(HoverExplanation(text: info.about))
    }

    // MARK: Power & heat

    private func powerRow(_ r: SensorReadings) -> SensorRow {
        let charger = !r.chargerConnected ? "On battery"
                    : r.chargerWatts.map { "\($0) W charger connected" } ?? "Charger connected"
        guard let watts = r.systemWatts else {
            return SensorRow(icon: "bolt", name: "Power use", isOn: false, status: "--",
                             detail: charger)
        }
        return SensorRow(icon: "bolt", name: "Power use",
                         isOn: true,
                         status: String(format: "%.1f W", watts),
                         detail: "Electricity your whole Mac is using now\n\(charger)",
                         tint: watts < 15 ? .green : watts < 40 ? .orange : .red)
    }

    private func temperatureRow(_ r: SensorReadings) -> SensorRow {
        let (word, color): (String, Color) = switch r.thermalState {
        case .nominal:    ("Normal", .green)
        case .fair:       ("Warm", .orange)
        case .serious:    ("Hot", .red)
        case .critical:   ("Too hot", .red)
        @unknown default: ("--", .secondary)
        }
        let chips = monitor.temperatures.map { "\($0.label) \(Int($0.celsius.rounded()))°C" }
        var more: [String] = []
        if let ssd = r.ssdCelsius { more.append("SSD \(Int(ssd.rounded()))°C") }
        if let power = r.powerChipCelsius { more.append("Power chips \(Int(power.rounded()))°C") }
        let lines = [chips, more].filter { !$0.isEmpty }.map { $0.joined(separator: " · ") }
        return SensorRow(icon: "thermometer.medium", name: "Temperature",
                         isOn: true,
                         status: word,
                         detail: lines.isEmpty ? "No readings yet" : lines.joined(separator: "\n"),
                         tint: color)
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

    private static func lightColourWord(_ kelvin: Double) -> String {
        switch kelvin {
        case ..<3_500: return "warm"
        case ..<5_000: return "neutral"
        case ..<6_500: return "daylight"
        default:       return "cool"
        }
    }

    private static func agoText(_ seconds: Double) -> String {
        switch seconds {
        case ..<10:     return "just now"
        case ..<60:     return "\(Int(seconds)) s ago"
        case ..<3_600:  return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3_600)) h ago"
        default:        return "\(Int(seconds / 86_400)) days ago"
        }
    }

    /// 88795 → "88.8K"
    private static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000:     return "\(n)"
        case ..<1_000_000: return String(format: "%.1fK", Double(n) / 1_000)
        default:           return String(format: "%.1fM", Double(n) / 1_000_000)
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
    }
}

// MARK: - Hover bubble

/// A small explanation that appears when you rest the mouse on a row. macOS's own
/// tooltips don't show up in menu bar panels, so Vitals draws this bubble itself.
struct HoverExplanation: ViewModifier {
    let text: String
    @State private var hovering = false
    @State private var showing = false

    init(text: String) { self.text = text }

    #if DEBUG
    /// For previews: start as if the mouse were already resting on the row.
    init(text: String, showing: Bool) {
        self.text = text
        _hovering = State(initialValue: showing)
        _showing = State(initialValue: showing)
    }
    #endif

    func body(content: Content) -> some View {
        content
            .onHover { hovering = $0 }
            .task(id: hovering) {
                guard hovering else { showing = false; return }
                try? await Task.sleep(for: .milliseconds(400))   // like a tooltip: after a short rest
                if !Task.isCancelled { showing = true }
            }
            .overlay {
                if showing {
                    GeometryReader { geo in
                        // Just below the row, or just above it when the row is near the bottom of the list.
                        let above = geo.frame(in: .named(SensorsDetailView.listSpace)).maxY
                                    > SensorsDetailView.listHeight - 80
                        bubble
                            .frame(width: geo.size.width)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: above ? .bottom : .top)
                            .offset(y: above ? -(geo.size.height + 4) : geo.size.height + 4)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: showing)
            .zIndex(showing ? 1 : 0)   // draw on top of the rows around it
            .accessibilityHint(Text(text))
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
            Text("Vitals only watches it; it never switches it on.")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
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
