import Foundation

protocol ContestProvider: Sendable {
    func contests(for platform: Platform, now: Date) async throws -> [Contest]
}

enum SourceError: Error { case invalidData, http(Int) }

extension Contest {
    static func event(_ platform: Platform, key: String, title: String, start: Double, end: Double,
                      registration: Registration? = nil) throws -> Contest {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin: String
        switch platform {
        case .leetcode: origin = "https://leetcode.cn/contest/"
        case .codeforces: origin = "https://codeforces.com/contest/"
        case .atcoder: origin = "https://atcoder.jp/contests/"
        case .nowcoder: origin = "https://ac.nowcoder.com/acm/contest/"
        case .cses: origin = "https://cses.fi/"
        case .luogu: origin = "https://www.luogu.com.cn/contest/"
        }
        let suffix = platform == .cses ? "/list/" : (platform == .leetcode ? "/" : "")
        guard !name.isEmpty, start > 0, end > start, end < 253402300800,
              key.wholeMatch(of: #/[a-zA-Z0-9_-]+/#) != nil,
              let url = URL(string: origin + key + suffix),
              platform.matches(url) else { throw SourceError.invalidData }
        return Contest(id: platform.rawValue + ":" + key, platform: platform, title: name,
                       startsAt: start, endsAt: end, url: url, registration: registration)
    }
}

struct OfficialSources: ContestProvider {
    // Public schedules never need the account cookies used for registration checks.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config)
    }()

