import SwiftUI

/// 投屏模式：数据卡片 + 三个小圆（避开九号仪表 P 挡卡片）。
/// self-contained，手机模式不加载这条路径。
struct NeonCastDashboard: View {
    @EnvironmentObject var caster: CockpitCastEngine

    var progress: Double
    var maxSpeed: Double
    var speed: Double
    var powerKW: Double
    var temp: Double?
    var voltage: Double
    var safeInset: CGFloat   // 投屏时 0.185（内容预置中间 81.5% 安全区）

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            let safeW = W * (1 - safeInset)
            ZStack {
                HStack(spacing: 0) {
                    NeonStatusPanel()
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0).frame(width: 360)
                }
                .padding(.horizontal, 16)
                // 顶部要让出九号固件那条系统栏（电量/时间/图标），
                // 不然它会把面板第一行「控制器名 + 蓝牙已连接」盖掉。
                .padding(.top, H * 0.075)
                .padding(.bottom, 8)

                NeonCastGauge(progress: progress, speed: speed, powerKW: powerKW, temp: temp, voltage: voltage, maxSpeed: maxSpeed)

                // 投屏模式下标签栏已隐藏，用一个很淡的返回/停止胶囊兜住导航。
                // 放在最顶部一条：投到仪表上正好被九号固件那条系统栏（电量/时间）压住，
                // 所以在仪表上看不见，只在手机上可见。
                VStack {
                    HStack(spacing: 10) {
                        exitPill(title: caster.isRunning ? "■ 停止投屏" : "← 退出投屏模式") {
                            if caster.isRunning { caster.stop() }
                            caster.castMode = false
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 16)
                    .padding(.top, H * 0.018)
                    Spacer(minLength: 0)
                }
            }
            .frame(width: safeW, height: H)
            .clipped()
            .frame(width: W, height: H)
            // 预览时把「投到仪表上会被裁掉」的两条区域压暗，所见即所得
            .overlay(alignment: .center) {
                if !caster.castActive && safeInset > 0 {
                    HStack(spacing: 0) {
                        Color.black.opacity(0.45).frame(width: W * safeInset / 2)
                        Color.clear
                        Color.black.opacity(0.45).frame(width: W * safeInset / 2)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private func exitPill(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.55))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(Color.black.opacity(0.22))
                )
        }
        .buttonStyle(.plain)
    }
}

struct NeonCastGauge: View {
    var progress: Double        // 0...1
    var speed: Double
    var powerKW: Double
    var temp: Double?
    var voltage: Double
    var maxSpeed: Double        // 满量程车速，默认 140

    @AppStorage("theme_id") private var themeID = ThemePreset.pink.rawValue
    private var theme: ThemePreset { ThemeStore.preset(for: themeID) }


    /// 大圆表盘已丢弃：改为围绕仪表 P 挡卡片的三个小圆。
    ///
    /// 坐标是「安全区」内的比例（safeInset 之后那块，投到仪表上不会被裁）。
    /// 实拍标定：P 挡卡片在安全区里占 x0.78~1.00 / y0.09~0.60（底边比早期估计低，
    /// 之前电压圆的上沿被它切掉一块，所以整排往下压）。
    /// 排列是一个规整的「L」：
    ///   速度 / 功率 上下垂直（同一个 x）
    ///   功率 / 电压 左右平行（同一个 y，且圆心 y 必须 > 卡片底边 + 半径）
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // 圆直径：安全区宽的 19.4%，落到 848×480 上约 165px
            // （投屏模式下标签栏已隐藏，纵向才有位置放这个尺寸）
            let d = min(w * 0.194, h * 0.36)
            // 三圆的公共坐标轴：竖列 x、横排 y
            let colX = w * 0.585
            let rowY = h * 0.80

            ZStack(alignment: .topLeading) {
                // 速度：大号圆，竖列上半（P 挡卡片左侧）
                dial(value: Fmt.speed(speed), unit: "km/h", d: d,
                     accent: theme.accent, big: true)
                    .position(x: colX, y: h * 0.28)

                // 功率：竖列下半，与电压同一水平线
                dial(value: String(format: "%.2f", powerKW), unit: "kW", d: d,
                     accent: theme.needle, big: false)
                    .position(x: colX, y: rowY)

                // 电压：右下（P 挡卡片正下方的空白），与功率同一水平线
                dial(value: String(format: "%.1f", voltage),
                     unit: "V" + tempSuffix, d: d, accent: theme.accent, big: false)
                    .position(x: colX + d * 1.50, y: rowY)
            }
            .frame(width: w, height: h)
        }
    }

    private func dial(value: String, unit: String, d: CGFloat,
                      accent: Color, big: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.62))
            Circle()
                .stroke(accent.opacity(0.85), lineWidth: 2)
            Circle()
                .stroke(accent.opacity(0.22), lineWidth: 6)
                .blur(radius: 4)
            VStack(spacing: d * 0.015) {
                Text(value)
                    .font(.system(size: d * (big ? 0.34 : 0.30),
                                  weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(unit)
                    .font(.system(size: d * 0.13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, d * 0.03)
        }
        .frame(width: d, height: d)
        .shadow(color: accent.opacity(0.25), radius: 8)
    }

    /// 电压圆的副标题：V · 26℃
    private var tempSuffix: String {
        guard let t = temp else { return "" }
        return String(format: " · %.0f℃", t)
    }
}

