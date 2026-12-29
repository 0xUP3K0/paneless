// Paneless – Geometry, moving and resizing windows via Accessibility, permissions, diagnostics.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

// MARK: - Geometry (AX coordinates: origin top-left of the primary screen)

extension SnapAction {
    /// Halves, quarters and thirds: positions that tile the screen.
    var isZone: Bool {
        switch self {
        case .maximize, .center, .restore, .nextDisplay, .previousDisplay, .showDesktop, .screenshot: return false
        default: return true
        }
    }
}

@MainActor
enum Geometry {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between Cocoa (bottom-left) and AX (top-left) coordinates – works in both directions.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// The area a maximized window may fill on `screen` (AX coordinates): everything except the
    /// menu bar and a visible Dock. If the Dock auto-hides, macOS still reserves a few pixels for it
    /// in `visibleFrame` – those are given back so windows really reach the screen edge.
    static func usableFrame(_ screen: NSScreen) -> CGRect {
        let full = screen.frame
        var v = screen.visibleFrame
        let dockHidden = (CFPreferencesCopyAppValue("autohide" as CFString, "com.apple.dock" as CFString) as? Bool) ?? false
        let threshold: CGFloat = dockHidden ? 24 : 10
        if v.minX - full.minX > 0 && v.minX - full.minX < threshold {      // hidden Dock on the left
            v.size.width += v.minX - full.minX; v.origin.x = full.minX
        }
        if full.maxX - v.maxX > 0 && full.maxX - v.maxX < threshold {      // hidden Dock on the right
            v.size.width = full.maxX - v.minX
        }
        if v.minY - full.minY > 0 && v.minY - full.minY < threshold {      // hidden Dock at the bottom
            v.size.height += v.minY - full.minY; v.origin.y = full.minY
        }
        return rounded(flip(v))
    }

    /// Maximize: the whole screen below the menu bar (covering the Dock unless turned off).
    /// Maximize fills the whole screen, Dock area included – only the menu bar stays visible.
    static func maximizeFrame(_ screen: NSScreen) -> CGRect {
        let full = screen.frame
        let top = min(screen.visibleFrame.maxY, full.maxY) // menu bar of this screen stays visible
        return rounded(flip(CGRect(x: full.minX, y: full.minY, width: full.width, height: top - full.minY)))
    }

    /// Target rectangle (AX coordinates) for an action on a given screen.
    static func target(for action: SnapAction, on screen: NSScreen, current: CGRect) -> CGRect? {
        if action == .maximize { return maximizeFrame(screen) }
        let v = usableFrame(screen)
        return rect(for: action, in: v, current: current).map { withGap($0, in: v, for: action) }
    }

    /// Applies the "gap between windows" setting to a snap zone: the full gap along the screen
    /// edges, half of it on edges shared with a neighbor, so neighboring windows end up exactly one gap apart.
    /// Maximize, center and restore are left alone.
    static func withGap(_ r: CGRect, in v: CGRect, for action: SnapAction) -> CGRect {
        let g = CGFloat(AppSettings.shared.windowGap)
        guard g > 0, action.isZone else { return r }
        func edge(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(a - b) < 2 ? g : g / 2 }
        let l = edge(r.minX, v.minX), rt = edge(r.maxX, v.maxX)
        let t = edge(r.minY, v.minY), b = edge(r.maxY, v.maxY)
        return rounded(CGRect(x: r.minX + l, y: r.minY + t,
                              width: max(r.width - l - rt, 50), height: max(r.height - t - b, 50)))
    }

