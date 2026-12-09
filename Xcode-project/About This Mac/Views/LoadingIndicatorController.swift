//
//  LoadingIndicatorController.swift
//  About This Mac
//
//  Loading indicator window that displays while collecting hardware data
//

import Cocoa

@MainActor
class LoadingIndicatorController {
    /// Singleton instance
    static let shared = LoadingIndicatorController()

    private var loadingWindow: NSWindow?
    private var progressIndicator: NSProgressIndicator?

    private init() {}

    /// Shows the loading indicator window centered on the parent window if provided, otherwise centered on screen
    /// - Parameter parentWindow: The window to center the loading indicator on
    func show(centeredOn parentWindow: NSWindow? = nil) {
        // Don't show if already visible
        guard loadingWindow == nil else { return }

        // Create the loading window as borderless for a clean hud-style look
        let window = NSWindow(
            contentRect: .zero, // Auto Layout will define the size
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        window.isReleasedWhenClosed = false
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true

        // Create modern system visual effect container (blur & vibrancy)
        let visualEffectView = NSVisualEffectView()
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = 14

        // Create and configure the progress indicator (spinning style)
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isIndeterminate = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        // Create the "Loading data..." label
        let label = NSTextField(labelWithString: NSLocalizedString("loading.data.message", comment: "Loading data message"))
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byWordWrapping

        // Build the view hierarchy
        visualEffectView.addSubview(spinner)
        visualEffectView.addSubview(label)
        window.contentView = visualEffectView

        // Setup dynamic constraints to avoid text clipping on localization
        NSLayoutConstraint.activate([
            // Layout padding for container bounds
            visualEffectView.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            visualEffectView.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            
            // Spinner constraints
            spinner.topAnchor.constraint(equalTo: visualEffectView.topAnchor, constant: 20),
            spinner.centerXAnchor.constraint(equalTo: visualEffectView.centerXAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 32),
            spinner.heightAnchor.constraint(equalToConstant: 32),
            
            // Label constraints
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor, constant: -20)
        ])

        // Force layout pass to calculate frame from constraints
        visualEffectView.layoutSubtreeIfNeeded()
        
        let targetSize = visualEffectView.fittingSize
        window.setContentSize(targetSize)

        // Center on parent window if provided, otherwise center on screen
        if let parent = parentWindow {
            let parentFrame = parent.frame
            var x = parentFrame.origin.x + (parentFrame.width - targetSize.width) / 2
            var y = parentFrame.origin.y + (parentFrame.height - targetSize.height) / 2

            // Ensure the window stays within screen bounds
            if let screen = parent.screen ?? NSScreen.main {
                let screenFrame = screen.visibleFrame
                x = max(screenFrame.minX, min(x, screenFrame.maxX - targetSize.width))
                y = max(screenFrame.minY, min(y, screenFrame.maxY - targetSize.height))
            }

            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        // Store references
        loadingWindow = window
        progressIndicator = spinner

        // Start animation and show window
        spinner.startAnimation(nil)
        window.makeKeyAndOrderFront(nil)
    }

    /// Hides and disposes the loading indicator window
    func hide() {
        guard let window = loadingWindow else { return }

        progressIndicator?.stopAnimation(nil)
        window.orderOut(nil)

        loadingWindow = nil
        progressIndicator = nil
    }
}
