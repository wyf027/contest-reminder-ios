import BackgroundTasks
import SwiftUI
import UserNotifications

@MainActor
@Observable
final class ReminderEvents {
    var selection: ReminderSelection?
}

struct ReminderSelection: Identifiable, Equatable {
    let id = UUID()
    let contestID: String
    let platform: Platform
    let url: URL
}

@MainActor
final class ReminderDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let events = ReminderEvents()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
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
            events.selection = ReminderSelection(contestID: contestID, platform: platform, url: url)
        }
    }
}

@main
struct ContestReminderApp: App {
    @UIApplicationDelegateAdaptor(ReminderDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = ReminderModel()

    private static let refreshID = "com.wyf.contestreminder.refresh"

    private static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        // iOS can decline requests when Background App Refresh is disabled.
        try? BGTaskScheduler.shared.submit(request)
    }

    var body: some Scene {
        WindowGroup {
            ScheduleView(model: model)
                .sheet(item: Binding(
                    get: { delegate.events.selection },
                    set: { delegate.events.selection = $0 }
                )) { selection in
                    NotificationDestination(selection: selection, model: model)
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                // Permission prompts briefly deactivate the scene. Keep its refresh alive
                // across that transition rather than canceling the first download.
                Task { await model.foreground() }
            } else if phase == .background {
                Self.scheduleRefresh()
            }
        }
        .backgroundTask(.appRefresh(Self.refreshID)) { [model] in
            await Self.scheduleRefresh()
            await model.refresh(background: true)
        }
    }
}

private struct NotificationDestination: View {
    @Environment(\.dismiss) private var dismiss
    let selection: ReminderSelection
    let model: ReminderModel

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                if let contest = model.feed?.contests.first(where: { $0.id == selection.contestID }) {
                    Text(contest.title)
                        .font(.title.bold())
                    Text(contest.start.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))))
                        .foregroundStyle(.secondary)
                }
                NavigationLink {
                    ContestWebDetail(registration: model.registration(for: selection.platform), url: selection.url) {
                        await model.refreshRegistration(for: selection.platform)
                    }
                } label: {
                    Label("打开比赛详情", systemImage: "chevron.right")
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
