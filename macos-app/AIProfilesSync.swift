import Cocoa
import Foundation

// MARK: - Models

struct ActiveTask: Codable {
    let id: String
    let title: String
    let status: String?
}

struct CodexStatus: Codable {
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

struct AgyStatus: Codable {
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

struct SyncSnapshot {
    var codex: CodexStatus?
    var agy: AgyStatus?
    var codexError: String?
    var agyError: String?
    var updatedAt: Date = Date()

    var totalPending: Int {
        let c = (codex?.p2s_total ?? 0) + (codex?.s2p_total ?? 0)
        let a = (agy?.p2s_total ?? 0) + (agy?.s2p_total ?? 0)
        return c + a
    }

    var hasAnyActiveTask: Bool {
        let cBusy = !(codex?.primary_active_tasks.isEmpty ?? true) || !(codex?.profile_active_tasks.isEmpty ?? true)
        let aBusy = !(agy?.primary_active_tasks.isEmpty ?? true) || !(agy?.profile_active_tasks.isEmpty ?? true)
        return cBusy || aBusy
    }
}

// MARK: - CLI Runner

final class ProfileSyncService {
    let profileId: String
    let codexBin: String
    let agyBin: String
    private let workQueue = DispatchQueue(label: "local.ai-profiles.sync.worker", qos: .userInitiated)

    init(profileId: String = "2") {
        self.profileId = profileId
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.codexBin = "\(home)/.ai-profiles/bin/codex-profile"
        self.agyBin = "\(home)/.ai-profiles/bin/agy-profile"
    }

    private func cleanEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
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

    @discardableResult
    func runCLI(_ binPath: String, args: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        guard FileManager.default.isExecutableFile(atPath: binPath) else {
            return (127, "", "Executable not found: \(binPath)")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.arguments = args
        proc.environment = cleanEnvironment()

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

    func fetchStatus(completion: @escaping (SyncSnapshot) -> Void) {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            var snap = SyncSnapshot()
            let decoder = JSONDecoder()

            if FileManager.default.isExecutableFile(atPath: self.codexBin) {
                let res = self.runCLI(self.codexBin, args: ["status", self.profileId, "--json"])
                if res.exitCode == 0, let data = res.stdout.data(using: .utf8) {
                    snap.codex = try? decoder.decode(CodexStatus.self, from: data)
                    if snap.codex == nil {
                        snap.codexError = "JSON 解析失败"
                    }
                } else {
                    let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).last ?? ""
                    snap.codexError = msg.isEmpty ? "exit \(res.exitCode)" : msg
                }
            }
            if FileManager.default.isExecutableFile(atPath: self.agyBin) {
                let res = self.runCLI(self.agyBin, args: ["status", self.profileId, "--json"])
                if res.exitCode == 0, let data = res.stdout.data(using: .utf8) {
                    snap.agy = try? decoder.decode(AgyStatus.self, from: data)
                    if snap.agy == nil {
                        snap.agyError = "JSON 解析失败"
                    }
                } else {
                    let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).last ?? ""
                    snap.agyError = msg.isEmpty ? "exit \(res.exitCode)" : msg
                }
            }
            snap.updatedAt = Date()
            DispatchQueue.main.async {
                completion(snap)
            }
        }
    }

    func runAction(
        _ action: @escaping (ProfileSyncService) -> (ok: Bool, summary: String),
        completion: @escaping (Bool, String) -> Void
    ) {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = action(self)
            DispatchQueue.main.async {
                completion(result.ok, result.summary)
            }
        }
    }
}

// MARK: - Draggable Floating Pill

final class PillContentView: NSView {
    var onClick: (() -> Void)?
    var onDragFinished: (() -> Void)?

    private var mouseDownScreenPoint: NSPoint = .zero
    private var initialWindowOrigin: NSPoint = .zero
    private var isDragging = false

