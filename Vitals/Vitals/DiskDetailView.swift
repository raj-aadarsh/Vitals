import SwiftUI

struct DiskDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DiskSection(label: "Internal",
                        readPS:  monitor.diskInternalReadBytesPerSec,
                        writePS: monitor.diskInternalWriteBytesPerSec)

            Divider()

            DiskSection(label: "External",
                        readPS:  monitor.diskExternalReadBytesPerSec,
                        writePS: monitor.diskExternalWriteBytesPerSec)
        }
        .padding()
    }
}

private struct DiskSection: View {
    let label: String
    let readPS:  UInt64
    let writePS: UInt64

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.caption).fontWeight(.medium).foregroundStyle(.secondary)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Read", systemImage: "arrow.down.circle.fill")
                        .font(.caption).foregroundStyle(.blue)
                    Text(readPS.formattedBytesPerSec)
                        .font(.title3).fontWeight(.semibold).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Label("Write", systemImage: "arrow.up.circle.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Text(writePS.formattedBytesPerSec)
                        .font(.title3).fontWeight(.semibold).monospacedDigit()
                }
            }
        }
    }
}
