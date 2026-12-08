//
//  NetworkView.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import SwiftUI
import Charts

struct NetworkView: View {
    @StateObject private var viewModel = NetworkViewModel()
    @State private var expandedInterfaceId: UUID? = nil
    @State private var hoveredInterfaceId: UUID? = nil
    
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    NetworkTrafficCardView(
                        downloadSpeed: viewModel.downloadSpeedBytes,
                        uploadSpeed: viewModel.uploadSpeedBytes,
                        history: viewModel.trafficHistory
                    )
                    
                    ForEach(viewModel.interfaces) { item in
                        networkRow(item)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    
    private func networkRow(_ item: NetworkInterfaceItem) -> some View {
        let isExpanded = expandedInterfaceId == item.id
        let isConnected = item.ipAddress != NSLocalizedString("network.disconnected", comment: "Disconnected status")
        let isHovered = hoveredInterfaceId == item.id
        
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        expandedInterfaceId = nil
                    } else {
                        expandedInterfaceId = item.id
                    }
                }
            }) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: item.systemIconName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isConnected ? .accentColor : .primary.opacity(0.45))
                        .frame(width: 24, height: 24, alignment: .center)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(item.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary)
                            
                            if item.name != item.bsdName && !item.name.contains("(\(item.bsdName))") {
                                Text("(\(item.bsdName))")
                                    .font(.system(size: 11))
                                    .foregroundColor(.primary.opacity(0.4))
                            }
                        }
                        
                        HStack(spacing: 4) {
                            Circle()
                                .fill(isConnected ? Color.green : Color.gray.opacity(0.6))
                                .frame(width: 8, height: 8)
                            
                            Text(isConnected ? NSLocalizedString("network.connected_status", comment: "") : NSLocalizedString("network.disconnected", comment: ""))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Spacer()
                    
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.primary.opacity(0.25))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Technical data section
            if isExpanded && isConnected {
                Divider()
                    .opacity(0.3)
                    .padding(.horizontal, 12)
                
                VStack(alignment: .leading, spacing: 6) {
                    if let controller = item.controller, !controller.isEmpty {
                        infoRow(
                            label: NSLocalizedString("network.controller", value: "Controller:", comment: ""),
                            value: controller
                        )
                    }
                    
                    if let driver = item.driver, !driver.isEmpty {
                        HStack(spacing: 8) {
                            Text(NSLocalizedString("network.driver", value: "Driver:", comment: ""))
                                .font(.system(size: 11))
                                .foregroundColor(.primary.opacity(0.5))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: 140, alignment: .leading)
                            
                            Text(driver)
                                .font(.system(size: 11))
                                .foregroundColor(.primary.opacity(0.85))
                                .textSelection(.enabled)
                            
                            if let isBuiltIn = item.isBuiltIn {
                                Text(isBuiltIn ? "Built-in" : "External")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(isBuiltIn ? .green : .orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule()
                                            .fill((isBuiltIn ? Color.green : Color.orange).opacity(0.15))
                                    )
                            }
                            Spacer()
                        }
                    }
                    
                    if item.linkSpeed != "—" {
                        infoRow(
                            label: NSLocalizedString("network.link_speed", value: "Link Speed:", comment: ""),
                            value: item.linkSpeed
                        )
                    }
                    
                    infoRow(
                        label: NSLocalizedString("network.ip_address", value: "IP Address:", comment: ""),
                        value: item.ipAddress
                    )
                    
                    if item.subnetMask != "—" {
                        infoRow(
                            label: NSLocalizedString("network.subnet_mask", value: "Subnet Mask:", comment: ""),
                            value: item.subnetMask
                        )
                    }
                    
                    if item.routerAddress != "—" {
                        infoRow(
                            label: NSLocalizedString("network.router", value: "Router:", comment: ""),
                            value: item.routerAddress
                        )
                    }
                    
                    if item.dnsServers != "—" && !item.dnsServers.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Text(NSLocalizedString("network.dns", value: "DNS Servers:", comment: ""))
                                .font(.system(size: 11))
                                .foregroundColor(.primary.opacity(0.5))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: 140, alignment: .leading)
                            
                            Text(item.dnsServers)
                                .font(.system(size: 11))
                                .foregroundColor(.primary.opacity(0.85))
                                .textSelection(.enabled)
                        }
                    }
                    
                    if item.ipv6Address != "—" {
                        HiddenValueRow(
                            label: NSLocalizedString("network.ipv6_address", value: "IPv6 Address:", comment: ""),
                            value: item.ipv6Address,
                            labelWidth: 140
                        )
                    }
                    
                    if item.macAddress != "—" {
                        HiddenValueRow(
                            label: NSLocalizedString("network.mac_address", value: "MAC Address:", comment: ""),
                            value: item.macAddress,
                            labelWidth: 140
                        )
                    }
                    
                    if let ssid = item.wifiSSID, !ssid.isEmpty {
                        infoRow(
                            label: NSLocalizedString("network.wifi_ssid", value: "Wi-Fi Network:", comment: ""),
                            value: ssid
                        )
                    }
                    if let phyMode = item.wifiPhyMode, !phyMode.isEmpty {
                        infoRow(
                            label: NSLocalizedString("network.wifi_phymode", value: "PHY Mode:", comment: ""),
                            value: phyMode
                        )
                    }
                    if let channel = item.wifiChannel, !channel.isEmpty {
                        let channelText = (item.wifiCountryCode != nil) ? "\(channel) (\(item.wifiCountryCode!))" : channel
                        infoRow(
                            label: NSLocalizedString("network.wifi_channel", value: "Wi-Fi Channel:", comment: ""),
                            value: channelText
                        )
                    }
                    if let signalNoise = item.wifiSignalNoise, !signalNoise.isEmpty {
                        infoRow(
                            label: NSLocalizedString("network.wifi_signal", value: "Signal / Noise:", comment: ""),
                            value: signalNoise
                        )
                    }
                    if let txRate = item.wifiTxRate, !txRate.isEmpty {
                        infoRow(
                            label: NSLocalizedString("network.wifi_txrate", value: "Tx Rate:", comment: ""),
                            value: txRate
                        )
                    }
                    if let airDrop = item.isAirDropSupported {
                        HStack(spacing: 8) {
                            Text("AirDrop / AWDL:")
                                .font(.system(size: 11))
                                .foregroundColor(.primary.opacity(0.5))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: 140, alignment: .leading)
                            
                            Text(airDrop
                                 ? NSLocalizedString("network.airdrop_supported", value: "Supported", comment: "")
                                 : NSLocalizedString("network.airdrop_unsupported", value: "Not Supported", comment: ""))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(airDrop ? .green : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill((airDrop ? Color.green : Color.secondary).opacity(0.15))
                            )
                            Spacer()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.01))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                if hovering {
                    hoveredInterfaceId = item.id
                } else {
                    hoveredInterfaceId = nil
                }
            }
        }
    }
    
    private func infoRow(label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.85))
                .textSelection(.enabled)
            Spacer()
        }
    }
}

