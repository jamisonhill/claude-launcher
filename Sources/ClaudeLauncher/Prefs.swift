import Foundation

// MARK: - On-disk state
//
// Four JSON files in ~/Library/Application Support/ClaudeLauncher/ :
// (the folder keeps the old name deliberately — renaming it at the rebrand
// would have orphaned every existing library, and nobody sees it)
//
//   config.json   – which folders to scan for candidates
//   library.json  – the curated projects and the user's sidebar sections
//   prefs.json    – per-project launch choices, favorites, recency
//   tools.json    – custom AI tools, per-tool extra args, disabled built-ins
//
// All four decode field-by-field with `decodeIfPresent`, so adding a setting
// in a later version can't make an older file fail to load and silently reset
// somebody's configuration.

enum AppPaths {

    /// The home folder that `~` means in paths the app shows and stores.
    ///
    /// Debug builds can point this, and the support folder below, at a
    /// made-up setup (OWL_DEMO_HOME and OWL_DEMO_DIR) so the support-site
    /// screenshots never show anyone's real projects. Release builds ignore
    /// both variables.
    static var home: String {
        #if DEBUG
        if let demo = ProcessInfo.processInfo.environment["OWL_DEMO_HOME"] { return demo }
        #endif
        return NSHomeDirectory()
    }

    /// A path as the screen should show it. Unchanged in normal use; in the
    /// screenshot demo, both the made-up home and the real one read as "~",
    /// so no real username appears on the support site.
    static func forDisplay(_ text: String) -> String {
        #if DEBUG
        if ProcessInfo.processInfo.environment["OWL_DEMO_HOME"] != nil {
            return text
                .replacingOccurrences(of: home, with: "~")
                .replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        #endif
        return text
    }

    /// Screenshot demo only: open the launch panel scrolled to the bottom.
    static var demoScrollsToBottom: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["OWL_DEMO_SCROLL_BOTTOM"] != nil
        #else
        return false
        #endif
    }

    /// Expands a leading `~` against `home`.
    static func expandingTilde(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return home + path.dropFirst()
    }

    static var supportDirectory: URL {
        #if DEBUG
        if let demo = ProcessInfo.processInfo.environment["OWL_DEMO_DIR"] {
            return URL(fileURLWithPath: demo, isDirectory: true)
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let dir = base.appendingPathComponent("ClaudeLauncher", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }

    static var configFile: URL { supportDirectory.appendingPathComponent("config.json") }
    static var libraryFile: URL { supportDirectory.appendingPathComponent("library.json") }
    static var prefsFile: URL { supportDirectory.appendingPathComponent("prefs.json") }
    static var toolsFile: URL { supportDirectory.appendingPathComponent("tools.json") }

    /// Generated launch scripts and Terminal profiles live here.
    static var sessionsDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }
}

/// Which directories get searched when looking for candidate projects.
struct Config: Codable {

    /// Main folders to search. `~` is expanded at scan time.
    ///
    /// Empty by default: the app has no way to know where a given person keeps
    /// their code, so a fresh install asks rather than guessing at paths that
    /// exist on only one machine.
    var roots: [String] = []

    /// Folder names never offered as candidates (build output, caches…).
    var excludes: [String] = [
        "node_modules", "_archive", "Archive", "archive", ".git", ".build",
        "build", "dist", "out", "venv", ".venv", "__pycache__", "DerivedData",
        "Pods", ".next", ".cache", "vendor", "target", "Library", "Applications"
    ]

    private enum CodingKeys: String, CodingKey { case roots, excludes }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        roots = try c.decodeIfPresent([String].self, forKey: .roots) ?? d.roots
        excludes = try c.decodeIfPresent([String].self, forKey: .excludes) ?? d.excludes
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: AppPaths.configFile),
              let decoded = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(self).write(to: AppPaths.configFile)
    }
}

/// The curated project set and how the user has arranged it.
struct Library: Codable {

    /// Every project the user ticked in the setup sheet.
    var projects: [Project] = []

    /// User-created sidebar sections, in display order.
    var sections: [LibrarySection] = []

