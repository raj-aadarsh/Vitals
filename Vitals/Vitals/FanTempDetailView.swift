import SwiftUI

struct FanTempDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {

                if monitor.fanRPM.isEmpty {
                    Text("No fans detected")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                } else {
                    Text(monitor.fanRPM.count == 1 ? "Fan" : "Fans")
                        .font(.subheadline).foregroundStyle(.secondary)

                    ForEach(monitor.fanRPM.indices, id: \.self) { i in
                        let rpm    = monitor.fanRPM[i]
                        let minRPM = monitor.fanMinRPM.indices.contains(i) ? monitor.fanMinRPM[i] : 0
                        let maxRPM = monitor.fanMaxRPM.indices.contains(i) ? monitor.fanMaxRPM[i] : 6000

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Fan \(i + 1)").foregroundStyle(.secondary)
                                Spacer()
                                Text("\(rpm) RPM").fontWeight(.medium).monospacedDigit()
                            }
                            .font(.subheadline)

                            let range = Double(max(maxRPM - minRPM, 1))
                            ProgressView(value: Double(max(rpm - minRPM, 0)), total: range)
                                .tint(.blue)

                            HStack {
                                Text("\(minRPM) RPM")
                                Spacer()
                                Text("\(maxRPM) RPM")
                            }
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        }
                    }

                    Divider()
                }

                Text("Temperatures")
                    .font(.subheadline).foregroundStyle(.secondary)

                if monitor.temperatures.isEmpty {
                    Text("No temperature sensors found")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(monitor.temperatures) { sensor in
                        HStack {
                            Text(sensor.label).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.0f°C", sensor.celsius))
                                .fontWeight(.medium)
                                .monospacedDigit()
                                .foregroundStyle(tempColor(sensor.celsius))
                        }
                        .font(.subheadline)
                    }
                }
            }
            .padding()
        }
        .frame(height: 320)
    }

    private func tempColor(_ c: Double) -> Color {
        switch c {
        case ..<60:  return .primary
        case ..<80:  return .orange
        default:     return .red
        }
    }
}
