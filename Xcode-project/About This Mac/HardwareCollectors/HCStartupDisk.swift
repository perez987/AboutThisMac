//
//  HCDriveManager.swift
//  About This Mac
//
//  Created by iTGemini on 08.11.2026.
//

import Foundation
import AppKit
import IOKit
import DiskArbitration

struct DriveItem: Identifiable, Hashable, Sendable {
    // Stable identity (mount point) so reloads don't replace the card view
    let id: String
    let name: String
    let mountPoint: String
    let size: String
    let available: String
    let percentage: Int
    let fileSystem: String
    let isExternal: Bool
    let isStartup: Bool
    let isDiskImage: Bool
    let isEjectable: Bool // Can be unmounted/ejected from the Storage card (never the startup disk)
    let osVersion: String? // Stores the macOS version, if installed
    let connectionProtocol: String // Stores physical protocol (Apple Fabric, NVMe, USB, Disk Image, etc.)
    
    // Automatic selection of an SF Symbol based on the media type
    var symbolName: String {
        if isDiskImage {
            return "opticaldiscdrive"
        } else if isExternal {
            return "externaldrive"
        } else {
            return "internaldrive"
        }
    }
    
    init(
        id: String? = nil,
        name: String,
        mountPoint: String,
        size: String,
        available: String,
        percentage: Int,
        fileSystem: String,
        isExternal: Bool,
        isStartup: Bool,
        isDiskImage: Bool = false,
        isEjectable: Bool = false,
        osVersion: String? = nil,
        connectionProtocol: String = "Internal"
    ) {
        self.id = id ?? mountPoint
        self.name = name
        self.mountPoint = mountPoint
        self.size = size
        self.available = available
        self.percentage = percentage
        self.fileSystem = fileSystem
        self.isExternal = isExternal
        self.isStartup = isStartup
        self.isDiskImage = isDiskImage
        self.isEjectable = isEjectable
        self.osVersion = osVersion
        self.connectionProtocol = connectionProtocol
    }
}

/// Lists the mounted volumes shown in the Storage tab (startup disk first, then internal,
/// external and disk images) with capacity, file system, connection type and installed macOS.
/// Also known as HCStartupDisk (see the typealias at the end of the file).
final class HCDriveManager: ObservableObject, @unchecked Sendable {
    @MainActor @Published var drives: [DriveItem] = []
    
    nonisolated static let shared = HCDriveManager()
    
