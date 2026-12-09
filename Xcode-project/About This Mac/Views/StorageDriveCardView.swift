//
//  StorageDriveCardView.swift
//  About This Mac
//
//  Card shown for each volume in the Storage tab carousel, with its eject button.
//

import AppKit
import SwiftUI

// MARK: - Storage Drive Card

struct StorageDriveCardView: View {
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
