//
//  ViewController.swift
//  About This Mac
//
//  SwiftUI Overview tab: macOS logo, version info, hardware specs, action buttons.
//

import AppKit
import SwiftUI

// MARK: - Overview View

struct OverviewView: View {
    @StateObject private var viewModel = OverviewViewModel()
    @State private var screenRefreshID = UUID()
    @EnvironmentObject private var appState: AppState
    
    var body: some View {
        let sidebarVisible = appState.isSidebarVisible
        VStack(alignment: .leading, spacing: 0) {
            
            VStack(spacing: 14) {
                headerSection
                    .frame(maxWidth: .infinity, alignment: sidebarVisible ? .leading : .center)

                Divider()
                    .opacity(0)
                
                specsSection
                    .frame(maxWidth: .infinity, alignment: sidebarVisible ? .leading : .center)
            }
            .padding(.all, 24)
            .background(
                RoundedRectangle(cornerRadius: 15)
                    .fill(.thinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 4)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            
            footerSection
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            viewModel.reloadLogo()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screenRefreshID = UUID()
        }
    }

    // MARK: - Header (logo + OS info)
    
    private var headerSection: some View {
        let symbolName = viewModel.logoSymbolName
        let hasCustomLogo = viewModel.hasCustomLogo
        
        return HStack(alignment: .top, spacing: 20) {
            
            Group {
                if hasCustomLogo {
                    Image(nsImage: viewModel.logoImage)
                        .resizable()
                        .renderingMode(.template)
                        .interpolation(.high)
                } else {
                    Image(systemName: symbolName)
                        .resizable()
                        .interpolation(.high)
                }
            }
            .aspectRatio(contentMode: .fit)
            .frame(width: 100, height: 85)
            .foregroundColor(.primary)
            .id(hasCustomLogo ? "customLogo" : symbolName)
            .transition(.opacity.combined(with: .scale(scale: 0.95)))
            
            VStack(alignment: .leading, spacing: 5) {
                Text(viewModel.osFullName)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                
                Text(viewModel.systemVersion)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .help(viewModel.osVersionTooltip)
                
                Text(viewModel.macModel)
                    .font(.system(size: 13))
                    .foregroundColor(.primary.opacity(0.65))
                    .help(viewModel.macModelTooltip)
            }
            .padding(.top, 8)
            
            if appState.isSidebarVisible {
                Spacer()
            }
        }
    }
    
    // MARK: - Specs Table
          
          private var processorLabelKey: String {
              #if arch(arm64)
              return "spec.chip"
              #else
              var ret: Int32 = 0
              var size = MemoryLayout<Int32>.size
              if sysctlbyname("sysctl.proc_translated", &ret, &size, nil, 0) == 0, ret == 1 {
                  return "spec.chip"
              }
              return "spec.processor"
              #endif
          }
          
          private var specsSection: some View {
              VStack(alignment: .leading, spacing: 7) {
                  SpecRow(
                      label: NSLocalizedString(processorLabelKey, comment: "Processor or Chip label"),
                      value: viewModel.cpu,
                      tooltip: viewModel.cpuTooltip
                  )
                  SpecRow(
                      label: NSLocalizedString("spec.memory", comment: "Memory label"),
                      value: viewModel.ram,
                      tooltip: viewModel.ramTooltip
                  )
                  SpecRow(
                      label: NSLocalizedString("spec.graphics", comment: "Graphics label"),
                      value: viewModel.graphics,
                      tooltip: viewModel.graphicsTooltip
                  )
                  DisplayRow(tooltip: viewModel.displayTooltip)
                      .id(screenRefreshID)
                  SpecRow(
                      label: NSLocalizedString("spec.startup_disk", comment: "Startup Disk label"),
                      value: viewModel.startupDisk,
                      tooltip: viewModel.startupDiskTooltip
                  )
                  SerialRow(viewModel: viewModel)
                  SpecRow(
                      label: NSLocalizedString("spec.bootloader", comment: "Bootloader label"),
                      value: viewModel.bootloader,
                      tooltip: viewModel.bootloaderTooltip
                  )
              }
          }
    
    // MARK: - Footer (buttons + credits)
    
    private var footerSection: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(spacing: 12) {
                Button(NSLocalizedString("button.system_report", comment: "System Report button")) {
                    viewModel.showSystemReport()
                }
                .buttonStyle(.bordered)
                .frame(minWidth: 130)
                .help(viewModel.systemReportButtonTooltip)
                
                Button(NSLocalizedString("button.software_update", comment: "Software Update button")) {
                    viewModel.showSoftwareUpdate()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
//                .frame(minWidth: 130)
                .help(viewModel.softwareUpdateButtonTooltip)
            }
            
            Spacer()
            
            Text(NSLocalizedString("credits.text", comment: "Credits text"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Spec Row

private struct SpecRow: View {
    let label: String
    let value: String
    let tooltip: String
    
    private let labelWidth: CGFloat = 140
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.primary.opacity(0.65))
                .frame(width: labelWidth, alignment: .trailing)
            
            Text(value)
                .font(.system(size: 13))
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(tooltip)
        }
    }
}

// MARK: - Serial Row (with show/hide toggle)

private struct SerialRow: View {
    @ObservedObject var viewModel: OverviewViewModel
    
    // The local state of the component. ALWAYS true (hidden) on startup.
    @State private var isSerialHidden: Bool = true
    private let labelWidth: CGFloat = 140
    private let fontSize: CGFloat = 13
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(NSLocalizedString("spec.serial_number", comment: "Serial Number label"))
                .font(.system(size: fontSize))
                .foregroundColor(.primary.opacity(0.65))
                .frame(width: labelWidth, alignment: .trailing)
            HStack(spacing: 6) {
                Group {
                    if isSerialHidden {
                        Text(String(repeating: "•", count: 12))
                            .font(.system(size: fontSize, weight: .bold))
                    } else {
                        Text(viewModel.serialNumber)
                            .font(.system(size: fontSize))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                    }
                }
                
                Button(action: { isSerialHidden.toggle() }) {
                    Image(systemName: isSerialHidden ? "eye.slash" : "eye")
                        .font(.system(size: fontSize - 2))
                        .foregroundColor(.primary.opacity(0.45))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(isSerialHidden ? "Show serial number" : "Hide serial number")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DisplayRow: View {
    let tooltip: String
    private let labelWidth: CGFloat = 140

    private var displays: [String] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return [NSLocalizedString("display.built_in", value: "Встроенный дисплей", comment: "Built-in display fallback")]
        }
        return screens.map { screen in
            let name = screen.localizedName
            let width = Int(screen.frame.width)
            let height = Int(screen.frame.height)
            return "\(name) (\(width) x \(height))"
        }
    }

    var body: some View {
        let labelKey = displays.count > 1 ? "spec.displays" : "spec.display"
        let fallbackLabel = displays.count > 1 ? "Дисплеи" : "Дисплей"

        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(NSLocalizedString(labelKey, value: fallbackLabel, comment: "Display or Displays label"))
                .font(.system(size: 13))
                .foregroundColor(.primary.opacity(0.65))
                .frame(width: labelWidth, alignment: .trailing)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(displays.enumerated()), id: \.offset) { _, display in
                    Text(display)
                        .font(.system(size: 13))
                        .foregroundColor(.primary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(tooltip)
        }
    }
}

// MARK: - View Model

class OverviewViewModel: ObservableObject {
    @Published var logoSymbolName: String = "desktopcomputer"
    @Published var logoImage: NSImage = .init()
    @Published var isSerialHidden: Bool = true
    @Published var hasCustomLogo: Bool = false
    
    let osFullName: String
    let systemVersion: String
    let macModel: String
    let cpu: String
    let ram: String
    let graphics: String
    let display: String
    let startupDisk: String
    let serialNumber: String
    let bootloader: String
    
    let osVersionTooltip: String
    let macModelTooltip: String
    let cpuTooltip: String
    let ramTooltip: String
    let graphicsTooltip: String
    let displayTooltip: String
    let startupDiskTooltip: String
    let serialTooltip: String
    let bootloaderTooltip: String
    let systemReportButtonTooltip: String
    let softwareUpdateButtonTooltip: String
    
    private let defaults = UserDefaults.standard
    
    init() {
        let t = Tooltips.shared
        
        osFullName = "\(HCVersion.shared.osPrefix) \(HCVersion.shared.osName)"
        systemVersion = "\(HCVersion.shared.osNumber) (\(HCVersion.shared.osBuildNumber))"
        
        let macName = HCMacModel.shared.macName
        let modelID = HCMacModel.shared.getModelIdentifier()
        let fullModel = "\(macName) - \(modelID)"
        macModel = fullModel.count > 60 ? macName : fullModel
        
        cpu = HCCPU.shared.getCPU()
        ram = HCRAM.shared.getRam()
        graphics = HCGPU.shared.getGPU()
        display = HCDisplay.shared.getDisp()
        startupDisk = HCStartupDisk.shared.getStartupDisk()
        serialNumber = HCSerialNumber.shared.getSerialNumber()
        bootloader = HCBootloader.shared.getBootloader()
        
        osVersionTooltip = t.osVersiontoolTip
        macModelTooltip = t.macModeltoolTip
        cpuTooltip = t.cputoolTip
        ramTooltip = t.ramtoolTip
        graphicsTooltip = t.graphicstoolTip
        displayTooltip = t.displaytoolTip
        startupDiskTooltip = t.startupDisktoolTip
        serialTooltip = t.serialToggletoolTip
        bootloaderTooltip = t.blVersiontoolTip
        systemReportButtonTooltip = t.btSysInfotoolTip
        softwareUpdateButtonTooltip = t.btSoftUpdtoolTip
        
        reloadLogo()
    }
    
    func reloadLogo() {
            if let path = defaults.string(forKey: "CustomLogoConstant"), !path.isEmpty {
                if let customImage = NSImage(contentsOfFile: path) {
                    customImage.isTemplate = true
                    self.logoImage = customImage
                    self.hasCustomLogo = true
                    return
                }
            }
        
            self.hasCustomLogo = false
            self.logoSymbolName = HCMacModel.shared.deviceSymbolName()
        }
    
    // MARK: - Navigation / Actions
    
    func showSystemReport() {
        NSWorkspace.shared.open(URL(fileURLWithPath: InitGlobVar.systemReportSP))
    }
    
    func showSoftwareUpdate() {
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if majorVersion >= 13, let url = URL(string: InitGlobVar.softwareUpdateURL) {
            NSWorkspace.shared.open(url)
        }
    }
}
