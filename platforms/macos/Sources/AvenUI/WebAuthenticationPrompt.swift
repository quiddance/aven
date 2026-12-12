import AppKit
import ObjectiveC.runtime
import SwiftUI

@MainActor
final class WebAuthenticationInput: ObservableObject {
    @Published var username = ""
    @Published var password = ""
    var edited = false

    func fill(username: String, password: String) {
        guard !edited else { return }
        self.username = username
        self.password = password
    }

    func clear() {
        username = ""
        password = ""
    }
}

@MainActor private var authenticationInputKey: UInt8 = 0

@_cdecl("AvenUIFillAuthenticationPrompt")
public func avenUIFillAuthenticationPrompt(_ sheet: NSWindow, _ username: NSString, _ password: NSString) {
    MainActor.assumeIsolated {
        guard sheet.sheetParent != nil,
            let input = objc_getAssociatedObject(sheet, &authenticationInputKey) as? WebAuthenticationInput
        else { return }
        input.fill(username: username as String, password: password as String)
    }
}

@_cdecl("AvenUIShowAuthenticationPrompt")
public func avenUIShowAuthenticationPrompt(
    _ parent: NSWindow, _ authority: NSString, _ explanation: NSString,
    _ completion: @escaping @convention(block) (NSString?, NSString?) -> Void
) -> NSWindow? {
    MainActor.assumeIsolated {
        let input = WebAuthenticationInput()
        let sheet = AvenPrompt(
            title: "Sign in to this server", message: explanation as String, accept: "Sign In",
            origin: authority as String, accessory: AnyView(WebAuthenticationFields(input: input))
        ).present(in: parent) { answer in
            let username = answer == nil ? nil : input.username as NSString
            let password = answer == nil ? nil : input.password as NSString
            input.clear()
            completion(username, password)
        }
        if let sheet {
            objc_setAssociatedObject(sheet, &authenticationInputKey, input, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        return sheet
    }
}

private struct WebAuthenticationFields: View {
    @ObservedObject var input: WebAuthenticationInput
    @FocusState private var usernameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(
                "Username",
                text: Binding(
                    get: { input.username },
                    set: {
                        input.edited = true; input.username = $0
                    })
            )
            .textContentType(.username).focused($usernameFocused)
            SecureField(
                "Password",
                text: Binding(
                    get: { input.password },
                    set: {
                        input.edited = true; input.password = $0
                    })
            )
            .textContentType(.password)
        }.textFieldStyle(.roundedBorder)
            .onAppear { usernameFocused = true }
    }
}