    private enum CodingKeys: String, CodingKey { case projects, sections }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        sections = try c.decodeIfPresent([LibrarySection].self, forKey: .sections) ?? []
    }

    static func load() -> Library {
        guard let data = try? Data(contentsOf: AppPaths.libraryFile),
              let decoded = try? JSONDecoder().decode(Library.self, from: data) else {
            return Library()
        }
        return decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(self).write(to: AppPaths.libraryFile)
    }

    /// Projects not filed into any section. They surface under "Unsorted" so a
    /// newly added project can never be invisible.
    var unsortedProjects: [Project] {
        let filed = Set(sections.flatMap(\.projectPaths))
        return projects.filter { !filed.contains($0.path) }
    }
}

/// Per-project launch choices and sidebar state.
struct Prefs: Codable {

    /// Which AI tool a project launches with. Absent means Claude, so every
    /// project predating multi-tool support keeps its old behaviour.
    var tool: [String: String] = [:]

    // The three option dictionaries below hold *option ids* rather than typed
    // enum cases, because the set of valid values now depends on the tool.
    // Claude's ids are unchanged ("opus", "bypassPermissions", "high"), so an
    // existing prefs.json decodes with every per-project choice intact.
    //
    // They are keyed by `optionKey(project:tool:)`, not by path alone: Claude
    // keeps the bare project path it has always used, and other tools get a
    // suffixed key. That way trying Gemini on a project and switching back
    // doesn't cost you the Claude settings you had there.
    var lastModel: [String: String] = [:]
    var permissionMode: [String: String] = [:]
    /// Absent means "don't pass the effort flag", letting the tool decide.
    var effort: [String: String] = [:]
    /// Terminal profile name chosen per project, e.g. "Ocean".
    var terminalTheme: [String: String] = [:]
    /// Absent means the session opens with no prompt, which is the default.
    var firstCommand: [String: FirstCommand] = [:]
    var lastUsed: [String: Date] = [:]
    var favorites: [String] = []

    /// Key under which a project's choices are stored for a given tool.
    ///
    /// The separator is a control character rather than something like "#",
    /// which is perfectly legal in a macOS path and would let a project named
    /// "foo#gemini" collide with another project's Gemini settings.
    static func optionKey(project path: String, tool toolID: String) -> String {
        toolID == AITool.claude.id ? path : "\(path)\u{1}\(toolID)"
    }

    /// Sidebar sections the user has explicitly opened or closed. Only explicit
    /// choices are stored, so a section added later gets the sensible default
    /// rather than inheriting a stale entry.
    var sectionExpanded: [String: Bool] = [:]

    /// Display names the user gave projects, keyed by path. The folder on
    /// disk is never renamed — this only changes what the app shows.
    var aliases: [String: String] = [:]

    /// Sort order per sidebar section, keyed like `sectionExpanded`. Absent
    /// means the section's default (manual, or name for Unsorted).
    var sectionSort: [String: SectionSort] = [:]

    private enum CodingKeys: String, CodingKey {
        case tool, lastModel, permissionMode, effort, terminalTheme, firstCommand
        case lastUsed, favorites, sectionExpanded, aliases, sectionSort
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decodeIfPresent([String: String].self, forKey: .tool) ?? [:]
        lastModel = try c.decodeIfPresent([String: String].self, forKey: .lastModel) ?? [:]
        permissionMode = try c.decodeIfPresent([String: String].self, forKey: .permissionMode) ?? [:]
        effort = try c.decodeIfPresent([String: String].self, forKey: .effort) ?? [:]
        terminalTheme = try c.decodeIfPresent([String: String].self, forKey: .terminalTheme) ?? [:]
        firstCommand = try c.decodeIfPresent([String: FirstCommand].self, forKey: .firstCommand) ?? [:]
        lastUsed = try c.decodeIfPresent([String: Date].self, forKey: .lastUsed) ?? [:]
        favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
        sectionExpanded = try c.decodeIfPresent([String: Bool].self, forKey: .sectionExpanded) ?? [:]
        aliases = try c.decodeIfPresent([String: String].self, forKey: .aliases) ?? [:]
        // try? so an unknown sort value from a future version resets just the
        // sort orders instead of failing the whole file.
        sectionSort = (try? c.decodeIfPresent([String: SectionSort].self, forKey: .sectionSort)) ?? [:]
    }

    static func load() -> Prefs {
        let decoder = JSONDecoder()
        // Must match the encoder below, or every stored date fails to parse and
        // the Recent list silently comes back empty.
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: AppPaths.prefsFile),
              let decoded = try? decoder.decode(Prefs.self, from: data) else {
            return Prefs()
        }
        return decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(self).write(to: AppPaths.prefsFile)
    }
}
