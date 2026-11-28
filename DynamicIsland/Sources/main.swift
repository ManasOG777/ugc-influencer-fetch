import AppKit
import SwiftUI
import ServiceManagement

// MARK: - Window

final class IslandPanel: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lets buttons respond to the very first click even though the panel never activates the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum IslandMetrics {
    static let windowSize = CGSize(width: 760, height: 300)
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = IslandModel()
    private var panel: IslandPanel!
    private var statusItem: NSStatusItem!
    private var monitors: [Any] = []
    private var pollTimer: Timer?
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var screen: NSScreen?

    private var hoverToExpand: Bool {
        get { UserDefaults.standard.bool(forKey: "hoverToExpand") }
        set { UserDefaults.standard.set(newValue, forKey: "hoverToExpand") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["hoverToExpand": true])

        panel = IslandPanel(frame: NSRect(origin: .zero, size: IslandMetrics.windowSize))
        let host = FirstMouseHostingView(rootView: IslandRootView(model: model))
        host.frame = NSRect(origin: .zero, size: IslandMetrics.windowSize)
        panel.contentView = host

        positionPanel()
        panel.orderFrontRegardless()

        model.start()
        installMouseTracking()
        installStatusItem()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
    }

    // MARK: Placement

    private func targetScreen() -> NSScreen? {
        // Prefer the built-in display with the notch.
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) { return notched }
        return NSScreen.main ?? NSScreen.screens.first
    }

    @objc private func screensChanged() { positionPanel() }

    private func positionPanel() {
        guard let s = targetScreen() else { return }
        screen = s
        let f = s.frame

        var notch = CGSize(width: 190, height: 26)
        var hasNotch = false
        if s.safeAreaInsets.top > 0 {
            hasNotch = true
            notch.height = s.safeAreaInsets.top
            if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
                notch.width = f.width - l.width - r.width
            }
        } else {
            let menuBar = f.maxY - s.visibleFrame.maxY
            notch.height = max(24, min(menuBar, 30))
        }
        model.notchSize = notch
        model.hasNotch = hasNotch

        let w = IslandMetrics.windowSize
        panel.setFrame(NSRect(x: f.midX - w.width / 2, y: f.maxY - w.height, width: w.width, height: w.height),
                       display: true)
    }

    // MARK: Hover / click tracking

    private func installMouseTracking() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handleMouse(e) }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handleMouse(e); return e }) {
            monitors.append(l)
        }
        // Fallback so fast exits are never missed.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.handleMouse(nil) }
    }

    private func handleMouse(_ event: NSEvent?) {
        guard let s = screen else { return }
        let f = s.frame
        let p = NSEvent.mouseLocation
        let size = model.totalSize
        let rect = NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                          width: size.width, height: size.height).insetBy(dx: -4, dy: -4)
        let inside = rect.contains(p)

        panel.ignoresMouseEvents = !inside

        if let e = event {
            if (e.type == .leftMouseDown || e.type == .rightMouseDown) && !inside {
                model.collapse()
            }
            // A file drag reaching the island opens the shelf straight away.
            if e.type == .leftMouseDragged && inside && !model.isExpanded,
               NSPasteboard(name: .drag).types?.contains(.fileURL) == true {
                model.expand(.shelf)
            }
        }

        guard inside != model.isHovering else { return }
        model.setHover(inside)

        if inside {
            collapseWork?.cancel()
            if hoverToExpand && !model.isExpanded {
                let w = DispatchWorkItem { [weak self] in
                    guard let self = self, self.model.isHovering else { return }
                    self.model.expand()
                }
                expandWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
            }
        } else {
            expandWork?.cancel()
            if model.isExpanded {
                let w = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.model.isHovering else { return }
                    self.model.collapse()
                }
                collapseWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
            }
        }
    }

    // MARK: Menu bar item

    private func installStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Dynamic Island")
            img?.isTemplate = true
            button.image = img
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let hover = NSMenuItem(title: "Expand on Hover", action: #selector(toggleHover), keyEquivalent: "")
        hover.target = self
        hover.state = hoverToExpand ? .on : .off
        menu.addItem(hover)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Dynamic Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleHover() { hoverToExpand.toggle() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "Move Dynamic Island to /Applications and try again.\n\n\(error.localizedDescription)"
            alert.runModal()
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
