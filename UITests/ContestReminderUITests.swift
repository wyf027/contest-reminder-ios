import XCTest

final class ContestReminderUITests: XCTestCase {
    @MainActor
    func testLiveScheduleAndReminderSettings() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["赛程"].waitForExistence(timeout: 10))
        let month = app.staticTexts["calendarMonth"]
        XCTAssertTrue(month.waitForExistence(timeout: 20))
        let originalMonth = month.label
        let calendar = app.scrollViews["calendarMonths"]
        XCTAssertTrue(calendar.exists)
        calendar.swipeUp()
        XCTAssertNotEqual(month.label, originalMonth)
        app.buttons["calendarToday"].tap()
        XCTAssertEqual(month.label, originalMonth)
        calendar.swipeDown()
        XCTAssertNotEqual(month.label, originalMonth)
        app.buttons["calendarToday"].tap()
        XCTAssertEqual(month.label, originalMonth)
        app.buttons["calendarNext"].tap()
        XCTAssertNotEqual(month.label, originalMonth)
        app.buttons["calendarPrevious"].tap()
        XCTAssertEqual(month.label, originalMonth)
        app.buttons["calendarNext"].tap()
        app.buttons["calendarToday"].tap()
        XCTAssertEqual(month.label, originalMonth)

        let all = app.buttons["raceFilter.all"]
        let leetcode = app.buttons["raceFilter.leetcode"]
        let codeforces = app.buttons["raceFilter.codeforces"]

        let week = app.buttons["一周"]
        let oneMonth = app.buttons["一个月"]
        let twoMonths = app.buttons["两个月"]
        XCTAssertTrue(week.isSelected)
        oneMonth.tap()
        XCTAssertTrue(oneMonth.isSelected)
        twoMonths.tap()
        XCTAssertTrue(twoMonths.isSelected)
        week.tap()
        XCTAssertTrue(week.isSelected)

        let date = app.buttons["calendarDay.15"]
        let dateLabel = date.label
        date.tap()
        let close = app.buttons["closeDateSchedule"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["selectedContestDate"].label, dateLabel)
        close.tap()

        let calendarLeft = calendar.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.5))
        let calendarRight = calendar.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        calendarRight.press(forDuration: 0.05, thenDragTo: calendarLeft)
        XCTAssertTrue(leetcode.isSelected)
        XCTAssertTrue(week.exists)
        XCTAssertTrue(app.staticTexts["近期赛程"].exists)
        oneMonth.tap()
        XCTAssertTrue(oneMonth.isSelected)
        calendarLeft.press(forDuration: 0.05, thenDragTo: calendarRight)
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(oneMonth.isSelected)
        week.tap()
        XCTAssertEqual(month.label, originalMonth)

        let agendaScreenshot = XCTAttachment(screenshot: app.screenshot())
        agendaScreenshot.name = "Upcoming agenda"
        agendaScreenshot.lifetime = .keepAlways
        add(agendaScreenshot)

        let center = CGVector(dx: 0.5, dy: 0.5)
        let left = all.coordinate(withNormalizedOffset: center)
        let right = codeforces.coordinate(withNormalizedOffset: center)
        XCTAssertTrue(all.isSelected)
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(leetcode.isSelected)
        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(all.isSelected)

        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = left.screenPoint.y - origin.screenPoint.y
        let stripStart = origin.withOffset(CGVector(dx: app.frame.width * 0.39, dy: y))
        let stripEnd = origin.withOffset(CGVector(dx: app.frame.width * 0.84, dy: y))
        for platform in ["leetcode", "codeforces", "atcoder", "nowcoder", "luogu", "cses"] {
            stripEnd.press(forDuration: 0.05, thenDragTo: stripStart)
            XCTAssertTrue(app.buttons["raceFilter." + platform].isSelected, platform)
            XCTAssertTrue(app.staticTexts["近期赛程"].exists, platform)
        }
        XCTAssertFalse(app.buttons["raceFilter.acwing"].exists)
        stripEnd.press(forDuration: 0.05, thenDragTo: stripStart)
        XCTAssertTrue(app.buttons["raceFilter.cses"].isSelected)

        let platformScreenshot = XCTAttachment(screenshot: app.screenshot())
        platformScreenshot.name = "Platform colors"
        platformScreenshot.lifetime = .keepAlways
        add(platformScreenshot)

        stripStart.press(forDuration: 0.05, thenDragTo: stripEnd)
        XCTAssertTrue(app.buttons["raceFilter.nowcoder"].isHittable)
        app.buttons["raceFilter.nowcoder"].tap()
        let contestDays = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value ENDSWITH %@", "calendarDay.", "场比赛"
        ))
        let contestDay = contestDays.firstMatch
        if !contestDay.exists { app.buttons["calendarNext"].tap() }
        XCTAssertTrue(contestDay.waitForExistence(timeout: 5))
        let contestDayLabel = contestDay.label
        contestDay.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["selectedContestDate"].label, contestDayLabel)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "nowcoder:")
        ).firstMatch.exists)
        let calendarScreenshot = XCTAttachment(screenshot: app.screenshot())
        calendarScreenshot.name = "Contest calendar"
        calendarScreenshot.lifetime = .keepAlways
        add(calendarScreenshot)
        close.tap()

        app.buttons["reminderSettings"].tap()
        XCTAssertTrue(app.switches["pushEnabled"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["platform.leetcode"].exists)
        XCTAssertTrue(app.switches["platform.luogu"].exists)
        XCTAssertTrue(app.switches["platform.cses"].exists)
        XCTAssertFalse(app.switches["platform.acwing"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["leadTime"].firstMatch.exists)
        let enabled = app.switches["pushEnabled"]
        if enabled.value as? String == "0" {
            enabled.switches.firstMatch.tap()
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allowEnglish = springboard.buttons["Allow"]
        let allowChinese = springboard.buttons["允许"]
        if allowEnglish.waitForExistence(timeout: 3) {
            allowEnglish.tap()
        } else if allowChinese.exists {
            allowChinese.tap()
        }
        XCTAssertEqual(enabled.value as? String, "1")
        let status = app.staticTexts["reminderStatus"]
        let pushUnavailable = NSPredicate(format: "label == %@", "服务器尚未启用推送")
        let expectation = XCTNSPredicateExpectation(predicate: pushUnavailable, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, status.label)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Reminder settings"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
