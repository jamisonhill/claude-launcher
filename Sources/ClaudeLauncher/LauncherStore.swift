import AppKit
import Foundation
import SwiftUI

// MARK: - App state
//
// One observable object holds the curated library, the sidebar arrangement, the
// current selection, and the remembered launch choices.

@MainActor
final class LauncherStore: ObservableObject {

    // Library and arrangement
    @Published private(set) var projects: [Project] = []
    @Published private(set) var sections: [LibrarySection] = []
    @Published private(set) var favorites: [String] = []

    // Selection and search
    @Published var selectedPath: String?
    @Published var searchText: String = ""

    // Launch choices for the current selection
    @Published private(set) var selectedTool: AITool = .claude
    @Published var modelID: String?
    @Published var permissionID: String?
    @Published var effortID: String?
    @Published var terminalTheme: String?
    @Published var firstCommand: FirstCommand?

    /// Tools that are installed and switched on, in registry order.
    @Published private(set) var availableTools: [ResolvedTool] = []
    /// Every known tool including the missing and the disabled — Settings needs
    /// to show what wasn't found so the absence is explicable.
    @Published private(set) var allTools: [ResolvedTool] = []

    // Transient UI state
    @Published var errorMessage: String?
    @Published var lastLaunchNote: String?
    @Published var isShowingSetup = false
    @Published private(set) var candidates: [ProjectCandidate] = []
    @Published private(set) var isScanning = false

    /// Where the selected project left off, read from its `.planning/RESUME.md`.
    /// Nil when the project has no note or the note has nothing to say.
    @Published private(set) var resumeNote: ResumeNote?

    @Published private(set) var availableThemes: [String] = []
    @Published private(set) var sectionExpanded: [String: Bool] = [:]
    @Published private(set) var roots: [String] = []
    /// User-given display names, keyed by project path.
    @Published private(set) var aliases: [String: String] = [:]
    /// Per-section sort choices, keyed like `sectionExpanded`.
    @Published private(set) var sectionSort: [String: SectionSort] = [:]

    /// Folder creation dates, read once per project rather than on every
    /// sidebar redraw.
    private var creationDates: [String: Date] = [:]

    private var config: Config
    private var library: Library
    private var prefs: Prefs
    private(set) var toolSettings: ToolSettings

    /// Where the selected tool's binary lives, or nil if it isn't installed.
    var selectedToolPath: String? {
        availableTools.first { $0.id == selectedTool.id }?.path
    }

    static let favoritesSection = "FAVORITES"
    static let recentSection = "RECENT"
    static let unsortedSection = "UNSORTED"

    init() {
        self.config = Config.load()
        self.library = Library.load()
        self.prefs = Prefs.load()
        self.toolSettings = ToolSettings.load()
        self.availableThemes = TerminalThemes.availableProfileNames()
        refreshTools()

        self.projects = library.projects
        self.sections = library.sections
        self.favorites = prefs.favorites
        self.sectionExpanded = prefs.sectionExpanded
        self.roots = config.roots
        self.aliases = prefs.aliases
        self.sectionSort = prefs.sectionSort

        restoreDefaultSelection()
    }

    // MARK: - Derived values

