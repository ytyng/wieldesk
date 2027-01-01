// Moves the pointer as a mouse does, which the Dock and the menu bar react to.
//
//   pointer displays             prints x y width height of each display
//   pointer push X Y SECONDS     arrives at a point, and goes on pushing there
//                                towards the nearer of the top and the bottom
import CoreGraphics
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

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "displays" {
    for display in displays {
        print(Int(display.minX), Int(display.minY), Int(display.width), Int(display.height))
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
