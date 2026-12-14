import XCTest

final class ContestReminderUITests: XCTestCase {
    // Each gesture starts at the same scroll position, independent of how far
    // the outer agenda moved when the preceding gesture ended.
    @MainActor
    func testMonthSwipes() {
        let app = XCUIApplication()
        for upwards in [true, false] {
            app.launch()
            let month = app.staticTexts["calendarMonth"]
            XCTAssertTrue(month.waitForExistence(timeout: 45))
            let originalMonth = month.label
            let calendar = app.scrollViews["calendarMonths"]
            if upwards { calendar.swipeUp() } else { calendar.swipeDown() }
            XCTAssertNotEqual(month.label, originalMonth)
            app.terminate()
        }
    }

    @MainActor
    func testLiveSchedule() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["赛程"].waitForExistence(timeout: 10))
        let month = app.staticTexts["calendarMonth"]
        XCTAssertTrue(month.waitForExistence(timeout: 45))
        let originalMonth = month.label
        let calendar = app.scrollViews["calendarMonths"]
        XCTAssertTrue(calendar.exists)
        func nextMonth() {
            app.buttons["calendarNext"].tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", originalMonth), object: month)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
        }
        nextMonth()
        app.buttons["calendarPrevious"].tap()
        XCTAssertTrue(month.wait(for: \.label, toEqual: originalMonth, timeout: 4))
        nextMonth()
        app.buttons["calendarToday"].tap()
        XCTAssertTrue(month.wait(for: \.label, toEqual: originalMonth, timeout: 4))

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
        XCTAssertTrue(app.descendants(matching: .any)["csesOfficialSchedule"].firstMatch.exists)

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
    }

    @MainActor
    func testLocalReminderSettings() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["calendarMonth"].waitForExistence(timeout: 45))
        app.buttons["reminderSettings"].tap()
        XCTAssertTrue(app.switches["remindersEnabled"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["platform.leetcode"].exists)
        XCTAssertTrue(app.switches["platform.luogu"].exists)
        XCTAssertTrue(app.switches["platform.cses"].exists)
        XCTAssertFalse(app.switches["platform.acwing"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["leadTime"].firstMatch.exists)
        let enabled = app.switches["remindersEnabled"]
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
        XCTAssertFalse(app.staticTexts["服务器地址"].exists)
        let scheduled = NSPredicate(format: "label BEGINSWITH %@", "已安排")
        let expectation = XCTNSPredicateExpectation(predicate: scheduled, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, status.label)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Reminder settings"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
