import SwiftUI

extension Platform {
    var tint: Color {
        switch self {
        case .leetcode: Color(light: 0x8A4C09, dark: 0xF9B76B)
        case .codeforces: Color(light: 0x2E579F, dark: 0x98BBFF)
        case .atcoder: Color(light: 0x655284, dark: 0xC4ACE9)
        case .nowcoder: Color(light: 0x226C59, dark: 0x78DDB9)
        case .cses: Color(light: 0x006F79, dark: 0x67D6DB)
        case .luogu: Color(light: 0xA1375B, dark: 0xFFA0BF)
        }
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: 1
            )
        })
    }
}

private let canvas = Color(light: 0xF7F6F2, dark: 0x161A1D)
private let surface = Color(light: 0xFFFFFF, dark: 0x22282C)
private let ink = Color(light: 0x20272C, dark: 0xF5F6F3)
let greenAccent = Color(light: 0x185B48, dark: 0x89E0BE)
private let weekendInk = Color(light: 0x963D28, dark: 0xFFAD96)
private let weekendFill = Color(light: 0xFCF3EF, dark: 0x362925)
private let contestDayFill = Color(light: 0xDDF1E9, dark: 0x28473E)
private let registeredContestFill = Color(light: 0xE8F5EE, dark: 0x243A32)
private let registrationBadgeFill = Color(light: 0xD0EADD, dark: 0x335549)
private let chinese = Locale(identifier: "zh_CN")
private let platformFilters: [Platform?] = [nil] + Platform.allCases.map(Optional.some)

private enum AgendaRange: String, CaseIterable, Identifiable {
    case week = "一周"
    case month = "一个月"
    case twoMonths = "两个月"

    var id: Self { self }

    func end(from date: Date, calendar: Calendar) -> Date {
        switch self {
        case .week: calendar.date(byAdding: .day, value: 7, to: date) ?? date
        case .month: calendar.date(byAdding: .month, value: 1, to: date) ?? date
        case .twoMonths: calendar.date(byAdding: .month, value: 2, to: date) ?? date
        }
    }
}

