import AppKit
import SwiftUI

/// A monochrome version of the four tiles and central D. The system supplies the menu bar color.
enum StatusIcon {
    private static func letter(_ rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        path.move(to: NSPoint(x: x, y: y))
        path.line(to: NSPoint(x: x + w * 0.43, y: y))
        path.curve(to: NSPoint(x: x + w * 0.43, y: y + h),
                   controlPoint1: NSPoint(x: x + w * 1.19, y: y),
                   controlPoint2: NSPoint(x: x + w * 1.19, y: y + h))
        path.line(to: NSPoint(x: x, y: y + h))
        path.close()
        return path
    }

    private static func drawLogo(paused: Bool, opacity: CGFloat) {
        NSColor.black.withAlphaComponent(opacity).setFill()
        for x in [CGFloat(1), 9.6] {
            for y in [CGFloat(1), 9.6] {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 7.4, height: 7.4),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        letter(NSRect(x: 5.8, y: 4.6, width: 7.8, height: 8.8)).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(opacity).setFill()
        if paused {
            for x in [CGFloat(7), 10] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 6, width: 1.8, height: 6),
                             xRadius: 0.6, yRadius: 0.6).fill()
            }
        } else {
            let d = letter(NSRect(x: 6.7, y: 5.6, width: 6.1, height: 6.8))
            d.append(letter(NSRect(x: 8.3, y: 7.2, width: 3, height: 3.6)))
            d.windingRule = .evenOdd
            d.fill()
        }
    }

    /// Progress fills clockwise from the top. A separated dot marks an available update.
    static func image(progress: Double?, paused: Bool = false, update: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            if paused {
                drawLogo(paused: true, opacity: 1)
            } else if let progress {
                drawLogo(paused: false, opacity: 0.3)
                let fraction = min(1, max(0, progress))
                if fraction >= 1 {
                    drawLogo(paused: false, opacity: 1)
                } else if fraction > 0 {
                    NSGraphicsContext.saveGraphicsState()
                    let center = NSPoint(x: 9, y: 9)
                    let sweep = NSBezierPath()
                    sweep.move(to: center)
                    sweep.appendArc(withCenter: center, radius: 25, startAngle: 90,
                                    endAngle: 90 - 360 * fraction, clockwise: true)
                    sweep.close()
                    sweep.addClip()
                    drawLogo(paused: false, opacity: 1)
                    NSGraphicsContext.restoreGraphicsState()
                }
            } else {
                drawLogo(paused: false, opacity: 1)
            }
            if update {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: 11, y: 11, width: 7, height: 7)).fill()
                NSGraphicsContext.restoreGraphicsState()
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12.4, y: 12.4, width: 4.2, height: 4.2)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "DigUp"
        return image
    }
}

/// The menubar icon and its menu: what's going on (with a progress bar), Search…, the window, Pause, Settings, Quit.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    var onSearch: () -> Void = {}
    var onOpenWindow: () -> Void = {}
    var onSettings: () -> Void = {}
    var onActivity: () -> Void = {}
    var onChooseFolders: () -> Void = {}
    var onPauseChanged: (Bool) -> Void = { _ in }
    var onCheckForUpdates: () -> Void = {}
    private var shownProgress: Double?
    private var hasImage = false
    private var shownPaused = false
    private var shownUpdate = false
    let transition = MenuTransition()
    var onMenuOpen: () -> Void = {}
    var onToggle: () -> Void = {}

    /// The status button's bounds in screen coordinates, for positioning Search.
    var searchAnchor: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    init(model: AppModel) {
        self.model = model
        super.init()
        menu.delegate = self
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusButtonClicked(_:))
            statusItem.length = 32
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("DigUp")
            button.setAccessibilityHelp("Click to toggle search. Right-click for the menu.")
        }
        refreshButton()
        transition.install(on: statusItem)
        observeModel()
    }

    @objc private func statusButtonClicked(_ sender: NSStatusBarButton) {
        handleClick(sender, event: NSApp.currentEvent)
    }

    private func handleClick(_ sender: NSStatusBarButton, event: NSEvent?) {
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            showMenu(from: sender)
        } else {
            onToggle()
        }
    }

    private func showMenu(from button: NSStatusBarButton) {
        button.highlight(true)
        defer { button.highlight(false) }
        _ = menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: button.bounds.minY), in: button)
    }

    func menuWillOpen(_ menu: NSMenu) {
        onMenuOpen()
    }

    private func observeModel() {
        withObservationTracking {
            _ = model.status
            _ = model.progress
            _ = model.updateAvailable
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshButton()
                self?.observeModel()
            }
        }
    }

    private func refreshButton() {
        guard let button = statusItem.button else { return }
        let progress = model.progress.map { ($0 * 50).rounded() / 50 }   // redraw in 2% steps, not every file
        let paused = model.status.paused, update = model.updateAvailable != nil
        if progress != shownProgress || paused != shownPaused || update != shownUpdate || !hasImage {
            let image = StatusIcon.image(progress: progress, paused: paused, update: update)
            button.image = image
            hasImage = true
            shownProgress = progress
            shownPaused = paused
            shownUpdate = update
        }
        button.toolTip = "DigUp — \(model.statusLine)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem()
        let view = NSHostingView(rootView: MenuStatusView(model: model))
        view.frame.size = view.fittingSize
        header.view = view
        menu.addItem(header)
        menu.addItem(.separator())
        if let version = model.updateAvailable {
            menu.addItem(ActionMenuItem("Update to DigUp \(version)…") { [weak self] in self?.onCheckForUpdates() })
            menu.addItem(.separator())
        }

        if !model.hasFolders {
            menu.addItem(ActionMenuItem("Choose Folders to Search…") { [weak self] in self?.onChooseFolders() })
        }
        let search = ActionMenuItem("Search…") { [weak self] in self?.onSearch() }
        if let hotkey = model.hotkey, let (key, modifiers) = hotkey.menuEquivalent {
            search.keyEquivalent = key
            search.keyEquivalentModifierMask = modifiers
        }
        menu.addItem(search)
        menu.addItem(ActionMenuItem("Index Activity…") { [weak self] in self?.onActivity() })
        menu.addItem(ActionMenuItem("Open DigUp") { [weak self] in self?.onOpenWindow() })
        if model.hasFolders {
            menu.addItem(.separator())
            let paused = model.status.paused
            menu.addItem(ActionMenuItem(paused ? "Resume Indexing" : "Pause Indexing") { [weak self] in
                self?.onPauseChanged(!paused)
            })
        }
        switch model.download.phase {
        case .failed, .needed:
            menu.addItem(ActionMenuItem("Download the Model") { [weak self] in self?.model.download.start() })
        default:
            break
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak self] in self?.onSettings() })
        if model.updateAvailable == nil {
            menu.addItem(ActionMenuItem("Check for Updates…") { [weak self] in self?.onCheckForUpdates() })
        }
        menu.addItem(ActionMenuItem("Quit DigUp", key: "q") { NSApp.terminate(nil) })
    }

    /// The menu as text, for the -debugMenu launch argument (menus can't be clicked from a script).
    func describeMenu() -> String {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        return menu.items.map { item in
            if item.isSeparatorItem { return "—" }
            if item.view != nil { return "[\(model.statusLine)]" }
            return item.title + (item.isEnabled ? "" : " (disabled)")
        }.joined(separator: " | ")
    }

    /// Runs a menu item by title, for -debugMenu.
    func performItem(titled title: String) {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        guard let item = menu.items.first(where: { $0.title == title }), let action = item.action else { return }
        NSApp.sendAction(action, to: item.target, from: item)
    }
}