    var selectedProject: Project? {
        guard let selectedPath else { return nil }
        return projects.first { $0.path == selectedPath }
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// True before any folder has been chosen — drives the welcome state.
    var needsSetup: Bool { roots.isEmpty || projects.isEmpty }

    var filteredProjects: [Project] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return projects }
        // Matches the alias, the real folder name, and the path, so a renamed
        // project is still findable by what it's called on disk.
        return projects.filter {
            displayName(for: $0).localizedCaseInsensitiveContains(query)
                || $0.name.localizedCaseInsensitiveContains(query)
                || $0.displayPath.localizedCaseInsensitiveContains(query)
        }
    }

    var recentProjects: [Project] {
        guard !isSearching else { return [] }
        return prefs.lastUsed
            .sorted { $0.value > $1.value }
            .prefix(5)
            .compactMap { entry in projects.first { $0.path == entry.key } }
    }

    var favoriteProjects: [Project] {
        guard !isSearching else { return [] }
        let manual = favorites.compactMap { path in projects.first { $0.path == path } }
        return sorted(manual, by: sortOrder(for: Self.favoritesSection))
    }

    /// Projects filed into a given section, in its chosen order.
    func projects(in section: LibrarySection) -> [Project] {
        let manual = section.projectPaths.compactMap { path in projects.first { $0.path == path } }
        return sorted(manual, by: sortOrder(for: section.id.uuidString))
    }

    /// Projects not filed anywhere. Surfaced under "Unsorted" so a newly added
    /// project can never be invisible.
    var unsortedProjects: [Project] {
        let filed = Set(sections.flatMap(\.projectPaths))
        let unfiled = projects.filter { !filed.contains($0.path) }
        return sorted(unfiled, by: sortOrder(for: Self.unsortedSection))
    }

    // MARK: - Names and sorting

    /// The name shown everywhere in the app: the alias if one is set,
    /// otherwise the folder name.
    func displayName(for project: Project) -> String {
        aliases[project.path] ?? project.name
    }

    /// The project whose Rename alert is showing, and the text being typed.
    @Published var renamingProject: Project?
    @Published var renameProjectText = ""

    /// Opens the Rename alert prefilled with the current display name.
    func beginRenaming(_ project: Project) {
        renameProjectText = displayName(for: project)
        renamingProject = project
    }

    /// Sets or clears a project's alias. An empty name, or the folder's own
    /// name, clears it — there's nothing to alias.
    func setAlias(_ rawName: String, for project: Project) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == project.name {
            aliases.removeValue(forKey: project.path)
        } else {
            aliases[project.path] = trimmed
        }
        prefs.aliases = aliases
        prefs.save()
    }

    /// Unsorted has no drag order of its own, so it can't be "manual".
    func sortOptions(for key: String) -> [SectionSort] {
        key == Self.unsortedSection ? [.name, .created, .lastUsed] : SectionSort.allCases
    }

    func sortOrder(for key: String) -> SectionSort {
        let stored = sectionSort[key]
        if let stored, sortOptions(for: key).contains(stored) { return stored }
        return sortOptions(for: key)[0]
    }

    func setSortOrder(_ order: SectionSort, for key: String) {
        sectionSort[key] = order
        prefs.sectionSort = sectionSort
        prefs.save()
    }

    /// Orders a section's projects. `manual` keeps the order given.
    private func sorted(_ list: [Project], by order: SectionSort) -> [Project] {
        switch order {
        case .manual:
            return list
        case .name:
            return list.sorted {
                displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending
            }
        case .created:
            // Newest first. An unreadable date sorts as oldest.
            return list.sorted { creationDate(of: $0) > creationDate(of: $1) }
        case .lastUsed:
            // Most recent first; never-launched projects fall to the bottom,
            // in name order so they don't shuffle.
            return list.sorted { a, b in
                switch (prefs.lastUsed[a.path], prefs.lastUsed[b.path]) {
                case let (x?, y?): return x > y
                case (_?, nil):    return true
                case (nil, _?):    return false
                case (nil, nil):
                    return displayName(for: a).localizedStandardCompare(displayName(for: b)) == .orderedAscending
                }
            }
        }
    }

    /// When the project's folder was created, cached after the first read.
    /// A missing or unreadable folder counts as the distant past.
    private func creationDate(of project: Project) -> Date {
        if let cached = creationDates[project.path] { return cached }
        let date = (try? FileManager.default.attributesOfItem(atPath: project.path))?[.creationDate] as? Date
            ?? .distantPast
        creationDates[project.path] = date
        return date
    }

    var launchOptions: LaunchOptions {
        LaunchOptions(tool: selectedTool,
                      modelID: modelID,
                      permissionID: permissionID,
                      effortID: effortID,
                      terminalTheme: terminalTheme,
                      firstCommand: firstCommand,
                      sessionName: selectedProject.map(displayName(for:)))
    }

    var commandPreview: String {
        guard let project = selectedProject else { return "" }
        return AppPaths.forDisplay(Launcher.commandPreview(project: project,
                                                           options: launchOptions,
                                                           toolPath: selectedToolPath))
    }

    // MARK: - Tools

    /// Re-scans for installed tools and reconciles the current selection.
    ///
    /// Called at launch and whenever tool settings change, so enabling a tool
    /// or installing one takes effect without restarting the app.
    func refreshTools() {
        allTools = ToolRegistry.resolveAll(settings: toolSettings)
        availableTools = ToolRegistry.selectable(settings: toolSettings)

        // Keep the selection valid: if the chosen tool was disabled, removed,
        // or uninstalled, fall back rather than leaving a dangling definition
        // that would launch nothing.
        if let current = availableTools.first(where: { $0.id == selectedTool.id }) {
            selectedTool = current.tool
        } else if let project = selectedProject {
            selectTool(defaultToolID(for: project), for: project, persist: false)
        } else if let first = availableTools.first {
            selectedTool = first.tool
        }
    }

    /// The tool a project should open with: whatever it last used, if that is
    /// still available, else the first one that is.
    private func defaultToolID(for project: Project) -> String {
        let stored = prefs.tool[project.path] ?? AITool.claude.id
        if availableTools.contains(where: { $0.id == stored }) { return stored }
        return availableTools.first?.id ?? AITool.claude.id
    }

    /// Switches the selected tool and restores that tool's own options for the
    /// project, so moving between tools doesn't overwrite either one's setup.
    func selectTool(_ toolID: String, for project: Project, persist: Bool = true) {
        guard let resolved = availableTools.first(where: { $0.id == toolID })
                ?? allTools.first(where: { $0.id == toolID }) else { return }
        selectedTool = resolved.tool
        restoreOptions(for: project, tool: resolved.tool)

        if persist {
            prefs.tool[project.path] = toolID
            prefs.save()
        }
    }

    /// Loads the stored option ids for a project/tool pair, falling back to the
    /// group defaults. A stored id that isn't valid for this tool is discarded
    /// rather than passed through, which is what keeps an old Claude value from
    /// becoming a bogus flag on another CLI.
    private func restoreOptions(for project: Project, tool: AITool) {
        let key = Prefs.optionKey(project: project.path, tool: tool.id)

        func restore(_ group: OptionGroup?, _ stored: String?) -> String? {
            guard let group else { return nil }
            if let stored, group.options.contains(where: { $0.id == stored }) { return stored }
            return group.allowsUnset ? nil : group.defaultOptionID
        }

        modelID = restore(tool.modelGroup, prefs.lastModel[key])
        permissionID = restore(tool.permissionGroup, prefs.permissionMode[key])
        effortID = restore(tool.effortGroup, prefs.effort[key])
        firstCommand = tool.supportsFirstCommand ? prefs.firstCommand[project.path] : nil
    }

    func setToolEnabled(_ toolID: String, _ enabled: Bool) {
        var disabled = Set(toolSettings.disabledToolIDs)
        if enabled { disabled.remove(toolID) } else { disabled.insert(toolID) }
        toolSettings.disabledToolIDs = disabled.sorted()
        toolSettings.save()
        refreshTools()
    }

    func setExtraArguments(_ raw: String, for toolID: String) {
        // Split on whitespace: enough for the flag pairs this field is for, and
        // predictable. Anything needing embedded spaces belongs in a wrapper
        // script rather than a settings field pretending to be a shell.
        let parts = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.isEmpty {
            toolSettings.extraArguments.removeValue(forKey: toolID)
        } else {
            toolSettings.extraArguments[toolID] = parts
        }
        toolSettings.save()
        refreshTools()
        if let project = selectedProject { selectTool(selectedTool.id, for: project, persist: false) }
    }

    func extraArgumentsText(for toolID: String) -> String {
        (toolSettings.extraArguments[toolID] ?? []).joined(separator: " ")
    }

    func addCustomTool(name: String, binary: String, arguments: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedBinary = binary.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty, !trimmedBinary.isEmpty else { return }

        // Derive a stable id from the name, keeping it distinct from built-ins
        // and from any custom tool already defined.
        let base = trimmedName.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var id = base.isEmpty ? "custom" : base
        let taken = Set(allTools.map(\.id))
        var suffix = 2
        while taken.contains(id) { id = "\(base)-\(suffix)"; suffix += 1 }

        let tool = AITool(id: id, name: trimmedName, binary: trimmedBinary, isBuiltIn: false)
        toolSettings.customTools.append(tool)
        setExtraArguments(arguments, for: id)   // saves and refreshes
    }

    func removeCustomTool(_ toolID: String) {
        toolSettings.customTools.removeAll { $0.id == toolID }
        toolSettings.extraArguments.removeValue(forKey: toolID)
        toolSettings.save()
        refreshTools()
    }

    func lastUsedDescription(for project: Project) -> String? {
        guard let date = prefs.lastUsed[project.path] else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last opened " + formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - Setup and curation

    /// Presents a folder chooser, records it as a root, then opens the picker.
    func chooseMainFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder your projects live in."

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        for url in panel.urls {
            let stored = abbreviatingHome(url.path)
            if !roots.contains(stored) { roots.append(stored) }
        }
        config.roots = roots
        config.save()
        beginCuration()
    }

    /// Scans the roots and opens the setup sheet.
    ///
    /// Scanning happens off the main actor: a deep walk of a large tree takes
    /// long enough to visibly stall the window otherwise.
    func beginCuration() {
        guard !roots.isEmpty else { return }
        isScanning = true
        isShowingSetup = true

        let snapshot = config
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                ProjectScanner.candidates(config: snapshot)
            }.value

            self.candidates = found
            self.isScanning = false
        }
    }

    /// Replaces the library with the chosen set, preserving existing sections.
    func applyCuration(selectedPaths: Set<String>) {
        let chosen = selectedPaths.sorted().map { ProjectScanner.project(at: $0) }
        projects = chosen
        library.projects = chosen

        // Drop references to projects that are no longer in the library, so a
        // section can't hold a path that resolves to nothing.
        let valid = Set(selectedPaths)
        for index in sections.indices {
            sections[index].projectPaths.removeAll { !valid.contains($0) }
        }
        library.sections = sections
        library.save()

        favorites.removeAll { !valid.contains($0) }
        prefs.favorites = favorites
        prefs.lastUsed = prefs.lastUsed.filter { valid.contains($0.key) }
        prefs.save()

        isShowingSetup = false
        restoreDefaultSelection()
    }

    /// Takes one project out of the library without touching the folder.
    ///
    /// This is the only way to drop a project whose folder was moved or
    /// deleted: the setup sheet lists only folders that exist on disk, so a
    /// missing one never shows there to be unticked.
    func removeProject(_ project: Project) {
        projects.removeAll { $0.path == project.path }
        library.projects = projects

        // Clear every reference to the path, the same way applyCuration does,
        // so nothing is left pointing at a project that's gone.
        for index in sections.indices {
            sections[index].projectPaths.removeAll { $0 == project.path }
        }
        library.sections = sections
        library.save()

        favorites.removeAll { $0 == project.path }
        prefs.favorites = favorites
        prefs.lastUsed.removeValue(forKey: project.path)
        aliases.removeValue(forKey: project.path)
        prefs.aliases = aliases
        prefs.save()

        if selectedPath == project.path { selectedPath = nil }
        restoreDefaultSelection()
    }

    /// Whether the project's folder is still on disk.
    func folderExists(_ project: Project) -> Bool {
        FileManager.default.fileExists(atPath: project.path)
    }

    func cancelCuration() {
        isShowingSetup = false
    }

    /// Paths already in the library, used to pre-tick the sheet on a re-run.
    var curatedPaths: Set<String> { Set(projects.map(\.path)) }

    private func restoreDefaultSelection() {
        if let selectedPath, projects.contains(where: { $0.path == selectedPath }) { return }
        if let first = recentProjects.first ?? favoriteProjects.first ?? projects.first {
            select(first)
        } else {
            selectedPath = nil
        }
    }

    private func abbreviatingHome(_ path: String) -> String {
        let home = AppPaths.home
        return path.hasPrefix(home) ? "~" + String(path.dropFirst(home.count)) : path
    }

    func removeRoot(_ path: String) {
        roots.removeAll { $0 == path }
        config.roots = roots
        config.save()
    }

    // MARK: - Sections

    func addSection(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        sections.append(LibrarySection(name: trimmed))
        persistSections()
    }

    func renameSection(_ section: LibrarySection, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        sections[index].name = trimmed
        persistSections()
    }

    /// Deletes a section. Its projects fall back to Unsorted rather than being
    /// removed from the library.
    func deleteSection(_ section: LibrarySection) {
        sections.removeAll { $0.id == section.id }
        persistSections()
    }

    func moveSections(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        sections.move(fromOffsets: offsets, toOffset: destination)
        persistSections()
    }

    /// Files a project into a section, removing it from wherever it was.
    /// Passing nil moves it back to Unsorted.
    func move(projectPath: String, toSection sectionID: UUID?) {
        for index in sections.indices {
            sections[index].projectPaths.removeAll { $0 == projectPath }
        }
        if let sectionID,
           let index = sections.firstIndex(where: { $0.id == sectionID }),
           !sections[index].projectPaths.contains(projectPath) {
            sections[index].projectPaths.append(projectPath)
        }
        persistSections()
    }

    /// Reorders projects within one section.
    func moveProjects(in section: LibrarySection,
                      fromOffsets offsets: IndexSet,
                      toOffset destination: Int) {
        guard let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        sections[index].projectPaths.move(fromOffsets: offsets, toOffset: destination)
        persistSections()
    }

    /// The section a project currently lives in, if any.
    func section(containing projectPath: String) -> LibrarySection? {
        sections.first { $0.projectPaths.contains(projectPath) }
    }

    private func persistSections() {
        library.sections = sections
        library.save()
    }

    // MARK: - Favorites

    func isFavorite(_ project: Project) -> Bool { favorites.contains(project.path) }

    func toggleFavorite(_ project: Project) {
        if let index = favorites.firstIndex(of: project.path) {
            favorites.remove(at: index)
        } else {
            favorites.append(project.path)
        }
        prefs.favorites = favorites
        prefs.save()
    }

    func moveFavorites(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        favorites.move(fromOffsets: offsets, toOffset: destination)
        prefs.favorites = favorites
        prefs.save()
    }

    func toggleFavoriteForSelection() {
        guard let project = selectedProject else { return }
        toggleFavorite(project)
    }

    // MARK: - Section collapsing

    /// Favorites and Recent open by default; everything else starts collapsed,
    /// which is what keeps a large library readable on launch.
    func defaultExpanded(_ key: String) -> Bool {
        key == Self.favoritesSection || key == Self.recentSection
    }

    func isExpanded(_ key: String) -> Bool {
        sectionExpanded[key] ?? defaultExpanded(key)
    }

    func expansionBinding(for key: String) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.isExpanded(key) ?? true },
            set: { [weak self] isExpanded in
                guard let self else { return }
                self.sectionExpanded[key] = isExpanded
                self.prefs.sectionExpanded = self.sectionExpanded
                self.prefs.save()
            }
        )
    }

    private var visibleSectionKeys: [String] {
        var keys = sections.map(\.id.uuidString)
        if !favoriteProjects.isEmpty { keys.append(Self.favoritesSection) }
        if !recentProjects.isEmpty { keys.append(Self.recentSection) }
        if !unsortedProjects.isEmpty { keys.append(Self.unsortedSection) }
        return keys
    }

    var allSectionsCollapsed: Bool {
        let keys = visibleSectionKeys
        return !keys.isEmpty && keys.allSatisfy { !isExpanded($0) }
    }

    func setAllSectionsExpanded(_ expanded: Bool) {
        for key in visibleSectionKeys { sectionExpanded[key] = expanded }
        prefs.sectionExpanded = sectionExpanded
        prefs.save()
    }

    // MARK: - Selection

    /// Selects a project and restores whatever launch settings were used there.
    func select(_ project: Project) {
        selectedPath = project.path
        // Restores the tool this project last used along with that tool's own
        // options; persist:false because selecting isn't a change worth writing.
        selectTool(defaultToolID(for: project), for: project, persist: false)
        // A theme saved before the picker narrowed to five dark ones may no
        // longer be on offer. Dropping it keeps the window's colours and the
        // selected swatch in agreement; otherwise the project would go on
        // launching in a theme with nothing in the picker showing as picked.
        terminalTheme = prefs.terminalTheme[project.path]
            .flatMap { availableThemes.contains($0) ? $0 : nil }
        lastLaunchNote = nil
        // Read on selection rather than caching at load: the note changes
        // outside the app, whenever a session ends, and these files are small
        // enough that re-reading one is cheaper than tracking staleness.
        resumeNote = ResumeNote.load(forProjectAt: project.path)
    }

    // MARK: - Launching

    func launch() {
        guard let project = selectedProject else { return }

        do {
            // The Terminal window is titled with the alias, if any.
            try Launcher.launch(project: titled(project), options: launchOptions)

            // Only record the launch once it actually succeeded, so a failed
            // attempt doesn't pollute the Recent list.
            let key = Prefs.optionKey(project: project.path, tool: selectedTool.id)
            prefs.tool[project.path] = selectedTool.id
            prefs.lastModel[key] = modelID
            prefs.permissionMode[key] = permissionID
            prefs.effort[key] = effortID
            prefs.terminalTheme[project.path] = terminalTheme
            prefs.firstCommand[project.path] = firstCommand
            prefs.lastUsed[project.path] = Date()
            prefs.save()

            // Name the model when the tool has one, else just the tool — the
            // old note assumed every launch had a model to report.
            let model = selectedTool.modelGroup?.option(id: modelID)?.displayName
            let shown = displayName(for: project)
            lastLaunchNote = model.map { "Launched \(shown) with \(selectedTool.name) · \($0)" }
                ?? "Launched \(shown) with \(selectedTool.name)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A copy of the project carrying its display name, for launching.
    private func titled(_ project: Project) -> Project {
        Project(path: project.path, name: displayName(for: project),
                displayPath: project.displayPath, isGitRepo: project.isGitRepo)
    }

    // MARK: - New projects

    /// Drives the "New Project" sheet.
    @Published var isShowingNewProject = false

    /// A project that was just created and launched but not yet added to the
    /// library. While set, the window asks whether to keep it in the sidebar.
    @Published var pendingNewProject: Project?

    /// The options the pending project was launched with, so keeping it can
    /// remember them exactly as a normal launch would.
    private var pendingNewProjectOptions: LaunchOptions?

    /// Where the New Project sheet suggests putting the folder: next to the
    /// selected project, else in the first main folder, else the home folder.
    var defaultNewProjectLocation: String {
        if let project = selectedProject {
            return (project.path as NSString).deletingLastPathComponent
        }
        if let root = roots.first {
            return AppPaths.expandingTilde(root)
        }
        return AppPaths.home
    }

    /// Lets the user pick a parent folder for a new project. Returns nil if
    /// they cancel. "New Folder" is allowed so they can make one on the spot.
    func chooseNewProjectLocation(startingAt path: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where the new project folder should go."
        panel.directoryURL = URL(fileURLWithPath: path)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    /// The launch options a new project starts with for a given tool.
    ///
    /// If it's the tool already showing in the launch panel, the panel's
    /// current choices carry over — that's what the user is looking at. For
    /// any other tool, the tool's own defaults are used. No first command
    /// either way: /resume-work in an empty folder has nothing to resume.
    func newProjectOptions(toolID: String) -> LaunchOptions? {
        guard let resolved = availableTools.first(where: { $0.id == toolID }) else { return nil }
        let tool = resolved.tool

        if selectedProject != nil && tool.id == selectedTool.id {
            var options = launchOptions
            options.firstCommand = nil
            return options
        }

        func defaultID(_ group: OptionGroup?) -> String? {
            guard let group, !group.allowsUnset else { return nil }
            return group.defaultOptionID
        }
        return LaunchOptions(tool: tool,
                             modelID: defaultID(tool.modelGroup),
                             permissionID: defaultID(tool.permissionGroup),
                             effortID: defaultID(tool.effortGroup),
                             terminalTheme: terminalTheme,
                             firstCommand: nil)
    }

    /// Creates the project folder and launches the chosen tool in it.
    ///
    /// Returns an error message to show in the sheet, or nil on success. On
    /// success the sheet closes and the keep-in-sidebar question appears.
    func createAndLaunchProject(name rawName: String,
                                in parentPath: String,
                                toolID: String) -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)

        // Reject names that can't be a single folder: empty, path separators,
        // or "." / ".." which would point somewhere else entirely.
        guard !name.isEmpty else { return "Enter a project name." }
        guard !name.contains("/"), !name.contains(":"), name != ".", name != ".." else {
            return "A project name can't contain “/” or “:”."
        }

        let folderPath = (parentPath as NSString).appendingPathComponent(name)
        // Never reuse an existing folder — "new" should mean new, and this
        // avoids launching an AI tool into something the user didn't expect.
        guard !FileManager.default.fileExists(atPath: folderPath) else {
            return "Something named “\(name)” already exists there."
        }

        guard var options = newProjectOptions(toolID: toolID) else {
            return "That tool isn't available."
        }

        // Could fail on a read-only volume or a folder without write permission.
        do {
            try FileManager.default.createDirectory(atPath: folderPath,
                                                    withIntermediateDirectories: false)
        } catch {
            return "Couldn't create the folder: \(error.localizedDescription)"
        }

        let project = ProjectScanner.project(at: folderPath)
        // The panel's options belong to whatever project was selected; this
        // session is named after the new folder instead.
        options.sessionName = project.name
        do {
            try Launcher.launch(project: project, options: options)
        } catch {
            // The folder stays — it's empty and harmless, and deleting
            // something on the user's disk after a failure would be worse.
            return error.localizedDescription
        }

        pendingNewProjectOptions = options
        pendingNewProject = project
        isShowingNewProject = false
        let model = options.tool.modelGroup?.option(id: options.modelID)?.displayName
        lastLaunchNote = model.map { "Launched \(project.name) with \(options.tool.name) · \($0)" }
            ?? "Launched \(project.name) with \(options.tool.name)"
        return nil
    }

    /// Answers the keep-in-sidebar question for the just-created project.
    /// Not keeping it only skips the library — the folder stays on disk.
    func resolvePendingNewProject(keep: Bool) {
        defer {
            pendingNewProject = nil
            pendingNewProjectOptions = nil
        }
        guard keep, let project = pendingNewProject,
              !projects.contains(where: { $0.path == project.path }) else { return }

        projects.append(project)
        library.projects = projects
        library.save()

        // Remember the launch the same way launch() does, so it shows in
        // Recent and reopens with the same settings.
        if let options = pendingNewProjectOptions {
            let key = Prefs.optionKey(project: project.path, tool: options.tool.id)
            prefs.tool[project.path] = options.tool.id
            prefs.lastModel[key] = options.modelID
            prefs.permissionMode[key] = options.permissionID
            prefs.effort[key] = options.effortID
            prefs.terminalTheme[project.path] = options.terminalTheme
        }
        prefs.lastUsed[project.path] = Date()
        prefs.save()

        // With no main folder yet the sidebar would stay on the welcome
        // screen and hide the project just kept, so adopt its parent.
        if roots.isEmpty {
            roots = [abbreviatingHome((project.path as NSString).deletingLastPathComponent)]
            config.roots = roots
            config.save()
        }

        // select() clears the launch note; keep "Launched …" visible.
        let note = lastLaunchNote
        select(project)
        lastLaunchNote = note
    }

    // MARK: - Finder

    func revealProject(_ project: Project) {
        NSWorkspace.shared.activateFileViewerSelecting(
            [URL(fileURLWithPath: project.path)])
    }

    func revealConfigFile() {
        config.save()
        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.configFile])
    }
}
