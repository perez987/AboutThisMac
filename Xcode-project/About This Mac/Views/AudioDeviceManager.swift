//
//  AudioDeviceManager.swift
//  About This Mac
//
//  Created by iTGemini on 14.09.2026.
//

import Foundation
import CoreAudio
import AVFoundation

/// Thread-safe storage shared between the real-time CoreAudio IO callback (which runs on
/// its own audio thread) and the main thread that draws the input level meter.
final class AtomicLevelContainer: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Float = 0.0
    private var _isInputActive: Bool = false
    private var lastUpdateTime: CFAbsoluteTime = 0.0
    
    var value: Float {
        get {
            lock.lock(); defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock(); defer { lock.unlock() }
            _value = newValue
        }
    }
    
    var isInputActive: Bool {
        get {
            lock.lock(); defer { lock.unlock() }
            return _isInputActive
        }
        set {
            lock.lock(); defer { lock.unlock() }
            _isInputActive = newValue
        }
    }
    
    /// Returns false at most every ~33 ms (≈30 fps), so the UI is not flooded with updates.
    func shouldThrottle() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let currentTime = CFAbsoluteTimeGetCurrent()
        if currentTime - lastUpdateTime >= 0.033 {
            lastUpdateTime = currentTime
            return false
        }
        return true
    }
}

// MARK: - Global Audio Callback (C-API)

/// CoreAudio IO proc for the selected input device. Computes the peak level of the incoming
/// buffer (first 512 samples per channel). Samples are read as Float32 and, if that yields
/// nothing, as Int32. Runs on the real-time audio thread: no allocations or locks besides
/// the tiny AtomicLevelContainer.
private func audioDeviceIOCallback(
    inDevice: AudioObjectID,
    inNow: UnsafePointer<AudioTimeStamp>,
    inInputData: UnsafePointer<AudioBufferList>,
    inInputTime: UnsafePointer<AudioTimeStamp>,
    outOutputData: UnsafeMutablePointer<AudioBufferList>,
    outOutputTime: UnsafePointer<AudioTimeStamp>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData = inClientData else { return noErr }
    
    let manager = Unmanaged<AudioDeviceManager>.fromOpaque(clientData).takeUnretainedValue()

    guard manager.sharedLevelContainer.isInputActive else { return noErr }
    
    let numBuffers = Int(inInputData.pointee.mNumberBuffers)
    guard numBuffers > 0 else { return noErr }
    
    var maxPeak: Float = 0.0
    
    withUnsafePointer(to: inInputData.pointee.mBuffers) { buffersBufferPtr in
        for i in 0..<numBuffers {
            let buffer = buffersBufferPtr[i]
            guard let mData = buffer.mData else { continue }
            let byteSize = Int(buffer.mDataByteSize)
            guard byteSize > 0 else { continue }
            
            let samplesCountFloat = byteSize / MemoryLayout<Float32>.size
            if samplesCountFloat > 0 {
                let samples = mData.assumingMemoryBound(to: Float32.self)
                var localMax: Float = 0.0
                for j in 0..<min(samplesCountFloat, 512) {
                    let sample = abs(samples[j])
                    if !sample.isNaN && !sample.isInfinite && sample > localMax {
                        localMax = sample
                    }
                }
                if localMax > maxPeak { maxPeak = localMax }
            }

            let samplesCountInt32 = byteSize / MemoryLayout<Int32>.size
            if maxPeak == 0.0 && samplesCountInt32 > 0 {
                let samples = mData.assumingMemoryBound(to: Int32.self)
                var localMax: Float = 0.0
                for j in 0..<min(samplesCountInt32, 512) {
                    let sample = Float(abs(samples[j])) / Float(Int32.max)
                    if !sample.isNaN && !sample.isInfinite && sample > localMax {
                        localMax = sample
                    }
                }
                if localMax > maxPeak { maxPeak = localMax }
            }
        }
    }
    
    manager.sharedLevelContainer.value = maxPeak
    
    if !manager.sharedLevelContainer.shouldThrottle() {
        DispatchQueue.main.async { [weak manager] in
            guard let manager = manager else { return }
            manager.inputLevel = maxPeak
        }
    }
    
    return noErr
}

