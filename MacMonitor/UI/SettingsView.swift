import AppKit
import Observation
import ServiceManagement
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case general = "General", menuBar = "Menu Bar", monitoring = "Monitoring", about = "About"

    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier(rawValue) }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menuBar: "menubar.rectangle"
        case .monitoring: "waveform.path"
        case .about: "info.circle"
        }
    }
}

@MainActor @Observable
final class SettingsNavigation {
    var page = SettingsPage.general
}

struct SettingsView: View {
    let preferences: Preferences
    let navigation: SettingsNavigation
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var confirmingRestore = false

    private func t(_ key: String) -> String { preferences.language.text(key) }

    var body: some View {
        Group {
            switch navigation.page {
            case .general: general
            case .menuBar: menuBar
            case .monitoring: monitoring
            case .about: about
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
        .alert(t("Login Item"), isPresented: Binding(get: { loginError != nil }, set: { if !$0 { loginError = nil } })) {
            Button(t("OK"), role: .cancel) { loginError = nil }
        } message: {
            Text(loginError ?? "")
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle(t("Launch at Login"), isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: setLogin
                ))
                if loginStatus == .requiresApproval {
                    Button(t("Open Login Items Settings")) { SMAppService.openSystemSettingsLoginItems() }
                }
                Picker(t("Appearance"), selection: Binding(get: { preferences.appearance }, set: preferences.setAppearance)) {
                    ForEach(Appearance.allCases, id: \.self) { value in Text(t(value.rawValue)).tag(value) }
                }
                Picker(t("Language"), selection: Binding(get: { preferences.language }, set: preferences.setLanguage)) {
                    ForEach(Language.allCases, id: \.self) { value in Text(t(value.label)).tag(value) }
                }
            }
            Section {
                Button(t("Restore Defaults…")) { confirmingRestore = true }
            }
        }
        .confirmationDialog(t("Restore default settings?"), isPresented: $confirmingRestore, titleVisibility: .visible) {
            Button(t("Restore Defaults"), role: .destructive) {
                if loginStatus == .enabled || loginStatus == .requiresApproval { setLogin(false) }
                preferences.restore()
            }
            Button(t("Cancel"), role: .cancel) {}
        }
    }

    private var menuBar: some View {
        Form {
            Section(t("Modules")) {
                ForEach(preferences.order) { module in
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(get: { preferences.enabled.contains(module) },
                                             set: { preferences.setEnabled(module, $0) })) {
                            Label(t(module.label), systemImage: module.symbol)
                        }
                        Spacer()
                        moveButton(module, distance: -1)
                        moveButton(module, distance: 1)
                    }
                }
            }
            Section {
                Toggle(t("Compact Display"), isOn: Binding(get: { preferences.compact }, set: preferences.setCompact))
            }
        }
    }

    private func moveButton(_ module: Module, distance: Int) -> some View {
        let label = t(distance < 0 ? "Move earlier" : "Move later") + " · " + t(module.label)
        return Button {
            preferences.move(module, by: distance)
        } label: {
            Image(systemName: distance < 0 ? "chevron.up" : "chevron.down")
                .frame(minWidth: 17)
        }
        .accessibilityLabel(label)
        .help(label)
        .disabled(distance < 0 ? preferences.order.first == module : preferences.order.last == module)
    }

    private var monitoring: some View {
        Form {
            Section {
                ForEach(Module.allCases) { module in
                    if let defaultInterval = module.defaultInterval {
                        Picker(t(module.label), selection: Binding(
                            get: { preferences.intervals[module] ?? defaultInterval },
                            set: { preferences.setInterval($0, for: module) }
                        )) {
                            ForEach(module.intervals, id: \.self) { seconds in
                                Text(seconds.formatted(.number.locale(preferences.language.locale)) + " " + t("s"))
                                    .tag(seconds)
                            }
                        }
                    } else {
                        LabeledContent(t(module.label), value: t("On system change"))
                    }
                }
            } header: {
                Text(t("Refresh Interval"))
            } footer: {
                Text(t("Only enabled modules collect data."))
            }
        }
    }

    private var about: some View {
        Form {
            Section {
                Label("MacMonitor", systemImage: "gauge.with.dots.needle.50percent")
                    .font(.title2.weight(.semibold))
                LabeledContent(t("Version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                Text(t("A native macOS menu bar monitor."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = t("macOS could not update the login item.") + "\n" + error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSToolbarDelegate {
    private let preferences: Preferences
    private let navigation = SettingsNavigation()
    private let toolbar = NSToolbar(identifier: "MacMonitor.Settings")
    private static let contentWidth: CGFloat = 456
    private var measuredHeights: [SettingsPage: CGFloat] = [:]
    private var measuredLanguage: Language?

    init(preferences: Preferences) {
        self.preferences = preferences
        let content = NSHostingController(rootView: SettingsView(preferences: preferences, navigation: navigation))
        content.sizingOptions = []
        let size = NSSize(width: Self.contentWidth, height: 100)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.contentViewController = content
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.titlebarSeparatorStyle = .line

        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        select(.general)
        window.center()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ page: SettingsPage) {
        select(page)
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func updateAppearance() {
        window?.appearance = preferences.appearance.appKit
        if measuredLanguage != preferences.language {
            measuredLanguage = preferences.language
            measuredHeights = [:]
        }
        window?.title = preferences.language.text(navigation.page.rawValue)
        for item in toolbar.items {
            guard let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) else { continue }
            updateLabel(for: item, page: page)
        }
        if window != nil { resize() }
    }

    /// Ideal SwiftUI height for a page at the window width; measured once per page and language
    /// so localized text and accessibility sizes size the window instead of fixed numbers.
    private func contentHeight(for page: SettingsPage) -> CGFloat {
        if let cached = measuredHeights[page] { return cached }
        let navigation = SettingsNavigation()
        navigation.page = page
        let view = NSHostingView(rootView: SettingsView(preferences: preferences, navigation: navigation).frame(width: Self.contentWidth))
        let height = ceil(view.fittingSize.height)
        measuredHeights[page] = height
        return height
    }

    private func resize() {
        guard let window else { return }
        let size = NSSize(width: Self.contentWidth, height: contentHeight(for: navigation.page))
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = CGPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: false)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPage.allCases.map(\.identifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        guard let page = SettingsPage(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        item.target = self
        item.action = #selector(selectItem(_:))
        updateLabel(for: item, page: page)
        return item
    }

    @objc private func selectItem(_ item: NSToolbarItem) {
        guard let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) else { return }
        select(page)
    }

    private func select(_ page: SettingsPage) {
        navigation.page = page
        toolbar.selectedItemIdentifier = page.identifier
        guard let window else { return }
        window.title = preferences.language.text(page.rawValue)

        let size = NSSize(width: Self.contentWidth, height: contentHeight(for: page))
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = CGPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: false)
    }

    private func updateLabel(for item: NSToolbarItem, page: SettingsPage) {
        let title = preferences.language.text(page.rawValue)
        item.label = title
        item.paletteLabel = title
        item.toolTip = title
    }
}
