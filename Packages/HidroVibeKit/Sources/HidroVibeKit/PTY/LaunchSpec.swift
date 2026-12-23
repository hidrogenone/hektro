/// Everything needed to start one console process.
public struct LaunchSpec: Equatable, Sendable {
    /// Absolute path of the program to exec.
    public var executable: String
    /// argv[1...]; argv[0] is always `executable`.
    public var arguments: [String]
    /// The complete environment of the child (nothing is inherited implicitly).
    public var environment: [String: String]
    public var cwd: String

    public init(executable: String, arguments: [String], environment: [String: String], cwd: String) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.cwd = cwd
    }
}

/// Terminal grid size in character cells.
public struct PTYSize: Equatable, Sendable, Codable {
    public var cols: UInt16
    public var rows: UInt16

    public init(cols: UInt16, rows: UInt16) {
        self.cols = cols
        self.rows = rows
    }
}

extension LaunchSpec: CustomStringConvertible, CustomDebugStringConvertible {
    /// Variables whose values never appear in a description (test failures, logs).
    public static let secretVariables: Set<String> = ["CLAUDE_CODE_OAUTH_TOKEN"]

    public var description: String {
        let env = environment.keys.sorted().map { key in
            "\(key)=\(Self.secretVariables.contains(key) ? "<redacted>" : environment[key] ?? "")"
        }
        return "LaunchSpec(executable: \(executable), arguments: \(arguments), cwd: \(cwd), environment: [\(env.joined(separator: ", "))])"
    }

    public var debugDescription: String { description }
}
