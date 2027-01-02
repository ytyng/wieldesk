// Moves the pointer as a mouse does, which the Dock and the menu bar react to.
//
//   pointer displays             prints x y width height of each display
//   pointer push X Y SECONDS     arrives at a point, and goes on pushing there
//                                towards the nearer of the top and the bottom
//   pointer click X Y
//   pointer right-click X Y
//   pointer front PID            switches to an app, as Cmd+Tab does
//   pointer find PID TITLE       prints the display, x and y of a button or a
//                                Dock icon that can be pressed
//   pointer title PID TITLE      the same of a window's title bar
import ApplicationServices
import Foundation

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

func find(_ title: String, _ roles: [String], in element: AXUIElement) -> CGPoint? {
    let role: String? = attribute(kAXRoleAttribute, of: element)
    if let role, roles.contains(role), matches(attribute(kAXTitleAttribute, of: element), title, role),
       attribute(kAXEnabledAttribute, of: element) ?? true {
        var frame = CGRect.zero
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value)
        guard let value, AXValueGetValue(value as! AXValue, .cgRect, &frame) else { return nil }
        return CGPoint(x: frame.midX, y: role == "AXWindow" ? frame.minY + 14 : frame.midY)
    }
    let children: [AXUIElement] = attribute(kAXChildrenAttribute, of: element) ?? []
    return children.lazy.compactMap { find(title, roles, in: $0) }.first
}

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "displays" {
    for display in displays {
        print(Int(display.minX), Int(display.minY), Int(display.width), Int(display.height))
    }
} else if let command = arguments.first, ["find", "title"].contains(command) {
    let words = Array(arguments)
    let roles = command == "title" ? ["AXWindow"] : ["AXButton", "AXDockItem"]
    guard let point = find(words[2], roles, in: AXUIElementCreateApplication(pid_t(words[1])!)) else {
        print("none")
        exit(1)
    }
    print(displays.firstIndex { $0.contains(point) } ?? -1, Int(point.x), Int(point.y))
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
