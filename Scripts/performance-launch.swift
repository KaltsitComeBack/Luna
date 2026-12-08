// Run with xcrun swift Scripts/performance-launch.swift <media> <app bundle> [<app bundle> ...].
// Measures Launch Services to a visible window and an in-process open event to a matching title.
// The script starts and terminates only its own instances.
import AppKit
import CoreGraphics

struct MeasureError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@MainActor
func window(_ pid: pid_t, title: String? = nil) -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                             kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { info in
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
              info[kCGWindowLayer as String] as? Int == 0,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
              bounds["Width", default: 0] >= 300, bounds["Height", default: 0] >= 240 else { return false }
        return title.map { (info[kCGWindowName as String] as? String)?.contains($0) == true } ?? true
    }
}

@MainActor
func wait(_ description: String, until condition: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(10)
    while !condition() {
        if ContinuousClock.now > end { throw MeasureError(description) }
        try await Task.sleep(for: .milliseconds(10))
    }
}

func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = (ContinuousClock.now - start).components
    return Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1_000_000_000_000_000
}

@MainActor
func measure(app: URL, media: URL, run: Int) async throws {
    let workspace = NSWorkspace.shared
    let launch = NSWorkspace.OpenConfiguration()
    launch.createsNewApplicationInstance = true
    launch.addsToRecentItems = false
    let start = ContinuousClock.now
    let application = try await workspace.openApplication(at: app, configuration: launch)
    defer { application.terminate() }
    try await wait("Visible window unavailable") { window(application.processIdentifier) }
    let fresh = elapsedMilliseconds(since: start)

    let open = NSWorkspace.OpenConfiguration()
    open.addsToRecentItems = false
    let openedAt = ContinuousClock.now
    let destination = try await workspace.open([media], withApplicationAt: app, configuration: open)
    guard destination.processIdentifier == application.processIdentifier else {
        throw MeasureError("Open event was delivered to a different process")
    }
    try await wait("Target title unavailable. Window names require Screen Recording access.") {
        window(application.processIdentifier, title: media.lastPathComponent)
    }
    let warm = elapsedMilliseconds(since: openedAt)
    print("\(app.deletingLastPathComponent().lastPathComponent)\t\(run)\t\(String(format: "%.1f", fresh))\t\(String(format: "%.1f", warm))")
    application.terminate()
    try await wait("Measurement instance did not exit") { application.isTerminated }
}

let args = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
guard let media = args.first, args.count >= 2 else {
    fputs("Usage: xcrun swift Scripts/performance-launch.swift MEDIA APPLICATION [APPLICATION ...]\n", stderr)
    exit(2)
}
guard media.pathExtension.lowercased() != "livp" else {
    fputs("Use a still image or video for launch timing.\n", stderr)
    exit(2)
}
print("build\trun\tnew_process_window_ms\trunning_process_title_ms")
for run in 1...3 {
    for app in args.dropFirst() {
        try await measure(app: app, media: media, run: run)
    }
}
