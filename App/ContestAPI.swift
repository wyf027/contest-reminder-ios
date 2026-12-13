import Foundation
import Security

enum Platform: String, CaseIterable, Codable, Identifiable {
    case leetcode, codeforces, atcoder, nowcoder, luogu, cses

    var id: String { rawValue }

    var name: String {
        switch self {
        case .leetcode: "力扣"
        case .codeforces: "Codeforces"
        case .atcoder: "AtCoder"
        case .nowcoder: "牛客"
        case .luogu: "洛谷"
        case .cses: "CSES"
        }
    }

    var symbol: String {
        switch self {
        case .leetcode: "chevron.left.forwardslash.chevron.right"
        case .codeforces: "chart.bar.fill"
        case .atcoder: "a.circle.fill"
        case .nowcoder: "terminal.fill"
        case .luogu: "diamond.fill"
        case .cses: "c.circle.fill"
        }
    }

    func matches(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else { return false }
        let host: String
        let path: String
        switch self {
        case .leetcode: (host, path) = ("leetcode.cn", "/contest/")
        case .codeforces: (host, path) = ("codeforces.com", "/contest/")
        case .atcoder: (host, path) = ("atcoder.jp", "/contests/")
        case .nowcoder: (host, path) = ("ac.nowcoder.com", "/acm/contest/")
        case .cses:
            return url.host == "cses.fi" && url.path.range(of: #"^/[0-9]+/list/?$"#, options: .regularExpression) != nil
        case .luogu: (host, path) = ("www.luogu.com.cn", "/contest/")
        }
        return url.host == host && url.path.hasPrefix(path)
    }
}

struct Contest: Codable, Identifiable {
    struct Registration: Codable {
        let feeRequired: Bool?
        let eligibility: String
    }

    let id: String
    let platform: Platform
    let title: String
    let startsAt: TimeInterval
    let endsAt: TimeInterval
    let url: URL
    let registration: Registration?

    var start: Date { Date(timeIntervalSince1970: startsAt) }
    var end: Date { Date(timeIntervalSince1970: endsAt) }

    var scheduleLabel: String {
        var labels = [platform.name]
        if registration?.feeRequired == true { labels.append("付费") }
        if registration?.eligibility == "check" { labels.append("资格见官网") }
        return labels.joined(separator: " · ")
    }
}

struct SourceState: Codable {
    let platform: Platform
    let lastSuccess: TimeInterval?
    let status: String
}

struct ContestSchedule: Codable {
    let contests: [Contest]
    let sources: [SourceState]
    let pushAvailable: Bool

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        contests = try values.decode([SupportedPlatformEntry<Contest>].self, forKey: .contests).compactMap(\.value)
        sources = try values.decode([SupportedPlatformEntry<SourceState>].self, forKey: .sources).compactMap(\.value)
        pushAvailable = try values.decode(Bool.self, forKey: .pushAvailable)
    }
}

private struct SupportedPlatformEntry<Value: Decodable>: Decodable {
    private enum CodingKeys: String, CodingKey { case platform }
    let value: Value?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let platform = try fields.decode(String.self, forKey: .platform)
        if Platform(rawValue: platform) != nil {
            value = try Value(from: decoder)
        } else {
            value = nil
        }
    }
}

struct ReminderPreferences: Codable {
    var enabled = false
    var platforms = Set(Platform.allCases)
    var leadMinutes = 15

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        let savedPlatforms = try values.decode([String].self, forKey: .platforms)
        platforms = Set(savedPlatforms.compactMap(Platform.init(rawValue:)))
        leadMinutes = try values.decode(Int.self, forKey: .leadMinutes)
    }
}

enum APIError: LocalizedError {
    case invalidURL
    case invalidResponse
    case pushUnavailable
    case registrationConflict
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "请输入有效的 HTTPS 服务器地址。"
        case .invalidResponse: "连接服务器失败，请稍后重试。"
        case .pushUnavailable: "服务器尚未启用推送。"
        case .registrationConflict: "当前设备的推送注册发生冲突。"
        case .keychain: "无法保存此设备的订阅凭据。"
        }
    }
}

struct ContestAPI {
    let baseURL: URL

    static var defaultURL: URL? {
        #if DEBUG && targetEnvironment(simulator)
        if let local = serverURL(ProcessInfo.processInfo.environment["CONTEST_SERVER_URL"] ?? "") {
            return local
        }
        #endif
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ContestServerURL") as? String,
           let url = serverURL(configured) {
            return url
        }
        #if DEBUG && targetEnvironment(simulator)
        return URL(string: "http://127.0.0.1:18787")
        #else
        return nil
        #endif
    }

    static func serverURL(_ input: String) -> URL? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: input), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        if url.scheme == "https" { return url }
        #if DEBUG && targetEnvironment(simulator)
        if url.scheme == "http", ["127.0.0.1", "localhost"].contains(host) { return url }
        #endif
        return nil
    }

    func schedule() async throws -> ContestSchedule {
        let request = URLRequest(url: baseURL.appending(path: "v2/contests"), timeoutInterval: 12)
        var (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            let legacy = URLRequest(url: baseURL.appending(path: "v1/contests"), timeoutInterval: 12)
            (data, response) = try await URLSession.shared.data(for: legacy)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.invalidResponse }
        let schedule = try JSONDecoder().decode(ContestSchedule.self, from: data)
        guard schedule.contests.allSatisfy({ $0.platform.matches($0.url) }) else {
            throw APIError.invalidResponse
        }
        return schedule
    }

    func updateSubscription(token: String?, platforms: Set<Platform>, leadMinutes: Int) async throws {
        struct Subscription: Encodable {
            let token: String?
            let platforms: [String]
            let leadMinutes: Int
        }
        var request = URLRequest(url: baseURL.appending(path: "v1/subscription"), timeoutInterval: 12)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + (try InstallationKey.load()), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Subscription(
            token: token, platforms: platforms.map(\.rawValue).sorted(), leadMinutes: leadMinutes
        ))
        let (_, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 204: return
        case 409: throw APIError.registrationConflict
        case 503: throw APIError.pushUnavailable
        default: throw APIError.invalidResponse
        }
    }
}

private enum InstallationKey {
    static func load() throws -> String {
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ContestReminder",
            kSecAttrAccount as String: "device-installation",
        ]
        let read = keyQuery.merging([kSecReturnData as String: true]) { current, _ in current }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) {
            return value
        }
        guard status == errSecItemNotFound else { throw APIError.keychain(status) }

        var bytes = Data(count: 32)
        let randomStatus = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard randomStatus == errSecSuccess else { throw APIError.keychain(randomStatus) }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        let write = keyQuery.merging([
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(key.utf8),
        ]) { current, _ in current }
        let writeStatus = SecItemAdd(write as CFDictionary, nil)
        guard writeStatus == errSecSuccess else { throw APIError.keychain(writeStatus) }
        return key
    }
}
