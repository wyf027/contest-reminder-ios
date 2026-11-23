import SwiftUI
import UserNotifications

@MainActor
@Observable
final class PushEvents {
    var token: String?
    var failureCount = 0
    var selection: PushSelection?
}

struct PushSelection: Identifiable, Equatable {
    let id = UUID()
    let contestID: String
    let url: URL
}

@MainActor
final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let events = PushEvents()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        events.token = deviceToken.map { String(format: "%02x", $0) }.joined()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        events.token = nil
        events.failureCount += 1
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let contestID = info["contestID"] as? String
        let address = info["contestURL"] as? String
        Task { @MainActor in
            // The notification response completion can trigger a UIKit snapshot.
            defer { completionHandler() }
            guard let contestID, let address,
                  let tag = contestID.split(separator: ":").first,
                  let platform = Platform(rawValue: String(tag)),
                  let url = URL(string: address), platform.matches(url) else { return }
            events.selection = PushSelection(contestID: contestID, url: url)
        }
    }
}

@main
struct ContestReminderApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = ReminderModel()

    var body: some Scene {
        WindowGroup {
            ScheduleView(model: model)
                .onChange(of: delegate.events.token, initial: true) { _, token in
                    if let token { model.didRegister(token: token) }
                }
                .onChange(of: delegate.events.failureCount) { _, _ in model.didFailRegistration() }
                .sheet(item: Binding(
                    get: { delegate.events.selection },
                    set: { delegate.events.selection = $0 }
                )) { selection in
                    NotificationDestination(selection: selection, feed: model.feed)
                }
                .task(id: scenePhase) {
                    if scenePhase == .active { await model.foreground() }
                }
        }
    }
}

private struct NotificationDestination: View {
    @Environment(\.dismiss) private var dismiss
    let selection: PushSelection
    let feed: ContestSchedule?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                if let contest = feed?.contests.first(where: { $0.id == selection.contestID }) {
                    Text(contest.title)
                        .font(.title.bold())
                    Text(contest.start.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))))
                        .foregroundStyle(.secondary)
                }
                Link(destination: selection.url) {
                    Label("打开比赛官网", systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Spacer()
            }
            .padding(24)
            .navigationTitle("比赛")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
