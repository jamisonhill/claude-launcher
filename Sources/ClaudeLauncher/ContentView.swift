import SwiftUI

// MARK: - Main window

struct ContentView: View {
    @EnvironmentObject private var store: LauncherStore

    var body: some View {
        NavigationSplitView {
            ProjectSidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 265, max: 360)
        } detail: {
            if store.selectedProject != nil {
                LaunchPanel()
            } else {
                EmptyStatePanel()
            }
        }
        .sheet(isPresented: $store.isShowingSetup) {
            SetupSheet().environmentObject(store)
        }
        .alert("Rename Project", isPresented: Binding(
            get: { store.renamingProject != nil },
            set: { if !$0 { store.renamingProject = nil } })) {
            TextField("Name", text: $store.renameProjectText)
            Button("Cancel", role: .cancel) { store.renamingProject = nil }
            Button("Rename") {
                if let project = store.renamingProject {
                    store.setAlias(store.renameProjectText, for: project)
                }
                store.renamingProject = nil
            }
        } message: {
            Text("Only changes the name shown in the app. The folder “\(store.renamingProject?.name ?? "")” keeps its name. Leave blank to use the folder name.")
        }
        .sheet(isPresented: $store.isShowingNewProject) {
            NewProjectSheet().environmentObject(store)
        }
        // Asked once the new project's session is open.
        .alert("Keep “\(store.pendingNewProject?.name ?? "")” in the sidebar?",
               isPresented: Binding(get: { store.pendingNewProject != nil },
                                    set: { if !$0 { store.resolvePendingNewProject(keep: false) } }),
               actions: {
                   Button("Keep") { store.resolvePendingNewProject(keep: true) }
                   Button("Don't Keep", role: .cancel) { store.resolvePendingNewProject(keep: false) }
               },
               message: { Text("The folder stays on disk either way.") })
        .alert("Couldn't launch",
               isPresented: Binding(get: { store.errorMessage != nil },
                                    set: { if !$0 { store.errorMessage = nil } }),
               actions: { Button("OK", role: .cancel) { store.errorMessage = nil } },
               message: { Text(store.errorMessage ?? "") })
    }
}

// MARK: - Sidebar

