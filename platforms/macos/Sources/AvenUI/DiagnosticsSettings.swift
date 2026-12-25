import AvenKit
import SwiftUI

struct DiagnosticsSettings: View {
    @ObservedObject var diagnostics: BrowserDiagnostics

    var body: some View {
        SettingsGroup("Diagnostics") {
            DiagnosticsSwitch(isOn: Binding(get: { diagnostics.enabled }, set: diagnostics.setEnabled))
                .disabled(diagnostics.needsRevocation || diagnostics.logPaused)
            Divider()
            DiagnosticsSummary()
            if let warning = diagnostics.warning {
                Text(warning).foregroundStyle(.red)
            }
            if diagnostics.needsRevocation {
                Button("Retry Turning Off") { diagnostics.setEnabled(false) }
            }
            Divider()
            DisclosureGroup("Diagnostics log (\(diagnostics.entries.count))") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        "Last 100 attempts. Times and status stay on this Mac. Clearing this log only removes local copies."
                    )
                    Text(diagnostics.environment.endpoint).textSelection(.enabled)
                    if diagnostics.entries.isEmpty {
                        Text("No reports in this log.").foregroundStyle(.secondary)
                    } else {
                        Button("Clear Log", action: diagnostics.clearLog)
                        ForEach(diagnostics.entries) { entry in
                            Divider()
                            Text("\(entry.date.formatted()) · \(entry.status.rawValue)")
                            Text(entry.json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
        }
    }
}

struct DiagnosticsSwitch: View {
    @Binding var isOn: Bool
    var hintColor: Color?

    var body: some View {
        HStack {
            Text("Share diagnostics with Aven")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Spacer()
            if let hintColor {
                Text("Change anytime in Settings → Privacy.")
                    .font(.subheadline).foregroundStyle(hintColor)
            }
            Toggle("Share diagnostics with Aven", isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

struct DiagnosticsSummary: View {
    var secondaryColor: Color = .secondary
    var sharingColor: Color = .accentColor
    var privacyColor: Color = .green

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 22) {
                    included.frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                    Divider()
                    excluded.frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 16) {
                    included
                    excluded
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Aven counts the first install once and each later install as an update.")
                Text("Crash and error reports can show which part of Aven failed and roughly how often.")
                Text("Aven forwards reports to PostHog without your IP address.")
            }
            .font(.subheadline).foregroundStyle(secondaryColor)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }

    private var included: some View {
        VStack(alignment: .leading, spacing: 5) {
            heading("Shared if enabled", symbol: "doc.text", color: sharingColor)
            item("First install count", symbol: "arrow.down.circle")
            item("Update counts", symbol: "arrow.clockwise")
            item("Aven and OS versions", symbol: "desktopcomputer")
            item("Crash reports", symbol: "exclamationmark.triangle")
            item("Error reports", symbol: "bug")
        }
    }

    private var excluded: some View {
        VStack(alignment: .leading, spacing: 5) {
            heading("Never shared", symbol: "lock.shield", color: privacyColor)
            item("Sites and searches", symbol: "globe")
            item("Location", symbol: "location")
            item("Clicks and typing", symbol: "keyboard")
            item("Screen recordings", symbol: "film")
            item("User and device IDs", symbol: "person")
        }
    }

    private func heading(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(avenSymbol: symbol, size: 16, weight: .semibold)
                .foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(title).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
        }
    }

    private func item(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(avenSymbol: symbol, size: 15)
                .foregroundStyle(secondaryColor).frame(width: 26).accessibilityHidden(true)
            Text(title).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 18)
    }
}
