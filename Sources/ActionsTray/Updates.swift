import Sparkle
import SwiftUI

@MainActor
@Observable
final class Updates {
    static let shared = Updates()

    private(set) var controller: SPUStandardUpdaterController?

    private init() {}

    func start() {
        guard controller == nil,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed), url.scheme == "https", url.host != nil,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32
        else { return }

        controller = SPUStandardUpdaterController(updaterDelegate: nil, userDriverDelegate: nil)
    }
}

struct UpdatesView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let controller = Updates.shared.controller {
                UpdateControls(controller: controller)
            }
            Link("GitHub Releases", destination: URL(string: "https://github.com/mxfp0/actions-tray/releases")!)
                .font(.caption)
        }
    }
}

private struct UpdateControls: View {
    let controller: SPUStandardUpdaterController
    @State private var automaticallyChecks: Bool
    @State private var canCheck: Bool

    init(controller: SPUStandardUpdaterController) {
        self.controller = controller
        _automaticallyChecks = State(initialValue: controller.updater.automaticallyChecksForUpdates)
        _canCheck = State(initialValue: controller.updater.canCheckForUpdates)
    }

    var body: some View {
        Toggle("Automatically check for app updates", isOn: $automaticallyChecks)
            .onChange(of: automaticallyChecks) { _, enabled in
                controller.updater.automaticallyChecksForUpdates = enabled
            }
        Button("Check for Updates…") { controller.checkForUpdates(nil) }
            .disabled(!canCheck)
            .onReceive(controller.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
