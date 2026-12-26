import AppKit
import AvenCore
import AvenKit
import SwiftUI

struct SiteScriptEditor: View {
    @ObservedObject var store: AvenStore
    let key: SiteScriptKey
    @Environment(\.dismiss) private var dismiss
    @State private var original: SiteScripts.Entry?
    @State private var code: String
    @State private var validation: String?
    @State private var failedDeletion: SiteScripts.Entry?

    init(store: AvenStore, key: SiteScriptKey) {
        self.store = store
        self.key = key
        let entry = store.siteScripts.entry(for: key)
        _original = State(initialValue: entry)
        _code = State(initialValue: entry?.code ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile = store.siteScriptProfile, profile.id == key.profile {
                let current = store.siteScripts.entry(for: key)
                if current != original {
                    Text(
                        failedDeletion != nil && failedDeletion == current
                            ? "The script is off, but its saved code couldn’t be deleted. Reopen it to try again."
                            : "This script changed in another window. Reopen it to review the latest code."
                    )
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    editor(profile)
                }
            } else {
                Text("This profile is no longer available.")
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(26)
        .frame(width: 560)
        .onChange(of: code) {
            validation = code.utf8.count > 100_000 ? "Keep the script under 100 KB." : nil
        }
    }

    @ViewBuilder
    private func editor(_ profile: AvenProfile) -> some View {
        HStack {
            Text("Custom JavaScript").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Text(original?.enabled == true ? "Enabled until quit" : "Off").foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: key.origin).font(.body.monospaced().weight(.medium)).textSelection(.enabled)
            Text("Only in \(profile.name) on this Mac. Subdomains and other ports are excluded.")
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        Text("Only use code you trust. It can read, change and send information from this site.")
            .fixedSize(horizontal: false, vertical: true)
        ScriptTextView(code: $code)
            .frame(height: 208).padding(6).settingsSurface()
        Text(
            store.currentSiteScript == key
                ? "Runs after the page loads in the selected tab. Reload to apply changes or stop a running script."
                : "Open this exact site in a supported, unprotected tab to enable the script."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let validation {
            Text(validation).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            if original != nil {
                Button("Delete…", role: .destructive) {
                    AvenPrompt(
                        title: "Delete site script?", message: "Remove the saved code for \(key.origin)?",
                        accept: "Delete", destructive: true
                    ).confirm { apply(.delete) }
                }
            }
            if original?.enabled == true {
                Button("Disable") { apply(.disable) }
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save Disabled") { apply(.saveDisabled(code)) }
                .disabled(!SiteScripts.valid(code))
            Button("Enable…") { confirm(profile: profile.name) }
                .disabled(!SiteScripts.valid(code) || store.currentSiteScript != key)
        }
    }

    private func confirm(profile: String) {
        let reviewed = code
        AvenPrompt(
            title: "Enable JavaScript until Aven quits?",
            message:
                "This code can read, change and send page contents in \(profile). It runs on subsequent loads of \(key.origin).",
            accept: "Save and Enable", origin: key.origin, permissionRequest: true
        ).confirm {
            guard code.utf8.elementsEqual(reviewed.utf8) else { return }
            apply(.confirmed(reviewed))
        }
    }

    private func apply(_ change: SiteScripts.Change) {
        do {
            try store.updateSiteScript(change, key: key, original: original)
            dismiss()
        } catch SiteScripts.Failure.stale {
            validation = "This script changed in another window. Reopen it to review the latest code."
        } catch SiteScripts.Failure.unavailable {
            validation = "The site or profile changed. Close the editor and try again."
        } catch SiteScripts.Failure.full {
            validation = "Site scripts use at most 4 MB. Remove an unused script to make room."
        } catch {
            if case .delete = change {
                failedDeletion = store.siteScripts.entry(for: key)
                validation = "Couldn’t delete the saved code. Try again."
            } else {
                validation = "Couldn’t save the site script."
            }
        }
    }
}

// Keep source text literal, including quotes and consecutive hyphens.
private struct ScriptTextView: NSViewRepresentable {
    @Binding var code: String

    func makeCoordinator() -> Coordinator { Coordinator(code: $code) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.allowsUndo = true
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.drawsBackground = false
        scroll.drawsBackground = false
        text.setAccessibilityLabel("JavaScript source")
        text.string = code
        text.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}

    final class Coordinator: NSObject, NSTextViewDelegate {
        let code: Binding<String>
        init(code: Binding<String>) { self.code = code }
        func textDidChange(_ notification: Notification) {
            if let text = notification.object as? NSTextView { code.wrappedValue = text.string }
        }
    }
}
