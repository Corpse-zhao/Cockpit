import SwiftUI
import UIKit
import PhotosUI

// MARK: - 壁纸存储

enum WallpaperStore {
    static let key = "wallpaper_file"
    /// 原图（未裁剪）：留着它才能反复重新裁剪而不掉画质
    static let sourceName = "wallpaper_source.jpg"
    static let croppedName = "wallpaper.jpg"

    private static var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var url: URL? {
        guard let name = UserDefaults.standard.string(forKey: key), !name.isEmpty else { return nil }
        let u = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static var image: UIImage? {
        guard let u = url else { return nil }
        return UIImage(contentsOfFile: u.path)
    }

    /// 壁纸填充方式：false = 铺满（裁成屏幕比例），true = 完整显示（模糊边填充）
    static let fitKey = "wallpaper_fit"

    /// 仪表页真正显示的图：完整模式用**未裁剪的原图**，铺满模式用裁剪结果。
    /// 以前只有裁剪结果，一张 4:3 的照片要铺满 2.16:1 的横屏就得放大 62% 再裁掉上下，
    /// 看着就像「图被放大了一截」。
    static func displayImage(fit: Bool) -> UIImage? {
        fit ? (sourceImage ?? image) : image
    }

    /// 完整模式：不裁剪，直接把原图登记成壁纸（只做一次降质重编码）
    @discardableResult
    static func useFullImage() -> Bool {
        guard let src = sourceImage, let jpg = src.jpegData(compressionQuality: 0.92) else { return false }
        let u = dir.appendingPathComponent(croppedName)
        do {
            try jpg.write(to: u, options: .atomic)
            UserDefaults.standard.set(croppedName, forKey: key)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "wallpaper_version")
            return true
        } catch {
            return false
        }
    }

    /// 未经裁剪的原图
    static var sourceImage: UIImage? {
        let u = dir.appendingPathComponent(sourceName)
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        return UIImage(contentsOfFile: u.path)
    }

    /// 保存原图（只在「选新壁纸」时调用）。裁剪另走 saveCropped。
    @discardableResult
    static func saveSource(_ data: Data) -> Bool {
        let u = dir.appendingPathComponent(sourceName)
        do {
            if let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.94) {
                try jpg.write(to: u, options: .atomic)
            } else {
                try data.write(to: u, options: .atomic)
            }
            return true
        } catch {
            return false
        }
    }

    /// 保存裁剪结果，并 bump 版本号让仪表页刷新
    @discardableResult
    static func saveCropped(_ image: UIImage) -> Bool {
        let u = dir.appendingPathComponent(croppedName)
        guard let jpg = image.jpegData(compressionQuality: 0.88) else { return false }
        do {
            try jpg.write(to: u, options: .atomic)
            UserDefaults.standard.set(croppedName, forKey: key)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "wallpaper_version")
            return true
        } catch {
            return false
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(croppedName))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(sourceName))
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "wallpaper_version")
    }
}

// MARK: - 背景

struct WallpaperBackground: View {
    @AppStorage("wallpaper_version") private var version = 0.0
    @AppStorage("theme_id") private var themeID = ThemePreset.pink.rawValue
    @AppStorage("wallpaper_fit") private var fit = false

    private var theme: ThemePreset { ThemeStore.preset(for: themeID) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let img = WallpaperStore.displayImage(fit: fit) {
                    if fit {
                        // 完整模式：同一张图先铺一层模糊打底，再把整张按比例塞进来。
                        // 两边（或上下）的空档由模糊底填满，画面一点都不裁，也就不会被「放大」。
                        ZStack {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                                .blur(radius: 30)
                                .opacity(0.92)
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                    } else {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    // 左侧压暗保证数据可读，右侧保留壁纸亮度
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.78), location: 0.0),
                            .init(color: Color.black.opacity(0.55), location: 0.42),
                            .init(color: Color.black.opacity(0.22), location: 1.0)
                        ],
                        startPoint: .leading, endPoint: .trailing
                    )
                    // 主题色叠色，统一色调
                    theme.accent.opacity(0.16)
                } else {
                    LinearGradient(
                        colors: [theme.baseDark, theme.deep, theme.baseDark],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    Circle()
                        .fill(theme.accent.opacity(0.45))
                        .frame(width: geo.size.height * 1.1)
                        .blur(radius: 100)
                        .offset(x: geo.size.width * 0.28, y: -geo.size.height * 0.18)
                }
            }
            .id(version)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 圆环表盘

