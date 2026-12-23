/// The 8 built-in themes. Ids are stored in user defaults: never rename one.
public enum ThemeCatalog {
    public static let defaultDarkID = "hidrogenone-dark"
    public static let defaultLightID = "hidrogenone-light"

    public static let all: [ThemePalette] = [hidrogenOneDark, midnight, graphite, forest, highContrast,
                                             hidrogenOneLight, paper, daylight]
    public static var dark: [ThemePalette] { all.filter(\.isDark) }
    public static var light: [ThemePalette] { all.filter { !$0.isDark } }

    /// The theme `id` in the dark or light slot. An unknown id, or one from the other slot, gives
    /// that slot's default.
    public static func palette(id: String?, dark: Bool) -> ThemePalette {
        if let id, let found = all.first(where: { $0.id == id && $0.isDark == dark }) { return found }
        return dark ? hidrogenOneDark : hidrogenOneLight
    }

    public static func contains(id: String, dark: Bool) -> Bool {
        all.contains { $0.id == id && $0.isDark == dark }
    }

    private static func make(_ id: String, _ name: String, dark: Bool, textDimAlpha: Double = 0.55,
                             canvas: UInt32, gridDot: UInt32, card: UInt32, hairline: UInt32, text: UInt32,
                             accent: UInt32, onAccent: UInt32, brand: UInt32, onBrand: UInt32,
                             claude: UInt32, codex: UInt32, shell: UInt32,
                             needsYou: UInt32, error: UInt32, live: UInt32,
                             terminalBackground: UInt32, terminalForeground: UInt32, ansi: [UInt32]) -> ThemePalette {
        ThemePalette(
            id: id, name: name, isDark: dark, canvas: RGB(canvas), gridDot: RGB(gridDot), card: RGB(card),
            hairline: RGB(hairline), text: RGB(text), textDimAlpha: textDimAlpha, accent: RGB(accent),
            onAccent: RGB(onAccent), brand: RGB(brand), onBrand: RGB(onBrand), claude: RGB(claude),
            codex: RGB(codex), shell: RGB(shell), needsYou: RGB(needsYou), error: RGB(error), live: RGB(live),
            terminal: TerminalPalette(background: RGB(terminalBackground), foreground: RGB(terminalForeground),
                                      ansi: ansi.map { RGB($0) }))
    }

    static let hidrogenOneDark = make(
        "hidrogenone-dark", "HidrogenONE Dark", dark: true,
        canvas: 0x1d1d1f, gridDot: 0x2c2c30, card: 0x26262a, hairline: 0x37373d, text: 0xf5f5f7,
        accent: 0x9b6fd6, onAccent: 0xffffff, brand: 0x7227b8, onBrand: 0xffffff,
        claude: 0xc8402e, codex: 0x3f8fe0, shell: 0x6b6b72,
        needsYou: 0xf2b33d, error: 0xe5484d, live: 0x46c46a,
        terminalBackground: 0x161618, terminalForeground: 0xf5f5f7,
        ansi: [0x3a3a40, 0xe5484d, 0x46c46a, 0xf2b33d, 0x4a96e6, 0xa77ddf, 0x4fc3d0, 0xd1d1d6,
               0x6b6b72, 0xff6b6f, 0x6fdc8c, 0xffd166, 0x74b0f2, 0xc4a2f0, 0x7dd8e0, 0xf5f5f7])

    static let midnight = make(
        "midnight", "Midnight", dark: true,
        canvas: 0x0e1320, gridDot: 0x1b2234, card: 0x151b2b, hairline: 0x253047, text: 0xe6ecf5,
        accent: 0x4fd1c5, onAccent: 0x0a0e18, brand: 0x0f766e, onBrand: 0xffffff,
        claude: 0xd9573f, codex: 0x4b98ec, shell: 0x6b7590,
        needsYou: 0xf2b33d, error: 0xf0616a, live: 0x5bd38a,
        terminalBackground: 0x0a0e18, terminalForeground: 0xd6deeb,
        ansi: [0x2a3346, 0xf0616a, 0x5bd38a, 0xf2c14e, 0x5aa2f0, 0xb28cf0, 0x4fd1c5, 0xc9d3e3,
               0x5b6880, 0xff7f86, 0x7fe3a6, 0xffd47a, 0x82bbff, 0xc9a8ff, 0x7fe6dc, 0xe6ecf5])

    static let graphite = make(
        "graphite", "Graphite", dark: true,
        canvas: 0x232325, gridDot: 0x353538, card: 0x2e2e31, hairline: 0x46464b, text: 0xf2f2f5,
        accent: 0xe5e5ea, onAccent: 0x1b1b1d, brand: 0x5a5a60, onBrand: 0xffffff,
        claude: 0xd9573f, codex: 0x3f8fe0, shell: 0x7a7a82,
        needsYou: 0xf2b33d, error: 0xe5484d, live: 0x46c46a,
        terminalBackground: 0x1b1b1d, terminalForeground: 0xdcdce0,
        ansi: [0x3c3c40, 0xe5484d, 0x46c46a, 0xf2b33d, 0x4a96e6, 0xb083e0, 0x4fc3d0, 0xd4d4d9,
               0x6e6e75, 0xff6b6f, 0x6fdc8c, 0xffd166, 0x74b0f2, 0xc8a6f0, 0x7dd8e0, 0xf2f2f5])

