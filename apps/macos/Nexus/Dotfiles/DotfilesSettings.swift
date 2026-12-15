import Foundation
import Observation

@Observable
final class DotfilesSettings {
    static let repositoryURLKey = "dotfilesRepositoryURL"
    static let folderKey = "dotfilesFolder"
    static let setupScriptKey = "dotfilesSetupScript"
    nonisolated static let defaultFolder = "~/dotfiles"
    nonisolated static let defaultSetupScript = "install.sh"

    var repositoryURL: String {
        didSet { store.set(repositoryURL, forKey: Self.repositoryURLKey) }
    }

    var folder: String {
        didSet { store.set(folder, forKey: Self.folderKey) }
    }

    var setupScript: String {
        didSet { store.set(setupScript, forKey: Self.setupScriptKey) }
    }

    @ObservationIgnored private let store: any SettingsStore
    @ObservationIgnored let home: URL

    init(store: any SettingsStore = UserDefaults.standard, home: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.store = store
        self.home = home
        repositoryURL = store.string(forKey: Self.repositoryURLKey) ?? ""
        folder = store.string(forKey: Self.folderKey) ?? Self.defaultFolder
        setupScript = store.string(forKey: Self.setupScriptKey) ?? Self.defaultSetupScript
    }

    var repositoryURLProblem: String? { DotfilesValidation.repositoryURLProblem(repositoryURL) }
    var folderProblem: String? { DotfilesValidation.folderProblem(folder) }
    var setupScriptProblem: String? { DotfilesValidation.setupScriptProblem(setupScript) }

    var hasRepositoryURL: Bool {
        !repositoryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var problem: String? { repositoryURLProblem ?? folderProblem ?? setupScriptProblem }

    var folderURL: URL {
        DotfilesValidation.expand(folder.trimmingCharacters(in: .whitespacesAndNewlines), home: home)
    }

    var config: DotfilesConfig? {
        guard problem == nil else { return nil }
        return DotfilesConfig(
            repositoryURL: repositoryURL.trimmingCharacters(in: .whitespacesAndNewlines),
            folder: folderURL,
            setupScript: setupScript.trimmingCharacters(in: .whitespacesAndNewlines),
            home: home
        )
    }

    func useFolder(_ url: URL) {
        folder = DotfilesValidation.abbreviate(url.standardizedFileURL.path, home: home)
    }
}

nonisolated struct DotfilesConfig: Equatable, Sendable {
    var repositoryURL: String
    var folder: URL
    var setupScript: String
    var home: URL

    var displayFolder: String { DotfilesValidation.abbreviate(folder.path, home: home) }
}

nonisolated enum DotfilesValidation {
    static let urlExample = "git@github.com:you/dotfiles.git"

    static func repositoryURLProblem(_ value: String) -> String? {
        let url = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty {
            return "Enter the repository's SSH or HTTPS URL, such as \(urlExample)."
        }
        if url.contains(where: \.isWhitespace) {
            return "Remove the spaces from the URL."
        }
        guard GitRemote.isRecognized(url) else {
            return "Use an SSH or HTTPS URL, such as \(urlExample)."
        }
        return nil
    }

    static func folderProblem(_ value: String) -> String? {
        let folder = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if folder.isEmpty {
            return "Enter a folder, such as \(DotfilesSettings.defaultFolder)."
        }
        guard folder == "~" || folder.hasPrefix("~/") || folder.hasPrefix("/") else {
            return "Use a full path that starts with / or ~, such as \(DotfilesSettings.defaultFolder)."
        }
        return nil
    }

    static func setupScriptProblem(_ value: String) -> String? {
        let script = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if script.isEmpty {
            return "Enter the script's path in the repository, such as \(DotfilesSettings.defaultSetupScript)."
        }
        if script.hasPrefix("/") || script.hasPrefix("~") {
            return "Use a path inside the repository, such as \(DotfilesSettings.defaultSetupScript), not a full path."
        }
        if script.split(separator: "/").contains("..") {
            return "Use a path inside the repository, without \"..\"."
        }
        if script.hasSuffix("/") {
            return "Use the path of a file, not a folder."
        }
        return nil
    }

    static func expand(_ path: String, home: URL) -> URL {
        if path == "~" { return home.standardizedFileURL }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2))).standardizedFileURL
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    static func abbreviate(_ path: String, home: URL) -> String {
        let homePath = home.standardizedFileURL.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }
}

nonisolated enum GitRemote {
    private static let schemes: Set<String> = ["https", "http", "ssh", "git", "git+ssh", "ssh+git", "file"]

    static func isRecognized(_ url: String) -> Bool {
        if let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(), url.contains("://") {
            guard schemes.contains(scheme) else { return false }
            if scheme == "file" { return components.path.count > 1 }
            return !(components.host ?? "").isEmpty && components.path.count > 1
        }
        if url.hasPrefix("/") { return url.count > 1 }
        return scpLike(url) != nil
    }

    /// Reduces a remote to its host and path, so the SSH, HTTPS and
    /// scp-style spellings of one repository compare equal. `git remote
    /// get-url` applies `url.<base>.insteadOf` rewrites, so the remote can
    /// come back in a different spelling from the one in Settings.
    static func normalized(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var hostAndPath: String
        if trimmed.contains("://"), let components = URLComponents(string: trimmed) {
            if components.scheme?.lowercased() == "file" {
                hostAndPath = URL(fileURLWithPath: components.path).standardizedFileURL.path
            } else {
                hostAndPath = (components.host ?? "").lowercased() + "/" + components.path.trimmingPrefix("/")
            }
        } else if trimmed.hasPrefix("/") {
            hostAndPath = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        } else if let (host, path) = scpLike(trimmed) {
            hostAndPath = host.lowercased() + "/" + path.trimmingPrefix("/")
        } else {
            hostAndPath = trimmed
        }
        while hostAndPath.hasSuffix("/") { hostAndPath.removeLast() }
        if hostAndPath.hasSuffix(".git") { hostAndPath.removeLast(4) }
        return hostAndPath
    }

    static func matches(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs) == normalized(rhs)
    }

    /// Git reads `[user@]host:path` as SSH when the colon comes before any
    /// slash.
    private static func scpLike(_ url: String) -> (host: String, path: String)? {
        guard let colon = url.firstIndex(of: ":") else { return nil }
        let authority = url[..<colon]
        let path = url[url.index(after: colon)...]
        guard !authority.contains("/"), !path.isEmpty else { return nil }
        let host = authority.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return (host, String(path))
    }
}
