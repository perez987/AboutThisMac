//
//  LanguageSelectorWindowController.swift
//  About This Mac
//
//  Window controller for the language selector.
//

import Cocoa
import SwiftUI

class LanguageSelectorWindowController: NSWindowController, NSWindowDelegate {
    // MARK: - Constants
    
    private static let windowWidth: CGFloat = 175
    private static let windowHeight: CGFloat = 156
    
    // MARK: - State
    
    private var isSetupComplete = false
    
    // MARK: - Parent Window
    
    weak var parentWindow: NSWindow?
    
    // MARK: - Initialization
    
    convenience init() {
        let contentRect = NSRect(
            x: 0, y: 0,
            width: Self.windowWidth,
            height: Self.windowHeight
        )
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        
        window.title = NSLocalizedString("About This Mac", comment: "Language selection window title")
        window.isReleasedWhenClosed = false
        
        // MARK: transparent window
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.hasShadow = true
        
        self.init(window: window)
        performSetupIfNeeded()
    }
    
    // MARK: - Setup
    
    private func performSetupIfNeeded() {
        guard !isSetupComplete else { return }
        setupWindowProperties()
        setupSwiftUIContent()
        isSetupComplete = true
    }
    
    private func setupWindowProperties() {
        let contentSize = NSSize(width: Self.windowWidth, height: Self.windowHeight)
        window?.setContentSize(contentSize)
        window?.delegate = self
        let frameSize = NSWindow.frameRect(
            forContentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable]
        ).size
        window?.minSize = frameSize
        window?.maxSize = frameSize
    }
    
    override func showWindow(_ sender: Any?) {
        _ = window
        positionWindowInTopRight()
        super.showWindow(sender)
    }
    
    func windowWillClose(_: Notification) {
        print("Language selector closed")
    }
    
    // MARK: - Window Management
    
    private func positionWindowInTopRight() {
        guard let win = window else { return }
        let targetTitle = NSLocalizedString("About This Mac", comment: "Main window title")
        let target = win.parent ?? NSApplication.shared.windows.first { w in
            w != win && w.isVisible && w.title == targetTitle
        }
        
        let contentRect = NSRect(origin: .zero, size: NSSize(width: Self.windowWidth, height: Self.windowHeight))
        let frameRect = NSWindow.frameRect(forContentRect: contentRect, styleMask: [.titled, .closable])
        
        if let target = target {
            let mainFrame = target.frame
            
            // Margins for placement within the parent window
            let paddingX: CGFloat = -105 // Left/right between windows
            let paddingY: CGFloat = 66   // Area above/below the windows
            let targetX = mainFrame.maxX + paddingX
            let targetY = mainFrame.maxY - frameRect.height - paddingY
            
            let finalFrame = NSRect(
                x: targetX,
                y: targetY,
                width: frameRect.width,
                height: frameRect.height
            )
            
            win.setFrame(finalFrame, display: true, animate: false)
            target.addChildWindow(win, ordered: .above)
        } else {
            win.center() // Fallback if the parent window is not found
        }
    }
    
    
    
    // MARK: - SwiftUI Content
    
    private func setupSwiftUIContent() {
        let view = LanguageSelectorView { [weak self] in
            self?.window?.close()
        }
        let hosting = NSHostingController(rootView: view)
        window?.contentViewController = hosting
    }
}

