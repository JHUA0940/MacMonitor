import AppKit
import SwiftUI

@main @MainActor
final class MacMonitorApp: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let preferences = Preferences()
    private let statusPresentation = StatusPresentation()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var detailsModel: DetailsModel?
    private var settingsWindow: SettingsWindowController?
    private var snapshot = Snapshot()
    private var sleeping = false
    private var configured: Set<Module> = []
    private var intervals: [Module: Int] = [:]
    private var generation = 0
    private var detailsGeneration = 0
    private var commandLanguage: Language?
    private lazy var engine = MonitoringEngine { [weak self] snapshot, generation, detailsGeneration in
        DispatchQueue.main.async { [weak self] in
            self?.receive(snapshot, generation: generation, detailsGeneration: detailsGeneration)
        }
    }

    static func main() {
        let application = NSApplication.shared
        let delegate = MacMonitorApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "MacMonitorStatus"
        item.behavior = [.terminationOnRemoval]
        if #available(macOS 27.0, *) {
            // The system drives show/hide so the item joins menu-bar keyboard navigation and tracking.
            item.expandedInterfaceDelegate = self
        } else {
            item.button?.target = self
            item.button?.action = #selector(toggleDetails)
        }
        statusItem = item
        preferences.onChange = { [weak self] in self?.preferencesChanged() }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        preferencesChanged()
        // Optional development entry point for capturing and measuring the normal windows.
        if let destination = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["monitorShow"] as? String {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) { [weak self] in
                if destination == "details" { self?.toggleDetails() }
                if destination == "settings" { self?.openSettings(.general) }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings(.general)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        engine.configure([], intervals: [:], generation: generation + 1)
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    @objc private func willSleep() {
        sleeping = true
        updateSampling()
    }

    @objc private func didWake() {
        sleeping = false
        updateSampling()
    }

    private func preferencesChanged() {
        if preferences.enabled.isEmpty { popover?.close() }
        settingsWindow?.updateAppearance()
        popover?.appearance = preferences.appearance.appKit
        if commandLanguage != preferences.language {
            let menu = NSMenu()
            addCommands(to: menu)
            let mainMenu = NSMenu()
            let appItem = NSMenuItem()
            appItem.submenu = menu
            mainMenu.addItem(appItem)
            let windowItem = NSMenuItem()
            let windowMenu = NSMenu(title: preferences.language.text("Window"))
            windowMenu.addItem(withTitle: preferences.language.text("Close"),
                               action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            windowItem.submenu = windowMenu
            mainMenu.addItem(windowItem)
            NSApp.windowsMenu = windowMenu
            NSApp.mainMenu = mainMenu
            commandLanguage = preferences.language
        }
        if preferences.enabled.isEmpty, statusItem?.menu == nil {
            let menu = NSMenu()
            addCommands(to: menu)
            statusItem?.menu = menu
        } else if !preferences.enabled.isEmpty {
            statusItem?.menu = nil
            if #unavailable(macOS 27.0) {
                statusItem?.button?.target = self
                statusItem?.button?.action = #selector(toggleDetails)
            }
        } else if let menu = statusItem?.menu {
            menu.removeAllItems()
            addCommands(to: menu)
        }
        updateSampling()
        updateStatus()
    }

    private func updateSampling() {
        let desired = sleeping ? [] : preferences.enabled
        let desiredIntervals = preferences.intervals.filter { desired.contains($0.key) }
        guard desired != configured || intervals != desiredIntervals else { return }
        configured = desired
        intervals = desiredIntervals
        generation += 1
        if !desired.contains(.network) { snapshot.network = nil; snapshot.histories[.network] = nil }
        if !desired.contains(.cpu) { snapshot.cpu = nil; snapshot.histories[.cpu] = nil }
        if !desired.contains(.memory) { snapshot.memory = nil; snapshot.histories[.memory] = nil }
        if !desired.contains(.thermal) { snapshot.thermal = nil }
        detailsModel?.snapshot = snapshot
        updateStatus()
        engine.configure(desired, intervals: desiredIntervals, generation: generation)
    }

    private func receive(_ value: Snapshot, generation: Int, detailsGeneration: Int) {
        guard generation == self.generation else { return }
        snapshot = value
        updateStatus()
        if detailsGeneration == self.detailsGeneration, let detailsModel, detailsModel.snapshot != value {
            detailsModel.snapshot = value
        }
    }

    private func updateStatus() {
        guard let statusItem else { return }
        statusPresentation.update(statusItem, preferences: preferences, snapshot: snapshot)
    }

    // macOS 26 fallback: the button toggles the popover directly.
    @objc private func toggleDetails() { showDetails() }

    private func showDetails() {
        if let popover, popover.isShown { popover.close(); return }
        guard let button = statusItem?.button, !preferences.visibleModules.isEmpty else { return }

        let model = DetailsModel(snapshot)
        let view = DetailsView(preferences: preferences, model: model,
                               close: { [weak self] in self?.popover?.close() },
                               settings: { [weak self] in self?.openSettings($0) },
                               quit: { NSApp.terminate(nil) })
        let popover = NSPopover()
        popover.appearance = preferences.appearance.appKit
        let width: CGFloat = 330
        let height = min(detailsHeight(view, width: width), maxDetailsHeight(on: button.window?.screen))
        let hosting = NSHostingController(rootView: view.frame(width: width, height: height))
        hosting.sizingOptions = []
        popover.contentViewController = hosting
        popover.contentSize = NSSize(width: width, height: height)
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        detailsModel = model
        self.popover = popover
        detailsGeneration += 1
        engine.setDetails(true, generation: detailsGeneration)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if !popover.isShown { detachDetails() }
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === popover { detachDetails() }
    }

    private func detachDetails() {
        guard popover != nil else { return }
        popover = nil
        detailsModel = nil
        snapshot.histories.removeAll()
        detailsGeneration += 1
        engine.setDetails(false, generation: detailsGeneration)
        if #available(macOS 27.0, *) { statusItem?.expandedInterfaceSession?.cancel() }
    }

    /// Measures the SwiftUI ideal height at the fixed panel width instead of a per-module table.
    private func detailsHeight(_ view: DetailsView, width: CGFloat) -> CGFloat {
        let measured = NSHostingView(rootView: view.frame(width: width)).fittingSize.height
        return measured.isFinite ? ceil(measured) : 360
    }

    private func maxDetailsHeight(on screen: NSScreen?) -> CGFloat {
        max(130, min(600, (screen?.visibleFrame.height ?? 800) - 32))
    }

    private func addCommands(to menu: NSMenu) {
        let t = preferences.language.text
        for (label, action, key) in [
            ("About MacMonitor", #selector(showAbout), ""),
            ("Settings…", #selector(showSettings), ",")
        ] {
            let item = menu.addItem(withTitle: t(label), action: action, keyEquivalent: key)
            item.target = self
        }
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: t("Quit MacMonitor"), action: #selector(NSApplication.terminate(_:)),
                               keyEquivalent: "q")
        quit.target = NSApp
    }

    @objc private func showSettings() { openSettings(.general) }
    @objc private func showAbout() { openSettings(.about) }

    private func openSettings(_ page: SettingsPage) {
        popover?.close()
        if let settingsWindow {
            settingsWindow.show(page)
            return
        }
        let controller = SettingsWindowController(preferences: preferences)
        controller.window?.delegate = self
        settingsWindow = controller
        controller.show(page)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow?.window {
            settingsWindow = nil
        }
    }
}

@available(macOS 27.0, *)
extension MacMonitorApp: @preconcurrency NSStatusItemExpandedInterfaceDelegate {
    // AppKit delivers these on the main thread; the protocol predates actor annotation.
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        // A popover shown relative to the button is adopted by the system, which then begins a session.
        if popover?.isShown == true { return }
        showDetails()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        popover?.close()
    }
}
