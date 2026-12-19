import SwiftUI
import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var item: NSStatusItem!
    var compact = false
    var monitor: Any?
    var revision = 0
    var fullOrigin: NSPoint?
    var compactOrigin: NSPoint?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Dial.registerFonts()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "touchid", accessibilityDescription: "AstraCue")
            button.toolTip = "AstraCue · 左键打开，右键更多"
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            button.action = #selector(toggle)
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
            guard let self, self.panel.isVisible, !self.model.pinned else { return }
            self.hide()
        }
        show()
    }

    func windowDidMove(_ notification: Notification) {
        guard panel.isVisible else { return }
        if compact { compactOrigin = panel.frame.origin } else { fullOrigin = panel.frame.origin }
    }

    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "账号面板", action: #selector(full), keyEquivalent: "").target = self
            menu.addItem(withTitle: "贴顶快览", action: #selector(mini), keyEquivalent: "").target = self
            if model.hasResults {
                menu.addItem(withTitle: "复制本轮结果", action: #selector(copyResults), keyEquivalent: "").target = self
            }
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
        revision += 1
        let screen = item.button?.window?.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(visible.width - 20, compact ? 560 : 388)
        let height = min(visible.height - 18, compact ? 158 : 668)
        let defaultOrigin = NSPoint(
            x: compact ? visible.midX - width/2 : visible.maxX - width - 12,
            y: visible.maxY - height - (compact ? 0 : 10)
        )
        let saved = compact ? compactOrigin : fullOrigin
        let origin: NSPoint
        if let saved,
           saved.x >= visible.minX - 40, saved.x + width <= visible.maxX + 40,
           saved.y >= visible.minY - 40, saved.y + height <= visible.maxY + 40 {
            origin = saved
        } else {
            origin = defaultOrigin
        }
        let rect = NSRect(origin: origin, size: NSSize(width: width, height: height))
        let view = PanelContent(compact: compact, switchMode: { [weak self] in
            guard let self else { return }
            self.compact.toggle()
            self.show()
        }, hide: { [weak self] in self?.hide() })
            .environmentObject(model).frame(width: width, height: height)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(rect, display: true)
        panel.alphaValue = Theme.reduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = Theme.reduceMotion ? 0 : 0.16
            panel.animator().alphaValue = 1
        }
        model.revealTick += 1
    }

    func hide() {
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
        if let monitor { NSEvent.removeMonitor(monitor) }
        if model.busy { model.stop() }
    }
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = App()
application.delegate = delegate
application.run()
