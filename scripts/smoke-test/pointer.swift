// Moves the pointer as a mouse does, which the Dock and the menu bar react to.
//
//   pointer displays             prints x y width height of each display
//   pointer push X Y SECONDS     arrives at a point, and goes on pushing there
//                                towards the nearer of the top and the bottom
//   pointer click X Y
//   pointer right-click X Y
//   pointer front PID            switches to an app, as Cmd+Tab does
//   pointer find PID TITLE       prints the display, x and y of a button or a
//                                Dock icon that can be pressed; where a sheet
//                                is open, of the one in the topmost sheet
//   pointer title PID TITLE      the same of a window's title bar
//   pointer frame PID TITLE      prints x y width height of a window
//   pointer usable               prints the same of the first display without
//                                the menu bar and the Dock
//   pointer menu PID TITLE       chooses a menu item
import AppKit

var ids = [CGDirectDisplayID](repeating: 0, count: 8)
var count: UInt32 = 0
CGGetActiveDisplayList(8, &ids, &count)
let displays = ids.prefix(Int(count)).map(CGDisplayBounds)

func move(to point: CGPoint, by distance: Int64) {
    let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)!
    event.setIntegerValueField(.mouseEventDeltaY, value: distance)
    event.post(tap: .cghidEventTap)
    usleep(16000)
}

func click(_ point: CGPoint, _ types: [CGEventType], _ button: CGMouseButton) {
    move(to: point, by: 0)
    for type in types {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)!
            .post(tap: .cghidEventTap)
        usleep(60000)
    }
}

func attribute<Value>(_ name: String, of element: AXUIElement) -> Value? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value as? Value
}

/// The title of a window has its subtitle behind it here.
func matches(_ found: String?, _ title: String, _ role: String) -> Bool {
    found == title || (role == "AXWindow" && found?.hasPrefix(title + " ") == true)
}

func search(_ title: String, _ roles: [String], _ element: AXUIElement) -> AXUIElement? {
    let role: String? = attribute(kAXRoleAttribute, of: element)
    if let role, roles.contains(role), matches(attribute(kAXTitleAttribute, of: element), title, role),
       attribute(kAXEnabledAttribute, of: element) ?? true { return element }
    let children: [AXUIElement] = attribute(kAXChildrenAttribute, of: element) ?? []
    return children.lazy.compactMap { search(title, roles, $0) }.first
}

func frame(of element: AXUIElement) -> CGRect? {
    var frame = CGRect.zero
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value)
    guard let value, AXValueGetValue(value as! AXValue, .cgRect, &frame) else { return nil }
    return frame
}

func find(_ title: String, _ roles: [String], in root: AXUIElement) -> CGPoint? {
    guard let element = search(title, roles, root), let frame = frame(of: element) else { return nil }
    return CGPoint(x: frame.midX, y: roles == ["AXWindow"] ? frame.minY + 14 : frame.midY)
}

/// The sheet that lies on top of the others: each one is a child of the one below.
func topmostSheet(in root: AXUIElement) -> AXUIElement? {
    let children: [AXUIElement] = attribute(kAXChildrenAttribute, of: root) ?? []
    for child in children {
        let role: String? = attribute(kAXRoleAttribute, of: child)
        guard role == "AXWindow" || role == "AXSheet" else { continue }
        if let sheet = topmostSheet(in: child) { return sheet }
        if role == "AXSheet" { return child }
    }
    return nil
}

func show(_ frame: CGRect) {
    print(Int(frame.minX), Int(frame.minY), Int(frame.width), Int(frame.height))
}

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "displays" {
    for display in displays {
        print(Int(display.minX), Int(display.minY), Int(display.width), Int(display.height))
    }
} else if let command = arguments.first, ["find", "title"].contains(command) {
    let words = Array(arguments)
    let roles = command == "title" ? ["AXWindow"] : ["AXButton", "AXDockItem"]
    let app = AXUIElementCreateApplication(pid_t(words[1])!)
    let root = command == "title" ? app : topmostSheet(in: app) ?? app
    guard let point = find(words[2], roles, in: root) else {
        print("none")
        exit(1)
    }
    print(displays.firstIndex { $0.contains(point) } ?? -1, Int(point.x), Int(point.y))
} else if arguments.first == "usable" {
    let screen = NSScreen.screens[0]
    var usable = screen.visibleFrame
    usable.origin.y = screen.frame.maxY - usable.maxY
    show(usable)
} else if let command = arguments.first, ["frame", "menu"].contains(command) {
    let words = Array(arguments)
    let app = AXUIElementCreateApplication(pid_t(words[1])!)
    guard let found = search(words[2], command == "menu" ? ["AXMenuItem"] : ["AXWindow"], app) else {
        print("none")
        exit(1)
    }
    if command == "menu" {
        // No answer comes while the item has a dialog open.
        AXUIElementPerformAction(found, kAXPressAction as CFString)
    } else if let frame = frame(of: found) {
        show(frame)
    }
} else if arguments.first == "front" {
    let app = AXUIElementCreateApplication(pid_t(Array(arguments)[1])!)
    exit(AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success ? 0 : 1)
} else if let command = arguments.first, ["click", "right-click"].contains(command) {
    let numbers = arguments.dropFirst().compactMap(Double.init)
    let point = CGPoint(x: numbers[0], y: numbers[1])
    if command == "click" {
        click(point, [.leftMouseDown, .leftMouseUp], .left)
    } else {
        click(point, [.rightMouseDown, .rightMouseUp], .right)
    }
} else {
    let numbers = arguments.dropFirst().compactMap(Double.init)
    let target = CGPoint(x: numbers[0], y: numbers[1])
    let display = displays.first { $0.contains(target) }!
    let direction: Double = target.y < display.midY ? -1 : 1
    for step in 0...30 {
        move(to: CGPoint(x: target.x, y: target.y - direction * Double(300 - step * 10)), by: Int64(direction) * 10)
    }
    for step in 0..<Int(numbers[2] * 60) {
        move(to: CGPoint(x: target.x + Double(step % 3), y: target.y), by: Int64(direction) * 12)
    }
}
