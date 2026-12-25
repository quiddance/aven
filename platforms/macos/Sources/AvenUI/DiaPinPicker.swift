import AvenCore
import SwiftUI

struct DiaPinPicker: View {
    let review: DiaPinReview
    @Binding var selection: Set<UUID>
    @State var expanded = false
    @State private var start = 0
    private let pageSize = 10

    var body: some View {
        DisclosureGroup("Choose tabs to pin · \(selection.count) selected", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Dia’s export doesn’t mark pinned tabs. Unchecked tabs will import as regular tabs.")
                    .foregroundStyle(OnboardingStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if review.entries.count > pageSize {
                    HStack {
                        Text("\(start + 1)–\(min(start + pageSize, review.entries.count)) of \(review.entries.count)")
                            .monospacedDigit()
                        Spacer()
                        Button("Previous") { start -= pageSize }.disabled(start == 0)
                        Button("Next") { start += pageSize }.disabled(start + pageSize >= review.entries.count)
                    }
                    .controlSize(.small)
                }
                ForEach(review.entries.dropFirst(start).prefix(pageSize)) { entry in
                    HStack(spacing: 10) {
                        Button {
                            checked(entry).wrappedValue.toggle()
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(entry.position)").monospacedDigit().foregroundStyle(OnboardingStyle.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: entry.address).font(.system(size: 13, weight: .medium))
                                        .lineLimit(1).truncationMode(.middle).help(entry.address)
                                    Text(verbatim: entry.spaceName).foregroundStyle(OnboardingStyle.secondary)
                                        .lineLimit(1).help(entry.spaceName)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusable(false).accessibilityHidden(true)
                        Toggle(
                            "Pin tab \(entry.position), \(entry.address), in \(entry.spaceName)", isOn: checked(entry)
                        )
                        .toggleStyle(.checkbox).labelsHidden()
                    }
                    .padding(10)
                    .onboardingCheckboxTile(selected: selection.contains(entry.id))
                }
            }
            .padding(.top, 8)
        }
        .font(.system(size: 12))
    }

    func checked(_ entry: DiaPinReview.Entry) -> Binding<Bool> {
        Binding(
            get: { selection.contains(entry.id) },
            set: { value in
                if value {
                    selection.insert(entry.id)
                } else {
                    selection.remove(entry.id)
                }
            })
    }
}