// MARK: - Audio Device Model

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let name: String
    let isInput: Bool
    let isOutput: Bool
    /// Language-independent transport identifier: "Built-in", "USB", "Bluetooth", "HDMI",
    /// "DisplayPort", "Thunderbolt", "AirPlay", "Virtual", or "" when unknown.
    let transportType: String
    /// Manufacturer as reported by CoreAudio (may be empty).
    var manufacturer: String = ""
}

// MARK: - Audio Device Manager

/// Lists the CoreAudio input/output devices, keeps the selection and volume in sync with
/// macOS (changes go both ways) and drives the microphone level meter of the Input tab.
@MainActor
class AudioDeviceManager: ObservableObject {
    @Published var outputDevices: [AudioDevice] = []
    @Published var inputDevices: [AudioDevice] = []
    
    // Set while copying values *from* macOS, so the didSet observers below don't write
    // them straight back to the system.
    private var isUpdatingFromSystem = false
    
    @Published var inputLevel: Float = 0.0
    @Published var isInputTabActive: Bool = false {
        didSet {
            sharedLevelContainer.isInputActive = isInputTabActive
        }
    }
    
    private var captureTask: Task<Void, Never>?
    nonisolated let sharedLevelContainer = AtomicLevelContainer()
    
    private var activeIOProcID: AudioDeviceIOProcID?
    private var monitoredDeviceID: AudioObjectID = 0
    private var levelTimer: Timer?
    
    // MARK: - Selected Devices
    
    @Published var selectedOutputDeviceID: AudioObjectID = 0 {
        didSet {
            guard !isUpdatingFromSystem else { return }
            if selectedOutputDeviceID != 0 && selectedOutputDeviceID != getActiveDeviceID(isInput: false) {
                setActiveDevice(selectedOutputDeviceID, isInput: false)
            }
            updateVolumeFromSystem(isInput: false)
        }
    }
    
    @Published var selectedInputDeviceID: AudioObjectID = 0 {
        didSet {
            guard !isUpdatingFromSystem else { return }
            if selectedInputDeviceID != 0 && selectedInputDeviceID != getActiveDeviceID(isInput: true) {
                setActiveDevice(selectedInputDeviceID, isInput: true)
            }
            updateVolumeFromSystem(isInput: true)
            
            Task {
                startAudioCapture(for: selectedInputDeviceID)
            }
        }
    }
    
    // MARK: - Volumes
    
    @Published var outputVolume: Float = 0.0 {
        didSet {
            guard !isUpdatingFromSystem, selectedOutputDeviceID != 0 else { return }
            let currentSysVol = getVolume(for: selectedOutputDeviceID, isInput: false)
            if abs(outputVolume - currentSysVol) > 0.001 {
                setVolume(outputVolume, for: selectedOutputDeviceID, isInput: false)
            }
        }
    }
    
    @Published var inputVolume: Float = 0.0 {
        didSet {
            guard !isUpdatingFromSystem, selectedInputDeviceID != 0 else { return }
            let currentSysVol = getVolume(for: selectedInputDeviceID, isInput: true)
            if abs(inputVolume - currentSysVol) > 0.001 {
                setVolume(inputVolume, for: selectedInputDeviceID, isInput: true)
            }
        }
    }
    
    // MARK: - Initialization
    
    init() {
        sharedLevelContainer.value = 0.0
        sharedLevelContainer.isInputActive = false
        updateDevices()
        
        isUpdatingFromSystem = true
        let defaultOutputID = getActiveDeviceID(isInput: false) ?? 0
        selectedOutputDeviceID = defaultOutputID != 0 ? defaultOutputID : (outputDevices.first?.id ?? 0)
        
        let defaultInputID = getActiveDeviceID(isInput: true) ?? 0
        selectedInputDeviceID = defaultInputID != 0 ? defaultInputID : (inputDevices.first?.id ?? 0)
        isUpdatingFromSystem = false
        
        updateVolumeFromSystem(isInput: false)
        updateVolumeFromSystem(isInput: true)
        setupSystemListeners()
        
        if selectedInputDeviceID != 0 {
            startAudioCapture(for: selectedInputDeviceID)
        }
    }
    
