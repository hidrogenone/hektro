#!/usr/bin/env swift
// By-effect checks of a Hektro build launched by path, never the user's copy.
//   swift scripts/hk-ui.swift window <pid>                       → "<windowId> <x> <y> <w> <h>" of the largest window (screen points, top-left origin)
//   swift scripts/hk-ui.swift front <pid>                        → activates <pid> by pid, waits up to 2 s: "FRONT" (0) or "NOT FRONT" (3)
//   swift scripts/hk-ui.swift click <pid> <x> <y>
//   swift scripts/hk-ui.swift scroll <pid> <x> <y> <dy>          → one trackpad-style pixel scroll event at the point (dy > 0 scrolls up)
//   swift scripts/hk-ui.swift drag <pid> <x1> <y1> <x2> <y2>
//   swift scripts/hk-ui.swift type <pid> <text...>               → typed as key events (extra args are joined with spaces)
//   swift scripts/hk-ui.swift key <pid> <code> [cmd|opt|shift|ctrl ...]   → one key press (36 = Return, 11 = B)
//   swift scripts/hk-ui.swift menu <pid> <menuTitle> <itemTitle>  → presses a menu-bar item through Accessibility ("PRESSED", or exit 4 "NO SUCH MENU ITEM")
// Every command except `window` refuses (exit 3, "NOT A TEST BUILD") unless <pid>'s executable lives under
// this checkout's build/ or .build/ folder (run it from the repository root). `type` and `key` are delivered with postToPid; pointer
// events use the HID tap (postToPid does not click reliably), so they keep the guards below.
// Every input command takes the pid first and refuses (exit 3, nothing posted) unless <pid> is the frontmost app
// ("NOT FRONT") and, for pointer events, owns the topmost window under the point ("NOT OVER <pid>"). An installed
// Hektro may be running on the same Mac; an event posted at absolute coordinates would land in it.
// Posted mouse events carry zero deltaX/Y; the board pans by pointer location, so drags work.
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let args = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let usage = """
usage: window <pid> | front <pid> | click <pid> <x> <y> | scroll <pid> <x> <y> <dy> | drag <pid> <x1> <y1> <x2> <y2> | type <pid> <text...> | key <pid> <code> [cmd|opt|shift|ctrl ...] | menu <pid> <menuTitle> <itemTitle>
"""

func isFront(_ pid: Int32) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

/// Owner of the topmost layer-0 window containing `point`. The list is ordered front to back.
func windowOwner(at point: CGPoint) -> Int32? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
        let bounds = info[kCGWindowBounds as String] as? [String: Double] ?? [:]
        let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
        if rect.contains(point) { return info[kCGWindowOwnerPID as String] as? Int32 }
    }
    return nil
}

/// nil when it is safe to post a pointer event at `point`, else the refusal text.
func pointerRefusal(_ pid: Int32, _ point: CGPoint) -> String? {
    if !isFront(pid) { return "NOT FRONT" }
    if windowOwner(at: point) != pid { return "NOT OVER \(pid)" }
    return nil
}

func post(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
}

/// Key events go to the pid itself, not through the HID tap, so a focus change mid-command cannot
/// deliver them to another app (the user's Hektro runs on the same Mac).
func press(_ pid: Int32, _ code: CGKeyCode, _ flags: CGEventFlags, _ text: String? = nil) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        event?.flags = flags
        if let text { var units = Array(text.utf16); event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units) }
        event?.postToPid(pid); usleep(8_000)
    }
}

guard let command = args.first else { fail(usage) }
guard args.count >= 2, let pid = Int32(args[1]) else { fail(usage) }
// Allowlist: only a test build of this checkout is ever driven. Read-only `window` stays unrestricted.
let checkout = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path
let testBuildMarkers = [checkout + "/build/", checkout + "/.build/"]
if command != "window" {
    let executable = NSRunningApplication(processIdentifier: pid)?.executableURL?.resolvingSymlinksInPath().path ?? ""
    if !testBuildMarkers.contains(where: { executable.hasPrefix($0) }) {
        print("NOT A TEST BUILD"); exit(3)
    }
}

