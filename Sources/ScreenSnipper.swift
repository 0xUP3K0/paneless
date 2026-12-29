// Paneless – Windows-style screenshots (like Win+Shift+S / the Snipping Tool): the screen freezes,
// a toolbar at the top offers Rectangle, Freeform, Window and Full Screen, and only the area you pick
// is kept – copied to the clipboard and saved where macOS saves screenshots. The full-screen capture
// is only held in memory and never saved.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import ScreenCaptureKit
import AudioToolbox

enum SnipMode: String, CaseIterable {
    case rectangle, freeform, window

    var hint: String {
        switch self {
        case .rectangle: return "Drag to select an area"
        case .freeform: return "Draw around the area you want"
        case .window: return "Click a window"
        }
    }
}

/// What the user picked, in the coordinates of one screen's overlay view.
enum SnipPick {
    case rect(CGRect)
    case path([CGPoint])
}

@MainActor
final class ScreenSnipper {
    static let shared = ScreenSnipper()

    private var overlays: [NSPanel] = []
    private var views: [SnipView] = []
    private var cursorTimer: Timer?
    private var busy = false

    /// Window frames when the screen froze (Cocoa coordinates, front to back).
    private(set) var windows: [CGRect] = []

    /// The last mode used is remembered, like the Snipping Tool.
    var mode: SnipMode = SnipMode(rawValue: UserDefaults.standard.string(forKey: "snipMode") ?? "") ?? .rectangle {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "snipMode")
            views.forEach { $0.modeChanged() }
        }
    }

    // MARK: Start

    func start() {
        guard !busy, overlays.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else {
            askForScreenRecording()
            return
        }
        busy = true
        windows = Self.visibleWindows()
        Task { @MainActor in
            let shots = await Self.captureAllScreens()
            busy = false
            guard !shots.isEmpty else { NSSound.beep(); return }
            show(shots)
        }
    }

    /// One frozen image per display, at full (Retina) resolution, without the mouse pointer.
    private static func captureAllScreens() async -> [(NSScreen, CGImage)] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return [] }
        var result: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
            let config = SCStreamConfiguration()
            config.width = Int(CGFloat(display.width) * screen.backingScaleFactor)
            config.height = Int(CGFloat(display.height) * screen.backingScaleFactor)
            config.showsCursor = false
            config.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: [])
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                result.append((screen, image))
            }
        }
        return result
    }

    /// Normal app windows on screen right now, front to back (for the Window mode).
    private static func visibleWindows() -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.width >= 40, r.height >= 40 else { return nil }
            return Geometry.flip(r)
        }
    }

    // MARK: Overlays

    private func show(_ shots: [(NSScreen, CGImage)]) {
        let mouse = NSEvent.mouseLocation
        let primaryScreen = shots.first(where: { $0.0.frame.contains(mouse) })?.0 ?? shots[0].0
        var keyPanel: NSPanel?
        for (screen, image) in shots {
            let p = KeyablePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isOpaque = true
            p.hasShadow = false
            p.backgroundColor = .black
            p.hidesOnDeactivate = false
            p.acceptsMouseMovedEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            let view = SnipView(image: image, screenFrame: screen.frame, showsToolbar: screen == primaryScreen,
                                toolbarTop: max(menuBar, 0) + 12)
            p.contentView = view
            p.setFrame(screen.frame, display: false)
            p.orderFrontRegardless()
            if screen == primaryScreen { keyPanel = p }
            overlays.append(p)
            views.append(view)
        }
        // Key window for Esc, without making Paneless the active app.
        keyPanel?.makeKey()
        // Another app is active, so macOS would keep resetting the pointer, and mouse-moved events
        // may not arrive: follow the mouse here (hover highlights) and keep the right pointer.
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { ScreenSnipper.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        cursorTimer = t
        tick()
    }

    private func tick() {
        let p = NSEvent.mouseLocation
        var overToolbar = false
        for v in views { if v.hover(atGlobal: p) { overToolbar = true } }
        (overToolbar ? NSCursor.arrow : NSCursor.crosshair).set()
    }

    func cancel() { close() }

    private func close() {
        cursorTimer?.invalidate()
        cursorTimer = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
    }

    // MARK: Result

    func finish(_ pick: SnipPick, in view: SnipView) {
        let image = view.image
        let scale = CGFloat(image.width) / view.bounds.width
        close()

        let cropped: CGImage?
        switch pick {
        case .rect(let r):
            // Image pixels are top-left based, the view is bottom-left based.
            let crop = CGRect(x: r.minX * scale, y: (view.bounds.height - r.maxY) * scale,
                              width: r.width * scale, height: r.height * scale).integral
            cropped = image.cropping(to: crop)
        case .path(let points):
            cropped = Self.cropFreeform(image, points: points, viewBounds: view.bounds, scale: scale)
        }
        guard let cropped else { NSSound.beep(); return }
        deliver(cropped, scale: scale)
    }

    /// The bounding box of the drawn shape, transparent outside the shape (like the Snipping Tool).
    private static func cropFreeform(_ image: CGImage, points: [CGPoint], viewBounds: CGRect, scale: CGFloat) -> CGImage? {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        let box = path.boundingBox.intersection(viewBounds)
        guard !box.isNull else { return nil }
        let w = Int((box.width * scale).rounded()), h = Int((box.height * scale).rounded())
        guard w > 0, h > 0 else { return nil }
        // Keep the screen's colors; fall back to sRGB if that color space can't back a bitmap.
        func context(_ space: CGColorSpace?) -> CGContext? {
            guard let space else { return nil }
            return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx = context(image.colorSpace) ?? context(CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        // View and context are both bottom-left based: shift the box to the origin, then scale to pixels.
        var t = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.minX, y: -box.minY)
        guard let pixelPath = path.copy(using: &t) else { return nil }
        ctx.addPath(pixelPath)
        ctx.clip()
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: -box.minX * scale, y: -box.minY * scale,
                                   width: CGFloat(image.width), height: CGFloat(image.height)))
        return ctx.makeImage()
    }

    private func deliver(_ cropped: CGImage, scale: CGFloat) {
        let rep = NSBitmapImageRep(cgImage: cropped)
        rep.size = NSSize(width: CGFloat(cropped.width) / scale, height: CGFloat(cropped.height) / scale) // keeps Retina DPI
        guard let png = rep.representation(using: .png, properties: [:]) else { NSSound.beep(); return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }

        let url = Self.saveURL()
        var saved: URL?
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url, options: .withoutOverwriting)
            saved = url
        } catch {
            DiagLog.line("screenshot: could not save to \(url.deletingLastPathComponent().lastPathComponent) – \(error.localizedDescription)")
        }
        Self.playShutter()
        SnipPreview.shared.show(image: NSImage(cgImage: cropped, size: rep.size), file: saved)
    }

    /// Where macOS saves screenshots (System Settings or ⌘⇧5 → Options), else the Desktop.
    private static func saveURL() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var folder = home.appendingPathComponent("Desktop")
        if let location = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String,
           !location.isEmpty {
            folder = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Screenshot \(f.string(from: Date()))"
        var url = folder.appendingPathComponent(base + ".png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n)).png")
            n += 1
        }
        return url
    }

    /// The macOS screenshot sound – only if "Play user interface sound effects" is on
    /// (System Settings → Sound), like macOS' own screenshots, and through the same output and volume.
    private static func playShutter() {
        guard uiSoundsEnabled else { return }
        if shutterSound == 0 {
            let url = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            AudioServicesCreateSystemSoundID(url as CFURL, &shutterSound)
        }
        if shutterSound != 0 { AudioServicesPlaySystemSound(shutterSound) }
    }

    private static var shutterSound: SystemSoundID = 0

    private static var uiSoundsEnabled: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication) // pick up a change made just now
        guard let value = CFPreferencesCopyAppValue("com.apple.sound.uiaudio.enabled" as CFString,
                                                    kCFPreferencesAnyApplication) else { return true } // default: on
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.intValue != 0 }
        return true
    }

    private func askForScreenRecording() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Screen Recording permission needed"
        alert.informativeText = "\(appDisplayName) needs Screen Recording permission to take screenshots. Turn it on in System Settings → Privacy & Security → Screen & System Audio Recording."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { openScreenRecordingSettings() }
    }
}

