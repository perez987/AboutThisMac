//
//  FanHelperProtocol.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import Foundation

// XPC interface exported by the FanHelper daemon. HCThermalManager.swift declares an
// identical copy for the app target: keep both in sync (same @objc name and signatures).
@objc(FanHelperProtocol)
protocol FanHelperProtocol {
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void)
    func getVersion(withReply reply: @escaping (String) -> Void)
}