    deinit {
        captureTask?.cancel()

        let procID = activeIOProcID
        let deviceID = monitoredDeviceID
        if let procID = procID, deviceID != 0 {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
    }
    
    
    // MARK: - Audio Capture Control
    
    private func startAudioCapture(for deviceID: AudioObjectID) {
        captureTask?.cancel()
        
        captureTask = Task {
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            if status == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                guard granted else {
                    print("Microphone access denied by the user.")
                    return
                }
            } else if status == .denied || status == .restricted {
                print("Microphone access is denied in Mac System Settings.")
                return
            }
            stopAudioCapture()
            guard deviceID != 0 else { return }
            
            monitoredDeviceID = deviceID
            sharedLevelContainer.value = 0.0
            
            let info = Unmanaged.passUnretained(self).toOpaque()
            var procID: AudioDeviceIOProcID?
            _ = AudioDeviceCreateIOProcID(deviceID, audioDeviceIOCallback, info, &procID)
            
            activeIOProcID = procID
            if let validProcID = procID, self.isInputTabActive {
                AudioDeviceStart(deviceID, validProcID)

                startUIUpdateTask()
            }
        }
    }
    
    /// Extracted into a separate method so that the UI update timer can be triggered both when the device changes and when the "Input" tab is selected.
    private func startUIUpdateTask() {
        captureTask?.cancel()
        
        captureTask = Task { @MainActor in
            while !Task.isCancelled {
                let rawValue = self.sharedLevelContainer.value
                // Peak meter behaviour: rise instantly, fall smoothly (exponential decay).
                if rawValue >= self.inputLevel {
                    self.inputLevel = rawValue
                } else {
                    self.inputLevel = self.inputLevel * 0.85 + rawValue * 0.15
                }
                
                if self.inputLevel < 0.01 {
                    self.inputLevel = 0.0
                }
                
                try? await Task.sleep(nanoseconds: 33_333_333)
            }
        }
    }
    
    private func stopAudioCapture() {
        captureTask?.cancel()
        captureTask = nil
        
        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStop(monitoredDeviceID, procID)
            AudioDeviceDestroyIOProcID(monitoredDeviceID, procID)
        }
        
