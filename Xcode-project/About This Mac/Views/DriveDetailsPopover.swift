//
//  DriveDetailsPopover.swift
//  About This Mac
//
//  Details popover of a Storage card: hardware/SMART data and EFI partition controls.
//

import AppKit
import SwiftUI

// MARK: - Popover Content

struct DriveDetailsPopover: View {
    let drive: DriveItem
    @Binding var cachedDetails: [StorageDetailItem]?
    
    @State private var efiInfo: EFIPartitionInfo?
    @State private var isProcessingEFI = false
    @State private var efiError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: drive.symbolName)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 20, height: 20)

                Text(drive.name)
                    .font(.system(size: 13, weight: .bold))
            }

            Divider()

            detailsGrid(items: baseItems + (cachedDetails ?? []))

            if cachedDetails == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(NSLocalizedString("loading.data.message", comment: ""))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
            
            // Only when the disk has an EFI partition
            if let efi = efiInfo {
                Divider()
                    .padding(.top, 2)
                efiSection(efi)
            }
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
        .task {
            let mountPoint = drive.mountPoint
            efiInfo = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.efiPartition(forMountPoint: mountPoint)
            }.value
            
            guard cachedDetails == nil else { return }
            let details = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.inspect(mountPoint: mountPoint)
            }.value
            cachedDetails = details
        }
    }
    
    // MARK: - EFI Partition
    
    @ViewBuilder
    private func efiSection(_ efi: EFIPartitionInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "internaldrive")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(width: 20)
            
            Text("EFI (\(efi.bsdName))")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
            
            Spacer()
            
            if let mountPath = efi.mountPoint {
                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: mountPath)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(NSLocalizedString("storage.efi.open_finder", value: "Show in Finder", comment: ""))
            }
            
            Button {
                toggleEFI(efi)
            } label: {
                HStack(spacing: 4) {
                    if isProcessingEFI {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(efi.isMounted
                         ? NSLocalizedString("storage.efi.unmount", value: "Unmount EFI", comment: "")
                         : NSLocalizedString("storage.efi.mount", value: "Mount EFI", comment: ""))
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isProcessingEFI)
        }
        
        if let efiError {
            Text(efiError)
                .font(.system(size: 11))
                .foregroundColor(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    private func toggleEFI(_ efi: EFIPartitionInfo) {
        guard !isProcessingEFI else { return }
        isProcessingEFI = true
        efiError = nil
        let mountPoint = drive.mountPoint
        Task {
            do {
                if efi.isMounted {
                    try await StorageHardwareInspector.unmountEFI(efi)
                } else {
                    try await StorageHardwareInspector.mountEFI(efi)
                }
            } catch is CancellationError {
                // Password dialog cancelled: nothing to report
            } catch {
                efiError = error.localizedDescription
            }
            efiInfo = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.efiPartition(forMountPoint: mountPoint)
            }.value
            isProcessingEFI = false
        }
    }

    // Data already known from the drive list, shown while the hardware details load
    private var baseItems: [StorageDetailItem] {
        [
            StorageDetailItem(key: NSLocalizedString("storage.key.mount_point", value: "Mount Point", comment: ""), value: drive.mountPoint),
            StorageDetailItem(key: NSLocalizedString("storage.key.filesystem", value: "File System", comment: ""), value: drive.fileSystem),
            StorageDetailItem(key: NSLocalizedString("storage.key.protocol", value: "Protocol", comment: ""), value: drive.connectionProtocol)
        ]
    }

    @ViewBuilder
    private func detailsGrid(items: [StorageDetailItem]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(items) { item in
                GridRow {
                    Text(item.key + ":")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .gridColumnAlignment(.trailing)

                    Text(item.value)
                        .font(.system(size: 12))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .gridColumnAlignment(.leading)
                }
            }
        }
    }
}
