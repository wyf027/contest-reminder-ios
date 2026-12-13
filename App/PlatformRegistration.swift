import Foundation
import Observation
import Security
import WebKit

extension Platform {
    nonisolated var registrationOrigin: URL {
        switch self {
        case .leetcode: URL(string: "https://leetcode.cn")!
        case .codeforces: URL(string: "https://codeforces.com")!
        case .atcoder: URL(string: "https://atcoder.jp")!
        case .nowcoder: URL(string: "https://ac.nowcoder.com")!
        case .cses: URL(string: "https://cses.fi")!
        case .luogu: URL(string: "https://www.luogu.com.cn")!
        }
    }

    var loginURL: URL {
        switch self {
        case .leetcode: registrationOrigin.appending(path: "accounts/login/")
        case .codeforces: registrationOrigin.appending(path: "enter")
        case .atcoder: registrationOrigin.appending(path: "login")
        case .nowcoder: URL(string: "https://ac.nowcoder.com/login?callBack=%2Facm%2Fcontest%2Fvip-index")!
        case .cses: registrationOrigin.appending(path: "login")
        case .luogu: registrationOrigin.appending(path: "auth/login")
        }
    }

    nonisolated func contestSlug(for url: URL) -> String? {
        guard matches(url) else { return nil }
        let parts = url.pathComponents
        guard parts.count == (self == .nowcoder ? 4 : 3), let slug = parts.last,
              slug.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil
        else { return nil }
        return slug
    }

    @MainActor fileprivate var websiteDataStore: WKWebsiteDataStore {
        // Preserve the existing NowCoder login when upgrading.
        switch self {
        case .nowcoder: .default()
        case .leetcode: WKWebsiteDataStore(forIdentifier: UUID(uuidString: "98DEF197-B028-4D1D-9C37-48B4034CA507")!)
        case .codeforces: WKWebsiteDataStore(forIdentifier: UUID(uuidString: "4DA0460E-B821-4FBA-9A2F-5A176980A826")!)
        case .atcoder: WKWebsiteDataStore(forIdentifier: UUID(uuidString: "23F0462F-DF32-43E5-9DBA-654CDE29B710")!)
        case .cses: WKWebsiteDataStore(forIdentifier: UUID(uuidString: "BB808829-57EC-49F2-880F-C4A78A266FCE")!)
        case .luogu: WKWebsiteDataStore(forIdentifier: UUID(uuidString: "C30C3CB8-2454-4D96-9CAF-8BB24A1D9DE7")!)
        }
    }
}

@MainActor
@Observable
final class PlatformRegistration {
    enum Status {
        case needsLogin, signedIn, unavailable
    }

    let platform: Platform
    let websiteDataStore: WKWebsiteDataStore
    private(set) var status: Status = .needsLogin
    private(set) var isSyncing = false
    private(set) var registeredContestIDs: Set<String> = []
    private var isSigningIn = false
    private var syncTask: Task<Void, Never>?
    private var savedSession: SavedRegistrationSession { SavedRegistrationSession(platform: platform) }

    init(platform: Platform) {
        self.platform = platform
        websiteDataStore = platform.websiteDataStore
    }

    func beginLogin() {
        isSigningIn = true
        syncTask?.cancel()
        isSyncing = false
        registeredContestIDs = []
    }

    func finishLogin() {
        isSigningIn = false
    }

