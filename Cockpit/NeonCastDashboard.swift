import SwiftUI

/// 投屏模式：数据卡片 + 三个小圆（避开九号仪表 P 挡卡片）。
/// self-contained，手机模式不加载这条路径。
struct NeonCastDashboard: View {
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
                .padding(.vertical, 8)

                NeonCastGauge(progress: progress, speed: speed, powerKW: powerKW, temp: temp, voltage: voltage, maxSpeed: maxSpeed)
            }
            .frame(width: safeW, height: H)
            .clipped()
            .frame(width: W, height: H)
        }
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
    /// 位置按用户实拍红圈标定（仪表会把画面拉宽，故此处为逻辑画布比例）：
    /// 速度 x66%/y37%、功率 x62%/y67%、电压 x79%/y83%，
    /// 避开 P 挡卡片占据的右上 x73-98%/y19-73%。
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // 圆直径按整个屏幕宽度的 15%（仪表上投出来是约 170px 的小圆）
            let d = min(w * 0.15, h * 0.28)

            ZStack(alignment: .topLeading) {
                // 速度：红圈中心 x66% / y37%（P 挡卡片左上）
                dial(value: Fmt.speed(speed), unit: "km/h", d: d,
                     accent: theme.accent, big: true)
                    .position(x: w * 0.66 - d / 2, y: h * 0.37 - d / 2)

                // 功率：红圈中心 x62% / y67%（P 挡卡片左下）
                dial(value: String(format: "%.2f", powerKW), unit: "kW", d: d,
                     accent: theme.needle, big: false)
                    .position(x: w * 0.62 - d / 2, y: h * 0.67 - d / 2)

                // 电压：红圈中心 x79% / y83%（P 挡卡片正下方）
                dial(value: String(format: "%.1fV", voltage),
                     unit: tempText, d: d, accent: theme.accent, big: false)
                    .position(x: w * 0.79 - d / 2, y: h * 0.83 - d / 2)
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
            VStack(spacing: d * 0.01) {
                Text(value)
                    .font(.system(size: d * (big ? 0.30 : 0.25),
                                  weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(unit)
                    .font(.system(size: d * 0.10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.70))
                    .lineLimit(1)
            }
            .padding(.horizontal, d * 0.03)
        }
        .frame(width: d, height: d)
        .shadow(color: accent.opacity(0.25), radius: 8)
    }

    private var tempText: String {
        guard let t = temp else { return "—" }
        return String(format: "%.0f℃", t)
    }

    private func divider(side: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.42))
            .frame(width: side * 0.30, height: 1)
            .padding(.vertical, side * 0.026)
    }
}

