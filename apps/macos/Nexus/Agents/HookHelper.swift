import Darwin
import Foundation

nonisolated enum AgentPaths {
    /// The helper and the socket share a folder: the helper looks for the
    /// socket next to itself. Hook commands point at this copy of the helper,
    /// not the one in the app, so they keep working when the app moves.
    ///
    /// Named after the app, so a dev or QA copy, such as "Nexus Dev", doesn't
    /// take over the socket of the Nexus you use.
    static var folder: URL { folder(appName: Bundle.main.infoDictionary?["CFBundleName"] as? String) }

    static func folder(appName: String?) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent(appName ?? "Nexus", isDirectory: true)
    }

    static var telemetryPort: UInt16 { telemetryPort(appName: Bundle.main.infoDictionary?["CFBundleName"] as? String) }

    /// A dev or QA copy listens on a port of its own, for the same reason.
    static func telemetryPort(appName: String?) -> UInt16 {
        guard let appName, appName != "Nexus" else { return TelemetryReceiver.defaultPort }
        return TelemetryReceiver.defaultPort + 1 + UInt16(appName.stableHash % 500)
    }

    static var helper: URL { folder.appendingPathComponent("nexus-hook") }
    static var socket: URL { folder.appendingPathComponent("agents.sock") }
    static var bundledHelper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nexus-hook") }
}

nonisolated struct HookHelperInstaller: Sendable {
    let bundled: URL
    let installed: URL

    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: installed.path) }

    func install() throws {
        let manager = FileManager.default
        let data = try Data(contentsOf: bundled)
        if (try? Data(contentsOf: installed)) == data { return }
        let folder = installed.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(".nexus-hook-\(UUID().uuidString)")
        try data.write(to: temporary, options: .withoutOverwriting)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
        // Swapping in place, so a hook that's running the old copy finishes normally.
        guard rename(temporary.path, installed.path) == 0 else {
            let code = errno
            try? manager.removeItem(at: temporary)
            throw POSIXError(POSIXError.Code(rawValue: code) ?? .EIO)
        }
    }

    /// Keeps an installed helper in step with the app after an update.
    func refreshIfInstalled() {
        if isInstalled { try? install() }
    }
}
