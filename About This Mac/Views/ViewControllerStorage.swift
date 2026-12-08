//
//  ViewControllerStorage.swift
//  About This Mac
//
//  Created by iTGemini on 08.11.2026.
//

import AppKit
import SwiftUI

// MARK: - CLEAN AND STABLE SWIFTUI VIEW

struct StorageView: View {
    
    @StateObject private var driveManager = HCDriveManager.shared
    @State private var isAnimated = false
    @State private var currentDriveIndex: Int = 0
    // Popover details already read, by mount point; cleared each time the tab appears
    @State private var detailsCache: [String: [StorageDetailItem]] = [:]
    
    var body: some View {
        VStack(spacing: 0) {
            if driveManager.drives.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
                
                HStack(spacing: 16) {
                    chevronButton("chevron.left", enabled: currentDriveIndex > 0, action: previousDrive)
                    
                    // Display area for the current storage card
                    ZStack {
                        ForEach(Array(driveManager.drives.enumerated()), id: \.element.id) { index, drive in
                            if index == currentDriveIndex {
                                StorageDriveCardView(
                                    drive: drive,
                                    isAnimated: isAnimated,
                                    cachedDetails: $detailsCache[drive.mountPoint]
                                )
                                .transition(.asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)
                                ))
                            }
                        }
                    }
                    .frame(width: 295)
                    .pagingSwipe(dragMinimumDistance: 20, dragThreshold: 30, onPrevious: previousDrive, onNext: nextDrive)
                    
                    chevronButton("chevron.right", enabled: currentDriveIndex < driveManager.drives.count - 1, action: nextDrive)
                }
                .padding(.horizontal, 8)
                // Page indicator below the disc
                if driveManager.drives.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(0..<driveManager.drives.count, id: \.self) { index in
                            Circle()
                                .fill(index == currentDriveIndex ? Color.primary.opacity(0.7) : Color.primary.opacity(0.2))
                                .frame(width: 5, height: 5)
                                .onTapGesture {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        currentDriveIndex = index
                                    }
                                }
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                }
                
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            detailsCache.removeAll()
            driveManager.reloadDrives()
            withAnimation(.easeOut(duration: 0.2)) {
                isAnimated = true
            }
        }
        .onChange(of: driveManager.drives) {
            if currentDriveIndex >= driveManager.drives.count {
                currentDriveIndex = 0
            }
        }
    }
    
    // MARK: - Navigation
    
    private func chevronButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(enabled ? Color.primary : Color.secondary.opacity(0.2))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
    
    private func previousDrive() {
        guard currentDriveIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            currentDriveIndex -= 1
        }
    }
    
    private func nextDrive() {
        guard currentDriveIndex < driveManager.drives.count - 1 else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            currentDriveIndex += 1
        }
    }
    
}

// MARK: - Storage Drive Card + Popover

private struct StorageDriveCardView: View {
    let drive: DriveItem
    let isAnimated: Bool
    @Binding var cachedDetails: [StorageDetailItem]?
    @State private var showPopover = false
    @State private var isHovering = false
    @State private var isEjecting = false
    @State private var ejectError: String?