    func disconnect() async {
        beginLogin()
        savedSession.clear()
        await websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        )
        status = .needsLogin
        finishLogin()
    }

    func refresh(contests: [Contest]) async {
        guard platform != .cses, !isSigningIn else { return }
        syncTask?.cancel()
        let task = Task { await sync(contests: contests) }
        syncTask = task
        await task.value
        if !task.isCancelled { syncTask = nil }
    }

    private func sync(contests: [Contest]) async {
        isSyncing = true
        defer {
            if !Task.isCancelled { isSyncing = false }
        }
        let store = websiteDataStore.httpCookieStore
        let webCookies = await store.allCookies().filter(isForPlatform)
        guard !Task.isCancelled else { return }
        // WebKit may not flush a newly issued persistent cookie before the app is closed.
        let cookies = webCookies.isEmpty ? savedSession.load().filter(isForPlatform) : webCookies
        guard !cookies.isEmpty else {
            status = .needsLogin
            registeredContestIDs = []
            return
        }

        let upcoming = contests.filter { $0.platform == platform && $0.start > .now }
        do {
            let registered: Set<String>?
            if platform == .codeforces {
                if webCookies.isEmpty {
                    for cookie in cookies {
                        try Task.checkCancellation()
                        await store.setCookie(cookie)
                    }
                }
                let reader = CodeforcesRegistrationReader(dataStore: websiteDataStore)
                registered = try await reader.registeredContests(upcoming)
            } else {
                let client = RegistrationClient(platform: platform, cookies: cookies)
                defer { client.close() }
                registered = try await client.registeredContests(upcoming)
            }
            try Task.checkCancellation()
            if let registered {
                savedSession.save(cookies)
                registeredContestIDs = registered
                status = .signedIn
            } else {
                savedSession.clear()
                registeredContestIDs = []
                status = .needsLogin
            }
        } catch {
            guard !Task.isCancelled else { return }
            status = .unavailable
            registeredContestIDs = []
        }
    }

    private func isForPlatform(_ cookie: HTTPCookie) -> Bool {
        guard let host = platform.registrationOrigin.host else { return false }
        let domain = cookie.domain.lowercased()
        return domain == host || (domain.hasPrefix(".") && host.hasSuffix(domain))
    }
}

