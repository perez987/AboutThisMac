//
//  ContentView.swift
//  About This Mac
//
//  Created by iTGemini on 23.09.2026.
//
import Foundation
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    
    var body: some View {
        Group {
            if appState.isDataLoaded {
                FakeSidebarLayout()
            } else {
                LoadingView()
            }
        }
        .frame(minWidth: 732, minHeight: 420)
        .background(
            WindowAccessor { window in
                window.setFrameAutosaveName("AboutThisMacMainWindow")
            }
        )
    }
    
    // MARK: - Loading View
    
    struct LoadingView: View {
        @State private var isVisible = false
        
        var body: some View {
            VStack(spacing: 16) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                Text(NSLocalizedString("loading.data.message", comment: "Loading data message"))
                    .font(.title3)
                    .foregroundColor(.primary)
            }
            .padding(32)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            }
            .opacity(isVisible ? 1 : 0)
            .scaleEffect(isVisible ? 1 : 0.95)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial)
            .onAppear {
                withAnimation(.easeOut(duration: 0.4)) {
                    isVisible = true
                }
            }
        }
    }
    
    // MARK: - Fake Sidebar Layout
        
        struct FakeSidebarLayout: View {
            @EnvironmentObject private var appState: AppState
            @State private var screenRefreshID = UUID()
            @State private var volumeRefreshID = UUID()
            @FocusState private var isMenuFocused: Bool
            
            var body: some View {
                HStack(spacing: 0) {
                    // ── Sidebar ─────
                    if appState.isSidebarVisible {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(AppSection.allCases) { section in
                                SidebarRow(
                                    section: section,
                                    isSelected: appState.selectedSection == section
                                )
                                .id(
                                    section == .displays ? "\(section.id)-\(screenRefreshID)" :
                                    (section == .storage ? "\(section.id)-\(volumeRefreshID)" : "\(section.id)")
                                )
                                .onTapGesture {
                                    withAnimation(.easeInOut(duration: 0.45)) {
                                        appState.selectedSection = section
                                    }
                                    isMenuFocused = true
                                }
                            }
                            Spacer()
                        }
                        .padding(.top, 8)
                        .padding(.horizontal, 8)
                        .frame(width: 194)
                        .frame(maxHeight: .infinity)
                        .focusable()
                        .focused($isMenuFocused)
                        .focusEffectDisabled()
                        .onMoveCommand { direction in
                            moveSelection(direction: direction)
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    
                    // ── Content area on the right ─────
                    detailView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(appState.selectedSection)
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity
                            )
                        )
                }
                .background(.ultraThinMaterial)
                .onAppear {
                    isMenuFocused = true
                }
                .onChange(of: appState.isSidebarVisible) { oldValue, newValue in
                    if newValue {
                        DispatchQueue.main.async {
                            isMenuFocused = true
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                    screenRefreshID = UUID()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
                    volumeRefreshID = UUID()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
                    volumeRefreshID = UUID()
                }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.45)) {
                                appState.isSidebarVisible.toggle()
                            }
                        } label: {
                            Image(systemName: "sidebar.leading")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        .help(NSLocalizedString("toolbar.toggle_sidebar", comment: "Toggle Sidebar"))
                    }
                }
            }
            
            @ViewBuilder
            private var detailView: some View {
                switch appState.selectedSection {
                case .overview, .none:
                    OverviewView()
                case .displays:
                    DisplaysView()
                case .storage:
                    StorageView()
                case .audio:
                    AudioView()
                case .network:
                    NetworkView()
                case .bluetooth:
                    BluetoothView()
                case .thermal:
                    ThermalView()
                case .support:
                    SupportView()
                }
            }
        
        // MARK: - Arrow-key movement logic (MoveCommand)
        
        private func moveSelection(direction: MoveCommandDirection) {
            let sections = AppSection.allCases
            
            let currentSection = appState.selectedSection ?? .overview
            guard let currentIndex = sections.firstIndex(of: currentSection) else { return }
            
            switch direction {
            case .up:
                if currentIndex > 0 {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        appState.selectedSection = sections[currentIndex - 1]
                    }
                }
            case .down:
                if currentIndex < sections.count - 1 {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        appState.selectedSection = sections[currentIndex + 1]
                    }
                }
            default:
                break
            }
        }
    }
    
    
    // MARK: - Sidebar Row
       
       private struct SidebarRow: View {
           let section: AppSection
           let isSelected: Bool
           
           @State private var isHovered = false
           
           var body: some View {
               HStack(spacing: 8) {
                   Capsule()
                       .fill(Color.accentColor)
                       .frame(width: 3, height: 16)
                       .opacity(isSelected ? 1 : 0)
                       .animation(.easeInOut(duration: 0.3), value: isSelected)
                   
                   Label {
                       Text(section.title)
                   } icon: {
                       if section == .bluetooth, let btImage = NSImage(named: NSImage.bluetoothTemplateName) {
                           Image(nsImage: btImage)
                               .resizable()
                               .aspectRatio(contentMode: .fit)
                               .frame(width: 14, height: 14)
                       } else {
                           Image(systemName: section.systemImage)
                       }
                   }
                   .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                   .lineLimit(1)
                   .truncationMode(.tail)
                   .foregroundColor(isSelected ? .primary : (isHovered ? Color.primary.opacity(0.85) : .secondary))
                   .frame(maxWidth: .infinity, alignment: .leading)
               }
               .padding(.leading, 6)
               .padding(.trailing, 10)
               .padding(.vertical, 6)
               .background(
                   RoundedRectangle(cornerRadius: 6)
                       .fill(isSelected
                             ? Color.accentColor.opacity(0.18)
                             : (isHovered ? Color.primary.opacity(0.08) : Color.clear))
               )
               .contentShape(Rectangle())
               .help(section.tooltip)
               .onHover { hovering in
                   withAnimation(.easeInOut(duration: 0.15)) {
                       isHovered = hovering
                   }
               }
           }
       }
   }

// MARK: - Window Accessor (MainActor Isolated)

struct WindowAccessor: NSViewRepresentable {
    var onWindowBind: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindowBind(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
