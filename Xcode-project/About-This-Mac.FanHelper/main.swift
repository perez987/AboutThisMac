//
//  main.swift
//  About-This-Mac.FanHelper
//
//  Created by iTGemini on 26.11.2026.
//


// Privileged helper daemon (runs as root, registered by the app through SMAppService).
// Its only job is writing fan settings to the SMC, which a normal user process cannot do.
// It shares HCThermalReader.m with the app and is reached over XPC (see FanHelperProtocol).

import Foundation

class FanHelperDelegate: NSObject, NSXPCListenerDelegate, FanHelperProtocol {
    
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }
    
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void) {
        let success = HCThermalReader.setFanSpeed(Int32(fanIndex), rpm: Int32(targetRpm), manualMode: isManual)
        reply(success)
    }
    
    func getVersion(withReply reply: @escaping (String) -> Void) {
        reply("1.0.0") // Helper protocol version, independent of the app version
    }
}

let delegate = FanHelperDelegate()
let listener = NSXPCListener(machServiceName: "com.opusit.About-This-Mac.FanHelper")
listener.delegate = delegate
listener.resume()

// Keep the daemon alive to serve XPC requests; launchd starts it on demand.
RunLoop.main.run()

