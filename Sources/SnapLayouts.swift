// Paneless – Snap Layouts: drag a window to the top middle of the screen and drop it on a layout zone.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI

// MARK: - Layouts

struct SnapLayout: Identifiable {
    let id: Int
    let zones: [SnapAction]

    static let all: [SnapLayout] = [
        SnapLayout(id: 0, zones: [.leftHalf, .rightHalf]),
        SnapLayout(id: 1, zones: [.leftTwoThirds, .rightThird]),
        SnapLayout(id: 2, zones: [.leftThird, .rightTwoThirds]),
        SnapLayout(id: 3, zones: [.leftThird, .centerThird, .rightThird]),
        SnapLayout(id: 4, zones: [.leftHalf, .topRight, .bottomRight]),
        SnapLayout(id: 5, zones: [.topLeft, .topRight, .bottomLeft, .bottomRight]),
    ]
}

/// One clickable zone inside the flyout (panel-local, top-left based coordinates).
struct LayoutZone: Identifiable {
    let layout: Int
    let index: Int
    let action: SnapAction
    let rect: CGRect
    var id: String { "\(layout)-\(index)" }
}

@MainActor
enum LayoutMetrics {
    static let tileSize = CGSize(width: 92, height: 58)
    static let gap: CGFloat = 10
    static let padding: CGFloat = 12
    static let zoneInset: CGFloat = 5
    static let zoneGap: CGFloat = 3

    static var panelSize: CGSize {
        let n = CGFloat(SnapLayout.all.count)
        return CGSize(width: padding * 2 + n * tileSize.width + (n - 1) * gap,
                      height: padding * 2 + tileSize.height)
    }

    static func tileRect(_ i: Int) -> CGRect {
        CGRect(x: padding + CGFloat(i) * (tileSize.width + gap), y: padding,
               width: tileSize.width, height: tileSize.height)
    }

    /// Where an action sits on a landscape screen, as a fraction (top-left based).
    static func fraction(_ action: SnapAction) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1200, height: 720)
        guard let r = Geometry.rect(for: action, in: unit, current: .zero) else { return .zero }
        return CGRect(x: r.minX / unit.width, y: r.minY / unit.height,
                      width: r.width / unit.width, height: r.height / unit.height)
    }

    static let zones: [LayoutZone] = {
        var out: [LayoutZone] = []
        for (i, layout) in SnapLayout.all.enumerated() {
            let inner = tileRect(i).insetBy(dx: zoneInset, dy: zoneInset)
            for (z, action) in layout.zones.enumerated() {
                let f = fraction(action)
                let r = CGRect(x: inner.minX + f.minX * inner.width, y: inner.minY + f.minY * inner.height,
                               width: f.width * inner.width, height: f.height * inner.height)
                out.append(LayoutZone(layout: i, index: z, action: action,
                                      rect: r.insetBy(dx: zoneGap / 2, dy: zoneGap / 2)))
            }
        }
        return out
    }()
}

// MARK: - View

@MainActor
final class SnapLayoutModel: ObservableObject {
    @Published var hovered: String?
}

@MainActor
struct SnapLayoutView: View {
    @ObservedObject var model: SnapLayoutModel

    var body: some View {
        let size = LayoutMetrics.panelSize
        ZStack(alignment: .topLeading) {
            ForEach(SnapLayout.all.indices, id: \.self) { i in
                let t = LayoutMetrics.tileRect(i)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: t.width, height: t.height)
                    .offset(x: t.minX, y: t.minY)
            }
            ForEach(LayoutMetrics.zones) { zone in
                let hot = model.hovered == zone.id
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(hot ? Color.accentColor : Color.primary.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(hot ? Color.white.opacity(0.9) : Color.clear, lineWidth: 1.5))
                    .frame(width: zone.rect.width, height: zone.rect.height)
                    .offset(x: zone.rect.minX, y: zone.rect.minY)
                    .animation(.easeOut(duration: 0.1), value: hot)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.primary.opacity(0.15), lineWidth: 1))
    }
}

// MARK: - Flyout

/// Shown while a window is dragged near the top middle of a screen (like Windows 11 Snap Layouts).
/// Mouse events keep going to the window drag – hit-testing happens here with the cursor position.
@MainActor
final class SnapLayoutFlyout {
    static let shared = SnapLayoutFlyout()

    private let model = SnapLayoutModel()
    private var panel: NSPanel?
    private var screen: NSScreen?

    var isVisible: Bool { panel?.isVisible ?? false }
    /// All zones of the layout the cursor is currently over (for Snap Assist after the drop).
    private(set) var hoveredLayoutZones: [SnapAction]?

    /// Call on every drag step with the cursor (Cocoa coordinates). Returns the hovered zone's action.
    func update(cursor p: CGPoint, screen s: NSScreen) -> SnapAction? {
        guard AppSettings.shared.snapLayouts else { hide(); return nil }
        let visible = s.visibleFrame
        let size = LayoutMetrics.panelSize
        let nearTopMiddle = p.y >= visible.maxY - 60
            && abs(p.x - visible.midX) <= max(size.width * 0.7, visible.width * 0.18)

        if !isVisible || screen != s {
            guard nearTopMiddle else { if isVisible { hide() }; return nil }
            show(on: s)
        }
        guard let frame = panel?.frame else { return nil }
        let local = CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y)
        if let zone = LayoutMetrics.zones.first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(local) }) {
            if model.hovered != zone.id { model.hovered = zone.id }
            hoveredLayoutZones = SnapLayout.all[zone.layout].zones
            return zone.action
        }
        if model.hovered != nil { model.hovered = nil }
        hoveredLayoutZones = nil
        // Stay open while the cursor is near, close once it moves away.
        if !frame.insetBy(dx: -70, dy: -70).contains(p) && !nearTopMiddle { hide() }
        return nil
    }

    private func show(on s: NSScreen) {
        let size = LayoutMetrics.panelSize
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .popUpMenu
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.contentView = NSHostingView(rootView: SnapLayoutView(model: model))
            panel = p
        }
        screen = s
        model.hovered = nil
        let v = s.visibleFrame
        let frame = NSRect(x: (v.midX - size.width / 2).rounded(), y: (v.maxY - size.height - 8).rounded(),
                           width: size.width, height: size.height)
        guard let p = panel else { return }
        p.setFrame(frame, display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            p.animator().alphaValue = 1
        }
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        p.orderOut(nil)
        model.hovered = nil
        screen = nil
    }
}
