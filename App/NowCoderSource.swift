import Foundation

extension OfficialSources {
    struct Settings: Decodable {
        let needCharge, needPassword: Bool?
    }

    struct Candidate {
        let event: Contest
        let settings: Settings?

        init(id: Int, title: String, start: Double, end: Double, settings: Settings? = nil) throws {
            guard id > 0 else { throw SourceError.invalidData }
            event = try .event(.nowcoder, key: String(id), title: title.decodedHTML,
                               start: floor(start / 1000), end: floor(end / 1000))
            self.settings = settings
        }
    }

    static func calendarEntries(_ data: Data) throws -> [Candidate] {
        struct Row: Decodable {
            let ojId: Int
            let contestName, link: String?
            let startTime, endTime: Double?
        }
        struct CalendarResponse: Decodable { let code: Int; let data: [Row] }
        let response = try JSONDecoder().decode(CalendarResponse.self, from: data)
        guard response.code == 0 else { throw SourceError.invalidData }
        return try response.data.filter { $0.ojId == 0 }.map { row in
            guard let link = row.link?.wholeMatch(of: #/https://ac\.nowcoder\.com/acm/contest/(\d+)/?(?:\?.*)?/#),
                  let id = Int(link.1), let title = row.contestName, let start = row.startTime, let end = row.endTime
            else { throw SourceError.invalidData }
            return try Candidate(id: id, title: title, start: start, end: end)
        }
    }

    static func cards(_ html: String) throws -> [Candidate] {
        struct Row: Decodable {
            let contestId: Int
            let contestName: String
            let contestStartTime, contestEndTime: Double
            let settingInfo: Settings?
        }
        let cards = html.matches(of: #/<div\b[^>]*class="[^"]*\bplatform-item\b[^"]*"[^>]*\bdata-json="([^"]+)"/#)
        guard !cards.isEmpty else { throw SourceError.invalidData }
        return try cards.map {
            let payload = String($0.1).decodedHTML.decodedHTML
            let row = try JSONDecoder().decode(Row.self, from: Data(payload.utf8))
            return try Candidate(id: row.contestId, title: row.contestName, start: row.contestStartTime,
                                 end: row.contestEndTime, settings: row.settingInfo)
        }
    }

    static func details(_ candidate: Candidate, html: String) throws -> [Contest] {
        struct Detail: Decodable {
            let contestId: Int
            let description: String?
            let settingInfo: Settings?
        }
        guard let payload = html.firstMatch(of: #/window\.pageInfo\s*=\s*(\{[^\r\n]+?\});/#)?.1
        else { throw SourceError.invalidData }
        let detail = try JSONDecoder().decode(Detail.self, from: Data(payload.utf8))
        let event = candidate.event
        guard event.id == "nowcoder:\(detail.contestId)" else { throw SourceError.invalidData }
        let text = (detail.description ?? "").replacing(#/<[^>]*>/#, with: " ").decodedHTML.replacing(#/\s+/#, with: " ")
        let open = text.contains(#/(?:所有|广大)(?:算法|编程)(?:竞赛)?爱好者|不限(?:学校|学籍|身份)|任何人.{0,8}(?:报名|参赛)/#)
        let restricted = text.contains(#/(?:本场(?:比赛|竞赛)?[，,:：\s]*|(?:参赛对象|报名对象)[：:\s]*)(?:仅限|只限|仅面向|只面向)\s*(?:本校|在校|受邀|获邀|邀请|指定)/#)
        let password = detail.settingInfo?.needPassword ?? candidate.settings?.needPassword ?? false
        let invitation = event.title.contains(#/[（(](?:校内赛|邀请赛)[）)]/#)
        guard !restricted, open || (!password && !invitation) else { return [] }
        let registration = Contest.Registration(
            feeRequired: detail.settingInfo?.needCharge ?? candidate.settings?.needCharge,
            eligibility: open && !password ? "open" : "check"
        )
        let anchor = Contest(id: event.id, platform: .nowcoder, title: event.title, startsAt: event.startsAt,
                             endsAt: event.endsAt, url: event.url, registration: registration)
        return rounds(anchor, description: text)
    }

    static func rounds(_ event: Contest, description: String) -> [Contest] {
        guard let name = event.title.wholeMatch(of: #/(\d{4})牛客寒假算法基础集训营\s*(\d+)/#),
              let year = Int(name.1) else { return [event] }
        func round(_ number: String, _ title: String, _ start: Double, _ end: Double) -> Contest {
            Contest(id: "nowcoder:winter:\(year):\(number)", platform: .nowcoder, title: title,
                    startsAt: start, endsAt: end, url: event.url, registration: event.registration)
        }
        if name.2 != "1" { return [round(String(name.2), event.title, event.startsAt, event.endsAt)] }
        guard let days = description.firstMatch(of: #/比赛日期\s*[:：]\s*((?:\d{1,2}月\d{1,2}日\s*[、，,]?\s*)+)/#)?.1,
              let times = description.firstMatch(of: #/比赛时间\s*[:：]\s*(\d{1,2}:\d{2})\s*[-–—至]\s*(\d{1,2}:\d{2})/#)
        else { return [event] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-M-d H:mm"
        var result = [event]
        for (index, day) in days.matches(of: #/(\d{1,2})月(\d{1,2})日/#).enumerated() {
            let date = "\(year)-\(day.1)-\(day.2) "
            guard let start = formatter.date(from: date + times.1)?.timeIntervalSince1970,
                  let end = formatter.date(from: date + times.2)?.timeIntervalSince1970, end > start
            else { return [event] }
            if index == 0 {
                guard start == event.startsAt, end == event.endsAt else { return [event] }
            } else {
                result.append(round(String(index + 1), "\(year)牛客寒假算法基础集训营\(index + 1)", start, end))
            }
        }
        return result
    }

    func nowCoder(now: Date) async throws -> [Contest] {
        let origin = "https://ac.nowcoder.com/acm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let months = (0..<4).compactMap { calendar.date(byAdding: .month, value: $0, to: now) }
        let candidates = try await withThrowingTaskGroup(of: [Candidate].self) { group in
            for date in months {
                let month = "\(calendar.component(.year, from: date))-\(calendar.component(.month, from: date))"
                group.addTask { try await Self.calendarEntries(fetch(origin + "/calendar/contest?month=" + month)) }
            }
            for suffix in ["", "?topCategoryFilter=14"] {
                group.addTask {
                    let data = try await fetch(origin + "/contest/vip-index" + suffix)
                    return try Self.cards(String(decoding: data, as: UTF8.self))
                }
            }
            var items = [String: Candidate]()
            for try await snapshot in group {
                for item in snapshot where items[item.event.id] == nil || item.settings != nil {
                    items[item.event.id] = item
                }
            }
            return items
        }
        let nowSeconds = now.timeIntervalSince1970
        let titles = Set(candidates.values.map { $0.event.title.replacing(#/\s+/#, with: "") })
        return try await withThrowingTaskGroup(of: [Contest].self) { group in
            for item in candidates.values {
                let event = item.event
                let camp = event.title.contains("牛客寒假算法基础集训营")
                guard event.startsAt > nowSeconds || (camp && event.startsAt > nowSeconds - 90 * 86400) else { continue }
                group.addTask {
                    let data = try await fetch(event.url.absoluteString)
                    return try Self.details(item, html: String(decoding: data, as: UTF8.self))
                }
            }
            var result = [Contest]()
            for try await events in group {
                for (index, event) in events.enumerated() where event.startsAt > nowSeconds {
                    if index > 0 && titles.contains(event.title.replacing(#/\s+/#, with: "")) { continue }
                    result.append(event)
                }
            }
            return result
        }
    }
}
