import Combine
import Foundation
import Sparkle
import SwiftUI

// MARK: - Check for Updates (Sparkle)
//
// Sparkle reads the appcast at SUFeedURL (set in the Info.plist by build.sh
// and release.sh), checks its EdDSA signature against SUPublicEDKey, and
// downloads, installs and relaunches without the user touching a DMG.
// publish.sh adds each release to that appcast.

/// Owns the updater and exposes what the UI needs from it.
@MainActor
final class UpdaterModel: ObservableObject {

    /// False while a check is already running; drives the menu item.
    @Published private(set) var canCheckForUpdates = false

    private let controller: SPUStandardUpdaterController?

    init() {
        // Only a real build has a feed URL. Debug runs and the screenshot demo
        // are bare binaries without one, and starting Sparkle there would greet
        // every launch with a "no feed URL" error.
        let hasFeed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = hasFeed
            ? SPUStandardUpdaterController(startingUpdater: true,
                                           updaterDelegate: nil,
                                           userDriverDelegate: nil)
            : nil
        controller?.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .assign(to: &$canCheckForUpdates)
    }

    /// Whether this build can update itself at all.
    var isAvailable: Bool { controller != nil }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// The "check automatically" preference Sparkle keeps for itself.
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }
}

/// "Check for Updates…", for the app menu.
struct CheckForUpdatesButton: View {
    @ObservedObject var updater: UpdaterModel

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.isAvailable || !updater.canCheckForUpdates)
    }
}

// MARK: - Tip jar

enum TipJar {
    /// A page on obedworks.com that links to the tip service, rather than the
    /// service itself, so changing services never needs an app update.
    static let url = URL(string: "https://obedworks.com/tip/?from=ai-launcher")!

    static func open() {
        NSWorkspace.shared.open(url)
    }
}
