import SwiftUI

struct RAMDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            // Progress bar
            HStack {
                ProgressView(value: monitor.ramUsedGB, total: max(monitor.ramTotalGB, 1))
                    .tint(.blue)
                Text(String(format: "%.0f%%",
                            monitor.ramTotalGB > 0 ? monitor.ramUsedGB / monitor.ramTotalGB * 100 : 0))
                    .font(.subheadline).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }

            // Key numbers
            RAMBreakdownRow(label: "Used",      hint: "app memory + wired + compressed", value: String(format: "%.1f GB", monitor.ramUsedGB))
            RAMBreakdownRow(label: "Available", hint: "cached + free",                   value: String(format: "%.1f GB", monitor.ramAvailableGB))
            RAMBreakdownRow(label: "Total",     hint: "physical RAM installed",          value: String(format: "%.0f GB", monitor.ramTotalGB))

            Divider()

            // Breakdown
            Text("Breakdown")
                .font(.caption)
                .foregroundStyle(.secondary)

            RAMBreakdownRow(label: "App Memory",   hint: "active app usage",        value: String(format: "%.1f GB", monitor.ramAppMemoryGB))
            RAMBreakdownRow(label: "Wired",        hint: "locked, kernel & drivers",  value: String(format: "%.1f GB", monitor.ramWiredGB))
            RAMBreakdownRow(label: "Compressed",   hint: "squished to save space",   value: String(format: "%.1f GB", monitor.ramCompressedGB))
            RAMBreakdownRow(label: "Cached Files", hint: "released when apps need RAM", value: String(format: "%.1f GB", monitor.ramCachedGB))
            RAMBreakdownRow(label: "Free",         hint: "truly empty",              value: String(format: "%.1f GB", monitor.ramFreeGB))

        }
        .padding()
    }
}

struct RAMBreakdownRow: View {
    let label: String
    let hint: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.subheadline)
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline)
                .fontWeight(.medium)
                .monospacedDigit()
        }
    }
}

struct DetailStat: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.subheadline)
    }
}