    func fetch(_ address: String, headers: [String: String] = [:], body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard let url = URL(string: address), url.scheme == "https" else { throw SourceError.invalidData }
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = headers
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SourceError.invalidData }
        guard http.statusCode == 200 else { throw SourceError.http(http.statusCode) }
        return data
    }

    func contests(for platform: Platform, now: Date) async throws -> [Contest] {
        switch platform {
        case .leetcode:
            let body = try JSONEncoder().encode([
                "query": "query { contestUpcomingContests { title titleSlug startTime duration } }"
            ])
            return try await Self.leetCode(fetch("https://leetcode.cn/graphql/", headers: [
                "Content-Type": "application/json", "Referer": "https://leetcode.cn/contest/"
            ], body: body))
        case .codeforces:
            return try await Self.codeforces(fetch("https://codeforces.com/api/contest.list?gym=false"))
        case .atcoder:
            let data = try await fetch("https://atcoder.jp/contests/?lang=en")
            return try Self.atCoder(String(decoding: data, as: UTF8.self))
        case .luogu:
            var events = [Contest]()
            var page = 1
            while true {
                let data = try await fetch("https://www.luogu.com.cn/contest/list?page=\(page)",
                                           headers: ["x-lentille-request": "content-only"])
                let result = try Self.luogu(data, page: page, now: now.timeIntervalSince1970)
                events += result.events
                guard result.more else { return events }
                page += 1
            }
        case .nowcoder:
            return try await nowCoder(now: now)
        case .cses:
            let index = try await fetch("https://cses.fi/contests/")
            let entries = try Self.csesIndex(String(decoding: index, as: UTF8.self))
            var upcoming = [Contest]()
            var past = 0
            // The official index is newest first. Avoid fetching the entire archive.
            for entry in entries {
                let data = try await fetch("https://cses.fi/\(entry.id)/list/")
                let event = try Self.csesEvent(entry, html: String(decoding: data, as: UTF8.self))
                if event.start > now {
                    upcoming.append(event)
                    past = 0
                } else {
                    past += 1
                    if past == 2 { break }
                }
            }
            return upcoming
        }
    }

    struct CSESEntry {
        let id: String
        let title: String
    }

    static func csesIndex(_ html: String) throws -> [CSESEntry] {
        var seen = Set<String>()
        var entries = [CSESEntry]()
        let sections = html.split(separator: #/<h2\b[^>]*>/#.ignoresCase()).dropFirst()
        for section in sections {
            guard let heading = section.firstMatch(of: #/^([\s\S]*?)</h2>/#.ignoresCase()),
                  let link = section.firstMatch(of: #/href=["']/(\d+)/list/?["']/#.ignoresCase())
            else { continue }
            let id = String(link.1)
            if seen.insert(id).inserted {
                let title = String(heading.1).replacing(#/<[^>]+>/#, with: "").decodedHTML
                entries.append(CSESEntry(id: id, title: title))
            }
        }
        guard !entries.isEmpty else { throw SourceError.invalidData }
        return entries
    }

    static func csesEvent(_ entry: CSESEntry, html: String) throws -> Contest {
        guard let from = html.firstMatch(of: #/\bvar\s+contest_start\s*=\s*(\d+)\s*;/#),
              let to = html.firstMatch(of: #/\bvar\s+contest_end\s*=\s*(\d+)\s*;/#),
              let start = Double(from.1), let end = Double(to.1)
        else { throw SourceError.invalidData }
        return try .event(.cses, key: entry.id, title: entry.title, start: start, end: end,
                          registration: .init(feeRequired: nil, eligibility: "check"))
    }

    static func leetCode(_ data: Data) throws -> [Contest] {
        struct Row: Decodable { let title, titleSlug: String; let startTime, duration: Double }
        struct Payload: Decodable { let contestUpcomingContests: [Row] }
        struct Failure: Decodable {}
        struct Response: Decodable { let data: Payload; let errors: [Failure]? }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.errors?.isEmpty != false else { throw SourceError.invalidData }
        return try response.data.contestUpcomingContests.map {
            try .event(.leetcode, key: $0.titleSlug, title: $0.title, start: $0.startTime, end: $0.startTime + $0.duration)
        }
    }

    static func codeforces(_ data: Data) throws -> [Contest] {
        struct Row: Decodable {
            let phase: String
            let id: Int
            let name: String
            let startTimeSeconds, durationSeconds: Double?
        }
        struct Response: Decodable { let status: String; let result: [Row] }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.status == "OK" else { throw SourceError.invalidData }
        return try response.result.filter { $0.phase == "BEFORE" }.map {
            guard let start = $0.startTimeSeconds, let duration = $0.durationSeconds else { throw SourceError.invalidData }
            return try .event(.codeforces, key: String($0.id), title: $0.name, start: start, end: start + duration)
        }
    }

    static func luogu(_ data: Data, page: Int, now: Double) throws -> (events: [Contest], more: Bool) {
        struct Row: Decodable {
            let id, visibility: Int
            let name: String
            let startTime, endTime: Double
        }
        struct Listing: Decodable { let count, perPage: Int; let result: [Row] }
        struct Payload: Decodable { let contests: Listing }
        struct Response: Decodable { let status: Int; let data: Payload }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let list = response.data.contests
        guard response.status == 200, list.perPage > 0, list.count >= 0 else { throw SourceError.invalidData }
        let events = try list.result.filter { $0.startTime > now && [1, 2, 4].contains($0.visibility) }.map {
            try Contest.event(.luogu, key: String($0.id), title: $0.name, start: $0.startTime, end: $0.endTime)
        }
        let more = !list.result.isEmpty && list.result.allSatisfy { $0.startTime > now }
            && page <= (list.count - 1) / list.perPage
        return (events, more)
    }

    static func atCoder(_ html: String) throws -> [Contest] {
        guard let table = html.firstMatch(of: #/id="contest-table-upcoming"[^>]*>([\s\S]*?)</table>/#)?.1
        else { throw SourceError.invalidData }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        var contests = [Contest]()
        for row in table.matches(of: #/<tr\b[^>]*>([\s\S]*?)</tr>/#) where row.1.contains("<td") {
            let cells = row.1.matches(of: #/<td\b[^>]*>([\s\S]*?)</td>/#).map { $0.1 }
            guard cells.count >= 3,
                  let stamp = cells[0].firstMatch(of: #/<time\b[^>]*>([\d-]+ [\d:]+[+-]\d{4})</time>/#)?.1,
                  let date = formatter.date(from: String(stamp)),
                  let link = cells[1].firstMatch(of: #/<a\b[^>]*href=["']/contests/([\w-]+)["'][^>]*>([\s\S]*?)</a>/#),
                  let duration = cells[2].wholeMatch(of: #/\s*(\d+):(\d{2})\s*/#),
                  let hours = Double(duration.1), let minutes = Double(duration.2), minutes < 60
            else { throw SourceError.invalidData }
            let start = date.timeIntervalSince1970
            let title = String(link.2).replacing(#/<[^>]*>/#, with: "").decodedHTML
            contests.append(try .event(.atcoder, key: String(link.1), title: title, start: start,
                                       end: start + hours * 3600 + minutes * 60))
        }
        return contests
    }
}

extension String {
    var decodedHTML: String {
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " "]
        return replacing(#/&(#x[0-9a-fA-F]+|#\d+|amp|quot|apos|lt|gt|nbsp);/#) { match in
            let entity = match.1
            if let symbol = named[String(entity)] { return symbol }
            let hex = entity.hasPrefix("#x")
            guard let value = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                  let scalar = UnicodeScalar(value) else { return String(match.0) }
            return String(scalar)
        }
    }
}
