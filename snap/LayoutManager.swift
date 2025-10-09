import SwiftUI
import Combine
import CoreGraphics
import ApplicationServices
import AppKit

@MainActor
final class LayoutManager: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    
    static let shared = LayoutManager()

    struct StoredLayout: Codable, Sendable {
        var capturedWindows: [CapturedWindow]
        var date: Date
        var shortcut: Shortcut?
    }

    struct CapturedWindow: Codable, Sendable {
        let ownerName: String
        let windowTitle: String
        let frame: CGRect
        let windowID: Int
        let bundleIdentifier: String
    }

    struct Shortcut: Codable, Sendable {
        let keyCode: UInt16
        let modifiers: UInt

        var displayString: String {
            ShortcutFormatter.displayString(for: keyCode, modifiers: modifiers)
        }
    }

    @Published private(set) var layouts: [String: StoredLayout] = [:]

    private let dynamicIconManager = DynamicIconManager.shared
    private let storage = LayoutStorage()

    private init() {
        loadLayouts()
    }

    // MARK: - Persistence

    private func loadLayouts() {
        do {
            layouts = try storage.loadLayouts()
        } catch {
            NSLog("Snap.LayoutManager: failed to load layouts (%@)", error.localizedDescription)
            layouts = [:]
        }
    }

    private func persistLayouts() {
        do {
            try storage.saveLayouts(layouts)
        } catch {
            NSLog("Snap.LayoutManager: failed to persist layouts (%@)", error.localizedDescription)
        }
    }

    // MARK: - Capture & Restore

    func saveLayout() async {
        await saveLayout(withName: nil)
    }

    func replaceLayout(name: String) async {
        await saveLayout(withName: name)
    }

    private func saveLayout(withName existingName: String?) async {
        dynamicIconManager.startWindowOperation()
        defer { dynamicIconManager.completeWindowOperation() }

        guard await ensureScreenRecordingPermission() else {
            return
        }

        let bundleLookup = NSWorkspace.shared.runningApplications.reduce(into: [Int: String]()) { lookup, app in
            lookup[Int(app.processIdentifier)] = app.bundleIdentifier ?? ""
        }

        let capturedWindows = await Task.detached(priority: .userInitiated) { () -> [CapturedWindow] in
            let options: CGWindowListOption = [.optionOnScreenOnly]
            guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
                return []
            }

            let excludedOwners: Set<String> = [
                "Window Server",
                "Dock",
                "Finder",
                "SystemUIServer",
                "loginwindow",
                "Control Centre",
                "Notification Centre",
                "System Settings",
                "Menu Bar",
                "Wallpaper",
                "snap"
            ]

            return windowList.compactMap { windowInfo -> CapturedWindow? in
                guard
                    let ownerName = windowInfo[kCGWindowOwnerName as String] as? String,
                    !excludedOwners.contains(ownerName),
                    let windowTitle = windowInfo[kCGWindowName as String] as? String,
                    let boundsDict = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                    let frame = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                    let windowNumber = windowInfo[kCGWindowNumber as String] as? NSNumber,
                    let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? NSNumber
                else {
                    return nil
                }

                let bundleIdentifier = bundleLookup[ownerPID.intValue] ?? ""
                return CapturedWindow(
                    ownerName: ownerName,
                    windowTitle: windowTitle,
                    frame: frame,
                    windowID: windowNumber.intValue,
                    bundleIdentifier: bundleIdentifier
                )
            }
        }.value

        guard !capturedWindows.isEmpty else {
            return
        }

        var updatedLayouts = layouts
        let layoutName = existingName ?? makeUniqueDefaultName(existing: updatedLayouts)
        let preservedShortcut = updatedLayouts[layoutName]?.shortcut
        updatedLayouts[layoutName] = StoredLayout(
            capturedWindows: capturedWindows,
            date: Date(),
            shortcut: preservedShortcut
        )

        layouts = updatedLayouts
        persistLayouts()
    }

    func loadLayout(name: String) async {
        guard ensureAccessibilityPermission() else { return }
        guard let storedLayout = layouts[name] else { return }

        let filteredWindows = storedLayout.capturedWindows.filter { window in
            !LegacyFilters.excludedOwners.contains(window.ownerName)
        }

        var windowsToPosition: [(windowElement: AXUIElement, app: NSRunningApplication, saved: CapturedWindow, resolvedTitle: String)] = []

        for saved in filteredWindows {
            let runningApps = NSWorkspace.shared.runningApplications
            var targetApp = runningApps.first(where: { $0.localizedName == saved.ownerName })

            if targetApp == nil, !saved.bundleIdentifier.isEmpty,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: saved.bundleIdentifier) {
                do {
                    try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                } catch {
                    NSLog("Snap.LayoutManager: unable to launch app for layout (%@)", error.localizedDescription)
                }
                targetApp = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == saved.ownerName })
            }

            guard let app = targetApp else { continue }

            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
            guard result == .success, let windows = value as? [AXUIElement] else { continue }

            var resolvedWindow: AXUIElement?
            var resolvedTitle = ""

            for window in windows {
                var titleValue: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue)
                let title = titleValue as? String ?? ""
                if title == saved.windowTitle || (saved.windowTitle.isEmpty && title.isEmpty) {
                    resolvedWindow = window
                    resolvedTitle = title
                    break
                }
            }

            if resolvedWindow == nil {
                var bestWindow: AXUIElement?
                var bestTitle = ""
                var bestScore = -1

                for window in windows {
                    var titleValue: CFTypeRef?
                    AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue)
                    let title = titleValue as? String ?? ""
                    let score = title.isEmpty ? 0 : title.count

                    if score > bestScore {
                        bestScore = score
                        bestWindow = window
                        bestTitle = title
                    }
                }

                if let bestWindow = bestWindow {
                    resolvedWindow = bestWindow
                    resolvedTitle = bestTitle
                } else if let firstWindow = windows.first {
                    resolvedWindow = firstWindow
                    var titleValue: CFTypeRef?
                    AXUIElementCopyAttributeValue(firstWindow, kAXTitleAttribute as CFString, &titleValue)
                    resolvedTitle = titleValue as? String ?? ""
                }
            }

            if let windowElement = resolvedWindow {
                windowsToPosition.append((windowElement, app, saved, resolvedTitle))
            }
        }

        for entry in windowsToPosition {
            var position = CGPoint(x: entry.saved.frame.origin.x, y: entry.saved.frame.origin.y)
            if let positionValue = AXValueCreate(.cgPoint, &position) {
                AXUIElementSetAttributeValue(entry.windowElement, kAXPositionAttribute as CFString, positionValue)
            }

            var size = CGSize(width: entry.saved.frame.width, height: entry.saved.frame.height)
            if let sizeValue = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(entry.windowElement, kAXSizeAttribute as CFString, sizeValue)
            }
        }

        for entry in windowsToPosition.reversed() {
            entry.app.activate(options: [.activateIgnoringOtherApps])
            AXUIElementSetAttributeValue(entry.windowElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(entry.windowElement, kAXMainAttribute as CFString, kCFBooleanTrue)
            NSLog("Snap.LayoutManager: applied window '%@' for app '%@'", entry.resolvedTitle, entry.saved.ownerName)
        }
    }

    // MARK: - Layout Management

    func deleteLayout(name: String) {
        var updatedLayouts = layouts
        guard updatedLayouts.removeValue(forKey: name) != nil else { return }
        layouts = updatedLayouts
        persistLayouts()
    }

    func renameLayout(from oldName: String, to newName: String) {
        guard oldName != newName else { return }
        var updatedLayouts = layouts
        guard let record = updatedLayouts.removeValue(forKey: oldName), updatedLayouts[newName] == nil else { return }
        updatedLayouts[newName] = record
        layouts = updatedLayouts
        persistLayouts()
    }

    func deleteAllLayouts() {
        layouts = [:]
        persistLayouts()
    }

    func setShortcut(for layoutName: String, shortcutString: String?) {
        var updatedLayouts = layouts
        guard var record = updatedLayouts[layoutName] else { return }

        if let shortcutString, let components = ShortcutFormatter.parse(displayString: shortcutString) {
            record.shortcut = Shortcut(keyCode: components.keyCode, modifiers: components.modifiers)
        } else {
            record.shortcut = nil
        }

        updatedLayouts[layoutName] = record
        layouts = updatedLayouts
        persistLayouts()
    }

    // MARK: - Permissions

    private func ensureScreenRecordingPermission() async -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }

        CGRequestScreenCaptureAccess()
        // Give the system a moment to show the prompt.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        return CGPreflightScreenCaptureAccess()
    }

    private func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
    // MARK: - Helpers

    private func makeUniqueDefaultName(existing: [String: StoredLayout]) -> String {
        var index = existing.count + 1
        var candidate = "Layout \(index)"
        while existing[candidate] != nil {
            index += 1
            candidate = "Layout \(index)"
        }
        return candidate
    }
}

