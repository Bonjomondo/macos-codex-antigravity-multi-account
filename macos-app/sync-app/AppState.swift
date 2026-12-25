import Cocoa
import Foundation
import UserNotifications

// MARK: - CLI Bridge

final class CLIRunner: Sendable {
    let home: String
    let codexBin: String
    let agyBin: String
    let switcherBin: String

    init() {
        self.home = FileManager.default.homeDirectoryForCurrentUser.path
        self.codexBin = "\(home)/.ai-profiles/bin/codex-profile"
        self.agyBin = "\(home)/.ai-profiles/bin/agy-profile"
        self.switcherBin = "\(home)/.ai-profiles/bin/ai-switcher"
    }

    private func cleanEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.gemini/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        for k in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
                  "http_proxy", "https_proxy", "all_proxy", "no_proxy"] {
            env.removeValue(forKey: k)
        }
        for k in ["SSL_CERT_FILE", "CURL_CA_BUNDLE", "NODE_EXTRA_CA_CERTS",
                  "REQUESTS_CA_BUNDLE", "AWS_CA_BUNDLE", "GIT_SSL_CAINFO",
                  "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH", "PIP_CERT", "npm_config_cafile"] {
            if let v = env[k], v.contains("proxy_cert") || !FileManager.default.fileExists(atPath: v) {
                env.removeValue(forKey: k)
            }
        }
        return env
    }

    func run(_ bin: String, args: [String]) -> (code: Int32, out: String, err: String) {
        guard FileManager.default.isExecutableFile(atPath: bin) else {
            return (127, "", "未找到可执行文件：\(bin)")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = args
        proc.environment = cleanEnv()

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (1, "", error.localizedDescription)
        }
    }

    func lastErrorLine(_ err: String, fallbackCode: Int32) -> String {
        let trimmed = err.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "exit \(fallbackCode)" }
        let line = trimmed.components(separatedBy: .newlines).last ?? trimmed
        return line.replacingOccurrences(of: "ERROR: ", with: "")
    }
}

// MARK: - App State

@MainActor
final class AppState: ObservableObject {
    let profileId = "2"
    let cli = CLIRunner()
    private let worker = DispatchQueue(label: "local.ai-profiles.worker", qos: .userInitiated)
    private let quotaWorker = DispatchQueue(label: "local.ai-profiles.quota", qos: .utility)

    @Published var settings = SwitcherSettings()
    @Published var route: PopoverRoute = .home

    // Dual-Launch state
    @Published var codexDual: CodexDualStatus?
    @Published var agyDual: AgyDualStatus?
    @Published var codexDualError: String?
    @Published var agyDualError: String?
    @Published var dualUsage: DualUsageCache?

    // Switcher state
    @Published var switcherStatus: SwitcherStatusResponse?
    @Published var switcherError: String?

    // Busy & feedback state
    @Published var isBusy = false
    @Published var isRefreshingQuotas = false
    @Published var isAddingAccount = false
    @Published var statusMessage = "就绪"
    @Published var bannerError: String?
    @Published var launchAtLogin = false

    // Notification deduplication
    private var lastNotifiedPercent: [String: Int] = [:]
    private var lastQuotaFetchDate: Date?

    var onVisualStateChanged: (() -> Void)?

    var mode: AppMode { settings.appMode }

    var codexAccounts: [SwitcherAccount] {
        (switcherStatus?.accounts ?? []).filter { $0.provider == "codex" }
    }

    var agyAccounts: [SwitcherAccount] {
        (switcherStatus?.accounts ?? []).filter { $0.provider == "antigravity" }
    }

    var dualTotalPending: Int {
        let c = (codexDual?.p2s_total ?? 0) + (codexDual?.s2p_total ?? 0)
        let a = (agyDual?.p2s_total ?? 0) + (agyDual?.s2p_total ?? 0)
        return c + a
    }

    var dualHasActiveTask: Bool {
        let c = !(codexDual?.primary_active_tasks.isEmpty ?? true) || !(codexDual?.profile_active_tasks.isEmpty ?? true)
        let a = !(agyDual?.primary_active_tasks.isEmpty ?? true) || !(agyDual?.profile_active_tasks.isEmpty ?? true)
        return c || a
    }

