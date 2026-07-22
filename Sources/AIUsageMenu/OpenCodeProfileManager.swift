import AppKit
import Darwin
import Foundation

struct OpenCodeProfile: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let label: String

    var providerID: String {
        "opencode:\(id.uuidString.lowercased())"
    }

    var profileDirectory: URL {
        OpenCodeProfileManager.profilesDirectory.appendingPathComponent(id.uuidString.lowercased())
    }

    var dataHome: URL {
        profileDirectory.appendingPathComponent("data")
    }

    var configDirectory: URL {
        profileDirectory.appendingPathComponent("config")
    }

    var databaseURL: URL {
        dataHome.appendingPathComponent("opencode/opencode.db")
    }

    var authURL: URL {
        dataHome.appendingPathComponent("opencode/auth.json")
    }

    var launcherURL: URL {
        profileDirectory.appendingPathComponent("Launch OpenCode.command")
    }
}

enum OpenCodeProfileError: LocalizedError {
    case invalidLabel
    case invalidAPIKey
    case executableUnavailable
    case couldNotLaunch

    var errorDescription: String? {
        switch self {
        case .invalidLabel: "Enter a name for this OpenCode account."
        case .invalidAPIKey: "Paste a valid OpenCode Go API key."
        case .executableUnavailable: "The OpenCode executable could not be found."
        case .couldNotLaunch: "Terminal could not launch this OpenCode account."
        }
    }
}

enum OpenCodeProfileManager {
    private static let defaultsKey = "managedOpenCodeProfiles"

    static var profilesDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AI Usage Menu/OpenCode Profiles")
    }

    static func loadProfiles() -> [OpenCodeProfile] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let profiles = try? JSONDecoder().decode([OpenCodeProfile].self, from: data)
        else { return [] }
        return profiles.filter {
            FileManager.default.fileExists(atPath: $0.authURL.path)
        }
    }

    static func createProfile(label: String, apiKey: String) throws -> OpenCodeProfile {
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanLabel.isEmpty else { throw OpenCodeProfileError.invalidLabel }
        guard cleanKey.count >= 12, !cleanKey.contains(where: \.isWhitespace) else {
            throw OpenCodeProfileError.invalidAPIKey
        }

        let profile = OpenCodeProfile(id: UUID(), label: cleanLabel)
        do {
            try createPrivateDirectory(profilesDirectory)
            try createPrivateDirectory(profile.profileDirectory)
            try createPrivateDirectory(profile.dataHome)
            try createPrivateDirectory(profile.authURL.deletingLastPathComponent())
            try createPrivateDirectory(profile.configDirectory)
            let authData = try authFileData(apiKey: cleanKey)
            try createProtectedFile(authData, at: profile.authURL, permissions: 0o600)
            try createLauncher(for: profile)
            var profiles = loadProfiles()
            profiles.append(profile)
            try saveProfiles(profiles)
            return profile
        } catch {
            try? FileManager.default.removeItem(at: profile.profileDirectory)
            throw error
        }
    }

    @MainActor
    static func launch(_ profile: OpenCodeProfile) throws {
        if !FileManager.default.fileExists(atPath: profile.launcherURL.path) {
            try createLauncher(for: profile)
        }
        guard NSWorkspace.shared.open(profile.launcherURL) else {
            throw OpenCodeProfileError.couldNotLaunch
        }
    }

    static func remove(_ profile: OpenCodeProfile) throws {
        if FileManager.default.fileExists(atPath: profile.profileDirectory.path) {
            try FileManager.default.removeItem(at: profile.profileDirectory)
        }
        try saveProfiles(loadProfiles().filter { $0.id != profile.id })
    }

    static func authFileData(apiKey: String) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: ["opencode-go": ["type": "api", "key": apiKey]],
            options: [.prettyPrinted, .sortedKeys])
    }

    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func saveProfiles(_ profiles: [OpenCodeProfile]) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(profiles), forKey: defaultsKey)
    }

    private static func createPrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func createLauncher(for profile: OpenCodeProfile) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let executable = try LocalProcessRunner.firstExecutable(
            named: "OpenCode CLI",
            candidates: [
                "\(home)/.opencode/bin/opencode",
                "\(home)/.local/bin/opencode",
                "/opt/homebrew/bin/opencode",
                "/usr/local/bin/opencode",
            ])
        let script = """
            #!/bin/zsh
            export XDG_DATA_HOME=\(shellQuoted(profile.dataHome.path))
            export XDG_CONFIG_HOME=\(shellQuoted(profile.configDirectory.path))
            export OPENCODE_CONFIG_DIR=\(shellQuoted(profile.configDirectory.path))
            cd \(shellQuoted(home))
            exec \(shellQuoted(executable.path))
            """
        if FileManager.default.fileExists(atPath: profile.launcherURL.path) {
            try FileManager.default.removeItem(at: profile.launcherURL)
        }
        try createProtectedFile(Data(script.utf8), at: profile.launcherURL, permissions: 0o700)
    }

    private static func createProtectedFile(
        _ data: Data,
        at url: URL,
        permissions: mode_t
    ) throws {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL, permissions)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(descriptor) }
        try data.withUnsafeBytes { bytes in
            guard var pointer = bytes.baseAddress else { return }
            var remaining = bytes.count
            while remaining > 0 {
                let written = Darwin.write(descriptor, pointer, remaining)
                guard written >= 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                remaining -= written
                pointer = pointer.advanced(by: written)
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
