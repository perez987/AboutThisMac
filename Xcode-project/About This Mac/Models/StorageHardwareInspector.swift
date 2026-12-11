//
//  StorageHardwareInspector.swift
//  About This Mac
//
//  Hardware details of the physical disk behind a mounted volume.
//  Based on the storage popover idea from iTGower/AboutThisMac (commit 9b6c729).
//

import Foundation
import IOKit
import DiskArbitration

struct StorageDetailItem: Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    let value: String
}

enum StorageHardwareInspector {

    /// Blocking: it runs `diskutil` (and `system_profiler` for NVMe drives). Call it off the main thread.
    nonisolated static func inspect(mountPoint: String) -> [StorageDetailItem] {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL)
        else {
            return []
        }

        let volumeBSD = DADiskGetBSDName(disk).map { String(cString: $0) }
        let tree = readIOKitTree(of: disk)

        // Disk images have no physical hardware behind them: just the BSD name
        if tree.isDiskImage {
            return volumeBSD.map { [item("storage.key.bsd_name", "BSD Name", $0)] } ?? []
        }

        let physicalBSD = volumeBSD.flatMap(physicalWholeDisk(forVolume:))
        let wholeDisk = physicalBSD.flatMap { diskutilInfo($0) } ?? [:]
        let nvme = (tree.interconnect == "Apple Fabric" || tree.interconnect == "PCI-Express")
            ? physicalBSD.flatMap(nvmeProfilerItem(bsdName:))
            : nil

        var hw: [StorageDetailItem] = []

        if let volumeBSD {
            let value = (physicalBSD != nil && physicalBSD != volumeBSD) ? "\(volumeBSD) (\(physicalBSD!))" : volumeBSD
            hw.append(item("storage.key.bsd_name", "BSD Name", value))
        }
        if let model = tree.model ?? (wholeDisk["MediaName"] as? String).flatMap(nonEmpty) {
            hw.append(item("storage.key.device_model", "Model", model))
        }
        if let vendor = tree.vendor {
            hw.append(item("gpu.key.vendor", "Vendor", vendor))
        }
        if let firmware = tree.firmware {
            hw.append(item("storage.key.firmware", "Firmware", firmware))
        }
        if let serial = tree.serial {
            hw.append(item("storage.key.serial_number", "Serial Number", serial))
        }
        if let isSSD = wholeDisk["SolidState"] as? Bool {
            hw.append(item("storage.key.medium_type", "Medium Type", isSSD ? "SSD" : "HDD"))
        }
        if let isInternal = wholeDisk["Internal"] as? Bool {
            let value = isInternal
                ? NSLocalizedString("storage.internal", comment: "")
                : NSLocalizedString("storage.external_usb", comment: "")
            hw.append(item("storage.key.location", "Location", value))
        }
        if let busSpeed = tree.busSpeed ?? nvme.flatMap(nvmeLinkSpeed) {
            hw.append(item("storage.key.bus_speed", "Bus Speed", busSpeed))
        }
        if let trim = tree.trim ?? (nvme?["spnvme_trim_support"] as? String).map({ $0 == "Yes" }) {
            hw.append(item("storage.key.trim", "TRIM Support", yesNo(trim)))
        }
        if let blockSize = wholeDisk["DeviceBlockSize"] as? Int, blockSize > 0 {
            hw.append(item("storage.key.block_size", "Block Size", "\(blockSize) \(NSLocalizedString("storage.val.bytes", value: "bytes", comment: ""))"))
        }