// MARK: - Storage helpers

private struct LayoutStorage {
    private let storageKey = "layouts"

    func loadLayouts() throws -> [String: LayoutManager.StoredLayout] {
        let defaults = UserDefaults.standard

        if let data = defaults.data(forKey: storageKey) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([String: LayoutManager.StoredLayout].self, from: data)
        }

        if let legacy = defaults.dictionary(forKey: storageKey) as? [String: NSDictionary] {
            let converted = LegacyLayoutConverter.convert(legacy: legacy)
            try saveLayouts(converted)
            return converted
        }

        return [:]
    }

    func saveLayouts(_ layouts: [String: LayoutManager.StoredLayout]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(layouts)
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: storageKey)
        defaults.synchronize()
    }
}

private enum LegacyLayoutConverter {
    static func convert(legacy: [String: NSDictionary]) -> [String: LayoutManager.StoredLayout] {
        var layouts: [String: LayoutManager.StoredLayout] = [:]

        for (name, dictionary) in legacy {
            guard
                let rawData = dictionary["data"] as? String ?? (dictionary["data"] as? Data).flatMap({ $0.base64EncodedString() }),
                let layoutData = Data(base64Encoded: rawData)
            else {
                continue
            }

            guard
                let windowArray = try? JSONSerialization.jsonObject(with: layoutData) as? [[String: Any]]
            else {
                continue
            }

            let capturedWindows = windowArray.compactMap(convertWindow(_:))
            let date = dictionary["date"] as? Date ?? Date()
            let shortcut = decodeShortcut(from: dictionary["shortcut"])

            layouts[name] = LayoutManager.StoredLayout(
                capturedWindows: capturedWindows,
                date: date,
                shortcut: shortcut
            )
        }

        return layouts
    }

