import Foundation
import Sparkle
import SwiftUI

enum SomeIMUpdateConfiguration {
    nonisolated static let appID = "museterm"
    nonisolated static let platform = "macos"
    nonisolated static let channel = "stable"

    nonisolated static var feedURL: URL? {
        var components = URLComponents(string: "https://some.im")
        components?.path = "/api/v1/public/app-updates/appcast.xml"
        components?.queryItems = [
            URLQueryItem(name: "app_id", value: appID),
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "channel", value: channel),
        ]
        return components?.url
    }
}

@MainActor
final class SomeIMUpdateController: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = SomeIMUpdateController()

    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: self,
        userDriverDelegate: self
    )
    private var hasStarted = false

    private override init() {
        super.init()
    }

    func start() {
        guard !hasStarted, !Self.isRunningTests else { return }
        updaterController.startUpdater()
        hasStarted = true
    }

    func checkForUpdates() {
        guard !Self.isRunningTests else { return }
        start()
        updaterController.checkForUpdates(nil)
    }

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        SomeIMUpdateConfiguration.feedURL?.absoluteString
    }

    // some.im appcasts embed Markdown in <description> without a
    // sparkle:descriptionFormat attribute, so Sparkle shows the raw markers as
    // plain text. Re-render the notes here; nil keeps Sparkle's own output.
    func standardUserDriverWillShowReleaseNotesText(_ releaseNotesAttributedString: NSAttributedString,
                                                    forUpdate update: SUAppcastItem,
                                                    withBundleDisplayVersion bundleDisplayVersion: String,
                                                    bundleVersion: String) -> NSAttributedString? {
        guard update.itemDescriptionFormat == nil || update.itemDescriptionFormat == "html",
              let source = update.itemDescription,
              UpdateReleaseNotesMarkdown.looksLikeMarkdown(source) else {
            return nil
        }
        let fontSize = NSFont.systemFontSize
        return UpdateReleaseNotesMarkdown.render(source, fontSize: fontSize)
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

struct SomeIMUpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(String(localized: "someim.update.check", defaultValue: "Check for Updates…")) {
                SomeIMUpdateController.shared.checkForUpdates()
            }
            .focusable(false)
        }
    }
}