// MARK: - The frozen screen, the selection and the toolbar

@MainActor
final class SnipView: NSView {
    enum Button: CaseIterable { case rectangle, freeform, window, fullScreen, close }

    let image: CGImage
    private let screenFrame: CGRect
    private let showsToolbar: Bool
    private let toolbarTop: CGFloat

    private var start: CGPoint?
    private var selection: CGRect?
    private var lasso: [CGPoint] = []
    private var hoverButton: Button?
    private var hoverWindow: CGRect?       // local coordinates

    /// Smallest selection kept, in pixels; anything smaller counts as a misclick and you draw again.
    private static let minPixels: CGFloat = 5

    init(image: CGImage, screenFrame: CGRect, showsToolbar: Bool, toolbarTop: CGFloat) {
        self.image = image
        self.screenFrame = screenFrame
        self.showsToolbar = showsToolbar
        self.toolbarTop = toolbarTop
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var mode: SnipMode { ScreenSnipper.shared.mode }
    private var scale: CGFloat { CGFloat(image.width) / max(bounds.width, 1) }

    func modeChanged() {
        selection = nil
        lasso = []
        hoverWindow = nil
        needsDisplay = true
    }

    // MARK: Toolbar layout

    private static let buttonSize = CGSize(width: 44, height: 36)
    private static let toolbarPad: CGFloat = 4
    private static let separator: CGFloat = 9

    private var toolbarRect: CGRect {
        let w = Self.toolbarPad * 2 + Self.buttonSize.width * 5 + Self.separator
        let h = Self.toolbarPad * 2 + Self.buttonSize.height
        return CGRect(x: (bounds.width - w) / 2, y: bounds.maxY - toolbarTop - h, width: w, height: h).integral
    }

    private func rect(for button: Button) -> CGRect {
        let i = CGFloat(Button.allCases.firstIndex(of: button) ?? 0)
        let extra: CGFloat = button == .close ? Self.separator : 0
        return CGRect(x: toolbarRect.minX + Self.toolbarPad + i * Self.buttonSize.width + extra,
                      y: toolbarRect.minY + Self.toolbarPad, width: Self.buttonSize.width, height: Self.buttonSize.height)
    }

    private func button(at p: CGPoint) -> Button? {
        guard showsToolbar, toolbarRect.contains(p) else { return nil }
        return Button.allCases.first { rect(for: $0).contains(p) }
    }

    /// Mouse position from the controller's timer; returns true while over the toolbar.
    func hover(atGlobal g: CGPoint) -> Bool {
        let p = CGPoint(x: g.x - screenFrame.minX, y: g.y - screenFrame.minY)
        let inside = bounds.contains(p)
        let b = inside ? button(at: p) : nil
        var newWindow: CGRect?
        if inside, b == nil, mode == .window, !(showsToolbar && toolbarRect.contains(p)) {
            newWindow = ScreenSnipper.shared.windows.first { $0.contains(g) }
                .map { $0.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY).intersection(bounds) }
        }
        if b != hoverButton || newWindow != hoverWindow {
            hoverButton = b
            hoverWindow = newWindow
            needsDisplay = true
        }
        return b != nil || (inside && showsToolbar && toolbarRect.contains(p))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: bounds)

