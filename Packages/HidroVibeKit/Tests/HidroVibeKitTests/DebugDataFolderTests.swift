import Foundation
import Testing
@testable import HidroVibeKit

/// A Debug build (`com.hidrogenone.Hektro.dev`) keeps its boards in `Hektro-dev` and never
/// moves the user's older Hydrion or HidroVibe folder; Release keeps `Hektro` and the one-time move.
/// Every test uses its own fake home in a temp dir, never the real ~/Library.
@Suite("Debug data folder")
struct DebugDataFolderTests {
    private func fakeHome(_ names: [String]) throws -> (home: URL, support: URL) {
        let home = try makeTempDir()
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        for name in names {
            let folder = support.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("\(name)-projects".utf8).write(to: folder.appendingPathComponent("projects.json"))
        }
        return (home, support)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    /// The folder follows the running app's bundle id.
    @Test func theFolderNameFollowsTheBundleId() {
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.hidrogenone.Hektro") == "Hektro")
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.hidrogenone.Hektro.dev") == "Hektro-dev")
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.hidrogenone.Hektro.rehearsal") == "Hektro-rehearsal")
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.hidrogenone.Hektro.a.b") == "Hektro-a-b")
        #expect(WorkspaceStore.dataFolderName(bundleId: nil) == "Hektro-dev")
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.apple.dt.xctest.tool") == "Hektro-dev")
        // A look-alike id is not the Release app.
        #expect(WorkspaceStore.dataFolderName(bundleId: "com.hidrogenone.HektroX") == "Hektro-dev")
        #expect(WorkspaceStore.dataFolderName(bundleId: "") == "Hektro-dev")
    }

    @Test func defaultRootUsesTheDerivedFolder() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let base = "/Users/someone/Library/Application Support/"
        #expect(WorkspaceStore.defaultRoot(bundleId: "com.hidrogenone.Hektro", environment: [:], home: home).path == base + "Hektro")
        #expect(WorkspaceStore.defaultRoot(bundleId: "com.hidrogenone.Hektro.dev", environment: [:], home: home).path == base + "Hektro-dev")
        #expect(WorkspaceStore.defaultRoot(bundleId: "com.hidrogenone.Hektro.rehearsal", environment: [:], home: home).path == base + "Hektro-rehearsal")
        #expect(WorkspaceStore.defaultRoot(bundleId: nil, environment: [:], home: home).path == base + "Hektro-dev")
    }

    @Test func hvDataDirStillWinsWhateverTheBundleId() {
        for id in [nil, "com.hidrogenone.Hektro", "com.hidrogenone.Hektro.dev"] as [String?] {
            #expect(WorkspaceStore.defaultRoot(bundleId: id, environment: ["HV_DATA_DIR": "/tmp/hv"]).path == "/tmp/hv")
            #expect(WorkspaceStore.resolveRoot(bundleId: id, environment: ["HV_DATA_DIR": "/tmp/hv"]).path == "/tmp/hv")
        }
    }

    /// The move guard: only the exact Release id may rename the user's legacy folders.
    @Test func onlyTheExactReleaseIdMovesNothingElseDoes() throws {
        for id in ["com.hidrogenone.Hektro.dev", "com.hidrogenone.Hektro.rehearsal", nil] as [String?] {
            let (home, support) = try fakeHome(["Hektro", "Hydrion", "HidroVibe"])
            let failures = Box<[String]>([])
            let root = WorkspaceStore.resolveRoot(bundleId: id, environment: [:], home: home) { failures.value.append("\($0)") }
            #expect(root.lastPathComponent == WorkspaceStore.dataFolderName(bundleId: id))
            #expect(root != support.appendingPathComponent("Hektro", isDirectory: true))
            #expect(failures.value.isEmpty)
            for name in ["Hektro", "Hydrion", "HidroVibe"] {
                #expect(read(support.appendingPathComponent("\(name)/projects.json")) == "\(name)-projects")
            }
            #expect(!exists(root)) // resolving creates nothing
        }
    }

    @Test func aLegacyFolderWaitsForTheReleaseBuild() throws {
        let (home, support) = try fakeHome(["Hydrion"])
        let hydrion = support.appendingPathComponent("Hydrion", isDirectory: true)
        let hektro = support.appendingPathComponent("Hektro", isDirectory: true)
        #expect(WorkspaceStore.resolveRoot(bundleId: "com.hidrogenone.Hektro.rehearsal", environment: [:], home: home).lastPathComponent == "Hektro-rehearsal")
        #expect(WorkspaceStore.resolveRoot(bundleId: nil, environment: [:], home: home).lastPathComponent == "Hektro-dev")
        #expect(exists(hydrion))
        #expect(!exists(hektro))
        // The Release build still does the one-time move, as before.
        #expect(WorkspaceStore.resolveRoot(bundleId: "com.hidrogenone.Hektro", environment: [:], home: home) == hektro)
        #expect(!exists(hydrion))
        #expect(read(hektro.appendingPathComponent("projects.json")) == "Hydrion-projects")
    }
}
