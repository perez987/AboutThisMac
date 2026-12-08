//
//  HCStorageInspector.swift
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