        // Dim everything except the selection (or the window under the mouse).
        let clear = CGMutablePath()
        switch mode {
        case .rectangle: if let s = selection { clear.addRect(s) }
        case .freeform: if lasso.count > 2 { clear.addLines(between: lasso); clear.closeSubpath() }
        case .window: if let w = hoverWindow { clear.addRect(w) }
        }
        let dim = CGMutablePath()
        dim.addRect(bounds)
        dim.addPath(clear)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addPath(dim)
        ctx.fillPath(using: .evenOdd)

        switch mode {
        case .rectangle:
            if let s = selection {
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1)
                ctx.stroke(s.insetBy(dx: 0.5, dy: 0.5))
                drawSizeLabel(for: s, in: ctx)
            }
        case .freeform:
            if lasso.count > 1 {
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineJoin(.round)
                ctx.addLines(between: lasso)
                ctx.strokePath()
            }
        case .window:
            if let w = hoverWindow {
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(3)
                ctx.stroke(w.insetBy(dx: 1.5, dy: 1.5))
            }
        }

        if showsToolbar { drawToolbar(in: ctx) }
    }

    private func drawSizeLabel(for s: CGRect, in ctx: CGContext) {
        let label = "\(Int(s.width * scale)) × \(Int(s.height * scale))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        var origin = CGPoint(x: s.minX, y: s.minY - size.height - 8)
        if origin.y < 4 { origin.y = s.maxY + 6 }
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 10, height: size.height + 4)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        label.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2), withAttributes: attrs)
    }

    private func drawToolbar(in ctx: CGContext) {
        let bar = toolbarRect
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 12, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(NSColor(white: 0.16, alpha: 0.96).cgColor)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: bar.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.strokePath()

        for b in Button.allCases {
            let r = rect(for: b)
            let selected: Bool = {
                switch b {
                case .rectangle: return mode == .rectangle
                case .freeform: return mode == .freeform
                case .window: return mode == .window
                default: return false
                }
            }()
            if selected || hoverButton == b {
                let fill: NSColor = selected ? .controlAccentColor
                                             : (b == .close ? NSColor.systemRed.withAlphaComponent(0.85) : NSColor.white.withAlphaComponent(0.14))
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerWidth: 6, cornerHeight: 6, transform: nil))
                ctx.fillPath()
            }
            drawSymbol(symbol(for: b), in: r)
        }
        // Divider before the close button.
        let x = rect(for: .close).minX - Self.separator / 2
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
        ctx.move(to: CGPoint(x: x, y: bar.minY + 10))
        ctx.addLine(to: CGPoint(x: x, y: bar.maxY - 10))
        ctx.strokePath()

        // "You're in screenshot mode" – what to do now, under the toolbar.
        let hoverText: String? = {
            switch hoverButton {
            case .rectangle: return "Rectangle"
            case .freeform: return "Freeform"
            case .window: return "Window"
            case .fullScreen: return "Full screen – click to capture this screen"
            case .close: return "Close (Esc)"
            case nil: return nil
            }
        }()
        let text = (hoverText ?? "Screenshot – \(mode.hint) · Esc to cancel") as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let pill = CGRect(x: bar.midX - size.width / 2 - 10, y: bar.minY - size.height - 16,
                          width: size.width + 20, height: size.height + 8).integral
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.fillPath()
        text.draw(at: CGPoint(x: pill.minX + 10, y: pill.minY + 4), withAttributes: attrs)
    }

    private func symbol(for b: Button) -> String {
        switch b {
        case .rectangle: return "rectangle.dashed"
        case .freeform: return "lasso"
        case .window: return "macwindow"
        case .fullScreen: return "display"
        case .close: return "xmark"
        }
    }

    private func drawSymbol(_ name: String, in r: CGRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        else { return }
        let s = img.size
        img.draw(in: CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
    }

    // MARK: Mouse and keys

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if showsToolbar, toolbarRect.contains(p) {
            switch button(at: p) {
            case .rectangle: ScreenSnipper.shared.mode = .rectangle
            case .freeform: ScreenSnipper.shared.mode = .freeform
            case .window: ScreenSnipper.shared.mode = .window
            case .fullScreen: ScreenSnipper.shared.finish(.rect(bounds), in: self)
            case .close: ScreenSnipper.shared.cancel()
            case nil: break
            }
            return
        }
        switch mode {
        case .rectangle:
            start = p
            selection = nil
        case .freeform:
            lasso = [p]
        case .window:
            if let w = hoverWindow { ScreenSnipper.shared.finish(.rect(w), in: self) }
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch mode {
        case .rectangle:
            guard let a = start else { return }
            selection = CGRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(a.x - p.x), height: abs(a.y - p.y))
                .intersection(bounds)
        case .freeform:
            guard !lasso.isEmpty else { return }
            if let last = lasso.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 { lasso.append(p) }
        case .window:
            return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        switch mode {
        case .rectangle:
            guard let s = selection, big(s) else {
                selection = nil // a misclick: stay in screenshot mode and draw again
                needsDisplay = true
                return
            }
            ScreenSnipper.shared.finish(.rect(s), in: self)
        case .freeform:
            let path = CGMutablePath()
            if lasso.count > 2 { path.addLines(between: lasso) }
            guard lasso.count > 2, big(path.boundingBox) else {
                lasso = []
                needsDisplay = true
                return
            }
            ScreenSnipper.shared.finish(.path(lasso), in: self)
        case .window:
            break
        }
    }

    private func big(_ r: CGRect) -> Bool {
        r.width * scale >= Self.minPixels && r.height * scale >= Self.minPixels
    }

    override func rightMouseDown(with event: NSEvent) { ScreenSnipper.shared.cancel() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { ScreenSnipper.shared.cancel() } else { super.keyDown(with: event) } // Esc
    }

    override func cancelOperation(_ sender: Any?) { ScreenSnipper.shared.cancel() }
}

