import SwiftUI

struct ReminderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let model: ReminderModel
    @State private var showServer = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("开赛通知", isOn: Binding(
                        get: { model.preferences.enabled },
                        set: { enabled in Task { await model.setEnabled(enabled) } }
                    ))
                    .accessibilityIdentifier("pushEnabled")

                    Picker("提前提醒", selection: Binding(
                        get: { model.preferences.leadMinutes },
                        set: { model.setLeadMinutes($0) }
                    )) {
                        ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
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

                Section("订阅平台") {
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
                }

                Section {
                    Button {
                        showServer = true
                    } label: {
                        HStack {
                            Text("服务器地址")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(model.endpoint?.host ?? "未设置")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .navigationTitle("提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .sheet(isPresented: $showServer) { ServerSettingsView(model: model) }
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

private struct ServerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    let model: ReminderModel
    @State private var address = ""
    @State private var errorMessage: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("服务器地址")
                } footer: {
                    if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("服务器地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await model.setEndpoint(address)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(saving || address.isEmpty)
                }
            }
            .onAppear { address = model.endpoint?.absoluteString ?? "" }
            .interactiveDismissDisabled(saving)
        }
        .presentationDetents([.medium, .large])
    }
}