    static func axPoint(fromCocoa p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    static func screen(forAX rect: CGRect) -> NSScreen? {
        let ns = flip(rect)
        var best: NSScreen?
        var bestArea: CGFloat = 0
        for s in NSScreen.screens {
            let i = s.frame.intersection(ns)
            let area = i.isNull ? 0 : i.width * i.height
            if area > bestArea { bestArea = area; best = s }
        }
        return best ?? NSScreen.main
    }

    static func rounded(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
    }

    /// Target rectangle (AX coordinates) for an action inside the usable area `v` (AX).
    static func rect(for action: SnapAction, in v: CGRect, current: CGRect) -> CGRect? {
        // All zones are built from shared, rounded grid lines, so neighbouring windows meet
        // exactly – no gaps, no overlaps, equal sizes (±1 pt on odd screen sizes).
        func col(_ from: Int, _ to: Int, of n: Int) -> (CGFloat, CGFloat) {
            let a = (v.minX + v.width * CGFloat(from) / CGFloat(n)).rounded()
            let b = (v.minX + v.width * CGFloat(to) / CGFloat(n)).rounded()
            return (a, b - a)
        }
        func row(_ from: Int, _ to: Int, of n: Int) -> (CGFloat, CGFloat) {
            let a = (v.minY + v.height * CGFloat(from) / CGFloat(n)).rounded()
            let b = (v.minY + v.height * CGFloat(to) / CGFloat(n)).rounded()
            return (a, b - a)
        }
        func zone(cols c: (CGFloat, CGFloat), rows r: (CGFloat, CGFloat)) -> CGRect {
            CGRect(x: c.0, y: r.0, width: c.1, height: r.1)
        }
        let full = rounded(v)
        let allCols = (full.minX, full.width), allRows = (full.minY, full.height)
        let landscape = v.width >= v.height
        // Thirds run along the long side of the screen.
        func third(_ from: Int, _ to: Int) -> CGRect {
            landscape ? zone(cols: col(from, to, of: 3), rows: allRows)
                      : zone(cols: allCols, rows: row(from, to, of: 3))
        }
        switch action {
        case .leftHalf: return zone(cols: col(0, 1, of: 2), rows: allRows)
        case .rightHalf: return zone(cols: col(1, 2, of: 2), rows: allRows)
        case .topHalf: return zone(cols: allCols, rows: row(0, 1, of: 2))
        case .bottomHalf: return zone(cols: allCols, rows: row(1, 2, of: 2))
        case .topLeft: return zone(cols: col(0, 1, of: 2), rows: row(0, 1, of: 2))
        case .topRight: return zone(cols: col(1, 2, of: 2), rows: row(0, 1, of: 2))
        case .bottomLeft: return zone(cols: col(0, 1, of: 2), rows: row(1, 2, of: 2))
        case .bottomRight: return zone(cols: col(1, 2, of: 2), rows: row(1, 2, of: 2))
        case .leftThird: return third(0, 1)
        case .centerThird: return third(1, 2)
        case .rightThird: return third(2, 3)
        case .leftTwoThirds: return third(0, 2)
        case .rightTwoThirds: return third(1, 3)
        case .maximize: return full
        case .center:
            let cw = min(current.width, v.width), ch = min(current.height, v.height)
            return rounded(CGRect(x: v.minX + (v.width - cw) / 2, y: v.minY + (v.height - ch) / 2, width: cw, height: ch))
        case .restore, .nextDisplay, .previousDisplay, .showDesktop, .screenshot:
            return nil
        }
    }

}

extension CGRect {
    func approxEqual(_ o: CGRect, tolerance t: CGFloat = 2) -> Bool {
        abs(minX - o.minX) <= t && abs(minY - o.minY) <= t &&
        abs(width - o.width) <= t && abs(height - o.height) <= t
    }
}

// MARK: - Permissions

func isTrusted(prompt: Bool) -> Bool {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
}

func openAccessibilitySettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
        NSWorkspace.shared.open(url)
    }
}

/// Removes this app's (possibly stale) Accessibility & Screen Recording entries and asks again.
func resetPermissions() {
    let bundleID = Bundle.main.bundleIdentifier ?? "io.github.up3k0.paneless"
    for service in ["Accessibility", "ScreenCapture"] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", service, bundleID]
        try? task.run()
        task.waitUntilExit()
    }
    _ = isTrusted(prompt: true)
    openAccessibilitySettings()
}

func openScreenRecordingSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Window control via the Accessibility API

@MainActor
final class WindowManager {
    static let shared = WindowManager()

    private struct Record {
        let window: AXUIElement
        var original: CGRect
        var lastSet: CGRect
    }
    private var records: [Record] = []

    // Finding windows

    /// The window the user is working in. Some apps don't answer the first accessibility request
    /// reliably (e.g. right after being activated), so there are several fallbacks.
    func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)
        for attempt in 0..<3 {
            for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, attribute as CFString, &value) == .success, let v = value {
                    return (v as! AXUIElement)
                }
            }
            if attempt < 2 { usleep(40_000) } // give the app's accessibility a moment to wake up
        }
        // Last resort: the app's frontmost visible window from the window server.
        if let info = WindowEnumerator.onScreenWindows().first(where: { $0.pid == pid }) {
            return WindowFocuser.axWindow(for: info)
        }
        return nil
    }

    /// The topmost (non-own) window under a point, via the window server first, then accessibility.
    func windowUnder(cocoaPoint p: CGPoint) -> AXUIElement? {
        let ap = Geometry.axPoint(fromCocoa: p)
        if let info = WindowEnumerator.onScreenWindows().first(where: { $0.frame.contains(ap) }) {
            if info.pid == getpid() { return nil }
            if let ax = WindowFocuser.axWindow(for: info) { return ax }
        }
        return window(atCocoaPoint: p)
    }

    func window(atCocoaPoint p: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        let ap = Geometry.axPoint(fromCocoa: p)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(ap.x), Float(ap.y), &element) == .success,
              let el = element else { return nil }
        var role: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role) == .success,
           (role as? String) == kAXWindowRole {
            return el
        }
        var win: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &win) == .success, let w = win {
            return (w as! AXUIElement)
        }
        return nil
    }

    // Reading / setting frames

    func frame(of w: AXUIElement) -> CGRect? {
        var posV: CFTypeRef?, sizeV: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &posV) == .success,
              AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &sizeV) == .success,
              let pv = posV, let sv = sizeV else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    func setFrame(_ w: AXUIElement, _ r: CGRect) {
        // Some apps animate resizing when "AXEnhancedUserInterface" is on – switch it off briefly.
        var pid: pid_t = 0
        AXUIElementGetPid(w, &pid)
        let app = AXUIElementCreateApplication(pid)
        let enhancedKey = "AXEnhancedUserInterface" as CFString
        var enh: CFTypeRef?
        let hadEnhanced = AXUIElementCopyAttributeValue(app, enhancedKey, &enh) == .success
            && (enh as? Bool) == true
        if hadEnhanced { AXUIElementSetAttributeValue(app, enhancedKey, kCFBooleanFalse) }

        var p = r.origin, s = r.size
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return }
        // Size → position → size: lands correctly even when moving between displays.
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)

        // Some apps apply only part of the change (e.g. the size is clamped by the old screen
        // when moving between displays with different resolutions) – check and correct.
        for _ in 0..<2 {
            guard let actual = frame(of: w), !actual.approxEqual(r, tolerance: 2) else { break }
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
        }

        if hadEnhanced { AXUIElementSetAttributeValue(app, enhancedKey, kCFBooleanTrue) }
    }

    // Restore memory

    private func index(of w: AXUIElement) -> Int? {
        records.firstIndex { CFEqual($0.window, w) }
    }

    private func remember(_ w: AXUIElement, before: CGRect) {
        if let i = index(of: w) {
            // Only overwrite if the user changed the window themselves since the last snap.
            if !records[i].lastSet.approxEqual(before) { records[i].original = before }
        } else {
            records.append(Record(window: w, original: before, lastSet: .null))
            if records.count > 200 { records.removeFirst() }
        }
    }

    fileprivate func noteResult(_ w: AXUIElement) {
        if let i = index(of: w), let actual = frame(of: w) { records[i].lastSet = actual }
    }

    // Performing actions

    func hasRestoreRecord(_ w: AXUIElement) -> Bool { index(of: w) != nil }

    /// Windows-style repeat presses: ↑ on a top-half window maximizes, ↓ on a maximized window restores,
    /// ← / → on an already snapped window cycles ½ → ⅓ → ⅔.
    private func resolve(_ action: SnapAction, current: CGRect, screen: NSScreen, canRestore: Bool) -> SnapAction {
        func isAt(_ a: SnapAction) -> Bool {
            guard let r = Geometry.target(for: a, on: screen, current: current) else { return false }
            return r.approxEqual(current, tolerance: 16)
        }
        let cycle = AppSettings.shared.cycleWidths
        switch action {
        case .topHalf where isAt(.topHalf):
            return .maximize
        case .bottomHalf where isAt(.maximize) && canRestore:
            return .restore
        case .leftHalf where cycle:
            if isAt(.leftHalf) { return .leftThird }
            if isAt(.leftThird) { return .leftTwoThirds }
            return .leftHalf
        case .rightHalf where cycle:
            if isAt(.rightHalf) { return .rightThird }
            if isAt(.rightThird) { return .rightTwoThirds }
            return .rightHalf
        default:
            return action
        }
    }

    func perform(_ requested: SnapAction, on window: AXUIElement? = nil,
                 preFrame: CGRect? = nil, screen forcedScreen: NSScreen? = nil,
                 offerAssist: Bool = true, flash: Bool = false) {
        if requested == .showDesktop {
            guard isTrusted(prompt: false) else { _ = isTrusted(prompt: true); return }
            DesktopToggler.shared.toggle()
            return
        }
        if requested == .screenshot {
            ScreenSnipper.shared.start()
            return
        }
        // Our own windows: handled directly (AX calls into our own process would block the main thread).
        if window == nil, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            performOnOwnWindow(requested)
            return
        }
        guard isTrusted(prompt: false) else {
            _ = isTrusted(prompt: true)
            return
        }
        guard let w = window ?? focusedWindow(), let current = frame(of: w) else {
            NSSound.beep()
            return
        }
        let before = preFrame ?? current

        // Repeat-press behaviour only for keyboard/menu (not for drag snapping).
        var action = requested
        if window == nil, let scr = Geometry.screen(forAX: current) {
            action = resolve(requested, current: current, screen: scr, canRestore: hasRestoreRecord(w))
        }

        switch action {
        case .restore:
            if let i = index(of: w) {
                let original = records[i].original
                if flash { SnapOverlay.shared.flash(cocoaRect: Geometry.flip(original)) }
                setFrame(w, original)
                records.remove(at: i)
            } else {
                NSSound.beep()
            }
            return
        case .nextDisplay, .previousDisplay:
            moveToDisplay(w, current: current, step: action == .nextDisplay ? 1 : -1)
            return
        default:
            break
        }

        guard let screen = forcedScreen ?? Geometry.screen(forAX: current) else { return }
        guard let target = Geometry.target(for: action, on: screen, current: current) else { return }
        if flash { SnapOverlay.shared.flash(cocoaRect: Geometry.flip(target)) }
        remember(w, before: before)
        setFrame(w, target)
        if action != .maximize { alignIfOversized(w, target: target, screen: screen) }
        noteResult(w)
        // Some apps apply a resize late or only partly (e.g. while animating) – check once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                let wm = WindowManager.shared
                guard let f = wm.frame(of: w), !f.approxEqual(target, tolerance: 2) else { return }
                wm.setFrame(w, target)
                if action != .maximize { wm.alignIfOversized(w, target: target, screen: screen) }
                wm.noteResult(w)
            }
        }
        if action == .maximize { DiagLog.maximize(screen: screen, target: target, actual: frame(of: w)) }

        if offerAssist {
            SnapAssist.shared.offer(after: action, window: w, screen: screen)
        }
    }

    /// Double-click on a title bar: maximize ↔ smaller.
    func toggleMaximize(_ w: AXUIElement) {
        guard let current = frame(of: w), let screen = Geometry.screen(forAX: current) else { return }
        let maxRect = Geometry.maximizeFrame(screen)
        let usable = Geometry.usableFrame(screen)
        // "Maximized" = (nearly) fills the screen – also when it was maximized by macOS or another app.
        func isLarge(_ r: CGRect) -> Bool { r.width >= usable.width * 0.9 && r.height >= usable.height * 0.85 }

        if current.approxEqual(maxRect, tolerance: 16) || isLarge(current) {
            // Maximized → always make it clearly smaller.
            let mode = AppSettings.shared.restoreSize
            var target: CGRect?
            if let i = index(of: w) {
                let previous = records[i].original
                if mode == .previous && !isLarge(previous) { target = previous }
                records.remove(at: i)
            }
            let smaller = target ?? {
                let size = CGSize(width: (usable.width * mode.fraction).rounded(),
                                  height: (usable.height * mode.fraction).rounded())
                return CGRect(x: (usable.midX - size.width / 2).rounded(), y: (usable.midY - size.height / 2).rounded(),
                              width: size.width, height: size.height)
            }()
            setFrame(w, smaller)
        } else {
            remember(w, before: current)
            setFrame(w, maxRect)
            noteResult(w)
            DiagLog.maximize(screen: screen, target: maxRect, actual: frame(of: w))
        }
    }

    /// Some apps can't get as small as the target (minimum window size). Keep such a window on
    /// screen and flush with the zone's outer edge instead of hanging over into the next zone.
    fileprivate func alignIfOversized(_ w: AXUIElement, target: CGRect, screen: NSScreen) {
        guard let actual = frame(of: w) else { return }
        let usable = Geometry.usableFrame(screen)
        let tol = CGFloat(AppSettings.shared.windowGap) + 2  // zone edges sit one gap inside the screen
        var origin = actual.origin
        if actual.width > target.width + 2 {
            if abs(target.maxX - usable.maxX) < tol { origin.x = target.maxX - actual.width }
            else if abs(target.minX - usable.minX) < tol { origin.x = target.minX }
            else { origin.x = target.midX - actual.width / 2 }
            origin.x = max(usable.minX, min(origin.x, usable.maxX - actual.width))
        }
        if actual.height > target.height + 2 {
            if abs(target.maxY - usable.maxY) < tol { origin.y = target.maxY - actual.height }
            else if abs(target.minY - usable.minY) < tol { origin.y = target.minY }
            else { origin.y = target.midY - actual.height / 2 }
            origin.y = max(usable.minY, min(origin.y, usable.maxY - actual.height))
        }
        guard abs(origin.x - actual.minX) > 1 || abs(origin.y - actual.minY) > 1 else { return }
        var p = CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
        if let pv = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
        }
    }


    private func displayTarget(current: CGRect, step: Int) -> CGRect? {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        guard screens.count > 1,
              let src = Geometry.screen(forAX: current),
              let idx = screens.firstIndex(of: src) else { return nil }
        let dst = screens[(idx + step + screens.count) % screens.count]
        let sv = Geometry.usableFrame(src)
        let dv = Geometry.usableFrame(dst)
        // Keep relative position & size.
        let rx = (current.minX - sv.minX) / sv.width
        let ry = (current.minY - sv.minY) / sv.height
        let rw = min(current.width / sv.width, 1)
        let rh = min(current.height / sv.height, 1)
        var target = CGRect(x: dv.minX + rx * dv.width, y: dv.minY + ry * dv.height,
                            width: rw * dv.width, height: rh * dv.height)
        target.origin.x = min(max(target.minX, dv.minX), dv.maxX - target.width)
        target.origin.y = min(max(target.minY, dv.minY), dv.maxY - target.height)
        return Geometry.rounded(target)
    }

    private func moveToDisplay(_ w: AXUIElement, current: CGRect, step: Int) {
        guard let target = displayTarget(current: current, step: step) else { NSSound.beep(); return }
        setFrame(w, target)
        if let i = index(of: w), let actual = frame(of: w) { records[i].lastSet = actual }
    }

    // Own windows (settings window)
    private var ownOriginals: [Int: CGRect] = [:]

    /// Drag-snap for our own (settings) window.
    func snapOwnWindow(_ win: NSWindow, action: SnapAction, screen: NSScreen, before: CGRect) {
        guard let t = Geometry.target(for: action, on: screen, current: before) else { return }
        if ownOriginals[win.windowNumber] == nil { ownOriginals[win.windowNumber] = before }
        win.setFrame(Geometry.flip(t), display: true, animate: true)
    }

    private func performOnOwnWindow(_ action: SnapAction) {
        guard let win = NSApp.keyWindow ?? NSApp.mainWindow else { NSSound.beep(); return }
        let current = Geometry.flip(win.frame)
        var action = action
        if let screen = win.screen ?? NSScreen.main {
            action = resolve(action, current: current, screen: screen,
                             canRestore: ownOriginals[win.windowNumber] != nil)
        }
        var target: CGRect?
        switch action {
        case .restore:
            target = ownOriginals.removeValue(forKey: win.windowNumber)
        case .nextDisplay, .previousDisplay:
            target = displayTarget(current: current, step: action == .nextDisplay ? 1 : -1)
        default:
            if let screen = win.screen ?? NSScreen.main {
                target = Geometry.target(for: action, on: screen, current: current)
                if target != nil && ownOriginals[win.windowNumber] == nil { ownOriginals[win.windowNumber] = current }
            }
        }
        guard let t = target else { NSSound.beep(); return }
        win.setFrame(Geometry.flip(t), display: true, animate: true)
    }
}

