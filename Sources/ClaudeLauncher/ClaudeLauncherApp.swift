import ObedFeedback
import SwiftUI

/// App entry point. A single window plus a settings pane.
@main
struct ClaudeLauncherApp: App {
    @StateObject private var store = LauncherStore()
    /// Sparkle. Started once, here, for the life of the app.
    @StateObject private var updater = UpdaterModel()

    /// Help → Send Feedback… Reports go to feedback.obedworks.com and become
    /// tasks in this repo's REPORTS.md. Unsent reports wait here and go out on
    /// the next launch. The key is in source on purpose: it ships in the
    /// binary anyway and can only file reports into this one repo.
    @State private var feedback = FeedbackOutbox(
        client: FeedbackClient(configuration: .init(
            appKey: "ofk_36d0932eaa0707e0d807d54d6ce865c6b88c88317ec66074"))
    )

    var body: some Scene {
        Window("OWL — AI Launcher", id: "main") {
            ContentView()
                .environmentObject(store)
                .environment(feedback)
                .task { await feedback.flush() }
                .frame(minWidth: 840, minHeight: 620)
        }
        .windowResizability(.contentMinSize)
        .commands {
            FeedbackCommands()   // Help → Send Feedback…

            // App menu, under About, where Mac apps keep it.
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater)
            }

            // Help menu, beside Send Feedback. Never shown unprompted.
            CommandGroup(after: .help) {
                Button("Leave a Tip…") { TipJar.open() }
            }

            CommandGroup(replacing: .newItem) {
                Button("New Project…") { store.isShowingNewProject = true }
                    .keyboardShortcut("n", modifiers: .command)
                Divider()
                Button("Add Main Folder…") { store.chooseMainFolder() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Choose Projects…") { store.beginCuration() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(store.roots.isEmpty)
            }

            CommandMenu("Projects") {
                Button(store.selectedProject.map { store.isFavorite($0) } == true
                       ? "Remove from Favorites" : "Add to Favorites") {
                    store.toggleFavoriteForSelection()
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(store.selectedProject == nil)

                Button("Rename…") {
                    if let project = store.selectedProject { store.beginRenaming(project) }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.selectedProject == nil)

                Button("Reveal in Finder") {
                    if let project = store.selectedProject { store.revealProject(project) }
                }
                .disabled(store.selectedProject == nil)

                Divider()

                Button("Collapse All Sections") { store.setAllSectionsExpanded(false) }
                Button("Expand All Sections") { store.setAllSectionsExpanded(true) }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                .environmentObject(updater)
        }

        FeedbackWindow(outbox: feedback)
    }
}
