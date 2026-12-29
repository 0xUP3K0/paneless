// Paneless – search in the settings window (⌘F, Edit → Find…): type part of a setting's name,
// pick a result, and the window jumps to that tab and highlights the setting.
// https://github.com/0xUP3K0/paneless · MIT License

import SwiftUI
import Combine

/// The settings window's tabs, in order.
enum SettingsPage: Int, CaseIterable {
    case general, snapping, altTab, screenshot, shortcuts

    var title: String {
        switch self {
        case .general: return "General"
        case .snapping: return "Snapping"
        case .altTab: return "Alt-Tab"
        case .screenshot: return "Screenshot"
        case .shortcuts: return "Shortcuts"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .snapping: return "rectangle.split.2x1"
        case .altTab: return "rectangle.on.rectangle"
        case .screenshot: return "camera.viewfinder"
        case .shortcuts: return "keyboard"
        }
    }
}

struct SearchEntry: Identifiable {
    let id: String          // the anchor the setting's row carries (.searchAnchor)
    let title: String
    let page: SettingsPage
    var section: String? = nil
    var keywords: String = ""
    var detail: String? = nil

    var path: String { [page.title, section].compactMap { $0 }.joined(separator: " › ") }
}

// MARK: - Index

@MainActor
enum SettingsIndex {
    static var all: [SearchEntry] {
        var e: [SearchEntry] = [
            // General
            .init(id: "general.appearance", title: "Appearance", page: .general,
                  keywords: "light dark system theme dark mode look colors"),
            .init(id: "general.launchAtLogin", title: "Launch at login", page: .general, section: "Startup",
                  keywords: "startup autostart boot background login items"),
            .init(id: "general.hideDock", title: "Hide from the Dock when this window is closed", page: .general,
                  section: "Startup", keywords: "dock icon background"),
            .init(id: "general.menuBar", title: "Show icon in the menu bar", page: .general, section: "Startup",
                  keywords: "status item tray menubar"),
            .init(id: "general.updates", title: "Check for updates automatically", page: .general, section: "Updates",
                  keywords: "update version new release check for updates sparkle"),
            .init(id: "general.accessibility", title: "Accessibility permission", page: .general, section: "Permissions",
                  keywords: "privacy grant access permissions"),
            .init(id: "general.screenRecording", title: "Screen Recording permission", page: .general,
                  section: "Permissions", keywords: "privacy grant access permissions previews screenshots"),
            .init(id: "general.resetPermissions", title: "Reset Permissions…", page: .general,
                  keywords: "permission not working broken ticked"),
            .init(id: "general.quit", title: "Relaunch or Quit", page: .general, keywords: "restart exit close app"),

            // Snapping
            .init(id: "snap.drag", title: "Snap windows by dragging them to screen edges and corners", page: .snapping,
                  keywords: "drag to snap edges corners aero snap"),
            .init(id: "snap.doubleClick", title: "Double-click a title bar to maximize / restore", page: .snapping,
                  keywords: "maximize zoom title bar double click"),
            .init(id: "snap.restoreSize", title: "Size when making it smaller", page: .snapping,
                  keywords: "restore size double click smaller"),
            .init(id: "snap.gap", title: "Gap between windows", page: .snapping,
                  keywords: "gaps margin spacing padding space"),
            .init(id: "snap.layouts", title: "Snap Layouts", page: .snapping,
                  keywords: "zones top middle halves thirds quarters"),
            .init(id: "snap.zoomMenu", title: "Window menu on the green button", page: .snapping,
                  keywords: "zoom button maximize button hover menu green"),
            .init(id: "snap.hideAppleMenu", title: "Hide macOS' own green-button menu", page: .snapping,
                  keywords: "apple tiling menu green button"),
            .init(id: "snap.assist", title: "Snap Assist", page: .snapping, keywords: "fill rest pick another window"),
            .init(id: "snap.cycle", title: "Repeat ← / → to cycle widths", page: .snapping,
                  keywords: "cycle width half third two thirds left right"),
            .init(id: "snap.dockPreviews", title: "Window previews on the Dock", page: .snapping, section: "Dock & Desktop",
                  keywords: "dock hover thumbnails taskbar previews"),
            .init(id: "snap.dockClick", title: "Click the Dock icon again to minimize", page: .snapping,
                  section: "Dock & Desktop", keywords: "dock taskbar minimize restore click"),
            .init(id: "snap.shake", title: "Shake to minimize other windows", page: .snapping, section: "Dock & Desktop",
                  keywords: "aero shake minimize others"),

            // Alt-Tab
            .init(id: "alttab.enable", title: "Enable Alt-Tab window switcher", page: .altTab,
                  keywords: "switcher app switcher command tab option tab windows"),
            .init(id: "alttab.trigger", title: "Alt-Tab shortcut", page: .altTab,
                  keywords: "command tab option tab key switcher shortcut"),
            .init(id: "alttab.allSpaces", title: "Show windows from all desktops", page: .altTab, section: "Switcher",
                  keywords: "spaces desktops hidden apps"),
            .init(id: "alttab.minimized", title: "Include minimized windows", page: .altTab, section: "Switcher",
                  keywords: "minimised"),
            .init(id: "alttab.keys", title: "While switching: W close · M minimize", page: .altTab, section: "Switcher",
                  keywords: "close minimize keys"),
            .init(id: "alttab.previewSize", title: "Preview size", page: .altTab, section: "Switcher",
                  keywords: "thumbnail size bigger smaller"),
            .init(id: "alttab.iconSize", title: "App icon size", page: .altTab, section: "Switcher",
                  keywords: "icons bigger smaller"),

            // Screenshot
            .init(id: "shot.enable", title: "Windows-style screenshots", page: .screenshot,
                  keywords: "screenshot snipping tool snip screen capture win shift s print screen rectangle freeform window full screen"),
            .init(id: "shot.shortcut", title: "Screenshot shortcut", page: .screenshot,
                  keywords: "screenshot keys hotkey command shift s option shift s command shift 4",
                  detail: AppSettings.shared.shortcuts[.screenshot]?.displayString),

            .init(id: "shortcuts.reset", title: "Reset shortcuts to defaults", page: .shortcuts,
                  keywords: "reset default keyboard shortcuts hotkeys"),
        ]
        for group in SnapAction.groups {
            for action in group.actions where action != .screenshot {
                e.append(.init(id: "shortcut.\(action.rawValue)", title: action.title, page: .shortcuts,
                               section: group.title, keywords: "keyboard shortcut hotkey keys",
                               detail: AppSettings.shared.shortcuts[action]?.displayString))
            }
        }
        return e
    }