// MARK: - Thumbnail in the corner after a screenshot

@MainActor
final class SnipPreview {
    static let shared = SnipPreview()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var file: URL?

    func show(image: NSImage, file: URL?) {
        self.file = file
        hideWork?.cancel()
        panel?.orderOut(nil)
        fading?.orderOut(nil)
        fading = nil

        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let v = screen?.visibleFrame else { return }
        let maxSide: CGFloat = 180
        let aspect = image.size.width / max(image.size.height, 1)
        let size = aspect >= 1 ? NSSize(width: maxSide, height: max(maxSide / aspect, 40))
                               : NSSize(width: max(maxSide * aspect, 40), height: maxSide)
        let frame = NSRect(x: v.maxX - size.width - 20, y: v.minY + 20, width: size.width, height: size.height)

        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let imageView = ClickableImageView(frame: NSRect(origin: .zero, size: size))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = 1
        imageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        imageView.toolTip = file.map { "Saved to \($0.deletingLastPathComponent().lastPathComponent) – click to open" }
            ?? "Copied to the clipboard"
        imageView.onClick = { [weak self] in self?.open() }
        p.contentView = imageView
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 }
        panel = p

        let work = DispatchWorkItem { MainActor.assumeIsolated { SnipPreview.shared.hide() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func open() {
        if let file { NSWorkspace.shared.open(file) }
        hide()
    }

    private var fading: NSPanel?

    private func hide() {
        guard let p = panel else { return }
        panel = nil
        fading = p
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            MainActor.assumeIsolated {
                SnipPreview.shared.fading?.orderOut(nil)
                SnipPreview.shared.fading = nil
            }
        }
    }
}

private final class ClickableImageView: NSImageView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
}
