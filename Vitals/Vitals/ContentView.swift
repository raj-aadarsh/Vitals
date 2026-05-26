import SwiftUI

struct ContentView: View {
    @StateObject private var monitor = SystemMonitor()
    @State private var detail: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            if let d = detail {
                // Back header
                HStack {
                    Button { detail = nil } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").fontWeight(.semibold)
                            Text("Vitals")
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .overlay {
                    Text(d).font(.subheadline).fontWeight(.semibold)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()

                switch d {
                case "RAM":        RAMDetailView(monitor: monitor)
                case "CPU":        CPUDetailView(monitor: monitor)
                case "Fan & Temp": FanTempDetailView(monitor: monitor)
                case "Network":    NetworkDetailView(monitor: monitor)
                case "Battery":    BatteryDetailView(monitor: monitor)
                case "Storage":    StorageDetailView(monitor: monitor)
                case "GPU":        GPUDetailView(monitor: monitor)
                case "Disk":       DiskDetailView(monitor: monitor)
                default:           EmptyView()
                }

            } else {
                // Main panel
                VStack(alignment: .leading, spacing: 12) {
                    Text("Vitals").font(.headline)

                    Divider()

                    MetricRow(icon: "memorychip", label: "RAM",
                              value: String(format: "%.1f / %.0f GB", monitor.ramUsedGB, monitor.ramTotalGB))
                    .onTapGesture { detail = "RAM" }

                    MetricRow(icon: "cpu", label: "CPU",
                              value: String(format: "%.1f%%", monitor.cpuUsagePercent))
                    .onTapGesture { detail = "CPU" }

                    MetricRow(icon: "fanblades", label: "Fan",
                              value: monitor.fanRPM.isEmpty ? "--" : monitor.fanRPM.map { "\($0) RPM" }.joined(separator: "  "))
                    .onTapGesture { detail = "Fan & Temp" }

                    MetricRow(icon: "thermometer.medium", label: "Temp",
                              value: monitor.temperatures.first.map { String(format: "%.0f°C", $0.celsius) } ?? "--",
                              tappable: false)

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

                    if monitor.displayRefreshRate > 0 {
                        MetricRow(icon: "display", label: "Refresh",
                                  value: String(format: "%.0f Hz", monitor.displayRefreshRate),
                                  tappable: false)
                    }

                    Divider()

                    Button("Quit Vitals") { NSApplication.shared.terminate(nil) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .font(.footnote)
                }
                .padding()
            }
        }
        .frame(width: 280)
        .onAppear { detail = nil }
    }
}

struct MetricRow: View {
    let icon: String
    let label: String
    let value: String
    var tappable: Bool = true

    var body: some View {
        HStack {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if tappable {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.subheadline)
        .contentShape(Rectangle())
    }
}
