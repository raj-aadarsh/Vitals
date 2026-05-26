import SwiftUI

struct NetworkDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Upload", systemImage: "arrow.up.circle.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Text(monitor.networkUpBytesPerSec.formattedBytesPerSec)
                        .font(.title3).fontWeight(.semibold).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                        .font(.caption).foregroundStyle(.blue)
                    Text(monitor.networkDownBytesPerSec.formattedBytesPerSec)
                        .font(.title3).fontWeight(.semibold).monospacedDigit()
                }
            }

        }
        .padding()
    }
}
