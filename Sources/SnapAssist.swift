// Paneless – Snap Assist: fill the remaining space with another window.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI
import Carbon.HIToolbox

// MARK: - Snap Assist (like Windows: after snapping, pick a window for the remaining space)

@MainActor
final class SnapAssistModel: ObservableObject {
    @Published var items: [WindowInfo] = []
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    @Published var selected: Int = 0
    @Published var tileWidth: CGFloat = 220
    @Published var columns: Int = 1
    var onPick: ((Int) -> Void)?
    var onDismiss: (() -> Void)?

    func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        selected = ((selected + delta) % items.count + items.count) % items.count
    }
}

@MainActor
struct SnapAssistView: View {
    @ObservedObject var model: SnapAssistModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose a window for this side").font(.headline)
                Spacer()
                Text("Click or ↩ to snap · Esc to dismiss").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(model.tileWidth + 16), spacing: 12),
                                         count: max(model.columns, 1)),
                          spacing: 12) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { idx, item in
                        WindowTile(item: item, thumbnail: model.thumbnails[item.id],
                                   width: model.tileWidth, selected: idx == model.selected)
                            .onHover { inside in if inside { model.selected = idx } }
                            .onTapGesture { model.onPick?(idx) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                VisualEffectBackground()
                Color.accentColor.opacity(0.22)   // same blue frosted look as the snap preview
            })
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.accentColor.opacity(0.9), lineWidth: 3))
        .contentShape(Rectangle())
        .onTapGesture { model.onDismiss?() } // click on empty space dismisses
    }
}

/// A panel that can take keyboard focus without activating our app.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class SnapAssist {
    static let shared = SnapAssist()

    private let model = SnapAssistModel()
    private var panel: KeyablePanel?
    private var hosting: FirstMouseHostingView<SnapAssistView>?
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var complement: SnapAction?
    private var screen: NSScreen?
    private var session = 0

    private init() {
        model.onPick = { idx in SnapAssist.shared.pick(idx, viaMouse: true) }
        model.onDismiss = { SnapAssist.shared.dismiss() }
    }

    static func complement(of action: SnapAction) -> SnapAction? {
        switch action {
        case .leftHalf: return .rightHalf
        case .rightHalf: return .leftHalf
        case .leftThird: return .rightTwoThirds
        case .rightThird: return .leftTwoThirds
        case .leftTwoThirds: return .rightThird
        case .rightTwoThirds: return .leftThird
        default: return nil
        }
    }

    /// Called after a window has been snapped.
    func offer(after action: SnapAction, window: AXUIElement, screen: NSScreen) {
        dismiss()
        guard AppSettings.shared.snapAssist, let comp = SnapAssist.complement(of: action) else { return }

        let snappedID = WindowEnumerator.windowID(of: window)
        let candidates = WindowEnumerator.onScreenWindows().filter { $0.id != snappedID && $0.pid != getpid() }
        guard !candidates.isEmpty,
              let area = Geometry.rect(for: comp, in: Geometry.usableFrame(screen), current: .zero) else { return }

        session += 1
        let current = session
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                let s = SnapAssist.shared
                guard s.session == current else { return }
                s.present(candidates: candidates, area: area, complement: comp, screen: screen)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func present(candidates: [WindowInfo], area: CGRect, complement comp: SnapAction, screen scr: NSScreen) {
        complement = comp
        screen = scr
        let frame = Geometry.flip(area).insetBy(dx: 8, dy: 8)

        // Layout: as many ~240pt tiles per row as fit.
        let inner = frame.width - 32
        let cols = max(1, min(candidates.count, Int((inner + 12) / (240 + 16 + 12))))
        let tile = min(280, (inner - CGFloat(cols - 1) * 12) / CGFloat(cols) - 16)
        model.columns = cols
        model.tileWidth = max(120, tile.rounded(.down))
        model.items = candidates
        model.selected = 0
        model.thumbnails = ThumbnailProvider.shared.cached(for: candidates.map(\.id))

        let current = session
        ThumbnailProvider.shared.capture(ids: candidates.map(\.id), tileWidth: model.tileWidth, update: { id, image in
            let s = SnapAssist.shared
            guard s.session == current else { return }
            s.model.thumbnails[id] = image
        })

        if panel == nil {
            let p = KeyablePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.becomesKeyOnlyIfNeeded = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            let h = FirstMouseHostingView(rootView: SnapAssistView(model: model))
            p.contentView = h
            panel = p
            hosting = h
        }
        guard let p = panel else { return }
        p.setFrame(frame, display: true)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            p.animator().alphaValue = 1
        }
        installMonitors()
    }

    private func installMonitors() {
        removeMonitors()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            let consumed = MainActor.assumeIsolated { SnapAssist.shared.handleKey(event) }
            return consumed ? nil : event
        }) { monitors.append(m) }
        // Clicking anywhere outside the panel dismisses it.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { SnapAssist.shared.dismissIfClickOutside() }
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard panel?.isVisible == true else { return false }
        switch Int(event.keyCode) {
        case kVK_Escape: dismiss()
        case kVK_LeftArrow: model.step(-1)
        case kVK_RightArrow, kVK_Tab: model.step(1)
        case kVK_UpArrow: model.step(-model.columns)
        case kVK_DownArrow: model.step(model.columns)
        case kVK_Return, kVK_Space: pick(model.selected, viaMouse: false)
        default: return false
        }
        return true
    }

    private func dismissIfClickOutside() {
        guard let p = panel, p.isVisible else { return }
        if !p.frame.contains(NSEvent.mouseLocation) { dismiss() }
    }

    private func pick(_ idx: Int, viaMouse: Bool) {
        guard model.items.indices.contains(idx), let comp = complement else { dismiss(); return }
        let info = model.items[idx]
        let scr = screen
        dismiss()
        guard let ax = WindowFocuser.axWindow(for: info) else { NSSound.beep(); return }
        WindowManager.shared.perform(comp, on: ax, screen: scr, offerAssist: false, flash: viaMouse)
        var focused = info
        focused.axWindow = ax
        WindowFocuser.focus(focused)
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        session += 1
        removeMonitors()
        panel?.orderOut(nil)
    }
}