private struct SavedRegistrationSession {
    let platform: Platform

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ContestReminder",
            kSecAttrAccount as String: platform.rawValue + "-session",
        ]
    }

    func load() -> [HTTPCookie] {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let properties = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [[String: Any]]
        else { return [] }
        return properties.compactMap { values in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: values.map {
                (HTTPCookiePropertyKey(rawValue: $0.key), $0.value)
            }))
        }.filter { ($0.expiresDate ?? .distantPast) > .now }
    }

    func save(_ cookies: [HTTPCookie]) {
        let properties = cookies.compactMap { cookie -> [String: Any]? in
            guard !cookie.isSessionOnly, let expires = cookie.expiresDate, expires > .now,
                  var values = cookie.properties else { return nil }
            values[.maximumAge] = nil
            values[.expires] = expires
            return Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        }
        guard !properties.isEmpty else {
            clear()
            return
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0)
        else { return }
        let values = [kSecValueData as String: data]
        if SecItemUpdate(item as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            var entry = item
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(entry as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(item as CFDictionary)
    }
}

struct NowCoderContestPage: Decodable, Sendable {
    let contestId: Int
    let startTime: Int64
    let isSignUp: Bool
    let chargedWaitSignUp: Bool?

    init?(html: String) {
        guard Self.loginState(in: html) == true,
              let start = html.range(of: #"window\.pageInfo\s*=\s*"#, options: .regularExpression),
              let end = html[start.upperBound...].range(of: #"};[ \t]*(?:\r?\n|</script>)"#, options: .regularExpression),
              let page = try? JSONDecoder().decode(Self.self, from: Data(html[start.upperBound...end.lowerBound].utf8))
        else { return nil }
        self = page
    }

    static func loginState(in html: String) -> Bool? {
        guard let match = html.range(of: #"window\.isLogin\s*=\s*(true|false)\s*;"#, options: .regularExpression)
        else { return nil }
        return html[match].contains("true")
    }

    static func url(for contest: Contest) -> URL? {
        guard contest.platform == .nowcoder, contest.platform.matches(contest.url),
              let id = Int(contest.url.lastPathComponent), id > 0,
              contest.url.pathComponents == ["/", "acm", "contest", String(id)]
        else { return nil }
        return Platform.nowcoder.registrationOrigin.appending(path: "acm/contest/\(id)")
    }

    func confirmsRegistration(for contest: Contest) -> Bool {
        isSignUp && chargedWaitSignUp != true &&
            Self.url(for: contest)?.lastPathComponent == String(contestId) &&
            contest.startsAt == Double(startTime / 1000)
    }
}

private struct RegistrationClient: Sendable {
    let platform: Platform
    private let session: URLSession
    private let csrfToken: String?

    init(platform: Platform, cookies: [HTTPCookie]) {
        self.platform = platform
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 18
        for cookie in cookies { config.httpCookieStorage?.setCookie(cookie) }
        csrfToken = config.httpCookieStorage?.cookies(for: platform.registrationOrigin.appending(path: "graphql/"))?
            .first { $0.name == "csrftoken" }?.value
        session = URLSession(configuration: config, delegate: RegistrationNoRedirects(), delegateQueue: nil)
    }

    func close() { session.invalidateAndCancel() }

    func registeredContests(_ contests: [Contest]) async throws -> Set<String>? {
        guard try await isSignedIn() else { return nil }
        let byURL = Dictionary(grouping: contests.compactMap { contest in
            lookupURL(for: contest).map { (url: $0, contest: contest) }
        }, by: \.url)
        let urls = byURL.keys.sorted { $0.absoluteString < $1.absoluteString }
        var registered: Set<String> = []
        var resolvedPages = 0
        for offset in stride(from: 0, to: urls.count, by: 3) {
            try Task.checkCancellation()
            let batch = urls[offset..<min(offset + 3, urls.count)]
            await withTaskGroup(of: (Bool, Set<String>).self) { group in
                for url in batch {
                    let events = byURL[url, default: []].map(\.contest)
                    group.addTask {
                        guard let data = try? await read(URLRequest(url: url)) else { return (false, []) }
                        let values = events.compactMap { event in
                            RegistrationEvidence.registered(event, data: data).map { (event.id, $0) }
                        }
                        return (!values.isEmpty, Set(values.filter { $0.1 }.map { $0.0 }))
                    }
                }
                for await (resolved, matches) in group {
                    if resolved { resolvedPages += 1 }
                    registered.formUnion(matches)
                }
            }
        }
        if !urls.isEmpty && resolvedPages == 0 { throw URLError(.cannotParseResponse) }
        return registered
    }

    private func isSignedIn() async throws -> Bool {
        let origin = platform.registrationOrigin
        let request: URLRequest
        switch platform {
        case .leetcode:
            var query = URLRequest(url: origin.appending(path: "graphql/"))
            query.httpMethod = "POST"
            query.setValue("application/json", forHTTPHeaderField: "Content-Type")
            query.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
            query.setValue(origin.appending(path: "contest/").absoluteString, forHTTPHeaderField: "Referer")
            query.setValue(csrfToken, forHTTPHeaderField: "X-CSRFToken")
            query.httpBody = Data(#"{"query":"query { userStatus { isSignedIn } }"}"#.utf8)
            request = query
        case .nowcoder: request = URLRequest(url: origin.appending(path: "acm/contest/vip-index"))
        case .atcoder: request = URLRequest(url: origin.appending(path: "contests/"))
        case .luogu: request = URLRequest(url: origin.appending(path: "contest/list"))
        case .codeforces, .cses: throw URLError(.unsupportedURL)
        }
        let data = try await read(request)
        guard let signedIn = RegistrationEvidence.signedIn(platform, data: data)
        else { throw URLError(.cannotParseResponse) }
        return signedIn
    }

    private func lookupURL(for contest: Contest) -> URL? {
        guard let slug = platform.contestSlug(for: contest.url) else { return nil }
        let origin = platform.registrationOrigin
        switch platform {
        case .nowcoder: return NowCoderContestPage.url(for: contest)
        case .leetcode: return origin.appending(path: "contest/api/info/\(slug)/")
        case .luogu: return origin.appending(path: "contest/\(slug)")
        case .atcoder: return origin.appending(path: "contests/\(slug)")
        case .codeforces, .cses: return nil
        }
    }

    private func read(_ input: URLRequest) async throws -> Data {
        var request = input
        if platform == .luogu { request.setValue("content-only", forHTTPHeaderField: "x-lentille-request") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200
        else { throw URLError(.badServerResponse) }
        return data
    }
}

private final class RegistrationNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

enum RegistrationEvidence {
    private struct LeetCodeAccount: Decodable {
        struct Body: Decodable {
            struct Status: Decodable { let isSignedIn: Bool }
            let userStatus: Status
        }
        let data: Body
    }

    private struct LeetCodeContest: Decodable {
        struct Event: Decodable { let title_slug: String }
        let contest: Event
        let registered: Bool
    }

    private struct LuoguPage: Decodable {
        struct User: Decodable { let uid: Int }
        struct Body: Decodable {
            struct Event: Decodable { let id: Int }
            let contest: Event?
            let joined: Int?
        }
        let template: String
        let status: Int
        let user: User?
        let data: Body
    }

    static func signedIn(_ platform: Platform, data: Data) -> Bool? {
        let text = String(decoding: data, as: UTF8.self)
        switch platform {
        case .nowcoder: return NowCoderContestPage.loginState(in: text)
        case .atcoder: return atCoderHandle(in: text).map { !$0.isEmpty }
        case .leetcode:
            return (try? JSONDecoder().decode(LeetCodeAccount.self, from: data))?.data.userStatus.isSignedIn
        case .luogu:
            guard let page = try? JSONDecoder().decode(LuoguPage.self, from: data),
                  page.status == 200, page.template == "contest.list" else { return nil }
            return (page.user?.uid ?? 0) > 0
        case .codeforces, .cses: return nil
        }
    }

    static func registered(_ event: Contest, data: Data) -> Bool? {
        guard let slug = event.platform.contestSlug(for: event.url) else { return nil }
        switch event.platform {
        case .nowcoder:
            return NowCoderContestPage(html: String(decoding: data, as: UTF8.self))?.confirmsRegistration(for: event)
        case .leetcode:
            guard let info = try? JSONDecoder().decode(LeetCodeContest.self, from: data),
                  info.contest.title_slug == slug else { return nil }
            return info.registered
        case .luogu:
            guard let page = try? JSONDecoder().decode(LuoguPage.self, from: data),
                  page.status == 200, page.template == "contest.show", (page.user?.uid ?? 0) > 0,
                  page.data.contest?.id == Int(slug), let joined = page.data.joined
            else { return nil }
            return joined & 1 != 0 // The official contest page uses bit 1 for JOINED.
        case .atcoder:
            return atCoderRegistration(in: String(decoding: data, as: UTF8.self), slug: slug)
        case .codeforces, .cses:
            return nil
        }
    }

    private static func atCoderHandle(in html: String) -> String? {
        capture(#"\bvar\s+userScreenName\s*=\s*"([^"]*)"\s*;"#, in: html)
    }

    private static func atCoderRegistration(in html: String, slug: String) -> Bool? {
        guard let handle = atCoderHandle(in: html), !handle.isEmpty else { return nil }
        let prefix = "/contests/" + NSRegularExpression.escapedPattern(for: slug) + "/"
        let pattern = #"<form\b[^>]*\baction\s*=\s*["'](?:https://atcoder\.jp)?"# + prefix +
            #"(register|unregister|cancel_registration)["'][^>]*>([\s\S]*?)</form>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        else { return nil }

        var canRegister = false
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let action = Range(match.range(at: 1), in: html), let content = Range(match.range(at: 2), in: html)
            else { continue }
            let form = String(html[content])
            if html[action].lowercased() != "register" || form.range(
                of: #"取消报名|Cancel\s+Registration|Unregister|参加登録を取り消|参加登録をキャンセル"#,
                options: [.regularExpression, .caseInsensitive]
            ) != nil {
                return true
            }
            canRegister = true
        }
        return canRegister ? false : nil
    }

    static func codeforcesHandle(in html: String) -> String? {
        guard let logout = html.range(of: #"href\s*=\s*["']/logout(?:[?"'])"#, options: .regularExpression)
        else { return nil }
        let beforeLogout = String(html[..<logout.lowerBound])
        return capture(#"href\s*=\s*["']/profile/([a-zA-Z0-9_.-]+)["'][^>]*>[^<]*</a>\s*(?:&nbsp;|\||\s|</span>)*<a\b[^>]*$"#,
                       in: beforeLogout)
    }

    static func codeforcesRegistered(in tables: String, handle: String) -> Bool {
        let profile = NSRegularExpression.escapedPattern(for: handle)
        return tables.range(of: #"href\s*=\s*["']/profile/"# + profile + #"["']"#,
                            options: [.caseInsensitive, .regularExpression]) != nil
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}

// Codeforces serves its account and registrant pages through the normal browser flow.
@MainActor
private final class CodeforcesRegistrationReader: NSObject, WKNavigationDelegate {
    private let browser: WKWebView
    private var pending: CheckedContinuation<Void, Error>?
    private var requestedURL: URL?
    private var navigation: WKNavigation?
    private var timeout: Task<Void, Never>?

    init(dataStore: WKWebsiteDataStore) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        browser = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        browser.navigationDelegate = self
    }

    func registeredContests(_ contests: [Contest]) async throws -> Set<String>? {
        let origin = Platform.codeforces.registrationOrigin
        try await open(origin.appending(path: "contests"))
        let header = try await browser.evaluateJavaScript(
            "document.querySelector('#header .lang-chooser')?.innerHTML ?? ''"
        ) as? String ?? ""
        guard let handle = RegistrationEvidence.codeforcesHandle(in: header) else {
            if header.range(of: #"href\s*=\s*["']/enter(?:[?"'])"#, options: .regularExpression) != nil { return nil }
            throw URLError(.cannotParseResponse)
        }

        var registered: Set<String> = []
        var checked = 0
        for contest in contests {
            try Task.checkCancellation()
            guard let slug = Platform.codeforces.contestSlug(for: contest.url),
                  let id = Int(slug), id > 0 else { continue }
            do {
                try await open(origin.appending(path: "contestRegistrants/\(id)/friends/true"))
                let rows = try await browser.evaluateJavaScript("""
                    Array.from(document.querySelectorAll('#pageContent table tr')).filter(row =>
                        /^\\s*\\d+\\s*$/.test(row.cells[0]?.textContent ?? '')
                    ).map(row => row.outerHTML).join('')
                    """) as? String ?? ""
                checked += 1
                if RegistrationEvidence.codeforcesRegistered(in: rows, handle: handle) {
                    registered.insert(contest.id)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        if !contests.isEmpty && checked == 0 { throw URLError(.cannotParseResponse) }
        return registered
    }

    private func open(_ url: URL) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                requestedURL = url
                navigation = browser.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(12)) } catch { return }
                    self?.complete(.failure(URLError(.timedOut)))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(.failure(CancellationError())) }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.request.httpMethod == "GET", let url = action.request.url,
              url.scheme == "https", url.host == Platform.codeforces.registrationOrigin.host,
              url.port == nil, url.user == nil, url.password == nil else { return .cancel }
        return .allow
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode != 200 {
            complete(.failure(URLError(.badServerResponse)))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard self.navigation === navigation, let url = webView.url, let requestedURL else { return }
        let path = requestedURL.path
        guard url.host == requestedURL.host,
              url.path == path || url.path.hasPrefix(path + "/page/") else {
            complete(.failure(URLError(.cannotParseResponse)))
            return
        }
        complete(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { complete(.failure(error)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { complete(.failure(error)) }
    }

    private func complete(_ result: Result<Void, Error>) {
        guard let continuation = pending else { return }
        pending = nil
        requestedURL = nil
        navigation = nil
        timeout?.cancel()
        timeout = nil
        if case .failure = result { browser.stopLoading() }
        continuation.resume(with: result)
    }
}