    init() {
        Task {
            await reloadDrives()
        }
        // Keep the list (and the sidebar's Storage/Storages title) current as volumes come, go or are renamed.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reloadDrives() }
            }
        }
    }
    
    // MARK: - Legacy Support
    nonisolated func getStartupDisk() -> String { return Self.getStartupDiskNameDirectly() }
    nonisolated func getStartupDiskInfo() -> String { return Self.getStartupDiskInfoDirectly() }
    
    /// The startup volume's section of the cached `system_profiler SPStorageDataType` output
    /// (used for the tooltip): from the startup disk's line up to the next blank line.
    nonisolated static func getStartupDiskInfoDirectly() -> String {
        guard let content = HardwareCollector.shared.getCachedFileContent(InitGlobVar.storagedataFilePath) else { return "" }
        let startupName = getStartupDiskNameDirectly()
        guard !startupName.isEmpty else { return "" }
        return content.components(separatedBy: .newlines).drop { !$0.contains(startupName) && !$0.contains("Mount Point: /") }.prefix { !$0.isEmpty }.joined(separator: "\n")
    }
    
    nonisolated static func getStartupDiskNameDirectly() -> String {
        return FileManager.default.displayName(atPath: "/")
    }
    
    // MARK: - Core logic
    @MainActor
    func reloadDrives() {
        Task.detached(priority: .userInitiated) {
            var foundDrives: [DriveItem] = []
            let keys: [URLResourceKey] = [
                .volumeNameKey,
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey,
                .volumeLocalizedFormatDescriptionKey,
                .volumeIsInternalKey,
                .volumeIsEjectableKey,
                .volumeIsRemovableKey
            ]
            
            guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return }
            let actualStartupName = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            formatter.allowedUnits = [.useMB, .useGB, .useTB]
            
            for volumeURL in volumes {
                let path = volumeURL.path
                guard path == "/" || path.hasPrefix("/Volumes/") else { continue }
                if Self.isSystemDataVolume(at: path) {
                    continue
                }
                
                guard let resourceValues = try? volumeURL.resourceValues(forKeys: Set(keys)),
                      let rawName = resourceValues.volumeName, !rawName.isEmpty,
                      let totalBytes = resourceValues.volumeTotalCapacity, totalBytes > 0,
                      let freeBytes = resourceValues.volumeAvailableCapacity else { continue }
                
                // Hide APFS helper volumes that macOS sometimes mounts under /Volumes.
                let lowerName = rawName.lowercased()
                if lowerName.contains("recovery") ||
                    lowerName.contains("update") ||
                    lowerName.contains("preboot") ||
                    lowerName.contains(" vm") {
                    continue
                }
                
                let usedBytes = totalBytes - freeBytes
                let percentInt = Int((Double(usedBytes) / Double(totalBytes) * 100).rounded())
                let sizeStr = formatter.string(fromByteCount: Int64(totalBytes))
                let availStr = formatter.string(fromByteCount: Int64(freeBytes))
                let fileSystem = resourceValues.volumeLocalizedFormatDescription?.uppercased() ?? "APFS"
                let isInternal = resourceValues.volumeIsInternal ?? true
                let isExternal = !isInternal
                let isStartup = (path == "/") || (rawName == actualStartupName)
                let osVersion = Self.detectOSVersion(at: path)
                let (protocolName, isDiskImage) = Self.detectConnectionProtocol(at: path, isExternal: isExternal)
                // Volume flags rather than the (localized) protocol name decide whether it can be ejected
                let isEjectable = !isStartup && (
                    isExternal || isDiskImage ||
                    resourceValues.volumeIsEjectable == true ||
                    resourceValues.volumeIsRemovable == true
                )
                
                let drive = DriveItem(
                    name: rawName,
                    mountPoint: path,
                    size: sizeStr,
                    available: availStr,
                    percentage: percentInt,
                    fileSystem: fileSystem,
                    isExternal: isExternal,
                    isStartup: isStartup,
                    isDiskImage: isDiskImage,
                    isEjectable: isEjectable,
                    osVersion: osVersion,
                    connectionProtocol: protocolName
                )
                
                if !foundDrives.contains(where: { $0.name == drive.name }) {
                    foundDrives.append(drive)
                }
            }
            
            let sortedDrives = foundDrives.sorted { d1, d2 in
                if d1.isStartup { return true }
                if d2.isStartup { return false }
                if d1.isDiskImage != d2.isDiskImage { return !d1.isDiskImage } // Physical disks before DMG images
                return !d1.isExternal && d2.isExternal
            }
            
            await MainActor.run {
                // Only publish real changes, so the view isn't rebuilt mid-transition
                if self.drives != sortedDrives {
                    self.drives = sortedDrives
                }
            }
        }
    }
    
    /// Ejects the whole device behind the volume, like Finder: every volume on it is unmounted
    /// and a disk image is detached. `NSWorkspace.unmountAndEjectDevice` alone only unmounts an
    /// APFS volume and leaves its image attached, so `diskutil eject` is used on the whole disk
    /// (for APFS, the synthesized container; diskutil also ejects its physical store).
    nonisolated func eject(_ drive: DriveItem) async throws {
        let mountPoint = drive.mountPoint
        // Blocking calls: keep them off the main thread
        try await Task.detached(priority: .userInitiated) {
            if let wholeDisk = Self.wholeDiskBSDName(forVolume: mountPoint) {
                try Self.runDiskutilEject(wholeDisk)
            } else {
                try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: mountPoint))
            }
        }.value
        await reloadDrives()
    }

    nonisolated private static func wholeDiskBSDName(forVolume mountPoint: String) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL),
              let whole = DADiskCopyWholeDisk(disk),
              let name = DADiskGetBSDName(whole)
        else { return nil }
        return String(cString: name)
    }

    nonisolated private static func runDiskutilEject(_ bsdName: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["eject", bsdName]
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            // diskutil explains the failure (e.g. a volume in use) on stderr
            let message = String(decoding: errorData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "HCDriveManager.eject", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? "diskutil eject \(bsdName) failed" : message])
        }
    }

    // MARK: - Helpers

    // Checks via POSIX statfs whether a volume is a system APFS clone (/System/Volumes/Data)
    nonisolated private static func isSystemDataVolume(at path: String) -> Bool {
        guard path != "/" else { return false }
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return false }
        
        let realMountPoint = withUnsafePointer(to: &stats.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                String(cString: $0)
            }
        }
        
        return realMountPoint == "/System/Volumes/Data" || realMountPoint.hasPrefix("/System/Volumes/")
    }
    
    // Identifies the connection protocol and disk images (DMG/ISO) via DiskArbitration + IOKit
    nonisolated private static func detectConnectionProtocol(at mountPoint: String, isExternal: Bool) -> (String, Bool) {
        let fallback = NSLocalizedString(isExternal ? "storage.external_usb" : "storage.internal", comment: "")
        
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return (fallback, false) }
        let url = URL(fileURLWithPath: mountPoint) as CFURL
        
        guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url) else {
            return (fallback, false)
        }
        
        var currentEntry: io_registry_entry_t = DADiskCopyIOMedia(disk)
        guard currentEntry != 0 else { return (fallback, false) }
        
        var foundProtocol: String?
        var isDiskImage = false
        
        // Walk up from the volume's IOMedia towards the hardware: either we reach the disk
        // image driver (IOHDIX*) or a node that declares its "Physical Interconnect".
        while currentEntry != 0 {
            if (IOObjectConformsTo(currentEntry, "IOHDIXHDDrive") != 0) || (IOObjectConformsTo(currentEntry, "IOHDIXController") != 0) {
                isDiskImage = true
                IOObjectRelease(currentEntry)
                break
            }
            
            if let prop = IORegistryEntryCreateCFProperty(
                currentEntry,
                "Protocol Characteristics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
               let interconnect = prop["Physical Interconnect"] as? String {
                foundProtocol = interconnect
                IOObjectRelease(currentEntry)
                break
            }
            
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(currentEntry, kIOServicePlane, &parent)
            IOObjectRelease(currentEntry)
            
            if status != KERN_SUCCESS { break }
            currentEntry = parent
        }
        
        let diskImage = NSLocalizedString("storage.protocol.disk_image", value: "Disk Image", comment: "Connection type of a mounted disk image (DMG/ISO)")
        
        if isDiskImage {
            return (diskImage, true)
        }
        
        guard let rawProtocol = foundProtocol else { return (fallback, false) }
        
        switch rawProtocol {
        case "Apple Fabric":
            return (NSLocalizedString("storage.protocol.apple_fabric", value: "Apple Fabric", comment: "Apple Silicon internal storage interconnect"), false)
        case "PCI-Express":
            return ("NVMe", false)
        case "USB":
            return ("USB", false)
        case "Thunderbolt":
            return ("Thunderbolt", false)
        case "SATA":
            return ("SATA", false)
        case "Secure Digital":
            return (NSLocalizedString("storage.protocol.sd_card", value: "SD Card", comment: "Connection type of an SD card"), false)
        case "Virtual Interface":
            return (diskImage, true)
        default:
            return (rawProtocol, false)
        }
    }
    // A helper method for reading SystemVersion.plist on any mounted volume
    nonisolated private static func detectOSVersion(at volumePath: String) -> String? {
        let rootPath = volumePath == "/" ? "" : volumePath
        let plistPath = rootPath + "/System/Library/CoreServices/SystemVersion.plist"
        
        guard FileManager.default.fileExists(atPath: plistPath),
              let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any] else {
            return nil
        }
        
        let marketing = dict["ProductMarketingName"] as? String
            ?? dict["ProductName"] as? String
            ?? "macOS"
        let version = dict["ProductUserVisibleVersion"] as? String
            ?? dict["ProductVersion"] as? String
            ?? ""
            
        return version.isEmpty ? nil : "\(marketing) \(version)"
    }
}
// Older name of the class, still used by HardwareCollector, Tooltips and the Overview tab.
typealias HCStartupDisk = HCDriveManager