        return hw
    }

    // MARK: - IOKit

    private struct IOKitTree {
        var isDiskImage = false
        var interconnect: String?
        var model: String?
        var vendor: String?
        var firmware: String?
        var serial: String?
        var trim: Bool?
        var busSpeed: String?
    }

    /// Walks from the volume's IOMedia up to the hardware, like `HCDriveManager.detectConnectionProtocol`
    nonisolated private static func readIOKitTree(of disk: DADisk) -> IOKitTree {
        var tree = IOKitTree()
        var current = DADiskCopyIOMedia(disk)

        while current != 0 {
            if IOObjectConformsTo(current, "IOHDIXHDDrive") != 0 || IOObjectConformsTo(current, "IOHDIXController") != 0 {
                tree.isDiskImage = true
                IOObjectRelease(current)
                break
            }

            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(current, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any] {

                if let device = props["Device Characteristics"] as? [String: Any] {
                    tree.model = tree.model ?? (device["Product Name"] as? String).flatMap(nonEmpty)
                    tree.vendor = tree.vendor ?? (device["Vendor Name"] as? String).flatMap(nonEmpty)
                    tree.serial = tree.serial ?? (device["Serial Number"] as? String).flatMap(nonEmpty)
                    if tree.firmware == nil, let rev = (device["Product Revision Level"] as? String).flatMap(nonEmpty), rev != "0" {
                        tree.firmware = rev
                    }
                }

                if let proto = props["Protocol Characteristics"] as? [String: Any] {
                    tree.interconnect = tree.interconnect ?? proto["Physical Interconnect"] as? String
                    tree.trim = tree.trim ?? proto["TRIM Supported"] as? Bool
                    if tree.busSpeed == nil, let speed = proto["Link Speed"] as? String {
                        tree.busSpeed = (proto["Link Width"] as? String).map { "\(speed) (\($0))" } ?? speed
                    }
                }

                // USB enclosures: the bridge reports its own name, serial number and speed
                if tree.busSpeed == nil, let usbSpeed = props["Device Speed"] as? Int {
                    tree.busSpeed = usbSpeedName(usbSpeed)
                }
                tree.model = tree.model ?? (props["USB Product Name"] as? String).flatMap(nonEmpty)
                tree.serial = tree.serial ?? (props["USB Serial Number"] as? String).flatMap(nonEmpty)
            }

            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if status != KERN_SUCCESS { break }
            current = parent
        }

        if tree.vendor == nil, tree.model?.uppercased().hasPrefix("APPLE") == true {
            tree.vendor = "Apple"
        }
        return tree
    }

    nonisolated private static func usbSpeedName(_ code: Int) -> String {
        switch code {
        case 0: return "USB 1.0 (1.5 Mb/s)"
        case 1: return "USB 1.1 (12 Mb/s)"
        case 2: return "USB 2.0 (480 Mb/s)"
        case 3: return "USB 3.2 Gen 1 (5 Gb/s)"
        case 4: return "USB 3.2 Gen 2 (10 Gb/s)"
        case 5: return "USB 3.2 Gen 2x2 (20 Gb/s)"
        default: return "USB"
        }
    }

    // MARK: - diskutil

    nonisolated private static func diskutilInfo(_ bsdName: String) -> [String: Any]? {
        guard let data = runTool("/usr/sbin/diskutil", ["info", "-plist", bsdName]) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// APFS volumes live on a synthesized container disk (disk3s5 → disk3); the hardware data
    /// belongs to the physical disk that holds the container's physical store (disk0s2 → disk0).
    nonisolated private static func physicalWholeDisk(forVolume bsdName: String) -> String? {
        guard let info = diskutilInfo(bsdName) else { return nil }
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]],
           let store = stores.first?["APFSPhysicalStore"] as? String {
            return wholeDiskName(store)
        }
        return (info["ParentWholeDisk"] as? String) ?? wholeDiskName(bsdName)
    }

    nonisolated private static func wholeDiskName(_ bsdName: String) -> String {
        bsdName.range(of: #"^disk\d+"#, options: .regularExpression).map { String(bsdName[$0]) } ?? bsdName
    }

    // MARK: - system_profiler (NVMe link speed and TRIM)

    nonisolated private static func nvmeProfilerItem(bsdName: String) -> [String: Any]? {
        guard let data = runTool("/usr/sbin/system_profiler", ["SPNVMeDataType", "-json"]),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPNVMeDataType"] as? [[String: Any]]
        else { return nil }

        return controllers
            .flatMap { ($0["_items"] as? [[String: Any]]) ?? [] }
            .first { ($0["bsd_name"] as? String) == bsdName }
    }

    nonisolated private static func nvmeLinkSpeed(_ device: [String: Any]) -> String? {
        guard let speed = (device["spnvme_linkspeed"] as? String).flatMap(nonEmpty) else { return nil }
        return (device["spnvme_linkwidth"] as? String).flatMap(nonEmpty).map { "\(speed) (\($0))" } ?? speed
    }

    // MARK: - Helpers

    nonisolated private static func runTool(_ path: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    nonisolated private static func item(_ key: String, _ fallback: String, _ value: String) -> StorageDetailItem {
        StorageDetailItem(key: NSLocalizedString(key, value: fallback, comment: ""), value: value)
    }

    nonisolated private static func yesNo(_ flag: Bool) -> String {
        NSLocalizedString(flag ? "display.val.yes" : "display.val.no", comment: "")
    }

    nonisolated private static func nonEmpty(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - EFI Partition

/// The EFI system partition of the physical disk behind a volume.
/// Based on the EFI mounting added in iTGower/AboutThisMac (commit e6ae2ed).
struct EFIPartitionInfo: Equatable, Sendable {
    let bsdName: String      // e.g. "disk0s1"
    let mountPoint: String?  // e.g. "/Volumes/EFI", nil when not mounted
    var isMounted: Bool { mountPoint != nil }
}

extension StorageHardwareInspector {

    private struct EFIError: LocalizedError {
        let errorDescription: String?
    }

    /// Blocking (runs `diskutil`): call it off the main thread.
    /// Finds the EFI partition on the same physical disk as the volume mounted at `mountPoint`.
    nonisolated static func efiPartition(forMountPoint mountPoint: String) -> EFIPartitionInfo? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL),
              let bsdPtr = DADiskGetBSDName(disk),
              let physicalDisk = physicalWholeDisk(forVolume: String(cString: bsdPtr)),
              let data = runTool("/usr/sbin/diskutil", ["list", "-plist", physicalDisk]),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = plist["AllDisksAndPartitions"] as? [[String: Any]]
        else { return nil }

        let partitions = entries.flatMap { ($0["Partitions"] as? [[String: Any]]) ?? [] }
        guard let efi = partitions.first(where: { ($0["Content"] as? String) == "EFI" }),
              let efiBSD = efi["DeviceIdentifier"] as? String
        else { return nil }

        let mounted = (diskutilInfo(efiBSD)?["MountPoint"] as? String).flatMap(nonEmpty)
        return EFIPartitionInfo(bsdName: efiBSD, mountPoint: mounted)
    }

    /// Mounts the EFI partition. Tries as the user first (enough for many external disks);
    /// if that is refused, asks for an administrator password / Touch ID.
    nonisolated static func mountEFI(_ efi: EFIPartitionInfo) async throws {
        try await runEFIAction("mount", bsdName: efi.bsdName)
    }

    /// Unmounts the EFI partition, asking for an administrator password only if needed.
    nonisolated static func unmountEFI(_ efi: EFIPartitionInfo) async throws {
        try await runEFIAction("unmount", bsdName: efi.bsdName)
    }

    nonisolated private static func runEFIAction(_ verb: String, bsdName: String) async throws {
        // The identifier goes into a shell command line: only accept a plain partition name
        guard bsdName.range(of: #"^disk\d+s\d+$"#, options: .regularExpression) != nil else {
            throw EFIError(errorDescription: "Invalid disk identifier: \(bsdName)")
        }
        try await Task.detached(priority: .userInitiated) {
            if (try? runCapturingError("/usr/sbin/diskutil", [verb, bsdName])) != nil {
                return
            }
            // osascript runs out of process, so the authorization dialog doesn't block the app
            let script = "do shell script \"/usr/sbin/diskutil \(verb) \(bsdName)\" with administrator privileges"
            do {
                try runCapturingError("/usr/bin/osascript", ["-e", script])
            } catch let error as EFIError where error.errorDescription?.contains("(-128)") == true {
                throw CancellationError() // The user cancelled the password dialog
            }
        }.value
    }

    /// Runs a tool and throws its error output if it fails.
    nonisolated private static func runCapturingError(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw EFIError(errorDescription: (message?.isEmpty == false) ? message : "\(path) failed (\(process.terminationStatus))")
        }
    }
}

