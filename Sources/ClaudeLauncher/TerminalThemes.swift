import AppKit
import Foundation

// MARK: - Terminal colour themes
//
// Goal: each project's window opens in its own colour scheme, so several
// concurrent sessions are tellable apart at a glance.
//
// How: Terminal reads `.terminal` files, which are plists describing a window
// profile. A profile may carry a `CommandString`, so opening one gets us a new
// window with chosen colours *and* our launch script, with no Apple Events
// involved — the same reason the plain `.command` path avoids AppleScript.
//
// Colours come from the profiles already installed in Terminal. That means the
// palette matches what the user already knows, and it stays correct on a
// machine with a completely different set.
//
// Only dark profiles are offered, and only the five most visually distinct of
// them — see `availableProfileNames`. On top of those, the app ships its own
// built-in themes (`builtInThemes`), defined here as colours rather than read
// from Terminal, so they exist on every machine.
//
// One wrinkle worth knowing: opening a `.terminal` file *installs* it as a
// profile, named after the file ("OWL - Clear Dark"). If that name is taken,
// Terminal adds a number ("OWL - Clear Dark 2", "… 3") rather than replacing
// it, so every themed launch used to leave one more profile behind — 90 had
// piled up on the developer's machine. `profileCleanupCommand` clears them
// out from inside each themed session. The user's own profiles are read but
// never modified.

/// A theme the app defines itself rather than reading from Terminal.
///
/// Modeled on the profiles the user reaches for most — Clear Dark and
/// Homebrew: a dark, slightly translucent background with one clear text
/// colour, nothing loud behind the text.
struct BuiltInTheme {
    let name: String
    /// Hex colour plus opacity; below 1 lets the blurred desktop show through.
    let background: (hex: UInt32, alpha: Double)
    let text: UInt32
    let boldText: UInt32
    let cursor: UInt32
    let selection: UInt32
}

enum TerminalThemes {

    /// Themes the app ships with. Each sits next to a favorite: two
    /// phosphor-on-black siblings of Homebrew, and four tinted siblings of
    /// Clear Dark.
    static let builtInThemes: [BuiltInTheme] = [
        // Homebrew's black glass, with the other classic monitor phosphors.
        BuiltInTheme(name: "Amber", background: (0x000000, 0.90),
                     text: 0xFFB000, boldText: 0xFFC94D,
                     cursor: 0xFFB000, selection: 0x5C3D00),
        BuiltInTheme(name: "Ice", background: (0x000000, 0.90),
                     text: 0x5FD7FF, boldText: 0x9BE7FF,
                     cursor: 0x5FD7FF, selection: 0x0F4A66),
        // Clear Dark's frosted look, shifted toward a hue.
        BuiltInTheme(name: "Midnight", background: (0x0B1220, 0.95),
                     text: 0xDCE3EE, boldText: 0xF2F5FA,
                     cursor: 0x8FA8CC, selection: 0x2A3D5C),
        BuiltInTheme(name: "Plum", background: (0x1E1428, 0.95),
                     text: 0xE6DDF2, boldText: 0xF4EFFA,
                     cursor: 0xB79AD9, selection: 0x4A3460),
        BuiltInTheme(name: "Forest", background: (0x0F1F17, 0.95),
                     text: 0xD8EDDF, boldText: 0xEEF8F1,
                     cursor: 0x7FC79A, selection: 0x2B4A38),
        // Old-photograph sepia: dark brown glass, warm parchment text.
        BuiltInTheme(name: "Sepia", background: (0x1F1812, 0.95),
                     text: 0xE8D5B5, boldText: 0xF3E4C8,
                     cursor: 0xC9A26B, selection: 0x4A3826),
    ]

    static func builtInTheme(named name: String) -> BuiltInTheme? {
        builtInThemes.first { $0.name == name }
    }

    /// Prefix for every profile this app installs, so ours are obvious in
    /// Terminal → Settings → Profiles and never collide with the originals.
    static let installedPrefix = "OWL — "

    /// Every prefix this app has ever installed profiles under. The app was
    /// called Claude Launcher before it could launch anything else, and those
    /// profiles are still sitting in Terminal on machines that ran it.
    private static let historicalNames = ["OWL", "Claude"]

