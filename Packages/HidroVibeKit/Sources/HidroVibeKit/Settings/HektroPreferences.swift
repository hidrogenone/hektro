import CoreGraphics
import Foundation

public enum AppearanceMode: String, CaseIterable, Sendable {
    case system, light, dark
    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

public enum CursorShape: String, CaseIterable, Sendable {
    case block, bar, underline
    public var title: String {
        switch self {
        case .block: "Block"
        case .bar: "Bar"
        case .underline: "Underline"
        }
    }
}

public enum BellStyle: String, CaseIterable, Sendable {
    case sound, flash, off
    public var title: String {
        switch self {
        case .sound: "Sound"
        case .flash: "Flash"
        case .off: "Off"
        }
    }
}

public enum BoardBackground: String, CaseIterable, Sendable {
    case dots, grid, plain
    public var title: String {
        switch self {
        case .dots: "Dots"
        case .grid: "Grid"
        case .plain: "Plain"
        }
    }
}

public enum CardSizePreset: String, CaseIterable, Sendable {
    case small, medium, large
    public var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
    /// Every preset is on the 20 pt board grid (`BoardGrid.step`).
    public var size: CGSize {
        switch self {
        case .small: CGSize(width: 480, height: 320)
        case .medium: CardGeometry.defaultSize
        case .large: CGSize(width: 840, height: 540)
        }
    }
}

public enum CardCorners: String, CaseIterable, Sendable {
    case square, rounded, round
    public var title: String {
        switch self {
        case .square: "Square"
        case .rounded: "Rounded"
        case .round: "Round"
        }
    }
    public var radius: CGFloat {
        switch self {
        case .square: 4
        case .rounded: 14
        case .round: 22
        }
    }
}

public struct AppearancePrefs: Equatable, Sendable {
    public var mode: AppearanceMode = .dark
    public var darkThemeID: String = ThemeCatalog.defaultDarkID
    public var lightThemeID: String = ThemeCatalog.defaultLightID
    public var keepTerminalsDark = false
    public init() {}
}

public struct TerminalPrefs: Equatable, Sendable {
    public static let fontSizeRange: ClosedRange<Double> = 9...24
    public static let lineSpacingRange: ClosedRange<Double> = 1.0...1.6
    public static let scrollbackChoices = [1_000, 5_000, 10_000, 50_000, 100_000]

    /// PostScript name; nil = JetBrains Mono if installed, else SF Mono (`TerminalHost.defaultFont`).
    public var fontName: String?
    public var fontSize: Double = 12
    public var lineSpacing: Double = 1.0
    public var cursor: CursorShape = .block
    public var cursorBlink = true
    /// Lines; applies to consoles started after the change.
    public var scrollback = 10_000
    public var optionAsMeta = true
    public var bell: BellStyle = .flash
    public init() {}
}

public struct BoardPrefs: Equatable, Sendable {
    public static let transparencyRange: ClosedRange<Double> = 0...0.5
    public var background: BoardBackground = .dots
    /// Card moves and resizes land on `BoardGrid` (20 pt). On by default: the app snapped before
    /// this setting existed.
    public var snapToGrid = true
    public var cardSize: CardSizePreset = .medium
    public var corners: CardCorners = .rounded
    public var shadows = false
    public var dimIdleCards = false
    /// 0 = opaque board; the board canvas alpha is 1 - transparency.
    public var transparency: Double = 0
    public init() {}
}

/// Everything the Settings window edits except the Agents toggles (those keep their own keys).
/// One user-defaults key per setting.
public struct HektroPreferences: Equatable, Sendable {
    public var appearance = AppearancePrefs()
    public var terminal = TerminalPrefs()
    public var board = BoardPrefs()
    public init() {}

