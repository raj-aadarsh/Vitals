import SwiftUI

struct GPUDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            HStack {
                ProgressView(value: monitor.gpuUsagePercent, total: 100)
                    .tint(monitor.gpuUsagePercent < 40 ? .green : monitor.gpuUsagePercent < 70 ? .orange : .red)
                Text(String(format: "%.1f%%", monitor.gpuUsagePercent))
                    .font(.subheadline).monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }

            Divider()

            RAMBreakdownRow(label: "Overall",
                            hint:  "how busy the GPU is right now",
                            value: String(format: "%.1f%%", monitor.gpuUsagePercent))
            RAMBreakdownRow(label: "Renderer",
                            hint:  "drawing pixels and visuals you see on screen",
                            value: String(format: "%.1f%%", monitor.gpuRendererPercent))
            RAMBreakdownRow(label: "Tiler",
                            hint:  "sorting and preparing what the renderer will draw",
                            value: String(format: "%.1f%%", monitor.gpuTilerPercent))

            Divider()

            if !monitor.chipName.isEmpty {
                let coreText = monitor.gpuCoreCount > 0 ? "\(monitor.gpuCoreCount)-core GPU" : "GPU"
                Text("\(monitor.chipName)  ·  \(coreText)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Unified Memory  ·  shared with CPU")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }
}
