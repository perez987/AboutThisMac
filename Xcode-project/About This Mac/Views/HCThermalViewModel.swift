//
//  HCThermalViewModel.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import Foundation
import IOKit

// Structure for a single point on a history chart
struct ThermalHistoryPoint: Identifiable {
    let id = UUID()
    let time: Date
    let temperature: Double
    let type: String // "CPU" or "GPU"
}

struct ThermalSensorItem: Identifiable {
    let id = UUID()
    let name: String
    let localizedName: String
    let temperature: Double
    let iconName: String
}

struct FanSensorItem: Identifiable {
    let id = UUID()
    let smcIndex: Int
    let name: String
    let rpm: Int
    let minRpm: Int
    let maxRpm: Int
}

enum FanControlMode: String, CaseIterable, Identifiable {
    case auto
    case constant
    case curve
    
    var id: String { rawValue }
    
    var localizedName: String {
        switch self {
        case .auto:
            return NSLocalizedString("thermal.mode_auto", value: "Auto", comment: "")
        case .constant:
            return NSLocalizedString("thermal.mode_manual", value: "Manual", comment: "")
        case .curve:
            return NSLocalizedString("thermal.mode_curve", value: "Curve", comment: "")
        }
    }
}

struct FanCurvePoint: Identifiable, Codable {
    var id = UUID()
    var temp: Double    // °C (30...100)
    var speed: Double   // % (0...100)
}

/// Thermal tab model. Every 0.5 s it reads temperatures, power and fan speeds, appends the
/// CPU/GPU history for the chart and, unless the mode is Auto, re-applies the fan profile.
@MainActor
class ThermalViewModel: ObservableObject {
    @Published var sensors: [ThermalSensorItem] = []
    @Published var fans: [FanSensorItem] = []
    @Published var history: [ThermalHistoryPoint] = []
    
    // Variables for storing energy consumption values (watts); -1 = not available on this Mac
    @Published var cpuPower: Double = -1.0
    @Published var gpuPower: Double = -1.0
    @Published var totalPower: Double = -1.0
    
    // Fan control settings (automatically saved to UserDefaults)
    @Published var controlMode: FanControlMode = .auto {
        didSet { saveSettings() }
    }
    @Published var constantPercent: Double = 50.0 {
        didSet { saveSettings() }
    }
    @Published var curvePoints: [FanCurvePoint] = [
        FanCurvePoint(temp: 40, speed: 0),
        FanCurvePoint(temp: 60, speed: 40),
        FanCurvePoint(temp: 75, speed: 75),
        FanCurvePoint(temp: 90, speed: 100)
    ] {
        didSet { saveSettings() }
    }
    
    private var timer: Timer?
    private let maxHistoryPoints = 30
    private var lastAppliedRpm: [Int: Int] = [:]   // per SMC fan index, used for curve hysteresis
    private var isLoadingSettings = false          // stops didSet from re-saving while loading
    
    private enum DefaultsKeys {
        static let mode = "fan_control_mode"
        static let constant = "fan_constant_percent"
        static let curve = "fan_curve_points"
    }
    
    init() {
        loadSettings()
        startMonitoring()
    }
    
    isolated deinit {
        timer?.invalidate()
    }
    
