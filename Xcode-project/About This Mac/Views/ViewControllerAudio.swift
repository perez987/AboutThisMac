//
//  ViewControllerAudio.swift
//  About This Mac
//  Created by iTGemini on 14.09.2026.
//

import SwiftUI
import Cocoa
import CoreAudio

// MARK: - Audio View Base
struct AudioView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var deviceManager = AudioDeviceManager()
    @AppStorage("menuBackgroundOpacity") private var menuOpacity: Double = 0
    @State private var selectedTab: Int = 0
    @State private var customModelText: String = ""
    @State private var isDeviceMenuPresented: Bool = false
    
    @State private var audioInfo: AudioInfo = HCAudio.shared.getAudioInfo()
    @State private var coreAudioRefreshTrigger: UUID = UUID()
    
    // State for the pop-up notification shown when copying
    @State private var showToast: Bool = false
    @State private var toastMessage: String = ""
    
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 7) {
                    Image(systemName: fetchAudioSystemIcon())
                        .resizable()
                        .renderingMode(.template)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 80, height: 80)
                        .foregroundColor(.primary)
                        .padding(.bottom, 16)
                        .shadow(color: Color.black.opacity(0.5), radius: 12, x: 0, y: 8)
                        .id(coreAudioRefreshTrigger)
                    
                    deviceSelectorSection
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color(NSColor.windowBackgroundColor).opacity(menuOpacity == 0.2 ? 0.1 : menuOpacity))
                        .cornerRadius(15)
                    
                    contentSpecsSection
                }
                .frame(width: 295)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // MARK: - Toast Overlay
            if showToast {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text(toastMessage)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(VisualEffectView(material: .hudWindow, blendingMode: .withinWindow).cornerRadius(10))
                    .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 4)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: showToast)
            }
        }
        .onAppear {
            deviceManager.updateDevices()
            deviceManager.updateActiveDeviceFromSystem()
            refreshSystemAudioInfo()
            setupCoreAudioListener()
        }
        .onChange(of: deviceManager.selectedOutputDeviceID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                refreshSystemAudioInfo()
            }
        }
        .onChange(of: deviceManager.selectedInputDeviceID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                refreshSystemAudioInfo()
            }
        }
    }
    
    private func refreshSystemAudioInfo() {
        Task.detached(priority: .userInitiated) {
            let info = HCAudio.shared.getAudioInfo()
            await MainActor.run {
                self.audioInfo = info
                self.coreAudioRefreshTrigger = UUID()
            }
        }
    }
    
    private func setupCoreAudioListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                deviceManager.updateDevices()
                deviceManager.updateActiveDeviceFromSystem()
                refreshSystemAudioInfo()
            }
        }
    }
}

// MARK: - UI Components Logic
extension AudioView {
    private var deviceSelectorSection: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Picker("", selection: $selectedTab) {
                    Text("audio.output").tag(0)
                    Text("audio.input").tag(1)
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
                Spacer()
            }
            
            HStack {
                Spacer()
                deviceMenuPicker
                Spacer()
            }
            
