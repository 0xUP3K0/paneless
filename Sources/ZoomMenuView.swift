// Paneless – the green-button menu: macOS' Move & Resize and Fill & Arrange, plus Paneless' extras
// (quarters, thirds, center, Snap Layouts with Snap Assist, next display).
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI

// MARK: - Items

enum FlyoutItem: Hashable {
    case move(SnapAction)
    case arrange(Int)        // index into ZoomMenu.arrangements
    case zone(Int, Int)      // Snap Layout, zone index
    case fullScreen
    case nextDisplay
}

struct Arrangement {
    let title: String
    let zones: [SnapAction]  // first = the hovered window, the rest = most recently used windows
}

@MainActor
enum ZoomMenu {
    static let moveRows: [[SnapAction]] = [
        [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .center],
        [.topLeft, .topRight, .bottomLeft, .bottomRight],
        [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
    ]

    static let arrangements: [Arrangement] = [
        Arrangement(title: "Fill", zones: [.maximize]),
        Arrangement(title: "Left & Right", zones: [.leftHalf, .rightHalf]),
        Arrangement(title: "Left & Quarters", zones: [.leftHalf, .topRight, .bottomRight]),
        Arrangement(title: "Quarters", zones: [.topLeft, .topRight, .bottomLeft, .bottomRight]),
        Arrangement(title: "Thirds", zones: [.leftThird, .centerThird, .rightThird]),
    ]

    static let sections = ["Move & Resize", "Fill & Arrange", "Snap Layouts"]

    static func title(_ item: FlyoutItem) -> String {
        switch item {
        case .move(let a): return a.title
        case .arrange(let i): return arrangements[i].title
        case .zone(let l, let z): return SnapLayout.all[l].zones[z].title + " · then pick windows"
        case .fullScreen: return "Full Screen"
        case .nextDisplay: return "Move to Next Display"
        }
    }

    static func section(_ item: FlyoutItem) -> Int? {
        switch item {
        case .move: return 0
        case .arrange: return 1
        case .zone: return 2
        default: return nil
        }
    }

    /// Where an action sits on the screen, as fractions (top-left based).
    static func fraction(_ a: SnapAction) -> CGRect {
        a == .center ? CGRect(x: 0.2, y: 0.17, width: 0.6, height: 0.66) : LayoutMetrics.fraction(a)
    }
}

// MARK: - Geometry (panel-local, top-left based)

@MainActor
struct ZoomMenuGeometry {
    static let pad: CGFloat = 9
    static let cell = CGSize(width: 52, height: 32)
    static let gap: CGFloat = 3
    static let arrowH: CGFloat = 11
    static let headerH: CGFloat = 19
    static let rowH: CGFloat = 22
    static let tileH: CGFloat = 34
    static var width: CGFloat { pad * 2 + cell.width * 5 + gap * 4 }

    let arrowOnTop: Bool
    private(set) var headers: [(title: String, y: CGFloat)] = []
    private(set) var separators: [CGFloat] = []
    private(set) var items: [(item: FlyoutItem, rect: CGRect)] = []
    private(set) var tiles: [CGRect] = []
    private(set) var height: CGFloat = 0