// MARK: - Thunderbolt / USB4 Buses
//
// Every Thunderbolt or USB4 bus of the Mac, with or without devices connected,
// read from system_profiler SPThunderboltDataType. Apple Silicon Macs show one
// "thunderboltusb4_bus_N" per port; Intel Macs show "thunderbolt_bus_N".
// Based on iTGower/AboutThisMac (commit 2431155).

struct ThunderboltDeviceItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let vendor: String?
    let speed: String?
    let firmware: String?
}

struct ThunderboltBusItem: Identifiable, Hashable, Sendable {
    let id: String
    let number: Int
    let isUSB4: Bool
    /// Physical port (receptacle) number.
    let port: String?
    let speed: String?
    let vendor: String?
    let firmware: String?
    /// Every device on the bus, daisy-chained ones included.
    let devices: [ThunderboltDeviceItem]

    var kind: String { isUSB4 ? "Thunderbolt / USB4" : "Thunderbolt" }

    var name: String {
        String(
            format: NSLocalizedString("storage.tb.bus_name", value: "%@ · Bus %d", comment: "Thunderbolt bus card title"),
            kind, number
        )
    }
}

enum ThunderboltBusInspector {

    nonisolated static func buses() -> [ThunderboltBusItem] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPThunderboltDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let items = root["SPThunderboltDataType"] as? [[String: Any]]
        else { return [] }

