//
//  snapApp.swift
//  snap
//
//  Created by Gokulakrishnan Kalaikovan on 24/09/25.
//

import SwiftUI
import AppKit
#if canImport(Sparkle)
import Sparkle
#endif

@main
struct SnapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // No scenes needed - this is a menu bar app
        // All functionality is handled by AppKitMenuManager
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuManager: AppKitMenuManager?
    #if canImport(Sparkle)
    private var updaterManager: UpdaterManager?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        menuManager = AppKitMenuManager()
        #if canImport(Sparkle)
        updaterManager = UpdaterManager()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    #if canImport(Sparkle)
    @objc func checkForUpdates(_ sender: Any?) {
        updaterManager?.checkForUpdates()
    }
    #endif
}