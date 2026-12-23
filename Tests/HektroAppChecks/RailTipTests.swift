import AppKit
import Foundation
import HidroVibeKit
import SwiftUI
import Testing
@testable import HektroAppCore

@MainActor
struct RailTipTests {
    private static let railSource: String = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? String(contentsOf: root.appendingPathComponent("HidroVibe/Chrome/LeftRailView.swift"), encoding: .utf8)) ?? ""
    }()

    @Test func everyRailButtonHasATipInRailOrder() throws {
        #expect(!Self.railSource.isEmpty)
        // A native help tag next to a bubble would show the name twice, a second apart.
        #expect(!Self.railSource.contains(".help("))
        let names = [".select", ".newConsole", ".fitAll", ".arrange", ".team", ".orchestrator", ".map", ".loops",
                     "model.isPractice ? .morePractice : .more"]
        let used = Self.railSource.matches(of: /\.railTip\(([^)]+)\)/).map { String($0.1) }
        #expect(used == names)
        #expect(RailTip.rail.count == names.count)
        #expect(Set(RailTip.rail.map(\.title)).count == RailTip.rail.count)
    }

    @Test func tipsSayWhatTheButtonDoes() {
        for tip in RailTip.rail + [RailTip.morePractice] {
            #expect(!tip.title.isEmpty)
            #expect(tip.detail.count >= 25, "\(tip.title): too short to say what it does")
            #expect(tip.detail.hasSuffix("."), "\(tip.title)")
        }
    }

    @Test func shortcutsMatchTheBoardMenu() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("HidroVibe/App/HidroVibeApp.swift"), encoding: .utf8)
        #expect(app.contains(#"Button("Fit All") { activeModel.fitAll() }.keyboardShortcut("1")"#))
        #expect(app.contains(#"Button("Arrange in Grid") { activeModel.arrangeInGrid() }.keyboardShortcut("2")"#))
        #expect(app.contains(#"Button("New Claude Console") { activeModel.spawn(.claude, permission: nil) }"#))
        #expect(RailTip.fitAll.shortcut == "⌘1")
        #expect(RailTip.arrange.shortcut == "⌘2")
        #expect(RailTip.newConsole.detail.contains("⌘N"))
    }

    /// The real rail with one bubble pinned: the bubble draws to the right of the rail, over the board,
    /// and leaves the rail itself as it was.
    @Test func bubbleSitsRightOfTheRail() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-rail-tip-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(store: WorkspaceStore(root: root))
        func render(pinned: String?) throws -> (bytes: [UInt8], row: Int, pixel: Int, image: CGImage) {
            let board = HStack { LeftRailView(model: model).padding(.leading, 14); Spacer() }
                .frame(width: 400, height: 520).background(Color.black)
                .environment(\.railTipPinned, pinned)
            let renderer = ImageRenderer(content: board)
            renderer.scale = 1
            let cg = try #require(renderer.cgImage)
            let data = try #require(cg.dataProvider?.data as Data?)
            return ([UInt8](data), cg.bytesPerRow, cg.bitsPerPixel / 8, cg)
        }
        let plain = try render(pinned: nil)
        let tipped = try render(pinned: RailTip.team.title)
        if let dir = ProcessInfo.processInfo.environment["HEKTRO_RAIL_TIP_PNG_DIR"] {
            try NSBitmapImageRep(cgImage: tipped.image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("rail-pinned.png"))
        }
        func changed(_ columns: Range<Int>) -> Int {
            var count = 0
            for y in 0..<520 {
                for x in columns {
                    let at = y * plain.row + x * plain.pixel
                    if plain.bytes[at..<(at + plain.pixel)] != tipped.bytes[at..<(at + plain.pixel)] { count += 1 }
                }
            }
            return count
        }
        // The rail is 14 pt in plus 46 pt wide (30 pt buttons and 8 pt padding each side); only the
        // bubble's soft shadow may reach its last few points.
        #expect(changed(0..<56) == 0, "the bubble must not cover the rail")
        #expect(changed(68..<(68 + Int(RailTipBubble.width))) > 2_000, "no bubble right of the rail")
    }

    /// Every bubble keeps its width and wraps to at most three lines, so none spills over the board.
    @Test func bubblesFitTheirWidth() throws {
        let out = ProcessInfo.processInfo.environment["HEKTRO_RAIL_TIP_PNG_DIR"].map(URL.init(fileURLWithPath:))
        for tip in RailTip.rail + [RailTip.morePractice] {
            let renderer = ImageRenderer(content: RailTipBubble(tip: tip).fixedSize())
            renderer.scale = 2
            let image = try #require(renderer.nsImage, "\(tip.title)")
            #expect(image.size.width == RailTipBubble.width, "\(tip.title)")
            #expect(image.size.height > 30 && image.size.height <= 64, "\(tip.title): \(image.size.height) pt")
            if let out, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try png.write(to: out.appendingPathComponent("\(tip.title).png"))
            }
        }
    }
}
