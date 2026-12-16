// Dev helper: lists (or prints the id of) an app's main window even when it is not frontmost.
// Usage: swiftc -O scripts/winlist.swift -o winlist && ./winlist DiskLens [--id]
import Foundation
import CoreGraphics

let args = CommandLine.arguments
let ownerFilter = args.count > 1 ? args[1] : "DiskLens"
let idOnly = args.contains("--id")
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    guard owner == ownerFilter else { continue }
    let number = w[kCGWindowNumber as String] as? Int ?? 0
    let name = w[kCGWindowName as String] as? String ?? ""
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let onscreen = w[kCGWindowIsOnscreen as String] as? Bool ?? false
    let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let bw = bounds["Width"] as? Double ?? 0
    let bh = bounds["Height"] as? Double ?? 0
    let bx = bounds["X"] as? Double ?? 0
    let by = bounds["Y"] as? Double ?? 0
    guard layer == 0, bw > 400, bh > 300 else { continue }
    if idOnly {
        print("\(number)")
        exit(0)
    }
    print("\(number)\tonscreen=\(onscreen)\t\(Int(bx)),\(Int(by)) \(Int(bw))x\(Int(bh))\t\(name)")
}
