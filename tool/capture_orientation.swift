// Captures only the test process's window, including its native video layer.
import Foundation
import CoreGraphics

if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--check-permission" {
  guard CGPreflightScreenCaptureAccess() else {
    fputs("macOS screen capture permission unavailable; native window output cannot be verified\n", stderr)
    exit(2)
  }
  exit(0)
}

guard CommandLine.arguments.count >= 3,
      let processID = Int(CommandLine.arguments[1]) else {
  fputs("Usage: capture_orientation.swift <pid> <destination>\n", stderr)
  exit(1)
}
let destination = CommandLine.arguments[2]
let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let candidates = windows.filter {
  ($0[kCGWindowOwnerPID as String] as? Int) == processID &&
  ($0[kCGWindowLayer as String] as? Int) == 0
}
guard let window = candidates.max(by: { a, b in
  func area(_ window: [String: Any]) -> Double {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
  }
  return area(a) < area(b)
}), let identifier = window[kCGWindowNumber as String] as? Int else {
  fputs("No captureable window for test process \(processID); screen capture permission=\(CGPreflightScreenCaptureAccess())\n", stderr)
  exit(1)
}
let capture = Process()
capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
capture.arguments = ["-x", "-o", "-l", String(identifier), destination]
try capture.run()
capture.waitUntilExit()
exit(capture.terminationStatus)