    init(arrowOnTop: Bool, showNextDisplay: Bool) {
        self.arrowOnTop = arrowOnTop
        let P = Self.pad, W = Self.width
        var y: CGFloat = (arrowOnTop ? Self.arrowH : 0) + 4

        func header(_ t: String) { headers.append((t, y)); y += Self.headerH }
        func separator() { y += 4; separators.append(y); y += 5 }
        func cellRow(_ row: [FlyoutItem]) {
            for (c, item) in row.enumerated() {
                let r = CGRect(x: P + CGFloat(c) * (Self.cell.width + Self.gap), y: y,
                               width: Self.cell.width, height: Self.cell.height)
                items.append((item, r))
            }
            y += Self.cell.height + Self.gap
        }

        header(ZoomMenu.sections[0])
        for row in ZoomMenu.moveRows { cellRow(row.map { FlyoutItem.move($0) }) }
        y -= Self.gap
        separator()

        header(ZoomMenu.sections[1])
        cellRow(ZoomMenu.arrangements.indices.map { FlyoutItem.arrange($0) })
        y -= Self.gap
        separator()

        header(ZoomMenu.sections[2])
        let cols = 3
        let tileW = ((W - 2 * P - CGFloat(cols - 1) * Self.gap * 2) / CGFloat(cols)).rounded(.down)
        for (i, layout) in SnapLayout.all.enumerated() {
            let col = i % cols, row = i / cols
            let t = CGRect(x: P + CGFloat(col) * (tileW + Self.gap * 2),
                           y: y + CGFloat(row) * (Self.tileH + Self.gap * 2), width: tileW, height: Self.tileH)
            tiles.append(t)
            let inner = t.insetBy(dx: 5, dy: 5)
            for (z, action) in layout.zones.enumerated() {
                let f = ZoomMenu.fraction(action)
                let r = CGRect(x: inner.minX + f.minX * inner.width, y: inner.minY + f.minY * inner.height,
                               width: f.width * inner.width, height: f.height * inner.height)
                items.append((.zone(i, z), r.insetBy(dx: 1, dy: 1)))
            }
        }
        let tileRows = (SnapLayout.all.count + cols - 1) / cols
        y += CGFloat(tileRows) * Self.tileH + CGFloat(tileRows - 1) * Self.gap * 2
        separator()

        for item in [FlyoutItem.fullScreen] + (showNextDisplay ? [.nextDisplay] : []) {
            items.append((item, CGRect(x: P - 3, y: y, width: W - 2 * P + 6, height: Self.rowH)))
            y += Self.rowH
        }
        y += 5
        height = y + (arrowOnTop ? 0 : Self.arrowH)
    }

    func item(at p: CGPoint) -> FlyoutItem? {
        items.first { $0.rect.insetBy(dx: -1, dy: -1).contains(p) }?.item
    }
}

// MARK: - Model & view

@MainActor
final class ZoomMenuModel: ObservableObject {
    @Published var hovered: FlyoutItem?
    @Published var geometry = ZoomMenuGeometry(arrowOnTop: true, showNextDisplay: false)
    @Published var arrowX: CGFloat = 40
}

/// A rounded rectangle with a smooth, curved arrow pointing at the green button (like macOS' popovers).
/// One continuous outline, so the border runs over the arrow without a seam.
struct CalloutShape: Shape {
    var arrowX: CGFloat
    var arrowOnTop: Bool
    var arrowH: CGFloat = 11  // = ZoomMenuGeometry.arrowH
    var radius: CGFloat = 10
    var halfWidth: CGFloat = 17