struct NeonGauge: View {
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

// MARK: - 左侧状态面板

struct NeonStatusPanel: View {
    @EnvironmentObject var central: CockpitCentral
    @EnvironmentObject var bms: BmsCentral
    @AppStorage("vehicle_label") private var vehicleLabel = ""
    /// 电机温度默认不开：没接电机温感的车这一格永远是 0.00 ℃。
    /// 关着的时候这一格显示相电流。
    @AppStorage("show_motor_temp") private var showMotorTemp = false
    @AppStorage("show_bms_strip") private var showBms = true
    @AppStorage("theme_id") private var themeID = ThemePreset.pink.rawValue

    @State private var showBmsDetail = false
    @State private var showBmsConnect = false

    private var theme: ThemePreset { ThemeStore.preset(for: themeID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            // 第一、二层：控制器
            block(title: "控制器",
                  note: central.lastFrameLength == 0 ? "未连接" : "帧长 \(central.lastFrameLength)",
                  noteColor: frameLengthColor,
                  accent: Color.white.opacity(0.50),
                  rows: controllerRows)
                .frame(maxHeight: .infinity)

            // 第三、四层：电池（BMS）。没接上就只留一条占位，控制器单独铺满
            if showBms {
                if bms.telemetry != nil {
                    block(title: "电池",
                          note: bmsNote,
                          noteColor: bmsNoteColor,
                          accent: Color(red: 0.2, green: 0.95, blue: 0.55),
                          rows: bmsRows,
                          onTap: { showBmsDetail = true })
                        .frame(maxHeight: .infinity)
                } else {
                    bmsOfflineRow
                }
            }

            footer
        }
        .sheet(isPresented: $showBmsDetail) {
            BmsDetailView().environmentObject(bms)
        }
        .sheet(isPresented: $showBmsConnect) {
            BmsConnectSheet().environmentObject(bms)
        }
    }

    // MARK: 电池未连接

