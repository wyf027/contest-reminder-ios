import Observation
import SwiftUI
import UserNotifications

@MainActor
@Observable
final class ReminderModel {
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var syncTask: Task<Void, Never>?
    private var syncPending = false
    private var changingEndpoint = false
    private var token: String?
    private var permission: UNAuthorizationStatus = .notDetermined
    private var registrationFailed = false

    private(set) var preferences: ReminderPreferences
    private(set) var endpoint: URL? {
        didSet { defaults.set(endpoint?.absoluteString, forKey: "serverURL") }
    }

    private(set) var feed: ContestSchedule?
    private let registrations = Dictionary(uniqueKeysWithValues: Platform.allCases.map {
        ($0, PlatformRegistration(platform: $0))
    })
    private(set) var isRefreshing = false
    private(set) var scheduleError = false
    private(set) var reminderStatus = "已关闭"

    var notificationDenied: Bool { permission == .denied }

    init() {
        if let data = defaults.data(forKey: "reminderPreferences"),
           let saved = try? JSONDecoder().decode(ReminderPreferences.self, from: data) {
            preferences = saved
        } else {
            preferences = ReminderPreferences()
        }

        endpoint = ContestAPI.serverURL(defaults.string(forKey: "serverURL") ?? "") ?? ContestAPI.defaultURL
        if let address = endpoint, address.absoluteString == defaults.string(forKey: "cachedScheduleURL"),
           let cached = defaults.data(forKey: "cachedSchedule") {
            feed = try? JSONDecoder().decode(ContestSchedule.self, from: cached)
        }
    }

    func foreground() async {
        async let schedule: Void = refresh()
        permission = await center.notificationSettings().authorizationStatus
        registerIfNeeded()
        queueSubscription()
        await schedule
    }

    func refresh() async {
        guard !isRefreshing else { return }
        if let endpoint { await refreshSchedule(from: endpoint) }
        await refreshRegistrations()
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

    private func refreshRegistrations() async {
        await withTaskGroup(of: Void.self) { group in
            for platform in Platform.allCases {
                group.addTask { await self.refreshRegistration(for: platform) }
            }
        }
    }

    private func refreshSchedule(from endpoint: URL) async {
        isRefreshing = true
        scheduleError = false
        defer { isRefreshing = false }
        do {
            let schedule = try await ContestAPI(baseURL: endpoint).schedule()
            guard endpoint == self.endpoint else { return }
            cache(schedule, for: endpoint)
            queueSubscription()
        } catch {
            guard endpoint == self.endpoint else { return }
            scheduleError = true
        }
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
            registerIfNeeded()
        }
        queueSubscription()
    }

    func setPlatform(_ platform: Platform, enabled: Bool) {
        if enabled {
            preferences.platforms.insert(platform)
        } else {
            preferences.platforms.remove(platform)
        }
        savePreferences()
        registerIfNeeded()
        queueSubscription()
    }

    func setLeadMinutes(_ minutes: Int) {
        preferences.leadMinutes = minutes
        savePreferences()
        queueSubscription()
    }

    func didRegister(token: String) {
        self.token = token
        registrationFailed = false
        queueSubscription()
    }

    func didFailRegistration() {
        token = nil
        registrationFailed = true
        queueSubscription()
    }

    func setEndpoint(_ input: String) async throws {
        guard let address = ContestAPI.serverURL(input) else { throw APIError.invalidURL }
        guard address != endpoint else { return }

        changingEndpoint = true
        defer {
            changingEndpoint = false
            queueSubscription()
        }
        await syncTask?.value
        let schedule = try await ContestAPI(baseURL: address).schedule()
        if let oldAddress = pendingEndpoint {
            try await clearSubscription(at: oldAddress)
        }
        endpoint = address
        cache(schedule, for: address)
        scheduleError = false
        permission = await center.notificationSettings().authorizationStatus
        registerIfNeeded()
        await refreshRegistrations()
    }

    private func cache(_ schedule: ContestSchedule, for endpoint: URL) {
        feed = schedule
        defaults.set(try? JSONEncoder().encode(schedule), forKey: "cachedSchedule")
        defaults.set(endpoint.absoluteString, forKey: "cachedScheduleURL")
    }

    private var permissionGranted: Bool {
        [.authorized, .provisional, .ephemeral].contains(permission)
    }

    private var pendingEndpoint: URL? {
        ContestAPI.serverURL(defaults.string(forKey: "activeSubscriptionURL") ?? "")
    }

    private func savePreferences() {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "reminderPreferences")
    }

    private func registerIfNeeded() {
        guard preferences.enabled, !preferences.platforms.isEmpty, permissionGranted, endpoint != nil,
              token == nil else { return }
        registrationFailed = false
        UIApplication.shared.registerForRemoteNotifications()
    }

    private func queueSubscription() {
        syncPending = true
        guard syncTask == nil, !changingEndpoint else { return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            while syncPending && !changingEndpoint {
                syncPending = false
                await syncSubscription()
            }
            syncTask = nil
        }
    }

    private func clearSubscription(at endpoint: URL) async throws {
        try await ContestAPI(baseURL: endpoint).updateSubscription(
            token: nil, platforms: [], leadMinutes: preferences.leadMinutes
        )
        defaults.removeObject(forKey: "activeSubscriptionURL")
    }

    private func syncSubscription() async {
        guard preferences.enabled, permissionGranted, !preferences.platforms.isEmpty else {
            if let pendingEndpoint {
                do {
                    try await clearSubscription(at: pendingEndpoint)
                } catch {
                    reminderStatus = "关闭尚未同步"
                    return
                }
            }
            if !preferences.enabled {
                reminderStatus = "已关闭"
            } else if notificationDenied {
                reminderStatus = "系统通知已关闭"
            } else if preferences.platforms.isEmpty {
                reminderStatus = "未选择平台"
            } else {
                reminderStatus = "等待通知授权"
            }
            return
        }

        guard let endpoint else {
            reminderStatus = "需要服务器地址"
            return
        }
        if feed?.pushAvailable == false {
            reminderStatus = "服务器尚未启用推送"
            return
        }
        guard let token else {
            reminderStatus = registrationFailed ? "设备推送注册失败" : "正在注册设备"
            return
        }
        do {
            // Record the attempted endpoint even if the reply is lost.
            defaults.set(endpoint.absoluteString, forKey: "activeSubscriptionURL")
            try await ContestAPI(baseURL: endpoint).updateSubscription(
                token: token, platforms: preferences.platforms, leadMinutes: preferences.leadMinutes
            )
            reminderStatus = "推送已开启"
        } catch let error as APIError {
            reminderStatus = error.localizedDescription
        } catch {
            reminderStatus = "推送设置尚未同步"
        }
    }
}