// MARK: - Diagnostics (~/Library/Logs/Paneless.log)

@MainActor
enum DiagLog {
    /// One line in ~/Library/Logs/Paneless.log (for bug reports).
    static func line(_ text: String) {
        let line = "\(Date()) \(text)\n"
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Paneless.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    static func maximize(screen: NSScreen, target: CGRect, actual: CGRect?) {
        let line = "\(Date()) maximize screen=\(screen.localizedName) frame=\(screen.frame) visible=\(screen.visibleFrame) target=\(target) actual=\(actual.map { "\($0)" } ?? "nil")\n"
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Paneless.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

// MARK: - macOS' green-button menu – overlaps the Snap Layouts flyout

/// macOS' own menu that appears when hovering a window's green button (Move & Resize, Fill & Arrange).
/// Hidden setting, same as `defaults write -g NSZoomButtonShowMenu -bool no`. Apps read it when they
/// launch, so it applies to apps opened afterwards (everywhere after logging out and back in).
enum AppleZoomMenu {
    private static let key = "NSZoomButtonShowMenu" as CFString

    static var isShown: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyAppValue(key, kCFPreferencesAnyApplication) as? Bool) ?? true
    }

    static func setShown(_ shown: Bool) {
        // Showing it = removing the override, so macOS' default applies again.
        CFPreferencesSetAppValue(key, shown ? nil : kCFBooleanFalse, kCFPreferencesAnyApplication)
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    }
}

// MARK: - macOS' own window tiling (Sequoia+) – conflicts with drag-to-snap

enum MacTiling {
    private static let domain = "com.apple.WindowManager" as CFString
    private static let keys = ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"]

    /// True if macOS also tiles windows dragged to screen edges / the menu bar (default on).
    static var isActive: Bool {
        CFPreferencesAppSynchronize(domain)
        return keys.contains { (CFPreferencesCopyAppValue($0 as CFString, domain) as? Bool) ?? true }
    }

    /// Same as switching off "Drag windows to screen edges to tile" and
    /// "Drag windows to menu bar to fill screen" in System Settings → Desktop & Dock.
    static func disable() {
        for key in keys { CFPreferencesSetAppValue(key as CFString, kCFBooleanFalse, domain) }
        CFPreferencesAppSynchronize(domain)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