    var body: some View {
        let percentValue = Double(drive.percentage) / 100.0
        
        let tintColor: Color = {
            if percentValue >= 0.90 { return .red }
            if percentValue >= 0.75 { return .orange }
            return .accentColor
        }()
        
        let formattedFS: String = {
            let upper = drive.fileSystem.uppercased()
            if upper.contains("EXTENDED") || upper.contains("HFS") {
                return "HFS+"
            } else if upper.contains("MS-DOS") || upper.contains("FAT32") {
                return "FAT32"
            }
            return upper
        }()
        
        VStack(spacing: 12) {
            Image(systemName: drive.symbolName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(.primary)
                .frame(width: 80, height: 80)
                .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
                .padding(.top, 4)
            
            VStack(spacing: 4) {
                let statusText: String = {
                    if drive.isStartup {
                        let startupLabel = NSLocalizedString("storage.startup_disk", comment: "")
                        return "\(startupLabel), \(drive.connectionProtocol)"
                    } else {
                        return drive.connectionProtocol
                    }
                }()
                
                Text("\(drive.name) (\(statusText))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                
                if let os = drive.osVersion, !os.isEmpty {
                    Text(os)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary.opacity(0.55))
                        .lineLimit(1)
                }
                
                Text("\(drive.size) (\(drive.available) \(NSLocalizedString("storage.available", comment: "")))")
                    .font(.system(size: 12))
                    .foregroundColor(.primary.opacity(0.85))
                    .lineLimit(1)
            }
            
            Text(formattedFS)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.primary.opacity(0.55))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
//                .background(.quaternary, in: Capsule())
            
            VStack(spacing: 6) {
                ProgressView(value: min(percentValue, 1.0), total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(tintColor)
                    .frame(width: 245)
                
                Text(String(format: "%d%%", drive.percentage))
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(.primary)
            }
            .padding(.bottom, 4)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 16)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 15)
        )
        .background(
            RoundedRectangle(cornerRadius: 15)
                .fill(Color.black.opacity(isHovering ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(Color.white.opacity(isHovering ? 0.15 : 0.05), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if drive.isEjectable {
                EjectButton(isEjecting: isEjecting, action: ejectDrive)
                    .padding(10)
            }
        }
        .shadow(color: Color.black.opacity(0.1), radius: 15, x: 0, y: 2)
        .scaleEffect(isHovering ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .opacity(isAnimated ? 1 : 0)
        .scaleEffect(isAnimated ? 1 : 0.95)
        .onHover { hovering in
            isHovering = hovering
        }
        // Managed by SwiftUI: AppKit subviews (the linear ProgressView) reset a pushed NSCursor
        .pointerStyle(.link)
        .onTapGesture {
            showPopover.toggle()
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            DriveDetailsPopover(drive: drive, cachedDetails: $cachedDetails)
        }
        .alert(
            String(format: NSLocalizedString("storage.eject_error_title", comment: ""), drive.name),
            isPresented: Binding(get: { ejectError != nil }, set: { if !$0 { ejectError = nil } })
        ) {
            // No actions: SwiftUI adds a localized OK button
        } message: {
            Text(ejectError ?? "")
        }
    }

    private func ejectDrive() {
        guard !isEjecting else { return }
        isEjecting = true
        showPopover = false
        Task {
            do {
                // On success the unmount notification removes this card
                try await HCDriveManager.shared.eject(drive)
            } catch {
                ejectError = error.localizedDescription
            }
            isEjecting = false
        }
    }
}

// MARK: - Eject Button

private struct EjectButton: View {
    let isEjecting: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if isEjecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundColor(.primary.opacity(isHovering ? 0.95 : 0.65))
            .frame(width: 26, height: 26)
            .background(Circle().fill(Color.primary.opacity(isHovering ? 0.18 : 0.07)))
            .overlay(Circle().stroke(Color.primary.opacity(isHovering ? 0.3 : 0.12), lineWidth: 1))
            .scaleEffect(isHovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isEjecting)
        .help(NSLocalizedString("storage.eject", comment: ""))
        .onHover { isHovering = $0 }
    }
}

// MARK: - Popover Content

private struct DriveDetailsPopover: View {
    let drive: DriveItem
    @Binding var cachedDetails: [StorageDetailItem]?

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
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
        .task {
            guard cachedDetails == nil else { return }
            let mountPoint = drive.mountPoint
            let details = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.inspect(mountPoint: mountPoint)
            }.value
            cachedDetails = details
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


// MARK: CLASSIC APPKIT HOSTING CONTROLLER

class ViewControllerStorage: NSViewController {
    override func loadView() {
        let hostingView = NSHostingView(rootView: StorageView())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.view = hostingView
        
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: self.view.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor)
        ])
    }
}
