import AvenKit
import SwiftUI

struct StyleUpdateControls: View {
    @ObservedObject var updates: SiteStyleUpdates

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Group {
                    switch StyleUpdatePresentation(updating: updates.updating, lastChecked: updates.lastChecked) {
                    case .updating: Text("Updating styles…")
                    case .checked(let date):
                        Text("Checked \(date.formatted(date: .abbreviated, time: .shortened))")
                    case .initial: Text("Community styles")
                    }
                }.foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Update now") { Task { await updates.check(force: true) } }
                    .disabled(updates.updating).accessibilityLabel("Update site styles now")
                    .help("Download and apply community CSS from GitHub")
            }
            if let error = updates.updateError { Text(error).foregroundStyle(.secondary) }
        }.font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
    }
}
