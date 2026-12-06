//
//  ViewControllerDisplays.swift
//  About This Mac
//
//  Created by iTGemini on 06.12.2026.
//

import Foundation
import AppKit
import SwiftUI

struct DisplayInfo: Identifiable {
    let id = UUID()
    let name: String
    let resolution: String
    let refreshRate: String
    let image: NSImage
}

// MARK: - View Model

@MainActor
enum DisplaysViewModel {
    
    static func buildDisplayList() -> [DisplayInfo] {
        let screens = NSScreen.screens
        let hasBuiltIn = screens.contains { screen in
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                return CGDisplayIsBuiltin(id) == 1
            }
            return false
        }
        
        var result: [DisplayInfo] = []
        
        for (index, screen) in screens.enumerated() {
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                continue
            }
            
            var name = screen.localizedName
            let lowerName = name.lowercased()
            
            if lowerName.contains("sidecar") || lowerName.contains("ipad") {
                name = "Sidecar Display"
            }
            
            var width = Int(screen.frame.width)
            var height = Int(screen.frame.height)
            var refreshString = "60 Hz"
            
            if let mode = CGDisplayCopyDisplayMode(displayID) {
                let scale = screen.backingScaleFactor
                width = Int(Double(mode.pixelWidth) / scale)
                height = Int(Double(mode.pixelHeight) / scale)
                if mode.refreshRate > 0 {
                    refreshString = String(format: "%.0f Hz", mode.refreshRate)
                }
            }
            let resolutionString = "\(width) x \(height)"
            
            let finalImage = displayImage(
                for: name,
                rawName: screen.localizedName,
                index: index,
                hasBuiltIn: hasBuiltIn
            )
            
            result.append(DisplayInfo(
                name: name,
                resolution: resolutionString,
                refreshRate: refreshString,
                image: finalImage
            ))
        }
        
        return result
    }
    
    static func openDisplaySettings() {
        let preferenceURL: URL?
        
        if #available(macOS 13.0, *) {
            preferenceURL = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")
        } else {
            preferenceURL = URL(string: "x-apple.systempreferences:com.apple.preference.displays")
        }
        
        if let url = preferenceURL {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Helpers

private func displayImage(for name: String, rawName: String, index: Int, hasBuiltIn: Bool) -> NSImage {
    let lowerName = name.lowercased()
    let lowerRawName = rawName.lowercased()
    let fallbackImage = NSImage(systemSymbolName: "display", accessibilityDescription: nil) ?? NSImage()
    
    if index == 0 && hasBuiltIn {
        let imageName = lowerName.contains("imac") ? "iMac" : "MacBook"
        return NSImage(named: imageName) ?? fallbackImage
    }
    
    if lowerName.contains("sidecar") || lowerRawName.contains("sidecar") || lowerName.contains("ipad") || lowerRawName.contains("ipad") {
        return NSImage(named: "iPad") ?? NSImage(systemSymbolName: "ipad.landscape", accessibilityDescription: nil) ?? fallbackImage
    }
    
    if lowerName.contains("tv") || lowerRawName.contains("tv") || lowerName.contains("television") {
        return NSImage(named: "TV") ?? NSImage(systemSymbolName: "tv", accessibilityDescription: nil) ?? fallbackImage
    }
    
    return NSImage(named: "Display") ?? fallbackImage
}

// MARK: - Displays View

struct DisplaysView: View {
    @State private var displays: [DisplayInfo] = DisplaysViewModel.buildDisplayList()
    @State private var isAnimated = false
    
    private let columns = [
        GridItem(.adaptive(minimum: 200, maximum: 240), spacing: 20)
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                if displays.isEmpty {
                    emptyStateView
                } else {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(Array(displays.enumerated()), id: \.element.id) { index, display in
                            DisplayCardView(
                                display: display,
                                index: index,
                                isAnimated: isAnimated
                            )
                        }
                    }
                    .padding(20)
                }
            }
            
            settingsButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            displays = DisplaysViewModel.buildDisplayList()
            isAnimated = true
        }
        .onDisappear {
            isAnimated = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplaysViewModel.buildDisplayList()
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(NSLocalizedString("displays.none", value: "No displays detected", comment: "No displays found"))
                .font(.headline)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }
    
    private var settingsButton: some View {
        Button(action: { DisplaysViewModel.openDisplaySettings() }) {
            Text(NSLocalizedString("button.displays_settings", comment: "Displays Settings button"))
                .font(.system(size: 13, weight: .regular))
                .frame(minWidth: 130)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .padding(.bottom, 24)
        .opacity(isAnimated ? 1.0 : 0.0)
        .animation(.easeIn(duration: 0.2).delay(0.25), value: isAnimated)
    }
}

// MARK: - Single Display Card

private struct DisplayCardView: View {
    let display: DisplayInfo
    let index: Int
    let isAnimated: Bool
    
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: display.image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 110, height: 110)
                .foregroundColor(.primary)
                .padding(.top, 16)
            
            Text(display.name)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .multilineTextAlignment(.center)
            
            VStack(spacing: 4) {
                Text(display.resolution)
                Text(display.refreshRate)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.primary)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15))
        .background(RoundedRectangle(cornerRadius: 15).fill(Color.black.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.white.opacity(0.05), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.1), radius: 15, x: 0, y: 2)
        .opacity(isAnimated ? 1 : 0)
        .scaleEffect(isAnimated ? 1 : 0.95)
        .animation(
            .easeOut(duration: 0.2).delay(Double(index) * 0.02),
            value: isAnimated
        )
    }
}
