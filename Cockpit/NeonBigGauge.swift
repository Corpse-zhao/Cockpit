import SwiftUI

// 原版霓虹大圆表盘（手机模式使用）。从 git 历史 v0.6.3 取回。
struct NeonBigGauge: View {

    var progress: Double        // 0...1

    var speed: Double

    var powerKW: Double

    var temp: Double?

    var voltage: Double

    var maxSpeed: Double        // 满量程车速，默认 140

    @AppStorage("theme_id") private var themeID = ThemePreset.pink.rawValue

    private var theme: ThemePreset { ThemeStore.preset(for: themeID) }

    private let sweep: Double = 270

    /// 主刻度数量：0,20,40…140 共 8 个

    private var majorCount: Int { 8 }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            gaugeContent(side: side)
        }
    }

    private func gaugeContent(side: CGFloat) -> some View {
        let R = side / 2 - side * 0.035
        let ring = side * 0.058
        let cx = side / 2
        let cy = side / 2
        let p = min(max(progress, 0), 1)
            ZStack {

                // 内圈底盘（深色圆 + 品红描边发光）

                Circle()

                    .fill(Color.black.opacity(0.55))

                    .frame(width: side * 0.64, height: side * 0.64)

                Circle()

                    .stroke(theme.accent.opacity(0.75), lineWidth: 2)

                    .frame(width: side * 0.64, height: side * 0.64)

                    .blur(radius: 5)

                Circle()

                    .stroke(theme.accent.opacity(0.35), lineWidth: 1)

                    .frame(width: side * 0.64, height: side * 0.64)

                // 轨道（270° 白弧）

                Circle()

                    .trim(from: 0, to: sweep / 360)

                    .stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: ring, lineCap: .butt))

                    .rotationEffect(.degrees(90))

                    .frame(width: R * 2, height: R * 2)

                // 进度（品红填充）——跟指针同步，表示车速占满量程的比例

                if p > 0.001 {

                    Circle()

                        .trim(from: 0, to: sweep / 360 * p)

                        .stroke(

                            LinearGradient(colors: theme.gradientColors,

                                           startPoint: .leading, endPoint: .trailing),

                            style: StrokeStyle(lineWidth: ring, lineCap: .butt)

                        )

                        .rotationEffect(.degrees(90))

                        .frame(width: R * 2, height: R * 2)

                }

                // 主刻度数字：0 / 20 / … / 140

                ForEach(0..<majorCount, id: \.self) { i in

                    let deg = 90 + sweep * Double(i) / Double(majorCount - 1)

                    let rad = deg * .pi / 180

                    let rr = R - ring * 0.95

                    Text("\(Int(maxSpeed) * i / (majorCount - 1))")

                        .font(.system(size: side * 0.046, weight: .semibold, design: .rounded))

                        .foregroundColor(.white.opacity(0.92))

                        .position(x: cx + cos(rad) * rr, y: cy + sin(rad) * rr)

                }

                // 次刻度（每个主刻度分 4 格）

                ForEach(0..<(majorCount * 4 - 3), id: \.self) { i in

                    let total = majorCount * 4 - 4

                    let deg = 90 + sweep * Double(i) / Double(total)

                    let rad = deg * .pi / 180

                    let r1 = R + ring * 0.52

                    let r2 = R + ring * 0.78

                    Path { path in

                        path.move(to: CGPoint(x: cx + cos(rad) * r1, y: cy + sin(rad) * r1))

                        path.addLine(to: CGPoint(x: cx + cos(rad) * r2, y: cy + sin(rad) * r2))

                    }

                    .stroke(Color.white.opacity(i % 4 == 0 ? 0.55 : 0.22),

                            lineWidth: i % 4 == 0 ? 1.6 : 1)

                }

                // 指针（按车速）

                Path { path in

                    let rad = (90 + sweep * p) * .pi / 180

                    path.move(to: CGPoint(x: cx, y: cy))

                    path.addLine(to: CGPoint(x: cx + cos(rad) * (R - ring * 0.2),

                                             y: cy + sin(rad) * (R - ring * 0.2)))

                }

                .stroke(theme.needle,

                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

                Circle()

                    .fill(theme.needle)

                    .frame(width: side * 0.028, height: side * 0.028)

                // 中心读数：速度为主，下面补功率与电压/温度（不再显示转速）

                VStack(spacing: 0) {

                    Text(Fmt.speed(speed))

                        .font(.system(size: side * 0.150, weight: .bold, design: .rounded))

                        .foregroundColor(.white)

                        .minimumScaleFactor(0.5)

                        .lineLimit(1)

                    Text("km/h")

                        .font(.system(size: side * 0.042))

                        .foregroundColor(.white.opacity(0.62))

                        .padding(.top, -side * 0.008)

                    divider(side: side)

                    Text(String(format: "%.2f", powerKW))

                        .font(.system(size: side * 0.082, weight: .semibold, design: .rounded))

                        .foregroundColor(.white.opacity(0.92))

                        .minimumScaleFactor(0.6)

                        .lineLimit(1)

                    Text("kW")

                        .font(.system(size: side * 0.036))

                        .foregroundColor(.white.opacity(0.55))

                    divider(side: side)

                    HStack(spacing: side * 0.045) {

                        Text(String(format: "%.1fV", voltage))

                        Text(tempText)

                    }

                    .font(.system(size: side * 0.042, weight: .medium, design: .monospaced))

                    .foregroundColor(.white.opacity(0.88))

                }

                .frame(width: side * 0.56)

            }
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