    private static func convertWindow(_ dictionary: [String: Any]) -> LayoutManager.CapturedWindow? {
        guard
            let ownerName = dictionary["owner"] as? String,
            let windowTitle = dictionary["name"] as? String,
            let boundsDict = dictionary["bounds"] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
            let windowID = dictionary["id"] as? Int
        else {
            return nil
        }

        let bundleIdentifier = dictionary["bundleId"] as? String ?? ""

        return LayoutManager.CapturedWindow(
            ownerName: ownerName,
            windowTitle: windowTitle,
            frame: frame,
            windowID: windowID,
            bundleIdentifier: bundleIdentifier
        )
    }

    private static func decodeShortcut(from object: Any?) -> LayoutManager.Shortcut? {
        if let shortcutString = object as? String,
           let components = ShortcutFormatter.parse(displayString: shortcutString) {
            return LayoutManager.Shortcut(keyCode: components.keyCode, modifiers: components.modifiers)
        }

        if let shortcutDict = object as? [String: Any],
           let keyCode = shortcutDict["keyCode"] as? Int,
           let modifiers = shortcutDict["modifiers"] as? Int {
            return LayoutManager.Shortcut(keyCode: UInt16(keyCode), modifiers: UInt(modifiers))
        }

        return nil
    }
}

private enum LegacyFilters {
    static let excludedOwners: Set<String> = [
        "Window Server",
        "Dock",
        "Finder",
        "SystemUIServer",
        "loginwindow",
        "Control Centre",
        "Notification Centre",
        "System Settings",
        "Menu Bar",
        "Wallpaper",
        "snap"
    ]
}