struct ScheduleView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.timeZone) private var timeZone
    @ScaledMetric(relativeTo: .callout) private var calendarRowHeight = 44.0
    let model: ReminderModel
    @State private var selectedPage = 0
    @State private var showSettings = false
    @State private var selectedDate = Date.now
    @State private var visibleMonthOffset: Int? = 0
    @State private var agendaRange = AgendaRange.week
    @State private var showDateSchedule = false
    @State private var loginPlatform: Platform?

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        return calendar
    }

    private var filter: Platform? { platformFilters[selectedPage] }

    private var upcoming: [Contest] {
        let now = Date.now
        return (model.feed?.contests ?? []).filter { $0.start > now }
    }

    private var currentMonth: Date {
        calendar.dateInterval(of: .month, for: .now)?.start ?? .now
    }

    private func upcomingByDay(for platform: Platform?) -> [Date: [Contest]] {
        Dictionary(grouping: upcoming.filter { platform == nil || $0.platform == platform }) {
            calendar.startOfDay(for: $0.start)
        }
    }

    private var monthOffsets: ClosedRange<Int> {
        let lastContest = model.feed?.contests.map(\.start).max() ?? currentMonth
        let lastMonth = calendar.dateInterval(of: .month, for: lastContest)?.start ?? currentMonth
        let lastOffset = calendar.dateComponents([.month], from: currentMonth, to: lastMonth).month ?? 0
        return -12...max(12, lastOffset)
    }

    private func outdatedSources(for platform: Platform?) -> [SourceState] {
        let staleBefore = Date.now.timeIntervalSince1970 - 12 * 3600
        return (model.feed?.sources ?? []).filter {
            ($0.status != "ok" || ($0.lastSuccess ?? 0) < staleBefore) && (platform == nil || platform == $0.platform)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if model.endpoint != nil {
                        filters
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 18)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)

                if model.endpoint != nil, model.feed != nil {
                    schedulePager
                } else {
                    ScrollView { initialSchedule }
                        .refreshable { await model.refresh() }
                }
            }
            .background(canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                ReminderSettingsView(model: model)
            }
            .sheet(item: $loginPlatform) { platform in
                PlatformLoginView(registration: model.registration(for: platform))
                    .onDisappear {
                        model.registration(for: platform).finishLogin()
                        Task { await model.refreshRegistration(for: platform) }
                    }
            }
            .sheet(isPresented: $showDateSchedule) {
                NavigationStack {
                    ScrollView {
                        daySchedule(upcomingByDay(for: filter)[calendar.startOfDay(for: selectedDate), default: []])
                            .padding(22)
                    }
                    .background(canvas.ignoresSafeArea())
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("完成") { showDateSchedule = false }
                            .accessibilityIdentifier("closeDateSchedule")
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .tint(greenAccent)
    }

    @ViewBuilder
    private var initialSchedule: some View {
        Group {
            if model.endpoint == nil {
                emptyState("设置服务器", symbol: "server.rack", action: "填写地址") { showSettings = true }
            } else if model.isRefreshing {
                ProgressView().frame(maxWidth: .infinity, minHeight: 140)
            } else if model.scheduleError {
                emptyState("赛程加载失败", symbol: "wifi.slash", action: "重试") {
                    Task { await model.refresh() }
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Text("赛程")
                .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 46 : 38, weight: .heavy))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button {
                showSettings = true
            } label: {
                Image(systemName: model.preferences.enabled ? "bell.badge" : "bell")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 48, height: 48)
                    .background(surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("提醒设置")
            .accessibilityIdentifier("reminderSettings")
        }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            filterRow

            ScrollViewReader { scroll in
                ScrollView(.horizontal) { filterRow }
                    .scrollIndicators(.hidden)
                    .scrollDisabled(true)
                    .onChange(of: filter, initial: true) { _, platform in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scroll.scrollTo(filterIdentifier(platform), anchor: .center)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    private var filterRow: some View {
        HStack(spacing: 6) {
            ForEach(platformFilters, id: \.self) { platform in
                filterChip(platform)
                    .id(filterIdentifier(platform))
            }
        }
        .contentShape(Rectangle())
        .gesture(platformSwipe)
    }

    private var platformSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global).onEnded { drag in
            let movement = drag.translation
            guard abs(movement.width) >= 30,
                  abs(movement.width) > abs(movement.height) * 1.5 else { return }
            let destination = selectedPage + (movement.width < 0 ? 1 : -1)
            if platformFilters.indices.contains(destination) {
                selectFilter(platformFilters[destination])
            }
        }
    }

    private func filterIdentifier(_ platform: Platform?) -> String {
        "raceFilter." + (platform?.rawValue ?? "all")
    }

    private func selectFilter(_ platform: Platform?) {
        guard let index = platformFilters.firstIndex(of: platform) else { return }
        withAnimation(.easeInOut(duration: 0.25)) { selectedPage = index }
    }

    private func filterChip(_ platform: Platform?) -> some View {
        let selected = platform == filter
        let tint = platform?.tint ?? ink
        return Button {
            selectFilter(platform)
        } label: {
            Text(platform?.name ?? "全部")
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? surface : tint)
                .background(selected ? tint : tint.opacity(0.13), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(filterIdentifier(platform))
    }

    private var schedulePager: some View {
        TabView(selection: $selectedPage) {
            ForEach(platformFilters.indices, id: \.self) { page in
                ScrollView {
                    scheduleContent(page)
                        .padding(.horizontal, 22)
                        .padding(.top, 4)
                        .padding(.bottom, 32)
                        .frame(maxWidth: 660)
                        .frame(maxWidth: .infinity)
                }
                .refreshable { await model.refresh() }
                .accessibilityHidden(page != selectedPage)
                .tag(page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func scheduleContent(_ page: Int) -> some View {
        let platform = platformFilters[page]
        let contestsByDay = upcomingByDay(for: platform)
        return VStack(alignment: .leading, spacing: 18) {
            monthCalendar(contestsByDay, page: page)
            status(for: platform)
            if platform == .cses {
                Link("查看 CSES 官方赛程", destination: URL(string: "https://cses.fi/contests/")!)
            } else if let platform {
                registrationAccount(for: platform)
            }
            upcomingAgenda(contestsByDay)
        }
    }

    private func registrationAccount(for platform: Platform) -> some View {
        let account = model.registration(for: platform)
        return HStack {
            if account.status == .signedIn {
                Menu {
                    Button("立即同步") { Task { await model.refreshRegistration(for: platform) } }
                    Button("退出" + platform.name, role: .destructive) { Task { await account.disconnect() } }
                } label: {
                    Label(platform.name + "已登录", systemImage: "person.crop.circle.badge.checkmark")
                }
            } else {
                Button {
                    account.beginLogin()
                    loginPlatform = platform
                } label: {
                    Label((account.status == .unavailable ? "重新连接" : "登录") + platform.name,
                          systemImage: "person.crop.circle")
                }
                .accessibilityIdentifier("platformLogin." + platform.rawValue)
            }
            if account.isSyncing {
                ProgressView().accessibilityLabel("正在同步报名")
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .disabled(account.isSyncing)
    }

    private func upcomingAgenda(_ contestsByDay: [Date: [Contest]]) -> some View {
        let today = calendar.startOfDay(for: .now)
        let end = agendaRange.end(from: today, calendar: calendar)
        let dates = contestsByDay.keys.filter { $0 >= today && $0 < end }.sorted()
        return VStack(alignment: .leading, spacing: 14) {
            Text("近期赛程")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Picker("赛程范围", selection: $agendaRange) {
                ForEach(AgendaRange.allCases) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("agendaRange")

            if dates.isEmpty {
                emptySchedule("这段时间暂无比赛")
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(dates, id: \.self) { date in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(agendaDateTitle(date, relativeTo: today))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                            contestList(contestsByDay[date, default: []])
                        }
                    }
                }
            }
        }
    }

    private func agendaDateTitle(_ date: Date, relativeTo today: Date) -> String {
        switch calendar.dateComponents([.day], from: today, to: date).day {
        case 0: "今天"
        case 1: "一天后"
        case 2: "两天后"
        case 3: "三天后"
        default: date.formatted(.dateTime.month().day().weekday(.wide).locale(chinese))
        }
    }

    @ViewBuilder
    private func status(for platform: Platform?) -> some View {
        let staleSources = outdatedSources(for: platform)
        if model.scheduleError {
            Label("赛程暂未更新", systemImage: "wifi.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if !staleSources.isEmpty {
            Label(staleSources.map(\.platform.name).joined(separator: "、") + "赛程暂未更新", systemImage: "clock.arrow.circlepath")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func monthCalendar(_ contestsByDay: [Date: [Contest]], page: Int) -> some View {
        let offset = visibleMonthOffset ?? 0
        let displayedMonth = month(at: offset)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7)
        let pageHeight = calendarRowHeight * 6

        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text(displayedMonth.formatted(.dateTime.year().month(.wide).locale(chinese)))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("calendarMonth")
                Spacer(minLength: 4)
                Button("今天") {
                    selectedDate = .now
                    goToMonth(0)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 5)
                .frame(minHeight: 44)
                .accessibilityIdentifier("calendarToday")
                monthButton(destination: offset - 1, symbol: "chevron.up", label: "上个月", id: "calendarPrevious")
                monthButton(destination: offset + 1, symbol: "chevron.down", label: "下个月", id: "calendarNext")
            }
            .padding(.leading, 6)
            .foregroundStyle(ink)

            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { weekday in
                    Text(weekday)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(weekday == "六" || weekday == "日" ? weekendInk : Color.secondary)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(monthOffsets, id: \.self) { page in
                        monthGrid(month(at: page), columns: columns, contests: contestsByDay)
                            .frame(height: pageHeight)
                            .id(page)
                            .accessibilityHidden(page != offset)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(
                get: { visibleMonthOffset },
                set: { offset in
                    if page == selectedPage { visibleMonthOffset = offset }
                }
            ), anchor: .top)
            .frame(height: pageHeight)
            .accessibilityIdentifier("calendarMonths")
            .onChange(of: visibleMonthOffset) { _, offset in
                guard page == selectedPage, let offset else { return }
                let month = month(at: offset)
                if !calendar.isDate(selectedDate, equalTo: month, toGranularity: .month) {
                    selectedDate = offset == 0 ? .now : month
                }
            }
        }
        .padding(10)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func month(at offset: Int) -> Date {
        calendar.date(byAdding: .month, value: offset, to: currentMonth) ?? currentMonth
    }

    private func monthGrid(_ firstDay: Date, columns: [GridItem], contests: [Date: [Contest]]) -> some View {
        let leading = (calendar.component(.weekday, from: firstDay) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: firstDay)?.count ?? 0
        return LazyVGrid(columns: columns, spacing: 0) {
            ForEach(0..<42, id: \.self) { index in
                let offset = index - leading
                if (0..<days).contains(offset),
                   let date = calendar.date(byAdding: .day, value: offset, to: firstDay) {
                    calendarDay(date, contests: contests[date, default: []])
                } else {
                    Color.clear.frame(height: calendarRowHeight).accessibilityHidden(true)
                }
            }
        }
    }

    private func goToMonth(_ offset: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { visibleMonthOffset = offset }
    }

    private func monthButton(destination: Int, symbol: String, label: String, id: String) -> some View {
        Button {
            goToMonth(destination)
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!monthOffsets.contains(destination))
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func calendarDay(_ date: Date, contests: [Contest]) -> some View {
        let day = calendar.component(.day, from: date)
        let today = calendar.isDateInToday(date)
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let weekday = calendar.component(.weekday, from: date)
        let weekend = weekday == 1 || weekday == 7
        let platforms = Set(contests.map(\.platform))
        let hasContests = !platforms.isEmpty
        let hasRegistration = contests.contains(where: model.isRegistered)
        let dateColor = weekend ? weekendInk : ink
        let background = hasContests ? contestDayFill : weekend ? weekendFill : .clear

        return Button {
            selectedDate = date
            showDateSchedule = true
        } label: {
            VStack(spacing: 4) {
                Text(day, format: .number)
                    .font(.callout.weight(selected || today || hasContests ? .semibold : .medium))
                    .foregroundStyle(dateColor)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                HStack(spacing: 1) {
                    ForEach(Platform.allCases.filter { platforms.contains($0) }) { platform in
                        Circle()
                            .fill(platform.tint)
                            .frame(width: 4.5, height: 4.5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: calendarRowHeight)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(background)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(ink, lineWidth: 2)
                        } else if today {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(greenAccent, lineWidth: 1)
                        }
                    }
                    .padding(2)
            }
            .overlay(alignment: .topTrailing) {
                if hasRegistration {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(greenAccent)
                        .padding(.top, 5)
                        .padding(.trailing, 6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.month().day().weekday(.wide).locale(chinese)))
        .accessibilityValue(contests.isEmpty ? "无比赛" :
            (hasRegistration ? "有已报名比赛，" : "") + "\(contests.count) 场比赛")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("calendarDay.\(day)")
    }

    private func daySchedule(_ contests: [Contest]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(selectedDate.formatted(.dateTime.month().day().weekday(.wide).locale(chinese)))
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("selectedContestDate")
            if contests.isEmpty {
                emptySchedule("当天没有比赛")
            } else {
                contestList(contests)
            }
        }
    }

    private func contestList(_ contests: [Contest]) -> some View {
        VStack(spacing: 0) {
            ForEach(contests) { event in
                ContestRow(event: event, isRegistered: model.isRegistered(event)) {
                    ContestWebDetail(registration: model.registration(for: event.platform), url: event.url) {
                        await model.refreshRegistration(for: event.platform)
                    }
                }
                if event.id != contests.last?.id {
                    Divider().padding(.leading, 22)
                }
            }
        }
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func emptySchedule(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func emptyState(
        _ title: String, symbol: String, action: String? = nil, perform: @escaping () -> Void = {}
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(greenAccent)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            if let action {
                Button(action, action: perform)
                    .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 170)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct ContestRow<Destination: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let event: Contest
    let isRegistered: Bool
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 15))
            HStack(alignment: isRegistered ? .top : .center, spacing: 12) {
                layout {
                    Text(event.start.formatted(.dateTime.hour().minute().locale(chinese)))
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        Text(event.scheduleLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(event.platform.tint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if isRegistered {
                    Label("已报名", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(greenAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(registrationBadgeFill, in: Capsule())
                        .fixedSize()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(isRegistered ? registeredContestFill : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(event.id)
    }
}
