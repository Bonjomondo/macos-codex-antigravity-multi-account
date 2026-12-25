import Cocoa
import SwiftUI
import UserNotifications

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

        iconView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AI Profiles")
        iconView.contentTintColor = .labelColor
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        iconView.frame = NSRect(x: 24, y: (frameRect.height - 18) / 2, width: 18, height: 18)
        addSubview(iconView)

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = NSRect(x: 43, y: (frameRect.height - 17) / 2, width: 45, height: 17)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(state: AppState) {
        if state.isBusy || state.isAddingAccount {
            dotView.layer?.backgroundColor = NSColor.systemTeal.cgColor
            iconView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Busy")
            label.stringValue = "处理中"
            label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            return
        }

        if state.mode == .switcher {
            iconView.image = NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: "Switcher")
            if let pct = state.activeMenuBarPercent {
                dotView.layer?.backgroundColor = (pct >= 50 ? NSColor.systemGreen : (pct >= 20 ? NSColor.systemOrange : NSColor.systemRed)).cgColor
                label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
                label.stringValue = "\(pct)%"
            } else {
                dotView.layer?.backgroundColor = NSColor.systemBlue.cgColor
                label.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
                label.stringValue = "切号"
            }
        } else {
            iconView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Sync")
            let total = state.dualTotalPending
            if state.dualHasActiveTask {
                dotView.layer?.backgroundColor = NSColor.systemOrange.cgColor
                label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
                label.stringValue = total > 0 ? "\(total)" : "忙"
            } else if total > 0 {
                dotView.layer?.backgroundColor = NSColor.systemBlue.cgColor
                label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
                label.stringValue = "+\(total)"
            } else {
                dotView.layer?.backgroundColor = NSColor.systemGreen.cgColor
                label.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
                label.stringValue = "已同步"
            }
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
        if !isDragging && hypot(dx, dy) > 4.0 { isDragging = true }
        if isDragging {
            win.setFrameOrigin(NSPoint(x: initialWindowOrigin.x + dx, y: initialWindowOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging { onDragFinished?() } else { onClick?() }
        isDragging = false
    }
}

final class FloatingPillPanel: NSPanel {
    let pillView: PillContentView

    init() {
        let rect = NSRect(x: 0, y: 0, width: 98, height: 34)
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
            setFrameOrigin(NSPoint(
                x: min(max(x, vf.minX + 10), vf.maxX - frame.width - 10),
                y: min(max(y, vf.minY + 10), vf.maxY - frame.height - 10)
            ))
        } else {
            setFrameOrigin(NSPoint(x: vf.maxX - frame.width - 14, y: vf.maxY - 120))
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

// MARK: - AppDelegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private var statusItem: NSStatusItem!
    private var pillPanel: FloatingPillPanel!
    private let popover = NSPopover()
    private var statusTimer: Timer?
    private var quotaTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bid = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        state.onVisualStateChanged = { [weak self] in
            self?.syncChrome()
        }

        setupMenuBar()
        setupPopover()
        setupFloatingPill()
        setupWorkspaceObservers()

        state.refreshLaunchAtLoginStatus()
        state.refreshAll(includeQuotasIfStale: true)

        statusTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, !self.state.isBusy else { return }
                self.state.refreshAll()
            }
        }
        quotaTimer = Timer.scheduledTimer(withTimeInterval: 300.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, !self.state.isBusy else { return }
                self.state.refreshQuotas()
            }
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AI Profiles")
            btn.imagePosition = .imageLeading
            btn.target = self
            btn.action = #selector(statusItemClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupPopover() {
        let rootView = PopoverRootView(
            state: state,
            onClose: { [weak self] in self?.popover.performClose(nil) },
            onQuit: { NSApp.terminate(nil) }
        )
        let hc = NSHostingController(rootView: rootView)
        hc.sizingOptions = .preferredContentSize
        popover.contentViewController = hc
        popover.behavior = .transient
        popover.animates = true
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
        if state.settings.showFloatingPill {
            pillPanel.orderFrontRegardless()
        }
    }

    private func setupWorkspaceObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleAppTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    @objc private func handleAppTerminated(_ note: Notification) {
        guard state.mode == .dual, state.settings.autoQuitSync, !state.isBusy else { return }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier else { return }
        let isCodex = (bid == "com.openai.codex")
        let isAgy = (bid == "com.google.antigravity")
        guard isCodex || isAgy else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.state.mode == .dual, !self.state.isBusy else { return }
            self.state.refreshAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard self.state.mode == .dual, !self.state.isBusy else { return }
                if isCodex, let c = self.state.codexDual {
                    if !c.primary_running && c.s2p_total > 0 {
                        self.state.runSilentQuitSync(bin: self.state.cli.codexBin, direction: "profile-to-primary", label: "Codex 副→主")
                    } else if !c.profile_running && c.p2s_total > 0 {
                        self.state.runSilentQuitSync(bin: self.state.cli.codexBin, direction: "primary-to-profile", label: "Codex 主→副")
                    }
                }
                if isAgy, let a = self.state.agyDual {
                    if !a.primary_running && a.s2p_total > 0 {
                        self.state.runSilentQuitSync(bin: self.state.cli.agyBin, direction: "profile-to-primary", label: "AGY 副→主")
                    } else if !a.profile_running && a.p2s_total > 0 {
                        self.state.runSilentQuitSync(bin: self.state.cli.agyBin, direction: "primary-to-profile", label: "AGY 主→副")
                    }
                }
            }
        }
    }

    private func syncChrome() {
        if state.settings.showFloatingPill {
            pillPanel?.orderFrontRegardless()
        } else {
            pillPanel?.orderOut(nil)
        }
        pillPanel?.pillView.update(state: state)

        if let btn = statusItem?.button {
            if state.mode == .switcher {
                btn.image = NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: "AI Account Switcher")
                if state.isBusy {
                    btn.title = " 切换中"
                } else if state.settings.showMenuBarPercentage, let pct = state.activeMenuBarPercent {
                    btn.title = " \(pct)%"
                } else {
                    btn.title = ""
                }
            } else {
                btn.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AI Profiles Sync")
                if state.isBusy {
                    btn.title = " 同步中"
                } else if state.dualTotalPending > 0 {
                    btn.title = " \(state.dualTotalPending)"
                } else if state.settings.showMenuBarPercentage, let pct = state.activeMenuBarPercent {
                    btn.title = " \(pct)%"
                } else {
                    btn.title = ""
                }
            }
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let menu = NSMenu()
            let modeTitle = state.mode == .dual ? "切换到单实例切换模式…" : "切换到双开并行模式…"
            let modeItem = NSMenuItem(title: modeTitle, action: #selector(menuSwitchMode), keyEquivalent: "")
            modeItem.target = self
            menu.addItem(modeItem)

            let pillItem = NSMenuItem(title: state.settings.showFloatingPill ? "隐藏桌面悬浮按钮" : "显示桌面悬浮按钮", action: #selector(menuTogglePill), keyEquivalent: "")
            pillItem.target = self
            menu.addItem(pillItem)

            let refItem = NSMenuItem(title: "刷新状态与额度", action: #selector(menuRefresh), keyEquivalent: "r")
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
            state.refreshAll(includeQuotasIfStale: true)
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func togglePopoverFromPill() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        state.refreshAll(includeQuotasIfStale: true)
        let screenMid = (pillPanel.screen ?? NSScreen.main)?.visibleFrame.midX ?? 700
        let edge: NSRectEdge = (pillPanel.frame.midX > screenMid) ? .minX : .maxX
        popover.show(relativeTo: pillPanel.pillView.bounds, of: pillPanel.pillView, preferredEdge: edge)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func menuSwitchMode() {
        let target: AppMode = state.mode == .dual ? .switcher : .dual
        state.route = .confirmModeSwitch(target)
        if !popover.isShown, let btn = statusItem.button {
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func menuTogglePill() {
        let next = !state.settings.showFloatingPill
        state.updateSetting(key: "showFloatingPill", jsonValue: next ? "true" : "false")
    }

    @objc private func menuRefresh() {
        state.refreshAll(manual: true)
        state.refreshQuotas(force: true)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

// MARK: - Main Entry

@main
enum MainEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