    private let dotView = NSView()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "…")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = frameRect.height / 2
        layer?.masksToBounds = true
        layer?.borderWidth = 0.8
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let blur = NSVisualEffectView(frame: bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        addSubview(blur)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4
        dotView.layer?.backgroundColor = NSColor.systemGreen.cgColor
        dotView.frame = NSRect(x: 11, y: (frameRect.height - 8) / 2, width: 8, height: 8)
        addSubview(dotView)

        iconView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Sync")
        iconView.contentTintColor = .labelColor
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        iconView.frame = NSRect(x: 24, y: (frameRect.height - 18) / 2, width: 18, height: 18)
        addSubview(iconView)

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = NSRect(x: 44, y: (frameRect.height - 17) / 2, width: 42, height: 17)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(snapshot: SyncSnapshot, syncing: Bool) {
        if syncing {
            dotView.layer?.backgroundColor = NSColor.systemTeal.cgColor
            label.stringValue = "同步中"
            label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            return
        }
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let total = snapshot.totalPending
        if snapshot.hasAnyActiveTask {
            dotView.layer?.backgroundColor = NSColor.systemOrange.cgColor
            label.stringValue = total > 0 ? "\(total)" : "忙"
        } else if total > 0 {
            dotView.layer?.backgroundColor = NSColor.systemBlue.cgColor
            label.stringValue = "+\(total)"
        } else {
            dotView.layer?.backgroundColor = NSColor.systemGreen.cgColor
            label.stringValue = "已同步"
            label.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let win = window else { return }
        mouseDownScreenPoint = NSEvent.mouseLocation
        initialWindowOrigin = win.frame.origin
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let win = window else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - mouseDownScreenPoint.x
        let dy = cur.y - mouseDownScreenPoint.y
        if !isDragging && hypot(dx, dy) > 4.0 {
            isDragging = true
        }
        if isDragging {
            win.setFrameOrigin(NSPoint(x: initialWindowOrigin.x + dx, y: initialWindowOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            onDragFinished?()
        } else {
            onClick?()
        }
        isDragging = false
    }
}

final class FloatingPillPanel: NSPanel {
    let pillView: PillContentView

    init() {
        let rect = NSRect(x: 0, y: 0, width: 96, height: 34)
        self.pillView = PillContentView(frame: rect)
        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.contentView = pillView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func restorePosition() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "pillX") != nil && defaults.object(forKey: "pillY") != nil {
            let x = defaults.double(forKey: "pillX")
            let y = defaults.double(forKey: "pillY")
            let clampedX = min(max(x, vf.minX + 10), vf.maxX - frame.width - 10)
            let clampedY = min(max(y, vf.minY + 10), vf.maxY - frame.height - 10)
            setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
        } else {
            // Default: right-middle upper area, clear of bottom-right send buttons and top-right notifications
            let x = vf.maxX - frame.width - 14
            let y = vf.maxY - 120
            setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    func snapToEdgeAndSave() {
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let vf = screen?.visibleFrame else { return }
        var target = frame.origin
        target.y = min(max(target.y, vf.minY + 10), vf.maxY - frame.height - 10)
        if target.x - vf.minX < 70 {
            target.x = vf.minX + 12
        } else if vf.maxX - (target.x + frame.width) < 70 {
            target.x = vf.maxX - frame.width - 12
        } else {
            target.x = min(max(target.x, vf.minX + 10), vf.maxX - frame.width - 10)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrameOrigin(target)
        }
        UserDefaults.standard.set(target.x, forKey: "pillX")
        UserDefaults.standard.set(target.y, forKey: "pillY")
    }
}

// MARK: - Popover Controller

final class SyncPopoverViewController: NSViewController {
    var onSyncAllBidirectional: (() -> Void)?
    var onSyncCodexBidirectional: (() -> Void)?
    var onSyncCodexP2S: (() -> Void)?
    var onSyncAgyBidirectional: (() -> Void)?
    var onSyncAgyP2S: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onTogglePill: ((Bool) -> Void)?
    var onToggleAutoQuitSync: ((Bool) -> Void)?
    var onQuitApp: (() -> Void)?

    private let codexRunLabel = NSTextField(labelWithString: "")
    private let codexDiffLabel = NSTextField(labelWithString: "")
    private let codexWarnLabel = NSTextField(labelWithString: "")
    private let codexBiBtn = NSButton(title: "双向同步 Codex", target: nil, action: nil)
    private let codexP2SBtn = NSButton(title: "主→副(不动主)", target: nil, action: nil)

    private let agyRunLabel = NSTextField(labelWithString: "")
    private let agyDiffLabel = NSTextField(labelWithString: "")
    private let agyWarnLabel = NSTextField(labelWithString: "")
    private let agyBiBtn = NSButton(title: "双向同步 AGY", target: nil, action: nil)
    private let agyP2SBtn = NSButton(title: "主→副(不动主)", target: nil, action: nil)

    private let syncAllBtn = NSButton(title: "一键双向同步全部", target: nil, action: nil)
    private let pillToggle = NSButton(checkboxWithTitle: "显示桌面悬浮按钮", target: nil, action: nil)
    private let autoQuitToggle = NSButton(checkboxWithTitle: "退出应用时后台静默补齐", target: nil, action: nil)
    private let footerLabel = NSTextField(wrappingLabelWithString: "就绪")
    private let spinner = NSProgressIndicator()

    private let mainStack = NSStackView()

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 356, height: 320))
        self.view = root

        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 10
        mainStack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor),
            mainStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: 356),
        ])
        mainStack.setHuggingPriority(.required, for: .vertical)

        // Header
        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6

        let titleLbl = NSTextField(labelWithString: "AI Profiles 同步中心")
        titleLbl.font = NSFont.systemFont(ofSize: 14, weight: .bold)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let refreshBtn = makeIconButton(symbol: "arrow.clockwise", tooltip: "刷新差量", action: #selector(handleRefresh))
        let quitBtn = makeIconButton(symbol: "power", tooltip: "退出同步助手", action: #selector(handleQuit))

        headerRow.addArrangedSubview(titleLbl)
        headerRow.addArrangedSubview(spacer)
        headerRow.addArrangedSubview(refreshBtn)
        headerRow.addArrangedSubview(quitBtn)
        mainStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -28).isActive = true

        // Codex Card
        let codexCard = makeCard(
            title: "Codex",
            runLabel: codexRunLabel,
            diffLabel: codexDiffLabel,
            warnLabel: codexWarnLabel,
            biBtn: codexBiBtn,
            biAction: #selector(handleCodexBi),
            p2sBtn: codexP2SBtn,
            p2sAction: #selector(handleCodexP2S)
        )
        mainStack.addArrangedSubview(codexCard)
        codexCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -28).isActive = true

        // Antigravity Card
        let agyCard = makeCard(
            title: "Antigravity",
            runLabel: agyRunLabel,
            diffLabel: agyDiffLabel,
            warnLabel: agyWarnLabel,
            biBtn: agyBiBtn,
            biAction: #selector(handleAgyBi),
            p2sBtn: agyP2SBtn,
            p2sAction: #selector(handleAgyP2S)
        )
        mainStack.addArrangedSubview(agyCard)
        agyCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -28).isActive = true

        // Primary Sync All Button
        syncAllBtn.bezelStyle = .rounded
        syncAllBtn.keyEquivalent = "\r"
        syncAllBtn.controlSize = .large
        syncAllBtn.target = self
        syncAllBtn.action = #selector(handleSyncAll)
        mainStack.addArrangedSubview(syncAllBtn)
        syncAllBtn.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -28).isActive = true

        // Toggles Row
        let toggleRow = NSStackView()
        toggleRow.orientation = .horizontal
        toggleRow.spacing = 12
        pillToggle.font = NSFont.systemFont(ofSize: 11.5)
        pillToggle.target = self
        pillToggle.action = #selector(handleTogglePill)
        autoQuitToggle.font = NSFont.systemFont(ofSize: 11.5)
        autoQuitToggle.target = self
        autoQuitToggle.action = #selector(handleToggleAutoQuit)
        toggleRow.addArrangedSubview(pillToggle)
        toggleRow.addArrangedSubview(autoQuitToggle)
        mainStack.addArrangedSubview(toggleRow)

        // Footer
        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 6
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        footerLabel.font = NSFont.systemFont(ofSize: 11)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.maximumNumberOfLines = 2
        footerRow.addArrangedSubview(spinner)
        footerRow.addArrangedSubview(footerLabel)
        mainStack.addArrangedSubview(footerRow)
        footerRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -28).isActive = true
    }

    private func makeIconButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let btn = NSButton()
        btn.bezelStyle = .texturedRounded
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.controlSize = .small
        return btn
    }

    private func makeCard(
        title: String,
        runLabel: NSTextField,
        diffLabel: NSTextField,
        warnLabel: NSTextField,
        biBtn: NSButton,
        biAction: Selector,
        p2sBtn: NSButton,
        p2sAction: Selector
    ) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        box.layer?.borderWidth = 0.6
        box.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        let nameLbl = NSTextField(labelWithString: title)
        nameLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        runLabel.font = NSFont.systemFont(ofSize: 11)
        runLabel.textColor = .secondaryLabelColor
        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topRow.addArrangedSubview(nameLbl)
        topRow.addArrangedSubview(sp)
        topRow.addArrangedSubview(runLabel)
        stack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true

        diffLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        diffLabel.textColor = .labelColor
        stack.addArrangedSubview(diffLabel)

        warnLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        warnLabel.textColor = .systemOrange
        warnLabel.isHidden = true
        stack.addArrangedSubview(warnLabel)

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        biBtn.bezelStyle = .rounded
        biBtn.controlSize = .small
        biBtn.target = self
        biBtn.action = biAction
        p2sBtn.bezelStyle = .rounded
        p2sBtn.controlSize = .small
        p2sBtn.target = self
        p2sBtn.action = p2sAction
        btnRow.addArrangedSubview(biBtn)
        btnRow.addArrangedSubview(p2sBtn)
        stack.addArrangedSubview(btnRow)

        box.setContentHuggingPriority(.required, for: .vertical)
        stack.setContentHuggingPriority(.required, for: .vertical)
        return box
    }

    func update(
        snapshot: SyncSnapshot,
        syncing: Bool,
        statusMessage: String,
        pillVisible: Bool,
        autoQuitEnabled: Bool
    ) {
        pillToggle.state = pillVisible ? .on : .off
        autoQuitToggle.state = autoQuitEnabled ? .on : .off

        if syncing {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        footerLabel.stringValue = statusMessage

        // Codex section
        if let c = snapshot.codex {
            codexRunLabel.stringValue = "主:\(c.primary_running ? "运行中" : "已停") · 副:\(c.profile_running ? "运行中" : "已停")"
            if c.p2s_total == 0 && c.s2p_total == 0 {
                codexDiffLabel.stringValue = "✓ 双向已完全同步"
                codexDiffLabel.textColor = .systemGreen
            } else {
                codexDiffLabel.stringValue = "主→副 +\(c.p2s_threads)对话/\(c.p2s_projects)项目  |  副→主 +\(c.s2p_threads)对话/\(c.s2p_projects)项目"
                codexDiffLabel.textColor = .labelColor
            }
            let cBusy = c.primary_active_tasks + c.profile_active_tasks
            if !cBusy.isEmpty {
                codexWarnLabel.stringValue = "⚠️ 活跃任务保护中：\(cBusy.first?.title ?? "运行中")（禁止重启）"
                codexWarnLabel.isHidden = false
            } else {
                codexWarnLabel.isHidden = true
            }
            codexBiBtn.isEnabled = !syncing && cBusy.isEmpty && (c.p2s_total > 0 || c.s2p_total > 0)
            codexP2SBtn.isEnabled = !syncing && c.profile_active_tasks.isEmpty && c.p2s_total > 0
        } else {
            codexRunLabel.stringValue = snapshot.codexError != nil ? "检测异常" : "未检测到"
            codexDiffLabel.stringValue = snapshot.codexError ?? "请先安装 codex-profile"
            codexDiffLabel.textColor = snapshot.codexError != nil ? .systemOrange : .secondaryLabelColor
            codexWarnLabel.isHidden = true
            codexBiBtn.isEnabled = false
            codexP2SBtn.isEnabled = false
        }

        // Antigravity section
        if let a = snapshot.agy {
            agyRunLabel.stringValue = "主:\(a.primary_running ? "运行中" : "已停") · 副:\(a.profile_running ? "运行中" : "已停")"
            if a.p2s_total == 0 && a.s2p_total == 0 {
                agyDiffLabel.stringValue = "✓ 双向已完全同步"
                agyDiffLabel.textColor = .systemGreen
            } else {
                agyDiffLabel.stringValue = "主→副 +\(a.p2s_convs)对话/\(a.p2s_children)子/\(a.p2s_projects)项  |  副→主 +\(a.s2p_convs)对话/\(a.s2p_children)子"
                agyDiffLabel.textColor = .labelColor
            }
            let aBusy = a.primary_active_tasks + a.profile_active_tasks
            if !aBusy.isEmpty {
                agyWarnLabel.stringValue = "⚠️ 活跃任务保护中：\(aBusy.first?.title ?? "运行中")（可先用「主→副」）"
                agyWarnLabel.isHidden = false
            } else {
                agyWarnLabel.isHidden = true
            }
            agyBiBtn.isEnabled = !syncing && aBusy.isEmpty && (a.p2s_total > 0 || a.s2p_total > 0)
            agyP2SBtn.isEnabled = !syncing && a.profile_active_tasks.isEmpty && a.p2s_total > 0
        } else {
            agyRunLabel.stringValue = snapshot.agyError != nil ? "检测异常" : "未检测到"
            agyDiffLabel.stringValue = snapshot.agyError ?? "请先安装 agy-profile"
            agyDiffLabel.textColor = snapshot.agyError != nil ? .systemOrange : .secondaryLabelColor
            agyWarnLabel.isHidden = true
            agyBiBtn.isEnabled = false
            agyP2SBtn.isEnabled = false
        }

        let codexCanBi = codexBiBtn.isEnabled
        let agyCanBi = agyBiBtn.isEnabled
        syncAllBtn.isEnabled = !syncing && (codexCanBi || agyCanBi)
        if syncing {
            syncAllBtn.title = "正在双向同步中…"
        } else if !codexCanBi && !agyCanBi && snapshot.totalPending == 0 {
            syncAllBtn.title = "全部已同步 ✓"
        } else if snapshot.hasAnyActiveTask && (codexCanBi || agyCanBi) {
            syncAllBtn.title = "双向同步空闲应用（自动跳过活跃任务）"
        } else {
            syncAllBtn.title = "一键双向同步全部 (+\(snapshot.totalPending))"
        }

        // Auto-fit popover height tightly to content so cards never stretch vertically
        view.layoutSubtreeIfNeeded()
        let fitHeight = ceil(mainStack.fittingSize.height)
        if fitHeight > 100 {
            preferredContentSize = NSSize(width: 356, height: fitHeight)
        }
    }

    @objc private func handleRefresh() { onRefresh?() }
    @objc private func handleQuit() { onQuitApp?() }
    @objc private func handleCodexBi() { onSyncCodexBidirectional?() }
    @objc private func handleCodexP2S() { onSyncCodexP2S?() }
    @objc private func handleAgyBi() { onSyncAgyBidirectional?() }
    @objc private func handleAgyP2S() { onSyncAgyP2S?() }
    @objc private func handleSyncAll() { onSyncAllBidirectional?() }
    @objc private func handleTogglePill() { onTogglePill?(pillToggle.state == .on) }
    @objc private func handleToggleAutoQuit() { onToggleAutoQuitSync?(autoQuitToggle.state == .on) }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let service = ProfileSyncService(profileId: "2")
    private var statusItem: NSStatusItem!
    private var pillPanel: FloatingPillPanel!
    private let popover = NSPopover()
    private let popoverVC = SyncPopoverViewController()

    private var snapshot = SyncSnapshot()
    private var isSyncing = false
    private var statusMessage = "正在检测同步状态…"
    private var refreshTimer: Timer?

    private var pillVisible: Bool {
        get {
            if UserDefaults.standard.object(forKey: "pillVisible") == nil { return true }
            return UserDefaults.standard.bool(forKey: "pillVisible")
        }
        set { UserDefaults.standard.set(newValue, forKey: "pillVisible") }
    }

    private var autoQuitSyncEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "autoQuitSyncEnabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "autoQuitSyncEnabled")
        }
        set { UserDefaults.standard.set(newValue, forKey: "autoQuitSyncEnabled") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard
        if let bid = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        setupMenuBar()
        setupPopover()
        setupFloatingPill()
        setupWorkspaceObservers()

        refreshStatus()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.isSyncing else { return }
            self.refreshStatus()
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AI Profiles Sync")
            btn.imagePosition = .imageLeading
            btn.target = self
            btn.action = #selector(statusItemClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupPopover() {
        popover.contentViewController = popoverVC
        popover.behavior = .transient
        popover.animates = true

        popoverVC.onRefresh = { [weak self] in self?.refreshStatus(manual: true) }
        popoverVC.onQuitApp = { NSApp.terminate(nil) }
        popoverVC.onTogglePill = { [weak self] visible in
            guard let self = self else { return }
            self.pillVisible = visible
            if visible {
                self.pillPanel.orderFrontRegardless()
            } else {
                self.popover.performClose(nil)
                self.pillPanel.orderOut(nil)
            }
            self.updateUI()
        }
        popoverVC.onToggleAutoQuitSync = { [weak self] enabled in
            self?.autoQuitSyncEnabled = enabled
            self?.updateUI()
        }
        popoverVC.onSyncCodexBidirectional = { [weak self] in self?.triggerCodexBidirectional() }
        popoverVC.onSyncCodexP2S = { [weak self] in self?.triggerCodexP2S() }
        popoverVC.onSyncAgyBidirectional = { [weak self] in self?.triggerAgyBidirectional() }
        popoverVC.onSyncAgyP2S = { [weak self] in self?.triggerAgyP2S() }
        popoverVC.onSyncAllBidirectional = { [weak self] in self?.triggerSyncAllBidirectional() }
    }

    private func setupFloatingPill() {
        pillPanel = FloatingPillPanel()
        pillPanel.restorePosition()
        pillPanel.pillView.onClick = { [weak self] in
            self?.togglePopoverFromPill()
        }
        pillPanel.pillView.onDragFinished = { [weak self] in
            self?.pillPanel.snapToEdgeAndSave()
        }
        if pillVisible {
            pillPanel.orderFrontRegardless()
        }
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(
            self,
            selector: #selector(handleAppTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    @objc private func handleAppTerminated(_ note: Notification) {
        guard autoQuitSyncEnabled, !isSyncing else { return }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier else { return }
        let isCodex = (bid == "com.openai.codex")
        let isAgy = (bid == "com.google.antigravity")
        guard isCodex || isAgy else { return }

        // Wait 1.5s for SQLite WAL close/checkpoint, then silently sync into whichever side is stopped
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, !self.isSyncing else { return }
            self.service.fetchStatus { snap in
                self.snapshot = snap
                if isCodex, let c = snap.codex {
                    if !c.primary_running && c.s2p_total > 0 {
                        self.runSilentAutoSync(bin: self.service.codexBin, direction: "profile-to-primary", label: "Codex 副→主")
                        return
                    }
                    if !c.profile_running && c.p2s_total > 0 {
                        self.runSilentAutoSync(bin: self.service.codexBin, direction: "primary-to-profile", label: "Codex 主→副")
                        return
                    }
                }
                if isAgy, let a = snap.agy {
                    if !a.primary_running && a.s2p_total > 0 {
                        self.runSilentAutoSync(bin: self.service.agyBin, direction: "profile-to-primary", label: "AGY 副→主")
                        return
                    }
                    if !a.profile_running && a.p2s_total > 0 {
                        self.runSilentAutoSync(bin: self.service.agyBin, direction: "primary-to-profile", label: "AGY 主→副")
                        return
                    }
                }
                self.updateUI()
            }
        }
    }

    private func runSilentAutoSync(bin: String, direction: String, label: String) {
        isSyncing = true
        statusMessage = "退出静默补齐：\(label)…"
        updateUI()
        service.runAction({ svc in
            let res = svc.runCLI(bin, args: ["sync", svc.profileId, "--direction", direction, "--auto-launch-sync"])
            return (res.exitCode == 0, res.exitCode == 0 ? "✓ 已自动静默同步：\(label)" : "⚠️ 自动同步失败：\(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }) { [weak self] _, msg in
            guard let self = self else { return }
            self.isSyncing = false
            self.statusMessage = self.timestamped(msg)
            self.refreshStatus()
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let menu = NSMenu()
            let pillItem = NSMenuItem(title: pillVisible ? "隐藏桌面悬浮按钮" : "显示桌面悬浮按钮", action: #selector(menuTogglePill), keyEquivalent: "")
            pillItem.target = self
            menu.addItem(pillItem)
            let refItem = NSMenuItem(title: "刷新差量", action: #selector(menuRefresh), keyEquivalent: "r")
            refItem.target = self
            menu.addItem(refItem)
            menu.addItem(NSMenuItem.separator())
            let quitItem = NSMenuItem(title: "退出 AI Profiles Sync", action: #selector(menuQuit), keyEquivalent: "q")
            quitItem.target = self
            menu.addItem(quitItem)
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }

        if popover.isShown {
            popover.performClose(nil)
        } else if let btn = statusItem.button {
            refreshStatus()
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func menuTogglePill() {
        pillVisible.toggle()
        if pillVisible { pillPanel.orderFrontRegardless() } else { pillPanel.orderOut(nil) }
        updateUI()
    }

    @objc private func menuRefresh() { refreshStatus(manual: true) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func togglePopoverFromPill() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        refreshStatus()
        let screenMid = (pillPanel.screen ?? NSScreen.main)?.visibleFrame.midX ?? 700
        let edge: NSRectEdge = (pillPanel.frame.midX > screenMid) ? .minX : .maxX
        popover.show(relativeTo: pillPanel.pillView.bounds, of: pillPanel.pillView, preferredEdge: edge)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func timestamped(_ msg: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "[\(f.string(from: Date()))] \(msg)"
    }

    private func refreshStatus(manual: Bool = false) {
        if manual && !isSyncing {
            statusMessage = "正在刷新差量…"
            updateUI()
        }
        service.fetchStatus { [weak self] snap in
            guard let self = self else { return }
            self.snapshot = snap
            if manual && !self.isSyncing {
                self.statusMessage = self.timestamped("已刷新（待同步共 \(snap.totalPending) 项）")
            } else if self.statusMessage == "正在检测同步状态…" {
                self.statusMessage = self.timestamped("就绪（待同步共 \(snap.totalPending) 项）")
            }
            self.updateUI()
        }
    }

    private func updateUI() {
        pillPanel?.pillView.update(snapshot: snapshot, syncing: isSyncing)
        if let btn = statusItem?.button {
            if isSyncing {
                btn.title = " 同步中"
            } else if snapshot.totalPending > 0 {
                btn.title = " \(snapshot.totalPending)"
            } else {
                btn.title = ""
            }
        }
        if popoverVC.isViewLoaded {
            popoverVC.update(
                snapshot: snapshot,
                syncing: isSyncing,
                statusMessage: statusMessage,
                pillVisible: pillVisible,
                autoQuitEnabled: autoQuitSyncEnabled
            )
        }
    }

    private func executeSync(title: String, block: @escaping (ProfileSyncService) -> (Bool, String)) {
        guard !isSyncing else { return }
        isSyncing = true
        statusMessage = "\(title)…"
        updateUI()
        service.runAction(block) { [weak self] _, summary in
            guard let self = self else { return }
            self.isSyncing = false
            self.statusMessage = self.timestamped(summary)
            self.refreshStatus()
        }
    }

    private func triggerCodexBidirectional() {
        executeSync(title: "正在双向同步 Codex") { svc in
            let res = svc.runCLI(svc.codexBin, args: ["sync", svc.profileId, "--bidirectional", "--auto-restart"])
            if res.exitCode == 0 {
                return (true, "✓ Codex 双向同步完成并已恢复窗口")
            }
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, "⚠️ Codex 同步中止：\(err.isEmpty ? "exit \(res.exitCode)" : err)")
        }
    }

    private func triggerCodexP2S() {
        executeSync(title: "正在单向同步 Codex (主→副)") { svc in
            let res = svc.runCLI(svc.codexBin, args: ["sync", svc.profileId, "--direction", "primary-to-profile", "--include-history", "--auto-restart"])
            if res.exitCode == 0 {
                return (true, "✓ Codex 主→副 同步完成（未影响主号）")
            }
            return (false, "⚠️ Codex 主→副 失败：\(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func triggerAgyBidirectional() {
        executeSync(title: "正在双向同步 Antigravity") { svc in
            let res = svc.runCLI(svc.agyBin, args: ["sync", svc.profileId, "--bidirectional", "--auto-restart"])
            if res.exitCode == 0 {
                return (true, "✓ Antigravity 双向同步完成并已恢复窗口")
            }
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, "⚠️ AGY 同步中止：\(err.isEmpty ? "exit \(res.exitCode)" : err)")
        }
    }

    private func triggerAgyP2S() {
        executeSync(title: "正在单向同步 Antigravity (主→副)") { svc in
            let res = svc.runCLI(svc.agyBin, args: ["sync", svc.profileId, "--direction", "primary-to-profile", "--include-history", "--auto-restart"])
            if res.exitCode == 0 {
                return (true, "✓ Antigravity 主→副 同步完成（未影响主号）")
            }
            return (false, "⚠️ AGY 主→副 失败：\(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func triggerSyncAllBidirectional() {
        let snap = self.snapshot
        executeSync(title: "正在一键双向同步全部") { svc in
            var notes: [String] = []
            var allOk = true

            if let c = snap.codex, (c.p2s_total > 0 || c.s2p_total > 0) {
                if c.primary_active_tasks.isEmpty && c.profile_active_tasks.isEmpty {
                    let r = svc.runCLI(svc.codexBin, args: ["sync", svc.profileId, "--bidirectional", "--auto-restart"])
                    if r.exitCode == 0 { notes.append("Codex✓") } else { allOk = false; notes.append("Codex失败") }
                } else {
                    notes.append("Codex活跃跳过")
                }
            }
            if let a = snap.agy, (a.p2s_total > 0 || a.s2p_total > 0) {
                if a.primary_active_tasks.isEmpty && a.profile_active_tasks.isEmpty {
                    let r = svc.runCLI(svc.agyBin, args: ["sync", svc.profileId, "--bidirectional", "--auto-restart"])
                    if r.exitCode == 0 { notes.append("AGY✓") } else { allOk = false; notes.append("AGY失败") }
                } else {
                    notes.append("AGY活跃跳过")
                }
            }
            if notes.isEmpty {
                return (true, "✓ 均已最新，无需同步")
            }
            return (allOk, (allOk ? "✓ 完成：" : "⚠️ 部分完成：") + notes.joined(separator: " · "))
        }
    }
}

// MARK: - Main Entry

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
