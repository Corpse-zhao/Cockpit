import SwiftUI

/// 投屏到九号仪表的设置面板。
/// 目标： Cockpit 整屏 → 九号 5 寸（848x480 / 20fps / H.264）
struct CastSettingsView: View {
    @EnvironmentObject var caster: CockpitCastEngine
    @AppStorage("cast_host") private var host = "192.168.1.1"
    @AppStorage("cast_auto") private var autoCast = false
    @AppStorage("cast_avoid_enabled") private var avoidEnabled = true
    @AppStorage("cast_avoid_strength") private var avoidStrength = 26.0
    @State private var showDiag = false
    @State private var showAvoid = false

    private var diagText: String { Diag.tail(14) }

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

            DisclosureGroup("避开右上角 P 挡遮挡", isExpanded: $showAvoid) {
                Toggle("开启（柔化右上角表盘弧段）", isOn: $avoidEnabled)
                HStack {
                    Text("柔化强度").frame(width: 70, alignment: .leading)
                    Slider(value: $avoidStrength, in: 8...60, step: 2)
                    Text("\(Int(avoidStrength))").frame(width: 28, alignment: .trailing)
                        .font(.caption.monospacedDigit())
                }
                Button("恢复默认（强度 26）") { avoidStrength = 26 }
                    .font(.caption)
                Text("九号仪表固件会在右上角叠一块 P 挡/状态卡片，盖住表盘 100–140 那段。开启后只把那一小片柔化淡入背景，速度/功率/电压读数都在左侧不受影响，整体画面不缩放。改完重启投屏生效。")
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