        return items.enumerated().map { index, bus in
            let raw = (bus["_name"] as? String) ?? ""
            let number = raw.split(separator: "_").last.flatMap { Int($0) } ?? index
            let receptacle = bus["receptacle_1_tag"] as? [String: Any]
            var devices: [ThunderboltDeviceItem] = []
            collectDevices(bus["_items"] as? [[String: Any]], busNumber: number, into: &devices)
            return ThunderboltBusItem(
                id: "tb-\(raw.isEmpty ? String(index) : raw)",
                number: number,
                isUSB4: raw.contains("usb4"),
                port: receptacle?["receptacle_id_key"] as? String,
                speed: (receptacle?["current_speed_key"] as? String) ?? (bus["current_speed_key"] as? String),
                vendor: bus["vendor_name_key"] as? String,
                firmware: (bus["switch_version_key"] as? String) ?? (bus["firmware_version_key"] as? String),
                devices: devices
            )
        }
        .sorted { $0.number < $1.number }
    }

    /// Devices hang from the bus and, daisy-chained, from one another.
    nonisolated private static func collectDevices(
        _ list: [[String: Any]]?,
        busNumber: Int,
        into result: inout [ThunderboltDeviceItem]
    ) {
        for device in list ?? [] {
            let upstream = device["receptacle_upstream_ambiguous_tag"] as? [String: Any]
            result.append(ThunderboltDeviceItem(
                id: "tb-\(busNumber)-\(result.count)",
                name: (device["device_name_key"] as? String) ?? (device["_name"] as? String) ?? "Thunderbolt Device",
                vendor: device["vendor_name_key"] as? String,
                speed: (upstream?["current_speed_key"] as? String) ?? (device["current_speed_key"] as? String),
                firmware: (device["switch_version_key"] as? String) ?? (device["firmware_version_key"] as? String)
            ))
            collectDevices(device["_items"] as? [[String: Any]], busNumber: busNumber, into: &result)
        }
    }
}

// MARK: - Localized Speed

extension ThunderboltBusInspector {
    /// system_profiler reports the speed in English only ("Up to 40 Gb/s",
    /// "20 Gb/s"): the number is kept and the rest is translated. Anything
    /// else is shown as is.
    nonisolated static func localizedSpeed(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let pattern = #"^\s*(Up to\s+)?([\d.,]+)\s*Gb/s\s*$"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
            let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
            let numberRange = Range(match.range(at: 2), in: raw)
        else { return raw }
        let number = String(raw[numberRange])
        let upTo = match.range(at: 1).location != NSNotFound
        return String(
            format: upTo
                ? NSLocalizedString("storage.tb.speed_up_to", value: "Up to %@ Gb/s", comment: "Thunderbolt maximum speed")
                : NSLocalizedString("storage.tb.speed_gbps", value: "%@ Gb/s", comment: "Thunderbolt link speed"),
            number
        )
    }
}

extension ThunderboltBusItem {
    var localizedSpeed: String? { ThunderboltBusInspector.localizedSpeed(speed) }
}

extension ThunderboltDeviceItem {
    var localizedSpeed: String? { ThunderboltBusInspector.localizedSpeed(speed) }
}
