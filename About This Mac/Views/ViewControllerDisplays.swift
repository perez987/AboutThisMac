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
}

// MARK: - View Model

@MainActor
enum DisplaysViewModel {
    
    /// Every connected display, main display first. Unlike `NSScreen.screens` this also
    /// includes displays that mirror another one (e.g. an iPad in Sidecar mirror mode),
    /// which have no `NSScreen` of their own.
    static func onlineDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        let online = ids.prefix(Int(count))
        let main = CGMainDisplayID()
        return online.filter { $0 == main } + online.filter { $0 != main }
    }
    
    static func buildDisplayList() -> [DisplayInfo] {
        let screensByID: [CGDirectDisplayID: NSScreen] = Dictionary(
            NSScreen.screens.compactMap { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { ($0, screen) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let displayIDs = onlineDisplayIDs()
        let sections = profilerSections(trimmedLines(HCDisplay.shared.getDispInfo()))
        var usedSections = Set<Int>()
        
        return displayIDs.map { displayID in
            let screen = screensByID[displayID]
            let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
            let sectionIndex = matchSection(
                for: displayID,
                screenName: screen?.localizedName,
                isBuiltIn: isBuiltIn,
                in: sections,
                allowFallback: sections.count == displayIDs.count,
                used: &usedSections
            )
            let section = sectionIndex.map { sections[$0] }
            
            // Mirrored displays have no NSScreen, so their name comes from system_profiler.
            let rawName = screen?.localizedName ?? section?.name
                ?? NSLocalizedString("segment.title.display", comment: "Display name fallback")
            let lowerName = rawName.lowercased()
            let name = lowerName.contains("sidecar") || lowerName.contains("ipad") ? "Sidecar Display" : rawName
            
            var resolution = screen.map { "\(Int($0.frame.width)) x \(Int($0.frame.height))" } ?? ""
            var refreshRate = "60 Hz"
            if let mode = CGDisplayCopyDisplayMode(displayID) {
                resolution = "\(mode.width) x \(mode.height)"
                if mode.refreshRate > 0 {
                    refreshRate = String(format: "%.0f Hz", mode.refreshRate)
                }
            }
            
            return DisplayInfo(
                id: displayID,
                name: name,
                resolution: resolution,
                refreshRate: refreshRate,
                image: displayImage(for: name, rawName: rawName, isBuiltIn: isBuiltIn),
                detailedInfo: section?.lines.compactMap(detailItem(from:)) ?? []
            )
        }
    }
    
    /// One display's block in the `system_profiler` output: its header name and its `key: value` lines.
    private struct ProfilerSection {
        let name: String
        let lines: [String]
        
        func has(_ key: String, containing value: String) -> Bool {
            lines.contains { $0.hasPrefix(key + ":") && $0.localizedCaseInsensitiveContains(value) }
        }
    }
    
    /// Splits the trimmed "Displays:" block into one section per display header (`Name:`).
    private static func profilerSections(_ lines: [String]) -> [ProfilerSection] {
        var sections: [ProfilerSection] = []
        var name: String?
        var body: [String] = []
        for line in lines {
            if line.hasSuffix(":") && !line.contains(": ") {
                if let name { sections.append(ProfilerSection(name: name, lines: body)) }
                name = String(line.dropLast())
                body = []
            } else if name != nil {
                body.append(line)
            }
        }
        if let name { sections.append(ProfilerSection(name: name, lines: body)) }
        return sections
    }
    
    /// Finds the profiler section describing `displayID`. The built-in panel is matched by type
    /// (NSScreen calls it "Built-in Retina Display", system_profiler "Color LCD"), other screens
    /// by name, and mirrored displays (no NSScreen) by their mirror status.
    private static func matchSection(
        for displayID: CGDirectDisplayID,
        screenName: String?,
        isBuiltIn: Bool,
        in sections: [ProfilerSection],
        allowFallback: Bool,
        used: inout Set<Int>
    ) -> Int? {
        let free = sections.indices.filter { !used.contains($0) }
        var match: Int?
        if isBuiltIn {
            match = free.first { sections[$0].has("Connection Type", containing: "Internal") || sections[$0].has("Display Type", containing: "Built-in") }
        }
        if match == nil, let screenName {
            match = free.first { sections[$0].name.caseInsensitiveCompare(screenName) == .orderedSame }
        }
        if match == nil, CGDisplayMirrorsDisplay(displayID) != kCGNullDirectDisplay {
            match = free.first { sections[$0].has("Mirror Status", containing: "Hardware Mirror") || sections[$0].has("Mirror Status", containing: "Software Mirror") }
        }
        // Only guess by order when the cached profiler output still lists exactly these displays.
        if match == nil, allowFallback {
            match = free.first
        }
        if let match { used.insert(match) }
        return match
    }
    
    /// Non-empty lines of `text`, trimmed of surrounding whitespace.
    private static func trimmedLines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    
    /// A localized `key: value` item from one trimmed profiler line, or nil if the line has no value.
    private static func detailItem(from line: String) -> DisplayDetailItem? {
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return DisplayDetailItem(
            key: localizeKey(parts[0].trimmingCharacters(in: .whitespaces)),
            value: localizeValue(parts[1].trimmingCharacters(in: .whitespaces))
        )
    }
    
    /// Parses general information about the graphics card (the section before "Displays:")
    static func buildGPUDetails() -> [DisplayDetailItem] {
        let fullText = HardwareCollector.shared.getCachedFileContent(InitGlobVar.scrFilePath) ?? ""
        var details: [DisplayDetailItem] = []
        
        for line in trimmedLines(fullText) {
            if line == "Displays:" { break }
            if line == "Graphics/Displays:" { continue }
            if let item = detailItem(from: line) {
                details.append(item)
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
        case "Mirror Status": return NSLocalizedString("display.key.mirror_status", comment: "")
        case "Online": return NSLocalizedString("display.key.online", comment: "")
        case "Rotation": return NSLocalizedString("display.key.rotation", comment: "")
        case "Automatically Adjust Brightness": return NSLocalizedString("display.key.auto_brightness", comment: "")
        case "Television": return NSLocalizedString("display.key.television", comment: "")
        case "Connection Type": return NSLocalizedString("display.key.connection_type", comment: "")
        case "Framebuffer Depth": return NSLocalizedString("display.key.framebuffer_depth", comment: "")
        case "Display Serial Number": return NSLocalizedString("display.key.serial_number", comment: "")
        case "Display Type": return NSLocalizedString("display.key.display_type", comment: "")
        case "Adapter Type": return NSLocalizedString("display.key.adapter_type", comment: "")
        case "Adapter Firmware Version": return NSLocalizedString("display.key.adapter_firmware", comment: "")
        case "Ambient Brightness Enabled": return NSLocalizedString("display.key.ambient_brightness", comment: "")
        case "True Tone": return NSLocalizedString("display.key.true_tone", comment: "")
        case "HDR": return NSLocalizedString("display.key.hdr", comment: "")
        case "Refresh Rate": return NSLocalizedString("display.key.refresh_rate", comment: "")
        // GPU keys
        case "Chipset Model": return NSLocalizedString("gpu.key.chipset_model", comment: "")
        case "Type": return NSLocalizedString("gpu.key.type", comment: "")
        case "Bus": return NSLocalizedString("gpu.key.bus", comment: "")
        case "Slot": return NSLocalizedString("gpu.key.slot", comment: "")
        case "PCIe Lane Width": return NSLocalizedString("gpu.key.pcie_lane_width", comment: "")
        case "Total Number of Cores": return NSLocalizedString("gpu.key.cores", comment: "")
        case "Vendor": return NSLocalizedString("gpu.key.vendor", comment: "")
        case "Metal Support": return NSLocalizedString("gpu.key.metal", comment: "")
        case "VRAM (Total)", "VRAM (Dynamic, Max)": return NSLocalizedString("gpu.key.vram", comment: "")
        case "Device ID": return NSLocalizedString("gpu.key.device_id", comment: "")
        case "Revision ID": return NSLocalizedString("gpu.key.revision_id", comment: "")
        case "ROM Revision": return NSLocalizedString("gpu.key.rom_revision", comment: "")
        case "VBIOS Version": return NSLocalizedString("gpu.key.vbios_version", comment: "")
        case "EFI Driver Version": return NSLocalizedString("gpu.key.efi_driver", comment: "")
        case "Automatic Graphics Switching": return NSLocalizedString("gpu.key.auto_switching", comment: "")
        case "GPU Ejectable": return NSLocalizedString("gpu.key.ejectable", comment: "")
        case "gMux Version": return NSLocalizedString("gpu.key.gmux_version", comment: "")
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
        case "Built-In": return NSLocalizedString("display.val.built_in", comment: "")
        case "External": return NSLocalizedString("display.val.external", comment: "")
        case "Hardware Mirror": return NSLocalizedString("display.val.hardware_mirror", comment: "")
        case "Software Mirror": return NSLocalizedString("display.val.software_mirror", comment: "")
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

private func displayImage(for name: String, rawName: String, isBuiltIn: Bool) -> NSImage {
    let lowerName = name.lowercased()
    let lowerRawName = rawName.lowercased()
    let fallbackImage = NSImage(systemSymbolName: "display", accessibilityDescription: nil) ?? NSImage()
    
    if isBuiltIn {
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
    @State private var gpuInfo: [DisplayDetailItem] = []
    @State private var currentIndex: Int = 0
    @State private var isAnimated = false
    
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            
            if displays.isEmpty {
                emptyStateView
            } else {
                carouselSection
                    .pagingSwipe(dragMinimumDistance: 30, dragThreshold: 40, onPrevious: previousDisplay, onNext: nextDisplay)
            }
            
            Spacer()
            
            settingsButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            refreshDisplays()
            isAnimated = true
        }
        .onDisappear {
            isAnimated = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshDisplays()
        }
    }
    
    private func refreshDisplays() {
        displays = DisplaysViewModel.buildDisplayList()
        gpuInfo = DisplaysViewModel.buildGPUDetails()
        if currentIndex >= displays.count {
            currentIndex = max(0, displays.count - 1)
        }
    }
    
    private var carouselSection: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                if displays.count > 1 {
                    chevronButton("chevron.left", enabled: currentIndex > 0, action: previousDisplay)
                }
                
                if displays.indices.contains(currentIndex) {
                    DisplayCardView(
                        display: displays[currentIndex],
                        gpuInfo: gpuInfo,
                        isAnimated: isAnimated
                    )
                    .id(displays[currentIndex].id)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                
                if displays.count > 1 {
                    chevronButton("chevron.right", enabled: currentIndex < displays.count - 1, action: nextDisplay)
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
    
    private func chevronButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(enabled ? .primary : .secondary.opacity(0.3))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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
    let gpuInfo: [DisplayDetailItem]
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
            DisplayDetailsPopover(display: display, gpuInfo: gpuInfo)
        }
    }
}

// MARK: - Popover Content

private struct DisplayDetailsPopover: View {
    let display: DisplayInfo
    let gpuInfo: [DisplayDetailItem]
    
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
            if !gpuInfo.isEmpty {
                Divider()
                    .padding(.top, 2)
                
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 20, height: 20)
                    
                    Text(NSLocalizedString("gpu.section_title", comment: ""))
                        .font(.system(size: 13, weight: .bold))
                }
                
                detailsGrid(items: gpuInfo)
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