    func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateTemperatures()
            }
        }
        updateTemperatures()
    }
    
    func updateTemperatures() {
        let metrics = ThermalManager.shared.getSiliconTemperatures()
        let now = Date()
        
        let cpuTemp = metrics["cpu_e"] ?? 0.0
        let gpuTemp = metrics["gpu"] ?? 0.0
        let ssdTemp = metrics["ssd"] ?? 0.0
        let ramTemp = metrics["ram"] ?? 0.0
        let wifiTemp = metrics["wifi"] ?? 0.0
        let airTemp = metrics["airflow"] ?? 0.0
        
        self.sensors = [
            ThermalSensorItem(name: "CPU_E", localizedName: NSLocalizedString("thermal.cpu_e", comment: ""), temperature: cpuTemp, iconName: "cpu.fill"),
            ThermalSensorItem(name: "GPU", localizedName: NSLocalizedString("thermal.gpu", comment: ""), temperature: gpuTemp, iconName: "square.grid.3x3.fill"),
            ThermalSensorItem(name: "SSD", localizedName: NSLocalizedString("thermal.ssd", comment: ""), temperature: ssdTemp, iconName: "internaldrive"),
            ThermalSensorItem(name: "RAM", localizedName: NSLocalizedString("thermal.ram", comment: ""), temperature: ramTemp, iconName: "memorychip"),
            ThermalSensorItem(name: "WiFi", localizedName: NSLocalizedString("thermal.wifi", comment: ""), temperature: wifiTemp, iconName: "wifi"),
            ThermalSensorItem(name: "Airflow", localizedName: NSLocalizedString("thermal.airflow", comment: ""), temperature: airTemp, iconName: "wind")
        ]
        
        if cpuTemp > 0.1 {
            history.append(ThermalHistoryPoint(time: now, temperature: cpuTemp, type: "CPU"))
        }
        if gpuTemp > 0.1 {
            history.append(ThermalHistoryPoint(time: now, temperature: gpuTemp, type: "GPU"))
        }
        
        if history.count > maxHistoryPoints * 2 {
            history.removeFirst(history.count - maxHistoryPoints * 2)
        }
        
        // Obtaining up-to-date power capacity data
        let powerMetrics = ThermalManager.shared.getSiliconPowerMetrics()
        self.cpuPower = powerMetrics["cpu_power"] ?? -1.0
        self.gpuPower = powerMetrics["gpu_power"] ?? -1.0
        self.totalPower = powerMetrics["total_power"] ?? -1.0
        
        // Obtaining fan speed data (empty fan headers are filtered out, keeping the real smcIndex)
        let fanMetrics = ThermalManager.shared.getFanMetrics()
        let activeFans = fanMetrics.enumerated().filter { _, data in
            data.current > 0 || data.max > 0
        }
        
        self.fans = activeFans.enumerated().map { displayIdx, element in
            let (realSmcIndex, data) = element
            let fanName: String
            if activeFans.count == 1 {
                fanName = NSLocalizedString("thermal.fan_single", value: "Fan", comment: "")
            } else {
                let format = NSLocalizedString("thermal.fan_title", value: "Fan %d", comment: "")
                fanName = String(format: format, displayIdx + 1)
            }
            
            // Some boards report no (or a bogus) maximum: estimate one so the gauge and the
            // percent -> RPM conversion still work.
            let safeMax = (data.max <= data.current || data.max < 1500) ? max(Int(Double(data.current) * 1.5), 2500) : data.max
            
            return FanSensorItem(
                smcIndex: realSmcIndex,
                name: fanName,
                rpm: data.current,
                minRpm: data.min,
                maxRpm: safeMax
            )
        }
        
        // Apply active fan control profile
        applyFanControl(maxSystemTemp: max(cpuTemp, gpuTemp))
    }
    
    /// Sends the current profile to the fans through the privileged helper.
    /// In Auto mode nothing is sent unless `forceAutoReset` is set (used when the user
    /// switches back to Auto, so the fans are explicitly handed back to macOS).
    func applyFanControl(maxSystemTemp: Double, forceAutoReset: Bool = false) {
        guard !fans.isEmpty else { return }
        if controlMode == .auto && !forceAutoReset {
            return
        }
        
        for fan in fans {
            let idx = fan.smcIndex
            switch controlMode {
            case .auto:
                lastAppliedRpm.removeAll()
                ThermalManager.shared.setFanSpeed(fanIndex: idx, targetRpm: 0, isManual: false)
                
            case .constant:
                let targetRpm = calculateRpm(percent: constantPercent, min: fan.minRpm, max: fan.maxRpm)
                lastAppliedRpm[idx] = targetRpm
                ThermalManager.shared.setFanSpeed(fanIndex: idx, targetRpm: targetRpm, isManual: true)
                
            case .curve:
                let percent = interpolateSpeed(for: maxSystemTemp)
                let rawTargetRpm = calculateRpm(percent: percent, min: fan.minRpm, max: fan.maxRpm)
                
                // Hysteresis 80 RPM: do not change the target speed during small temperature changes
                let previousRpm = lastAppliedRpm[idx] ?? rawTargetRpm
                let finalTargetRpm = abs(rawTargetRpm - previousRpm) >= 80 ? rawTargetRpm : previousRpm
                lastAppliedRpm[idx] = finalTargetRpm
                
                ThermalManager.shared.setFanSpeed(fanIndex: idx, targetRpm: finalTargetRpm, isManual: true)
            }
        }
    }
    
    // MARK: - Persistence
    
    private func saveSettings() {
        guard !isLoadingSettings else { return }
        let defaults = UserDefaults.standard
        defaults.set(controlMode.rawValue, forKey: DefaultsKeys.mode)
        defaults.set(constantPercent, forKey: DefaultsKeys.constant)
        if let encoded = try? JSONEncoder().encode(curvePoints) {
            defaults.set(encoded, forKey: DefaultsKeys.curve)
        }
    }
    
    private func loadSettings() {
        isLoadingSettings = true
        defer { isLoadingSettings = false }
        
        let defaults = UserDefaults.standard
        if let modeRaw = defaults.string(forKey: DefaultsKeys.mode),
           let savedMode = FanControlMode(rawValue: modeRaw) {
            self.controlMode = savedMode
        }
        if defaults.object(forKey: DefaultsKeys.constant) != nil {
            self.constantPercent = defaults.double(forKey: DefaultsKeys.constant)
        }
        if let data = defaults.data(forKey: DefaultsKeys.curve),
           let decoded = try? JSONDecoder().decode([FanCurvePoint].self, from: data),
           !decoded.isEmpty {
            self.curvePoints = decoded
        }
    }
    
    // MARK: - Helpers
    
    /// Maps 0-100 % onto the fan's own min...max RPM range (0 % = minimum speed, not stopped).
    private func calculateRpm(percent: Double, min: Int, max: Int) -> Int {
        let clamped = Swift.max(0, Swift.min(100, percent))
        return Int(Double(min) + Double(max - min) * (clamped / 100.0))
    }
    
    /// Fan speed (%) for a temperature, by linear interpolation between the two nearest curve
    /// points; below the first / above the last point the end values are used.
    private func interpolateSpeed(for temp: Double) -> Double {
        let sorted = curvePoints.sorted { $0.temp < $1.temp }
        guard let first = sorted.first, let last = sorted.last else { return 0 }
        if temp <= first.temp { return first.speed }
        if temp >= last.temp { return last.speed }
        for i in 0..<(sorted.count - 1) {
            let p1 = sorted[i]
            let p2 = sorted[i + 1]
            if temp >= p1.temp && temp <= p2.temp {
                let ratio = (temp - p1.temp) / (p2.temp - p1.temp)
                return p1.speed + ratio * (p2.speed - p1.speed)
            }
        }
        return 0
    }
}