        activeIOProcID = nil
        monitoredDeviceID = 0
        inputLevel = 0.0
        sharedLevelContainer.value = 0.0
    }
    
    // MARK: - Interface Actions (Interface button controls)

    func activateInputTab() {
        guard !isInputTabActive else { return }
        isInputTabActive = true

        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStart(monitoredDeviceID, procID)
            startUIUpdateTask()
        } else if selectedInputDeviceID != 0 {
            startAudioCapture(for: selectedInputDeviceID)
        }
    }
    
    /// Called from SwiftUI when leaving the "Input" tab (e.g. switching to the "Output" tab):
    /// stops the microphone level meter.
    func deactivateInputTab() {
        guard isInputTabActive else { return }
        isInputTabActive = false
        captureTask?.cancel()
        captureTask = nil
        inputLevel = 0.0
        sharedLevelContainer.value = 0.0

        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStop(monitoredDeviceID, procID)
        }
    }
    
    // MARK: - Public Device Management
    
    func updateDevices() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize)
        guard status == noErr && dataSize > 0 else { return }
        
        let deviceCount = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var deviceIDs = [AudioObjectID](repeating: 0, count: deviceCount)
        
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceIDs)
        guard status == noErr else { return }
        
        var outputs: [AudioDevice] = []
        var inputs: [AudioDevice] = []
        
        for id in deviceIDs {
            var testAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var testSize: UInt32 = 0
            let testStatus = AudioObjectGetPropertyDataSize(id, &testAddress, 0, nil, &testSize)
            guard testStatus == noErr else { continue }
            
            let name = getDeviceName(id)
            let transport = getDeviceTransportType(id)
            let manufacturer = getDeviceManufacturer(id)
            
            let hasInputStreams = hasStreams(id, isInput: true)
            let hasOutputStreams = hasStreams(id, isInput: false)
            
            if hasOutputStreams {
                outputs.append(AudioDevice(id: id, name: name, isInput: false, isOutput: true, transportType: transport, manufacturer: manufacturer))
            }
            if hasInputStreams {
                inputs.append(AudioDevice(id: id, name: name, isInput: true, isOutput: false, transportType: transport, manufacturer: manufacturer))
            }
        }
        
        self.outputDevices = outputs
        self.inputDevices = inputs
    }
    
    func updateActiveDeviceFromSystem() {
        isUpdatingFromSystem = true
        if let currentActiveOutputID = getActiveDeviceID(isInput: false), self.selectedOutputDeviceID != currentActiveOutputID {
            self.selectedOutputDeviceID = currentActiveOutputID
        }
        if let currentActiveInputID = getActiveDeviceID(isInput: true), self.selectedInputDeviceID != currentActiveInputID {
            self.selectedInputDeviceID = currentActiveInputID
        }
        isUpdatingFromSystem = false
        
        updateVolumeFromSystem(isInput: false)
        updateVolumeFromSystem(isInput: true)
    }
    
    func updateVolumeFromSystem(isInput: Bool) {
        let deviceID = isInput ? selectedInputDeviceID : selectedOutputDeviceID
        guard deviceID != 0 else { return }
        
        let sysVolume = getVolume(for: deviceID, isInput: isInput)
        
        isUpdatingFromSystem = true
        if isInput {
            if abs(self.inputVolume - sysVolume) > 0.001 { self.inputVolume = sysVolume }
        } else {
            if abs(self.outputVolume - sysVolume) > 0.001 { self.outputVolume = sysVolume }
        }
        isUpdatingFromSystem = false
    }
    
    private func setupSystemListeners() {
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("com.apple.audio.SystemAudioSettingsDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.updateDevices()
                self.updateActiveDeviceFromSystem()
            }
        }
    }
    
    
    
    private func getVolume(for deviceID: AudioObjectID, isInput: Bool) -> Float {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var volume: Float = 0.0
        var dataSize: UInt32 = 0
        
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr && dataSize > 0 else { return 0.0 }
        
        var status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, &volume)
        if status == noErr { return volume }
        
        // Devices without a master volume control: use channel 1 instead.
        propertyAddress.mElement = 1
        status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, &volume)
        if status == noErr { return volume }
        
        return 0.0
    }
    
    private func setVolume(_ value: Float, for deviceID: AudioObjectID, isInput: Bool) {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var volume = value
        let dataSize = UInt32(MemoryLayout<Float>.size)
        
        var isWritable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(deviceID, &propertyAddress, &isWritable)
        
        if status == noErr && isWritable.boolValue {
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
        } else {
            // No settable master volume: set the left and right channels (1 and 2) instead.
            propertyAddress.mElement = 1
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
            propertyAddress.mElement = 2
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
        }
    }
    
    private func getDeviceName(_ id: AudioObjectID) -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(id, &propertyAddress, 0, nil, &dataSize)
        let unknownName = NSLocalizedString("audio.unknown_device", value: "Unknown Device", comment: "Audio device without a name")
        guard sizeStatus == noErr && dataSize > 0 else { return unknownName }
        
        var maxName: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &maxName)
        
        if status == noErr, let name = maxName?.takeRetainedValue() {
            return name as String
        }
        return unknownName
    }
    
    private func getDeviceManufacturer(_ id: AudioObjectID) -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceManufacturerCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var manufacturer: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &manufacturer)
        guard status == noErr, let value = manufacturer?.takeRetainedValue() else { return "" }
        return (value as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func getDeviceTransportType(_ id: AudioObjectID) -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = UInt32(MemoryLayout<UInt32>.size)
        var transportType: UInt32 = 0
        
        let status = AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &transportType)
        guard status == noErr else { return "" }
        
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return "Virtual"
        default: return ""
        }
    }
    
    private func hasStreams(_ id: AudioObjectID, isInput: Bool) -> Bool {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(id, &propertyAddress, 0, nil, &dataSize)
        guard status == noErr && dataSize > 0 else { return false }
        
        let streamCount = Int(dataSize) / MemoryLayout<AudioStreamID>.size
        return streamCount > 0
    }
    
    private func getActiveDeviceID(isInput: Bool) -> AudioObjectID? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var deviceID = AudioObjectID()
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let sizeStatus = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr && dataSize > 0 else { return nil }
        
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceID)
        return status == noErr ? deviceID : nil
    }
    
    private func setActiveDevice(_ id: AudioObjectID, isInput: Bool) {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var deviceID = id
        let dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        
        _ = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, dataSize, &deviceID)
    }
}
