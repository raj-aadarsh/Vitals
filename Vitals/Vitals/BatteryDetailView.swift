import SwiftUI

struct BatteryDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            HStack {
                ProgressView(value: Double(monitor.batteryPercent), total: 100)
                    .tint(monitor.batteryPercent < 20 ? .red : monitor.batteryPercent < 40 ? .orange : .green)
                Text("\(monitor.batteryPercent)%")
                    .font(.subheadline).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }

            HStack(spacing: 6) {
                Image(systemName: monitor.isCharging ? "bolt.fill" : (monitor.isConnected ? "powerplug.fill" : "battery.75"))
                    .foregroundStyle(monitor.isCharging ? .yellow : .secondary)
                Text(monitor.isCharging ? "Charging" : monitor.isConnected ? "Connected (not charging)" : "On Battery")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Divider()

            DetailStat(label: "Health",      value: "\(monitor.batteryHealthPercent)%  ·  \(monitor.batteryHealthCondition)")
            DetailStat(label: "Cycle Count", value: "\(monitor.batteryCycles)")
            DetailStat(label: "Power Draw",  value: String(format: "%.1f W", monitor.batteryWatts))

            if monitor.timeRemainingMinutes > 0 {
                let h = monitor.timeRemainingMinutes / 60
                let m = monitor.timeRemainingMinutes % 60
                DetailStat(
                    label: monitor.isCharging ? "Time to Full" : "Time Remaining",
                    value: h > 0 ? "\(h)h \(m)m" : "\(m)m"
                )
            }
        }
        .padding()
    }
}
