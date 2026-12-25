import Foundation

// MARK: - Operating Mode & Settings

enum AppMode: String, Codable, CaseIterable, Identifiable {
    case dual
    case switcher

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dual: return "双开并行"
        case .switcher: return "单实例切换"
        }
    }
    var shortBadge: String {
        switch self {
        case .dual: return "双开"
        case .switcher: return "切号"
        }
    }
}

enum UsageWindowKind: String, Codable, CaseIterable, Identifiable {
    case fiveHour
    case weekly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fiveHour: return "5 小时"
        case .weekly: return "7 天"
        }
    }
}

struct SwitcherSettings: Codable, Equatable {
    var mode: String = "dual"
    var showFloatingPill: Bool = true
    var autoQuitSync: Bool = true
    var showMenuBarPercentage: Bool = true
    var statusBarUsageWindow: String = "fiveHour"
    var showFiveHourUsage: Bool = true
    var popoverAccountRows: Int = 5
    var lowUsageThreshold: Int? = nil
    var antigravitySwitchDesktop: Bool = true
    var autoResetEnabled: Bool = false

    var appMode: AppMode {
        get { AppMode(rawValue: mode) ?? .dual }
        set { mode = newValue.rawValue }
    }

    var windowKind: UsageWindowKind {
        get { UsageWindowKind(rawValue: statusBarUsageWindow) ?? .fiveHour }
        set { statusBarUsageWindow = newValue.rawValue }
    }
}

// MARK: - Shared Task & Quota Models

struct ActiveTask: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let status: String?
}

struct QuotaGroup: Codable, Equatable, Identifiable {
    var id: String { name }
    let name: String
    let remaining_percent: Int?
    let resets_at: Int?
    let five_hour_remaining_percent: Int?
    let five_hour_resets_at: Int?
}

struct ResetCreditEntry: Codable, Equatable, Identifiable {
    let id: String
    let status: String
    let reset_type: String
    let expires_at: String?
}

struct QuotaUsage: Codable, Equatable {
    let provider: String?
    let fetched_at: String?
    let plan_type: String?
    let primary_group_name: String?
    let remaining_percent: Int?
    let resets_at: Int?
    let five_hour_remaining_percent: Int?
    let five_hour_resets_at: Int?
    let credit_balance: String?
    let reset_credits_remaining: Int?
    let reset_credits: [ResetCreditEntry]?
    let secondary_groups: [QuotaGroup]?
    let error: String?
    let refresh_error: String?
}

struct LiveSubscription: Codable, Equatable {
    let fetched_at: String?
    let plan_type: String?
    let is_active: Bool?
    let active_until: String?
    let will_renew: Bool?
    let is_delinquent: Bool?
    let http_status: Int?
    let error: String?
    let refresh_error: String?
}

// MARK: - Switcher Registry Models

struct SwitcherAccount: Codable, Identifiable, Equatable {
    let id: String
    let provider: String // "codex" | "antigravity"
    var display_name: String
    let email: String?
    let account_id: String?
    let plan_type: String?
    let keychain_slot: String?
    var note: String?
    let created_at: String?
    let last_used_at: String?
    let is_active: Bool
    let workspace_reverted: Bool?
    let usage: QuotaUsage?
    let subscription: LiveSubscription?

    var preferredTitle: String {
        if let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
            return n
        }
        if let e = email, !e.isEmpty { return e }
        return display_name
    }

    var subtitleEmail: String? {
        guard let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty,
              let e = email, !e.isEmpty else { return nil }
        return e
    }

    var initials: String {
        let base = preferredTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = base.split(whereSeparator: { $0 == " " || $0 == "_" || $0 == "-" })
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(base.prefix(2)).uppercased()
    }
}

