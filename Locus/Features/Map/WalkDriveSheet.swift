import CoreLocation
import SwiftUI

struct WalkDriveSheet: View {
    @ObservedObject var drive: PedometerDriveEngine
    let path: [CLLocationCoordinate2D]
    let isRouting: Bool

    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("walk.mode") private var mode: WalkMode = .route
    @AppStorage("walk.end") private var end: WalkEnd = .bounce
    @AppStorage("walk.stride") private var stride = 0.72
    @AppStorage("walk.fixed") private var fixed = false
    @AppStorage("walk.bearing") private var bearing = 0.0
    @State private var validation: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("室内测试") {
                    HStack {
                        metric("\(drive.steps)", "步")
                        metric(String(format: "%.2f", drive.speed), "米/秒")
                        metric(String(format: "%.1f", drive.traveled), "已推进 · 米")
                    }
                    Label(drive.status, systemImage: drive.speed > 0 ? "figure.walk" : "pause.circle")
                        .font(.subheadline)
                        .foregroundStyle(LocusTheme.accent)
                    if drive.steps > 0 {
                        Text(drive.usedStride ? "最近一批按备用步长估算" : "最近一批使用系统里程")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let message = validation ?? session.lastError {
                        Text(message).foregroundStyle(LocusTheme.statusWarn).font(.footnote)
                    }
                }
                if drive.running {
                    activeControls
                } else {
                    settings
                    Section {
                        Button("开始计步", action: start)
                            .disabled(!pairing.hasPairingFile || isRouting)
                        if !pairing.hasPairingFile { Text("请先在设置中完成配对。") }
                        if isRouting { Text("正在规划路线…") }
                    } footer: {
                        Text("室内来回踱步即可推进路线，手机朝向和转身不会改变路线方向。放进口袋锁屏后若发生后台恢复，下一步走动会自动续接，不会瞬移补走。")
                    }
                }
            }
            .navigationTitle("计步行走")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("查看地图") { dismiss() }
                }
            }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var settings: some View {
        Section {
            Picker("模式", selection: $mode) {
                ForEach(WalkMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, _ in validation = nil }
            if mode == .route {
                Picker("到达终点", selection: $end) {
                    ForEach(WalkEnd.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if path.count < 2 {
                    Text("请在地图上画出至少两个点，或在路线菜单规划路线、导入 GPX。")
                } else {
                    Text("从路线起点开始 · \(path.count) 个点")
                    if end == .loop {
                        Text("循环会用直线连接终点和起点，建议选择闭合路线。")
                    }
                }
            } else {
                Toggle("锁定朝向", isOn: $fixed)
                if fixed {
                    HStack {
                        Text(String(format: "%.0f°", bearing)).monospacedDigit()
                        Slider(value: $bearing, in: 0...359, step: 1)
                    }
                    Text("0° 北、90° 东、180° 南、270° 西。")
                } else {
                    Text("以手机磁北航向前进。平放手机对准方向后，可随时锁定。")
                }
                Text("从当前模拟位置或地图选点开始。")
            }
            Stepper(String(format: "备用步长 %.2f 米", stride), value: $stride, in: 0.30...1.20, step: 0.01)
        } footer: {
            Text("仅在系统里程缺失或异常时使用备用步长。没有新步数时不会推进。")
        }
    }

    @ViewBuilder private var activeControls: some View {
        Section(drive.mode.rawValue) {
            if let path = drive.route {
                ProgressView(value: path.progress, total: path.length)
                Text(String(format: "%@ · %.1f / %.1f 米", path.reversed ? "返程" : "前行",
                            path.progress, path.length))
            } else {
                LabeledContent("航向", value: drive.heading.map { String(format: "%.0f°", $0) } ?? "校准中")
                Toggle("锁定当前朝向", isOn: Binding(
                    get: { drive.locked },
                    set: { drive.setLocked($0) }
                ))
                .disabled(drive.locked ? !PedometerDriveEngine.supportsCompass : drive.heading == nil)
            }
        }
        Section {
            Button("结束计步，保持当前位置") { drive.stop("已结束计步 · 保持定位") }
            Button("停止模拟，恢复系统定位", role: .destructive) {
                session.stop(pairing: pairing)
            }
        } footer: {
            Text("关闭面板后继续计步。切换模式前请先结束计步。")
        }
    }

    private func start() {
        validation = nil
        let route: WalkRoute?
        let origin: CLLocationCoordinate2D
        if mode == .route {
            guard let plan = WalkRoute(path, end: end) else {
                validation = "请先准备一条包含不同坐标的有效路线。"
                return
            }
            route = plan
            origin = plan.points[0]
        } else {
            guard let start = session.simulated ?? session.pin else {
                validation = "请先在地图上选一个起点。"
                return
            }
            origin = start
            route = nil
        }
        session.startWalking(route: route, origin: origin, stride: stride,
                             fixedHeading: mode == .free && fixed ? bearing : nil, pairing: pairing)
    }
}
