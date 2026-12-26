import CoreLocation
import SwiftUI

struct RoutePlannerSheet: View {
    @Binding var start: CLLocationCoordinate2D?
    @Binding var end: CLLocationCoordinate2D?
    @Binding var isRouting: Bool
    var onBuild: () -> Void
    var onPlay: () -> Void
    var onImportGPX: () -> Void
    var onExportGPX: () -> Void
    var onUseDrawn: () -> Void

    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("道路路线") {
                    Button("将当前大头针 / 模拟点设为起点") {
                        start = session.simulated ?? session.pin
                    }
                    Button("将当前大头针设为终点") {
                        end = session.pin
                    }
                    LabeledContent("起点") {
                        Text(coordText(start)).font(.caption.monospaced())
                    }
                    LabeledContent("终点") {
                        Text(coordText(end)).font(.caption.monospaced())
                    }
                    Button {
                        onBuild()
                    } label: {
                        if isRouting {
                            ProgressView()
                        } else {
                            Label("沿真实道路生成路线", systemImage: "road.lanes")
                        }
                    }
                    .disabled(isRouting)
                }

                Section("手绘 / 自动播放 / GPX") {
                    Button {
                        onUseDrawn()
                    } label: {
                        Label("采用地图手绘折线", systemImage: "scribble.variable")
                    }
                    Button(action: onPlay) {
                        Label("自动沿路线移动（不需走路）", systemImage: "play.fill")
                    }
                    Button(action: onImportGPX) {
                        Label("导入 GPX 轨迹", systemImage: "square.and.arrow.down")
                    }
                    Button(action: onExportGPX) {
                        Label("导出 GPX 轨迹", systemImage: "square.and.arrow.up")
                    }
                }

                Section {
                    Text("生成或导入路线后，关闭此面板并点击地图上的「计步行走」，即可靠真人脚步沿该路线推进。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("路线规划")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func coordText(_ c: CLLocationCoordinate2D?) -> String {
        guard let c else { return "—" }
        return String(format: "%.5f, %.5f", c.latitude, c.longitude)
    }
}
