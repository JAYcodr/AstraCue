import SwiftUI
import AppKit

@main struct Smoke {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard ProcessInfo.processInfo.environment["ASTRACUE_TEST"] == "fixture" else { fatalError() }
        Dial.registerFonts()
        let m = Model()
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .darkAqua)
        func snapshot(_ name: String, compact: Bool = false) async throws {
            let size = CGSize(width: compact ? 560 : 388, height: compact ? 158 : 668)
            let root = PanelContent(compact: compact, switchMode: {}, hide: {})
                .environmentObject(m).frame(width: size.width,height: size.height)
            let v = NSHostingView(rootView: root)
            panel.contentView = v
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: -4000,y: -4000))
            panel.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(350))
            v.layoutSubtreeIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/"+name+".png"))
        }
        func click(_ x: CGFloat, _ top: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(350))
            let point = NSPoint(x: x, y: panel.frame.height - top)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        func waitForJob() async throws {
            for _ in 0..<500 where m.busy { try await Task.sleep(for: .milliseconds(60)) }
            precondition(!m.busy && m.error == nil, m.error ?? "timeout")
        }
        try await snapshot("empty")
        try await click(190,502)
        try await waitForJob()
        precondition(m.accounts.count == 5 && m.picked.count == 2 && m.pickedOff == 0)
        try await snapshot("imported")
        try await click(201,250)
        precondition(m.hasAll && m.pickedOff == 3,"unexpected selection \(m.selected)")
        try await click(315,250)
        precondition(m.picked.count == 3 && m.pickedOff == 3)
        try await snapshot("offOnly")
        try await click(44,442)
        try await click(44,493)
        precondition(m.picked.map(\.id) == ["spare"])
        try await snapshot("selected")
        try await click(198,626)
        try await waitForJob()
        precondition(m.count("match") == 1 && m.accounts[1].off)
        m.select()
        m.start()
        try await waitForJob()
        precondition(m.completed == 5 && m.count("match") == 2 && m.count("mismatch") == 2 && m.count("unknown") == 1)
        try await snapshot("results")
        try await snapshot("compact",compact:true)
        m.refresh()
        try await waitForJob()
        precondition(m.hasAll && m.completed == 5)
        m.start()
        m.stop()
        precondition(!m.busy)
        print("Swift selection, off-only, all, results, refresh and cancellation OK")
    }
}