private struct ProjectSidebar: View {
    @EnvironmentObject private var store: LauncherStore
    @State private var newSectionName = ""
    @State private var isAddingSection = false
    @State private var renamingSection: LibrarySection?
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 0) {
            if store.needsSetup {
                WelcomeSidebar()
            } else {
                projectList
                Divider()
                addSectionBar
            }
        }
        .searchable(text: $store.searchText,
                    placement: .sidebar,
                    prompt: "Search projects")
        .toolbar {
            ToolbarItem {
                Button {
                    store.setAllSectionsExpanded(store.allSectionsCollapsed)
                } label: {
                    Image(systemName: store.allSectionsCollapsed
                          ? "rectangle.expand.vertical"
                          : "rectangle.compress.vertical")
                }
                .help(store.allSectionsCollapsed ? "Expand all sections" : "Collapse all sections")
                .disabled(store.isSearching || store.needsSetup)
            }
            ToolbarItem {
                Menu {
                    Button("New Project…") { store.isShowingNewProject = true }
                    Divider()
                    Button("Choose Projects…") { store.beginCuration() }
                        .disabled(store.roots.isEmpty)
                    Button("Add Main Folder…") { store.chooseMainFolder() }
                    Divider()
                    Button("New Section…") { isAddingSection = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("Library options")
            }
        }
        .alert("New Section", isPresented: $isAddingSection) {
            TextField("Name", text: $newSectionName)
            Button("Cancel", role: .cancel) { newSectionName = "" }
            Button("Add") {
                store.addSection(named: newSectionName)
                newSectionName = ""
            }
        } message: {
            Text("Sections let you group projects however you like.")
        }
        .alert("Rename Section", isPresented: Binding(
            get: { renamingSection != nil },
            set: { if !$0 { renamingSection = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingSection = nil }
            Button("Rename") {
                if let section = renamingSection {
                    store.renameSection(section, to: renameText)
                }
                renamingSection = nil
            }
        }
    }

    // MARK: List

    private var projectList: some View {
        List(selection: Binding(
            get: { store.selectedPath },
            set: { newValue in
                // Selection must route through select() so the launch settings
                // for that project get restored too.
                if let newValue,
                   let project = store.projects.first(where: { $0.path == newValue }) {
                    store.select(project)
                }
            }
        )) {
            if store.isSearching {
                // A flat list of matches: sections only get in the way once you
                // know what you're after, and a match inside a collapsed
                // section reads as "no such project".
                ForEach(store.filteredProjects) { project in
                    ProjectRow(project: project, showsPath: true).tag(project.path)
                }
            } else {
                specialSections
                userSections
                unsortedSection
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if store.isSearching && store.filteredProjects.isEmpty {
                ContentUnavailableView.search(text: store.searchText)
            }
        }
    }

    @ViewBuilder
    private var specialSections: some View {
        if !store.favoriteProjects.isEmpty {
            Section(isExpanded: store.expansionBinding(for: LauncherStore.favoritesSection)) {
                ForEach(store.favoriteProjects) { project in
                    ProjectRow(project: project, showsPath: false).tag(project.path)
                }
                // Dragging only makes sense in the user's own order.
                .onMove(perform: store.sortOrder(for: LauncherStore.favoritesSection) == .manual
                        ? { store.moveFavorites(fromOffsets: $0, toOffset: $1) } : nil)
            } header: {
                SidebarSectionHeader(title: "FAVORITES", icon: "star.fill",
                                     count: store.favoriteProjects.count)
                    .contextMenu { SortMenu(key: LauncherStore.favoritesSection) }
            }
        }

        if !store.recentProjects.isEmpty {
            Section(isExpanded: store.expansionBinding(for: LauncherStore.recentSection)) {
                ForEach(store.recentProjects) { project in
                    ProjectRow(project: project, showsPath: false).tag(project.path)
                }
            } header: {
                SidebarSectionHeader(title: "RECENT", icon: "clock",
                                     count: store.recentProjects.count)
            }
        }
    }

    @ViewBuilder
    private var userSections: some View {
        ForEach(store.sections) { section in
            Section(isExpanded: store.expansionBinding(for: section.id.uuidString)) {
                ForEach(store.projects(in: section)) { project in
                    ProjectRow(project: project, showsPath: false).tag(project.path)
                }
                .onMove(perform: store.sortOrder(for: section.id.uuidString) == .manual
                        ? { store.moveProjects(in: section, fromOffsets: $0, toOffset: $1) } : nil)
            } header: {
                SidebarSectionHeader(title: section.name.uppercased(), icon: nil,
                                     count: section.projectPaths.count)
                    .contextMenu {
                        Button("Rename…") {
                            renameText = section.name
                            renamingSection = section
                        }
                        SortMenu(key: section.id.uuidString)
                        Divider()
                        Button("Delete Section", role: .destructive) {
                            store.deleteSection(section)
                        }
                    }
            }
            // Dropping onto a section files the project there. The context menu
            // on each row does the same thing, since cross-section dragging in
            // a sidebar List is easy to miss and easy to fumble.
            .dropDestination(for: String.self) { paths, _ in
                for path in paths { store.move(projectPath: path, toSection: section.id) }
                return !paths.isEmpty
            }
        }
    }

    @ViewBuilder
    private var unsortedSection: some View {
        let unsorted = store.unsortedProjects
        if !unsorted.isEmpty {
            Section(isExpanded: store.expansionBinding(for: LauncherStore.unsortedSection)) {
                ForEach(unsorted) { project in
                    ProjectRow(project: project, showsPath: false).tag(project.path)
                }
            } header: {
                SidebarSectionHeader(title: "UNSORTED", icon: "tray",
                                     count: unsorted.count)
                    .contextMenu { SortMenu(key: LauncherStore.unsortedSection) }
            }
            .dropDestination(for: String.self) { paths, _ in
                for path in paths { store.move(projectPath: path, toSection: nil) }
                return !paths.isEmpty
            }
        }
    }

    private var addSectionBar: some View {
        Button {
            isAddingSection = true
        } label: {
            Label("New Section", systemImage: "plus")
                .font(.system(size: 11))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sidebar pieces

/// "Sort By" submenu for a section header's context menu. An inline picker
/// inside a menu shows a checkmark next to the current choice.
private struct SortMenu: View {
    @EnvironmentObject private var store: LauncherStore
    let key: String

    var body: some View {
        Menu("Sort By") {
            Picker("Sort By", selection: Binding(
                get: { store.sortOrder(for: key) },
                set: { store.setSortOrder($0, for: key) })) {
                ForEach(store.sortOptions(for: key)) { order in
                    Text(order.label).tag(order)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}

private struct SidebarSectionHeader: View {
    let title: String
    let icon: String?
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9)).frame(width: 11)
            }
            Text(title).lineLimit(1).truncationMode(.tail)
            Text("\(count)").foregroundStyle(.tertiary).padding(.leading, 1)
        }
        .help(title)
    }
}

private struct ProjectRow: View {
    @EnvironmentObject private var store: LauncherStore
    let project: Project
    let showsPath: Bool

    @State private var isHovering = false

    private var isFavorite: Bool { store.isFavorite(project) }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: project.isGitRepo ? "folder.badge.gearshape" : "folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(store.displayName(for: project))
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showsPath {
                    Text(project.displayPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer(minLength: 4)

            // The star's space is always reserved and only its opacity changes.
            // Showing and hiding the view itself reflowed the row's text every
            // time the pointer crossed it.
            Button { store.toggleFavorite(project) } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 11))
                    .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 14)
            .opacity(isFavorite ? 1 : (isHovering ? 0.55 : 0))
            .help(isFavorite ? "Remove from favorites" : "Add to favorites")
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .draggable(project.path)
        .contextMenu {
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                store.toggleFavorite(project)
            }

            Menu("Move to Section") {
                ForEach(store.sections) { section in
                    Button(section.name) {
                        store.move(projectPath: project.path, toSection: section.id)
                    }
                }
                if !store.sections.isEmpty { Divider() }
                Button("Unsorted") {
                    store.move(projectPath: project.path, toSection: nil)
                }
            }

            Button("Rename…") { store.beginRenaming(project) }

            Divider()
            Button("Reveal in Finder") { store.revealProject(project) }
                // Nothing to reveal once the folder has moved or been deleted.
                .disabled(!store.folderExists(project))

            Divider()
            // Removes it from the app only; the folder on disk is untouched.
            Button("Remove from Sidebar") { store.removeProject(project) }
        }
    }
}

private struct WelcomeSidebar: View {
    @EnvironmentObject private var store: LauncherStore

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            VStack(spacing: 4) {
                Text("No projects yet")
                    .font(.system(size: 13, weight: .medium))
                Text("Point the app at the folder your projects live in.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button(store.roots.isEmpty ? "Choose Folder…" : "Choose Projects…") {
                if store.roots.isEmpty { store.chooseMainFolder() } else { store.beginCuration() }
            }
            .controlSize(.small)
            Button("New Project…") { store.isShowingNewProject = true }
                .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Launch panel

private struct LaunchPanel: View {
    @EnvironmentObject private var store: LauncherStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                toolPicker
                // Groups come from the selected tool, so a CLI without a given
                // concept simply has no control for it rather than a dead one.
                if let group = store.selectedTool.modelGroup {
                    cardGroup(group, selection: $store.modelID)
                }
                if let group = store.selectedTool.permissionGroup {
                    cardGroup(group, selection: $store.permissionID)
                }
                if let group = store.selectedTool.effortGroup {
                    segmentedGroup(group, selection: $store.effortID)
                }
                if store.selectedTool.supportsFirstCommand {
                    firstCommandPicker
                }
                themePicker
                launchButton
                commandPreview
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Nil in normal use. The screenshot demo can open scrolled to the
        // bottom, where the theme picker and Launch button are.
        .defaultScrollAnchor(AppPaths.demoScrollsToBottom ? .bottom : nil)
    }

    private var contentWidth: CGFloat { 430 }

    @ViewBuilder
    private var header: some View {
        if let project = store.selectedProject {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Text(store.displayName(for: project))
                        .font(.system(size: 22, weight: .semibold))
                    Button { store.toggleFavorite(project) } label: {
                        Image(systemName: store.isFavorite(project) ? "star.fill" : "star")
                            .font(.system(size: 15))
                            .foregroundStyle(store.isFavorite(project) ? Color.yellow : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(store.isFavorite(project) ? "Remove from favorites (⌘D)" : "Add to favorites (⌘D)")
                }

                Text(project.displayPath)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if let note = store.resumeNote {
                    ResumeNoteBanner(note: note)
                        .padding(.top, 3)
                }

                HStack(spacing: 14) {
                    Label(project.isGitRepo ? "git repo" : "no git repo",
                          systemImage: "arrow.triangle.branch")
                    if let section = store.section(containing: project.path) {
                        Label(section.name, systemImage: "square.stack")
                    }
                    if let lastUsed = store.lastUsedDescription(for: project) {
                        Label(lastUsed, systemImage: "clock")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
            }
        }
    }

    /// Tool chooser. Hidden when only one tool is installed, so the single-tool
    /// setup this app started as looks exactly as it did before.
    @ViewBuilder
    private var toolPicker: some View {
        if store.availableTools.count > 1, let project = store.selectedProject {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("TOOL")
                Picker("", selection: Binding(
                    get: { store.selectedTool.id },
                    set: { store.selectTool($0, for: project) })) {
                    ForEach(store.availableTools) { resolved in
                        Text(resolved.tool.name).tag(resolved.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: contentWidth)
            }
        }
    }

    /// A group rendered as selectable cards, two across.
    private func cardGroup(_ group: OptionGroup,
                           selection: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(group.label)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)],
                      spacing: 8) {
                ForEach(group.options) { option in
                    OptionCard(title: option.displayName,
                               subtitle: option.subtitle,
                               isSelected: selection.wrappedValue == option.id,
                               isDangerous: option.isDangerous) {
                        selection.wrappedValue = option.id
                    }
                }
            }
            .frame(maxWidth: contentWidth)

            if let footnote = group.footnote {
                Text(footnote)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: contentWidth, alignment: .leading)
            }
        }
    }

    /// A group rendered as a segmented control, with an optional "Default".
    private func segmentedGroup(_ group: OptionGroup,
                                selection: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(group.label)
            Picker("", selection: selection) {
                if group.allowsUnset {
                    Text("Default").tag(String?.none)
                }
                ForEach(group.options) { option in
                    Text(option.displayName).tag(String?.some(option.id))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: contentWidth)
        }
    }

    private var firstCommandPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("FIRST COMMAND")
            Picker("", selection: Binding(
                get: { store.firstCommand },
                set: { store.firstCommand = $0 })) {
                Text(FirstCommand.unsetLabel).tag(FirstCommand?.none)
                ForEach(FirstCommand.allCases) { command in
                    Text(command.displayName).tag(FirstCommand?.some(command))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: contentWidth)

            Text("""
                 Runs as the session's opening prompt, so resuming starts as \
                 soon as the window opens.
                 """)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var themePicker: some View {
        if !store.availableThemes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("TERMINAL THEME")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)],
                          spacing: 8) {
                    ThemeSwatch(name: nil,
                                isSelected: store.terminalTheme == nil) {
                        store.terminalTheme = nil
                    }
                    ForEach(store.availableThemes, id: \.self) { theme in
                        ThemeSwatch(name: theme,
                                    isSelected: store.terminalTheme == theme) {
                            store.terminalTheme = theme
                        }
                    }
                }
                .frame(maxWidth: contentWidth)

                Text("Colors the Terminal window so concurrent sessions are tellable apart. The window is titled after the project.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: contentWidth, alignment: .leading)
            }
        }
    }

    private var launchButton: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                store.launch()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill")
                    Text("Launch").fontWeight(.semibold)
                }
                .frame(maxWidth: contentWidth)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: [])
            .disabled(store.selectedToolPath == nil)

            if store.selectedToolPath == nil {
                Label("The `\(store.selectedTool.binary)` command wasn't found on this machine.",
                      systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            } else if let note = store.lastLaunchNote {
                Label(note, systemImage: "checkmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var commandPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("WILL RUN")
            Text(store.commandPreview)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: contentWidth, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.08)))
        }
    }
}

