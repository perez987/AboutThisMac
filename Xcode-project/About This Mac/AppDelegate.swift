//
//  AppDelegate.swift
//  About This Mac
//

import Cocoa
import Foundation
import SwiftUI
@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    // MARK: - App Entry Point (storyboard-free) -----------------------------------------
    
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
    
    // END: - App Entry Point (storyboard-free) -----------------------------------------
    
    // MARK: - Properties -----------------------------------------
    
    private var mainWindow: NSWindow?
    private var languageSelectorWindowController: LanguageSelectorWindowController?
    private var updaterController: UpdaterController?
    
    // END: - Properties -----------------------------------------
    
    // MARK: - Application Lifecycle -----------------------------------------
    
    override init() {
        super.init()
        print("Application starting")
        _ = AppState.shared
        CreateDataFiles.getInitDataFilesAsync {}
    }
    
    
    func applicationWillFinishLaunching(_: Notification) {
        updaterController = UpdaterController()
        NSApp.mainMenu = createMainMenu()
    }
    
    func applicationDidFinishLaunching(_: Notification) {
        createAndShowMainWindow()
        insertLanguageMenu()
    }
    
    func applicationWillTerminate(_: Notification) {
        print("Application terminating")
        // Remove the temporary system_profiler/diskutil dumps (see CreateDataFiles).
        try? FileManager.default.removeItem(atPath: InitGlobVar.athDirectory)
        
        // Never leave fans in manual mode after quitting: hand them back to macOS.
        // The short sleep gives the asynchronous XPC messages time to reach the helper.
        let fanCount = ThermalManager.shared.getFanMetrics().count
        if fanCount > 0 {
            ThermalManager.shared.resetAllFansToAuto(fanCount: fanCount)
            Thread.sleep(forTimeInterval: 0.15)
        }
    }
    
    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
        return true
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        return true
    }
    
    // END: - Application Lifecycle -----------------------------------------
    
    // MARK: - Main Window -----------------------------------------
    
    private func createAndShowMainWindow() {
        let defaultSize = NSSize(width: 740, height: 540)
        let contentRect = NSRect(origin: .zero, size: defaultSize)
        
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = NSLocalizedString("About This Mac", comment: "'About This Mac' window title")
        window.isReleasedWhenClosed = false
        
        // MARK: transparent window -----------------------------------------
        
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        
        // END: transparent window -----------------------------------------
        
        if let savedFrame = AppState.shared.savedWindowFrame(for: defaultSize) {
            window.setFrame(savedFrame, display: false)
        } else {
            window.center()
        }
        
        let hosting = NSHostingController(rootView: ContentView().environmentObject(AppState.shared))
        window.contentViewController = hosting
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                if let f = window?.frame { AppState.shared.saveWindowFrame(f) }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                if let f = window?.frame { AppState.shared.saveWindowFrame(f) }
            }
        }
        
        mainWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    // END: - Main Window -----------------------------------------
    
    // MARK: - Menu Actions (tab navigation) -----------------------------------------
    
    @IBAction func showOverview(_: Any) {
        AppState.shared.selectedSection = .overview
        bringMainWindowToFront()
    }
    
    @IBAction func showDisplays(_: Any) {
        AppState.shared.selectedSection = .displays
        bringMainWindowToFront()
    }
    
    @IBAction func showStorage(_: Any) {
        AppState.shared.selectedSection = .storage
        bringMainWindowToFront()
    }
    
    @IBAction func showAudio(_: Any) {
        AppState.shared.selectedSection = .audio
        bringMainWindowToFront()
    }
    
    @IBAction func showHelp(_: Any) {
        AppState.shared.selectedSection = .support
        bringMainWindowToFront()
    }
    
    
    @objc @IBAction func showNetwork(_: Any) {
        AppState.shared.selectedSection = .network
        bringMainWindowToFront()
    }
    
    @objc @IBAction func showBluetooth(_ sender: Any) {
            AppState.shared.selectedSection = .bluetooth
            bringMainWindowToFront()
        }
    
    @objc @IBAction func showThermal(_ sender: Any) {
        AppState.shared.selectedSection = .thermal
        bringMainWindowToFront()
    }
    
    private func bringMainWindowToFront() {
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    // END: - Menu Actions (tab navigation) -----------------------------------------
    
    // MARK: - Language Selector -----------------------------------------
    
    @IBAction func showLanguageSelector(_: Any) {
        if languageSelectorWindowController == nil {
            languageSelectorWindowController = LanguageSelectorWindowController()
        }
        languageSelectorWindowController?.parentWindow = mainWindow
        print("Opening language selector")
        languageSelectorWindowController?.showWindow(nil)
        languageSelectorWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    // END: - Language Selector -----------------------------------------
    
    // MARK: - Sparkle Updates -----------------------------------------
    
    @IBAction func checkForUpdates(_: Any) {
        updaterController?.checkForUpdates()
    }
    
    @objc @IBAction func exportSystemReport(_: Any) {
        SystemReportExporter.presentSavePanel(parentWindow: mainWindow)
    }
    
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates(_:)) {
            return updaterController?.canCheckForUpdates ?? false
        }
        if menuItem.action == #selector(showAudio(_:)) {
            return AppState.shared.shouldShowAudioTab
        }
        if menuItem.action == #selector(showNetwork(_:)) {
            return true
        }
        return true
    }
    
    // END: - Sparkle Updates -----------------------------------------
    
    // MARK: - Main Menu -----------------------------------------
    
    @MainActor private func createMainMenu() -> NSMenu {
        let mainMenu = NSMenu(title: "")
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: NSLocalizedString("menu.app.title", comment: "App menu title"))
        
        appMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.app.about", comment: "About app"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        
        let checkForUpdatesItem = NSMenuItem(
            title: NSLocalizedString("Check for Updates...", comment: "Menu item to check for app updates"),
            action: #selector(checkForUpdates(_:)),
            keyEquivalent: "u"
        )
        checkForUpdatesItem.keyEquivalentModifierMask = .command
        checkForUpdatesItem.target = self
        checkForUpdatesItem.image = NSImage(
            systemSymbolName: "arrow.triangle.2.circlepath",
            accessibilityDescription: nil
        )
        appMenu.addItem(checkForUpdatesItem)

        let exportReportItem = NSMenuItem(
            title: NSLocalizedString("menu.app.export_report", value: "Export System Report…", comment: ""),
            action: #selector(exportSystemReport(_:)),
            keyEquivalent: "E"
        )
        exportReportItem.keyEquivalentModifierMask = [.command, .shift]
        exportReportItem.target = self
        exportReportItem.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        appMenu.addItem(exportReportItem)
        appMenu.addItem(.separator())
        
        let servicesItem = NSMenuItem(
            title: NSLocalizedString("menu.app.services", comment: "Services"),
            action: nil,
            keyEquivalent: ""
        )
        let servicesMenu = NSMenu(title: NSLocalizedString("menu.app.services", comment: "Services"))
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        
        appMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.app.hide", comment: "Hide app"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        ))
        
        let hideOthersItem = NSMenuItem(
            title: NSLocalizedString("menu.app.hide_others", comment: "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.option, .command]
        appMenu.addItem(hideOthersItem)
        
        appMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.app.show_all", comment: "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        
        appMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.app.quit", comment: "Quit app"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        
        let windowMenuItem = NSMenuItem()
        windowMenuItem.title = NSLocalizedString("menu.window.title", comment: "Window menu title")
        let windowMenu = NSMenu(title: NSLocalizedString("menu.window.title", comment: "Window menu title"))
        
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.window.minimize", comment: "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.window.close", comment: "Close"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.window.zoom", comment: "Zoom"),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        ))
        
        let overviewItem = NSMenuItem(
            title: NSLocalizedString("menu.window.overview", comment: "Overview"),
            action: #selector(showOverview(_:)),
            keyEquivalent: "1"
        )
        overviewItem.target = self
        windowMenu.addItem(overviewItem)
        
        let displaysItem = NSMenuItem(
            title: NSLocalizedString("menu.window.displays", comment: "Displays"),
            action: #selector(showDisplays(_:)),
            keyEquivalent: "2"
        )
        displaysItem.target = self
        windowMenu.addItem(displaysItem)
        
        let storageItem = NSMenuItem(
            title: NSLocalizedString("menu.window.storage", comment: "Storage"),
            action: #selector(showStorage(_:)),
            keyEquivalent: "3"
        )
        storageItem.target = self
        windowMenu.addItem(storageItem)
        
        let audioItem = NSMenuItem(
            title: NSLocalizedString("menu.window.audio", comment: "Audio"),
            action: #selector(showAudio(_:)),
            keyEquivalent: "4"
        )
        audioItem.target = self
        windowMenu.addItem(audioItem)
        
        let networkItem = NSMenuItem(
            title: NSLocalizedString("menu.window.network", comment: "Network"),
            action: #selector(showNetwork(_:)),
            keyEquivalent: "5"
        )
        networkItem.target = self
        windowMenu.addItem(networkItem)
        
        let thermalItem = NSMenuItem(
            title: NSLocalizedString("menu.window.thermal", comment: "Thermal"),
            action: #selector(showThermal(_:)),
            keyEquivalent: "6"
        )
        thermalItem.target = self
        windowMenu.addItem(thermalItem)
        
        let bluetoothItem = NSMenuItem(
                    title: NSLocalizedString("menu.window.bluetooth", comment: "Bluetooth"),
                    action: #selector(showBluetooth(_:)),
                    keyEquivalent: "7"
                )
                bluetoothItem.target = self
                windowMenu.addItem(bluetoothItem)
                
                let supportItem = NSMenuItem(
                    title: NSLocalizedString("menu.window.support", comment: "Support"),
                    action: #selector(showHelp(_:)),
                    keyEquivalent: "8"
                )
                supportItem.target = self
                windowMenu.addItem(supportItem)
        
        windowMenu.addItem(.separator())
        windowMenu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.window.bring_all_to_front", comment: "Bring All to Front"),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        ))
        
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu
        return mainMenu
    }
    
    // END Main menu -----------------------------------------
    
    // MARK: - Language Menu -----------------------------------------
    
    private func insertLanguageMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let selectItem = NSMenuItem(
            title: NSLocalizedString("Select Language menu item", comment: "Select Language menu item"),
            action: #selector(showLanguageSelector(_:)),
            keyEquivalent: "l"
        )
        selectItem.keyEquivalentModifierMask = .command
        selectItem.target = self
        let languageSubmenu = NSMenu(
            title: NSLocalizedString("Language menu", comment: "Language menu title")
        )
        languageSubmenu.addItem(selectItem)
        let languageMenuItem = NSMenuItem()
        languageMenuItem.title = NSLocalizedString("Language menu", comment: "Language menu title")
        languageMenuItem.submenu = languageSubmenu
        let windowIndex = mainMenu.items.firstIndex { $0.identifier?.rawValue == "window" || $0.title == "Window" } ?? (mainMenu.items.count - 1)
        
        mainMenu.insertItem(languageMenuItem, at: windowIndex)
    }
    
    // END Language menu -----------------------------------------
}
