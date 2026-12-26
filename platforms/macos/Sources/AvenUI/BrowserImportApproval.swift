import AppKit
import AvenCore
import AvenKit
import SwiftUI

struct BrowserImportApproval: View {
    let approval: ImportActivity.Approval
    let importOnly: Bool
    let decide: (ImportActivity.Decision) -> Void
    @AccessibilityFocusState private var headingFocused: Bool

    private var selection: BrowserImportSelection { approval.selection }

    var skipTitle: String {
        if selection.remaining.isEmpty { return importOnly ? "Cancel Import" : "Skip Import" }
        return "Import Other Data Only"
    }

    // Continue and Import Data share a shortcut and a position. Require a fresh input.
    static func acceptsConfirmation(_ event: NSEvent?) -> Bool {
        guard let event else { return true }
        switch event.type {
        case .keyDown: return !event.isARepeat
        case .leftMouseDown, .leftMouseUp: return event.clickCount <= 1
        default: return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Aven").font(.system(size: 18, weight: .semibold))
                    Spacer(minLength: 0)
                    OnboardingHeading(
                        title: "Encrypted data",
                        detail: "\(selection.source) protects this data with a key in your Mac’s keychain."
                    ).accessibilityFocused($headingFocused)
                    OnboardingArtwork(name: "Shield").frame(height: 190)
                    Spacer(minLength: 0)
                }.padding(30).frame(width: 292)
                Rectangle().fill(OnboardingStyle.line).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("What needs access").font(.system(size: 17, weight: .semibold))
                        ForEach(selection.protectedCategories, id: \.self) { category in
                            Label(category.rawValue, avenSymbol: category.migrationSymbol)
                                .font(.system(size: 14, weight: .medium))
                        }
                        Divider()
                        Text("Keychain access").font(.system(size: 17, weight: .semibold))
                        Text(
                            "When you choose Import Data, macOS may ask for permission to use “\(approval.service)” to read your selection."
                        )
                        Text("If asked, enter your Mac login or keychain password only in the macOS dialog.")
                        Text(
                            selection.remaining.isEmpty
                                ? "If you deny access, nothing will be imported."
                                : "If you deny access, Aven will continue with your other selections."
                        ).foregroundStyle(OnboardingStyle.secondary)
                        if selection.protectedCategories.contains(.cookies) {
                            Text("Cookies can keep you signed in, but some sites may ask you to sign in again.")
                                .foregroundStyle(OnboardingStyle.secondary)
                        }
                    }
                    .font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(30)
                }
            }
            Divider()
            HStack(spacing: 12) {
                Button("Back") { decide(.back) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(skipTitle) { decide(.skip) }
                Button("Import Data") {
                    if Self.acceptsConfirmation(NSApp.currentEvent) { decide(.include) }
                }.onboardingPrimary().keyboardShortcut(.defaultAction)
            }
            .onboardingButtons().padding(.horizontal, 26).padding(.vertical, 16)
        }
        .onboardingSurface().onAppear { headingFocused = true }
    }
}
