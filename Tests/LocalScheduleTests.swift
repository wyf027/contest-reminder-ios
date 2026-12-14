import XCTest
@testable import ContestReminder

final class LocalScheduleTests: XCTestCase {
    func testLeetCodeAndCodeforces() throws {
        let data = Data(#"{"data":{"contestUpcomingContests":[{"title":"周赛","titleSlug":"weekly-1","startTime":2000,"duration":90}]}}"#.utf8)
        let event = try XCTUnwrap(OfficialSources.leetCode(data).first)
        XCTAssertEqual(event.endsAt, 2090)
        XCTAssertEqual(event.url.absoluteString, "https://leetcode.cn/contest/weekly-1/")
        XCTAssertThrowsError(try OfficialSources.leetCode(Data(#"{"errors":[{}],"data":{"contestUpcomingContests":[]}}"#.utf8)))
        let cf = Data(#"{"status":"OK","result":[{"phase":"BEFORE","id":1,"name":"Round","startTimeSeconds":3000,"durationSeconds":60},{"phase":"FINISHED","id":2,"name":"Past"}]}"#.utf8)
        XCTAssertEqual(try OfficialSources.codeforces(cf).map(\.id), ["codeforces:1"])
    }

    func testCSESIndexTimesLinksAndReminders() throws {
        let row = #"<h2>Open &amp; Mirror</h2><p><a href="/676/list/">Go to contest</a></p>"#
        let entries = try OfficialSources.csesIndex(row + row)
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        let event = try OfficialSources.csesEvent(entry, html: "var contest_start = 1792965600; var contest_end = 1794175200;")
        XCTAssertEqual(event.id, "cses:676")
        XCTAssertEqual(event.title, "Open & Mirror")
        XCTAssertEqual(event.url.absoluteString, "https://cses.fi/676/list/")
        XCTAssertEqual(event.startsAt, 1792965600)
        XCTAssertEqual(event.endsAt, 1794175200)
        XCTAssertThrowsError(try OfficialSources.csesIndex(row.replacingOccurrences(of: "/676/", with: "https://example.org/676/")))
        XCTAssertThrowsError(try OfficialSources.csesEvent(entry, html: "Unavailable"))
        var preferences = ReminderPreferences()
        preferences.enabled = true
        let now = event.start.addingTimeInterval(-3600)
        XCTAssertEqual(preferences.plannedContests([event], now: now).first?.id, event.id)
        preferences.platforms.remove(.cses)
        XCTAssertTrue(preferences.plannedContests([event], now: now).isEmpty)
        let archived = ContestSchedule.merging(nil, platform: .cses, events: [event], now: event.end)
        XCTAssertEqual(archived?.contests.count, 0)
    }

    func testAtCoderTimeAndEntities() throws {
        let html = """
        <div id="contest-table-upcoming"><table><tr><td><time>2026-11-28 21:00:00+0900</time></td>
        <td><a href="/contests/abc486">ABC &amp; Friends</a></td><td>01:40</td></tr></table></div>
        """
        let contest = try XCTUnwrap(OfficialSources.atCoder(html).first)
        XCTAssertEqual(contest.title, "ABC & Friends")
        XCTAssertEqual(contest.startsAt, 1795867200)
        XCTAssertEqual(contest.endsAt, 1795873200)
        XCTAssertThrowsError(try OfficialSources.atCoder("unavailable"))
    }

    func testLuoguVisibilityAndPagination() throws {
        let data = Data(#"{"status":200,"data":{"contests":{"count":5,"perPage":2,"result":[{"id":1,"name":"Public","visibility":4,"startTime":100,"endTime":110},{"id":2,"name":"Invite","visibility":3,"startTime":200,"endTime":210}]}}}"#.utf8)
        let page = try OfficialSources.luogu(data, page: 1, now: 50)
        XCTAssertEqual(page.events.map(\.id), ["luogu:1"])
        XCTAssertTrue(page.more)
        XCTAssertFalse(try OfficialSources.luogu(data, page: 1, now: 150).more)
    }

    func testNowCoderEligibilityAndWinterRounds() throws {
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-27T14:00:00+08:00")).timeIntervalSince1970
        let row = #"{"contestId":7,"contestName":"2027牛客寒假算法基础集训营1","contestStartTime":\#(Int(start) * 1000),"contestEndTime":\#(Int(start + 14400) * 1000),"settingInfo":{"needCharge":true}}"#
        let card = row.replacingOccurrences(of: "\"", with: "&amp;quot;")
        let item = try XCTUnwrap(OfficialSources.cards("<div class=\"platform-item\" data-json=\"\(card)\"></div>").first)
        let detail = #"window.pageInfo = {"contestId":7,"description":"比赛日期：1月27日、1月29日 比赛时间：14:00-18:00"};"#
        let events = try OfficialSources.details(item, html: detail)
        XCTAssertEqual(events.map(\.id), ["nowcoder:7", "nowcoder:winter:2027:2"])
        XCTAssertEqual(events.last?.registration?.feeRequired, true)
        let restricted = #"window.pageInfo = {"contestId":7,"description":"本场比赛仅限本校学生报名。"};"#
        XCTAssertTrue(try OfficialSources.details(item, html: restricted).isEmpty)
        let calendar = Data(#"{"code":0,"data":[{"ojId":0,"link":"https://ac.nowcoder.com/acm/contest/7?from=calendar","contestName":"周赛","startTime":2000000,"endTime":3000000}]}"#.utf8)
        XCTAssertEqual(try OfficialSources.calendarEntries(calendar).first?.event.id, item.event.id)
    }

    @MainActor
    func testOfflineCacheAndCancellation() throws {
        let store = try ScheduleStore(inMemory: true)
        let now = Date(timeIntervalSince1970: 1)
        let a = try Contest.event(.leetcode, key: "a", title: "A", start: 900, end: 950)
        let b = try Contest.event(.atcoder, key: "b", title: "B", start: 800, end: 950)
        let first = ContestSchedule.merging(nil, platform: .leetcode, events: [a, a], now: now)
        let combined = try XCTUnwrap(ContestSchedule.merging(first, platform: .atcoder, events: [b], now: now))
        try store.save(combined)
        let offline = try XCTUnwrap(ContestSchedule.merging(store.load(), platform: .leetcode, events: nil, now: now))
        XCTAssertEqual(offline.contests.map(\.id), [b.id, a.id])
        XCTAssertEqual(offline.sources.first { $0.platform == .leetcode }?.status, "error")
        let canceled = ContestSchedule.merging(offline, platform: .atcoder, events: [], now: now)
        XCTAssertEqual(canceled?.contests.map(\.id), [a.id])
        XCTAssertNil(ContestSchedule.merging(nil, platform: .leetcode, events: nil, now: now))
    }

    func testLocalLeadsSelectionAndLimit() throws {
        var settings = ReminderPreferences()
        settings.enabled = true
        settings.platforms = [.leetcode]
        let now = Date(timeIntervalSince1970: 100)
        for minutes in [5, 15, 30, 60, 1440] {
            settings.leadMinutes = minutes
            let cutoff = 100 + Double(minutes * 60)
            let events = try (0...70).map { index in
                try Contest.event(.leetcode, key: String(index), title: "A", start: cutoff + Double(index), end: cutoff + 100)
            }
            let other = try Contest.event(.luogu, key: "7", title: "Other", start: cutoff + 1, end: cutoff + 100)
            let planned = settings.plannedContests([other] + events.reversed(), now: now)
            XCTAssertEqual(planned.count, 64)
            XCTAssertEqual(planned.first?.id, "leetcode:1")
            XCTAssertEqual(planned.last?.id, "leetcode:64")
            settings.enabled = false
            XCTAssertTrue(settings.plannedContests(events, now: now).isEmpty)
            settings.enabled = true
        }
    }
}
