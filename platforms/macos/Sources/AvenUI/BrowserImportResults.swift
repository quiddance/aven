import AvenKit
import SwiftUI

struct BrowserImportResults: View {
    let report: BrowserImportReport
    let finishTitle: String
    let onBack: () -> Void
    let onFinish: () -> Void
    @AccessibilityFocusState private var headingFocused: Bool

    var title: String {
        if report.hasFailures {
            return report.hasImportedData ? "Import finished with issues" : "Import couldn’t be completed"
        }
        return report.hasImportedData ? "Import complete" : "No new data imported"
    }

    private var accent: Color { report.hasFailures ? OnboardingStyle.warning : OnboardingStyle.success }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(avenSymbol: report.hasFailures ? "exclamationmark.triangle" : "checkmark.circle.fill", size: 24)
                    .foregroundStyle(accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(OnboardingStyle.heading)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($headingFocused)
                    Text(sourceSummary).font(.system(size: 13)).foregroundStyle(OnboardingStyle.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 20)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if let failure = report.failure {
                        Text(failure).font(.system(size: 14)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !report.rows.isEmpty { rows(report.rows) }
                    ForEach(report.profiles) { profile in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(profile.name).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(OnboardingStyle.secondary).textSelection(.enabled)
                                .accessibilityAddTraits(.isHeader)
                            rows(profile.rows)
                        }
                    }
                    if report.hasFailures {
                        let failed = (report.rows + report.profiles.flatMap(\.rows)).filter(\.failed)
                        if failed.contains(where: { $0.category == .extensions }) {
                            Text(
                                "You can retry failed extensions. Extensions from outside the Chrome Web Store need to be set up separately."
                            )
                            .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        if report.failure != nil || failed.contains(where: { $0.category != .extensions }) {
                            Text(
                                "For other items that didn’t import, you can try an export file from More Options → Import from Files."
                            )
                            .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Label("Your existing Aven data was kept.", avenSymbol: "lock")
                        .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.bottom, 24)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if report.profilesCreated > 0 {
                    Text("Importing again creates another set of Spaces and profiles.")
                        .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                }
                HStack {
                    Button("Back to Import", action: onBack).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(finishTitle, action: onFinish)
                        .onboardingPrimary()
                        .keyboardShortcut(.defaultAction)
                }
                .onboardingButtons()
            }
            .padding(.horizontal, 26).padding(.vertical, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onboardingSurface().onAppear { headingFocused = true }
    }

    private var sourceSummary: String {
        guard report.profilesCreated > 0 else { return "From \(report.source)" }
        let profiles =
            report.profilesCreated == 1 ? "1 new profile created" : "\(report.profilesCreated) new profiles created"
        return "From \(report.source) · \(profiles)"
    }

    private func rows(_ rows: [BrowserImportReport.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                resultRow(row).padding(.vertical, 16)
            }
        }
    }

    private func resultRow(_ row: BrowserImportReport.Row) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(avenSymbol: row.failed ? "exclamationmark.triangle" : "checkmark.circle.fill", size: 14)
                        .foregroundStyle(row.failed ? OnboardingStyle.warning : OnboardingStyle.success).frame(
                            width: 16
                        )
                        .accessibilityHidden(true)
                    Text(row.title ?? (row.category == .spaces ? "Spaces & tabs" : row.category.rawValue))
                }
                .font(.system(size: 14, weight: .medium))
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    switch row.outcome {
                    case .organization(let spaces, let tabs, let skipped):
                        Text("\(spaces) \(spaces == 1 ? "space" : "spaces") · \(tabs) \(tabs == 1 ? "tab" : "tabs")")
                        skippedCount(skipped)
                    case .imported(let count, let skipped):
                        Text(row.category == .extensions ? "Installed" : "\(count.formatted()) imported")
                        skippedCount(skipped)
                    case .failed:
                        Text("Not imported").foregroundStyle(OnboardingStyle.warning)
                    }
                }
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            switch row.outcome {
            case .failed(let detail):
                Text(detail).font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.leading, 26)
            case .organization:
                Text("Favorites, pins and folders included").font(.system(size: 12)).foregroundStyle(
                    OnboardingStyle.secondary
                )
                .padding(.leading, 26)
            case .imported: EmptyView()
            }
            if let detail = row.detail {
                Text(detail).font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 26)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func skippedCount(_ count: Int) -> some View {
        if count > 0 {
            Text("\(count.formatted()) skipped").font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
        }
    }

}
