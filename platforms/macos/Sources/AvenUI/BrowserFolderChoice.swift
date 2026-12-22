import AvenKit
import SwiftUI
import UniformTypeIdentifiers

extension LocalBrowserImport.Source {
    var folderHint: String {
        switch self {
        case .safari: "Choose the Safari folder containing Bookmarks.plist."
        case .arc: "Choose Arc to include Spaces, User Data for all profiles, or a single profile folder."
        case .dia: "Choose Dia’s User Data folder or a single profile folder."
        case .firefox, .zen:
            "Choose the \(rawValue) folder containing Profiles, or one profile containing places.sqlite."
        case .opera: "Choose Opera’s data folder or one profile containing Bookmarks or History."
        case .chrome, .brave, .vivaldi:
            "Choose the \(rawValue) data folder containing Default or Profile 1, or a single profile folder."
        }
    }
}

struct BrowserFolderChoice: View {
    let source: LocalBrowserImport.Source
    let wrongFolder: Bool
    let select: (URL) -> Void
    @State private var choosing = false
    @State private var browse = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(instruction)
                .font(.callout).foregroundStyle(OnboardingStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose \(source.rawValue) Data Folder…") {
                    browse = false
                    choosing = true
                }
                .onboardingButtons()
                Button("Browse…") {
                    browse = true
                    choosing = true
                }
                .onboardingButtons()
                .accessibilityLabel("Browse for another \(source.rawValue) data folder")
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    failed = false
                    select(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { failed = true }
                }
            }
            .fileDialogDefaultDirectory(browse ? FileManager.default.homeDirectoryForCurrentUser : source.dataFolder)
            .fileDialogConfirmationLabel("Open")
            .fileDialogMessage(source.folderHint)
        }
    }

    private var instruction: String {
        if failed { return "Aven couldn’t open the folder. Try Browse or use More Options → Import from Files." }
        if wrongFolder { return "Aven couldn’t recognize this folder. " + source.folderHint }
        return
            "Choose “\(source.dataFolder.lastPathComponent)” to check for \(source.rawValue) data, or browse to another location."
    }
}
