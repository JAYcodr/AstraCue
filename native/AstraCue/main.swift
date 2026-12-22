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
            window.appearance = NSAppearance(named: .darkAqua)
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
            window.appearance = NSAppearance(named: .darkAqua)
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
            window.appearance = NSAppearance(named: .darkAqua)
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
    private let radio = GatewayRadio()
    @objc func toggleRadio() { radio.set(!radio.active) }
    @objc func openLab() { model.ticketPreview = nil; model.lab = 1; full() }
    @objc func toggleSound() { model.sound.toggle() }
    @objc func openPage(_ sender: NSMenuItem) {
        guard let page = Model.Page(rawValue: sender.title) else { return }
        model.navigate(page)
        full()
    }

    private func toolsMenu(statusBar: Bool) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        if statusBar {
            for page in Model.Page.allCases {
                let icon = switch page {
                case .accounts: "touchid"
                case .timeline: "clock.arrow.circlepath"
                case .dot: "person.2"
                }
                add(page.rawValue, icon, #selector(openPage(_:)))
            }
            if model.hasResults { add("复制各账号最近结果", "doc.on.doc", #selector(copyResults)) }
            menu.addItem(.separator())
        }
        add("异常简报…", "waveform.path.ecg", #selector(showPulse))
        add("指纹实验室…", "waveform", #selector(openLab))
        add("网关观测…", "binoculars", #selector(showObservatory))
        add("窗口与预算…", "chart.bar", #selector(showOrbit))
        let warmup = menu.addItem(withTitle: orbit.enabled ? "自动预热 · 已开启" : "自动预热 · 已关闭", action: nil, keyEquivalent: "")
        warmup.image = NSImage(systemSymbolName: "flame", accessibilityDescription: nil)
        let settings = NSMenu()
        warmup.submenu = settings
        settings.addItem(withTitle: "每轮消耗 3 条 Luna 6 请求", action: nil, keyEquivalent: "")
        settings.addItem(withTitle: "今日已预留 \(orbit.budget.reserved(at: Date())) / \(orbit.budget.limit) 条", action: nil, keyEquivalent: "")
        if orbit.enabled { settings.addItem(withTitle: orbit.status, action: nil, keyEquivalent: "") }
        if !orbit.lastEvent.isEmpty { settings.addItem(withTitle: orbit.lastEvent, action: nil, keyEquivalent: "") }
        settings.addItem(.separator())
        settings.addItem(withTitle: orbit.enabled ? "关闭自动预热" : "开启自动预热", action: #selector(toggleOrbit), keyEquivalent: "").target = self
        if !orbit.risks.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "风险暂停"))
            addRisks(menu)
        }
        menu.addItem(.separator())
        add("贴顶快览", "rectangle.compress.vertical", #selector(mini))
        let sound = menu.addItem(withTitle: "提示音", action: #selector(toggleSound), keyEquivalent: "")
        sound.target = self
        sound.state = model.sound ? .on : .off
        let station = menu.addItem(withTitle: "网关声呐电台", action: #selector(toggleRadio), keyEquivalent: "")
        station.target = self
        station.state = radio.active ? .on : .off
        if statusBar {
            menu.addItem(.separator())
            addUpdates(menu)
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 AstraCue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        return menu
    }

    private func addRisks(_ menu: NSMenu) {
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
    private var fullSize = NSSize(width: 596, height: 760)

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        let visible = panel.occlusionState.contains(.visible)
        if model.panelVisible != visible { model.panelVisible = visible }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard notification.object as? NSWindow === panel, !compact else { return }
        fullSize = panel.frame.size
    }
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
        if UserDefaults.standard.bool(forKey: "gatewayRadio") { radio.set(true) }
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
        panel.dismiss = { [weak self] in
            guard let self else { return }
            if self.model.ticketPreview != nil { self.model.ticketPreview = nil }
            else { self.hide() }
        }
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
            // Screenshot selection and clicks in other apps belong outside the mini HUD.
            guard let self, self.panel.isVisible,
                  CuePanel.dismissesOnOutsideClick(compact: self.compact, pinned: self.model.pinned) else { return }
            self.hide()
        }
        model.orbitOn = orbit.enabled
        model.toolsMenu = { [weak self] in
            guard let self else { return }
            let menu = self.toolsMenu(statusBar: false)
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        orbit.showPanel = { [weak self] in self?.model.lab = 0; self?.full() }
        orbit.changed = { [weak self] in
            guard let self else { return }
            self.model.orbitRisks = self.orbit.records.compactMapValues(\.risk)
            self.notch.sync()
        }
        model.refreshQuotas = { [weak self] in self?.orbit.refreshOnly() }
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
            item.menu = toolsMenu(statusBar: true)
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isVisible { hide() } else { show() }
    }
    @objc func copyResults() { model.copySummary() }
    private var folding: Task<Void, Never>?
    private var canFold: Bool {
        panel.isVisible && model.page == .accounts && model.lab == 0 && model.matrixMotion && !Theme.reduceMotion
    }

    @objc func mini() {
        guard !compact && canFold else { compact = true; show(); return }
        guard folding == nil else { return }
        model.foldedPrint = true
        folding = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(245)) } catch { return }
            guard let self else { return }
            self.folding = nil
            self.compact = true
            self.show()
        }
    }
    @objc func full() {
        let expand = compact && canFold
        compact = false
        show()
        if expand {
            model.foldedPrint = true
            folding = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
                self?.model.foldedPrint = false
                self?.folding = nil
            }
        }
    }

    private func cancelFold() {
        folding?.cancel()
        folding = nil
        model.foldedPrint = false
    }

    func show() {
        cancelFold()
        HoverHelp.shared.dismiss()
        revision += 1
        let saved = UserDefaults.standard.string(forKey: originKey).map(NSPointFromString)
        let screen = NSScreen.screens.first { screen in
            saved.map { screen.visibleFrame.contains($0) } ?? false
        } ?? item.button?.window?.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(visible.width - 20, compact ? 422 : fullSize.width)
        let height = min(visible.height - 18, compact ? 84 : fullSize.height)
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
        if renderedCompact != compact {
            panel.minSize = .zero
            if compact { panel.styleMask.remove(.resizable) }
            else {
                panel.styleMask.insert(.resizable)
                panel.minSize = NSSize(width: min(596, width), height: min(680, height))
            }
        }
        if renderedCompact != compact || panel.frame.size != rect.size {
            let view = PanelContent(compact: compact, switchMode: { [weak self] in
                guard let self else { return }
                if self.compact { self.full() } else { self.mini() }
            }, hide: { [weak self] in self?.hide() })
                .environmentObject(model).frame(maxWidth: .infinity, maxHeight: .infinity)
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
        if !panel.isVisible { panel.alphaValue = Theme.reduceMotion ? 1 : 0 }
        panel.becomesKeyOnlyIfNeeded = true
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = Theme.reduceMotion ? 0 : 0.16
            panel.animator().alphaValue = 1
        }
        model.revealTick += 1
        quotaPolling?.cancel()
        if !compact {
            quotaPolling = Task { [weak self] in
                while !Task.isCancelled {
                    guard let app = self, app.panel.isVisible else { return }
                    if app.model.imported && !app.model.busy && app.model.page == .accounts {
                        app.orbit.refreshOnly(cached: true)
                    }
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }

    private var quotaPolling: Task<Void, Never>?
    func hide() {
        model.ticketPreview = nil
        cancelFold()
        quotaPolling?.cancel()
        HoverHelp.shared.dismiss()
        revision += 1
        let stamp = revision
        NSAnimationContext.runAnimationGroup {
            $0.duration = Theme.reduceMotion ? 0 : 0.12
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
