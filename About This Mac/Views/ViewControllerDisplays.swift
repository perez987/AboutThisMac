//
//  ViewControllerDisplays.swift
//  About This Mac
//
//  Created by iTGemini on 06.12.2026.
//

import Foundation
import AppKit
import SwiftUI

struct DisplayDetailItem: Identifiable {
    let id = UUID()
    let key: String
    let value: String
}

struct DisplayInfo: Identifiable {
    /// Stable identity (CGDirectDisplayID) so refreshing the list doesn't
    /// recreate the card and break the tab's entrance transition.
    let id: CGDirectDisplayID
    let name: String
    let resolution: String
    let refreshRate: String
    let image: NSImage
    let detailedInfo: [DisplayDetailItem]
    let gpuInfo: [DisplayDetailItem]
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
        
        let rawProfilerText = HCDisplay.shared.getDispInfo()
        let fullGraphicsText = HardwareCollector.shared.getCachedFileContent(InitGlobVar.scrFilePath) ?? ""
        let gpuDetails = parseGPUDetails(from: fullGraphicsText)
        
        var result: [DisplayInfo] = []
        
        for (index, screen) in screens.enumerated() {
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                continue
            }
            
            let rawName = screen.localizedName
            var name = rawName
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
                rawName: rawName,
                index: index,
                hasBuiltIn: hasBuiltIn
            )
            
            let details = parseDetails(for: rawName, from: rawProfilerText)
            
            result.append(DisplayInfo(
                id: displayID,
                name: name,
                resolution: resolutionString,
                refreshRate: refreshString,
                image: finalImage,
                detailedInfo: details,
                gpuInfo: gpuDetails
            ))
        }
        
        return result
    }
    
    private static func parseDetails(for displayName: String, from rawText: String) -> [DisplayDetailItem] {
        let lines = rawText.components(separatedBy: .newlines)
        var capturing = false
        var details: [DisplayDetailItem] = []
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            
            if trimmed.hasSuffix(":") && !trimmed.contains(": ") {
                let sectionTitle = String(trimmed.dropLast())
                if sectionTitle.lowercased() == displayName.lowercased() {
                    capturing = true
                    continue
                } else if capturing {
                    break
                }
            }
            
            if capturing {
                let parts = trimmed.split(separator: ":", maxSplits: 1)
                if parts.count == 2 {
                    let key = localizeKey(String(parts[0]).trimmingCharacters(in: .whitespaces))
                    let value = localizeValue(String(parts[1]).trimmingCharacters(in: .whitespaces))
                    details.append(DisplayDetailItem(key: key, value: value))
                }
            }
        }
        
        return details
    }
    
    /// Parses general information about the graphics card (the section before "Displays:")
    private static func parseGPUDetails(from fullText: String) -> [DisplayDetailItem] {
        let lines = fullText.components(separatedBy: .newlines)
        var details: [DisplayDetailItem] = []
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            
            if trimmed == "Displays:" {
                break
            }
            
            if trimmed == "Graphics/Displays:" {
                continue
            }
            
            let parts = trimmed.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                let rawKey = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(parts[1]).trimmingCharacters(in: .whitespaces)
                
                let key = localizeKey(rawKey)
                let value = localizeValue(rawVal)
                details.append(DisplayDetailItem(key: key, value: value))
            }
        }
        
        return details
    }
    
    private static func localizeKey(_ rawKey: String) -> String {
        switch rawKey {
        // Display keys
        case "Resolution": return NSLocalizedString("display.key.resolution", comment: "")
        case "UI Looks like": return NSLocalizedString("display.key.ui_looks_like", comment: "")
        case "Main Display": return NSLocalizedString("display.key.main_display", comment: "")
        case "Mirror": return NSLocalizedString("display.key.mirror", comment: "")
        case "Online": return NSLocalizedString("display.key.online", comment: "")
        case "Rotation": return NSLocalizedString("display.key.rotation", comment: "")
        case "Automatically Adjust Brightness": return NSLocalizedString("display.key.auto_brightness", comment: "")
        case "Television": return NSLocalizedString("display.key.television", comment: "")
        case "Connection Type": return NSLocalizedString("display.key.connection_type", comment: "")
        case "Framebuffer Depth": return NSLocalizedString("display.key.framebuffer_depth", comment: "")
        // GPU keys
        case "Chipset Model": return NSLocalizedString("gpu.key.chipset_model", comment: "")
        case "Type": return NSLocalizedString("gpu.key.type", comment: "")
        case "Bus": return NSLocalizedString("gpu.key.bus", comment: "")
        case "Total Number of Cores": return NSLocalizedString("gpu.key.cores", comment: "")
        case "Vendor": return NSLocalizedString("gpu.key.vendor", comment: "")
        case "Metal Support": return NSLocalizedString("gpu.key.metal", comment: "")
        case "VRAM (Total)", "VRAM (Dynamic, Max)": return NSLocalizedString("gpu.key.vram", comment: "")
        case "Device ID": return NSLocalizedString("gpu.key.device_id", comment: "")
        case "Revision ID": return NSLocalizedString("gpu.key.revision_id", comment: "")
        default: return rawKey
        }
    }
    
    private static func localizeValue(_ rawValue: String) -> String {
        switch rawValue {
        case "Yes": return NSLocalizedString("display.val.yes", comment: "")
        case "No": return NSLocalizedString("display.val.no", comment: "")
        case "Off": return NSLocalizedString("display.val.off", comment: "")
        case "On": return NSLocalizedString("display.val.on", comment: "")
        case "Supported": return NSLocalizedString("display.val.supported", comment: "")
        default: return rawValue
        }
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
// MARK: - Displays View (Carousel)

struct DisplaysView: View {
    @State private var displays: [DisplayInfo] = DisplaysViewModel.buildDisplayList()
    @State private var currentIndex: Int = 0
    @State private var isAnimated = false
    
    // For tracking two-finger swipes on the trackpad
    @State private var scrollMonitor: Any?
    @State private var lastSwipeTime: Date = .distantPast
    
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            
            if displays.isEmpty {
                emptyStateView
            } else {
                carouselSection
                    .contentShape(Rectangle())
                    // Dragging with a mouse or with one finger while pressing down
                    .gesture(
                        DragGesture(minimumDistance: 30)
                            .onEnded { value in
                                guard displays.count > 1 else { return }
                                if value.translation.width < -40 {
                                    nextDisplay()
                                } else if value.translation.width > 40 {
                                    previousDisplay()
                                }
                            }
                    )
            }
            
            Spacer()
            
            settingsButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            refreshDisplays()
            isAnimated = true
            setupTrackpadSwipe()
        }
        .onDisappear {
            isAnimated = false
            removeTrackpadSwipe()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshDisplays()
        }
    }
    
    private func refreshDisplays() {
        displays = DisplaysViewModel.buildDisplayList()
        if currentIndex >= displays.count {
            currentIndex = max(0, displays.count - 1)
        }
    }
    
    private var carouselSection: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                if displays.count > 1 {
                    Button(action: previousDisplay) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(currentIndex > 0 ? .primary : .secondary.opacity(0.3))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(currentIndex == 0)
                }
                
                if displays.indices.contains(currentIndex) {
                    DisplayCardView(
                        display: displays[currentIndex],
                        isAnimated: isAnimated
                    )
                    .id(displays[currentIndex].id)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                
                if displays.count > 1 {
                    Button(action: nextDisplay) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(currentIndex < displays.count - 1 ? .primary : .secondary.opacity(0.3))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(currentIndex >= displays.count - 1)
                }
            }
            
            if displays.count > 1 {
                HStack(spacing: 8) {
                    ForEach(0..<displays.count, id: \.self) { index in
                        Circle()
                            .fill(index == currentIndex ? Color.primary : Color.secondary.opacity(0.35))
                            .frame(width: 6, height: 6)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    currentIndex = index
                                }
                            }
                    }
                }
            }
        }
    }
    
    private func previousDisplay() {
        guard currentIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            currentIndex -= 1
        }
    }
    
    private func nextDisplay() {
        guard currentIndex < displays.count - 1 else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            currentIndex += 1
        }
    }
    
    private func setupTrackpadSwipe() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard displays.count > 1 else { return event }
            
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && abs(event.scrollingDeltaX) > 15 {
                let now = Date()
                if now.timeIntervalSince(lastSwipeTime) > 0.35 {
                    lastSwipeTime = now
                    if event.scrollingDeltaX < 0 {
                        nextDisplay()
                    } else {
                        previousDisplay()
                    }
                }
            }
            return event
        }
    }
    
    private func removeTrackpadSwipe() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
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
        .frame(maxWidth: .infinity, minHeight: 250)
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
// MARK: - Single Display Card + Popover