    /// Whether a profile is one this app installed, and so must never be
    /// offered as a theme to base a new one on.
    ///
    /// Matching on `installedPrefix` alone is not enough, in two directions.
    /// Earlier versions separated with a hyphen rather than an em dash, so
    /// profiles named "Claude - Ocean" survive on machines that ran them — and
    /// being unmatched is what let them be re-picked and re-wrapped into
    /// "Claude - Claude - Ocean". The rename adds the same hazard under a new
    /// word, so every name and every dash the app has ever used has to count.
    static func isInstalledByApp(_ name: String) -> Bool {
        let separators = ["—", "–", "-"]
        return historicalNames.contains { appName in
            separators.contains { name.hasPrefix("\(appName) \($0) ") }
        }
    }

    /// How many of Terminal's own profiles the picker offers, on top of the
    /// built-in themes. Past a handful, picking one stops being a glance.
    static let maximumThemeCount = 5

    /// Backgrounds at or above this relative luminance are treated as light.
    ///
    /// Sits above Ocean (0.38) and Grass (0.37), which are vivid but still
    /// light-on-dark profiles, and below Silver Aerogel (0.57), which is not.
    private static let lightBackgroundThreshold = 0.45

    /// The themes offered in the picker, alphabetically: at most
    /// `maximumThemeCount` dark Terminal profiles, plus every built-in theme.
    ///
    /// Three filters, each earning its place:
    ///
    /// - Profiles this app installed are dropped, otherwise the picker would
    ///   slowly fill with "OWL — OWL — Ocean" style entries.
    /// - Light profiles are dropped outright.
    /// - The rest are thinned to the most visually distinct few. Terminal ships
    ///   several profiles with pure black backgrounds (Homebrew and Pro among
    ///   them); showing more than one spends a slot on a swatch the user cannot
    ///   tell from its neighbour, which is the one thing the picker exists to
    ///   let them do.
    static func availableProfileNames() -> [String] {
        guard let settings = terminalWindowSettings() else { return [] }

        let builtInNames = builtInThemes.map(\.name)

        // A Terminal profile sharing a built-in's name would be ambiguous, so
        // the built-in wins and the profile isn't offered.
        let dark = settings.keys
            .filter { !isInstalledByApp($0) && !builtInNames.contains($0) }
            .filter { isDark(profileNamed: $0) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        return (mostDistinct(among: dark, limit: maximumThemeCount) + builtInNames)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Whether a profile's background is dark enough to read as a dark theme.
    ///
    /// A profile with no `BackgroundColor` inherits Terminal's default white,
    /// so an unreadable colour means light, not "unknown" — Basic is the case
    /// that matters here.
    private static func isDark(profileNamed name: String) -> Bool {
        guard let color = backgroundColor(forProfile: name),
              let srgb = color.usingColorSpace(.sRGB) else { return false }
        return relativeLuminance(of: srgb) < lightBackgroundThreshold
    }

    /// Perceived brightness, weighting green highest and blue lowest the way
    /// the eye does. Plain averaging would call Ocean's blue as bright as
    /// Grass's green.
    private static func relativeLuminance(of color: NSColor) -> Double {
        0.2126 * color.redComponent
            + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent
    }

    /// Picks `limit` names whose background colours are as far apart as
    /// possible.
    ///
    /// Farthest-point selection: seed with the darkest, then repeatedly add
    /// whichever candidate is furthest from everything already chosen. Ties
    /// break on the incoming alphabetical order, so the result is stable across
    /// launches — a picker that reshuffled itself would be worse than one that
    /// showed too much.
    private static func mostDistinct(among names: [String], limit: Int) -> [String] {
        guard names.count > limit else { return names }

        // Profiles whose colour can't be read were already excluded by the
        // dark filter, so every name here resolves.
        let colors = names.reduce(into: [String: NSColor]()) { result, name in
            if let color = backgroundColor(forProfile: name)?.usingColorSpace(.sRGB) {
                result[name] = color
            }
        }

        var remaining = names.filter { colors[$0] != nil }
        guard let seed = remaining.min(by: {
            relativeLuminance(of: colors[$0]!) < relativeLuminance(of: colors[$1]!)
        }) else { return [] }

        var chosen = [seed]
        remaining.removeAll { $0 == seed }

        while chosen.count < limit, !remaining.isEmpty {
            let next = remaining.max { a, b in
                distanceToNearest(a, in: chosen, colors: colors)
                    < distanceToNearest(b, in: chosen, colors: colors)
            }!
            chosen.append(next)
            remaining.removeAll { $0 == next }
        }
        return chosen
    }

    /// Distance from one profile's background to the closest already-chosen
    /// one. Straight-line RGB distance is crude as a model of perception, but
    /// it separates black from navy from maroon, which is all this needs.
    private static func distanceToNearest(_ name: String,
                                          in chosen: [String],
                                          colors: [String: NSColor]) -> Double {
        guard let color = colors[name] else { return 0 }
        return chosen.compactMap { colors[$0] }.map { other in
            let dr = color.redComponent - other.redComponent
            let dg = color.greenComponent - other.greenComponent
            let db = color.blueComponent - other.blueComponent
            return (dr * dr + dg * dg + db * db).squareRoot()
        }.min() ?? 0
    }

    /// Terminal's default profile name, used when the user hasn't picked one.
    static func defaultProfileName() -> String? {
        UserDefaults(suiteName: "com.apple.Terminal")?
            .string(forKey: "Default Window Settings")
    }

    /// Background colour of a profile, for drawing swatches in the picker.
    static func backgroundColor(forProfile name: String) -> NSColor? {
        if let theme = builtInTheme(named: name) {
            return color(theme.background.hex, alpha: theme.background.alpha)
        }
        guard let profile = profileDictionary(named: name) else { return nil }
        return unarchivedColor(profile["BackgroundColor"])
    }

    /// Text colour of a profile, for drawing swatches in the picker.
    static func textColor(forProfile name: String) -> NSColor? {
        if let theme = builtInTheme(named: name) { return color(theme.text) }
        guard let profile = profileDictionary(named: name) else { return nil }
        return unarchivedColor(profile["TextColor"])
    }

    /// Builds a `.terminal` file that opens in `profileName`'s colours, titles
    /// the window `windowTitle`, and runs `scriptPath`.
    ///
    /// Returns nil when the profile can't be read, so the caller can fall back
    /// to the plain `.command` launch rather than failing outright.
    static func makeProfile(basedOn profileName: String,
                            runningScriptAt scriptPath: String,
                            windowTitle: String) -> URL? {
        let base = builtInTheme(named: profileName).map(builtInProfile)
            ?? profileDictionary(named: profileName)
        guard var profile = base else { return nil }

        let installedName = installedPrefix + profileName
        profile["name"] = installedName
        profile["type"] = "Window Settings"
        // The path has to be shell-quoted even though `RunCommandAsShell` is
        // false: Terminal still hands the string to the login shell, which
        // word-splits it. Our scripts live under "Application Support", so an
        // unquoted path fails with "no such file or directory: …/Application".
        profile["CommandString"] = Launcher.shellQuote(scriptPath)
        // Keep the command out of an extra `-c` wrapper; the script already
        // starts its own login shell and `exec`s Claude.
        profile["RunCommandAsShell"] = false
        profile["ShouldRestoreContent"] = false
        profile["WindowTitle"] = windowTitle
        // Without this the window vanishes the instant Claude exits, taking any
        // final output with it.
        profile["shellExitAction"] = 1

        let fileURL = AppPaths.sessionsDirectory
            .appendingPathComponent("\(sanitize(installedName)).terminal")

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: profile,
                                                          format: .xml,
                                                          options: 0)
            try data.write(to: fileURL)
            return fileURL
        } catch {
            // Falling back to an unthemed window is better than not launching.
            return nil
        }
    }

