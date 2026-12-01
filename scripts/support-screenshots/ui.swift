// ui.swift
// Tiny helper for capturing the support screenshots. Needs Accessibility (for
// events) and Screen Recording (for window titles) permission for the
// terminal running it.
//
//   ui windows PID          one line per on-screen window of that process:
//                           id x y w h layer title   (points, top-left origin)
//   ui front PID            exit 0 only if PID is the frontmost app
//   ui click X Y [right]    click at a screen point
//   ui move X Y             move the pointer
//
// Clicks and keys go to whatever is under the pointer or in front, so
// capture.sh checks `ui front` before every one. Without that check, a stray
// Escape lands in the terminal running Claude Code and cancels it.

import AppKit
import CoreGraphics

let args = Array(CommandLine.arguments.dropFirst())

func windows(pid: Int32) {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid {
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        // Skip the app's invisible menu-bar-sized strips.
        if (b["Height"] ?? 0) < 30 { continue }
        print(w[kCGWindowNumber as String] ?? 0, Int(b["X"] ?? 0), Int(b["Y"] ?? 0),
              Int(b["Width"] ?? 0), Int(b["Height"] ?? 0), layer,
              w[kCGWindowName as String] as? String ?? "")
    }
}

func post(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)?
        .post(tap: .cghidEventTap)
}

func click(_ p: CGPoint, right: Bool) {
    post(.mouseMoved, p, .left)
    usleep(150_000)
    post(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left)
    usleep(70_000)
    post(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left)
}

func point(_ i: Int) -> CGPoint { CGPoint(x: Double(args[i])!, y: Double(args[i + 1])!) }

// MARK: - Finding elements by label (Accessibility)

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}

func label(_ e: AXUIElement) -> String {
    for name in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
        if let s = attr(e, name as String) as? String, !s.isEmpty { return s }
    }
    return ""
}

func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &point)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

/// Depth-first walk of every window of the app, in screen order.
func walk(_ e: AXUIElement, depth: Int = 0, _ visit: (AXUIElement, Int) -> Void) {
    visit(e, depth)
    guard depth < 40, let children = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return }
    for child in children { walk(child, depth: depth + 1, visit) }
}

/// `find PID TEXT [N]`: prints the center of the Nth element (top to bottom)
/// whose label is exactly TEXT. Exit 1 if there is none.
func find(pid: pid_t, text: String, nth: Int) {
    let app = AXUIElementCreateApplication(pid)
    var hits: [CGRect] = []
    for window in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
        walk(window) { e, _ in
            if label(e) == text, let f = frame(e), f.width > 0, f.height > 0 { hits.append(f) }
        }
    }
    hits.sort { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY }
    guard nth >= 1, nth <= hits.count else { exit(1) }
    let f = hits[nth - 1]
    print(Int(f.midX), Int(f.midY))
}

/// `showmenu PID TEXT`: open the context menu of the element labelled TEXT,
/// or of the nearest ancestor that has one (a sidebar row's cell).
func showMenu(pid: pid_t, text: String) {
    let app = AXUIElementCreateApplication(pid)
    var target: AXUIElement?
    for window in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] where target == nil {
        walk(window) { e, _ in if target == nil, label(e) == text { target = e } }
    }
    var element = target
    while let e = element {
        if AXUIElementPerformAction(e, kAXShowMenuAction as CFString) == .success { exit(0) }
        element = attr(e, kAXParentAttribute) as! AXUIElement?
    }
    exit(1)
}

/// `dump PID`: every labelled element, for working out what to click.
func dump(pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    for window in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
        walk(window) { e, depth in
            let text = label(e)
            guard !text.isEmpty, let f = frame(e) else { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? "?"
            print(String(repeating: " ", count: depth), role, "\"\(text)\"", Int(f.minX), Int(f.minY), Int(f.width), Int(f.height))
        }
    }
}

switch args.first {
case "find": find(pid: pid_t(args[1])!, text: args[2], nth: args.count > 3 ? Int(args[3])! : 1)
case "dump": dump(pid: pid_t(args[1])!)
case "showmenu": showMenu(pid: pid_t(args[1])!, text: args[2])
case "windows": windows(pid: Int32(args[1])!)
case "front":
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    exit(front == Int32(args[1])! ? 0 : 1)
case "click": click(point(1), right: args.count > 3)
case "move": post(.mouseMoved, point(1), .left)
default:
    print("usage: ui windows PID | front PID | click X Y [right] | move X Y")
    exit(2)
}