// MARK: - Small components

/// A selectable card used for models and permission modes.
private struct OptionCard: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let isDangerous: Bool
    let action: () -> Void

    private var accent: Color { isDangerous ? .red : .accentColor }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if isDangerous {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.red)
                        }
                        Text(title).font(.system(size: 13, weight: .medium))
                    }
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? accent.opacity(0.12) : Color.secondary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? accent.opacity(0.6) : Color.secondary.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Where the project left off, from its `.planning/RESUME.md`.
///
/// Sits directly under the path because it answers the question you actually
/// have when picking a project — is this one ready to work on, or waiting on
/// something? A blocked project is tinted so it reads differently from one
/// with a step ready to take.
private struct ResumeNoteBanner: View {
    let note: ResumeNote

    private var icon: String {
        switch note.kind {
        case .blocked: return "exclamationmark.triangle.fill"
        case .nextStep: return "arrow.forward.circle"
        case .context: return "pause.circle"
        }
    }

    private var tint: Color {
        switch note.kind {
        case .blocked: return .orange
        case .nextStep: return .secondary
        case .context: return .secondary
        }
    }

    private var label: String {
        switch note.kind {
        case .blocked: return "Blocked"
        case .nextStep: return "Next"
        case .context: return "Paused"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                // Keep the glyph on the first line of wrapped text.
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tint)
                    .tracking(0.6)

                Text(note.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    // Two lines is enough for the gist; the tooltip has the
                    // rest, and the note itself is one click away in Finder.
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(note.kind == .blocked
                      ? Color.orange.opacity(0.10)
                      : Color.secondary.opacity(0.07))
        )
        .help(note.pausedDate.map { "\(note.summary)\n\nPaused \($0)" } ?? note.summary)
    }
}