    // MARK: - Cleaning up installed profiles

    /// A line for the launch script that deletes this app's installed
    /// profiles which no open tab is using.
    ///
    /// Run from inside the session, where it's Terminal's own shell talking
    /// to Terminal — no Automation permission prompt, unlike the app sending
    /// Apple Events itself. Profiles in use are skipped because deleting one
    /// strips the colors from its window. So the count settles at roughly one
    /// per open themed window, and closed windows' profiles go on the next
    /// themed launch.
    ///
    /// Only names this app's files produce are touched: "OWL - …" and the
    /// older "Claude - …". Runs in the background with output discarded, so
    /// a failure (Terminal busy, scripting blocked) never delays or breaks
    /// the session.
    static let profileCleanupCommand = """
    osascript >/dev/null 2>&1 <<'OWL_CLEANUP' &!
    tell application "Terminal"
        -- One query for every tab's profile. Walking windows one by one
        -- fails if a window opens or closes mid-walk, which is exactly
        -- when this runs. Retry a few times; if the list still can't be
        -- read, delete nothing rather than risk stripping a live window.
        set perWindow to missing value
        repeat 3 times
            try
                set perWindow to name of current settings of every tab of every window
                exit repeat
            on error
                delay 1
            end try
        end repeat
        if perWindow is missing value then return
        set inUse to {}
        repeat with tabNames in perWindow
            repeat with tabName in tabNames
                set end of inUse to (tabName as text)
            end repeat
        end repeat
        set doomed to {}
        set allNames to name of every settings set
        repeat with n in allNames
            set n to n as text
            if (n starts with "OWL - " or n starts with "Claude - ") and inUse does not contain n then
                set end of doomed to n
            end if
        end repeat
        repeat with n in doomed
            try
                delete settings set (n as text)
            end try
        end repeat
    end tell
    OWL_CLEANUP
    """

