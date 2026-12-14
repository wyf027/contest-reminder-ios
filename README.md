<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="竞赛提醒 App 图标">
</p>
<h1 align="center">竞赛提醒 · Contest Reminder</h1>
<p align="center">
  <img src="docs/images/badges/ios.svg" alt="iOS 17 及以上">
  <img src="docs/images/badges/swiftui.svg" alt="SwiftUI">
  <img src="docs/images/badges/version.svg" alt="版本 1.0">
</p>
<p align="center">
  <a href="#页面预览">页面预览</a> · <a href="#功能">功能</a> · <a href="#快速开始">快速开始</a> · <a href="#开发与验证">开发与验证</a>
</p>

竞赛提醒是一款 SwiftUI 原生 iOS 应用，把力扣中国站、Codeforces、AtCoder、牛客、洛谷和 CSES 的编程比赛放进同一张月历。点日期查看当天比赛，点比赛进入官网，按平台订阅开赛通知。iPhone 直接获取各平台公开赛程，使用 SwiftData 存储并安排本地通知。

CSES 赛程来自[官方竞赛列表](https://cses.fi/contests/)，使用赛事详情页的开赛和结束时间。只展示尚未开赛的活动，参赛资格请查看官网。CSES 暂不自动识别报名状态。升级时沿用已保存的平台选择，可在「提醒」中勾选 CSES。向左滑动平台栏到末尾可查看 [CSES 页签](docs/images/cses.png)。

## 页面预览

<table>
  <tr>
    <th>月历与近期赛程</th>
    <th>当日比赛</th>
    <th>开赛提醒设置</th>
  </tr>
  <tr>
    <td><img src="docs/images/schedule.png" width="250" alt="洛谷页签的月历、周末和比赛日期标记，以及近期赛程"></td>
    <td><img src="docs/images/contest-day.png" width="250" alt="牛客页签的当日比赛弹层，含开赛时间和官网入口"></td>
    <td><img src="docs/images/reminders.png" width="250" alt="六个平台的提醒开关和提前时间设置"></td>
  </tr>
</table>

截图来自 iPhone 17 Pro 模拟器，赛程为截图时从各平台官网同步的公开数据。

## 功能

| 功能 | 支持内容 |
| --- | --- |
| **竞赛月历** | 上下滚动翻月，单独标记周末和比赛日期，彩色圆点对应平台 |
| **平台切换** | 点选彩色页签，或左右整页滑动切换「全部」和各平台 |
| **近期赛程** | 每个页签都可查看未来一周、一个月或两个月的比赛，使用设备时区显示 |
| **比赛详情** | 点日期查看比赛，点赛程在 App 内打开官网详情并报名 |
| **报名同步** | 除 CSES 外的平台页签可登录。确认已报名后，赛程显示「已报名」，日历日期显示勾号 |
| **开赛提醒** | 提前 5、15、30、60 分钟或 24 小时接收本地通知 |
| **赛程缓存** | 打开时读取上次的赛程，各平台独立刷新，单个平台失败时保留该平台的旧数据 |

## 快速开始

使用支持 Swift 6 的 Xcode 打开 `ContestReminder.xcodeproj`，选择 `ContestReminder` 和 iOS 17 或更高版本的模拟器，点击运行。真机需要在 Signing & Capabilities 选择自己的开发团队。无需启动 Node.js 或配置服务器地址、推送证书。

首次同步需要联网。点右上角的铃铛，选择提前时间和平台，打开「开赛通知」并授权。设置下方会显示已安排的场次。没有选择平台或没有符合条件的比赛时，不会发送提醒。

## 赛程与提醒规则

- 牛客赛程合并系列赛、高校校赛、官网日历中当月及未来三个月的条目，以及寒假集训营公告中已公布时间的场次。付费场次会标记，资格不明时显示「资格见官网」。报名时间、费用与资格以平台官网公告为准。
- 各平台登录会话保存在设备上，退出该平台时清除。打开 App、下拉刷新、关闭比赛详情或点「立即同步」时，App 会向对应平台核对报名状态。
- 首次打开新版会读取旧版缓存、提前时间和平台选择。赛程成功获取后存入本机数据库，不再读取旧服务器地址。
- 回到前台或下拉时刷新。进入后台后申请系统刷新，最早在一小时后，实际执行时间取决于 iOS。长时间未打开时，新比赛或改期信息可能延迟更新。
- 每次刷新和修改设置后，按比赛开始时间排序，最多安排最近 64 场尚未到提醒时间的比赛。已取消或已改期的比赛会在同步后撤销或重新安排。断网时仍可收到已安排的通知。
- 官网页面或接口变化可能导致部分平台暂时无法更新。旧版 Node.js 后端留在 `server/` 供参考，当前 App 无需连接它。

## 开发与验证

修改 `project.yml` 后使用 `xcodegen generate` 重新生成工程。运行测试时选择本机已有的模拟器。

```sh
xcodebuild -project ContestReminder.xcodeproj -scheme ContestReminder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

- `App/ContestSources.swift` 和 `App/NowCoderSource.swift` 实现六个平台的赛程采集。新增数据源可实现 `ContestProvider`。
- `App/ScheduleStore.swift` 管理本机缓存和按平台合并，`App/ReminderModel.swift` 安排本地通知。
- `Tests/` 使用固定数据验证解析、离线缓存和提醒筛选。 `UITests/` 需要联网获取真实赛程，覆盖月历、平台切换和通知设置。

<sub>README 排版参考 <a href="https://github.com/wyf027/qingji-ios">轻记 · QingJi</a>，图标和截图来自竞赛提醒。</sub>