private struct DisplayCardView: View {
    let display: DisplayInfo
    let isAnimated: Bool
    @State private var showPopover = false
    @State private var isHovering = false
    
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: display.image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)
                .foregroundColor(.primary)
                .padding(.top, 20)
            
            Text(display.name)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            
            VStack(spacing: 4) {
                Text(display.resolution)
                Text(display.refreshRate)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .padding(.bottom, 20)
        }
        .frame(width: 280)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(isHovering ? 0.14 : 0.08)))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(isHovering ? 0.15 : 0.06), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 15, x: 0, y: 4)
        .scaleEffect(isHovering ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .opacity(isAnimated ? 1 : 0)
        .scaleEffect(isAnimated ? 1 : 0.95)
        .animation(.easeOut(duration: 0.2), value: isAnimated)
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .onTapGesture {
            showPopover.toggle()
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            DisplayDetailsPopover(display: display)
        }
    }
}

// MARK: - Popover Content

private struct DisplayDetailsPopover: View {
    let display: DisplayInfo
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Display information
            HStack(spacing: 8) {
                Image(nsImage: display.image)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                
                Text(display.name)
                    .font(.system(size: 13, weight: .bold))
            }
            
            Divider()
            
            if display.detailedInfo.isEmpty {
                Text(NSLocalizedString("displays.no_additional_info", comment: ""))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            } else {
                detailsGrid(items: display.detailedInfo)
            }
            
            // Graphics card information
            if !display.gpuInfo.isEmpty {
                Divider()
                    .padding(.top, 2)
                
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 20, height: 20)
                    
                    Text(NSLocalizedString("gpu.section_title", comment: ""))
                        .font(.system(size: 13, weight: .bold))
                }
                
                detailsGrid(items: display.gpuInfo)
            }
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
    }
    
    @ViewBuilder
    private func detailsGrid(items: [DisplayDetailItem]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(items) { item in
                GridRow {
                    Text(item.key + ":")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .gridColumnAlignment(.trailing)
                    
                    Text(item.value)
                        .font(.system(size: 12))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .gridColumnAlignment(.leading)
                }
            }
        }
    }
}


