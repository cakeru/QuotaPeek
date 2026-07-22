import CookieCrypto
import CryptoKit
import Darwin
import Foundation
import Security

enum SecureSessionSupportError: LocalizedError, Sendable {
    case credentialFileUnsafe
    case chromeSessionUnavailable(String)
    case keychainUnavailable
    case invalidResponse(String)
    case requestFailed(String, Int)
    case redirectBlocked(String)

    var errorDescription: String? {
        switch self {
        case .credentialFileUnsafe:
            "The local credential file has unsafe ownership or permissions."
        case let .chromeSessionUnavailable(provider):
            "No active \(provider) session was found in Chrome's Default profile."
        case .keychainUnavailable:
            "Chrome Safe Storage could not be read from Keychain."
        case let .invalidResponse(provider):
            "\(provider) returned an unexpected usage response."
        case let .requestFailed(provider, status):
            "\(provider) session request failed with HTTP \(status)."
        case let .redirectBlocked(provider):
            "\(provider) attempted a redirect outside its approved host."
        }
    }
}

struct DecryptedCookie: Sendable {
    let host: String
    let name: String
    let value: String
}

enum SecureSessionSupport {
    private struct StoredCookie: Decodable {
        let host_key: String
        let name: String
        let value: String
        let encrypted_value: String
    }

    static func validateCredentialFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw SecureSessionSupportError.credentialFileUnsafe
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let owner = (attributes[.ownerAccountID] as? NSNumber)?.uint32Value
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.uint16Value ?? 0
        guard owner == getuid(), permissions & 0o077 == 0 else {
            throw SecureSessionSupportError.credentialFileUnsafe
        }
    }

    static func readChromeCookies(hosts: [String], provider: String) async throws -> [DecryptedCookie] {
        let database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome/Default/Cookies").path
        guard FileManager.default.fileExists(atPath: database) else {
            throw SecureSessionSupportError.chromeSessionUnavailable(provider)
        }
        let quotedHosts = hosts
            .map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }
            .joined(separator: ",")
        let query = """
            SELECT host_key, name, value, hex(encrypted_value) AS encrypted_value
            FROM cookies
            WHERE host_key IN (\(quotedHosts));
            """
        let data = try await LocalProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
            displayName: "Chrome session reader",
            arguments: ["-readonly", "-json", database, query])
        let stored = try JSONDecoder().decode([StoredCookie].self, from: data)
        guard !stored.isEmpty else {
            throw SecureSessionSupportError.chromeSessionUnavailable(provider)
        }

        let needsDecryption = stored.contains { !$0.encrypted_value.isEmpty }
        let password: Data
        if needsDecryption {
            password = try await chromeSafeStoragePasswordCache.value()
        } else {
            password = Data()
        }
        let cookies = stored.compactMap { cookie -> DecryptedCookie? in
            let decrypted: String?
            if !cookie.value.isEmpty {
                decrypted = cookie.value
            } else if let encrypted = Data(hex: cookie.encrypted_value) {
                decrypted = decrypt(cookie: encrypted, password: password, host: cookie.host_key)
            } else {
                decrypted = nil
            }
            guard let decrypted, !decrypted.isEmpty else { return nil }
            return DecryptedCookie(host: cookie.host_key, name: cookie.name, value: decrypted)
        }
        guard !cookies.isEmpty else {
            throw SecureSessionSupportError.chromeSessionUnavailable(provider)
        }
        return cookies
    }

    static func cookieHeader(_ cookies: [DecryptedCookie], preferredNames: [String] = []) -> String {
        let rank = Dictionary(uniqueKeysWithValues: preferredNames.enumerated().map { ($1, $0) })
        return cookies.sorted {
            (rank[$0.name] ?? Int.max, $0.name, $0.host) <
                (rank[$1.name] ?? Int.max, $1.name, $1.host)
        }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    static func chromeUserAgent() -> String {
        let plist = Bundle(path: "/Applications/Google Chrome.app")?.infoDictionary
        let version = (plist?["CFBundleShortVersionString"] as? String) ?? "140.0.0.0"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(version) Safari/537.36"
    }

    static func request(
        url: URL,
        method: String = "GET",
        headers: [String: String],
        body: Data? = nil,
        allowedHost: String,
        provider: String
    ) async throws -> Data {
        guard url.scheme == "https", url.host == allowedHost else {
            throw SecureSessionSupportError.redirectBlocked(provider)
        }
        let delegate = ExactHostRedirectGuard(allowedHost: allowedHost)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 12
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw SecureSessionSupportError.invalidResponse(provider)
        }
        guard response.statusCode == 200 else {
            throw SecureSessionSupportError.requestFailed(provider, response.statusCode)
        }
        guard data.count <= 1_048_576 else {
            throw SecureSessionSupportError.invalidResponse(provider)
        }
        return data
    }

    private static let chromeSafeStoragePasswordCache = MemorySecretCache {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Chrome Safe Storage",
            kSecAttrAccount: "Chrome",
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let password = result as? Data,
              !password.isEmpty
        else { throw SecureSessionSupportError.keychainUnavailable }
        return password
    }

    private static func decrypt(cookie: Data, password: Data, host: String) -> String? {
        var output: UnsafeMutablePointer<UInt8>?
        var outputLength = 0
        let status = cookie.withUnsafeBytes { cookieBytes in
            password.withUnsafeBytes { passwordBytes in
                decrypt_chrome_cookie(
                    cookieBytes.bindMemory(to: UInt8.self).baseAddress,
                    cookie.count,
                    passwordBytes.bindMemory(to: UInt8.self).baseAddress,
                    password.count,
                    &output,
                    &outputLength)
            }
        }
        guard status == 0, let output else { return nil }
        defer {
            output.initialize(repeating: 0, count: outputLength)
            free_cookie_plaintext(output)
        }
        var plaintext = Data(bytes: output, count: outputLength)
        let hostHash = Data(SHA256.hash(data: Data(host.utf8)))
        if plaintext.count >= hostHash.count, plaintext.prefix(hostHash.count) == hostHash {
            plaintext.removeFirst(hostHash.count)
        }
        return String(data: plaintext, encoding: .utf8)
    }
}

actor MemorySecretCache {
    private var cachedValue: Data?
    private let loader: @Sendable () throws -> Data

    init(loader: @escaping @Sendable () throws -> Data) {
        self.loader = loader
    }

    func value() throws -> Data {
        if let cachedValue { return cachedValue }
        let value = try loader()
        cachedValue = value
        return value
    }
}

private final class ExactHostRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let allowedHost: String

    init(allowedHost: String) {
        self.allowedHost = allowedHost
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.scheme == "https", request.url?.host == allowedHost else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        self = data
    }
}
