import SwiftUI

/// 投屏到九号仪表的设置面板。
/// 目标： Cockpit 整屏 → 九号 5 寸（848x480 / 20fps / H.264）
struct CastSettingsView: View {
    @EnvironmentObject var caster: CockpitCastEngine
    @AppStorage("cast_host") private var host = "192.168.1.1"
    @AppStorage("cast_auto") private var autoCast = false
    @AppStorage("cast_inset_top") private var insetTop = 48
    @AppStorage("cast_inset_bottom") private var insetBottom = 0
    @AppStorage("cast_inset_left") private var insetLeft = 0
    @AppStorage("cast_inset_right") private var insetRight = 0
    @State private var showDiag = false
    @State private var showInsets = false

    private var diagText: String { Diag.tail(14) }

    private func insetRow(_ label: String, value: Binding<Int>, max: Int) -> some View {
        HStack {
            Text(label).frame(width: 40, alignment: .leading)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0) }
            ), in: 0...Double(max), step: 4)
            Text("\(value.wrappedValue)").frame(width: 36, alignment: .trailing)
                .font(.caption.monospacedDigit())
        }
    }

    var body: some View {
        Section {
            HStack {
                Text("仪表 IP")
                Spacer()
                TextField("192.168.1.1", text: $host)
                    .keyboardType(.decimalPad)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 200)
                    .disabled(caster.isRunning || caster.isProbing)
                    .foregroundColor(caster.isRunning ? .gray : .primary)
            }

            HStack(spacing: 10) {
                Button {
                    if caster.isRunning {
                        caster.stop()
                    } else {
                        caster.start(host: host)
                    }
                } label: {
                    Label(caster.isRunning ? "停止投屏" : "开始投屏",
                          systemImage: caster.isRunning ? "stop.circle.fill" : "play.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(caster.isRunning ? .red : .green)

                Button {
                    if caster.isProbing {
                        caster.stopProbe()
                    } else {
                        caster.startProbe(host: host)
                    }
                } label: {
                    Label(caster.isProbing ? "停止探活" : "探活自动开投",
                          systemImage: caster.isProbing ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(caster.isProbing ? .orange : .blue)
            }

            Toggle("打开 App 后自动探活", isOn: $autoCast)
                .onChange(of: autoCast) { enabled in
                    if enabled {
                        caster.startProbe(host: host)
                    } else {
                        caster.stopProbe()
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                Label(caster.statusText, systemImage: caster.isRunning
                      ? "checkmark.circle.fill" : "circle")
                    .font(.caption)
                if caster.isRunning || caster.isProbing {
                    HStack(spacing: 12) {
                        Text("帧 \(caster.sentFrames)")
                        Text("包 \(caster.sentPackets)")
                        Text("pong \(caster.pongCount)")
                        if caster.lastRTTMs >= 0 {
                            Text("RTT \(caster.lastRTTMs)ms")
                        }
                        Text("实测 \(caster.measuredFps)fps")
                    }
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }
                if !caster.dashboardReport.isEmpty {
                    Text(caster.dashboardReport)
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                Text("本机 \(caster.localIPText)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            DisclosureGroup("避开遮挡 · 安全边距（默认顶部 48px）", isExpanded: $showInsets) {
                insetRow("顶部", value: $insetTop, max: 160)
                insetRow("底部", value: $insetBottom, max: 160)
                insetRow("左侧", value: $insetLeft, max: 160)
                insetRow("右侧", value: $insetRight, max: 160)
                Button("恢复默认（顶部 48px）") {
                    insetTop = 48; insetBottom = 0; insetLeft = 0; insetRight = 0
                }
                .font(.caption)
                Text("仪表会叠一层状态栏遮住画面顶部；把这些值调大让画面缩进留白区，改完重启投屏生效。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            DisclosureGroup("诊断日志", isExpanded: $showDiag) {
                Text(diagText)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
            }

            Text("先在九号出行开启投屏导航让仪表进入接收态，再用「探活自动开投」；"
                 + "仪表一回包就自动开投。五寸仪表 IP 一般为 192.168.1.1，"
                 + "手机须与仪表连同一 Wi-Fi。声音留在手机。")
                .font(.caption2)
                .foregroundColor(.secondary)
        } header: {
            Label("投屏到九号仪表（整屏）", systemImage: "airplayvideo")
        }
    }
}
