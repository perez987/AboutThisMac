//
//  ThermalView.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import SwiftUI
import Charts

private struct ThermalLineMark: ChartContent {
    let point: ThermalHistoryPoint
    var body: some ChartContent {
        LineMark(
            x: .value("Time", point.time),
            y: .value("Temperature", point.temperature)
        )
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .foregroundStyle(by: .value("Type", point.type == "CPU" ? "CPU" : "GPU"))
        .interpolationMethod(.catmullRom)
    }
}

private struct ThermalAreaMark: ChartContent {
    let point: ThermalHistoryPoint
    var body: some ChartContent {
        let baseColor = point.type == "CPU" ? Color.orange : Color.accentColor
        return AreaMark(
            x: .value("Time", point.time),
            yStart: .value("Baseline", 0.0),
            yEnd: .value("ValueEnd", point.temperature)
        )
        .foregroundStyle(
            LinearGradient(
                colors: [baseColor.opacity(0.12), baseColor.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .foregroundStyle(by: .value("Type", point.type == "CPU" ? "CPU" : "GPU"))
        .interpolationMethod(.catmullRom)
    }
}

struct ThermalView: View {
    @StateObject private var viewModel = ThermalViewModel()
    @State private var hoveredSensorId: UUID? = nil
    @State private var hoveredFanId: UUID? = nil
    @State private var hoveredPowerId: String? = nil
    @State private var selectedPoints: (cpu: ThermalHistoryPoint?, gpu: ThermalHistoryPoint?)?
    
    @State private var rawSelectedX: Date? = nil
    @State private var isShowingFanSettings = false
    
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                // List of temperature sensors (hide sensors with 0.0 °C)
                ForEach(viewModel.sensors.filter { $0.temperature > 0.1 }) { sensor in
                    let isHovered = hoveredSensorId == sensor.id
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: sensor.iconName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.accentColor)
                            .frame(width: 24, height: 24, alignment: .center)
                        Text(sensor.localizedName)
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text(String(format: "%.1f °C", sensor.temperature))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundColor(getTemperatureColor(sensor.temperature))
                        Circle()
                            .fill(getTemperatureColor(sensor.temperature))
                            .frame(width: 5, height: 5)
                            .padding(.trailing, 2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
                    )
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0)) {
                            hoveredSensorId = hovering ? sensor.id : nil
                        }
                    }
                }
                // Cooling / Fans Section (automatically hidden on fanless Macs)
                let activeFans = viewModel.fans.filter { $0.maxRpm > 0 }
                if !activeFans.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(NSLocalizedString("thermal.cooling_title", value: "COOLING", comment: "COOLING"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                            .padding(.leading, 4)
                            .padding(.top, 4)
                        
                        ForEach(activeFans) { fan in
                            let isHovered = hoveredFanId == fan.id
                            let fanColor = getFanColor(rpm: fan.rpm, maxRpm: fan.maxRpm)
                            
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: "fan.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 24, height: 24, alignment: .center)
                                Text(fan.name)
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                
                                Button {
                                    isShowingFanSettings = true
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(NSLocalizedString("thermal.fan_settings_tooltip", value: "Fan Settings", comment: ""))
                                .padding(.trailing, 4)
                                
                                Text("\(fan.rpm) RPM")
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .foregroundColor(fanColor)
                                    .frame(width: 82, alignment: .trailing)
                                Circle()
                                    .fill(fanColor)
                                    .frame(width: 5, height: 5)
                                    .padding(.trailing, 2)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
                            )
                            .onHover { hovering in
                                withAnimation(.easeInOut(duration: 0)) {
                                    hoveredFanId = hovering ? fan.id : nil
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                
                // Watt Section
                let powerItems = [
                    (NSLocalizedString("thermal.gpu_power", comment: "Graphics"), viewModel.gpuPower, "square.grid.3x3.fill"),
                    (NSLocalizedString("thermal.total_power", comment: "Total Power"), viewModel.totalPower, "bolt.fill"),
                    (NSLocalizedString("thermal.cpu_power", comment: "Processor"), viewModel.cpuPower, "cpu.fill")
                ].filter { $0.1 > 0.0 }
                
                if !powerItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(NSLocalizedString("thermal.power_title", comment: "POWER"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                            .padding(.leading, 4)
                            .padding(.top, 4)
                        
                        ForEach(powerItems, id: \.0) { name, value, icon in
                            let isHovered = hoveredPowerId == name
                            let unit = value >= 1.0 ? NSLocalizedString("thermal.unit_watt", comment: "Wt") : NSLocalizedString("thermal.unit_milliwatt", comment: "mW")
                            let formattedValue = value >= 1.0 ? String(format: "%.1f", value) : String(format: "%.0f", value * 1000.0)
                            
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 24, height: 24, alignment: .center)
                                Text(name)
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text("\(formattedValue) \(unit)")
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Circle()
                                    .foregroundColor(.blue)
                                    .frame(width: 5, height: 5)
                                    .padding(.trailing, 2)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
                            )
                            .onHover { hovering in
                                withAnimation(.easeInOut(duration: 0)) {
                                    hoveredPowerId = hovering ? name : nil
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                
                // Temperature history chart
                let validHistory = viewModel.history.filter { $0.temperature > 0.1 }
                let hasCpuHistory = validHistory.contains { $0.type == "CPU" }
                let hasGpuHistory = validHistory.contains { $0.type == "GPU" }
                
                VStack(alignment: .leading, spacing: 12) {
                    Text(NSLocalizedString("thermal.history_title", comment: "History chart title"))
                        .font(.system(size: 13, weight: .bold))
                    
                    if validHistory.isEmpty {
                        HStack {
                            Circle().fill(Color.orange).frame(width: 8, height: 8)
                            Text(String(localized: "thermal.cpu_e"))
                            Circle().fill(Color.blue).frame(width: 8, height: 8)
                            Text(String(localized: "thermal.gpu"))
                        }
                        .frame(height: 150)
                    } else {
                        Chart {
                            ForEach(validHistory) { point in
                                ThermalAreaMark(point: point)
                            }
                            ForEach(validHistory) { point in
                                ThermalLineMark(point: point)
                            }
                            if let selectedPoints = selectedPoints {
                                selectedPointMark(for: selectedPoints)
                            }
                        }
                        .chartForegroundStyleScale(["CPU": Color.orange, "GPU": Color.accentColor])
                        .chartLegend(.hidden)
                        .chartYScale(domain: 15...105)
                        .chartYAxis {
                            AxisMarks(position: .trailing, values: .stride(by: 20)) { value in
                                AxisGridLine()
                                AxisValueLabel()
                            }
                        }
                        .chartXAxis(.hidden)
                        .chartPlotStyle { $0.clipped() }
                        .frame(height: 150)
                        .padding(.top, 4)
                        .chartOverlay { proxy in
                            GeometryReader { geo in
                                Rectangle()
                                    .fill(Color.clear)
                                    .contentShape(Rectangle())
                                    .onContinuousHover { phase in
                                        switch phase {
                                        case .active(let location):
                                            guard location.x >= 0 && location.x <= geo.size.width else { return }
                                            if let date = proxy.value(atX: location.x, as: Date.self) {
                                                rawSelectedX = date
                                                
                                                let cpuPoint = validHistory
                                                    .filter { $0.type == "CPU" }
                                                    .min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) })
                                                
                                                let gpuPoint = validHistory
                                                    .filter { $0.type == "GPU" }
                                                    .min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) })
                                                if cpuPoint != nil || gpuPoint != nil {
                                                    selectedPoints = (cpu: cpuPoint, gpu: gpuPoint)
                                                }
                                            }
                                        case .ended:
                                            withAnimation(.easeOut(duration: 0)) {
                                                selectedPoints = nil
                                                rawSelectedX = nil
                                            }
                                        }
                                    }
                            }
                        }
                        
                        // Chart legend for active lines only
                        HStack(spacing: 12) {
                            if hasCpuHistory {
                                HStack(spacing: 5) {
                                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                                    Text("CPU")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                            }
                            if hasGpuHistory {
                                HStack(spacing: 5) {
                                    Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                                    Text("GPU")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(.all, 16)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor).opacity(0.4))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
                .padding(.top, 6)
            }
            .padding(.all, 24)
        }
        .sheet(isPresented: $isShowingFanSettings) {
            FanControlSheet(viewModel: viewModel)
        }
    }
    
    // Stylized point markers on mouse hover
    @ChartContentBuilder
    private func selectedPointMark(for points: (cpu: ThermalHistoryPoint?, gpu: ThermalHistoryPoint?)) -> some ChartContent {
        if let time = points.cpu?.time ?? points.gpu?.time {
            RuleMark(x: .value("Selected Time", time))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.secondary.opacity(0.4))
        }
        
        if let cpu = points.cpu {
            PointMark(
                x: .value("Selected Time", cpu.time),
                y: .value("Selected Temp", cpu.temperature)
            )
            .foregroundStyle(Color.orange)
        }
        
        if let gpu = points.gpu {
            PointMark(
                x: .value("Selected Time", gpu.time),
                y: .value("Selected Temp", gpu.temperature)
            )
            .foregroundStyle(Color.accentColor)
        }
        
        let anchorPoint: ThermalHistoryPoint? = {
            switch (points.cpu, points.gpu) {
            case let (cpu?, gpu?):
                return cpu.temperature >= gpu.temperature ? cpu : gpu
            case let (cpu?, nil):
                return cpu
            case let (nil, gpu?):
                return gpu
            default:
                return nil
            }
        }()
        
        if let anchor = anchorPoint {
            PointMark(
                x: .value("Selected Time", anchor.time),
                y: .value("Selected Temp", anchor.temperature)
            )
            .opacity(0)
            .annotation(
                position: .top,
                alignment: .center,
                spacing: 6,
                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
            ) {
                HStack(spacing: 6) {
                    if let cpu = points.cpu {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                            Text(String(format: "%.1f°C", cpu.temperature))
                        }
                    }
                    
                    if let gpu = points.gpu {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                            Text(String(format: "%.1f°C", gpu.temperature))
                        }
                    }
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color(NSColor.windowBackgroundColor))
                .cornerRadius(4)
                .shadow(color: Color.black.opacity(0.15), radius: 2, x: 0, y: 1)
            }
        }
    }
    
    // Helper function for dynamic color temperature
    private func getTemperatureColor(_ temp: Double) -> Color {
        if temp < 55.0 {
            return .green
        } else if temp < 75.0 {
            return .orange
        } else {
            return .red
        }
    }
    
    // Helper function for dynamic fan speed color
    private func getFanColor(rpm: Int, maxRpm: Int) -> Color {
        guard maxRpm > 0 else { return .green }
        let ratio = Double(rpm) / Double(maxRpm)
        if ratio < 0.6 {
            return .green
        } else if ratio < 0.85 {
            return .orange
        } else {
            return .red
        }
    }
}

