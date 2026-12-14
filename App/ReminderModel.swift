import Observation
import SwiftUI
import UserNotifications

extension ReminderPreferences {
    var leadLabel: String { leadMinutes == Self.dayAheadMinutes ? "24 小时" : "\(leadMinutes) 分钟" }

    func plannedContests(_ contests: [Contest], now: Date) -> [Contest] {
        guard enabled else { return [] }
        let earliestStart = now.addingTimeInterval(TimeInterval(leadMinutes * 60))
        return Array(contests.filter { $0.start > earliestStart && platforms.contains($0.platform) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }.prefix(64))
    }
}

@MainActor
@Observable
final class ReminderModel {
    private static let reminderPrefix = "contest-reminder."
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let store = try? ScheduleStore()
    private let provider: any ContestProvider
    private var syncTask: Task<Void, Never>?
    private var syncPending = false
    private var permission: UNAuthorizationStatus = .notDetermined
    private(set) var preferences = ReminderPreferences()
    private(set) var feed: ContestSchedule?
    private let registrations = Dictionary(uniqueKeysWithValues: Platform.allCases.map {
        ($0, PlatformRegistration(platform: $0))
    })
    private(set) var isRefreshing = false
    private(set) var scheduleError = false
    private(set) var reminderStatus = "已关闭"
    var notificationDenied: Bool { permission == .denied }

    init(provider: any ContestProvider = OfficialSources()) {
        self.provider = provider
        if let data = defaults.data(forKey: "reminderPreferences"),
           let saved = try? JSONDecoder().decode(ReminderPreferences.self, from: data) {
            preferences = saved
        }
        if let data = defaults.data(forKey: "cachedSchedule"), let cached = ContestSchedule.decodeCache(data) {
            feed = cached
            persist(cached)
        } else {
            feed = store?.load()
        }
        for key in ["serverURL", "cachedScheduleURL"] { defaults.removeObject(forKey: key) }
    }

    private func persist(_ schedule: ContestSchedule) {
        if let store, (try? store.save(schedule)) != nil {
            defaults.removeObject(forKey: "cachedSchedule")
        } else if let data = try? JSONEncoder().encode(schedule) {
            defaults.set(data, forKey: "cachedSchedule")
        }
    }

    func foreground() async {
        if defaults.object(forKey: "activeSubscriptionURL") != nil {
            UIApplication.shared.unregisterForRemoteNotifications()
            defaults.removeObject(forKey: "activeSubscriptionURL")
        }
        await refresh()
    }

    func refresh(background: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        permission = await center.notificationSettings().authorizationStatus
        queueReminders()
        let now = Date.now
        let provider = self.provider
        var results = [Platform: [Contest]]()
        await withTaskGroup(of: (Platform, [Contest]?).self) { group in
            for platform in Platform.allCases {
                group.addTask {
                    let events = try? await provider.contests(for: platform, now: now)
                    return (platform, events)
                }
            }
            for await (platform, events) in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                results[platform] = events
            }
        }
        guard !Task.isCancelled else { return }
        // Publish once so the scroll position stays stable as platforms finish out of order.
        var updated = feed
        for platform in Platform.allCases where results[platform] != nil {
            updated = ContestSchedule.merging(updated, platform: platform, events: results[platform], now: now)
        }
        for platform in Platform.allCases where results[platform] == nil {
            updated = ContestSchedule.merging(updated, platform: platform, events: nil, now: now)
        }
        scheduleError = results.isEmpty
        if let updated {
            feed = updated
            persist(updated)
        }
        queueReminders()
        await syncTask?.value
        if !background && !Task.isCancelled {
            await withTaskGroup(of: Void.self) { group in
                for platform in Platform.allCases {
                    group.addTask { await self.refreshRegistration(for: platform) }
                }
            }
        }
    }

    func registration(for platform: Platform) -> PlatformRegistration {
        registrations[platform]!
    }

    func isRegistered(_ contest: Contest) -> Bool {
        registration(for: contest.platform).registeredContestIDs.contains(contest.id)
    }

    func refreshRegistration(for platform: Platform) async {
        await registration(for: platform).refresh(contests: feed?.contests ?? [])
    }

    func setEnabled(_ enabled: Bool) async {
        preferences.enabled = enabled
        savePreferences()
        if enabled {
            if permission == .notDetermined {
                do {
                    _ = try await center.requestAuthorization(options: [.alert, .sound])
                } catch {
                    reminderStatus = "无法请求通知权限"
                    return
                }
            }
            permission = await center.notificationSettings().authorizationStatus
        }
        queueReminders()
    }

    func setPlatform(_ platform: Platform, enabled: Bool) {
        if enabled {
            preferences.platforms.insert(platform)
        } else {
            preferences.platforms.remove(platform)
        }
        savePreferences()
        queueReminders()
    }

    func setLeadMinutes(_ minutes: Int) {
        preferences.leadMinutes = minutes
        savePreferences()
        queueReminders()
    }

    private func savePreferences() {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "reminderPreferences")
    }

    private func queueReminders() {
        syncPending = true
        guard syncTask == nil else { return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            while syncPending {
                syncPending = false
                await syncLocalReminders()
            }
            syncTask = nil
        }
    }

    private func syncLocalReminders() async {
        let pending = await center.pendingNotificationRequests()
        guard !syncPending else { return }
        let permissionGranted = [.authorized, .provisional, .ephemeral].contains(permission)
        let leadTime = TimeInterval(preferences.leadMinutes * 60)
        let contests = permissionGranted ? preferences.plannedContests(feed?.contests ?? [], now: .now) : []
        let identifiers = Set(contests.map { Self.reminderPrefix + $0.id })
        let current = pending.filter {
            $0.identifier.hasPrefix(Self.reminderPrefix) || $0.identifier.hasPrefix("contest-day-ahead.")
        }
        let obsolete = current.map(\.identifier).filter { !identifiers.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
        guard preferences.enabled else { reminderStatus = "已关闭"; return }
        guard permissionGranted else {
            reminderStatus = notificationDenied ? "系统通知已关闭" : "等待通知授权"
            return
        }
        guard !preferences.platforms.isEmpty else { reminderStatus = "未选择平台"; return }
        let lead = preferences.leadLabel
        guard feed != nil else { reminderStatus = "等待同步赛程"; return }
        guard !contests.isEmpty else { reminderStatus = "暂无可安排的赛前 \(lead)提醒"; return }

        let existing = Dictionary(uniqueKeysWithValues: current.map { ($0.identifier, $0) })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var failures = 0
        for contest in contests {
            guard !syncPending else { return }
            let identifier = Self.reminderPrefix + contest.id
            let fireDate = contest.start.addingTimeInterval(-leadTime)
            let date = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: fireDate)
            let content = UNMutableNotificationContent()
            content.title = "比赛将于 \(lead)后开始"
            content.body = "\(contest.platform.name) · \(contest.title)"
            content.sound = .default
            content.userInfo = ["contestID": contest.id, "contestURL": contest.url.absoluteString]

            if let previous = existing[identifier],
               (previous.trigger as? UNCalendarNotificationTrigger)?.dateComponents == date,
               previous.content.title == content.title,
               previous.content.body == content.body,
               previous.content.userInfo["contestURL"] as? String == contest.url.absoluteString {
                continue
            }

            do {
                let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            } catch {
                failures += 1
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
            }
        }
        let scheduled = contests.count - failures
        if failures == 0 {
            reminderStatus = "已安排 \(scheduled) 场赛前 \(lead)提醒"
        } else {
            reminderStatus = "已安排 \(scheduled) 场提醒，\(failures) 场安排失败"
        }
    }
}
