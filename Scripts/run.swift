// Local installer for make run. The installed app never runs this script.
import AppKit
import CryptoKit

let files = FileManager.default
let project = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
let appName = "Glissé Local.app"
let bundleID = "local.glisse.Trackpad"
let executable = "GlisseLocal"

struct InstallError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func command(_ path: String, _ arguments: [String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw InstallError("\(path) exited with status \(task.terminationStatus)")
    }
}

func isGlisse(_ url: URL) -> Bool {
    guard url.lastPathComponent == appName,
          (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
          let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
        return false
    }
    return info["CFBundleIdentifier"] as? String == bundleID &&
        info["CFBundleExecutable"] as? String == executable
}

func running() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
        !$0.isTerminated && $0.bundleURL.map(isGlisse) == true
    }
}

// Build folders can be removed by make clean. Migrate a prior make run
// from there to the user's Applications folder on its next update.
let buildCopies = ["build", "dist"].map { project.appendingPathComponent("\($0)/\(appName)") }

func destination() -> URL {
    let userApp = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appName)")
    let systemApp = URL(fileURLWithPath: "/Applications/\(appName)")
    let active = running().compactMap(\.bundleURL).filter { url in
        !buildCopies.contains { $0.path == url.path }
    }
    let installed = [userApp, systemApp].filter(isGlisse)
    let existing = (active + installed).first
    if let existing { return existing }
    // Also find a quit, previously installed copy at a custom location.
    if let known = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
       known.path.hasPrefix(files.homeDirectoryForCurrentUser.path + "/"),
       !known.pathComponents.contains(".Trash"), !known.pathComponents.contains(".build"),
       !buildCopies.contains(where: { $0.path == known.path }), isGlisse(known) {
        return known
    }
    return userApp
}

func waitFor(_ condition: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(8)
    while !condition() {
        guard Date() < deadline else { throw InstallError("Timed out waiting for Glissé.") }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
}

func stop(_ apps: [NSRunningApplication]) throws {
    for app in apps where !app.isTerminated {
        // Glissé handles SIGTERM to restore the pointer before exiting.
        if kill(app.processIdentifier, SIGTERM) != 0 && errno != ESRCH {
            throw InstallError("Could not close Glissé. Quit it and try again.")
        }
    }
    try waitFor { apps.allSatisfy(\.isTerminated) }
}

func launch(_ url: URL) throws {
    func ready() -> Bool {
        running().contains { $0.bundleURL?.path == url.path && $0.isFinishedLaunching }
    }
    if !ready() {
        try command("/usr/bin/open", [url.path])
        try waitFor(ready)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard ready() else { throw InstallError("Glissé exited during startup.") }
    }
}

func verify(_ app: URL) throws {
    try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
}

func install(binary: URL, identity: String) throws {
    let target = destination()
    let parent = target.deletingLastPathComponent()
    try files.createDirectory(at: parent, withIntermediateDirectories: true)
    let exists = files.fileExists(atPath: target.path)
    guard !exists || isGlisse(target) else {
        throw InstallError("An unrelated file already exists at \(target.path). It was left untouched.")
    }

    let inputs = [
        (binary, "MacOS/\(executable)"),
        (project.appendingPathComponent("Resources/Info.plist"), "Info.plist"),
        (project.appendingPathComponent("Resources/AppIcon.icns"), "Resources/AppIcon.icns"),
        (project.appendingPathComponent("LICENSE"), "Resources/LICENSE")
    ]
    // Signing rewrites the executable. Compare the original inputs so a
    // repeat invocation can reuse the valid app without using the key again.
    let marker = "Contents/Resources/BuildInputs"
    let fingerprint = try ([identity] + inputs.map {
        SHA256.hash(data: try Data(contentsOf: $0.0)).description
    }).joined(separator: "\n")
    if exists, (try? String(contentsOf: target.appendingPathComponent(marker), encoding: .utf8)) == fingerprint,
       (try? verify(target)) != nil {
        try stop(running().filter { app in buildCopies.contains { $0.path == app.bundleURL?.path } })
        try launch(target)
    } else {
        // Stay on the same volume. Keep the previous app intact while building.
        let stage = parent.appendingPathComponent(".glisse-\(UUID().uuidString).noindex")
        let next = stage.appendingPathComponent(appName)
        let backup = stage.appendingPathComponent("Previous \(appName)")
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer {
            // Never delete a backup if restoring it or sending it to Trash failed.
            if files.fileExists(atPath: next.path) { try? files.trashItem(at: next, resultingItemURL: nil) }
            if !files.fileExists(atPath: backup.path) && !files.fileExists(atPath: next.path) {
                try? files.removeItem(at: stage)
            }
        }
        for (source, path) in inputs {
            let output = next.appendingPathComponent("Contents/\(path)")
            try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: source, to: output)
        }
        try fingerprint.write(to: next.appendingPathComponent(marker), atomically: true, encoding: .utf8)
        guard isGlisse(next) else { throw InstallError("The new bundle has an unexpected identity.") }
        try command("/usr/bin/codesign", ["--force", "--options", "runtime", "--timestamp=none",
                                          "--sign", identity, next.path])
        try verify(next)
        try command(next.appendingPathComponent("Contents/MacOS/\(executable)").path, ["--version"])

        let previous = running()
        let restoreURL = previous.first?.bundleURL
        var moved = false
        do {
            try stop(previous)
            if exists { try files.moveItem(at: target, to: backup) }
            try files.moveItem(at: next, to: target)
            moved = true
            try launch(target)
        } catch {
            if moved {
                try stop(running().filter { $0.bundleURL?.path == target.path })
                try files.moveItem(at: target, to: next)
            }
            if files.fileExists(atPath: backup.path) { try files.moveItem(at: backup, to: target) }
            if let restoreURL { try launch(restoreURL) }
            throw error
        }
        if exists { try files.trashItem(at: backup, resultingItemURL: nil) }
    }

    for old in buildCopies where old.path != target.path && isGlisse(old) {
        try files.trashItem(at: old, resultingItemURL: nil)
    }
    print("Glissé Local is running at \(target.path)")
    print("Look for the sliders in the menu bar. Slide the left edge for brightness or the right for volume.")
}

do {
    guard CommandLine.arguments.count == 3 else { throw InstallError("Run make run from the project folder.") }
    try install(binary: URL(fileURLWithPath: CommandLine.arguments[1]), identity: CommandLine.arguments[2])
} catch {
    FileHandle.standardError.write(Data("Glissé installation failed. \(error)\n".utf8))
    exit(1)
}