struct SwitcherStatusResponse: Codable, Equatable {
    let settings: SwitcherSettings
    let active_codex_id: String?
    let active_antigravity_id: String?
    let codex_running: Bool
    let agy_running: Bool
    let codex_active_tasks: [ActiveTask]
    let agy_active_tasks: [ActiveTask]
    let accounts: [SwitcherAccount]
}

// MARK: - Dual-Launch Models

struct CodexDualStatus: Codable, Equatable {
    let tool: String
    let profile: String
    let primary_running: Bool
    let primary_pid: Int?
    let profile_running: Bool
    let profile_pid: Int?
    let primary_active_tasks: [ActiveTask]
    let profile_active_tasks: [ActiveTask]
    let p2s_threads: Int
    let p2s_projects: Int
    let s2p_threads: Int
    let s2p_projects: Int
    let p2s_total: Int
    let s2p_total: Int
}

struct AgyDualStatus: Codable, Equatable {
    let tool: String
    let profile: String
    let primary_running: Bool
    let primary_pid: Int?
    let profile_running: Bool
    let profile_pid: Int?
    let primary_active_tasks: [ActiveTask]
    let profile_active_tasks: [ActiveTask]
    let p2s_convs: Int
    let p2s_children: Int
    let p2s_projects: Int
    let s2p_convs: Int
    let s2p_children: Int
    let s2p_projects: Int
    let p2s_total: Int
    let s2p_total: Int
}

struct DualUsageCache: Codable, Equatable {
    let updated_at: String?
    let codex_primary: QuotaUsage?
    let codex_profile: QuotaUsage?
    let agy_primary: QuotaUsage?
    let agy_profile: QuotaUsage?
    let sub_codex_primary: LiveSubscription?
    let sub_codex_profile: LiveSubscription?
}

// MARK: - Navigation

enum PopoverRoute: Equatable {
    case home
    case manage
    case settings
    case confirmSwitch(SwitcherAccount)
    case confirmModeSwitch(AppMode)
}

// MARK: - Formatting Helpers

enum QuotaFormatter {
    static func shortDate(iso: String?) -> String? {
        guard let iso = iso, !iso.isEmpty else { return nil }
        let s = iso.prefix(10)
        return s.count == 10 ? String(s) : nil
    }

    static func resetLabel(epoch: Int?) -> String? {
        guard let epoch = epoch else { return nil }
        let target = Date(timeIntervalSince1970: TimeInterval(epoch))
        let diff = target.timeIntervalSinceNow
        if diff <= 0 { return "即将重置" }
        if diff < 3600 {
            let mins = max(1, Int(ceil(diff / 60)))
            return "\(mins)m 后"
        }
        if diff < 86400 {
            let hrs = Int(diff / 3600)
            let mins = Int((diff.truncatingRemainder(dividingBy: 3600)) / 60)
            return mins > 0 ? "\(hrs)h\(mins)m 后" : "\(hrs)h 后"
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M/d HH:mm"
        return fmt.string(from: target)
    }

    static func subscriptionLine(sub: LiveSubscription?, usage: QuotaUsage?) -> String {
        let planRaw = (sub?.plan_type ?? usage?.plan_type ?? "").lowercased()
        let planLabel: String
        switch planRaw {
        case "plus": planLabel = "Plus"
        case "pro": planLabel = "Pro"
        case "team": planLabel = "Team"
        case "free": planLabel = "Free"
        case "": planLabel = "Codex"
        default: planLabel = planRaw.capitalized
        }

        var parts: [String] = [planLabel]
        if let sub = sub, sub.error == nil {
            if sub.is_active == false {
                parts.append("已失效")
            } else if let day = shortDate(iso: sub.active_until) {
                parts.append("至 \(day)")
            }
            if sub.is_delinquent == true {
                parts.append("欠费")
            } else if sub.will_renew == true {
                parts.append("续费")
            } else if sub.will_renew == false {
                parts.append("不续费")
            }
        } else if sub?.error != nil {
            parts.append("待刷新")
        }
        return parts.joined(separator: " · ")
    }
}
