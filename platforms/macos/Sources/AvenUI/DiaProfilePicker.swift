import AvenCore
import AvenKit
import SwiftUI

struct DiaProfilePicker: View {
    let review: DiaProfileReview
    let spaces: [BrowserImportPreview.Space]
    @Binding var selection: [UUID: String]
    let pinCounts: [UUID: Int]
    let counts: (BrowserImportPreview.Space, Int) -> String
    let destinations: DiaProfileReview.Destinations
    @State private var start = 0
    private let pageSize = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Profiles for your Spaces").font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !selection.isEmpty {
                    Button("Reset") { selection.removeAll() }
                        .buttonStyle(.plain).foregroundStyle(.tint)
                        .accessibilityLabel("Reset all Spaces to separate profiles")
                }
            }
            Text(review.explanation)
                .foregroundStyle(OnboardingStyle.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(spaces.indices.dropFirst(start).prefix(pageSize), id: \.self) { index in
                    if index > start { Divider() }
                    row(spaces[index], position: index + 1)
                }
            }
            .padding(.horizontal, 14)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            if destinations.exceedsLimit {
                Text("Import up to 256 profiles at a time. Choose fewer data categories or a smaller export.")
                    .foregroundStyle(OnboardingStyle.warning).fixedSize(horizontal: false, vertical: true)
            } else if let first = destinations.additional.first {
                Text(
                    destinations.additional.count == 1
                        ? "Selected data from \(first.name) will go into its own Space."
                        : "Data from \(destinations.additional.count) unlinked Dia profiles will go into separate Spaces."
                )
                .foregroundStyle(OnboardingStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if spaces.count > pageSize {
                HStack {
                    Text("\(start + 1)–\(min(start + pageSize, spaces.count)) of \(spaces.count)")
                        .monospacedDigit().foregroundStyle(OnboardingStyle.secondary)
                    Spacer()
                    Button("Previous") { start -= pageSize }.disabled(start == 0)
                    Button("Next") { start += pageSize }.disabled(start + pageSize >= spaces.count)
                }.controlSize(.small)
            }
        }.font(.system(size: 12))
    }

    private func row(_ space: BrowserImportPreview.Space, position: Int) -> some View {
        HStack(spacing: 12) {
            SpaceIcon(symbol: space.symbol).font(.system(size: 17)).frame(width: 21)
                .foregroundStyle(OnboardingStyle.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: space.name).font(.system(size: 13, weight: .medium))
                    .lineLimit(1).truncationMode(.middle).help(space.name)
                Text(counts(space, pinCounts[space.id] ?? 0)).foregroundStyle(OnboardingStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if review.options.isEmpty {
                Text("Separate profile").foregroundStyle(OnboardingStyle.secondary)
            } else {
                Picker("Profile for Space \(position), \(space.name)", selection: profile(for: space.id)) {
                    Text("Separate profile").tag(String?.none)
                    Divider()
                    ForEach(review.options) { option in
                        Text(verbatim: option.name).tag(Optional(option.id))
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(maxWidth: 210, alignment: .trailing)
                .accessibilityLabel("Profile for Space \(position), \(space.name)")
            }
        }.padding(.vertical, 10)
    }

    func profile(for space: UUID) -> Binding<String?> {
        Binding(get: { selection[space] }, set: { selection[space] = $0 })
    }
}