    public enum Key {
        public static let mode = "appearance.mode"
        public static let darkTheme = "appearance.darkTheme"
        public static let lightTheme = "appearance.lightTheme"
        public static let keepTerminalsDark = "appearance.keepTerminalsDark"
        public static let fontName = "terminal.fontName"
        public static let fontSize = "terminal.fontSize"
        public static let lineSpacing = "terminal.lineSpacing"
        public static let cursor = "terminal.cursor"
        public static let cursorBlink = "terminal.cursorBlink"
        public static let scrollback = "terminal.scrollback"
        public static let optionAsMeta = "terminal.optionAsMeta"
        public static let bell = "terminal.bell"
        public static let background = "board.background"
        public static let snapToGrid = "board.snapToGrid"
        public static let cardSize = "board.cardSize"
        public static let corners = "board.corners"
        public static let shadows = "board.shadows"
        public static let dimIdleCards = "board.dimIdleCards"
        public static let transparency = "board.transparency"
        public static let all = [mode, darkTheme, lightTheme, keepTerminalsDark, fontName, fontSize, lineSpacing,
                                 cursor, cursorBlink, scrollback, optionAsMeta, bell, background, snapToGrid,
                                 cardSize, corners, shadows, dimIdleCards, transparency]
    }

    /// Reads every key. A missing, wrong-typed or unknown value gives that setting's default; a number
    /// outside its range is clamped; a theme id not in that slot gives the slot default. Never writes.
    public static func load(from defaults: UserDefaults) -> HektroPreferences {
        func string(_ key: String) -> String? { defaults.object(forKey: key) as? String }
        // A stored Bool bridges to NSNumber (1/0), so `as? NSNumber` alone would accept it as a number.
        // Check the CF type instead: only a real CFBoolean is a Bool, and only a non-Bool is a number.
        func isBoolean(_ value: Any) -> Bool { CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() }
        func bool(_ key: String) -> Bool? {
            guard let value = defaults.object(forKey: key), isBoolean(value) else { return nil }
            return value as? Bool
        }
        func number(_ key: String) -> NSNumber? {
            guard let value = defaults.object(forKey: key), !isBoolean(value) else { return nil }
            return value as? NSNumber
        }
        func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double { min(max(value, range.lowerBound), range.upperBound) }

        var p = HektroPreferences()
        if let mode = string(Key.mode).flatMap(AppearanceMode.init(rawValue:)) { p.appearance.mode = mode }
        if let id = string(Key.darkTheme), ThemeCatalog.contains(id: id, dark: true) { p.appearance.darkThemeID = id }
        if let id = string(Key.lightTheme), ThemeCatalog.contains(id: id, dark: false) { p.appearance.lightThemeID = id }
        if let keep = bool(Key.keepTerminalsDark) { p.appearance.keepTerminalsDark = keep }

        if let name = string(Key.fontName), !name.isEmpty { p.terminal.fontName = name }
        if let size = number(Key.fontSize) { p.terminal.fontSize = clamp(size.doubleValue, TerminalPrefs.fontSizeRange) }
        if let spacing = number(Key.lineSpacing) { p.terminal.lineSpacing = clamp(spacing.doubleValue, TerminalPrefs.lineSpacingRange) }
        if let cursor = string(Key.cursor).flatMap(CursorShape.init(rawValue:)) { p.terminal.cursor = cursor }
        if let blink = bool(Key.cursorBlink) { p.terminal.cursorBlink = blink }
        if let lines = number(Key.scrollback)?.intValue {
            p.terminal.scrollback = TerminalPrefs.scrollbackChoices.min { abs($0 - lines) < abs($1 - lines) } ?? 10_000
        }
        if let meta = bool(Key.optionAsMeta) { p.terminal.optionAsMeta = meta }
        if let bell = string(Key.bell).flatMap(BellStyle.init(rawValue:)) { p.terminal.bell = bell }

        if let background = string(Key.background).flatMap(BoardBackground.init(rawValue:)) { p.board.background = background }
        if let snap = bool(Key.snapToGrid) { p.board.snapToGrid = snap }
        if let size = string(Key.cardSize).flatMap(CardSizePreset.init(rawValue:)) { p.board.cardSize = size }
        if let corners = string(Key.corners).flatMap(CardCorners.init(rawValue:)) { p.board.corners = corners }
        if let shadows = bool(Key.shadows) { p.board.shadows = shadows }
        if let dim = bool(Key.dimIdleCards) { p.board.dimIdleCards = dim }
        if let amount = number(Key.transparency) { p.board.transparency = clamp(amount.doubleValue, BoardPrefs.transparencyRange) }
        return p
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(appearance.mode.rawValue, forKey: Key.mode)
        defaults.set(appearance.darkThemeID, forKey: Key.darkTheme)
        defaults.set(appearance.lightThemeID, forKey: Key.lightTheme)
        defaults.set(appearance.keepTerminalsDark, forKey: Key.keepTerminalsDark)
        if let fontName = terminal.fontName { defaults.set(fontName, forKey: Key.fontName) } else { defaults.removeObject(forKey: Key.fontName) }
        defaults.set(terminal.fontSize, forKey: Key.fontSize)
        defaults.set(terminal.lineSpacing, forKey: Key.lineSpacing)
        defaults.set(terminal.cursor.rawValue, forKey: Key.cursor)
        defaults.set(terminal.cursorBlink, forKey: Key.cursorBlink)
        defaults.set(terminal.scrollback, forKey: Key.scrollback)
        defaults.set(terminal.optionAsMeta, forKey: Key.optionAsMeta)
        defaults.set(terminal.bell.rawValue, forKey: Key.bell)
        defaults.set(board.background.rawValue, forKey: Key.background)
        defaults.set(board.snapToGrid, forKey: Key.snapToGrid)
        defaults.set(board.cardSize.rawValue, forKey: Key.cardSize)
        defaults.set(board.corners.rawValue, forKey: Key.corners)
        defaults.set(board.shadows, forKey: Key.shadows)
        defaults.set(board.dimIdleCards, forKey: Key.dimIdleCards)
        defaults.set(board.transparency, forKey: Key.transparency)
    }
}

/// Where the preferences live.
public enum PreferencesStorage {
    public static let isolatedSuiteName = "com.hidrogenone.Hektro.isolated"

