// LTspiceSnap: development helper that opens .asc/.raw files in LTspice and captures each window.
// It is a separate app so Screen Recording permission can be granted to it alone.
// scripts/ltspice-snap.sh copies the files somewhere unprotected first, so LTspice can never modify the originals.
//   open -W -n LTspiceSnap.app --args <output-dir> <file> [<file> ...]
// Progress is written to <output-dir>/snap.log.
import AppKit
import CoreGraphics

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else { exit(2) }
let outputDirectory = URL(fileURLWithPath: arguments[0], isDirectory: true)
try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
let logURL = outputDirectory.appendingPathComponent("snap.log")
FileManager.default.createFile(atPath: logURL.path, contents: nil)
let logHandle = try FileHandle(forWritingTo: logURL)
func log(_ message: String) { logHandle.write(Data((message + "\n").utf8)) }

guard CGPreflightScreenCaptureAccess() else {
    CGRequestScreenCaptureAccess()
    log("ERROR: Screen Recording permission is required for LTspiceSnap")
    exit(3)
}

@discardableResult
func run(_ tool: String, _ args: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = args
    try? process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

func ltspiceWindow(titleContaining name: String) -> Int? {
    let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]) ?? []
    // LTspice keeps each tab as its own window; the newest matching window is the one just opened.
    return windows.filter {
        ($0[kCGWindowOwnerName as String] as? String) == "LTspice"
            && ($0[kCGWindowLayer as String] as? Int) == 0
            && (($0[kCGWindowName as String] as? String) ?? "").contains(name)
    }.compactMap { $0[kCGWindowNumber as String] as? Int }.max()
}

/// Bounds of LTspice's frontmost document window (window list order is front to back).
func frontmostLTspiceBounds() -> CGRect? {
    let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]) ?? []
    guard let front = windows.first(where: {
        ($0[kCGWindowOwnerName as String] as? String) == "LTspice" && ($0[kCGWindowLayer as String] as? Int) == 0
    }), let bounds = front[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
    return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
}

let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.analog.LTspice.App").isEmpty
for path in arguments.dropFirst() {
    // The caller passes copies in an unprotected folder (this app has no access to ~/Documents or iCloud Drive).
    let copy = URL(fileURLWithPath: path)
    let source = copy
    run("/usr/bin/open", ["-a", "LTspice", copy.path])
    var windowID: Int?
    for _ in 0..<40 where windowID == nil {
        Thread.sleep(forTimeInterval: 0.25)
        windowID = ltspiceWindow(titleContaining: source.lastPathComponent)
    }
    guard let windowID else {
        log("No LTspice window for \(source.lastPathComponent)")
        continue
    }
    // Let LTspice finish drawing (waveforms take longer to load).
    Thread.sleep(forTimeInterval: source.pathExtension.lowercased() == "raw" ? 20 : 1.5)
    let output = outputDirectory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".png")
    var status = run("/usr/sbin/screencapture", ["-x", "-o", "-l", String(windowID), output.path])
    if !FileManager.default.fileExists(atPath: output.path), let bounds = frontmostLTspiceBounds() {
        // Background tab windows can't be captured by ID; grab the front window's screen area instead.
        let region = "\(Int(bounds.minX)),\(Int(bounds.minY)),\(Int(bounds.width)),\(Int(bounds.height))"
        status = run("/usr/sbin/screencapture", ["-x", "-R", region, output.path])
    }
    if FileManager.default.fileExists(atPath: output.path) {
        log("Captured \(output.path)")
    } else {
        log("screencapture failed (status \(status)) for window \(windowID) of \(source.lastPathComponent)")
    }
}

if !wasRunning {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.analog.LTspice.App").forEach { $0.terminate() }
}
log("DONE")