    private var bmsOfflineRow: some View {
        Button {
            showBmsConnect = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "battery.0")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.38))
                Text("电池未连接")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.50))
                Text(bms.phase == .scanning ? "扫描中…" : "点这里连接 BMS")
                    .font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.30))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(.white.opacity(0.25))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color.white.opacity(0.13),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 一组两层

    private func block(title: String,
                       note: String?,
                       noteColor: Color,
                       accent: Color,
                       rows: [[TileSpec]],
                       onTap: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent)
                    .frame(width: 3, height: 9)
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
                if let note {
                    Text(note)
                        .font(.system(size: 8.5))
                        .foregroundColor(noteColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if onTap != nil {
                    Text("详情")
                        .font(.system(size: 8.5))
                        .foregroundColor(.white.opacity(0.35))
                }
            }

            VStack(spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, spec in
                            tile(spec)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }

    /// 一格数据
    private struct TileSpec {
        var key: String
        var value: String
        var color: Color
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(central.connectedName ?? "LBMC")
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(central.phase == .online ? Color(red: 0.2, green: 0.95, blue: 0.55) : .orange)
                        .frame(width: 6, height: 6)
                    Text(central.phase.rawValue)
                        .font(.system(size: 11))
                        .foregroundColor(central.phase == .online ? Color(red: 0.2, green: 0.95, blue: 0.55) : .orange)
                    if !vehicleLabel.isEmpty {
                        Text("·")
                            .foregroundColor(.white.opacity(0.35))
                        Text(vehicleLabel)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            Button {
                central.disconnect()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                    Text("断开").font(.system(size: 12))
                }
                .foregroundColor(theme.accentLight)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard()
    }

    private var footer: some View {
        HStack(spacing: 10) {
            // 速度来源：GPS / 轮速，各带一个图标一眼分清
            HStack(spacing: 5) {
                Image(systemName: sourceIcon)
                    .font(.system(size: 9))
                Text(central.speedSourceLabel)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(sourceColor)

            Spacer()

            // 帧长：挡位/转把 不显示时的第一手线索
            HStack(spacing: 4) {
                Text("帧长")
                    .font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.42))
                Text(central.lastFrameLength == 0 ? "—" : "\(central.lastFrameLength)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(frameLengthColor)
            }

            Spacer()

            HStack(spacing: 5) {
                Text("本次")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
                Text(String(format: "%.2f km", central.tripKm))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .glassCard()
    }

    private var sourceIcon: String {
        central.speedSourceLabel == "GPS" ? "location.fill" : "arrow.triangle.2.circlepath"
    }

    private var sourceColor: Color {
        central.speedSourceLabel == "GPS"
            ? Color(red: 0.2, green: 0.95, blue: 0.55)
            : Color(red: 1.0, green: 0.72, blue: 0.35)
    }

    /// 29 字节为标准长帧（转把+挡位齐全）；24～28 缺字段；<24 只剩基础量
    private var frameLengthColor: Color {
        let n = central.lastFrameLength
        if n == 0 { return .white.opacity(0.35) }
        if n >= 29 { return Color(red: 0.2, green: 0.95, blue: 0.55) }
        if n >= 25 { return .yellow }
        return Color(red: 1.0, green: 0.55, blue: 0.25)
    }

    // MARK: 控制器数据（第 1、2 层）

    private var controllerRows: [[TileSpec]] {
        let t = central.telemetry
        let fault = t?.fault ?? 0
        let watts = (t?.busVoltage ?? 0) * (t?.busCurrent ?? 0)

        // 第一排：母线电压 / 母线电流 / 功率(W) / 控制器温度
        let first: [TileSpec] = [
            TileSpec(key: "母线电压", value: t.map { Fmt.num($0.busVoltage, "V") } ?? "——", color: .white),
            TileSpec(key: "母线电流", value: t.map { Fmt.num($0.busCurrent, "A") } ?? "——",
                     color: (t?.busCurrent ?? 0) < -0.005
                       ? Color(red: 0.2, green: 0.95, blue: 0.55)
                       : ((t?.busCurrent ?? 0) > 0.005 ? theme.accentLight : .white)),
            // 功率直接用瓦，千瓦在踏板车上永远是个 0.xx 的小数，看着费劲
            TileSpec(key: "功率", value: t == nil ? "——" : String(format: "%.0f W", watts), color: .white),
            TileSpec(key: "控制器温度", value: Fmt.temp(t?.controllerTemp),
                     color: tempColor(t?.controllerTemp))
        ]

        // 第二排：相电流（手动开了电机温度就换成电机温度）/ 转速 / 定位精度 / 故障码
        let lead: TileSpec = showMotorTemp
            ? TileSpec(key: "电机温度", value: Fmt.temp(t?.motorTemp), color: tempColor(t?.motorTemp))
            : TileSpec(key: "相电流",
                       value: t.map { Fmt.num($0.phaseCurrentInferred, "A") } ?? "——",
                       color: .white)

        let second: [TileSpec] = [
            lead,
            TileSpec(key: "转速", value: t.map { "\($0.rpm)" } ?? "——", color: .white),
            TileSpec(key: "定位精度", value: gpsText, color: gpsColor),
            TileSpec(key: "故障码",
                     value: fault == 0 ? "状态良好" : String(format: "0x%04X", fault & 0xFFFF),
                     color: fault == 0 ? Color(red: 0.2, green: 0.95, blue: 0.55)
                                       : Color(red: 1.0, green: 0.28, blue: 0.30))
        ]
        return [first, second]
    }

    // MARK: 电池数据（第 3、4 层）

    private var bmsRows: [[TileSpec]] {
        guard let b = bms.telemetry else {
            let dim = Color.white.opacity(0.30)
            return [
                [TileSpec(key: "电量", value: "——", color: dim),
                 TileSpec(key: "总压", value: "——", color: dim),
                 TileSpec(key: "电池电流", value: "——", color: dim),
                 TileSpec(key: "电池功率", value: "——", color: dim)],
                [TileSpec(key: "压差", value: "——", color: dim),
                 TileSpec(key: "电池温度", value: "——", color: dim),
                 TileSpec(key: "剩余容量", value: "——", color: dim),
                 TileSpec(key: "健康 SOH", value: "——", color: dim)]
            ]
        }

        let green = Color(red: 0.2, green: 0.95, blue: 0.55)
        let powerKW = b.packVoltage * b.current / 1000.0
        let first: [TileSpec] = [
            TileSpec(key: "电量", value: "\(b.soc)%", color: socColor(b.soc)),
            TileSpec(key: "总压", value: String(format: "%.2f V", b.packVoltage), color: .white),
            TileSpec(key: "电池电流", value: String(format: "%+.2f A", b.current),
                     color: b.current > 0.05 ? green : (b.current < -0.05 ? theme.accentLight : .white)),
            TileSpec(key: "电池功率", value: String(format: "%+.2f kW", powerKW), color: .white)
        ]
        let second: [TileSpec] = [
            TileSpec(key: "压差", value: "\(Int((b.deltaV * 1000).rounded())) mV",
                     color: b.deltaV > 0.05 ? .orange : .white),
            TileSpec(key: "电池温度", value: "\(b.temps.first ?? b.mosTemp)℃",
                     color: cellTempColor(b.temps.first ?? b.mosTemp)),
            TileSpec(key: "剩余容量", value: String(format: "%.2f Ah", b.remainingAh), color: .white),
            // 有些蚂蚁板固件不填 SOH 字段，恒为 0，别让它看起来像坏了
            TileSpec(key: "健康 SOH", value: b.soh > 0 ? "\(b.soh)%" : "——",
                     color: b.soh > 0 ? .white : Color.white.opacity(0.30))
        ]
        return [first, second]
    }

    private var bmsNote: String {
        guard let b = bms.telemetry else {
            return bms.phase == .scanning ? "扫描中" : "未连接"
        }
        return "\(b.cellCount)S · \(b.temps.count) 温感"
    }

    private var bmsNoteColor: Color {
        guard bms.telemetry != nil else {
            return bms.phase == .scanning ? .orange : .white.opacity(0.35)
        }
        return Color(red: 0.2, green: 0.95, blue: 0.55)
    }

    private func socColor(_ soc: Int) -> Color {
        if soc <= 15 { return Color(red: 1.0, green: 0.28, blue: 0.30) }
        if soc <= 30 { return .orange }
        return Color(red: 0.2, green: 0.95, blue: 0.55)
    }

    private func cellTempColor(_ v: Int) -> Color {
        if v >= 55 { return Color(red: 1.0, green: 0.28, blue: 0.30) }
        if v >= 45 { return .orange }
        return .white
    }

    private var gpsText: String {
        if central.gpsActive {
            return String(format: "%.0f m", central.gpsAccuracyM)
        }
        if central.gpsAccuracyM > 0 {
            return String(format: "%.0f m", central.gpsAccuracyM)
        }
        return "搜索中"
    }

    private var gpsColor: Color {
        central.gpsActive ? Color(red: 0.2, green: 0.95, blue: 0.55)
            : Color(red: 1.0, green: 0.62, blue: 0.25)
    }

    private func tempColor(_ v: Double?) -> Color {
        guard let v else { return .white }
        if v >= 90 { return Color(red: 1.0, green: 0.28, blue: 0.30) }
        if v >= 70 { return .orange }
        return .white
    }

    @ViewBuilder
    private func tile(_ s: TileSpec) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(s.key)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.60))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text(s.value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundColor(s.color)
                .lineLimit(1)
                .minimumScaleFactor(0.42)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .glassCard()
    }
}

// MARK: - 毛玻璃卡片

struct GlassCardModifier: ViewModifier {
    var radius: CGFloat = 11

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius)
                            .fill(Color.black.opacity(0.32))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .stroke(NeonTheme.hairline, lineWidth: 0.8)
            )
    }
}