struct FanControlSheet: View {
    @ObservedObject var viewModel: ThermalViewModel
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(NSLocalizedString("thermal.fan_control_title", value: "Cooling Control", comment: ""))
                    .font(.headline)
                Spacer()
                Button(NSLocalizedString("thermal.done", value: "Done", comment: "")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            
            Picker(NSLocalizedString("thermal.mode_title", value: "Mode", comment: ""), selection: $viewModel.controlMode) {
                ForEach(FanControlMode.allCases) { mode in
                    Text(mode.localizedName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: viewModel.controlMode) { _, newMode in
                let maxTemp = viewModel.sensors.map(\.temperature).max() ?? 40.0
                viewModel.applyFanControl(maxSystemTemp: maxTemp, forceAutoReset: newMode == .auto)
            }
            
            if viewModel.controlMode == .auto {
                Text(NSLocalizedString("thermal.auto_description", value: "Fan speed is automatically managed by macOS.", comment: ""))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 20)
                
            } else if viewModel.controlMode == .constant {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(NSLocalizedString("thermal.constant_speed", value: "Fixed Speed:", comment: ""))
                        Spacer()
                        Text("\(Int(viewModel.constantPercent))%")
                            .monospacedDigit()
                            .bold()
                    }
                    Slider(value: $viewModel.constantPercent, in: 0...100, step: 5)
                        .onChange(of: viewModel.constantPercent) { _, _ in
                            viewModel.applyFanControl(maxSystemTemp: 40)
                        }
                }
                .padding(.vertical, 12)
                
            } else if viewModel.controlMode == .curve {
                let tempLabel = NSLocalizedString("thermal.chart_temp", value: "Temperature", comment: "")
                let speedLabel = NSLocalizedString("thermal.chart_speed", value: "Speed", comment: "")
                
                VStack(alignment: .leading, spacing: 10) {
                    Chart(viewModel.curvePoints.sorted { $0.temp < $1.temp }) { point in
                        LineMark(
                            x: .value(tempLabel, point.temp),
                            y: .value(speedLabel, point.speed)
                        )
                        .foregroundStyle(Color.accentColor)
                        
                        PointMark(
                            x: .value(tempLabel, point.temp),
                            y: .value(speedLabel, point.speed)
                        )
                        .foregroundStyle(Color.orange)
                    }
                    .chartXScale(domain: 30...100)
                    .chartYScale(domain: 0...100)
                    .frame(height: 150)
                    
                    ForEach($viewModel.curvePoints) { $point in
                        HStack {
                            Text("\(Int(point.temp)) °C")
                                .frame(width: 48, alignment: .leading)
                                .monospacedDigit()
                            Slider(value: $point.speed, in: 0...100, step: 5)
                            Text("\(Int(point.speed))%")
                                .frame(width: 42, alignment: .trailing)
                                .monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            }
            
            HStack {
                Button(NSLocalizedString("thermal.reset_auto", value: "Reset to Auto", comment: "")) {
                    viewModel.controlMode = .auto
                    viewModel.applyFanControl(maxSystemTemp: 40, forceAutoReset: true)
                }
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

