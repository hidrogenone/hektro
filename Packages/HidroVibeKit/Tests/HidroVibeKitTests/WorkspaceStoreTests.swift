import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Workspace model and store")
struct WorkspaceStoreTests {
    func sampleWorkspace(project: String = "/Users/me/myproject") -> Workspace {
        var ws = Workspace.new(name: "Workspace 1", projectPath: project)
        ws.consoles = [ConsoleRecord(
            id: UUID(), agent: .claude, name: "Mila", colorDot: "#e8a33c",
            frame: BoardRect(x: 120, y: 80, w: 640, h: 420), cwd: project,
            sessionId: "11111111-2222-3333-4444-555555555555", permissionMode: .acceptEdits,
            createdAt: Date(timeIntervalSince1970: 1_760_000_000), lastState: .ready)]
        return ws
    }

    @Test func roundTripsThroughDisk() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let ws = sampleWorkspace()
        try store.save(ws)
        let loaded = store.loadWorkspaces(projectPath: ws.projectPath)
        #expect(loaded.quarantined.isEmpty)
        #expect(loaded.workspaces.count == 1)
        var expected = ws
        expected.savedAt = loaded.workspaces[0].savedAt
        #expect(loaded.workspaces[0] == expected)
    }

    @Test func preservesUnknownFields() throws {
        let json = """
        {"schemaVersion":1,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"W","projectPath":"/p",
         "camera":{"x":0,"y":0,"zoom":1,"rotation":0.1},"savedAt":"2026-10-12T10:00:00Z","futureTop":{"a":[1,true,null]},
         "consoles":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"zsh","name":"Ren","colorDot":"#fff",
           "frame":{"x":1,"y":2,"w":3,"h":4,"z":7},"cwd":"/p","sessionId":null,"permissionMode":null,
           "createdAt":"2026-10-12T10:00:00Z","lastState":"exited","futureConsole":"keep me"}]}
        """
        let ws = try WorkspaceStore.decoder.decode(Workspace.self, from: Data(json.utf8))
        #expect(ws.extra["futureTop"] == .object(["a": .array([.number(1), .bool(true), .null])]))
        #expect(ws.consoles[0].extra["futureConsole"] == .string("keep me"))
        #expect(ws.consoles[0].frame.extra["z"] == .number(7))
        #expect(ws.camera.extra["rotation"] == .number(0.1))
        let reencoded = try WorkspaceStore.encoder.encode(ws)
        let again = try WorkspaceStore.decoder.decode(Workspace.self, from: reencoded)
        #expect(again == ws)
        // Nested objects keep their unknown fields too, not only the top level and the console.
        #expect(again.consoles[0].frame.extra["z"] == .number(7))
        #expect(again.camera.extra["rotation"] == .number(0.1))
        var expectedFrame = BoardRect(x: 1, y: 2, w: 3, h: 4)
        expectedFrame.extra = ["z": .number(7)]
        #expect(again.consoles[0].frame == expectedFrame)
        // A plain rect and camera (no unknown fields) still encode without an `extra` key.
        let plain = String(decoding: try WorkspaceStore.encoder.encode(BoardRect(x: 1, y: 2, w: 3, h: 4)), as: UTF8.self)
        #expect(!plain.contains("extra"))
    }

    @Test func quarantinesCorruptFilesAndKeepsGoodOnes() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let ws = sampleWorkspace()
        try store.save(ws)
        let dir = store.projectDirectory(for: ws.projectPath)
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("broken.json"))
        let loaded = store.loadWorkspaces(projectPath: ws.projectPath)
        #expect(loaded.workspaces.map(\.id) == [ws.id])
        #expect(loaded.quarantined.count == 1)
        #expect(loaded.quarantined[0].lastPathComponent.hasPrefix("broken.corrupt-"))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("broken.json").path))
        // A second load does not re-quarantine or resurrect it.
        #expect(store.loadWorkspaces(projectPath: ws.projectPath).quarantined.isEmpty)
    }

    @Test func separatesProjects() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        try store.save(sampleWorkspace(project: "/a"))
        try store.save(sampleWorkspace(project: "/b"))
        #expect(store.loadWorkspaces(projectPath: "/a").workspaces.count == 1)
        #expect(store.projectDirectory(for: "/a") != store.projectDirectory(for: "/b"))
    }

    @Test func sortsWorkspacesNaturally() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        for name in ["Workspace 10", "Workspace 2", "Workspace 1"] {
            try store.save(Workspace.new(name: name, projectPath: "/p"))
        }
        #expect(store.loadWorkspaces(projectPath: "/p").workspaces.map(\.name) == ["Workspace 1", "Workspace 2", "Workspace 10"])
    }

    @Test func remembersRecentProjectsNewestFirst() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        store.touchProject(path: "/a", now: Date(timeIntervalSince1970: 1))
        store.touchProject(path: "/b", now: Date(timeIntervalSince1970: 2))
        store.touchProject(path: "/a", now: Date(timeIntervalSince1970: 3))
        #expect(store.recentProjects().map(\.path) == ["/a", "/b"])
    }

    // The active tab is remembered per project and survives the next touchProject.
    @Test func remembersTheLastActiveWorkspacePerProject() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let tab = UUID()
        store.touchProject(path: "/a", now: Date(timeIntervalSince1970: 1))
        store.touchProject(path: "/b", now: Date(timeIntervalSince1970: 2))
        store.rememberWorkspace(tab, projectPath: "/a")
        store.touchProject(path: "/a", now: Date(timeIntervalSince1970: 3)) // reopening keeps it
        #expect(store.lastWorkspaceId(projectPath: "/a") == tab)
        #expect(store.lastWorkspaceId(projectPath: "/b") == nil)
        #expect(store.recentProjects().map(\.path) == ["/a", "/b"])
    }

    @Test func projectEntriesKeepUnknownFields() throws {
        let root = try makeTempDir()
        let store = WorkspaceStore(root: root)
        let json = #"[{"path":"/a","lastOpenedAt":"2026-10-12T10:00:00Z","pinned":true,"future":{"x":[1]}}]"#
        try Data(json.utf8).write(to: root.appendingPathComponent("projects.json"))
        store.rememberWorkspace(UUID(), projectPath: "/a")
        store.touchProject(path: "/a", now: Date(timeIntervalSince1970: 5))
        store.touchProject(path: "/b", now: Date(timeIntervalSince1970: 4))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("projects.json"))) as? [[String: Any]]
        let entry = try #require(raw?.first { $0["path"] as? String == "/a" })
        #expect(entry["pinned"] as? Bool == true)
        #expect((entry["future"] as? [String: Any])?["x"] as? [Int] == [1])
        #expect(entry["lastWorkspaceId"] as? String != nil)
    }

    @Test func dataDirCanBeOverridden() {
        #expect(WorkspaceStore.defaultRoot(bundleId: WorkspaceStore.releaseBundleId, environment: ["HV_DATA_DIR": "/tmp/hv"]).path == "/tmp/hv")
        #expect(WorkspaceStore.defaultRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:]).path.hasSuffix("Library/Application Support/Hektro"))
    }

    @Test func legacyNamesAreListedNewestFirst() {
        #expect(WorkspaceStore.dataFolderName == "Hektro")
        #expect(WorkspaceStore.legacyDataFolderNames == ["Hydrion", "HidroVibe"])
    }

    // MARK: One-time move of an older data folder (Tasks 16 and 17)

    /// A fake home whose Application Support holds the named folders; every test uses its own temp dir,
    /// never the real ~/Library. Each folder gets a `projects.json` holding its own name.
    private func makeHome(_ names: [String]) throws -> (home: URL, support: URL) {
        let home = try makeTempDir()
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        for name in names {
            let folder = support.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("workspaces/abc"), withIntermediateDirectories: true)
            try Data("\(name)-projects".utf8).write(to: folder.appendingPathComponent("projects.json"))
            try Data("\(name)-ws".utf8).write(to: folder.appendingPathComponent("workspaces/abc/w.json"))
        }
        return (home, support)
    }

    private func inode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    @Test func onlyHydrionExistsIsRenamedToHektroKeepingTheInode() throws {
        let (home, support) = try makeHome(["Hydrion"])
        let hydrion = support.appendingPathComponent("Hydrion", isDirectory: true), hektro = support.appendingPathComponent("Hektro", isDirectory: true)
        let before = inode(hydrion)
        let failures = Box<[String]>([])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home) { failures.value.append("\($0)") }
        #expect(root == hektro)
        #expect(failures.value.isEmpty)
        #expect(!exists(hydrion))
        #expect(read(hektro.appendingPathComponent("projects.json")) == "Hydrion-projects")
        #expect(read(hektro.appendingPathComponent("workspaces/abc/w.json")) == "Hydrion-ws")
        // A rename keeps the directory's inode; a copy-and-delete would not.
        #expect(before != nil && before == inode(hektro))
    }

    @Test func onlyHidroVibeExistsIsRenamedToHektroKeepingTheInode() throws {
        let (home, support) = try makeHome(["HidroVibe"])
        let old = support.appendingPathComponent("HidroVibe", isDirectory: true), hektro = support.appendingPathComponent("Hektro", isDirectory: true)
        let before = inode(old)
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(root == hektro)
        #expect(!exists(old))
        #expect(read(hektro.appendingPathComponent("projects.json")) == "HidroVibe-projects")
        #expect(before != nil && before == inode(hektro))
    }

    @Test func hydrionAndHidroVibeBothExistRenamesHydrionAndLeavesHidroVibeAlone() throws {
        let (home, support) = try makeHome(["Hydrion", "HidroVibe"])
        let hydrion = support.appendingPathComponent("Hydrion", isDirectory: true), hidroVibe = support.appendingPathComponent("HidroVibe", isDirectory: true)
        let hektro = support.appendingPathComponent("Hektro", isDirectory: true)
        let before = inode(hydrion)
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(root == hektro)
        #expect(!exists(hydrion))
        #expect(read(hektro.appendingPathComponent("projects.json")) == "Hydrion-projects")
        #expect(before != nil && before == inode(hektro))
        #expect(read(hidroVibe.appendingPathComponent("projects.json")) == "HidroVibe-projects")
        #expect(read(hidroVibe.appendingPathComponent("workspaces/abc/w.json")) == "HidroVibe-ws")
    }

    @Test func hektroExistingMovesNothing() throws {
        let (home, support) = try makeHome(["Hektro", "Hydrion", "HidroVibe"])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(root == support.appendingPathComponent("Hektro", isDirectory: true))
        for name in ["Hydrion", "HidroVibe"] {
            #expect(read(support.appendingPathComponent("\(name)/projects.json")) == "\(name)-projects")
            #expect(read(support.appendingPathComponent("\(name)/workspaces/abc/w.json")) == "\(name)-ws")
        }
        #expect(read(support.appendingPathComponent("Hektro/projects.json")) == "Hektro-projects")
        #expect(read(support.appendingPathComponent("Hektro/workspaces/abc/w.json")) == "Hektro-ws")
    }

    @Test func neitherFolderUsesHektroAndCreatesNothing() throws {
        let (home, support) = try makeHome([])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(root == support.appendingPathComponent("Hektro", isDirectory: true))
        #expect(!exists(support.appendingPathComponent("Hektro", isDirectory: true)))
        #expect(!exists(support.appendingPathComponent("Hydrion", isDirectory: true)))
        #expect(!exists(support.appendingPathComponent("HidroVibe", isDirectory: true)))
    }

    @Test func aFailedMoveKeepsUsingTheChosenLegacyFolderAndReportsWhy() throws {
        // Both legacy folders exist: the one that was chosen (Hydrion, the newest) is the one returned.
        let (home, support) = try makeHome(["Hydrion", "HidroVibe"])
        let failures = Box<[String]>([])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home, fileManager: RefusesToMoveFileManager()) {
            failures.value.append(($0 as NSError).localizedDescription)
        }
        #expect(root == support.appendingPathComponent("Hydrion", isDirectory: true))
        #expect(failures.value.count == 1)
        #expect(read(support.appendingPathComponent("Hydrion/projects.json")) == "Hydrion-projects")
        #expect(read(support.appendingPathComponent("HidroVibe/projects.json")) == "HidroVibe-projects")
        #expect(!exists(support.appendingPathComponent("Hektro", isDirectory: true)))
    }

    @Test func aFailedMoveOfTheOldestFolderReturnsThatFolder() throws {
        let (home, support) = try makeHome(["HidroVibe"])
        let failures = Box<[String]>([])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home, fileManager: RefusesToMoveFileManager()) {
            failures.value.append("\($0)")
        }
        #expect(root == support.appendingPathComponent("HidroVibe", isDirectory: true))
        #expect(failures.value.count == 1)
        #expect(!exists(support.appendingPathComponent("Hektro", isDirectory: true)))
    }

    @Test func theOverrideSkipsTheMoveEntirely() throws {
        let (home, support) = try makeHome(["Hydrion", "HidroVibe"])
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: ["HV_DATA_DIR": "/tmp/hv-override"], home: home)
        #expect(root.path == "/tmp/hv-override")
        #expect(read(support.appendingPathComponent("Hydrion/projects.json")) == "Hydrion-projects")
        #expect(read(support.appendingPathComponent("HidroVibe/projects.json")) == "HidroVibe-projects")
        #expect(!exists(support.appendingPathComponent("Hektro", isDirectory: true)))
    }

    @Test func anOldPathThatIsAFileIsNotMovedAndTheNextFolderIsUsedInstead() throws {
        let (home, support) = try makeHome(["HidroVibe"])
        try Data("not a folder".utf8).write(to: support.appendingPathComponent("Hydrion", isDirectory: true))
        let root = WorkspaceStore.resolveRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(root == support.appendingPathComponent("Hektro", isDirectory: true))
        #expect(read(support.appendingPathComponent("Hydrion", isDirectory: true)) == "not a folder")
        #expect(!exists(support.appendingPathComponent("HidroVibe", isDirectory: true)))
        #expect(read(support.appendingPathComponent("Hektro/projects.json")) == "HidroVibe-projects")
    }

    @MainActor
    @Test func debouncedSaverCoalesces() async throws {
        let saved = Box<[String]>([])
        let saver = DebouncedSaver(delay: .milliseconds(50)) { saved.value.append($0.name) }
        var ws = Workspace.new(name: "A", projectPath: "/p")
        saver.schedule(ws); ws.name = "B"; saver.schedule(ws); ws.name = "C"; saver.schedule(ws)
        #expect(saved.value.isEmpty)
        try await eventuallyMain { saved.value == ["C"] }
        #expect(saved.value == ["C"])
        ws.name = "D"; saver.schedule(ws); saver.flush()
        #expect(saved.value == ["C", "D"])
    }

    @MainActor
    @Test func discardedWorkspaceIsNotWritten() {
        let saved = Box<[String]>([])
        let saver = DebouncedSaver(delay: .milliseconds(50)) { saved.value.append($0.name) }
        let gone = Workspace.new(name: "Gone", projectPath: "/p")
        let kept = Workspace.new(name: "Kept", projectPath: "/p")
        saver.schedule(gone); saver.schedule(kept)
        saver.discard(gone.id)
        saver.flush()
        #expect(saved.value == ["Kept"])
    }

    @Test func saveReplacesTheFileAtomically() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        var ws = sampleWorkspace()
        try store.save(ws)
        let file = store.projectDirectory(for: ws.projectPath).appendingPathComponent("\(ws.id.uuidString).json")
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        ws.name = "Renamed"
        try store.save(ws)
        let after = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        #expect(before != nil && before != after) // a new inode: written to a temp file, then renamed
        #expect(store.loadWorkspaces(projectPath: ws.projectPath).workspaces.first?.name == "Renamed")
    }

    @Test func resumeSessionIdRoundTripsAndIsOptional() throws {
        var ws = sampleWorkspace()
        ws.consoles[0].resumeSessionId = "OLD"
        let data = try WorkspaceStore.encoder.encode(ws)
        #expect(try WorkspaceStore.decoder.decode(Workspace.self, from: data).consoles[0].resumeSessionId == "OLD")
        ws.consoles[0].resumeSessionId = nil
        let plain = String(decoding: try WorkspaceStore.encoder.encode(ws), as: UTF8.self)
        #expect(!plain.contains("resumeSessionId"))
    }

    @Test func savedJSONKeepsPathsReadable() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let ws = sampleWorkspace()
        try store.save(ws)
        let file = store.projectDirectory(for: ws.projectPath).appendingPathComponent("\(ws.id.uuidString).json")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("\"/Users/me/myproject\""))
        #expect(!text.contains("\\/"))
    }

    @Test func unreadableFileIsSkippedNotQuarantined() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let good = sampleWorkspace()
        var locked = sampleWorkspace()
        locked.id = UUID()
        locked.name = "Locked"
        try store.save(good)
        try store.save(locked)
        let dir = store.projectDirectory(for: good.projectPath)
        let lockedFile = dir.appendingPathComponent("\(locked.id.uuidString).json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedFile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedFile.path) }
        // Running as root ignores file permissions, so there is nothing to prove here.
        guard !FileManager.default.isReadableFile(atPath: lockedFile.path) else { return }

        let loaded = store.loadWorkspaces(projectPath: good.projectPath)
        #expect(loaded.workspaces.map(\.id) == [good.id])
        #expect(loaded.quarantined.isEmpty)
        #expect(FileManager.default.fileExists(atPath: lockedFile.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!names.contains { $0.contains(".corrupt-") })

        // Once readable again, the same file loads normally.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedFile.path)
        #expect(Set(store.loadWorkspaces(projectPath: good.projectPath).workspaces.map(\.id)) == [good.id, locked.id])
    }

    @Test func failedQuarantineStillReportsTheOriginalFile() throws {
        let store = WorkspaceStore(root: try makeTempDir())
        let ws = sampleWorkspace()
        try store.save(ws)
        let dir = store.projectDirectory(for: ws.projectPath)
        let broken = dir.appendingPathComponent("broken.json")
        try Data("{ not json".utf8).write(to: broken)
        // A read-only folder lets the load read the files but not rename the corrupt one.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        guard !FileManager.default.isWritableFile(atPath: dir.path) else { return } // root

        let loaded = store.loadWorkspaces(projectPath: ws.projectPath)
        #expect(loaded.workspaces.map(\.id) == [ws.id])
        #expect(loaded.quarantined.map(\.lastPathComponent) == ["broken.json"])
        #expect(FileManager.default.fileExists(atPath: broken.path))
    }

    @Test func allocatesNamesInPoolOrderThenSuffixes() {
        #expect(NameAllocator.next(existing: []) == "Volta")
        #expect(NameAllocator.next(existing: ["Volta", "Bohr"]) == "Curie")
        #expect(NameAllocator.next(existing: NameAllocator.pool) == "Volta 2")
        #expect(NameAllocator.next(existing: NameAllocator.pool + ["Volta 2"]) == "Curie 2")
    }

    /// Scientists of electricity and computing.
    @Test func namePoolIsUniqueAsciiNames() {
        #expect(NameAllocator.pool.count == 16)
        #expect(Set(NameAllocator.pool).count == 16)
        #expect(NameAllocator.pool.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isLetter } })
    }
}

/// A FileManager whose moves always fail, to exercise the "keep the old folder" path without chmod tricks.
private final class RefusesToMoveFileManager: FileManager, @unchecked Sendable {
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        throw CocoaError(.fileWriteNoPermission)
    }
}