/// A Terminal profile swatch showing the profile's real colours.
private struct ThemeSwatch: View {
    let name: String?
    let isSelected: Bool
    let action: () -> Void

    private var background: Color {
        guard let name, let color = TerminalThemes.backgroundColor(forProfile: name) else {
            return Color.secondary.opacity(0.15)
        }
        return Color(nsColor: color)
    }

    private var foreground: Color {
        guard let name, let color = TerminalThemes.textColor(forProfile: name) else {
            return Color.secondary
        }
        return Color(nsColor: color)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                // Draw the profile's own colours so the choice is visual rather
                // than a list of names you'd have to remember.
                Text(name ?? "Default")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(background)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                              lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name ?? "Terminal's default profile")
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .tracking(0.6)
    }
}

private struct EmptyStatePanel: View {
    @EnvironmentObject private var store: LauncherStore

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: store.needsSetup ? "folder.badge.plus" : "square.grid.2x2")
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)

            Text(store.needsSetup ? "Welcome to OWL" : "Select a project")
                .font(.system(size: 15, weight: .medium))

            Text(store.needsSetup
                 ? "Choose the folder your projects live in. You'll get a list of everything inside it and pick which ones are real projects."
                 : "Pick a project on the left to start a session there.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            if store.needsSetup {
                Button(store.roots.isEmpty ? "Choose Folder…" : "Choose Projects…") {
                    if store.roots.isEmpty { store.chooseMainFolder() } else { store.beginCuration() }
                }
                .controlSize(.large)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
