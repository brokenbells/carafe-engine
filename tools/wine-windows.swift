// Prints how many on-screen windows belong to Wine's processes (Mac-side owner names "wine*" or
// ending in ".exe"), for the release gate that checks a program opens a window.
import CoreGraphics

let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
let count = windows.filter { window in
    let owner = (window[kCGWindowOwnerName as String] as? String ?? "").lowercased()
    let layer = window[kCGWindowLayer as String] as? Int ?? -1
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return layer == 0 && (bounds["Height"] ?? 0) > 100 && (owner.hasPrefix("wine") || owner.hasSuffix(".exe"))
}.count
print(count)
