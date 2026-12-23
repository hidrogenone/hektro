import Foundation

struct TimeoutError: Error {}

/// Thread-safe byte sink for PTY output callbacks.
final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []

    var append: @Sendable (ArraySlice<UInt8>) -> Void {
        { [self] chunk in lock.lock(); bytes.append(contentsOf: chunk); lock.unlock() }
    }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: bytes, as: UTF8.self) }
    var count: Int { lock.lock(); defer { lock.unlock() }; return bytes.count }
}

/// Captures one exit code and lets a test await it.
final class ExitWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var code: Int32?

    var fire: @Sendable (Int32) -> Void {
        { [self] value in lock.lock(); code = value; lock.unlock() }
    }
    var value: Int32? { lock.lock(); defer { lock.unlock() }; return code }

    func wait(timeout: TimeInterval) async throws -> Int32 {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let code = value { return code }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw TimeoutError()
    }
}

/// Polls `condition` until it is true or the timeout passes.
func eventually(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw TimeoutError()
}

private final class BundleToken {}

struct ProductsDirectoryError: Error, CustomStringConvertible {
    var description: String { "couldn't find the products directory (argv: \(CommandLine.arguments))" }
}

/// Folder that holds SwiftPM build products (used to run the hv-hook binary).
/// Under `swift test` Swift Testing runs via swiftpm-testing-helper, which dlopen()s the test
/// image and passes its path in argv; Bundle.allBundles then has no .xctest entry.
func productsDirectory() throws -> URL {
    for argument in CommandLine.arguments where argument.hasPrefix("/") {
        var url = URL(fileURLWithPath: argument)
        while url.pathComponents.count > 1 {
            if url.pathExtension == "xctest" { return url.deletingLastPathComponent() }
            url = url.deletingLastPathComponent()
        }
    }
    let own = Bundle(for: BundleToken.self)
    if own.bundlePath.hasSuffix(".xctest") { return own.bundleURL.deletingLastPathComponent() }
    for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
        return bundle.bundleURL.deletingLastPathComponent()
    }
    throw ProductsDirectoryError()
}

/// Fresh temporary directory, resolved through /private so path comparisons are exact.
func makeTempDir(_ name: String = UUID().uuidString) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("hv-tests", isDirectory: true)
        .appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

/// Mutable reference cell for closures in tests.
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

@MainActor
func eventuallyMain(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw TimeoutError()
}