    var activeMenuBarPercent: Int? {
        if mode == .switcher {
            if let acc = codexAccounts.first(where: { $0.is_active }), let u = acc.usage {
                return selectedPercent(for: u)
            }
            if let acc = agyAccounts.first(where: { $0.is_active }), let u = acc.usage {
                return selectedPercent(for: u)
            }
            return nil
        } else {
            if let u = dualUsage?.codex_primary {
                return selectedPercent(for: u)
            }
            if let u = dualUsage?.agy_primary {
                return selectedPercent(for: u)
            }
            return nil
        }
    }

    func selectedPercent(for usage: QuotaUsage) -> Int? {
        if settings.windowKind == .fiveHour, let h = usage.five_hour_remaining_percent {
            return h
        }
        return usage.remaining_percent
    }

    func timestamped(_ msg: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "[\(f.string(from: Date()))] \(msg)"
    }

    func refreshLaunchAtLoginStatus() {
        let plist = "\(cli.home)/Library/LaunchAgents/local.ai-profiles.sync-hud.plist"
        launchAtLogin = FileManager.default.fileExists(atPath: plist)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let agentPath = "\(cli.home)/Library/LaunchAgents/local.ai-profiles.sync-hud.plist"
        let binPath = "\(cli.home)/Applications/AI Profiles Sync.app/Contents/MacOS/AI Profiles Sync"
        let uid = getuid()
        let cliRef = cli
        worker.async { [weak self] in
            let fm = FileManager.default
            if enabled {
                let dir = (agentPath as NSString).deletingLastPathComponent
                try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let content = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                  <key>Label</key>
                  <string>local.ai-profiles.sync-hud</string>
                  <key>ProgramArguments</key>
                  <array>
                    <string>\(binPath)</string>
                  </array>
                  <key>RunAtLoad</key>
                  <true/>
                  <key>KeepAlive</key>
                  <false/>
                </dict>
                </plist>
                """
                try? content.write(toFile: agentPath, atomically: true, encoding: .utf8)
                _ = cliRef.run("/bin/launchctl", args: ["bootstrap", "gui/\(uid)", agentPath])
            } else {
                _ = cliRef.run("/bin/launchctl", args: ["bootout", "gui/\(uid)/local.ai-profiles.sync-hud"])
                try? fm.removeItem(atPath: agentPath)
            }
            DispatchQueue.main.async {
                self?.refreshLaunchAtLoginStatus()
            }
        }
    }

    // MARK: - Refresh

    func refreshAll(manual: Bool = false, includeQuotasIfStale: Bool = false) {
        if manual && !isBusy {
            statusMessage = "正在刷新状态…"
        }
        let pid = profileId
        let cliRef = cli
        worker.async { [weak self] in
            let decoder = JSONDecoder()

            // 1. Switcher status (always fast; also loads unified settings!)
            var swStatus: SwitcherStatusResponse?
            var swErr: String?
            let swRes = cliRef.run(cliRef.switcherBin, args: ["status"])
            if swRes.code == 0, let data = swRes.out.data(using: .utf8) {
                swStatus = try? decoder.decode(SwitcherStatusResponse.self, from: data)
                if swStatus == nil { swErr = "状态 JSON 解析失败" }
            } else {
                swErr = cliRef.lastErrorLine(swRes.err, fallbackCode: swRes.code)
            }

            // 2. Dual status
            var cxDual: CodexDualStatus?
            var cxErr: String?
            var agDual: AgyDualStatus?
            var agErr: String?
            var dUsage: DualUsageCache?

            let cxRes = cliRef.run(cliRef.codexBin, args: ["status", pid, "--json"])
            if cxRes.code == 0, let d = cxRes.out.data(using: .utf8) {
                cxDual = try? decoder.decode(CodexDualStatus.self, from: d)
                if cxDual == nil { cxErr = "JSON 解析失败" }
            } else {
                cxErr = cliRef.lastErrorLine(cxRes.err, fallbackCode: cxRes.code)
            }

            let agRes = cliRef.run(cliRef.agyBin, args: ["status", pid, "--json"])
            if agRes.code == 0, let d = agRes.out.data(using: .utf8) {
                agDual = try? decoder.decode(AgyDualStatus.self, from: d)
                if agDual == nil { agErr = "JSON 解析失败" }
            } else {
                agErr = cliRef.lastErrorLine(agRes.err, fallbackCode: agRes.code)
            }

            let duRes = cliRef.run(cliRef.switcherBin, args: ["dual-usage-cache"])
            if duRes.code == 0, let d = duRes.out.data(using: .utf8) {
                dUsage = try? decoder.decode(DualUsageCache.self, from: d)
            }

            DispatchQueue.main.async {
                guard let self = self else { return }
                if let sw = swStatus {
                    self.switcherStatus = sw
                    self.settings = sw.settings
                    self.switcherError = nil
                    self.checkLowUsageNotifications(sw: sw)
                } else {
                    self.switcherError = swErr
                }
                self.codexDual = cxDual
                self.codexDualError = cxErr
                self.agyDual = agDual
                self.agyDualError = agErr
                if let du = dUsage { self.dualUsage = du }

                if manual && !self.isBusy {
                    self.statusMessage = self.timestamped(self.mode == .dual ? "已刷新（待同步 \(self.dualTotalPending) 项）" : "账号状态已刷新")
                } else if self.statusMessage == "就绪" || self.statusMessage == "正在刷新状态…" {
                    self.statusMessage = self.timestamped(self.mode == .dual ? "双开模式 · 待同步 \(self.dualTotalPending) 项" : "切号模式 · \(self.codexAccounts.count + self.agyAccounts.count) 个账号")
                }
                self.onVisualStateChanged?()

                if includeQuotasIfStale {
                    let stale = self.lastQuotaFetchDate.map { Date().timeIntervalSince($0) > 60 } ?? true
                    if stale && !self.isRefreshingQuotas {
                        self.refreshQuotas()
                    }
                }
            }
        }
    }

    func refreshQuotas(force: Bool = false) {
        guard !isRefreshingQuotas else { return }
        if !force, let last = lastQuotaFetchDate, Date().timeIntervalSince(last) < 15 { return }
        isRefreshingQuotas = true
        lastQuotaFetchDate = Date()
        let curMode = mode
        let pid = profileId
        let cliRef = cli
        onVisualStateChanged?()

        quotaWorker.async { [weak self] in
            let decoder = JSONDecoder()
            if curMode == .dual {
                let res = cliRef.run(cliRef.switcherBin, args: ["usage", "--dual", "--profile", pid])
                let parsed = (res.code == 0) ? res.out.data(using: .utf8).flatMap { try? decoder.decode(DualUsageCache.self, from: $0) } : nil
                // Also refresh switcher vault cache silently so switching modes is instant
                let res2 = cliRef.run(cliRef.switcherBin, args: ["usage"])
                let sw = (res2.code == 0) ? res2.out.data(using: .utf8).flatMap { try? decoder.decode(SwitcherStatusResponse.self, from: $0) } : nil
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isRefreshingQuotas = false
                    if let p = parsed { self.dualUsage = p }
                    if let sw = sw {
                        self.switcherStatus = sw
                        self.checkLowUsageNotifications(sw: sw)
                    }
                    self.onVisualStateChanged?()
                }
            } else {
                let res = cliRef.run(cliRef.switcherBin, args: ["usage"])
                let sw = (res.code == 0) ? res.out.data(using: .utf8).flatMap { try? decoder.decode(SwitcherStatusResponse.self, from: $0) } : nil
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isRefreshingQuotas = false
                    if let sw = sw {
                        self.switcherStatus = sw
                        self.checkLowUsageNotifications(sw: sw)
                    }
                    self.onVisualStateChanged?()
                }
            }
        }
    }

    // MARK: - Settings Persistence

    func updateSetting(key: String, jsonValue: String) {
        let cliRef = cli
        worker.async { [weak self] in
            let res = cliRef.run(cliRef.switcherBin, args: ["settings", "--set", "\(key)=\(jsonValue)"])
            if res.code == 0, let data = res.out.data(using: .utf8),
               let updated = try? JSONDecoder().decode(SwitcherSettings.self, from: data) {
                DispatchQueue.main.async {
                    self?.settings = updated
                    self?.onVisualStateChanged?()
                }
            }
        }
    }

    // MARK: - Mode Switching

    func switchMode(to target: AppMode, syncBeforeSwitch: Bool, stopSecondary: Bool) {
        guard !isBusy else { return }
        isBusy = true
        bannerError = nil
        statusMessage = "正在切换到「\(target.title)」模式…"
        onVisualStateChanged?()
        let cliRef = cli
        let pid = profileId

        worker.async { [weak self] in
            var notes: [String] = []
            if target == .switcher {
                // 1. Seed existing accounts non-destructively so zero re-login needed
                let seedRes = cliRef.run(cliRef.switcherBin, args: ["seed", pid])
                if seedRes.code != 0 {
                    let msg = cliRef.lastErrorLine(seedRes.err, fallbackCode: seedRes.code)
                    DispatchQueue.main.async {
                        self?.isBusy = false
                        self?.bannerError = "导入现有账号失败：\(msg)"
                        self?.statusMessage = self?.timestamped("切换模式失败") ?? "失败"
                        self?.onVisualStateChanged?()
                    }
                    return
                }
                notes.append("已导入主副号凭据")

                // 2. Optional safe profile->primary sync before closing Profile 2
                if syncBeforeSwitch {
                    let cRes = cliRef.run(cliRef.codexBin, args: ["sync", pid, "--direction", "profile-to-primary", "--auto-restart"])
                    if cRes.code == 0 { notes.append("Codex副→主✓") } else { notes.append("Codex同步跳过") }
                    let aRes = cliRef.run(cliRef.agyBin, args: ["sync", pid, "--direction", "profile-to-primary", "--auto-restart"])
                    if aRes.code == 0 { notes.append("AGY副→主✓") } else { notes.append("AGY同步跳过") }
                }

                // 3. Optional stop Profile 2 windows (keeps ~/.codex-2 and ~/.ag-profile-2 untouched!)
                if stopSecondary {
                    _ = cliRef.run(cliRef.codexBin, args: ["stop", pid])
                    _ = cliRef.run(cliRef.agyBin, args: ["stop", pid])
                    notes.append("已关闭副号窗口")
                }
            }

            let mRes = cliRef.run(cliRef.switcherBin, args: ["mode", target.rawValue])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if mRes.code == 0 {
                    self.settings.appMode = target
                    self.route = .home
                    let suffix = notes.isEmpty ? "" : "（" + notes.joined(separator: " · ") + "）"
                    self.statusMessage = self.timestamped("已切换至「\(target.title)」模式\(suffix)")
                    self.refreshAll(includeQuotasIfStale: true)
                } else {
                    self.bannerError = cliRef.lastErrorLine(mRes.err, fallbackCode: mRes.code)
                }
                self.onVisualStateChanged?()
            }
        }
    }

    // MARK: - Switcher Actions

    func performAccountSwitch(to account: SwitcherAccount) {
        guard !isBusy else { return }
        isBusy = true
        bannerError = nil
        route = .home
        statusMessage = "正在切换到 \(account.preferredTitle)…"
        onVisualStateChanged?()
        let cliRef = cli

        worker.async { [weak self] in
            let res = cliRef.run(cliRef.switcherBin, args: ["switch", account.provider, account.id])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if res.code == 0 {
                    self.statusMessage = self.timestamped("✓ 已切换到 \(account.preferredTitle)")
                    self.refreshAll()
                    self.refreshQuotas(force: true)
                } else {
                    let msg = cliRef.lastErrorLine(res.err, fallbackCode: res.code)
                    self.bannerError = msg
                    self.statusMessage = self.timestamped("⚠️ 切换中止")
                    self.refreshAll()
                }
                self.onVisualStateChanged?()
            }
        }
    }

    func addAccountViaBrowser(provider: String) {
        guard !isAddingAccount else { return }
        isAddingAccount = true
        bannerError = nil
        statusMessage = "正在打开浏览器登录 \(provider == "codex" ? "Codex" : "Antigravity")…"
        onVisualStateChanged?()
        let cliRef = cli

        worker.async { [weak self] in
            let res = cliRef.run(cliRef.switcherBin, args: ["add", provider])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isAddingAccount = false
                if res.code == 0 {
                    self.statusMessage = self.timestamped("✓ 已添加新账号")
                    self.refreshAll()
                    self.refreshQuotas(force: true)
                } else {
                    self.bannerError = cliRef.lastErrorLine(res.err, fallbackCode: res.code)
                    self.statusMessage = self.timestamped("⚠️ 添加账号未完成")
                }
                self.onVisualStateChanged?()
            }
        }
    }

    func registerCurrent(provider: String) {
        guard !isBusy else { return }
        isBusy = true
        bannerError = nil
        let cliRef = cli
        worker.async { [weak self] in
            let res = cliRef.run(cliRef.switcherBin, args: ["register-current", provider])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if res.code == 0 {
                    self.statusMessage = self.timestamped("✓ 已登记当前 \(provider == "codex" ? "Codex" : "Antigravity") 登录")
                    self.refreshAll()
                    self.refreshQuotas(force: true)
                } else {
                    self.bannerError = cliRef.lastErrorLine(res.err, fallbackCode: res.code)
                }
                self.onVisualStateChanged?()
            }
        }
    }

    func seedFromDualProfiles() {
        guard !isBusy else { return }
        isBusy = true
        bannerError = nil
        let cliRef = cli
        let pid = profileId
        worker.async { [weak self] in
            let res = cliRef.run(cliRef.switcherBin, args: ["seed", pid])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if res.code == 0 {
                    self.statusMessage = self.timestamped("✓ 已从双开环境导入账号快照")
                    self.refreshAll()
                    self.refreshQuotas(force: true)
                } else {
                    self.bannerError = cliRef.lastErrorLine(res.err, fallbackCode: res.code)
                }
                self.onVisualStateChanged?()
            }
        }
    }

    func updateNote(accountId: String, text: String) {
        let cliRef = cli
        worker.async { [weak self] in
            _ = cliRef.run(cliRef.switcherBin, args: ["note", accountId, text])
            DispatchQueue.main.async { self?.refreshAll() }
        }
    }

    func moveAccount(accountId: String, direction: String) {
        let cliRef = cli
        worker.async { [weak self] in
            _ = cliRef.run(cliRef.switcherBin, args: ["move", accountId, direction])
            DispatchQueue.main.async { self?.refreshAll() }
        }
    }

    func removeAccount(accountId: String) {
        let cliRef = cli
        worker.async { [weak self] in
            _ = cliRef.run(cliRef.switcherBin, args: ["remove", accountId])
            DispatchQueue.main.async { self?.refreshAll() }
        }
    }

    // MARK: - Dual-Launch Sync Actions

    private func runSyncBlock(title: String, _ block: @escaping (CLIRunner, String) -> (Bool, String)) {
        guard !isBusy else { return }
        isBusy = true
        bannerError = nil
        statusMessage = "\(title)…"
        onVisualStateChanged?()
        let cliRef = cli
        let pid = profileId

        worker.async { [weak self] in
            let result = block(cliRef, pid)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBusy = false
                if !result.0 { self.bannerError = result.1 }
                self.statusMessage = self.timestamped(result.1)
                self.refreshAll()
            }
        }
    }

    func syncCodexBidirectional() {
        runSyncBlock(title: "正在双向同步 Codex") { c, pid in
            let r = c.run(c.codexBin, args: ["sync", pid, "--bidirectional", "--auto-restart"])
            return r.code == 0 ? (true, "✓ Codex 双向同步完成并已恢复窗口") : (false, "Codex 同步中止：\(c.lastErrorLine(r.err, fallbackCode: r.code))")
        }
    }

    func syncCodexP2S() {
        runSyncBlock(title: "正在同步 Codex (主→副)") { c, pid in
            let r = c.run(c.codexBin, args: ["sync", pid, "--direction", "primary-to-profile", "--include-history", "--auto-restart"])
            return r.code == 0 ? (true, "✓ Codex 主→副 同步完成（未影响主号）") : (false, "Codex 主→副 失败：\(c.lastErrorLine(r.err, fallbackCode: r.code))")
        }
    }

    func syncAgyBidirectional() {
        runSyncBlock(title: "正在双向同步 Antigravity") { c, pid in
            let r = c.run(c.agyBin, args: ["sync", pid, "--bidirectional", "--auto-restart"])
            return r.code == 0 ? (true, "✓ Antigravity 双向同步完成并已恢复窗口") : (false, "AGY 同步中止：\(c.lastErrorLine(r.err, fallbackCode: r.code))")
        }
    }

    func syncAgyP2S() {
        runSyncBlock(title: "正在同步 Antigravity (主→副)") { c, pid in
            let r = c.run(c.agyBin, args: ["sync", pid, "--direction", "primary-to-profile", "--include-history", "--auto-restart"])
            return r.code == 0 ? (true, "✓ Antigravity 主→副 同步完成（未影响主号）") : (false, "AGY 主→副 失败：\(c.lastErrorLine(r.err, fallbackCode: r.code))")
        }
    }

    func syncAllDualBidirectional() {
        let cx = codexDual
        let ag = agyDual
        runSyncBlock(title: "正在一键双向同步全部") { c, pid in
            var notes: [String] = []
            var allOk = true
            if let cx = cx, (cx.p2s_total > 0 || cx.s2p_total > 0) {
                if cx.primary_active_tasks.isEmpty && cx.profile_active_tasks.isEmpty {
                    let r = c.run(c.codexBin, args: ["sync", pid, "--bidirectional", "--auto-restart"])
                    if r.code == 0 { notes.append("Codex✓") } else { allOk = false; notes.append("Codex失败") }
                } else {
                    notes.append("Codex活跃跳过")
                }
            }
            if let ag = ag, (ag.p2s_total > 0 || ag.s2p_total > 0) {
                if ag.primary_active_tasks.isEmpty && ag.profile_active_tasks.isEmpty {
                    let r = c.run(c.agyBin, args: ["sync", pid, "--bidirectional", "--auto-restart"])
                    if r.code == 0 { notes.append("AGY✓") } else { allOk = false; notes.append("AGY失败") }
                } else {
                    notes.append("AGY活跃跳过")
                }
            }
            if notes.isEmpty { return (true, "✓ 均已最新，无需同步") }
            return (allOk, (allOk ? "✓ 完成：" : "⚠️ 部分完成：") + notes.joined(separator: " · "))
        }
    }

    func runSilentQuitSync(bin: String, direction: String, label: String) {
        guard mode == .dual, settings.autoQuitSync, !isBusy else { return }
        runSyncBlock(title: "退出静默补齐：\(label)") { c, pid in
            let r = c.run(bin, args: ["sync", pid, "--direction", direction, "--auto-launch-sync"])
            return r.code == 0 ? (true, "✓ 退出自动补齐：\(label)") : (false, "自动补齐失败：\(c.lastErrorLine(r.err, fallbackCode: r.code))")
        }
    }

    func launchDualSecondary() {
        let cliRef = cli
        let pid = profileId
        worker.async {
            _ = cliRef.run(cliRef.codexBin, args: ["launch", pid])
            _ = cliRef.run(cliRef.agyBin, args: ["launch", pid])
        }
    }

    func revealResetLog() {
        let path = "\(cli.home)/.ai-profiles/switcher/auto-reset.jsonl"
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path, contents: Data())
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Low Usage Notifications

    private func checkLowUsageNotifications(sw: SwitcherStatusResponse) {
        guard let threshold = sw.settings.lowUsageThreshold else { return }
        for acc in sw.accounts where acc.is_active {
            guard let u = acc.usage, let pct = selectedPercent(for: u) else { continue }
            let prev = lastNotifiedPercent[acc.id]
            lastNotifiedPercent[acc.id] = pct
            if let prev = prev, prev > threshold, pct <= threshold {
                let win = sw.settings.windowKind.title
                let content = UNMutableNotificationContent()
                content.title = acc.provider == "codex" ? "Codex 额度提醒" : "Antigravity 额度提醒"
                content.body = "\(acc.preferredTitle) 的 \(win) 剩余额度仅 \(pct)%，可切换其他账号。"
                let req = UNNotificationRequest(identifier: "low-\(acc.id)-\(pct)", content: content, trigger: nil)
                UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
            }
        }
    }
}
