import Foundation
import CoreAudio
import AVFoundation

// MARK: - Audio Info Model

/// Description of the current output device / audio codec. Fields are empty when unknown.
/// The *Hex fields hold the raw IDs ("0xVVVV:0xDDDD") shown next to the names.
struct AudioInfo {
    let codecName: String
    let vendorName: String
    let deviceName: String
    let layoutId: String
    let driver: String
    let codecHex: String
    let vendorHex: String
    let deviceHex: String
}

// MARK: - HCAudio Collector

/// Identifies the active audio hardware. Most of the logic targets Hackintosh setups,
/// where the interesting data is the HDA codec, the layout-id and the audio driver
/// (AppleALC, SimpleHDA, HDAUniversal, VoodooHDA); real Macs fall back to system_profiler.
final class HCAudio: @unchecked Sendable {
    static let shared = HCAudio()
    private let runCommand: (String) -> String
    
    private convenience init() {
        self.init(runCommand: run)
    }
    
    /// `runCommand` can be injected (e.g. in tests) to feed canned ioreg/system_profiler output.
    init(runCommand: @escaping (String) -> String) {
        self.runCommand = runCommand
    }
    
    func getAudioInfo() -> AudioInfo {
        computeAudioInfo()
    }
    
    // MARK: - Compute
    