    /// `.standard` for a normal run. A run with HV_DATA_DIR (UI tests, dev builds) gets the isolated
    /// suite instead, wiped first so it starts from defaults, then seeded from
    /// HV_PREFS="key=value,key=value" (true/false become booleans, numbers become numbers).
    /// Such a run never reads or writes the user's real settings.
    /// Call it once per process (ThemeStore.shared does): every call in an isolated run wipes the suite again.
    public static func defaults(environment: [String: String] = ProcessInfo.processInfo.environment) -> UserDefaults {
        guard let dir = environment["HV_DATA_DIR"], !dir.isEmpty,
              let suite = UserDefaults(suiteName: isolatedSuiteName) else { return .standard }
        suite.removePersistentDomain(forName: isolatedSuiteName)
        seed(suite, with: environment["HV_PREFS"] ?? "")
        return suite
    }

    /// The same store as `defaults(environment:)` without wiping it: for readers other than
    /// ThemeStore (the Agents toggles, read at every console launch).
    public static func suite(environment: [String: String] = ProcessInfo.processInfo.environment) -> UserDefaults {
        guard let dir = environment["HV_DATA_DIR"], !dir.isEmpty,
              let suite = UserDefaults(suiteName: isolatedSuiteName) else { return .standard }
        return suite
    }

    /// Writes "key=value,key=value" into `defaults`: true/false become booleans, numbers become
    /// numbers, anything else a string. HV_PREFS at launch and the HV_SWITCH_THEME dev hook use it.
    public static func seed(_ defaults: UserDefaults, with pairs: String) {
        for pair in pairs.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let (key, value) = (parts[0], parts[1])
            if value == "true" || value == "false" {
                defaults.set(value == "true", forKey: key)
            } else if let number = Double(value) {
                defaults.set(number, forKey: key)
            } else {
                defaults.set(value, forKey: key)
            }
        }
    }
}
