import SwiftUI

struct CPUDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {

                HStack {
                    ProgressView(value: monitor.cpuUsagePercent, total: 100)
                        .tint(barColor(monitor.cpuUsagePercent))
                    Text(String(format: "%.1f%%", monitor.cpuUsagePercent))
                        .font(.subheadline)
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }

                Divider()

                Text("\(monitor.perCoreUsage.count) Cores")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(monitor.perCoreUsage) { core in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Core \(core.id + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.0f%%", core.percent))
                                    .font(.caption)
                                    .monospacedDigit()
                            }
                            ProgressView(value: core.percent, total: 100)
                                .tint(barColor(core.percent))
                        }
                    }
                }
            }
            .padding()
        }
        .frame(height: 340)
    }

    private func barColor(_ pct: Double) -> Color {
        switch pct {
        case ..<40:  return .green
        case ..<70:  return .orange
        default:     return .red
        }
    }
}
