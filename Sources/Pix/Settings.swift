import AmbientCore
import Foundation

/// How the Clock reads.
enum ClockStyle: String, CaseIterable {
    case system, twelveHour, twentyFourHour

    var title: String {
        switch self {
        case .system: "Follow macOS"
        case .twelveHour: "12-hour"
        case .twentyFourHour: "24-hour"
        }
    }
}

/// The app's bundle ID: its defaults' domain and its log subsystem. Here rather than in main.swift, whose globals
/// only get their values when the app runs, not under test.
let appID = Bundle.main.bundleIdentifier ?? "io.github.eslamalii.Pix"

/// What the user chose in the menu, kept in the app's user defaults.
struct Settings {
    private let defaults: UserDefaults
    let skinsFolder: URL
    /// The skins that come with Pix, inside the app; nil outside a bundle.
    let bundledSkinsFolder: URL?

    /// Tests use a separate real defaults domain; the app keeps its existing domain.
    init(defaults: UserDefaults = .standard, skinsFolder: URL = Settings.skinsFolder,
         bundledSkinsFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Skins", isDirectory: true)) {
        self.defaults = defaults
        self.skinsFolder = skinsFolder
        self.bundledSkinsFolder = bundledSkinsFolder
    }

    static var saved: Saved {
        get { Settings().saved }
        set { Settings().saved = newValue }
    }

    /// What the Routine keeps between launches.
    static var routine: Routine.Saved {
        get { Routine.Saved(garden: Settings().garden, occasionPropsPlacedOn: Settings().occasionPropsPlacedOn) }
        set { Settings().garden = newValue.garden; Settings().occasionPropsPlacedOn = newValue.occasionPropsPlacedOn }
    }

    /// What the Controller owns that Pix keeps between launches (Hide Pix, "Treat … as", the Memory, the hat and when the
    /// user was last here), each in its own key as since 1.0. Unknown overrides are dropped, and a Memory that can't be read starts over.
    var saved: Saved {
        get {
            return Saved(hidden: defaults.bool(forKey: "hidden"),
                         overrides: (defaults.dictionary(forKey: "overrides") as? [String: String] ?? [:]).compactMapValues(Override.init(stored:)),
                         memory: defaults.data(forKey: "memory").flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory(),
                         hat: defaults.string(forKey: "hat").flatMap(Hat.init(rawValue:)),
                         lastSeen: defaults.object(forKey: "lastSeen") as? Date)
        }
        nonmutating set {
            defaults.set(newValue.hidden, forKey: "hidden")
            defaults.set(newValue.overrides.mapValues(\.stored), forKey: "overrides")
            defaults.set(try? JSONEncoder().encode(newValue.memory), forKey: "memory")
            defaults.set(newValue.hat?.rawValue, forKey: "hat")
            defaults.set(newValue.lastSeen, forKey: "lastSeen")
        }
    }

    /// Which plants are thirsty, kept so the Room carries on where it was; one that can't be read starts over.
    var garden: Garden {
        get { defaults.data(forKey: "garden").flatMap { try? JSONDecoder().decode(Garden.self, from: $0) } ?? Garden() }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "garden") }
    }

    /// The day Pix started its Occasion tour, kept so a relaunch that day doesn't tour again.
    var occasionPropsPlacedOn: String? {
        get { defaults.string(forKey: "occasionPropsPlacedOn") }
        nonmutating set { defaults.set(newValue, forKey: "occasionPropsPlacedOn") }
    }

    /// Where the copy of Pix that owns the login item lives (nil before the first launch). A Homebrew upgrade puts the
    /// new version somewhere else.
    static var loginItemPath: String? {
        get { Settings().loginItemPath }
        set { Settings().loginItemPath = newValue }
    }

    var loginItemPath: String? {
        get { defaults.string(forKey: "loginItemPath") }
        nonmutating set { defaults.set(newValue, forKey: "loginItemPath") }
    }

    /// Pix's own usage report, once a minute in the log. Off unless switched on, so nothing else wakes Pix:
    ///   defaults write io.github.eslamalii.Pix usageLog -bool true   (then quit and reopen Pix)
    static var usageLog: Bool { Settings().usageLog }
    var usageLog: Bool { defaults.bool(forKey: "usageLog") }

    /// Every hat to wear without earning it, for the developer or the impatient (no menu item):
    ///   defaults write io.github.eslamalii.Pix allHats -bool true   (then quit and reopen Pix)
    static var allHats: Bool { Settings().allHats }
    var allHats: Bool { defaults.bool(forKey: "allHats") }

    /// The chosen skin: a folder's name in either skins folder; nil for Pix's own art.
    static var skin: String? {
        get { Settings().skin }
        set { Settings().skin = newValue }
    }

    var skin: String? {
        get { defaults.string(forKey: "skin") }
        nonmutating set { defaults.set(newValue, forKey: "skin") }
    }

    /// The chosen skin's folder, the user's before the bundled one; nil for Pix's own art, or a skin that is in neither.
    static var skinFolder: URL? { Settings().skinFolder }
    var skinFolder: URL? {
        guard let skin else { return nil }
        return skinFolders.map { $0.appendingPathComponent(skin, isDirectory: true) }.first(where: isFolder)
    }

    /// Where the user's skins live: ~/Library/Application Support/Pix/Skins/<name>/, each a folder of art files.
    static var skinsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Pix/Skins", isDirectory: true)
    }

    /// The user's skins and the bundled ones, by name.
    static var skins: [String] { Settings().skins }

    var skins: [String] {
        let folders = skinFolders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] }
        return Set(folders.filter(isFolder).map(\.lastPathComponent)).sorted()
    }

    /// Where to look for a skin, the user's own first.
    private var skinFolders: [URL] { [skinsFolder, bundledSkinsFolder].compactMap { $0 } }

    private func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

    static var clock: ClockStyle {
        get { Settings().clock }
        set { Settings().clock = newValue }
    }

    var clock: ClockStyle {
        get { defaults.string(forKey: "clock").flatMap(ClockStyle.init(rawValue:)) ?? .system }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "clock") }
    }
}
