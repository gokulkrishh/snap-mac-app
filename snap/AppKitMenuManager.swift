import AppKit
import SwiftUI
import Combine
import ServiceManagement
import Carbon
import CoreGraphics

class CustomMenu: NSMenu {
    override func performActionForItem(at index: Int) {
        // Don't auto-close the menu
        if let item = item(at: index), let action = item.action {
            if let target = item.target {
                _ = target.perform(action, with: item)
            }
        }
    }
}

class AppKitMenuManager: NSObject, ObservableObject, NSMenuDelegate {
    @Published var layouts: [String: LayoutManager.StoredLayout] = [:]
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private let layoutManager = LayoutManager.shared
    
    // Global hotkey monitoring - using NSEvent with proper priority
    private var registeredShortcuts: [String: (layoutName: String, eventMonitor: Any)] = [:]
    
    override init() {
        super.init()
        setupMenuBar()
        observeLayoutManager()
        // Load layouts from the shared LayoutManager
        self.layouts = layoutManager.layouts
        updateGlobalShortcuts()
    }
    
    private func observeLayoutManager() {
        // Observe LayoutManager's layouts property changes
        layoutManager.$layouts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newLayouts in
                DispatchQueue.main.async {
                    self?.layouts = newLayouts
                    self?.refreshMenu()
                    self?.updateGlobalShortcuts()
                }
            }
            .store(in: &cancellables)
    }
    
    private var cancellables = Set<AnyCancellable>()
    
    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "Snap")
            button.action = #selector(menuBarButtonClicked)
            button.target = self
        }
        
        createMenu()
    }
    
    @objc private func menuBarButtonClicked() {
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
    }
    
    private func createMenu() {
        menu = CustomMenu()
        menu?.autoenablesItems = false
        menu?.delegate = self
        
        // Show saved layouts directly in main menu
        let allLayouts = layouts.sorted { $0.value.date > $1.value.date }
        
        if !allLayouts.isEmpty {
            // Add "Saved layouts" header
            let savedLayoutsHeader = NSMenuItem(title: "Saved layouts", action: nil, keyEquivalent: "")
            savedLayoutsHeader.isEnabled = false
            menu?.addItem(savedLayoutsHeader)
            
            for (name, _) in allLayouts {
                addLayoutMenuItem(name: name, to: menu!)
            }
            menu?.addItem(NSMenuItem.separator())
        }
        
        // Save Layout
        let saveItem = NSMenuItem(title: "Save layout", action: #selector(saveLayout), keyEquivalent: "")
        saveItem.target = self
        saveItem.keyEquivalentModifierMask = []
        menu?.addItem(saveItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        if let versionTitle = makeVersionMenuTitle() {
            let versionItem = NSMenuItem()
            versionItem.isEnabled = false
            versionItem.attributedTitle = versionTitle
            menu?.addItem(versionItem)
        }

        // Settings submenu
        let settingsItem = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu()
        
        // Launch at Login
        let launchAtLogin = UserDefaults.standard.bool(forKey: "launchAtLogin")
        let launchItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = launchAtLogin ? .on : .off
        settingsMenu.addItem(launchItem)
        
        settingsMenu.addItem(NSMenuItem.separator())
        
        // Delete All Layouts
        let deleteAllItem = NSMenuItem(title: "Delete all layouts", action: #selector(deleteAllLayouts), keyEquivalent: "")
        deleteAllItem.target = self
        deleteAllItem.attributedTitle = NSAttributedString(
            string: "Delete all layouts",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        settingsMenu.addItem(deleteAllItem)
        
        settingsItem.submenu = settingsMenu
        menu?.addItem(settingsItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Quit
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu?.addItem(quitItem)
    }
    
    private func addLayoutMenuItem(name: String, to menu: NSMenu) {
        let shortcut = getShortcutString(for: name)
        let menuItem = createStyledMenuItem(title: name, shortcut: shortcut)
        
        // Create submenu for layout actions
        let submenu = NSMenu()
        
        let loadItem = NSMenuItem(title: "Load layout", action: #selector(loadLayout(_:)), keyEquivalent: "")
        loadItem.target = self
        loadItem.representedObject = name
        submenu.addItem(loadItem)
        
        let replaceItem = NSMenuItem(title: "Replace layout", action: #selector(replaceLayout(_:)), keyEquivalent: "")
        replaceItem.target = self
        replaceItem.representedObject = name
        submenu.addItem(replaceItem)
        
        submenu.addItem(NSMenuItem.separator())
        
        // Record/Update shortcut item - show different text based on whether shortcut exists
        let hasShortcut = !getShortcutString(for: name).isEmpty
        let shortcutItemTitle = hasShortcut ? "Update shortcut" : "Record shortcut"
        let recordShortcutItem = NSMenuItem(title: shortcutItemTitle, action: #selector(recordShortcut(_:)), keyEquivalent: "")
        recordShortcutItem.target = self
        recordShortcutItem.representedObject = name
        submenu.addItem(recordShortcutItem)
        
        submenu.addItem(NSMenuItem.separator())
        
        let renameItem = NSMenuItem(title: "Rename layout", action: #selector(renameLayout(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = name
        submenu.addItem(renameItem)
        
        let deleteItem = NSMenuItem(title: "Delete layout", action: #selector(deleteLayout(_:)), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.representedObject = name
        deleteItem.attributedTitle = NSAttributedString(
            string: "Delete layout",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        submenu.addItem(deleteItem)
        
        menuItem.submenu = submenu
        menu.addItem(menuItem)
    }
    
    private func createStyledMenuItem(title: String, shortcut: String) -> NSMenuItem {
        let menuItem = NSMenuItem()
        
        if shortcut.isEmpty {
            menuItem.title = title
        } else {
            // Create NSAttributedString with proper styling
            let attributedTitle = NSMutableAttributedString()
            
            // Add the main title
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.labelColor
            ]
            attributedTitle.append(NSAttributedString(string: title, attributes: titleAttributes))
            
            // Add tab character for alignment
            attributedTitle.append(NSAttributedString(string: "\t"))
            
            // Add the shortcut with smaller, muted styling
            let shortcutAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            attributedTitle.append(NSAttributedString(string: shortcut, attributes: shortcutAttributes))
            
            menuItem.attributedTitle = attributedTitle
        }
        
        return menuItem
    }
    
    private func getShortcutString(for layoutName: String) -> String {
        layouts[layoutName]?.shortcut?.displayString ?? ""
    }
    
    // MARK: - Actions
    
    @objc private func saveLayout() {
        Task { 
            await layoutManager.saveLayout()
            // Refresh menu to show the new layout
            DispatchQueue.main.async {
                self.refreshMenu()
            }
        }
    }
    
    @objc private func loadLayout(_ sender: NSMenuItem) {
        guard let layoutName = sender.representedObject as? String else { return }
        Task { await layoutManager.loadLayout(name: layoutName) }
        // Manually close menu for load actions
        closeMenu()
    }
    
    @objc private func replaceLayout(_ sender: NSMenuItem) {
        guard let layoutName = sender.representedObject as? String else { return }
        Task { 
            await layoutManager.replaceLayout(name: layoutName)
        }
    }
    
    @objc private func renameLayout(_ sender: NSMenuItem) {
        guard let oldName = sender.representedObject as? String else { return }
        
        // Show input dialog for new name
        let alert = NSAlert()
        alert.messageText = "Rename Layout"
        alert.informativeText = "Enter new name for '\(oldName)':"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        
        let inputField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        inputField.stringValue = oldName
        inputField.placeholderString = "Layout name"
        alert.accessoryView = inputField
        
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let newName = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !newName.isEmpty && newName != oldName {
                layoutManager.renameLayout(from: oldName, to: newName)
            }
        }
    }
    
    @objc private func recordShortcut(_ sender: NSMenuItem) {
        guard let layoutName = sender.representedObject as? String else { return }
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            // Create a simple window for key capture
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 350, height: 150),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Record Shortcut for '\(layoutName)'"
            window.center()
            window.level = .floating
            window.isReleasedWhenClosed = false
            
            // Create main view with Auto Layout
            let mainView = NSView()
            mainView.translatesAutoresizingMaskIntoConstraints = false
            window.contentView = mainView
            
            // Instruction label
            let instructionLabel = NSTextField(labelWithString: "Press the key combination:")
            instructionLabel.translatesAutoresizingMaskIntoConstraints = false
            instructionLabel.font = NSFont.systemFont(ofSize: 14)
            instructionLabel.alignment = .center
            mainView.addSubview(instructionLabel)
            
            // Shortcut display field
            let shortcutField = NSTextField()
            shortcutField.translatesAutoresizingMaskIntoConstraints = false
            shortcutField.stringValue = self.getShortcutString(for: layoutName)
            shortcutField.placeholderString = "Press keys..."
            shortcutField.isEditable = false
            shortcutField.font = NSFont.monospacedSystemFont(ofSize: 16, weight: .medium)
            shortcutField.alignment = .center
            shortcutField.backgroundColor = NSColor.controlBackgroundColor
            shortcutField.isBordered = true
            mainView.addSubview(shortcutField)
            
            // Buttons with proper target/action setup
            let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearShortcutAction))
            clearButton.translatesAutoresizingMaskIntoConstraints = false
            clearButton.bezelStyle = .rounded
            
            let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelShortcutAction))
            cancelButton.translatesAutoresizingMaskIntoConstraints = false
            cancelButton.bezelStyle = .rounded
            
            let doneButton = NSButton(title: "Done", target: self, action: #selector(doneShortcutAction))
            doneButton.translatesAutoresizingMaskIntoConstraints = false
            doneButton.bezelStyle = .rounded
            doneButton.keyEquivalent = "\r"
            
            
            // Store references
            self.currentShortcutWindow = window
            self.currentShortcutLayoutName = layoutName
            self.currentShortcutField = shortcutField
            
            // Add buttons
            mainView.addSubview(clearButton)
            mainView.addSubview(cancelButton)
            mainView.addSubview(doneButton)
            
            // Set up Auto Layout constraints
            NSLayoutConstraint.activate([
                // Main view constraints
                mainView.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
                mainView.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
                mainView.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
                mainView.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
                
                // Instruction label constraints
                instructionLabel.topAnchor.constraint(equalTo: mainView.topAnchor, constant: 20),
                instructionLabel.leadingAnchor.constraint(equalTo: mainView.leadingAnchor, constant: 20),
                instructionLabel.trailingAnchor.constraint(equalTo: mainView.trailingAnchor, constant: -20),
                instructionLabel.heightAnchor.constraint(equalToConstant: 20),
                
                // Shortcut field constraints
                shortcutField.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 20),
                shortcutField.leadingAnchor.constraint(equalTo: mainView.leadingAnchor, constant: 20),
                shortcutField.trailingAnchor.constraint(equalTo: mainView.trailingAnchor, constant: -20),
                shortcutField.heightAnchor.constraint(equalToConstant: 30),
                
                // Button constraints
                clearButton.topAnchor.constraint(equalTo: shortcutField.bottomAnchor, constant: 20),
                clearButton.leadingAnchor.constraint(equalTo: mainView.leadingAnchor, constant: 20),
                clearButton.widthAnchor.constraint(equalToConstant: 80),
                clearButton.heightAnchor.constraint(equalToConstant: 30),
                
                cancelButton.topAnchor.constraint(equalTo: shortcutField.bottomAnchor, constant: 20),
                cancelButton.centerXAnchor.constraint(equalTo: mainView.centerXAnchor),
                cancelButton.widthAnchor.constraint(equalToConstant: 80),
                cancelButton.heightAnchor.constraint(equalToConstant: 30),
                
                doneButton.topAnchor.constraint(equalTo: shortcutField.bottomAnchor, constant: 20),
                doneButton.trailingAnchor.constraint(equalTo: mainView.trailingAnchor, constant: -20),
                doneButton.widthAnchor.constraint(equalToConstant: 80),
                doneButton.heightAnchor.constraint(equalToConstant: 30),
                
                // Bottom constraint to prevent window from being too small
                mainView.bottomAnchor.constraint(greaterThanOrEqualTo: clearButton.bottomAnchor, constant: 20)
            ])
            
            // Create invisible key capture view that doesn't interfere with buttons
            let keyCaptureView = KeyCaptureView()
            keyCaptureView.translatesAutoresizingMaskIntoConstraints = false
            keyCaptureView.onKeyCaptured = { [weak shortcutField] shortcut in
                DispatchQueue.main.async {
                    shortcutField?.stringValue = shortcut
                }
            }
            mainView.addSubview(keyCaptureView)
            
            // Key capture view constraints - cover the top area only
            NSLayoutConstraint.activate([
                keyCaptureView.topAnchor.constraint(equalTo: mainView.topAnchor),
                keyCaptureView.leadingAnchor.constraint(equalTo: mainView.leadingAnchor),
                keyCaptureView.trailingAnchor.constraint(equalTo: mainView.trailingAnchor),
                keyCaptureView.bottomAnchor.constraint(equalTo: shortcutField.bottomAnchor, constant: 10)
            ])
            
            // Show window and start capturing
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                keyCaptureView.startCapturing()
            }
        }
    }
    
    @objc private func clearShortcutAction(_ sender: Any) {
        guard let layoutName = currentShortcutLayoutName else { return }
        layoutManager.setShortcut(for: layoutName, shortcutString: nil)
        currentShortcutWindow?.close()
        clearShortcutSession()
    }
    
    @objc private func cancelShortcutAction(_ sender: Any) {
        currentShortcutWindow?.close()
        clearShortcutSession()
    }
    
    @objc private func doneShortcutAction(_ sender: Any) {
        guard let layoutName = currentShortcutLayoutName,
              let shortcutField = currentShortcutField else { return }
        
        let shortcut = shortcutField.stringValue.isEmpty ? nil : shortcutField.stringValue
        layoutManager.setShortcut(for: layoutName, shortcutString: shortcut)
        currentShortcutWindow?.close()
        clearShortcutSession()
    }
    
    private func clearShortcutSession() {
        currentShortcutWindow = nil
        currentShortcutLayoutName = nil
        currentShortcutField = nil
    }
    
    // Store current shortcut recording session
    private weak var currentShortcutWindow: NSWindow?
    private var currentShortcutLayoutName: String?
    private weak var currentShortcutField: NSTextField?
    
    @objc private func deleteLayout(_ sender: NSMenuItem) {
        guard let layoutName = sender.representedObject as? String else { return }
        layoutManager.deleteLayout(name: layoutName)
    }
    
    
    @objc private func toggleLaunchAtLogin() {
        let currentValue = UserDefaults.standard.bool(forKey: "launchAtLogin")
        let newValue = !currentValue
        UserDefaults.standard.set(newValue, forKey: "launchAtLogin")
        
        // Update login item
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            // Revert the UserDefaults change since we failed
            UserDefaults.standard.set(currentValue, forKey: "launchAtLogin")
            showLaunchAtLoginError()
            return
        }
        
        let service = SMAppService.loginItem(identifier: bundleIdentifier)
        do {
            if newValue {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            // Revert the UserDefaults change since we failed
            UserDefaults.standard.set(currentValue, forKey: "launchAtLogin")
            showLaunchAtLoginError()
        }
        
        refreshMenu()
    }
    
    private func showLaunchAtLoginError() {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Launch at Login"
            alert.informativeText = "Unable to manage launch at login setting. This may be due to app sandboxing restrictions. You can manually add this app to your Login Items in System Preferences > Users & Groups > Login Items."
            alert.addButton(withTitle: "Open System Preferences")
            alert.addButton(withTitle: "OK")
            
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                // Open System Preferences to Login Items
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.users?LoginItems")!)
            }
        }
    }
    
    @objc private func deleteAllLayouts() {
        layoutManager.deleteAllLayouts()
        refreshMenu()
    }
    
    
    @objc private func quitApp() {
        closeMenu()
        NSApplication.shared.terminate(nil)
    }
    
    private func makeVersionMenuTitle() -> NSAttributedString? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else {
            return nil
        }
        
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           !build.isEmpty {
            return formattedVersionText("Version \(version) (\(build))")
        }
        
        return formattedVersionText("Version \(version)")
    }

    private func formattedVersionText(_ text: String) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }
    
    private func refreshMenu() {
        createMenu()
        
        // Force menu update by reassigning it
        if let statusItem = statusItem {
            statusItem.menu = menu
        }
    }
    
    private func closeMenu() {
        statusItem?.menu = nil
    }
    
    // MARK: - NSMenuDelegate
    
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        // Prevent menu from auto-closing
    }
    
    func menuWillOpen(_ menu: NSMenu) {
        // Menu is about to open
    }
    
    func menuDidClose(_ menu: NSMenu) {
        // Menu has closed
    }
    
    func menu(_ menu: NSMenu, update item: NSMenuItem, at index: Int, shouldCancel: Bool) -> Bool {
        return false
    }
    
    // MARK: - Global Shortcut Management
    
    private func updateGlobalShortcuts() {
        // Check accessibility permissions first
        guard checkAccessibilityPermissions() else {
            return
        }
        
        // Unregister all existing shortcuts
        unregisterAllShortcuts()
        
        // Register shortcuts for layouts that have them
        for (layoutName, layout) in layouts {
            if let shortcut = layout.shortcut {
                registerGlobalShortcut(shortcut.displayString, for: layoutName)
            }
        }
        
    }
    
    private func checkAccessibilityPermissions() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): false]
        let trusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
        return trusted
    }
    
    func requestAccessibilityPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
        
        // Show helpful dialog
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let alert = NSAlert()
            alert.messageText = "Accessibility Permission Required"
            alert.informativeText = "Snap needs accessibility permissions to register global shortcuts. Please grant permission in System Preferences > Security & Privacy > Privacy > Accessibility, then restart the app."
            alert.addButton(withTitle: "Open System Preferences")
            alert.addButton(withTitle: "OK")
            
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
    }
    
    private func unregisterAllShortcuts() {
        for (_, (_, eventMonitor)) in registeredShortcuts {
            NSEvent.removeMonitor(eventMonitor)
        }
        registeredShortcuts.removeAll()
        print("🔄 Cleared all registered shortcuts")
    }
    
    private func registerGlobalShortcut(_ shortcutString: String, for layoutName: String) {
        guard let components = ShortcutFormatter.parse(displayString: shortcutString) else {
            print("❌ Failed to parse shortcut '\(shortcutString)'")
            return
        }
        
        let keyCode = components.keyCode
        let modifiers = components.modifiers
        
        guard modifiers != 0 else {
            print("⚠️ Ignoring shortcut '\(shortcutString)' without modifiers")
            return
        }
        
        // Check for duplicate shortcuts
        if registeredShortcuts[shortcutString] != nil {
            print("⚠️ Shortcut '\(shortcutString)' already registered")
            return
        }
        
        // Use NSEvent with aggressive monitoring
        let eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Check if the key matches
            let keyMatches = event.keyCode == keyCode
            
            // Check if the relevant modifiers match (ignore caps lock, num lock, etc.)
            let relevantModifiers: UInt = NSEvent.ModifierFlags.command.rawValue | 
                                        NSEvent.ModifierFlags.option.rawValue | 
                                        NSEvent.ModifierFlags.control.rawValue | 
                                        NSEvent.ModifierFlags.shift.rawValue
            
            let actualRelevantModifiers = event.modifierFlags.rawValue & relevantModifiers
            let expectedRelevantModifiers = modifiers & relevantModifiers
            
            let modifiersMatch = actualRelevantModifiers == expectedRelevantModifiers
            
            if keyMatches && modifiersMatch {
                print("🎯 Intercepted shortcut '\(shortcutString)' - loading layout '\(layoutName)'")
                
                // Execute immediately on main thread
                DispatchQueue.main.async {
                    Task { await self?.layoutManager.loadLayout(name: layoutName) }
                }
            }
        }
        
        if let monitor = eventMonitor {
            registeredShortcuts[shortcutString] = (layoutName: layoutName, eventMonitor: monitor)
            print("✅ Successfully registered shortcut '\(shortcutString)' for layout '\(layoutName)'")
            print("📋 KeyCode: \(keyCode), Modifiers: \(modifiers)")
            print("🎯 Monitoring global events - will intercept when pressed")
        } else {
            print("❌ Failed to register shortcut '\(shortcutString)'")
        }
    }
    
}

// MARK: - Key Capture View
class KeyCaptureView: NSView {
    var onKeyCaptured: ((String) -> Void)?
    private var isCapturing = false
    
    override func awakeFromNib() {
        super.awakeFromNib()
        setupKeyCapture()
    }
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupKeyCapture()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupKeyCapture()
    }
    
    private func setupKeyCapture() {
        // The view will be made first responder when startCapturing() is called
    }
    
    override var acceptsFirstResponder: Bool {
        return true
    }
    
    override func keyDown(with event: NSEvent) {
        guard isCapturing else { return }

        let relevantFlags: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let modifiers = event.modifierFlags.intersection(relevantFlags).rawValue
        let shortcut = ShortcutFormatter.displayString(for: event.keyCode, modifiers: modifiers)
        onKeyCaptured?(shortcut)
    }
    
    func startCapturing() {
        isCapturing = true
        DispatchQueue.main.async {
            self.window?.makeFirstResponder(self)
        }
    }
    
    func stopCapturing() {
        isCapturing = false
    }
}
