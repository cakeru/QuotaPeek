import Foundation
import Darwin

enum LocalProcessError: LocalizedError, Sendable {
    case executableNotFound(String)
    case launchFailed(String)
    case failed(String, Int32)
    case emptyOutput(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case let .executableNotFound(name):
            "\(name) is not installed at a trusted local path."
        case let .launchFailed(name):
            "Could not start the local \(name) adapter."
        case let .failed(name, status):
            "The local \(name) adapter exited with status \(status)."
        case let .emptyOutput(name):
            "The local \(name) adapter returned no data."
        case let .timedOut(name):
            "The local \(name) adapter timed out."
        }
    }
}

enum LocalProcessRunner {
    static func firstExecutable(named name: String, candidates: [String]) throws -> URL {
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw LocalProcessError.executableNotFound(name)
        }
        return URL(fileURLWithPath: path)
    }

    static func sanitizedEnvironment(
        source: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var result: [String: String] = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "LANG": source["LANG"] ?? "en_US.UTF-8",
            "TERM": "dumb",
            "NO_COLOR": "1",
        ]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] {
            if let value = source[key] { result[key] = value }
        }
        return result
    }

    static func run(
        executable: URL,
        displayName: String,
        arguments: [String],
        standardInput: Data? = nil,
        timeout: Duration = .seconds(15)
    ) async throws -> Data {
        try await Task.detached(priority: .utility) {
            try runSynchronously(
                executable: executable,
                displayName: displayName,
                arguments: arguments,
                standardInput: standardInput,
                timeout: timeout)
        }.value
    }

    private static func runSynchronously(
        executable: URL,
        displayName: String,
        arguments: [String],
        standardInput: Data?,
        timeout: Duration
    ) throws -> Data {
        let process = Process()
        let output = Pipe()
        let input = standardInput == nil ? nil : Pipe()
        let finished = DispatchSemaphore(value: 0)

        process.executableURL = executable
        process.arguments = arguments
        process.environment = sanitizedEnvironment()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = input
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            throw LocalProcessError.launchFailed(displayName)
        }

        if let standardInput, let input {
            input.fileHandleForWriting.write(standardInput)
            try? input.fileHandleForWriting.close()
        }

        let timeoutSeconds = max(1, timeout.components.seconds)
        if finished.wait(timeout: .now() + .seconds(Int(timeoutSeconds))) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + .seconds(1)) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
            throw LocalProcessError.timedOut(displayName)
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            throw LocalProcessError.failed(displayName, process.terminationStatus)
        }
        guard !data.isEmpty else {
            throw LocalProcessError.emptyOutput(displayName)
        }
        return data
    }
}
