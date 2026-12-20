import AppKit
import SwiftUI

struct HoverCard: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(Dial.orange).frame(width: 6, height: 6)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            }
            Text(detail).font(.system(size: 12)).lineSpacing(2)
                .foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 206, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 11)
        .background(Color(white: 0.135), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.14)))
    }
}

// A separate mouse-transparent panel also works outside the 84pt quick look.
@MainActor final class HoverHelp {
    static let shared = HoverHelp()
    private weak var owner: HelpAnchor?
    private var delay: Task<Void,Never>?
    private let panel: NSPanel = {
        let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.hidesOnDeactivate = false
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        return w
    }()

    func enter(_ anchor: HelpAnchor) {
        dismiss()
        owner = anchor
        delay = Task { [weak anchor] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let anchor, owner === anchor,
                  let window = anchor.window, window.isVisible,
                  anchor.visibleRect.contains(anchor.convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
            display(anchor)
        }
    }

    func display(_ anchor: HelpAnchor) {
        guard let window = anchor.window, let screen = window.screen ?? NSScreen.main else { return }
        let view = NSHostingView(rootView: HoverCard(title: anchor.title, detail: anchor.detail))
        let size = view.fittingSize
        let bounds = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let x = min(max(rect.midX - size.width/2, bounds.minX), bounds.maxX - size.width)
        let below = rect.minY - size.height - 6
        let y = below >= bounds.minY ? below : min(rect.maxY + 6, bounds.maxY - size.height)
        panel.contentView = view
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
        panel.orderFrontRegardless()
    }

    func dismiss(_ anchor: HelpAnchor? = nil) {
        if let anchor, owner !== anchor { return }
        delay?.cancel()
        delay = nil
        owner = nil
        panel.parent?.removeChildWindow(panel)
        if panel.isVisible { panel.orderOut(nil) }
    }
}

final class HelpAnchor: NSView {
    var title = ""
    var detail = ""
    private var area: NSTrackingArea?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { HoverHelp.shared.enter(self) }
    override func mouseExited(with event: NSEvent) { HoverHelp.shared.dismiss(self) }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { HoverHelp.shared.dismiss(self) }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct HelpRegion: NSViewRepresentable {
    let title: String
    let detail: String
    func makeNSView(context: Context) -> HelpAnchor { HelpAnchor() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HelpAnchor, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
    func updateNSView(_ view: HelpAnchor, context: Context) {
        if view.title != title || view.detail != detail { HoverHelp.shared.dismiss(view) }
        view.title = title
        view.detail = detail
    }
}

extension View {
    func hoverHelp(_ title: String, _ detail: String) -> some View {
        background(HelpRegion(title: title, detail: detail))
            .accessibilityLabel(Text(title)).accessibilityHint(Text(detail))
    }
}