    func path(in rect: CGRect) -> Path {
        // Built with the arrow on top, mirrored for the other case.
        let W = rect.width, H = rect.height
        let top = arrowH
        let r = min(radius, (H - arrowH) / 2)
        let x = min(max(arrowX - rect.minX, r + halfWidth), W - r - halfWidth)
        var p = Path()
        p.move(to: CGPoint(x: r, y: top))
        p.addLine(to: CGPoint(x: x - halfWidth, y: top))
        // Concave flare out of the edge, rounded tip, and back.
        p.addCurve(to: CGPoint(x: x, y: 0),
                   control1: CGPoint(x: x - halfWidth * 0.45, y: top),
                   control2: CGPoint(x: x - halfWidth * 0.28, y: 0))
        p.addCurve(to: CGPoint(x: x + halfWidth, y: top),
                   control1: CGPoint(x: x + halfWidth * 0.28, y: 0),
                   control2: CGPoint(x: x + halfWidth * 0.45, y: top))
        p.addLine(to: CGPoint(x: W - r, y: top))
        p.addArc(tangent1End: CGPoint(x: W, y: top), tangent2End: CGPoint(x: W, y: top + r), radius: r)
        p.addLine(to: CGPoint(x: W, y: H - r))
        p.addArc(tangent1End: CGPoint(x: W, y: H), tangent2End: CGPoint(x: W - r, y: H), radius: r)
        p.addLine(to: CGPoint(x: r, y: H))
        p.addArc(tangent1End: CGPoint(x: 0, y: H), tangent2End: CGPoint(x: 0, y: H - r), radius: r)
        p.addLine(to: CGPoint(x: 0, y: top + r))
        p.addArc(tangent1End: CGPoint(x: 0, y: top), tangent2End: CGPoint(x: r, y: top), radius: r)
        p.closeSubpath()
        let flip = arrowOnTop ? CGAffineTransform.identity
                              : CGAffineTransform(translationX: 0, y: H).scaledBy(x: 1, y: -1)
        return p.applying(flip.concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

struct MenuMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .menu
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Outlined screen with filled zones – like the icons in macOS' own menu.
struct ZoneIcon: View {
    let zones: [CGRect]          // fractions; the first is the hovered window
    let hot: Bool
    private let size = CGSize(width: 28, height: 19)

    var body: some View {
        let inner = CGRect(x: 3.5, y: 3.5, width: size.width - 7, height: size.height - 7)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(hot ? Color.white : Color.primary.opacity(0.8), lineWidth: 1.6)
                .frame(width: size.width, height: size.height)
            ForEach(zones.indices, id: \.self) { i in
                let f = zones[i]
                let r = CGRect(x: inner.minX + f.minX * inner.width, y: inner.minY + f.minY * inner.height,
                               width: f.width * inner.width, height: f.height * inner.height)
                    .insetBy(dx: zones.count > 1 ? 0.6 : 0, dy: zones.count > 1 ? 0.6 : 0)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(i == 0 ? (hot ? Color.white : Color.primary.opacity(0.8))
                                 : (hot ? Color.white.opacity(0.5) : Color.primary.opacity(0.35)))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

@MainActor
struct ZoomMenuView: View {
    @ObservedObject var model: ZoomMenuModel

    var body: some View {
        let g = model.geometry
        let W = ZoomMenuGeometry.width
        let hovered = model.hovered
        let shape = CalloutShape(arrowX: model.arrowX, arrowOnTop: g.arrowOnTop)

        ZStack(alignment: .topLeading) {
            // Section headers.
            ForEach(g.headers.indices, id: \.self) { i in
                Text(g.headers[i].title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: W - ZoomMenuGeometry.pad * 2, height: ZoomMenuGeometry.headerH, alignment: .leading)
                .offset(x: ZoomMenuGeometry.pad, y: g.headers[i].y)
            }
            ForEach(g.separators.indices, id: \.self) { i in
                Rectangle().fill(Color.primary.opacity(0.12))
                    .frame(width: W - ZoomMenuGeometry.pad * 2, height: 1)
                    .offset(x: ZoomMenuGeometry.pad, y: g.separators[i])
            }
            // Snap Layout tiles (their zones are items below).
            ForEach(g.tiles.indices, id: \.self) { i in
                let t = g.tiles[i]
                let tileHot: Bool = { if case .zone(let l, _)? = hovered { return l == i }; return false }()
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color.primary.opacity(tileHot ? 0.5 : 0.25), lineWidth: 1.2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.04)))
                    .frame(width: t.width, height: t.height)
                    .offset(x: t.minX, y: t.minY)
            }
            ForEach(g.items.indices, id: \.self) { i in
                itemView(g.items[i].item, rect: g.items[i].rect, hot: hovered == g.items[i].item)
            }
        }
        .frame(width: W, height: g.height, alignment: .topLeading)
        .background(MenuMaterial())
        .clipShape(shape)
        .overlay(shape.stroke(Color.primary.opacity(0.18), lineWidth: 1))
        .animation(.easeOut(duration: 0.08), value: hovered)
    }

    @ViewBuilder
    private func itemView(_ item: FlyoutItem, rect r: CGRect, hot: Bool) -> some View {
        switch item {
        case .move(let a):
            cell(ZoneIcon(zones: [ZoomMenu.fraction(a)], hot: hot), rect: r, hot: hot)
        case .arrange(let i):
            cell(ZoneIcon(zones: ZoomMenu.arrangements[i].zones.map(ZoomMenu.fraction), hot: hot), rect: r, hot: hot)
        case .zone:
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(hot ? Color.accentColor : Color.primary.opacity(0.22))
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        case .fullScreen, .nextDisplay:
            HStack {
                Text(ZoomMenu.title(item)).font(.system(size: 12))
                Spacer()
                Image(systemName: item == .fullScreen ? "arrow.up.left.and.arrow.down.right" : "display.2")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(hot ? Color.white : Color.primary)
            .padding(.horizontal, 6)
            .frame(width: r.width, height: r.height)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(hot ? Color.accentColor : Color.clear))
            .offset(x: r.minX, y: r.minY)
        }
    }

    private func cell<Icon: View>(_ icon: Icon, rect r: CGRect, hot: Bool) -> some View {
        icon
            .frame(width: r.width, height: r.height)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hot ? Color.accentColor : Color.clear))
            .offset(x: r.minX, y: r.minY)
    }
}