switch command {
case "window":
    guard args.count == 2 else { fail(usage) }
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    // An app owns several layer-0 windows (menu-bar strips, shadow slivers); the board window is the largest.
    var best: (id: Int, x: Int, y: Int, w: Int, h: Int)?
    for info in list where (info[kCGWindowOwnerPID as String] as? Int32) == pid && (info[kCGWindowLayer as String] as? Int) == 0 {
        let bounds = info[kCGWindowBounds as String] as? [String: Double] ?? [:]
        let candidate = (id: info[kCGWindowNumber as String] as? Int ?? 0, x: Int(bounds["X"] ?? 0), y: Int(bounds["Y"] ?? 0),
                         w: Int(bounds["Width"] ?? 0), h: Int(bounds["Height"] ?? 0))
        if candidate.w * candidate.h > (best.map { $0.w * $0.h } ?? 0) { best = candidate }
    }
    if let best { print(best.id, best.x, best.y, best.w, best.h); exit(0) }
    exit(1)
case "front":
    guard args.count == 2 else { fail(usage) }
    NSRunningApplication(processIdentifier: pid)?.activate()
    for _ in 0..<40 {
        if isFront(pid) { print("FRONT"); exit(0) }
        usleep(50_000)
    }
    print("NOT FRONT"); exit(3)
case "click":
    guard args.count == 4, let x = Double(args[2]), let y = Double(args[3]) else { fail(usage) }
    let point = CGPoint(x: x, y: y)
    if let refusal = pointerRefusal(pid, point) { print(refusal); exit(3) }
    post(.mouseMoved, point); usleep(50_000)
    // The press and release are re-checked: a focus steal during the pause must not deliver the click elsewhere.
    if let refusal = pointerRefusal(pid, point) { print(refusal); exit(3) }
    post(.leftMouseDown, point); usleep(50_000)
    post(.leftMouseUp, point)
case "scroll":
    guard args.count == 5, let x = Double(args[2]), let y = Double(args[3]), let dy = Int32(args[4]) else { fail(usage) }
    let point = CGPoint(x: x, y: y)
    if let refusal = pointerRefusal(pid, point) { print(refusal); exit(3) }
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(50_000)
    CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
case "drag":
    let values = args.dropFirst(2).compactMap(Double.init)
    guard args.count == 6, values.count == 4 else { fail(usage) }
    let from = CGPoint(x: values[0], y: values[1]), to = CGPoint(x: values[2], y: values[3])
    if let refusal = pointerRefusal(pid, from) { print(refusal); exit(3) }
    post(.mouseMoved, from); usleep(50_000)
    if let refusal = pointerRefusal(pid, from) { print(refusal); exit(3) }
    post(.leftMouseDown, from)
    var last = from
    for step in 1...20 {
        let t = Double(step) / 20
        let point = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
        // Every point is re-checked (frontmost and topmost window): a drag that leaves the window, or a focus
        // steal mid-drag, releases the button at the last good point and refuses.
        if let refusal = pointerRefusal(pid, point) {
            post(.leftMouseUp, last)
            print(refusal); exit(3)
        }
        post(.leftMouseDragged, point); last = point
        usleep(15_000)
    }
    post(.leftMouseUp, to)
case "type":
    guard args.count >= 3 else { fail(usage) }
    for character in args.dropFirst(2).joined(separator: " ") {
        if !isFront(pid) { print("NOT FRONT"); exit(3) }
        press(pid, 0, [], String(character))
    }
case "key":
    guard args.count >= 3, let code = UInt16(args[2]) else { fail(usage) }
    var flags = CGEventFlags()
    for name in args.dropFirst(3) {
        switch name {
        case "cmd": flags.insert(.maskCommand)
        case "opt": flags.insert(.maskAlternate)
        case "shift": flags.insert(.maskShift)
        case "ctrl": flags.insert(.maskControl)
        default: fail("unknown modifier '\(name)' (cmd|opt|shift|ctrl)")
        }
    }
    if !isFront(pid) { print("NOT FRONT"); exit(3) }
    press(pid, code, flags)
case "menu":
    guard args.count == 4 else { fail(usage) }
    if !isFront(pid) { print("NOT FRONT"); exit(3) }
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    func title(_ element: AXUIElement) -> String? { attribute(element, kAXTitleAttribute) as? String }
    let app = AXUIElementCreateApplication(pid)
    guard let bar = attribute(app, kAXMenuBarAttribute) else { print("NO SUCH MENU ITEM"); exit(4) }
    let barItem = children(bar as! AXUIElement).first { title($0) == args[2] }
    let item = barItem.flatMap { children($0).first }.flatMap { children($0).first { title($0) == args[3] } }
    guard let item else { print("NO SUCH MENU ITEM"); exit(4) }
    guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { print("PRESS FAILED"); exit(4) }
    print("PRESSED")
default:
    fail(usage)
}
