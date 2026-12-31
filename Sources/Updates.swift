#if PUBLIC_UPDATES
import SwiftUI
import Sparkle

@MainActor
enum Updates {
    static let controller = SPUStandardUpdaterController(startingUpdater: true,
                                                         updaterDelegate: nil, userDriverDelegate: nil)
    static func restoreDefaults() {
        let updater = controller.updater
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = true
    }
}

struct UpdateSettings: View {
    private let updater = Updates.controller.updater
    @ViewState private var automatic = Updates.controller.updater.automaticallyChecksForUpdates
    @ViewState private var install = Updates.controller.updater.automaticallyDownloadsUpdates
    @ViewState private var available = Updates.controller.updater.canCheckForUpdates

    var body: some View {
        DisclosureGroup("Updates") {
            Toggle("Check for updates automatically", isOn: $automatic)
                .onChange(of: automatic) { _, enabled in updater.automaticallyChecksForUpdates = enabled }
            Toggle("Download and install updates automatically", isOn: $install)
                .disabled(!automatic)
                .onChange(of: install) { _, enabled in updater.automaticallyDownloadsUpdates = enabled }
            Button("Check for Updates…") { Updates.controller.checkForUpdates(nil) }
                .disabled(!available)
                .onReceive(updater.publisher(for: \.canCheckForUpdates)) { available = $0 }
            Text("Luma checks GitHub daily and verifies each update before installation.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif
