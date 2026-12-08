// Paneless – Drag-to-snap: snap zones and the frosted preview overlay.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

// MARK: - Snap preview

@MainActor
final class SnapOverlay {
    static let shared = SnapOverlay()
    private var window: NSWindow?
    private var hideWork: DispatchWorkItem?
    private var generation = 0
    private var panel: NSView?
    private var blur: NSVisualEffectView?
    private var tint: NSView?
    private var screenFrame: CGRect = .null

    /// One borderless window covering the whole screen. It is never resized while visible –
    /// macOS drops "behind window" blur on windows that get resized – only the panel inside moves.
    private func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        root.wantsLayer = false
        w.contentView = root

        let panel = NSView(frame: .zero)
        panel.autoresizesSubviews = true

        let blur = NSVisualEffectView(frame: panel.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.isEmphasized = true
        blur.maskImage = SnapOverlay.roundedMask(radius: 14)
        panel.addSubview(blur)

        let tint = NSView(frame: panel.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.cornerRadius = 14
        tint.layer?.borderWidth = 3
        panel.addSubview(tint)

        root.addSubview(panel)
        self.panel = panel
        self.blur = blur
        self.tint = tint
        return w
    }

    /// Shows the preview briefly and fades it out (keyboard snaps, Snap Assist, double-click).
    func flash(cocoaRect: CGRect) {
        show(cocoaRect: cocoaRect)
        let gen = generation
        let work = DispatchWorkItem {
            MainActor.assumeIsolated { SnapOverlay.shared.fadeOut(generation: gen) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func fadeOut(generation gen: Int) {
        guard gen == generation, let panel, let w = window, w.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                let o = SnapOverlay.shared
                if o.generation == gen { o.window?.orderOut(nil) }
            }
        })
    }

    func show(cocoaRect: CGRect) {
        hideWork?.cancel()
        generation += 1
        let w = window ?? make()
        window = w
        guard let panel, let blur, let tint else { return }

        // Accent colour may have changed (light/dark, system accent).
        tint.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        tint.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        blur.state = .active

        let center = CGPoint(x: cocoaRect.midX, y: cocoaRect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let sFrame = screen?.frame ?? cocoaRect
        let target = cocoaRect.insetBy(dx: 3, dy: 3)
        let local = target.offsetBy(dx: -sFrame.minX, dy: -sFrame.minY)

        if !w.isVisible || sFrame != screenFrame || panel.alphaValue < 0.99 {
            // (Re)position the full-screen window while hidden, then fade the panel in.
            w.orderOut(nil)
            w.setFrame(sFrame, display: false)
            screenFrame = sFrame
            panel.frame = local
            panel.alphaValue = 0
            w.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.allowsImplicitAnimation = true
                panel.animator().frame = local
            }
        }
    }

    func hide() {
        hideWork?.cancel()
        generation += 1
        window?.orderOut(nil)
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - Drag-to-snap

@MainActor
final class DragSnapper {
    private var monitors: [Any] = []
    private var overlay: SnapOverlay { SnapOverlay.shared }

    private var dragWindow: AXUIElement?
    private var startFrame: CGRect?
    private var isWindowDrag = false
    private var lastCheck = Date.distantPast
    private var currentAction: SnapAction?
    private var currentScreen: NSScreen?
    private var currentLayout: [SnapAction]?


    // Dragging our own window (global monitors don't see our own events).
    private var ownMoveObserver: NSObjectProtocol?
    private var ownTimer: Timer?
    private var ownWindow: NSWindow?
    private var ownStart: CGRect = .zero
    private var ownAction: SnapAction?
    private var ownScreen: NSScreen?
    private var ownLayout: [SnapAction]?

    func start() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }) { monitors.append(m) }
        ownMoveObserver = NotificationCenter.default.addObserver(forName: NSWindow.willMoveNotification,
                                                                 object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let w = window, !(w is NSPanel), w.styleMask.contains(.titled) else { return }
                AppDelegate.dragSnapperRef?.beginOwnDrag(w)
            }
        }
    }

    fileprivate func beginOwnDrag(_ w: NSWindow) {
        guard ownTimer == nil, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        ownWindow = w
        ownStart = Geometry.flip(w.frame)
        ownAction = nil
        ownScreen = nil
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            MainActor.assumeIsolated { AppDelegate.dragSnapperRef?.ownDragTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ownTimer = timer
    }

    fileprivate func ownDragTick() {
        guard let w = ownWindow else { endOwnDrag(); return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            let (action, screen, layout) = resolveTarget(at: NSEvent.mouseLocation)
            ownLayout = layout
            guard action != ownAction || screen != ownScreen else { return }
            ownAction = action
            ownScreen = screen
            if let a = action, let s = screen, let t = Geometry.target(for: a, on: s, current: ownStart) {
                overlay.show(cocoaRect: Geometry.flip(t))
            } else {
                overlay.hide()
            }
        } else {
            let action = ownAction, screen = ownScreen, start = ownStart, layout = ownLayout
            endOwnDrag()
            if let a = action, let s = screen {
                WindowManager.shared.snapOwnWindow(w, action: a, screen: s, before: start)
                let zones = layout?.filter { $0 != a } ?? (SnapAssist.complement(of: a).map { [$0] } ?? [])
                SnapAssist.shared.offer(zones: zones, placedWindow: CGWindowID(w.windowNumber), screen: s)
            }
        }
    }

    private func endOwnDrag() {
        ownTimer?.invalidate()
        ownTimer = nil
        ownWindow = nil
        ownAction = nil
        ownScreen = nil
        ownLayout = nil
        overlay.hide()
        SnapLayoutFlyout.shared.hide()
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let o = ownMoveObserver { NotificationCenter.default.removeObserver(o) }
        ownMoveObserver = nil
        endOwnDrag()
        reset()
    }

    private func reset() {
        dragWindow = nil
        startFrame = nil
        isWindowDrag = false
        currentAction = nil
        currentScreen = nil
        currentLayout = nil
        overlay.hide()
        SnapLayoutFlyout.shared.hide()
    }

    private func mouseDown() {
        reset()
        guard isTrusted(prompt: false) else { return }
        let p = NSEvent.mouseLocation
        // Skip our own windows (they snap via shortcuts; AX into ourselves would block).
        let number = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
        if NSApp.window(withWindowNumber: number) != nil { return }
        guard let w = WindowManager.shared.windowUnder(cocoaPoint: p),
              let f = WindowManager.shared.frame(of: w) else { return }
        dragWindow = w
        startFrame = f
    }

    private func mouseDragged() {
        guard let w = dragWindow, let start = startFrame else { return }

        if !isWindowDrag {
            // Check (throttled) whether the window is actually being moved, not resized.
            let now = Date()
            guard now.timeIntervalSince(lastCheck) > 0.04 else { return }
            lastCheck = now
            guard let f = WindowManager.shared.frame(of: w) else { return }
            let moved = abs(f.minX - start.minX) > 1 || abs(f.minY - start.minY) > 1
            let resized = abs(f.width - start.width) > 1 || abs(f.height - start.height) > 1
            if moved && !resized {
                isWindowDrag = true
            } else {
                if resized { dragWindow = nil }
                return
            }
        }

        let (action, screen, layout) = resolveTarget(at: NSEvent.mouseLocation)
        currentLayout = layout
        guard action != currentAction || screen != currentScreen else { return }
        currentAction = action
        currentScreen = screen
        if let a = action, let s = screen,
           let target = Geometry.target(for: a, on: s, current: start) {
            overlay.show(cocoaRect: Geometry.flip(target))
        } else {
            overlay.hide()
        }
    }

    private func mouseUp() {
        let shouldSnap = isWindowDrag
        let action = currentAction, screen = currentScreen, layout = currentLayout
        let w = dragWindow, before = startFrame
        reset()
        guard shouldSnap, let a = action, let s = screen, let win = w else { return }
        // Give the system a moment to finish the drag.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            MainActor.assumeIsolated {
                if let layout {
                    // Snap Layouts: place this window, then offer windows for the layout's other zones.
                    WindowManager.shared.perform(a, on: win, preFrame: before, screen: s, offerAssist: false, flash: false)
                    SnapAssist.shared.offer(zones: layout.filter { $0 != a },
                                            placedWindow: WindowEnumerator.windowID(of: win), screen: s)
                } else {
                    WindowManager.shared.perform(a, on: win, preFrame: before, screen: s, flash: false)
                }
            }
        }
        // If macOS' own tiling (or the app) moved the window again afterwards, put it back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            MainActor.assumeIsolated {
                let wm = WindowManager.shared
                guard let t = Geometry.target(for: a, on: s, current: before ?? .zero),
                      let f = wm.frame(of: win), !f.approxEqual(t, tolerance: 4) else { return }
                wm.setFrame(win, t)
            }
        }
    }

    private func thirds(at p: CGPoint, in f: CGRect) -> SnapAction {
        let rel = (p.x - f.minX) / f.width
        return rel < 1.0 / 3.0 ? .leftThird : (rel < 2.0 / 3.0 ? .centerThird : .rightThird)
    }

    /// Snap zones: left/right edge → halves, corners → quarters,
    /// top edge → maximize (or thirds), bottom edge → thirds.
    /// Snap Layouts zone under the cursor (if the flyout is open) wins over the screen-edge zones.
    private func resolveTarget(at p: CGPoint) -> (SnapAction?, NSScreen?, [SnapAction]?) {
        if let s = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }),
           let layoutAction = SnapLayoutFlyout.shared.update(cursor: p, screen: s) {
            return (layoutAction, s, SnapLayoutFlyout.shared.hoveredLayoutZones)
        }
        let (action, screen) = zone(at: p)
        return (action, screen, nil)
    }

    private func zone(at p: CGPoint) -> (SnapAction?, NSScreen?) {
        guard let s = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else {
            return (nil, nil)
        }
        let f = s.frame
        let edge: CGFloat = 6
        let corner: CGFloat = 80

        let atLeft = p.x <= f.minX + edge
        let atRight = p.x >= f.maxX - edge
        let atTop = p.y >= f.maxY - edge
        let atBottom = p.y <= f.minY + edge
        let nearLeft = p.x <= f.minX + corner
        let nearRight = p.x >= f.maxX - corner
        let nearTop = p.y >= f.maxY - corner
        let nearBottom = p.y <= f.minY + corner

        let action: SnapAction?
        if (atLeft && nearTop) || (atTop && nearLeft) { action = .topLeft }
        else if (atRight && nearTop) || (atTop && nearRight) { action = .topRight }
        else if (atLeft && nearBottom) || (atBottom && nearLeft) { action = .bottomLeft }
        else if (atRight && nearBottom) || (atBottom && nearRight) { action = .bottomRight }
        else if atLeft { action = .leftHalf }
        else if atRight { action = .rightHalf }
        else if atTop { action = .maximize }
        else if atBottom { action = thirds(at: p, in: f) }
        else { action = nil }

        return (action, action == nil ? nil : s)
    }
}