    static func matches(_ query: String) -> [SearchEntry] {
        let fold: (String) -> String = { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        let words = q.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let hits = all.filter { e in
            let hay = fold([e.title, e.section ?? "", e.page.title, e.keywords].joined(separator: " "))
            return words.allSatisfy { hay.contains($0) }
        }
        // Titles starting with the search first, then titles containing it, then keyword matches.
        func rank(_ e: SearchEntry) -> Int {
            let t = fold(e.title)
            return t.hasPrefix(q) ? 0 : (t.contains(q) ? 1 : 2)
        }
        return hits.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }
}

// MARK: - Jump + highlight

@MainActor
final class SettingsSearch: ObservableObject {
    static let shared = SettingsSearch()

    /// Row to scroll to (consumed by the tab showing it).
    @Published var target: String?
    /// Row to highlight briefly.
    @Published var highlighted: String?

    func reveal(_ id: String) {
        target = id
        highlighted = id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if self.target == id { self.target = nil }
            try? await Task.sleep(for: .milliseconds(1300))
            if self.highlighted == id { self.highlighted = nil }
        }
    }
}

/// Marks a settings row so search can scroll to it and highlight it.
@MainActor
private struct SearchAnchor: ViewModifier {
    let id: String
    @ObservedObject private var search = SettingsSearch.shared

    func body(content: Content) -> some View {
        content
            .id(id)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(search.highlighted == id ? 0.28 : 0))
                    .padding(.horizontal, -6).padding(.vertical, -3)
            )
            .animation(.easeInOut(duration: 0.35), value: search.highlighted)
    }
}

extension View {
    func searchAnchor(_ id: String) -> some View { modifier(SearchAnchor(id: id)) }
}

/// Wraps a tab's Form so a picked search result scrolls into view.
@MainActor
struct SearchScroll<Content: View>: View {
    let content: Content
    @ObservedObject private var search = SettingsSearch.shared

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollViewReader { proxy in
            content.onReceive(search.$target) { target in
                guard let target else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120)) // let a freshly opened tab lay out first
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
                }
            }
        }
    }
}

// MARK: - The search sheet

@MainActor
struct SettingsSearchView: View {
    let onPick: (SearchEntry) -> Void
    let onCancel: () -> Void

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    init(onPick: @escaping (SearchEntry) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }

    private var results: [SearchEntry] { SettingsIndex.matches(query) }

    var body: some View {
        let results = self.results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(.secondary)
                TextField("Search settings", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { pick(results) }
                    .onKeyPress(.downArrow) {
                        selection = min(selection + 1, max(results.count - 1, 0)); return .handled
                    }
                    .onKeyPress(.upArrow) {
                        selection = max(selection - 1, 0); return .handled
                    }
                    .onExitCommand(perform: onCancel)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                // Esc closes the sheet even when the text field doesn't have focus.
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)

            Divider()

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                hint("Type to find a setting – ↑ ↓ to choose, ↩ to open, Esc to close")
            } else if results.isEmpty {
                hint("No settings found for “\(query)”")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                                row(entry, selected: index == selection)
                                    .id(entry.id)
                                    .onTapGesture { onPick(entry) }
                                    .onHover { if $0 { selection = index } }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(CGFloat(results.count) * 46 + 12, 330))
                    .onChange(of: selection) { _, i in
                        if results.indices.contains(i) { proxy.scrollTo(results[i].id) }
                    }
                }
            }
        }
        .frame(width: 480)
        .onChange(of: query) { _, _ in selection = 0 }
        .onAppear { focused = true }
    }

    private func pick(_ results: [SearchEntry]) {
        guard results.indices.contains(selection) else { return }
        onPick(results[selection])
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 18)
    }

    private func row(_ e: SearchEntry, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: e.page.symbol)
                .frame(width: 22)
                .foregroundStyle(selected ? Color.white : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).lineLimit(1)
                Text(e.path).font(.caption)
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            Spacer(minLength: 8)
            if let d = e.detail {
                Text(d).font(.callout.monospaced())
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.secondary)
            }
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 10).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(selected ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
    }
}
