//
//  ViewControllerStorage.swift
//  About This Mac
//
//  Created by iTGemini on 08.11.2026.
//

import AppKit
import SwiftUI

// MARK: - Carousel Entries

/// A card of the Storage carousel: a mounted volume or a Thunderbolt / USB4 bus.
enum StorageCarouselEntry: Identifiable {
    case drive(DriveItem)
    case thunderbolt(ThunderboltBusItem)

    var id: String {
        switch self {
        case .drive(let drive): return "drive-\(drive.id)"
        case .thunderbolt(let bus): return bus.id
        }
    }
}

// MARK: - CLEAN AND STABLE SWIFTUI VIEW

struct StorageView: View {
    
    @StateObject private var driveManager = HCDriveManager.shared
    @State private var isAnimated = false
    @State private var currentDriveIndex: Int = 0
    // Popover details already read, by mount point; cleared each time the tab appears
    @State private var detailsCache: [String: [StorageDetailItem]] = [:]
    @State private var thunderboltBuses: [ThunderboltBusItem] = []

    /// Volumes first, then the Thunderbolt / USB4 buses
    private var entries: [StorageCarouselEntry] {
        driveManager.drives.map { .drive($0) } + thunderboltBuses.map { .thunderbolt($0) }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            if driveManager.drives.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
                
                HardwareCarouselView(items: entries, currentIndex: $currentDriveIndex) { entry in
                    switch entry {
                    case .drive(let drive):
                        StorageDriveCardView(
                            drive: drive,
                            isAnimated: isAnimated,
                            cachedDetails: $detailsCache[drive.mountPoint]
                        )
                    case .thunderbolt(let bus):
                        ThunderboltBusCardView(bus: bus, isAnimated: isAnimated)
                    }
                }
                
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            detailsCache.removeAll()
            driveManager.reloadDrives()
            reloadThunderbolt()
            withAnimation(.easeOut(duration: 0.2)) {
                isAnimated = true
            }
        }
    }

    private func reloadThunderbolt() {
        Task {
            thunderboltBuses = await Task.detached(priority: .utility) {
                ThunderboltBusInspector.buses()
            }.value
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