/// The top of the menu: the status line, a detail (where, or how long), and progress while there is some.
struct MenuStatusView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.statusLine)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let progress = model.progress {
                ProgressView(value: progress)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(width: 280, alignment: .leading)
    }

    private var detail: String? {
        if model.download.isActive { return model.download.progressText }
        if case .failed(let message) = model.download.phase { return message }
        guard model.hasFolders else { return "Pick the folders it should search." }
        let missing = Set(model.status.missingRoots), unreadable = Set(model.status.unreadableRoots)
        let names = model.settings.roots.map { root in
            root.lastPathComponent + (missing.contains(root.path) ? " (not connected)"
                                      : unreadable.contains(root.path) ? " (no access)" : "")
        }
        return "In " + names.joined(separator: ", ")
    }
}

/// Makes an NSMenuItem that runs a closure.
private final class MenuAction: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() { handler() }
}

func ActionMenuItem(_ title: String, key: String = "", handler: @escaping () -> Void) -> NSMenuItem {
    let action = MenuAction(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
    item.target = action
    item.representedObject = action  // `target` is weak; this keeps the action alive
    return item
}

/// Exercise the real toggle and NSMenu without injecting input into other applications.
extension StatusMenuController {
    func probeMenuClicks(panel: SearchPanelController) async {
        guard let button = statusItem.button, let window = button.window else { return }
        func click(_ count: Int, type: NSEvent.EventType = .leftMouseDown) {
            let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: count, clickCount: count, pressure: 0)
            handleClick(button, event: event)
        }
        let wait = Duration.milliseconds(600)
        panel.hide()
        try? await Task.sleep(for: wait)
        let start = CACurrentMediaTime()
        click(1)
        log("portal probe immediate=\(panel.isVisible) ms=\((CACurrentMediaTime() - start) * 1000)")
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(40))
            if let view = NSApp.window(withWindowNumber: panel.windowNumber)?.contentView?.subviews.first,
               let live = view.layer?.presentation() {
                let frame = live.frame
                let top = view.superview?.isFlipped == true ? frame.minY : frame.maxY
                log("portal probe opening midX=\(frame.midX) top=\(top) width=\(frame.width) height=\(frame.height) opacity=\(live.opacity)")
            }
        }
        try? await Task.sleep(for: wait)
        if let frame = NSApp.window(withWindowNumber: panel.windowNumber)?.frame, let anchor = searchAnchor {
            log("portal probe single visible=\(panel.isVisible) anchor=\(anchor) panel=\(frame)")
        }
        if let field = panel.field, let host = field.window {
            var positions: [CGFloat] = []
            var heights: [CGFloat] = []
            for query in ["这", "", "violetstone", ""] {
                panel.query = query
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(16))
                    positions.append(host.convertToScreen(field.convert(field.bounds, to: nil)).midY)
                    heights.append(host.frame.height)
                }
            }
            log("portal probe fieldY=\(positions.min() ?? 0)...\(positions.max() ?? 0) height=\(heights.min() ?? 0)...\(heights.max() ?? 0)")
        }
        click(1)
        try? await Task.sleep(for: wait)
        log("portal probe second visible=\(panel.isVisible)")
        click(1)
        try? await Task.sleep(for: .milliseconds(60))
        click(2)
        try? await Task.sleep(for: wait)
        log("portal probe rapid pair visible=\(panel.isVisible) ordered=\(NSApp.window(withWindowNumber: panel.windowNumber)?.isVisible == true)")
        let close = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                log("portal probe menu items=\(self.menu.items.map(\.title))")
                self.menu.cancelTracking()
            }
        }
        RunLoop.main.add(close, forMode: .common)
        click(1, type: .rightMouseDown)
        try? await Task.sleep(for: wait)
        log("portal probe secondary searchVisible=\(panel.isVisible)")
    }
}
