import SwiftUI
import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    let updates = AppUpdate(.standard)

    @objc func checkUpdates() { updates.select() }
    @objc func toggleChecks() { updates.toggleCheck() }
    @objc func toggleDownloads() { updates.toggleDownload() }

    func addUpdates(_ menu: NSMenu) {
        menu.addItem(withTitle: updates.title, action: #selector(checkUpdates), keyEquivalent: "").target = self
        let settings = menu.addItem(withTitle: "更新设置", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        settings.submenu = sub
        sub.addItem(withTitle: updates.installedVersion, action: nil, keyEquivalent: "")
        let check = sub.addItem(withTitle: "每天自动检查更新", action: #selector(toggleChecks), keyEquivalent: "")
        check.target = self
        check.state = updates.automatic ? .on : .off
        if updates.automatic {
            let download = sub.addItem(withTitle: "后台下载更新", action: #selector(toggleDownloads), keyEquivalent: "")
            download.target = self
            download.state = updates.autoDownload ? .on : .off
        }
    }
    lazy var orbit = Orbit(model)
    lazy var notch = RiskNotch(orbit)

    private var observatoryWindow: NSWindow?
    @objc func showObservatory() {
        if observatoryWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ObservatoryDashboard()))
            window.title = "Observatory · 网关观测"
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            observatoryWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        observatoryWindow?.makeKeyAndOrderFront(nil)
    }

    private var pulseWindow: NSWindow?
    @objc func showPulse() {
        if pulseWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: PulseDashboard(model: model)))
            window.title = "Pulse · 异常与每日简报"
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            pulseWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        pulseWindow?.makeKeyAndOrderFront(nil)
        model.pulseInbox = PulseInbox()
        updateStatus()
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === observatoryWindow {
            observatoryWindow = nil
        }
        if let window = notification.object as? NSWindow, window === pulseWindow {
            pulseWindow = nil
        }
    }

    private var orbitWindow: NSWindow?
    @objc func showOrbit() {
        if orbitWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: OrbitDashboard(orbit: orbit)))
            window.title = "Orbit · 窗口与预算"
            window.isReleasedWhenClosed = false
            window.center()
            orbitWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        orbitWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func toggleOrbit() {
        orbit.toggle()
        model.orbitOn = orbit.enabled
    }
    @objc func restoreOrbit(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { orbit.restore(id) }
    }
    @objc func reviewOrbit(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { orbit.review(id, test: item.tag == 1) }
    }
    @objc func ackOrbit(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { orbit.acknowledge(id) }
    }
    func addOrbit(_ menu: NSMenu) {
        menu.addItem(withTitle: "Observatory · 网关观测…", action: #selector(showObservatory), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Pulse · 异常与每日简报…", action: #selector(showPulse), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let toggle = menu.addItem(withTitle: "Orbit · Luna 6 自动预热", action: #selector(toggleOrbit), keyEquivalent: "")
        menu.addItem(withTitle: "窗口与预算…    今日已预留 \(orbit.budget.reserved(at: Date())) / \(orbit.budget.limit) 条", action: #selector(showOrbit), keyEquivalent: "").target = self
        toggle.state = orbit.enabled ? .on : .off
        toggle.target = self
        menu.addItem(withTitle: orbit.enabled ? orbit.status : "每个窗口 3 条 Luna 6 请求，会消耗额度", action: nil, keyEquivalent: "")
        if !orbit.lastEvent.isEmpty { menu.addItem(withTitle: orbit.lastEvent, action: nil, keyEquivalent: "") }
        for id in orbit.risks {
            let entry = menu.addItem(withTitle: "⚠ " + orbit.name(id) + " · 已暂停", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.addItem(withTitle: orbit.records[id]?.risk ?? "", action: nil, keyEquivalent: "")
            func action(_ title: String, _ sel: Selector, tag: Int = 0) {
                let i = sub.addItem(withTitle: title, action: sel, keyEquivalent: "")
                i.target = self
                i.representedObject = id
                i.tag = tag
            }
            action("查看详情", #selector(reviewOrbit(_:)))
            action("6.3 Astra 复检（消耗额度）", #selector(reviewOrbit(_:)), tag: 1)
            if orbit.pending.contains(id) { action("已知晓，继续暂停", #selector(ackOrbit(_:))) }
            action("重新加入预热池", #selector(restoreOrbit(_:)))
            entry.submenu = sub
        }
    }
    @objc func movedScreen() { notch.reposition() }
    @objc func woke() {
        notch.reposition()
        if orbit.enabled { orbit.start() }
    }
    let panel = CuePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var item: NSStatusItem!
    var compact = false
    var monitor: Any?
    var revision = 0
    var hosting: NSHostingView<AnyView>?
    var renderedCompact: Bool?
    var originKey: String { compact ? "compactOrigin" : "fullOrigin" }

    func updateStatus() {
        let pulse = model.pulseInbox.title
        let expanded = model.testing || !pulse.isEmpty
        item.length = expanded ? NSStatusItem.variableLength : NSStatusItem.squareLength
        item.button?.imagePosition = expanded ? .imageLeading : .imageOnly
        item.button?.title = model.testing ? " \(model.completed)/\(model.batch.count)" : (pulse.isEmpty ? "" : " " + pulse)
        item.button?.toolTip = "AstraCue · 左键打开，右键更多 · 本轮不匹配 \(model.count("mismatch"))" + (pulse.isEmpty ? "" : " · Pulse " + pulse)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.busy = { [weak self] in
            guard let self else { return true }
            return self.model.busy || self.orbit.working
        }
        updates.start()
        Dial.registerFonts()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "touchid", accessibilityDescription: "AstraCue")
            button.toolTip = "AstraCue · 左键打开，右键更多"
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            button.action = #selector(toggle)
        }
        model.statusChanged = { [weak self] in self?.updateStatus() }
        panel.dismiss = { [weak self] in self?.hide() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.title = "AstraCue"
        panel.delegate = self
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown,.rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible, !self.model.pinned else { return }
            self.hide()
        }
        model.orbitOn = orbit.enabled
        model.orbitMenu = { [weak self] in
            guard let self else { return }
            let menu = NSMenu()
            self.addOrbit(menu)
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        orbit.showPanel = { [weak self] in self?.model.lab = 0; self?.full() }
        orbit.changed = { [weak self] in
            guard let self else { return }
            self.model.orbitRisks = self.orbit.records.compactMapValues(\.risk)
            self.notch.sync()
        }
        model.beforeCheck = { [weak self] in self?.orbit.manualWillStart() }
        model.finishedCheck = { [weak self] in self?.orbit.manual($0) }
        NotificationCenter.default.addObserver(self, selector: #selector(movedScreen), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        show()
        model.refresh()
        orbit.start()
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSWindow === panel, panel.isVisible else { return }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: originKey)
    }

    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "账号面板", action: #selector(full), keyEquivalent: "").target = self
            menu.addItem(withTitle: "贴顶快览", action: #selector(mini), keyEquivalent: "").target = self
            if model.hasResults {
                menu.addItem(withTitle: "复制已测结果", action: #selector(copyResults), keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            addOrbit(menu)
            menu.addItem(.separator())
            addUpdates(menu)
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 AstraCue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isVisible { hide() } else { show() }
    }
    @objc func copyResults() { model.copySummary() }
    @objc func mini() { compact = true; show() }
    @objc func full() { compact = false; show() }

    func show() {
        HoverHelp.shared.dismiss()
        revision += 1
        let saved = UserDefaults.standard.string(forKey: originKey).map(NSPointFromString)
        let screen = NSScreen.screens.first { screen in
            saved.map { screen.visibleFrame.contains($0) } ?? false
        } ?? item.button?.window?.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(visible.width - 20, compact ? 422 : 388)
        let height = min(visible.height - 18, compact ? 84 : 668)
        let defaultOrigin = NSPoint(
            x: compact ? visible.midX - width/2 : visible.maxX - width - 12,
            y: visible.maxY - height - (compact ? 0 : 10)
        )
        let origin: NSPoint
        if let saved,
           saved.x >= visible.minX - 40, saved.x + width <= visible.maxX + 40,
           saved.y >= visible.minY - 40, saved.y + height <= visible.maxY + 40 {
            origin = saved
        } else {
            origin = defaultOrigin
        }
        let rect = NSRect(origin: origin, size: NSSize(width: width, height: height))
        if renderedCompact != compact || panel.frame.size != rect.size {
            let view = PanelContent(compact: compact, switchMode: { [weak self] in
                guard let self else { return }
                self.compact.toggle()
                self.show()
            }, hide: { [weak self] in self?.hide() })
                .environmentObject(model).frame(width: width, height: height)
            if let hosting {
                hosting.rootView = AnyView(view)
            } else {
                let host = NSHostingView(rootView: AnyView(view))
                host.sizingOptions = []
                hosting = host
                panel.contentView = host
            }
            renderedCompact = compact
        }
        if panel.frame != rect { panel.setFrame(rect, display: true) }
        panel.alphaValue = Theme.reduceMotion ? 1 : 0
        panel.becomesKeyOnlyIfNeeded = true
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = Theme.reduceMotion ? 0 : 0.16
            panel.animator().alphaValue = 1
        }
        model.revealTick += 1
    }

    func hide() {
        HoverHelp.shared.dismiss()
        revision += 1
        let stamp = revision
        NSAnimationContext.runAnimationGroup {
            $0.duration = Theme.reduceMotion ? 0 : 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, stamp == self.revision else { return }
                self.panel.orderOut(nil)
            }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        full()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        orbit.stop()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if model.busy { model.stop() }
        updates.finish()
    }
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--after-update",
   let old = Int32(CommandLine.arguments[2]), old > 1 {
    for _ in 0..<300 {
        if kill(old, 0) != 0 { break }
        usleep(50000)
    }
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = App()
application.delegate = delegate
application.run()