    /// Detection order matters: the current default output device wins (AirPlay, Bluetooth,
    /// USB, HDMI/DisplayPort); otherwise the onboard HDA controller is inspected, trying each
    /// Hackintosh audio driver in turn, and finally system_profiler.
    private func computeAudioInfo() -> AudioInfo {
        if isDefaultOutputAirPlay() {
            return AudioInfo(
                codecName: "AirPlay",
                vendorName: "Apple Inc.",
                deviceName: "",
                layoutId: "",
                driver: "AirPlay",
                codecHex: "",
                vendorHex: "",
                deviceHex: ""
            )
        }
        if let bluetoothInfo = computeBluetoothAudioInfo() { return bluetoothInfo }
        if let usbInfo = computeUSBAudioInfo() { return usbInfo }
        if let hdmiInfo = computeHDMIAudioInfo() { return hdmiInfo }
        
        let codecOutput = runCommand("ioreg -l -r -c IOHDACodecDevice -w 0 2>/dev/null")
        
        // ACPI names the HD Audio controller differently depending on the board/firmware.
        let nodeNames = ["HDEF", "HDAS", "ALZA", "AZAL"]
        var pciOutput = ""
        for name in nodeNames {
            let out = runCommand("ioreg -l -r -n \(name) -w 0 2>/dev/null")
            if !out.isEmpty {
                pciOutput = out
                break
            }
        }
        if pciOutput.isEmpty {
            pciOutput = runCommand("ioreg -l -r -c AppleHDAController -w 0 2>/dev/null")
        }
        
        let layoutId = parseLayoutId(from: pciOutput)
        let (pciVendor, pciDevice) = parsePciIds(from: pciOutput)
        let (deviceName, deviceHex) = lookupPciDeviceName(vendorId: pciVendor, deviceId: pciDevice)
        
        // AppleALC / SimpleHDA
        if !codecOutput.isEmpty {
            // IOHDACodecVendorID packs the vendor in the high 16 bits and the codec model in the low 16.
            let vendorIdInt = parseVendorId(from: codecOutput)
            let (codecName, codecHex) = vendorIdInt > 0 ? lookupCodecName(vendorId: vendorIdInt) : ("", "")
            let (vendorName, vendorHex) = vendorIdInt > 0 ? lookupAudioVendorName(vendorCode: (vendorIdInt >> 16) & 0xFFFF) : ("", "")
            
            if codecName.isEmpty, vendorName.isEmpty, layoutId.isEmpty, deviceName.isEmpty {
                return computeAudioInfoFromSystemProfiler()
            }
            
            let simpleHDAOutput = runCommand("ioreg -p IOService -r -c SimpleHDA -d 1 -w 0 2>/dev/null")
            return AudioInfo(
                codecName: codecName,
                vendorName: vendorName,
                deviceName: deviceName,
                layoutId: layoutId,
                driver: simpleHDAOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AppleALC" : "SimpleHDA",
                codecHex: codecHex,
                vendorHex: vendorHex,
                deviceHex: deviceHex
            )
        }
        // HDAUniversal
        let hdaUniversalOutput = runCommand("ioreg -p IOService -r -w 0 -l -n HDAUniversalDevice 2>/dev/null")
        if !hdaUniversalOutput.isEmpty {
            let q = "\u{22}"
            let hdaUniversalLayoutId = parseHDAUniversalEffectiveLayoutId(from: hdaUniversalOutput)
            let effectiveLayoutId = hdaUniversalLayoutId.isEmpty ? layoutId : hdaUniversalLayoutId
            var hdaCodecName = "HDAUniversal"
            var hdaVendorName = ""
            var hdaVendorHex = ""
            var hdaCodecHex = ""
            let shortNameKey = "\(q)IOAudioDeviceShortName\(q)"
            let codecIdKey = "\(q)HDAUniversalEffectiveCodecID\(q)"
            for line in hdaUniversalOutput.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if hdaCodecName == "HDAUniversal", let keyRange = trimmed.range(of: shortNameKey) {
                    let prefix = trimmed[..<keyRange.lowerBound]
                    // Only take the property when it belongs to the top node (prefix is just
                    // ioreg tree-drawing characters), not to a nested child.
                    if prefix.allSatisfy({ $0 == "|" || $0 == "+" || $0 == "-" || $0 == "o" || $0 == " " || $0 == "\t" }),
                       let eqRange = trimmed.range(of: "=") {
                        let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: q))
                        let value = trimmed[eqRange.upperBound...].trimmingCharacters(in: trimSet)
                        if !value.isEmpty { hdaCodecName = value }
                    }
                }
                if trimmed.contains(codecIdKey), let eqRange = trimmed.range(of: "=") {
                    let valueStr = trimmed[eqRange.upperBound...].trimmingCharacters(in: .whitespaces)
                    let codecId: UInt32? = valueStr.lowercased().hasPrefix("0x") ? UInt32(valueStr.dropFirst(2), radix: 16) : UInt32(valueStr)
                    if let id = codecId, id > 0 {
                        let vendorCode = (id >> 16) & 0xFFFF
                        let (vName, vHex) = lookupAudioVendorName(vendorCode: vendorCode)
                        hdaVendorName = vName
                        hdaVendorHex = vHex
                        let (_, cHex) = lookupCodecName(vendorId: id)
                        hdaCodecHex = cHex
                    }
                }
            }
            return AudioInfo(
                codecName: hdaCodecName,
                vendorName: hdaVendorName,
                deviceName: deviceName,
                layoutId: effectiveLayoutId,
                driver: "HDAUniversal",
                codecHex: hdaCodecHex,
                vendorHex: hdaVendorHex,
                deviceHex: deviceHex
            )
        }
        
        // VoodooHDA
        let voodooOutput = runCommand("ioreg -l -r -c VoodooHDADevice -w 0 2>/dev/null")
        if !voodooOutput.isEmpty {
            // VoodooHDA does not publish the codec ID in the IORegistry; its `getdump` tool does.
            if let getdumpExec = getdumpPath() {
                let dumpOutput = runCommand("\(getdumpExec) 2>/dev/null")
                let vendorIdInt = parseGetdumpCodecId(from: dumpOutput)
                if vendorIdInt > 0 {
                    let (codecName, codecHex) = lookupCodecName(vendorId: vendorIdInt)
                    let (vendorName, vendorHex) = lookupAudioVendorName(vendorCode: (vendorIdInt >> 16) & 0xFFFF)
                    return AudioInfo(
                        codecName: codecName,
                        vendorName: vendorName,
                        deviceName: deviceName,
                        layoutId: layoutId,
                        driver: "VoodooHDA",
                        codecHex: codecHex,
                        vendorHex: vendorHex,
                        deviceHex: deviceHex
                    )
                }
            }
            return emptyAudioInfo
        }
        
        // Real Macs & Apple Silicon fallback
        if layoutId.isEmpty, deviceName.isEmpty {
            return computeAudioInfoFromSystemProfiler()
        }
        
        return emptyAudioInfo
    }
    // MARK: - getdump Helpers
    
    private func getdumpPath() -> String? {
        let knownPaths = ["/usr/local/bin/getdump", "/opt/local/bin/getdump"]
        for path in knownPaths {
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        let whichResult = runCommand("which getdump 2>/dev/null").trimmingCharacters(in: .whitespacesAndNewlines)
        return whichResult.isEmpty ? nil : whichResult
    }
    
    private func parseGetdumpCodecId(from output: String) -> UInt32 {
        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("HDA Codec ID:") else { continue }
            let valueStr = String(t.dropFirst("HDA Codec ID:".count)).trimmingCharacters(in: .whitespaces)
            if valueStr.lowercased().hasPrefix("0x") {
                if let value = UInt32(valueStr.dropFirst(2), radix: 16) { return value }
            } else if let value = UInt32(valueStr) {
                return value
            }
        }
        return 0
    }
    
    // MARK: - System Profiler Devices (USB / HDMI / Bluetooth / Built-in)
    
    /// Parses the indented text output of `system_profiler SPAudioDataType` into
    /// (device name, properties). A device header is a line indented 6+ spaces ending with ":".
    private func parseSystemProfilerDevices() -> [(name: String, props: [String: String])] {
        let output = runCommand("system_profiler SPAudioDataType 2>/dev/null")
        guard !output.isEmpty else { return [] }
        
        var devices: [(name: String, props: [String: String])] = []
        var currentName = ""
        var props: [String: String] = [:]
        
        for line in output.components(separatedBy: .newlines) {
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            
            if leadingSpaces >= 6, trimmed.hasSuffix(":"), !trimmed.contains(": ") {
                if !currentName.isEmpty { devices.append((currentName, props)) }
                currentName = String(trimmed.dropLast())
                props = [:]
            } else if !currentName.isEmpty, let colonRange = trimmed.range(of: ": ") {
                let key = String(trimmed[trimmed.startIndex..<colonRange.lowerBound])
                let value = String(trimmed[colonRange.upperBound...])
                props[key] = value
            }
        }
        if !currentName.isEmpty { devices.append((currentName, props)) }
        return devices
    }
    
    private func computeUSBAudioInfo() -> AudioInfo? {
        for (name, props) in parseSystemProfilerDevices() {
            let isDefault = (props["Default Output Device"] ?? "").lowercased() == "yes"
            let transport = (props["Transport"] ?? "").trimmingCharacters(in: .whitespaces)
            guard isDefault, transport.lowercased() == "usb" else { continue }
            
            let manufacturer = (props["Manufacturer"] ?? "").trimmingCharacters(in: .whitespaces)
            let outputSource = (props["Output Source"] ?? "").trimmingCharacters(in: .whitespaces)
            let outputName = outputSource.isEmpty ? name : outputSource
            
            // eqMac is a virtual USB-like equalizer device: report the real codec behind it instead.
            if name.localizedCaseInsensitiveContains("eqmac") || outputName.localizedCaseInsensitiveContains("eqmac") || manufacturer.localizedCaseInsensitiveContains("bitgapp") {
                return computeEqMacAudioInfo(deviceName: outputName, manufacturer: manufacturer)
            }
            return AudioInfo(codecName: name, vendorName: manufacturer, deviceName: "", layoutId: "", driver: "USB", codecHex: "", vendorHex: "", deviceHex: "")
        }
        return nil
    }
    
    private func computeEqMacAudioInfo(deviceName: String, manufacturer: String) -> AudioInfo {
        let codecOutput = runCommand("ioreg -l -r -c IOHDACodecDevice -w 0 2>/dev/null")
        let codecId = parseVendorId(from: codecOutput)
        let (codecName, codecHex) = codecId > 0 ? lookupCodecName(vendorId: codecId) : ("", "")
        
        var layoutId = parseLayoutId(from: codecOutput)
        if layoutId.isEmpty {
            for name in ["HDEF", "HDAS", "ALZA", "AZAL"] {
                let controllerOutput = runCommand("ioreg -l -r -n \(name) -w 0 2>/dev/null")
                if !controllerOutput.isEmpty {
                    layoutId = parseLayoutId(from: controllerOutput)
                    if !layoutId.isEmpty { break }
                }
            }
        }
        return AudioInfo(codecName: codecName, vendorName: manufacturer, deviceName: deviceName, layoutId: layoutId, driver: "eqMac", codecHex: codecHex, vendorHex: "", deviceHex: "")
    }
    
    private func computeHDMIAudioInfo() -> AudioInfo? {
        for (name, props) in parseSystemProfilerDevices() {
            let isDefault = (props["Default Output Device"] ?? "").lowercased() == "yes"
            let transportLower = (props["Transport"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            guard isDefault, transportLower == "hdmi" || transportLower == "displayport" else { continue }
            
            let outputSource = (props["Output Source"] ?? "").trimmingCharacters(in: .whitespaces)
            let productName = (outputSource.isEmpty || outputSource.lowercased() == "default") ? name : outputSource
            let driverName = transportLower == "displayport" ? "DisplayPort" : "HDMI"
            
            return AudioInfo(
                codecName: productName,
                vendorName: HCGPU.shared.getGPU(),
                deviceName: "",
                layoutId: "",
                driver: driverName,
                codecHex: "",
                vendorHex: "",
                deviceHex: ""
            )
        }
        return nil
    }
    
    private func computeBluetoothAudioInfo() -> AudioInfo? {
        for (name, props) in parseSystemProfilerDevices() {
            let isDefault = (props["Default Output Device"] ?? "").lowercased() == "yes"
            let transport = (props["Transport"] ?? "").trimmingCharacters(in: .whitespaces)
            guard isDefault, transport.lowercased() == "bluetooth" else { continue }
            
            let manufacturer = (props["Manufacturer"] ?? "").trimmingCharacters(in: .whitespaces)
            let finalManufacturer = manufacturer.isEmpty ? "Wireless Audio Protocol" : manufacturer
            return AudioInfo(codecName: name, vendorName: finalManufacturer, deviceName: "Bluetooth Interface", layoutId: "—", driver: "Bluetooth", codecHex: "", vendorHex: "", deviceHex: "")
        }
        return nil
    }
    
    private func computeAudioInfoFromSystemProfiler() -> AudioInfo {
        for (name, props) in parseSystemProfilerDevices() {
            let isDefault = (props["Default Output Device"] ?? "").lowercased() == "yes"
            guard isDefault else { continue }
            
            let transport = (props["Transport"] ?? "Built-in").trimmingCharacters(in: .whitespaces)
            let manufacturer = (props["Manufacturer"] ?? "").trimmingCharacters(in: .whitespaces)
            let outputSource = (props["Output Source"] ?? "").trimmingCharacters(in: .whitespaces)
            
            let isAirPlay = transport.lowercased() == "airplay"
            var finalName = (outputSource.isEmpty || outputSource.lowercased() == "default" || outputSource.lowercased() == "airplay") ? name : outputSource
            
            if isAirPlay, finalName.lowercased() == "airplay" {
                let airplayName = getDefaultOutputCoreAudioName()
                if !airplayName.isEmpty { finalName = airplayName }
            }
            let finalVendor = manufacturer.isEmpty ? "Apple Inc." : manufacturer
            
            return AudioInfo(
                codecName: finalName,
                vendorName: finalVendor,
                deviceName: isAirPlay ? "" : name,
                layoutId: "",
                driver: transport.isEmpty ? "Built-in" : transport,
                codecHex: "",
                vendorHex: "",
                deviceHex: ""
            )
        }
        return emptyAudioInfo
    }
    
    private func getDefaultOutputCoreAudioName() -> String {
        let out = runCommand("defaults read com.apple.airplay 2>/dev/null | grep -iE 'name|device' | head -n 5")
        if let line = out.components(separatedBy: .newlines).first(where: { $0.contains("=") }),
           let eq = line.range(of: "=") {
            let q = "\u{22}"
            let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\(q);"))
            let val = String(line[eq.upperBound...]).trimmingCharacters(in: trimSet)
            if !val.isEmpty, val.lowercased() != "airplay" {
                return val
            }
        }
        return ""
    }
    
    private func isDefaultOutputAirPlay() -> Bool {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return false }

        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &tAddress, 0, nil, &tSize, &transport) == noErr {
            if transport == kAudioDeviceTransportTypeAirPlay { return true }
        }

        // In case an AirPlay TV shows up as a Virtual transport named "AirPlay"
        var cfName: Unmanaged<CFString>?
        var nSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &nAddress, 0, nil, &nSize, &cfName) == noErr,
           let devName = cfName?.takeRetainedValue() as String? {
            return devName.lowercased().contains("airplay")
        }
        return false
    }

    private var emptyAudioInfo: AudioInfo {
        AudioInfo(codecName: "", vendorName: "", deviceName: "", layoutId: "", driver: "", codecHex: "", vendorHex: "", deviceHex: "")
    }
    
    // MARK: - Parsers & Lookups
    
    private func parseVendorId(from output: String) -> UInt32 {
        let q = "\u{22}"
        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.contains("\(q)IOHDACodecVendorID\(q)"), let eqRange = t.range(of: "=") else { continue }
            let valueStr = String(t[eqRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if let value = UInt32(valueStr) { return value }
        }
        return 0
    }
    
    /// AppleALC layout ID. "alc-layout-id" (if set) overrides "layout-id". Data properties
    /// are read from the first byte of the hex blob, e.g. <0b000000> -> 11.
    private func parseLayoutId(from output: String) -> String {
        if let id = parseLayoutIdForKey("alc-layout-id", from: output), !id.isEmpty { return id }
        return parseLayoutIdForKey("layout-id", from: output) ?? ""
    }
    
    private func parseLayoutIdForKey(_ key: String, from output: String) -> String? {
        let q = "\u{22}"
        let searchKey = "\(q)\(key)\(q)"
        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let keyRange = t.range(of: searchKey) else { continue }
            let property = t[keyRange.upperBound...]
            guard let eqRange = property.range(of: "=") else { continue }
            let value = property[eqRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if let open = value.firstIndex(of: "<"), let close = value.firstIndex(of: ">"), close > open {
                let hex = String(value[value.index(after: open)..<close])
                if hex.count >= 2, let byte = UInt32(String(hex.prefix(2)), radix: 16), byte > 0 { return "\(byte)" }
            }
            let digits = value.prefix(while: { $0.isNumber })
            if let id = UInt32(String(digits)), id > 0 { return "\(id)" }
        }
        return nil
    }
    
    private func parseHDAUniversalEffectiveLayoutId(from output: String) -> String {
        let q = "\u{22}"
        let key = "\(q)HDAUniversalEffectiveLayoutID\(q)"
        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.contains(key), let eqRange = t.range(of: "=") else { continue }
            let rawValue = String(t[eqRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if let value = UInt32(rawValue), value > 0 { return "\(value)" }
        }
        return ""
    }
    
    private func parsePciIds(from output: String) -> (UInt32, UInt32) {
        let q = "\u{22}"
        var vendorId: UInt32 = 0
        var deviceId: UInt32 = 0
        for line in output.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.contains("\(q)vendor-id\(q)"), let v = parseLeUInt16DataProp(t) { vendorId = v }
            else if t.contains("\(q)device-id\(q)"), let d = parseLeUInt16DataProp(t) { deviceId = d }
        }
        return (vendorId, deviceId)
    }
    
    /// Reads a little-endian 16-bit value from an ioreg data blob such as <8680> -> 0x8086.
    private func parseLeUInt16DataProp(_ line: String) -> UInt32? {
        guard let open = line.firstIndex(of: "<"), let close = line.firstIndex(of: ">"), close > open else { return nil }
        let hex = String(line[line.index(after: open)..<close])
        guard hex.count >= 4, let byte0 = UInt32(String(hex.prefix(2)), radix: 16), let byte1 = UInt32(String(hex.dropFirst(2).prefix(2)), radix: 16) else { return nil }
        return byte0 | (byte1 << 8)
    }
    
    private func lookupCodecName(vendorId: UInt32) -> (name: String, hex: String) {
        let vendor = (vendorId >> 16) & 0xFFFF
        let model = vendorId & 0xFFFF
        let hex = String(format: "0x%04X:0x%04X", vendor, model)
        switch vendor {
        case 0x10EC: return model == 0x1220 ? ("Realtek ALC 1220", hex) : ("Realtek ALC\(String(format: "%X", model))", hex)
        case 0x8086: return ("Intel \(String(format: "0x%04X", model))", hex)
        case 0x10DE: return ("NVIDIA \(String(format: "0x%04X", model))", hex)
        case 0x1002: return ("AMD \(String(format: "0x%04X", model))", hex)
        case 0x1106: return ("VIA \(String(format: "0x%04X", model))", hex)
        case 0x14F1: return ("Conexant \(String(format: "0x%04X", model))", hex)
        case 0x1013: return model == 0x4206 ? ("Cirrus Logic CS4206", hex) : ("Cirrus Logic \(String(format: "%X", model))", hex)
        case 0x111D: return ("IDT \(String(format: "0x%04X", model))", hex)
        case 0x11D4: return ("Analog Devices \(String(format: "0x%04X", model))", hex)
        default: return (String(format: "0x%04X:0x%04X", vendor, model), "")
        }
    }
    
    private func lookupAudioVendorName(vendorCode: UInt32) -> (name: String, hex: String) {
        let hex = String(format: "0x%04X", vendorCode)
        switch vendorCode {
        case 0x10EC: return ("Realtek Semiconductor Co., Ltd.", hex)
        case 0x8086: return ("Intel Corporation", hex)
        case 0x10DE: return ("NVIDIA Corporation", hex)
        case 0x1002: return ("Advanced Micro Devices, Inc.", hex)
        case 0x1106: return ("VIA Technologies, Inc.", hex)
        case 0x14F1: return ("Conexant Systems, LLC", hex)
        case 0x1013: return ("Cirrus Logic, Inc.", hex)
        case 0x111D: return ("IDT", hex)
        case 0x11D4: return ("Analog Devices, Inc.", hex)
        default: return (String(format: "0x%04X", vendorCode), "")
        }
    }
    
    private func lookupPciDeviceName(vendorId: UInt32, deviceId: UInt32) -> (name: String, hex: String) {
        guard vendorId > 0 || deviceId > 0 else { return ("", "") }
        let hex = String(format: "0x%04X:0x%04X", vendorId, deviceId)
        let deviceDesc: String? = switch (vendorId, deviceId) {
        case (0x8086, 0x27D8): "NM10/ICH7 HD Audio"
        case (0x8086, 0x284B): "82801H (ICH8) HD Audio"
        case (0x8086, 0x293E), (0x8086, 0x293F): "82801I (ICH9) HD Audio"
        case (0x8086, 0x3B56), (0x8086, 0x3B57): "5 Series/3400 Series PCH HD Audio"
        case (0x8086, 0x1C20): "6 Series/C200 Series PCH HD Audio"
        case (0x8086, 0x1D20): "C600/X79 Series PCH HD Audio"
        case (0x8086, 0x1E20): "7 Series/C210 Series PCH HD Audio"
        case (0x8086, 0x8C20), (0x8086, 0x8C21): "8 Series/C220 Series PCH HD Audio"
        case (0x8086, 0x8CA0): "9 Series PCH HD Audio"
        case (0x8086, 0x8D20): "C610/X99 Series PCH HD Audio"
        case (0x8086, 0x9C20), (0x8086, 0x9C21): "8 Series HD Audio"
        case (0x8086, 0x9CA0): "Wildcat Point-LP HD Audio"
        case (0x8086, 0x9D70): "Sunrise Point HD Audio"
        case (0x8086, 0x9D71): "Sunrise Point-LP HD Audio"
        case (0x8086, 0xA170): "100 Series/C230 Series PCH HD Audio"
        case (0x8086, 0xA171): "CM238 PCH HD Audio"
        case (0x8086, 0xA1F0): "Lewisburg PCH HD Audio"
        case (0x8086, 0xA2F0): "200 Series PCH HD Audio"
        case (0x8086, 0xA348): "Cannon Lake PCH cAVS"
        case (0x8086, 0x9DC8): "Cannon Point-LP HD Audio"
        case (0x8086, 0x02C8): "Comet Lake PCH-LP cAVS"
        case (0x8086, 0x06C8): "Comet Lake PCH cAVS"
        case (0x8086, 0x0043): "Comet Lake-H PCH cAVS"
        case (0x8086, 0x34C8): "Ice Lake-LP HD Audio"
        case (0x8086, 0xA0C8): "Tiger Lake-LP Smart Sound Technology"
        case (0x8086, 0x43C8): "Tiger Lake-H HD Audio"
        case (0x8086, 0x4B55): "Elkhart Lake HD Audio"
        case (0x8086, 0x4DC8): "Jasper Lake HD Audio"
        case (0x8086, 0x51C8): "Alder Lake PCH-H HD Audio"
        case (0x8086, 0x51C9): "Alder Lake-N PCH HD Audio"
        case (0x8086, 0x54C8): "Alder Lake-P/M HD Audio"
        case (0x8086, 0x7A50): "Raptor Lake-S/HX cAVS"
        case (0x8086, 0x51CA): "Raptor Lake-P HD Audio"
        case (0x8086, 0x7AD0): "Alder Lake PCH-P HD Audio"
        case (0x8086, 0x7E28): "Meteor Lake-P HD Audio"
        case (0x8086, 0xF0C8): "500 Series PCH High Definition"
        case (0x10DE, _) where deviceId >= 0x0BE2 && deviceId <= 0x0BEF: "GT 2xx HDMI Audio"
        case (0x10DE, _): "HD Audio Controller"
        case (0x1002, 0x1308): "FCH HD Audio"
        case (0x1002, 0x157A): "Bristol Ridge HD Audio"
        case (0x1002, 0x15DE): "Raven/Raven2 HD Audio"
        case (0x1002, 0x1637): "Renoir Radeon HD Audio"
        case (0x1002, 0x1638): "Cezanne Radeon HD Audio"
        case (0x1002, _): "HD Audio Controller"
        default: nil
        }
        let vendorName = switch vendorId {
        case 0x8086: "Intel"
        case 0x10DE: "NVIDIA"
        case 0x1002: "AMD"
        default: String(format: "0x%04X", vendorId)
        }
        if let desc = deviceDesc { return ("\(vendorName) \(desc)", hex) }
        return ("\(vendorName) \(String(format: "0x%04X", deviceId))", hex)
    }
}

