import Foundation

/// All work runs as the current user. Only the locally built, checked app is
/// swapped into place, after the user requests a restart.
struct UpdateInstaller: Sendable {
    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Bambu Control", isDirectory: true)
    }
    static var files: URL { root.appendingPathComponent("Files", isDirectory: true) }
    static var log: URL { files.appendingPathComponent("Update.log") }
    private let stage: URL
    private var source: URL { stage.appendingPathComponent("Source", isDirectory: true) }

    static func prepare(_ data: Data, release: AppRelease) throws -> Self {
        let fm = FileManager.default
        let expected = root.appendingPathComponent("Bambu Control.app")
        guard Bundle.main.bundleURL.resolvingSymlinksInPath().path == expected.path,
              files.resolvingSymlinksInPath().path == files.path,
              fm.isWritableFile(atPath: files.path) else {
            throw UpdateProblem("Open the installed copy in your Applications → Bambu Control folder before updating.")
        }
        let stage = files.appendingPathComponent(".install." + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let installer = Self(stage: stage)
        do {
            let zip = stage.appendingPathComponent("Source.zip")
            try data.write(to: zip, options: .withoutOverwriting)
            try Data("Preparing Bambu Control \(release.version) on this Mac.\n".utf8).write(to: log, options: .atomic)
            let unpacked = stage.appendingPathComponent("Unpacked", isDirectory: true)
            try installer.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            try fm.moveItem(at: unpacked.appendingPathComponent(release.folderName, isDirectory: true),
                            to: installer.source)
            let plist = installer.source.appendingPathComponent("Info.plist")
            let info = try PropertyListDecoder().decode(BundleInfo.self, from: Data(contentsOf: plist))
            guard info.CFBundleIdentifier == release.identifier,
                  info.CFBundleVersion == String(release.build),
                  info.CFBundleShortVersionString == release.version else {
                throw UpdateProblem("The files didn’t match the signed release. Your app is unchanged.")
            }
            try installer.run("/bin/bash", [installer.source.appendingPathComponent("scripts/build-mac.sh").path, "--prepare"])
            return installer
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }

    func restart() throws {
        let helper = source.appendingPathComponent("scripts/finish-install.sh")
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        try run("/bin/bash", [helper.path, stage.path, pid], wait: false)
    }

    func discard() { try? FileManager.default.removeItem(at: stage) }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String], wait: Bool = true) throws -> Process {
        let file = try FileHandle(forWritingTo: Self.log)
        defer { try? file.close() }
        try file.seekToEnd()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.currentDirectoryURL = stage
        task.standardOutput = file
        task.standardError = file
        task.standardInput = FileHandle.nullDevice
        try task.run()
        if wait {
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                throw UpdateProblem("The local build failed. This copy is unchanged. See the update log for details.")
            }
        }
        return task
    }

    private struct BundleInfo: Decodable {
        let CFBundleIdentifier: String
        let CFBundleVersion: String
        let CFBundleShortVersionString: String
    }
}
