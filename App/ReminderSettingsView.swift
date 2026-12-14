import SwiftUI

struct ReminderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let model: ReminderModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("开赛通知", isOn: Binding(
                        get: { model.preferences.enabled },
                        set: { enabled in Task { await model.setEnabled(enabled) } }
                    ))
                    .accessibilityIdentifier("remindersEnabled")

                    Picker("提前提醒", selection: Binding(
                        get: { model.preferences.leadMinutes },
                        set: { model.setLeadMinutes($0) }
                    )) {
                        ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
                        Text("24 小时").tag(ReminderPreferences.dayAheadMinutes)
                    }
                    .accessibilityIdentifier("leadTime")
                } footer: {
                    Text(model.reminderStatus)
                        .accessibilityIdentifier("reminderStatus")
                }

                if model.notificationDenied && model.preferences.enabled {
                    Button("打开系统通知设置") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }

                Section {
                    ForEach(Platform.allCases) { platform in
                        Toggle(isOn: Binding(
                            get: { model.preferences.platforms.contains(platform) },
                            set: { model.setPlatform(platform, enabled: $0) }
                        )) {
                            Label(platform.name, systemImage: platform.symbol)
                                .labelStyle(PlatformToggleLabel(tint: platform.tint))
                        }
                        .accessibilityIdentifier("platform." + platform.rawValue)
                    }
                } header: {
                    Text("订阅平台")
                } footer: {
                    Text("提醒由本机发送。打开 App 或下拉刷新可更新赛程，后台刷新时间由系统决定。")
                }
            }
            .navigationTitle("提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
        .tint(greenAccent)
    }
}

private struct PlatformToggleLabel: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .font(.footnote.weight(.semibold))
                .frame(width: 27, height: 27)
                .foregroundStyle(tint)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            configuration.title
        }
    }
}
