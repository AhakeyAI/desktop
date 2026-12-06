import Foundation

@MainActor
final class CloudAccountManager: ObservableObject {
    static let shared = CloudAccountManager()

    @Published var phone = ""
    @Published var password = ""
    @Published var rememberPassword = false
    @Published var couponCode = ""
    @Published private(set) var isLoggedIn = false
    @Published private(set) var isBusy = false
    @Published private(set) var profile: [String: Any]?
    @Published private(set) var paymentOrder: CloudPaymentOrder?
    @Published private(set) var statusMessage = NSLocalizedString("尚未登录。", comment: "")
    @Published var alertMessage: String?
    @Published private(set) var loginRequestID: UUID?

    private let defaults: UserDefaults
    private let session: URLSession
    private let optimizer: AhaTypeTextOptimizer

    private let fallbackAPIBase = "https://956798.xyz/prod-api"
    private let tokenKey = "lab.jawa.ahakeyconfig.cloud.accessToken"
    private let rememberKey = "lab.jawa.ahakeyconfig.cloud.remember"
    private let phoneKey = "lab.jawa.ahakeyconfig.cloud.phone"
    private let passwordKey = "lab.jawa.ahakeyconfig.cloud.password"

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, optimizer: AhaTypeTextOptimizer? = nil) {
        self.defaults = defaults
        self.session = session
        self.optimizer = optimizer ?? .shared
        rememberPassword = defaults.bool(forKey: rememberKey)
        phone = defaults.string(forKey: phoneKey) ?? ""
        if rememberPassword {
            password = defaults.string(forKey: passwordKey) ?? ""
        }
        isLoggedIn = !accessToken.isEmpty
        if isLoggedIn {
            statusMessage = NSLocalizedString("已登录，等待刷新用户信息。", comment: "")
        }
    }

    func login() {
        authenticate(path: "api/v1/auth/login", successMessage: NSLocalizedString("登录成功。", comment: ""), fallbackError: NSLocalizedString("登录失败。", comment: ""))
    }

    func register() {
        authenticate(path: "api/v1/auth/register", successMessage: NSLocalizedString("注册成功。", comment: ""), fallbackError: NSLocalizedString("注册失败。", comment: ""))
    }

    func logout() {
        defaults.removeObject(forKey: tokenKey)
        optimizer.clearSessionKeepToggle()
        profile = nil
        isLoggedIn = false
        statusMessage = NSLocalizedString("已退出登录。", comment: "")
    }

    func prepareForRelogin() {
        defaults.removeObject(forKey: tokenKey)
        optimizer.clearSessionKeepToggle()
        paymentOrder = nil
        alertMessage = nil
        profile = nil
        isLoggedIn = false
        statusMessage = NSLocalizedString("请输入账号密码重新登录。", comment: "")
    }

    func requireLogin(ifTokenMatches token: String? = nil) {
        if let token, !accessToken.isEmpty, accessToken != token { return }
        prepareForRelogin()
        statusMessage = NSLocalizedString("登录已失效，请重新登录。", comment: "")
        loginRequestID = UUID()
    }

    /// 云端判定登录态失效时清掉本地会话，避免界面继续显示「已登录」而实际请求全部失败。
    /// 只在失效的仍是当前 Token 时生效，防止旧请求晚到把刚重新登录的会话踢掉。
    func expireSession(token: String) {
        guard !token.isEmpty, token == accessToken else { return }
        requireLogin(ifTokenMatches: token)
        statusMessage = NSLocalizedString("登录已过期，请重新登录。", comment: "")
    }

    private func expireSessionIfNeeded(_ error: Error, token: String) {
        guard (error as? CloudAccountError)?.statusCode == 401 else { return }
        expireSession(token: token)
    }

    func refreshProfile(showAlertOnFailure: Bool = true) {
        guard !accessToken.isEmpty else {
            logout()
            return
        }
        isBusy = true
        statusMessage = NSLocalizedString("正在刷新用户信息…", comment: "")
        let token = accessToken
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            do {
                let object = try await request(path: "api/v1/auth/users/me", method: "GET", body: nil, authorized: true, token: token)
                let data = try payloadData(from: object, fallbackError: NSLocalizedString("获取用户信息失败", comment: ""))
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    self.applyProfile(data)
                    self.statusMessage = NSLocalizedString("用户信息已刷新。", comment: "")
                }
            } catch {
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    guard self.isLoggedIn else { return }
                    if showAlertOnFailure {
                        self.alertMessage = error.localizedDescription
                        self.statusMessage = NSLocalizedString("刷新失败。", comment: "")
                    } else {
                        self.statusMessage = NSLocalizedString("已登录，用户信息稍后可刷新。", comment: "")
                    }
                    self.expireSessionIfNeeded(error, token: token)
                }
            }
        }
    }

    func redeemCoupon() {
        let code = couponCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            alertMessage = NSLocalizedString("请输入兑换码。", comment: "")
            return
        }
        isBusy = true
        statusMessage = NSLocalizedString("正在兑换免费券…", comment: "")
        let token = accessToken
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            do {
                let object = try await request(path: "api/v1/coupon/redeem", method: "POST", body: ["code": code], authorized: true, token: token)
                let data = try payloadData(from: object, fallbackError: NSLocalizedString("兑换失败", comment: ""))
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    self.couponCode = ""
                    self.applyProfile(data)
                    self.statusMessage = NSLocalizedString("兑换成功。", comment: "")
                    self.alertMessage = NSLocalizedString("免费券已生效。", comment: "")
                }
            } catch {
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    self.alertMessage = error.localizedDescription
                    self.statusMessage = NSLocalizedString("兑换失败。", comment: "")
                    self.expireSessionIfNeeded(error, token: token)
                }
            }
        }
    }

    func createWechatOrder(plan: CloudRechargePlan) {
        guard isLoggedIn else {
            alertMessage = NSLocalizedString("请先登录后再充值。", comment: "")
            return
        }
        isBusy = true
        statusMessage = NSLocalizedString("正在创建微信支付订单…", comment: "")
        let token = accessToken
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            do {
                let object = try await request(
                    path: "api/v1/payment/wechat/native",
                    method: "POST",
                    body: ["plan": plan.rawValue, "description": plan.orderDescription],
                    authorized: true, token: token
                )
                let data = try payloadData(from: object, fallbackError: NSLocalizedString("创建支付订单失败", comment: ""))
                let codeURL = firstString(in: data, keys: ["code_url", "codeUrl"])
                let h5URL = firstString(in: data, keys: ["h5_url", "h5Url", "mweb_url", "mwebUrl"])
                let outTradeNo = firstString(in: data, keys: ["out_trade_no", "outTradeNo"])
                guard !outTradeNo.isEmpty else { throw CloudAccountError(NSLocalizedString("云端未返回订单号，无法查询支付状态。", comment: "")) }
                guard !codeURL.isEmpty || !h5URL.isEmpty else { throw CloudAccountError(NSLocalizedString("云端未返回可支付链接。", comment: "")) }
                let amountFen = firstInt(in: data, keys: ["amount_fen", "amountFen"])
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    self.paymentOrder = CloudPaymentOrder(
                        plan: plan,
                        amountFen: amountFen,
                        outTradeNo: outTradeNo,
                        codeURL: codeURL,
                        h5URL: h5URL,
                        status: "pending"
                    )
                    self.statusMessage = NSLocalizedString("订单已创建，请使用微信扫码支付。", comment: "")
                    self.pollPaymentStatus(outTradeNo: outTradeNo)
                }
            } catch {
                await MainActor.run {
                    guard token == self.accessToken else { return }
                    self.alertMessage = error.localizedDescription
                    self.statusMessage = NSLocalizedString("创建支付订单失败。", comment: "")
                    self.expireSessionIfNeeded(error, token: token)
                }
            }
        }
    }

    func clearPaymentOrder() {
        paymentOrder = nil
        statusMessage = NSLocalizedString("已关闭支付订单。", comment: "")
    }

    func refreshCurrentPaymentOrder() {
        guard let order = paymentOrder else {
            refreshProfile()
            return
        }
        isBusy = true
        statusMessage = NSLocalizedString("正在查询订单状态…", comment: "")
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            do {
                let status = try await fetchPaymentStatus(outTradeNo: order.outTradeNo)
                await MainActor.run {
                    _ = self.applyPaymentStatus(status, outTradeNo: order.outTradeNo, notifyPending: true)
                }
            } catch {
                await MainActor.run {
                    self.alertMessage = error.localizedDescription
                    self.statusMessage = NSLocalizedString("订单状态查询失败。", comment: "")
                }
            }
        }
    }

    var profileSummary: String {
        guard let profile else { return isLoggedIn ? NSLocalizedString("已登录，点击刷新获取用户信息。", comment: "") : NSLocalizedString("登录后可启用 AhaType 云端整理。", comment: "") }
        let phone = stringValue(profile["phone"])
        let validUntil = stringValue(profile["token_valid_until"])
        return [
            phone.isEmpty ? "" : String(format: NSLocalizedString("手机号：%@", comment: ""), phone),
            validUntil.isEmpty ? NSLocalizedString("权益有效期：无", comment: "") : String(format: NSLocalizedString("权益有效期：%@", comment: ""), validUntil),
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func quotaText(_ period: String) -> String {
        guard let profile else { return NSLocalizedString("暂无", comment: "") }
        let used = intValue(profile["used_\(period)"])
        let limit = intValue(profile["limit_\(period)"])
        if limit <= 0 {
            return used > 0 ? String(format: NSLocalizedString("已用 %d · 无上限", comment: ""), used) : NSLocalizedString("暂无", comment: "")
        }
        return "\(used) / \(limit)"
    }

    func priceText(for plan: CloudRechargePlan) -> String {
        let fallback = plan.fallbackAmountFen
        guard let prices = (profile?["policy"] as? [String: Any])?["recharge_prices_fen"] as? [String: Any] else {
            return formatFen(fallback)
        }
        let amount = intValue(prices[plan.rawValue])
        return formatFen(amount > 0 ? amount : fallback)
    }

    private func pollPaymentStatus(outTradeNo: String) {
        Task {
            let deadline = Date().addingTimeInterval(180)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if self.paymentOrder?.outTradeNo != outTradeNo { return }
                do {
                    let status = try await fetchPaymentStatus(outTradeNo: outTradeNo)
                    let finished = await MainActor.run {
                        self.applyPaymentStatus(status, outTradeNo: outTradeNo, notifyPending: false)
                    }
                    if finished {
                        return
                    }
                } catch {
                    // 轮询中允许单次失败，避免网络抖动中断支付流程。
                    continue
                }
            }
            await MainActor.run {
                if self.paymentOrder?.outTradeNo == outTradeNo {
                    self.statusMessage = NSLocalizedString("等待支付超时，可稍后刷新用户信息确认到账。", comment: "")
                }
            }
        }
    }

    private func fetchPaymentStatus(outTradeNo: String) async throws -> String {
        let encoded = outTradeNo.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? outTradeNo
        let path = "api/v1/payment/wechat/order-status?outTradeNo=\(encoded)"
        let object = try await request(path: path, method: "GET", body: nil, authorized: true)
        let data = try payloadData(from: object, fallbackError: NSLocalizedString("查询订单状态失败", comment: ""))
        return normalizedPaymentStatus(from: data)
    }

    @discardableResult
    private func applyPaymentStatus(_ status: String, outTradeNo: String, notifyPending: Bool) -> Bool {
        let normalized = status.isEmpty ? "pending" : status
        if var order = paymentOrder, order.outTradeNo == outTradeNo {
            order.status = normalized
            paymentOrder = order
        }
        if isPaidPaymentStatus(normalized) {
            statusMessage = NSLocalizedString("充值成功，正在刷新额度。", comment: "")
            paymentOrder = nil
            refreshProfile()
            return true
        }
        if isFailedPaymentStatus(normalized) {
            statusMessage = NSLocalizedString("订单支付失败。", comment: "")
            alertMessage = NSLocalizedString("订单已标记为失败，请重新发起充值。", comment: "")
            return true
        }
        statusMessage = NSLocalizedString("订单尚未到账，请稍后再刷新。", comment: "")
        if notifyPending {
            alertMessage = NSLocalizedString("当前订单仍未到账，请确认微信支付已完成后再刷新。", comment: "")
        }
        return false
    }

    private func authenticate(path: String, successMessage: String, fallbackError: String) {
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !password.isEmpty else {
            alertMessage = NSLocalizedString("请输入手机号和密码。", comment: "")
            return
        }
        isBusy = true
        statusMessage = NSLocalizedString("正在请求云端账号…", comment: "")
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            do {
                let object = try await request(path: path, method: "POST", body: ["phone": p, "password": password], authorized: false)
                let data = try payloadData(from: object, fallbackError: fallbackError)
                let token = firstString(in: data, keys: ["access_token", "token"])
                guard !token.isEmpty else { throw CloudAccountError(NSLocalizedString("云端未返回 access_token。", comment: "")) }
                await MainActor.run {
                    self.saveLogin(token: token, authData: data)
                    self.statusMessage = successMessage
                }
                await MainActor.run {
                    self.refreshProfile(showAlertOnFailure: false)
                }
            } catch {
                await MainActor.run {
                    self.alertMessage = error.localizedDescription
                    self.statusMessage = NSLocalizedString("账号请求失败。", comment: "")
                }
            }
        }
    }

    private func saveLogin(token: String, authData: [String: Any] = [:]) {
        let defaults = self.defaults
        defaults.set(token, forKey: tokenKey)
        defaults.set(rememberPassword, forKey: rememberKey)
        defaults.set(phone.trimmingCharacters(in: .whitespacesAndNewlines), forKey: phoneKey)
        if rememberPassword {
            defaults.set(password, forKey: passwordKey)
        } else {
            defaults.removeObject(forKey: passwordKey)
        }
        optimizer.patchCloudToken(token)
        seedLocalProfile(authData: authData)
        isLoggedIn = true
    }

    private func applyProfile(_ profile: [String: Any]) {
        let normalized = Self.normalizedProfile(profile)
        self.profile = normalized
        isLoggedIn = true
        optimizer.patchCloudToken(accessToken)
        optimizer.setUserProfile(normalized)
    }

    private func seedLocalProfile(authData: [String: Any]) {
        var profile = Self.normalizedProfile(authData)
        let phoneValue = firstString(in: authData, keys: ["phone", "mobile", "username"])
        profile["phone"] = phoneValue.isEmpty ? phone.trimmingCharacters(in: .whitespacesAndNewlines) : phoneValue
        let userID = firstString(in: authData, keys: ["id", "user_id", "userId"])
        if !userID.isEmpty {
            profile["user_id"] = userID
            profile["id"] = userID
        }
        profile["limit_daily"] = firstInt(in: authData, keys: ["limit_daily", "limitDaily"])
        profile["limit_weekly"] = firstInt(in: authData, keys: ["limit_weekly", "limitWeekly"])
        profile["limit_monthly"] = firstInt(in: authData, keys: ["limit_monthly", "limitMonthly"])
        profile["used_daily"] = firstInt(in: authData, keys: ["used_daily", "usedDaily"])
        profile["used_weekly"] = firstInt(in: authData, keys: ["used_weekly", "usedWeekly"])
        profile["used_monthly"] = firstInt(in: authData, keys: ["used_monthly", "usedMonthly"])
        self.profile = profile
        optimizer.setUserProfile(profile)
    }

    /// 只透传服务端的权益字段；`token_valid_until` 为空时保持为空，
    /// 不能用登录 JWT 的 exp 推算，否则会把会话有效期误显示成订阅权益到期时间。
    nonisolated static func normalizedProfile(_ raw: [String: Any]) -> [String: Any] {
        var profile = raw
        let aliases: [(String, String)] = [
            ("id", "userId"),
            ("user_id", "userId"),
            ("token_valid_until", "tokenValidUntil"),
            ("limit_daily", "limitDaily"),
            ("limit_weekly", "limitWeekly"),
            ("limit_monthly", "limitMonthly"),
            ("used_daily", "usedDaily"),
            ("used_weekly", "usedWeekly"),
            ("used_monthly", "usedMonthly"),
        ]
        for (snake, camel) in aliases where profile[snake] == nil {
            if let value = raw[camel] {
                profile[snake] = value
            }
        }
        if var policy = profile["policy"] as? [String: Any] {
            let policyAliases: [(String, String)] = [
                ("recharge_prices_fen", "rechargePricesFen"),
                ("default_limit_daily", "defaultLimitDaily"),
                ("default_limit_weekly", "defaultLimitWeekly"),
                ("default_limit_monthly", "defaultLimitMonthly"),
                ("enable_daily", "enableDaily"),
                ("enable_weekly", "enableWeekly"),
                ("enable_monthly", "enableMonthly"),
            ]
            for (snake, camel) in policyAliases where policy[snake] == nil {
                if let value = policy[camel] {
                    policy[snake] = value
                }
            }
            profile["policy"] = policy
        }
        return profile
    }

    private func request(path: String, method: String, body: [String: Any]?, authorized: Bool, token: String? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "\(apiBase)/\(path)") else {
            throw CloudAccountError(NSLocalizedString("云端地址无效。", comment: ""))
        }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let requestToken = token ?? accessToken
        if authorized {
            guard !requestToken.isEmpty else {
                requireLogin()
                throw CloudAccountError(NSLocalizedString("请先登录。", comment: ""), statusCode: 401)
            }
            request.setValue("Bearer \(requestToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudAccountError(networkMessage(for: error))
        }
        if authorized, requestToken != accessToken { throw URLError(.cancelled) }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if authorized, (CloudAuthenticationFailure.matches(status: statusCode,
            code: object.map { intValue($0["code"]) }, message: object.map { responseMessage($0) } ?? "") || AhaTypeCloudSession.isExpired(httpStatus: statusCode, object: object)) {
            requireLogin(ifTokenMatches: requestToken)
            throw CloudAccountError(NSLocalizedString("登录已失效，请重新登录。", comment: ""), statusCode: 401)
        }
        guard let object else { throw CloudAccountError(NSLocalizedString("服务器返回非 JSON。", comment: ""), statusCode: statusCode) }
        if statusCode != 200 {
            throw CloudAccountError(responseMessage(object).isEmpty ? String(format: NSLocalizedString("请求失败（HTTP %d）。", comment: ""), statusCode) : responseMessage(object), statusCode: statusCode)
        }
        return object
    }

    private func payloadData(from object: [String: Any], fallbackError: String) throws -> [String: Any] {
        let code = intValue(object["code"])
        guard code == 0 || code == 200 else {
            let msg = responseMessage(object)
            throw CloudAccountError(msg.isEmpty ? fallbackError : msg)
        }
        return object["data"] as? [String: Any] ?? [:]
    }

    private var accessToken: String {
        defaults.string(forKey: tokenKey) ?? ""
    }

    private var apiBase: String {
        for key in ["VIBE_TYPELESS_API_BASE", "VIBE_API_BASE"] {
            let v = normalizeAPIBase(ProcessInfo.processInfo.environment[key] ?? "")
            if !v.isEmpty { return v }
        }
        return normalizeAPIBase(fallbackAPIBase)
    }

    private func normalizeAPIBase(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        if !value.isEmpty, !value.contains("://") {
            value = "https://\(value)"
        }
        return value
    }

    private func stringValue(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    private func firstString(in object: [String: Any], keys: [String]) -> String {
        for key in keys {
            let value = stringValue(object[key]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return ""
    }

    private func firstInt(in object: [String: Any], keys: [String]) -> Int {
        for key in keys {
            let value = intValue(object[key])
            if value != 0 { return value }
        }
        return 0
    }

    private func normalizedPaymentStatus(from data: [String: Any]) -> String {
        firstString(in: data, keys: ["status", "tradeState", "trade_state", "payStatus", "pay_status", "orderStatus", "order_status"])
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
    }

    private func isPaidPaymentStatus(_ status: String) -> Bool {
        let normalized = status.lowercased().replacingOccurrences(of: "-", with: "_")
        return [
            "paid",
            "success",
            "succeeded",
            "complete",
            "completed",
            "pay_success",
            "trade_success",
            "wechat_success",
            "finished",
            "done",
            "1",
        ].contains(normalized)
    }

    private func isFailedPaymentStatus(_ status: String) -> Bool {
        let normalized = status.lowercased().replacingOccurrences(of: "-", with: "_")
        return [
            "failed",
            "failure",
            "fail",
            "closed",
            "cancelled",
            "canceled",
            "expired",
            "timeout",
            "trade_closed",
            "pay_error",
            "2",
        ].contains(normalized)
    }

    private func responseMessage(_ object: [String: Any]) -> String {
        firstString(in: object, keys: ["errorMsg", "msg", "message", "error"])
    }

    private func intValue(_ value: Any?) -> Int {
        switch value {
        case let int as Int: return int
        case let number as NSNumber: return number.intValue
        case let string as String: return Int(string) ?? 0
        default: return 0
        }
    }

    private func formatFen(_ fen: Int) -> String {
        String(format: NSLocalizedString("%.2f 元", comment: ""), Double(max(0, fen)) / 100.0)
    }

    private func networkMessage(for error: Error) -> String {
        guard let urlError = error as? URLError else {
            return String(format: NSLocalizedString("云端连接失败：%@", comment: ""), error.localizedDescription)
        }
        switch urlError.code {
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
            return NSLocalizedString("云端连接失败：TLS/SSL 校验未通过，请检查系统时间、网络代理/证书，或确认云端 HTTPS 证书配置正常。", comment: "")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .networkConnectionLost, .timedOut:
            return NSLocalizedString("云端连接失败：当前网络无法访问 AhaType 服务，请检查网络后重试。", comment: "")
        default:
            return String(format: NSLocalizedString("云端连接失败：%@", comment: ""), urlError.localizedDescription)
        }
    }
}

/// 云端对失效 Token 返回 HTTP 200 + `{"code":500,"msg":"未登录或Token无效","data":401}`，
/// 只看 HTTP 状态码会漏判，必须同时识别业务层的 401。
enum AhaTypeCloudSession {
    static func isExpired(httpStatus: Int, object: [String: Any]?) -> Bool {
        if httpStatus == 401 { return true }
        guard let object else { return false }
        return code(object["code"]) == 401 || code(object["data"]) == 401
    }

    private static func code(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            return number.intValue
        case let string as String:
            return Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            return nil
        }
    }
}

struct CloudAccountError: LocalizedError {
    let message: String
    let statusCode: Int?

    init(_ message: String, statusCode: Int? = nil) {
        self.message = message
        self.statusCode = statusCode
    }

    var errorDescription: String? { message }
}

enum CloudRechargePlan: String, CaseIterable, Identifiable {
    case monthly
    case quarterly
    case yearly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monthly: return NSLocalizedString("按月订阅", comment: "")
        case .quarterly: return NSLocalizedString("按季订阅", comment: "")
        case .yearly: return NSLocalizedString("按年订阅", comment: "")
        }
    }

    var subtitle: String {
        switch self {
        case .monthly: return NSLocalizedString("30 天", comment: "")
        case .quarterly: return NSLocalizedString("90 天", comment: "")
        case .yearly: return NSLocalizedString("365 天", comment: "")
        }
    }

    var orderDescription: String {
        switch self {
        case .monthly: return NSLocalizedString("包月充值", comment: "")
        case .quarterly: return NSLocalizedString("包季充值", comment: "")
        case .yearly: return NSLocalizedString("包年充值", comment: "")
        }
    }

    var fallbackAmountFen: Int {
        switch self {
        case .monthly: return 100
        case .quarterly: return 270
        case .yearly: return 999
        }
    }
}

struct CloudPaymentOrder: Equatable {
    let plan: CloudRechargePlan
    let amountFen: Int
    let outTradeNo: String
    let codeURL: String
    let h5URL: String
    var status: String

    var paymentURL: String {
        codeURL.isEmpty ? h5URL : codeURL
    }

    var amountText: String {
        String(format: NSLocalizedString("%.2f 元", comment: ""), Double(max(0, amountFen)) / 100.0)
    }
}