    // MARK: - Built-in themes

    /// Turns a built-in theme into a Terminal profile dictionary.
    ///
    /// Starts from the user's default profile so their font and spacing carry
    /// over, then lays the theme's colours and Clear Dark's blur on top.
    private static func builtInProfile(_ theme: BuiltInTheme) -> [String: Any]? {
        var profile = defaultProfileName().flatMap(profileDictionary(named:))
            ?? profileDictionary(named: "Basic")
            ?? [:]

        // Archiving an NSColor shouldn't fail; if it somehow does, returning
        // nil makes the caller fall back to an unthemed window.
        guard let background = archived(color(theme.background.hex, alpha: theme.background.alpha)),
              let text = archived(color(theme.text)),
              let bold = archived(color(theme.boldText)),
              let cursor = archived(color(theme.cursor)),
              let selection = archived(color(theme.selection)) else { return nil }

        profile["BackgroundColor"] = background
        profile["TextColor"] = text
        profile["TextBoldColor"] = bold
        profile["CursorColor"] = cursor
        profile["SelectionColor"] = selection
        // Same frosted-glass treatment as Clear Dark and Homebrew.
        profile["BackgroundBlur"] = 0.5
        profile["BackgroundBlurInactive"] = 0
        profile["BackgroundSettingsForInactiveWindows"] = true
        profile["ProfileCurrentVersion"] = profile["ProfileCurrentVersion"] ?? 2.07
        return profile
    }

    /// An sRGB colour from a 0xRRGGBB value.
    private static func color(_ hex: UInt32, alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: CGFloat(alpha))
    }

    /// Terminal stores colours as keyed-archived NSColor blobs.
    private static func archived(_ color: NSColor) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: false)
    }

    // MARK: - Reading Terminal's preferences

    /// The "Window Settings" dictionary from Terminal's preference domain.
    private static func terminalWindowSettings() -> [String: Any]? {
        UserDefaults(suiteName: "com.apple.Terminal")?
            .dictionary(forKey: "Window Settings")
    }

    private static func profileDictionary(named name: String) -> [String: Any]? {
        terminalWindowSettings()?[name] as? [String: Any]
    }

    /// Terminal stores colours as archived NSColor blobs rather than plain
    /// numbers, so they have to be unarchived to be drawn.
    private static func unarchivedColor(_ value: Any?) -> NSColor? {
        guard let data = value as? Data else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data)
    }

    /// Strips characters that would be awkward in a filename.
    private static func sanitize(_ name: String) -> String {
        name.replacingOccurrences(of: "[^A-Za-z0-9._ -]",
                                  with: "-",
                                  options: .regularExpression)
    }
}