    static let forest = make(
        "forest", "Forest", dark: true,
        canvas: 0x121a15, gridDot: 0x1f2d24, card: 0x18221c, hairline: 0x2a3a30, text: 0xe8f1eb,
        accent: 0x8fd8c8, onAccent: 0x0d1410, brand: 0x1f6f5c, onBrand: 0xffffff,
        claude: 0xd9573f, codex: 0x4b98ec, shell: 0x6b7d71,
        needsYou: 0xf2b33d, error: 0xf0616a, live: 0x6fd08c,
        terminalBackground: 0x0d1410, terminalForeground: 0xd5e3d9,
        ansi: [0x2a3a30, 0xf0616a, 0x6fd08c, 0xe9c46a, 0x5aa2f0, 0xc08fd9, 0x8fd8c8, 0xcfdcd3,
               0x5d7365, 0xff7f86, 0x93e3aa, 0xf4d58d, 0x82bbff, 0xd6adeb, 0xb0e8dc, 0xe8f1eb])

    static let highContrast = make(
        "high-contrast", "High Contrast", dark: true, textDimAlpha: 0.75,
        canvas: 0x000000, gridDot: 0x262626, card: 0x0a0a0a, hairline: 0x8a8a8a, text: 0xffffff,
        accent: 0xc99bff, onAccent: 0x000000, brand: 0xc99bff, onBrand: 0x000000,
        claude: 0xff6a4d, codex: 0x5aaaff, shell: 0xa0a0a0,
        needsYou: 0xffd23f, error: 0xff5c66, live: 0x4dff88,
        terminalBackground: 0x000000, terminalForeground: 0xffffff,
        ansi: [0x4d4d4d, 0xff5c66, 0x4dff88, 0xffd23f, 0x5aaaff, 0xd9a6ff, 0x4de8ff, 0xe6e6e6,
               0x8a8a8a, 0xff8a91, 0x8affb0, 0xffe27a, 0x8cc4ff, 0xe8c7ff, 0x8af0ff, 0xffffff])

    static let hidrogenOneLight = make(
        "hidrogenone-light", "HidrogenONE Light", dark: false,
        canvas: 0xf5f5f7, gridDot: 0xd6d6dc, card: 0xffffff, hairline: 0xd2d2d7, text: 0x1d1d1f,
        accent: 0x7227b8, onAccent: 0xffffff, brand: 0x7227b8, onBrand: 0xffffff,
        claude: 0xb8361f, codex: 0x1f6fc8, shell: 0x6b6b72,
        needsYou: 0xa86f0a, error: 0xc9343a, live: 0x1f8f45,
        terminalBackground: 0xfbfbfd, terminalForeground: 0x1d1d1f,
        ansi: [0x1d1d1f, 0xc9343a, 0x1f8f45, 0x9a6a10, 0x1f6fc8, 0x7227b8, 0x0e7f8c, 0x6b6b72,
               0x56565c, 0xd63c42, 0x1c8a43, 0xa87410, 0x2a78d4, 0x8a3fd1, 0x118896, 0x3a3a40])

    static let paper = make(
        "paper", "Paper", dark: false,
        canvas: 0xf3eee4, gridDot: 0xddd2bf, card: 0xfbf8f1, hairline: 0xe2d8c6, text: 0x2b2620,
        accent: 0x1f7a72, onAccent: 0xffffff, brand: 0x1f7a72, onBrand: 0xffffff,
        claude: 0xb8361f, codex: 0x1f6fc8, shell: 0x7a7064,
        needsYou: 0xa86f0a, error: 0xc0392b, live: 0x2f7d3a,
        terminalBackground: 0xfdfaf3, terminalForeground: 0x2b2620,
        ansi: [0x2b2620, 0xc0392b, 0x2f7d3a, 0x946200, 0x1f6fc8, 0x8a3f9e, 0x1f7a72, 0x6e655a,
               0x5a5248, 0xd0402f, 0x348a40, 0xa06c00, 0x2a78d4, 0x9a48ae, 0x228a80, 0x3d362d])

    static let daylight = make(
        "daylight", "Daylight", dark: false,
        canvas: 0xedf1f7, gridDot: 0xd3dbe7, card: 0xffffff, hairline: 0xd5dde9, text: 0x0f172a,
        accent: 0x5b3df5, onAccent: 0xffffff, brand: 0x5b3df5, onBrand: 0xffffff,
        claude: 0xb8361f, codex: 0x1f6fc8, shell: 0x64748b,
        needsYou: 0xa86f0a, error: 0xc9343a, live: 0x16803c,
        terminalBackground: 0xffffff, terminalForeground: 0x0f172a,
        ansi: [0x0f172a, 0xc9343a, 0x16803c, 0x9a6a10, 0x1f6fc8, 0x5b3df5, 0x0e7f8c, 0x64748b,
               0x475569, 0xd63c42, 0x1a8a42, 0xa87410, 0x2a78d4, 0x7052f7, 0x118896, 0x334155])
}
