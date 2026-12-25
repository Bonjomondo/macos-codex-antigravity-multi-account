import Cocoa
import SwiftUI

/// Resolves directly to `SwiftUI.State` property wrapper rather than the SDK macro overload,
/// allowing builds under Xcode Command Line Tools without `SwiftUIMacros`.
typealias ViewState<Value> = SwiftUI.State<Value>

// MARK: - Root Popover

struct PopoverRootView: View {
    @ObservedObject var state: AppState
    var onClose: () -> Void
    var onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let err = state.bannerError {
                InlineBanner(text: err, isError: true) {
                    state.bannerError = nil
                }
                Divider()
            }

            switch state.route {
            case .home:
                homeView
            case .manage:
                ManageAccountsView(state: state) {
                    state.route = .home
                }
            case .settings:
                SettingsView(state: state) {
                    state.route = .home
                }
            case .confirmSwitch(let acc):
                SwitchConfirmView(state: state, account: acc, onCancel: {
                    state.route = .home
                }, onConfirm: {
                    state.performAccountSwitch(to: acc)
                })
            case .confirmModeSwitch(let target):
                ModeSwitchConfirmView(state: state, target: target, onCancel: {
                    state.route = .settings
                }, onConfirm: { syncFirst, stopSec in
                    state.switchMode(to: target, syncBeforeSwitch: syncFirst, stopSecondary: stopSec)
                })
            }
        }
        .frame(width: 404)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var homeView: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(state.mode == .switcher ? "AI 账号切换器" : "AI Profiles 同步中心")
                    .font(.system(size: 13.5, weight: .bold))

                Button {
                    let target: AppMode = state.mode == .dual ? .switcher : .dual
                    state.route = .confirmModeSwitch(target)
                } label: {
                    Text(state.mode.shortBadge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(state.mode == .switcher ? Color.accentColor.opacity(0.16) : Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(state.mode == .switcher ? Color.accentColor : Color.green)
                }
                .buttonStyle(.plain)
                .help("点击切换运行模式（双开并行 / 单实例切换）")
                .disabled(state.isBusy || state.isAddingAccount)

                Spacer()

                if state.isRefreshingQuotas {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                }
                Button {
                    state.refreshAll(manual: true)
                    state.refreshQuotas(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("刷新状态与额度")
                .disabled(state.isBusy)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            if state.mode == .switcher {
                SwitcherModeView(state: state, onSelectAccount: { acc in
                    if acc.is_active {
                        onClose()
                    } else {
                        state.route = .confirmSwitch(acc)
                    }
                })
            } else {
                DualModeView(state: state)
            }

            Divider()

            // Status Line
            HStack(spacing: 6) {
                if state.isBusy || state.isAddingAccount {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                }
                Text(state.statusMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider()

            // Footer (matches codex-account-switcher's clean 3-action bar)
            HStack(spacing: 2) {
                FooterBtn(title: "管理账号", icon: "person.2") {
                    state.route = .manage
                }
                .disabled(state.isBusy)

                FooterBtn(title: "设置", icon: "gearshape") {
                    state.route = .settings
                }
                .disabled(state.isBusy)

                FooterBtn(title: "退出", icon: "power", action: onQuit)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
    }
}

// MARK: - Switcher Mode View (inspired by liuzhao1225/codex-account-switcher)

struct SwitcherModeView: View {
    @ObservedObject var state: AppState
    let onSelectAccount: (SwitcherAccount) -> Void

    private var maxListHeight: CGFloat {
        let rows = max(3, state.settings.popoverAccountRows)
        return CGFloat(rows) * 92 + 56
    }

    var body: some View {
        let cx = state.codexAccounts
        let ag = state.agyAccounts

        if cx.isEmpty && ag.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text("还没有已保存的账号")
                    .font(.system(size: 12.5, weight: .medium))
                HStack(spacing: 8) {
                    Button("从双开环境导入") { state.seedFromDualProfiles() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("管理 / 登录") { state.route = .manage }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !cx.isEmpty {
                        groupHeader("Codex", running: state.switcherStatus?.codex_running ?? false, busy: !(state.switcherStatus?.codex_active_tasks.isEmpty ?? true))
                        ForEach(cx) { acc in
                            AccountRowView(
                                account: acc,
                                showsFiveHour: state.settings.showFiveHourUsage,
                                onTap: { onSelectAccount(acc) }
                            )
                            .disabled(state.isBusy)
                        }
                    }
                    if !ag.isEmpty {
                        if !cx.isEmpty { Divider().padding(.vertical, 2) }
                        groupHeader("Antigravity", running: state.switcherStatus?.agy_running ?? false, busy: !(state.switcherStatus?.agy_active_tasks.isEmpty ?? true))
                        ForEach(ag) { acc in
                            AccountRowView(
                                account: acc,
                                showsFiveHour: state.settings.showFiveHourUsage,
                                onTap: { onSelectAccount(acc) }
                            )
                            .disabled(state.isBusy)
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: min(maxListHeight, 520))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func groupHeader(_ title: String, running: Bool, busy: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if busy {
                Label("任务中", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            } else {
                Text(running ? "运行中" : "未运行")
                    .font(.system(size: 10))
                    .foregroundStyle(running ? .green : .secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }
}

struct AccountRowView: View {
    let account: SwitcherAccount
    let showsFiveHour: Bool
    let onTap: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 10) {
                // Avatar
                ZStack(alignment: .bottomTrailing) {
                    Text(account.initials)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .frame(width: 30, height: 30)
                        .background(account.is_active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.09), in: Circle())
                    if account.is_active {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(account.preferredTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if account.is_active {
                            Text("当前")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.18), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        Spacer(minLength: 4)
                        if let u = account.usage, let err = u.error ?? u.refresh_error {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .help(err)
                        }
                    }

                    if let email = account.subtitleEmail {
                        Text(email)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if account.workspace_reverted == true {
                        Text("工作区已回退，请在 Codex 重新选择工作区后再切换")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    } else if let u = account.usage, u.error == nil {
                        if account.provider == "antigravity" {
                            agyQuotaBars(u)
                        } else {
                            codexQuotaBars(u)
                        }
                    } else {
                        Text(account.usage?.error ?? "额度读取中…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    if account.provider == "codex" {
                        HStack(spacing: 8) {
                            Text(QuotaFormatter.subscriptionLine(sub: account.subscription, usage: account.usage))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let bal = account.usage?.credit_balance {
                                Text("点数 \(bal)")
                            }
                            if let rc = account.usage?.reset_credits_remaining {
                                Text("reset: \(rc)")
                            }
                        }
                        .font(.system(size: 10.2).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(account.is_active ? Color.accentColor.opacity(0.08) : (hovering ? Color.primary.opacity(0.055) : Color.primary.opacity(0.025)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(account.is_active ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private func codexQuotaBars(_ u: QuotaUsage) -> some View {
        VStack(spacing: 3) {
            if showsFiveHour, let h = u.five_hour_remaining_percent {
                QuotaBarRow(label: "5h", percent: h, resetText: QuotaFormatter.resetLabel(epoch: u.five_hour_resets_at))
            }
            if let w = u.remaining_percent {
                QuotaBarRow(label: "7d", percent: w, resetText: QuotaFormatter.resetLabel(epoch: u.resets_at))
            }
        }
    }

    @ViewBuilder
    private func agyQuotaBars(_ u: QuotaUsage) -> some View {
        let pName = u.primary_group_name ?? "Gemini"
        VStack(spacing: 3) {
            if showsFiveHour, let h = u.five_hour_remaining_percent {
                QuotaBarRow(label: "\(pName) 5h", percent: h, resetText: QuotaFormatter.resetLabel(epoch: u.five_hour_resets_at), labelWidth: 62)
            }
            if let w = u.remaining_percent {
                QuotaBarRow(label: "\(pName) 7d", percent: w, resetText: QuotaFormatter.resetLabel(epoch: u.resets_at), labelWidth: 62)
            }
            ForEach(u.secondary_groups ?? []) { g in
                if showsFiveHour, let h = g.five_hour_remaining_percent, let w = g.remaining_percent {
                    HStack(spacing: 8) {
                        Text("\(g.name) 5h:\(h)% · 7d:\(w)%")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                } else if let w = g.remaining_percent {
                    QuotaBarRow(label: "\(g.name) 7d", percent: w, resetText: QuotaFormatter.resetLabel(epoch: g.resets_at), labelWidth: 62)
                }
            }
        }
    }
}

struct QuotaBarRow: View {
    let label: String
    let percent: Int
    let resetText: String?
    var labelWidth: CGFloat = 24

    private var barColor: Color {
        if percent >= 50 { return .green }
        if percent >= 20 { return .orange }
        return .red
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(barColor.opacity(0.85))
                        .frame(width: max(2, geo.size.width * CGFloat(max(0, min(100, percent))) / 100.0))
                }
            }
            .frame(height: 5)

            Text("\(percent)%")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(barColor)
                .frame(width: 30, alignment: .trailing)

            if let r = resetText {
                Text(r)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 56, alignment: .trailing)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Dual-Launch Mode View

struct DualModeView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 9) {
            // Codex Card
            dualCard(
                title: "Codex",
                runningText: state.codexDual.map { "主:\($0.primary_running ? "运行中" : "已停") · 副:\($0.profile_running ? "运行中" : "已停")" } ?? (state.codexDualError != nil ? "检测异常" : "未检测到"),
                diffText: codexDiffText,
                diffOK: (state.codexDual?.p2s_total ?? 1) == 0 && (state.codexDual?.s2p_total ?? 1) == 0 && state.codexDual != nil,
                busyWarning: codexBusyWarning,
                qPrimary: compactQuota("主", state.dualUsage?.codex_primary),
                qProfile: compactQuota("副", state.dualUsage?.codex_profile),
                biEnabled: !state.isBusy && codexBusyWarning == nil && ((state.codexDual?.p2s_total ?? 0) + (state.codexDual?.s2p_total ?? 0) > 0),
                p2sEnabled: !state.isBusy && (state.codexDual?.profile_active_tasks.isEmpty ?? false) && ((state.codexDual?.p2s_total ?? 0) > 0),
                onBi: { state.syncCodexBidirectional() },
                onP2S: { state.syncCodexP2S() }
            )

            // Antigravity Card
            dualCard(
                title: "Antigravity",
                runningText: state.agyDual.map { "主:\($0.primary_running ? "运行中" : "已停") · 副:\($0.profile_running ? "运行中" : "已停")" } ?? (state.agyDualError != nil ? "检测异常" : "未检测到"),
                diffText: agyDiffText,
                diffOK: (state.agyDual?.p2s_total ?? 1) == 0 && (state.agyDual?.s2p_total ?? 1) == 0 && state.agyDual != nil,
                busyWarning: agyBusyWarning,
                qPrimary: compactQuota("主", state.dualUsage?.agy_primary),
                qProfile: compactQuota("副", state.dualUsage?.agy_profile),
                biEnabled: !state.isBusy && agyBusyWarning == nil && ((state.agyDual?.p2s_total ?? 0) + (state.agyDual?.s2p_total ?? 0) > 0),
                p2sEnabled: !state.isBusy && (state.agyDual?.profile_active_tasks.isEmpty ?? false) && ((state.agyDual?.p2s_total ?? 0) > 0),
                onBi: { state.syncAgyBidirectional() },
                onP2S: { state.syncAgyP2S() }
            )

            // Sync All Button
            let canBi = (!state.isBusy) && (
                (((state.codexDual?.p2s_total ?? 0) + (state.codexDual?.s2p_total ?? 0) > 0) && codexBusyWarning == nil) ||
                (((state.agyDual?.p2s_total ?? 0) + (state.agyDual?.s2p_total ?? 0) > 0) && agyBusyWarning == nil)
            )
            Button {
                state.syncAllDualBidirectional()
            } label: {
                Text(state.isBusy ? "正在同步中…" : (state.dualTotalPending == 0 ? "全部已同步 ✓" : "一键双向同步全部 (+\(state.dualTotalPending))"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canBi)
        }
        .padding(10)
    }

    private var codexDiffText: String {
        guard let c = state.codexDual else { return state.codexDualError ?? "未检测到 codex-profile" }
        if c.p2s_total == 0 && c.s2p_total == 0 { return "✓ 双向已完全同步" }
        return "主→副 +\(c.p2s_threads)对话/\(c.p2s_projects)项目  |  副→主 +\(c.s2p_threads)对话/\(c.s2p_projects)项目"
    }

    private var agyDiffText: String {
        guard let a = state.agyDual else { return state.agyDualError ?? "未检测到 agy-profile" }
        if a.p2s_total == 0 && a.s2p_total == 0 { return "✓ 双向已完全同步" }
        return "主→副 +\(a.p2s_convs)对话/\(a.p2s_children)子/\(a.p2s_projects)项  |  副→主 +\(a.s2p_convs)对话/\(a.s2p_children)子"
    }

    private var codexBusyWarning: String? {
        let busy = (state.codexDual?.primary_active_tasks ?? []) + (state.codexDual?.profile_active_tasks ?? [])
        return busy.first.map { "活跃任务保护中：\($0.title)（禁止重启）" }
    }

    private var agyBusyWarning: String? {
        let busy = (state.agyDual?.primary_active_tasks ?? []) + (state.agyDual?.profile_active_tasks ?? [])
        return busy.first.map { "活跃任务保护中：\($0.title)（可先用「主→副」）" }
    }

    private func compactQuota(_ tag: String, _ u: QuotaUsage?) -> String? {
        guard let u = u, u.error == nil else { return nil }
        var parts: [String] = []
        if let h = u.five_hour_remaining_percent { parts.append("5h:\(h)%") }
        if let w = u.remaining_percent { parts.append("7d:\(w)%") }
        if parts.isEmpty { return nil }
        return "\(tag) \(parts.joined(separator: " "))"
    }

    private func dualCard(
        title: String,
        runningText: String,
        diffText: String,
        diffOK: Bool,
        busyWarning: String?,
        qPrimary: String?,
        qProfile: String?,
        biEnabled: Bool,
        p2sEnabled: Bool,
        onBi: @escaping () -> Void,
        onP2S: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(runningText).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }

            if qPrimary != nil || qProfile != nil {
                HStack(spacing: 10) {
                    if let qp = qPrimary {
                        Text(qp).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if let qs = qProfile {
                        Text(qs).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            Text(diffText)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(diffOK ? Color.green : Color.primary)

            if let warn = busyWarning {
                Text("⚠️ \(warn)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button("双向同步 \(title == "Antigravity" ? "AGY" : title)", action: onBi)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!biEnabled)
                Button("主→副(不动主)", action: onP2S)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!p2sEnabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.22), lineWidth: 0.7))
    }
}

// MARK: - Confirmation Views

struct SwitchConfirmView: View {
    @ObservedObject var state: AppState
    let account: SwitcherAccount
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeaderBar(title: "切换到 \(account.preferredTitle)？", onBack: onCancel)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let email = account.subtitleEmail {
                    Text(email).font(.caption).foregroundStyle(.secondary)
                }
                Text(account.provider == "codex"
                     ? "将优雅关闭主 Codex Desktop，保存当前凭据快照后原子切换 ~/.codex/auth.json 并校验身份，随后重新打开 Codex。所有本地项目、对话与 Skills 完全共用，无需同步。"
                     : (state.settings.antigravitySwitchDesktop
                        ? "将优雅关闭主 Antigravity Desktop，安全更新系统钥匙串 gemini 凭据并校验身份，随后重新打开 Antigravity。所有本地项目与历史对话完全共用。"
                        : "仅切换系统钥匙串与 CLI 的 Antigravity 凭据（当前已设置为不重启桌面端）。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                let busy = account.provider == "codex"
                    ? (state.switcherStatus?.codex_active_tasks ?? [])
                    : (state.settings.antigravitySwitchDesktop ? (state.switcherStatus?.agy_active_tasks ?? []) : [])
                if let first = busy.first {
                    Label("检测到活跃任务「\(first.title)」，切换将被安全拦截。", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }

                HStack {
                    Button("取消", action: onCancel).buttonStyle(.bordered)
                    Spacer()
                    Button("确认切换", action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .disabled(!busy.isEmpty || account.workspace_reverted == true)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

struct ModeSwitchConfirmView: View {
    @ObservedObject var state: AppState
    let target: AppMode
    let onCancel: () -> Void
    let onConfirm: (Bool, Bool) -> Void

    @ViewState private var syncFirst = true
    @ViewState private var stopSecondary = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeaderBar(title: "切换至「\(target.title)」模式", onBack: onCancel)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if target == .switcher {
                    Text("将切换为参考 codex-account-switcher 的单实例切号模式：平时只打开一个 Codex 与一个 Antigravity，共享同一份 ~/.codex 与 ~/.gemini，零同步零重复。原有副号目录 ~/.codex-2 与 ~/.ag-profile-2 会完整保留，随时可切回双开模式。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle("切换前尝试把副号新记录同步回主号", isOn: $syncFirst)
                        .font(.system(size: 12))
                    Toggle("自动关闭副号窗口（Codex 2 / Antigravity 2）", isOn: $stopSecondary)
                        .font(.system(size: 12))
                } else {
                    Text("将切回双开并行模式：恢复 Codex 1/2 与 Antigravity 1/2 的启动前自动同步、退出静默补齐以及悬浮球双向同步面板。所有切号保险库账号会完整保留。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button("取消", action: onCancel).buttonStyle(.bordered)
                    Spacer()
                    Button("确认切换模式") {
                        onConfirm(target == .switcher && syncFirst, target == .switcher && stopSecondary)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

// MARK: - Manage Accounts View

struct ManageAccountsView: View {
    @ObservedObject var state: AppState
    let onBack: () -> Void
    @ViewState private var editingId: String?
    @ViewState private var editingNote = ""

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: "管理账号", onBack: onBack)
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button("+ Codex 登录") { state.addAccountViaBrowser(provider: "codex") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(state.isAddingAccount)
                    Button("+ AGY 登录") { state.addAccountViaBrowser(provider: "antigravity") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(state.isAddingAccount)
                    Spacer()
                    Button("从双开导入") { state.seedFromDualProfiles() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(state.isBusy)
                }

                HStack(spacing: 8) {
                    Button("登记当前 Codex") { state.registerCurrent(provider: "codex") }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("登记当前 AGY") { state.registerCurrent(provider: "antigravity") }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(state.codexAccounts + state.agyAccounts) { acc in
                        manageRow(acc)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 290)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func manageRow(_ acc: SwitcherAccount) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(acc.provider == "codex" ? "Codex" : "AGY")
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                Text(acc.preferredTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if acc.is_active {
                    Text("当前").font(.system(size: 9.5)).foregroundStyle(.green)
                }
                Spacer()
                Button { state.moveAccount(accountId: acc.id, direction: "up") } label: {
                    Image(systemName: "chevron.up").font(.system(size: 10))
                }.buttonStyle(.borderless)
                Button { state.moveAccount(accountId: acc.id, direction: "down") } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10))
                }.buttonStyle(.borderless)
                Button {
                    editingId = acc.id
                    editingNote = acc.note ?? ""
                } label: {
                    Image(systemName: "pencil").font(.system(size: 10.5))
                }.buttonStyle(.borderless)
                Button {
                    state.removeAccount(accountId: acc.id)
                } label: {
                    Image(systemName: "trash").font(.system(size: 10.5)).foregroundStyle(.red)
                }.buttonStyle(.borderless)
            }

            if editingId == acc.id {
                HStack(spacing: 6) {
                    TextField("输入备注（如：主力号 / 备用号）", text: $editingNote)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Button("保存") {
                        state.updateNote(accountId: acc.id, text: editingNote)
                        editingId = nil
                    }
                    .controlSize(.small)
                    Button("取消") { editingId = nil }
                        .controlSize(.small)
                }
            } else if let e = acc.subtitleEmail {
                Text(e).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @ObservedObject var state: AppState
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: "设置", onBack: onBack)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sectionTitle("运行模式")
                    HStack {
                        Picker("", selection: Binding(
                            get: { state.mode },
                            set: { newMode in
                                if newMode != state.mode {
                                    state.route = .confirmModeSwitch(newMode)
                                }
                            }
                        )) {
                            Text("双开并行模式").tag(AppMode.dual)
                            Text("单实例切换模式").tag(AppMode.switcher)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)

                    Text(state.mode == .dual
                         ? "当前：双开并行 — 两个账号同时在线（Codex 1/2、AGY 1/2），自动与一键双向同步。"
                         : "当前：单实例切换 — 共享唯一 ~/.codex 与 ~/.gemini，点账号安全重启并切换凭据。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)

                    sectionTitle("通用与菜单栏")
                    settingSwitchRow("开机自动启动", isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { state.setLaunchAtLogin($0) }
                    ))
                    Divider().padding(.horizontal, 14)
                    settingSwitchRow("显示桌面悬浮按钮", isOn: Binding(
                        get: { state.settings.showFloatingPill },
                        set: { state.updateSetting(key: "showFloatingPill", jsonValue: $0 ? "true" : "false") }
                    ))
                    Divider().padding(.horizontal, 14)
                    settingSwitchRow("菜单栏显示剩余额度 %", isOn: Binding(
                        get: { state.settings.showMenuBarPercentage },
                        set: { state.updateSetting(key: "showMenuBarPercentage", jsonValue: $0 ? "true" : "false") }
                    ))
                    Divider().padding(.horizontal, 14)
                    settingRow("菜单栏额度窗口") {
                        Picker("", selection: Binding(
                            get: { state.settings.windowKind },
                            set: { state.updateSetting(key: "statusBarUsageWindow", jsonValue: "\"\($0.rawValue)\"") }
                        )) {
                            Text("5 小时").tag(UsageWindowKind.fiveHour)
                            Text("7 天").tag(UsageWindowKind.weekly)
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                    Divider().padding(.horizontal, 14)
                    settingSwitchRow("展开 5 小时额度进度条", isOn: Binding(
                        get: { state.settings.showFiveHourUsage },
                        set: { state.updateSetting(key: "showFiveHourUsage", jsonValue: $0 ? "true" : "false") }
                    ))
                    Divider().padding(.horizontal, 14)
                    settingRow("切号列表可见行数") {
                        Picker("", selection: Binding(
                            get: { state.settings.popoverAccountRows },
                            set: { state.updateSetting(key: "popoverAccountRows", jsonValue: "\($0)") }
                        )) {
                            Text("3").tag(3)
                            Text("5").tag(5)
                            Text("8").tag(8)
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }

                    sectionTitle("切换与自动化")
                    settingSwitchRow("AGY 切号同时重启桌面端", isOn: Binding(
                        get: { state.settings.antigravitySwitchDesktop },
                        set: { state.updateSetting(key: "antigravitySwitchDesktop", jsonValue: $0 ? "true" : "false") }
                    ))
                    Text("关闭后仅切换系统钥匙串 / CLI 凭据，不关闭正在运行的 Antigravity Desktop。")
                        .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 4)

                    Divider().padding(.horizontal, 14)
                    settingSwitchRow("退出时后台静默补齐（双开模式）", isOn: Binding(
                        get: { state.settings.autoQuitSync },
                        set: { state.updateSetting(key: "autoQuitSync", jsonValue: $0 ? "true" : "false") }
                    ))
                    Divider().padding(.horizontal, 14)
                    settingRow("低额度提醒阈值") {
                        Picker("", selection: Binding(
                            get: { state.settings.lowUsageThreshold },
                            set: { val in
                                state.updateSetting(key: "lowUsageThreshold", jsonValue: val.map { "\($0)" } ?? "null")
                            }
                        )) {
                            Text("关闭").tag(nil as Int?)
                            ForEach([10, 15, 20, 30, 50], id: \.self) { p in
                                Text("\(p)%").tag(Optional(p))
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                    Divider().padding(.horizontal, 14)
                    settingSwitchRow("到期前自动消费 Codex reset", isOn: Binding(
                        get: { state.settings.autoResetEnabled },
                        set: { state.updateSetting(key: "autoResetEnabled", jsonValue: $0 ? "true" : "false") }
                    ))
                    HStack {
                        Button("打开 reset 日志") { state.revealResetLog() }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                        Spacer()
                        if state.mode == .dual {
                            Button("打开副号窗口") { state.launchDualSecondary() }
                                .buttonStyle(.link)
                                .font(.system(size: 11))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { state.refreshLaunchAtLoginStatus() }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

    private func settingSwitchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        settingRow(title) {
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private func settingRow<C: View>(_ title: String, @ViewBuilder control: () -> C) -> some View {
        HStack {
            Text(title).font(.system(size: 12.2))
            Spacer()
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

// MARK: - Small Reusable Controls

struct HeaderBar: View {
    let title: String
    let onBack: () -> Void
    var body: some View {
        HStack {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("返回").font(.system(size: 12))
                }
            }
            .buttonStyle(.borderless)
            Spacer()
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

struct FooterBtn: View {
    let title: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 11.5))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct InlineBanner: View {
    let text: String
    let isError: Bool
    let onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? .orange : .blue)
            Text(text).font(.system(size: 11)).lineLimit(3)
            Spacer()
            Button("好") { onDismiss() }.controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background((isError ? Color.orange : Color.blue).opacity(0.12))
    }
}
