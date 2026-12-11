
//
//  ViewControllerSupport.swift
//  About This Mac
//
//  SwiftUI Support tab: quick-access links to macOS resources.
//

import SwiftUI

// MARK: - Support View

struct SupportView: View {
    @State private var isAnimated = false
    var index: Int = 0
    
    private let links: [(title: String, url: String)] = [
        (NSLocalizedString("support.macos_user_guide", comment: "macOS User Guide"), InitGlobVar.macOSUserGuideURL),
        (NSLocalizedString("support.mac_user_guide", comment: "Mac User Guide"), InitGlobVar.MacUserGuideURL),
        (NSLocalizedString("support.whats_new", comment: "What's New in macOS"), InitGlobVar.whatsNewInMacOSURL),
        (NSLocalizedString("support.apple_support", comment: "Apple Support"), InitGlobVar.AppleSupportURL),
        (NSLocalizedString("support.mac_basics", comment: "Mac Basics"), InitGlobVar.MacBasicsURL),        
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            
            VStack(spacing: 12) {
                ForEach(links, id: \.title) { link in
                    SupportLinkButton(title: link.title, urlString: link.url)
                }

                Divider()
                    .frame(maxWidth: 290)
                    .opacity(0.3)
                    .padding(.vertical, 2)

                Button {
                    SystemReportExporter.presentSavePanel()
                } label: {
                    Label(NSLocalizedString("support.export_report", value: "Export Report…", comment: ""),
                          systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)
                .help(NSLocalizedString("support.export_report_help", value: "Save a system report as Markdown, JSON or plain text", comment: ""))
            }
            .padding(.horizontal, 40)
            
            Spacer()
            
            Text(NSLocalizedString("support.credits", comment: "Support credits"))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .padding(.bottom, 14)
        }
        
        .opacity(isAnimated ? 1 : 0)
        .scaleEffect(isAnimated ? 1 : 0.95)
        .animation(
            .easeOut(duration: 0.4).delay(Double(index) * 0.04),
            value: isAnimated
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            isAnimated = true
        }
    }
}

// MARK: - Support Link Button

private struct SupportLinkButton: View {
    let title: String
    let urlString: String
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: openURL) {
            HStack {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 16)
                    .opacity(isHovered ? 1 : 0)
                    .animation(.easeInOut(duration: 0.15), value: isHovered)
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundColor(.blue)
                    .opacity(isHovered ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered
                          ? Color.accentColor.opacity(0.4)
                          : Color(NSColor.windowBackgroundColor).opacity(0.4))
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 290)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.45)) {
                isHovered = hovering
            }
        }
    }
    
    private func openURL() {
        guard let url = URL(string: urlString) else { return }
        if NSWorkspace.shared.open(url) {
        } else {
            print("Error: Failed to open URL: \(urlString)")
        }
    }
}