private struct HiddenValueRow: View {
    let label: String
    let value: String
    let labelWidth: CGFloat
    @State private var isHidden = true
    
    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: labelWidth, alignment: .leading)
            
            HStack(spacing: 6) {
                if isHidden {
                    Text(String(repeating: "•", count: 11))
                        .font(.system(size: 11))
                        .foregroundColor(.primary.opacity(0.85))
                } else {
                    Text(value)
                        .font(.system(size: 11))
                        .foregroundColor(.primary.opacity(0.85))
                        .textSelection(.enabled)
                }
                
                Button(action: { isHidden.toggle() }) {
                    Image(systemName: isHidden ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Spacer()
        }
    }
}

struct NetworkTrafficCardView: View {
    let downloadSpeed: Double
    let uploadSpeed: Double
    let history: [NetworkTrafficPoint]
    private var maxSpeed: Double {
        max(history.map { $0.speedBytesPerSec }.max() ?? 1024, 1024)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "network")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(NSLocalizedString("network.title", value: "Network", comment: ""))
                    .font(.system(size: 14, weight: .bold))
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.cyan)
                    .frame(width: 7, height: 7)
                Text(NSLocalizedString("network.download", value: "Download", comment: ""))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                Spacer()
                Text(formatSpeed(downloadSpeed))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
            }
            Chart(history) { point in
                let isDownload = point.direction == "Download"
                let lineColor = isDownload ? Color.cyan : Color.orange
                AreaMark(
                    x: .value("Time", point.time),
                    y: .value("Speed", point.speedBytesPerSec),
                    series: .value("Direction", point.direction),
                    stacking: .unstacked
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [lineColor.opacity(0.22), lineColor.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.monotone)
                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Speed", point.speedBytesPerSec),
                    series: .value("Direction", point.direction)
                )
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(lineColor)
                .interpolationMethod(.monotone)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: -(maxSpeed * 0.03)...(maxSpeed * 1.15))
            .frame(height: 64)
            .clipped()
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text(NSLocalizedString("network.upload", value: "Upload", comment: ""))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                Spacer()
                Text(formatSpeed(uploadSpeed))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
    private func formatSpeed(_ bytesPerSec: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .decimal
        formatter.includesUnit = true
        formatter.isAdaptive = true
        let perSec = NSLocalizedString("network.per_sec", value: "/s", comment: "")
        return formatter.string(fromByteCount: Int64(bytesPerSec)) + perSec
    }
}

