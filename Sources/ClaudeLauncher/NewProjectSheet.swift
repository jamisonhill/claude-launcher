import SwiftUI

// MARK: - New project sheet
//
// Asks for a name and a location, creates the folder, and launches the chosen
// AI tool in it with the options from the launch panel. Whether the project
// stays in the sidebar is asked afterward, by ContentView.

struct NewProjectSheet: View {
    @EnvironmentObject private var store: LauncherStore

    @State private var name = ""
    @State private var location = ""
    @State private var toolID = ""
    @State private var errorText: String?
    @FocusState private var nameFocused: Bool

    /// What the launch will look like, e.g. "Claude · Opus · Bypass".
    private var launchSummary: String {
        guard let options = store.newProjectOptions(toolID: toolID) else { return "" }
        let tool = options.tool
        let parts = [
            tool.name,
            tool.modelGroup?.option(id: options.modelID)?.displayName,
            tool.permissionGroup?.option(id: options.permissionID)?.displayName,
            tool.effortGroup?.option(id: options.effortID)?.displayName
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// Home-relative path for display.
    private var displayLocation: String {
        let home = NSHomeDirectory()
        return location.hasPrefix(home) ? "~" + String(location.dropFirst(home.count)) : location
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("New Project")
                    .font(.system(size: 15, weight: .semibold))
                Text("Creates a folder and opens an AI session in it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Form {
                TextField("Name", text: $name, prompt: Text("my-new-project"))
                    .focused($nameFocused)
                    .onSubmit(create)

                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text(displayLocation)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(location)
                        Spacer(minLength: 4)
                        Button("Choose…") {
                            if let picked = store.chooseNewProjectLocation(startingAt: location) {
                                location = picked
                            }
                        }
                        .controlSize(.small)
                    }
                }

                // Only worth a control when there's actually a choice.
                if store.availableTools.count > 1 {
                    Picker("Tool", selection: $toolID) {
                        ForEach(store.availableTools) { resolved in
                            Text(resolved.tool.name).tag(resolved.id)
                        }
                    }
                }

                LabeledContent("Launches with") {
                    Text(launchSummary).foregroundStyle(.secondary)
                }
            }
            .formStyle(.columns)

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { store.isShowingNewProject = false }
                    .keyboardShortcut(.cancelAction)
                Button("Create & Launch", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                              || store.availableTools.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            location = store.defaultNewProjectLocation
            toolID = store.selectedTool.id
            // Fall back if the panel's tool isn't installed/enabled.
            if !store.availableTools.contains(where: { $0.id == toolID }) {
                toolID = store.availableTools.first?.id ?? ""
            }
            nameFocused = true
        }
        .onChange(of: name) { _, _ in errorText = nil }
    }

    private func create() {
        errorText = store.createAndLaunchProject(name: name, in: location, toolID: toolID)
    }
}
