// Prints the CGWindowID of a process's window: the one whose title contains NAME if given,
// else the largest normal window. Usage: swift scripts/window-id.swift PID [NAME]
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 2, let pid = Int32(args[1]) else {
    FileHandle.standardError.write(Data("usage: window-id.swift PID [NAME]\n".utf8))
    exit(2)
}
let name = args.count >= 3 ? args[2] : nil
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
func area(_ window: [String: Any]) -> Double {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
}
let pick = name.map { wanted in mine.first { (($0[kCGWindowName as String] as? String) ?? "").contains(wanted) } }
    ?? mine.max { area($0) < area($1) }
guard let id = pick?[kCGWindowNumber as String] as? Int else { exit(1) }
if ProcessInfo.processInfo.environment["WINDOW_BOUNDS"] != nil, let b = pick?[kCGWindowBounds as String] as? [String: Double] {
    // WINDOW_BOUNDS=1: print "x,y,w,h" (points) instead of the id, for `screencapture -R`.
    print("\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)),\(Int(b["Width"] ?? 0)),\(Int(b["Height"] ?? 0))")
} else {
    print(id)
}
