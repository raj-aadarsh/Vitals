import SwiftUI

struct ContentView: View {
    @StateObject private var monitor = SystemMonitor()
    @StateObject private var sensors = SensorMonitor()
    @State private var detail: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Same header height on every page, so nothing jumps when you go in and out.
            header
                .frame(height: 24)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

            Divider()

            if let d = detail {
                switch d {
                case "RAM":        RAMDetailView(monitor: monitor)
                case "CPU":        CPUDetailView(monitor: monitor)
                case "Fan & Temp": FanTempDetailView(monitor: monitor)
                case "Network":    NetworkDetailView(monitor: monitor)
                case "Battery":    BatteryDetailView(monitor: monitor)
                case "Storage":    StorageDetailView(monitor: monitor)
                case "GPU":        GPUDetailView(monitor: monitor)
                case "Disk":       DiskDetailView(monitor: monitor)
                case "Sensors":    SensorsDetailView(sensors: sensors, monitor: monitor)
                default:           EmptyView()
                }
            } else {
                mainList
            }
        }
        .frame(width: 280)
        .onAppear { detail = nil }
        .reportsPanelVisibility(to: [monitor, sensors])
    }

    // MARK: - Header

    @ViewBuilder private var header: some View {
        if let d = detail {
            // Inside a page: round back button + page name
            HStack(spacing: 8) {
                BackButton { detail = nil }
                Text(d).font(.headline)
                Spacer()
            }
        } else {
            // Main list: app icon + name, chip on the right
            HStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .frame(width: 24)
                Text("Vitals").font(.headline)
                Spacer()
                Text(monitor.chipName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Main list

    private var mainList: some View {
        VStack(alignment: .leading, spacing: 2) {
            MetricRow(icon: "memorychip", label: "RAM",
                      value: String(format: "%.1f / %.0f GB", monitor.ramUsedGB, monitor.ramTotalGB))
            .onTapGesture { detail = "RAM" }

            MetricRow(icon: "cpu", label: "CPU",
                      value: String(format: "%.1f%%", monitor.cpuUsagePercent))
            .onTapGesture { detail = "CPU" }

            MetricRow(icon: "fanblades", label: "Fan",
                      value: monitor.fanRPM.isEmpty ? "--" : monitor.fanRPM.map { "\($0) RPM" }.joined(separator: "  "))
            .onTapGesture { detail = "Fan & Temp" }

            MetricRow(icon: "network", label: "Network",
                      value: "↑\(monitor.networkUpBytesPerSec.formattedBytesPerSec)  ↓\(monitor.networkDownBytesPerSec.formattedBytesPerSec)")
            .onTapGesture { detail = "Network" }

            MetricRow(icon: monitor.isCharging ? "battery.100.bolt" : "battery.75",
                      label: "Battery",
                      value: "\(monitor.batteryPercent)%\(monitor.isCharging ? " ⚡" : "")")
            .onTapGesture { detail = "Battery" }

            MetricRow(icon: "internaldrive", label: "Storage",
                      value: monitor.volumes.first.map { String(format: "%.0f / %.0f GB", $0.usedGB, $0.totalGB) } ?? "--")
            .onTapGesture { detail = "Storage" }

            MetricRow(icon: "square.grid.2x2", label: "GPU",
                      value: String(format: "%.1f%%", monitor.gpuUsagePercent))
            .onTapGesture { detail = "GPU" }

            MetricRow(icon: "arrow.up.arrow.down.circle", label: "Disk",
                      value: "R \(monitor.diskReadBytesPerSec.formattedBytesPerSec)  W \(monitor.diskWriteBytesPerSec.formattedBytesPerSec)")
            .onTapGesture { detail = "Disk" }

            MetricRow(icon: "sensor", label: "Sensors",
                      value: sensors.readings.summaryText,
                      valueColor: sensors.readings.summaryColor)
            .onTapGesture { detail = "Sensors" }

            if monitor.displayRefreshRate > 0 {
                MetricRow(icon: "display", label: "Refresh",
                          value: String(format: "%.0f Hz", monitor.displayRefreshRate),
                          tappable: false)
            }

            Divider()
                .padding(.horizontal, 8)
                .padding(.vertical, 6)

            QuitRow()
        }
        .padding(8)
    }
}

// MARK: - Building blocks

struct MetricRow: View {
    let icon: String
    let label: String
    let value: String
    var tappable: Bool = true
    var valueColor: Color? = nil   // nil = normal colour (all rows except Sensors)

    var body: some View {
        HStack(spacing: 8) {
            IconTile(systemName: icon)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()   // every digit is the same width, so numbers don't jiggle
                .foregroundStyle(valueColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(HierarchicalShapeStyle.primary))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .opacity(tappable ? 1 : 0)   // invisible on Refresh, but keeps all values lined up
        }
        .font(.subheadline)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .hoverHighlight(enabled: tappable)
    }
}

/// Small soft-grey rounded square behind each row's icon.
struct IconTile: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .frame(width: 13, height: 13)
            .foregroundStyle(.primary)
            .frame(width: 22, height: 22)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Round "‹" button at the top of every page. It uses the normal text colour on a
/// soft grey circle, so it stays readable over any wallpaper. Esc also goes back.
struct BackButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.primary)
                .offset(x: -0.5)   // optically centred in the circle
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(hovering ? 0.16 : 0.09), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .keyboardShortcut(.cancelAction)
        .help("Back (Esc)")
    }
}

/// "Quit Vitals" row at the bottom of the main list (⌘Q works too).
struct QuitRow: View {
    var body: some View {
        Button { NSApplication.shared.terminate(nil) } label: {
            HStack(spacing: 8) {
                Image(systemName: "power")
                    .frame(width: 22)
                Text("Quit Vitals")
                Spacer()
                Text("⌘Q").foregroundStyle(.tertiary)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .hoverHighlight()
        }
        .buttonStyle(.plain)
        .keyboardShortcut("q", modifiers: .command)
    }
}

/// Soft rounded highlight under the mouse pointer, like macOS menu items.
private struct HoverHighlight: ViewModifier {
    let enabled: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(enabled && hovering ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension View {
    func hoverHighlight(enabled: Bool = true) -> some View {
        modifier(HoverHighlight(enabled: enabled))
    }
}
