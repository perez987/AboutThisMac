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
    
    // For tracking two-finger swipes on the trackpad
    @State private var scrollMonitor: Any?
    @State private var lastSwipeTime: Date = .distantPast
    
    var body: some View {
        VStack(spacing: 0) {
            if driveManager.drives.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
                
                HStack(spacing: 16) {
                    // Left shift arrow
                    Button(action: previousDrive) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(currentDriveIndex == 0 ? Color.secondary.opacity(0.2) : Color.primary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(currentDriveIndex == 0)
                    
                    // Display area for the current storage card
                    ZStack {
                        ForEach(Array(driveManager.drives.enumerated()), id: \.element.id) { index, drive in
                            if index == currentDriveIndex {
                                driveCard(drive: drive, index: index)
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)
                                    ))
                            }
                        }
                    }
                    .frame(width: 295)
                    .contentShape(Rectangle())
                    .gesture(
                        // Dragging with a mouse or with one finger while pressing down
                        DragGesture(minimumDistance: 20, coordinateSpace: .local)
                            .onEnded { value in
                                guard driveManager.drives.count > 1 else { return }
                                if value.translation.width < -30 {
                                    nextDrive()
                                } else if value.translation.width > 30 {
                                    previousDrive()
                                }
                            }
                    )
                    
                    // Right shift arrow
                    Button(action: nextDrive) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(currentDriveIndex == driveManager.drives.count - 1 ? Color.secondary.opacity(0.2) : Color.primary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(currentDriveIndex == driveManager.drives.count - 1)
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
            driveManager.reloadDrives()
            withAnimation(.easeOut(duration: 0.2)) {
                isAnimated = true
            }
            setupTrackpadSwipe()
        }
        .onDisappear {
            removeTrackpadSwipe()
        }
        .onChange(of: driveManager.drives) {
            if currentDriveIndex >= driveManager.drives.count {
                currentDriveIndex = 0
            }
        }
    }
    
    // MARK: - Navigation & Trackpad Swipe
    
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
    
    private func setupTrackpadSwipe() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard driveManager.drives.count > 1 else { return event }
            
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && abs(event.scrollingDeltaX) > 15 {
                let now = Date()
                if now.timeIntervalSince(lastSwipeTime) > 0.35 {
                    lastSwipeTime = now
                    if event.scrollingDeltaX < 0 {
                        nextDrive()
                    } else {
                        previousDrive()
                    }
                }
            }
            return event
        }
    }
    
    private func removeTrackpadSwipe() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }
    // Storage drive card component
    @ViewBuilder
    private func driveCard(drive: DriveItem, index: Int) -> some View {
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
                .foregroundColor(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
            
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
                .fill(Color.black.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(Color.white.opacity(0.05), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.1), radius: 15, x: 0, y: 2)
        .opacity(isAnimated ? 1 : 0)
        .scaleEffect(isAnimated ? 1 : 0.95)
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