extension View {
    func glassCard(radius: CGFloat = 11) -> some View {
        modifier(GlassCardModifier(radius: radius))
    }
}

// MARK: - 霓虹主界面

struct NeonDashboard: View {
    @EnvironmentObject var central: CockpitCentral
    @EnvironmentObject var bms: BmsCentral
    @EnvironmentObject var caster: CockpitCastEngine
    @AppStorage("gauge_max_speed") private var maxSpeed = 140.0
    @AppStorage("boot_animation") private var bootAnimation = true

    @State private var hasBooted = false
    @State private var booting = false
    @State private var bootProgress: Double = 0
    @State private var bootSpeed: Double = 0
    @State private var revealCards = false
    @State private var appear = false
    @State private var bootTimer: Timer?

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            // 投屏模式：aspect-fill 会裁掉左右各约 9%（手机2.17:1→仪表1.77:1），
            // 内容预置中间 81.5% 安全区；手机模式：正常满屏。
            let safeW = caster.castActive ? W * 0.815 : W

            ZStack {
                WallpaperBackground()

                if caster.effectiveCastMode {
                    // ===== 投屏模式：数据卡片 + 三个小圆（避开 P 挡卡片）=====
                    ZStack {
                        HStack(spacing: 0) {
                            NeonStatusPanel()
                                .frame(maxWidth: .infinity)
                                .opacity(revealCards ? 1 : 0)
                                .offset(y: revealCards ? 0 : 10)
                            Spacer(minLength: 0).frame(width: 360)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)

                        NeonGauge(
                            progress: gaugeProgress,
                            speed: booting ? bootSpeed : central.speedKmh,
                            powerKW: booting ? 0 : (central.telemetry?.busVoltage ?? 0) * (central.telemetry?.busCurrent ?? 0) / 1000.0,
                            temp: booting ? nil : central.telemetry?.controllerTemp,
                            voltage: booting ? 0 : (central.telemetry?.busVoltage ?? 0),
                            maxSpeed: maxSpeed
                        )
                        .scaleEffect(booting ? 0.985 : 1.0)
                    }
                    .frame(width: safeW, height: H)
                    .clipped()
                } else {
                    // ===== 手机模式：原版大圆表盘 =====
                    HStack(spacing: 16) {
                        NeonStatusPanel()
                            .frame(maxWidth: .infinity)
                            .opacity(revealCards ? 1 : 0)
                            .offset(y: revealCards ? 0 : 10)
                        NeonBigGauge(
                            progress: gaugeProgress,
                            speed: booting ? bootSpeed : central.speedKmh,
                            powerKW: booting ? 0 : (central.telemetry?.busVoltage ?? 0) * (central.telemetry?.busCurrent ?? 0) / 1000.0,
                            temp: booting ? nil : central.telemetry?.controllerTemp,
                            voltage: booting ? 0 : (central.telemetry?.busVoltage ?? 0),
                            maxSpeed: maxSpeed
                        )
                        .frame(width: 310)
                        .scaleEffect(booting ? 0.985 : 1.0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .frame(width: W, height: H)
        }
        .opacity(appear ? 1 : 0)
        .onAppear {
            withAnimation(.easeOut(duration: 0.28)) { appear = true }
            handlePhase(central.phase)
            bms.beginAutoConnect()
        }
        .onChange(of: central.phase) { newPhase in
            handlePhase(newPhase)
        }
        .onDisappear {
            bootTimer?.invalidate()
            bootTimer = nil
        }
    }

    // MARK: 进度

    private var gaugeProgress: Double {
        if booting { return bootProgress }
        return min(max(central.speedKmh / max(maxSpeed, 1), 0), 1)
    }

    // MARK: 阶段

    private func handlePhase(_ phase: CockpitCentral.Phase) {
        switch phase {
        case .connected, .calibrated, .online:
            guard !hasBooted else {
                // 已开机过，数据来了直接显示卡片
                if !revealCards {
                    withAnimation(.easeOut(duration: 0.3)) { revealCards = true }
                }
                return
            }
            hasBooted = true
            if bootAnimation {
                runBootSequence()
            } else {
                withAnimation(.easeOut(duration: 0.3)) { revealCards = true }
            }
        case .idle:
            bootTimer?.invalidate()
            bootTimer = nil
            hasBooted = false
            booting = false
            bootProgress = 0
            bootSpeed = 0
            revealCards = false
        default:
            break
        }
    }

    /// 开机自检：指针按车速刻度 0→满 → 回零 → 0→满 → 回零，走完一个轮回后数据卡片浮现
    private func runBootSequence() {
        bootTimer?.invalidate()
        booting = true
        revealCards = false
        bootProgress = 0
        bootSpeed = 0

        let seg = 0.42          // 每段时长
        let total = seg * 4     // 0→满 → 满→0 → 0→满 → 满→0，一个完整轮回
        let started = Date()

        bootTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { timer in
            let elapsed = Date().timeIntervalSince(started)

            if elapsed <= total {
                let idx = min(3, Int(elapsed / seg))          // 第几段
                let k = (elapsed - Double(idx) * seg) / seg   // 段内进度
                let eased = 1 - pow(1 - k, 2.0)
                let goingUp = (idx % 2 == 0)
                let v = goingUp ? eased : (1 - eased)
                bootProgress = v
                bootSpeed = maxSpeed * v
            } else {
                // 第四段结束时已经回到 0，直接收尾
                timer.invalidate()
                bootProgress = 0
                bootSpeed = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeOut(duration: 0.42)) { revealCards = true }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
                    booting = false
                }
            }
        }
    }
}

