// Adapted from NanmiCoder/TodoCue (5ddfb11), MIT. See TodoCue-LICENSE.
import AppKit
import SwiftUI
import Combine

/// Non-activating panel merged with the camera notch. It may become key only while expanded, so the
/// quick-add field can take typing without activating TodoCue or stealing focus while collapsed.
final class NotchWindow: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that reacts to the first click even while the panel is not key, and reports the
/// pointer entering its bounds. The notch sits in the menu bar, where global mouse-moved monitors
/// are not delivered, so the tracking area is what reliably starts hover detection.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var onExit: (() -> Void)?
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onExit?() }
    var onPointerEntered: (() -> Void)?
    private var tracking: NSTrackingArea?

    required init(rootView: Content) { super.init(rootView: rootView) }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerEntered?()
    }
}

struct NotchShape: Shape {
    var corner: CGFloat
    var animatableData: CGFloat {
        get { corner }
        set { corner = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = max(0, min(corner, rect.width / 2, rect.height))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

enum NotchLayout {
    /// Width of the notch drawn on displays without a camera housing, close to the 16" MacBook's.
    static let virtualNotchWidth: CGFloat = 185
    /// Height used when the screen shows no menu bar (auto-hidden, or a display without its own).
    static let virtualNotchFallbackHeight: CGFloat = 24

    /// A notch for a display without one: centred in the menu bar and exactly as tall as it, so
    /// the expanded card still starts just below the bar. Coordinates are AppKit's.
    static func virtualNotch(screen: CGRect, visible: CGRect) -> CGRect {
        let menuBar = screen.maxY - visible.maxY
        let height = menuBar >= 18 ? menuBar : virtualNotchFallbackHeight
        let width = min(virtualNotchWidth, screen.width)
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
    }

    /// Expanded card: hangs from the top edge, centered on the notch, clamped into the screen.
    static func expandedFrame(notch: CGRect, screen: CGRect, contentHeight: CGFloat, width: CGFloat, maxHeight: CGFloat) -> CGRect {
        let w = min(width, screen.width)
        let h = min(maxHeight, screen.height, max(0, contentHeight) + notch.height)
        let x = min(max(screen.minX, notch.midX - w / 2), screen.maxX - w)
        return CGRect(x: x, y: screen.maxY - h, width: w, height: h)
    }
}

struct RiskCard: View {
    let orbit: Orbit
    let ids: [String]
    let expanded: Bool
    let inset: CGFloat
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Dial.orange)
                Text("\(ids.count) 个账号待处理").fontWeight(.semibold)
                if expanded {
                    Spacer()
                    Text("已暂停预热").foregroundStyle(.secondary)
                }
            }.frame(height: 24)
            if expanded {
                ForEach(ids.prefix(3), id: \.self) { id in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(orbit.name(id)).fontWeight(.medium)
                            Spacer()
                            Text(orbit.records[id]?.risk ?? "").foregroundStyle(.orange).lineLimit(1)
                        }
                        HStack(spacing: 14) {
                            Button("查看详情") { orbit.review(id, test: false) }
                            Button("Astra 复检") { orbit.review(id, test: true) }
                                .help("使用 6.3 Astra 进行三题复检，会消耗额度")
                            Spacer()
                            Button("已知晓") { orbit.acknowledge(id) }
                        }.buttonStyle(.borderless).tint(Dial.orange)
                    }.padding(.horizontal, 12).frame(height: 65)
                    .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 13))
                }
                if ids.count > 3 { Text("还有 \(ids.count - 3) 个 · 右键菜单栏图标查看全部").foregroundStyle(.secondary) }
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 15).padding(.top, inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .background(NotchShape(corner: expanded ? 23 : 15).fill(.black))
        .overlay(NotchShape(corner: expanded ? 23 : 15).stroke(.white.opacity(0.13)))
        .clipShape(NotchShape(corner: expanded ? 23 : 15))
        .environment(\.colorScheme, .dark)
    }
}

@MainActor final class RiskNotch {
    private let orbit: Orbit
    private let window = NotchWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var ids: [String] = []
    private var expanded = false
    private var hover = false
    private var delay: Task<Void,Never>?
    private var host: NotchHostingView<RiskCard>?

    init(_ orbit: Orbit) {
        self.orbit = orbit
        let w = window
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = false
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.isMovable = false
        w.becomesKeyOnlyIfNeeded = true
        w.animationBehavior = .none
        w.appearance = NSAppearance(named: .darkAqua)
    }
    func sync() {
        let latest = orbit.pending
        guard ids != latest else { return }
        let added = !Set(latest).isSubset(of: ids)
        ids = latest
        if ids.isEmpty {
            delay?.cancel()
            hover = false
            expanded = false
            window.orderOut(nil)
        } else {
            render(added || expanded)
            if added && !hover { schedule(false, after: 4) }
        }
    }
    private func schedule(_ open: Bool, after seconds: Double) {
        delay?.cancel()
        delay = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, !ids.isEmpty, hover == open else { return }
            render(open)
        }
    }
    func reposition() { if !ids.isEmpty { render(expanded) } }
    private func render(_ open: Bool) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        expanded = open
        let f = screen.frame
        let notch: CGRect
        if screen.safeAreaInsets.top > 0 {
            let h = screen.safeAreaInsets.top
            let left = screen.auxiliaryTopLeftArea?.maxX ?? f.midX - 90
            let right = screen.auxiliaryTopRightArea?.minX ?? f.midX + 90
            notch = CGRect(x: left, y: f.maxY-h, width: right-left, height: h)
        } else {
            notch = NotchLayout.virtualNotch(screen: f, visible: screen.visibleFrame)
        }
        let height: CGFloat = open ? 41 + CGFloat(min(ids.count,3))*72 + (ids.count > 3 ? 23 : 0) : 31
        let frame = NotchLayout.expandedFrame(notch: notch, screen: f, contentHeight: height,
                                              width: open ? 396 : max(224, notch.width+20), maxHeight: f.height)
        let card = RiskCard(orbit: orbit, ids: ids, expanded: open, inset: notch.height)
        if let host { host.rootView = card }
        else {
            let v = NotchHostingView(rootView: card)
            v.sizingOptions = []
            v.onPointerEntered = { [weak self] in
                self?.hover = true
                self?.schedule(true, after: 0.2)
            }
            v.onExit = { [weak self] in
                self?.hover = false
                self?.schedule(false, after: 0.35)
            }
            window.contentView = v
            host = v
        }
        if window.isVisible && !Theme.reduceMotion {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.2
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
        window.orderFrontRegardless()
    }
}