            VStack(alignment: .center, spacing: 4) {
                Text(selectedTab == 0 ? LocalizedStringKey("audio.volume_output") : LocalizedStringKey("audio.volume_input"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                
                HStack(spacing: 8) {
                    Image(systemName: selectedTab == 0 ? "speaker.fill" : "mic.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    
                    Slider(value: selectedTab == 0 ? $deviceManager.outputVolume : $deviceManager.inputVolume, in: 0...1)
                        .accentColor(.blue)
                    
                    Image(systemName: selectedTab == 0 ? "speaker.wave.3.fill" : "mic.and.signal.meter.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .labelsHidden()
            }
            .padding(.top, 4)
        }
    }
    
    /// Translates the names macOS gives to standard devices (headphones, built-in speakers
    /// and microphone), which come in the *system* language, into the app's language.
    /// Other names (USB, Bluetooth devices...) are returned unchanged.
    private func localizeDeviceName(_ name: String) -> String {
        let lower = name.lowercased()
        
        if lower == "airplay" {
            let sourceName = getActiveCoreAudioSourceName()
            if !sourceName.isEmpty && sourceName.lowercased() != "airplay" {
                return sourceName
            }
            if !audioInfo.codecName.isEmpty && audioInfo.codecName.lowercased() != "airplay" {
                return audioInfo.codecName
            }
        }
        
        // Device names come localized in the *system* language, so each check matches the
        // name in every supported language (the Cyrillic strings are the Russian names).
        if lower.contains("внешние наушники") || lower == "наушники" ||
            lower.contains("external headphones") || lower == "headphones" ||
            lower.contains("écouteurs") || lower.contains("kopfhörer") ||
            lower.contains("cuffie") || lower.contains("auriculares") {
            return NSLocalizedString("audio.device.external_headphones", value: "External Headphones", comment: "")
        }
        // macOS names built-in devices after the Mac model and in the *system* language
        // (e.g. "Micrófono del MacBook Air"), so rebuild the name in the app's language.
        if let model = Self.macModelName(in: name) {
            if Self.isMicrophoneName(lower) {
                return String(format: NSLocalizedString("audio.device.model_mic", value: "%@ Microphone", comment: "Built-in microphone of a Mac model, e.g. MacBook Air Microphone"), model)
            }
            if Self.isSpeakersName(lower) {
                return String(format: NSLocalizedString("audio.device.model_speakers", value: "%@ Speakers", comment: "Built-in speakers of a Mac model, e.g. MacBook Air Speakers"), model)
            }
        }
        if lower.contains("встроенные динамики") || lower.contains("built-in speakers") ||
            lower.contains("haut-parleurs") || lower.contains("lautsprecher") ||
            lower.contains("altoparlanti") || lower.contains("altavoces") {
            return NSLocalizedString("audio.device.builtin_speakers", value: "Built-in Speakers", comment: "")
        }
        if lower.contains("встроенный микрофон") || lower.contains("built-in microphone") ||
            lower.contains("micrófono integrado") || lower.contains("internes mikrofon") ||
            lower.contains("microphone intégré") || lower.contains("microfono integrato") {
            return NSLocalizedString("audio.device.builtin_mic", value: "Built-in Microphone", comment: "")
        }
        
        return name
    }
    
    private var deviceMenuPicker: some View {
        let currentDevices = selectedTab == 0 ? deviceManager.outputDevices : deviceManager.inputDevices
        let currentSelectedID = selectedTab == 0 ? deviceManager.selectedOutputDeviceID : deviceManager.selectedInputDeviceID
        let activeDevice = currentDevices.first(where: { $0.id == currentSelectedID })
        let activeDeviceName = activeDevice?.name ?? String(localized: "audio.no_devices")
        
        return Button(action: { isDeviceMenuPresented.toggle() }) {
            HStack(spacing: 4) {
                Text(localizeDeviceName(activeDeviceName)).lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .font(.system(size: 12, weight: .regular))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
            .foregroundColor(.primary)
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isDeviceMenuPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                if currentDevices.isEmpty {
                    Text("audio.no_devices")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                } else {
                    ForEach(currentDevices) { device in
                        let isSelected = device.id == currentSelectedID
                        let resolvedName = localizeDeviceName(device.name)
                        
                        Button(action: {
                            if selectedTab == 0 {
                                deviceManager.selectedOutputDeviceID = device.id
                            } else {
                                deviceManager.selectedInputDeviceID = device.id
                            }
                            isDeviceMenuPresented = false
                        }) {
                            HStack(spacing: 10) {
                                let iconName = getMenuDeviceIcon(device.name)
                                
                                Image(systemName: iconName)
                                    .font(.system(size: 11))
                                    .foregroundColor(isSelected ? .white : .primary)
                                    .padding(5)
                                    .frame(width: 25, height: 25)
                                    .background(isSelected ? Color.blue : Color.primary.opacity(0.2))
                                    .clipShape(Circle())
                                
                                Text(resolvedName)
                                    .font(.system(size: 13))
                                    .lineLimit(2)
                                    .foregroundColor(.secondary)
                                
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .modifier(MenuHoverModifier())
                    }
                }
            }
            .padding(8)
            .frame(width: 295)
        }
    }
}
// MARK: - Specifications Section (Click-to-Copy + Hex Tooltips + Adaptive Width)
extension AudioView {
    private var contentSpecsSection: some View {
        let currentDevices = selectedTab == 0 ? deviceManager.outputDevices : deviceManager.inputDevices
        let currentSelectedID = selectedTab == 0 ? deviceManager.selectedOutputDeviceID : deviceManager.selectedInputDeviceID
        let activeDevice = currentDevices.first(where: { $0.id == currentSelectedID })
        let rawDeviceName = activeDevice?.name ?? String(localized: "audio.no_devices")
        
        let hasHCAudioData = selectedTab == 0 && (
            !audioInfo.vendorName.isEmpty ||
            !audioInfo.codecName.isEmpty ||
            !audioInfo.layoutId.isEmpty ||
            !audioInfo.deviceName.isEmpty
        )
        
        let driverUpper = audioInfo.driver.uppercased()
        // The second spelling starts with a Cyrillic "В": also matches a mixed-alphabet driver name.
        let isBluetooth = driverUpper.contains("BLUETOOTH") || driverUpper.contains("ВLUETOOTH")
        let isBuiltInMac = driverUpper == "BUILT-IN" || driverUpper == "VIRTUAL" || driverUpper == "AIRPLAY"
        let isWirelessOrDigital = driverUpper == "USB" ||
            driverUpper == "HDMI" ||
            driverUpper == "DISPLAYPORT" ||
            isBluetooth ||
            isBuiltInMac
        
        return VStack(spacing: 6) {
            if activeDevice == nil {
                AudioSpecRow(label: String(localized: "audio.class"), value: "—")
                AudioSpecRow(label: String(localized: "audio.device_name"), value: rawDeviceName)
                AudioSpecRow(label: String(localized: "audio.manufacturer"), value: "—")
            } else if hasHCAudioData {
                if !audioInfo.driver.isEmpty {
                    AudioSpecRow(
                        label: isWirelessOrDigital
                            ? NSLocalizedString("audio.spec.transport", value: "Transport", comment: "")
                            : NSLocalizedString("audio.spec.driver", value: "Driver", comment: ""),
                        value: audioInfo.driver
                    )
                }
                if !audioInfo.codecName.isEmpty {
                    AudioSpecRow(
                        label: isWirelessOrDigital
                            ? NSLocalizedString("audio.spec.product", value: "Product", comment: "")
                            : NSLocalizedString("audio.spec.codec", value: "Codec", comment: ""),
                        value: localizeDeviceName(audioInfo.codecName),
                        tooltip: audioInfo.codecHex
                    )
                }
                if !audioInfo.vendorName.isEmpty && !isBluetooth {
                    AudioSpecRow(
                        label: (driverUpper == "HDMI" || driverUpper == "DISPLAYPORT")
                            ? NSLocalizedString("audio.spec.graphics_card", value: "Graphics Card", comment: "")
                            : NSLocalizedString("audio.spec.vendor", value: "Vendor", comment: ""),
                        value: audioInfo.vendorName,
                        tooltip: audioInfo.vendorHex
                    )
                }
                if !audioInfo.deviceName.isEmpty && !isBuiltInMac {
                    AudioSpecRow(
                        label: isBluetooth
                            ? NSLocalizedString("audio.spec.interface", value: "Interface", comment: "")
                            : NSLocalizedString("audio.spec.device_id", value: "Device ID", comment: ""),
                        value: audioInfo.deviceName,
                        tooltip: audioInfo.deviceHex
                    )
                }
                if !audioInfo.layoutId.isEmpty && !isBluetooth {
                    AudioSpecRow(
                        label: NSLocalizedString("audio.spec.layout_id", value: "Layout ID", comment: ""),
                        value: audioInfo.layoutId
                    )
                }
            } else {
                AudioSpecRow(label: String(localized: "audio.class"), value: parseTransportType(for: activeDevice))
                AudioSpecRow(label: String(localized: "audio.device_name"), value: localizeDeviceName(rawDeviceName))
                AudioSpecRow(label: String(localized: "audio.manufacturer"), value: parseManufacturer(for: activeDevice))
            }
        }
        .frame(width: 340)
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 12)
        .background(Color(NSColor.windowBackgroundColor).opacity(menuOpacity == 0 ? 0 : menuOpacity))
        .cornerRadius(15)
    }
    
    @ViewBuilder
    private func AudioSpecRow(label: String, value: String, tooltip: String = "") -> some View {
        let clickToCopyText = NSLocalizedString("click_to_copy", value: "Click to copy", comment: "Click to copy hint")
        let baseInfo = tooltip.isEmpty ? value : "\(value) [\(tooltip)]"
        let finalTooltip = "\(baseInfo) — \(clickToCopyText)"
        
        HStack(spacing: 8) {
            Text(label)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            Text(LocalizedStringKey(value))
                .fontWeight(.medium)
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.4))
        .cornerRadius(8)
        .contentShape(Rectangle())
        .onTapGesture {
            guard value != "—" else { return }
            copyToClipboard(text: value)
            triggerToast(message: NSLocalizedString("copied", value: "Copied", comment: "Copied success message"))
        }
        .onHover { isHovered in
            if isHovered && value != "—" {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(finalTooltip)
    }
    
    private func copyToClipboard(text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(text, forType: .string)
    }
    
    private func triggerToast(message: String) {
        toastMessage = message
        withAnimation {
            showToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation {
                showToast = false
            }
        }
    }
}
// MARK: - Interface Icon Management Logic (From Donor)
extension AudioView {
    private func getMenuDeviceIcon(_ name: String) -> String {
        if selectedTab == 1 {
            let lower = name.lowercased()
            if lower.contains("наушники") || lower.contains("headph") || lower.contains("headset") || lower.contains("airpods") {
                return "headphones"
            }
            return "mic.fill"
        }
        
        let lower = name.lowercased()
        if lower == "airplay" {
            let realName = localizeDeviceName(name)
            return resolveIconForDevice(driver: "AIRPLAY", codec: realName, device: name, activeSource: realName)
        }
        
        return resolveIconForDevice(
            driver: "",
            codec: name,
            device: name,
            activeSource: ""
        )
    }
    
    private func fetchAudioSystemIcon() -> String {
        let currentDevices = selectedTab == 0 ? deviceManager.outputDevices : deviceManager.inputDevices
        let currentSelectedID = selectedTab == 0 ? deviceManager.selectedOutputDeviceID : deviceManager.selectedInputDeviceID
        
        guard let activeDevice = currentDevices.first(where: { $0.id == currentSelectedID }) else {
            return selectedTab == 0 ? "speaker.wave.2.fill" : "mic.fill"
        }
        
        if selectedTab == 1 {
            return getMenuDeviceIcon(activeDevice.name)
        }
        
        return resolveIconForDevice(
            driver: audioInfo.driver,
            codec: audioInfo.codecName.isEmpty ? activeDevice.name : audioInfo.codecName,
            device: audioInfo.deviceName.isEmpty ? activeDevice.name : audioInfo.deviceName,
            activeSource: getActiveCoreAudioSourceName()
        )
    }
    
    /// Picks an SF Symbol for the output device by searching keywords (in every supported
    /// language) in the driver, codec, device and source names. The checks run in priority
    /// order: AirPlay, headphones, built-in speakers, Bluetooth speakers, TVs...
    private func resolveIconForDevice(driver: String, codec: String, device: String, activeSource: String) -> String {
        let driverUp = driver.uppercased()
        let codecUp = codec.uppercased()
        let deviceUp = device.uppercased()
        let sourceUp = activeSource.uppercased()
        let allText = "\(driverUp) \(codecUp) \(deviceUp) \(sourceUp)"
        
        // 0. AirPlay
        if driverUp == "AIRPLAY" || allText.contains("AIRPLAY") {
            return "airplayaudio"
        }
        
        // 1. Headphones / Headsets
        if allText.contains("НАУШНИКИ") || allText.contains("HEADPH") ||
            allText.contains("HEADSET") || allText.contains("EARPHONES") ||
            allText.contains("AIRPODS") || allText.contains("HOCO") ||
            allText.contains("W35") || allText.contains("SAMSUNG") {
            return "headphones"
        }
        
        // 2. Built-in Mac / Hackintosh Speakers
        if allText.contains("MAC MINI") || allText.contains("ДИНАМИКИ") ||
            allText.contains("BUILT-IN") || allText.contains("ВСТРОЕНН") ||
            driverUp.contains("APPLEALC") || driverUp.contains("HDAUNIVERSAL") ||
            codecUp.contains("REALTEK") || codecUp.contains("ALC") {
            
            return HCMacModel.shared.deviceSymbolName(filled: true, fallback: "macmini.fill")
        }
        
        // 3. Bluetooth Speakers
        if driverUp.contains("BLUETOOTH") || driverUp.contains("ВLUETOOTH") ||
            allText.contains("BLUETOOTH") || allText.contains("COLUMN") ||
            allText.contains("EDIFIER") || allText.contains("SOUNDBAR") ||
            allText.contains("JBL") || allText.contains("SONY") ||
            allText.contains("BOSE") || allText.contains("CHARGE") ||
            allText.contains("FLIP") || allText.contains("BOOMBOX") {
            return "hifispeaker.fill"
        }
        
        // 4. TVs
        if allText.contains("TV") || allText.contains("WEBOS") ||
            allText.contains("TOSHIBA") || allText.contains("TELEVISION") {
            return "tv"
        }
        
        // 5. Monitors
        if driverUp == "DISPLAYPORT" || allText.contains("VG32") ||
            allText.contains("DISPLAY") || allText.contains("MONITOR") {
            return "display"
        }
        
        if allText.contains("IMAC") {
            return "desktopcomputer"
        }
        
        // 6. External USB Audio
        if driverUp == "USB" || allText.contains("USB") ||
            allText.contains("OMNI") || allText.contains("SURROUND") {
            return "speaker.wave.2.fill"
        }
        
        return "speaker.wave.2.fill"
    }
    
    private func getActiveCoreAudioSourceName() -> String {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return "" }
        
        var dataSourceID: UInt32 = 0
        var sourceSize = UInt32(MemoryLayout<UInt32>.size)
        var sourceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &sourceAddress, 0, nil, &sourceSize, &dataSourceID) == noErr else { return "" }
        
        var cfName: Unmanaged<CFString>?
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSourceNameForIDCFString,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = withUnsafeMutablePointer(to: &dataSourceID) { inputPtr in
            withUnsafeMutablePointer(to: &cfName) { outputPtr in
                var translation = AudioValueTranslation(
                    mInputData: inputPtr,
                    mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: outputPtr,
                    mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                )
                var translationSize = UInt32(MemoryLayout<AudioValueTranslation>.size)
                return AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &translationSize, &translation)
            }
        }
        if status == noErr, let name = cfName?.takeRetainedValue() as String? {
            return name
        }
        return ""
    }
}
// MARK: - Fallback Parsing Device Name Strings
extension AudioView {
    /// Mac models that appear in the names macOS gives to built-in audio devices.
    /// Longest names first so "MacBook Air" wins over "MacBook" and "iMac Pro" over "iMac".
    private static let macModelNames = [
        "MacBook Air", "MacBook Pro", "MacBook Neo", "MacBook",
        "iMac Pro", "iMac", "Mac mini", "Mac Studio", "Mac Pro"
    ]
    
    /// Returns the Mac model contained in a device name, spelled as in the name.
    static func macModelName(in name: String) -> String? {
        for model in macModelNames {
            if let range = name.range(of: model, options: .caseInsensitive) {
                return String(name[range])
            }
        }
        return nil
    }
    
    /// Case- and accent-insensitive form, so "Micrófono" matches "micro".
    private static func folded(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// "micro" covers Microphone / Micrófono / Microfono / Micro.
    static func isMicrophoneName(_ name: String) -> Bool {
        let text = folded(name)
        return ["micro", "mikrofon", "микрофон"].contains { text.contains($0) }
    }

    static func isSpeakersName(_ name: String) -> Bool {
        let text = folded(name)
        return ["speakers", "altavoces", "haut-parleurs", "lautsprecher", "altoparlanti", "динамики"]
            .contains { text.contains($0) }
    }
    
    private func parseTransportType(for device: AudioDevice?) -> String {
        let name = device?.name ?? ""
        let lowercased = name.lowercased()
        
        if lowercased.contains("iriun") || lowercased.contains("virtual") || lowercased.contains("виртуальное") {
            return NSLocalizedString("virtual_device", comment: "Virtual device transport type")
        }
        if lowercased.contains("внешние наушники") || lowercased.contains("внешний микрофон") ||
            lowercased.contains("external headphones") || lowercased.contains("external microphone") {
            return NSLocalizedString("Jack", comment: "Headphone jack transport type")
        }
        
        // Prefer the transport reported by CoreAudio: it does not depend on the system language.
        let transport = device?.transportType ?? ""
        switch transport {
        case "Built-in": return NSLocalizedString("Built-in", comment: "Built-in transport type")
        case "Virtual": return NSLocalizedString("virtual_device", comment: "Virtual device transport type")
        case "USB", "Bluetooth", "HDMI", "DisplayPort", "Thunderbolt", "AirPlay": return transport
        default: break
        }
        
        if Self.macModelName(in: name) != nil ||
            lowercased.contains("built-in") || lowercased.contains("динамики") || lowercased.contains("встроенный") ||
            lowercased.contains("микрофон") || lowercased.contains("speakers") || lowercased.contains("microphone") {
            return NSLocalizedString("Built-in", comment: "Built-in transport type")
        }
        if lowercased.contains("vg32") || lowercased.contains("display") || lowercased.contains("monitor") {
            return "DisplayPort"
        }
        if lowercased.contains("tv") || lowercased.contains("lg") || lowercased.contains("toshiba") || lowercased.contains("hdmi") {
            return "HDMI"
        }
        if lowercased.contains("bluetooth") || lowercased.contains("hoco") || lowercased.contains("w35") ||
            lowercased.contains("airpods") || lowercased.contains("edifier") || lowercased.contains("r1280db") {
            return "Bluetooth"
        }
        
        return "USB"
    }
    
    private func parseManufacturer(for device: AudioDevice?) -> String {
        let name = device?.name ?? ""
        let lowercased = name.lowercased()
        
        // Built-in devices, or any device named after a Mac model, are made by Apple.
        if device?.transportType == "Built-in" || Self.macModelName(in: name) != nil {
            return "Apple Inc."
        }
        
        if lowercased.contains("iriun") { return "Iriun" }
        if lowercased.contains("внешние наушники") || lowercased.contains("внешний микрофон") ||
            lowercased.contains("external headphones") || lowercased.contains("external microphone") ||
            lowercased.contains("sennheiser") {
            return "Sennheiser"
        }
        if lowercased.contains("vg32vqm5b") { return "ASUS" }
        if lowercased.contains("lg tv") || lowercased.contains("sscr2") { return "LG" }
        if lowercased.contains("toshiba") { return "TOSHIBA" }
        if lowercased.contains("sb omni") || lowercased.contains("surround") || lowercased.contains("omni") || lowercased.contains("creative") {
            return "Creative Technology Ltd"
        }
        if lowercased.contains("usb audio system") { return "KTMicro" }
        if lowercased.contains("samsung") { return "Samsung" }
        if lowercased.contains("apple") || lowercased.contains("airpods") || lowercased.contains("mac mini") ||
            lowercased.contains("динамики") || lowercased.contains("микрофон") || lowercased.contains("speakers") ||
            lowercased.contains("microphone") || lowercased.contains("iphone") {
            return "Apple Inc."
        }
        if lowercased.contains("hoco") { return "HOCO" }
        if lowercased.contains("edifier") { return "EDIFIER" }
        if lowercased.contains("sony") { return "SONY" }
        if lowercased.contains("jbl") { return "JBL" }
        if lowercased.contains("bose") { return "BOSE" }
        if lowercased.contains("logitech") || lowercased.contains("c920") { return "Logitech" }
        
        // Last resort before "Unknown": whatever the driver reports to CoreAudio.
        if let manufacturer = device?.manufacturer, !manufacturer.isEmpty {
            return manufacturer
        }
        return NSLocalizedString("unknown", comment: "Unknown manufacturer")
    }
}

// MARK: - Helpers Outside Structure
struct MenuHoverModifier: ViewModifier {
    @State private var isHovered = false
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered
                          ? Color.accentColor.opacity(0.5)
                          : Color(NSColor.separatorColor).opacity(0))
                    .cornerRadius(10)
            )
            .onHover { h in withAnimation(.linear(duration: 0.25)) { isHovered = h } }
    }
}

