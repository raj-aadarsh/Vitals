import SwiftUI

struct StorageDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(monitor.volumes) { vol in
                VStack(alignment: .leading, spacing: 10) {

                    HStack {
                        Text(vol.name).fontWeight(.semibold)
                        Spacer()
                        Text(String(format: "%.0f GB total", vol.totalGB))
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    .font(.subheadline)

                    // Simple used / free bar
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 2).fill(.blue)
                                .frame(width: max(2, geo.size.width * (vol.usedGB / vol.totalGB)))
                            if vol.purgeableGB > 0.5 {
                                RoundedRectangle(cornerRadius: 2).fill(.orange.opacity(0.7))
                                    .frame(width: max(2, geo.size.width * (vol.purgeableGB / vol.totalGB)))
                            }
                            RoundedRectangle(cornerRadius: 2).fill(Color(.separatorColor))
                                .frame(maxWidth: .infinity)
                        }
                        .frame(height: 8)
                    }
                    .frame(height: 8)

                    // Category rows (no hints — labels are self-explanatory)
                    VStack(spacing: 6) {
                        if vol.id == "/" {
                            let scanning = monitor.storageAppsGB < 0 || monitor.storageYourFilesGB < 0
                            // System = Total Used − Apps − Your Files.
                            // This automatically captures macOS + System Data + everything else,
                            // so System + Apps + Your Files + Free always equals total capacity.
                            let sysGB = scanning ? 0.0
                                : max(0, vol.usedGB - monitor.storageAppsGB - monitor.storageYourFilesGB)

                            StorageRow(color: .purple, label: "System",
                                       value: scanning ? "—" : String(format: "%.1f GB", sysGB))

                            StorageRow(color: .blue, label: "Applications",
                                       value: monitor.storageAppsGB < 0
                                           ? "—" : String(format: "%.1f GB", monitor.storageAppsGB))

                            StorageRow(color: .cyan, label: "Your Files",
                                       value: monitor.storageYourFilesGB < 0
                                           ? "—" : String(format: "%.1f GB", monitor.storageYourFilesGB))

                            if scanning {
                                Text("Scanning…").font(.caption2).foregroundStyle(.tertiary)
                            }
                        } else {
                            StorageRow(color: .blue, label: "Used",
                                       value: String(format: "%.1f GB", vol.usedGB))
                        }

                        if vol.purgeableGB > 0.5 {
                            StorageRow(color: .orange.opacity(0.8), label: "Purgeable",
                                       value: String(format: "%.1f GB", vol.purgeableGB))
                        }

                        StorageRow(color: Color(.separatorColor), label: "Free",
                                   value: String(format: "%.1f GB", vol.freeGB))
                    }
                }
            }
        }
        .padding()
    }
}

private struct StorageRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 2).fill(color)
                .frame(width: 8, height: 8)
            Text(label).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline).fontWeight(.medium).monospacedDigit()
        }
    }
}
