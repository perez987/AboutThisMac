//
//  HCThermalManager.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import Foundation
import ServiceManagement

// Copy of About-This-Mac.FanHelper/FanHelperProtocol.swift for the app target.
// Must stay identical to it, or XPC calls to the helper will fail.
@objc(FanHelperProtocol)
protocol FanHelperProtocol {
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void)
    func getVersion(withReply reply: @escaping (String) -> Void)
}

/// Swift front-end for the thermal sensors (read directly through HCThermalReader)
/// and for fan control (sent to the privileged FanHelper over XPC).
final class ThermalManager: @unchecked Sendable {
    static let shared = ThermalManager()
    private let helperIdentifier = "com.opusit.About-This-Mac.FanHelper"
    private var xpcConnection: NSXPCConnection?
    private let lock = NSLock()
    
    private init() {}
    
    // MARK: - Reading sensors (existing methods)
    
    func getSiliconTemperatures() -> [String: Double] {
        let data = HCThermalReader.getSiliconTemperatures()
        var result: [String: Double] = [:]
        for (key, value) in data {
            result[key] = value.doubleValue
        }
        return result
    }
    
    func getSiliconPowerMetrics() -> [String: Double] {
        let data = HCThermalReader.getSiliconPowerMetrics()
        var result: [String: Double] = [:]
        for (key, value) in data {
            result[key] = value.doubleValue
        }
        return result
    }
    
    func getFanMetrics() -> [(current: Int, min: Int, max: Int)] {
        let data = HCThermalReader.getFanMetrics()
        var result: [(current: Int, min: Int, max: Int)] = []
        
        for fanDict in data {
            let current = fanDict["current"]?.intValue ?? 0
            let min = fanDict["min"]?.intValue ?? 0
            let max = fanDict["max"]?.intValue ?? 0
            result.append((current: current, min: min, max: max))
        }
        
        return result
    }
    
    // MARK: - Privileged Helper (XPC) Registration and Management

    /// Checks the status of the helper and registers it with the system if necessary
    private var hasVerifiedRegistration = false

    @discardableResult
    func ensureHelperRegistered() -> Bool {
        let service = SMAppService.daemon(plistName: "\(helperIdentifier).plist")

        // Once per launch, re-register the daemon so launchd picks up the helper binary
        // bundled with the current app version (e.g. after an update).
        if !hasVerifiedRegistration {
            hasVerifiedRegistration = true
            try? service.unregister()
            try? service.register()
        }

        switch service.status {
        case .enabled:
            return true
        case .notRegistered, .notFound:
            do {
                try service.register()
                return service.status == .enabled
            } catch {
                return false
            }
        case .requiresApproval:
            // The user must allow the background item in System Settings > Login Items.
            SMAppService.openSystemSettingsLoginItems()
            return false
        @unknown default:
            return false
        }
    }
    
    /// Returns an active XPC connection or creates a new one
    private func getConnection() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        
        if let existing = xpcConnection {
            return existing
        }
        
        let connection = NSXPCConnection(machServiceName: helperIdentifier, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
        
        connection.invalidationHandler = { [weak self] in
            self?.lock.lock()
            self?.xpcConnection = nil
            self?.lock.unlock()
        }
        
        connection.resume()
        xpcConnection = connection
        return connection
    }
    
    /// Sets the target fan speed or returns it to auto mode (isManual: false)
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, completion: (@Sendable (Bool) -> Void)? = nil) {

        guard ensureHelperRegistered() else {
            completion?(false)
            return
        }
        
        let connection = getConnection()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            print("XPC error while controlling the fan: \(error.localizedDescription)")
            DispatchQueue.main.async {
                completion?(false)
            }
        } as? FanHelperProtocol
        
        proxy?.setFanSpeed(fanIndex: fanIndex, targetRpm: targetRpm, isManual: isManual) { success in
            DispatchQueue.main.async {
                completion?(success)
            }
        }
    }
    
    /// Resets all fans to macOS automatic mode (to be called when closing the application)
    func resetAllFansToAuto(fanCount: Int) {
        for index in 0..<fanCount {
            setFanSpeed(fanIndex: index, targetRpm: 0, isManual: false)
        }
    }
}

