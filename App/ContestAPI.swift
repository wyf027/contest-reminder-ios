import Foundation

enum Platform: String, CaseIterable, Codable, Identifiable, Sendable {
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

struct Contest: Codable, Identifiable, Sendable {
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
    init(contests: [Contest], sources: [SourceState]) {
        self.contests = contests
        self.sources = sources
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        contests = try values.decode([SupportedPlatformEntry<Contest>].self, forKey: .contests).compactMap(\.value)
        sources = try values.decode([SupportedPlatformEntry<SourceState>].self, forKey: .sources).compactMap(\.value)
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
    static let dayAheadMinutes = 24 * 60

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
