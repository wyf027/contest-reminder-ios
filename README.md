<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="竞赛提醒 App 图标">
</p>
<h1 align="center">竞赛提醒 · Contest Reminder</h1>
<p align="center">
  <img src="https://img.shields.io/badge/iOS-17%2B-111827?logo=apple&amp;logoColor=white" alt="iOS 17 及以上">
  <img src="https://img.shields.io/badge/UI-SwiftUI-226C59" alt="SwiftUI">
  <img src="https://img.shields.io/badge/Server-Node.js-339933?logo=nodedotjs&amp;logoColor=white" alt="Node.js">
  <img src="https://img.shields.io/badge/Version-1.0-226C59" alt="版本 1.0">
</p>
<p align="center">
  <a href="#页面预览">页面预览</a> · <a href="#功能">功能</a> · <a href="#快速开始">快速开始</a> · <a href="#部署开赛推送">部署开赛推送</a> · <a href="#开发与验证">开发与验证</a>
</p>

竞赛提醒是一款 SwiftUI 原生 iOS 应用，把力扣中国站、Codeforces、AtCoder、牛客和洛谷的编程比赛放进同一张月历。点日期查看当天比赛，点比赛进入官网，按平台订阅开赛通知。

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
    <td><img src="docs/images/reminders.png" width="250" alt="五个平台的提醒开关和提前时间设置"></td>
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
| **报名同步** | 各平台页签可登录。确认已报名后，赛程显示「已报名」，日历日期显示勾号 |
| **开赛提醒** | 按平台订阅，提前 5、15、30 或 60 分钟通过 APNs 通知 |
| **赛程缓存** | App 缓存最近一次成功获取的赛程，后端独立刷新各平台 |

## 快速开始

需要 macOS、支持 Swift 6 的 Xcode，以及 Node.js **22.13 或更新版本**。仓库已包含 Xcode 工程，只有修改 `project.yml` 后才需要 XcodeGen 重新生成。

### 1. 获取代码并启动赛程服务

```sh
git clone https://github.com/wyf027/contest-reminder-ios.git
cd contest-reminder-ios
npm start
```

服务默认监听 `127.0.0.1:18787`，启动后会同步一次赛程，之后每 5 分钟刷新。查看 `/healthz` 可确认服务状态，`/v2/contests` 返回赛程和各平台的同步状态。浏览赛程可直接使用未配置 APNs 的服务。

### 2. 运行到模拟器或 iPhone

```sh
open ContestReminder.xcodeproj
```

在 Xcode 选择 `ContestReminder` scheme 和 iPhone 模拟器，点击运行。Debug 模拟器默认连接 `http://127.0.0.1:18787`，可在「提醒 → 服务器地址」修改。

真机运行时，在 Signing & Capabilities 里选择自己的开发团队并配置 Bundle ID。App 使用 HTTPS 连接赛程服务，可在「提醒 → 服务器地址」输入，也可通过被 Git 忽略的 `Configuration/Local.xcconfig` 设置默认值：

```xcconfig
CONTEST_SERVER_URL = https:/$()/contests.example.com
```

### 3. 部署开赛推送

1. 在支持 Push Notifications 的 Apple Developer Program 团队中注册 App ID，开启 Push Notifications，并用同一个 Bundle ID 签名安装到 iPhone。
2. 在常在线的主机运行 Node 服务，通过 HTTPS 反向代理访问，在可写的持久目录中保存 SQLite 文件。
3. 配置下表中的环境变量。APNs 私钥保存在服务器的受限文件中。
4. 在 iPhone 打开「开赛通知」并选择订阅平台，确认状态显示「推送已开启」。使用 Apple Push Notifications Console 测试送达，再将 App 切到后台，验证服务按订阅发送赛前提醒。

| 环境变量 | 用途 |
| --- | --- |
| `APNS_KEY_PATH` | Apple 签发的 APNs `.p8` 文件路径 |
| `APNS_KEY_ID` / `APNS_TEAM_ID` | APNs 密钥 ID 和 Apple 开发团队 ID |
| `APNS_TOPIC` | App 的 Bundle ID，工程默认 `com.wyf.contestreminder` |
| `APNS_ENVIRONMENT` | 开发签名使用 `sandbox`，TestFlight 和 App Store 使用 `production` |
| `DB_PATH` | SQLite 文件路径，默认 `./data/contests.sqlite` |
| `HOST` / `PORT` | 服务监听地址及端口，默认 `127.0.0.1` / `18787` |

## 赛程与提醒规则

- 牛客赛程合并系列赛、高校校赛、官网日历中当月及未来三个月的条目，以及寒假集训营公告中已公布时间的场次。付费场次会标记，资格不明时显示「资格见官网」。报名时间、费用与资格以平台官网公告为准。
- 各平台登录会话保存在设备上，退出该平台时清除。打开 App、下拉刷新、关闭比赛详情或点「立即同步」时，App 会向对应平台核对报名状态。
- 后端每 15 秒检查待发提醒。改期后按新的时间计算，已取消或已开始的比赛停止发送。平台同步失败时保留最近一次赛程，超过 12 小时未成功刷新时暂停该平台推送。
- App 无需注册账号。订阅开赛提醒后，服务端保存设备的通知令牌、所选平台、提前量和发送记录。开赛提醒由服务端发送，App 可在后台或关闭时接收。

## 开发与验证

先启动本地赛程服务并等待同步，再在另一个终端运行：

```sh
npm test

xcodebuild -project ContestReminder.xcodeproj -scheme ContestReminder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

验证环境为 Xcode 26.6 / iOS 26.5 模拟器。后端测试覆盖赛程解析、订阅和提醒调度。界面测试覆盖月历、横向切换、赛程范围和提醒设置。已在 iPhone 16 Pro 安装并启动预览版，真实 APNs 送达仍待使用配置了推送的签名和服务验证。

| 目录或文件 | 用途 |
| --- | --- |
| `App/` | SwiftUI 页面、赛程缓存与提醒设置 |
| `server/` | 平台同步、SQLite、订阅 API 与 APNs |
| `server/test/` | 后端测试 |
| `UITests/` | iOS 界面测试 |
| `Configuration/`、`project.yml` | Xcode 工程配置 |

<sub>README 排版参考 <a href="https://github.com/wyf027/qingji-ios">轻记 · QingJi</a>，图标和截图来自竞赛提醒。</sub>
